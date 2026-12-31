#lang racket/base

;;; package-fetch.rkt — a FHIR package and what it depends on, from the package registry.
;;;
;;; A published guide names the packages it builds on (package.json `dependencies`): other guides,
;;; the extensions package, the terminology package. To hold a record to the guide as its authors
;;; do, they all have to be here; a missing one narrows validation without a word (package-set's
;;; `missing-dependencies` says which). This module gets them: each as <name>-<version>.tgz in one
;;; directory, checked against the registry's own shasum, dependencies followed transitively. The
;;; FHIR core packages are not fetched (fhir-spec ships them).
;;;
;;; Two registries are asked, in order: packages.fhir.org, then packages2.fhir.org, which HL7's own
;;; tools also read and which holds releases the first does not list (us.nlm.vsac 0.18.0 and
;;; 0.23.0, which US Core 7.0.0 and 8.0.0 declare). A release is taken from the first registry
;;; whose entry lists a version that matches.
;;;
;;; Data definitions
;;;   A Fetched is (list name version path fresh?) — fresh? is #f when the file was already there.
;;;   A LeftOut is (list name version reason): a dependency the registry could not supply.

(require racket/contract racket/list racket/string racket/file racket/port json net/url file/sha1
         (only-in "package-set.rkt" package-manifest core-package-name? version<?))

