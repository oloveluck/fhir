#lang racket/base

;;; scaffold.rkt — what a guide says that the server generated from it does not enforce.
;;; (The first pass of `raco fhir-server build`, store/build.rkt, which compiles these statements
;;; to code; the words "gap" and "kind" are this module's, not the build's.)
;;;
;;; A server generated from a guide (ig-server.rkt) enforces the guide's formal parts: its
;;; profiles, their constraints, the interactions and searches its server statement names. A
;;; guide says more than that, in places of several kinds, and this module lists each such
;;; statement as a GAP, quoting it and saying where it stands, so that someone (a person, a coding
;;; agent) can fill it and check the fill. It interprets no prose: it finds, quotes and points.
;;;
;;; Data definitions
;;;   A Gap is (guide-gap id kind conformance actor source text state)
;;;     id          : string   "<kind>-<n>", numbered in the order found (deterministic)
;;;     kind        : one of
;;;       'capability  a requirement of the server statement the server does not run (ig-capability.rkt)
;;;       'operation   an OperationDefinition of the guide that no registered operation implements
;;;       'obligation  an `obligation` extension on an element of the guide's profiles
;;;       'prose       a sentence holding SHALL or SHOULD in the server statement or a profile
;;;       'constraint  a constraint of the guide's profiles the validator cannot evaluate, or only in part
;;;       'requirement a Requirements resource of the guide (its statements are not read here)
;;;     conformance : a code of conformance-expectation (SHALL, SHOULD, MAY, SHOULD-NOT) | #f
;;;     actor       : string | #f   whose obligation it is, as the guide STATES it: the server
;;;                   statement's mode for what it holds, an obligation's actors; #f when nothing says
;;;     source      : jsexpr   (hasheq 'artifact "Type/id" ['path p] ['field f] ['type t]), `type` the
;;                   resource type the statement is about, when the guide says it
;;;     text        : string   the guide's words, quoted, or what the formal statement asks
;;;     state       : one of 'not-served 'no-logic 'not-acted 'not-read 'not-evaluated 'partly
;;;   A Resource is (cons file-name jsexpr), as fhir/package's read-package answers.

(require racket/contract racket/list racket/string racket/match
         fhir/kernel/extension-definition
         (only-in fhir/core/r4/extensions ext:obligation)
         (only-in fhir/core/r4/codes code:restful-capability-mode codes:conformance-expectation code:conformance-expectation
                  code:type-derivation-rule code:structure-definition-kind)
         (only-in fhir/kernel/code-set code-set-codes)
         (only-in fhirpath/parser/parse parse-fhirpath)
         (only-in fhirpath/functions function-known?)
         (only-in "ig-capability.rkt" gap? gap-type gap-what gap-name gap-expectation gap-reason))

