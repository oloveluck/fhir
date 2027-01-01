#lang racket/base

;;; cli.rkt — `raco fhir <command>`: the foundation's commands.
;;;
;;;   raco fhir regen [r6|r4|r5|sdc|cpg|backport|bulkdata|tools|cds-hooks|smart|all]  regenerate the type tower(s), or a guide's operations and
;;;                                           extension catalogue (sdc, cpg), from fhir-spec
;;;   raco fhir check [r6|r4|r5|sdc|cpg|backport|bulkdata|tools|cds-hooks|smart|all]  verify the committed files match a fresh regen (CI guard)
;;;   raco fhir roundtrip <file.json> [Type] [--fhir-version v]   parse FHIR JSON to a typed node and
;;;                                           re-serialize (by R6's types unless a version is asked for)
;;;   raco fhir roundtrip-tck [r4|r5|r6]      round-trip the whole core corpus
;;;   raco fhir snapshot <sd.json> [--fhir-version v]   generate a StructureDefinition's snapshot (over
;;;                                           the core package of the version asked for, else of the
;;;                                           definition's own fhirVersion, else R5's)
;;; Validation is `raco fhir-validate` (fhir-validation), serving `raco fhir-server` (fhir-server); the
;;; languages have their own: raco fhirpath | cql | fsh | vcl | fml.

(require racket/list racket/match (only-in racket/path find-relative-path) (only-in racket/string string-join) (only-in racket/file make-directory*)
         (only-in fhir/parallel parallel-map)
         (only-in json jsexpr->string read-json)
         (only-in fhir/serialize/read-json read-fhir-json)
         fhir/codegen/gen
         fhir/codegen/check
         fhir/codegen/target
         fhir/codegen/guide
         fhir/codegen/hooks-spec
         (only-in fhir/codegen/smart-spec generate-smart-spec check-smart-spec)
         fhir/result/result
         fhir/serialize/from-json
         fhir/serialize/to-json
         (only-in fhir/release release-of release-name release-core-package load-release-types!
                  fhir-version-choices fhir-version-list)
         fhir/subcommands)

