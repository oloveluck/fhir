#lang racket/base

;;; ig-params.rkt — build the search-param catalog FROM an IG/core package's own SearchParameter
;;; resources (the package is the single source of truth: the same artifact that generates the type
;;; tower and drives validation now also drives search).
;;;
;;; A SearchParameter resource carries exactly what the engine needs:
;;;   code       -> the query parameter name
;;;   base       -> the resource types it applies to
;;;   type       -> token | reference | date | string | … (the engine INDEXES token+reference and
;;;                 handles _lastUpdated dates; other kinds are still cataloged so the
;;;                 CapabilityStatement can advertise them)
;;;   expression -> the FHIRPath — often multi-base ("Patient.name | Person.name"): for each base we
;;;                 keep only the UNION BRANCHES rooted at that type (or unrooted), by walking the
;;;                 parsed AST (fp-binop 'union) and printing the kept branches back — never string
;;;                 surgery.

(require (only-in fhir/spec-package spec-package-path))
(require racket/contract racket/string racket/list racket/file racket/fasl
         json
         (only-in fhir/package read-package)
         "fhir-engine.rkt"
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/parser/ast fp-binop fp-binop? fp-binop-op fp-binop-lhs fp-binop-rhs
                  fp-invoke fp-invoke? fp-invoke-target fp-invoke-name
                  fp-call fp-call? fp-call-target fp-call-name fp-call-args
                  fp-typeop? fp-typeop-op fp-typeop-operand fp-index? fp-index-target)
         (only-in fhirpath/print fhirpath->string))

