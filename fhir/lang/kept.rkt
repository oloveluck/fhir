#lang racket/base

;;; kept.rkt — a `#lang` module that keeps what its build computed: the rule every language's
;;; module follows, and the two forms they share.
;;;
;;; A file in one of the languages is a Racket module (`#lang cql`, `fsh`, `fml`, `vcl`). Building
;;; it (`raco make`, or the first `racket file`) does the language's work once — parse, check,
;;; translate or compile — and the compiled module KEEPS the result as data. Loading it does none
;;; of that work and loads none of the language's parser or compiler. Four rules make it so:
;;;
;;;   1. The READER does the build's work (`<lang>/lang/reader.rkt`) and hands the module language
;;;      ONE form holding the results. A reader is loaded only by a build. A module language
;;;      (`<lang>/base.rkt`) is loaded by every program that requires a built module, and a module
;;;      it requires `for-syntax` is declared in that program too: so it requires no parser and no
;;;      compiler at any phase.
;;;   2. The module language quotes what the form holds. What cannot be quoted as it stands is
;;;      carried as bytes (racket/fasl) or as data that rebuilds it (fml/located: places a parser
;;;      keeps beside an AST, by its nodes' identity).
;;;   3. What the build read besides the file is registered with the compilation manager when the
;;;      form is expanded (`register-external-file`): an included library, a configuration, a
;;;      dependency package. `raco make` builds the module again when one changes. The language's
;;;      own code is a dependency by `require`, as for any module.
;;;   4. What only some programs ask of a module is made when first asked: a value by
;;;      `define-forced`, a library by `lazy-require`.
;;;
;;; A result that depends on more than a build can name is not kept, and the module computes it
;;; when it is loaded (fsh/module: a file that needs what another module defines).
;;;
;;; The same rule serves an engine's OWN sources in a language: cql/bundled translates the CQL
;;; libraries the engine ships (FHIRHelpers) while the engine itself is built — a macro that loads
;;; the parser and the translator only while it expands — so the repository stores their source
;;; alone and no process that runs CQL parses or translates them.
;;;
;;; A language's test BUILDS a module and looks at what loading it declared: the `testing`
;;; submodule. (No test built a `#lang vcl` module until 2026-11-29, and a slip in its module
;;; language passed the whole suite.)

(require (for-syntax racket/base) racket/promise)

(provide define-forced define-reader-form)

;; (define-forced name expr): `name` is the value of `expr`, computed the first time the name is
;; used and kept — a value of a module that only some of its users ask for
(define-syntax-rule (define-forced name expr)
  (begin
    (define made (delay expr))
    (define-syntax name
      (lambda (stx)
        (syntax-case stx ()
          [id (identifier? #'id) #'(force made)]
          [(id . args) #'((force made) . args)])))))

;; (define-reader-form name language): `name` is the form a language's reader writes as a module's
;; whole body. Its module language reads it there; anywhere else it is a mistake, said so
(define-syntax-rule (define-reader-form name language)
  (define-syntax (name stx)
    (raise-syntax-error
     #f (format "the body of a `#lang ~a` module, as its reader writes it: not an expression" language) stx)))

;; ---- for a language's test ---------------------------------------------------------------------
(module+ testing
  (require compiler/cm compiler/compilation-path)
  (provide build! in-new-namespace declared? external-dependencies)

  ;; build! : path -> void   the module built if it needs to be, as `raco make` decides
  (define (build! file) (in-new-namespace (lambda () (managed-compile-zo file))))

  ;; in-new-namespace : (-> a) -> a   the thunk in a namespace that has loaded nothing: what a
  ;; program requiring only this would load
  (define (in-new-namespace thunk)
    (parameterize ([current-namespace (make-base-empty-namespace)]) (thunk)))

  ;; declared? : string -> boolean   has the current namespace loaded this module of a collection
  ;; ("cql/compile.rkt")?
  (define (declared? collection-module) (module-declared? `(lib ,collection-module) #f))

  ;; external-dependencies : path -> (listof string)   the files a built module's build registered,
  ;; each as its dependency file writes it (a path's bytes, or the collection it is found in)
  (define (external-dependencies file)
    (define-values (dir name) (get-compilation-dir+name file))
    (define dep (call-with-input-file (build-path dir (path-add-extension name #".dep")) read))
    (for/list ([d (in-list (cdddr dep))] #:when (and (pair? d) (eq? (car d) 'ext)))
      (format "~s" (cdr d)))))

(module+ test
  (require rackunit racket/file (submod ".." testing))
  ;; a forced value is made once, when first used, and is the value wherever the name stands
  (define made 0)
  (define-forced table (begin (set! made (add1 made)) (list 1 2 3)))
  (check-equal? made 0)
  (check-equal? (car table) 1)
  (check-equal? (length table) 3)
  (check-equal? made 1)
  (define-forced add (lambda (a b) (+ a b)))
  (check-equal? (add 1 2) 3)
  ;; a reader's form used as an expression is a syntax error that names the language
  (define-reader-form demo-module-form "demo")
  (check-exn #rx"#lang demo" (lambda () (expand #'(demo-module-form 1 2))))
  ;; the testing helpers, on a module of racket/base that registers a file it read
  (define dir (make-temporary-directory "kept-~a"))
  (define data (build-path dir "data.txt"))
  (define mod (build-path dir "m.rkt"))
  (display-to-file "x" data)
  (display-to-file
   (string-append "#lang racket/base\n(require (for-syntax racket/base compiler/cm-accomplice))\n"
                  "(define-syntax (read-it stx) (register-external-file (string->path \""
                  (path->string data) "\")) #''read)\n(provide v)\n(define v (read-it))\n")
   mod)
  (build! mod)
  (check-true (ormap (lambda (d) (regexp-match? #rx"data[.]txt" d)) (external-dependencies mod)))
  (check-equal? (in-new-namespace (lambda () (list (dynamic-require mod 'v) (declared? "racket/list.rkt"))))
                (list 'read #f))
  (delete-directory/files dir))
