#lang racket/base

;;; ir/backend.rkt — the back-end interface (docs/core-ir.md section 4).
;;;
;;; A Backend is (backend name supports? compile):
;;;   name      : Symbol                    'ir-tree | 'ir-closure | 'chez | …
;;;   supports? : Program -> Boolean        every form and OpId it uses is implemented here
;;;   compile   : Program -> Compiled       never raises: what would fail does so when it runs
;;; A Compiled is (compiled run-box bytes direct):
;;;   run-box : (box Run)                   the run procedure, in a box so a later tier can put a
;;;                                         faster one in its place while the Compiled is held
;;;   bytes   : Bytes | #f                  a portable form, for back ends that have one
;;;   direct  : Procedure | #f              the language's own in-process entry, when the back end
;;;                                         has one (for FHIRPath: Coll Env -> Coll), so a caller
;;;                                         in the same process pays no sink
;;; A Run is (Input Sink -> Void): the input is the program's language's (for a FHIRPath
;;; expr-program, (cons focus-collection environment)); the results are PUSHED to the sink, one
;;; call each, in order. `run-to-list` collects them.
;;;
;;; Back ends are registered by name. One may be registered as the REFERENCE: a program another
;;; back end does not support is compiled by the reference instead (`compile-program`), and an
;;; in-process back end may take the reference's implementation of an operation it lacks
;;; (`operation-for`). `current-backend` names the back end in force; FHIR_BACKEND sets it for a
;;; process.

(require racket/contract
         "catalogue.rkt")

