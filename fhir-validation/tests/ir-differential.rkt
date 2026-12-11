#lang racket/base

;;; ir-differential.rkt — the validator's two routes held to each other (docs/core-ir.md phase 5).
;;;
;;; The walker (conformance/validate.rkt) is the reference. The Core IR route (conformance/ir/)
;;; must give, for every resource, the SAME issue list: every issue's severity, code, definition
;;; path, message and instance location, in the same order. An Outcome is what a validation
;;; answered: the list of Issues (a transparent struct: compared whole with equal?), or
;;; (list 'raised message) when it raised.
;;;
;;; Arms: 'walker, 'ir (the staged back end), 'ir-tree (the reference back end). A Case is
;;; (case name packages json): a resource validated as `validate-issues` validates it, with these
;;; packages in context.
;;; One kind of difference is named, and is the walker's (the foundation's) and not the route's:
;;; 'lenient-read-raises — the walker reads the whole typed resource to find the datatypes'
;;; values (`node-children`), and the foundation's lenient read RAISES on a date, dateTime or
;;; instant given as a JSON number (`parse-t-datetime: contract violation`: a lenient read should
;;; never raise); the IR route reads only the elements that may hold a complex value, so it never
;;; reads that primitive and answers the issue the walk says of it ("dateTime must be a JSON
;;; string, not a number"). `difference-class` names it; any other difference is a fault.
;;; `single-changes` makes copies of a resource that each differ from it in ONE way (an element
;;; removed, a code or its system changed, a list entry doubled, a value that is no value, an
;;; element the type lacks), as fhir-examples' V-profile makes its cases.

(require racket/contract racket/list
         (only-in fhir/sd/sd-index current-sd-packages)
         (only-in fhir/conformance/validate validate-issues)
         (only-in (submod fhir/conformance/validate rules) current-validate-engine)
         (only-in fhir/conformance/ir/run current-check-backend))

(provide (struct-out case)
         arms
         (contract-out
          [outcome-of     (-> symbol? case? any/c)]
          [differences    (->* ((listof case?)) ((listof symbol?)) (listof (list/c case? symbol? any/c any/c)))]
          [single-changes (->* (hash?) (#:limit exact-nonnegative-integer?) (listof hash?))]
          [difference-class (-> (list/c case? symbol? any/c any/c) (or/c #f symbol?))]))

(struct case (name packages json) #:transparent)

;; arms : (listof Symbol)
(define arms '(walker ir ir-tree))

;; outcome-of : Arm Case -> Outcome
(define (outcome-of arm c)
  (parameterize ([current-sd-packages (case-packages c)]
                 [current-validate-engine (if (eq? arm 'walker) 'walker 'ir)]
                 [current-check-backend (if (eq? arm 'ir-tree) 'tree 'closure)])
    (with-handlers ([exn:fail? (lambda (e) (list 'raised (exn-message e)))])
      (validate-issues (case-json c)))))

;; differences : (listof Case) [(listof Arm)] -> (listof (list Case Arm Outcome Outcome))   each case
;; whose outcome under an arm is not the walker's: the case, the arm, the walker's, the arm's
(define (differences cases [others '(ir ir-tree)])
  (for*/list ([c (in-list cases)]
              [ref (in-value (outcome-of 'walker c))]
              [arm (in-list others)]
              [o (in-value (outcome-of arm c))]
              #:unless (equal? ref o))
    (list c arm ref o)))

;; difference-class : Difference -> Symbol | #f   the named kind of a difference, #f for none
(define (difference-class d)
  (define ref (caddr d))
  (define o (cadddr d))
  (and (pair? ref) (eq? (car ref) 'raised)
       (regexp-match? #rx"^parse-[a-z-]+: contract violation" (cadr ref))
       (list? o) (andmap (lambda (i) (not (and (pair? i) (eq? (car i) 'raised)))) o)
       'lenient-read-raises))

;; ---- single changes ---------------------------------------------------------------------------
;; single-changes : jsexpr [#:limit n] -> (listof jsexpr)   copies of a resource, each with one
;; change, at most `limit` (spread over the resource: every k-th of all there are)
(define (single-changes json #:limit [limit 200])
  (define all (changes-of json))
  (define n (length all))
  (if (<= n limit)
      all
      (for/list ([c (in-list all)] [i (in-naturals)] #:when (zero? (modulo i (ceiling (/ n limit))))) c)))

;; changes-of : jsexpr -> (listof jsexpr)   every single change, depth first
(define (changes-of v)
  (cond
    [(hash? v)
     (append
      (list (hash-set v 'notAnElement "x"))
      (for*/list ([(k x) (in-hash v)] #:unless (eq? k 'resourceType)
                  [changed (in-list (append (list 'removed) (value-changes k x) (changes-of x)))])
        (if (eq? changed 'removed) (hash-remove v k) (hash-set v k changed))))]
    [(list? v)
     (append
      (if (pair? v) (list (append v (list (car v)))) '())
      (for*/list ([(x i) (in-indexed v)] [changed (in-list (changes-of x))])
        (append (take v i) (list changed) (drop v (add1 i)))))]
    [else '()]))

;; value-changes : key jsexpr -> (listof jsexpr)   one value put in another's place
(define (value-changes k x)
  (cond
    [(eq? k 'code) (list "zz-no-such-code")]
    [(eq? k 'system) (list "http://example.org/no-such-system")]
    [(string? x) (list 7 (string-append x " x"))]
    [(number? x) (list "x")]
    [(boolean? x) (list "true")]
    [else '()]))

(module+ test
  (require rackunit)
  (define r (hasheq 'resourceType "Patient" 'gender "male" 'name (list (hasheq 'family "F"))))
  (define cs (single-changes r))
  (check-true (pair? cs))
  (check-false (member r cs))
  (check-true (and (member (hash-remove r 'gender) cs) #t))
  (check-true (and (member (hash-set r 'name (list (hasheq 'family "F") (hasheq 'family "F"))) cs) #t))
  (check-true (<= (length (single-changes r #:limit 3)) 3)))
