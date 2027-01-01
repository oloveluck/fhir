#lang racket/base

;;; server-cli.rkt — `raco fhir-server <command>`: servers generated from FHIR specs.
;;;
;;;   raco fhir-server serve-ig <ig> …        a FHIR server generated from an IG package (store/ig-server)
;;;   raco fhir-server serve <app.rkt> [port] serve a #lang fhir/capability module's `app`
;;;   raco fhir-server load <store.db> <file|dir>
;;;   raco fhir-server evaluate-measure <store.db> <Measure> --period-start D --period-end D …

(require racket/list (only-in racket/os getpid)
         (only-in json jsexpr->string write-json read-json)
         (only-in racket/file make-temporary-file make-directory*)
         (only-in racket/string string-join)
         (only-in fhir/release release-of release-types release-core load-release-types! fhir-version-list)
         fhir/subcommands)

;; raco fhir-server serve-ig <ig|dir> [--db store.db] [--port 8080] [--bearer token] [--no-examples] [--no-validate] [--gaps]
;; (a guide that states no server, or `--capability held`: served from what it holds — store/ig-plan.rkt)
;; Generate a FHIR server FROM an Implementation Guide package (store/ig-server.rkt): the IG's FHIR
;; version picks the tower, its server CapabilityStatement the types/interactions/parameters, its
;; SearchParameters (over core) the search catalog; writes are validated against claimed profiles.
;; <ig> is a package name in fhir-spec (hl7.fhir.us.core), a .tgz name there, or a path. By default
;; the IG's examples are loaded (validated) into the store. --gaps prints the IG requirements this
;; server does not meet and exits.
;; --capability picks one of several server CapabilityStatements (CQF Measures: measure-calculation-
;; service-example serves $evaluate-measure); --load preloads data; --tz-offset is the CQL evaluation
;; timezone (default UTC). --operation (repeatable) serves an implemented operation the guide's
;; statement does not name, where its OperationDefinition applies it (`--operation '$sql-run'
;; --operation '$sql-export'`: SQL on FHIR's queries over the store); /metadata names it.
;; --bulk-export serves Bulk Data's `$export` (system, Patient, Group) over the store
;; (http/bulk-export), the Bulk Data guide's requirement statement imported.
;; guide-package : string -> string   what serve-ig is given, as a package: a guide's DIRECTORY
;; (its FSH and sushi-config.yaml) is compiled and packed for this run, through fsh, loaded when a
;; directory is given; its problems are printed as `raco fsh` prints them and an error stops here.
;; A package's name or file is itself.
(define (guide-package ig)
  (cond
    [(directory-exists? ig)
     (define (fsh name)
       (with-handlers ([exn:fail:filesystem? (lambda (_) (eprintf "serve-ig: a guide's directory is compiled by the fsh package, which is not installed\n") (exit 2))])
         (dynamic-require 'fsh/project name)))
     (define p ((fsh 'compile-project) ig))
     (define problems ((fsh 'project-diagnostics) p))
     (unless (null? problems)
       ((dynamic-require 'fhir/diagnostic 'emit-diagnostics) problems
        #:text-of (lambda (s) (and s (hash-ref ((fsh 'project-texts) p) s #f))))
       (when (for/or ([d (in-list problems)]) (eq? ((dynamic-require 'fhir/diagnostic 'diagnostic-severity) d) 'error))
         (exit 1)))
     (unless ((fsh 'project-config) p)
       (eprintf "serve-ig: ~a has no sushi-config.yaml (the guide's id, canonical and FHIR version)\n" ig) (exit 2))
     (path->string ((fsh 'pack-project!) p (make-temporary-file "guide-~a.tgz")))]
    [else ig]))

(define (cmd-serve-ig args)
  (define open-store (dynamic-require 'fhir/store/fhir-sqlite 'open-fhir-store))
  (define ig-package-path (dynamic-require 'fhir/store/ig-server 'ig-package-path))
  (define make-ig-server (dynamic-require 'fhir/store/ig-server 'make-ig-server))
  (define load-ig-examples! (dynamic-require 'fhir/store/ig-server 'load-ig-examples!))
  (define srv-app (dynamic-require 'fhir/store/ig-server 'ig-server-app))
  (define srv-gaps (dynamic-require 'fhir/store/ig-server 'ig-server-gaps))
  (define srv-plan (dynamic-require 'fhir/store/ig-server 'ig-server-plan))
  (define gap->list (dynamic-require 'fhir/store/ig-server 'gap->list))
  (define serve-app (dynamic-require 'fhir/http/server 'serve-app))
  (define (opt name default) (let ([m (member name args)]) (if (and m (pair? (cdr m))) (cadr m) default)))
  (define flag? (lambda (name) (and (member name args) #t)))
  (define ig (car args))
  (define package (guide-package ig))
  (define db (opt "--db" #f))
  ;; no --db: a store in a temporary file, gone when the server stops
  (unless db
    (set! db (path->string (make-temporary-file "fhir-ig-~a.db")))
    (void (plumber-add-flush! (current-plumber)
                              (lambda (_) (for ([suffix (in-list '("" "-wal" "-shm"))])
                                            (define f (string-append db suffix))
                                            (with-handlers ([exn:fail? void]) (when (file-exists? f) (delete-file f))))))))
  (define port (string->number (opt "--port" "8080")))
  (define offset (let ([o (opt "--tz-offset" #f)])
                   (cond [(and o (regexp-match #px"^([+-])([0-9]{2}):([0-9]{2})$" o))
                          => (lambda (m) (* (if (equal? (cadr m) "-") -1 1) (+ (* 60 (string->number (caddr m))) (string->number (cadddr m)))))]
                         [o (eprintf "serve-ig: --tz-offset is ±hh:mm\n") (exit 2)]
                         [else 0])))
  ;; a dependency the guide declares and nothing here provides narrows what is validated: said
  (let ([note ((dynamic-require 'fhir/package-set 'missing-dependencies-note) (ig-package-path package))])
    (when note (eprintf "note: ~a\n" note)))
  (define store (open-store db))
  ;; --topic <SubscriptionTopic.json> (repeatable): the topics the server's subscriptions are to,
  ;; each a SubscriptionTopic as FHIR R5 writes one; with any, the server notifies
  (define topics
    (for/list ([file (in-list (option-values args "--topic"))])
      (unless (file-exists? file) (eprintf "serve-ig: cannot read ~a\n" file) (exit 2))
      (define js (with-handlers ([exn:fail? (lambda (_) #f)]) (call-with-input-file file read-json)))
      (unless (hash? js) (eprintf "serve-ig: ~a is not a JSON resource\n" file) (exit 2))
      js))
  ;; --built <dir>: the code a build compiled from the guide's English (store/build.rkt; raco
  ;; fhir-server build): each rule holds every write of its type, each operation it answers is
  ;; served; `raco fhir-server serve <dir>` comes here
  (define built (let ([d (opt "--built" #f)])
                  (and d (begin (unless (file-exists? (build-path d "build.lock"))
                                  (eprintf "serve-ig: ~a is no build (raco fhir-server build <guide> -o ~a)\n" d d) (exit 2))
                                ((dynamic-require 'fhir/store/build 'open-build) d)))))
  (define built-ops
    (if built
        (let-values ([(_m resources _e) ((dynamic-require 'fhir/package 'read-package) (ig-package-path package)
                                                                                     #:select (lambda (f) (regexp-match? #rx"^OperationDefinition-" f)))])
          (for/list ([o (in-list ((dynamic-require 'fhir/store/build 'build-operations) built (map cdr resources)))])
            ((dynamic-require 'fhir/operation 'register-operation!) o)
            ((dynamic-require 'fhir/operation 'operation-code) o)))
        '()))
  (define rules
    (and built
         (let ([refusals (dynamic-require 'fhir/store/build 'build-refusals)])
           (lambda (js previous data) (refusals built js previous data)))))
  (define srv
    (with-handlers ([exn:fail:user? (lambda (e) (eprintf "serve-ig: ~a\n" (regexp-replace #rx"^serve-ig: " (exn-message e) "")) (exit 2))])
      (make-ig-server store (ig-package-path package) #:validate? (not (flag? "--no-validate")) #:rules rules
                      #:url (format "http://localhost:~a" port)
                      #:capability (opt "--capability" #f) #:offset offset #:topics topics
                      #:operations (option-values args "--operation")
                      #:bulk-export? (flag? "--bulk-export"))))
  (define gaps (srv-gaps srv))
  ;; a build's CQL Libraries are definitions the server holds (an operation's logic is read from them)
  (when built
    (define put! (dynamic-require 'fhir/store/ig-server 'ig-server-put!))
    (for ([lib (in-list ((dynamic-require 'fhir/store/build 'build-libraries) built))]) (put! srv lib))
    (define (rule? c) (and (eq? ((dynamic-require 'fhir/store/build 'code-kind) c) 'rule)
                           (not ((dynamic-require 'fhir/store/build 'code-problem) c))))
    (printf "built: writes are held to ~a; operations answered by code: ~a\n"
            (counted (length (filter rule? ((dynamic-require 'fhir/store/build 'build-codes) built))) "rule file")
            (if (null? built-ops) "none" (string-join (map (lambda (c) (string-append "$" c)) built-ops) ", "))))
  ;; a guide that states no server (or `--capability held`) is served from what it holds: said
  (define held? ((dynamic-require 'fhir/store/ig-plan 'ig-plan-derived?) (srv-plan srv)))
  (when held?
    (eprintf "~a: served from what it holds (~a resource types), not from a server it states~a\n" ig
             (length ((dynamic-require 'fhir/store/ig-server 'ig-plan-resources) (srv-plan srv)))
             (if (equal? (opt "--capability" #f) "held") "" ": it states none")))
  (cond
    [(flag? "--gaps")
     (for ([g (in-list gaps)]) (printf "~a\n" (string-join (map (lambda (x) (format "~a" x)) (gap->list g)) "\t")))
     ;; none is said (on stderr: the rows on stdout stay a table): nothing printed read the same as
     ;; nothing run
     (when (null? gaps)
       (if held?
           (eprintf "~a: nothing it holds is unserved (every operation it defines has an implementation)\n" ig)
           (eprintf "~a: no unmet requirement (every SHALL, SHOULD and MAY of its CapabilityStatement is served)\n" ig)))]
    [else
     ;; --load <file|dir> (repeatable): Bundles, resources, .cql libraries into the store
     (for ([m (in-list (let loop ([as args]) (cond [(member "--load" as) => (lambda (t) (if (pair? (cdr t)) (cons (cadr t) (loop (cddr t))) '()))] [else '()])))])
       (define n (report-loaded ((dynamic-require 'fhir/store/load 'load-files!) store m
                                 #:search-params ((dynamic-require 'fhir/store/ig-server 'ig-server-catalog) srv)
                                 #:tower ((dynamic-require 'fhir/store/ig-server 'ig-plan-tower) (srv-plan srv)))))
       (printf "loaded ~a from ~a\n" (counted n "resource") m))
     (unless (flag? "--no-examples")
       (define-values (n listed) (load-ig-examples! srv))
       ;; a held guide's own definitions are stored as published, valid or not, and listed apart
       (define (as-published? r) (regexp-match? #rx"^stored as published: " (cdr r)))
       (define rejected (filter (lambda (r) (not (as-published? r))) listed))
       (define published (filter as-published? listed))
       (printf "loaded ~a~a; ~a rejected by validation\n" (counted n (if held? "resource" "example")) (if held? " of the guide" "") (length rejected))
       (for ([r (in-list rejected)]) (printf "  ~a: ~a\n" (car r) (cdr r)))
       (unless (null? published)
         (printf "~a of the guide's own definitions do not validate and are stored as published:\n" (length published))
         (for ([r (in-list published)])
           (define why (substring (cdr r) (string-length "stored as published: ")))
           (printf "  ~a: ~a\n" (car r) (if (> (string-length why) 160) (string-append (substring why 0 160) "…") why)))))
     (if (null? gaps)
         (printf "every requirement of the guide is met\n")
         (printf "~a of the guide not met, ~a of them SHALL (fhir-server serve-ig ~a --gaps lists them)\n"
                 (counted (length gaps) "requirement")
                 (length (filter (lambda (g) (equal? (list-ref (gap->list g) 3) "SHALL")) gaps)) ig))
     (define bearer (opt "--bearer" #f))
     (define authority (smart-authority (opt "--auth" #f) ((dynamic-require 'fhir/store/ig-plan 'ig-plan-core-tgz) (srv-plan srv))))
     (define base-url (opt "--base-url" #f))
     (when (and base-url (not (regexp-match? #rx"^https?://" base-url)))
       (raise-user-error 'fhir-server "--base-url must be an http or https url: ~a" base-url))
     (define stop (listening serve-app (srv-app srv) port #:bearer bearer #:authority authority #:base-url base-url
                             #:on-listen (lambda (p) (set! port p))))
     (when bearer (printf "requests need: Authorization: Bearer ~a  (GET /metadata is public)\n" bearer))
     (when authority
       (printf "SMART: requests need an access token from /token (Backend Services, or an app launched at /authorize; clients: ~a); /metadata and /.well-known/ are public\n"
               (opt "--auth" #f))
       (unless base-url
         (printf "SMART: the server's url is read from each request's Host header; give --base-url so that the aud a client signs, and the id_token's iss, cannot be chosen by a request\n")))
     ;; heartbeats are owed on a clock: asked each second (nothing is sent unless one is due)
     (when (pair? topics)
       (define heartbeat! (dynamic-require 'fhir/store/ig-server 'ig-server-heartbeat!))
       (printf "notifying on ~a: ~a\n" (counted (length topics) "topic")
               (string-join (for/list ([t (in-list topics)]) (format "~a" (hash-ref t 'url "?"))) ", "))
       (void (thread (lambda () (let loop () (sleep 1) (with-handlers ([exn:fail? void]) (heartbeat!  srv)) (loop))))))
     (printf "FHIR server for ~a on http://localhost:~a  (store: ~a; Ctrl-C, or kill ~a, to stop)\n" ig port db (getpid))
     (flush-output)                                 ; a script waiting on a log file reads the line now
     (with-handlers ([exn:break? (lambda (_) (stop))]) (sync/enable-break never-evt))]))

;; raco fhir-server serve <app.rkt> [port] — serve a #lang fhir/capability module's `app` over HTTP
;; cmd-check : file -> void   the app's declarations compiled, one line per resource and operation (not
;; the whole CapabilityStatement `racket app.rkt` prints: 150 lines to learn it compiles); a mistake is
;; its own lines, exit 1. What a handler answers is checked when the operation runs, not here.
(define (cmd-check file)
  (define full (path->complete-path file))
  (define cs
    (with-handlers ([exn:fail? (lambda (e) (eprintf "~a\n" (exn-message e)) (exit 1))])
      ((dynamic-require 'fhir/serialize/to-json 'node->jsexpr) (dynamic-require full 'capability-statement))))
  (define rest1 (let ([r (hash-ref cs 'rest '())]) (if (pair? r) (car r) (hasheq))))
  (define (codes xs k) (for/list ([x (in-list xs)]) (hash-ref x k "?")))
  (printf "ok  ~a  (FHIR ~a)\n" file (hash-ref cs 'fhirVersion "?"))
  (for ([r (in-list (hash-ref rest1 'resource '()))])
    (define sps (codes (hash-ref r 'searchParam '()) 'name))
    (printf "  ~a: ~a~a\n" (hash-ref r 'type) (string-join (codes (hash-ref r 'interaction '()) 'code) ", ")
            (if (null? sps) "" (format "; search by ~a" (string-join sps ", "))))
    (for ([o (in-list (hash-ref r 'operation '()))]) (printf "    ~a\n" (hash-ref o 'name))))
  (for ([o (in-list (hash-ref rest1 'operation '()))]) (printf "  ~a (system)\n" (hash-ref o 'name)))
  (printf "(what an operation answers is checked when it runs: serve it and call each once)\n"))

(define (cmd-serve file port-str [store #f] #:log? [log? #f])
  ;; the language's reader: the downloaded tools carry no Racket to compile a module with
  (unless (with-handlers ([exn:fail? (lambda (_) #f)]) (module-declared? 'fhir/capability/lang/reader #t))
    (eprintf "fhir-server: a server declared in #lang fhir/capability needs the source install: https://oloveluck.github.io/fhir/#(part._source)\n")
    (exit 2))
  (define serve-app (dynamic-require 'fhir/http/server 'serve-app))
  ;; --store: every resource declared without a repository lives in that SQLite FHIR store
  (define app (parameterize ([(dynamic-require 'fhir/capability/runtime 'current-repository-factory)
                              (and store ((dynamic-require 'fhir/capability/store 'store-file-factory) store))])
                (dynamic-require (path->complete-path file) 'app)))
  (define asked (or (and port-str (string->number port-str)) 8080))
  (define port asked)
  (define stop (listening serve-app app asked #:log? log? #:on-listen (lambda (p) (set! port p))))
  ;; what is served and where its data lives: the store `--store` named, else the module's own
  ;; `(server #:store …)` (beside it), else a temporary store; the pid, so a script can stop it
  (define stores ((dynamic-require 'fhir/capability/store 'opened-store-files)))
  (printf "FHIR server on http://localhost:~a  (Ctrl-C, or kill ~a, to stop)\n" port (getpid))
  ;; how a search with a parameter the app does not declare is answered — on a server of patient data,
  ;; lenient answers every patient's resources (said in a warning entry); strict refuses it
  (printf "search: ~a\n" (if ((dynamic-require 'fhir/capability/runtime 'strict-search-app?) app)
                              "strict (a parameter the app does not declare is refused, 400)"
                              "lenient (a parameter the app does not declare is ignored, and said in the Bundle; (server #:search-handling \"strict\") refuses it)"))
  (printf "store: ~a\n" (if (null? stores) "a temporary SQLite file, removed when the server stops (--store keeps one)"
                             ;; created with the first request that touches it (a server stopped
                             ;; before any left no file, and the file the banner named was not there)
                             (string-append (string-join (map path->string stores) ", ")
                                            (if (ormap file-exists? stores) "" " (created on the first request)"))))
  (flush-output)                                          ; said at once, even when the output is a file
  (with-handlers ([exn:break? (lambda (_) (stop))]) (sync/enable-break never-evt)))

;; smart-authority : path | #f core-package -> Authority | #f   the clients file of `--auth`, read
;; (fhir/auth/authority), with the core package's Patient compartment (fhir/auth/compartment)
(define (smart-authority file core)
  (and file
       (let ([read-clients (dynamic-require 'fhir/auth/authority 'read-clients)]
             [make-authority (dynamic-require 'fhir/auth/authority 'make-authority)]
             [patient-compartment (dynamic-require 'fhir/auth/compartment 'patient-compartment)])
         (unless (file-exists? file) (raise-user-error 'fhir-server "--auth: no such file: ~a" file))
         (make-authority (read-clients (call-with-input-file file read-json))
                         #:compartment (if core (patient-compartment core) (hash))))))

;; listening : serve-app app port … -> stop   serve, or say in one line why not: a port in use was a
;; stack trace through tcp-listen (port 0 picks a free one, and the banner prints it)
(define (listening serve-app app port #:log? [log? #f] #:bearer [bearer #f] #:authority [authority #f] #:base-url [base-url #f]
                   #:on-listen [on-listen #f])
  (with-handlers ([exn:fail:network?
                   (lambda (e) (eprintf "fhir-server: cannot listen on port ~a (in use?); --port 0 picks a free one\n" port) (exit 1))])
    (serve-app app #:port port #:log? log? #:bearer bearer #:authority authority #:base-url base-url #:on-listen on-listen)))

;; raco fhir-server load <store.db> <file|dir> [--fhir-version v] — Bundles, single resources and .cql
;; libraries (store/load.rkt), indexed for search by the core package's own SearchParameters for the
;; FHIR version (R4 unless said). It indexed with the engine's few built-in parameters, so a server
;; later started over the store answered `Patient?birthdate=lt1980` with nothing. It does not
;; validate: a server validates what is written through it.
;; `--validate` holds every resource to its base type and the profiles it claims BEFORE anything is
;; written (`--package <name|file.tgz>`, repeatable: a guide and what it depends on in context): the
;; problems are listed, each with its file, and nothing is loaded when one is an error. Without it the
;; load checks nothing (a store filled this way held `"gender": "femme"` and a server over it served it).
(define (cmd-load db-path src [version "4.0.1"] #:validate? [validate? #f] #:packages [packages '()])
  (define-values (tower core catalog) (version-catalog version "load"))
  (when validate? (validate-before-load! src version core packages))
  (define store ((dynamic-require 'fhir/store/fhir-sqlite 'open-fhir-store) db-path))
  (define total (report-loaded ((dynamic-require 'fhir/store/load 'load-files!) store src
                                #:search-params catalog #:tower tower)))
  (printf "loaded ~a into ~a (indexed for FHIR ~a search)\n" (counted total "resource") db-path version)
  ((dynamic-require 'fhir/store/fhir-sqlite 'close-fhir-store) store))
;; cmd-reindex : store-path version -> void   every stored resource indexed for search again, with
;; the search parameters of the FHIR version (as `load` indexes): after an upgrade that changed how
;; values are indexed, or for a store loaded with another catalogue
(define (cmd-reindex db-path [version "4.0.1"] #:params [named #f] #:kinds [kinds '()])
  (define-values (tower _core whole) (version-catalog version "reindex"))
  (define sp-name (dynamic-require 'fhir/store/fhir-engine 'search-param-name))
  (define sp-kind (dynamic-require 'fhir/store/fhir-engine 'search-param-kind))
  ;; --kind date: every parameter of that kind, by name (after a change to how the kind is indexed)
  (define params
    (let ([of-kinds (for*/list ([sps (in-hash-values whole)] [sp (in-list sps)]
                                #:when (member (symbol->string (sp-kind sp)) kinds))
                      (sp-name sp))])
      (and (or named (pair? kinds))
           (remove-duplicates (append (or named '()) of-kinds)))))
  (define catalog
    (if params
        (for/hash ([(t sps) (in-hash whole)])
          (values t (filter (lambda (sp) (member (sp-name sp) params)) sps)))
        whole))
  (define store ((dynamic-require 'fhir/store/fhir-sqlite 'open-fhir-store) db-path))
  (define loader ((dynamic-require 'fhir/store/bulk 'make-bulk-loader) catalog tower))
  (define n (dynamic-wind void
                          (lambda () ((dynamic-require 'fhir/store/bulk 'reindex!) loader store #:params params))
                          (lambda () ((dynamic-require 'fhir/store/bulk 'close-bulk-loader) loader))))
  (printf "indexed ~a of ~a again (for FHIR ~a search)\n" (counted n "resource") db-path version)
  ((dynamic-require 'fhir/store/fhir-sqlite 'close-fhir-store) store))

;; option-values : arguments flag -> (listof string)   the value after each occurrence of a flag
(define (option-values as flag)
  (cond [(member flag as) => (lambda (m) (if (pair? (cdr m)) (cons (cadr m) (option-values (cddr m) flag)) '()))]
        [else '()]))

;; version-catalog : version command -> (values tower core-package-name catalog)   the type tower of
;; a FHIR version (loaded), its core package and its search catalogue: the core package's over the
;; engine's own (as a declared server searches); the engine's alone when the package is not installed
(define (version-catalog version command)
  (define r (or (release-of version)
                (begin (eprintf "fhir-server ~a: --fhir-version takes ~a (got ~a)\n" command fhir-version-list version) (exit 2))))
  (define-values (tower core) (values (release-types r) (release-core r)))
  (load-release-types! r)
  (define default-params (dynamic-require 'fhir/store/fhir-engine 'default-search-params))
  (define core-tgz ((dynamic-require 'fhir/spec-package 'spec-package-path) core #:optional? #t))
  (values tower core
          (if core-tgz
              ((dynamic-require 'fhir/store/ig-params 'merge-search-params)
               default-params ((dynamic-require 'fhir/store/ig-params 'search-params-from-package) core-tgz))
              default-params)))

;; validate-before-load! : path version core-file (listof package) -> void   exit 1 when a resource
;; the load would write has an error; warnings are printed and do not refuse
(define (validate-before-load! src version core packages)
  (define context (validation-context version core packages))
  (define resources ((dynamic-require 'fhir/store/load 'file-resources) src))
  (define findings                                   ; one Finding per resource that has any issue
    (parameterize ([(dynamic-require 'fhir/sd/sd-index 'current-sd-packages) context])
      (filter-map resource-finding resources)))
  (for* ([f (in-list findings)] [line (in-list (finding-lines f))]) (eprintf "~a\n" line))
  (define errors (apply + (map finding-errors findings)))
  (define warnings (apply + (map finding-warnings findings)))
  (cond [(> errors 0)
         (eprintf "fhir-server load: ~a of ~a not valid FHIR ~a (~a): nothing was loaded\n"
                  (count (lambda (f) (> (finding-errors f) 0)) findings) (counted (length resources) "resource") version (counted errors "error"))
         (exit 1)]
        [else (printf "validated ~a as FHIR ~a~a\n" (counted (length resources) "resource") version
                      (if (zero? warnings) "" (format " (~a)" (counted warnings "warning"))))]))

;; validation-context : version core-file (listof package) -> (listof path)   the packages a
;; resource is validated in: each named guide with what it depends on, then the core package
(define (validation-context version core packages)
  (define package-set (dynamic-require 'fhir/package-set 'package-set))
  (define package-file (dynamic-require 'fhir/package-set 'package-file))
  (define core-tgz ((dynamic-require 'fhir/spec-package 'spec-package-path) core #:optional? #t))
  (unless core-tgz
    (eprintf "fhir-server load: --validate needs the FHIR ~a core package (~a): raco pkg install fhir-spec\n" version core)
    (exit 1))
  (define (set-of p)
    (define f (package-file p))
    (unless f (eprintf "fhir-server load: no package ~a among the installed packages\n" p) (exit 2))
    (package-set f))
  (remove-duplicates (append (append-map set-of packages) (list core-tgz))))

;; A Finding is (finding lines errors warnings): what validating one resource found — a line per
;; issue (`file: Type/id: error: path: message`, errors first), and how many of each.
(struct finding (lines errors warnings))

;; resource-finding : (cons file-name resource) -> Finding | #f   #f for a resource with no issue
(define (resource-finding file+resource)
  (define severity (dynamic-require 'fhir/conformance/validate 'issue-severity))
  (define path (dynamic-require 'fhir/conformance/validate 'issue-path))
  (define msg (dynamic-require 'fhir/conformance/validate 'issue-msg))
  (define r (cdr file+resource))
  (define issues ((dynamic-require 'fhir/conformance/validate 'validate-issues) r))
  (define-values (errors warnings)
    (values (filter (lambda (i) (member (severity i) '("error" "fatal"))) issues)
            (filter (lambda (i) (equal? (severity i) "warning")) issues)))
  (define who (format "~a: ~a~a" (car file+resource) (hash-ref r 'resourceType)
                      (let ([id (hash-ref r 'id #f)]) (if (string? id) (string-append "/" id) ""))))
  (define (line kind i)
    (format "~a: ~a: ~a~a" who kind
            (let ([p (path i)]) (if (and p (not (equal? p ""))) (string-append p ": ") ""))
            (msg i)))
  (and (pair? (append errors warnings))
       (finding (append (for/list ([i (in-list errors)]) (line "error" i))
                        (for/list ([i (in-list warnings)]) (line "warning" i)))
                (length errors) (length warnings))))
(define (report-loaded results)
  (for/sum ([r (in-list results)])
    (printf "~a: ~a\n" (car r) (if (zero? (cdr r)) "skipped (not FHIR JSON)" (counted (cdr r) "resource")))
    (cdr r)))

;; raco fhir-server evaluate-measure <store.db> <Measure id|url> --period-start D --period-end D [--subject Patient/x]
;;                                   [--tz-offset ±hh:mm]
;; run a Measure's CQL over the store (store/measure.rkt) and print the MeasureReport (individual
;; with --subject, else summary). --tz-offset is the evaluation timezone (default: UTC).
;; --fhir-version is the version the store's resources are read by (4.0.1 unless said); the
;; Measure's library says which FHIR model its CQL is written for.
(define (cmd-evaluate-measure args)
  (define asked (let ([m (member "--fhir-version" args)]) (if (and m (pair? (cdr m))) (cadr m) "4.0.1")))
  (load-release-types!
   (or (release-of asked)
       (begin (eprintf "fhir-server evaluate-measure: --fhir-version takes ~a (got ~a)\n" fhir-version-list asked) (exit 2))))
  (define open-store (dynamic-require 'fhir/store/fhir-sqlite 'open-fhir-store))
  (define fhir-read (dynamic-require 'fhir/store/fhir-engine 'fhir-read))
  (define fhir-search (dynamic-require 'fhir/store/fhir-engine 'fhir-search))
  (define evaluate (dynamic-require 'fhir/store/measure 'evaluate-measure))
  (define (opt name) (let ([m (member name args)]) (and m (pair? (cdr m)) (cadr m))))
  (define store (open-store (car args)))
  (define key (cadr args))
  (define measure (or (fhir-read store "Measure" key)
                      (findf (lambda (m) (equal? (hash-ref m 'url #f) key)) (fhir-search store "Measure" '()))
                      (begin (eprintf "evaluate-measure: no Measure ~a in ~a\n" key (car args)) (exit 1))))
  (define start (or (opt "--period-start") (begin (eprintf "evaluate-measure: --period-start is required\n") (exit 2))))
  (define end (or (opt "--period-end") (begin (eprintf "evaluate-measure: --period-end is required\n") (exit 2))))
  (define offset (let ([o (opt "--tz-offset")])
                   (if o
                       (let ([m (regexp-match #px"^([+-])([0-9]{2}):([0-9]{2})$" o)])
                         (unless m (eprintf "evaluate-measure: --tz-offset is ±hh:mm\n") (exit 2))
                         (* (if (equal? (cadr m) "-") -1 1) (+ (* 60 (string->number (caddr m))) (string->number (cadddr m)))))
                       0)))
  (define report (with-handlers ([exn:fail? (lambda (e) (eprintf "~a\n" (exn-message e)) (exit 1))])
                   (evaluate store measure start end #:subject (opt "--subject") #:offset offset)))
  (write-json report) (newline))


;; cmd-sql : store-path sql -> void   one reading statement over a store, as CSV: each stored type is a
;; view of (id, versionId, lastUpdated, resource), with `resources` (every type) and `history` (every
;; version); `resource` is the JSON text, so `resource ->> '$.gender'` reads a value. Read-only: the
;; store a capability app or `load` wrote, looked at without sqlite3 or a workspace.
(define (cmd-sql db sql)
  (define connect (dynamic-require 'db 'sqlite3-connect))
  (define query (dynamic-require 'db 'query))
  (define query-exec (dynamic-require 'db 'query-exec))
  (define query-list (dynamic-require 'db 'query-list))
  (define rows-result-headers (dynamic-require 'db 'rows-result-headers))
  (define rows-result-rows (dynamic-require 'db 'rows-result-rows))
  (define sql-null? (dynamic-require 'db 'sql-null?))
  (unless (regexp-match? #px"^\\s*(?i:select|with)\\b" sql)
    (eprintf "fhir-server: sql: one SELECT (or WITH … SELECT) statement\n") (exit 2))
  (define c (connect #:database db #:mode 'read-only))
  (define (q n) (string-append "\"" (regexp-replace* #rx"\"" n "\"\"") "\""))
  (for ([t (in-list (query-list c "SELECT DISTINCT resource_type FROM main.fhir_resources ORDER BY 1"))])
    (query-exec c (format "CREATE TEMP VIEW ~a AS SELECT id, version_id AS versionId, last_updated AS lastUpdated, json(resource) AS resource FROM main.fhir_resources WHERE resource_type = '~a'"
                          (q t) (regexp-replace* #rx"'" t "''"))))
  (query-exec c "CREATE TEMP VIEW resources AS SELECT resource_type AS type, id, version_id AS versionId, last_updated AS lastUpdated, json(resource) AS resource FROM main.fhir_resources")
  ;; every version written (a delete is a version too, with no resource: left out here)
  (query-exec c (string-append "CREATE TEMP VIEW history AS SELECT resource_type AS type, id, version_id AS versionId, last_updated AS lastUpdated, json(resource) AS resource FROM main.fhir_history"
                               (if (member "deleted" (query-list c "SELECT name FROM pragma_table_info('fhir_history')")) " WHERE deleted = 0" "")))
  (define r (with-handlers ([exn:fail? (lambda (e) (eprintf "fhir-server: sql: ~a\n" (exn-message e)) (exit 1))]) (query c sql)))
  (define (cell v)
    (define t (cond [(sql-null? v) ""] [(bytes? v) (bytes->string/utf-8 v #\?)] [else (format "~a" v)]))
    (if (regexp-match? #rx"[\",\n]" t) (string-append "\"" (regexp-replace* #rx"\"" t "\"\"") "\"") t))
  (displayln (string-join (for/list ([h (in-list (rows-result-headers r))]) (cell (cdr (assq 'name h)))) ","))
  (for ([row (in-list (rows-result-rows r))])
    (displayln (string-join (for/list ([v (in-vector row)]) (cell v)) ","))))

;; raco fhir-server build <ig|guide dir> -o <dir> [--capability id] [--agent '<command>'] [--rounds n]
;; [--timeout s] [--json] | build <ig|guide dir> --list [--json]
;; a server compiled from the whole guide (store/build.rkt): its formal parts by the generated
;; server, its English by a coding agent (the command given: it is run in <dir> with a prompt on
;; standard input, one resource type or operation at a time), the code checked against the guide's
;; examples and its tests. Without --agent nothing is written but what was built before is checked.
;; Exit 1 when the check fails. --list prints the statements the agent would be given.
(define (cmd-build args)
  (define (opt name default) (let ([m (member name args)]) (if (and m (pair? (cdr m))) (cadr m) default)))
  (define (number-opt name default)
    (define v (opt name #f))
    (cond [(not v) default]
          [(let ([n (string->number v)]) (and (exact-positive-integer? n) n))]
          [else (usage-error "fhir-server" usages "build" (format "~a takes a whole number: ~a" name v))]))
  (define b (lambda (name) (dynamic-require 'fhir/store/build name)))
  (define ig (car args))
  (define out (or (opt "-o" #f) (opt "--out" #f)))
  (define json? (and (member "--json" args) #t))
  (unless (or out (member "--list" args))
    (usage-error "fhir-server" usages "build" "say where the build goes: -o <dir>"))
  (define package (guide-package ig))
  (define tgz ((dynamic-require 'fhir/store/ig-server 'ig-package-path) package))
  (let ([note ((dynamic-require 'fhir/package-set 'missing-dependencies-note) tgz)])
    (when note (eprintf "note: ~a\n" note)))
  (define capability (opt "--capability" #f))
  (define g (with-handlers ([exn:fail:user? (lambda (e) (eprintf "build: ~a\n" (exn-message e)) (exit 2))])
              ((b 'read-guide) tgz #:capability capability
                               #:ref (if (or (directory-exists? ig) (file-exists? ig)) (path->string (path->complete-path ig)) ig))))
  (cond
    [(member "--list" args)
     (define ss ((b 'guide-statements) g))
     (if json?
         (begin (write-json (map (b 'statement->jsexpr) ss)) (newline))
         (for ([s (in-list ss)])
           (printf "~a ~a ~a ~a: ~a\n" ((b 'statement-id) s) ((b 'statement-unit) s) (or ((b 'statement-conformance) s) "-")
                   ((b 'statement-where) s) (regexp-replace* #px"\\s+" ((b 'statement-text) s) " "))))
     (eprintf "~a" ((b 'elsewhere-note) g))]
    [else
     (define-values (states loose)
       ((b 'build-guide!) g out #:capability capability #:agent (opt "--agent" #f)
                          #:rounds (number-opt "--rounds" 3) #:timeout (number-opt "--timeout" 1800)
                          #:say (lambda (line) (unless json? (displayln line)))))
     (if json?
         (begin (write-json (map (b 'state->jsexpr) states)) (newline))
         (display ((b 'build-summary) g states loose)))
     (when (or (pair? loose) (ormap (lambda (st) (eq? ((b 'state-status) st) 'failing)) states)) (exit 1))]))

;; cmd-serve-build : dir rest-args -> void   a build served: its guide, as the lock names it
(define (cmd-serve-build dir rest)
  (define lock ((dynamic-require 'fhir/store/build 'build-lock) dir))
  (define cap (hash-ref lock 'capability #f))
  (cmd-serve-ig (append (list (hash-ref lock 'guide) "--built" dir)
                        (if (string? cap) (list "--capability" cap) '())
                        rest)))

(define usages
  '(("serve-ig"         "raco fhir-server serve-ig <ig|guide dir> [--db store.db] [--port 8080] [--bearer token] [--auth clients.json] [--base-url url] [--capability id] [--topic SubscriptionTopic.json]… [--operation $code|url]… [--bulk-export] [--load file|dir]… [--tz-offset ±hh:mm] [--built dir] [--no-examples] [--no-validate] [--gaps]")
    ("build"            "raco fhir-server build <ig|guide dir> -o <dir> [--capability id] [--agent '<command>'] [--rounds 3] [--timeout 1800] [--json] | build <ig|guide dir> --list [--json]   (a server compiled from the whole guide: its profiles, operations and statement by the generated server, the statements it makes in English by code a coding agent writes and the compiler checks against the guide's examples and tests; kept in <dir> with build.lock, so an unchanged guide builds again without the agent; exit 1 when the check fails)")
    ("check"            "raco fhir-server check <app.rkt>   the app's declarations compiled: one line per resource and operation, or its mistakes (exit 1)")
    ("serve"            "raco fhir-server serve <app.rkt | build dir> [port | --port n] [--store fhir.db] [--log]   (port 0: a free one, printed; --store: resources declared without a repository kept in that SQLite store, over the module's own #:store; --log: one line per request on stderr)")
    ("load"             "raco fhir-server load <store.db> <file|dir> [--fhir-version 4.0.1|5.0.0|6.0.0-ballot4] [--validate [--package <name|file.tgz>]…]   (Bundles, resources, .cql libraries; indexed for search in that FHIR version, 4.0.1 unless said; --validate: every resource held to its type and the profiles it claims first, and nothing loaded when one has an error)")
    ("reindex"          "raco fhir-server reindex <store.db> [--fhir-version 4.0.1|5.0.0|6.0.0-ballot4] [--param <name>]… [--kind <kind>]…   (every stored resource indexed for search again, in one transaction: after an upgrade that changed how values are indexed, or for a store loaded as another FHIR version; --param: those parameters only; --kind date|token|…: the parameters of that kind only)")
    ("sql"              "raco fhir-server sql <store.db> \"SELECT …\"   (read-only; a view per type: id, versionId, lastUpdated, resource; resources, history; CSV out)")
    ("evaluate-measure" "raco fhir-server evaluate-measure <store.db> <Measure id|url> --period-start D --period-end D [--subject Patient/x] [--tz-offset ±hh:mm] [--fhir-version 4.0.1|5.0.0|6.0.0-ballot4]")))

(module+ main
  (define (arg as n) (and (> (length as) n) (list-ref as n)))
  (define (need as n cmd) (unless (arg as n) (usage-error "fhir-server" usages cmd)))
  (run-subcommands
   "fhir-server" usages
   (hash "serve-ig" (lambda (as) (need as 0 "serve-ig") (cmd-serve-ig as))
         "build" (lambda (as) (need as 0 "build") (cmd-build as))
         "check" (lambda (as) (need as 0 "check") (require-files! "fhir-server" usages "check" (list (arg as 0))) (cmd-check (arg as 0)))
         "serve" (lambda (as) (need as 0 "serve")
                   (when (file-exists? (build-path (arg as 0) "build.lock"))
                     (cmd-serve-build (arg as 0) (cdr as))
                     (exit 0))
                   (when (directory-exists? (arg as 0))
                     (usage-error "fhir-server" usages "serve"
                                  (format "~a is a directory with no build.lock: `raco fhir-server build <guide> -o ~a` makes one" (arg as 0) (arg as 0))))
                   (require-files! "fhir-server" usages "serve" (list (arg as 0)))
                   (define store (let ([m (member "--store" as)]) (and m (pair? (cdr m)) (cadr m))))
                   (define log? (and (member "--log" as) #t))
                   (define port-flag (let ([m (member "--port" as)]) (and m (pair? (cdr m)) (cadr m))))
                   (define plain (let loop ([xs as]) (cond [(null? xs) '()] [(member (car xs) '("--store" "--port")) (if (pair? (cdr xs)) (loop (cddr xs)) '())]
                                                           [(equal? (car xs) "--log") (loop (cdr xs))] [else (cons (car xs) (loop (cdr xs)))])))
                   (define port-str (or port-flag (and (pair? (cdr plain)) (cadr plain))))
                   (unless (or (not port-str) (let ([n (string->number port-str)]) (and (exact-nonnegative-integer? n) (<= n 65535))))
                     (usage-error "fhir-server" usages "serve" (format "not a port: ~a" port-str)))
                   (cmd-serve (car plain) port-str store #:log? log?))
         "load" (lambda (as) (need as 1 "load")
                  (unless (or (file-exists? (arg as 1)) (directory-exists? (arg as 1)))
                    (usage-error "fhir-server" usages "load" (format "no such file or directory: ~a" (arg as 1))))
                  (cmd-load (arg as 0) (arg as 1)
                            (let ([m (member "--fhir-version" as)]) (if (and m (pair? (cdr m))) (cadr m) "4.0.1"))
                            #:validate? (and (member "--validate" as) #t)
                            #:packages (let loop ([as as])
                                         (cond [(or (null? as) (null? (cdr as))) '()]
                                               [(equal? (car as) "--package") (cons (cadr as) (loop (cddr as)))]
                                               [else (loop (cdr as))]))))
         "reindex" (lambda (as) (need as 0 "reindex")
                     (unless (file-exists? (arg as 0)) (usage-error "fhir-server" usages "reindex" (format "no such store: ~a" (arg as 0))))
                     (cmd-reindex (arg as 0) (let ([m (member "--fhir-version" as)]) (if (and m (pair? (cdr m))) (cadr m) "4.0.1"))
                                  #:params (let ([ps (option-values as "--param")]) (and (pair? ps) ps))
                                  #:kinds (let ([ks (option-values as "--kind")])
                                            (for ([k (in-list ks)])
                                              (unless (member k '("token" "reference" "string" "date" "number" "quantity" "uri"))
                                                (usage-error "fhir-server" usages "reindex" (format "--kind ~a: a kind is token, reference, string, date, number, quantity or uri" k))))
                                            ks)))
         "sql" (lambda (as) (need as 1 "sql")
                 (unless (file-exists? (arg as 0)) (usage-error "fhir-server" usages "sql" (format "no such store: ~a" (arg as 0))))
                 (cmd-sql (arg as 0) (arg as 1)))
         "evaluate-measure" (lambda (as) (need as 1 "evaluate-measure") (cmd-evaluate-measure as)))
   (vector->list (current-command-line-arguments))))
