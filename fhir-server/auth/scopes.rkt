#lang racket/base

;;; auth/scopes.rkt — SMART's scopes for FHIR resources, read and asked.
;;;
;;; scopes-and-launch-context.md: a scope is `<context>/<Type or *>.<permissions>[?param=value&…]`.
;;; The contexts and the permission letters, in their order, are the railroad diagram's
;;; (`scope-contexts`, `scope-letters`, generated); which interaction each letter grants is the
;;; page's list (`permissions`); v1's `.read`, `.write`, `.*` mean what `v1-permissions` says.
;;; Written here, from the page's prose: the letters must be a subset of `cruds` in order (`.dus`
;;; is no scope: "MAY be ignored"), a type's scope covers a wildcard's only when the wildcard's
;;; does, and scopes combine as a union.
;;;
;;; A Scope is (scope text context type letters query)
;;;   text : string             as written (what a token response says back)
;;;   context : string          one of scope-contexts
;;;   type : string             a resource type, or "*"
;;;   letters : string          a subset of scope-letters, in order ("rs")
;;;   query : (listof (cons string string))   `?param=value&…`, in order; '() for none
;;; Anything else a scope string holds (openid, fhirUser, launch, launch/patient, offline_access)
;;; is kept as its text.

(require racket/contract racket/list racket/match racket/string net/uri-codec
         (rename-in fhir/smart/spec [scope-letters spec:letters] [scope-contexts spec:contexts])
         fhir/kernel/smart-definition)

