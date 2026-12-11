#lang racket/base

;;; membership.rkt — a value set's expansion as a membership-program of the Core IR (fhir/ir/ast,
;;; fhir/ir/membership; docs/core-ir.md 3.3 and phase 7), and the two back ends that run its lookup.
;;;
;;; The expansion is the service's (service.rkt: `expand-members`, every version rule applied); this
;;; module LOWERS it — the Members in order, the code systems among them that are not case
;;; sensitive, and what the value set cannot decide here (the imports that are not here, the code
;;; systems it selects from by rule without their content) — to a membership-program, and COMPILES
;;; that program by one of two back ends:
;;;   membership-scan   the reference: the rules of fhir/ir/membership read as a filter over every
;;;                     entry, in order (what check-coding did over the Members)
;;;   membership-index  staged: the entries put in a table by code (and by case-folded code) when
;;;                     the program is compiled; a lookup reads one bucket
;;; Both answer the Entries a query can be, newest version first. A Compiled's direct entry is
;;; (code system version folded -> (listof Entry)); its Run takes a membership-query and pushes each
;;; Entry.
;;;
;;; The route is chosen by `current-membership` (FHIR_TX_MEMBERSHIP for a process): #f — the
;;; service's own scan over the Members, as before (the default); 'ir — the program on
;;; membership-index; 'ir-scan — the program on membership-scan.

(require racket/contract racket/list racket/promise
         fhir/ir/ast fhir/ir/backend
         (submod fhir/ir/membership unchecked)
         (only-in fhir/ir/membership membership-table membership-table? member-entry member-entry?
                  membership-mark membership-query membership-query?
                  membership-table-entries membership-table-folding
                  member-entry-system member-entry-code member-entry-display member-entry-version
                  membership-query-code membership-query-system membership-query-version membership-query-folded)
         (only-in fhir/serialize/jsexpr-util jref)
         "index.rkt" "membership-route.rkt")