(struct guide-gap (id kind conformance actor source text state) #:transparent)

(provide
 (struct-out guide-gap)
 (contract-out
  [guide-gaps (->* ((listof (cons/c string? hash?)) (or/c hash? #f) (listof gap?) (-> string? boolean?))
                   (#:server-mode (or/c string? #f))
                   (listof guide-gap?))]
  [gap->jsexpr (-> guide-gap? hash?)]
  [gaps-summary (-> (listof guide-gap?) string?)]
  [prose-sentences (-> string? (listof (cons/c string? string?)))]))

;; ---- conformance words --------------------------------------------------------------------------

(define SHALL (code:conformance-expectation "SHALL"))
(define SHOULD (code:conformance-expectation "SHOULD"))
(define SHOULD-NOT (code:conformance-expectation "SHOULD-NOT"))
(define MAY (code:conformance-expectation "MAY"))

;; the words prose writes for the two obligations (MAY grants, it does not oblige)
(define conformance-word
  (pregexp (format "\\b(~a|~a)(\\s+NOT)?\\b" SHALL SHOULD)))

;; prose-sentences : markdown -> (listof (cons conformance sentence))
;; each sentence of the text that holds SHALL or SHOULD, with the strongest it holds; a sentence is
;; cut at a line break and at an end of sentence followed by space; list marks and emphasis are
;; taken off, the words are not touched otherwise
(define (prose-sentences text)
  (for*/list ([line (in-list (regexp-split #rx"\r?\n" text))]
              [s (in-list (regexp-split #px"(?<=[.!?])\\s+(?=[A-Z*\\[(`])" line))]
              [clean (in-value (string-trim (regexp-replace* #px"\\*\\*|__|^\\s*(?:[-*+]|[0-9]+\\.)\\s+" s "")))]
              [c (in-value (sentence-conformance clean))] #:when c)
    (cons c clean)))

;; sentence-conformance : string -> conformance | #f   SHALL before SHOULD; SHOULD NOT apart
(define (sentence-conformance s)
  (define ms (regexp-match* conformance-word s #:match-select values))
  (cond [(null? ms) #f]
        [(for/or ([m (in-list ms)]) (equal? (cadr m) SHALL)) SHALL]
        [(for/and ([m (in-list ms)]) (caddr m)) SHOULD-NOT]
        [else SHOULD]))

;; ---- the guide's resources ----------------------------------------------------------------------

;; artifact : jsexpr -> string   "Type/id"
(define (artifact r) (format "~a/~a" (hash-ref r 'resourceType "?") (hash-ref r 'id "?")))

;; own-profiles : (listof Resource) -> (listof jsexpr)   the guide's profiles (constraints on a type)
(define (own-profiles resources)
  (for/list ([r (in-list (map cdr resources))]
             #:when (and (equal? (hash-ref r 'resourceType #f) "StructureDefinition")
                         (equal? (hash-ref r 'derivation #f) (code:type-derivation-rule "constraint"))))
    r))

;; differential : StructureDefinition -> (listof element)
(define (differential sd)
  (let ([d (hash-ref sd 'differential #f)]) (if (hash? d) (hash-ref d 'element '()) '())))

;; unversioned : canonical -> string
(define (unversioned c) (car (string-split c "|")))

;; actor-name : (hash url -> ActorDefinition) canonical -> string
;; an obligation's actor by its title when the guide holds its definition, else the last step of
;; its url; the url follows in brackets
(define (actor-name actors c)
  (define url (unversioned c))
  (define def (hash-ref actors url #f))
  (define name (or (and def (or (hash-ref def 'title #f) (hash-ref def 'name #f)))
                   (last (string-split url "/"))))
  (format "~a (~a)" name url))

;; resource-type-of : StructureDefinition -> string | #f   the resource type a profile is of (an
;; extension's or a datatype's profile is of no resource)
(define (resource-type-of sd)
  (and (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource")) (hash-ref sd 'type #f)))

;; with-type : source (or/c string #f) -> source   the resource type the statement is about, when known
(define (with-type source type) (if (string? type) (hash-set source 'type type) source))

;; ---- each kind of gap ---------------------------------------------------------------------------
;; A Found is (list kind conformance actor source text state): a gap before it is numbered.

;; capability-found : Gap -> Found
(define (capability-found g)
  (list 'capability (gap-expectation g) (code:restful-capability-mode "server")
        (with-type (hasheq 'artifact "CapabilityStatement" 'path (format "~a ~a" (gap-type g) (gap-what g)))
                   (and (not (equal? (gap-type g) "*")) (gap-type g)))
        (format "~a ~a ~a: ~a" (gap-type g) (gap-what g) (gap-name g) (gap-reason g))
        'not-served))

;; operation-found : (listof Resource) (url -> Boolean) (listof string) -> (listof Found)
;; the guide's OperationDefinitions that nothing implements and the server statement does not name
;; (those it names are capability gaps already)
(define (operation-found resources implemented? named)
  (for/list ([r (in-list (map cdr resources))]
             #:when (equal? (hash-ref r 'resourceType #f) "OperationDefinition")
             #:unless (implemented? (hash-ref r 'url ""))
             #:unless (member (hash-ref r 'url "") named))
    (list 'operation #f #f (hasheq 'artifact (artifact r))
          (format "$~a: ~a" (hash-ref r 'code "?") (or (hash-ref r 'description #f) (hash-ref r 'title #f) ""))
          'no-logic)))

;; obligation-found : (listof jsexpr) (hash url -> ActorDefinition) -> (listof Found)
;; one an obligation extension on an element of a profile's differential
(define (obligation-found profiles actors)
  (for*/list ([sd (in-list profiles)]
              [el (in-list (differential sd))]
              [ob (in-list (extensions-of el ext:obligation))]
              [code (in-list (part-values ob ext:obligation "code"))])
    (define level (car (string-split code ":")))
    (define who (part-values ob ext:obligation "actor"))
    (define doc (part-value ob ext:obligation "documentation"))
    (list 'obligation
          (and (member level (code-set-codes codes:conformance-expectation)) level)
          (if (null? who) #f (string-join (for/list ([a (in-list who)]) (actor-name actors a)) "; "))
          (with-type (hasheq 'artifact (artifact sd) 'path (hash-ref el 'id (hash-ref el 'path "?"))) (resource-type-of sd))
          (string-append code " " (hash-ref el 'id (hash-ref el 'path "?")) (if doc (string-append ": " doc) ""))
          'not-acted)))

;; text-fields : jsexpr -> (listof (cons path markdown))
;; every `documentation` and `description` in a server statement, with where it stands
(define (text-fields j [path ""])
  (define (step k) (string-append path (if (equal? path "") "" ".") (symbol->string k)))
  ;; an entry by what names it: a resource by its type (rest.resource[Patient]), a search parameter
  ;; or an operation by its name (searchParam[patient]), else as it stands
  (define (entry-path p x)
    (define key (and (hash? x) (if (regexp-match? #rx"resource$" p) (hash-ref x 'type #f) (hash-ref x 'name #f))))
    (if (string? key) (format "~a[~a]" p key) p))
  (cond [(hash? j)
         (for*/list ([(k v) (in-hash j)]
                     [found (in-list
                             (cond [(and (memq k '(documentation description)) (string? v)) (list (cons (step k) v))]
                                   [(list? v) (append-map (lambda (x) (text-fields x (entry-path (step k) x))) v)]
                                   [else (text-fields v (entry-path (step k) v))]))])
           found)]
        [else '()]))

;; statement-prose : jsexpr server-mode -> (listof Found)
(define (statement-prose cs mode)
  (for*/list ([f (in-list (sort (text-fields cs) string<? #:key car))]
              [s (in-list (prose-sentences (cdr f)))])
    (list 'prose (car s) mode
          (with-type (hasheq 'artifact (artifact cs) 'path (car f))
                     (let ([m (regexp-match #rx"^rest[.]resource\\[([A-Za-z]+)\\]" (car f))]) (and m (cadr m))))
          (cdr s) 'not-read)))

;; profile-prose : (listof jsexpr) -> (listof Found)
;; the profile's description and purpose, and each differential element's definition, comment and
;; requirements
(define (profile-prose profiles)
  (for*/list ([sd (in-list profiles)]
              [place (in-list (append (for/list ([k (in-list '(description purpose))]) (list #f k (hash-ref sd k #f)))
                                      (for*/list ([el (in-list (differential sd))]
                                                  [k (in-list '(definition comment requirements))])
                                        (list (hash-ref el 'id #f) k (hash-ref el k #f)))))]
              #:when (string? (caddr place))
              [s (in-list (prose-sentences (caddr place)))])
    (list 'prose (car s) #f
          (let ([h (with-type (hasheq 'artifact (artifact sd) 'field (symbol->string (cadr place))) (resource-type-of sd))])
            (if (car place) (hash-set h 'path (car place)) h))
          (cdr s) 'not-read)))

;; calls : fhirpath-ast -> (listof symbol)   every function the expression calls
(define (calls ast)
  (cond [(struct? ast)
         (define v (struct->vector ast))
         (append (if (eq? (vector-ref v 0) 'struct:fp-call) (list (vector-ref v 2)) '())
                 (append-map calls (cdr (vector->list v))))]
        [(pair? ast) (append (calls (car ast)) (calls (cdr ast)))]
        [else '()]))

;; constraint-state : expression -> (values state why) | (values #f #f)
;; what the validator does with a constraint's expression: nothing (it does not parse, or calls a
;; function FHIRPath lacks); part of it (`resolve()` follows a reference inside the resource or its
;; Bundle only; `memberOf()` is given no terminology in a constraint); or all of it (#f)
(define (constraint-state expr)
  (define ast (with-handlers ([exn:fail? (lambda (_) #f)]) (parse-fhirpath expr)))
  (define cs (if ast (calls ast) '()))
  (define unknown (filter (lambda (n) (not (function-known? n))) cs))
  (cond [(not ast) (values 'not-evaluated "the expression is not FHIRPath")]
        [(pair? unknown) (values 'not-evaluated (format "FHIRPath has no ~a()" (car unknown)))]
        [(memq 'memberOf cs) (values 'not-evaluated "memberOf() is given no terminology in a constraint")]
        [(memq 'resolve cs) (values 'partly "resolve() finds only what is inside the resource or its Bundle")]
        [else (values #f #f)]))

;; constraint-found : (listof jsexpr) -> (listof Found)
(define (constraint-found profiles)
  (for*/list ([sd (in-list profiles)]
              [el (in-list (differential sd))]
              [c (in-list (hash-ref el 'constraint '()))]
              #:when (string? (hash-ref c 'expression #f))
              [st (in-value (call-with-values (lambda () (constraint-state (hash-ref c 'expression))) cons))]
              #:when (car st))
    (list 'constraint #f #f
          (with-type (hasheq 'artifact (artifact sd) 'path (hash-ref el 'id "?") 'field (hash-ref c 'key "?")) (resource-type-of sd))
          (format "~a: ~a [~a]" (hash-ref c 'key "?") (hash-ref c 'human "") (cdr st))
          (car st))))

;; requirement-found : (listof Resource) -> (listof Found)
;; a Requirements resource (R5's), or one an R4 guide carries as a Basic, named not read
(define (requirement-found resources)
  (for/list ([r (in-list (map cdr resources))]
             #:when (or (equal? (hash-ref r 'resourceType #f) "Requirements")
                        (and (equal? (hash-ref r 'resourceType #f) "Basic")
                             (regexp-match? #rx"Requirements" (format "~a" (hash-ref r 'code "")))))
             )
    (list 'requirement #f #f (hasheq 'artifact (artifact r))
          (format "a Requirements resource~a: its statements are not read here"
                  (if (equal? (hash-ref r 'resourceType #f) "Basic") " carried as Basic" ""))
          'not-read)))

;; ---- all of them --------------------------------------------------------------------------------

;; guide-gaps : (listof Resource) server-statement (listof Gap) (url -> Boolean) -> (listof Gap)
;; every gap of the guide: `cs` is the statement the server serves (#f: none), `capability` what
;; ig-capability found it does not run, `implemented?` whether an operation of that canonical runs
(define (guide-gaps resources cs capability implemented? #:server-mode [mode (code:restful-capability-mode "server")])
  (define profiles (own-profiles resources))
  (define actors
    (for/hash ([r (in-list (map cdr resources))]
               #:when (equal? (hash-ref r 'resourceType #f) "ActorDefinition")
               #:when (string? (hash-ref r 'url #f)))
      (values (hash-ref r 'url) r)))
  (define named-ops
    (if cs
        (for*/list ([rest (in-list (hash-ref cs 'rest '()))]
                    [holder (in-list (cons rest (hash-ref rest 'resource '())))]
                    [op (in-list (hash-ref holder 'operation '()))]
                    #:when (string? (hash-ref op 'definition #f)))
          (unversioned (hash-ref op 'definition)))
        '()))
  (define found
    (append (map capability-found capability)
            (operation-found resources implemented? named-ops)
            (obligation-found profiles actors)
            (if cs (statement-prose cs mode) '())
            (profile-prose profiles)
            (constraint-found profiles)
            (requirement-found resources)))
  (define counts (make-hasheq))
  (for/list ([f (in-list found)])
    (define kind (car f))
    (hash-update! counts kind add1 0)
    (apply guide-gap (format "~a-~a" kind (hash-ref counts kind)) f)))

;; gap->jsexpr : Gap -> jsexpr
(define (gap->jsexpr g)
  (for/fold ([h (hasheq 'id (guide-gap-id g) 'kind (symbol->string (guide-gap-kind g))
                        'source (guide-gap-source g) 'text (guide-gap-text g)
                        'state (symbol->string (guide-gap-state g)))])
            ([k (in-list '(conformance actor))]
             [v (in-list (list (guide-gap-conformance g) (guide-gap-actor g)))]
             #:when v)
    (hash-set h k v)))

;; gaps-summary : (listof Gap) -> string   a table: each kind by conformance, then each actor
(define (gaps-summary gaps)
  (define kinds '(capability operation obligation prose constraint requirement))
  (define levels (list SHALL SHOULD SHOULD-NOT MAY))
  (define (count pred) (length (filter pred gaps)))
  (define rows
    (for/list ([k (in-list kinds)])
      (define of (lambda (g) (eq? (guide-gap-kind g) k)))
      (append (list (symbol->string k) (count of))
              (for/list ([l (in-list levels)]) (count (lambda (g) (and (of g) (equal? (guide-gap-conformance g) l)))))
              (list (count (lambda (g) (and (of g) (not (member (guide-gap-conformance g) levels)))))))))
  (define actors (sort (remove-duplicates (map (lambda (g) (or (guide-gap-actor g) "(not stated)")) gaps)) string<?))
  (string-append
   (format "~a gaps\n" (length gaps))
   (format "~a~a~a~a~a~a~a\n" (pad "kind" 12) (pad "all" 6) (pad SHALL 7) (pad SHOULD 8) (pad SHOULD-NOT 12) (pad MAY 5) "none")
   (string-append*
    (for/list ([r (in-list rows)])
      (format "~a~a~a~a~a~a~a\n" (pad (list-ref r 0) 12) (pad (list-ref r 1) 6) (pad (list-ref r 2) 7)
              (pad (list-ref r 3) 8) (pad (list-ref r 4) 12) (pad (list-ref r 5) 5) (list-ref r 6))))
   (format "~a distinct texts\n" (length (remove-duplicates (map guide-gap-text gaps))))
   "by actor, as the guide states it (a sentence of the server statement may be about its clients)\n"
   (string-append*
    (for/list ([a (in-list actors)])
      (format "  ~a ~a\n" (pad (count (lambda (g) (equal? (or (guide-gap-actor g) "(not stated)") a))) 6) a)))))

;; pad : any natural -> string
(define (pad x n) (let ([s (format "~a" x)]) (string-append s (make-string (max 1 (- n (string-length s))) #\space))))

(module+ test
  (require rackunit json)
  ;; prose: one sentence a conformance, the strongest
  (check-equal? (prose-sentences "The server SHALL support read. It MAY page.\n* Clients SHOULD NOT cache.")
                (list (cons SHALL "The server SHALL support read.") (cons SHOULD-NOT "Clients SHOULD NOT cache.")))
  (check-equal? (prose-sentences "A **SHALL** or SHOULD here.") (list (cons SHALL "A SHALL or SHOULD here.")))
  (check-equal? (prose-sentences "Nothing obliges; shall is not the word.") '())
  ;; constraints
  (define-values (s1 w1) (constraint-state "name.exists()"))
  (check-false s1)
  (define-values (s2 w2) (constraint-state "subject.resolve() is Patient"))
  (check-eq? s2 'partly)
  (define-values (s3 w3) (constraint-state "a.isInteger()"))
  (check-eq? s3 'not-evaluated)
  (define-values (s4 w4) (constraint-state "a.( b"))
  (check-eq? s4 'not-evaluated)
  ;; a small guide: a profile with an obligation, a constraint, prose; a statement; an operation
  (define ob
    (hasheq 'url (extension-definition-url ext:obligation)
            'extension (list (hasheq 'url "code" 'valueCode "SHALL:populate")
                             (hasheq 'url "actor" 'valueCanonical "http://x/ActorDefinition/Creator|1.0"))))
  (define sd (hasheq 'resourceType "StructureDefinition" 'id "p" 'derivation "constraint"
                     'description "Systems SHALL send a name."
                     'differential (hasheq 'element (list (hasheq 'id "Patient.name" 'path "Patient.name" 'extension (list ob)
                                                                 'constraint (list (hasheq 'key "p-1" 'human "h" 'expression "x.resolve().exists()")))))))
  (define actor (hasheq 'resourceType "ActorDefinition" 'id "c" 'url "http://x/ActorDefinition/Creator" 'title "Creator"))
  (define cs (hasheq 'resourceType "CapabilityStatement" 'id "s"
                     'rest (list (hasheq 'mode "server" 'documentation "The server SHALL keep history."
                                         'resource (list (hasheq 'type "Patient" 'documentation "It SHOULD search by name."))))))
  (define od (hasheq 'resourceType "OperationDefinition" 'id "o" 'url "http://x/OperationDefinition/o" 'code "go" 'description "Do it."))
  (define gs (guide-gaps (list (cons "sd" sd) (cons "a" actor) (cons "cs" cs) (cons "od" od)) cs '() (lambda (_) #f)))
  (check-equal? (map guide-gap-id gs)
                '("operation-1" "obligation-1" "prose-1" "prose-2" "prose-3" "constraint-1"))
  (check-equal? (guide-gap-actor (second gs)) "Creator (http://x/ActorDefinition/Creator)")
  (check-equal? (guide-gap-conformance (second gs)) SHALL)
  (check-equal? (guide-gap-text (third gs)) "The server SHALL keep history.")
  (check-equal? (hash-ref (guide-gap-source (fourth gs)) 'path) "rest.resource[Patient].documentation")
  (check-eq? (guide-gap-state (sixth gs)) 'partly)
  ;; an operation the server implements, or that the statement names, is no operation gap
  (check-equal? (length (guide-gaps (list (cons "od" od)) #f '() (lambda (u) (equal? u "http://x/OperationDefinition/o")))) 0)
  (check-true (string? (jsexpr->string (gap->jsexpr (second gs)))))
  (check-regexp-match #rx"6 gaps" (gaps-summary gs)))
