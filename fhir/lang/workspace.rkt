#lang racket/base

;;; lang/workspace.rkt — the contract a language keeps with a workspace: a directory of source files
;;; in the family's languages and FHIR JSON that an agent writes, checks, runs and asks to explain.
;;;
;;; Each language provides, in its `<id>/workspace` module, one WsSupport value named
;;; `workspace-support`; a hub (fhir-mcp) loads it by collection name and knows no language internals.
;;; What the languages' files define is registered in fhir/registry, so they see each other: a CQL
;;; library uses a value set written in VCL by its canonical, examples validate against profiles
;;; written in FSH, a map's output against its target's profile.
;;;
;;; A Workspace is (workspace root config): the directory and its configuration.
;;; A WsConfig is (ws-config fhir-version canonical packages data parameters allow-remote-writes? models
;;;                          profiles audit export)
;;;   fhir-version : string                 "4.0.1" (the default) or "5.0.0"; every language follows it
;;;   canonical    : string                 the base of the canonicals the workspace defines
;;;   packages     : (listof string)        FHIR packages (a .tgz path or a package name) in context
;;;   data         : string | #f            a directory, a JSON file (a Bundle, a resource), or the base
;;;                                         url of a FHIR server (read-only unless writes are allowed)
;;;   parameters   : (hash string -> string)  CQL parameter values, each a CQL expression
;;;   allow-remote-writes? : boolean        whether `commit` may write to a FHIR server
;;;   models       : (hash name -> string)  data models made from the workspace's logical models, for
;;;                                         CQL's `using <name>`: "<canonical> [patient=<Class>]
;;;                                         [birthDate=<element>] [key=<element>] [version=<v>]" — the
;;;                                         logical models whose canonical starts with <canonical>
;;;   profiles     : (hash type -> (listof canonical))  the constraints the data keeps: every resource
;;;                                         of the type is validated against each profile when staged
;;;                                         (a commit with a violation is refused) and claims it in
;;;                                         meta.profile; `check(data: true)` holds the stored data to them
;;;   audit        : "commits" | "all"      what leaves an AuditEvent in the data: every commit (the
;;;                                         default; a Provenance too), or every run, query and apply too
;;;   export       : string | #f            a directory the store's definitions are written to as
;;;                                         text when a commit changes them (for git; fhir-mcp)
;;; read from `workspace.yaml` (a small YAML subset: `key: value`, lists of `- item`, one level of
;;; `key: value` maps) when the directory has one.
;;;
;;; The workspace's definitions are an implementation guide, and `sushi-config.yaml` — the
;;; ImplementationGuide as text, the "ig" language — states its facts: when the directory has one,
;;; its `canonical` and `fhirVersion` are the workspace's, its `dependencies` are packages in context
;;; and its `global` profiles are constraints, for every language. workspace.yaml keeps what is not
;;; the guide's (the data, the audit level, CQL parameters, remote writes, models); a fact both state
;;; is the guide's, and the difference is a warning.
;;;
;;; A WsSupport is (ws-support id artifacts run explain)
;;;   id        : the language id ("fsh", "cql", "fml", "vcl", "fhirpath", "sql-on-fhir", "capability", "ig")
;;;   artifacts : workspace (listof (cons path text)) -> (values (listof resource) (listof diagnostic))
;;;               what the language's files define, as FHIR resources, and every problem in them
;;;   run       : workspace path|#f text options -> RunResult
;;;               a file run against the data source (or ad-hoc text, with no path); raises
;;;               exn:fail:diagnostic for a positioned problem, exn:fail otherwise
;;;   explain   : workspace path|#f text subject options -> jsexpr
;;;               why the run answered what it did for one subject (a patient, a resource, a row),
;;;               each step positioned in the source
;;;   (either may be #f: the language does not run, or does not explain)
;;; The module may also provide `guide`, a string: the language's guide for agents (its repository's
;;; guide.md — the language, how to run it, its official references), which a hub serves.
;;; Options is a hash: 'entry (a define, a group…|#f), 'over (a resource type, "Type/id"|#f),
;;; 'parameters (hash name -> CQL expression), 'limit.
;;; A RunResult is (run-result kind columns rows summary)
;;;   kind    : "patients" | "resources" | "rows" | "values" | "expansion" | "transform"
;;;   columns : (listof string)    the keys of each row, in order
;;;   rows    : (listof jsexpr)    one hash per row
;;;   summary : jsexpr             counts and totals, small enough to read whole

(require racket/contract racket/string racket/list racket/path racket/file
         (only-in "support.rkt" language-id-of)
         (only-in "../spec-package.rkt" spec-package-path)
         (only-in "../release.rkt" release-of release-name release-types release-core-package fhir-version-list)
         (only-in "../yaml.rkt" exn:fail:yaml?)
         "../ig-config.rkt")

(provide
 (struct-out workspace) (struct-out ws-config) (struct-out ws-support) (struct-out run-result)
 (contract-out
  [workspace-languages (listof string?)]
  ;; workspace-language-of : path -> id | "fhir" | "sql" | #f   a view is `*.sof` (source text) or
  ;; `*.view.json` (a ViewDefinition);
  ;; any other `.json` is a FHIR resource; a `.sql` file is a table defined over the views
  [workspace-language-of (-> path-string? (or/c string? #f))]
  ;; workspace-support : id -> ws-support|#f   loaded from `<id>/workspace`; #f when not installed
  [workspace-support (-> string? (or/c ws-support? #f))]
  [current-workspace-supports (parameter/c (hash/c string? ws-support?))]
  ;; not-installed : id -> string   why a language has no support here, for a message
  [not-installed (-> string? string?)]
  ;; workspace-guide : id -> string|#f   the `guide` its `<id>/workspace` provides; #f when the
  ;; language is not installed or provides none
  [workspace-guide (-> string? (or/c string? #f))]
  ;; workspace-composes? : id -> boolean   whether the language's artifacts are made from the other
  ;; languages' (an ImplementationGuide lists them): its `<id>/workspace` provides
  ;; `composes-workspace` as #t, and a hub computes it after the others and again when they change
  [workspace-composes? (-> string? boolean?)]
  [ig-file-name string?]
  ;; workspace-implementation-guide : workspace -> ig-config | #f   the workspace's implementation
  ;; guide as its sushi-config.yaml states it (fhir/ig-config); #f when it has none, or one that is
  ;; not YAML
  [workspace-implementation-guide (-> workspace? (or/c ig-config? #f))]
  ;; with-guide : ws-config stated-keys ig-config -> (values ws-config warnings)   the guide's
  ;; canonical, FHIR version, dependencies (as packages) and global profiles (as constraints) over
  ;; workspace.yaml's; `stated-keys` are the keys workspace.yaml itself gives
  [with-guide (->* (ws-config? (listof string?) ig-config?) (string?) (values ws-config? (listof string?)))]
  [default-ws-config ws-config?]
  ;; read-workspace-config : path -> (values ws-config (listof string))   the config and its warnings
  [read-workspace-config (-> path-string? (values ws-config? (listof string?)))]
  [parse-workspace-config (-> string? (values ws-config? (listof string?)))]
  ;; open-workspace : dir [#:guide stored] -> (values workspace warnings)   workspace.yaml read when
  ;; present, and the guide's facts: sushi-config.yaml's — else those of `stored`, the workspace's
  ;; ImplementationGuide as its data holds it (the file is the working copy of that resource)
  [open-workspace (->* (path-string?) (#:guide (or/c ig-config? #f)) (values workspace? (listof string?)))]
  ;; workspace-files : workspace -> (listof path)   every file of a workspace language, sorted;
  ;; the data directory (when inside the workspace) and hidden directories left out
  [workspace-files (-> workspace? (listof path?))]
  ;; workspace-r4? : workspace -> boolean
  [workspace-r4? (-> workspace? boolean?)]
  ;; workspace-release : workspace -> "R4" | "R5" | "R6"   the FHIR release its version is of
  ;; (4.x, 6.x, anything else R5): which types read its data and which core package defines them
  [workspace-release (-> workspace? string?)]
  ;; workspace-types-module : workspace -> module-path   the module that registers that release's
  ;; types (a process holds one release's: fhir/model/registry)
  [workspace-types-module (-> workspace? symbol?)]
  ;; file-canonical : workspace kind path -> url   `<canonical>/<kind>/<file stem>`: the canonical a
  ;; file that names none is given (a VCL value set, a ViewDefinition)
  [file-canonical (-> workspace? string? path-string? string?)]
  [file-stem (-> path-string? string?)]
  ;; workspace-packages : workspace -> (values paths missing)   the configured packages: a .tgz path
  ;; (relative to the workspace), else a package in fhir-spec or FHIR_PACKAGE_PATH by name
  ;; (`hl7.fhir.us.core-6.1.0`); the names not found
  [workspace-packages (-> workspace? (values (listof path?) (listof string?)))]
  ;; workspace-core-package : workspace -> path|#f   the core package of its FHIR version
  [workspace-core-package (-> workspace? (or/c path? #f))]))

(struct workspace (root config) #:transparent)
(struct ws-config (fhir-version canonical packages data parameters allow-remote-writes? models profiles audit export) #:transparent)
(struct ws-support (id artifacts run explain) #:transparent)
(struct run-result (kind columns rows summary) #:transparent)

;; "ig" is last: an ImplementationGuide lists what the others define
(define workspace-languages '("fsh" "cql" "fml" "vcl" "fhirpath" "sql-on-fhir" "capability" "ig"))
;; support-module : id -> module name   `<id>/workspace`, but for capability apps (`#lang
;; fhir/capability`, fhir-server's), whose collection is fhir, and the implementation guide, whose
;; text is sushi-config.yaml and whose compiler is fsh's
(define (support-module id)
  (cond [(equal? id "capability") 'fhir/capability/workspace]
        [(equal? id "ig") 'fsh/ig-workspace]
        [else (string->symbol (string-append id "/workspace"))]))
(define ig-file-name "sushi-config.yaml")

;; workspace-language-of : path|string -> id | #f   decided by the file's name (what follows the
;; last `/` or `\`), in any case. Asked of every file for every statement a workspace runs: a
;; pattern run over the whole path, five times, was a quarter of a statement's time.
(define (workspace-language-of p)
  (define s (if (path? p) (path->string p) p))
  (define name
    (string-downcase
     (let loop ([i (sub1 (string-length s))])
       (cond [(< i 0) s]
             [(memv (string-ref s i) '(#\/ #\\)) (substring s (add1 i))]
             [else (loop (sub1 i))]))))
  (cond [(string=? name "sushi-config.yaml") "ig"]
        [(string-suffix? name ".view.json") "sql-on-fhir"]
        ;; a view as source text (sql-on-fhir's LANGUAGE.md), which compiles to a ViewDefinition
        [(string-suffix? name ".sof") "sql-on-fhir"]
        [(string-suffix? name ".capability.rkt") "capability"]
        [(string-suffix? name ".json") "fhir"]
        ;; a table defined by one SQL statement over the workspace's views (fhir-mcp reads it)
        [(string-suffix? name ".sql") "sql"]
        [else (language-id-of p)]))

;; not-installed : id -> string   why a language has no support here
(define (not-installed id)
  (if (equal? id "capability")
      "a server declared in #lang fhir/capability needs the source install: https://oloveluck.github.io/fhir/#(part._source)"
      (format "the ~a package is not installed" id)))

(define loaded (make-hash))
(define guides (make-hash))
;; guided-languages : the languages with a guide to read. A unit of measure is nobody's resource, so
;; UCUM has a guide and no workspace support.
(define (guide-module id)
  (cond [(equal? id "ucum") 'ucum/guide]
        [(equal? id "capability") 'fhir/capability/guide-text]
        [else (support-module id)]))
(define guided-languages (append workspace-languages '("ucum")))
(define (workspace-guide id)
  (hash-ref! guides id
             (lambda ()
               (and (member id guided-languages)
                    (with-handlers ([exn:fail:filesystem:missing-module? (lambda (_) #f)]
                                    [exn:fail:syntax:missing-module? (lambda (_) #f)])
                      (define g (dynamic-require (guide-module id) 'guide (lambda () #f)))
                      (and (string? g) g))))))
(define composers (make-hash))
(define (workspace-composes? id)
  (hash-ref! composers id
             (lambda ()
               (and (member id workspace-languages)
                    (with-handlers ([exn:fail:filesystem:missing-module? (lambda (_) #f)]
                                    [exn:fail:syntax:missing-module? (lambda (_) #f)])
                      (eq? #t (dynamic-require (support-module id) 'composes-workspace (lambda () #f))))
                    #t))))
(define current-workspace-supports (make-parameter (hash)))
(define (workspace-support id)
  (or (hash-ref (current-workspace-supports) id #f)
      (hash-ref! loaded id
                 (lambda ()
                   (and (member id workspace-languages)
                        (with-handlers ([exn:fail:filesystem:missing-module? (lambda (_) #f)]
                                        [exn:fail:syntax:missing-module? (lambda (_) #f)])
                          (define v (dynamic-require (support-module id) 'workspace-support))
                          (and (ws-support? v) v)))))))

;; ---- configuration --------------------------------------------------------------------------
(define default-ws-config (ws-config "4.0.1" "http://example.org/workspace" '() #f (hash) #f (hash) (hash) "commits" #f))

;; A Yaml here is: string | (listof string) | (listof (cons string string))
;; parse-yaml-subset : text -> (values (listof (cons key Yaml)) warnings)
(define (unquote-scalar s)
  (define t (string-trim s))
  (cond [(regexp-match #px"^\"(.*)\"$" t) => cadr]
        [(regexp-match #px"^'(.*)'$" t) => cadr]
        [else t]))
(define (strip-comment line)
  ;; a `#` at the start or after a space begins a comment, outside quotes
  (let loop ([i 0] [q #f])
    (cond [(>= i (string-length line)) line]
          [else (define c (string-ref line i))
                (cond [(and (not q) (memv c '(#\" #\'))) (loop (add1 i) c)]
                      [(and q (eqv? c q)) (loop (add1 i) #f)]
                      [(and (not q) (eqv? c #\#) (or (= i 0) (char-whitespace? (string-ref line (sub1 i))))) (substring line 0 i)]
                      [else (loop (add1 i) q)])])))
(define (parse-yaml-subset text)
  (define lines (for/list ([l (in-list (regexp-split #rx"\r?\n" text))]
                           #:unless (string=? (string-trim (strip-comment l)) ""))
                  (strip-comment l)))
  (let loop ([ls lines] [acc '()] [warnings '()])
    (cond
      [(null? ls) (values (reverse acc) (reverse warnings))]
      [else
       (define l (car ls))
       (define m (regexp-match #px"^([A-Za-z][A-Za-z0-9_-]*)\\s*:\\s*(.*)$" l))
       (cond
         [(not m) (loop (cdr ls) acc (cons (format "workspace.yaml: cannot read the line `~a`" (string-trim l)) warnings))]
         [(not (string=? (string-trim (caddr m)) "")) (loop (cdr ls) (cons (cons (cadr m) (unquote-scalar (caddr m))) acc) warnings)]
         [else
          ;; the indented block below the key: a list or a map
          (define-values (block rest) (splitf-at (cdr ls) (lambda (x) (regexp-match? #px"^\\s+\\S" x))))
          (define items
            (for/list ([b (in-list block)])
              (cond [(regexp-match #px"^\\s+-\\s*(.*)$" b) => (lambda (m) (unquote-scalar (cadr m)))]
                    [(regexp-match #px"^\\s+(\"[^\"]*\"|'[^']*'|[^:]+?)\\s*:\\s*(.*)$" b)
                     => (lambda (m) (cons (unquote-scalar (cadr m)) (unquote-scalar (caddr m))))]
                    [else (string-trim b)])))
          (loop rest (cons (cons (cadr m) items) acc) warnings)])])))

(define known-keys '("fhirVersion" "canonical" "packages" "data" "parameters" "allowRemoteWrites" "models" "profiles" "audit" "export"))

(define (parse-workspace-config text)
  (define-values (kvs warnings) (parse-yaml-subset text))
  (define (get k) (let ([p (assoc k kvs)]) (and p (cdr p))))
  (define (str k d) (let ([v (get k)]) (if (and (string? v) (not (string=? v ""))) v d)))
  (define (strings k) (let ([v (get k)]) (cond [(string? v) (list v)] [(list? v) (filter string? v)] [else '()])))
  (define (pairs k) (let ([v (get k)]) (if (list? v) (for/hash ([p (in-list v)] #:when (pair? p)) (values (car p) (cdr p))) (hash))))
  (define params (pairs "parameters"))
  (define version (str "fhirVersion" (ws-config-fhir-version default-ws-config)))
  (define unknown (for/list ([kv (in-list kvs)] #:unless (member (car kv) known-keys))
                    (format "workspace.yaml: unknown key `~a` (known: ~a)" (car kv) (string-join known-keys ", "))))
  (define version-warning
    (if (release-of version) '()
        (list (format "workspace.yaml: fhirVersion ~a is not one this workspace runs (~a)" version fhir-version-list))))
  (values (ws-config version
                     (regexp-replace #rx"/+$" (str "canonical" (ws-config-canonical default-ws-config)) "")
                     (strings "packages")
                     (str "data" #f)
                     params
                     (and (member (str "allowRemoteWrites" "false") '("true" "yes")) #t)
                     (pairs "models")
                     ;; a type named twice keeps both lines' profiles (YAML would keep the last: a
                     ;; profile added under a type already listed was silently not enforced)
                     (let ([v (get "profiles")])
                       (for/fold ([h (hash)]) ([p (in-list (if (list? v) v '()))] #:when (and (pair? p) (string? (cdr p))))
                         (hash-update h (car p) (lambda (us) (remove-duplicates (append us (string-split (cdr p))))) '())))
                     (if (equal? (str "audit" "commits") "all") "all" "commits")
                     (str "export" #f))
          (append warnings unknown version-warning
                  (if (member (str "audit" "commits") '("all" "commits")) '()
                      (list (format "workspace.yaml: audit ~a is commits or all" (str "audit" "")))))))

(define (read-workspace-config f) (parse-workspace-config (file->string f)))

;; ---- the implementation guide's facts ---------------------------------------------------------
;; with-guide : ws-config stated-keys ig-config -> (values ws-config warnings)
;; A dependency `id: version` is the package name `<id>-<version>`.
(define (with-guide c stated guide [named "sushi-config.yaml"])
  (define canonical (let ([u (ig-config-canonical guide)]) (and u (regexp-replace #rx"/+$" u ""))))
  (define version (ig-config-fhir-version guide))
  (define (differs key mine theirs)
    (if (and theirs (member key stated) (not (equal? mine theirs)))
        (list (format "workspace.yaml: ~a ~a differs from ~a's ~a, which is used" key mine named theirs))
        '()))
  (values (struct-copy ws-config c
                       [canonical (or canonical (ws-config-canonical c))]
                       [fhir-version (or version (ws-config-fhir-version c))]
                       [packages (remove-duplicates
                                  (append (for/list ([d (in-list (ig-config-dependencies guide))]) (string-append (car d) "-" (cdr d)))
                                          (ws-config-packages c)))]
                       ;; the guide's profiles of a type ahead of workspace.yaml's
                       [profiles (for/fold ([h (ws-config-profiles c)]) ([g (in-list (reverse (ig-config-globals guide)))])
                                   (hash-update h (car g) (lambda (l) (remove-duplicates (cons (cdr g) l))) '()))])
          (append (if (and version (not (release-of version)))
                      (list (format "~a: fhirVersion ~a is not one this workspace runs (~a)" named version fhir-version-list))
                      '())
                  (differs "canonical" (ws-config-canonical c) canonical)
                  (differs "fhirVersion" (ws-config-fhir-version c) version))))

;; read-guide : path -> ig-config | string   the guide file read, or why it could not be
(define (read-guide f)
  (with-handlers ([exn:fail:yaml? exn-message]) (read-ig-config f)))
(define (workspace-implementation-guide ws)
  (define f (build-path (workspace-root ws) ig-file-name))
  (and (file-exists? f) (let ([g (read-guide f)]) (and (ig-config? g) g))))

(define (open-workspace dir #:guide [stored #f])
  (define root (simplify-path (path->complete-path dir)))
  (define f (build-path root "workspace.yaml"))
  (define ig (build-path root ig-file-name))
  (define-values (c warnings stated)
    (if (file-exists? f)
        (let*-values ([(text) (file->string f)]
                      [(c ws) (parse-workspace-config text)]
                      [(kvs _w) (parse-yaml-subset text)])
          (values c ws (map car kvs)))
        (values default-ws-config '() '())))
  (define guide (and (file-exists? ig) (read-guide ig)))
  (cond [(ig-config? guide) (let-values ([(c* more) (with-guide c stated guide)])
                              (values (workspace root c*) (append warnings more)))]
        [(string? guide) (values (workspace root c) (append warnings (list guide)))]
        [stored (let-values ([(c* more) (with-guide c stated stored "the stored ImplementationGuide")])
                  (values (workspace root c*) (append warnings more)))]
        [else (values (workspace root c) warnings)]))

;; release-of-workspace : workspace -> Release   the release its fhirVersion names (fhir/release);
;; a version that names none has been warned about and is read as R5
(define (release-of-workspace ws)
  (or (release-of (ws-config-fhir-version (workspace-config ws))) (release-of "R5")))
(define (workspace-release ws) (release-name (release-of-workspace ws)))
(define (workspace-r4? ws) (equal? (workspace-release ws) "R4"))
(define (workspace-types-module ws) (release-types (release-of-workspace ws)))

(define (workspace-files ws)
  (define root (workspace-root ws))
  ;; compared as directory paths: `data: data/` is the directory `data` (with the slash, it never
  ;; matched, and every data file was taken for one of the workspace's own)
  (define data (let ([d (ws-config-data (workspace-config ws))])
                 (and d (not (regexp-match? #rx"^https?://" d))
                      (path->directory-path (simplify-path (path->complete-path d root))))))
  ;; the text export is what the store holds, written out for git: not the workspace's own files
  (define export (let ([d (ws-config-export (workspace-config ws))])
                   (and d (path->directory-path (simplify-path (path->complete-path d root))))))
  (define (skip-dir? p)
    (define name (let-values ([(_b n _d) (split-path p)]) (path->string n)))
    (or (regexp-match? #rx"^[.]" name) (equal? name "compiled")
        (and data (equal? (path->directory-path (simplify-path p)) data))
        (and export (equal? (path->directory-path (simplify-path p)) export))))
  (sort (for/list ([f (in-directory root (lambda (p) (not (skip-dir? p))))]
                   #:when (file-exists? f)
                   #:when (workspace-language-of f)
                   #:unless (regexp-match? #rx"^[.]" (path->string (file-name-from-path f)))
                   #:unless (change-file? f))
          f)
        string<? #:key path->string))

;; change-file? : path -> boolean   an FSH file that states a CHANGE to a stored resource — an
;; `Instance: Type/id` with rules alone, which `stage` lays over what the data holds — is no source
;; of the workspace: it defines nothing, and as FSH on its own it is an Instance with no InstanceOf
;; (a change written beside the sources broke the project, and the stage of that very change)
(define (change-file? f)
  (and (regexp-match? #rx"[.]fsh$" (path->string f))
       (with-handlers ([exn:fail? (lambda (_) #f)])
         (call-with-input-file f
           (lambda (in) (for/or ([l (in-lines in)]) (regexp-match? #px"^Instance:\\s*[A-Za-z]+/[A-Za-z0-9.-]+\\s*$" l)))))))

(define (workspace-packages ws)
  (for/fold ([found '()] [missing '()] #:result (values (reverse found) (reverse missing)))
            ([p (in-list (ws-config-packages (workspace-config ws)))])
    (define f (path->complete-path p (workspace-root ws)))
    (define hit (cond [(file-exists? f) (simplify-path f)]
                      [(spec-package-path (if (regexp-match? #rx"[.]tgz$" p) p (string-append p ".tgz")) #:optional? #t)]
                      [else (dependency-package p)]))
    (if hit (values (cons hit found) missing) (values found (cons p missing)))))
;; dependency-package : name -> path|#f   `<id>-<version>` as a dependency is located (fhir/ig-config:
;; fhir-spec keeps some packages under their id alone, `<id>.tgz`, when that IS the version)
(define (dependency-package name)
  (define m (regexp-match #px"^(.*)-([0-9][0-9A-Za-z.]*(?:-[0-9A-Za-z.]+)?)$" name))
  (and m (let-values ([(found _missing) (dependency-packages (list (cons (cadr m) (caddr m))))])
           (and (pair? found) (car found)))))
(define (workspace-core-package ws) (release-core-package (release-of-workspace ws)))

(define (file-stem p)
  (define n (path->string (file-name-from-path p)))
  (regexp-replace #rx"([.]view)?[.][^.]+$" n ""))
(define (file-canonical ws kind p)
  (string-append (ws-config-canonical (workspace-config ws)) "/" kind "/" (file-stem p)))

(module+ test
  (require rackunit)
  ;; a file's language, held to the patterns it was decided by (over whole paths, in any case)
  (let ([by-pattern (lambda (p)
                      (define s (string-downcase p))
                      (cond [(regexp-match? #rx"(^|[/\\\\])sushi-config[.]yaml$" s) "ig"]
                            [(regexp-match? #rx"[.]view[.]json$|[.]sof$" s) "sql-on-fhir"]
                            [(regexp-match? #rx"[.]capability[.]rkt$" s) "capability"]
                            [(regexp-match? #rx"[.]json$" s) "fhir"]
                            [(regexp-match? #rx"[.]sql$" s) "sql"]
                            [else (language-id-of p)]))])
    (for ([p (in-list '("sushi-config.yaml" "/w/sushi-config.yaml" "C:\\w\\Sushi-Config.YAML" "/w/my-sushi-config.yaml"
                        "/w/bp.view.json" "/w/BP.VIEW.JSON" "/w/bp.sof" "/w/BP.SOF" "/w/sof" "/w/a.json" "/w/.json" "/w/a.json/" "/w.json/a.txt"
                        "/w/clinic.capability.rkt" "/w/t.sql" "/w/x.fsh" "/w/x.cql" "/w/x.map" "/w/x.vcl" "/w/x.fhirpath"
                        "/w/readme.md" "/w/view.json" "a.sql.bak"))])
      (check-equal? (workspace-language-of p) (by-pattern p) p))
    (check-equal? (workspace-language-of (string->path "/w/bp.view.json")) "sql-on-fhir"))
  (check-equal? (workspace-language-of "a/b.view.json") "sql-on-fhir")
  (check-equal? (workspace-language-of "a/b.sof") "sql-on-fhir")
  (check-equal? (file-stem "a/b.sof") "b")
  (check-equal? (workspace-language-of "a/Patient-1.json") "fhir")
  (check-equal? (workspace-language-of "a/x.cql") "cql")
  (check-false (workspace-language-of "a/notes.md"))
  (check-equal? (workspace-language-of "a/sushi-config.yaml") "ig")
  (check-equal? (workspace-language-of "sushi-config.yaml") "ig")
  (check-false (workspace-language-of "a/my-sushi-config.yaml"))
  ;; the guide's facts over workspace.yaml's: its canonical and version, its dependencies as
  ;; packages, its global profiles ahead of the configured ones
  (let-values ([(c warnings)
                (with-guide (struct-copy ws-config default-ws-config [canonical "http://x"] [packages '("local/x.tgz")]
                                         [profiles (hash "Patient" '("http://x/StructureDefinition/p"))])
                            '("canonical")
                            (parse-ig-config (string-append "id: example.clinic\ncanonical: http://example.org/clinic/\nfhirVersion: [5.0.0]\n"
                                                            "dependencies:\n  hl7.fhir.us.core: 6.1.0\n  hl7.fhir.uv.ips:\n    version: 2.0.1\n"
                                                            "global:\n  Patient:\n    - http://example.org/clinic/StructureDefinition/a\n"
                                                            "    - http://example.org/clinic/StructureDefinition/b\n")))])
    (check-equal? (ws-config-canonical c) "http://example.org/clinic")
    (check-equal? (ws-config-fhir-version c) "5.0.0")
    (check-equal? (ws-config-packages c) '("hl7.fhir.us.core-6.1.0" "hl7.fhir.uv.ips-2.0.1" "local/x.tgz"))
    (check-equal? (ws-config-profiles c)
                  (hash "Patient" '("http://example.org/clinic/StructureDefinition/a" "http://example.org/clinic/StructureDefinition/b"
                                    "http://x/StructureDefinition/p")))
    (check-equal? warnings '("workspace.yaml: canonical http://x differs from sushi-config.yaml's http://example.org/clinic, which is used")))
  (let-values ([(_c warnings) (with-guide default-ws-config '() (parse-ig-config "fhirVersion: 3.0.2\n"))])
    (check-regexp-match #rx"3.0.2 is not one" (car warnings)))
  (let-values ([(c warnings) (with-guide default-ws-config '() (parse-ig-config "fhirVersion: 6.0.0-ballot4\n"))])
    (check-equal? (ws-config-fhir-version c) "6.0.0-ballot4")
    (check-false (ormap (lambda (w) (regexp-match? #rx"is not one" w)) warnings)))
  (define-values (c ws)
    (parse-workspace-config
     (string-append "# a workspace\nfhirVersion: 4.0.1\ncanonical: http://example.org/fhir/  # trailing slash dropped\n"
                    "packages:\n  - hl7.fhir.us.core-6.1.0\n  - \"local/x.tgz\"\n"
                    "data: https://hapi.fhir.org/baseR4\n"
                    "parameters:\n  \"Measurement Period\": Interval[@2025-01-01, @2025-12-31]\n"
                    "allowRemoteWrites: true\nmystery: 1\n"
                    "models:\n  Clinic: http://example.org/clinic patient=Member birthDate=born\n"
                    "profiles:\n  Observation: http://example.org/fhir/StructureDefinition/a1c http://example.org/fhir/StructureDefinition/lab\n"
                    "audit: all\n")))
  (check-equal? (ws-config-canonical c) "http://example.org/fhir")
  (check-equal? (ws-config-packages c) '("hl7.fhir.us.core-6.1.0" "local/x.tgz"))
  (check-equal? (ws-config-data c) "https://hapi.fhir.org/baseR4")
  (check-equal? (hash-ref (ws-config-parameters c) "Measurement Period") "Interval[@2025-01-01, @2025-12-31]")
  (check-true (ws-config-allow-remote-writes? c))
  (check-equal? (ws-config-models c) (hash "Clinic" "http://example.org/clinic patient=Member birthDate=born"))
  (check-equal? (ws-config-profiles c) (hash "Observation" '("http://example.org/fhir/StructureDefinition/a1c" "http://example.org/fhir/StructureDefinition/lab")))
  ;; a type on two lines keeps both
  (let-values ([(c2 _w) (parse-workspace-config "profiles:\n  Observation: http://x/a\n  Observation: http://x/b\n")])
    (check-equal? (ws-config-profiles c2) (hash "Observation" '("http://x/a" "http://x/b"))))
  (check-equal? (ws-config-audit c) "all")
  (check-equal? (length ws) 1)
  (check-regexp-match #rx"unknown key `mystery`" (car ws))
  (define-values (d _w) (parse-workspace-config ""))
  (check-equal? d default-ws-config)
  (define-values (_c3 w3) (parse-workspace-config "fhirVersion: 3.0.2\n"))
  (check-regexp-match #rx"3.0.2 is not one" (car w3))
  ;; R6 is a version a workspace runs: its own types, its own core package
  (define-values (c6 w6) (parse-workspace-config "fhirVersion: 6.0.0-ballot4\n"))
  (check-equal? w6 '())
  (define ws6 (workspace (current-directory) c6))
  (check-equal? (workspace-release ws6) "R6")
  (check-equal? (workspace-types-module ws6) 'fhir/r6/types)
  (check-false (workspace-r4? ws6))
  (check-equal? (workspace-release (workspace (current-directory) d)) "R4")
  (check-equal? (workspace-types-module (workspace (current-directory) d)) 'fhir/r4/schemas)
  ;; files: the languages and JSON, not the data directory, hidden or compiled directories
  (define dir (make-temporary-directory))
  (for ([f '("a.cql" "v.vcl" "q.view.json" "notes.md" "data/Patient-1.json" ".git/x.cql" "compiled/y.cql" "sub/p.fsh")])
    (make-parent-directory* (build-path dir f))
    (with-output-to-file (build-path dir f) (lambda () (display "x"))))
  (with-output-to-file (build-path dir "workspace.yaml") (lambda () (display "data: data\ncanonical: http://x\n")))
  (define-values (w _) (open-workspace dir))
  (check-equal? (map (lambda (p) (path->string (find-relative-path (workspace-root w) p))) (workspace-files w))
                '("a.cql" "q.view.json" "sub/p.fsh" "v.vcl"))
  (check-equal? (file-canonical w "ValueSet" (build-path dir "v.vcl")) "http://x/ValueSet/v")
  (check-equal? (file-stem "q.view.json") "q")
  (check-true (workspace-r4? w))
  (check-false (workspace-support "cobol"))
  ;; a sushi-config.yaml states the workspace's guide: its facts are the workspace's, for every
  ;; language; what workspace.yaml says otherwise is a warning; the file is the "ig" language's
  (with-output-to-file (build-path dir "workspace.yaml") #:exists 'truncate
    (lambda () (display "data: data\ncanonical: http://x\npackages:\n  - local/x.tgz\nprofiles:\n  Patient: http://x/StructureDefinition/p\n")))
  (with-output-to-file (build-path dir "sushi-config.yaml")
    (lambda () (display "id: x.guide\ncanonical: http://guide.example\nfhirVersion: 5.0.0\ndependencies:\n  hl7.fhir.us.core: 6.1.0\nglobal:\n  Patient: http://guide.example/StructureDefinition/q\n")))
  (let-values ([(wi warnings) (open-workspace dir)])
    (define ci (workspace-config wi))
    (check-equal? (ws-config-canonical ci) "http://guide.example")
    (check-equal? (ws-config-fhir-version ci) "5.0.0")
    (check-equal? (ws-config-packages ci) '("hl7.fhir.us.core-6.1.0" "local/x.tgz"))
    (check-equal? (ws-config-profiles ci) (hash "Patient" '("http://guide.example/StructureDefinition/q" "http://x/StructureDefinition/p")))
    (check-equal? (ws-config-data ci) "data")
    (check-equal? (length warnings) 1)
    (check-regexp-match #rx"canonical http://x differs from sushi-config.yaml's http://guide.example" (car warnings))
    (check-not-false (member "sushi-config.yaml" (map (lambda (p) (path->string (find-relative-path (workspace-root wi) p))) (workspace-files wi))))
    (check-equal? (ig-config-id (workspace-implementation-guide wi)) "x.guide"))
  ;; a guide file that is not YAML is one warning, and no guide
  (with-output-to-file (build-path dir "sushi-config.yaml") #:exists 'truncate (lambda () (display "a: &anchor b\n")))
  (let-values ([(wi warnings) (open-workspace dir)])
    (check-equal? (ws-config-canonical (workspace-config wi)) "http://x")
    (check-equal? (length warnings) 1)
    (check-false (workspace-implementation-guide wi)))
  ;; a broken file is still the working copy: a stored guide does not answer for it
  (let-values ([(wi _w) (open-workspace dir #:guide (parse-ig-config "canonical: http://stored.example\nfhirVersion: 4.0.1\n"))])
    (check-equal? (ws-config-canonical (workspace-config wi)) "http://x"))
  (delete-file (build-path dir "sushi-config.yaml"))
  ;; no file: the guide the data holds gives the facts, and a difference names it
  (let-values ([(wi warnings) (open-workspace dir #:guide (parse-ig-config (string-append "canonical: http://stored.example\nfhirVersion: 4.0.1\n"
                                                                                         "global:\n  Observation: http://stored.example/StructureDefinition/lab\n")))])
    (check-equal? (ws-config-canonical (workspace-config wi)) "http://stored.example")
    (check-equal? (hash-ref (ws-config-profiles (workspace-config wi)) "Observation") '("http://stored.example/StructureDefinition/lab"))
    (check-regexp-match #rx"differs from the stored ImplementationGuide's http://stored.example" (car warnings)))
  ;; `data: data/`, as the guide and `fhir-mcp init` write it, is the same directory (with the slash
  ;; it was not left out: every data file counted as one of the workspace's)
  (with-output-to-file (build-path dir "workspace.yaml") #:exists 'truncate (lambda () (display "data: data/\ncanonical: http://x\n")))
  (define-values (w2 _2) (open-workspace dir))
  (check-equal? (map (lambda (p) (path->string (find-relative-path (workspace-root w2) p))) (workspace-files w2))
                '("a.cql" "q.view.json" "sub/p.fsh" "v.vcl"))
  (delete-directory/files dir))
