#lang racket/base

;;; auth/enforce.rkt — a request held to its access token.
;;;
;;; scopes-and-launch-context.md: each permission letter grants FHIR interactions at a level
;;; (`c` type-level create, `r` read, vread and instance history, `u` update and patch, `d`
;;; delete, `s` type- and system-level search and history; `letter-for`, from the generated
;;; table); "batch and transaction requests should be validated based on the actual requests
;;; within them"; a scope may carry `?param=value` restrictions, and a server may answer a search
;;; "200 OK … where results have been omitted from the response Bundle" and a write "403
;;; Forbidden". Decided here, where the specification says nothing, and said:
;;;   - an operation on a type or an instance (`/Type/$op`, `/Type/id/$op`) needs `r` on the
;;;     type; one at the system level (`/$op`) needs `r` on `*`;
;;;   - a write under a scope with `?param=value` restrictions is refused (whether a resource not
;;;     yet stored meets a search is not asked);
;;;   - a read under restricted scopes is answered 403 when the resource meets none of them.
;;; A patient/ scope is held to its token's patient (scopes-and-launch-context.md: patient-specific
;;; scopes "allow access to specific data about a single patient"): what it grants on a type is
;;; what it grants restricted to the Patient compartment (auth/compartment.rkt, FHIR's own
;;; CompartmentDefinition), so it is a restricted scope like any other. A type in no patient's
;;; compartment (Medication, Organization, Practitioner) is not limited by it: decided here, as the
;;; reference server does; a write under a patient/ scope to a type in the compartment is refused,
;;; as any restricted write is.
;;; The user's own resource: scopes-and-launch-context.md's table says `openid fhirUser` is
;;; "Permission to retrieve information about the current logged-in user", and the app is to
;;; "treat the `fhirUser` claim as the URL of a FHIR resource representing the current user". So a
;;; token granted both may read (`GET /Type/id`, nothing else) the resource its fhirUser names
;;; (the grant's user, which auth/launch.rkt records only then), whatever its resource scopes say.
;;;
;;; A Need is (need type letter)   type: a resource type, or "*" for the system level
;;; A Decision is one of
;;;   (pass)                                   no token is needed (the CapabilityStatement, discovery)
;;;   (refuse status outcome headers)          401 or 403, with an OperationOutcome
;;;   (permit grant needs compartment)         go on; `screen` holds the answer to the grant

(require racket/contract racket/list racket/match racket/string json
         (only-in fhir/core/r4/codes code:issue-severity code:issue-type code:restful-interaction code:bundle-type code:http-verb)
         "scopes.rkt" "authority.rkt" "compartment.rkt")

(provide
 (struct-out need) (struct-out pass) (struct-out refuse) (struct-out permit)
 (contract-out
  ;; needs-of : method path body -> (listof Need) | 'public
  [needs-of (-> string? string? string? (or/c 'public (listof need?)))]
  ;; decide : Authority headers method path body -> Decision
  [decide (-> authority? (listof (cons/c string? string?)) string? string? string? (or/c pass? refuse? permit?))]
  ;; screen : Permit method path status body-bytes ask -> (values status body-bytes)
  ;;   ask : type (listof (cons name value)) -> (listof id)   the ids a search of the server finds
  [screen (-> permit? string? string? exact-integer? bytes?
              (-> string? (listof (cons/c string? string?)) (listof string?))
              (values exact-integer? bytes?))]))

(struct need (type letter) #:transparent)
(struct pass () #:transparent)
(struct refuse (status outcome headers) #:transparent)
(struct permit (grant needs compartment) #:transparent)

;; ---- what a request needs --------------------------------------------------------------------------
(define (segments path) (filter (lambda (s) (not (string=? s ""))) (string-split path "/")))
(define (operation? s) (regexp-match? #rx"^[$]" s))
(define (type-name? s) (regexp-match? #px"^[A-Z][A-Za-z]+$" s))
(define (letter code) (or (letter-for code) (error 'enforce "no permission grants ~a" code)))

(define (needs-of method path body)
  (define segs (segments path))
  (match segs
    [(list "metadata") 'public]
    [(list ".well-known" _ ...) 'public]
    [_ (interaction-needs method segs body)]))

;; interaction-needs : method (listof segment) body -> (listof Need)
(define (interaction-needs method segs body)
  (match* (method segs)
    [((code:http-verb "GET") '()) (list (need "*" (letter (code:restful-interaction "search-system"))))]
    [((code:http-verb "POST") '()) (bundle-needs body)]
    [(_ (list "_history")) (list (need "*" (letter (code:restful-interaction "history-system"))))]
    [(_ (list (? operation?))) (list (need "*" (letter (code:restful-interaction "read"))))]
    [(_ (list (? type-name? t) (? operation?))) (list (need t (letter (code:restful-interaction "read"))))]
    [(_ (list (? type-name? t) _ (? operation?))) (list (need t (letter (code:restful-interaction "read"))))]
    [(_ (list (? type-name? t) "_history")) (list (need t (letter (code:restful-interaction "history-type"))))]
    [((code:http-verb "POST") (list (? type-name? t) "_search")) (list (need t (letter (code:restful-interaction "search-type"))))]
    [((code:http-verb "GET") (list (? type-name? t))) (list (need t (letter (code:restful-interaction "search-type"))))]
    [((code:http-verb "POST") (list (? type-name? t))) (list (need t (letter (code:restful-interaction "create"))))]
    [((or (code:http-verb "PUT") (code:http-verb "PATCH")) (list (? type-name? t) _ ...)) (list (need t (letter (code:restful-interaction "update"))))]
    [((code:http-verb "DELETE") (list (? type-name? t) _ ...)) (list (need t (letter (code:restful-interaction "delete"))))]
    [((code:http-verb "GET") (list (? type-name? t) _)) (list (need t (letter (code:restful-interaction "read"))))]
    [((code:http-verb "GET") (list (? type-name? t) _ "_history" _ ...)) (list (need t (letter (code:restful-interaction "vread"))))]
    [(_ _) '()]))

;; bundle-needs : body -> (listof Need)   a transaction's or batch's entries, each as its own request
(define (bundle-needs body)
  (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr body)))
  (cond
    [(and (hash? js) (member (hash-ref js 'type #f) (list (code:bundle-type "transaction") (code:bundle-type "batch"))))
     (remove-duplicates
      (append*
       (for/list ([e (in-list (hash-ref js 'entry '()))] #:when (hash? e))
         (define req (hash-ref e 'request (hasheq)))
         (define url (if (hash? req) (hash-ref req 'url "") ""))
         (define path (car (string-split (if (string? url) url "") "?" #:trim? #f)))
         (interaction-needs (if (hash? req) (hash-ref req 'method (code:http-verb "GET")) (code:http-verb "GET")) (segments path) ""))))]
    [else '()]))

;; ---- deciding ----------------------------------------------------------------------------------------
(define (outcome code text)
  (hasheq 'resourceType "OperationOutcome"
          'issue (list (hasheq 'severity (code:issue-severity "error") 'code code 'diagnostics text))))

(define (bearer-token headers)
  (define v (assoc "authorization" headers))
  (and v (match (regexp-match #px"^(?i:bearer)\\s+(\\S+)\\s*$" (cdr v)) [(list _ t) t] [_ #f])))

(define (decide a headers method path body)
  (define needs (needs-of method path body))
  (cond
    [(eq? needs 'public) (pass)]
    [else
     (define token (bearer-token headers))
     (define g (and token (grant-of a token)))
     (cond
       [(not g)
        ;; RFC 6750 section 3: a WWW-Authenticate challenge; invalid_token when one was given
        (refuse 401 (outcome (code:issue-type "login") (if token "the access token is not valid, or has expired" "an access token is required"))
                (list (cons "WWW-Authenticate" (if token "Bearer error=\"invalid_token\"" "Bearer"))))]
       [(own-user-read? g method path) (permit g needs (authority-compartment a))]
       [else
        (define c (authority-compartment a))
        (define missing
          (for/list ([n (in-list needs)]
                     #:unless (let ([gs (allowing (grant-scopes g) n)])
                                (and (pair? gs)
                                     ;; a write: only an unrestricted scope grants it
                                     (or (member (need-letter n) '("r" "s"))
                                         (ormap (lambda (s) (member '() (queries-of g s (need-type n) c))) gs)))))
            n))
        (if (null? missing)
            (permit g needs c)
            (refuse 403 (outcome (code:issue-type "forbidden")
                                 (format "the access token grants no ~a"
                                         (string-join (for/list ([n (in-list missing)])
                                                        (format "~a on ~a" (need-letter n) (need-type n)))
                                                      ", ")))
                    '()))])]))

;; own-user-read? : Grant method path -> boolean   a read of the resource the token's fhirUser names
(define (own-user-read? g method path)
  (and (grant-user g) (equal? method (code:http-verb "GET"))
       (match (segments path)
         [(list (? type-name? t) id) (equal? (grant-user g) (string-append t "/" id))]
         [_ #f])))

;; allowing : (listof Scope) Need -> (listof Scope)   a system-level need wants a wildcard scope
(define (allowing scopes n)
  (if (equal? (need-type n) "*")
      (filter (lambda (s) (equal? (scope-type s) "*")) (granting scopes "*" (need-letter n)))
      (granting scopes (need-type n) (need-letter n))))

;; ---- holding an answer to its grant ------------------------------------------------------------------
;; queries-of : Grant Scope type Compartment -> (listof query)   the searches, any of which finds
;; what the scope grants of the type: its own restriction, and for a patient/ scope that and the
;; patient's compartment (a query each compartment parameter); '() of them when a patient/ scope
;; has no patient to hold it to
(define (queries-of g s type c)
  (cond
    [(not (equal? (scope-context s) patient-context)) (list (scope-query s))]
    [(not (grant-patient g)) '()]
    [(and (not (equal? type "*")) (in-compartment c type (grant-patient g)))
     => (lambda (ps) (for/list ([p (in-list ps)]) (append (scope-query s) (list p))))]
    [else (list (scope-query s))]))

(define patient-context "patient")   ; a scope context (fhir/smart/spec's `scope-contexts`)

;; restrictions : Grant type letter Compartment -> 'all | (listof query)   what the grant lets one see of a type
(define (restrictions g type letter c)
  (define qs (append* (for/list ([s (in-list (granting (grant-scopes g) type letter))]) (queries-of g s type c))))
  (cond [(null? qs) '()]
        [(member '() qs) 'all]
        [else qs]))

;; meeting : ask type ids queries -> (listof id)   the ids some query finds among them
(define (meeting ask type ids queries)
  (if (null? ids)
      '()
      (remove-duplicates
       (filter (lambda (i) (member i ids))   ; what the server found, among the ids asked about
        (append* (for/list ([q (in-list queries)])
                  (ask type (append (list (cons "_id" (string-join ids ",")) (cons "_count" (number->string (length ids)))) q))))))))

(define (screen p method path status bs ask)
  (define g (permit-grant p))
  (define js (and (= status 200) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs))))
  (cond
    [(not (hash? js)) (values status bs)]
    [(and (equal? (hash-ref js 'resourceType #f) "Bundle") (member (hash-ref js 'type #f) (list (code:bundle-type "searchset"))))
     (define entries (filter hash? (hash-ref js 'entry '())))
     ;; by type: the ids of the entries that are resources (an OperationOutcome entry is kept)
     (define by-type
       (for/fold ([h (hash)]) ([e (in-list entries)])
         (define r (hash-ref e 'resource #f))
         (if (and (hash? r) (string? (hash-ref r 'id #f)) (not (equal? (hash-ref r 'resourceType #f) "OperationOutcome")))
             (hash-update h (hash-ref r 'resourceType) (lambda (ids) (cons (hash-ref r 'id) ids)) '())
             h)))
     (define visible
       (for/hash ([(type ids) (in-hash by-type)])
         (define rs (restrictions g type "s" (permit-compartment p)))
         (values type (cond [(eq? rs 'all) 'all]
                            [else (meeting ask type ids rs)]))))
     (define kept
       (for/list ([e (in-list entries)]
                  #:when (let ([r (hash-ref e 'resource #f)])
                           (or (not (hash? r)) (not (string? (hash-ref r 'id #f)))
                               (equal? (hash-ref r 'resourceType #f) "OperationOutcome")
                               (let ([v (hash-ref visible (hash-ref r 'resourceType) '())])
                                 (or (eq? v 'all) (member (hash-ref r 'id) v))))))
         e))
     (if (= (length kept) (length entries))
         (values status bs)
         (values status (jsexpr->bytes (hash-remove (hash-set js 'entry kept) 'total))))]
    [(and (string? (hash-ref js 'resourceType #f)) (string? (hash-ref js 'id #f)) (equal? method (code:http-verb "GET")))
     (define type (hash-ref js 'resourceType))
     (define rs (restrictions g type "r" (permit-compartment p)))
     (cond
       [(own-user-read? g method path) (values status bs)]
       [(eq? rs 'all) (values status bs)]
       [(pair? (meeting ask type (list (hash-ref js 'id)) rs)) (values status bs)]
       ;; a system-level read (an operation's answer) is the operation's own: nothing to hold
       [(null? rs) (values status bs)]
       [else (values 403 (jsexpr->bytes (outcome (code:issue-type "forbidden")
                                                 (format "~a/~a meets none of the token's restrictions on ~a" type (hash-ref js 'id) type))))])]
    [else (values status bs)]))

(module+ test
  (require rackunit)
  (check-equal? (needs-of "GET" "/metadata" "") 'public)
  (check-equal? (needs-of "GET" "/.well-known/smart-configuration" "") 'public)
  (check-equal? (needs-of "GET" "/Patient/1" "") (list (need "Patient" "r")))
  (check-equal? (needs-of "GET" "/Patient/1/_history/2" "") (list (need "Patient" "r")))
  (check-equal? (needs-of "GET" "/Patient/1/_history" "") (list (need "Patient" "r")))
  (check-equal? (needs-of "GET" "/Patient" "") (list (need "Patient" "s")))
  (check-equal? (needs-of "POST" "/Patient/_search" "") (list (need "Patient" "s")))
  (check-equal? (needs-of "GET" "/Patient/_history" "") (list (need "Patient" "s")))
  (check-equal? (needs-of "POST" "/Patient" "") (list (need "Patient" "c")))
  (check-equal? (needs-of "PUT" "/Patient/1" "") (list (need "Patient" "u")))
  (check-equal? (needs-of "PATCH" "/Patient/1" "") (list (need "Patient" "u")))
  (check-equal? (needs-of "DELETE" "/Patient/1" "") (list (need "Patient" "d")))
  (check-equal? (needs-of "GET" "/DocumentReference/$docref" "") (list (need "DocumentReference" "r")))
  (check-equal? (needs-of "POST" "/$sql-run" "") (list (need "*" "r")))
  (check-equal? (needs-of "GET" "/_history" "") (list (need "*" "s")))
  (check-equal? (needs-of "POST" "/" (jsexpr->string (hasheq 'resourceType "Bundle" 'type "transaction"
                                                            'entry (list (hasheq 'request (hasheq 'method "PUT" 'url "Patient/1"))
                                                                         (hasheq 'request (hasheq 'method "POST" 'url "Observation"))
                                                                         (hasheq 'request (hasheq 'method "GET" 'url "Condition?patient=1"))))))
                (list (need "Patient" "u") (need "Observation" "c") (need "Condition" "s")))
  ;; deciding
  (define a (make-authority '()))
  (define tok (issue! a "svc" (list (read-scope "system/Patient.rs") (read-scope "system/Observation.rs?category=laboratory"))))
  (define (h t) (list (cons "authorization" (string-append "Bearer " t))))
  (check-pred pass? (decide a '() "GET" "/metadata" ""))
  (check-equal? (refuse-status (decide a '() "GET" "/Patient" "")) 401)
  (check-equal? (refuse-headers (decide a '() "GET" "/Patient" "")) '(("WWW-Authenticate" . "Bearer")))
  (check-equal? (refuse-headers (decide a (h "nope") "GET" "/Patient" "")) '(("WWW-Authenticate" . "Bearer error=\"invalid_token\"")))
  (check-pred permit? (decide a (h tok) "GET" "/Patient/1" ""))
  (check-equal? (refuse-status (decide a (h tok) "DELETE" "/Patient/1" "")) 403)
  (check-equal? (refuse-status (decide a (h tok) "GET" "/Condition" "")) 403)
  (check-equal? (refuse-status (decide a (h tok) "POST" "/$sql-run" "")) 403)
  (check-pred permit? (decide a (h tok) "GET" "/Observation" ""))
  ;; screening: a search of Observations keeps those the restriction finds; an include of a type
  ;; not granted is left out
  (define p (decide a (h tok) "GET" "/Observation" ""))
  (define (ask type q) (if (equal? type "Observation") '("lab") '()))
  (define bundle (hasheq 'resourceType "Bundle" 'type "searchset" 'total 3
                         'entry (list (hasheq 'resource (hasheq 'resourceType "Observation" 'id "lab"))
                                      (hasheq 'resource (hasheq 'resourceType "Observation" 'id "vital"))
                                      (hasheq 'resource (hasheq 'resourceType "Condition" 'id "c1")))))
  (define-values (st out) (screen p "GET" "/Observation" 200 (jsexpr->bytes bundle) ask))
  (define kept (bytes->jsexpr out))
  (check-equal? (for/list ([e (hash-ref kept 'entry)]) (hash-ref (hash-ref e 'resource) 'id)) '("lab"))
  (check-false (hash-ref kept 'total #f))
  (define-values (st2 _o2) (screen p "GET" "/Observation/vital" 200 (jsexpr->bytes (hasheq 'resourceType "Observation" 'id "vital")) ask))
  (check-equal? st2 403)
  (define-values (st3 _o3) (screen p "GET" "/Observation/lab" 200 (jsexpr->bytes (hasheq 'resourceType "Observation" 'id "lab")) ask))
  (check-equal? st3 200)
  ;; a patient/ scope: held to the token's patient through the compartment given
  (define c (hash "Observation" '("subject" "performer")))
  (define pa (make-authority '() #:compartment c))
  (define ptok (issue! pa "app" (list (read-scope "patient/*.rs")) #:patient "85"))
  (define pp (decide pa (h ptok) "GET" "/Observation" ""))
  (check-pred permit? pp)
  (define asked '())
  (define (pask type q) (set! asked (cons q asked)) (if (member '("subject" . "Patient/85") q) '("mine") '()))
  (define obs (hasheq 'resourceType "Bundle" 'type "searchset"
                      'entry (list (hasheq 'resource (hasheq 'resourceType "Observation" 'id "mine"))
                                   (hasheq 'resource (hasheq 'resourceType "Observation" 'id "theirs"))
                                   (hasheq 'resource (hasheq 'resourceType "Medication" 'id "m1")))))
  (define-values (pst pout) (screen pp "GET" "/Observation" 200 (jsexpr->bytes obs) pask))
  (check-equal? (for/list ([e (hash-ref (bytes->jsexpr pout) 'entry)]) (hash-ref (hash-ref e 'resource) 'id)) '("mine" "m1")
                "another patient's Observation is left out; a Medication is in no compartment")
  (check-equal? (length asked) 2 "one search a compartment parameter")
  (define-values (pst2 _po2) (screen pp "GET" "/Observation/theirs" 200 (jsexpr->bytes (hasheq 'resourceType "Observation" 'id "theirs")) pask))
  (check-equal? pst2 403)
  (check-equal? (refuse-status (decide pa (h (issue! pa "app" (list (read-scope "patient/Observation.cruds")) #:patient "85")) "POST" "/Observation" "")) 403
                "a write under a patient/ scope to a type in the compartment"))
