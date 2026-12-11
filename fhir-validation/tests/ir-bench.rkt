#lang racket/base

;;; ir-bench.rkt — the walker against the Core IR route, timed (docs/core-ir.md phase 5).
;;;   racket tests/ir-bench.rkt [rounds]          the examples of US Core 9.0.0 and IPS 2.0.1
;;; Each workload is run under each arm in turn, the arms alternated round by round in one process
;;; (a shared machine: both arms see the same load), CPU time outside collection, the least round.
;;; Not run by `raco test` (its test submodule is empty).

(require racket/list racket/string racket/format
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/sd/sd-index current-sd-packages)
         (only-in fhir/model/registry type-registered?)
         (only-in fhir/conformance/validate validate-issues)
         (only-in (submod fhir/conformance/validate rules) current-validate-engine)
         (only-in fhir/conformance/ir/run current-check-backend)
         (only-in "ig-fhirpath-harness.rkt" package-resources))

(module test racket/base)

;; A Work is (cons packages json); a Workload (cons name (listof Work)).
;; examples : package-name -> Workload   the examples that claim one of the package's profiles
(define (examples name)
  (define tgz (spec-package-path name))
  (define core (spec-package-path "hl7.fhir.r4.core.tgz"))
  (define rs (package-resources tgz))
  (define own (for/hash ([r (in-list rs)] #:when (equal? (hash-ref (cdr r) 'derivation #f) "constraint"))
                (values (hash-ref (cdr r) 'url) #t)))
  (define (claims? js)
    (define m (hash-ref js 'meta #f))
    (define ps (and (hash? m) (hash-ref m 'profile '())))
    (and (list? ps) (for/or ([p ps]) (and (string? p) (hash-ref own (car (string-split p "|")) #f)))))
  (cons name
        (for/list ([r (in-list rs)]
                   #:when (let ([rt (hash-ref (cdr r) 'resourceType #f)])
                            (and (string? rt) (type-registered? (string->symbol rt)) (claims? (cdr r)))))
          (cons (list tgz core) (cdr r)))))

;; arms : (listof (list name engine backend))
(define arms '((walker walker closure) (ir ir closure) (ir-tree ir tree)))

;; run! : arm (listof Work) -> void
(define (run! arm work)
  (parameterize ([current-validate-engine (cadr arm)] [current-check-backend (caddr arm)])
    (for ([w (in-list work)]) (parameterize ([current-sd-packages (car w)]) (validate-issues (cdr w))))))

;; cpu : thunk -> ms   CPU time outside collection
(define (cpu thunk)
  (collect-garbage 'minor)
  (define t0 (current-process-milliseconds)) (define g0 (current-gc-milliseconds))
  (thunk)
  (- (current-process-milliseconds) t0 (- (current-gc-milliseconds) g0)))

;; bench : Workload natural -> void
(define (bench wl rounds)
  (define work (cdr wl))
  (for ([a (in-list arms)]) (run! a work))            ; warm: indexes, programs, caches
  (define times (make-hash))
  (for ([r (in-range rounds)])
    (for ([a (in-list (if (even? r) arms (reverse arms)))])
      (hash-update! times (car a) (lambda (l) (cons (cpu (lambda () (run! a work))) l)) '())))
  (printf "~a (~a validations), least of ~a rounds, µs a validation:\n" (car wl) (length work) rounds)
  (for ([a (in-list arms)])
    (define least (apply min (hash-ref times (car a))))
    (printf "  ~a ~a\n" (~a (car a) #:width 8) (~r (/ (* 1000.0 least) (length work)) #:precision 0))))

(module+ main
  (require (only-in fhir/r4/schemas))
  (define rounds (let ([a (current-command-line-arguments)]) (if (> (vector-length a) 0) (string->number (vector-ref a 0)) 10)))
  (for ([n (in-list '("hl7.fhir.us.core.tgz" "hl7.fhir.uv.ips.tgz"))]) (bench (examples n) rounds)))
