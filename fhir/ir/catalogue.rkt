#lang racket/base

;;; ir/catalogue.rkt — the catalogue of operations an IR program may call (docs/core-ir.md 3.4).
;;;
;;; The catalogue is DATA: an entry per operation, registered by the language that owns it when its
;;; IR module loads. Implementations are NOT in the entry: each back end registers its own against
;;; the entry's id (`register-implementation!`), as operations register against fhir/operation, so
;;; one catalogue serves an interpreter, closures and generated code alike. An implementation is a
;;; procedure of values, independent of how a back end represents code.
;;;
;;; An OpEntry is (op-entry id min max lazy? signature effects spec owner traits):
;;;   id        : Symbol                   fp.where, fp.op.+, cql.Add, rt.member-of
;;;   min, max  : Natural, Natural | +inf.0   how many operands an ir-call of it takes
;;;   lazy?     : Boolean                  #t: called by ir-lazy-call (it decides what to evaluate)
;;;   signature : Type | (listof Type)     argument and result types ('Any while not stated)
;;;   effects   : (listof Effect)          Effect: 'pure 'clock 'data 'terminology 'trace 'binds
;;;                                        'may-raise ('binds: it defines a name in the environment's
;;;                                        scope, so a second call in that scope may answer otherwise)
;;;   spec      : String                   where the specification defines it
;;;   owner     : Symbol                   the package whose implementation is the reference
;;;   traits    : Traits                   what passes may rely on (below)
;;; What a pass may do with a call is read from its effects and traits: nothing marked clock, data,
;;; terminology or trace is computed ahead, and only what is pure and cannot raise may be skipped
;;; or reordered (the error rule: ir/ast).
;;;
;;; A Traits is (traits propagates cardinality raises order-sensitive? monoid):
;;;   propagates  : 'none | (propagation Kind (Index …))   Kind 'empty | 'null: an empty (null)
;;;                 operand at one of these positions gives an empty (null) result and raises
;;;                 nothing, whatever the other operands are, PROVIDED each holds no more items
;;;                 than its cardinality allows (an operand said 'one or 'opt holds at most one:
;;;                 `{} + (1 | 2)` may still raise). The operands are evaluated as usual: only
;;;                 the call is what may be replaced by empty
;;;   cardinality : 'unstated | (cardinality (Card …) Card)  per operand, then the result
;;;                 Card is (card Count OnViolation): Count 'one | 'opt | 'many; OnViolation
;;;                 'raise | 'empty | 'none (what happens when an operand holds more than it may:
;;;                 'raise — it raises, when the other operands hold one item each; 'none — no
;;;                 claim). (card 'many 'none) says nothing; a result 'one or 'opt holds at most
;;;                 one item
;;;   raises      : (listof String)        the causes of may-raise (none when it cannot)
;;;   order-sensitive? : Boolean           the result depends on the order of an operand's items
;;;   monoid      : #f | (monoid Combine Unit Absorbing Commutative?)   for a fold: Combine an
;;;                 OpId, Unit and Absorbing values (#f when it has none)

(require racket/contract racket/list)

(provide (struct-out op-entry) (struct-out traits) (struct-out propagation) (struct-out cardinality)
         (struct-out card) (struct-out monoid)
         effects no-traits
         (contract-out
          [make-op-entry      (->* (symbol?)
                                   (#:min exact-nonnegative-integer? #:max (or/c exact-nonnegative-integer? +inf.0)
                                    #:lazy? boolean? #:signature any/c #:effects (listof symbol?)
                                    #:spec string? #:owner symbol? #:traits traits?)
                                   op-entry?)]
          [register-op-entry! (-> op-entry? void?)]
          [op-entry-named     (-> symbol? (or/c #f op-entry?))]
          [op-entries         (-> (listof op-entry?))]
          [op-arity-ok?       (-> op-entry? exact-nonnegative-integer? boolean?)]
          [computable-ahead?  (-> op-entry? boolean?)]
          [propagates-empty?  (-> op-entry? exact-nonnegative-integer? boolean?)]
          [register-implementation! (-> symbol? symbol? procedure? void?)]
          [implementation     (-> symbol? symbol? (or/c #f procedure?))]
          [implemented-ops    (-> symbol? (listof symbol?))]))

;; effects : the effect names an entry may state
(define effects '(pure clock data terminology trace binds may-raise))

(struct propagation (kind positions) #:prefab)
(struct card (count on-violation) #:prefab)
(struct cardinality (operands result) #:prefab)
(struct monoid (combine unit absorbing commutative?) #:prefab)
(struct traits (propagates cardinality raises order-sensitive? monoid) #:prefab)
;; no-traits : the traits of an entry that states none
(define no-traits (traits 'none 'unstated '() #f #f))

(struct op-entry (id min max lazy? signature effects spec owner traits) #:transparent
  #:guard (lambda (id mn mx lazy? sig fx spec owner tr name)
            (unless (and (list? fx) (andmap (lambda (f) (memq f effects)) fx))
              (raise-arguments-error 'op-entry "an effect is one of pure clock data terminology trace binds may-raise"
                                     "effects" fx))
            ;; the causes of may-raise are said exactly when it may raise
            (unless (eq? (and (memq 'may-raise fx) #t) (pair? (traits-raises tr)))
              (raise-arguments-error 'op-entry "an entry that may raise says why, and only such an entry"
                                     "id" id "effects" fx "raises" (traits-raises tr)))
            (values id mn mx lazy? sig fx spec owner tr)))

;; make-op-entry : Symbol #:… -> OpEntry   an entry with the defaults of an eager, pure operation
(define (make-op-entry id #:min [mn 0] #:max [mx mn] #:lazy? [lazy? #f] #:signature [sig 'Any]
                       #:effects [fx '(pure)] #:spec [spec ""] #:owner [owner 'unknown] #:traits [tr no-traits])
  (op-entry id mn mx lazy? sig fx spec owner tr))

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
  (and (not (for/or ([f (in-list '(clock data terminology trace binds may-raise))]) (memq f (op-entry-effects e))))
       #t))

;; propagates-empty? : OpEntry Nat -> Boolean   does an empty operand at position i give an empty
;; result, raising nothing?
(define (propagates-empty? e i)
  (define p (traits-propagates (op-entry-traits e)))
  (and (propagation? p) (eq? (propagation-kind p) 'empty) (memv i (propagation-positions p)) #t))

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
  (define first-traits (traits (propagation 'empty '(0)) (cardinality (list (card 'many 'none)) (card 'opt 'none))
                               '() #t #f))
  (define e (make-op-entry 'test.first #:min 1 #:max 1 #:spec "first()" #:owner 'tests #:traits first-traits))
  (register-op-entry! e)
  (register-op-entry! e)                                     ; the same entry again: no change
  (check-equal? (op-entry-named 'test.first) e)
  (check-false (op-entry-named 'test.nothing))
  (check-exn #rx"registered already"
             (lambda () (register-op-entry! (make-op-entry 'test.first #:min 1 #:max 3 #:owner 'other))))
  (check-exn #rx"an effect is one of" (lambda () (make-op-entry 'test.bad #:effects '(io))))
  (check-exn #rx"says why" (lambda () (make-op-entry 'test.bad #:effects '(may-raise))))
  (check-exn #rx"says why" (lambda () (make-op-entry 'test.bad #:traits (traits 'none 'unstated '("x") #f #f))))
  (check-true (op-arity-ok? e 1))
  (check-false (op-arity-ok? e 2))
  (check-true (op-arity-ok? (make-op-entry 'test.v #:min 1 #:max +inf.0) 40))
  (check-true (computable-ahead? e))
  (check-false (computable-ahead? (make-op-entry 'test.now #:effects '(clock))))
  (check-false (computable-ahead? (make-op-entry 'test.define #:effects '(binds))))
  (check-true (propagates-empty? e 0))
  (check-false (propagates-empty? e 1))
  (check-false (propagates-empty? (make-op-entry 'test.count #:min 1 #:max 1) 0))
  (check-not-false (memq e (op-entries)))
  (register-implementation! 'test-backend 'test.first car)
  (check-equal? ((implementation 'test-backend 'test.first) '(1 2)) 1)
  (check-false (implementation 'test-backend 'test.sub))
  (check-false (implementation 'no-backend 'test.first))
  (check-equal? (implemented-ops 'test-backend) '(test.first)))
