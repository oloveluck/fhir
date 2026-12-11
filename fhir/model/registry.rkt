#lang racket/base

;;; registry.rkt — spec-linking: every FHIR type knows the spec that defines it.
;;;
;;; Two coordinated layers, both backed by one `fhir-spec` record:
;;;   1. prop:fhir-spec — a struct-type property, so any *value* can answer
;;;      "what spec defines me?" at zero per-instance cost.
;;;   2. registry      — runtime hashes (name -> entry) that the serializer, parser, and the
;;;      future FHIRPath / capability / IG langs read.
;;;
;;; Three registries share the `fhir-spec` vocabulary: primitives (name -> ctor/pred),
;;; information-model types (name -> type-schema + ctor/pred), and elements (path -> spec).

(require racket/contract/base
         (only-in "schema.rkt" type-schema?)
         (only-in "binding.rkt" pin-binding-expansions! unpin-binding-expansions!))

(provide (struct-out fhir-spec)
         prop:fhir-spec fhir-spec-property? value->fhir-spec
         (struct-out type-info)
         (contract-out
          ;; primitives
          [register-primitive! (->* (symbol? fhir-spec?)
                                    (#:predicate (or/c #f procedure?)
                                     #:constructor (or/c #f procedure?)
                                     #:absent-constructor (or/c #f procedure?))
                                    void?)]
          [spec-of        (-> symbol? (or/c #f fhir-spec?))]
          [predicate-of   (-> symbol? (or/c #f procedure?))]
          [constructor-of (-> symbol? (or/c #f procedure?))]
          [absent-constructor-of (-> symbol? (or/c #f procedure?))]
          [primitive-name? (-> symbol? boolean?)]
          [all-specs      (-> (listof fhir-spec?))]
          [registered-names (-> (listof symbol?))]
          ;; elements (path -> spec)
          [register-element! (-> string? fhir-spec? void?)]
          [element-spec-of   (-> string? (or/c #f fhir-spec?))]
          [all-element-specs (-> (listof fhir-spec?))]
          [registered-element-paths (-> (listof string?))]
          ;; information-model types (abstract types, datatypes, resources)
          [register-type! (->* (symbol? fhir-spec?)
                               (#:schema (or/c #f type-schema?) #:predicate (or/c #f procedure?)
                                #:constructor (or/c #f procedure?))
                               void?)]
          [type-spec-of        (-> symbol? (or/c #f fhir-spec?))]
          [type-schema-of      (-> symbol? (or/c #f type-schema?))]
          [type-predicate-of   (-> symbol? (or/c #f procedure?))]
          [type-constructor-of (-> symbol? (or/c #f procedure?))]
          [type-registered?    (-> symbol? boolean?)]
          ;; a number that changes whenever a type is registered: what a cache of facts derived
          ;; from the registry (a type's ancestors, a path's static check) is valid for
          [type-registry-generation (-> exact-nonnegative-integer?)]
          [pin-registered-types! (-> void?)]
          [unpin-registered-types! (-> void?)]
          [all-types           (-> (listof symbol?))]))
;; (submod fhir/model/registry unchecked): the generation without its contract, for a cache that
;; asks it at every use (a FHIRPath evaluation asks several times: the wrapper was 15 ns of a 200 ns
;; evaluation; fhirpath's EXPERIMENTS.md)
(module+ unchecked (provide type-registry-generation constructor-of absent-constructor-of type-registered? type-schema-of))

;; constraint is the validation evidence: a regexp, a (cons lo hi) range, 'parsed, or 'abstract/'type.
(struct fhir-spec (name url constraint) #:transparent)

;; Struct-type property: attach a fhir-spec to a struct *type* so its instances carry their link.
(define-values (prop:fhir-spec fhir-spec-property? prop-ref)
  (make-struct-type-property 'fhir-spec))

;; Read the fhir-spec off any value that carries the property (or #f).
(define (value->fhir-spec v)
  (and (fhir-spec-property? v) (prop-ref v)))

;; ── primitive registry: name -> prim-info ────────────────────────────────────────────────────
;; A PrimInfo is (prim-info fhir-spec pred|#f ctor|#f absent-ctor|#f) — the named sibling of
;; type-info below; one record shape per registry, never a bare vector.
(struct prim-info (spec predicate constructor absent-constructor) #:transparent)

(define registry (make-hasheq))

(define (register-primitive! name spec #:predicate [pred #f] #:constructor [ctor #f]
                             #:absent-constructor [ac #f])
  (hash-set! registry name (prim-info spec pred ctor ac))
  (void))

(define (entry name) (hash-ref registry name #f))
(define (spec-of name)        (let ([e (entry name)]) (and e (prim-info-spec e))))
(define (predicate-of name)   (let ([e (entry name)]) (and e (prim-info-predicate e))))
(define (constructor-of name) (let ([e (entry name)]) (and e (prim-info-constructor e))))
(define (absent-constructor-of name) (let ([e (entry name)]) (and e (prim-info-absent-constructor e))))
(define (primitive-name? name) (and (entry name) #t))
(define (all-specs) (for/list ([e (in-hash-values registry)]) (prim-info-spec e)))
(define (registered-names) (hash-keys registry))

;; ── element registry: ElementDefinition path (e.g. "Patient.name") -> fhir-spec ──────────────
(define element-registry (make-hash))

(define (register-element! path spec) (hash-set! element-registry path spec) (void))
(define (element-spec-of path) (hash-ref element-registry path #f))
(define (all-element-specs) (hash-values element-registry))
(define (registered-element-paths) (hash-keys element-registry))

;; ── type registry: information-model type name (symbol) -> type-info ─────────────────────────
(struct type-info (spec schema predicate constructor) #:transparent)

(define type-registry (make-hasheq))

;; One process may load two towers (a workspace's R4, and the R6 a ViewDefinition model is built
;; over): types are registered by NAME, so the later tower replaced the earlier's Provenance,
;; Observation … and R4 data was read with R6 types (`Provenance.reason`, an R4 element, vanished
;; from a view). `pin-registered-types!` makes the types registered now win: a later registration
;; of a pinned name is ignored, a new name (ViewDefinition) is added. A workspace pins its own tower.
(define pinned (make-hasheq))
(define generation 0)
(define (type-registry-generation) generation)
(define (register-type! name spec #:schema [schema #f] #:predicate [pred #f] #:constructor [ctor #f])
  (unless (hash-ref pinned name #f)
    (set! generation (add1 generation))
    (hash-set! type-registry name (type-info spec schema pred ctor)))
  (void))
;; pin-registered-types! : -> void   the types registered now are kept against later registrations,
;; and with them the codes of the value sets their towers registered (binding.rkt: a value set's
;; url is the same in every version, so the later tower's codes replaced the earlier's too).
;; A logical model's type is never pinned: it is a user's definition, not a tower's, and the next
;; definition of its name must replace it. (A process that pins at every project it opens — the
;; workspace hub — had pinned the first project's logical models: a model defined again, or
;; another project's model of the same name, was read by the first definition for good.)
(define (pin-registered-types!)
  (for ([(k info) (in-hash type-registry)] #:unless (logical-model? info)) (hash-set! pinned k #t))
  (pin-binding-expansions!))
;; logical-model? : type-info -> boolean   registered by fhir/sd/logical (its spec says so)
(define (logical-model? info)
  (let ([spec (type-info-spec info)]) (and (fhir-spec? spec) (eq? (fhir-spec-constraint spec) 'logical))))
;; unpin-registered-types! : -> void   later registrations replace again (before loading another tower)
(define (unpin-registered-types!)
  (hash-clear! pinned)
  (unpin-binding-expansions!))

(define (type-entry name) (hash-ref type-registry name #f))
(define (type-spec-of name)        (let ([e (type-entry name)]) (and e (type-info-spec e))))
(define (type-schema-of name)      (let ([e (type-entry name)]) (and e (type-info-schema e))))
(define (type-predicate-of name)   (let ([e (type-entry name)]) (and e (type-info-predicate e))))
(define (type-constructor-of name) (let ([e (type-entry name)]) (and e (type-info-constructor e))))
(define (type-registered? name) (and (type-entry name) #t))
(define (all-types) (hash-keys type-registry))

;; ── living examples ──────────────────────────────────────────────────────────────────────────
(module+ test
  (require rackunit)
  ;; a pin keeps a tower's type against a later registration, and never a logical model's
  (register-type! 'PinnedDemo (fhir-spec 'PinnedDemo "https://example.org/PinnedDemo" 'resource))
  (register-type! 'LogicalDemo (fhir-spec 'LogicalDemo "https://example.org/one" 'logical))
  (pin-registered-types!)
  (register-type! 'PinnedDemo (fhir-spec 'PinnedDemo "https://example.org/other" 'resource))
  (register-type! 'LogicalDemo (fhir-spec 'LogicalDemo "https://example.org/two" 'logical))
  (check-equal? (fhir-spec-url (type-spec-of 'PinnedDemo)) "https://example.org/PinnedDemo")
  (check-equal? (fhir-spec-url (type-spec-of 'LogicalDemo)) "https://example.org/two")
  (pin-registered-types!)                           ; pinning again does not pin the model either
  (register-type! 'LogicalDemo (fhir-spec 'LogicalDemo "https://example.org/three" 'logical))
  (check-equal? (fhir-spec-url (type-spec-of 'LogicalDemo)) "https://example.org/three")
  (unpin-registered-types!)
  (define spec (fhir-spec 'demoPrim "https://example.org/demo" 'parsed))
  ;; primitive registry round-trip: register, then every accessor answers
  (register-primitive! 'demoPrim spec #:predicate number? #:constructor add1)
  (check-equal? (spec-of 'demoPrim) spec)
  (check-eq? (predicate-of 'demoPrim) number?)
  (check-eq? (constructor-of 'demoPrim) add1)
  (check-false (absent-constructor-of 'demoPrim))
  (check-true (primitive-name? 'demoPrim))
  (check-false (primitive-name? 'nope))
  (check-true (and (member spec (all-specs)) #t))
  ;; type registry round-trip
  (register-type! 'DemoType (fhir-spec 'DemoType "https://example.org/DemoType" 'type)
                  #:predicate list?)
  (check-true (type-registered? 'DemoType))
  (check-eq? (type-predicate-of 'DemoType) list?)
  (check-false (type-schema-of 'DemoType))
  (check-false (type-registered? 'NoSuchType))
  ;; element registry round-trip
  (register-element! "DemoType.field" spec)
  (check-equal? (element-spec-of "DemoType.field") spec)
  (check-false (element-spec-of "DemoType.other")))
