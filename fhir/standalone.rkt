#lang racket/base

;;; standalone.rkt — a standalone build's directory of modules, finished:
;;;     racket -l- fhir/standalone --missing <collects-dir>   the modules it lacks, a line each
;;;     racket -l- fhir/standalone <collects-dir>             runtime files in, test submodules out
;;;
;;; build-tools.sh builds the tools with their modules as compiled files in one collects directory
;;; (`raco exe --collects-dest`), each loaded when it is first required; a module embedded in an
;;; executable is read when the process starts, wanted or not, and a tool embeds thousands. Three
;;; things `raco exe` does for the modules it embeds are left undone for the ones it copies:
;;;
;;; 0. MODULES NAMED AT RUN TIME. A module another names by a runtime module path (`lazy-require`,
;;;    `define-runtime-module-path-index`) is not always copied (the function server's `mcp` command
;;;    was not). `--missing` prints each such module the directory lacks, as `raco exe ++lib` takes
;;;    it; build-tools.sh adds them and asks again until there is none.
;;; 1. RUNTIME FILES. A module that declares a runtime path (`define-runtime-path`: a guide, a data
;;;    model, a bundled library) looks for the file beside ITSELF, in that directory, where there is
;;;    compiled code alone. For every module there:
;;;      a relative file or directory   -> copied from beside the module's source to beside its copy
;;;                                        (a directory without compiled code, module sources, tests)
;;;      a shared library (so "name" …) -> the files of that name in Racket's library directories,
;;;                                        into <collects>/../lib, where a built tool looks first (a
;;;                                        library only the system has is left to the system)
;;;    A module path is `raco exe`'s own business (it copies the module); an absolute path nobody's.
;;;    A relative path whose source is not there is an error.
;;; 2. TEST SUBMODULES. A copied module is the whole compiled file; its `test` submodules, which no
;;;    tool runs, are written out of it (an eighth of the directory).
;;; It prints what it did.

(require racket/file racket/list racket/path racket/string setup/dirs racket/runtime-path
         syntax/modcollapse (for-syntax racket/base))