(provide
 current-membership
 membership-program?
 (contract-out
  ;; what the service asks of this module (it loads it the first time a route is named)
  [compiled-lookup         (-> procedure? list? (or/c 'ir 'ir-scan) (cons/c procedure? membership-program?))]
  [with-marks              (-> membership-program? (listof string?) (listof string?) membership-program?)]
  [undecided-in            (-> membership-program? (or/c string? #f) (values any/c any/c))]
  [membership-route->backend (-> (or/c 'ir 'ir-scan) symbol?)]
  [lower-membership        (-> procedure? list? (listof string?) (listof string?) membership-program?)]
  [compile-membership      (-> membership-program? (or/c 'membership-scan 'membership-index) compiled?)]
  [entry->member           (-> member-entry? member?)]
  [case-insensitive-system? (-> procedure? (or/c string? #f) boolean?)]))

;; compiled-lookup : Resolver (listof Member) Route -> (cons Lookup MembershipProgram)
;; the Members lowered without marks (a lookup reads the table alone) and compiled on the route's
;; back end. Lookup : (code system version folded? -> (listof Member)); an Entry answers as the
;; Member it was lowered from (the same object).
(define (compiled-lookup resource members route)
  (define p (lower-membership resource members '() '()))
  (define direct (compiled-direct (compile-membership p (membership-route->backend route))))
  (define member-of (for/hasheq ([e (in-list (membership-table-entries (membership-program-table p)))]
                                 [m (in-list members)])
                      (values e m)))
  (cons (lambda (code system version folded?)
          (for/list ([e (in-list (direct code system version folded?))])
            (hash-ref member-of e (lambda () (entry->member e)))))
        p))

;; with-marks : MembershipProgram (listof Url) (listof Url) -> MembershipProgram   the program with
;; those imports and systems marked as what it cannot decide (its Entries and Folding the same)
(define (with-marks p missing absent)
  (define t (membership-program-table p))
  (membership-program (membership-table (membership-table-entries t) (membership-table-folding t)
                                        (append (for/list ([u (in-list missing)]) (membership-mark 'import u))
                                                (for/list ([u (in-list absent)]) (membership-mark 'system u))))))

;; undecided-in : MembershipProgram System|#f -> (values Url|#f Kind|#f)   what the program's marks
;; leave undecided for a code of that system (fhir/ir/membership's `undecided-for`)
(define (undecided-in p system) (undecided-for (membership-program-table p) system))

;; membership-route->backend : Route -> Symbol   the back end a route compiles on
(define (membership-route->backend route)
  (if (eq? route 'ir-scan) 'membership-scan 'membership-index))

;; case-insensitive-system? : Resolver System|#f -> Boolean   does the code system the system names
;; (its version in force) say its codes are not case sensitive (caseSensitive false, not unsaid)
(define (case-insensitive-system? resource system)
  (define any (and system (resource system)))
  (and any (eq? (jref any 'caseSensitive 'unsaid) #f)))

;; ---- lowering ---------------------------------------------------------------------------------
;; lower-membership : Resolver (listof Member) (listof Url) (listof Url) -> MembershipProgram
;; the Members as Entries in order; Folding the systems among them that are not case sensitive;
;; Marks every import not here ('import), then every system selected by rule without its content
;; ('system: the caller leaves UCUM out)
(define (lower-membership resource members missing absent)
  (define entries
    (for/list ([m (in-list members)])
      (member-entry (member-system m) (member-code m) (member-display m) (member-version m))))
  (define systems (remove-duplicates (filter string? (map member-system members))))
  (membership-program
   (membership-table entries
                     (filter (lambda (s) (case-insensitive-system? resource s)) systems)
                     (append (for/list ([u (in-list missing)]) (membership-mark 'import u))
                             (for/list ([u (in-list absent)]) (membership-mark 'system u))))))

;; entry->member : Entry -> Member   the service's Member of an Entry
(define (entry->member e)
  (make-member (member-entry-system e) (member-entry-code e) (member-entry-display e) (member-entry-version e)))

;; ---- the rules, shared by both back ends ------------------------------------------------------
;; system-fits? : System|#f Entry -> Boolean
(define (system-fits? system e)
  (or (not system) (not (member-entry-system e)) (equal? (member-entry-system e) system)))
;; version-fits? : Version|#f Entry -> Boolean   either names none, equal, or either a pattern the
;; other matches
(define (version-fits? version e)
  (define v (member-entry-version e))
  (or (not version) (not v) (equal? version v) (version-matches? version v) (version-matches? v version)))
;; newest-first : (listof Entry) -> (listof Entry)   by version, string>? ("" for none), stable
(define (newest-first es)
  (if (or (null? es) (null? (cdr es))) es
      (sort es string>? #:key (lambda (e) (or (member-entry-version e) "")))))
;; folded-for : MembershipTable System|#f Boolean|'table -> Boolean
(define (folded-for t system folded) (if (eq? folded 'table) (folds? t system) folded))

;; ---- back end 1: the scan (the reference) -----------------------------------------------------
;; scan-lookup : MembershipTable -> (Code System Version Folded -> (listof Entry))
(define ((scan-lookup t) code system version folded)
  (define f? (folded-for t system folded))
  (define (code=? x) (if f? (and (string? x) (string? code) (string-ci=? x code)) (equal? x code)))
  (newest-first
   (for/list ([e (in-list (membership-table-entries t))]
              #:when (code=? (member-entry-code e))
              #:when (system-fits? system e)
              #:when (version-fits? version e))
     e)))

;; ---- back end 2: the index (staged) -----------------------------------------------------------
;; index-lookup : MembershipTable -> (Code System Version Folded -> (listof Entry))
;; staged: the entries by code (equal?) and, for string codes, by their full case folding (what
;; string-ci=? compares: "ß" and "SS" share a bucket), each bucket in the table's order; a lookup
;; reads one bucket and keeps what the rules keep
(define (index-lookup t)
  (define (bucketed key-of)
    (define h (make-hash))
    (for ([e (in-list (reverse (membership-table-entries t)))])
      (define k (key-of (member-entry-code e)))
      (when k (hash-update! h (car k) (lambda (l) (cons e l)) '())))
    h)
  (define exact (bucketed list))
  ;; made at the first lookup that folds case (a code system that says its codes are not case
  ;; sensitive is the exception)
  (define folded-codes (delay/sync (bucketed (lambda (c) (and (string? c) (list (string-foldcase c)))))))
  (lambda (code system version folded)
    (define f? (folded-for t system folded))
    (define bucket
      (cond [(not f?) (hash-ref exact code '())]
            [(string? code) (filter (lambda (e) (string-ci=? (member-entry-code e) code))
                                    (hash-ref (force folded-codes) (string-foldcase code) '()))]
            [else '()]))
    (newest-first
     (for/list ([e (in-list bucket)] #:when (system-fits? system e) #:when (version-fits? version e)) e))))

;; ---- compiling --------------------------------------------------------------------------------
;; lookup-of : Symbol -> (MembershipTable -> lookup procedure)
(define (lookup-of name) (if (eq? name 'membership-scan) scan-lookup index-lookup))

;; compile-membership : MembershipProgram BackendName -> Compiled
;; never raises: the lookup's direct entry, and a Run over a membership-query that pushes each Entry
(define (compile-membership p name)
  (define lookup ((lookup-of name) (membership-program-table p)))
  (make-compiled
   (lambda (q sink)
     (for ([e (in-list (lookup (membership-query-code q) (membership-query-system q)
                               (membership-query-version q) (membership-query-folded q)))])
       (sink e)))
   #:direct lookup))

;; supports? : Program -> Boolean
(define (supports? p) (and (membership-program? p) (membership-table? (membership-program-table p))))

(register-backend! (backend 'membership-scan supports? (lambda (p) (compile-membership p 'membership-scan))))
(register-backend! (backend 'membership-index supports? (lambda (p) (compile-membership p 'membership-index))))

(module+ test
  (require rackunit (only-in fhir/ir/membership verify-membership))
  (define cs-ci (hasheq 'resourceType "CodeSystem" 'url "http://ci" 'caseSensitive #f 'content "complete"))
  (define resource (lambda (url [v #f]) (and (equal? url "http://ci") cs-ci)))
  (define ms (list (make-member "http://ci" "Abc" "A" #f)
                   (make-member "http://s" "x" "X1" "1.0.0")
                   (make-member "http://s" "x" "X2" "2.0.0")
                   (make-member "http://s" "y" #f "1.x.x")
                   (make-member #f "z" #f #f)
                   (make-member "http://s" "STRASSE" #f #f)))
  (define p (lower-membership resource ms '("http://vs/gone") '("http://loinc.org")))
  (check-equal? (verify-membership p) '())
  (check-equal? (membership-table-folding (membership-program-table p)) '("http://ci"))
  (for ([name '(membership-scan membership-index)])
    (define c (compile-membership p name))
    (define (ask code system version [folded 'table])
      (map (lambda (e) (list (member-entry-code e) (member-entry-version e)))
           ((compiled-direct c) code system version folded)))
    (check-equal? (ask "x" "http://s" #f) '(("x" "2.0.0") ("x" "1.0.0")) (format "~a newest first" name))
    (check-equal? (ask "x" "http://s" "1.0.0") '(("x" "1.0.0")))
    (check-equal? (ask "y" "http://s" "1.2.3") '(("y" "1.x.x")) "a wildcard pin")
    (check-equal? (ask "y" "http://s" "2.0.0") '())
    (check-equal? (ask "abc" "http://ci" #f) '(("Abc" #f)) "a system that is not case sensitive")
    (check-equal? (ask "abc" "http://ci" #f #f) '() "folding asked off")
    (check-equal? (ask "z" "http://any" #f) '(("z" #f)) "an entry with no system")
    (check-equal? (ask "x" #f #f) '(("x" "2.0.0") ("x" "1.0.0")) "a query with no system")
    (check-equal? (ask "straße" "http://s" #f #t) '(("STRASSE" #f)) "full case folding")
    (check-equal? (ask 'not-a-string "http://s" #f #t) '())
    (check-equal? (run-to-list c (membership-query "x" "http://s" "2.0.0" 'table)) (list (member-entry "http://s" "x" "X2" "2.0.0"))))
  (check-equal? (entry->member (member-entry "s" "c" "d" "v")) (make-member "s" "c" "d" "v"))
  (check-true ((backend-supports? (backend-named 'membership-index)) p))
  (check-false ((backend-supports? (backend-named 'membership-index)) (membership-program 'x))))
