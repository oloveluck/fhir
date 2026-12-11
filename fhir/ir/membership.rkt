#lang racket/base

;;; ir/membership.rkt — a membership-program's table (docs/core-ir.md 3.3, phase 7): what a value
;;; set is once it is to be ASKED whether a code is in it. A value set's expansion — from VCL, a
;;; compose, a pre-expanded ValueSet, any definition the terminology service expands — lowers into
;;; it (fhir-tx's terminology/membership.rkt; `vcl->membership` for an expression).
;;;
;;; ir/ast declares the form `(membership-program Table)`; this module says what its field holds,
;;; states the rules a lookup follows, and verifies a table (errors as values, as ir/check:
;;; `verify-membership` answers Problems and raises nothing). The back ends that run a lookup are
;;; the terminology service's (fhir-tx's `membership-scan`, the reference, and `membership-index`,
;;; staged), because what a version pattern MEANS is the service's (`1.x.x`); this module says the
;;; shape and the rules, and what is decided from the table alone (`undecided-for`).
;;;
;;; A MembershipTable (a membership-program's field) is (membership-table Entries Folding Marks):
;;;   Entries : (listof Entry)     the value set's members in the expansion's order (the version
;;;                                rules of the expansion — versionsMatch, a pin, a wildcard pin,
;;;                                inactive codes left out — are already applied: what is here is in)
;;;   Folding : (listof String)    the code systems among the Entries' that say their codes are not
;;;                                case sensitive (caseSensitive false)
;;;   Marks   : (listof Mark)      what this table CANNOT decide, in the order found: every 'import
;;;                                mark first, then every 'system mark
;;; An Entry is (member-entry System Code Display Version): System String | #f, Code String (or
;;;   whatever the definition wrote), Display String | #f, Version String | #f (a wildcard pattern
;;;   such as "1.x.x" when the definition pins one).
;;; A Mark is (membership-mark Kind Url):
;;;   'import  the value set imports Url (a value set) that is not here: a code the table lacks may
;;;            be in it, whatever its system
;;;   'system  the value set selects from the code system Url BY RULE (a filter, or the whole
;;;            system) and its content is not here: a code of that system the table lacks may be in
;;;            it (UCUM is not marked: its codes are decided by its grammar, not a list)
;;; A Query is (membership-query Code System Version Folded): Code the code asked; System String |
;;;   #f; Version String | #f (the version the code is asked in); Folded Boolean | 'table — whether
;;;   codes are compared case-insensitively ('table: when System is one of the table's Folding).
;;;
;;; THE RULES of a lookup (what both back ends answer, and the definition they are held to): the
;;; Entries a Query can be are those whose
;;;   code    is the Code (equal?), or, when folded, the same string ignoring case (string-ci=?:
;;;           full case folding, so "ß" is "SS");
;;;   system  is the System, or the Query names none, or the Entry names none;
;;;   version is the Version, or either names none, or either is a pattern the other matches;
;;; in this order: the newest version first (versions compared as strings, string>?, an Entry with
;;; no version as ""), Entries of one version in the table's order. That list is the answer: a run
;;; pushes its Entries one at a time. What the answer then MEANS for a coding (a display, an
;;; inactive or abstract code, a fragment, UCUM by grammar) is the service's.
;;;
;;; THE "CANNOT SAY" RULE (`undecided-for`): when the answer is not "yes", the table cannot say
;;; "no" either when it has an 'import mark (the first is named), or, without one, when it has
;;; 'system marks and the code names no system (the first is named) or names a marked system.

(require racket/contract racket/list racket/match
         "ast.rkt" (only-in "check.rkt" problem problem?))

