#lang racket/base
;;; templates.rkt — a guide's template, assembled from the template packages as the IG Publisher's
;;; TemplateManager assembles it (installTemplate):
;;;
;;;   - the template a guide names (ig.ini, `template = hl7.fhir.template#current`) and the templates
;;;     it is built on (its package.json's `base`, at the version its `dependencies` give), base
;;;     first. A template package is read from the FHIR package cache (~/.fhir/packages/<id>#<ver>:
;;;     its files beside package/), else fetched from the package registry. The registry holds
;;;     releases only, so a build tag (`#current`, `#dev`, which most guides name) that is not in
;;;     the package cache is the newest release; with the registry out of reach, the newest fetched
;;;     before. A guide that names no template gets `default-template`;
;;;   - each template's files laid over the ones before (unPackWithAppend): a file named
;;;     `_append.X` is also joined to X, a line break (CR LF) between, when X is there;
;;;   - the templates' config.json files merged, base first (applyConfigChanges): an object merged
;;;     key by key, a list appended to, anything else replaced;
;;;   - content/assets/js/accessible.js with its `[%accessibility-routines%]` line replaced by a
;;;     call of each routine the merged config lists (generateMakeAccessible).
;;; Nothing is run: the template's ant scripts are not (what they make is made by this toolkit).
;;;
;;; Data:
;;;   A Template is (template chain files config): the templates' "id#version", base first; the
;;;   files, (hash rel -> bytes), rel with `/`; the merged config.json.
;;;   A Source is a directory (the package cache's) or a .tgz.

(require racket/contract racket/file racket/list racket/string racket/path racket/port json
         file/gunzip file/untar file/sha1
         (only-in fhir/spec-package fhir-cache-directory)
         (only-in fhir/package-set version<?)
         (only-in fhir/package-fetch fetch-package!))

(provide (struct-out template)
         (contract-out
          [guide-template-name (-> path-string? (or/c string? #f))]
          [guide-template (-> path-string? template?)]
          [open-template (-> string? template?)]
          [folder-template (-> path-string? template?)]
          [template-file (-> template? string? (or/c bytes? #f))]
          [template-stamp (-> template? string?)]
          [merge-configs (-> (listof hash?) hash?)]
          [template-site-files (-> template? (listof string?) (listof (cons/c string? bytes?)))]))

(struct template (chain files config) #:transparent)

;; guide-template-name : path -> string|#f   ig.ini's `template` (else #f)
(define (guide-template-name dir)
  (define ini (build-path dir "ig.ini"))
  (and (file-exists? ini)
       (for/or ([l (in-list (file->lines ini))])
         (define m (regexp-match #px"^\\s*template\\s*=\\s*(\\S+)\\s*$" l))
         (and m (cadr m)))))

;; default-template : string   the template of a guide that names none: the base the HL7 templates are
;; built on, which carries no organization's name or logo
(define default-template "fhir2.base.template#latest")

;; package-cache : -> path   the FHIR package cache the IG Publisher and SUSHI share
(define (package-cache) (build-path (find-system-path 'home-dir) ".fhir" "packages"))

;; source-of : id version -> Source   where a template package is: the package cache, else a release
;; fetched from the registry into this toolkit's cache
(define (source-of id version)
  (define d (build-path (package-cache) (string-append id "#" version)))
  (cond
    [(directory-exists? d) d]
    [else
     (define dir (build-path (fhir-cache-directory) "templates"))
     (define newest? (member version '("current" "dev" "latest")))
     (with-handlers ([(lambda (e) (and newest? (exn:fail? e) (newest-kept id dir)))
                      (lambda (_) (newest-kept id dir))])
       (caddr (fetch-package! id (if newest? "latest" version) dir)))]))

;; newest-kept : id dir -> path|#f   the newest release of a template fetched before
(define (newest-kept id dir)
  (define rx (pregexp (string-append "^" (regexp-quote id) "-([0-9][^/]*)[.]tgz$")))
  (define kept
    (for*/list ([f (in-list (if (directory-exists? dir) (directory-list dir) '()))]
                [m (in-value (regexp-match rx (path->string f)))] #:when m)
      (cons (cadr m) (build-path dir f))))
  (and (pair? kept) (cdr (argmax-version kept))))

;; argmax-version : (listof (cons version any)) -> (cons version any)   the one of the newest version
(define (argmax-version vs)
  (for/fold ([best (car vs)]) ([v (in-list (cdr vs))]) (if (version<? (car best) (car v)) v best)))

;; source-files : Source -> (values (hash rel -> bytes) hash)   a template's files and its package.json
(define (source-files src)
  (define all
    (if (directory-exists? src)
        (for/hash ([f (in-directory src)] #:when (file-exists? f))
          (values (string-join (map path->string (explode-path (find-relative-path (simple-form-path src) (simple-form-path f)))) "/")
                  (file->bytes f)))
        (call-with-input-file src
          (lambda (in)
            (define-values (pin pout) (make-pipe))
            (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout)))
            (define found (make-hash))
            (untar pin #:handle-entry (lambda (kind path content size attribs)
                                        (when (eq? kind 'file) (hash-set! found (path->string path) (read-bytes size content)))
                                        '()))
            (for/hash ([(k v) (in-hash found)]) (values k v))))))
  (define manifest (string->jsexpr (bytes->string/utf-8 (hash-ref all "package/package.json"))))
  (values (for/hash ([(k v) (in-hash all)]
                     #:unless (or (string-prefix? k "package/") (regexp-match? #rx"(^|/)[.]index[.](json|db)$" k)))
            (values k v))
          manifest))

;; chain-of : string -> (listof (list id#version files manifest))   the template and its bases, base first
(define (chain-of spec)
  (let loop ([spec spec] [seen '()])
    (define m (regexp-match #rx"^([^#]+)#(.+)$" spec))
    (unless m (raise-user-error 'template "~a: a template is named id#version" spec))
    (define id (cadr m))
    (when (member id seen) (raise-user-error 'template "template parents recurse: ~a" (string-join (reverse (cons id seen)) " -> ")))
    (define-values (files manifest) (source-files (source-of id (caddr m))))
    (define base (hash-ref manifest 'base #f))
    (define here (list spec files manifest))
    (cond
      [(not base) (list here)]
      [else
       (define v (hash-ref (hash-ref manifest 'dependencies (hasheq)) (string->symbol base) #f))
       (unless v (raise-user-error 'template "~a: unable to resolve ~a: it is not listed in the dependencies" spec base))
       (append (loop (string-append base "#" v) (cons id seen)) (list here))])))

;; lay-over : (hash rel -> bytes) (hash rel -> bytes) -> (hash rel -> bytes)   unPackWithAppend
(define (lay-over below files)
  (for/fold ([acc below]) ([k (in-list (sort (hash-keys files) string<?))])
    (define v (hash-ref files k))
    (define acc1 (hash-set acc k v))
    (define m (regexp-match #rx"^(.*/)?_append[.](.+)$" k))
    (cond
      [(and m (hash-ref acc1 (string-append (or (cadr m) "") (caddr m)) #f))
       => (lambda (target) (hash-set acc1 (string-append (or (cadr m) "") (caddr m)) (bytes-append target #"\r\n" v)))]
      [else acc1])))

;; merge-configs : (listof hash) -> hash   applyConfigChanges, base first
(define (merge-configs configs)
  (define (merge base delta)
    (for/fold ([acc base]) ([(k v) (in-hash delta)])
      (define b (hash-ref acc k (lambda () (void))))
      (cond
        [(void? b) (hash-set acc k v)]
        [(and (hash? b) (hash? v)) (hash-set acc k (merge b v))]
        [(and (list? b) (list? v)) (hash-set acc k (append b v))]
        [(or (hash? b) (hash? v) (list? b) (list? v))
         (raise-user-error 'template "the template configs disagree on the kind of `~a`" k)]
        [else (hash-set acc k v)])))
  (if (null? configs) (hasheq) (for/fold ([acc (car configs)]) ([c (in-list (cdr configs))]) (merge acc c))))

(define accessible-marker "[%accessibility-routines%]")

;; made-accessible : bytes (listof string) -> bytes   generateMakeAccessible
(define (made-accessible src routines)
  (define s (bytes->string/utf-8 src))
  (define nl (if (string-contains? s "\r\n") "\r\n" "\n"))
  (define i (let ([m (regexp-match-positions (regexp-quote accessible-marker) s)]) (and m (caar m))))
  (cond
    [(not i) src]
    [else
     (define start (let loop ([j (sub1 i)]) (cond [(< j 0) 0] [(char=? (string-ref s j) #\newline) (add1 j)] [else (loop (sub1 j))])))
     (define end (let loop ([j i]) (cond [(>= j (string-length s)) j] [(char=? (string-ref s j) #\newline) (add1 j)] [else (loop (add1 j))])))
     (define calls (apply string-append (for/list ([r (in-list routines)]) (string-append "  " r "(accessible);" nl))))
     (string->bytes/utf-8 (string-append (substring s 0 start) calls (substring s end)))]))

;; open-template : string -> Template   the template a guide names, assembled
(define (open-template spec)
  (define chain (chain-of spec))
  (define laid (for/fold ([acc (hash)]) ([c (in-list chain)]) (lay-over acc (cadr c))))
  (define config
    (merge-configs (for*/list ([c (in-list chain)] [b (in-value (hash-ref (cadr c) "config.json" #f))] #:when b)
                     (string->jsexpr (bytes->string/utf-8 b)))))
  (define js "content/assets/js/accessible.js")
  (define files
    (cond
      [(hash-ref laid js #f)
       => (lambda (b)
            (define routines (hash-ref config 'accessibility-routines '()))
            (for ([r (in-list routines)])
              (unless (regexp-match? #px"^[A-Za-z_$][A-Za-z0-9_$]*(\\.[A-Za-z_$][A-Za-z0-9_$]*)*$" r)
                (raise-user-error 'template "the template accessibility-routine '~a' is not a valid javascript function name" r)))
            (hash-set laid js (made-accessible b routines)))]
      [else laid]))
  (template (map car chain) files config))

;; folder-template : path -> Template   a template already unpacked in a folder (the IG Publisher
;; leaves the one it assembled in the project's template/; an author may keep one there)
(define (folder-template dir)
  (define files
    (for/hash ([f (in-directory dir)] #:when (file-exists? f))
      (values (string-join (map path->string (explode-path (find-relative-path (simple-form-path dir) (simple-form-path f)))) "/")
              (file->bytes f))))
  (template (list (path->string (simple-form-path dir)))
            files
            (string->jsexpr (bytes->string/utf-8 (hash-ref files "config.json")))))

;; guide-template : path -> Template   the template a guide is built with: its template/ folder when
;; that holds a config.json, else the one its ig.ini names, else the default, assembled from the
;; packages
(define (guide-template dir)
  (define folder (build-path dir "template"))
  (cond
    [(file-exists? (build-path folder "config.json")) (folder-template folder)]
    [else (open-template (or (guide-template-name dir) default-template))]))

;; template-file : Template string -> bytes|#f   one of its files, by its path in the template
(define (template-file t rel) (hash-ref (template-files t) rel #f))

;; template-stamp : Template -> string   what the template is: its files' contents, by path
(define (template-stamp t)
  (sha1 (open-input-bytes
         (apply bytes-append
                (for/list ([k (in-list (sort (hash-keys (template-files t)) string<?))])
                  (bytes-append (string->bytes/utf-8 k) #"\0" (string->bytes/utf-8 (sha1 (open-input-bytes (hash-ref (template-files t) k)))) #"\n"))))))

;; template-site-files : Template (listof lang) -> (listof (cons rel bytes))   what the template puts
;; in the site's source: its content at the top and in each language's folder; its includes
;; (onGenerate.processIncludes: the folder's own files) in `_includes`, and those of them its
;; onGenerate reports as generated (`generated-includes`) also in each language's folder of
;; includes, where the IG Publisher puts the files a template's script reports
(define (template-site-files t languages)
  (define files (template-files t))
  (define generated? (generated-includes t))
  (sort
   (append
    (for*/list ([(k v) (in-hash files)]
                #:when (string-prefix? k "content/")
                [where (in-list (cons #f languages))])
      (define rel (substring k 8))
      (cons (if where (string-append where "/" rel) rel) v))
    (for*/list ([(k v) (in-hash files)]
                #:when (regexp-match? #rx"^includes/[^/]+$" k)
                [where (in-list (cons #f (if (generated? (substring k 9)) languages '())))])
      (cons (if where (string-append "_includes/" where "/" (substring k 9)) (string-append "_" k)) v)))
   string<? #:key car))

;; generated-includes : Template -> (string -> boolean)   whether an include's file name is one the
;; template's onGenerate reports as made: the files its script's `<include name=…>` patterns name
;; in the folder of includes (`${dir.temp.includes}/artifacts.xml`, `…/*.svg`)
(define (generated-includes t)
  (define script (or (template-file t "scripts/ant.xml") #""))
  (define patterns
    (for/list ([m (in-list (regexp-match* #rx#"<include +name=\"[$][{]dir[.]temp[.]includes[}]/([^\"/]+)\""
                                          script #:match-select cadr))])
      (pregexp (string-append "^" (string-join (map regexp-quote (string-split (bytes->string/utf-8 m) "*" #:trim? #f)) ".*")
                              "$"))))
  (lambda (name) (for/or ([rx (in-list patterns)]) (regexp-match? rx name))))

(module+ test
  (require rackunit)
  (check-equal? (merge-configs (list (hasheq 'a 1 'l '(1) 'o (hasheq 'x 1)) (hasheq 'a 2 'l '(2) 'o (hasheq 'y 2) 'n 3)))
                (hasheq 'a 2 'l '(1 2) 'o (hasheq 'x 1 'y 2) 'n 3))
  (check-equal? (lay-over (hash "includes/f.html" #"a") (hash "includes/_append.f.html" #"b"))
                (hash "includes/f.html" #"a\r\nb" "includes/_append.f.html" #"b"))
  (check-equal? (lay-over (hash) (hash "includes/_append.g.html" #"b")) (hash "includes/_append.g.html" #"b"))
  (let ([generated? (generated-includes
                     (template '() (hash "scripts/ant.xml" #"<include name=\"${dir.temp.includes}/artifacts.xml\"/><include name=\"${dir.temp.includes}/*.svg\"/>")
                               (hasheq)))])
    (check-true (generated? "artifacts.xml"))
    (check-true (generated? "a.svg"))
    (check-false (generated? "a.xsvg.html"))
    (check-false (generated? "fragment-pagebegin.html")))
  ;; the newest template fetched before, for when the registry cannot be asked
  (let ([dir (make-temporary-file "templates~a" 'directory)])
    (check-false (newest-kept "t.x" dir))
    (for ([f (in-list '("t.x-1.9.0.tgz" "t.x-1.10.0.tgz" "t.x.y-3.0.0.tgz"))]) (call-with-output-file (build-path dir f) void))
    (check-equal? (newest-kept "t.x" dir) (build-path dir "t.x-1.10.0.tgz"))
    (delete-directory/files dir))
  (check-equal? (made-accessible #"a\n  [%accessibility-routines%]\nb" '()) #"a\nb")
  (check-equal? (made-accessible #"a\r\n  [%accessibility-routines%]\r\nb" '("x.y")) #"a\r\n  x.y(accessible);\r\nb"))
