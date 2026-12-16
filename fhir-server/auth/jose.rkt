#lang racket/base

;;; auth/jose.rkt — JSON Web Signatures and Keys, over OpenSSL's libcrypto.
;;;
;;; SMART's asymmetric client authentication (client-confidential-asymmetric.md) and its
;;; id_token are JWS compact serialisations signed with RS384 or ES384 (RS256 and ES256 are the
;;; other common ones). This module reads and checks one, and signs one, with keys given as JWKs.
;;; It binds four libcrypto entry points (a key read from DER, EVP_DigestVerify, EVP_DigestSign,
;;; and their contexts) through `openssl/libcrypto`, the library Racket itself loads: no package.
;;;
;;; A JWK (RFC 7517) is a jsexpr: `kty` "RSA" with `n` `e` (and for a private key `d p q dp dq
;;; qi`), or `kty` "EC" with `crv` `x` `y` (and `d`). A key reaches OpenSSL as DER: a public key
;;; as its SubjectPublicKeyInfo (RFC 5280; d2i_PUBKEY), a private key as PKCS#8 (RFC 5208;
;;; d2i_AutoPrivateKey). An ES signature is `r||s` in a JWS (RFC 7518 3.4) and a DER SEQUENCE of
;;; two INTEGERs for OpenSSL: converted both ways here.
;;;
;;; The algorithms (RFC 7518 3.1) are a table: `algorithms`.

(require racket/contract racket/list racket/match racket/string net/base64 json
         (only-in ffi/unsafe malloc free memcpy) "libcrypto.rkt")