;; A target is a tower (r6, r4, r5: gen-target) or a guide (sdc, cpg: guide-target, codegen/guide.rkt —
;; a guide's operations and extension catalogue, generated from its package).
(define (targets-of arg)
  (cond [(or (not arg) (equal? arg "all")) (list target-r6 target-r4 target-r5)]
        [(guide-target-for (string->symbol arg)) '()]
        [(member arg '("cds-hooks" "smart")) '()]
        [else (list (target-for (string->symbol arg)))]))
;; CDS Hooks is in no package: its objects and hooks are generated from the specification's own
;; tables (codegen/hooks-spec.rkt)
(define (hooks-spec? arg) (or (not arg) (member arg '("all" "cds-hooks"))))
;; SMART App Launch likewise: its lists and tables are read from its pages (codegen/smart-spec.rkt)
(define (smart-spec? arg) (or (not arg) (member arg '("all" "smart"))))
(define (guides-of arg)
  (cond [(or (not arg) (equal? arg "all")) guide-targets]
        [(guide-target-for (string->symbol arg)) => list]
        [else '()]))

(define (cmd-regen arg)
  (for ([t (in-list (targets-of arg))]) (generate-tower t))
  (for ([g (in-list (guides-of arg))]) (generate-guide g))
  (when (hooks-spec? arg) (generate-hooks-spec))
  (when (smart-spec? arg) (generate-smart-spec)))

(define (cmd-check arg)
  ;; the towers regenerate in parallel, one place per target (fhir/parallel), each named by its id
  (define drift
    (append (append* (parallel-map '(fhir/codegen/check check-tower/id) (map gen-target-id (targets-of arg))))
            (append-map check-guide (guides-of arg))
            (if (hooks-spec? arg) (check-hooks-spec) '())
            (if (smart-spec? arg) (check-smart-spec) '())))
  (cond
    [(null? drift) (printf "check: generated tree is up to date.\n")]
    [else
     (eprintf "check: ~a generated file(s) differ from a fresh regen — run `raco fhir regen`:\n"
              (length drift))
     (for ([f (in-list drift)]) (eprintf "  ~a\n" f))
     (exit 1)]))

;; version-option : args command -> (values Release|#f args)   `--fhir-version v` taken out of the
;; arguments: its release, or #f when it is not given; a version that names none is a usage error
(define (version-option as command)
  (define at (member "--fhir-version" as))
  (cond [(not at) (values #f as)]
        [(null? (cdr at)) (usage-error "fhir" usages command "--fhir-version needs a value")]
        [else (values (or (release-of (cadr at))
                          (usage-error "fhir" usages command
                                       (format "--fhir-version takes ~a (got ~a)" fhir-version-list (cadr at))))
                      (append (take as (- (length as) (length at))) (cddr at)))]))

(define (cmd-roundtrip file type [release #f])
  (load-release-types! (or release (release-of "R6")))   ; the types the resource is read by
  (define js (call-with-input-file file read-fhir-json))
  (define r (from-json js #:type (and type (string->symbol type))))
  (cond
    [(err? r)
     (eprintf "roundtrip: parse failed: ~a\n" (validation-error-message (err-error r)))
     (exit 1)]
    [else
     (define out (node->jsexpr (ok-value r)))
     (displayln (jsexpr->string out))
     (unless (equal? out js)
       (eprintf "roundtrip: WARNING — re-serialized JSON differs from input (may be key order / _field).\n"))]))

;; raco fhir snapshot <sd.json> — generate + print a StructureDefinition's snapshot
;; The base definitions are the core package's of ONE release: the one asked for, else the one the
;; definition says it is written for (`fhirVersion`), else R5.
(define (cmd-snapshot file [asked #f])
  (define sd (call-with-input-file file read-json))
  (define release (or asked
                      (let ([v (and (hash? sd) (hash-ref sd 'fhirVersion #f))]) (and (string? v) (release-of v)))
                      (release-of "R5")))
  (load-release-types! release)
  (define core (release-core-package release))
  (unless core
    (eprintf "snapshot: needs the ~a core package: raco pkg install fhir-spec\n" (release-name release)) (exit 1))
  (define generate-snapshot (dynamic-require 'fhir/sd/snapshot 'generate-snapshot))
  (define snap (parameterize ([(dynamic-require 'fhir/sd/sd-index 'current-sd-packages) (list core)])
                 (generate-snapshot sd)))
  (displayln (jsexpr->string (hash-set sd 'snapshot (hasheq 'element snap)))))

;; raco fhir new pipeline <dir> — a copy of the Racket pipeline template (fhir-examples'
;; examples/intake-pipeline: an FSH profile, an FML map, a CQL library and main.rkt) to start from;
;; the compiled/ folders are left behind. A rerun's agent copied it with a `racket -e` inside `cp`.
(define templates '(("pipeline" "fhir-examples" "examples" "intake-pipeline")))
;; from-the-examples : string -> void   where a template is when it is not installed (it is a Racket
;; program, so it comes with a source install)
(define (from-the-examples what)
  (eprintf "new: ~a is in the fhir-examples repository. With a source install (https://oloveluck.github.io/fhir/#(part._source)):\n  git clone https://github.com/oloveluck/fhir-examples.git\n  raco pkg install --link --auto fhir-examples\n" what))

;; raco fhir new tests [dir] — the template's tests.rkt alone, beside files of one's own (it finds their
;; layout: the folder declaring a Profile, the one holding Instances, the QuestionnaireResponse json);
;; a rerun's agent generated the whole template to take this one file out of it
(define (cmd-new-tests dir)
  (define src (with-handlers ([exn:fail? (lambda (_) #f)])
                (collection-file-path "tests.rkt" "fhir-examples" "examples" "intake-pipeline")))
  (unless (and src (file-exists? src))
    (from-the-examples "the tests") (exit 1))
  (define to (build-path dir "tests.rkt"))
  (when (file-exists? to) (eprintf "new: ~a already exists\n" (path->string to)) (exit 2))
  (make-directory* dir)
  (copy-file src to)
  (printf "~a: the pipeline's gate. Its checks: the profiles' folder checks clean; each example in the\n" (path->string to))
  (printf "  invalid folder breaks the profile at its line; main.rkt's intake answers on either side of the\n")
  (printf "  65th birthday and refuses a response with no birth date at the map's rule. It finds your layout\n")
  (printf "  (or set the names at its top). next: raco test ~a\n" (path->string to)))
(define (cmd-new kind dir)
  (define spec (assoc kind templates))
  (unless spec (usage-error "fhir" usages "new" (format "no template ~a (there is: ~a)" kind (string-join (map car templates) ", "))))
  (define src (with-handlers ([exn:fail? (lambda (_) #f)])
                (apply collection-file-path "main.rkt" (cdr spec))))
  (unless (and src (file-exists? src))
    (from-the-examples (format "the ~a template" kind)) (exit 1))
  (when (or (file-exists? dir) (directory-exists? dir))
    (eprintf "new: ~a already exists\n" dir) (exit 2))
  (define-values (from _n _d) (split-path src))
  (let copy ([from from] [to (string->path dir)])
    (make-directory* to)
    (for ([f (in-list (directory-list from))]
          #:unless (member (path->string f) '("compiled" ".DS_Store")))
      (define a (build-path from f))
      (if (directory-exists? a) (copy a (build-path to f)) (copy-file a (build-path to f)))))
  (printf "~a: the pipeline template (fsh/, fsh-invalid/, qr2patient.map, Intake.cql, main.rkt, qr.json, tests.rkt)\n" dir)
  (printf "next: cd ~a && raco test tests.rkt   (then: racket main.rkt qr.json)\n" dir))

;; raco fhir guide [topic] — a guide (the workspace, a language, FHIR itself) printed: the same text
;; as `raco fhir-mcp guide`, under the family's own command (the Racket route needs no MCP server;
;; the guides are kept by fhir-mcp, loaded only when asked for)
(define (cmd-guide topic [more '()])
  (define (need name)
    (dynamic-require 'fhir/mcp/resources name
                     (lambda () (eprintf "guide: the guides come with the fhir-mcp package: raco pkg install fhir-mcp\n") (exit 1))))
  (define topics (need 'learn-topics))
  (define text-of (need 'learn-text))
  ;; `--blocks` lists the guide's code blocks, `--block N` prints one (a recipe to save as a file)
  (define which
    (match more
      ['() #f]
      [(list "--blocks") 'list]
      [(list "--block" n) (if (exact-positive-integer? (string->number n)) (string->number n) n)]
      [_ (usage-error "fhir" usages "guide" (format "after the topic: --blocks, or --block N or a name (got ~a)" (string-join more " ")))]))
  (cond
    [(not topic) (for ([t (in-list topics)]) (printf "~a  ~a\n" (car t) (cdr t)))
                 (printf "\nraco fhir guide <topic> prints one (--blocks lists its code blocks, --block N or --block <name> prints one)\n")]
    [(and which (text-of topic))
     => (lambda (text)
          (define out ((need 'guide-block-text) text which))
          (if out (display out)
              (usage-error "fhir" usages "guide" (format "~a has no block ~a (--blocks lists its ~a blocks)" topic (cadr more) (length ((need 'guide-blocks) text))))))]
    [(text-of topic) => display]
    [else (usage-error "fhir" usages "guide" (format "no guide ~a (topics: ~a)" topic (string-join (map car topics) ", ")))]))

;; cmd-check-files : (listof string) -> void   every language file's problem in one run (`raco make`
;; stops at the first failing module); exit 1 when any has one
(define (cmd-check-files args)
  (for ([a (in-list args)] #:unless (or (file-exists? a) (directory-exists? a)))
    (usage-error "fhir" usages "check-files" (format "no file or directory ~a" a)))
  (define files ((run-from-source "fhir check-files" 'fhir/check-files 'files-to-check) (if (null? args) (list ".") args)))
  (define check (run-from-source "fhir check-files" 'fhir/check-files 'check-file))
  (define shown (lambda (p) (let ([r (path->string (find-relative-path (simplify-path (current-directory)) p))])
                              (if (regexp-match? #rx"^[.][.]/[.][.]/" r) (path->string p) r))))
  (define failed
    (for/list ([f (in-list files)])
      (define problem (check f))
      ;; a file that needs another module required first is not a failure: said apart, not as `ok`
      ;; beside a compile error (a rerun's agent read "ok … note: … compile error" as a contradiction)
      (cond [(pair? problem) (printf "needs context  ~a — ~a\n" (shown f) (cdr problem)) #f]
            [problem (eprintf "~a\n\n" problem) (shown f)]
            [else (printf "ok  ~a\n" (shown f)) #f])))
  (define bad (filter values failed))
  (printf "~a file~a checked, ~a with a problem~a\n" (length files) (if (= 1 (length files)) "" "s") (length bad)
          (if (null? bad) "" (format ": ~a" (string-join bad ", "))))
  (when (null? files) (printf "(no #lang .fsh, .map, .fml, .cql or .vcl file found)\n"))
  (unless (null? bad) (exit 1)))

;; cmd-fetch : (listof string) -> void   a package and what it declares, into the directory the
;; commands look in (--into, else FHIR_PACKAGE_PATH's first directory, else the machine's own)
(define (cmd-fetch as)
  (define into (let ([m (member "--into" as)]) (and m (pair? (cdr m)) (cadr m))))
  (define plain (let loop ([as as]) (cond [(null? as) '()] [(equal? (car as) "--into") (loop (if (pair? (cdr as)) (cddr as) '()))] [else (cons (car as) (loop (cdr as)))])))
  (unless (pair? plain) (usage-error "fhir" usages "fetch"))
  (define fetch! (dynamic-require 'fhir/package-fetch 'fetch-with-dependencies!))
  (define missing-note (dynamic-require 'fhir/package-set 'missing-dependencies-note))
  (define dirs (dynamic-require 'fhir/spec-package 'current-package-directories))
  (define own (dynamic-require 'fhir/spec-package 'fetched-package-directory))
  (define env (getenv "FHIR_PACKAGE_PATH"))
  (define dir (cond [into (path->complete-path into)]
                    [(and env (not (equal? env ""))) (car (path-list-string->path-list env '()))]
                    [else (own)]))
  (define-values (fetched left)
    (with-handlers ([exn:fail? (lambda (e) (eprintf "raco fhir fetch: ~a\n" (exn-message e)) (exit 1))])
      (fetch! (car plain) (if (pair? (cdr plain)) (cadr plain) "latest") dir)))
  (for ([f (in-list fetched)])
    (printf "~a ~a ~a (~a MB)\n" (if (cadddr f) "fetched" "have   ") (car f) (cadr f)
            (/ (round (/ (file-size (caddr f)) 100000.0)) 10.0)))
  (for ([l (in-list left)]) (eprintf "left out: ~a ~a (~a)\n" (car l) (cadr l) (caddr l)))
  (printf "in ~a\n" (path->string dir))
  (unless (or (equal? dir (own)) (member dir (map (lambda (d) (path->complete-path d)) (dirs))))
    (printf "(name that directory in FHIR_PACKAGE_PATH for the commands to find them)\n"))
  (define note (parameterize ([dirs (cons dir (dirs))]) (missing-note (caddr (car fetched)))))
  (when note (eprintf "note: ~a\n" note)))

;; cmd-language : (listof string) -> void   the language a guide defines (fhir/ig, in the
;; fhir-validation package, loaded by name): its words; one word's elements, slices and a form to
;; start from; or resources written in it
(define (cmd-language as)
  (define (flag? name) (and (member name as) #t))
  (define plain (filter (lambda (a) (not (regexp-match? #rx"^--" a))) as))
  (unless (pair? plain) (usage-error "fhir" usages "language"))
  (define (need name)
    (with-handlers ([exn:fail:filesystem? (lambda (_) (eprintf "raco fhir language: the fhir-validation package is not installed\n") (exit 2))])
      (dynamic-require (if (memq name '(guide-summary word-description)) 'fhir/ig/describe 'fhir/ig/guide) name)))
  (define g (with-handlers ([(need 'exn:fail:guide?) (lambda (e) (eprintf "raco fhir language: ~a\n" (exn-message e)) (exit 2))])
              ((need 'open-guide) (car plain))))
  (cond
    [(flag? "--form")
     (when (null? (cdr plain)) (usage-error "fhir" usages "language" "--form takes the resources' JSON files"))
     (require-files! "fhir" usages "language" (cdr plain))
     (define failed
       (for/sum ([f (in-list (cdr plain))])
         (define json (with-input-from-file f (lambda () ((dynamic-require 'json 'read-json)))))
         (define text (and (hash? json) ((need 'guide-form-text) g json)))
         (cond [text (printf "~a\n\n" text) 0]
               [else (eprintf "~a: the words of ~a cannot state it (it is no resource of a type or profile the guide knows, or holds what its definition lacks)\n" f (car plain)) 1])))
     (unless (zero? failed) (exit 1))]
    [(null? (cdr plain)) (display ((need 'guide-summary) g))]
    [else
     (define text ((need 'word-description) g (string->symbol (cadr plain)) #:all? (flag? "--all")))
     (cond [text (display text)]
           [else (eprintf "raco fhir language: `~a` is no profile of ~a and no resource type of its FHIR version~a (raco fhir language ~a lists its words)\n"
                          (cadr plain) (car plain)
                          ((dynamic-require 'fhir/suggest 'did-you-mean) (cadr plain) (map symbol->string ((need 'guide-words) g)))
                          (car plain))
                 (exit 2)])]))

(define usages
  '(("regen"         "raco fhir regen [r6|r4|r5|sdc|cpg|backport|bulkdata|tools|cds-hooks|smart|all]   regenerate the type tower(s), or a guide's modules, from fhir-spec")
    ("check"         "raco fhir check [r6|r4|r5|sdc|cpg|backport|bulkdata|tools|cds-hooks|smart|all]   committed generated files match a fresh regen")
    ("roundtrip"     "raco fhir roundtrip <file.json> [Type] [--fhir-version 4.0.1|5.0.0|6.0.0-ballot4]   (R6's types unless said)")
    ("roundtrip-tck" "raco fhir roundtrip-tck [r4|r5|r6]")
    ("snapshot"      "raco fhir snapshot <sd.json> [--fhir-version 4.0.1|5.0.0|6.0.0-ballot4]   (the definition's own fhirVersion unless said)")
    ("check-files"   "raco fhir check-files [dir|file …]   compile every #lang .fsh/.map/.cql/.vcl file (default: this directory) and report each one's problem, all in one run")
    ("new"           "raco fhir new pipeline <dir> | tests [dir]   copy the Racket pipeline template (FSH + FML + CQL + main.rkt) to <dir>, or its tests.rkt alone into [dir] (default .)")
    ("fetch"         "raco fhir fetch <package> [version] [--into dir]   a published package (a guide) with everything it depends on, from packages.fhir.org, where the commands find it")
    ("language"      "raco fhir language <guide> [word [--all]] | <guide> --form <resource.json>…   the language an implementation guide defines (#lang fhir/ig <guide>): its words; a word's elements and slices with a form to start from; or resources written in it. <guide>: a package's name, a .tgz, or a guide's folder")
    ("guide"         "raco fhir guide [topic [--blocks | --block N|name]]   print a guide (workspace, fhir, cql, fsh, fml, fhirpath, vcl, sql-on-fhir, capability, …), its code blocks, or one to save")))

(module+ main
  (define (arg as n) (and (> (length as) n) (list-ref as n)))
  (define (needs-file as) (unless (arg as 0) (usage-error "fhir" usages (current-command))) (require-files! "fhir" usages (current-command) (list (arg as 0))))
  (define current-command (make-parameter #f))
  (define (cmd name f) (cons name (lambda (as) (parameterize ([current-command name]) (f as)))))
  (run-subcommands
   "fhir" usages
   (make-immutable-hash
    (list (cmd "regen" (lambda (as) (cmd-regen (arg as 0))))
          (cmd "check" (lambda (as) (cmd-check (arg as 0))))
          (cmd "roundtrip" (lambda (given)
                             (define-values (release as) (version-option given "roundtrip"))
                             (needs-file as)
                             (cmd-roundtrip (arg as 0) (arg as 1) release)))
          (cmd "roundtrip-tck"
               (lambda (as)
                 (define v (or (arg as 0) "r5"))
                 (unless (member v '("r4" "r5" "r6")) (usage-error "fhir" usages "roundtrip-tck"))
                 (run-from-source "fhir roundtrip-tck" `(submod ,(string->symbol (string-append "fhir/tests/example-roundtrip-" v)) main))))
          (cmd "snapshot" (lambda (given)
                            (define-values (release as) (version-option given "snapshot"))
                            (needs-file as)
                            (cmd-snapshot (arg as 0) release)))
          (cmd "guide" (lambda (as) (cmd-guide (arg as 0) (if (pair? as) (cdr as) '()))))
          (cmd "language" (lambda (as) (cmd-language as)))
          (cmd "check-files" (lambda (as) (cmd-check-files as)))
          (cmd "fetch" (lambda (as) (cmd-fetch as)))
          (cmd "new" (lambda (as)
                       (cond [(equal? (arg as 0) "tests") (cmd-new-tests (or (arg as 1) "."))]
                             [else (unless (and (arg as 0) (arg as 1)) (usage-error "fhir" usages "new"))
                                   (cmd-new (arg as 0) (arg as 1))])))))
   (vector->list (current-command-line-arguments))))
