#lang racket/base

;;; build.rkt — a FHIR server compiled from an implementation guide, all of it.
;;;
;;; A guide is StructureDefinitions, OperationDefinitions, a server statement and terminology,
;;; which ig-server.rkt compiles to a server, and English: what its profiles and statement say a
;;; server or a record SHALL or SHOULD do beyond what those parts state. This module compiles the
;;; English too. Its passes:
;;;   1. read the guide: its package, the server generated from it, and every statement in English
;;;      the generated server does not enforce (scaffold.rkt finds and quotes them);
;;;   2. the formal parts are compiled by ig-server.rkt (at `serve`);
;;;   3. the compiler sets aside what no server code is for (a client's obligation, advice); the
;;;      other statements are compiled by a coding agent: the units that need it (a resource type,
;;;      an operation, the guide as a whole; new, changed or failing) go to a command the caller
;;;      names, together (more sessions only past `current-session-size`), in three passes a round,
;;;      each a session of its own: the TEST pass writes tests from the statements alone; the CODE
;;;      pass writes code into the build directory — Racket, or CQL where a rule reads as CQL — to
;;;      make them pass, or declines a statement with a reason (it may add tests, not change the
;;;      test pass's: they are put back; it may dispute one, which goes back to the test pass); the
;;;      REVIEW pass reads each new decline and agrees or disagrees (a disagreement goes back to the
;;;      code pass; one that stands is said);
;;;   4. the code is checked as a compiler checks a program: each file loads, no rule refuses or
;;;      raises on one of the guide's own examples, each test answers as it expects, each rule has a
;;;      test that it refuses and the generated server alone accepts (else the rule adds nothing),
;;;      and each statement is implemented or declined; a statement held by tests alone is a claim
;;;      about the generated server, which the tests check (a write it refuses, a request it
;;;      answers); what fails goes back to the agent, round by round;
;;;   5. `serve` links it: the generated server, each rule holding every write of its type, each
;;;      operation answered by its code.
;;; A build is kept in its directory with a lock (build.lock): for each statement, its words, where
;;; it stands, the code that implements it and what the check said; for each unit, a hash of its
;;; statements. A unit whose statements have not changed and whose code passes is not given to the
;;; agent again, so a second build of an unchanged guide is deterministic and quick.
;;;
;;; Data definitions
;;;   A Statement is (statement id unit text where conformance)
;;;     id   : "s" + 8 hex digits of the SHA-1 of where and text (stable while the words are)
;;;     unit : a resource type | "$<code>" (an operation) | "guide"
;;;     where: "<Type>/<id> [path] [field]"   conformance : SHALL | SHOULD | ... | #f
;;;   A Guide is (guide ref tgz core-tgz name version fhir-version resources examples statements
;;;                     unserved)
;;;     unserved : (listof string)   requirements of the server statement the generated server does
;;;                not run (said, not compiled: they are the server's, not code's)
;;;     elsewhere : (listof actor)   an actor named by each obligation that is another actor's (a
;;;                document's creator, a consumer): said, not compiled
;;;     capability : the server statement chosen (#f: the guide's own)
;;;     errors : (jsexpr DataSource -> (listof string))   what the generated server, without code,
;;;                says of a write (empty: it accepts it)
;;;     served-operations : (listof code)   the guide's operations the generated server answers itself
;;;   A Code is (code file lang kind type op satisfies problem run library)
;;;     lang : 'racket | 'cql | #f (not code the build runs);  kind : 'rule | 'operation
;;;     type : a rule's resource type;  op : an operation's code (a CQL operation: its file's stem)
;;;     satisfies : (listof statement-id);  problem : string | #f (it does not load)
;;;     run : a Racket rule's `check` or operation's `run`, else #f;  library : a CQL Library | #f
;;;   A Verdict is 'accept | 'undecided | (list 'refuse message-or-#f) | (list 'error message)
;;;   A State is (state statement status by detail)
;;;     status : 'implemented 'declined 'disputed 'set-aside 'unmet 'open 'failing;  by : (listof file);  detail : string | #f
;;;       disputed: declined, and the review disagrees with that reason (reviewed.json): said
;;;       set-aside: the compiler's own decline (set-aside-reason); unmet: tests of the generated
;;;       server alone (no code) that it fails: a gap of the server, said, not the agent's to fix
;;;   A Test (tests/*.json) is a write test {statement, write, previous?, data?, expect: accept|refuse},
;;;     an operation test {statement, operation, inputs, subject?, data?, expect: {name: value}}, or a
;;;     request test {statement, request: {method, url, body?}, data?, expect: {status?, ids?, total?}}
;;;   A Build is (build dir codes declined tests libraries texts reviews)   what serving and checking read
;;;     reviews : (hash id -> (hasheq 'declined reason 'verdict "agree" | "disagree: …"))   reviewed.json

(require racket/contract racket/list racket/string racket/file racket/path racket/port json file/sha1
         (only-in fhir/standalone-names standalone? as-run)
         fhir/package fhir/data-source fhir/expression fhir/context fhir/operation
         fhir/kernel/extension-definition
         (only-in fhir/sd/sd-index current-sd-packages)
         (only-in fhir/reasoning/cpg/extensions ext:cqf-library)
         (only-in fhir/reasoning/constraints subject-of)
         (only-in fhir/core/r4/codes code:operation-parameter-use)
         (only-in cql/library library-resource)
         fhir/store/rule-kit
         "scaffold.rkt" "ig-plan.rkt"
         (only-in db query-rows)
         (only-in "fhir-sqlite.rkt" open-fhir-store call-with-store-transaction)
         (only-in "fhir-engine.rkt" fhir-delete!)
         (only-in "ig-server.rkt" make-ig-server ig-server-gaps ig-server-plan implemented-url?
                  ig-server-write-errors ig-server-put! ig-server-app ig-server-store)
         (only-in fhir/http/server answer response-status response-body)
         (only-in fhir/reasoning/defined-operation logic-defined?))

(struct statement (id unit text where conformance) #:transparent)
(struct guide (ref tgz core-tgz name version fhir-version resources examples statements unserved elsewhere
                   capability errors served-operations) #:transparent)
(struct code (file lang kind type op satisfies problem run library) #:transparent)
(struct state (statement status by detail) #:transparent)
(struct build (dir codes declined tests libraries texts reviews) #:transparent)

(provide
 current-session-size
 (struct-out statement) (struct-out guide) (struct-out state) (struct-out build) (struct-out code)
 (contract-out
  [read-guide (->* (path-string?) (#:capability (or/c string? #f) #:ref (or/c string? #f)) guide?)]
  [build-guide! (->* (guide? path-string?)
                     (#:capability (or/c string? #f) #:agent (or/c string? #f) #:rounds exact-positive-integer?
                      #:timeout (and/c real? positive?) #:say (-> string? any))
                     (values (listof state?) (listof string?)))]
  [open-build (-> path-string? build?)]
  [check-build (-> build? guide? (listof state?))]
  [loose-problems (-> build? guide? (listof string?))]
  [build-lock (-> path-string? hash?)]
  [build-refusals (-> build? hash? (or/c hash? #f) data-source? (listof string?))]
  [build-operations (-> build? (listof hash?) (listof operation?))]
  [elsewhere-note (-> guide? string?)]
  [build-summary (->* (guide? (listof state?)) ((listof string?)) string?)]
  [state->jsexpr (-> state? hash?)]
  [statement->jsexpr (-> statement? hash?)]
  [set-aside-reason (-> statement? (or/c string? #f))]
  [build-readme string?]))

(define use:out (code:operation-parameter-use "out"))

;; ---- pass 1: the guide --------------------------------------------------------------------------

;; read-guide : package-file -> Guide   (the server generated from it is made in a store of its
;; own and removed: what is kept is what it does not run)
(define (read-guide tgz #:capability [capability #f] #:ref [ref #f])
  (define db (path->string (make-temporary-file "fhir-build-~a.db")))
  (define srv (make-ig-server (open-fhir-store db) tgz #:validate? #f #:capability capability))
  (define unserved (ig-server-gaps srv))
  (define plan (ig-server-plan srv))
  (for ([f (in-list (list db (string-append db "-wal") (string-append db "-shm")))])
    (when (file-exists? f) (delete-file f)))
  (define-values (_m resources examples) (read-package tgz))
  (define held? (ig-plan-derived? plan))
  ;; an operation has code when it is registered, when the generated server builds it itself (US
  ;; Core's $docref) or when its definition names a Library that answers it (`cqf-library`)
  (define registered (for/hash ([o (in-list (registered-operations))]) (values (operation-url o) #t)))
  (define ods (for/hash ([r (in-list (map cdr resources))]
                         #:when (equal? (hash-ref r 'resourceType #f) "OperationDefinition"))
                (values (hash-ref r 'url "") r)))
  (define (implemented? url)
    (or (hash-ref registered url #f) (implemented-url? url) (logic-defined? (hash-ref ods url #f))))
  (define gaps (guide-gaps resources (and (not held?) (ig-plan-ig-cs plan)) unserved implemented?))
  ;; every operation the guide defines that nothing implements is compiled, whether or not the
  ;; server statement names it; a requirement of the statement that such an operation be served is
  ;; then met by the code, and not said
  (define ops (for/list ([r (in-list (map cdr resources))]
                         #:when (equal? (hash-ref r 'resourceType #f) "OperationDefinition")
                         #:unless (implemented? (hash-ref r 'url "")))
                r))
  (define op-codes (map (lambda (od) (hash-ref od 'code "")) ops))
  (guide (or ref (path->string tgz)) tgz (ig-plan-core-tgz plan) (ig-plan-name plan) (ig-plan-version plan)
         (ig-plan-fhir-version plan) (map cdr resources) (map cdr examples)
         (remove-duplicates (append (map operation-statement ops) (filter-map gap->statement gaps)) #:key statement-id)
         (for/list ([g (in-list gaps)]
                    #:when (eq? (guide-gap-kind g) 'capability)
                    #:unless (let ([m (regexp-match #rx"^[A-Za-z*]+ operation ([A-Za-z0-9_-]+):" (guide-gap-text g))])
                               (and m (member (cadr m) op-codes))))
           (guide-gap-text g))
         (for/list ([g (in-list gaps)] #:when (and (eq? (guide-gap-kind g) 'obligation) (not (gap->statement g))))
           (guide-gap-actor g))
         capability
         ;; the server is kept for this (its store is gone: a write's validation reads none)
         (lambda (js data) (ig-server-write-errors srv js #:data data))
         (for/list ([od (in-hash-values ods)] #:when (implemented? (hash-ref od 'url ""))) (hash-ref od 'code ""))))

;; operation-statement : OperationDefinition -> Statement   the operation, to be answered by code
(define (operation-statement od)
  (define where (format "OperationDefinition/~a" (hash-ref od 'id "?")))
  (define text (format "$~a: ~a" (hash-ref od 'code "?") (or (hash-ref od 'description #f) (hash-ref od 'title #f) "")))
  (statement (statement-id-of where text) (string-append "$" (hash-ref od 'code "?")) text where #f))

;; statement-id-of : where text -> string
(define (statement-id-of where text)
  (string-append "s" (substring (sha1 (open-input-string (string-append where "\n" text))) 0 8)))

;; gap->statement : Gap -> Statement | #f   what code can enforce: a sentence, an obligation of
;; the server (or of no one named), a constraint the validator cannot evaluate; not a requirement of
;; the server statement (the server's own), an operation (operation-statement makes those) or a
;; Requirements resource (its statements are not read)
(define (gap->statement g)
  (define src (guide-gap-source g))
  (define kind (guide-gap-kind g))
  (define actor (guide-gap-actor g))
  (and (memq kind '(prose constraint obligation))
       (or (not (eq? kind 'obligation)) (not actor) (regexp-match? #rx"(?i:server)" actor))
       (let* ([where (string-join (filter string? (list (hash-ref src 'artifact "?") (hash-ref src 'path #f) (hash-ref src 'field #f))) " ")]
              [text (guide-gap-text g)]
              [unit (if (string? (hash-ref src 'type #f)) (hash-ref src 'type) "guide")])
         (statement (statement-id-of where text) unit text where (guide-gap-conformance g)))))

;; set-aside-reason : Statement -> string | #f   what the compiler declines itself, by what the
;; statement is (its conformance word; a client named and no server), so that the agent is given
;; only what code could be for. Not a profile's description: a guide may state its rules there.
;; An agent that implements one anyway is checked as for any other.
(define (set-aside-reason s)
  (define c (statement-conformance s))
  (define text (statement-text s))
  (cond
    [(and (string? c) (regexp-match? #rx"^(SHOULD|MAY)" c))
     (format "~a: advice a write may break; a rule would refuse what the guide allows" c)]
    [(and (regexp-match? #px"(?i:\\b(clients?|client applications?|requesters?|requestors?)\\b)" text)
          ;; "systems" (plural) is an actor ("certifying systems SHALL"); "the system and code" is a code's
          (not (regexp-match? #px"(?i:\\b(servers?|systems)\\b)" text)))
     "a requirement of the client: no write or request this server answers shows it"]
    [else #f]))

(define (statement->jsexpr s)
  (for/fold ([h (hasheq 'id (statement-id s) 'unit (statement-unit s) 'text (statement-text s) 'where (statement-where s))])
            ([k (in-list '(conformance))] [v (in-list (list (statement-conformance s)))] #:when v)
    (hash-set h k v)))

;; ---- what the directory holds -------------------------------------------------------------------

(define build-readme #<<README
# A FHIR server built from its implementation guide

`raco fhir-server build <guide> -o <this directory>` compiled the guide's profiles, operations,
terminology and server statement to a server, and gave the statements the guide makes in English,
which those parts do not enforce, to a coding agent, all of them together (more sessions only for
a very large guide), in three passes, each a session of its own: a test pass writes tests from the
statements; a code pass writes code that makes them pass, or declines a statement; a review pass
reads each decline. This directory is what they wrote and what the compiler checked; `raco fhir-server serve
<this directory>` serves the guide with it. `build.lock` says, for each statement, the code that
implements it.

## Rules: `rules/`

A rule is asked of every create and update of one resource type. It is given the record being
written (FHIR JSON), the version the server held (none on a create) and the server's records as
they would stand with the write made. It answers: accept, refuse (with a message), or undecided.
A file names the statements it implements by their ids (`build.lock`, or the prompt the agent was
given); one file may implement several. A Racket rule that refuses with a statement's own words is
reported with that statement's id, otherwise with every id the file implements.

Racket (`rules/<name>.rkt`):

```racket
#lang racket/base
(require fhir/store/rule-kit)
(provide type satisfies check)
(define type "Patient")
(define satisfies '("s1a2b3c4d"))
;; check : target previous records -> #t | #f | message | 'undecided
(define (check target previous records)
  (or (hash-has-key? target 'birthDate) "A patient SHALL have a birth date."))
```

`records` reads the server's records: `records-all`, `records-read`, `records-of-patient`
(fhir/store/rule-kit).

CQL (`rules/<Type>Rules.cql`), where a rule reads as CQL: a Library with parameters `target` and
`previous` of that type and a define named by each statement id it implements; true accepts,
false refuses, null decides nothing. A define in `context Patient` reads the written record's
patient's records (with the write made); one after `context Unfiltered` reads every record.

```cql
library EncounterRules version '1'
using FHIR version '4.0.1'
include FHIRHelpers version '4.0.1'

parameter "target" Encounter
parameter "previous" Encounter

context Patient

define "s5e6f7a8b":
  target.status != 'in-progress'
    or not exists ([Encounter] E
                    where E.id != target.id and E.status = 'in-progress')
```

## Operations: `operations/`

An operation the guide defines with no logic is answered by code. Racket provides `operation`
(its code, without `$`), `satisfies` and `run`: `(run inputs subject records)` is given the `in`
parameters (a hash of name to a list of values) and the resource it is called on (or #f), and
answers a hash of its `out` parameters. CQL:
`operations/<Code>Operation.cql`, a define for each `out` parameter: it implements the
operation's statement.

## Tests: `tests/*.json`

A test, or a list of them, each naming its `statement`. `previous` and `data` may be left out.

- A write: `{"statement": id, "write": resource, "previous": resource, "data": [resource...],
  "expect": "accept" | "refuse"}`.
- An operation: `{"statement": id, "operation": code, "inputs": {name: [value...]}, "subject":
  resource, "data": [resource...], "expect": {name: value}}`.
- A request, answered by the whole server over HTTP (the generated server with this directory's
  code): `{"statement": id, "data": [resource...], "request": {"method": "GET", "url":
  "Observation?patient=Patient/a&code=1234-5", "body": resource}, "expect": {"status": 200,
  "ids": ["Observation/o1"], "total": 1}}`. The data is stored first (each needs an `id`; the
  server must accept it) and removed after. `expect` may hold any of the three: `ids` are the
  resources of the answer (a search's entries, or the resource itself); with no `status`, any 2xx.

Each rule needs a write test it refuses whose record the generated server alone accepts: that is
what shows the rule adds something. A record the server refuses already (its profiles, an
invariant) shows nothing about the rule, and the check fails it.

A statement the generated server already holds is shown by tests with no code: a write test that
expects `refuse` and that the server refuses, a request test it answers as expected. Search
behaviour ("the server SHALL support …") is shown this way. When the server does not do what such
a request test expects, the statement is reported `unmet`: a gap of the generated server, not of
this directory.

The test pass's files are listed in `build.lock` (`tests`). During a build the code pass may add
tests in files of its own but not change those: a change is put back. A code pass that thinks one
is wrong says why in `disputes.json`, `{"tests/<file>.json": "why"}`, and the test pass is given it
the next round: it corrects the test or keeps it.

## Declined: `declined.json`

`{"<statement id>": "why this server does not enforce it"}`: something no write or request shows.
Do not decline a statement because the generated server holds it: show it with a test.

Each decline is reviewed: `reviewed.json` keeps, for each, the reason reviewed and the verdict,
`agree` or `disagree: why`. A disagreement goes back to the code pass; one that stands is said, as
`disputed`, a warning. A new reason is reviewed again.

The compiler sets aside, itself, what no server code is for: SHOULD and MAY (advice a write may
break) and requirements of clients alone. Those are not given to you.

## What the compiler checks

Each file loads; no rule refuses or raises on one of the guide's own examples (in
`.build/guide/example/`); each test answers as it expects; each rule has a test it refuses that
the generated server accepts; each statement is implemented by some file, held by tests, or
declined. The guide's resources are in `.build/guide/`. `raco fhir-server build <guide>
-o <this directory>` without `--agent` runs the check alone and calls no agent (`build.lock`
names the guide); it exits 1 when something fails.

README
  )

;; read-json-file : path default -> jsexpr
(define (read-json-file p default)
  (if (file-exists? p) (with-handlers ([exn:fail? (lambda (_) default)]) (call-with-input-file p read-json)) default))

;; files-in : dir (listof extension) -> (listof path)
(define (files-in d exts)
  (if (directory-exists? d)
      (sort (for/list ([f (in-list (directory-list d #:build? #t))]
                       #:when (file-exists? f)
                       #:when (member (path-get-extension* f) exts))
              f)
            string<? #:key path->string)
      '()))
;; source-files : dir -> (listof path)   every file an agent put there but hidden and backup files
(define (source-files d)
  (if (directory-exists? d)
      (sort (for/list ([f (in-list (directory-list d #:build? #t))]
                       #:when (file-exists? f)
                       #:unless (regexp-match? #rx"^[.]|~$" (path->string (file-name-from-path f))))
              f)
            string<? #:key path->string)
      '()))
(define (path-get-extension* f)
  (let ([m (regexp-match #rx"[.]([a-z]+)$" (path->string f))]) (and m (cadr m))))

(define-namespace-anchor anchor)

;; racket-code : file kind -> Code   the module loaded in a namespace of its own (a file the agent
;; has changed is read again), sharing this process's rule kit
(define (racket-code f kind)
  (with-handlers ([exn:fail? (lambda (e) (code f 'racket kind #f #f '() (first-line (exn-message e)) #f #f))])
    (define ns (make-base-namespace))
    (namespace-attach-module (namespace-anchor->namespace anchor) 'fhir/store/rule-kit ns)
    (define (get name) (parameterize ([current-namespace ns]) (dynamic-require (path->complete-path f) name (lambda () #f))))
    (define satisfies (get 'satisfies))
    (define-values (type op run)
      (if (eq? kind 'rule) (values (get 'type) #f (get 'check)) (values #f (get 'operation) (get 'run))))
    (define problem
      (cond [(not (and (list? satisfies) (andmap string? satisfies))) "provides no `satisfies`: a list of statement ids"]
            [(and (eq? kind 'rule) (not (string? type))) "provides no `type`: the resource type its writes are of"]
            [(and (eq? kind 'operation) (not (string? op))) "provides no `operation`: its code"]
            [(not (procedure? run)) (format "provides no `~a` procedure" (if (eq? kind 'rule) "check" "run"))]
            [else #f]))
    (code f 'racket kind type op (if (list? satisfies) satisfies '()) problem run #f)))

;; cql-code : file kind ids -> Code   a rules Library implements the defines named by a statement id
;; that are not `null`; an operations Library is named <Code>Operation
(define (cql-code f kind ids)
  (define text (file->string f))
  (define lib (with-handlers ([exn:fail? (lambda (_) #f)]) (library-resource text #:library-base library-base)))
  (define stem (let ([m (regexp-match #rx"^(.*)(Rules|Operation)[.]cql$" (path->string (file-name-from-path f)))]) (and m (cadr m))))
  (define names (defined-names text))
  (cond
    [(not lib) (code f 'cql kind #f #f '() "is no CQL library (it has no `library` declaration)" #f #f)]
    [(not stem) (code f 'cql kind #f #f '() (format "is named <Type>Rules.cql or <Code>Operation.cql") #f lib)]
    [(eq? kind 'rule)
     (code f 'cql 'rule stem #f (filter (lambda (n) (and (member n ids) (not (open-define? text n)))) names) #f #f lib)]
    [else (code f 'cql 'operation #f stem '() #f #f lib)]))

(define library-base "http://localhost/build")
(define (first-line s) (car (string-split (string-append s "\n") "\n")))

;; defined-names : cql-text -> (listof string)
(define (defined-names text)
  (map cadr (regexp-match* #px"(?m:^define\\s+\"([^\"]+)\"\\s*:)" text #:match-select values)))
;; open-define? : cql-text name -> boolean   still `null`
(define (open-define? text name)
  (regexp-match? (pregexp (format "(?m:^define\\s+\"~a\"\\s*:\\s*null\\s*$)" (regexp-quote name))) text))
;; unfiltered-define? : cql-text name -> boolean   the last `context` before it is Unfiltered
(define (unfiltered-define? text name)
  (define at (regexp-match-positions (pregexp (format "(?m:^define\\s+\"~a\"\\s*:)" (regexp-quote name))) text))
  (define contexts (regexp-match-positions* #px"(?m:^context\\s+([A-Za-z]+))" text #:match-select values))
  (define before (filter (lambda (m) (and at (< (caar m) (caar at)))) contexts))
  (and (pair? before) (let ([m (cadr (last before))]) (equal? (substring text (car m) (cdr m)) "Unfiltered"))))

;; open-build : dir -> Build
(define (open-build dir)
  (define lock (build-lock dir))
  (define ids (map symbol->string (hash-keys (hash-ref lock 'statements (hasheq)))))
  (define texts (for/hash ([(k v) (in-hash (hash-ref lock 'statements (hasheq)))]) (values (symbol->string k) (hash-ref v 'text ""))))
  (define (codes-in sub kind)
    (for/list ([f (in-list (source-files (build-path dir sub)))])
      (case (path-get-extension* f)
        [("rkt") (racket-code f kind)]
        [("cql") (cql-code f kind ids)]
        [else (code f #f kind #f #f '() "is not code the build runs: write it in Racket (.rkt) or CQL (.cql)" #f #f)])))
  (define codes (append (codes-in "rules" 'rule) (codes-in "operations" 'operation)))
  (define tests
    (for*/list ([f (in-list (files-in (build-path dir "tests") '("json")))]
                [t (in-value (read-json-file f '()))]
                [t (in-list (if (list? t) t (list t)))] #:when (hash? t))
      (hash-set t '|file| (format "tests/~a" (file-name-from-path f)))))
  (build dir codes
         (for/hash ([(k v) (in-hash (read-json-file (build-path dir "declined.json") (hasheq)))]) (values (symbol->string k) v))
         tests (filter values (map code-library codes)) texts
         (for/hash ([(k v) (in-hash (read-json-file (build-path dir "reviewed.json") (hasheq)))] #:when (hash? v))
           (values (symbol->string k) v))))

;; build-lock : dir -> jsexpr
(define (build-lock dir) (read-json-file (build-path dir "build.lock") (hasheq)))

;; ---- asking code --------------------------------------------------------------------------------

;; normal : any -> Verdict   what code answered, read as a verdict
(define (normal v)
  (cond [(or (eq? v #t) (eq? v 'accept)) 'accept]
        [(eq? v #f) '(refuse #f)]
        [(string? v) (list 'refuse v)]
        [else 'undecided]))

;; rule-verdict : Build Code statement-id target previous data -> Verdict
;; the rule asked of `data` as it would stand with `target` written
(define (rule-verdict b c id target previous data)
  (define written (if (string? (hash-ref target 'id #f)) target (hash-set target 'id "being-written")))
  (define with-target (layered-data-source (resources->data-source (list written)) data))
  (define (failed e) (list 'error (first-line (exn-message e))))
  (case (code-lang c)
    [(racket) (with-handlers ([exn:fail? failed]) (normal ((code-run c) written previous (records-of with-target))))]
    [(cql) (cql-verdict b c id written previous with-target)]))

;; cql-verdict : Build Code define target previous data -> Verdict
(define (cql-verdict b c id written previous with-target)
  (define parameters
    ((dynamic-require 'cql/fhir-values 'parameters->values)
     (hasheq 'resourceType "Parameters"
             'parameter (append (list (hasheq 'name "target" 'resource written))
                                (if previous (list (hasheq 'name "previous" 'resource previous)) '())))))
  (define unfiltered? (unfiltered-define? (file->string (code-file c)) id))
  (define ctx (make-context #:subject (if unfiltered? #f (subject-of written)) #:data with-target
                            #:content (layered-data-source (resources->data-source (build-libraries b)) with-target)
                            #:parameters parameters))
  (define url (hash-ref (code-library c) 'url))
  (with-handlers ([exn:fail? (lambda (e) (list 'error (first-line (exn-message e))))])
    (define v (run-expression (prepare-expression (hasheq 'language "text/cql-identifier" 'expression id 'reference url)
                                                  (scope (list url) (code-type c)) ctx)
                              ctx))
    (normal (if (or (eq? v #t) (eq? v #f)) v 'undecided))))

;; build-refusals : Build target previous data -> (listof message)
;; the rules of the target's type that refuse it, each with the statement it enforces
(define (build-refusals b target previous data)
  (define type (hash-ref target 'resourceType #f))
  (for*/list ([c (in-list (build-codes b))]
              #:when (and (eq? (code-kind c) 'rule) (not (code-problem c)) (equal? (code-type c) type))
              [ids (in-value (filter (lambda (id) (not (hash-has-key? (build-declined b) id))) (code-satisfies c)))]
              #:when (pair? ids)
              [id (in-list (if (eq? (code-lang c) 'cql) ids (list (car ids))))]
              [v (in-value (rule-verdict b c id target previous data))]
              #:when (and (pair? v) (eq? (car v) 'refuse)))
    (define text (or (cadr v) (hash-ref (build-texts b) id id)))
    (format "~a (~a)" text (if (eq? (code-lang c) 'cql) id (refused-by (build-texts b) text ids)))))

;; refused-by : (hash id -> text) message ids -> string   which statements a Racket rule's refusal is of: one
;; file may implement several and answers one message, so the statement whose words it gives, else
;; every one the file implements
(define (refused-by texts message ids)
  (define (words s) (string-downcase (string-normalize-spaces s)))
  (or (for/first ([id (in-list ids)] #:when (equal? (words message) (words (hash-ref texts id ""))))
        id)
      (string-join ids ", ")))

;; code-outputs : Code inputs subject data -> (or/c hash (list 'error message))   an operation's
;; `run` asked: inputs (hash name -> (listof value)), the answer (hash name -> (listof value))
(define (code-outputs c inputs subject data)
  (define in (for/hasheq ([(k v) (in-hash inputs)]) (values (if (string? k) (string->symbol k) k) v)))
  (define answered
    (case (code-lang c)
      [(racket) (with-handlers ([exn:fail? (lambda (e) (list 'error (first-line (exn-message e))))])
                  (list 'ok ((code-run c) in subject (records-of data))))]
      [else (list 'error "a CQL operation is answered by its Library")]))
  (cond [(eq? (car answered) 'error) answered]
        [(hash? (cadr answered))
         (for/hash ([(k v) (in-hash (cadr answered))])
           (values (if (symbol? k) (symbol->string k) k) (if (list? v) v (list v))))]
        [else (list 'error (format "run answered ~e: answer a hash of the out parameters" (cadr answered)))]))

;; build-operations : Build OperationDefinitions -> (listof operation)
;; each operation of the guide that some code answers: Racket as a procedure; CQL as the
;; definition's logic (cqf-library: its Library must be in the server's store)
(define (build-operations b ods)
  (for*/list ([od (in-list ods)]
              [c (in-value (findf (lambda (c) (and (eq? (code-kind c) 'operation) (not (code-problem c))
                                                   (op-matches? c (hash-ref od 'code ""))))
                                  (build-codes b)))]
              #:when c)
    (case (code-lang c)
      [(cql) ((dynamic-require 'fhir/reasoning/defined-operation 'defined-operation)
              (hash-set od 'extension (append (let ([e (hash-ref od 'extension '())]) (if (list? e) e '()))
                                              (list (extension-json ext:cqf-library (hash-ref (code-library c) 'url))))))]
      [else
       (make-operation od #:subject #f
                       (lambda (inputs subject)
                         (define out (code-outputs c inputs subject (current-data-source)))
                         (when (and (pair? out) (eq? (car out) 'error)) (error 'operation "$~a: ~a" (hash-ref od 'code) (cadr out)))
                         (if (= 1 (hash-count out))
                             (let ([v (car (hash-values out))])
                               (if (and (equal? (car (hash-keys out)) "return") (= 1 (length v))) (car v) out))
                             out)))])))

;; code-op* : Code -> string   the operation's code a file answers ("DoseCountOperation.cql" -> "dose-count"
;; is not recoverable, so a CQL file's stem is compared as written and lower-cased with dashes)
(define (code-op* c)
  (if (eq? (code-lang c) 'cql)
      (string-downcase (regexp-replace* #px"(?<=[a-z0-9])([A-Z])" (or (code-op c) "") "-\\1"))
      (or (code-op c) "")))

;; op-matches? : Code code -> boolean
(define (op-matches? c op)
  (if (eq? (code-lang c) 'cql) (equal? (code-op c) (capitalized op)) (equal? (code-op c) op)))

;; capitalized : string -> string   "dose-count" -> "DoseCount"
(define (capitalized s)
  (string-append* (for/list ([p (in-list (regexp-split #rx"[-_]" s))] #:unless (equal? p ""))
                    (string-append (string-upcase (substring p 0 1)) (substring p 1)))))

;; ---- pass 4: the check --------------------------------------------------------------------------

;; check-build : Build Guide -> (listof State)   one for each of the guide's statements
(define (check-build b g)
  (parameterize ([current-sd-packages (list (guide-tgz g) (guide-core-tgz g))])
    (check-build* b g)))

(define (check-build* b g)
  ;; a live server for request tests, made the first time one is asked, removed at the end
  (define server #f)
  (define (live) (unless server (set! server (request-server b g))) (car server))
  (begin0 (check-build** b g live)
    (when server ((cdr server)))))

(define (check-build** b g live)
  (define examples (guide-examples g))
  (define example-data (resources->data-source examples))
  (define ids (map statement-id (guide-statements g)))
  (define by-id (for/hash ([s (in-list (guide-statements g))]) (values (statement-id s) s)))
  ;; problems : hash statement-id -> (listof (cons file detail))   what each covering file failed
  (define problems (make-hash))
  (define covering (make-hash))
  (define (fail! id c why) (hash-update! problems id (lambda (l) (append l (list (cons (code-file c) why)))) '()))
  (define (covers! id c) (hash-update! covering id (lambda (l) (remove-duplicates (append l (list (code-file c))))) '()))
  (define (tests-for id) (filter (lambda (t) (equal? (hash-ref t 'statement #f) id)) (build-tests b)))
  (define (request-tests id) (filter (lambda (t) (hash-has-key? t 'request)) (tests-for id)))
  (for ([c (in-list (build-codes b))])
    (define claimed (if (and (eq? (code-kind c) 'operation) (eq? (code-lang c) 'cql))
                        (for/list ([s (in-list (guide-statements g))]
                                   #:when (and (string-prefix? (statement-unit s) "$")
                                               (op-matches? c (substring (statement-unit s) 1))))
                          (statement-id s))
                        (code-satisfies c)))
    (for ([id (in-list claimed)]) (covers! id c))
    (cond
      [(code-problem c) (for ([id (in-list claimed)]) (fail! id c (format "does not load: ~a" (code-problem c))))]
      [(eq? (code-kind c) 'rule)
       (for ([id (in-list claimed)] #:when (member id ids))
         (define why (or (advice-refused (hash-ref by-id id #f))
                         (rule-problem b c id examples example-data (tests-for id) (guide-errors g))
                         (requests-problem (live) (request-tests id))))
         (when why (fail! id c why)))]
      [else
       (define why (or (and (member (code-op* c) (guide-served-operations g))
                            (format "the generated server answers $~a itself: code would replace it; show its statements with request tests"
                                    (code-op* c)))
                       (operation-problem b c claimed)
                       (for/or ([id (in-list claimed)]) (requests-problem (live) (request-tests id)))))
       (when why (for ([id (in-list claimed)]) (fail! id c why)))]))
  (for/list ([s (in-list (guide-statements g))])
    (define id (statement-id s))
    (define by (map (lambda (f) (path->string (find-relative-path (simple-form-path (build-dir b)) (simple-form-path f))))
                    (hash-ref covering id '())))
    (define tests (tests-for id))
    (cond
      [(hash-has-key? (build-declined b) id)
       (define why (format "~a" (hash-ref (build-declined b) id)))
       (define against (disagreement b id why))
       (if against
           (state s 'disputed '() (format "~a — the review disagrees: ~a" why against))
           (state s 'declined '() why))]
      [(pair? (hash-ref problems id '()))
       (define p (car (hash-ref problems id)))
       (state s 'failing by (format "~a: ~a" (path->string (file-name-from-path (car p))) (cdr p)))]
      [(pair? by) (state s 'implemented by (let ([n (length tests)]) (format "~a test~a" n (if (= n 1) "" "s"))))]
      ;; tests and no code: a claim that the generated server holds it. A write test is the agent's
      ;; to get right (a write the server does not refuse needs a rule); a request the server
      ;; answers otherwise is the server's gap, said
      [(pair? tests)
       (define (from-tests) (list (string-append "the generated server (" (string-join (remove-duplicates (filter values (map test-file tests))) ", ") ")")))
       (cond
         [(server-writes-problem (guide-errors g) (filter (lambda (t) (hash-has-key? t 'write)) tests))
          => (lambda (why) (state s 'failing (from-tests) why))]
         [(requests-problem (live) (request-tests id)) => (lambda (why) (state s 'unmet (from-tests) why))]
         [(ormap (lambda (t) (not (or (hash-has-key? t 'write) (hash-has-key? t 'request)))) tests)
          (state s 'failing (from-tests) "an operation test with no code answering the operation")]
         [else (state s 'implemented (from-tests) (let ([n (length tests)]) (format "held by the generated server: ~a test~a" n (if (= n 1) "" "s"))))])]
      [(set-aside-reason s) => (lambda (why) (state s 'set-aside '() why))]
      [else (state s 'open '() #f)])))

;; disagreement : Build id reason -> string | #f   what the review said against this very reason
(define (disagreement b id why)
  (define r (hash-ref (build-reviews b) id #f))
  (define v (and r (hash-ref r 'verdict #f)))
  (and (string? v) (equal? (hash-ref r 'declined #f) why) (regexp-match? #rx"^disagree" v)
       (string-trim (regexp-replace #rx"^disagree:?" v ""))))

;; test-file : Test -> string | #f   the file a test was read from (open-build notes it)
(define (test-file t) (hash-ref t '|file| #f))

;; server-writes-problem : errors (listof Test) -> string | #f   each write test with no code
;; behind it answered by the generated server alone
(define (server-writes-problem errors tests)
  (for/or ([t (in-list tests)])
    (define w (hash-ref t 'write))
    (define es (errors w (resources->data-source (hash-ref t 'data '()))))
    (define expect (hash-ref t 'expect "accept"))
    (cond [(and (equal? expect "refuse") (null? es))
           (format "the generated server accepts ~a/~a, which the test expects refused: write a rule that refuses it"
                   (hash-ref w 'resourceType "?") (hash-ref w 'id "?"))]
          [(and (equal? expect "accept") (pair? es))
           (format "the generated server refuses ~a/~a, which the test expects accepted: ~a"
                   (hash-ref w 'resourceType "?") (hash-ref w 'id "?") (car es))]
          [else #f])))

;; request-server : Build Guide -> (cons IgServer cleanup)   the server `serve` would link, over a store
;; of its own: the generated server, the build's rules and operations, its Libraries
(define (request-server b g)
  (define db (path->string (make-temporary-file "fhir-build-check-~a.db")))
  (define-values (_m resources _e)
    (read-package (guide-tgz g) #:select (lambda (f) (regexp-match? #rx"^OperationDefinition-" f))))
  (for ([o (in-list (build-operations b (map cdr resources)))]) (register-operation! o))
  (define srv (parameterize ([current-output-port (open-output-nowhere)] [current-error-port (open-output-nowhere)])
                (make-ig-server (open-fhir-store db) (guide-tgz g) #:capability (guide-capability g) #:url "http://localhost"
                                #:rules (lambda (js previous data) (build-refusals b js previous data)))))
  (for ([lib (in-list (build-libraries b))]) (ig-server-put! srv lib))
  (cons srv (lambda ()
              (for ([f (in-list (list db (string-append db "-wal") (string-append db "-shm")))])
                (when (file-exists? f) (delete-file f))))))

;; requests-problem : IgServer (listof Test) -> string | #f
(define (requests-problem srv tests) (for/or ([t (in-list tests)]) (request-problem srv t)))

;; request-problem : IgServer Test -> string | #f   the test's data stored, its request answered, what
;; it stored removed after (the store's history grows; nothing is stored twice under one version)
(define (request-problem srv t)
  (define store (ig-server-store srv))
  (define (held) (call-with-store-transaction store (lambda (c) (query-rows c "SELECT resource_type, id FROM fhir_resources"))))
  (define before (for/hash ([r (in-list (held))]) (values (vector->list r) #t)))
  (define req (let ([r (hash-ref t 'request)]) (if (hash? r) r (hasheq))))
  (define method (string-upcase (format "~a" (hash-ref req 'method "GET"))))
  (define url (let ([u (format "~a" (hash-ref req 'url ""))]) (if (string-prefix? u "/") u (string-append "/" u))))
  (dynamic-wind
   void
   (lambda ()
     (or (for/or ([r (in-list (hash-ref t 'data '()))] [k (in-naturals 1)] #:when (hash? r))
           (define r* (if (string? (hash-ref r 'id #f)) r (hash-set r 'id (format "data-~a" k))))
           (and (not (eq? (ig-server-put! srv r*) 'ok))
                (format "the generated server refuses the test's data ~a/~a: ~a" (hash-ref r* 'resourceType "?") (hash-ref r* 'id)
                        (let ([es (ig-server-write-errors srv r*)]) (if (pair? es) (car es) "?")))))
         (let* ([body (hash-ref req 'body #f)]
                [resp (answer (ig-server-app srv) method url '(("host" . "localhost") ("content-type" . "application/fhir+json"))
                              (if body (jsexpr->string body) ""))]
                [js (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr (response-body resp)))])
           (expect-problem method url (let ([e (hash-ref t 'expect (hasheq))]) (if (hash? e) e (hasheq))) (response-status resp) js))))
   (lambda ()
     (for ([r (in-list (held))] #:unless (hash-ref before (vector->list r) #f))
       (fhir-delete! store (vector-ref r 0) (vector-ref r 1))))))

;; expect-problem : method url expect status jsexpr -> string | #f   an answer held to what a request
;; test expects: its status (any 2xx when unsaid), the resources it holds (`Type/id`: a Bundle's
;; entries but an OperationOutcome, or the resource itself), a Bundle's total
(define (expect-problem method url expect status js)
  (define (ref r) (format "~a/~a" (hash-ref r 'resourceType "?") (hash-ref r 'id "?")))
  (define ids
    (cond [(and (hash? js) (equal? (hash-ref js 'resourceType #f) "Bundle"))
           (for*/list ([e (in-list (let ([es (hash-ref js 'entry '())]) (if (list? es) es '())))]
                       [r (in-value (and (hash? e) (hash-ref e 'resource #f)))]
                       #:when (and (hash? r) (not (equal? (hash-ref r 'resourceType #f) "OperationOutcome"))))
             (ref r))]
          [(and (hash? js) (string? (hash-ref js 'id #f))) (list (ref js))]
          [else '()]))
  (define got (format "status ~a~a" status (if (null? ids) "" (format " with ~a" (string-join ids ", ")))))
  (define (wrong what) (format "the request ~a ~a expects ~a, got ~a" method url what got))
  (define want-ids (hash-ref expect 'ids #f))
  (or (if (hash-has-key? expect 'status)
          (and (not (equal? (hash-ref expect 'status) status)) (wrong (format "status ~a" (hash-ref expect 'status))))
          (and (not (<= 200 status 299)) (wrong "a 2xx status")))
      (and (list? want-ids) (not (equal? (sort (map (lambda (x) (format "~a" x)) want-ids) string<?) (sort ids string<?)))
           (wrong (if (null? want-ids) "no resources" (string-join (map (lambda (x) (format "~a" x)) want-ids) ", "))))
      (and (hash-has-key? expect 'total) (not (equal? (hash-ref expect 'total) (and (hash? js) (hash-ref js 'total #f))))
           (wrong (format "total ~a" (hash-ref expect 'total))))))

;; advice-refused : Statement|#f -> string | #f   a rule refuses writes, and a SHOULD, SHOULD NOT or
;; MAY says what a write may do: refusing it refuses a write the guide allows
(define (advice-refused s)
  (define c (and s (statement-conformance s)))
  (and (string? c) (regexp-match? #rx"^(SHOULD|MAY)" c)
       (format "is ~a, which a write may break: a rule would refuse what the guide allows (decline it, saying so)" c)))

;; loose-problems : Build Guide -> (listof string)   a file of code that does not load and claims no
;; statement of the guide (the statements' own failures are their states)
(define (loose-problems b g)
  (define ids (map statement-id (guide-statements g)))
  (for/list ([c (in-list (build-codes b))]
             #:when (code-problem c)
             #:unless (ormap (lambda (id) (member id ids)) (code-satisfies c)))
    (format (if (code-lang c) "~a: does not load: ~a" "~a: ~a")
            (path->string (find-relative-path (simple-form-path (build-dir b)) (simple-form-path (code-file c))))
            (code-problem c))))

;; rule-problem : Build Code id examples data tests errors -> string | #f   `errors` is the generated
;; server's verdict on a write without code: a test the rule refuses must be one it accepts, so that
;; the rule shows what it adds (a rule that refuses only what the server refuses already repeats
;; the guide)
(define (rule-problem b c id examples data tests0 errors)
  (define tests (filter (lambda (t) (not (hash-has-key? t 'request))) tests0))
  (define mine (filter (lambda (e) (equal? (hash-ref e 'resourceType #f) (code-type c))) examples))
  (or
   ;; a CQL define that does not translate raises when it is first asked
   (and (eq? (code-lang c) 'cql)
        (let ([v (rule-verdict b c id (hasheq 'resourceType (code-type c) 'id "bare") #f (resources->data-source '()))])
          (and (pair? v) (eq? (car v) 'error) (format "does not run: ~a" (cadr v)))))
   (for/or ([e (in-list mine)])
     (define v (rule-verdict b c id e #f data))
     (and (pair? v)
          (format (if (eq? (car v) 'error) "raises on the guide's example ~a/~a: ~a" "refuses the guide's own example ~a/~a~a")
                  (code-type c) (hash-ref e 'id "?")
                  (if (eq? (car v) 'error) (cadr v) (if (cadr v) (format " (~a)" (cadr v)) "")))))
   (for/or ([t (in-list tests)])
     (define w (hash-ref t 'write #f))
     (cond
       [(not (hash? w)) "a test has no `write`"]
       [(not (equal? (hash-ref w 'resourceType #f) (code-type c))) #f]
       [else
        (define v (rule-verdict b c id w (hash-ref t 'previous #f) (resources->data-source (hash-ref t 'data '()))))
        (define got (cond [(eq? v 'accept) "accept"] [(and (pair? v) (eq? (car v) 'refuse)) "refuse"]
                          [(pair? v) (format "an error: ~a" (cadr v))] [else "undecided"]))
        (and (not (equal? got (hash-ref t 'expect "accept")))
             (format "a test of ~a/~a expects ~a, got ~a" (hash-ref w 'resourceType) (hash-ref w 'id "?") (hash-ref t 'expect "accept") got))]))
   (let ([refusing (filter (lambda (t) (and (equal? (hash-ref t 'expect "accept") "refuse")
                                            (equal? (hash-ref (hash-ref t 'write) 'resourceType #f) (code-type c))))
                           tests)])
     (if (null? refusing)
         "has no test it refuses: write one with a record the generated server accepts and the rule refuses"
         (for/or ([t (in-list refusing)])
           (define w (hash-ref t 'write))
           (define es (errors w (resources->data-source (hash-ref t 'data '()))))
           (and (pair? es)
                (format "the generated server refuses ~a/~a without the rule (~a): a test it refuses must be one the server alone accepts, or the rule adds nothing; when the server holds the statement already, keep the test and remove the rule"
                        (hash-ref w 'resourceType "?") (hash-ref w 'id "?") (car es))))))))

;; operation-problem : Build Code ids -> string | #f   a CQL Library translates; each test of the
;; operation answers what it expects
(define (operation-problem b c ids)
  (cond
    [(eq? (code-lang c) 'cql)
     (define url (hash-ref (code-library c) 'url))
     (define ctx (make-context #:content (resources->data-source (build-libraries b)) #:data (resources->data-source '())))
     (for/or ([n (in-list (defined-names (file->string (code-file c))))])
       (with-handlers ([exn:fail? (lambda (e) (format "does not translate: ~a" (first-line (exn-message e))))])
         (prepare-expression (hasheq 'language "text/cql-identifier" 'expression n 'reference url) (scope (list url) #f) ctx)
         #f))]
    [else
     (for/or ([t (in-list (build-tests b))] #:when (and (member (hash-ref t 'statement #f) ids) (hash-has-key? t 'operation)))
       (define inputs (for/hash ([(k v) (in-hash (hash-ref t 'inputs (hasheq)))]) (values (symbol->string k) (if (list? v) v (list v)))))
       (define out (code-outputs c inputs (hash-ref t 'subject #f) (resources->data-source (hash-ref t 'data '()))))
       (cond
         [(and (pair? out) (eq? (car out) 'error)) (format "a test raises: ~a" (cadr out))]
         [else
          (for/or ([(k v) (in-hash (hash-ref t 'expect (hasheq)))])
            (define got (hash-ref out (symbol->string k) #f))
            (and (not (equal? got (if (list? v) v (list v))))
                 (format "a test expects ~a = ~a, got ~a" k (jsexpr->string v) (if got (jsexpr->string got) "nothing"))))]))]))

;; ---- pass 3: the agent --------------------------------------------------------------------------

;; unit-hash : (listof Statement) -> string
(define (unit-hash ss) (sha1 (open-input-string (string-join (sort (map statement-id ss) string<?) " "))))

;; unit-subject : unit -> string
(define (unit-subject u)
  (cond [(string-prefix? u "$") (format "the operation ~a" u)]
        [(equal? u "guide") "the server as a whole (no one resource type)"]
        [else u]))

;; current-session-size : the most statement text, in characters, one agent session is given
(define current-session-size (make-parameter 100000))

;; in-sessions : (listof (listof Statement)) -> (listof (listof (listof Statement)))
;; units packed in order into sessions of at most `current-session-size` characters of statement
;; text; a unit larger than that is a session of its own
(define (in-sessions units)
  (define (size ss) (for/sum ([s (in-list ss)]) (string-length (statement-text s))))
  (for/fold ([done '()] [now '()] [n 0] #:result (reverse (if (null? now) done (cons (reverse now) done))))
            ([ss (in-list units)])
    (define m (size ss))
    (if (and (pair? now) (> (+ n m) (current-session-size)))
        (values (cons (reverse now) done) (list ss) m)
        (values done (cons ss now) (+ n m)))))

;; statements-text : (listof (listof Statement)) -> string   each unit's statements under what they are about
(define (statements-text units)
  (string-append*
   (for/list ([ss (in-list units)])
     (string-append
      (format "\n### ~a\n\n" (unit-subject (statement-unit (car ss))))
      (string-append* (for/list ([s (in-list ss)])
                        (format "- `~a` (~a) ~a:\n  ~a\n" (statement-id s) (or (statement-conformance s) "—") (statement-where s)
                                (one-line (statement-text s)))))))))
(define (one-line t) (regexp-replace* #px"\\s+" t " "))

;; guide-intro : Guide string -> string   what every pass is told of the build
(define (guide-intro g pass)
  (string-append
   (format "You are the ~a of a compiler that builds a FHIR server from an implementation guide,\n" pass)
   (format "~a ~a (FHIR ~a). The compiler has generated the server from the guide's profiles,\n" (guide-name g) (guide-version g) (guide-fhir-version g))
   "terminology, operations and server statement. The statements below, grouped by what they are\n"
   "about, are what the guide says in English that the compiler cannot tell the generated server\n"
   "enforces. README.md here says how code is written (Racket or CQL), what a test is, how to\n"
   "decline, and what the compiler checks. Read it first. The guide's resources are in .build/guide/\n"
   "and its examples in .build/guide/example/.\n\n"))

;; tests-prompt : Guide (listof (listof Statement)) Disputes dir string -> string
;; Disputes : (hash file -> why)   what the code pass said against the test pass's tests
(define (tests-prompt g units disputes dir check)
  (define here (map (lambda (f) (format "tests/~a" (file-name-from-path f))) (files-in (build-path dir "tests") '("json"))))
  (string-append
   (format "# Tests for ~a ~a\n\n" (guide-name g) (guide-version g))
   (guide-intro g "test pass")
   "Another pass, after you, writes the code that enforces these statements. Your tests are what it\n"
   "must pass, and it cannot change them. For each statement, write tests in tests/*.json that show it,\n"
   "from the statement's words and the guide, not from any code here:\n\n"
   "- what a write must refuse: a write test expecting `refuse`, whose record is right in every other\n"
   "  way (the generated server alone accepts it), beside one expecting `accept`;\n"
   "- what a search or a read must answer: a request test;\n"
   "- an operation: operation tests with the outputs expected.\n\n"
   "A statement no write, request or operation can show: write nothing for it. Write only under\n"
   "tests/: no code, no declined.json. Many statements say the same thing of different types: decide\n"
   "such a sentence once, but test it for each.\n\n"
   "To check your tests, run this here (it calls no agent):\n\n"
   (format "    ~a\n\n" check)
   "Before the code is written, a write test expecting `refuse` that the generated server accepts\n"
   "fails with \"write a rule that refuses it\": that is expected, and shows its record is right in\n"
   "every other way; so does an operation test, until the operation's code is written. Any other\n"
   "failure of a test is yours to fix.\n"
   (if (null? here) "" (format "\nTests already here: ~a.\n" (string-join here ", ")))
   "\n## Statements\n"
   (statements-text units)
   (if (zero? (hash-count disputes)) ""
       (string-append "\n## Tests the code pass disputes\n\n"
                      "Read each statement again. Correct the test, or keep it when it is right: the code\n"
                      "pass must then make it pass.\n\n"
                      (string-append* (for/list ([(f why) (in-hash disputes)]) (format "- `~a`: ~a\n" f why)))))))

;; code-prompt : Guide (listof (listof Statement)) (listof State) (listof string) (listof string)
;;               (listof string) dir round string -> string
;; the code pass: the test pass's files (guarded) and what the check, the guard and the review said
(define (code-prompt g units states loose guarded meddled dir round check)
  (define here (for*/list ([sub (in-list '("rules" "operations" "tests"))]
                           [f (in-list (files-in (build-path dir sub) '("rkt" "cql" "json")))])
                 (format "~a/~a" sub (file-name-from-path f))))
  ;; what the check said: what failed, from the start (code already here may fail); what is open,
  ;; after a round; a decline the review disagrees with
  (define wrong (filter (lambda (st) (or (memq (state-status st) '(failing disputed))
                                         (and (> round 1) (eq? (state-status st) 'open))))
                        states))
  (string-append
   (format "# Build ~a ~a\n\n" (guide-name g) (guide-version g))
   (guide-intro g "code pass")
   "For each statement, do one of three: write code in this directory that enforces it; show that\n"
   "the generated server already holds it (its tests pass with no code); or decline it in\n"
   "declined.json with a reason of its own. Many statements say the same thing of different types:\n"
   "decide such a sentence once, but for each.\n\n"
   "A test pass has written tests from the statements (listed below): make them pass. You may add\n"
   "tests in new files; do not change or remove the test pass's files: they are put back. If one is\n"
   "wrong, say why in disputes.json, {\"tests/<file>.json\": \"why\"}: it goes back to the test pass.\n"
   "A review pass reads every decline: give a reason that says why no write, request or operation\n"
   "shows the statement.\n\n"
   "To check your work, run this here: it runs the compiler's check alone, calls no agent and says\n"
   (format "what fails (exit 1):\n\n    ~a\n\n" check)
   (if (null? guarded) "" (format "Tests of the test pass: ~a.\n" (string-join guarded ", ")))
   (if (null? here) "" (format "Files already here: ~a.\n" (string-join here ", ")))
   "\n## Statements\n"
   (statements-text units)
   (if (or (pair? wrong) (pair? loose) (pair? meddled))
       (string-append "\n## What the check said of the code here\n\n"
                      (string-append* (for/list ([st (in-list wrong)])
                                        (format "- `~a`: ~a\n" (statement-id (state-statement st))
                                                (case (state-status st)
                                                  [(open) "neither implemented nor declined"]
                                                  [(disputed) (format "~a. Implement it, or decline it with a reason that answers the review" (state-detail st))]
                                                  [else (state-detail st)]))))
                      (string-append* (for/list ([l (in-list loose)]) (format "- ~a\n" l)))
                      (string-append* (for/list ([f (in-list meddled)])
                                        (format "- ~a is the test pass's and was changed here: it was put back\n" f))))
       "")
   "\nWhen you finish, the compiler checks every file: it loads; no rule refuses or raises on one of\n"
   "the guide's examples; every test answers as it expects; every rule has a test it refuses that the\n"
   "generated server alone accepts; every statement above is implemented by some file's `satisfies`,\n"
   "held by tests, or declined in declined.json.\n"))

;; review-prompt : Guide (listof (list Statement reason (listof file))) -> string
(define (review-prompt g declines)
  (string-append
   (format "# Review of declined statements, ~a ~a\n\n" (guide-name g) (guide-version g))
   (format "You are the review pass of a compiler that builds a FHIR server from an implementation guide,\n~a ~a (FHIR ~a). "
           (guide-name g) (guide-version g) (guide-fhir-version g))
   "A code pass has declined each statement below, with the reason after it.\n"
   "Decide whether the reason holds. A statement should be implemented, not declined, when a write\n"
   "the server takes, a request it answers or an operation it runs could show it, or when the\n"
   "generated server holds it (tests then show it). A decline holds when the statement is about\n"
   "something a server cannot see or decide. README.md here says what code and tests the build\n"
   "takes; the guide's resources are in .build/guide/.\n\n"
   "Write .build/review.json, {\"<statement id>\": \"agree\" | \"disagree: <why, and what to do instead>\"},\n"
   "an entry for each statement below. Change nothing else.\n\n"
   "## Declined statements\n\n"
   (string-append*
    (for/list ([d (in-list declines)])
      (define s (car d))
      (format "- `~a` (~a) ~a:\n  ~a\n  Declined: ~a\n~a" (statement-id s) (or (statement-conformance s) "—") (statement-where s)
              (one-line (statement-text s)) (one-line (cadr d))
              (if (null? (caddr d)) "" (format "  The test pass wrote tests for it: ~a\n" (string-join (caddr d) ", "))))))))

;; shell-word : string -> string   a word as a POSIX shell reads it back
(define (shell-word w)
  (if (regexp-match? #px"^[A-Za-z0-9_./:@%+=,-]+$" w) w
      (string-append "'" (regexp-replace* #rx"'" w "'\\\\''") "'")))

;; run-agent! : command dir prompt-file log-file seconds -> exit-code | 'timeout
(define (run-agent! cmd dir prompt-file log-file seconds)
  (call-with-output-file log-file #:exists 'truncate
    (lambda (log)
      (call-with-input-file prompt-file
        (lambda (in)
          (define-values (p _o _i _e)
            (parameterize ([current-directory dir] [subprocess-group-enabled #t])
              (subprocess log in log "/bin/sh" "-c" cmd)))
          (cond [(sync/timeout seconds p) (subprocess-status p)]
                [else (subprocess-kill p #t) 'timeout]))))))

;; ---- the build ----------------------------------------------------------------------------------

;; build-guide! : Guide dir -> (listof State)
(define (build-guide! g dir #:capability [capability #f] #:agent [agent #f] #:rounds [rounds 3] #:timeout [seconds 1800]
                      #:say [say (lambda (s) (displayln s))])
  (make-directory* dir)
  (make-directory* (build-path dir ".build" "guide" "example"))
  (display-to-file (as-run build-readme) (build-path dir "README.md") #:exists 'truncate)
  (for ([r (in-list (guide-resources g))] #:when (hash-ref r 'id #f))
    (write-file (build-path dir ".build" "guide" (format "~a-~a.json" (hash-ref r 'resourceType "?") (hash-ref r 'id))) r))
  (for ([r (in-list (guide-examples g))] #:when (hash-ref r 'id #f))
    (write-file (build-path dir ".build" "guide" "example" (format "~a-~a.json" (hash-ref r 'resourceType "?") (hash-ref r 'id))) r))
  (unless (file-exists? (build-path dir "declined.json")) (display-to-file "{}\n" (build-path dir "declined.json")))
  ;; the guide's copy is made again at every build; the prompts and the agent's logs are kept
  (unless (file-exists? (build-path dir ".gitignore")) (display-to-file ".build/guide/\n" (build-path dir ".gitignore")))
  (define lock (build-lock dir))
  (define old-units (hash-ref lock 'units (hasheq)))
  ;; the agent's units: what the compiler sets aside is not given to it
  (define units (group-by statement-unit (filter (lambda (s) (not (set-aside-reason s))) (guide-statements g))))
  (define (check-now) (check-build (open-build/statements dir g) g))
  (define (loose-now) (loose-problems (open-build/statements dir g) g))
  (define (of-unit ss states) (filter (lambda (st) (member (state-statement st) ss)) states))
  (define (failing? sts) (ormap (lambda (st) (eq? (state-status st) 'failing)) sts))
  (define (done? sts) (andmap (lambda (st) (memq (state-status st) '(implemented declined set-aside unmet))) sts))
  (define (plural n) (if (= n 1) "" "s"))
  (define before (check-now))
  ;; a unit whose statements are the lock's and whose code passes is kept; the rest are the agent's
  (define-values (kept pending)
    (for/fold ([kept (hasheq)] [pending '()] #:result (values kept (reverse pending)))
              ([ss (in-list (sort units string<? #:key (lambda (ss) (statement-unit (car ss)))))])
      (define u (statement-unit (car ss)))
      (define old (hash-ref old-units (string->symbol u) #f))
      (define n (length ss))
      (cond
        [(and old (equal? (hash-ref old 'hash #f) (unit-hash ss)) (not (failing? (of-unit ss before))))
         (say (format "~a: ~a statement~a, up to date" u n (plural n)))
         (values (hash-set kept (string->symbol u) old) pending)]
        [(not agent)
         (say (format "~a: ~a statement~a, ~a (no --agent)" u n (plural n)
                      (cond [(failing? (of-unit ss before)) "its code fails the check"] [old "changed since it was compiled"] [else "not compiled"])))
         (values (if old (hash-set kept (string->symbol u) old) kept) pending)]
        [else (values kept (cons ss pending))])))
  ;; each round, the units still to do go to the agent together, in as few sessions as
  ;; `current-session-size` allows; a unit is never split between sessions
  ;; the command that runs the check alone, as the agent can run it from here
  (define check-command
    (string-join (map shell-word (append (if (standalone?) '() (list "raco")) (list "fhir-server" "build" (guide-ref g) "-o" (path->string (path->complete-path dir)))
                                         (if capability (list "--capability" capability) '())))
                 " "))
  ;; the test pass's files (Guarded: hash "tests/<file>" -> bytes): the ones the lock names, as they
  ;; stand now (a hand edit between builds is the owner's); what a test pass writes joins them
  (define (test-files-now)
    (for/hash ([f (in-list (files-in (build-path dir "tests") '("json")))])
      (values (format "tests/~a" (file-name-from-path f)) (file->bytes f))))
  (define guarded
    (let ([now (test-files-now)])
      (for*/hash ([k (in-list (hash-keys (hash-ref lock 'tests (hasheq))))]
                  [f (in-value (symbol->string k))] #:when (hash-has-key? now f))
        (values f (hash-ref now f)))))
  ;; disputes : -> (hash file -> why)   disputes.json, as the code pass left it
  (define disputes-file (build-path dir "disputes.json"))
  (define (disputes-now)
    (for/hash ([(k v) (in-hash (read-json-file disputes-file (hasheq)))]) (values (symbol->string k) (format "~a" v))))
  ;; named-by : file Guarded -> (listof statement-id)   the statements a test file's tests name
  (define (named-by f guarded)
    (define js (with-handlers ([exn:fail? (lambda (_) '())]) (bytes->jsexpr (hash-ref guarded f #""))))
    (for/list ([t (in-list (if (list? js) js (list js)))] #:when (and (hash? t) (string? (hash-ref t 'statement #f))))
      (hash-ref t 'statement)))
  (define (session! file text)
    (define prompt-file (build-path dir ".build" (string-append file ".prompt.md")))
    (display-to-file text prompt-file #:exists 'truncate)
    (run-agent! agent dir prompt-file (build-path dir ".build" (string-append file ".log")) seconds))
  (define (exit-note pass exit)
    (cond [(eq? exit 'timeout) (format " (~a: timed out)" pass)] [(equal? exit 0) ""] [else (format " (~a: exit ~a)" pass exit)]))
  (define reviewed-file (build-path dir "reviewed.json"))
  (define-values (new-units final-guarded)
    (let loop ([round 1] [todo pending] [acc kept] [guarded guarded] [meddled '()])
      (cond
        [(null? todo) (values acc guarded)]
        [else
         (define sessions (in-sessions todo))
         (define many? (> (length sessions) 1))
         ;; the test pass: every unit in the first round; after, the units whose tests are disputed
         (define disputes (disputes-now))
         (define-values (guarded* answered test-exits)
           (for/fold ([guarded guarded] [answered '()] [exits '()]) ([sess (in-list sessions)] [k (in-naturals 1)])
             (define ds (for/hash ([(f why) (in-hash disputes)]
                                   #:when (for*/or ([ss (in-list sess)] [s (in-list ss)]) (member (statement-id s) (named-by f guarded))))
                          (values f why)))
             (define units (if (= round 1) sess
                               (filter (lambda (ss) (for/or ([f (in-hash-keys ds)]) (ormap (lambda (s) (member (statement-id s) (named-by f guarded))) ss))) sess)))
             (cond
               [(null? units) (values guarded answered (cons #f exits))]
               [else
                (define before (test-files-now))
                (define exit (session! (format "round-~a-session-~a-tests" round k) (tests-prompt g units ds dir check-command)))
                (define after (test-files-now))
                (define g* (for/fold ([g* (for/hash ([(f b) (in-hash guarded)] #:when (hash-has-key? after f)) (values f b))])
                                     ([(f b) (in-hash after)] #:unless (equal? (hash-ref before f #f) b))
                             (hash-set g* f b)))
                (values g* (append (hash-keys ds) answered) (cons exit exits))])))
         ;; disputes the test pass has answered are gone; the others wait for it
         (let ([left (for/hasheq ([(f why) (in-hash disputes)] #:unless (member f answered)) (values (string->symbol f) why))])
           (if (zero? (hash-count left))
               (when (file-exists? disputes-file) (delete-file disputes-file))
               (write-file disputes-file left)))
         ;; the code pass
         (define code-exits
           (for/list ([sess (in-list sessions)] [k (in-naturals 1)])
             (session! (format "round-~a-session-~a" round k)
                       (code-prompt g sess (of-unit (append* sess) (check-now)) (loose-now)
                                    (sort (hash-keys guarded*) string<?) meddled dir round check-command))))
         ;; what the code pass changed of the test pass's files is put back
         (define meddled*
           (let ([now (test-files-now)])
             (for/list ([(f b) (in-hash guarded*)] #:unless (equal? (hash-ref now f #f) b))
               (call-with-output-file (build-path dir f) #:exists 'truncate (lambda (o) (write-bytes b o)))
               f)))
         (for ([sess (in-list sessions)] [k (in-naturals 1)] [te (in-list (reverse test-exits))] [ce (in-list code-exits)])
           (define all (append* sess))
           (say (format "agent round ~a~a (~a): ~a (~a statement~a)~a~a: ~a" round
                        (if many? (format ", session ~a of ~a" k (length sessions)) "")
                        (if (eq? te #f) "code" "tests, code")
                        (string-join (map (lambda (ss) (statement-unit (car ss))) sess) ", ")
                        (length all) (plural (length all))
                        (if te (exit-note "tests" te) "") (exit-note "code" ce)
                        (counts (of-unit all (check-now))))))
         ;; the review pass: each decline of these units not yet reviewed with this very reason
         (define declined (build-declined (open-build dir)))
         (define reviews (read-json-file reviewed-file (hasheq)))
         (define to-review
           (for*/list ([ss (in-list todo)] [s (in-list ss)]
                       #:when (hash-has-key? declined (statement-id s))
                       [why (in-value (format "~a" (hash-ref declined (statement-id s))))]
                       #:unless (let ([r (hash-ref reviews (string->symbol (statement-id s)) #f)])
                                  (and (hash? r) (equal? (hash-ref r 'declined #f) why))))
             (list s why (sort (for/list ([f (in-hash-keys guarded*)] #:when (member (statement-id s) (named-by f guarded*))) f) string<?))))
         (when (pair? to-review)
           (define answer (build-path dir ".build" "review.json"))
           (when (file-exists? answer) (delete-file answer))
           (define exit (session! (format "round-~a-review" round) (review-prompt g to-review)))
           (define verdicts (read-json-file answer (hasheq)))
           (define merged
             (for/fold ([r reviews]) ([d (in-list to-review)])
               (define v (hash-ref verdicts (string->symbol (statement-id (car d))) #f))
               (if (string? v) (hash-set r (string->symbol (statement-id (car d))) (hasheq 'declined (cadr d) 'verdict v)) r)))
           (write-file reviewed-file merged)
           (define against (count (lambda (d) (let ([v (hash-ref verdicts (string->symbol (statement-id (car d))) #f)])
                                                (and (string? v) (regexp-match? #rx"^disagree" v))))
                                  to-review))
           (say (format "agent round ~a (review): ~a decline~a~a: ~a agreed, ~a disagreed" round
                        (length to-review) (plural (length to-review)) (exit-note "review" exit)
                        (- (count (lambda (d) (string? (hash-ref verdicts (string->symbol (statement-id (car d))) #f))) to-review) against)
                        against)))
         (define after (check-now))
         (define acc* (for/fold ([acc acc]) ([ss (in-list todo)])
                        (hash-set acc (string->symbol (statement-unit (car ss))) (hasheq 'hash (unit-hash ss) 'agent agent 'rounds round))))
         (define left (filter (lambda (ss) (not (done? (of-unit ss after)))) todo))
         (define loose? (pair? (loose-now)))
         (if (or (>= round rounds) (and (null? left) (not loose?)))
             (values acc* guarded*)
             (loop (add1 round) (if (null? left) todo left) acc* guarded* meddled*))])))
  (define states (check-now))
  (write-file (build-path dir "build.lock")
              (hasheq 'guide (guide-ref g) 'capability (or capability (json-null))
                      'name (guide-name g) 'version (guide-version g) 'fhirVersion (guide-fhir-version g)
                      'units new-units
                      'tests (for/hasheq ([(f b) (in-hash final-guarded)]) (values (string->symbol f) (sha1 (open-input-bytes b))))
                      'statements (for/hasheq ([st (in-list states)])
                                    (values (string->symbol (statement-id (state-statement st)))
                                            (state->jsexpr st #:id? #f)))))
  (values states (loose-now)))

;; open-build/statements : dir Guide -> Build   with the guide's statements' words (a lock may not
;; be there yet)
(define (open-build/statements dir g)
  (struct-copy build (open-build dir)
               [texts (for/hash ([s (in-list (guide-statements g))]) (values (statement-id s) (statement-text s)))]
               [codes (let ([ids (map statement-id (guide-statements g))])
                        (for/list ([c (in-list (build-codes (open-build dir)))])
                          (if (and (eq? (code-lang c) 'cql) (eq? (code-kind c) 'rule))
                              (cql-code (code-file c) 'rule ids)
                              c)))]))

;; counts : (listof State) -> string
(define (counts states)
  (string-join (for/list ([st (in-list '(implemented declined disputed set-aside unmet open failing))]
                          #:when (positive? (count (lambda (s) (eq? (state-status s) st)) states)))
                 (format "~a ~a" (count (lambda (s) (eq? (state-status s) st)) states) st))
               ", "))

(define (state->jsexpr st #:id? [id? #t])
  (define s (state-statement st))
  (define h (for/fold ([h (hasheq 'text (statement-text s) 'where (statement-where s) 'unit (statement-unit s)
                                  'status (symbol->string (state-status st)) 'by (state-by st))])
                      ([k (in-list '(conformance detail))] [v (in-list (list (statement-conformance s) (state-detail st)))] #:when v)
              (hash-set h k v)))
  (if id? (hash-set h 'id (statement-id s)) h))

;; build-summary : Guide (listof State) -> string   as a compiler reports: what is wrong, then a count
(define (build-summary g states [loose '()])
  (define (short t) (let ([t (regexp-replace* #px"\\s+" t " ")]) (if (> (string-length t) 90) (string-append (substring t 0 87) "...") t)))
  (string-append
   (string-append* (for/list ([st (in-list states)] #:when (eq? (state-status st) 'failing))
                     (format "error: ~a: \"~a\" (~a): ~a\n" (statement-where (state-statement st)) (short (statement-text (state-statement st)))
                             (statement-id (state-statement st)) (state-detail st))))
   (string-append* (for/list ([l (in-list loose)]) (format "error: ~a\n" l)))
   (string-append* (for/list ([st (in-list states)] #:when (eq? (state-status st) 'unmet))
                     (format "warning: ~a: \"~a\" (~a): the generated server does not meet it: ~a\n" (statement-where (state-statement st))
                             (short (statement-text (state-statement st))) (statement-id (state-statement st)) (state-detail st))))
   (string-append* (for/list ([st (in-list states)] #:when (eq? (state-status st) 'disputed))
                     (format "warning: ~a: \"~a\" (~a): declined, ~a\n" (statement-where (state-statement st))
                             (short (statement-text (state-statement st))) (statement-id (state-statement st)) (state-detail st))))
   (string-append* (for/list ([st (in-list states)] #:when (eq? (state-status st) 'open))
                     (format "warning: ~a: \"~a\" (~a): not implemented\n" (statement-where (state-statement st)) (short (statement-text (state-statement st)))
                             (statement-id (state-statement st)))))
   (string-append* (for/list ([u (in-list (guide-unserved g))]) (format "warning: the server statement asks what the server does not run: ~a\n" u)))
   (elsewhere-note g)
   (format "~a ~a: ~a statement~a: ~a\n" (guide-name g) (guide-version g) (length states) (if (= 1 (length states)) "" "s")
           (if (null? states) "nothing to compile" (counts states)))))

;; elsewhere-note : Guide -> string   the obligations of other actors, counted
(define (elsewhere-note g)
  (define actors (guide-elsewhere g))
  (if (null? actors) ""
      (format "note: ~a obligation~a of other actors (~a) are not a server's to enforce, and not compiled\n"
              (length actors) (if (= 1 (length actors)) "" "s")
              (string-join (sort (remove-duplicates (map (lambda (a) (car (string-split a " ("))) actors)) string<?) "; "))))

;; write-file : path jsexpr -> void   JSON with its keys in order, a level to a line (diffs read)
(define (write-file p j) (display-to-file (string-append (pretty-json j "") "\n") p #:exists 'truncate))

;; pretty-json : jsexpr indent -> string
(define (pretty-json j in)
  (define in2 (string-append in "  "))
  (cond
    [(and (hash? j) (positive? (hash-count j)))
     (string-append "{\n"
                    (string-join (for/list ([k (in-list (sort (hash-keys j) string<? #:key (lambda (k) (format "~a" k))))])
                                   (string-append in2 (jsexpr->string (format "~a" k)) ": " (pretty-json (hash-ref j k) in2)))
                                 ",\n")
                    "\n" in "}")]
    [(and (list? j) (pair? j) (ormap (lambda (x) (or (hash? x) (list? x))) j))
     (string-append "[\n" (string-join (for/list ([x (in-list j)]) (string-append in2 (pretty-json x in2))) ",\n") "\n" in "]")]
    [else (jsexpr->string j)]))

(module+ test
  (require rackunit)
  ;; a Racket rule's refusal names the statement whose words it gives, else every one it implements
  (let ([texts (hash "s1" "A completed dose SHALL state when it was given." "s2" "A pupil SHALL NOT have two doses.")])
    (check-equal? (refused-by texts "A completed  dose SHALL state when it was given." '("s2" "s1")) "s1")
    (check-equal? (refused-by texts "no date" '("s2" "s1")) "s2, s1"))
  ;; a rule for advice is refused: a SHOULD, SHOULD NOT or MAY may be broken by a write
  (for ([c (in-list '("SHOULD" "SHOULD-NOT" "MAY"))])
    (check-true (string? (advice-refused (statement "s1" "Patient" "x" "here" c)))))
  (for ([c (in-list (list "SHALL" "SHALL-NOT" #f))])
    (check-false (advice-refused (statement "s1" "Patient" "x" "here" c))))
  (check-false (advice-refused #f))
  ;; what the compiler sets aside itself: advice, and a requirement of clients alone
  (define (st text [c "SHALL"] [where "CapabilityStatement/x rest.resource[Patient].documentation"]) (statement "s1" "Patient" text where c))
  (check-regexp-match #rx"advice" (set-aside-reason (st "Servers SHOULD support it." "SHOULD")))
  (check-regexp-match #rx"client" (set-aside-reason (st "The client SHALL provide at least a code value.")))
  (check-false (set-aside-reason (st "Servers and Clients SHALL support both profiles.")))
  (check-false (set-aside-reason (st "The server SHALL support both.")))
  (check-regexp-match #rx"client" (set-aside-reason (st "The client SHALL provide at least a code value and MAY provide both the system and code values.")))
  (check-false (set-aside-reason (st "Certifying systems SHALL support it; clients SHALL ask for it.")))
  (check-false (set-aside-reason (st "A pupil SHALL have a birth date." "SHALL" "StructureDefinition/pupil description")))
  ;; a request's answer held to what its test expects
  (define bundle (hasheq 'resourceType "Bundle" 'total 1
                         'entry (list (hasheq 'resource (hasheq 'resourceType "Observation" 'id "o1"))
                                      (hasheq 'resource (hasheq 'resourceType "OperationOutcome")))))
  (check-false (expect-problem "GET" "/Observation" (hasheq 'status 200 'ids '("Observation/o1") 'total 1) 200 bundle))
  (check-false (expect-problem "GET" "/Observation" (hasheq) 200 bundle))
  (check-regexp-match #rx"expects a 2xx status, got status 400" (expect-problem "GET" "/Observation" (hasheq) 400 #f))
  (check-regexp-match #rx"expects Observation/o2, got status 200 with Observation/o1" (expect-problem "GET" "/Observation" (hasheq 'ids '("Observation/o2")) 200 bundle))
  (check-regexp-match #rx"expects no resources" (expect-problem "GET" "/Observation" (hasheq 'ids '()) 200 bundle))
  (check-regexp-match #rx"expects total 2" (expect-problem "GET" "/Observation" (hasheq 'total 2) 200 bundle))
  (check-false (expect-problem "PUT" "/Patient/a" (hasheq 'status 422) 422 #f))
  ;; in-sessions packs units in order and never splits one
  (define (unit name . texts) (for/list ([t (in-list texts)] [i (in-naturals)]) (statement (format "~a~a" name i) name t "here" #f)))
  (define a (unit "A" "12345" "12345")) (define b (unit "B" "1234567890")) (define c (unit "C" (make-string 30 #\x)))
  (define (names sessions) (map (lambda (sess) (map (lambda (ss) (statement-unit (car ss))) sess)) sessions))
  (check-equal? (names (in-sessions (list a b c))) '(("A" "B" "C")))
  (parameterize ([current-session-size 20])
    (check-equal? (names (in-sessions (list a b c))) '(("A" "B") ("C")))
    (check-equal? (names (in-sessions (list c a))) '(("C") ("A"))))
  (check-equal? (in-sessions '()) '()))
