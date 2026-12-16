#lang racket/base

;;; codegen/smart-spec.rkt — SMART App Launch as data, GENERATED from its specification's pages.
;;;
;;; SMART App Launch's package (hl7.fhir.uv.smart-app-launch) holds the launch-Task profiles and a
;;; few codes; the protocol is prose, lists and tables on the specification's pages. The vendored
;;; Markdown source (fhir-spec/inputs/smart-app-launch/, SOURCE.txt) is READ, as CDS Hooks' is:
;;; `raco fhir regen smart` writes fhir/smart/spec.rkt, `raco fhir check smart` holds the
;;; committed file to a fresh generation. The shapes are kernel/smart-definition.rkt's.
;;;
;;; What is read, and where:
;;;   the capabilities     conformance.md, "#### Capabilities": `* \`name\`: …` under the heading
;;;                        that groups it, up to the next `### `
;;;   the configuration    conformance.md, "##### Metadata": `- \`name\`: **OBLIGATION**, …`
;;;   the permissions      scopes-and-launch-context.md: `* \`c\` for \`create\``, each with its
;;;                        `* <Level> level [interaction](…)` items
;;;   v1 as v2             the same page: `* v1 \`.read\` ⇒ v2 \`.rs\``
;;;   the tables           every `<table class="table">` of the pages, a row each `<tr>`: the
;;;                        name in `<code>`, required when its label says so, a `Fixed value:` kept;
;;;                        and every Markdown grid table (`a | b`), a row each code its first
;;;                        cell writes in backticks (the scopes page's launch, identity and
;;;                        refresh scopes, its launch context parameters)
;;;
;;; A table is named `<page>/<level-3 heading>/<level-4 heading>` (an absent level-4 heading left
;;; out), slugged; a name two tables of a
;;; page would share takes the table's own title after it. It is the identifier `table:<name>`.

(require racket/contract racket/file racket/list racket/match racket/path racket/string
         fhir/spec-package
         fhir/kernel/smart-definition
         (only-in "gen.rkt" committed-path))

(provide
 (contract-out
  [smart-spec-files (-> (listof (cons/c (listof string?) string?)))]
  [generate-smart-spec (-> void?)]
  [check-smart-spec (-> (listof string?))]
  [capabilities-of (-> string? (listof smart-capability?))]
  [fields-of (-> string? (listof smart-field?))]
  [permissions-of (-> string? (listof smart-permission?))]
  [v1-of (-> string? (listof smart-v1?))]
  [tables-of (-> string? string? (listof (cons/c string? smart-table?)))]
  [scope-grammar-of (-> string? (values (listof string?) (listof string?)))]))