(provide
 (contract-out
  ;; package tgz [+ type filter] -> hash type-sym -> (listof search-param)
  [search-params-from-package
   (->* (path-string?) (#:types (or/c #f (listof symbol?))) (hash/c symbol? (listof search-param?)))]
  ;; search-params-from-resources : (listof SearchParameter) -> catalog   of SearchParameters at
  ;; hand (a guide's, generated as data), per base type
  [search-params-from-resources (-> (listof hash?) (hash/c symbol? (listof search-param?)))]
  ;; merge catalogs (later entries win per (type, name))
  [merge-search-params (-> (hash/c symbol? list?) (hash/c symbol? list?) (hash/c symbol? list?))]))

;; ---- package reading ---------------------------------------------------------
(define (search-params-from-package tgz #:types [types #f])
  (define all (cached-catalog tgz read-catalog))
  (if types
      (for/hash ([(k v) (in-hash all)] #:when (memq k types)) (values k v))
      all))

;; read-catalog : tgz -> catalog   every SearchParameter of the package, per base type
(define (read-catalog tgz)
  (define catalog (make-hash))    ; type-sym -> reversed (listof search-param)
  (define-values (_m sps _e) (read-package tgz #:select (lambda (f) (string-prefix? f "SearchParameter-"))))
  (for ([sp (in-list sps)]) (add-search-parameter! catalog (cdr sp) #f))
  (with-every-type (for/hash ([(k v) (in-hash catalog)]) (values k (reverse v)))))

(define (search-params-from-resources sps)
  (define catalog (make-hash))
  (for ([sp (in-list sps)]) (add-search-parameter! catalog sp #f))
  (for/hash ([(k v) (in-hash catalog)]) (values k (reverse v))))

;; with-every-type : catalog -> catalog   the parameters FHIR defines on Resource for every type
;; (`_profile`, `_tag`, `_security`, `_source`: a resource's meta), each type's after its own. The
;; engine answers `_id` and `_lastUpdated` from the row itself; `_content`, `_query`, `_text` are
;; not indexable this way. A dataset tells its kinds of Observation apart by profile (a lab result,
;; a chart event, a microbiology test): without `_profile` a reader could not ask for one kind.
(define every-type-params '("_profile" "_tag" "_security" "_source"))
(define (with-every-type catalog)
  (define shared (filter (lambda (sp) (member (search-param-name sp) every-type-params))
                         (hash-ref catalog 'Resource '())))
  (for/hash ([(k v) (in-hash catalog)])
    (values k (if (memq k '(Resource DomainResource))
                  v
                  (append v (for/list ([sp (in-list shared)]
                                       #:unless (findf (lambda (o) (equal? (search-param-name o) (search-param-name sp))) v))
                              sp))))))

;; ---- the catalogue kept between processes -------------------------------------
;; Reading a core package's ~1,700 SearchParameters (parse + narrow each FHIRPath) takes seconds,
;; and every `raco fhir-mcp call`, `raco fhir-server serve` and capability app pays it again. The
;; result depends only on the package file, so it is written once to the user's cache directory
;; (`FHIR_CACHE_DIR`, else Racket's cache-dir), keyed by the file's path, size and modification
;; time and this reader's version; a cache that cannot be read or written is simply not used.
(define catalog-format 2)
(define (cache-root)
  (define d (getenv "FHIR_CACHE_DIR"))
  (if (and d (not (string=? d ""))) (string->path d) (build-path (find-system-path 'cache-dir) "fhir-racket")))
(define (cache-file tgz)
  (define p (path->string (simplify-path (path->complete-path tgz))))
  (define key (format "~a|~a|~a|~a" catalog-format p (file-size p) (file-or-directory-modify-seconds p)))
  (build-path (cache-root) "search-params" (format "~a.fasl" (sha1-bytes->hex (sha1-bytes (string->bytes/utf-8 key))))))
(define (sha1-bytes->hex bs) (apply string-append (for/list ([b (in-bytes bs)]) (string-append (if (< b 16) "0" "") (number->string b 16)))))

;; cached-catalog : tgz (tgz -> catalog) -> catalog
(define (cached-catalog tgz compute)
  (define f (with-handlers ([exn:fail? (lambda (_) #f)]) (cache-file tgz)))
  (or (and f (with-handlers ([exn:fail? (lambda (_) #f)])
               (and (file-exists? f) (datum->catalog (call-with-input-file f fasl->s-exp)))))
      (let ([c (compute tgz)])
        (when f
          (with-handlers ([exn:fail? void])
            (make-directory* (path-only* f))
            (define tmp (make-temporary-file "sp-~a.tmp" #f (path-only* f)))
            (call-with-output-file tmp #:exists 'truncate (lambda (o) (s-exp->fasl (catalog->datum c) o)))
            (rename-file-or-directory tmp f #t)))
        c)))
(define (path-only* f) (let-values ([(dir _n _d) (split-path f)]) dir))
(define (catalog->datum c)
  (for/list ([(k v) (in-hash c)]) (cons k (for/list ([sp (in-list v)]) (list (search-param-name sp) (search-param-kind sp) (search-param-path sp))))))
(define (datum->catalog d)
  (and (list? d)
       (for/hash ([e (in-list d)]) (values (car e) (for/list ([x (in-list (cdr e))]) (apply search-param x))))))

;; one SearchParameter resource -> catalog entries (one per applicable base type)
(define (add-search-parameter! catalog sp types)
  (define code (hash-ref sp 'code #f))
  (define ptype (hash-ref sp 'type #f))
  (define expr (hash-ref sp 'expression #f))
  (define bases (let ([b (hash-ref sp 'base '())]) (if (list? b) b '())))
  (when (and (string? code) (string? ptype) (string? expr))
    (for ([base (in-list bases)] #:when (string? base))
      (define ty (string->symbol base))
      (when (or (not types) (memq ty types))
        (define e (expression-for-base expr base))
        (when e
          (hash-update! catalog ty
                        (lambda (l) (cons (search-param code (string->symbol ptype) e) l))
                        '()))))))

;; ---- multi-base expression filtering (AST-level) -----------------------------
;; keep the union branches applicable to `base`: rooted at the base type, or unrooted (lowercase
;; head — a relative path), or wrapped forms we can't classify (kept, fail-open)
(define (expression-for-base expr base)
  (define ast (with-handlers ([exn:fail? (lambda (_) #f)]) (parse-fhirpath expr)))
  (cond
    [(not ast) #f]
    [else
     (define kept (map drop-resolve-guard
                       (filter (lambda (b) (branch-applies? b base)) (union-branches ast))))
     (cond [(null? kept) #f]
           [else (fhirpath->string (foldr1 (lambda (l r) (fp-binop 'union l r)) kept))])]))

;; drop the trailing `.where(resolve() is Type)` guard reference params carry (e.g.
;; `Observation.subject.where(resolve() is Patient)`): at INDEX time the reference is stored with
;; its target type, so the type restriction is enforced by the search value (`Patient/id`), not by
;; resolving during extraction — resolving there would drop every reference to a not-loaded resource
(define (drop-resolve-guard b)
  (if (and (fp-call? b) (eq? (fp-call-name b) 'where)
           (pair? (fp-call-args b)) (resolve-is? (car (fp-call-args b))))
      (fp-call-target b)
      b))
(define (resolve-is? a)
  (and (fp-typeop? a) (eq? (fp-typeop-op a) 'is)
       (let ([op (fp-typeop-operand a)])
         (and (fp-call? op) (eq? (fp-call-name op) 'resolve) (null? (fp-call-args op))))))

(define (union-branches ast)
  (if (and (fp-binop? ast) (eq? (fp-binop-op ast) 'union))
      (append (union-branches (fp-binop-lhs ast)) (union-branches (fp-binop-rhs ast)))
      (list ast)))

;; the branch's chain-head member name: rooted (Capitalized type) or relative
(define (branch-applies? b base)
  (define head (chain-head b))
  (cond [(not head) #t]                                        ; unclassifiable -> keep (fail open)
        [(char-upper-case? (string-ref head 0)) (string=? head base)]
        [else #t]))
(define (chain-head b)
  (cond [(fp-invoke? b)
         (if (fp-invoke-target b) (chain-head (fp-invoke-target b)) (symbol->string (fp-invoke-name b)))]
        [(and (fp-call? b) (fp-call-target b)) (chain-head (fp-call-target b))]  ; f(...) wrapper, e.g. .where(…)
        ;; `MedicationRequest.medication as Reference` (R4 core writes choice params this way) and
        ;; `X[0]`: the head is the operand's — without this every branch looks unclassifiable and a
        ;; multi-base expression is kept WHOLE, erroring on every other base's head at index time
        [(fp-typeop? b) (chain-head (fp-typeop-operand b))]
        [(fp-index? b) (chain-head (fp-index-target b))]
        [else #f]))

(define (foldr1 f xs) (if (null? (cdr xs)) (car xs) (f (car xs) (foldr1 f (cdr xs)))))

;; ---- catalog merge -----------------------------------------------------------
(define (merge-search-params base extra)
  (for/fold ([acc base]) ([(ty sps) (in-hash extra)])
    (hash-update acc ty
                 (lambda (old)
                   (define names (map search-param-name sps))
                   (append (filter (lambda (o) (not (member (search-param-name o) names))) old) sps))
                 '())))

(module+ test
  (require rackunit racket/runtime-path)
  (define r5 (spec-package-path "hl7.fhir.r5.core.tgz"))
  ;; the catalogue is kept between processes, in a cache directory of our own here
  (define cache (make-temporary-directory "sp-cache-~a"))
  (void (putenv "FHIR_CACHE_DIR" (path->string cache)))
  (define cat (search-params-from-package r5 #:types '(Patient Observation)))
  (check-equal? (length (directory-list (build-path cache "search-params"))) 1)
  (check-equal? (search-params-from-package r5 #:types '(Patient Observation)) cat)   ; read back, equal
  (check-equal? (read-catalog r5) (search-params-from-package r5))
  (delete-directory/files cache)
  (define (names ty) (map search-param-name (hash-ref cat ty '())))
  ;; the core package's own SearchParameters drive the catalog
  (check-true (and (member "gender" (names 'Patient)) #t))
  (check-true (and (member "identifier" (names 'Patient)) #t))
  (check-true (and (member "code" (names 'Observation)) #t))
  (check-true (and (member "subject" (names 'Observation)) #t))
  ;; multi-base expressions keep only the branch for the base type
  (define pat-gender (findf (lambda (s) (equal? (search-param-name s) "gender")) (hash-ref cat 'Patient)))
  (check-equal? (search-param-kind pat-gender) 'token)
  (check-true (regexp-match? #px"^Patient" (search-param-path pat-gender)))
  (check-false (regexp-match? #px"Person" (search-param-path pat-gender)))
  ;; reference params: multi-base narrowed + `.where(resolve() is Patient)` guard dropped
  (define obs-patient (findf (lambda (s) (equal? (search-param-name s) "patient")) (hash-ref cat 'Observation)))
  (check-equal? (search-param-kind obs-patient) 'reference)
  (check-equal? (search-param-path obs-patient) "Observation.subject")
  ;; merge: extras win per name
  (define merged (merge-search-params cat (hash 'Patient (list (search-param "gender" 'token "gender")))))
  (check-equal? (search-param-path
                 (findf (lambda (s) (equal? (search-param-name s) "gender")) (hash-ref merged 'Patient)))
                "gender"))
