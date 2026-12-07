#lang racket/base

;;; expand.rkt — the build's work for a `#lang fhir/ig` module, loaded only while one is compiled
;;; (fhir/ig/private/words asks for it by name).
;;;
;;; A form whose values are all written is built and held to the guide here: a word the guide
;;; lacks, a value of the wrong kind, a code outside its value set, a broken rule of the profile is
;;; a syntax error at the piece that wrote it, and the module keeps the resource as a literal. A
;;; form with computed values (,expression) has its words checked here and is built when it runs.

(require racket/list racket/string
         (for-template racket/base "runtime.rkt")
         compiler/cm-accomplice
         (only-in fhir/diagnostic diagnostic loc raise-diagnostic)
         (only-in fhir/release release-version)
         "guide.rkt" "build.rkt")

(provide module-words expand-form)

;; guide-at : string directory|#f syntax -> Guide   the guide a module names; one that cannot be
;; opened is an error at its name
(define (guide-at spec dir at)
  (with-handlers ([exn:fail:guide? (lambda (e) (raise-findings (list (finding "error" (exn-message e) at)) at))])
    (open-guide spec #:relative-to dir)))

;; module-words : string directory|#f syntax -> (cons string (listof symbol))   the guide's FHIR
;; version and its words; its files are registered as what the module is built from
(define (module-words spec dir at)
  (define g (guide-at spec dir at))
  (for ([f (in-list (guide-sources g))]) (register-external-file (path->complete-path f)))
  (cons (release-version (guide-release g)) (guide-words g)))

;; escape? : syntax -> boolean   ,expression
(define (escape? stx)
  (define ps (syntax->list stx))
  (and ps (= (length ps) 2) (eq? (syntax-e (car ps)) 'unquote)))

;; open? : syntax -> boolean   does the form compute a value
(define (open? stx)
  (or (escape? stx)
      (let ([ps (syntax->list stx)]) (and ps (ormap open? ps)))))

;; as-data : syntax -> syntax   an expression whose value is the form as data, each ,expression
;; standing as (unquote <Given>) with its value
(define (as-data stx)
  (cond [(escape? stx) #`(list 'unquote (given #,(cadr (syntax->list stx))))]
        [(syntax->list stx) => (lambda (ps) #`(list #,@(map as-data ps)))]
        [else #`(quote #,stx)]))

;; placed : syntax -> string   file:line:column of a piece (the column from 1, as the family's
;; diagnostics count)
(define (placed stx)
  (define src (syntax-source stx))
  (format "~a:~a:~a" (cond [(path? src) (let-values ([(_base name _dir) (split-path src)]) (path->string name))] [src (format "~a" src)] [else "?"])
          (or (syntax-line stx) "?") (if (syntax-column stx) (add1 (syntax-column stx)) "?")))

;; raise-findings : (listof Finding) syntax -> void   every error of a form, as one positioned
;; error at the first (the family's: its line and a caret; the others listed with their places);
;; warnings are printed
(define (raise-findings findings form)
  (define (piece f) (let ([p (finding-piece f)]) (if (syntax? p) p form)))
  (define-values (errors warnings) (partition (lambda (f) (member (finding-severity f) '("error" "fatal"))) findings))
  (for ([w (in-list warnings)] #:when (equal? (finding-severity w) "warning"))
    (eprintf "~a: warning: ~a\n" (placed (piece w)) (finding-message w)))
  (when (pair? errors)
    (define at (piece (car errors)))
    (define src (syntax-source at))
    (raise-diagnostic
     (diagnostic 'fhir/ig 'build 'error
                 (string-append (finding-message (car errors))
                                (apply string-append
                                       (for/list ([e (in-list (cdr errors))])
                                         (format "\n  ~a: ~a" (placed (piece e)) (finding-message e)))))
                 (loc (if (path? src) (path->string src) src) (syntax-line at)
                      (and (syntax-column at) (add1 (syntax-column at))) (syntax-position at) (syntax-span at))))))

;; expand-form : string directory|#f syntax -> syntax
(define (expand-form spec dir stx)
  (unless (syntax->list stx)
    (raise-findings (list (finding "error" "a word of the guide begins a form: (word (element value …) …)" stx)) stx))
  (define g (guide-at spec dir stx))
  (cond
    [(open? stx)
     ;; its words and written values checked now; built when it runs
     (define b (guide-build g stx))
     (raise-findings (for/list ([p (in-list (built-problems b))]) (finding "error" (problem-message p) (problem-piece p))) stx)
     #`(build-open '#,spec '#,(and dir (if (path? dir) (path->string dir) dir)) #,(as-data stx) '#,(placed stx))]
    [else
     (define-values (json findings) (guide-findings g stx))
     (raise-findings findings stx)
     #`(quote #,json)]))
