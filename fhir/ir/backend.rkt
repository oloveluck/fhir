#lang racket/base

;;; ir/backend.rkt — the back-end interface (docs/core-ir.md section 4).
;;;
;;; A Backend is (backend name supports? compile):
;;;   name      : Symbol                    'ir-tree | 'ir-closure | 'chez | …
;;;   supports? : Program -> Boolean        every form and OpId it uses is implemented here
;;;   compile   : Program -> Compiled       never raises: what would fail does so when it runs
;;; A Compiled is (compiled run bytes):
;;;   run   : Procedure                     its arguments are the program's language's input (for a
;;;                                         FHIRPath expr-program: the focus collection and the
;;;                                         evaluation environment) and it answers its output
;;;   bytes : Bytes | #f                    a portable form, for back ends that have one
;;;
;;; Back ends are registered by name. One may be registered as the REFERENCE: a program another
;;; back end does not support is compiled by the reference instead (`compile-program`).
;;; `current-backend` names the back end in force; FHIR_BACKEND sets it for a process.

(require racket/contract)

(provide (struct-out backend) (struct-out compiled)
         (contract-out
          [register-backend!  (->* (backend?) (#:reference? boolean?) void?)]
          [backend-named      (-> symbol? (or/c #f backend?))]
          [backend-names      (-> (listof symbol?))]
          [reference-backend  (-> (or/c #f backend?))]
          [current-backend    (parameter/c (or/c #f symbol?))]
          [compile-program    (->* (any/c) ((or/c symbol? backend?)) (values compiled? symbol?))]))

(struct backend (name supports? compile))
(struct compiled (run bytes))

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

;; current-backend : (parameter Symbol | #f)   FHIR_BACKEND, else #f (the language's default)
(define current-backend
  (make-parameter (let ([v (getenv "FHIR_BACKEND")]) (and v (not (equal? v "")) (string->symbol v)))))

;; compile-program : Program [Symbol | Backend] -> (values Compiled Symbol)
;; the program compiled by the back end asked for (default: current-backend, else the reference),
;; or by the reference when that back end does not support it; also says which compiled it
(define (compile-program program [which (or (current-backend) reference-name)])
  (define asked (cond [(backend? which) which]
                      [(backend-named which)]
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
  ;; two toy back ends over a toy program (a number to add): the reference supports every program,
  ;; the other only even ones
  (define ref (backend 'test-ref (lambda (p) #t) (lambda (p) (compiled (lambda (x) (+ x p)) #f))))
  (define even (backend 'test-even even? (lambda (p) (compiled (lambda (x) (+ p x)) (bytes p)))))
  (register-backend! ref #:reference? #t)
  (register-backend! even)
  (check-eq? (backend-named 'test-even) even)
  (check-false (backend-named 'test-none))
  (check-equal? (reference-backend) ref)
  (define-values (c2 by2) (compile-program 2 'test-even))
  (check-equal? ((compiled-run c2) 1) 3)
  (check-equal? by2 'test-even)
  (check-equal? (compiled-bytes c2) (bytes 2))
  ;; the fallback rule: a program a back end does not support runs on the reference
  (define-values (c3 by3) (compile-program 3 'test-even))
  (check-equal? ((compiled-run c3) 1) 4)
  (check-equal? by3 'test-ref)
  (check-exn #rx"no back end of this name" (lambda () (compile-program 1 'test-none)))
  (parameterize ([current-backend 'test-even])
    (define-values (c by) (compile-program 4))
    (check-equal? by 'test-even)))