;; module-of : path path -> ModulePath | #f   the module a compiled file under `collects` holds
;; (<collects>/a/b/compiled/c_rkt.zo is a/b/c)
(define (module-of collects zo)
  (define parts (map path->string (explode-path (find-relative-path collects zo))))
  (define file (last parts))
  (define m (regexp-match #rx"^(.*)_rkt[.]zo$" file))
  (and m (>= (length parts) 3) (equal? (list-ref parts (- (length parts) 2)) "compiled")
       (string->symbol (string-join (append (drop-right parts 2) (list (cadr m))) "/"))))

;; runtime-specs : ModulePath -> (listof Spec)   the module's runtime paths, as `raco exe` reads them
(define ns (make-base-namespace))
(define (runtime-specs mp)
  (with-handlers ([exn:fail? (lambda (_) '())])     ; a module that does not load declares none here
    (parameterize ([current-namespace ns])
      (define e (expand `(,#'module m racket/kernel (#%require (only ,mp) racket/runtime-path) (runtime-paths ,mp))))
      (define d (syntax->datum e))
      (cadr (last (cadddr d))))))

;; named-module : ModulePath Spec -> String | #f   the module a (module mp …) runtime spec of `from`
;; names, as a library path without its suffix (`fhir/mcp-cli`); #f for a spec that names none, or
;; names a module by a file path
(define (named-module from spec)
  (and (pair? spec) (eq? (car spec) 'module) (pair? (cdr spec))
       (let ([c (with-handlers ([exn:fail? (lambda (_) #f)])
                  (collapse-module-path (cadr spec) `(lib ,(string-append (symbol->string from) ".rkt"))))])
         (let loop ([c c])
           (cond [(and (pair? c) (eq? (car c) 'submod)) (loop (cadr c))]
                 [(and (pair? c) (eq? (car c) 'lib) (= (length c) 2) (regexp-match #rx"^(.*)[.]rkt$" (cadr c))) => cadr]
                 [else #f])))))

;; zo-of : path String -> path   where a library module's compiled file stands in a collects directory
(define (zo-of collects lib)
  (define parts (string-split lib "/"))
  (apply build-path collects (append (drop-right parts 1) (list "compiled" (string-append (last parts) "_rkt.zo")))))

;; missing-modules : path -> (listof String)   the modules the directory's modules name at run time
;; that it does not hold, in name order
(define (missing-modules collects)
  (sort (remove-duplicates
         (for*/list ([zo (in-directory collects)] #:when (regexp-match? #rx"_rkt[.]zo$" (path->string zo))
                     [mp (in-value (module-of collects zo))] #:when mp
                     [spec (in-list (runtime-specs mp))]
                     [lib (in-value (named-module mp spec))]
                     #:when (and lib (not (file-exists? (zo-of collects lib)))))
           lib))
        string<?))

;; source-of : ModulePath -> path   the module's source file, through the installed collections
(define (source-of mp) (resolved-module-path-name (module-path-index-resolve (module-path-index-join mp #f))))

;; copy-tree! : path path -> Natural   a file, or a directory's files but compiled code and module
;; sources; the number of files copied
(define (copy-tree! from to)
  (cond
    [(file-exists? from) (make-parent-directory* to) (copy-file from to #t) 1]
    [else
     (for/sum ([f (in-directory from (lambda (d) (not (member (path->string (file-name-from-path d)) '("compiled" "tests")))))]
               #:when (file-exists? f)
               #:unless (regexp-match? #rx"[.](rkt|scrbl|zo|dep)$" (path->string f)))
       (define dest (build-path to (find-relative-path (simple-form-path from) (simple-form-path f))))
       (make-parent-directory* dest)
       (copy-file f dest #t)
       1)]))

;; without-tests : CompiledModule -> CompiledModule   the module without its submodules named
;; `test`, at any depth
(define (without-tests c)
  (define (kept subs)
    (for/list ([s (in-list subs)]
               #:unless (eq? 'test (let ([n (module-compiled-name s)]) (if (pair? n) (last n) n))))
      (without-tests s)))
  (module-compiled-submodules (module-compiled-submodules c #t (kept (module-compiled-submodules c #t)))
                              #f (kept (module-compiled-submodules c #f))))

;; strip-tests! : path -> Integer   the compiled file written again without its test submodules; the
;; bytes that saved (0 for a file that holds no module)
(define (strip-tests! zo)
  (define c (parameterize ([read-accept-compiled #t]) (call-with-input-file zo read)))
  (cond [(compiled-module-expression? c)
         (define before (file-size zo))
         (call-with-output-file zo #:exists 'truncate (lambda (o) (write (without-tests c) o)))
         (- before (file-size zo))]
        [else 0]))

;; copy-library! : String path [(listof path)] -> (listof path)   the shared library's files in
;; Racket's library directories, copied into `lib`. The directories are searched in Racket's order
;; (the user's first: release/build-sqlite.sh puts a newer SQLite there than the one a Racket
;; distribution carries), and the first file of a name is the one kept.
(define (copy-library! name lib [dirs (get-lib-search-dirs)])
  (for*/list ([dir (in-list dirs)] #:when (directory-exists? dir)
              [f (in-list (directory-list dir))]
              #:when (regexp-match? (regexp (string-append "^" (regexp-quote name) "[.]")) (path->string f))
              #:unless (file-exists? (build-path lib f)))
    (make-directory* lib)
    (copy-file (build-path dir f) (build-path lib f))
    (build-path lib f)))

(module+ main
  (define args (vector->list (current-command-line-arguments)))
  (when (and (pair? args) (equal? (car args) "--missing"))
    (for-each displayln (missing-modules (simple-form-path (cadr args))))
    (exit 0))
  (define collects (simple-form-path (car args)))
  (define lib (simple-form-path (build-path collects 'up "lib")))
  (define files 0)
  (define libraries '())
  (for ([zo (in-directory collects)] #:when (regexp-match? #rx"_rkt[.]zo$" (path->string zo)))
    (define mp (module-of collects zo))
    (when mp
      (for ([spec (in-list (runtime-specs mp))])
        (cond
          [(and (string? spec) (relative-path? spec))
           (define from (simplify-path (build-path (path-only (source-of mp)) spec)))
           (define to (simplify-path (build-path (path-only (path-only zo)) 'up spec)))
           (unless (or (file-exists? from) (directory-exists? from))
             (raise-user-error 'runtime-files "~a declares the runtime path ~s, and ~a is not there" mp spec from))
           (set! files (+ files (copy-tree! from to)))]
          [(and (pair? spec) (eq? (car spec) 'so) (string? (cadr spec)))
           (unless (member (cadr spec) libraries)
             (set! libraries (cons (cadr spec) libraries))
             (for ([f (in-list (copy-library! (cadr spec) lib))]) (printf "library: ~a\n" f)))]
          [else (void)]))))
  (printf "runtime files: ~a beside the modules of ~a\n" files collects)
  ;; after the runtime paths are read: reading them loads the installed modules, never these files
  (define saved
    (for/sum ([zo (in-directory collects)] #:when (regexp-match? #rx"_rkt[.]zo$" (path->string zo)))
      (strip-tests! zo)))
  (printf "test submodules: ~a MB written out of the modules\n" (quotient saved 1000000)))

(module+ test
  (require rackunit)
  (check-equal? (module-of (string->path "/d/collects") (string->path "/d/collects/cql/model/compiled/modelinfo_rkt.zo"))
                'cql/model/modelinfo)
  (check-equal? (module-of (string->path "/d/collects") (string->path "/d/collects/cql/compiled/cli_rkt.zo")) 'cql/cli)
  (check-false (module-of (string->path "/d/collects") (string->path "/d/collects/cql/cli_rkt.zo")))
  ;; a module's specs are what it declares
  (check-equal? (runtime-specs 'racket/list) '())
  ;; a module named at run time, as raco exe takes it
  (check-equal? (named-module 'fhir/api-cli '(module fhir/mcp-cli #f)) "fhir/mcp-cli")
  (check-equal? (named-module 'fhir/terminology/service '(module "membership.rkt" #f)) "fhir/terminology/membership")
  (check-equal? (named-module 'fhir/conformance/validate '(module "ir/run.rkt" #f)) "fhir/conformance/ir/run")
  (check-equal? (named-module 'fhir/mcp/sql '(module 'db #f)) #f)
  (check-equal? (named-module 'fhir/mcp/sql '(module db #f)) "db/main")
  (check-false (named-module 'cql/workspace "guide.md"))
  (check-equal? (path->string (zo-of (string->path "/c") "fhir/mcp-cli")) "/c/fhir/compiled/mcp-cli_rkt.zo")
  (define tmp (make-temporary-file "runtime-files~a" 'directory))
  (make-directory* (build-path tmp "from" "compiled"))
  (for ([f '("a.md" "b.rkt" "compiled/b_rkt.zo")]) (call-with-output-file (build-path tmp "from" f) (lambda (o) (write 1 o))))
  (check-equal? (copy-tree! (build-path tmp "from") (build-path tmp "to")) 1)
  (check-true (file-exists? (build-path tmp "to" "a.md")))
  (check-false (file-exists? (build-path tmp "to" "b.rkt")))
  (check-equal? (copy-tree! (build-path tmp "from" "a.md") (build-path tmp "x" "a.md")) 1)
  ;; a library: the first directory's file of a name is kept, another library's files are left
  (for ([d '("user" "installation")] [text '("new" "old")])
    (make-directory* (build-path tmp d))
    (call-with-output-file (build-path tmp d "libq.so.0") (lambda (o) (write-string text o)))
    (call-with-output-file (build-path tmp d "libqq.so") (lambda (o) (write-string text o))))
  (check-equal? (map (lambda (p) (path->string (file-name-from-path p)))
                     (copy-library! "libq" (build-path tmp "lib") (list (build-path tmp "user") (build-path tmp "nowhere") (build-path tmp "installation"))))
                '("libq.so.0"))
  (check-equal? (file->string (build-path tmp "lib" "libq.so.0")) "new")
  ;; a module written again without its test submodule still declares, and its other submodules stay
  (define src (build-path tmp "m.rkt"))
  (call-with-output-file src
    (lambda (o) (void (write-string "#lang racket/base\n(provide x)\n(define x 1)\n(module+ test (displayln 'test))\n(module+ main (displayln 'main))\n" o))))
  (define zo (build-path tmp "m_rkt.zo"))
  (parameterize ([current-namespace (make-base-namespace)] [current-load-relative-directory tmp])
    (define code (compile (parameterize ([read-accept-reader #t]) (call-with-input-file src (lambda (i) (read-syntax src i))))))
    (call-with-output-file zo (lambda (o) (write code o))))
  (check-true (> (strip-tests! zo) 0))
  (define stripped (parameterize ([read-accept-compiled #t]) (call-with-input-file zo read)))
  (define left (for/list ([s (in-list (append (module-compiled-submodules stripped #t) (module-compiled-submodules stripped #f)))])
                 (last (module-compiled-name s))))
  (check-not-false (memq 'main left))
  (check-false (memq 'test left))
  (delete-directory/files tmp))
