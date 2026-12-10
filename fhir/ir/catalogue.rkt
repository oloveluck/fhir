#lang racket/base

;;; ir/catalogue.rkt — the catalogue of operations an IR program may call (docs/core-ir.md 3.4).
;;;
;;; The catalogue is DATA: an entry per operation, registered by the language that owns it when its
;;; IR module loads. Implementations are NOT in the entry: each back end registers its own against
;;; the entry's id (`register-implementation!`), as operations register against fhir/operation, so
;;; one catalogue serves an interpreter, closures and generated code alike.
;;;
;;; An OpEntry is (op-entry id min max lazy? signature effects spec owner):
;;;   id        : Symbol                   fp.where, fp.op.+, cql.Add, rt.member-of
;;;   min, max  : Natural, Natural | +inf.0   how many operands an ir-call of it takes
;;;   lazy?     : Boolean                  #t: called by ir-lazy-call (it decides what to evaluate)
;;;   signature : Type | (listof Type)     argument and result types ('Any while not stated)
;;;   effects   : (listof Effect)          Effect: 'pure 'clock 'data 'terminology 'trace 'may-raise
;;;   spec      : String                   where the specification defines it
;;;   owner     : Symbol                   the package whose implementation is the reference
;;; What a pass may do with a call is read from its effects: nothing marked clock, data or
;;; terminology is computed ahead.

(require racket/contract racket/list)

(provide (struct-out op-entry)
         effects
         (contract-out
          [register-op-entry! (-> op-entry? void?)]
          [op-entry-named     (-> symbol? (or/c #f op-entry?))]
          [op-entries         (-> (listof op-entry?))]
          [op-arity-ok?       (-> op-entry? exact-nonnegative-integer? boolean?)]
          [computable-ahead?  (-> op-entry? boolean?)]
          [register-implementation! (-> symbol? symbol? procedure? void?)]
          [implementation     (-> symbol? symbol? (or/c #f procedure?))]
          [implemented-ops    (-> symbol? (listof symbol?))]))

;; effects : the effect names an entry may state
(define effects '(pure clock data terminology trace may-raise))

(struct op-entry (id min max lazy? signature effects spec owner) #:transparent
  #:guard (lambda (id mn mx lazy? sig fx spec owner name)
            (unless (and (list? fx) (andmap (lambda (f) (memq f effects)) fx))
              (raise-arguments-error 'op-entry "an effect is one of pure clock data terminology trace may-raise"
                                     "effects" fx))
            (values id mn mx lazy? sig fx spec owner)))

;; ENTRIES : (hasheq Symbol -> OpEntry)
(define ENTRIES (make-hasheq))

;; op-entry-named : Symbol -> OpEntry | #f   the registered entry of an id
(define (op-entry-named id) (hash-ref ENTRIES id #f))

;; register-op-entry! : OpEntry -> Void   an entry registered again with the same content is no
;; change; another entry under a registered id is an error naming both owners
(define (register-op-entry! e)
  (define old (hash-ref ENTRIES (op-entry-id e) #f))
  (cond [(not old) (hash-set! ENTRIES (op-entry-id e) e)]
        [(equal? old e) (void)]
        [else (raise-arguments-error 'register-op-entry! "an operation of this id is registered already"
                                     "id" (op-entry-id e) "registered by" (op-entry-owner old)
                                     "now by" (op-entry-owner e))]))

;; op-entries : -> (listof OpEntry)   every entry, by id
(define (op-entries)
  (sort (hash-values ENTRIES) symbol<? #:key op-entry-id))

;; op-arity-ok? : OpEntry Nat -> Boolean   may a call of it take n operands?
(define (op-arity-ok? e n) (<= (op-entry-min e) n (op-entry-max e)))

;; computable-ahead? : OpEntry -> Boolean   may a pass compute a call of it before it runs?
(define (computable-ahead? e)
  (not (for/or ([f (in-list '(clock data terminology trace))]) (memq f (op-entry-effects e)))))

;; ---- implementations, per back end ------------------------------------------------------------
;; IMPLEMENTATIONS : (hasheq Symbol -> (hasheq Symbol -> Procedure))   back end -> op id -> procedure
(define IMPLEMENTATIONS (make-hasheq))

;; register-implementation! : Symbol Symbol Procedure -> Void   back end `backend` implements `op`
(define (register-implementation! backend op proc)
  (hash-set! (hash-ref! IMPLEMENTATIONS backend make-hasheq) op proc))

;; implementation : Symbol Symbol -> Procedure | #f
(define (implementation backend op)
  (define table (hash-ref IMPLEMENTATIONS backend #f))
  (and table (hash-ref table op #f)))

;; implemented-ops : Symbol -> (listof Symbol)   the ids a back end implements, sorted
(define (implemented-ops backend)
  (sort (hash-keys (hash-ref IMPLEMENTATIONS backend (hasheq))) symbol<?))

(module+ test
  (require rackunit)
  (define e (op-entry 'test.add 2 2 #f 'Any '(pure) "arithmetic" 'tests))
  (register-op-entry! e)
  (register-op-entry! e)                                     ; the same entry again: no change
  (check-equal? (op-entry-named 'test.add) e)
  (check-false (op-entry-named 'test.nothing))
  (check-exn #rx"registered already"
             (lambda () (register-op-entry! (op-entry 'test.add 1 3 #f 'Any '(pure) "x" 'other))))
  (check-exn #rx"an effect is one of" (lambda () (op-entry 'test.bad 0 0 #f 'Any '(io) "x" 'tests)))
  (check-true (op-arity-ok? e 2))
  (check-false (op-arity-ok? e 3))
  (check-true (op-arity-ok? (op-entry 'test.v 1 +inf.0 #f 'Any '(pure) "x" 'tests) 40))
  (check-true (computable-ahead? e))
  (check-false (computable-ahead? (op-entry 'test.now 0 0 #f 'Any '(clock) "x" 'tests)))
  (check-not-false (memq e (op-entries)))
  (register-implementation! 'test-backend 'test.add +)
  (check-equal? ((implementation 'test-backend 'test.add) 1 2) 3)
  (check-false (implementation 'test-backend 'test.sub))
  (check-false (implementation 'no-backend 'test.add))
  (check-equal? (implemented-ops 'test-backend) '(test.add)))