(provide
 (contract-out
  [current-package-registries (parameter/c (listof string?))]
  ;; fetch-package! : name version-or-pattern dir -> Fetched   one package ("latest" = the
  ;; registry's latest release; `3.3.x` = the newest that matches)
  [fetch-package! (-> string? string? path-string? list?)]
  ;; fetch-with-dependencies! : name version dir [#:skip (name -> boolean)] -> (values (listof Fetched) (listof LeftOut))
  ;; the package first, then what it declares, nearest first, each once
  [fetch-with-dependencies! (->* (string? string? path-string?) (#:skip (-> string? any/c))
                                 (values list? list?))]
  [resolve-version (-> hash? string? string?)]))

(define current-package-registries
  (make-parameter '("https://packages.fhir.org" "https://packages2.fhir.org/packages")))

;; registry-entry : registry name -> jsexpr | #f   the registry's document for a package (every
;; version), #f when it has none or cannot be reached
(define (registry-entry registry name)
  (define entry
    (with-handlers ([exn:fail? (lambda (_) #f)])
      (call/input-url (string->url (format "~a/~a" registry name)) get-pure-port
                      (lambda (in) (with-handlers ([exn:fail? (lambda (_) #f)]) (read-json in))))))
  (and (hash? entry) (hash? (hash-ref entry 'versions #f)) entry))

;; release : name pattern -> (values registry entry version)   the first registry that lists a
;; matching release; the first registry's error when none does
(define (release name pattern)
  (let loop ([rs (current-package-registries)] [first-error #f])
    (cond
      [(null? rs) (raise (or first-error (exn:fail:user (format "fetch: no package registry answered with ~a (is it a published package, and is there a network?)" name)
                                                        (current-continuation-marks))))]
      [else
       (define entry (registry-entry (car rs) name))
       (define version
         (and entry (with-handlers ([exn:fail:user? (lambda (e) e)]) (resolve-version entry pattern))))
       (if (string? version)
           (values (car rs) entry version)
           (loop (cdr rs) (or first-error (and (exn? version) version))))])))

;; version-pattern : pattern -> regexp   `3.3.x` as a pattern over whole versions
(define (version-pattern pattern)
  (pregexp (string-append "^" (string-join (for/list ([p (in-list (string-split pattern "."))])
                                             (if (member p '("x" "X" "*")) "[0-9]+" (regexp-quote p)))
                                           "[.]")
                          "$")))

;; resolve-version : jsexpr pattern -> version   exact, "latest", or the newest release matching
;; the pattern's x / * parts
(define (resolve-version entry pattern)
  (define versions (map symbol->string (hash-keys (hash-ref entry 'versions))))
  (define latest (let ([t (hash-ref entry 'dist-tags #f)]) (and (hash? t) (hash-ref t 'latest #f))))
  (cond
    [(member pattern versions) pattern]
    [(and (equal? pattern "latest") (string? latest)) latest]
    [else
     (define ms (filter (lambda (v) (regexp-match? (version-pattern pattern) v)) versions))
     (when (null? ms) (raise-user-error 'fetch "~a: no release matches ~a" (hash-ref entry 'name "the package") pattern))
     (last (sort ms version<?))]))

;; local-package : name pattern dir -> (list version path) | #f   already there: the newest match
(define (local-package name pattern dir)
  (define rx (pregexp (format "^~a-(.+)[.]tgz$" (regexp-quote name))))
  (define found
    (if (and (not (equal? pattern "latest")) (directory-exists? dir))
        (for*/list ([f (in-list (directory-list dir))]
                    [m (in-value (regexp-match rx (path->string f)))]
                    #:when (and m (regexp-match? (version-pattern pattern) (cadr m))))
          (list (cadr m) (build-path dir f)))
        '()))
  (and (pair? found) (last (sort found version<? #:key car))))

(define (fetch-package! name pattern dir)
  (cond
    [(local-package name pattern dir) => (lambda (l) (list name (car l) (cadr l) #f))]
    [else
     (define-values (registry entry version) (release name pattern))
     (define file (build-path dir (format "~a-~a.tgz" name version)))
     (cond
       [(file-exists? file) (list name version file #f)]
       [else
        (define dist (hash-ref (hash-ref (hash-ref entry 'versions) (string->symbol version)) 'dist (hasheq)))
        ;; the registry serves the archive itself at <registry>/<name>/<version>; the address its
        ;; entry names (`dist.tarball`, often another host) is asked only if that fails — one host
        ;; to reach, behind a proxy that allows hosts one by one
        (define (get url) (call/input-url (string->url url) (lambda (u) (get-pure-port u #:redirections 3)) port->bytes))
        (define bytes
          (with-handlers ([exn:fail? (lambda (e) (if (string? (hash-ref dist 'tarball #f)) (get (hash-ref dist 'tarball)) (raise e)))])
            (get (format "~a/~a/~a" registry name version))))
        (define sum (sha1 (open-input-bytes bytes)))
        (unless (equal? sum (hash-ref dist 'shasum #f))
          (raise-user-error 'fetch "~a ~a: its shasum is ~a, the registry says ~a: nothing kept" name version sum (hash-ref dist 'shasum #f)))
        (make-directory* dir)
        (call-with-atomic-output-file file (lambda (o _tmp) (write-bytes bytes o)))
        (list name version file #t)])]))

;; dependencies-of : path -> (listof (cons name version))   the core package aside
(define (dependencies-of file)
  (define m (package-manifest file))
  (define ds (and m (hash-ref m 'dependencies #f)))
  (if (hash? ds)
      (sort (for/list ([(k v) (in-hash ds)] #:when (and (string? v) (not (core-package-name? (symbol->string k)))))
              (cons (symbol->string k) v))
            string<? #:key car)
      '()))

(define (fetch-with-dependencies! name version dir #:skip [skip? (lambda (_) #f)])
  (let loop ([todo (list (cons name version))] [seen '()] [fetched '()] [left '()])
    (cond
      [(null? todo) (values (reverse fetched) (reverse left))]
      [(or (member (car todo) seen) (skip? (caar todo))) (loop (cdr todo) seen fetched left)]
      [else
       (define d (car todo))
       (define got
         (with-handlers ([exn:fail? (lambda (e) (if (null? fetched) (raise e) (list 'left (exn-message e))))])
           (fetch-package! (car d) (cdr d) dir)))
       (if (eq? (car got) 'left)
           (loop (cdr todo) (cons d seen) fetched (cons (list (car d) (cdr d) (cadr got)) left))
           (loop (append (cdr todo) (dependencies-of (caddr got))) (cons d seen) (cons got fetched) left))])))

(module+ test
  (require rackunit)
  (define entry (hasheq 'name "x" 'dist-tags (hasheq 'latest "3.4.0") 'versions (hasheq '|3.3.2| 1 '|3.3.10| 1 '|3.4.0| 1)))
  (check-equal? (resolve-version entry "3.3.x") "3.3.10")
  (check-equal? (resolve-version entry "3.3.2") "3.3.2")
  (check-equal? (resolve-version entry "latest") "3.4.0")
  (check-exn exn:fail:user? (lambda () (resolve-version entry "9.x.x")))
  ;; what is already in the directory is not asked of the registry
  (define dir (make-temporary-directory "fetch-~a"))
  (call-with-output-file (build-path dir "a.b-1.2.0.tgz") void)
  (call-with-output-file (build-path dir "a.b-1.10.0.tgz") void)
  (check-equal? (take (fetch-package! "a.b" "1.x.0" dir) 2) '("a.b" "1.10.0"))
  (check-false (cadddr (fetch-package! "a.b" "1.2.0" dir)))
  (delete-directory/files dir))
