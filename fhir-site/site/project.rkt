#lang racket/base
;;; project.rkt — an implementation guide's project directory read as what a site is built from.
;;;
;;; A project is the directory the IG Publisher works in, after it (or SUSHI and the template's
;;; scripts) has resolved the guide's inputs:
;;;   fsh-generated/resources/*.json            the guide's resources, compiled from FSH
;;;   template/                                 the template as fetched, with config.json and
;;;   template/onGenerate-ig-working.json       the ImplementationGuide as the template is handed it
;;;   input-cache/txcache/                      a terminology server's answers the guide keeps
;;;   input/pagecontent/                        the author's pages
;;; and, when the official tool has run there, output/ (the definitions as it published them) and
;;; temp/pages (its site source). The dependency packages are read from the IG Publisher's package
;;; cache (~/.fhir/packages/<name>#<version>) when it holds them, else from this toolkit's packages.
;;;
;;; What this toolkit does not make yet is taken from the official run where there is one, and
;;; said: a resource's narrative (all but a value set's), and with `#:snapshots 'published` the
;;; snapshots. Everything else is computed here.
;;;
;;; Data:
;;;   A Project is (project dir template ig config resources guide example? languages core site):
;;;   the directory, its template folder, the working ImplementationGuide, the template's
;;;   config.json, the guide's resources in file order, its own ImplementationGuide resource,
;;;   whether a resource is an example, the languages, and two things made when first asked for:
;;;   the core specification's package as a Core — (core manifest internals definitions), the
;;;   definitions by canonical — and the Site the fragments are drawn from (fragments.rkt).
;;;   A Dependency is (cons name version): a package the guide is built on.

(require (only-in racket/fasl s-exp->fasl fasl->s-exp)
         (only-in fhir/site/cross-version publisher-types extension-root)
         racket/contract racket/file racket/path racket/list racket/string racket/promise json file/tar
         (only-in fhir/serialize/fast-json fast-read-json fast-bytes->jsexpr)
         (only-in fhir/serialize/read-json read-fhir-json)
         (only-in fhir/package-store package-entries package-entry-kind package-entry-url entry-bytes)
         (only-in fhir/package read-package)
         (only-in file/gunzip gunzip-through-ports) (only-in file/untar untar)
         (only-in fhir/package-set find-package package-manifest [package-file named-package])
         (only-in fhir/sd/sd-index current-sd-packages)
         fhir/spec-package (only-in fhir/core/r4/codes code:type-derivation-rule code:structure-definition-kind
                                             )
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/core/r4/extensions ext:structuredefinition-wg)
         (only-in fhir/site/lists resource-lists list-constants)
         (only-in fhir/site/toc toc-includes)
         (only-in fhir/site/guide-includes cross-version-includes globals-includes global)
         (only-in fhir/site/dependency-table dependency-includes read-manifest)
         (only-in fhir/site/usage-stats usage-stats)
         (only-in racket/port port->string)
         (only-in fhir/igtools/codes code:ig-parameters)
         fhir/site/fragments (only-in fhir/site/package write-zip) fhir/site/txcache fhir/site/expansions fhir/site/template fhir/site/pages
         fhir/site/definitions fhir/site/data fhir/site/reads
         (only-in file/sha1 sha1-bytes bytes->hex-string) (only-in fhir/canonical canonical-url core-definition-url)
         (only-in fhir/site/stubs property page-stubs)
         (only-in fhir/site/snapshot published-snapshot snapshot-extensions)
         (only-in fhir/site/kept kept-of package-file kept-package-file)
         (only-in fhir/site/templates guide-template template-config template-file template-stamp)
         (only-in fhir/site/working-ig working-ig template-defaults current-run-time))

(provide project? project-dir project-template project-ig project-config project-resources
         project-guide project-example? project-languages
         (contract-out
          [project-site (-> project? site?)]
          [open-project (->* (path-string?) (#:snapshots (or/c 'own 'published) #:formats (listof string?) #:now (or/c string? #f)
                                             #:kept-snapshots (or/c path-string? #f))
                             project?)]
          [project-kept-snapshots (-> project? (listof string?))]
          [project-data (->* (project?) (#:run-date string? #:generated string? #:run-facts? boolean?) (listof (cons/c string? any/c)))]
          [generation-facts (-> string? (or/c hash? #f))]
          [project-keys (-> project? (listof string?))]
          [project-stamper (-> project? (-> read/c string?))]
          [project-snapshot-stamp (-> project? string? string?)]
          [project-snapshot-needs (-> project? string? (listof read/c))]
          [project-global-stamp (-> project? string?)]
          [project-units (->* (project? hash?) (#:kinds (or/c #f (listof string?)))
                              (listof (list/c string? (listof (cons/c string? (or/c string? bytes?))) (listof read/c))))]
          [project-stubs (-> project? (listof (cons/c string? string?)))]
          [project-lists (-> project? (listof (cons/c string? string?)))]
          [project-guide-includes (-> project? (listof (cons/c string? (or/c string? bytes?))))]
          [project-package (-> project? path-string? path-string? (listof (cons/c string? (or/c string? bytes?))))]
          [write-site-zip! (-> project? path-string? void?)]
          [project-fragments (-> project? hash? (listof (cons/c string? string?)))]
          [dependency-order (-> (listof (cons/c string? string?)) (-> string? string? (listof (cons/c string? string?)))
                                (listof (cons/c string? string?)))]))

(struct project (dir template ig config resources hashes guide example? languages r5-type? core site-promise snapshots formats needs
                 global))
(struct core (file manifest internals definitions))
(define core-manifest* core-manifest)
(define core-internals* core-internals)

;; project-site : Project -> Site   the Site, made at its first use
(define (project-site p) (car (force (project-site-promise p))))

;; project-snapshot-stamp : Project string -> Stamp   of the snapshot this build generates for the
;; guide's StructureDefinition "Type/id" (generated here when it has not been)
(define (project-snapshot-stamp p key) ((cdr (force (project-site-promise p))) key))

;; project-snapshot-needs : Project string -> Reads   what that snapshot can depend on, and more
;; (`structure-needs`): while none of it changed, neither did the snapshot
(define (project-snapshot-needs p key) ((project-needs p) key))

;; ---- packages ---------------------------------------------------------------------------------

;; publisher-cache : string string -> path|#f   a package in the IG Publisher's cache
(define (publisher-cache name version)
  (define d (build-path (find-system-path 'home-dir) ".fhir" "packages" (string-append name "#" version) "package"))
  (and (directory-exists? d) d))

;; package-json : string string string -> jsexpr|#f   a file of a package (relative to package/), from
;; the publisher's cache or this toolkit's archive
(define (package-json name version file)
  (define d (publisher-cache name version))
  (cond
    [d (define f (build-path d file))
       (and (file-exists? f) (call-with-input-file f fast-read-json))]
    [else
     (define text (archive-text name version file))
     (and text (fast-bytes->jsexpr (string->bytes/utf-8 (regexp-replace #rx"^\uFEFF" text ""))))]))

;; package-text : string string string -> string|#f   a file of a package as text (relative to package/)
(define (package-text name version file)
  (define d (publisher-cache name version))
  (cond
    [d (define f (build-path d file))
       (and (file-exists? f) (call-with-input-file f (lambda (in) (port->string in))))]
    [else (archive-text name version file)]))

;; archive-text : string string string -> string|#f   a file of a package's archive (relative to
;; package/): one the site reads of every package (`archive-files`) as kept, any other read from it
(define (archive-text name version file)
  (define tgz (find-package name version))
  (cond
    [(not tgz) #f]
    [(member file kept-names) (let ([f (assoc file (archive-files tgz))]) (and f (cdr f)))]
    [else (package-file tgz (list (string-append "package/" file) file))]))

;; archive-files : path -> (listof (cons string string))   what a site reads of a dependency's
;; archive beyond its definitions (which fhir/package-store indexes): `kept-names` and the resources
;; of `archive-kinds` at the archive's top, by name under package/, in the archive's order. Read in
;; one pass and kept once a machine: a large package (VSAC's, 15,332 resources) takes seconds to
;; inflate, and a build asked it for one file after another, in each of its processes.
(define kept-names '("package.json" "other/spec.internals"))
(define archive-kinds '("OperationDefinition" "ImplementationGuide" "SearchParameter" "NamingSystem"))
(define archive-file-rx
  (pregexp (string-append "^package/(" (string-join archive-kinds "|") ")-[^/]*[.]json$")))
(define (archive-files tgz)
  (kept-of tgz "site-files-2" (lambda () (read-archive-files tgz))))
(define (read-archive-files tgz)
  (define found '())
  (call-with-input-file tgz
    (lambda (in)
      (define-values (pin pout) (make-pipe (* 1024 1024)))
      (define inflate (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout))))
      ;; an archive's end may be malformed: what was read before it stands
      (with-handlers ([exn:fail? void])
        (untar pin #:handle-entry
               (lambda (kind path content size attribs)
                 (when (eq? kind 'file)
                   ;; every entry is read through: untar misreads the next header after an entry
                   ;; left unread whose size is a whole number of blocks (VSAC's other/.index.db,
                   ;; before its package.json)
                   (define bs (if (> size 0) (read-bytes size content) #""))
                   (define n (path->string path))
                   (define rel (and (string-prefix? n "package/") (substring n 8)))
                   (when (and rel (or (member rel kept-names) (regexp-match? archive-file-rx n)))
                     (set! found (cons (cons rel (bytes->string/utf-8 bs #\?)) found))))
                 '())))
      (kill-thread inflate)))
  (reverse found))

;; dependency-manifest : string string -> Manifest|#f   a package's package.json as the dependency
;; tables read it (its dependencies in the order written)
(define (dependency-manifest name version)
  (define t (package-text name version "package.json"))
  (and t (read-manifest t)))

;; package-resources : string string (listof string) -> (listof Resource)   a package's resources of
;; these kinds (by their files' names: `<Kind>-<id>.json`)
(define (package-resources name version kinds)
  (define d (publisher-cache name version))
  (define rx (pregexp (string-append "^(" (string-join kinds "|") ")-.*[.]json$")))
  (define tgz (and (not d) (find-package name version)))
  (cond
    [d (for*/list ([f (in-list (directory-list d))]
                   #:when (regexp-match? rx (path->string f))
                   [j (in-value (call-with-input-file (build-path d f) fast-read-json))]
                   #:when (hash? j))
         j)]
    [(not tgz) '()]
    ;; the kinds a site reads of every package: from what is kept of its archive
    [(andmap (lambda (k) (member k archive-kinds)) kinds)
     (for*/list ([f (in-list (archive-files tgz))]
                 #:when (regexp-match? rx (car f))
                 [j (in-value (with-handlers ([exn:fail? (lambda (_) #f)])
                                (fast-bytes->jsexpr (string->bytes/utf-8 (regexp-replace #rx"^\uFEFF" (cdr f) "")))))]
                 #:when (hash? j))
       j)]
    [else (let-values ([(m rs ex) (read-package tgz #:select (lambda (f) (regexp-match? rx f)))]) (map cdr rs))]))

;; package-definitions : string string -> (hash url -> (promise jsexpr))   a package's
;; StructureDefinitions, ValueSets, CodeSystems and OperationDefinitions by canonical, each read when
;; first forced. The publisher's cache says each file's type and url in its .index.json; an archive
;; of this toolkit's is indexed by fhir/package-store (and its OperationDefinitions, which that
;; index leaves out, are read at once: a guide has a few).
(define defining-types '("StructureDefinition" "ValueSet" "CodeSystem" "OperationDefinition"))
(define (package-definitions name version)
  (define d (publisher-cache name version))
  (define index (and d (let ([f (build-path d ".index.json")])
                         (and (file-exists? f) (call-with-input-file f fast-read-json)))))
  (cond
    [(and index (list? (hash-ref index 'files #f)))
     ;; in the order of the files' names, as a listing of the folder reads them: of two files that
     ;; state one url the later is the package's
     (for/hash ([e (in-list (sort (filter (lambda (e) (and (hash? e) (string? (hash-ref e 'filename #f)))) (hash-ref index 'files))
                                  string<? #:key (lambda (e) (hash-ref e 'filename))))]
                #:when (and (member (hash-ref e 'resourceType #f) defining-types)
                            (string? (hash-ref e 'url #f))
                            (regexp-match? #rx"^(StructureDefinition|ValueSet|CodeSystem|OperationDefinition)-.*[.]json$" (hash-ref e 'filename))))
       (define f (build-path d (hash-ref e 'filename)))
       (values (hash-ref e 'url) (delay (call-with-input-file f fast-read-json))))]
    [d
     (for/hash ([j (in-list (package-resources name version defining-types))]
                #:when (string? (hash-ref j 'url #f)))
       (values (hash-ref j 'url) j))]
    [else
     (define tgz (find-package name version))
     (if tgz
         (for/fold ([h (for/hash ([e (in-list (package-entries tgz))]
                                  #:when (and (member (package-entry-kind e) defining-types) (package-entry-url e)))
                         (values (package-entry-url e) (delay (fast-bytes->jsexpr (entry-bytes e)))))])
                   ([j (in-list (package-resources name version '("OperationDefinition")))]
                    #:when (string? (hash-ref j 'url #f)))
           (hash-set h (hash-ref j 'url) j))
         (hash))]))

;; dependencies-of : string string -> (listof Dependency)   what a package's manifest depends on
(define (dependencies-of name version)
  (define m (package-json name version "package.json"))
  (define deps (and (hash? m) (hash-ref m 'dependencies #f)))
  (if (hash? deps)
      (for/list ([(k v) (in-hash deps)] #:when (string? v)) (cons (symbol->string k) v))
      '()))

(define (extensions? name) (regexp-match? #rx"^hl7[.]fhir[.]uv[.]extensions" name))
(define (terminology? name) (regexp-match? #rx"^hl7[.]terminology" name))
(define (core-name? name) (regexp-match? #rx"^hl7[.]fhir[.]r[0-9a-z]+[.]core$" name))

;; dependency-order : (listof Dependency) (name version -> (listof Dependency)) -> (listof Dependency)
;; the packages whose definitions a guide's pages link to, in the order they answer a canonical: the
;; extensions and terminology packages the guide names, then each other package it names after the
;; terminology package that one was built with (its codes link there)
(define (dependency-order direct deps-of)
  (define-values (first-ones others)
    (partition (lambda (d) (or (extensions? (car d)) (terminology? (car d)))) direct))
  (remove-duplicates
   (append (filter (lambda (d) (extensions? (car d))) first-ones)
           (filter (lambda (d) (terminology? (car d))) first-ones)
           (append* (for/list ([d (in-list others)])
                      (append (filter (lambda (x) (terminology? (car x))) (deps-of (car d) (cdr d)))
                              (list d)))))))

;; ---- opening ----------------------------------------------------------------------------------

;; types-in : json -> (listof string)   every resourceType in a resource, its contained and entries
(define (types-in j)
  (cond [(hash? j) (append (let ([t (hash-ref j 'resourceType #f)]) (if (string? t) (list t) '()))
                           (append* (map types-in (hash-values j))))]
        [(list? j) (append* (map types-in j))]
        [else '()]))

;; where a package holds its spec.internals (a published archive; one as the registry serves it)
(define spec-internals-names '("other/spec.internals" "package/other/spec.internals"))

;; read-core : -> Core   the R4 core specification's package: its manifest, its spec.internals and
;; its StructureDefinitions, ValueSets and CodeSystems by canonical, each read when first forced;
;; one Core a process (a program that builds a guide again and again reads the package once)
(define cores (make-hash))
(define (read-core)
  (define file (spec-package-path "hl7.fhir.r4.core.tgz"))
  (hash-ref! cores file (lambda () (read-core* file))))
(define (read-core* file)
  (core file
        (package-manifest file)
        ;; the archive holds this file near its end: its text is kept once a machine
        (fast-bytes->jsexpr (string->bytes/utf-8 (kept-package-file file "internals" spec-internals-names)))
        (for/hash ([e (in-list (package-entries file))]
                   #:when (and (member (package-entry-kind e) '("StructureDefinition" "ValueSet" "CodeSystem"))
                               (package-entry-url e)))
          (values (package-entry-url e) (delay (fast-bytes->jsexpr (entry-bytes e)))))))

;; core-search-parameters : path -> (listof Resource)   a core package's SearchParameters, in the
;; archive's order (reading them is the whole archive inflated and 1,400 resources parsed: once a
;; machine)
(define (core-search-parameters file)
  (kept-of file "search-parameters"
           (lambda ()
             (define-values (manifest resources examples)
               (read-package file #:select (lambda (f) (regexp-match? #rx"^SearchParameter-" f))))
             (map cdr resources))))

;; structure-facts : path -> (listof (list url kind derivation type))
;; each StructureDefinition of a package with the three things a site says of every type of a FHIR
;; release (data.rkt's fhir.json; which types R5 has); reading every definition of a core package
;; takes a second, so: once a machine
(define (structure-facts file)
  (kept-of file "facts"
           (lambda ()
             (for*/list ([e (in-list (package-entries file))]
                         #:when (and (equal? (package-entry-kind e) "StructureDefinition") (package-entry-url e))
                         [j (in-value (with-handlers ([exn:fail? (lambda (x) #f)]) (fast-bytes->jsexpr (entry-bytes e))))]
                         #:when (hash? j))
               (list (package-entry-url e) (hash-ref j 'kind #f) (hash-ref j 'derivation #f) (hash-ref j 'type #f))))))

;; predefined-files : dir -> (listof bytes)   the JSON resources of the folders under input/ the IG
;; Publisher reads resources from (as SUSHI lists them), each folder's files in name order; a file
;; that is no FHIR resource (a guide's other JSON) is passed over. Only JSON: XML is not read.
(define predefined-folders '("capabilities" "extensions" "models" "operations" "profiles" "resources" "vocabulary" "examples"))
(define (predefined-files dir)
  (for*/list ([d (in-list predefined-folders)]
              [folder (in-value (build-path dir "input" d))] #:when (directory-exists? folder)
              [f (in-list (sort (directory-list folder #:build? #t) path<?))]
              #:when (and (file-exists? f) (regexp-match? #rx"[.]json$" (path->string f)))
              [b (in-value (file->bytes f))]
              #:when (let ([j (with-handlers ([exn:fail? (lambda (_) #f)]) (fast-bytes->jsexpr b))])
                       (and (hash? j) (string? (hash-ref j 'resourceType #f)) (string? (hash-ref j 'id #f)))))
    b))

;; open-project : path #:snapshots #:formats -> Project
;; `snapshots`: 'own draws each profile from the snapshot generated here; 'published from the one the
;; official run wrote into output/. `formats`: the views a page links ("json"; the official run's
;; pages also name "xml" and "ttl"). Opening reads the guide's own files; the packages it is built
;; on are read when the Site is first asked for.
(define (open-project dir #:snapshots [snapshots 'own] #:formats [formats '("json")] #:now [now #f]
                      #:kept-snapshots [kept-dir #f])
  (define template (guide-template dir))
  (define config (template-config template))
  (define compiled
    (for/list ([f (in-list (sort (directory-list (build-path dir "fsh-generated" "resources") #:build? #t) path<?))]
               #:when (regexp-match? #rx"[.]json$" (path->string f)))
      (file->bytes f)))
  ;; the guide's predefined resources (input/resources and its kin), after what the FSH made; one
  ;; the FSH made too (the same type and id) is the FSH's
  (define made (for/hash ([b (in-list compiled)]) (values (resource-key (fast-bytes->jsexpr b)) #t)))
  (define files (append compiled (for/list ([b (in-list (predefined-files dir))]
                                            #:unless (hash-ref made (resource-key (fast-bytes->jsexpr b)) #f))
                                   b)))
  (define resources (map fast-bytes->jsexpr files))
  (define hashes (map sha1-hex files))
  (define guide (for/first ([r (in-list resources)] #:when (equal? (hash-ref r 'resourceType) "ImplementationGuide")) r))
  ;; the ImplementationGuide as the template is handed it: the one an official run left, else made
  ;; here from the guide's own (working-ig.rkt), dated `now` (else the time of the run)
  (define working (build-path dir "template" "onGenerate-ig-working.json"))
  (define ig
    (cond
      [(file-exists? working) (call-with-input-file working fast-read-json)]
      [guide (working-ig guide resources
                         (template-defaults (or (template-file template "scripts/onLoad.xslt") #"<x/>"))
                         config
                         #:now (or now (current-run-time)))]
      [else (raise-user-error 'fhir-site "~a: the guide has no ImplementationGuide among its resources" dir)]))
  (define examples
    (for/hash ([e (in-list (hash-ref (hash-ref guide 'definition) 'resource '()))]
               #:when (or (eq? (hash-ref e 'exampleBoolean #f) #t) (hash-ref e 'exampleCanonical #f)))
      (values (hash-ref (hash-ref e 'reference) 'reference) #t)))
  (define (example? r) (hash-ref examples (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id)) #f))
  ;; R5's resource types (a resource of a type R5 lacks has no page of its own in an R5 reading)
  (define r5-types
    (delay
      (for/hash ([f (in-list (structure-facts (spec-package-path "hl7.fhir.r5.core.tgz")))]
                 #:when (equal? (second f) (code:structure-definition-kind "resource")))
        (values (last (string-split (first f) "/")) #t))))
  (define (r5-type? t) (hash-ref (force r5-types) t #f))
  (define the-core (delay (read-core)))
  (define needed (structure-needs resources))
  (define by-key (for/hash ([r (in-list resources)]) (values (resource-key r) r)))
  (define (needs key) (let ([r (hash-ref by-key key #f)]) (if r (needed r) (list (cons 'ref key)))))
  ;; the file a generated snapshot is kept in between builds: named by everything it is made
  ;; of (snapshot-name), so a file found is the snapshot this build would generate
  (define self (box #f))
  (define (kept-file r)
    (and kept-dir (build-path kept-dir (string-append (snapshot-name (unbox self) r) ".fasl"))))
  (define the-site
    (delay (make-site dir ig config resources example? r5-type? (force the-core) snapshots formats kept-file)))
  (define p (project dir template ig config resources hashes guide example? (ig-languages ig) r5-type? the-core the-site
                     snapshots formats needs (delay (global-stamp (unbox self)))))
  (set-box! self p)
  p)

;; snapshot-name : Project Resource -> string   the name of the snapshot generated for a
;; StructureDefinition of the guide: the SHA-1 of what generating it reads — the global stamp (the
;; guide as the template is handed it, its packages, the toolkit's own code) and the stamp of
;; every Read `structure-needs` names (the definitions it names, and those they name)
(define stampers (make-weak-hasheq))
(define (snapshot-name p r)
  (define stamp (hash-ref! stampers p (lambda () (project-stamper p))))
  (sha1-hex
   (string->bytes/utf-8
    (string-append (force (project-global p)) "\n" (resource-key r) "\n"
                   (apply string-append
                          (for/list ([read (in-list (sort (map (lambda (x) (format "~s" x)) ((project-needs p) (resource-key r))) string<?))])
                            (string-append read " " (stamp (read-from-string* read)) "\n")))))))

;; read-from-string* : string -> Read   a Read written with `~s`
(define (read-from-string* s) (read (open-input-string s)))

;; project-kept-snapshots : Project -> (listof string)   the names of the snapshots of the guide's
;; StructureDefinitions as it stands (what a build keeps; any other file of the folder is stale)
(define (project-kept-snapshots p)
  (for/list ([r (in-list (project-resources p))] #:when (equal? (hash-ref r 'resourceType #f) "StructureDefinition"))
    (string-append (snapshot-name p r) ".fasl")))

;; make-site : path IG Config (listof Resource) (Resource -> boolean) (string -> boolean) Core symbol
;;             (listof string) -> (cons Site (string -> Stamp))
;; the Site, and the stamp of the snapshot generated for the guide's StructureDefinition "Type/id"
(define (make-site dir ig config resources example? r5-type? the-core snapshots formats kept-file)
  (define core-manifest (core-manifest* the-core))
  (define core-internals (core-internals* the-core))
  ;; the dependencies, direct and theirs
  (define direct
    (for/list ([d (in-list (hash-ref ig 'dependsOn '()))]
               #:when (and (string? (hash-ref d 'packageId #f)) (string? (hash-ref d 'version #f))
                           (not (core-name? (hash-ref d 'packageId)))))
      (cons (hash-ref d 'packageId) (hash-ref d 'version))))
  (define linked (dependency-order direct dependencies-of))
  (define (content d)
    (define m (package-json (car d) (cdr d) "package.json"))
    (and m
         (list m (or (package-json (car d) (cdr d) "other/spec.internals") (hasheq))
               (package-definitions (car d) (cdr d)))))
  (define index
    (definition-index resources ig
      #:packages (cons (list core-manifest core-internals (core-definitions the-core)) (filter values (map content linked)))))
  ;; a definition asked for by its canonical is a read of the guide's resource of that canonical,
  ;; held or not (reads.rkt): the guide's own answer first
  ;; … and what it answers of the guide's own tells which of its elements are read
  (define own-id (hash-ref ig 'packageId #f))
  (define observed-defs (make-weak-hasheq))
  (define (definitions u)
    (define d (index u))
    (cond
      [(not (recording?)) d]
      [else
       (read! (cons 'held (canonical-url u)))
       (if (and d own-id (equal? (def-package-id d) own-id) (not (def-package d)))
           (hash-ref! observed-defs d
                      (lambda ()
                        (define r (def-resource d))
                        (def (observed (drawn-definition r) (resource-key r)) (def-path d) (def-package-id d) (def-package-web d) (def-package d))))
           d)]))
  ;; drawn-definition : Resource -> Resource   a StructureDefinition of the guide as its tables are
  ;; drawn from (with its snapshot: another profile's table reads an extension's root and value
  ;; from it), any other resource as it is
  (define (drawn-definition r)
    (if (equal? (hash-ref r 'resourceType #f) "StructureDefinition") (or (drawn r) r) r))
  ;; every search parameter in context: the guide's own, the core's (no page), and those of every
  ;; extensions package the guide or a dependency was built with
  (define extension-packages
    (remove-duplicates
     (append (filter (lambda (d) (extensions? (car d))) direct)
             (append* (for/list ([d (in-list direct)])
                        (filter (lambda (x) (extensions? (car x))) (dependencies-of (car d) (cdr d))))))))
  (define search-parameters
    (delay
      (append
       (for/list ([j (in-list resources)] #:when (equal? (hash-ref j 'resourceType) "SearchParameter"))
         (list j (format "SearchParameter-~a.html" (hash-ref j 'id)) (hash-ref ig 'packageId)))
       (for/list ([j (in-list (core-search-parameters (core-file the-core)))])
         (list j #f (hash-ref core-manifest 'name)))
       (append*
        (for/list ([d (in-list extension-packages)])
          (define manifest (package-json (car d) (cdr d) "package.json"))
          (define paths (package-paths manifest (or (package-json (car d) (cdr d) "other/spec.internals") (hasheq))))
          (for/list ([j (in-list (package-resources (car d) (cdr d) '("SearchParameter")))])
            (list j (hash-ref paths (hash-ref j 'url) #f) (hash-ref manifest 'name))))))))
  (define txcache (build-path dir "input-cache" "txcache"))
  (define own (and (eq? snapshots 'own)
                   (own-snapshots resources (hash-ref ig 'version) (core-file the-core) core-manifest core-internals
                                  (for/first ([d (in-list direct)] #:when (extensions? (car d))) d)
                                  #:kept kept-file)))
  (define (published r)
    (define rel (format "output/StructureDefinition-~a.json" (hash-ref r 'id)))
    (define f (build-path dir rel))
    (read! (cons 'file rel))
    (and (file-exists? f) (call-with-input-file f fast-read-json)))
  ;; drawn : Resource -> Resource|#f   the definition a profile's tables are drawn from: this
  ;; build's own snapshot on the definition as published (the official run's, where there is one),
  ;; or that one whole
  (define (drawn r)
    (define p (or (published r) (and own r)))
    ;; a snapshot generated here is a read of its own (whatever generating it opened)
    (cond [(and p own)
           (read! (cons 'snapshot (without-reads (lambda () (resource-key r)))))
           (without-reads (lambda () (own p r)))]
          [else p]))
  (define by-key (for/hash ([r (in-list resources)]) (values (resource-key r) r)))
  (define (snapshot-stamp key)
    (define r (hash-ref by-key key #f))
    (define sd (and own r (own r r)))
    (if (and sd (not (eq? sd r))) (sha1-hex (stable-bytes (hash-ref sd 'snapshot))) absent))
  (cons
  (site ig (hash-ref ig 'packageId) (hash-ref core-manifest 'url) "dev"
        example?
        (lambda (r) (for/and ([t (in-list (types-in r))]) (r5-type? t)))
        (ig-languages ig) definitions (hash-ref ig 'date "") resources formats
        (lambda (r name) (property (hash-ref config 'defaults) r (example? r) name))
        ;; the definition a profile's tables are drawn from
        drawn
        (txcache-displays txcache) (txcache-value-sets txcache)
        (lambda () (read! (cons 'type "SearchParameter")) (force search-parameters))
        ;; the expanders keep their answers: each is kept here with what making it read
        (tracked (make-expander (txcache-expansions txcache) definitions))
        (tracked (make-page-expander (txcache-expanded-value-sets txcache) definitions
                                     #:parts (txcache-include-expansions txcache)))
        ;; a narrative this toolkit does not generate: the one the official run published. The
        ;; file is the whole resource (megabytes, for a large profile) and is asked once a view,
        ;; so its narrative is kept; asking is a read of the file each time.
        (let ([published (make-hash)])                  ; file -> narrative|#f
          (lambda (r)
            (define rel (format "output/~a-~a.json" (hash-ref r 'resourceType) (hash-ref r 'id)))
            (read! (cons 'file rel))
            (hash-ref! published rel
                       (lambda ()
                         (define f (build-path dir rel))
                         (and (file-exists? f)
                              (hash-ref (read-fhir-json (open-input-string (regexp-replace #rx"^\uFEFF" (file->string f) "")))
                                        'text #f))))))
        ;; the naming system an identifier's system is the unique id of (NamingSystemUtilities):
        ;; the guide's own, then its dependencies'
        (let ([index (delay (naming-system-index resources linked))])
          (lambda (system)
            (read! (cons 'type "NamingSystem"))
            (hash-ref (force index) system #f))))
  snapshot-stamp))

;; naming-system-index : (listof Resource) (listof (cons name version)) -> (hash string -> (list title description path|#f))
;; each naming system by each of its unique ids: the guide's own, else the one the package loaded
;; last holds (a later package's replaces an earlier's, as the publisher's context keeps them); its title (an R4
;; one's from R5's title in a cross-version extension), else its name; its description; its page
(define (naming-system-index resources packages)
  (define title-ext (string-append (extension-root) "NamingSystem.title"))
  (define url-ext (string-append (extension-root) "NamingSystem.url"))
  (define (ext-value ns url)
    (for/or ([e (in-list (hash-ref ns 'extension '()))])
      (and (hash? e) (equal? (hash-ref e 'url #f) url)
           (for/or ([(k v) (in-hash e)]) (and (not (eq? k 'url)) (string? v) v)))))
  (define (entry ns path)
    (list (or (hash-ref ns 'title #f) (ext-value ns title-ext) (hash-ref ns 'name #f) (hash-ref ns 'id ""))
          (hash-ref ns 'description #f) path))
  (define found
    (append
     (append*
      (for/list ([d (in-list packages)])
        (define manifest (package-json (car d) (cdr d) "package.json"))
        (define paths (package-paths (or manifest (hasheq)) (or (package-json (car d) (cdr d) "other/spec.internals") (hasheq))))
        (for/list ([ns (in-list (package-resources (car d) (cdr d) '("NamingSystem")))])
          (define url (or (hash-ref ns 'url #f) (ext-value ns url-ext)))
          (cons ns (entry ns (and url (hash-ref paths url #f)))))))
     (for/list ([r (in-list resources)] #:when (equal? (hash-ref r 'resourceType #f) "NamingSystem"))
       (cons r (entry r (format "NamingSystem-~a.html" (hash-ref r 'id)))))))
  (for*/fold ([h (hash)]) ([f (in-list found)] [u (in-list (hash-ref (car f) 'uniqueId '()))]
                          #:when (and (hash? u) (string? (hash-ref u 'value #f))))
    (hash-set h (hash-ref u 'value) (cdr f))))

;; stable-bytes : json -> bytes   a value written one way whatever order its objects are held in
(define (stable-bytes j)
  (define o (open-output-bytes))
  (let out ([j j])
    (cond [(hash? j)
           (write-string "{" o)
           (for ([k (in-list (sort (hash-keys j) symbol<?))]) (write k o) (write-string ":" o) (out (hash-ref j k)))
           (write-string "}" o)]
          [(list? j) (write-string "[" o) (for ([x (in-list j)]) (out x) (write-string "," o)) (write-string "]" o)]
          [else (write j o)]))
  (get-output-bytes o))

;; sha1-hex : bytes -> string
(define (sha1-hex bs) (bytes->hex-string (sha1-bytes bs)))

;; resource-key : Resource -> string   "Type/id"
(define (resource-key r) (format "~a/~a" (hash-ref r 'resourceType #f) (hash-ref r 'id #f)))

;; strings-in : json -> (listof string)   every string a resource holds
(define (strings-in j)
  (cond [(string? j) (list j)]
        [(hash? j) (append* (map strings-in (hash-values j)))]
        [(list? j) (append* (map strings-in j))]
        [else '()]))

;; structure-needs : (listof Resource) -> (Resource -> Reads)   what generating a structure's snapshot
;; reads of the guide: every StructureDefinition of the guide that the structure names — by its
;; canonical, its name or its id, as a definition is resolved — and those they name in turn; and
;; which structures the guide holds at all (one added under a name already asked for is seen).
;; More than the generator opens, never less: it resolves only what a definition it has opened names.
(define (structure-needs resources)
  (define sds (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "StructureDefinition")) resources))
  (define named
    (for*/fold ([h (hash)]) ([r (in-list sds)] [k (in-list '(url name id))]
                             #:when (string? (hash-ref r k #f)))
      (hash-update h (hash-ref r k) (lambda (l) (cons r l)) '())))
  (define direct (make-hasheq))
  (define (names r)
    (hash-ref! direct r
               (lambda ()
                 (remove-duplicates
                  (for*/list ([v (in-list (strings-in r))]
                              [x (in-list (append (hash-ref named v '()) (hash-ref named (canonical-url v) '())))]
                              #:unless (eq? x r))
                    x)
                  eq?))))
  (define closures (make-hasheq))
  (lambda (r)
    (hash-ref! closures r
               (lambda ()
                 (define seen (make-hasheq))
                 (let visit ([x r])
                   (unless (hash-ref seen x #f)
                     (hash-set! seen x #t)
                     (for-each visit (names x))))
                 (cons (cons 'names "StructureDefinition")
                       (for/list ([x (in-hash-keys seen)]) (cons 'ref (resource-key x))))))))

;; own-snapshots : (listof Resource) string path Manifest Internals Dependency|#f #:kept (SD -> path|#f)
;;                 -> (SD SD -> SD)
;; the snapshot this toolkit generates for a profile or logical model of the guide, put on the
;; definition as published: from its differential, in the context of the guide's own definitions at
;; the guide's version, the extensions package and the core. `kept` names the file a snapshot is
;; kept in between builds (#f: none): read when it is there, written when one is generated. The
;; context is made only when a snapshot is generated.
(define (own-snapshots resources version core core-manifest core-internals extensions #:kept [kept (lambda (r) #f)])
  (define context
    (delay
      (let ([tmp (make-temporary-file "fhir-site-own~a" 'directory)])
        (make-directory* (build-path tmp "package"))
        (call-with-output-file (build-path tmp "package" "package.json")
          (lambda (o) (write-json (hasheq 'name "guide.own" 'version "0.0.0" 'fhirVersions '("4.0.1")) o)))
        (for ([r (in-list resources)] #:when (equal? (hash-ref r 'resourceType) "StructureDefinition"))
          (call-with-output-file (build-path tmp "package" (format "StructureDefinition-~a.json" (hash-ref r 'id)))
            (lambda (o) (write-json (hash-set r 'version version) o))))
        (define tgz (build-path tmp "own.tgz"))
        (parameterize ([current-directory tmp]) (tar-gzip tgz "package"))
        ;; the archive is read into memory here (the package store keeps nothing of an archive in the
        ;; temporary directory, and answers this path from what it read), so its files can go at once
        (void (package-entries tgz))
        (delete-directory/files tmp #:must-exist? #f)
        (filter values (list tgz (and extensions (find-package (car extensions) (cdr extensions))) core)))))
  ;; the core specification's pages (its spec.internals' targets) and web root (its manifest's url)
  (define root (hash-ref core-manifest 'url))
  (define pages (for/hash ([t (in-list (hash-ref core-internals 'targets '()))])
                  (values (car (string-split t "#" #:trim? #f)) #t)))
  (define (base-link u)
    (and (not (regexp-match? #rx"^[A-Za-z][A-Za-z0-9+.-]*:" u))
         (hash-ref pages (car (string-split u "#" #:trim? #f)) #f)
         (string-append root "/" u)))
  (define (generated r)
    (parameterize ([current-sd-packages (force context)])
      (define sd (hash-set r 'version version))
      (define exts (snapshot-extensions sd))
      (define els (published-snapshot sd #:base-link base-link))
      (if (null? exts) (hasheq 'element els) (hasheq 'extension exts 'element els))))
  (define made (make-hash))
  (lambda (published r)
    (if (member (hash-ref r 'derivation #f)
                (list (code:type-derivation-rule "constraint") (code:type-derivation-rule "specialization")))
        (hash-set published 'snapshot
                  (hash-ref! made (hash-ref r 'id)
                             (lambda ()
                               (define f (kept r))
                               (or (and f (read-kept f))
                                   (let ([snapshot (generated r)])
                                     (when f (write-kept f snapshot))
                                     snapshot)))))
        published)))

;; read-kept : path -> jsexpr|#f   a snapshot kept between builds, if its file is there and reads
(define (read-kept f)
  (and (file-exists? f)
       (with-handlers ([exn:fail? (lambda (e) #f)])
         (call-with-input-file f fasl->s-exp))))

;; write-kept : path jsexpr -> void   a snapshot kept between builds: written under another name and
;; renamed, so a process that reads it (a worker of the same build) sees it whole or not at all
(define (write-kept f snapshot)
  (with-handlers ([exn:fail:filesystem? void])
    (let-values ([(dir name must-be-dir?) (split-path f)]) (make-directory* dir))
    (define tmp (make-temporary-file "~a.part" #f (let-values ([(dir name m) (split-path f)]) dir)))
    (call-with-output-file tmp #:exists 'truncate (lambda (o) (s-exp->fasl snapshot o)))
    (rename-file-or-directory tmp f #t)))

;; generation-facts : string -> (hasheq 'genDate string 'genDay string)|#f   when a site was generated,
;; as the IG Publisher writes it into fhir.json from the time of its run ("Thu, Dec 17, 2026
;; 11:34+0000" and "17/12/2026"), in the zone the time is given in; #f for a time that is no FHIR
;; dateTime with a time
(define (generation-facts when)
  (define m (regexp-match #px"^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2})(?::\\d{2}(?:[.]\\d+)?)?(Z|[+-]\\d{2}:\\d{2})?$" when))
  (and m
       (let* ([n (lambda (i) (string->number (list-ref m i)))]
              [y (n 1)] [mo (n 2)] [d (n 3)]
              ;; Zeller's congruence: 0 is Saturday
              [weekday (let* ([q d] [mm (if (< mo 3) (+ mo 12) mo)] [yy (if (< mo 3) (- y 1) y)]
                              [k (modulo yy 100)] [j (quotient yy 100)])
                         (modulo (+ q (quotient (* 13 (+ mm 1)) 5) k (quotient k 4) (quotient j 4) (* 5 j)) 7))]
              [zone (let ([z (list-ref m 6)]) (if (or (not z) (equal? z "Z")) "+0000" (string-replace z ":" "")))])
         (hasheq 'genDate (format "~a, ~a ~a, ~a ~a:~a~a"
                                  (vector-ref #("Sat" "Sun" "Mon" "Tue" "Wed" "Thu" "Fri") weekday)
                                  (vector-ref #("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec") (- mo 1))
                                  d y (list-ref m 4) (list-ref m 5) zone)
                 'genDay (format "~a/~a/~a" (list-ref m 3) (list-ref m 2) y)))))

;; ---- what a project gives ----------------------------------------------------------------------

;; project-fragments : Project Resource -> (listof (cons name text))   a resource's fragments
(define (project-fragments p r) (resource-fragments r (project-site p)))

;; project-units : Project Resource #:kinds -> (listof Unit)   a resource's fragments kind by kind,
;; each with what making it read (fragments.rkt `resource-units`)
(define (project-units p r #:kinds [kinds #f]) (resource-units r (project-site p) #:kinds kinds))

;; project-keys : Project -> (listof string)   each resource as "Type/id", in the project's order
(define (project-keys p) (map resource-key (project-resources p)))

;; ---- what changed since ------------------------------------------------------------------------
;; A Stamp is a string that is the same exactly while what it is of is the same: a file's or a
;; resource's content by its SHA-1, a group of them by the SHA-1 of theirs.

;; the Stamp of what is not there
(define absent "absent")

;; project-stamper : Project -> (Read -> Stamp)   the state, in the project as opened, of what a
;; Read names (reads.rkt); each worked out once
(define (project-stamper p)
  (define dir (project-dir p))
  (define resources (project-resources p))
  (define hashes (project-hashes p))
  (define by-ref (for/hash ([r (in-list resources)] [h (in-list hashes)]) (values (resource-key r) h)))
  (define by-url (for/hash ([r (in-list resources)] [h (in-list hashes)] #:when (string? (hash-ref r 'url #f)))
                   (values (hash-ref r 'url) h)))
  (define by-key (for/hash ([r (in-list resources)]) (values (resource-key r) r)))
  (define key-by-url (for/hash ([r (in-list resources)] #:when (string? (hash-ref r 'url #f)))
                       (values (hash-ref r 'url) (resource-key r))))
  (define (group keep describe)
    (sha1-hex (string->bytes/utf-8
               (apply string-append
                      (for/list ([r (in-list resources)] [h (in-list hashes)] #:when (keep r))
                        (string-append (describe r h) "\n"))))))
  (define (of-type? t) (lambda (r) (equal? (hash-ref r 'resourceType #f) t)))
  (define kept (make-hash))
  (lambda (key)
    (hash-ref! kept key
               (lambda ()
                 (cond
                   [(eq? key 'all) (group (lambda (r) #t) (lambda (r h) (string-append (resource-key r) " " h)))]
                   [else
                    (define v (cdr key))
                    (case (car key)
                      [(ref) (hash-ref by-ref v absent)]
                      [(url) (hash-ref by-url v absent)]
                      [(held) (or (hash-ref key-by-url v #f) (and (hash-ref by-key v #f) v) absent)]
                      [(field)
                       (define m (regexp-match #rx"^([^ ]*) (.*)$" v))
                       (define r (and m (hash-ref by-key (caddr m) #f)))
                       (define element (and m (string->symbol (cadr m))))
                       (if (and r (hash-has-key? r element)) (sha1-hex (stable-bytes (hash-ref r element))) absent)]
                      [(snapshot) (project-snapshot-stamp p v)]
                      [(type) (group (of-type? v) (lambda (r h) (string-append (resource-key r) " " h)))]
                      [(names) (group (of-type? v)
                                      (lambda (r h) (format "~s" (list (hash-ref r 'id #f) (hash-ref r 'url #f) (hash-ref r 'name #f)))))]
                      [(file) (let ([f (build-path dir v)]) (if (file-exists? f) (sha1-hex (file->bytes f)) absent))]
                      [else absent])])))))

;; listing : path -> string   a folder's files with their sizes and times of writing, to any depth
;; ("" when it is not there): the same while no file of it was added, removed or written
(define (listing dir)
  (if (directory-exists? dir)
      (apply string-append
             (for/list ([f (in-list (sort (for/list ([f (in-directory dir)] #:when (file-exists? f)) f) path<?))])
               (format "~a ~a ~a\n" (path->string f) (file-size f) (file-or-directory-modify-seconds f))))
      ""))

;; engine-stamp : -> string   the toolkit's own code a fragment's bytes come from: the modules of
;; this package, of the snapshot generator and of the terminology service, by their files' sizes
;; and times (an installation without sources: its compiled files')
(define (engine-stamp)
  (define (folder-of file collection)
    (with-handlers ([exn:fail? (lambda (e) #f)])
      (let-values ([(base name must-be-dir?) (split-path (collection-file-path file collection))]) base)))
  (apply string-append
         (version)
         (for/list ([d (in-list (remove-duplicates
                                 (filter values (list (folder-of "site/fragments.rkt" "fhir")
                                                      (folder-of "sd/snapshot.rkt" "fhir")
                                                      (folder-of "serialize/fhir-json.rkt" "fhir")
                                                      (folder-of "terminology/service.rkt" "fhir")))))])
           (listing d))))

;; project-global-stamp : Project -> Stamp   everything a fragment may depend on that is no resource
;; of the guide and no file a Read names: how the project was opened, the ImplementationGuide the
;; template was handed, the template and its configuration, the terminology cache, the packages
;; the guide is built on (by name and version: a package of a version does not change), and the
;; toolkit's own code. While it is the same, a fragment is the same when what it read is.
(define (project-global-stamp p) (force (project-global p)))

;; global-stamp : Project -> Stamp   the same, worked out (once a project: project-global)
(define (global-stamp p)
  (define dir (project-dir p))
  (define ig (project-ig p))
  (sha1-hex
   (string->bytes/utf-8
    (string-append
     (format "~s ~s\n" (project-snapshots p) (project-formats p))
     ;; the guide as handed the template, but for the time of the run
     (sha1-hex (string->bytes/utf-8 (format "~s" (sorted-json (hash-remove ig 'date))))) "\n"
     (template-stamp (project-template p)) "\n"
     (listing (build-path dir "input-cache" "txcache"))
     (format "~s\n" (for/list ([d (in-list (hash-ref ig 'dependsOn '()))])
                      (list (hash-ref d 'packageId #f) (hash-ref d 'version #f))))
     (let ([g (project-guide p)])
       (if g ((project-stamper p) (cons 'ref (resource-key g))) ""))
     (engine-stamp)))))

;; groupings-of : Template -> (listof Grouping)   its scripts/groupings.txt
(define (groupings-of t) (template-groupings (bytes->string/utf-8 (or (template-file t "scripts/groupings.txt") #""))))

;; template-json : Template string -> jsexpr   one of its JSON files
(define (template-json t rel) (fast-bytes->jsexpr (template-file t rel)))

;; guide-file : Project string -> string   a file a template's configuration names, relative to the
;; guide's folder: under template/ the template's own, else the guide's
(define (guide-file p f)
  (if (regexp-match? #rx"^template/" f)
      (bytes->string/utf-8 (or (template-file (project-template p) (substring f 9))
                               (raise-user-error 'fhir-site "the template has no ~a" (substring f 9))))
      (file->string (build-path (project-dir p) f))))

;; sorted-json : jsexpr -> any   the value with each object's keys in order (a stamp that does not
;; depend on a table's order)
(define (sorted-json j)
  (cond [(hash? j) (for/list ([k (in-list (sort (hash-keys j) symbol<?))]) (cons k (sorted-json (hash-ref j k))))]
        [(list? j) (map sorted-json j)]
        [else j]))

;; project-stubs : Project -> (listof Stub)   the page stubs (stubs.rkt)
(define (project-stubs p)
  (define dir (project-dir p))
  (define config (project-config p))
  (define cache (make-hash))
  (page-stubs (finished-ig (grouped-ig (project-ig p) (groupings-of (project-template p)))) (project-resources p)
              (hash-ref config 'defaults)
              (for/list ([t (in-list (hash-ref config 'extraTemplates '()))]) (hash-ref t 'name))
              (lambda (f) (hash-ref! cache f (lambda () (guide-file p f))))
              #:example? (project-example? p)
              #:languages (project-languages p)))

;; project-data : Project #:run-date #:generated -> (listof (cons file-name json))   the site's
;; `_data` files. `run-date`: the time a definition that states no date is given (the build's);
;; `generated`: the same as structuredefinitions.json writes it. With `run-facts?`, fhir.json says
;; when the site was generated (the pages' footer reads it); a comparison with another run's files
;; leaves that out.
(define (project-data p #:run-date [run-date (hash-ref (project-ig p) 'date "")] #:generated [generated run-date]
                      #:run-facts? [run-facts? #f])
  (define dir (project-dir p))
  (define template (project-template p))
  (define ig (project-ig p))
  (define resources (project-resources p))
  (define guide (project-guide p))
  (define languages (project-languages p))
  (define grouped (grouped-ig ig (groupings-of template)))
  (define the-core (force (project-core p)))
  (define core-manifest (core-manifest* the-core))
  (define core-internals (core-internals* the-core))
  (define (by-url u) (let ([d (hash-ref (core-definitions the-core) u #f)]) (and d (force d))))
  ;; of each core definition, what fhir.json says of the release's types
  (define core-sds
    (for/list ([f (in-list (structure-facts (core-file the-core)))])
      (hasheq 'kind (second f) 'derivation (third f) 'type (fourth f))))
  (list
   (cons "info.json" (info-json ig))
   (cons "artifacts.json" (artifacts-json ig))
   (cons "artifactsTable.json" (artifacts-table grouped))
   (cons "stringsArtifacts.json"
         (strings-artifacts ig (groupings-of template) (template-json template "translations/stringsArtifacts.json")))
   (cons "canonicals.json" (canonicals resources guide))
   (cons "structuredefinitions.json"
         (structure-definitions resources guide
                                (known-definitions resources guide
                                                   #:packages (list (cons core-manifest core-internals))
                                                   #:definition by-url)
                                #:languages languages #:generated generated))
   (cons "languages.json"
         (languages-json ig (by-url "http://hl7.org/fhir/ValueSet/languages")))
   (cons "stringsBase.json" (template-json template "translations/stringsBase.json"))
   (cons "resources.json"
         (let ([files (guide-files resources)])
           (for/hasheq ([e (in-list (resources-json files ig
                                                    #:modelled? (project-r5-type? p)
                                                    #:example? (project-example? p)
                                                    #:run-date run-date
                                                    #:languages languages))])
             (values (string->symbol (car e)) (cdr e)))))
   (cons "fhir.json"
         (let ([j (fhir-json ig core-manifest core-internals core-sds #:languages languages)]
               [facts (and run-facts? (generation-facts run-date))])
           (if facts
               (for/fold ([j (hash-set j 'ig (hash-set (hash-ref j 'ig (hasheq)) 'date run-date))]) ([(k v) (in-hash facts)])
                 (hash-set j k v))
               j)))
   (cons "questionnaires.json"
         (questionnaires-json resources ig #:run-date run-date #:languages languages
                              #:start (for/sum ([r (in-list resources)]) (if (equal? (hash-ref r 'resourceType) "StructureDefinition") 1 0))))
   (cons "related.json"
         (related-json ig (lambda (id) (let ([f (named-package id)]) (and f (package-manifest f))))))
   (cons "pages.json"
         (let ([intros (let ([d (build-path dir "input" "pagecontent")])
                         (if (directory-exists? d)
                             (for/list ([f (in-list (directory-list d))] #:when (regexp-match? #rx"-intro[.]" (path->string f)))
                               (path->string f))
                             '()))])
           (for/hasheq ([pg (in-list (pages-json (finished-ig grouped) (hash-ref (project-config p) 'defaults) #:intros intros))])
             (values (string->symbol (car pg)) (cdr pg)))))))

;; guide-files : (listof Resource) -> (listof (cons string Resource))   the guide's resources with
;; the files they were read from, in the order the publisher read them: the ImplementationGuide,
;; then by path
(define (guide-files resources)
  (sort (for/list ([r (in-list resources)])
          (cons (format "fsh-generated/resources/~a-~a.json" (hash-ref r 'resourceType) (hash-ref r 'id)) r))
        (lambda (a b) (or (equal? (hash-ref (cdr a) 'resourceType) "ImplementationGuide")
                          (and (not (equal? (hash-ref (cdr b) 'resourceType) "ImplementationGuide"))
                               (string<? (car a) (car b)))))))

;; project-lists : Project -> (listof (cons name string))   the includes of the guide as a whole:
;; its lists of its resources (lists.rkt), for every resource type of its FHIR release, its table
;; of contents (toc.rkt), and two files of the pages: `../canonicals.json` (data.rkt) and
;; `../url-literals.json`
(define (project-lists p)
  (define the-core (force (project-core p)))
  (define file (core-file the-core))
  (define-values (types canonical-types converted-types) (resource-types file))
  (define work-groups (work-group-pages file))
  (define ig (project-ig p))
  (define files (for/list ([f (in-list (guide-files (project-resources p)))])
                  (cons (car f) (published-resource (cdr f) ig #:example? ((project-example? p) (cdr f))
                                                    #:run-date (hash-ref ig 'date "")))))
  (append (resource-lists files types
                          #:languages (project-languages p)
                          #:canonical-types canonical-types
                          #:work-group-url (lambda (wg) (hash-ref work-groups wg #f))
                          ;; the publisher's own types are Basic resources in a release that lacks them
                          #:converted-types converted-types)
          (list-constants)
          ;; the table of contents (createToc), of the finished page tree
          (toc-includes (hash-ref (hash-ref (finished-ig (grouped-ig ig (groupings-of (project-template p)))) 'definition) 'page)
                        (project-languages p))
          ;; the guide's canonical resources as a page of their own, beside the site's data
          (list (cons "../canonicals.json" (canonicals-text (canonicals (project-resources p) (project-guide p)))))
          ;; the urls the guide's data sets name, where they are: none without a data set (a data
          ;; set is not read here: then the file is not made)
          (if (null? (ig-parameter-values ig (code:ig-parameters "dataset")))
              (list (cons "../url-literals.json" "{}"))
              '())))

;; project-package : Project path path -> (listof (cons name (or string bytes)))   the guide's
;; summary (`usage-stats.json`), its NPM package and manifest (fragments.rkt `guide-package`), and
;; the archives beside it (`guide-zips`), made at the end of a build from what it wrote: the resources' JSON includes and
;; OpenAPI files under `pages`, the files of `site` (its pages for spec.internals, its downloads and
;; CSV files for the archives), and the publication request the project holds
(define (project-package p pages site)
  (define (file-or-false f) (and (file-exists? f) (file->bytes f)))
  (define ig (project-ig p))
  (define resources (map cdr (guide-files (project-resources p))))
  (define names (site-names site))
  (define other
    (let ([f (build-path (project-dir p) "publication-request.json")])
      (if (file-exists? f) (list (cons "publication-request.json" (file->bytes f))) '())))
  (append
   ;; the summary of the guide the publisher writes beside the site
   (list (project-usage-stats p pages))
   (guide-package ig resources
                  #:example? (project-example? p) #:run-date (hash-ref ig 'date "")
                  #:json (lambda (r) (resource-package-json (project-site p) r))
                  #:include (lambda (name) (file-or-false (build-path pages "_includes" name)))
                  #:page (lambda (name) (file-or-false (build-path pages name)))
                  #:other other
                  #:targets (filter (lambda (n) (regexp-match? #rx"[.]html$" n)) names))
   (guide-zips resources #:example? (project-example? p) #:run-date (hash-ref ig 'date "")
               #:site-file (lambda (name) (file-or-false (build-path site name)))
               #:site-names names)))

;; project-usage-stats : Project path -> (cons "usage-stats.json" string)   the guide's summary
;; (usage-stats.rkt), of every resource as its download was written under `pages` by this build
;; (a unit's `../<Type>-<id>.json`): read back, not made again — making every download anew is
;; most of a rebuild after a small edit. A download that is not there (a build that writes no
;; JSON) is made here, from the Site.
(define (project-usage-stats p pages)
  (define resources (map cdr (guide-files (project-resources p))))
  (define (written r)
    (define f (build-path pages (format "~a-~a.json" (hash-ref r 'resourceType) (hash-ref r 'id))))
    (and (file-exists? f) (call-with-input-file f fast-read-json)))
  (define downloads (map written resources))
  (cons "usage-stats.json"
        (if (andmap values downloads)
            (let ([ig (for/first ([r (in-list resources)] [d (in-list downloads)] #:when (eq? r (project-guide p))) d)])
              (if ig
                  (usage-stats downloads ig)
                  (guide-usage-stats-text (project-site p) resources)))
            (guide-usage-stats-text (project-site p) resources))))

;; The page `full-ig.zip` opens with: the site, one folder down (Publisher.REDIRECT_SOURCE)
(define site-zip-redirect
  (string-append "<html lang=\"en\">\r\n<head>\r\n<meta http-equiv=\"Refresh\" content=\"0; url=site/index.html\"/>\r\n</head>\r\n"
                 "<body>\r\n<p>See here: <a href=\"site/index.html\">this link</a>.</p>\r\n</body>\r\n</html>\r\n"))

;; write-site-zip! : Project path -> void   `full-ig.zip` in the site: every file of the site under
;; `site/` (but this archive itself), in name order, then the page that opens it — what the IG
;; Publisher offers as the whole guide to download. Written as it goes (a site is tens of MB).
(define (write-site-zip! p site)
  (define target (build-path site "full-ig.zip"))
  (define files
    (sort (for/list ([f (in-directory site)]
                     #:when (and (file-exists? f) (not (equal? (simplify-path f) (simplify-path target)))))
            (path->string (find-relative-path (simplify-path (path->complete-path site)) (simplify-path (path->complete-path f)))))
          string<?))
  (define temp (path-add-extension target #".part"))
  (call-with-output-file temp #:exists 'truncate
    (lambda (out)
      (write-zip (append (for/list ([f (in-list files)])
                           (cons (string-append "site/" f) (lambda () (file->bytes (build-path site f)))))
                         (list (cons "index.html" (lambda () (string->bytes/utf-8 site-zip-redirect)))))
                 (run-zip-time (hash-ref (project-ig p) 'date ""))
                 out)))
  (rename-file-or-directory temp target #t))

;; site-names : path -> (listof string)   the files at the top of a built site
(define (site-names site)
  (if (directory-exists? site)
      (for/list ([f (in-list (directory-list site))] #:when (file-exists? (build-path site f)))
        (path->string f))
      '()))

;; project-guide-includes : Project -> (listof (cons name string))   the "Cross" fragments of the
;; guide as a whole (guide-includes.rkt): the cross-version analysis of an R4 or R4B guide over its
;; resources in the order the publisher reads them, the global profiles of the guide and of every
;; package it depends on, and the intellectual property the whole guide uses. Unlike the lists,
;; these read the site (definitions, drawn snapshots): a build makes them on a worker
(define (project-guide-includes p)
  (define ig (project-ig p))
  (define languages (project-languages p))
  (define definitions (site-definitions (project-site p)))
  (define (fetch url) (let ([d (definitions url)]) (and d (def-resource d))))
  (define (link url)
    (define d (definitions url))
    (and d (let ([r (def-resource d)])
             (cons (def-path d) (let ([t (hash-ref r 'title #f)]) (if (and (string? t) (not (equal? t ""))) t (hash-ref r 'name "")))))))
  (define release (let ([v (hash-ref ig 'fhirVersion '())]) (if (pair? v) (car v) "")))
  (define packages
    (dependency-order
     (for/list ([d (in-list (hash-ref ig 'dependsOn '()))]
                #:when (and (string? (hash-ref d 'packageId #f)) (string? (hash-ref d 'version #f))))
       (cons (hash-ref d 'packageId) (hash-ref d 'version)))
     dependencies-of))
  (define globals
    (append
     (for/list ([g (in-list (hash-ref ig 'global '()))])
       (global #f #f #f (hash-ref g 'type "") (hash-ref g 'profile "")))
     (for*/list ([d (in-list packages)]
                 [m (in-value (package-json (car d) (cdr d) "package.json"))]
                 #:when m
                 [pig (in-list (package-resources (car d) (cdr d) '("ImplementationGuide")))]
                 [g (in-list (hash-ref pig 'global '()))])
       (global (car d) (cdr d) (hash-ref m 'url #f) (hash-ref g 'type "") (hash-ref g 'profile "")))))
  (append
   (cross-version-includes release (hash-ref ig 'packageId "") (map cdr (guide-files (project-resources p))) fetch
                           #:r4-exclusions (ig-parameter-values ig (code:ig-parameters "r4-exclusion"))
                           #:r4b-exclusions (ig-parameter-values ig (code:ig-parameters "r4b-exclusion"))
                           #:new-format? (pair? languages) #:languages languages)
   (globals-includes globals (lambda (t) (link (core-definition-url t))) link
                     #:languages languages)
   ;; the packages the guide depends on (tracked fragments, 3)
   (dependency-includes ig dependency-manifest "" #:languages languages)
   ;; the intellectual property the whole guide uses (a tracked fragment, 1)
   (let ([body (string-append "{% raw %}" (guide-ip-statements-text (project-site p) (map cdr (guide-files (project-resources p))))
                              "<!--$$1$$-->{% endraw %}")])
     (append (for/list ([l (in-list languages)]) (cons (format "ip-statements-~a.xhtml" l) body))
             (list (cons "ip-statements.xhtml" body))))
   ;; the guide's lists of value sets and code systems, as fragments and as files beside the site
   (guide-terminology-lists (project-site p) (map cdr (guide-files (project-resources p))))
   ;; every profile's rows in one spreadsheet beside the site
   (guide-profiles-csv (project-site p) (map cdr (guide-files (project-resources p))))
   ;; the workbooks of every profile and of the Observation profiles, beside the site
   (guide-spreadsheets (project-site p) (map cdr (guide-files (project-resources p))))))


;; resource-types : path -> (values (listof string) (listof string) (listof string))   the release's
;; resource types, the canonical ones among them, and the publisher's own types the release lacks
;; (whose resources the publisher reads as Basic)
;; (each a specialization of kind resource), and those of them that are canonical: a definition
;; published for others to use, with its publisher, contacts and contexts of use (on R4's
;; definitions this is the IG Publisher's own list of R4's canonical resources), once a machine
(define (resource-types file)
  (define kept
    (kept-of file "resource-types-2"
             (lambda ()
               (define defs
                 (for*/list ([e (in-list (package-entries file))]
                             #:when (equal? (package-entry-kind e) "StructureDefinition")
                             [j (in-value (with-handlers ([exn:fail? (lambda (x) #f)]) (fast-bytes->jsexpr (entry-bytes e))))]
                             #:when (and (hash? j)
                                         (equal? (hash-ref j 'kind #f) (code:structure-definition-kind "resource"))
                                         (equal? (hash-ref j 'derivation #f) (code:type-derivation-rule "specialization"))))
                   j))
               (define (canonical? sd)
                 (define t (hash-ref sd 'type))
                 (define paths (for/list ([e (in-list (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))])
                                 (hash-ref e 'path #f)))
                 (for/and ([e (in-list '("publisher" "contact" "useContext"))])
                   (and (member (string-append t "." e) paths) #t)))
               (list (map (lambda (sd) (hash-ref sd 'type)) defs)
                     (for/list ([sd (in-list defs)] #:when (canonical? sd)) (hash-ref sd 'type))))))
  (define extra (for/list ([t (in-list publisher-types)] #:unless (member t (first kept))) t))
  (values (append (first kept) extra) (append (second kept) extra) extra))

;; work-group-pages : path -> (hash code url)   each HL7 work group's page, as the release's code
;; system of them says it in each concept's definition (without its /index.cfm). The code system is
;; the one the work-group extension's value is bound to, read from the release's package.
(define (work-group-pages file)
  (define (resource kind url)
    (for*/first ([e (in-list (package-entries file))]
                 #:when (and (equal? (package-entry-kind e) kind) (equal? (package-entry-url e) url))
                 [j (in-value (with-handlers ([exn:fail? (lambda (x) #f)]) (fast-bytes->jsexpr (entry-bytes e))))]
                 #:when (hash? j))
      j))
  (define ext (resource "StructureDefinition" (extension-definition-url ext:structuredefinition-wg)))
  (define vs-url
    (and ext (for*/first ([e (in-list (hash-ref (hash-ref ext 'snapshot (hasheq)) 'element '()))]
                          #:when (regexp-match? #rx"^Extension[.]value" (hash-ref e 'path "")))
               (let ([b (hash-ref e 'binding #f)]) (and b (canonical-url (hash-ref b 'valueSet "")))))))
  (define vs (and vs-url (resource "ValueSet" vs-url)))
  (define system (and vs (for/first ([inc (in-list (hash-ref (hash-ref vs 'compose (hasheq)) 'include '()))]) (hash-ref inc 'system #f))))
  (define cs (and system (resource "CodeSystem" system)))
  (let walk ([concepts (if cs (hash-ref cs 'concept '()) '())] [h (hash)])
    (for/fold ([h h]) ([c (in-list concepts)])
      (define m (regexp-match #rx"[(](https?://[^)]*)[)]" (hash-ref c 'definition "")))
      (walk (hash-ref c 'concept '())
            (if m (hash-set h (hash-ref c 'code) (regexp-replace #rx"/index[.]cfm$" (cadr m) "")) h)))))

(module+ test
  (require rackunit)
  ;; the extensions and terminology packages first, then each other package after the terminology
  ;; it was built with
  (check-equal? (dependency-order '(("hl7.terminology.r4" . "7.5.0") ("hl7.fhir.uv.ipa" . "1.1.0") ("hl7.fhir.uv.extensions.r4" . "5.3.0"))
                                  (lambda (n v) (if (equal? n "hl7.fhir.uv.ipa")
                                                    '(("hl7.fhir.r4.core" . "4.0.1") ("hl7.terminology.r4" . "6.2.0") ("hl7.fhir.uv.extensions.r4" . "5.2.0"))
                                                    '())))
                '(("hl7.fhir.uv.extensions.r4" . "5.3.0") ("hl7.terminology.r4" . "7.5.0") ("hl7.terminology.r4" . "6.2.0") ("hl7.fhir.uv.ipa" . "1.1.0")))
  (check-equal? (dependency-order '() (lambda (n v) '())) '())
  ;; the IG Publisher's own words for the time of its run
  (check-equal? (generation-facts "2026-12-17T11:34:22+00:00")
                (hasheq 'genDate "Thu, Dec 17, 2026 11:34+0000" 'genDay "17/12/2026"))
  (check-equal? (hash-ref (generation-facts "2024-02-29T09:05:00-05:00") 'genDate) "Thu, Feb 29, 2024 09:05-0500")
  (check-equal? (hash-ref (generation-facts "2000-01-01T00:00:00Z") 'genDate) "Sat, Jan 1, 2000 00:00+0000")
  (check-false (generation-facts "2026-12-17"))
  ;; what a site reads of a dependency's archive, in one pass: package.json after an entry whose
  ;; size is a whole number of blocks (as VSAC's archive holds it), spec.internals, the resources of
  ;; the kinds it keeps at the archive's top (not an example's, not another kind)
  (let ([dir (make-temporary-file "archive~a" 'directory)])
    (define (put rel text)
      (define f (build-path dir rel))
      (make-directory* (let-values ([(d n m) (split-path f)]) d))
      (call-with-output-file f (lambda (o) (void (write-string text o)))))
    (put "package/other/.index.db" (make-string 12288 #\A))
    (put "package/OperationDefinition-op.json" "{\"resourceType\": \"OperationDefinition\", \"url\": \"http://x/op\"}")
    (put "package/ValueSet-vs.json" "{\"resourceType\": \"ValueSet\"}")
    (put "package/example/SearchParameter-ex.json" "{\"resourceType\": \"SearchParameter\"}")
    (put "package/other/spec.internals" "{\"paths\": {}}")
    (put "package/package.json" "{\"name\": \"p\"}")
    (define tgz (build-path dir "p.tgz"))
    (parameterize ([current-directory dir])
      (tar-gzip tgz "package/other/.index.db" "package/OperationDefinition-op.json" "package/ValueSet-vs.json"
                "package/example/SearchParameter-ex.json" "package/other/spec.internals" "package/package.json"))
    (check-equal? (map car (read-archive-files tgz))
                  '("OperationDefinition-op.json" "other/spec.internals" "package.json"))
    (delete-directory/files dir)))