(define out-root '("smart"))
(define (input . parts) (apply build-path (path-only (spec-package-path "inputs/smart-app-launch/SOURCE.txt")) parts))
(define (page name) (file->string (input (string-append name ".md"))))

;; lines : string -> (listof string)
(define (lines text) (string-split text "\n" #:trim? #f))

;; heading : string -> (cons level text) | #f
(define (heading line)
  (match (regexp-match #px"^(#+)\\s+(.*?)\\s*$" line)
    [(list _ hashes text) (cons (string-length hashes) text)]
    [_ #f]))

;; plain : string -> string   text without tags, code marks, emphasis, links
(define (plain s)
  (let* ([t (regexp-replace* #rx"{%[^%]*%}" s "")]
         [t (regexp-replace* #rx"<[^>]*>" t "")]
         [t (regexp-replace* #rx"\\[([^]]*)\\]\\([^)]*\\)" t "\\1")]
         [t (regexp-replace* #rx"[*`]" t "")])
    (string-trim t)))

;; slug : string -> string
(define (slug s)
  (string-trim (regexp-replace* #rx"-+" (regexp-replace* #rx"[^a-z0-9]+" (string-downcase (plain s)) "-") "-") "-"))

;; section : string string -> (listof string)   the lines after the heading `title` (at any
;; level) up to the next heading of that level or a higher one
(define (section text title)
  (let loop ([ls (lines text)])
    (match ls
      ['() '()]
      [(cons l more)
       (match (heading l)
         [(cons level (== title))
          (takef more (lambda (x) (match (heading x) [(cons lv _) (> lv level)] [#f #t])))]
         [_ (loop more)])])))

;; ---- capabilities ------------------------------------------------------------------------------------
(define (capabilities-of text)
  (let loop ([ls (section text "Capabilities")] [group #f] [acc '()])
    (match ls
      ['() (reverse acc)]
      [(cons l more)
       (cond
         [(heading l) => (lambda (h) (loop more (plain (cdr h)) acc))]
         [(regexp-match #px"^\\*\\s+`([a-z0-9-]+)`\\s*:(.*)$" l)
          => (lambda (m) (loop more group (cons (smart-capability (cadr m) group
                                                                   (or (regexp-match? #rx"experimental" (caddr m)) (and group (regexp-match? #rx"(?i:experimental)" group) #t)))
                                                 acc)))]
         [else (loop more group acc)])])))

;; ---- the .well-known fields --------------------------------------------------------------------------
(define (fields-of text)
  (for*/list ([l (in-list (section text "Metadata"))]
              [m (in-value (regexp-match #px"^-\\s+`([a-z_]+)`\\s*:\\s*\\*\\*([A-Z]+)" l))]
              #:when m)
    (smart-field (cadr m) (string->symbol (string-downcase (caddr m))))))

;; ---- permissions -------------------------------------------------------------------------------------
(define (permissions-of text)
  (define ls (section text "Scopes for requesting FHIR Resources"))
  (let loop ([ls ls] [cur #f] [acc '()])
    (define (done) (if cur (cons (finish cur) acc) acc))
    (match ls
      ['() (reverse (done))]
      [(cons l more)
       (cond
         [(regexp-match #px"^\\*\\s+`([a-z])`\\s+for\\s+`([a-z]+)`" l)
          => (lambda (m) (loop more (list (string-ref (cadr m) 0) (caddr m) '()) (done)))]
         [(and cur (regexp-match #px"^\\s+\\*\\s+([A-Za-z]+)\\s+level\\s+\\[([a-z-]+)\\]" l))
          => (lambda (m) (loop more (list (car cur) (cadr cur)
                                          (cons (cons (string-downcase (cadr m)) (caddr m)) (caddr cur)))
                               acc))]
         [else (loop more cur acc)])])))
(define (finish cur) (smart-permission (car cur) (cadr cur) (reverse (caddr cur))))

(define (v1-of text)
  (for*/list ([l (in-list (lines text))]
              [m (in-value (regexp-match #px"^\\*\\s+v1\\s+`[.]([a-z*]+)`\\s+⇒\\s+v2\\s+`[.]([a-z]+)`" l))]
              #:when m)
    (smart-v1 (cadr m) (caddr m))))

;; ---- the scope grammar ----------------------------------------------------------------------------
;; scope-grammar-of : text -> (values contexts letters)   from the railroad diagram's source, kept in
;; a comment of the "FHIR Resource Scope Syntax" section: `Diagram( Choice(0, 'patient', 'user',
;; 'system'), … Optional('c'), Optional('r') …)`
(define (scope-grammar-of text)
  (match (regexp-match #px"Diagram\\((.*)\\)\\s*$" (or (for/first ([l (in-list (lines text))] #:when (regexp-match? #rx"^Diagram[(]" l)) l) ""))
    [(list _ body)
     (define first-choice (cadr (regexp-match #px"Choice\\(0,([^)]*)\\)" body)))
     (values (regexp-match* #px"'([a-z]+)'" first-choice #:match-select cadr)
             (regexp-match* #px"Optional\\('([a-z])'\\)" body #:match-select cadr))]
    [_ (values '() '())]))

;; ---- tables ------------------------------------------------------------------------------------------
;; tables-of : page-name text -> (listof (cons name Table))
(define (tables-of name text)
  ;; each table with the level-3 and level-4 headings above it and its title
  (define found
    (let loop ([ls (lines text)] [h3 ""] [h4 ""] [acc '()])
      (match ls
        ['() (reverse acc)]
        [(cons l more)
         (match (heading l)
           [(cons 3 t) (loop more t "" acc)]
           [(cons 4 t) (loop more h3 t acc)]
           [_ (cond
                [(regexp-match? #rx"<table" l)
                 (define-values (body after) (splitf-at more (lambda (x) (not (regexp-match? #rx"</table>" x)))))
                 (define html (string-join body "\n"))
                 (define title (match (regexp-match #rx"<th[^>]*>([^<]*)</th>" html) [(list _ t) t] [_ ""]))
                 (loop (if (pair? after) (cdr after) after) h3 h4 (cons (list h3 h4 title (rows-of html)) acc))]
                [(and (pair? more) (regexp-match? #px"\\|" l) (regexp-match? #px"^-+(\\|-+)+\\s*$" (car more)))
                 (define-values (body after) (splitf-at (cdr more) grid-row?))
                 (define rows (grid-rows-of body))
                 (loop after h3 h4 (if (null? rows) acc (cons (list h3 h4 (string-trim (car (string-split l "|"))) rows) acc)))]
                [else (loop more h3 h4 acc)])])])))
  (define base (for/list ([f (in-list found)])
                 (string-join (cons name (filter (lambda (s) (> (string-length s) 0)) (list (slug (car f)) (slug (cadr f))))) "/")))
  (for/list ([f (in-list found)] [b (in-list base)])
    (cons (if (> (count (lambda (x) (equal? x b)) base) 1) (string-append b "/" (slug (caddr f))) b)
          (smart-table (plain (caddr f)) (cadddr f)))))

;; A Markdown grid table (the pages' `a | b` tables, ended by a blank line or `{:.grid}`): a row
;; each line, named by the code(s) its first cell writes in backticks (`openid fhirUser` is two);
;; a row with none (prose, an experimental "Others") names nothing. Neither required nor fixed:
;; these tables list scopes and context parameters, not a request's parameters.
;; grid-row? : string -> boolean
(define (grid-row? l) (and (regexp-match? #px"\\|" l) (not (regexp-match? #px"^\\s*\\{:" l))))
;; grid-rows-of : (listof string) -> (listof Row)
(define (grid-rows-of body)
  (for*/list ([l (in-list body)]
              [code (in-list (regexp-match* #px"`([^`]*)`" (car (string-split l "|" #:trim? #f)) #:match-select cadr))]
              [name (in-list (string-split code))])
    (smart-row name #f #f)))

;; rows-of : html -> (listof Row)
(define (rows-of html)
  (for*/list ([tr (in-list (cdr (regexp-split #rx"<tr>" html)))]
              [tds (in-value (regexp-match* #px"(?s:<td>(.*?)</td>)" tr #:match-select cadr))]
              #:when (pair? tds)
              [name (in-value (match (regexp-match #rx"<code>([^<]*)</code>" (car tds)) [(list _ n) n] [_ #f]))]
              #:when name)
    (smart-row name
               (and (pair? (cdr tds)) (regexp-match? #rx">required<" (cadr tds)))
               (match (regexp-match #px"Fixed value:\\s*<code>([^<]*)</code>" tr) [(list _ v) v] [_ #f]))))

;; ---- the file ----------------------------------------------------------------------------------------
(define table-pages '("app-launch" "backend-services" "client-confidential-asymmetric" "scopes-and-launch-context"))

(define (source-commit)
  (match (regexp-match #px"(?m:^Commit:\\s+([0-9a-f]{40}))" (file->string (input "SOURCE.txt")))
    [(list _ c) c]
    [_ "an unnamed commit"]))

(define (spec-source)
  (define conformance (page "conformance"))
  (define scopes (page "scopes-and-launch-context"))
  (define tables (append-map (lambda (p) (tables-of p (page p))) table-pages))
  (define (lines-of items show) (apply string-append (for/list ([x (in-list items)]) (string-append "\n   " (show x)))))
  (string-append
   "#lang racket/base\n"
   ";;; GENERATED — DO NOT EDIT (verified by raco fhir check).\n"
   ";; SMART App Launch 2.2.0, from its specification's Markdown source (HL7/smart-app-launch at\n"
   ";; " (source-commit) ", CC-BY-4.0; fhir-spec/inputs/smart-app-launch/):\n"
   ";; its capabilities, the .well-known/smart-configuration fields, the scope permissions, v1's\n"
   ";; permissions as v2's, and each table of its pages (codegen/smart-spec.rkt says where each is read).\n"
   "(require fhir/kernel/smart-definition)\n"
   "(provide capabilities configuration-fields permissions v1-permissions scope-contexts scope-letters tables\n"
   "         " (string-join (for/list ([t (in-list tables)]) (string-append "table:" (car t))) "\n         ") ")\n\n"
   "(define capabilities\n  (list"
   (lines-of (capabilities-of conformance) (lambda (c) (format "~s" c)))
   "))\n\n(define configuration-fields\n  (list"
   (lines-of (fields-of conformance) (lambda (f) (format "~s" f)))
   "))\n\n(define permissions\n  (list"
   (lines-of (permissions-of scopes) (lambda (p) (format "~s" p)))
   "))\n\n(define v1-permissions\n  (list"
   (lines-of (v1-of scopes) (lambda (v) (format "~s" v)))
   "))\n\n"
   (let-values ([(contexts letters) (scope-grammar-of scopes)])
     (format ";; the scope grammar's railroad diagram: its contexts, and its permission letters in order\n(define scope-contexts '~s)\n(define scope-letters '~s)\n"
             contexts letters))
   (apply string-append
          (for/list ([t (in-list tables)])
            (format "\n(define table:~a\n  ~s)\n" (car t) (cdr t))))
   ";; every table by its identifier\n(define tables\n  (list"
   (apply string-append (for/list ([t (in-list tables)]) (format "\n   (cons 'table:~a table:~a)" (car t) (car t))))
   "))\n"))

(define (smart-spec-files) (list (cons (append out-root '("spec.rkt")) (spec-source))))

(define (generate-smart-spec)
  (for ([f (in-list (smart-spec-files))])
    (define p (committed-path (car f) "fhir"))
    (make-directory* (path-only p))
    (call-with-output-file p #:exists 'replace (lambda (o) (display (cdr f) o))))
  (printf "generated fhir/~a from SMART App Launch's pages: 1 file\n" (string-join out-root "/")))

(define (check-smart-spec)
  (for/list ([f (in-list (smart-spec-files))]
             #:unless (let ([p (committed-path (car f) "fhir")])
                        (and (file-exists? p) (string=? (file->string p) (cdr f)))))
    (string-join (car f) "/")))

(module+ test
  (require rackunit)
  (define conf (string-append "#### Capabilities\n\nwords\n\n##### Launch Modes\n\n* `launch-ehr`: support for EHR\n"
                              "##### Permissions\n\n* `permission-online`: x. This capability is deemed *experimental*.\n"
                              "### Other\n\n* `nope`: no\n\n##### Metadata\n"
                              "- `issuer`: **CONDITIONAL**, String\n- `introspection_endpoint` :  **RECOMMENDED**, URL\n"
                              "- `smart_app_state_endpoint`: **OPTIONAL, DEPRECATED**, URL\n"))
  (check-equal? (capabilities-of conf)
                (list (smart-capability "launch-ehr" "Launch Modes" #f) (smart-capability "permission-online" "Permissions" #t)))
  (check-equal? (fields-of conf)
                (list (smart-field "issuer" 'conditional) (smart-field "introspection_endpoint" 'recommended)
                      (smart-field "smart_app_state_endpoint" 'optional)))
  (define sc (string-append "### Scopes for requesting FHIR Resources\n\n* `c` for `create`\n  * Type level [create](http://x)\n"
                            "* `r` for `read`\n  * Instance level [read](x)\n  * Instance level [vread](x)\n"
                            "    Note that some servers\n### Next\n\n* v1 `.read` ⇒ v2 `.rs`\n* v1 `.*` ⇒ v2 `.cruds`\n"))
  (check-equal? (permissions-of sc)
                (list (smart-permission #\c "create" '(("type" . "create")))
                      (smart-permission #\r "read" '(("instance" . "read") ("instance" . "vread")))))
  (check-equal? (v1-of sc) (list (smart-v1 "read" "rs") (smart-v1 "*" "cruds")))
  (define tb (string-append "### Obtain access token\n#### Request\n<table class=\"table\">\n<thead><th colspan=\"3\">Parameters</th></thead>\n"
                            "<tbody>\n<tr>\n<td><code>grant_type</code></td>\n<td><span class=\"label label-success\">required</span></td>\n"
                            "<td>Fixed value: <code>client_credentials</code></td>\n</tr>\n<tr>\n<td><code>jku</code></td>\n"
                            "<td><span class=\"label label-info\">optional</span></td>\n<td>The url</td>\n</tr>\n</tbody>\n</table>\n"))
  (check-equal? (tables-of "p" tb)
                (list (cons "p/obtain-access-token/request"
                            (smart-table "Parameters" (list (smart-row "grant_type" #t "client_credentials") (smart-row "jku" #f #f))))))
  (check-equal? (slug "Launch App: EHR Launch") "launch-app-ehr-launch")
  (let-values ([(c l) (scope-grammar-of "x\nDiagram( Choice(0, 'patient', 'user'), Choice(0, '/'), Optional('c'),  Optional('r'), Optional(Sequence('?')))\n")])
    (check-equal? c '("patient" "user"))
    (check-equal? l '("c" "r"))))