(provide (struct-out backend)
         (contract-out
          [make-compiled      (->* (procedure?) (#:bytes (or/c #f bytes?) #:direct (or/c #f procedure?)) compiled?)]
          [compiled?          (-> any/c boolean?)]
          [compiled-run       (-> compiled? procedure?)]
          [compiled-swap!     (-> compiled? procedure? void?)]
          [compiled-bytes     (-> compiled? (or/c #f bytes?))]
          [compiled-direct    (-> compiled? (or/c #f procedure?))]
          [run-to-list        (-> compiled? any/c list?)]
          [register-backend!  (->* (backend?) (#:reference? boolean?) void?)]
          [backend-named      (-> symbol? (or/c #f backend?))]
          [backend-names      (-> (listof symbol?))]
          [reference-backend  (-> (or/c #f backend?))]
          [operation-for      (-> symbol? symbol? (or/c #f procedure?))]
          [current-backend    (parameter/c (or/c #f symbol?))]
          [compile-program    (->* (any/c) ((or/c symbol? backend?)) (values compiled? symbol?))]))

(struct backend (name supports? compile))
(struct compiled (run-box bytes direct))

;; make-compiled : Run [#:bytes Bytes|#f] [#:direct Procedure|#f] -> Compiled
(define (make-compiled run #:bytes [bytes #f] #:direct [direct #f]) (compiled (box run) bytes direct))
;; compiled-run : Compiled -> Run   the run procedure in force
(define (compiled-run c) (unbox (compiled-run-box c)))
;; compiled-swap! : Compiled Run -> Void   another run procedure in its place (a later tier)
(define (compiled-swap! c run) (set-box! (compiled-run-box c) run))

;; run-to-list : Compiled Input -> (listof Any)   the results a run pushes, collected in order
(define (run-to-list c input)
  (define acc '())
  ((compiled-run c) input (lambda (x) (set! acc (cons x acc))))
  (reverse acc))

;; BACKENDS : (hasheq Symbol -> Backend); the reference's name
(define BACKENDS (make-hasheq))
(define reference-name #f)

;; register-backend! : Backend [#:reference? Boolean] -> Void   a back end of a registered name
;; replaces it
(define (register-backend! b #:reference? [reference? #f])
  (hash-set! BACKENDS (backend-name b) b)
  (when reference? (set! reference-name (backend-name b))))

;; backend-named : Symbol -> Backend | #f
(define (backend-named name) (hash-ref BACKENDS name #f))

;; backend-names : -> (listof Symbol)   the registered back ends, sorted
(define (backend-names) (sort (hash-keys BACKENDS) symbol<?))

;; reference-backend : -> Backend | #f
(define (reference-backend) (and reference-name (backend-named reference-name)))

;; operation-for : Symbol Symbol -> Procedure | #f   a back end's implementation of an operation,
;; else the reference back end's (the per-operation fallback of an in-process back end)
(define (operation-for name op)
  (or (implementation name op) (and reference-name (implementation reference-name op))))

;; current-backend : (parameter Symbol | #f)   FHIR_BACKEND, else #f (the language's default)
(define current-backend
  (make-parameter (let ([v (getenv "FHIR_BACKEND")]) (and v (not (equal? v "")) (string->symbol v)))))

;; compile-program : Program [Symbol | Backend] -> (values Compiled Symbol)
;; the program compiled by the back end asked for (default: current-backend, else the reference),
;; or by the reference when that back end does not support it; also says which compiled it
(define (compile-program program [which (or (current-backend) reference-name)])
  (define asked (cond [(backend? which) which]
                      [(and which (backend-named which))]
                      [else (raise-arguments-error 'compile-program "no back end of this name is registered"
                                                   "name" which "registered" (backend-names))]))
  (define b (if ((backend-supports? asked) program)
                asked
                (or (reference-backend)
                    (raise-arguments-error 'compile-program "the back end does not support the program, and there is no reference back end"
                                           "back end" (backend-name asked)))))
  (values ((backend-compile b) program) (backend-name b)))

(module+ test
  (require rackunit)
  ;; two toy back ends over a toy program (a number to add to each input number): the reference
  ;; supports every program, the other only even ones
  (define (adder p) (make-compiled (lambda (input sink) (for ([x (in-list input)]) (sink (+ x p))))))
  (define ref (backend 'test-ref (lambda (p) #t) adder))
  (define even (backend 'test-even even?
                        (lambda (p) (make-compiled (lambda (input sink) (for ([x (in-list input)]) (sink (+ p x))))
                                                   #:bytes (bytes p) #:direct (lambda (x) (+ x p))))))
  (register-backend! ref #:reference? #t)
  (register-backend! even)
  (check-eq? (backend-named 'test-even) even)
  (check-false (backend-named 'test-none))
  (check-equal? (reference-backend) ref)
  (define-values (c2 by2) (compile-program 2 'test-even))
  (check-equal? (run-to-list c2 '(1 5)) '(3 7))
  (check-equal? by2 'test-even)
  (check-equal? (compiled-bytes c2) (bytes 2))
  (check-equal? ((compiled-direct c2) 1) 3)
  ;; the run procedure is in a box: another tier can take its place
  (compiled-swap! c2 (lambda (input sink) (sink 'swapped)))
  (check-equal? (run-to-list c2 '(1)) '(swapped))
  ;; the fallback rule: a program a back end does not support runs on the reference
  (define-values (c3 by3) (compile-program 3 'test-even))
  (check-equal? (run-to-list c3 '(1)) '(4))
  (check-equal? by3 'test-ref)
  (check-exn #rx"no back end of this name" (lambda () (compile-program 1 'test-none)))
  (parameterize ([current-backend 'test-even])
    (define-values (c by) (compile-program 4))
    (check-equal? by 'test-even))
  ;; per-operation fallback: the reference's implementation when the back end has none
  (register-implementation! 'test-ref 'test.op (lambda () 'ref))
  (register-implementation! 'test-even 'test.op2 (lambda () 'even))
  (check-equal? ((operation-for 'test-even 'test.op)) 'ref)
  (check-equal? ((operation-for 'test-even 'test.op2)) 'even)
  (check-false (operation-for 'test-even 'test.none)))
