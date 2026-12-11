#lang racket/base

;;; conformance/ir/lower.rkt — an element index lowered to check-programs (fhir/ir/checks;
;;; docs/core-ir.md phase 5, stages 1 and 2).
;;;
;;; What the walker (conformance/validate.rkt) works out again for every object and every value —
;;; an element's leaf and JSON keys, its cardinality, whether the base writes it as a list, which
;;; key of a choice names which type, which checks can say anything of a value of that type (a
;;; pattern the element has, a UCUM code a Quantity carries, a binding that is required) — depends
;;; only on the definition, so it is read once, here:
;;;   lower-object : Index path -> Program   (check-program path (check-object path Children))
;;;   lower-sites  : Index -> Program        (check-program root (check-sites Sites))
;;; Each value check is the walker's own rule, named; a check that can say nothing of any value of
;;; the element is left out (the rule would answer nothing). What a rule reads besides its
;;; arguments (the place the walk is at, the binding in force, the contained resources' ids, the
;;; root node, whether bindings are decided, whether codes are left to a profile) the back end
;;; leaves as the walker does: it runs the rules where the walker runs them.
;;; An invariant's expression is lowered by FHIRPath (fhirpath/ir `lowered`, verified there) and
;;; kept with the facts the walker reads from the constraint for its message.

(require racket/contract racket/list racket/string racket/lazy-require
         fhir/ir/ast fhir/ir/checks
         (only-in fhir/canonical canonical-url)
         (only-in (submod fhir/sd/element-index unchecked) child-elements index-by-id index-root)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (submod fhir/conformance/validate rules))

;; FHIRPath's own lowering is loaded when a program is asked to hold its expressions lowered: the
;; back ends run an invariant through FHIRPath's entry, which prepares it when it has earned it
(lazy-require [fhirpath/ir (lowered)])

