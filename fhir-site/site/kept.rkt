#lang racket/base
;;; kept.rkt — what is worked out from a package's archive, once a machine.
;;;
;;; A FHIR package is a gzipped tar. A file near its end (a core package's `other/spec.internals`,
;;; its mapping spaces, its search parameters) costs the whole archive inflated to reach: over half
;;; a second each for the R4 core package, in every process that builds a site and in every worker
;;; of a build. So what a site reads of an archive is worked out once and kept in the cache
;;; directory (fhir/spec-package's `fhir-cache-directory`, under `site/`), keyed by the archive's
;;; path, size and time: an archive that changes is read again.
;;;
;;;   (kept-of archive "targets" (lambda () …))      the value, worked out once a machine
;;;   (package-file archive '("other/x" "package/other/x"))   a file's text, read from the archive
;;;   (kept-package-file archive "internals" names)  that text, kept

(require racket/contract racket/file file/untar file/gunzip
         (only-in file/sha1 sha1-bytes bytes->hex-string)
         (only-in fhir/spec-package fhir-cache-directory))

(provide (contract-out
          [kept-of (-> path-string? string? (-> any/c) any/c)]
          [package-file (-> path-string? (listof string?) (or/c string? #f))]
          [kept-package-file (-> path-string? string? (listof string?) (or/c string? #f))]))

;; kept-of : path string (-> X) -> X   something worked out from a package's archive, once a
;; machine: kept in the cache directory under the archive's path, size and time and what it is
;; (X is written and read back as Racket data; a cache that cannot be read or written is not used)
(define kept-format 1)
(define (kept-of file what work-out)
  (define key (format "~a|~a|~a|~a|~a" kept-format what (path->string (path->complete-path file))
                      (file-size file) (file-or-directory-modify-seconds file)))
  (hash-ref! kept-read key
             (lambda ()
               (define dir (build-path (fhir-cache-directory) "site"))
               (define kept (build-path dir (string-append (bytes->hex-string (sha1-bytes (string->bytes/utf-8 key))) "." what)))
               (define found
                 (with-handlers ([exn:fail? (lambda (x) #f)])
                   (and (file-exists? kept)
                        (let ([v (call-with-input-file kept read)])
                          (and (pair? v) (equal? (car v) key) v)))))
               (cond
                 [found (cdr found)]
                 [else
                  (define v (work-out))
                  (with-handlers ([exn:fail? void])
                    (make-directory* dir)
                    (define tmp (make-temporary-file "kept~a" #f dir))
                    (call-with-output-file tmp #:exists 'truncate/replace (lambda (o) (write (cons key v) o)))
                    (rename-file-or-directory tmp kept #t))
                  v]))))
(define kept-read (make-hash))            ; key -> X: read once a process

;; package-file : path (listof string) -> string|#f   the first of these files a package's archive holds
;; (an archive's end may be read short: what was found before it stands)
(define (package-file pkg names)
  (define found #f)
  (with-handlers ([exn:fail? (lambda (_) (void))])
    (call-with-input-file pkg
      (lambda (in)
        (define-values (pin pout) (make-pipe))
        (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout)))
        (untar pin #:filter (lambda (path . _) (and (not found) (member (path->string path) names) #t))
               #:handle-entry (lambda (kind path content size attribs)
                                (when (eq? kind 'file) (set! found (bytes->string/utf-8 (read-bytes size content) #\?)))
                                '())))))
  found)

;; kept-package-file : path string (listof string) -> string|#f   such a file's text without a
;; byte-order mark, kept once a machine under the name `what`
(define (kept-package-file pkg what names)
  (kept-of pkg what
           (lambda ()
             (define text (package-file pkg names))
             (and text (regexp-replace #rx"^\uFEFF" text "")))))

(module+ test
  (require rackunit file/tar file/gzip racket/port)
  (define dir (make-temporary-file "kept~a" 'directory))
  (define cache (build-path dir "cache"))
  (make-directory* (build-path dir "package" "other"))
  (call-with-output-file (build-path dir "package" "other" "x.json") (lambda (o) (void (write-string "\uFEFF{\"a\": 1}" o))))
  (define tgz (build-path dir "p.tgz"))
  (parameterize ([current-directory dir])
    (define-values (in out) (make-pipe))
    (thread (lambda () (tar->output (list (build-path "package" "other" "x.json")) out) (close-output-port out)))
    (call-with-output-file tgz (lambda (o) (gzip-through-ports in o #f (current-seconds)))))
  ;; the cache directory is this test's own, for this test alone
  (current-environment-variables (environment-variables-copy (current-environment-variables)))
  (void (putenv "FHIR_CACHE_DIR" (path->string cache)))
  ;; a file of the archive, by any of its names; one it lacks
  (check-equal? (package-file tgz '("other/x.json" "package/other/x.json")) "\uFEFF{\"a\": 1}")
  (check-false (package-file tgz '("package/other/y.json")))
  ;; kept: worked out once, read back from the cache by a later asker (here: the table emptied)
  (define asked 0)
  (define (work) (set! asked (add1 asked)) '("a" (b . 2)))
  (check-equal? (kept-of tgz "thing" work) '("a" (b . 2)))
  (check-equal? (kept-of tgz "thing" work) '("a" (b . 2)))
  (hash-clear! kept-read)
  (check-equal? (kept-of tgz "thing" work) '("a" (b . 2)))
  (check-equal? asked 1)
  ;; another thing of the same archive is its own
  (check-equal? (kept-of tgz "other" (lambda () 7)) 7)
  ;; a file's text, its byte-order mark gone; a file the archive lacks is #f, kept as that
  (check-equal? (kept-package-file tgz "x" '("package/other/x.json")) "{\"a\": 1}")
  (check-false (kept-package-file tgz "y" '("package/other/y.json")))
  ;; a changed archive is read again
  (hash-clear! kept-read)
  (file-or-directory-modify-seconds tgz (+ 10 (file-or-directory-modify-seconds tgz)))
  (check-equal? (kept-of tgz "thing" work) '("a" (b . 2)))
  (check-equal? asked 2)
  ;; a file after an entry whose size is a whole number of blocks (VSAC's other/.index.db before
  ;; its package.json): found (a reader that leaves such an entry unread misreads the next header)
  (call-with-output-file (build-path dir "package" "other" "x.db") (lambda (o) (void (write-bytes (make-bytes 12288 65) o))))
  (call-with-output-file (build-path dir "package" "package.json") (lambda (o) (void (write-string "{\"name\": \"p\"}" o))))
  (define tgz2 (build-path dir "q.tgz"))
  (parameterize ([current-directory dir])
    (define-values (in out) (make-pipe))
    (thread (lambda () (tar->output (list (build-path "package" "other" "x.db") (build-path "package" "package.json")) out)
              (close-output-port out)))
    (call-with-output-file tgz2 (lambda (o) (gzip-through-ports in o #f (current-seconds)))))
  (check-equal? (package-file tgz2 '("package/package.json")) "{\"name\": \"p\"}")
  (delete-directory/files dir))
