#lang racket/base
;;; build-project.rkt — an implementation guide's site built whole, by one call; and built again
;;; after a change by making only what the change reaches.
;;;
;;;   (build-project <project> <out>)        raco fhir-site build <project> -o <out>
;;;
;;; A project is a guide's directory as project.rkt reads it. The build writes, under <out>:
;;;   pages/          the site's source, as the IG Publisher hands one to Jekyll: `_data/*.json`,
;;;                   a page stub for each page, `_includes/` with each resource's fragments
;;;   site/           the pages rendered (build.rkt: Liquid and Markdown)
;;;   .fhir-site/     what this build made and what each part read, for the next one
;;;
;;; What this toolkit does not make yet — the template's own files, the fragment kinds with no
;;; generator here (fragment-features.rkt lists them), the pages of the XML and Turtle views — is
;;; taken from the official run's site source when the project holds one (<project>/temp/pages),
;;; read in place and never copied, and COUNTED in the answer: a Built says how many pages,
;;; fragments and data files were the official run's. With no official run the site holds what is
;;; made here, and a page that includes something else says so in the warnings.
;;;
;;; THE SHELL. What stands around a page's content — the header, the menu, the footer, the
;;; stylesheets and scripts — is fhir-site's own (shell.rkt) unless `#:shell 'template` asks for the
;;; guide template's: its files are written into the source, where they are read before the
;;; template's files of the same names.
;;;
;;; WORKERS. The fragments are most of a build's work and each resource's are made apart from
;;; every other's, so with `#:jobs n` they are made by n worker processes (fhir/parallel), each of
;;; which opens the project itself; the files are the same. A page is rendered apart from every
;;; other too (from its stub, the include files and the data), so when the workers are up they
;;; render the pages as well, while this process copies the files that are no pages.
;;;
;;; BUILDING AGAIN. A fragment is made by one kind's maker for one resource: a Unit (fragments.rkt).
;;; While it is made, everything it asks of the rest of the guide is recorded (reads.rkt): another
;;; resource by its canonical or its id, every resource of a type, a file of the official run. The
;;; build keeps, in <out>/.fhir-site/state, each unit's files and reads and the Stamp of everything
;;; read (project.rkt). The next build makes a unit again only when a stamp of something it read
;;; differs — or the project's global stamp does (the template, the terminology cache, the
;;; packages, the toolkit's own code: then everything is made). The data files and page stubs are
;;; made whenever any resource changed (they are cheap); a page is rendered again when its stub,
;;; an include file it asked for, or a data file changed. The law, held by test: after any change,
;;; building again leaves exactly the files a build from nothing writes.
;;;
;;; Data:
;;;   A Built is (built fragments kept stubs data pages copied official warnings phases):
;;;   fragment files made in this build and kept from the one before; page stubs and data files
;;;   made; pages rendered and files copied; an Official — (official pages includes data): the
;;;   pages, include files and data files taken from the official run — ; Liquid's warnings
;;;   (text . count); and the seconds each phase took (name . seconds), in order.
;;;   A State is a hash: 'version; 'global (the project's global stamp); 'all (the stamp of every
;;;   resource together); 'stamps (Read -> Stamp, of every read of every unit); 'units ("Type/id"
;;;   -> (kind -> (cons files reads))); 'pages (page -> the include files it asked for); 'files
;;;   (the data files and stubs written, relative to pages/).
;;;   A Job is (list index kinds): a resource by its place in the project and the kinds to make
;;;   (#f: every kind). A Made is (list key kind files reads stamps) with files (name . written?)
;;;   and the stamps of the snapshots among the reads, as whoever generated them saw them.

(require racket/set racket/contract racket/file racket/list racket/path racket/string racket/fasl json
         racket/promise
         (only-in fhir/parallel make-worker-pool pool-map close-worker-pool)
         fhir/site/project fhir/site/build (only-in fhir/site/markdown markdown->html)
         (only-in fhir/site/fragments kinds) (only-in fhir/site/shell shell-files)
         (only-in fhir/site/working-ig current-run-time)
         (only-in fhir/site/inputs input-files pubpack-files)
         (only-in fhir/site/templates template-site-files)
         (only-in fhir/serialize/fast-json fast-bytes->jsexpr))

(provide (struct-out built) (struct-out official)
         (contract-out
          [build-project (->* (path-string? path-string?)
                              (#:jobs exact-positive-integer? #:snapshots (or/c 'own 'published) #:full? boolean?
                               #:shell (or/c 'own 'template) #:now (or/c string? #f) #:zip-site? boolean?)
                              built?)])
         site-worker)

(struct built (fragments kept stubs data pages copied official warnings phases) #:transparent)
(struct official (pages includes data) #:transparent)

(define state-version 5)

;; units-for-workers : natural   the fewest units a build hands to worker processes (measured on
;; IPS: an edit that reaches 132 fragments took 5.8 s with four workers and 4.5 s in one process)
(define units-for-workers 400)

;; write-if-changed! : path bytes -> boolean   the file holds these bytes; #t when it was written
(define (write-if-changed! f bs)
  (cond
    [(and (file-exists? f) (= (file-size f) (bytes-length bs)) (equal? (file->bytes f) bs)) #f]
    [else
     (let-values ([(dir name must-be-dir?) (split-path f)]) (when (path? dir) (make-directory* dir)))
     (call-with-output-file f #:exists 'truncate/replace (lambda (o) (write-bytes bs o)))
     #t]))

;; write-data! : path bytes -> #f | #t | (hasheq key #t)
;; a `_data` file holds this JSON; what of it changed: nothing, the keys of its object whose values
;; did (those added and those gone among them), or — a new file, or one that is no object — all
(define (write-data! f bs)
  (define old (and (file-exists? f) (file->bytes f)))
  (cond
    [(equal? old bs) #f]
    [else
     (write-if-changed! f bs)
     (define before (and old (with-handlers ([exn:fail? (lambda (e) #f)]) (fast-bytes->jsexpr old))))
     (define after (fast-bytes->jsexpr bs))
     (if (and (hash? before) (hash? after))
         (for/fold ([h (for/hasheq ([(k v) (in-hash after)] #:unless (equal? v (hash-ref before k absent))) (values k #t))])
                   ([k (in-hash-keys before)] #:unless (hash-has-key? after k))
           (hash-set h k #t))
         #t)]))
(define absent (string->uninterned-symbol "absent"))

;; data-name : string -> symbol   "_data/fhir.json" as Liquid names it: fhir
(define (data-name rel) (string->symbol (regexp-replace #rx"[.]json$" (substring rel (string-length "_data/")) "")))

;; official-formats : path|#f -> (listof string)   the views the pages link: the official run's
;; pages name the XML and Turtle views as well when it wrote them
(define (official-formats base)
  (if (and base (for/or ([f (in-list (directory-list base))]) (regexp-match? #rx"[.]xml[.]html$" (path->string f))))
      '("xml" "json" "ttl")
      '("json")))

;; site-worker : (list dir snapshots formats pages site base now) -> (Message -> Answer)
;; what a worker process of a build does. A Message is (cons 'fragments (listof Job)), answered
;; with the units made and their files written (listof Made); (list 'guide), answered with the
;; guide's own includes written (listof (cons name changed?)); or (cons 'pages (listof File)),
;; answered with those pages rendered into the site (a Report). The project is opened at the
;; first batch of jobs and the site's source at the first batch of pages (by then every fragment
;; and data file is written).
(define (site-worker init)
  (define-values (dir snapshots formats pages site base now kept) (apply values init))
  (define project (delay (open-project dir #:snapshots snapshots #:formats formats #:now now #:kept-snapshots kept)))
  (define write-fragments (delay (writer-of (force project) (build-path pages "_includes"))))
  (define source (delay (open-source pages #:base base)))
  (lambda (message)
    (case (car message)
      [(fragments) ((force write-fragments) (cdr message))]
      [(guide) (write-includes (project-guide-includes (force project)) (build-path pages "_includes"))]
      [(pages) (render-files (force source) site (cdr message) #:markdown markdown->html)])))

;; as-bytes : string|bytes -> bytes   a file's content as written
(define (as-bytes c) (if (bytes? c) c (string->bytes/utf-8 c)))

;; write-includes : (listof (cons name string)) path -> (listof (cons name boolean))   includes
;; written where they changed, each with whether it did
(define (write-includes files includes)
  (for/list ([f (in-list files)])
    (cons (car f) (write-if-changed! (build-path includes (car f)) (as-bytes (cdr f))))))

;; later : Pool (listof Message) -> (-> (listof Answer))   the messages given to the pool now, on a
;; thread; the answers, when asked for (what went wrong on the way is raised then)
(define (later pool messages)
  (define result #f)
  (define failure #f)
  (define t (thread (lambda ()
                      (with-handlers ([(lambda (e) #t) (lambda (e) (set! failure e))])
                        (set! result (pool-map pool messages))))))
  (lambda ()
    (thread-wait t)
    (when failure (raise failure))
    result))

;; writer-of : Project path -> ((listof Job) -> (listof Made))   the same, of a project already open.
;; A Made is (list key kind files reads stamps): the unit's files, each with whether its bytes
;; changed, what making it read, and the stamps of the snapshots among its reads (generated where
;; the unit was made, so stamped there).
(define (writer-of p includes)
  (define resources (list->vector (project-resources p)))
  (define keys (list->vector (project-keys p)))
  (define stamp (project-stamper p))
  (lambda (jobs)
    (for*/list ([j (in-list jobs)]
                [u (in-list (project-units p (vector-ref resources (first j)) #:kinds (second j)))])
      (list (vector-ref keys (first j)) (first u)
            (for/list ([f (in-list (second u))])
              (cons (car f) (write-if-changed! (build-path includes (car f)) (as-bytes (cdr f)))))
            (third u)
            (for/list ([r (in-list (third u))] #:when (snapshot-read? r)) (cons r (stamp r)))))))

;; render-on : Pool Source path -> Report   a whole site rendered with a pool's workers: they
;; render the pages, dealt in batches as each is free, while this process copies the other files
(define (render-on pool source site)
  (define start (current-inexact-milliseconds))
  (define-values (page-files other-files) (partition (lambda (f) (page-file? source f)) (source-files source)))
  (define rendered (later pool (for/list ([b (in-list (batches page-files 16))]) (cons 'pages b))))
  (define copied (render-files source site other-files))
  (merge-reports (cons copied (rendered)) (/ (- (current-inexact-milliseconds) start) 1000.0)))

;; stale-page? : (hash page -> (cons includes look-ups)) #:fragments (listof string)
;;               #:stubs (listof string) #:data (listof (cons string DataChange)) #:gone (listof string)
;;               -> (path -> boolean)
;; which files of the site to write again, after a build made some things anew. A page is: when
;; its source changed (its stub was written anew, or is no longer made here — the base may still
;; hold a page of that name, which is then the page's source); when an include file it asked for
;; last time was made or removed (`fragments`); when something it looked up in `site.data` last
;; time changed — a DataChange is #f (the file is as it was), #t (all of it changed) or the keys
;; of its object that did, and a data file no longer written (`gone`) changed wholly. A file that
;; was no page last time and has no new stub was copied, and is not written again, unless a unit
;; wrote it anew among the pages (a fragment named `../<file>`).
(define (stale-page? old-pages #:fragments fragments #:stubs stubs #:data data #:gone gone)
  (define touched (for/hash ([f (in-list fragments)]) (values f #t)))
  ;; a unit's file named `../<file>` (a download) is a file of the pages themselves
  (define made-pages (for/list ([f (in-list (append fragments gone))] #:when (string-prefix? f "../")) (substring f 3)))
  (define restubbed (for/hash ([s (in-list (append stubs gone made-pages))]) (values s #t)))
  (define data-changes
    (for/fold ([h (for/hasheq ([d (in-list data)] #:when (cdr d)) (values (data-name (car d)) (cdr d)))])
              ([g (in-list gone)] #:when (string-prefix? g "_data/"))
      (hash-set h (data-name g) #t)))
  ;; a look-up is (file . key), (file . #t) for a file read some other way, ('* . #t) for the
  ;; files gone through
  (define (looked-up-changed? read)
    (define change (if (eq? (car read) '*) (positive? (hash-count data-changes)) (hash-ref data-changes (car read) #f)))
    (and change (or (eq? change #t) (eq? (cdr read) #t) (hash-ref change (cdr read) #f))))
  (lambda (rel)
    (define name (path->string rel))
    (define last (hash-ref old-pages name #f))
    (or (hash-ref restubbed name #f)
        (and last
             (or (for/or ([i (in-list (car last))]) (hash-ref touched i #f))
                 (ormap looked-up-changed? (cdr last)))))))

;; folder-of : string -> string   the folder of a file of the source ("" for its root)
(define (folder-of rel)
  (define-values (dir name must-be-dir?) (split-path rel))
  (if (path? dir) (regexp-replace #rx"/$" (path->string dir) "") ""))

;; snapshot-read? : Read -> boolean
(define (snapshot-read? r) (and (pair? r) (eq? (car r) 'snapshot)))

;; batches : (listof X) natural -> (listof (listof X))   the list in runs of at most `size`
(define (batches items size)
  (if (null? items)
      '()
      (let-values ([(head tail) (split-at items (min size (length items)))])
        (cons head (batches tail size)))))

;; read-state : path -> State|#f   the last build's, when it is one of this version
(define (read-state f)
  (and (file-exists? f)
       (with-handlers ([exn:fail? (lambda (e) #f)])
         (let ([s (call-with-input-file f fasl->s-exp)])
           (and (hash? s) (equal? (hash-ref s 'version #f) state-version) s)))))

;; stale-kinds : (kind -> (cons files reads))|#f (listof string) (Read -> boolean) -> (listof string)|#f|'none
;; the kinds of a resource to make again: #f for every kind (nothing is kept of it), 'none when
;; every kind is current
(define (stale-kinds units kind-names changed?)
  (cond
    [(not units) #f]
    [else
     (define stale (for/list ([k (in-list kind-names)]
                              #:unless (let ([u (hash-ref units k #f)]) (and u (not (ormap changed? (cdr u))))))
                     k))
     (cond [(null? stale) 'none] [(= (length stale) (length kind-names)) #f] [else stale])]))

;; build-project : path path #:jobs #:snapshots #:full? #:shell #:now -> Built
;; `now` dates the guide when it is made here (else the time the build starts, the same in every
;; worker process)
(define (build-project dir out #:jobs [jobs 1] #:snapshots [snapshots 'own] #:full? [full? #f] #:shell [shell 'own]
                       #:now [now #f] #:zip-site? [zip-site? #f])
  ;; the worker processes a build starts are closed when it ends, however it ends
  (define pools '())
  (define (started pool) (set! pools (cons pool pools)) pool)
  (dynamic-wind
   void
   (lambda () (build dir out jobs snapshots full? shell (or now (current-run-time)) started zip-site?))
   (lambda () (for-each close-worker-pool pools))))

;; build : path path natural symbol boolean symbol string (Pool -> Pool) boolean -> Built   the build
;; itself; `started` is told each pool of workers it starts; `zip-site?` asks for full-ig.zip
(define (build dir out jobs snapshots full? shell now started zip-site?)
  (define phases '())
  (define (timed name thunk)
    (define t0 (current-inexact-milliseconds))
    (begin0 (thunk)
            (set! phases (cons (cons name (/ (- (current-inexact-milliseconds) t0) 1000.0)) phases))))
  (define base (let ([d (build-path dir "temp" "pages")]) (and (directory-exists? d) d)))
  (define formats (official-formats base))
  (define pages (build-path out "pages"))
  (define includes (build-path pages "_includes"))
  (define site (build-path out "site"))
  (define state-file (build-path out ".fhir-site" "state"))
  ;; the snapshots generated here, kept between builds (project.rkt: each named by what it is made of)
  (define kept-snapshots (build-path out ".fhir-site" "snapshots"))
  (define p (open-project dir #:snapshots snapshots #:formats formats #:now now #:kept-snapshots kept-snapshots))
  (define keys (project-keys p))
  (define kind-names (map car kinds))
  ;; ---- what the last build left, and what of it still stands
  (define-values (old global stamp)
    (timed "changes"
           (lambda ()
             ;; the shell is part of what every page is made of (its files are this package's,
             ;; which the project's stamp covers)
             (define global (format "~a ~a" (project-global-stamp p) shell))
             (define s (and (not full?) (read-state state-file)))
             (values (and s (equal? (hash-ref s 'global #f) global)
                          (directory-exists? site)
                          s)
                     global (project-stamper p)))))
  ;; a build from nothing starts from nothing: what an earlier build of this toolkit's left under
  ;; <out> (its mark is the state folder) is removed, so no file of it outlives what made it
  (when (and (not old) (directory-exists? (build-path out ".fhir-site")))
    (for ([d (in-list (list pages site kept-snapshots))]) (delete-directory/files d #:must-exist? #f)))
  (make-directory* includes)
  (make-directory* (build-path out ".fhir-site"))
  (define old-stamps (if old (hash-ref old 'stamps) (hash)))
  (define old-units (if old (hash-ref old 'units) (hash)))
  (define verdicts (make-hash))
  ;; a snapshot generated here is asked for (which generates it) only when something it can
  ;; depend on changed: most edits reach few
  (define (changed? read)
    (hash-ref! verdicts read
               (lambda ()
                 (and (or (not (snapshot-read? read))
                          (ormap changed? (project-snapshot-needs p (cdr read))))
                      (not (equal? (stamp read) (hash-ref old-stamps read #f)))))))
  (define jobs-to-do
    (for*/list ([(key i) (in-parallel (in-list keys) (in-naturals))]
                [stale (in-value (stale-kinds (hash-ref old-units key #f) kind-names changed?))]
                #:unless (eq? stale 'none))
      (list i stale)))
  (define same-inputs? (and old (equal? (hash-ref old 'all #f) (stamp 'all))))
  ;; ---- the fragments: here, or on worker processes (which start while this process goes on)
  (define (absolute d) (path->string (path->complete-path d)))
  ;; workers pay for themselves only over enough work: each opens the project and loads the guide's
  ;; definitions itself (a second or two), where this process makes a few hundred fragments in
  ;; less. Counted in units (a resource's kinds), not resources: an edit to an example reaches a
  ;; few kinds of many resources
  (define units-to-make
    (for/sum ([j (in-list jobs-to-do)]) (if (second j) (length (second j)) (length kind-names))))
  (define pool (and (> jobs 1) (>= units-to-make units-for-workers)
                    (started
                     (make-worker-pool (list 'fhir/site/build-project 'site-worker) #:workers jobs
                                       #:init (list (absolute dir) snapshots formats (absolute pages) (absolute site)
                                                    (and base (absolute base)) now (absolute kept-snapshots))))))
  ;; the guide's own includes read the whole site: a worker makes them when there are workers
  (define guide-later? (and pool (not same-inputs?)))
  (define answers-later
    (and pool (later pool (append (if guide-later? (list (list 'guide)) '())
                                  (for/list ([b (in-list (batches jobs-to-do 4))]) (cons 'fragments b))))))
  ;; ---- the data files and the page stubs, whenever anything changed
  (define old-files (if old (hash-ref old 'files '()) '()))
  (define-values (data stubs changed-stubs lists)
    (cond
      [same-inputs? (values (for/list ([f (in-list old-files)] #:when (string-prefix? f "_data/")) (cons f #f))
                            (filter (lambda (f) (not (string-prefix? f "_data/"))) old-files)
                            '()
                            (for/list ([f (in-list (if old (hash-ref old 'lists '()) '()))]) (cons f #f)))]
      [else
       (define data
         (timed "data"
                (lambda ()
                  (for/list ([d (in-list (project-data p #:run-facts? #t))])
                    (cons (string-append "_data/" (car d))
                          (write-data! (build-path pages "_data" (car d)) (jsexpr->bytes (cdr d))))))))
       (define stubs
         (timed "stubs"
                (lambda ()
                  (for/list ([s (in-list (project-stubs p))])
                    (cons (car s) (write-if-changed! (build-path pages (car s)) (string->bytes/utf-8 (cdr s))))))))
       ;; the guide's lists of its resources: includes of the guide as a whole
       (define lists
         (timed "lists"
                (lambda ()
                  (write-includes (append (project-lists p) (if pool '() (project-guide-includes p))) includes))))
       (values data (map car stubs)
               (for/list ([s (in-list stubs)] #:when (cdr s)) (car s))
               lists)]))
  ;; ---- the shell: its includes, and its stylesheet and script beside each folder of pages
  (define shell-written
    (if (eq? shell 'own) (shell-files (remove-duplicates (map folder-of stubs))) '()))
  (for ([f (in-list shell-written)])
    (write-if-changed! (build-path pages (car f)) (cdr f)))
  ;; ---- what the site takes as it stands: the guide's own folders (its pages processed, its
  ;; includes and images), the publication pack, the template's content and includes. What is
  ;; made here (a stub, a data file, the shell's) is not overwritten by them.
  (define-values (layer-files layer-findings)
    (timed "files"
           (lambda ()
             (define made-here
               (for/hash ([f (in-list (append stubs (map car data) (map car shell-written)))]) (values f #t)))
             (define-values (inputs findings)
               (input-files dir (project-config p) (project-languages p)))
             (define all
               (append (template-site-files (project-template p) (project-languages p))
                       (pubpack-files (project-languages p))
                       inputs))
             ;; the later of two files of one name wins (the guide's own over the template's)
             (define by-name
               (for/fold ([h (hash)]) ([f (in-list all)] #:unless (hash-ref made-here (car f) #f))
                 (hash-set h (car f) (cdr f))))
             (values (for/list ([(rel content) (in-hash by-name)])
                       (cons rel (write-if-changed! (build-path pages rel)
                                                    (if (bytes? content) content (file->bytes content)))))
                     findings))))
  (define changed-layer (for/list ([f (in-list layer-files)] #:when (cdr f)) (car f)))
  (define (included-name f) (and (string-prefix? f "_includes/") (substring f 10)))
  (define-values (made guide-lists)
    (timed "fragments"
           (lambda ()
             (cond [answers-later
                    (define answers (answers-later))
                    (if guide-later?
                        (values (append* (cdr answers)) (car answers))
                        (values (append* answers) '()))]
                   [(null? jobs-to-do) (values '() '())]
                   [else (values ((writer-of p includes) jobs-to-do) '())]))))
  ;; the guide's lists and own includes, and those an earlier build wrote and this one does not
  (define all-lists (append lists guide-lists))
  (define list-names (map car all-lists))
  (define gone-lists
    (let ([now (for/hash ([l (in-list list-names)]) (values l #t))])
      (for/list ([l (in-list (if old (hash-ref old 'lists '()) '()))] #:unless (hash-ref now l #f)) l)))
  (for ([l (in-list gone-lists)])
    (define f (build-path includes l))
    (when (file-exists? f) (delete-file f))
    ;; a list that is a file of the pages was copied into the site as well
    (when (string-prefix? l "../")
      (define copied (build-path site (substring l 3)))
      (when (file-exists? copied) (delete-file copied))))
  ;; ---- the units as they stand now: the last build's for the resources still here, with those
  ;; made now in their places
  (define units
    (for/fold ([h (for/hash ([key (in-list keys)] #:when (hash-ref old-units key #f))
                    (values key (hash-ref old-units key)))])
              ([m (in-list made)])
      (hash-update h (first m) (lambda (ks) (hash-set ks (second m) (cons (map car (third m)) (fourth m)))) (hash))))
  (define (files-of table)
    (for*/hash ([(key ks) (in-hash table)] [(k u) (in-hash ks)] [f (in-list (car u))]) (values f #t)))
  (define now-fragments (files-of units))
  ;; a fragment file no unit writes any more (its unit makes other files now; its resource is gone)
  (define gone-fragments
    (for/list ([f (in-hash-keys (files-of old-units))] #:unless (hash-ref now-fragments f #f)) f))
  (for ([f (in-list gone-fragments)])
    (define file (build-path includes f))
    (when (file-exists? file) (delete-file file))
    ;; a file of the pages (a download) was copied into the site as well
    (when (string-prefix? f "../")
      (define copied (build-path site (substring f 3)))
      (when (file-exists? copied) (delete-file copied))))
  (define written-fragments (for*/list ([m (in-list made)] [f (in-list (third m))] #:when (cdr f)) (car f)))
  ;; data files and stubs an earlier build wrote and this one does not
  (define wrote (append (map car data) stubs))
  (define layer-names (map car layer-files))
  (define gone-files
    (let ([now (for/hash ([w (in-list (append wrote layer-names))]) (values w #t))])
      (for/list ([b (in-list (append old-files (if old (hash-ref old 'layer '()) '())))]
                 #:unless (hash-ref now b #f))
        b)))
  (for ([b (in-list gone-files)])
    (for ([f (in-list (list (build-path pages b) (build-path site b)))])
      (when (file-exists? f) (delete-file f))))
  ;; ---- the pages: all of them, or those a change reaches
  (define old-pages (if old (hash-ref old 'pages (hash)) (hash)))
  (define r
    (timed "pages"
           (lambda ()
             (cond
               [(and (not old) pool) (render-on pool (open-source pages #:base base) site)]
               [(not old) (build-site pages site #:markdown markdown->html #:base base)]
               [else
                (build-site pages site #:markdown markdown->html #:base base
                            #:only (stale-page? old-pages
                                                #:fragments (append written-fragments gone-fragments gone-lists
                                                                    (for/list ([l (in-list all-lists)] #:when (cdr l)) (car l))
                                                                    (filter-map included-name changed-layer))
                                                #:stubs (append changed-stubs
                                                                (filter (lambda (f) (not (included-name f))) changed-layer))
                                                #:data data #:gone gone-files))]))))
  ;; ---- the guide's NPM package, from what was written: made whenever the build runs (reading the
  ;; resources' JSON back is a small part of a build), beside the pages
  (unless (and same-inputs? (null? made) (file-exists? (build-path site "package.tgz")))
    (timed "package"
           (lambda ()
             (for ([f (in-list (project-package p pages site))])
               (write-if-changed! (build-path site (car f)) (as-bytes (cdr f)))))))
  ;; ---- the whole site as one archive, when asked for (it costs seconds: the site is deflated
  ;; again); made again whenever anything changed, as the package is
  (define site-zip (build-path site "full-ig.zip"))
  (cond
    [(and zip-site? (not (and same-inputs? (null? made) (file-exists? site-zip))))
     (timed "full-ig.zip" (lambda () (write-site-zip! p site)))]
    ;; not asked for: one an earlier build made is not this site's
    [(and (not zip-site?) (file-exists? site-zip)) (delete-file site-zip)]
    [else (void)])
  ;; ---- what the next build needs
  (define all-reads
    (for*/hash ([(key ks) (in-hash units)] [(k u) (in-hash ks)] [read (in-list (cdr u))]) (values read #t)))
  ;; a snapshot's stamp: as whoever generated it now said, else the last build's while nothing it
  ;; can depend on changed, else worked out here
  (define made-stamps (for*/hash ([m (in-list made)] [s (in-list (fifth m))]) (values (car s) (cdr s))))
  (define (stamp-now read)
    (if (snapshot-read? read)
        (or (hash-ref made-stamps read #f)
            (and (not (changed? read)) (hash-ref old-stamps read #f))
            (stamp read))
        (stamp read)))
  (define state
    (hash 'version state-version
          'global global
          'all (stamp 'all)
          'stamps (for/hash ([read (in-hash-keys all-reads)]) (values read (stamp-now read)))
          'units units
          'pages (for/fold ([h (for/hash ([(page last) (in-hash old-pages)]
                                          #:unless (member page gone-files))
                                 (values page last))])
                           ([(page asked) (in-hash (report-includes r))])
                   (hash-set h page (cons asked (hash-ref (report-reads r) page '()))))
          'files wrote
          'layer layer-names
          'lists list-names))
  ;; the kept snapshots of definitions the guide no longer holds as they were
  (when (directory-exists? kept-snapshots)
    (define now-kept (for/hash ([n (in-list (project-kept-snapshots p))]) (values n #t)))
    (for ([f (in-list (directory-list kept-snapshots))] #:unless (hash-ref now-kept (path->string f) #f))
      (delete-file (build-path kept-snapshots f))))
  (timed "state"
         (lambda ()
           (define tmp (build-path out ".fhir-site" "state.tmp"))
           (call-with-output-file tmp #:exists 'truncate/replace (lambda (o) (s-exp->fasl state o)))
           (rename-file-or-directory tmp state-file #t)))
  ;; distinct names: two units may write one file (a tree image two tables name)
  (define made-files (set-count (for*/set ([m (in-list made)] [f (in-list (third m))]) (car f))))
  (built made-files (- (hash-count now-fragments) made-files)
         (if same-inputs? 0 (length stubs)) (if same-inputs? 0 (length data))
         (report-pages r) (report-copied r)
         (let ([b (report-from-base r)]) (official (first b) (length (second b)) (third b)))
         (append (for/list ([w (in-list layer-findings)]) (cons w 1)) (report-warnings r))
         (reverse phases)))

(module+ test
  (require rackunit)
  (check-equal? (batches '(1 2 3 4 5) 2) '((1 2) (3 4) (5)))
  (check-equal? (batches '() 2) '())
  (check-equal? (official-formats #f) '("json"))
  (check-equal? (map folder-of '("index.html" "en/index.html" "a/b/c.html")) '("" "en" "a/b"))
  ;; which pages a change reaches: `a` asked for one fragment and one key of the guide's data,
  ;; `b` for another fragment and went through a whole data file; `logo.png` was copied
  (let* ([old-pages (hash "en/a.html" (cons '("x-snapshot.xhtml") '((info . title)))
                          "en/b.html" (cons '("y-snapshot.xhtml") '((resources . #t))))]
         [again (lambda (#:fragments [fragments '()] #:stubs [stubs '()] #:data [data '()] #:gone [gone '()])
                  (define stale? (stale-page? old-pages #:fragments fragments #:stubs stubs #:data data #:gone gone))
                  (filter (lambda (f) (stale? (string->path f))) '("en/a.html" "en/b.html" "en/new.html" "logo.png")))])
    (check-equal? (again) '())
    (check-equal? (again #:fragments '("x-snapshot.xhtml")) '("en/a.html"))
    (check-equal? (again #:stubs '("en/b.html" "en/new.html")) '("en/b.html" "en/new.html"))
    ;; a data file changed in one key, in another, wholly; one not written any more
    (check-equal? (again #:data (list (cons "_data/info.json" (hasheq 'title #t)))) '("en/a.html"))
    (check-equal? (again #:data (list (cons "_data/info.json" (hasheq 'version #t)))) '())
    (check-equal? (again #:data (list (cons "_data/info.json" #f) (cons "_data/resources.json" (hasheq 'k #t)))) '("en/b.html"))
    (check-equal? (again #:data (list (cons "_data/info.json" #t))) '("en/a.html"))
    (check-equal? (again #:gone '("_data/resources.json")) '("en/b.html"))
    ;; a stub no longer made here: the page is rendered again from whatever source is left
    (check-equal? (again #:gone '("en/a.html")) '("en/a.html")))
  ;; which kinds of a resource to make again
  (let ([units (hash "a" (cons '("f") (list (cons 'url "u"))) "b" (cons '() (list 'all)))])
    (check-equal? (stale-kinds #f '("a" "b") (lambda (r) #f)) #f)
    (check-equal? (stale-kinds units '("a" "b") (lambda (r) #f)) 'none)
    (check-equal? (stale-kinds units '("a" "b") (lambda (r) (eq? r 'all))) '("b"))
    (check-equal? (stale-kinds units '("a" "b") (lambda (r) #t)) #f)
    ;; a kind the last build did not know
    (check-equal? (stale-kinds units '("a" "b" "c") (lambda (r) #f)) '("c")))
  (let ([d (make-temporary-file "fhir-site-w~a" 'directory)])
    (check-true (write-if-changed! (build-path d "a" "b.txt") #"x"))
    (check-false (write-if-changed! (build-path d "a" "b.txt") #"x"))
    (check-true (write-if-changed! (build-path d "a" "b.txt") #"y"))
    (check-equal? (file->bytes (build-path d "a" "b.txt")) #"y")
    (check-false (read-state (build-path d "nothing")))
    ;; a data file: new, the same, changed in one key, with a key added and one gone, no object
    (let ([f (build-path d "_data" "x.json")])
      (check-equal? (write-data! f #"{\"a\":1,\"b\":{\"c\":2}}") #t)
      (check-equal? (write-data! f #"{\"a\":1,\"b\":{\"c\":2}}") #f)
      (check-equal? (write-data! f #"{\"a\":1,\"b\":{\"c\":3}}") (hasheq 'b #t))
      (check-equal? (write-data! f #"{\"b\":{\"c\":3},\"d\":0}") (hasheq 'a #t 'd #t))
      (check-equal? (write-data! f #"[1]") #t)
      (check-equal? (file->bytes f) #"[1]"))
    (check-equal? (data-name "_data/fhir.json") 'fhir)
    (delete-directory/files d)))
