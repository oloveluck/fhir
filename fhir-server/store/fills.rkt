#lang racket/base

;;; fills.rkt — the gaps of a guide (scaffold.rkt) filled, checked and enforced.
;;;
;;; A guide says more than a server generated from it enforces. `raco fhir-server scaffold <guide>
;;; --out dir` lists those statements (gaps.json) and writes a place to fill each one that can be
;;; filled with logic; a person or a coding agent writes the fills; `--check dir` says, gap by gap,
;;; whether it is filled, open, declined or failing; `serve-ig <guide> --fills dir` serves the
;;; guide with its fills. The fills are CQL, run by the same Expression seam every other piece of
;;; logic in the toolkit runs through, over the server's own records. Business rules are, in
;;; FHIR's words, "made outside the specification": a fills directory is where this server keeps
;;; them, each traced to the words of the guide it implements.
;;;
;;; A fills directory holds
;;;   gaps.json              the gaps (scaffold.rkt's, as JSON)
;;;   rules/<Type>Rules.cql  a Library per resource type: a define per gap it fills, named by the
;;;                          gap's id; `null` until filled. Every write of a <Type> is held to
;;;                          each filled define: true accepts, false refuses (with the gap's
;;;                          words), null decides nothing. Parameters `target` (the record being
;;;                          written) and `previous` (the version held; null on a create); the
;;;                          records read are the server's, with the write made.
;;;   operations/<Code>Operation.cql   a Library per operation with no logic: a define per `out`
;;;                          parameter, served as the OperationDefinition's logic (cqf-library)
;;;   declined.json          { "<gap id>": "why this gap is not this server's to fill" }
;;;   tests/*.json           a test, or a list of them: { "gap": id, "write": resource,
;;;                          ["previous": resource], ["data": [resource…]], "expect": "accept"|"refuse" }
;;;
;;; Data definitions
;;;   A Rule is (rule gap type library define open? unfiltered?)
;;;     gap : string (a gap's id); type : resource type; library : Library resource; define : name;
;;;     open? : the define is still `null`; unfiltered? : it stands after `context Unfiltered`,
;;;     and is asked of every record the server holds (else of the written record's patient's)
;;;   An OpFill is (op-fill code library outs open)   open : the out parameters still `null`
;;;   A Fills is (fills dir gaps rules ops declined tests libraries)
;;;     gaps : (listof jsexpr) (gaps.json's); declined : hash id -> reason; tests : (listof jsexpr)
;;;   A Verdict is 'accept | 'refuse | 'undecided | (list 'error message)
;;;   A State is (state gap kind status detail)   status : 'filled 'open 'declined 'failing

(require racket/contract racket/list racket/string racket/file racket/path json
         fhir/expression fhir/context fhir/data-source
         fhir/kernel/extension-definition
         (only-in fhir/reasoning/cpg/extensions ext:cqf-library)
         (only-in fhir/reasoning/constraints subject-of)
         (only-in fhir/core/r4/codes code:operation-parameter-use)
         (only-in cql/library library-resource))

(struct rule (gap type library define open? unfiltered?) #:transparent)
(struct op-fill (code library outs open) #:transparent)
(struct fills (dir gaps rules ops declined tests libraries) #:transparent)
(struct state (gap kind status detail) #:transparent)

(provide
 (struct-out rule) (struct-out op-fill) (struct-out fills) (struct-out state)
 (contract-out
  [write-fills! (-> path-string? (listof hash?) string? (listof hash?) (listof path?))]
  [read-fills (-> path-string? fills?)]
  [rule-verdict (-> fills? rule? hash? (or/c hash? #f) data-source? any/c)]
  [write-refusals (-> fills? hash? (or/c hash? #f) data-source? (listof (cons/c rule? string?)))]
  [check-fills (-> fills? (listof hash?) (listof state?))]
  [states-summary (-> (listof state?) string?)]
  [state->jsexpr (-> state? hash?)]
  [operation-with-logic (-> fills? hash? (or/c hash? #f))]))

(define library-base "http://localhost/fills")
(define use:out (code:operation-parameter-use "out"))
(define use:in (code:operation-parameter-use "in"))

;; ---- the stubs ----------------------------------------------------------------------------------

;; gap-type : gap-jsexpr -> string | #f
(define (gap-type g) (hash-ref (hash-ref g 'source (hasheq)) 'type #f))

;; rule-shaped? : gap-jsexpr -> boolean   a statement about one resource type a rule can hold:
;; a sentence of the guide, or a constraint the validator evaluates not at all or in part
(define (rule-shaped? g)
  (and (member (hash-ref g 'kind #f) '("prose" "constraint")) (string? (gap-type g)) #t))

;; operation-code : gap-jsexpr -> string | #f   the operation a gap is about
(define (operation-code g)
  (case (hash-ref g 'kind #f)
    [("operation") (let ([m (regexp-match #rx"^[$]([A-Za-z0-9_-]+)" (hash-ref g 'text ""))]) (and m (cadr m)))]
    [("capability") (let ([m (regexp-match #rx"^[A-Za-z*]+ operation ([A-Za-z0-9_-]+):" (hash-ref g 'text ""))]) (and m (cadr m)))]
    [else #f]))

;; one-line : string -> string
(define (one-line s) (regexp-replace* #px"\\s+" s " "))

;; wrapped : string prefix -> string   words in comment lines of at most 100 characters
(define (wrapped text prefix)
  (define lines
    (for/fold ([lines '()] #:result (reverse lines)) ([w (in-list (string-split (one-line text)))])
      (if (and (pair? lines) (< (+ (string-length (car lines)) 1 (string-length w)) 100))
          (cons (string-append (car lines) " " w) (cdr lines))
          (cons (string-append prefix w) lines))))
  (string-append* (for/list ([l (in-list lines)]) (string-append l "\n"))))

;; gap-comment : gap-jsexpr -> string   the gap as the comment above its define
(define (gap-comment g)
  (define src (hash-ref g 'source (hasheq)))
  (string-append
   (format "// ~a · ~a · ~a~a\n"
           (hash-ref g 'id) (hash-ref g 'conformance "-") (hash-ref src 'artifact "?")
           (let ([p (hash-ref src 'path #f)] [f (hash-ref src 'field #f)])
             (string-append (if p (string-append " " p) "") (if f (string-append " " f) ""))))
   (wrapped (hash-ref g 'text "") "//   ")))

;; rules-header : type fhir-version -> string
(define (rules-header type version)
  (string-append
   (format "library ~aRules version '1'\nusing FHIR version '~a'\ninclude FHIRHelpers version '~a'\n\n" type version version)
   (format "// The rules every write of a ~a is held to: a define each, named by the gap it fills\n" type)
   "// (raco fhir-server scaffold). true accepts the write, false refuses it with the gap's words,\n"
   "// null decides nothing. `target` is the record being written, `previous` the version the server\n"
   "// holds (null on a create); the records read are the server's, with the write made. A rule over\n"
   "// every patient's records goes after `context Unfiltered`.\n"
   (format "parameter \"target\" ~a\nparameter \"previous\" ~a\n\ncontext Patient\n" type type)))

;; operation-text : code OperationDefinition fhir-version -> string
(define (operation-text code od version)
  (define (params use) (filter (lambda (p) (equal? (hash-ref p 'use #f) use)) (hash-ref od 'parameter '())))
  (define (describe p) (format "~a ~a ~a..~a" (hash-ref p 'name) (hash-ref p 'type "(parts)") (hash-ref p 'min 0) (hash-ref p 'max "*")))
  (string-append
   (format "library ~aOperation version '1'\nusing FHIR version '~a'\ninclude FHIRHelpers version '~a'\n\n" (capitalized code) version version)
   (format "// $~a (~a)\n" code (hash-ref od 'url "?"))
   (wrapped (or (hash-ref od 'description #f) (hash-ref od 'title #f) "") "//   ")
   "// Its logic: a define for each `out` parameter, of that name. An `in` parameter it reads is a\n"
   "// parameter of the same name (declare it). The subject is the instance it is called on (a\n"
   "// Patient), else its `subject` input.\n"
   (string-append* (for/list ([p (in-list (params use:in))]) (format "//   in  ~a\n" (describe p))))
   "\ncontext Patient\n\n"
   (string-append* (for/list ([p (in-list (params use:out))])
                     (format "// out ~a\ndefine \"~a\": null\n\n" (describe p) (hash-ref p 'name))))))

;; capitalized : string -> string   a code as a library name's first part ("summary" -> "Summary")
(define (capitalized s)
  (define parts (regexp-split #rx"[-_]" s))
  (string-append* (for/list ([p (in-list parts)] #:unless (equal? p ""))
                    (string-append (string-upcase (substring p 0 1)) (substring p 1)))))

;; defined-names : cql-text -> (listof string)   the quoted names it defines
(define (defined-names text)
  (map cadr (regexp-match* #px"(?m:^define\\s+\"([^\"]+)\"\\s*:)" text #:match-select values)))

;; write-fills! : dir gaps fhir-version OperationDefinitions -> (listof path)
;; a stub for each gap that has a place to be filled and no define yet: rules appended to the
;; type's Library (made when it is not there), an operation's Library made when it is not there,
;; declined.json made empty; nothing written is ever replaced. Answers the files it wrote to.
(define (write-fills! dir gaps version ods)
  (define rules-dir (build-path dir "rules"))
  (define ops-dir (build-path dir "operations"))
  (make-directory* rules-dir)
  (define written '())
  (define (wrote! p) (unless (member p written) (set! written (cons p written))))
  ;; rules: what every rules Library defines already
  (define defined
    (for*/list ([f (in-list (directory-list rules-dir #:build? #t))]
                #:when (regexp-match? #rx"[.]cql$" (path->string f))
                [n (in-list (defined-names (file->string f)))])
      n))
  (for ([(type gs) (in-hash (group-by-type (filter rule-shaped? gaps)))])
    (define new (filter (lambda (g) (not (member (hash-ref g 'id) defined))) gs))
    (unless (null? new)
      (define file (build-path rules-dir (format "~aRules.cql" type)))
      (unless (file-exists? file) (call-with-output-file file (lambda (o) (write-string (rules-header type version) o))))
      (call-with-output-file file #:exists 'append
        (lambda (o)
          (for ([g (in-list new)])
            (fprintf o "\n~adefine \"~a\": null\n" (gap-comment g) (hash-ref g 'id)))))
      (wrote! file)))
  ;; operations
  (for ([code (in-list (remove-duplicates (filter values (map operation-code gaps))))])
    (define od (findf (lambda (d) (equal? (hash-ref d 'code #f) code)) ods))
    (define file (build-path ops-dir (format "~aOperation.cql" (capitalized code))))
    (when (and od (not (file-exists? file)))
      (make-directory* ops-dir)
      (call-with-output-file file (lambda (o) (write-string (operation-text code od version) o)))
      (wrote! file)))
  (define declined (build-path dir "declined.json"))
  (unless (file-exists? declined)
    (call-with-output-file declined (lambda (o) (write-string "{}\n" o)))
    (wrote! declined))
  (reverse written))

;; group-by-type : (listof gap) -> (hash type -> (listof gap))   in order
(define (group-by-type gs)
  (for/fold ([h (hash)]) ([g (in-list (reverse gs))])
    (hash-update h (gap-type g) (lambda (l) (cons g l)) '())))

;; ---- reading a fills directory ------------------------------------------------------------------

;; read-json-file : path default -> jsexpr
(define (read-json-file p default)
  (if (file-exists? p) (call-with-input-file p read-json) default))

;; cql-files : dir -> (listof path)
(define (cql-files d)
  (if (directory-exists? d)
      (sort (filter (lambda (f) (regexp-match? #rx"[.]cql$" (path->string f))) (directory-list d #:build? #t))
            string<? #:key path->string)
      '()))

;; open-define? : cql-text name -> boolean   the define is `null`, as the stub wrote it
(define (open-define? text name)
  (regexp-match? (pregexp (format "(?m:^define\\s+\"~a\"\\s*:\\s*null\\s*$)" (regexp-quote name))) text))

;; unfiltered-define? : cql-text name -> boolean   the last `context` before the define is Unfiltered
;; (the engine links a library over one set of records, so a define of the Unfiltered context is
;; asked with no subject: every record)
(define (unfiltered-define? text name)
  (define at (regexp-match-positions (pregexp (format "(?m:^define\\s+\"~a\"\\s*:)" (regexp-quote name))) text))
  (define contexts (regexp-match-positions* #px"(?m:^context\\s+([A-Za-z]+))" text #:match-select values))
  (define before (filter (lambda (m) (and at (< (caar m) (caar at)))) contexts))
  (and (pair? before)
       (let ([m (cadr (last before))]) (equal? (substring text (car m) (cdr m)) "Unfiltered"))))

;; read-fills : dir -> Fills
(define (read-fills dir)
  (define gaps (hash-ref (read-json-file (build-path dir "gaps.json") (hasheq)) 'gaps '()))
  (define ids (for/hash ([g (in-list gaps)]) (values (hash-ref g 'id) g)))
  (define (library-of f)
    (define text (file->string f))
    (values text (library-resource text #:library-base library-base)))
  (define-values (rules rule-libs)
    (for*/fold ([rules '()] [libs '()]) ([f (in-list (cql-files (build-path dir "rules")))])
      (define-values (text lib) (library-of f))
      (define type (let ([m (regexp-match #rx"^(.*)Rules[.]cql$" (path->string (file-name-from-path f)))]) (and m (cadr m))))
      (values (append rules
                      (for/list ([n (in-list (defined-names text))] #:when (and lib type (hash-has-key? ids n)))
                        (rule n type lib n (open-define? text n) (unfiltered-define? text n))))
              (if lib (cons lib libs) libs))))
  (define-values (ops op-libs)
    (for*/fold ([ops '()] [libs '()]) ([f (in-list (cql-files (build-path dir "operations")))])
      (define-values (text lib) (library-of f))
      (define code (let ([m (regexp-match #rx"^(.*)Operation[.]cql$" (path->string (file-name-from-path f)))]) (and m (cadr m))))
      (define names (defined-names text))
      (values (if (and lib code)
                  (cons (op-fill code lib names (filter (lambda (n) (open-define? text n)) names)) ops)
                  ops)
              (if lib (cons lib libs) libs))))
  (define tests
    (for*/list ([f (in-list (let ([d (build-path dir "tests")]) (if (directory-exists? d) (sort (directory-list d #:build? #t) string<? #:key path->string) '())))]
                #:when (regexp-match? #rx"[.]json$" (path->string f))
                [t (in-list (let ([j (call-with-input-file f read-json)]) (if (list? j) j (list j))))])
      t))
  (fills dir gaps rules (reverse ops)
         (let ([d (read-json-file (build-path dir "declined.json") (hasheq))])
           (for/hash ([(k v) (in-hash d)]) (values (symbol->string k) v)))
         tests (reverse (append op-libs rule-libs))))

;; ---- asking a rule ------------------------------------------------------------------------------

;; rule-verdict : Fills Rule target previous data -> Verdict
;; the rule's define asked of `data` as it would stand with `target` written
(define (rule-verdict fs r target previous data)
  (define written (if (string? (hash-ref target 'id #f)) target (hash-set target 'id "target-being-written")))
  (define with-target (layered-data-source (resources->data-source (list written)) data))
  (define content (layered-data-source (resources->data-source (fills-libraries fs)) data))
  (define parameters
    ((dynamic-require 'cql/fhir-values 'parameters->values)
     (hasheq 'resourceType "Parameters"
             'parameter (append (list (hasheq 'name "target" 'resource written))
                                (if previous (list (hasheq 'name "previous" 'resource previous)) '())))))
  (define ctx (make-context #:subject (if (rule-unfiltered? r) #f (subject-of written))
                            #:data with-target #:content content #:parameters parameters))
  (define url (hash-ref (rule-library r) 'url))
  (with-handlers ([exn:fail? (lambda (e) (list 'error (exn-message e)))])
    (define v (run-expression (prepare-expression (hasheq 'language "text/cql-identifier" 'expression (rule-define r) 'reference url)
                                                  (scope (list url) (rule-type r)) ctx)
                              ctx))
    (cond [(eq? v #t) 'accept] [(eq? v #f) 'refuse] [else 'undecided])))

;; gap-text : Fills gap-id -> string
(define (gap-text fs id)
  (define g (findf (lambda (g) (equal? (hash-ref g 'id) id)) (fills-gaps fs)))
  (if g (hash-ref g 'text "") id))

;; write-refusals : Fills target previous data -> (listof (cons Rule words))
;; the filled rules of the target's type, not declined, that refuse it
(define (write-refusals fs target previous data)
  (define type (hash-ref target 'resourceType #f))
  (for/list ([r (in-list (fills-rules fs))]
             #:when (equal? (rule-type r) type)
             #:unless (rule-open? r)
             #:unless (hash-has-key? (fills-declined fs) (rule-gap r))
             #:when (eq? (rule-verdict fs r target previous data) 'refuse))
    (cons r (gap-text fs (rule-gap r)))))

;; operation-with-logic : Fills OperationDefinition -> OperationDefinition | #f
;; the definition naming its fill's Library as its logic (cqf-library), when every `out`
;; parameter is filled
(define (operation-with-logic fs od)
  (define code (hash-ref od 'code #f))
  (define f (findf (lambda (f) (and code (equal? (op-fill-code f) (capitalized code)))) (fills-ops fs)))
  (define outs (for/list ([p (in-list (hash-ref od 'parameter '()))] #:when (equal? (hash-ref p 'use #f) use:out)) (hash-ref p 'name)))
  (and f (null? (op-fill-open f)) (andmap (lambda (n) (member n (op-fill-outs f))) outs)
       (hash-set od 'extension (append (let ([e (hash-ref od 'extension '())]) (if (list? e) e '()))
                                       (list (extension-json ext:cqf-library (hash-ref (op-fill-library f) 'url)))))))

;; ---- the check ----------------------------------------------------------------------------------

;; translation-problem : Fills Rule -> string | #f   the define translated and asked once of a bare
;; record of its type over no records (a definition that does not translate raises when asked:
;; the library is translated definition by definition)
(define (translation-problem fs r)
  (define v (rule-verdict fs r (hasheq 'resourceType (rule-type r) 'id "bare") #f (resources->data-source '())))
  (and (pair? v) (cadr v)))

;; check-fills : Fills examples -> (listof State)
;; each gap: declined (declined.json says why), open (nothing fills it yet), filled, or failing —
;; a rule that does not translate, refuses one of the guide's own examples, or answers a test
;; otherwise than it expects; an operation whose Library does not translate
(define (check-fills fs examples)
  (define example-data (resources->data-source examples))
  (define tests-of (for/fold ([h (hash)]) ([t (in-list (fills-tests fs))])
                     (hash-update h (hash-ref t 'gap "") (lambda (l) (append l (list t))) '())))
  (for/list ([g (in-list (fills-gaps fs))])
    (define id (hash-ref g 'id))
    (define kind (hash-ref g 'kind))
    (define rs (filter (lambda (r) (equal? (rule-gap r) id)) (fills-rules fs)))
    (define code (operation-code g))
    (cond
      [(hash-has-key? (fills-declined fs) id) (state id kind 'declined (hash-ref (fills-declined fs) id))]
      [(and (pair? rs) (not (rule-open? (car rs))))
       (check-rule fs (car rs) g examples example-data (hash-ref tests-of id '()))]
      [(and code (findf (lambda (f) (equal? (op-fill-code f) (capitalized code))) (fills-ops fs)))
       => (lambda (f)
            (if (pair? (op-fill-open f))
                (state id kind 'open (format "operations/~aOperation.cql: ~a still null" (capitalized code) (string-join (op-fill-open f) ", ")))
                (check-operation fs f id kind)))]
      [else (state id kind 'open #f)])))

;; check-rule : Fills Rule gap examples data tests -> State
(define (check-rule fs r g examples data tests)
  (define id (rule-gap r))
  (define kind (hash-ref g 'kind))
  (define problem (translation-problem fs r))
  (cond
    [problem (state id kind 'failing (format "does not run: ~a" problem))]
    [else
     (define refused
       (for/list ([e (in-list examples)]
                  #:when (equal? (hash-ref e 'resourceType #f) (rule-type r))
                  #:when (eq? (rule-verdict fs r e #f data) 'refuse))
         (format "~a/~a" (rule-type r) (hash-ref e 'id "?"))))
     (define errors
       (for*/list ([e (in-list examples)]
                   #:when (equal? (hash-ref e 'resourceType #f) (rule-type r))
                   [v (in-value (rule-verdict fs r e #f data))] #:when (pair? v))
         (cadr v)))
     (define test-failures
       (for*/list ([t (in-list tests)]
                   [v (in-value (rule-verdict fs r (hash-ref t 'write) (hash-ref t 'previous #f)
                                              (resources->data-source (hash-ref t 'data '()))))]
                   #:unless (equal? (format "~a" v) (hash-ref t 'expect "accept")))
         (format "a test expecting ~a: ~a" (hash-ref t 'expect "accept") (if (pair? v) (cadr v) v))))
     (cond
       [(pair? errors) (state id kind 'failing (format "raises on the guide's examples: ~a" (car errors)))]
       [(pair? refused) (state id kind 'failing (format "refuses the guide's own example~a ~a"
                                                         (if (> (length refused) 1) "s" "")
                                                         (string-join (take refused (min 3 (length refused))) ", ")))]
       [(pair? test-failures) (state id kind 'failing (car test-failures))]
       [else (state id kind 'filled (format "rules/~aRules.cql; ~a test~a" (rule-type r) (length tests) (if (= 1 (length tests)) "" "s")))])]))

;; check-operation : Fills OpFill id kind -> State   its Library translates
(define (check-operation fs f id kind)
  (define url (hash-ref (op-fill-library f) 'url))
  (define ctx (make-context #:content (resources->data-source (fills-libraries fs)) #:data (resources->data-source '())))
  (define problem
    (for/or ([n (in-list (op-fill-outs f))])
      (with-handlers ([exn:fail? exn-message])
        (prepare-expression (hasheq 'language "text/cql-identifier" 'expression n 'reference url) (scope (list url) #f) ctx)
        #f)))
  (if problem
      (state id kind 'failing (format "does not translate: ~a" problem))
      (state id kind 'filled (format "operations/~aOperation.cql" (op-fill-code f)))))

;; state->jsexpr : State -> jsexpr
(define (state->jsexpr s)
  (define h (hasheq 'gap (state-gap s) 'kind (state-kind s) 'status (symbol->string (state-status s))))
  (if (state-detail s) (hash-set h 'detail (state-detail s)) h))

;; states-summary : (listof State) -> string
(define (states-summary states)
  (define statuses '(filled failing declined open))
  (define kinds (remove-duplicates (map state-kind states)))
  (define (count k st) (length (filter (lambda (s) (and (equal? (state-kind s) k) (eq? (state-status s) st))) states)))
  (string-append
   (format "~a gaps: ~a\n" (length states)
           (string-join (for/list ([st (in-list statuses)]) (format "~a ~a" (length (filter (lambda (s) (eq? (state-status s) st)) states)) st)) ", "))
   (string-append* (for/list ([k (in-list kinds)])
                     (format "  ~a ~a\n" k (string-join (for/list ([st (in-list statuses)] #:when (> (count k st) 0)) (format "~a ~a" (count k st) st)) ", "))))
   (string-append* (for/list ([s (in-list states)] #:when (eq? (state-status s) 'failing))
                     (format "failing ~a: ~a\n" (state-gap s) (state-detail s))))))