(provide
 (struct-out scope)
 (contract-out
  ;; read-scopes : string -> (values (listof Scope) (listof string) (listof string))
  ;;   the resource scopes, the other scopes, and what looked like a resource scope and is none
  [read-scopes (-> string? (values (listof scope?) (listof string?) (listof string?)))]
  ;; read-scope : string -> Scope | #f
  [read-scope (-> string? (or/c scope? #f))]
  ;; letter-for : interaction-code -> string | #f   the permission letter that grants a FHIR
  ;;   restful interaction (read, vread, history-instance, search-type, create …); #f for one no
  ;;   letter grants (transaction, batch: their entries are held one by one)
  [letter-for (-> string? (or/c string? #f))]
  ;; granting : (listof Scope) string string -> (listof Scope)   the scopes that grant a letter on a type
  [granting (-> (listof scope?) string? string? (listof scope?))]
  ;; covers? : Scope Scope -> boolean   whether everything the second grants the first grants
  [covers? (-> scope? scope? boolean?)]
  ;; narrow : (listof Scope) (listof Scope) -> (listof Scope)   the requested scopes the allowed cover
  [narrow (-> (listof scope?) (listof scope?) (listof scope?))]))

(struct scope (text context type letters query) #:prefab)

(define letter-order (apply string-append spec:letters))

;; in-order-letters? : string -> boolean   a non-empty subset of the letters, in their order
(define (in-order-letters? s)
  (and (positive? (string-length s))
       (let loop ([cs (string->list s)] [from 0])
         (match cs
           ['() #t]
           [(cons c more)
            (define at (for/first ([k (in-naturals)] [l (in-string letter-order)] #:when (char=? c l)) k))
            (and at (>= at from) (loop more (add1 at)))]))))

;; letters-of : string -> string | #f   a permission part as v2 letters
(define (letters-of p)
  (cond
    [(for/first ([v (in-list v1-permissions)] #:when (equal? (smart-v1-suffix v) p)) (smart-v1-permissions v))]
    [(in-order-letters? p) p]
    [else #f]))

(define scope-pattern
  (pregexp (string-append "^(" (string-join spec:contexts "|") ")/([A-Za-z]+|[*])[.]([a-z*]+)(?:[?](.*))?$")))

(define (read-scope text)
  (match (regexp-match scope-pattern text)
    [(list _ context type perms query)
     (define letters (letters-of perms))
     (define params (if query (query-pairs query) '()))
     (and letters params (scope text context type letters params))]
    [_ #f]))

;; query-pairs : string -> (listof (cons string string)) | #f
(define (query-pairs q)
  (define parts (string-split q "&" #:trim? #f))
  (and (andmap (lambda (p) (regexp-match? #rx"^[^=]+=.+$" p)) parts)
       (for/list ([p (in-list parts)])
         (match-define (list _ k v) (regexp-match #rx"^([^=]+)=(.*)$" p))
         (cons (uri-decode k) (uri-decode v)))))

(define (looks-like-resource-scope? text)
  (regexp-match? (pregexp (string-append "^(" (string-join spec:contexts "|") ")/[^/]*[.]")) text))

(define (read-scopes s)
  (for/fold ([resources '()] [others '()] [bad '()] #:result (values (reverse resources) (reverse others) (reverse bad)))
            ([text (in-list (string-split s))])
    (cond
      [(read-scope text) => (lambda (sc) (values (cons sc resources) others bad))]
      [(looks-like-resource-scope? text) (values resources others (cons text bad))]
      [else (values resources (cons text others) bad)])))

;; ---- what an interaction needs -------------------------------------------------------------------
;; letter-for: a restful-interaction code is the interaction, with its level written after it when
;; one interaction exists at several (history-instance, search-type, search-system)
(define (letter-for code)
  (define-values (interaction level)
    (match (regexp-match #px"^([a-z]+)-(instance|type|system)$" code)
      [(list _ i l) (values i l)]
      [_ (values code #f)]))
  (for*/first ([p (in-list permissions)]
               [i (in-list (smart-permission-interactions p))]
               #:when (and (equal? (cdr i) interaction) (or (not level) (equal? (car i) level))))
    (string (smart-permission-letter p))))

(define (type-matches? sc type) (or (equal? (scope-type sc) "*") (equal? (scope-type sc) type)))

(define (granting scopes type letter)
  (for/list ([sc (in-list scopes)]
             #:when (and (type-matches? sc type) (string-contains? (scope-letters sc) letter)))
    sc))

(define (covers? a b)
  (and (equal? (scope-context a) (scope-context b))
       (or (equal? (scope-type a) "*") (equal? (scope-type a) (scope-type b)))
       (for/and ([c (in-string (scope-letters b))]) (string-contains? (scope-letters a) (string c)))
       (or (null? (scope-query a)) (equal? (scope-query a) (scope-query b)))))

(define (narrow requested allowed)
  (for/list ([r (in-list requested)] #:when (ormap (lambda (a) (covers? a r)) allowed)) r))

(module+ test
  (require rackunit)
  (check-equal? (read-scope "system/Observation.rs") (scope "system/Observation.rs" "system" "Observation" "rs" '()))
  (check-equal? (scope-letters (read-scope "patient/*.read")) "rs")
  (check-equal? (scope-letters (read-scope "user/Patient.write")) "cud")
  (check-equal? (scope-letters (read-scope "system/*.*")) "cruds")
  (check-false (read-scope "system/Observation.dus"))
  (check-false (read-scope "system/Observation.rr"))
  (check-false (read-scope "nobody/Observation.rs"))
  (check-equal? (scope-query (read-scope "patient/Observation.rs?category=http://terminology.hl7.org/CodeSystem/observation-category|laboratory"))
                '(("category" . "http://terminology.hl7.org/CodeSystem/observation-category|laboratory")))
  (check-false (read-scope "system/Observation.rs?category"))
  (let-values ([(rs others bad) (read-scopes "launch/patient openid system/Patient.rs system/Patient.dus fhirUser")])
    (check-equal? (map scope-text rs) '("system/Patient.rs"))
    (check-equal? others '("launch/patient" "openid" "fhirUser"))
    (check-equal? bad '("system/Patient.dus")))
  (check-equal? (letter-for "read") "r")
  (check-equal? (letter-for "vread") "r")
  (check-equal? (letter-for "history-instance") "r")
  (check-equal? (letter-for "history-type") "s")
  (check-equal? (letter-for "search-type") "s")
  (check-equal? (letter-for "search-system") "s")
  (check-equal? (letter-for "create") "c")
  (check-equal? (letter-for "update") "u")
  (check-equal? (letter-for "patch") "u")
  (check-equal? (letter-for "delete") "d")
  (check-false (letter-for "transaction"))
  (define s1 (list (read-scope "system/Observation.rs") (read-scope "system/*.c")))
  (check-equal? (length (granting s1 "Observation" "r")) 1)
  (check-equal? (length (granting s1 "Patient" "c")) 1)
  (check-equal? (granting s1 "Patient" "r") '())
  (check-true (covers? (read-scope "system/*.cruds") (read-scope "system/Patient.rs")))
  (check-false (covers? (read-scope "system/Patient.rs") (read-scope "system/*.rs")))
  (check-false (covers? (read-scope "system/Patient.r") (read-scope "system/Patient.rs")))
  (check-false (covers? (read-scope "patient/*.rs") (read-scope "system/Patient.rs")))
  (check-true (covers? (read-scope "system/Observation.rs") (read-scope "system/Observation.rs?category=x")))
  (check-false (covers? (read-scope "system/Observation.rs?category=x") (read-scope "system/Observation.rs")))
  (check-equal? (map scope-text (narrow (list (read-scope "system/Patient.rs") (read-scope "system/Patient.d"))
                                        (list (read-scope "system/*.rs"))))
                '("system/Patient.rs")))
