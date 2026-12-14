#lang racket/base
;; baseline.rkt — W-parse, W-read, W-validate today, over material.ndjson (R4, base type alone).
;;   racket baseline.rkt [rounds]          times
;;   racket baseline.rkt profile read|validate
(require racket/list racket/format racket/file
         (only-in fhir/r4/schemas)
         (only-in fhir/serialize/fast-json fast-string->jsexpr)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/result/result ok-value)
         (only-in fhir/model/node fhir? fhir-fields)
         (only-in fhir/model/base element? element-extension primitive-type?)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/sd/sd-index current-sd-packages)
         (only-in fhir/conformance/validate validate-issues))
(provide texts jsons read-all force-all core)
(define core (list (spec-package-path "hl7.fhir.r4.core.tgz")))
(define texts (file->lines "material.ndjson"))
(define jsons (map fast-string->jsexpr texts))
;; force-all : value -> void   every field of every node read, a primitive's extensions too
(define (force-all v)
  (cond [(fhir? v) (for ([(k x) (in-hash (fhir-fields v))]) (force-all x))]
        [(pair? v) (for-each force-all v)]
        [(element? v) (force-all (element-extension v))]
        [else (void)]))
(define (read-all js) (define n (ok-value (from-json js #:lenient? #t))) (force-all n) n)
(define (cpu thunk)
  (collect-garbage 'minor)
  (define t0 (current-process-milliseconds)) (define g0 (current-gc-milliseconds))
  (thunk)
  (- (current-process-milliseconds) t0 (- (current-gc-milliseconds) g0)))
(define work
  (list (cons 'parse (lambda () (for ([t (in-list texts)]) (fast-string->jsexpr t))))
        (cons 'read (lambda () (for ([j (in-list jsons)]) (read-all j))))
        (cons 'validate (lambda () (parameterize ([current-sd-packages core]) (for ([j (in-list jsons)]) (validate-issues j)))))))
(module+ main
  (define args (current-command-line-arguments))
  (cond
    [(and (> (vector-length args) 0) (equal? (vector-ref args 0) "profile"))
     (define which (string->symbol (vector-ref args 1)))
     (define th (cdr (assq which work)))
     (th) (th)
     ((dynamic-require 'profile 'profile-thunk) (lambda () (for ([i 3]) (th))) #:delay 0.001)]
    [else
     (define rounds (if (> (vector-length args) 0) (string->number (vector-ref args 0)) 5))
     (for ([w work]) ((cdr w)) ((cdr w)))
     (define times (for/hash ([w work]) (values (car w) (for/list ([r rounds]) (cpu (cdr w))))))
     (for ([w work])
       (printf "~a ~a µs a resource\n" (~a (car w) #:width 9)
               (~r (/ (* 1000.0 (apply min (hash-ref times (car w)))) (length texts)) #:precision 1)))]))