(provide (contract-out
          [lower-object (-> any/c string? check-program?)]
          [lower-sites  (->* (any/c) (#:programs? boolean?) check-program?)]))

;; lower-object : Index path -> Program   the checks of an object at `path` of the index
(define (lower-object idx path)
  (check-program path (check-object path (for/list ([ce (in-list (child-elements idx path))]) (lower-child idx path ce)))))

;; lower-child : Index path ElementDef -> CheckChild
(define (lower-child idx path ce)
  (define facts (leaf-facts ce path))
  (define leaf (vector-ref facts 1))
  (define key (vector-ref facts 2))
  (define base (hash-ref ce 'base #f))
  (define base-max (let ([m (and (hash? base) (hash-ref base 'max #f))]) (and (string? m) m)))
  (define b (hash-ref ce 'binding #f))
  (define vs (and (hash? b) (let ([u (hash-ref b 'valueSet #f)]) (and (string? u) (canonical-url u)))))
  (define types (filter values (elem-type-codes ce)))
  (define choice? (choice-leaf? leaf))
  (define variants
    (cond
      [(not choice?) (list (lower-variant idx ce key (single-type-code ce) #f))]
      [else
       (define stem (substring leaf 0 (- (string-length leaf) 3)))
       (for/fold ([out '()] #:result (reverse out)) ([tc (in-list types)])
         (define k (string->symbol (string-append stem (capitalize tc))))
         (if (or (not (key-targets-leaf? leaf k)) (assq-key k out))
             out
             (cons (lower-variant idx ce k tc #t) out)))]))
  (check-child ce leaf key (vector-ref facts 3) (string-append path "." leaf)
               (vector-ref facts 4) (vector-ref facts 5) base-max
               variants
               (and choice? (null? types) (lower-variant idx ce #f #f #f))
               (and (pair? (element-slices idx ce)) (discriminator-paths ce) #t)
               vs))

;; assq-key : Symbol (listof CheckVariant) -> boolean
(define (assq-key k vs) (for/or ([v (in-list vs)]) (eq? (check-variant-key v) k)))

;; lower-variant : Index ElementDef key|#f type-code|#f boolean -> CheckVariant   what is asked of a
;; value of type `tc` under `key`: each of the walker's value rules that can say anything of it
(define (lower-variant idx ce key tc choice?)
  (define fp (fixed+pattern ce))
  (define lim (bounds-of ce))
  (define b (hash-ref ce 'binding #f))
  (define quantity? (and (member tc quantity-types) #t))
  (define values
    (append '(empty)
            (if (or (car fp) (cdr fp)) '(fixed-pattern) '())
            (if (or (car lim) (cdr lim)) '(range) '())
            (if (primitive-code? tc) '(primitive) '())
            (if quantity? '(ucum) '())
            (if (or quantity? (equal? tc "Coding")) '(unknown-code) '())
            (if (and (hash? b) (equal? (hash-ref b 'strength #f) "required")) '(binding) '())
            (if (and (equal? tc "Reference") (pair? (target-profiles ce))) '(reference-target) '())
            '(recurse)))
  (define id (hash-ref ce 'id #f))
  (check-variant key tc values
                 (and choice? key (string? id) (index-by-id idx (format "~a:~a" id key)) #t)
                 (and (datatype-profile-index ce) #t)))

;; lower-sites : Index [#:programs? Boolean] -> Program   the invariants the index's elements state,
;; by site; with #:programs? #f an invariant's Program is #f (the program a validation runs: nothing
;; there reads it), else its expression as FHIRPath lowers it (the program as a text shows it)
(define (lower-sites idx #:programs? [programs? #t])
  (define root (index-root idx))
  (check-program (if (hash? root) (hash-ref root 'path "") "")
                 (check-sites
                  (for/list ([st (in-list (invariant-sites idx))])
                    (check-site (site-path st) (site-rel st)
                                (for/list ([c (in-list (site-constraints st))]) (lower-invariant c programs?)))))))

;; lower-invariant : constraint Boolean -> CheckInvariant
(define (lower-invariant c programs?)
  (define p (constraint-plan c))
  (define program
    (and programs? (with-handlers ([exn:fail? (lambda (_) #f)]) (lowered (parse-fhirpath (cplan-expr p)) #f))))
  (check-invariant (cplan-key p) (cplan-expr p) (cplan-severity p) (cplan-guide? p) program c))

(module+ test
  (require rackunit (only-in fhir/sd/element-index make-element-index))
  (define snap
    (list (hasheq 'id "Obs" 'path "Obs" 'min 0 'max "*")
          (hasheq 'id "Obs.status" 'path "Obs.status" 'min 1 'max "1" 'base (hasheq 'max "1")
                  'type (list (hasheq 'code "code"))
                  'binding (hasheq 'strength "required" 'valueSet "http://x/vs|1"))
          (hasheq 'id "Obs.value[x]" 'path "Obs.value[x]" 'min 0 'max "1"
                  'type (list (hasheq 'code "Quantity") (hasheq 'code "string") (hasheq 'code "Reference"
                                                                                       'targetProfile '("http://x/P"))))
          (hasheq 'id "Obs.any[x]" 'path "Obs.any[x]" 'min 0 'max "1")
          (hasheq 'id "Obs.note" 'path "Obs.note" 'min 0 'max "*" 'patternString "x"
                  'constraint (list (hasheq 'key "n-1" 'severity "error" 'human "h" 'expression "exists()"
                                            'source "http://example.org/P")))))
  (define idx (make-element-index snap))
  (define prog (lower-object idx "Obs"))
  (check-equal? (verify-checks (check-program-checks prog)) '())
  (define kids (check-object-children (check-program-checks prog)))
  (define status (car kids))
  (check-equal? (check-child-binding status) "http://x/vs")
  (check-equal? (check-variant-values (car (check-child-variants status))) '(empty primitive binding recurse))
  (define value (cadr kids))
  (check-equal? (map check-variant-key (check-child-variants value)) '(valueQuantity valueString valueReference))
  (check-equal? (map check-variant-values (check-child-variants value))
                '((empty ucum unknown-code recurse) (empty primitive recurse) (empty reference-target recurse)))
  (check-false (check-child-any value))
  (check-equal? (check-variant-values (check-child-any (caddr kids))) '(empty recurse))
  (check-equal? (check-variant-values (car (check-child-variants (cadddr kids)))) '(empty fixed-pattern recurse))
  (define sites (lower-sites idx))
  (check-equal? (verify-checks (check-program-checks sites)) '())
  (define inv (car (check-site-invariants (car (check-sites-sites (check-program-checks sites))))))
  (check-equal? (list (check-invariant-key inv) (check-invariant-severity inv) (check-invariant-guide? inv)) '("n-1" "error" #t))
  (check-true (expr-program? (check-invariant-program inv))))
