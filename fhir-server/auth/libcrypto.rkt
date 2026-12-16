#lang racket/base

;;; auth/libcrypto.rkt — the libcrypto entry points auth/jose.rkt uses, bound through Racket's own
;;; `openssl/libcrypto` (no package). Apart from jose.rkt because the FFI's `->` is not the
;;; contract library's. Each binding is #f where the library or the symbol is missing.

(require ffi/unsafe openssl/libcrypto)
(provide d2i-pubkey d2i-private pkey-free ctx-new ctx-free digests verify-init verify sign-init sign
         rsa-private-der libcrypto)

(define-cpointer-type _EVP_PKEY)
(define-cpointer-type _EVP_MD_CTX)
(define-cpointer-type _EVP_MD)
(define-syntax-rule (crypto name type) (get-ffi-obj name libcrypto type (lambda () #f)))

(define d2i-pubkey (crypto "d2i_PUBKEY" (_fun _pointer (_ptr io _pointer) _long -> _EVP_PKEY/null)))
(define d2i-private (crypto "d2i_AutoPrivateKey" (_fun _pointer (_ptr io _pointer) _long -> _EVP_PKEY/null)))
(define pkey-free (crypto "EVP_PKEY_free" (_fun _EVP_PKEY -> _void)))
(define ctx-new (crypto "EVP_MD_CTX_new" (_fun -> _EVP_MD_CTX/null)))
(define ctx-free (crypto "EVP_MD_CTX_free" (_fun _EVP_MD_CTX -> _void)))
(define digests
  (hash 'sha256 (crypto "EVP_sha256" (_fun -> _EVP_MD))
        'sha384 (crypto "EVP_sha384" (_fun -> _EVP_MD))
        'sha512 (crypto "EVP_sha512" (_fun -> _EVP_MD))))
(define verify-init (crypto "EVP_DigestVerifyInit" (_fun _EVP_MD_CTX _pointer _EVP_MD _pointer _EVP_PKEY -> _int)))
(define verify (crypto "EVP_DigestVerify" (_fun _EVP_MD_CTX _bytes _size _bytes _size -> _int)))
(define sign-init (crypto "EVP_DigestSignInit" (_fun _EVP_MD_CTX _pointer _EVP_MD _pointer _EVP_PKEY -> _int)))
(define sign (crypto "EVP_DigestSign" (_fun _EVP_MD_CTX _pointer (len : (_ptr io _size)) _bytes _size -> (r : _int) -> (values r len))))


;; ---- an RSA key made here (the server's own signing key) ----------------------------------------
(define-cpointer-type _EVP_PKEY_CTX)
(define pkey-ctx-new-id (crypto "EVP_PKEY_CTX_new_id" (_fun _int _pointer -> _EVP_PKEY_CTX/null)))
(define pkey-ctx-free (crypto "EVP_PKEY_CTX_free" (_fun _EVP_PKEY_CTX -> _void)))
(define keygen-init (crypto "EVP_PKEY_keygen_init" (_fun _EVP_PKEY_CTX -> _int)))
;; EVP_PKEY_CTX_ctrl(ctx, EVP_PKEY_RSA, EVP_PKEY_OP_KEYGEN, EVP_PKEY_CTRL_RSA_KEYGEN_BITS, bits, NULL):
;; the one form OpenSSL 1.1 and 3 both answer (OpenSSL's rsa.h and evp.h give the numbers)
(define pkey-ctx-ctrl (crypto "EVP_PKEY_CTX_ctrl" (_fun _EVP_PKEY_CTX _int _int _int _int _pointer -> _int)))
;; the key pointer starts as NULL (OpenSSL writes a new key there; garbage there is freed)
(define keygen (crypto "EVP_PKEY_keygen" (_fun _EVP_PKEY_CTX (key : (_ptr io _EVP_PKEY/null)) -> (r : _int) -> (values r key))))
;; i2d_PrivateKey(key, NULL) answers the length; with a pointer to a buffer pointer it writes there
(define i2d-private (crypto "i2d_PrivateKey" (_fun _EVP_PKEY _pointer -> _int)))
(define evp-pkey-rsa 6)
(define evp-pkey-op-keygen 4)
(define evp-pkey-ctrl-rsa-keygen-bits (+ #x1000 3))

;; rsa-private-der : bits -> bytes | #f   a new RSA key as its RSAPrivateKey DER (RFC 8017 A.1.2)
(define (rsa-private-der bits)
  (and pkey-ctx-new-id keygen i2d-private
       (let ([ctx (pkey-ctx-new-id evp-pkey-rsa #f)])
         (and ctx
              (dynamic-wind
               void
               (lambda ()
                 (and (= 1 (keygen-init ctx))
                      (> (pkey-ctx-ctrl ctx evp-pkey-rsa evp-pkey-op-keygen evp-pkey-ctrl-rsa-keygen-bits bits #f) 0)
                      (let-values ([(r key) (keygen ctx #f)])
                        (and (= r 1) key
                             (dynamic-wind
                              void
                              (lambda ()
                                (define n (i2d-private key #f))
                                (and (> n 0)
                                     (let ([buf (malloc n 'raw)] [cell (malloc _pointer 'raw)])
                                       (dynamic-wind
                                        void
                                        (lambda ()
                                          (ptr-set! cell _pointer buf)
                                          (and (= n (i2d-private key cell)) (make-sized-byte-string-copy buf n)))
                                        (lambda () (free buf) (free cell))))))
                              (lambda () (pkey-free key)))))))
               (lambda () (pkey-ctx-free ctx)))))))

;; make-sized-byte-string-copy : pointer n -> bytes
(define (make-sized-byte-string-copy p n)
  (define bs (make-bytes n))
  (memcpy bs p n)
  bs)
