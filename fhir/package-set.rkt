#lang racket/base

;;; package-set.rkt — a FHIR package with what it builds on: the packages a validation or a server
;;; reads together.
;;;
;;; A published Implementation Guide is an NPM package whose package.json names the packages it
;;; depends on and the FHIR version it is written for. To hold a resource to the guide's profiles,
;;; the guide, its dependencies (transitively) and the core package of its FHIR version have to be
;;; in context together, the guide first. This module finds them; nothing here reads a profile.
;;;
;;; Data definitions
;;;   A PackageRef is a String: a file ("./x.tgz"), a file name among the family's packages
;;;     ("hl7.fhir.us.core-6.1.0.tgz") or a package name ("hl7.fhir.us.core", "hl7.fhir.us.core-6.1.0").
;;;   A PackageSet is a (listof path): the package, its dependencies nearest first, each once, then
;;;     the core package — the order `current-sd-packages` reads them in.

(require racket/contract racket/list racket/string racket/port json
         racket/file file/gunzip file/untar file/sha1
         (only-in "package.rkt" read-package)
         (only-in "package-store.rkt" fhir-cache-directory)
         (only-in "spec-package.rkt" spec-package-path current-package-directories)
         (only-in "release.rkt" release-of release-core))

(provide
 (contract-out
  [package-manifest     (-> path-string? (or/c hash? #f))]
  [package-file         (-> string? (or/c path? #f))]
  [package-dependencies (-> path-string? (listof path?))]
  [package-fhir-version (-> path-string? (or/c string? #f))]
  [core-package-file    (-> (or/c string? #f) (or/c string? #f))]
  [package-set          (-> path-string? (listof path?))]
  [find-package         (-> string? string? (or/c path? #f))]
  ;; the dependencies a package declares, itself or through one it depends on, that nothing here
  ;; provides: (name . version), each once
  [missing-dependencies (-> path-string? (listof (cons/c string? string?)))]
  ;; one line saying so, or #f when nothing is missing
  [missing-dependencies-note (-> path-string? (or/c string? #f))]
  [core-package-name?   (-> string? boolean?)]
  [version-matches?     (-> string? string? boolean?)]
  [version<?            (-> string? string? boolean?)]))

;; package-manifest : path -> jsexpr | #f   the package's package.json, remembered for as long as
;; the file is what it was (its size and time of writing). A guide's dependencies are found by
;; reading the manifests of many packages, several times each; read-package inflated the whole
;; archive for each one (US Core with what it depends on: 0.6 s for its set)
(define manifests (make-hash))
(define (package-manifest tgz)
  (define p (path->complete-path (if (path? tgz) tgz (string->path tgz))))
  (define key (and (file-exists? p) (list p (file-size p) (file-or-directory-modify-seconds p))))
  (if key
      (hash-ref! manifests key (lambda () (kept-manifest p key)))
      (read-manifest p)))

;; kept-manifest : path key -> jsexpr | #f   the manifest kept for this file in the machine's
;; package cache (package-store's directory, <sha1>.manifest.json), else read and kept there. A
;; core package writes package.json as its LAST entry: reading up to it inflates the whole
;; archive (R4 0.9 s, R5 1.4 s), once a machine now. FHIR_PACKAGE_CACHE=0, or a cache that cannot
;; be read or written, reads the archive
(define (kept-manifest p key)
  (define file (and (not (equal? (getenv "FHIR_PACKAGE_CACHE") "0"))
                    (build-path (fhir-cache-directory) "packages"
                                (string-append (sha1 (open-input-string (format "manifest|~s" (map (lambda (x) (if (path? x) (path->string x) x)) key))))
                                               ".manifest.json"))))
  (define kept (and file (file-exists? file)
                    (with-handlers ([exn:fail? (lambda (_) #f)]) (call-with-input-file file read-json))))
  (cond [(hash? kept) kept]
        [else (define m (read-manifest p))
              (when (and file m)
                (with-handlers ([exn:fail? void])
                  (make-directory* (let-values ([(d _n _x) (split-path file)]) d))
                  (call-with-atomic-output-file file (lambda (o _tmp) (write-json m o)))))
              m]))

;; read-manifest : path -> jsexpr | #f   package/package.json, read up to that entry and no further
;; (a guide's archive holds it first; a core package's last). A file that is no package: #f
(define (read-manifest tgz)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define-values (pin pout) (make-pipe (* 1024 1024)))
    (define inflate (thread (lambda ()
                              (with-handlers ([exn:fail? void])
                                (call-with-input-file tgz (lambda (gz) (gunzip-through-ports gz pout))))
                              (close-output-port pout))))
    (define found
      (let/ec return
        (untar pin #:handle-entry
               (lambda (kind name content size attribs)
                 (define bs (if (and (eq? kind 'file) (> size 0)) (read-bytes size content) #""))   ; untar reads on from where this stops
                 (when (and (eq? kind 'file) (equal? (path->string name) "package/package.json"))
                   (return bs))
                 '()))
        #f))
    (kill-thread inflate)
    (close-input-port pin)
    (define m (and (bytes? found) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr found))))
    (and (hash? m) m)))

;; package-file : PackageRef -> path | #f   the package's file, #f when nothing has that name. A
;; bare package name (`hl7.fhir.au.core`) is its newest version among the package directories.
(define (package-file s)
  (cond [(file-exists? s) (string->path s)]
        [(regexp-match? #rx"[.]tgz$" s) (spec-package-path s #:optional? #t)]
        [else (or (spec-package-path (string-append s ".tgz") #:optional? #t)
                  (newest-package s))]))

;; newest-package : name -> path | #f   <name>-<version>.tgz of the highest version, in the
;; package directories
(define (newest-package name)
  (define rx (pregexp (format "^~a-([0-9][^-]*)[.]tgz$" (regexp-quote name))))
  (define found
    (for*/list ([d (in-list (current-package-directories))] #:when (directory-exists? d)
                [f (in-list (directory-list d))]
                [m (in-value (regexp-match rx (path->string f)))] #:when m)
      (cons (cadr m) (build-path d f))))
  (and (pair? found) (cdr (car (sort found (lambda (a b) (version<? b a)) #:key car)))))

;; version<? : "3.3.2" "3.3.10" -> boolean   part by part, numbers as numbers
(define (version<? a b)
  (let loop ([as (string-split a ".")] [bs (string-split b ".")])
    (cond [(null? bs) #f] [(null? as) #t]
          [else (define x (string->number (car as))) (define y (string->number (car bs)))
                (cond [(and x y (not (= x y))) (< x y)]
                      [(and (not (and x y)) (not (equal? (car as) (car bs)))) (string<? (car as) (car bs))]
                      [else (loop (cdr as) (cdr bs))])])))

;; package-fhir-version : path -> string | #f   the first FHIR version its package.json names
(define (package-fhir-version tgz)
  (define m (package-manifest tgz))
  (define vs (and m (or (hash-ref m 'fhirVersions #f) (hash-ref m 'fhir-version-list #f))))
  (cond [(and (pair? vs) (string? (car vs))) (car vs)]
        [(string? vs) vs]
        [else #f]))

;; core-package-file : fhir-version | #f -> file-name | #f   the core package of a FHIR version
(define (core-package-file v)
  (define r (and v (release-of v)))                ; fhir/release: the one table of versions
  (and r (release-core r)))

;; package-set : path -> PackageSet   the package, what it depends on, and the core of its version
;; (a core package is its own set; a package naming no known version brings no core)
(define (package-set tgz)
  (define m (package-manifest tgz))
  (define core (let ([f (core-package-file (package-fhir-version tgz))])
                 (and f (spec-package-path f #:optional? #t))))
  (define path (if (path? tgz) tgz (string->path tgz)))
  (if (and m (core-package-name? (hash-ref m 'name "")))
      (list path)
      (append (list path) (package-dependencies tgz) (if core (list core) '()))))

;; package-dependencies : tgz -> (listof path)
;; package.json `dependencies`, transitively (nearest first, each once), located as
;; <name>-<version>.tgz (or <name>.tgz when that IS the version) in `current-package-directories` or
;; among the family's packages; a version may be a pattern (`3.3.x`). The core package is left out
;; (it is added separately, last). One not found is left out too, which NARROWS validation — what
;; it defines is not checked — so `missing-dependencies` names it and the commands say so. The
;; extensions and terminology packages a guide declares are dependencies like any other: they were
;; never read ("never a dependency"), so an extension's own definition and a code system newer
;; than the core package's copy were not in context even when installed (fhir-examples' value
;; experiment J: three of the five AU Core cases HL7's validator refuses and this one passed).
(define (package-dependencies tgz)
  (let loop ([todo (direct-dependencies tgz)] [seen '()])
    (cond [(null? todo) (reverse seen)]
          [(member (car todo) seen) (loop (cdr todo) seen)]
          [else (loop (append (cdr todo) (direct-dependencies (car todo))) (cons (car todo) seen))])))

;; direct-dependencies : tgz -> (listof path)   the dependencies named in its package.json and found
(define (direct-dependencies tgz)
  (for*/list ([d (in-list (declared-dependencies tgz))]
              [p (in-value (find-package (car d) (cdr d)))]
              #:when p)
    p))

;; declared-dependencies : tgz -> (listof (cons name version))   what its package.json names, the
;; core package aside, in name order (a hash's own order would differ from run to run)
(define (declared-dependencies tgz)
  (define m (package-manifest tgz))
  (define ds (if (and m (hash? (hash-ref m 'dependencies #f))) (hash-ref m 'dependencies) (hash)))
  (sort (for/list ([(name version) (in-hash ds)]
                   #:unless (core-package-name? (symbol->string name))
                   #:when (string? version))
          (cons (symbol->string name) version))
        string<? #:key car))

;; missing-dependencies : tgz -> (listof (cons name version))
(define (missing-dependencies tgz)
  (remove-duplicates
   (for*/list ([p (in-list (cons tgz (package-dependencies tgz)))]
               [d (in-list (declared-dependencies p))]
               #:unless (find-package (car d) (cdr d)))
     d)))

;; missing-dependencies-note : tgz -> string | #f
(define (missing-dependencies-note tgz)
  (define missing (missing-dependencies tgz))
  (define m (package-manifest tgz))
  (and (pair? missing)
       (format "~a ~a depends on ~a, not installed here: what ~a is not checked (raco fhir fetch ~a gets ~a)"
               (if m (hash-ref m 'name "the package") "the package") (if m (hash-ref m 'version "") "")
               (string-join (for/list ([d (in-list missing)]) (format "~a ~a" (car d) (cdr d))) ", ")
               (if (null? (cdr missing)) "it defines" "they define")
               ;; the guide's own name gets everything it depends on, when the registry has the guide: one
               ;; found in the package directories came from there; one made here has to name them
               (if (and m (find-package (hash-ref m 'name "") (hash-ref m 'version "")))
                   (format "~a ~a" (hash-ref m 'name) (hash-ref m 'version))
                   "<name> <version>")
               (cond [(null? (cdr missing)) "it"]
                     [(and m (find-package (hash-ref m 'name "") (hash-ref m 'version ""))) "them"]
                     [else "each"]))))

;; core-package-name? : String -> Boolean   a FHIR core package (never a dependency: it is the
;; set's last member)
(define (core-package-name? name)
  (regexp-match? #px"^hl7[.]fhir[.]r[0-9]+b?[.]core$" name))

;; find-package : name version-or-pattern -> path | #f
(define (find-package name version)
  (define (version-ok? q) (let ([qm (package-manifest q)])
                            (and qm (version-matches? (hash-ref qm 'version "") version))))
  (or (spec-package-path (format "~a-~a.tgz" name version) #:optional? #t)
      (for*/first ([d (in-list (current-package-directories))]
                   #:when (directory-exists? d)
                   [f (in-list (sort (directory-list d) string>? #:key path->string))]   ; newest first
                   #:when (regexp-match? (pregexp (format "^~a-[^-]+[.]tgz$" (regexp-quote name))) (path->string f))
                   #:when (version-ok? (build-path d f)))
        (build-path d f))
      (let ([q (spec-package-path (format "~a.tgz" name) #:optional? #t)])
        (and q (version-ok? q) q))))

;; version-matches? : "3.3.2" "3.3.x" -> Boolean   (x / * stand for any one part)
(define (version-matches? v pattern)
  (define ps (string-split pattern "."))
  (define vs (string-split v "."))
  (and (= (length ps) (length vs))
       (for/and ([p (in-list ps)] [x (in-list vs)]) (or (member p '("x" "X" "*")) (equal? p x)))
       #t))

(module+ test
  (require rackunit)
  (check-true (version-matches? "3.3.2" "3.3.x"))
  (check-true (version-matches? "3.3.2" "3.3.2"))
  (check-false (version-matches? "3.4.2" "3.3.x"))
  (check-false (version-matches? "3.3" "3.3.x"))
  (check-true (core-package-name? "hl7.fhir.r4.core"))
  (check-false (core-package-name? "hl7.terminology.r4"))
  (check-true (version<? "3.3.2" "3.3.10"))
  (check-false (version<? "5.2.0" "5.2.0"))
  (check-false (core-package-name? "hl7.fhir.us.core"))
  (check-equal? (core-package-file "4.0.1") "hl7.fhir.r4.core.tgz")
  (check-equal? (core-package-file "6.0.0-ballot4") "hl7.fhir.r6.core.tgz")
  (check-false (core-package-file "3.0.2"))
  (check-false (package-file "no.such.package"))
  ;; a manifest read up to its entry, kept or not, is the one read-package reads whole
  (for ([n (in-list '("hl7.fhir.uv.ips" "hl7.fhir.r4.core"))])
    (define f (package-file n))
    (when f
      (define-values (whole _r _e) (read-package f #:select (lambda (_) #f)))
      (check-equal? (read-manifest f) whole)
      (check-equal? (package-manifest f) whole)))
  (check-false (read-manifest (string->path "/no/such/file.tgz")))
  ;; over the family's packages, when they are installed: mCODE builds on US Core and Genomics
  ;; Reporting, and is written for R4
  (define mcode (package-file "hl7.fhir.us.mcode-4.0.0"))
  (when mcode
    (define (names ps) (for/list ([p (in-list ps)]) (hash-ref (package-manifest p) 'name)))
    (define set (package-set mcode))
    (check-equal? (car (names set)) "hl7.fhir.us.mcode")
    (check-equal? (last (names set)) "hl7.fhir.r4.core")
    (check-not-false (member "hl7.fhir.us.core" (names set)))
    (check-equal? (package-fhir-version mcode) "4.0.1")
    (check-equal? (length (package-set (last set))) 1)))