(provide
 (contract-out
  ;; base64url-encode / -decode : RFC 4648 section 5, no padding written, padding optional read
  [base64url-encode (-> bytes? string?)]
  [base64url-decode (-> string? (or/c bytes? #f))]
  ;; jws-parts : string -> (list header claims signing-input signature) | #f
  ;;   a compact JWS read: its header and claims as JSON objects; #f when it is not one
  [jws-parts (-> string? (or/c (list/c hash? hash? bytes? bytes?) #f))]
  ;; jws-verify : string jwk -> boolean   the signature checked with the key, by the header's alg
  ;;   (#f for an alg the key cannot make, an alg not in the table, or a JWS that is no JWS)
  [jws-verify (-> string? hash? boolean?)]
  ;; jws-sign : claims private-jwk #:alg #:kid #:typ -> string
  [jws-sign (->* (hash? hash? #:alg string?) (#:kid (or/c string? #f) #:typ (or/c string? #f)) string?)]
  ;; jwk-fits? : jwk alg -> boolean   whether a key can make signatures of the algorithm
  [jwk-fits? (-> hash? string? boolean?)]
  ;; jwk-public : jwk -> jwk   the key without its private members
  [jwk-public (-> hash? hash?)]
  ;; rsa-generate : [bits] -> jwk   a new RSA private key, made by libcrypto (the server's own
  ;;   signing key: SMART's id_token is RS256)
  [rsa-generate (->* () (exact-positive-integer?) hash?)]
  [algorithms (listof string?)]))

;; ---- base64url ----------------------------------------------------------------------------------
(define (base64url-encode bs)
  (let* ([s (bytes->string/latin-1 (base64-encode bs #""))]
         [s (regexp-replace* #rx"=+$" s "")])
    (string-replace (string-replace s "+" "-") "/" "_")))

(define (base64url-decode s)
  (and (regexp-match? #px"^[A-Za-z0-9_-]*={0,2}$" s)
       (let* ([t (string-replace (string-replace (regexp-replace* #rx"=+$" s "") "-" "+") "_" "/")]
              [t (string-append t (make-string (modulo (- 4 (modulo (string-length t) 4)) 4) #\=))])
         (and (not (= (modulo (string-length (regexp-replace* #rx"=+$" s "")) 4) 1))
              (base64-decode (string->bytes/latin-1 t))))))

;; ---- the algorithms (RFC 7518 3.1) --------------------------------------------------------------
;; An Algorithm is (list name kty digest curve)   curve: the EC curve's JWK name, else #f
(define algorithm-table
  '(("RS256" "RSA" sha256 #f) ("RS384" "RSA" sha384 #f) ("RS512" "RSA" sha512 #f)
    ("ES256" "EC" sha256 "P-256") ("ES384" "EC" sha384 "P-384") ("ES512" "EC" sha512 "P-521")))
(define algorithms (map car algorithm-table))
(define (algorithm name) (assoc name algorithm-table))

;; curves: JWK name -> (list OID-bytes coordinate-length)  (RFC 5480 2.1.1.1; SEC 2)
(define curves
  (hash "P-256" (list (bytes #x2a #x86 #x48 #xce #x3d #x03 #x01 #x07) 32)
        "P-384" (list (bytes #x2b #x81 #x04 #x00 #x22) 48)
        "P-521" (list (bytes #x2b #x81 #x04 #x00 #x23) 66)))
(define oid:rsa-encryption (bytes #x2a #x86 #x48 #x86 #xf7 #x0d #x01 #x01 #x01))
(define oid:ec-public-key (bytes #x2a #x86 #x48 #xce #x3d #x02 #x01))

(define (jwk-fits? jwk alg)
  (match (algorithm alg)
    [(list _ kty _ curve)
     (and (equal? (hash-ref jwk 'kty #f) kty)
          (or (not curve) (equal? (hash-ref jwk 'crv #f) curve)))]
    [#f #f]))

(define private-members '(d p q dp dq qi oth k))
(define (jwk-public jwk) (for/fold ([j jwk]) ([m (in-list private-members)]) (hash-remove j m)))

;; ---- DER (X.690), as much as keys and signatures need ------------------------------------------
(define (der-length n)
  (if (< n 128)
      (bytes n)
      (let loop ([n n] [acc #""])
        (if (zero? n)
            (bytes-append (bytes (bitwise-ior #x80 (bytes-length acc))) acc)
            (loop (arithmetic-shift n -8) (bytes-append (bytes (bitwise-and n 255)) acc))))))
(define (der tag body) (bytes-append (bytes tag) (der-length (bytes-length body)) body))
(define (der-seq . parts) (der #x30 (apply bytes-append parts)))
(define (der-oid oid) (der #x06 oid))
(define der-null (bytes #x05 #x00))
(define (der-octets bs) (der #x04 bs))
(define (der-bits bs) (der #x03 (bytes-append (bytes 0) bs)))
;; der-uint : bytes -> der   an unsigned big-endian integer
(define (der-uint bs)
  (let* ([bs (let loop ([bs bs]) (if (and (> (bytes-length bs) 1) (zero? (bytes-ref bs 0))) (loop (subbytes bs 1)) bs))]
         [bs (if (>= (bytes-ref bs 0) #x80) (bytes-append (bytes 0) bs) bs)])
    (der #x02 bs)))
(define (der-small n) (der-uint (bytes n)))

;; der-read : bytes index -> (values tag body next) | raises
(define (der-read bs i)
  (define tag (bytes-ref bs i))
  (define b (bytes-ref bs (+ i 1)))
  (define-values (len start)
    (if (< b 128)
        (values b (+ i 2))
        (let ([k (- b 128)])
          (values (for/fold ([n 0]) ([j (in-range k)]) (+ (* n 256) (bytes-ref bs (+ i 2 j)))) (+ i 2 k)))))
  (values tag (subbytes bs start (+ start len)) (+ start len)))

;; fixed-width : bytes n -> bytes   an unsigned integer as exactly n bytes (left-padded or stripped)
(define (fixed-width bs n)
  (define stripped (let loop ([bs bs]) (if (and (> (bytes-length bs) 0) (zero? (bytes-ref bs 0))) (loop (subbytes bs 1)) bs)))
  (if (> (bytes-length stripped) n)
      (raise-arguments-error 'jose "integer too long for the curve")
      (bytes-append (make-bytes (- n (bytes-length stripped)) 0) stripped)))

;; ecdsa: raw r||s <-> DER
(define (raw->der-sig raw)
  (define half (quotient (bytes-length raw) 2))
  (der-seq (der-uint (subbytes raw 0 half)) (der-uint (subbytes raw half))))
(define (der->raw-sig d n)
  (define-values (_t seq _n) (der-read d 0))
  (define-values (_t1 r next) (der-read seq 0))
  (define-values (_t2 s _n2) (der-read seq next))
  (bytes-append (fixed-width r n) (fixed-width s n)))

(define (member-bytes jwk key)
  (define v (hash-ref jwk key #f))
  (or (and (string? v) (base64url-decode v))
      (raise-arguments-error 'jose "a JWK lacks a member, or it is not base64url" "member" key)))

;; public-der : jwk -> bytes   SubjectPublicKeyInfo
(define (public-der jwk)
  (match (hash-ref jwk 'kty #f)
    ["RSA" (der-seq (der-seq (der-oid oid:rsa-encryption) der-null)
                    (der-bits (der-seq (der-uint (member-bytes jwk 'n)) (der-uint (member-bytes jwk 'e)))))]
    ["EC" (match-define (list oid n) (curve-of jwk))
          (der-seq (der-seq (der-oid oid:ec-public-key) (der-oid oid))
                   (der-bits (bytes-append (bytes 4) (fixed-width (member-bytes jwk 'x) n) (fixed-width (member-bytes jwk 'y) n))))]
    [k (raise-arguments-error 'jose "a JWK of no kty this module reads" "kty" k)]))

;; private-der : jwk -> bytes   PKCS#8 PrivateKeyInfo
(define (private-der jwk)
  (match (hash-ref jwk 'kty #f)
    ["RSA" (der-seq (der-small 0) (der-seq (der-oid oid:rsa-encryption) der-null)
                    (der-octets (apply der-seq (der-small 0)
                                       (for/list ([m (in-list '(n e d p q dp dq qi))]) (der-uint (member-bytes jwk m))))))]
    ["EC" (match-define (list oid n) (curve-of jwk))
          (der-seq (der-small 0) (der-seq (der-oid oid:ec-public-key) (der-oid oid))
                   (der-octets (der-seq (der-small 1) (der-octets (fixed-width (member-bytes jwk 'd) n))
                                        (der #xa1 (der-bits (bytes-append (bytes 4) (fixed-width (member-bytes jwk 'x) n)
                                                                          (fixed-width (member-bytes jwk 'y) n)))))))]
    [k (raise-arguments-error 'jose "a JWK of no kty this module reads" "kty" k)]))

(define (curve-of jwk)
  (or (hash-ref curves (hash-ref jwk 'crv #f) #f)
      (raise-arguments-error 'jose "an EC key on a curve this module does not read" "crv" (hash-ref jwk 'crv #f))))

(define (available?) (and libcrypto d2i-pubkey verify sign #t))

;; with-key : (der -> pkey) bytes (pkey -> a) -> a
(define (with-key read der proc)
  (define mem (malloc (bytes-length der) 'raw))
  (memcpy mem der (bytes-length der))
  (define key (dynamic-wind void (lambda () (read #f mem (bytes-length der))) (lambda () (free mem))))
  (unless key (raise-arguments-error 'jose "OpenSSL did not read the key"))
  (dynamic-wind void (lambda () (proc key)) (lambda () (pkey-free key))))

(define (with-ctx proc)
  (define ctx (ctx-new))
  (dynamic-wind void (lambda () (proc ctx)) (lambda () (ctx-free ctx))))

(define (digest name) ((hash-ref digests name)))

;; rsa-generate: the RSAPrivateKey DER libcrypto writes (RFC 8017 A.1.2: a SEQUENCE of version, n,
;; e, d, p, q, dp, dq, qi) read into a JWK's members
(define (rsa-generate [bits 2048])
  (define d (and (available?) (rsa-private-der bits)))
  (unless d (raise-arguments-error 'rsa-generate "libcrypto made no RSA key"))
  (define-values (_t seq _n) (der-read d 0))
  (define ints
    (let loop ([i 0] [acc '()])
      (if (>= i (bytes-length seq))
          (reverse acc)
          (let-values ([(_t body next) (der-read seq i)]) (loop next (cons body acc))))))
  (for/fold ([jwk (hasheq 'kty "RSA")]) ([m (in-list '(n e d p q dp dq qi))] [v (in-list (cdr ints))])
    (hash-set jwk m (base64url-encode (let strip ([v v]) (if (and (> (bytes-length v) 1) (zero? (bytes-ref v 0))) (strip (subbytes v 1)) v))))))

;; ---- JWS ----------------------------------------------------------------------------------------
(define (json-of bs)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define v (bytes->jsexpr bs))
    (and (hash? v) v)))

(define (jws-parts token)
  (match (string-split token "." #:trim? #f)
    [(list h c s)
     (define hb (base64url-decode h))
     (define cb (base64url-decode c))
     (define sb (base64url-decode s))
     (define header (and hb (json-of hb)))
     (define claims (and cb (json-of cb)))
     (and header claims sb (list header claims (string->bytes/latin-1 (string-append h "." c)) sb))]
    [_ #f]))

(define (jws-verify token jwk)
  (match (jws-parts token)
    [(list header _ input sig)
     (define alg (hash-ref header 'alg #f))
     (and (string? alg) (jwk-fits? jwk alg) (available?)
          (with-handlers ([exn:fail? (lambda (_) #f)])
            (match-define (list _ kty md _) (algorithm alg))
            (define der-sig
              (if (equal? kty "EC")
                  (let ([n (cadr (curve-of jwk))])
                    (and (= (bytes-length sig) (* 2 n)) (raw->der-sig sig)))
                  sig))
            (and der-sig
                 (with-key d2i-pubkey (public-der (jwk-public jwk))
                   (lambda (key)
                     (with-ctx
                       (lambda (ctx)
                         (and (= 1 (verify-init ctx #f (digest md) #f key))
                              (= 1 (verify ctx der-sig (bytes-length der-sig) input (bytes-length input)))))))))))]
    [#f #f]))

(define (jws-sign claims jwk #:alg alg #:kid [kid #f] #:typ [typ "JWT"])
  (unless (jwk-fits? jwk alg) (raise-arguments-error 'jws-sign "the key cannot make this algorithm's signatures" "alg" alg))
  (unless (available?) (raise-arguments-error 'jws-sign "libcrypto is not available"))
  (match-define (list _ kty md _) (algorithm alg))
  (define header (for/hasheq ([(k v) (in-hash (hasheq 'alg alg 'kid kid 'typ typ))] #:when v) (values k v)))
  (define input (string-append (base64url-encode (jsexpr->bytes header)) "." (base64url-encode (jsexpr->bytes claims))))
  (define ib (string->bytes/latin-1 input))
  (define der-sig
    (with-key d2i-private (private-der jwk)
      (lambda (key)
        (with-ctx
          (lambda (ctx)
            (unless (= 1 (sign-init ctx #f (digest md) #f key)) (raise-arguments-error 'jws-sign "OpenSSL refused the key"))
            (define-values (r0 len) (sign ctx #f 0 ib (bytes-length ib)))
            (define buf (make-bytes len))
            (define-values (r1 len1) (sign ctx buf len ib (bytes-length ib)))
            (unless (= r1 1) (raise-arguments-error 'jws-sign "OpenSSL did not sign"))
            (subbytes buf 0 len1))))))
  (define sig (if (equal? kty "EC") (der->raw-sig der-sig (cadr (curve-of jwk))) der-sig))
  (string-append input "." (base64url-encode sig)))

(module+ test
  (require rackunit racket/file racket/system racket/port)
  (check-equal? (base64url-encode #"\xfb\xff") "-_8")
  (check-equal? (base64url-decode "-_8") #"\xfb\xff")
  (check-equal? (base64url-decode "-_8=") #"\xfb\xff")
  (check-false (base64url-decode "a+b"))
  (check-false (base64url-decode "abcde"))
  ;; DER integers and ECDSA conversions
  (check-equal? (der-uint (bytes 0 0 #x80)) (bytes 2 2 0 #x80))
  (define raw (bytes-append (make-bytes 47 0) (bytes 5) (make-bytes 1 #xff) (make-bytes 47 1)))
  (check-equal? (der->raw-sig (raw->der-sig raw) 48) raw)
  (check-equal? (der-length 300) (bytes #x82 1 44))
  ;; keys made by the openssl command line (an independent implementation), read back as JWKs
  (define openssl (find-executable-path "openssl"))
  (when (and openssl (available?))
    (define dir (make-temporary-directory))
    (define (run . args) (with-output-to-string (lambda () (apply system* openssl args))))
    (define (key-text pem) (run "pkey" "-in" (path->string pem) "-text" "-noout"))
    (define (hex-bytes text name)
      (define m (regexp-match (pregexp (string-append "(?m:^" name ":\\s*\n((?:\\s+[0-9a-f:]+\n)+))")) text))
      (define hex (regexp-replace* #px"[\\s:]" (cadr m) ""))
      (apply bytes (for/list ([i (in-range 0 (string-length hex) 2)]) (string->number (substring hex i (+ i 2)) 16))))
    (define (b64 text name) (base64url-encode (hex-bytes text name)))
    (define rsa-pem (build-path dir "rsa.pem"))
    (define ec-pem (build-path dir "ec.pem"))
    (run "genpkey" "-algorithm" "RSA" "-pkeyopt" "rsa_keygen_bits:2048" "-out" (path->string rsa-pem))
    (run "genpkey" "-algorithm" "EC" "-pkeyopt" "ec_paramgen_curve:P-384" "-out" (path->string ec-pem))
    (define rt (key-text rsa-pem))
    (define e (string->number (cadr (regexp-match #px"publicExponent: ([0-9]+)" rt))))
    (define rsa (hasheq 'kty "RSA" 'n (b64 rt "modulus") 'e (base64url-encode (integer->integer-bytes e 4 #f #t))
                        'd (b64 rt "privateExponent") 'p (b64 rt "prime1") 'q (b64 rt "prime2")
                        'dp (b64 rt "exponent1") 'dq (b64 rt "exponent2") 'qi (b64 rt "coefficient")))
    (define et (key-text ec-pem))
    (define pub (hex-bytes et "pub"))
    (define ec (hasheq 'kty "EC" 'crv "P-384" 'kid "k1" 'd (b64 et "priv")
                       'x (base64url-encode (subbytes pub 1 49)) 'y (base64url-encode (subbytes pub 49 97))))
    (for ([key (list rsa ec)] [alg '("RS384" "ES384")] [pem (list rsa-pem ec-pem)])
      ;; signed here, verified here
      (define t (jws-sign (hasheq 'iss "x" 'exp 1) key #:alg alg #:kid "k1"))
      (check-true (jws-verify t (jwk-public key)) alg)
      (check-equal? (hash-ref (car (jws-parts t)) 'typ) "JWT")
      (check-equal? (hash-ref (cadr (jws-parts t)) 'iss) "x")
      ;; a claim changed: the signature no longer holds
      (define parts (string-split t "."))
      (check-false (jws-verify (string-join (list (car parts) (base64url-encode #"{\"iss\":\"y\",\"exp\":1}") (caddr parts)) ".")
                               (jwk-public key)))
      ;; signed by the command line, verified here
      (define input (string-append (base64url-encode (string->bytes/utf-8 (format "{\"alg\":~s}" alg))) "." (base64url-encode #"{\"sub\":\"c\"}")))
      (define in-file (build-path dir "in"))
      (call-with-output-file in-file #:exists 'replace (lambda (o) (write-string input o)))
      (define sig (with-output-to-bytes (lambda () (system* openssl "dgst" "-sha384" "-sign" (path->string pem) (path->string in-file)))))
      (define jws-sig (if (equal? alg "ES384") (der->raw-sig sig 48) sig))
      (check-true (jws-verify (string-append input "." (base64url-encode jws-sig)) (jwk-public key)) alg)
      ;; the PKCS#8 this module writes is one the command line reads
      (define der-file (build-path dir "k.der"))
      (call-with-output-file der-file #:exists 'replace (lambda (o) (write-bytes (private-der key) o)))
      (check-true (system* openssl "pkey" "-inform" "DER" "-in" (path->string der-file) "-noout") alg))
    ;; a key made here: it signs RS256, and the command line reads it
    (define made (rsa-generate))
    (check-equal? (hash-ref made 'kty) "RSA")
    (define made-key made)
    (check-true (jws-verify (jws-sign (hasheq 'iss "s") made-key #:alg "RS256") (jwk-public made-key)))
    (define made-file (build-path dir "made.der"))
    (call-with-output-file made-file #:exists 'replace (lambda (o) (write-bytes (private-der made-key) o)))
    (check-true (system* openssl "pkey" "-inform" "DER" "-in" (path->string made-file) "-noout"))
    ;; an alg the key cannot make, a JWS that is none
    (check-false (jwk-fits? ec "RS384"))
    (check-false (jws-verify "a.b" (jwk-public ec)))
    (delete-directory/files dir)))
