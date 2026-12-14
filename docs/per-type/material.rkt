#lang racket/base
;; racket material.rkt <MIMIC-IV demo on FHIR data directory>
;; material.rkt — writes material.ndjson: the first 1,000 lines of each MIMIC Observation file and
;; US Core 9.0.0's Observation examples, meta.profile taken out (a meta left empty is taken out).
(require racket/port racket/list file/gunzip json
         (only-in fhir/serialize/fast-json fast-string->jsexpr)
         (only-in fhir/serialize/read-json jnum? jnum-lexeme)
         (only-in fhir/spec-package spec-package-path)
         (file "/home/user/fhir/fhir-validation/tests/ig-fhirpath-harness.rkt"))
(define dir (vector-ref (current-command-line-arguments) 0))
(define (gz-lines path n)
  (define-values (in out) (make-pipe))
  (thread (lambda () (call-with-input-file path (lambda (p) (gunzip-through-ports p out))) (close-output-port out)))
  (for/list ([l (in-lines in)] [i (in-range n)]) l))
(define (strip js)
  (define m (hash-ref js 'meta #f))
  (cond [(not (hash? m)) js]
        [else (define m2 (hash-remove m 'profile))
              (if (zero? (hash-count m2)) (hash-remove js 'meta) (hash-set js 'meta m2))]))
(define mimic
  (for*/list ([f (in-list (sort (directory-list dir) string<? #:key path->string))]
              #:when (regexp-match? #rx"^MimicObservation" (path->string f))
              [l (in-list (gz-lines (build-path dir f) 1000))])
    (strip (fast-string->jsexpr l))))
(define uscore
  (for/list ([r (in-list (package-resources (spec-package-path "hl7.fhir.us.core.tgz")))]
             #:when (equal? (hash-ref (cdr r) 'resourceType #f) "Observation"))
    (strip (cdr r))))
;; out : jsexpr port -> void   JSON with a jnum written as its lexeme
(define (out v o)
  (cond [(jnum? v) (write-string (jnum-lexeme v) o)]
        [(hash? v) (write-string "{" o)
                   (for ([(k x) (in-hash v)] [i (in-naturals)])
                     (when (> i 0) (write-string "," o))
                     (write-json (symbol->string k) o) (write-string ":" o) (out x o))
                   (write-string "}" o)]
        [(list? v) (write-string "[" o)
                   (for ([x (in-list v)] [i (in-naturals)]) (when (> i 0) (write-string "," o)) (out x o))
                   (write-string "]" o)]
        [else (write-json v o)]))
(call-with-output-file "material.ndjson" #:exists 'replace
  (lambda (o) (for ([js (in-list (append mimic uscore))]) (out js o) (newline o))))
(printf "mimic ~a, us core ~a\n" (length mimic) (length uscore))
