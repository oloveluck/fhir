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
;;;     type; one at the system level (`/$op`) needs `r` on `*`; so does a path this layer does
;;;     not read (a CDS Hooks call). Their answers are not screened (an operation may read any
;;;     patient's data), so they need a scope of no patient context and no restriction;
;;;   - a transaction's or batch's entry needs what its url asks AND what the resource it
;;;     carries is (the store writes the resource's own type); an absolute url, or one this
;;;     layer does not read, is the system level; an entry's read is answered inside the
;;;     response Bundle, which is not screened, so it needs an unrestricted scope too;
;;;   - a write under a scope with `?param=value` restrictions is refused (whether a resource not
;;;     yet stored meets a search is not asked);
;;;   - a read under restricted scopes is answered 403 when the resource meets none of them, and
;;;     so is a conditional read answered 304 (its ETag says the resource's version); a search's
;;;     and a history's entries the token may not see are left out, and their `total` (a count
;;;     of what the server holds, the token's or not) is said only when nothing counted is
;;;     restricted. A version read (vread) is held to the resource as it is now.
;;; A patient/ scope is held to its token's patient (scopes-and-launch-context.md: patient-specific
;;; scopes "allow access to specific data about a single patient"): what it grants on a type is
;;; what it grants restricted to the Patient compartment (auth/compartment.rkt, FHIR's own
;;; CompartmentDefinition), so it is a restricted scope like any other. A type in no patient's
;;; compartment (Medication, Organization, Practitioner) is not limited by it: decided here, as the
;;; reference server does; but Bundle and Binary, which FHIR's definition lists as it lists
;;; Medication and which hold other resources' content whatever patient it is about, are reached
;;; by no patient/ scope. A write under a patient/ scope to a type in the compartment is refused,
;;; as any restricted write is.
;;; A Need is (need type letter screened?)   type: a resource type, or "*" for the system level;
;;;   screened?: whether `screen` holds the answer to the grant
;;; The user's own resource: scopes-and-launch-context.md's table says `openid fhirUser` is
;;; "Permission to retrieve information about the current logged-in user", and the app is to
;;; "treat the `fhirUser` claim as the URL of a FHIR resource representing the current user". So a
;;; token granted both may read (`GET /Type/id`, nothing else) the resource its fhirUser names
;;; (the grant's user, which auth/launch.rkt records only then), whatever its resource scopes say.
;;;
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
  ;; exports? : Permit type -> boolean   whether the grant reads and searches every resource of the
  ;; type, with no restriction: what a bulk export of the type needs (Bulk Data's statement: the
  ;; server "SHALL limit the data returned to only those FHIR resources for which the client is
  ;; authorized"; an export is not screened)
  [exports? (-> permit? string? boolean?)]
  [screen (-> permit? string? string? exact-integer? bytes?
              (-> string? (listof (cons/c string? string?)) (listof string?))
              (values exact-integer? bytes?))]))

(struct need (type letter screened?) #:transparent)
(struct pass () #:transparent)
(struct refuse (status outcome headers) #:transparent)
(struct permit (grant needs compartment) #:transparent)

;; ---- what a request needs --------------------------------------------------------------------------
(define (segments path) (filter (lambda (s) (not (string=? s ""))) (string-split path "/")))
(define (operation? s) (regexp-match? #rx"^[$]" s))
(define (type-name? s) (regexp-match? #px"^[A-Z][A-Za-z]+$" s))
(define (letter code) (or (letter-for code) (error 'enforce "no permission grants ~a" code)))
;; screened / unscreened : type interaction-code -> Need   whether `screen` holds the answer
(define (screened type code) (need type (letter code) #t))
(define (unscreened type code) (need type (letter code) #f))

(define (needs-of method path body)
  (define segs (segments path))
  (match segs
    [(list "metadata") 'public]
    [(list ".well-known" _ ...) 'public]
    [_ (interaction-needs method segs body)]))

;; interaction-needs : method (listof segment) body -> (listof Need)
(define (interaction-needs method segs body)
  (match* (method segs)
    [((code:http-verb "GET") '()) (list (screened "*" (code:restful-interaction "search-system")))]
    [((code:http-verb "POST") '()) (bundle-needs body)]
    [(_ (list "_history")) (list (screened "*" (code:restful-interaction "history-system")))]
    [(_ (list (? operation?))) (list (unscreened "*" (code:restful-interaction "read")))]
    [(_ (list (? type-name? t) (? operation?))) (list (unscreened t (code:restful-interaction "read")))]
    [(_ (list (? type-name? t) _ (? operation?))) (list (unscreened t (code:restful-interaction "read")))]
    [(_ (list (? type-name? t) "_history")) (list (screened t (code:restful-interaction "history-type")))]
    [((code:http-verb "POST") (list (? type-name? t) "_search")) (list (screened t (code:restful-interaction "search-type")))]
    [((code:http-verb "GET") (list (? type-name? t))) (list (screened t (code:restful-interaction "search-type")))]
    [((code:http-verb "POST") (list (? type-name? t))) (list (screened t (code:restful-interaction "create")))]
    [((or (code:http-verb "PUT") (code:http-verb "PATCH")) (list (? type-name? t) _ ...)) (list (screened t (code:restful-interaction "update")))]
    [((code:http-verb "DELETE") (list (? type-name? t) _ ...)) (list (screened t (code:restful-interaction "delete")))]
    [((code:http-verb "GET") (list (? type-name? t) _)) (list (screened t (code:restful-interaction "read")))]
    [((code:http-verb "GET") (list (? type-name? t) _ "_history" _ ...)) (list (screened t (code:restful-interaction "vread")))]
    ;; anything else (a CDS Hooks call, a path this layer does not read): the system level, and
    ;; its answer is not screened
    [(_ _) (list (unscreened "*" (code:restful-interaction "read")))]))

;; system-need : method -> Need   what an entry asks at a url this layer does not read
(define (system-need method)
  (need "*" (match method
              [(code:http-verb "GET") (letter (code:restful-interaction "search-system"))]
              [(code:http-verb "POST") (letter (code:restful-interaction "create"))]
              [(code:http-verb "DELETE") (letter (code:restful-interaction "delete"))]
              [_ (letter (code:restful-interaction "update"))])
        #f))

;; bundle-needs : body -> (listof Need)   a transaction's or batch's entries, each as its own
;; request: what its url asks, and what the resource it carries is (the store writes the
;; resource's own type, whatever the url says). An entry's read is answered inside the response
;; Bundle, which is not screened; an absolute url or one this layer does not read is the system level.
(define (bundle-needs body)
  (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr body)))
  (cond
    [(and (hash? js) (member (hash-ref js 'type #f) (list (code:bundle-type "transaction") (code:bundle-type "batch"))))
     (remove-duplicates
      (append*
       (for/list ([e (in-list (hash-ref js 'entry '()))] #:when (hash? e))
         (define req (let ([r (hash-ref e 'request (hasheq))]) (if (hash? r) r (hasheq))))
         (define method (let ([m (hash-ref req 'method #f)]) (if (string? m) m (code:http-verb "GET"))))
         (define url (let ([u (hash-ref req 'url "")]) (if (string? u) u "")))
         (define segs (segments (car (string-split url "?" #:trim? #f))))
         (define from-url
           (if (or (regexp-match? #rx"^[A-Za-z][A-Za-z0-9+.-]*:" url) (null? segs))
               (list (system-need method))
               (for/list ([n (in-list (interaction-needs method segs ""))])
                 (if (member (need-letter n) read-letters) (struct-copy need n [screened? #f]) n))))
         (define resource (hash-ref e 'resource #f))
         (define from-resource
           (match method
             [(or (code:http-verb "POST") (code:http-verb "PUT"))
              #:when (and (hash? resource) (string? (hash-ref resource 'resourceType #f)))
              (list (screened (hash-ref resource 'resourceType)
                              (if (equal? method (code:http-verb "POST")) (code:restful-interaction "create") (code:restful-interaction "update"))))]
             [_ '()]))
         (append from-url from-resource))))]
    [else (list (system-need (code:http-verb "POST")))]))

(define read-letters (list (letter (code:restful-interaction "read")) (letter (code:restful-interaction "search-type"))))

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
     (define c (authority-compartment a))
     (cond
       [(not g)
        ;; RFC 6750 section 3: a WWW-Authenticate challenge; invalid_token when one was given
        (refuse 401 (outcome (code:issue-type "login") (if token "the access token is not valid, or has expired" "an access token is required"))
                (list (cons "WWW-Authenticate" (if token "Bearer error=\"invalid_token\"" "Bearer"))))]
       [(own-user-read? g method path) (permit g needs c)]
       [else
        (define missing (for/list ([n (in-list needs)] #:unless (grants? g n c)) n))
        (if (null? missing)
            (permit g needs c)
            (refuse 403 (outcome (code:issue-type "forbidden")
                                 (format "the access token grants no ~a"
                                         (string-join (for/list ([n (in-list missing)])
                                                        (format "~a on ~a~a" (need-letter n) (need-type n)
                                                                (if (need-screened? n) "" " without restriction")))
                                                      ", ")))
                    '()))])]))

;; grants? : Grant Need Compartment -> boolean
;;   a read or search: any scope that grants the letter (`screen` holds the answer to it);
;;   a request whose answer is not screened: a scope of no patient context and no restriction;
;;   a write: a scope that grants the type unrestricted
(define (grants? g n c)
  (define gs (allowing (grant-scopes g) n))
  (cond
    [(null? gs) #f]
    [(not (need-screened? n)) (ormap open-scope? gs)]
    [(member (need-letter n) read-letters) #t]
    [else (ormap (lambda (s) (member '() (queries-of g s (need-type n) c))) gs)]))

(define (open-scope? s) (and (not (equal? (scope-context s) patient-context)) (null? (scope-query s))))

;; exports? : Permit type -> boolean
(define (exports? p type)
  (and (grants? (permit-grant p) (unscreened type (code:restful-interaction "read")) (permit-compartment p))
       (grants? (permit-grant p) (unscreened type (code:restful-interaction "search-type")) (permit-compartment p))))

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
;; the types that hold other resources' content whatever patient it is about (a Bundle's entries,
;; a Binary's bytes): FHIR's Patient compartment lists both without a parameter, as it lists
;; Medication; decided here, a patient/ scope reaches neither
(define closed-to-patients '("Bundle" "Binary"))   ; type names, as "OperationOutcome" is here

;; queries-of : Grant Scope type Compartment -> (listof query)   the searches, any of which finds
;; what the scope grants of the type: its own restriction, and for a patient/ scope that and the
;; patient's compartment (a query each compartment parameter); '() of them when a patient/ scope
;; has no patient to hold it to, or the type is closed to patient scopes
(define (queries-of g s type c)
  (cond
    [(not (equal? (scope-context s) patient-context)) (list (scope-query s))]
    [(not (grant-patient g)) '()]
    [(member type closed-to-patients) '()]
    [(and (not (equal? type "*")) (in-compartment c type (grant-patient g)))
     => (lambda (ps) (for/list ([p (in-list ps)]) (append (scope-query s) (list p))))]
    [else (list (scope-query s))]))

(define patient-context "patient")   ; a scope context (fhir/smart/spec's `scope-contexts`)

;; restrictions : Grant type letter Compartment -> 'all | 'none | (listof query) | #f   what the
;; grant lets one see of a type: everything, nothing (its scopes reach none of it), what one of the
;; searches finds; #f when no scope grants the letter on the type at all
(define (restrictions g type letter c)
  (define gs (granting (grant-scopes g) type letter))
  (define qs (append* (for/list ([s (in-list gs)]) (queries-of g s type c))))
  (cond [(null? gs) #f]
        [(null? qs) 'none]
        [(member '() qs) 'all]
        [else qs]))

;; seen-of : ask type ids Restrictions -> 'all | (listof id)   which of the ids the grant sees
(define (seen-of ask type ids rs)
  (match rs
    ['all 'all]
    [(or 'none #f) '()]
    [qs (meeting ask type ids qs)]))

;; meeting : ask type ids queries -> (listof id)   the ids some query finds among them
(define (meeting ask type ids queries)
  (if (null? ids)
      '()
      (remove-duplicates
       (filter (lambda (i) (member i ids))   ; what the server found, among the ids asked about
        (append* (for/list ([q (in-list queries)])
                  (ask type (append (list (cons "_id" (string-join ids ",")) (cons "_count" (number->string (length ids)))) q))))))))

;; entry-key : entry -> (cons type id) | #f   which resource a Bundle entry is: its resource, else
;; (a deleted version in a history) its request's url
(define (entry-key e)
  (define r (hash-ref e 'resource #f))
  (cond
    [(and (hash? r) (string? (hash-ref r 'resourceType #f)) (string? (hash-ref r 'id #f)))
     (cons (hash-ref r 'resourceType) (hash-ref r 'id))]
    [else
     (define req (hash-ref e 'request #f))
     (define url (and (hash? req) (hash-ref req 'url #f)))
     (match (and (string? url) (segments url))
       [(list (? type-name? t) id _ ...) (cons t id)]
       [_ #f])]))

(define listing-types (list (code:bundle-type "searchset") (code:bundle-type "history")))
(define (operation-outcome-entry? e)
  (let ([r (hash-ref e 'resource #f)]) (and (hash? r) (equal? (hash-ref r 'resourceType #f) "OperationOutcome"))))

(define (screen p method path status bs ask)
  (define g (permit-grant p))
  (define c (permit-compartment p))
  (define js (and (= status 200) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr bs))))
  (cond
    ;; a conditional read answered "not modified" says the resource's version: held as the read is
    [(and (= status 304) (equal? method (code:http-verb "GET")))
     (match (segments path)
       [(list (? type-name? t) id _ ...)
        (if (visible? g c ask t id "r" method path) (values status bs) (values 403 (forbidden t id)))]
       [_ (values status bs)])]
    [(not (hash? js)) (values status bs)]
    [(and (equal? (hash-ref js 'resourceType #f) "Bundle") (member (hash-ref js 'type #f) listing-types))
     (define entries (filter hash? (hash-ref js 'entry '())))
     (define keys (for/list ([e (in-list entries)]) (and (not (operation-outcome-entry? e)) (entry-key e))))
     (define by-type
       (for/fold ([h (hash)]) ([k (in-list keys)] #:when k)
         (hash-update h (car k) (lambda (ids) (cons (cdr k) ids)) '())))
     (define asked-type (match (segments path) [(list (? type-name? t) _ ...) t] [_ #f]))
     (define rs-of
       (for/hash ([type (in-list (remove-duplicates (append (hash-keys by-type) (if asked-type (list asked-type) '()))))])
         (values type (restrictions g type "s" c))))
     (define visible
       (for/hash ([(type ids) (in-hash by-type)])
         (values type (seen-of ask type ids (hash-ref rs-of type)))))
     (define kept
       (for/list ([e (in-list entries)] [k (in-list keys)]
                  #:when (or (operation-outcome-entry? e)
                             (and k (let ([v (hash-ref visible (car k))]) (or (eq? v 'all) (member (cdr k) v))))))
         e))
     ;; a total counts what the server holds, the token's or not: said only when nothing it counts
     ;; is restricted (a system-level listing: when the grant restricts nothing)
     (define total-ok?
       (and (for/and ([rs (in-hash-values rs-of)]) (eq? rs 'all))
            (or asked-type (for/and ([s (in-list (grant-scopes g))]) (open-scope? s)))))
     (define out (let* ([j (hash-set js 'entry kept)] [j (if total-ok? j (hash-remove j 'total))]) j))
     (if (equal? out js) (values status bs) (values status (jsexpr->bytes out)))]
    [(and (string? (hash-ref js 'resourceType #f)) (string? (hash-ref js 'id #f)) (equal? method (code:http-verb "GET")))
     (define type (hash-ref js 'resourceType))
     (define id (hash-ref js 'id))
     (if (visible? g c ask type id "r" method path) (values status bs) (values 403 (forbidden type id)))]
    [else (values status bs)]))

;; visible? : … -> boolean   whether the grant sees the resource: its fhirUser's, an unrestricted
;; grant, one some restriction finds; a resource of a type no scope grants the letter on is an
;; answer the decision already allowed (an operation's, which needed an open scope)
(define (visible? g c ask type id letter method path)
  (define rs (restrictions g type letter c))
  (or (own-user-read? g method path)
      (not rs)
      (eq? (seen-of ask type (list id) rs) 'all)
      (pair? (seen-of ask type (list id) rs))))

(define (forbidden type id)
  (jsexpr->bytes (outcome (code:issue-type "forbidden") (format "~a/~a meets none of the token's restrictions on ~a" type id type))))

(module+ test
  (require rackunit)
  (check-equal? (needs-of "GET" "/metadata" "") 'public)
  (check-equal? (needs-of "GET" "/.well-known/smart-configuration" "") 'public)
  (check-equal? (needs-of "GET" "/Patient/1" "") (list (need "Patient" "r" #t)))
  (check-equal? (needs-of "GET" "/Patient/1/_history/2" "") (list (need "Patient" "r" #t)))
  (check-equal? (needs-of "GET" "/Patient/1/_history" "") (list (need "Patient" "r" #t)))
  (check-equal? (needs-of "GET" "/Patient" "") (list (need "Patient" "s" #t)))
  (check-equal? (needs-of "POST" "/Patient/_search" "") (list (need "Patient" "s" #t)))
  (check-equal? (needs-of "GET" "/Patient/_history" "") (list (need "Patient" "s" #t)))
  (check-equal? (needs-of "POST" "/Patient" "") (list (need "Patient" "c" #t)))
  (check-equal? (needs-of "PUT" "/Patient/1" "") (list (need "Patient" "u" #t)))
  (check-equal? (needs-of "PATCH" "/Patient/1" "") (list (need "Patient" "u" #t)))
  (check-equal? (needs-of "DELETE" "/Patient/1" "") (list (need "Patient" "d" #t)))
  (check-equal? (needs-of "GET" "/DocumentReference/$docref" "") (list (need "DocumentReference" "r" #f)))
  (check-equal? (needs-of "POST" "/$sql-run" "") (list (need "*" "r" #f)))
  (check-equal? (needs-of "GET" "/_history" "") (list (need "*" "s" #t)))
  (check-equal? (needs-of "POST" "/" (jsexpr->string (hasheq 'resourceType "Bundle" 'type "transaction"
                                                            'entry (list (hasheq 'request (hasheq 'method "PUT" 'url "Patient/1"))
                                                                         (hasheq 'request (hasheq 'method "POST" 'url "Observation"))
                                                                         (hasheq 'request (hasheq 'method "GET" 'url "Condition?patient=1"))))))
                (list (need "Patient" "u" #t) (need "Observation" "c" #t) (need "Condition" "s" #f)))
  ;; the entry's resource is needed as well as its url; an absolute url is the system level
  (check-equal? (needs-of "POST" "/" (jsexpr->string (hasheq 'resourceType "Bundle" 'type "transaction"
                                                            'entry (list (hasheq 'request (hasheq 'method "POST" 'url "Medication")
                                                                                 'resource (hasheq 'resourceType "Observation"))
                                                                         (hasheq 'request (hasheq 'method "POST" 'url "http://evil/Observation"))))))
                (list (need "Medication" "c" #t) (need "Observation" "c" #t) (need "*" "c" #f)))
  (check-equal? (needs-of "POST" "/cds-services/opioid" "") (list (need "*" "r" #f)) "a path this layer does not read")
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
                "a write under a patient/ scope to a type in the compartment")
  ;; a transaction whose url names a type the scope may write and whose resource is another
  (define wtok (issue! pa "app" (list (read-scope "patient/*.cruds")) #:patient "85"))
  (check-equal? (refuse-status (decide pa (h wtok) "POST" "/"
                                       (jsexpr->string (hasheq 'resourceType "Bundle" 'type "transaction"
                                                               'entry (list (hasheq 'request (hasheq 'method "POST" 'url "Medication")
                                                                                    'resource (hasheq 'resourceType "Observation"
                                                                                                      'subject (hasheq 'reference "Patient/99"))))))))
                403)
  ;; operations and hooks: their answers are not screened, so a patient/ scope calls none
  (check-equal? (refuse-status (decide pa (h ptok) "POST" "/$sql-run" "")) 403)
  (check-equal? (refuse-status (decide pa (h ptok) "POST" "/Measure/$evaluate-measure" "")) 403)
  (check-equal? (refuse-status (decide pa (h ptok) "POST" "/cds-services/opioid" "")) 403)
  (check-pred permit? (decide pa (h (issue! pa "svc" (list (read-scope "system/*.rs")))) "POST" "/Measure/$evaluate-measure" ""))
  ;; a Bundle or a Binary under a patient/ scope: nothing
  (define-values (bst _bo) (screen pp "GET" "/Bundle/b1" 200 (jsexpr->bytes (hasheq 'resourceType "Bundle" 'id "b1" 'type "document")) pask))
  (check-equal? bst 403)
  ;; a history is screened as a search is, a deleted version by its request's url
  (define hist (hasheq 'resourceType "Bundle" 'type "history" 'total 3
                       'entry (list (hasheq 'resource (hasheq 'resourceType "Observation" 'id "mine"))
                                    (hasheq 'resource (hasheq 'resourceType "Observation" 'id "theirs"))
                                    (hasheq 'request (hasheq 'method "DELETE" 'url "Observation/theirs")))))
  (define-values (hst hout) (screen pp "GET" "/Observation/_history" 200 (jsexpr->bytes hist) pask))
  (check-equal? (for/list ([e (hash-ref (bytes->jsexpr hout) 'entry)]) (hash-ref (hash-ref e 'resource) 'id)) '("mine"))
  (check-false (hash-ref (bytes->jsexpr hout) 'total #f))
  ;; a count over everyone is not said to a restricted token, even with no entry to leave out
  (define-values (cst cout) (screen pp "GET" "/Observation" 200 (jsexpr->bytes (hasheq 'resourceType "Bundle" 'type "searchset" 'total 4711)) pask))
  (check-false (hash-ref (bytes->jsexpr cout) 'total #f))
  (define-values (cst2 cout2) (screen p "GET" "/Patient" 200 (jsexpr->bytes (hasheq 'resourceType "Bundle" 'type "searchset" 'total 7)) ask))
  (check-equal? (hash-ref (bytes->jsexpr cout2) 'total) 7 "an unrestricted type keeps its total")
  ;; a conditional read answered 304 is held as the read is
  (define-values (nst _no) (screen pp "GET" "/Observation/theirs" 304 #"" pask))
  (check-equal? nst 403))
