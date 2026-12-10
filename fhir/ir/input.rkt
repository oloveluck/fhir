#lang racket/base

;;; ir/input.rkt — what a back end reads data through: the Input protocol.
;;;
;;; No IR form and no catalogue entry names a hash table, a jsexpr or the foundation's `fhir`
;;; node: navigation (ir-nav's Steps), and what an operation asks of an item, go through an
;;; InputProtocol, so a back end over raw JSON bytes, or a native one, supplies its own and the IR
;;; does not change. A language registers the protocol of the data it reads (fhirpath: typed
;;; nodes, `fhir-node`).
;;;
;;; An InputProtocol is (input-protocol name field items primitive-value sibling resource-type step):
;;;   field          : Item Key -> Value | absent       the value an item holds under a key
;;;   items          : Value -> (listof Item)           a held value as items (a list's, or one)
;;;   primitive-value: Item -> Any | absent             a primitive's value
;;;   sibling        : Item Key -> Value | absent       a primitive element's `_key` sibling (its
;;;                                                     id and extensions), as the item holds it
;;;   resource-type  : Item -> Symbol | #f              the item's resourceType, when it is a resource
;;;   step           : Step -> (Coll -> Coll)           a navigation procedure for one ir Step, made
;;;                                                     ONCE when a program is compiled (a staged back
;;;                                                     end asks it then, never per item)
;;; A Coll is a list of Items. `absent` is the one value that says "not there".

(require racket/contract "ast.rkt")

(provide (struct-out input-protocol) absent absent?
         (contract-out
          [register-input-protocol! (-> input-protocol? void?)]
          [input-protocol-named     (-> symbol? (or/c #f input-protocol?))]))

(struct input-protocol (name field items primitive-value sibling resource-type step))

;; absent : the value of a key an item does not hold
(define absent (string->uninterned-symbol "absent"))
(define (absent? v) (eq? v absent))

;; PROTOCOLS : (hasheq Symbol -> InputProtocol)
(define PROTOCOLS (make-hasheq))
;; register-input-protocol! : InputProtocol -> Void
(define (register-input-protocol! p) (hash-set! PROTOCOLS (input-protocol-name p) p))
;; input-protocol-named : Symbol -> InputProtocol | #f
(define (input-protocol-named name) (hash-ref PROTOCOLS name #f))

(module+ test
  (require rackunit racket/list)
  ;; a toy protocol over immutable hashes: a field is a key, a list holds items
  (define (field item key) (if (hash? item) (hash-ref item key absent) absent))
  (define (items v) (if (list? v) v (list v)))
  (define toy
    (input-protocol 'test-hash field items
                    (lambda (x) (if (hash? x) absent x))
                    (lambda (x key) (field x (string->symbol (format "_~a" key))))
                    (lambda (x) (and (hash? x) (let ([t (hash-ref x 'resourceType #f)]) (and t (string->symbol t)))))
                    (lambda (step)
                      (define key (step-dyn-name step))
                      (lambda (coll) (append-map (lambda (x) (let ([v (field x key)]) (if (absent? v) '() (items v)))) coll)))))
  (register-input-protocol! toy)
  (check-eq? (input-protocol-named 'test-hash) toy)
  (define nav ((input-protocol-step toy) (step-dyn 'given)))
  (check-equal? (nav (list (hasheq 'given '("a" "b")) (hasheq 'family "x") (hasheq 'given "c"))) '("a" "b" "c"))
  (check-true (absent? ((input-protocol-field toy) (hasheq) 'x)))
  (check-equal? ((input-protocol-resource-type toy) (hasheq 'resourceType "Patient")) 'Patient)
  (check-false (input-protocol-named 'test-none)))