(provide (struct-out membership-table) (struct-out member-entry) (struct-out membership-mark)
         (struct-out membership-query)
         mark-kinds
         (contract-out
          #:unprotected-submodule unchecked
          [verify-membership (-> any/c (listof problem?))]
          [undecided-for     (-> membership-table? (or/c string? #f) (values (or/c string? #f) (or/c 'import 'system #f)))]
          [folds?            (-> membership-table? (or/c string? #f) boolean?)]
          [membership->sexp  (-> any/c any/c)]))

(struct membership-table (entries folding marks)       #:prefab)
(struct member-entry     (system code display version) #:prefab)
(struct membership-mark  (kind url)                    #:prefab)
(struct membership-query (code system version folded)  #:prefab)

;; mark-kinds : the kinds a Mark may have
(define mark-kinds '(import system))

;; ---- what the table decides alone -------------------------------------------------------------
;; undecided-for : MembershipTable System|#f -> (values Url|#f Kind|#f)
;; for a code the table does not hold (of `system`, or of none): the url that keeps the table from
;; saying "no", and its kind — the first import not here; else, with code systems selected by rule
;; whose content is not here, the first of them when the code names no system, the system itself
;; when it is one of them; else #f (the table says "no")
(define (undecided-for t system)
  (define marks (membership-table-marks t))
  (define imports (for/list ([m (in-list marks)] #:when (eq? (membership-mark-kind m) 'import)) (membership-mark-url m)))
  (define systems (for/list ([m (in-list marks)] #:when (eq? (membership-mark-kind m) 'system)) (membership-mark-url m)))
  (cond [(pair? imports) (values (car imports) 'import)]
        [(null? systems) (values #f #f)]
        [(not system) (values (car systems) 'system)]
        [(member system systems) (values system 'system)]
        [else (values #f #f)]))

;; folds? : MembershipTable System|#f -> Boolean   are codes of `system` compared ignoring case, by
;; what the table knows (a system it does not hold: no)
(define (folds? t system)
  (and system (member system (membership-table-folding t)) #t))

;; ---- verification ----------------------------------------------------------------------------
;; verify-membership : Any -> (listof Problem)   a membership-program whose table is a
;; MembershipTable: Entries well formed, Folding a list of strings each the system of some Entry,
;; Marks well formed with every 'import mark before every 'system mark
(define (verify-membership p)
  (define (one where msg) (list (problem where msg)))
  (define (opt-string? x) (or (not x) (string? x)))
  (match p
    [(membership-program (membership-table entries folding marks))
     (append
      (if (list? entries)
          (append*
           (for/list ([e (in-list entries)] [i (in-naturals)])
             (match e
               [(member-entry s c d v)
                (append (if (opt-string? s) '() (one (list 'table 'entries i 'system) "a system is a string or #f"))
                        (if (or (string? c) (not c)) '() (one (list 'table 'entries i 'code) "a code is a string (or #f, as the definition wrote it)"))
                        (if (opt-string? d) '() (one (list 'table 'entries i 'display) "a display is a string or #f"))
                        (if (opt-string? v) '() (one (list 'table 'entries i 'version) "a version is a string or #f")))]
               [_ (one (list 'table 'entries i) (format "~s is no Entry" e))])))
          (one '(table entries) "the entries are a list of Entries"))
      (cond
        [(not (and (list? folding) (andmap string? folding))) (one '(table folding) "the folding systems are a list of strings")]
        [(and (list? entries) (andmap member-entry? entries))
         (define systems (for/hash ([e (in-list entries)]) (values (member-entry-system e) #t)))
         (append* (for/list ([s (in-list folding)] [i (in-naturals)] #:unless (hash-ref systems s #f))
                    (one (list 'table 'folding i) (format "~a is the system of no entry" s))))]
        [else '()])
      (if (list? marks)
          (append
           (append*
            (for/list ([m (in-list marks)] [i (in-naturals)])
              (match m
                [(membership-mark k u)
                 (append (if (memq k mark-kinds) '() (one (list 'table 'marks i 'kind) (format "~s is no mark kind (~a)" k mark-kinds)))
                         (if (string? u) '() (one (list 'table 'marks i 'url) "a mark names a url")))]
                [_ (one (list 'table 'marks i) (format "~s is no Mark" m))])))
           (let ([kinds (for/list ([m (in-list marks)] #:when (membership-mark? m)) (membership-mark-kind m))])
             (if (equal? kinds (append (filter (lambda (k) (eq? k 'import)) kinds) (filter (lambda (k) (not (eq? k 'import))) kinds)))
                 '()
                 (one '(table marks) "every 'import mark comes before every 'system mark"))))
          (one '(table marks) "the marks are a list of Marks")))]
    [(membership-program t) (one '(table) (format "~s is no MembershipTable" t))]
    [_ (one '() (format "~s is no membership-program" p))]))

;; membership->sexp : MembershipProgram | MembershipTable -> S-expression   what a person reads:
;; each entry as (system code version), the folding systems, the marks
(define (membership->sexp x)
  (match x
    [(membership-program t) (list 'membership (membership->sexp t))]
    [(membership-table es fs ms)
     (list (cons 'entries (for/list ([e (in-list es)])
                            (match e [(member-entry s c _ v) (filter values (list s c v))] [_ e])))
           (cons 'folding fs)
           (cons 'cannot-say (for/list ([m (in-list ms)])
                               (match m [(membership-mark k u) (list k u)] [_ m]))))]
    [_ x]))

(module+ test
  (require rackunit)
  (define e1 (member-entry "http://s" "a" "A" #f))
  (define e2 (member-entry "http://s" "b" #f "1.0.0"))
  (define t (membership-table (list e1 e2) '("http://s")
                              (list (membership-mark 'import "http://vs/missing") (membership-mark 'system "http://loinc.org"))))
  (check-equal? (verify-membership (membership-program t)) '())
  ;; undecided-for: an import not here keeps any code from being "no"
  (let-values ([(u k) (undecided-for t "http://s")]) (check-equal? (list u k) '("http://vs/missing" import)))
  (let ([t2 (membership-table (list e1) '() (list (membership-mark 'system "http://loinc.org")))])
    (let-values ([(u k) (undecided-for t2 #f)]) (check-equal? (list u k) '("http://loinc.org" system)))
    (let-values ([(u k) (undecided-for t2 "http://loinc.org")]) (check-equal? (list u k) '("http://loinc.org" system)))
    (let-values ([(u k) (undecided-for t2 "http://s")]) (check-equal? (list u k) '(#f #f))))
  (let-values ([(u k) (undecided-for (membership-table '() '() '()) #f)]) (check-equal? (list u k) '(#f #f)))
  (check-true (folds? t "http://s")) (check-false (folds? t "http://other")) (check-false (folds? t #f))
  ;; problems as values
  (check-equal? (length (verify-membership (membership-program (membership-table (list 'x) '() '())))) 1)
  (check-equal? (length (verify-membership (membership-program (membership-table (list (member-entry 1 "a" #f #f)) '() '())))) 1)
  (check-equal? (length (verify-membership (membership-program (membership-table (list e1) '("http://none") '())))) 1)
  (check-equal? (length (verify-membership (membership-program (membership-table '() '() (list (membership-mark 'nope "u")))))) 1)
  (check-equal? (length (verify-membership (membership-program (membership-table '() '() (list (membership-mark 'system "u") (membership-mark 'import "v")))))) 1)
  (check-equal? (length (verify-membership (membership-program 'nope))) 1)
  (check-equal? (length (verify-membership 'nope)) 1)
  ;; prefab: literal data, so it serialises
  (check-equal? (read (open-input-string (format "~s" (membership-program t)))) (membership-program t))
  (check-equal? (membership->sexp (membership-program t))
                '(membership ((entries ("http://s" "a") ("http://s" "b" "1.0.0")) (folding "http://s")
                              (cannot-say (import "http://vs/missing") (system "http://loinc.org"))))))
