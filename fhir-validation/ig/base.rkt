#lang racket/base

;;; base.rkt — the module language of `#lang fhir/ig <guide>`: Racket, with the guide's words.
;;;
;;; Every resource profile of the guide (by its id and by its name) and every resource type of its
;;; FHIR version is a form:
;;;
;;;   #lang fhir/ig hl7.fhir.us.core
;;;   (us-core-blood-pressure
;;;     (status final)
;;;     (subject (reference "Patient/ann"))
;;;     (effectiveDateTime "2026-01-05")
;;;     (systolic (valueQuantity (value 120) (unit "mmHg")))
;;;     (diastolic (valueQuantity (value 80) (unit "mmHg"))))
;;;
;;; A form is an expression whose value is the resource as FHIR JSON (fhir/ig/build says what a
;;; form means). One whose values are all written is built and held to the guide's profile when
;;; the module is COMPILED — a mistake is a syntax error at the piece that made it — and the built
;;; module holds the resource as a literal. One with computed values (,expression) is built and
;;; validated when it runs. The module provides `resources` — the value of each expression at its
;;; top level that is a resource or a list of resources, in order — and prints them as FHIR JSON
;;; when it is run.
;;;
;;; This module requires racket/base alone at phase 1: the guide's reader, the builder and the
;;; validator are loaded while a module is compiled, by name (fhir/ig/private/words), so a program
;;; that requires a built module loads none of them (fhir/lang/kept).

(require (for-syntax racket/base "private/words.rkt")
         "runtime.rkt")

(provide (except-out (all-from-out racket/base) #%module-begin)
         (rename-out [ig-module-begin #%module-begin]))

(begin-for-syntax
  ;; head : syntax -> symbol | #f   the word a top-level form begins with
  (define (head form)
    (define ps (syntax->list form))
    (and ps (pair? ps) (identifier? (car ps)) (syntax-e (car ps))))
  ;; the forms that define or declare at a module's top level (any other is an expression)
  (define declaring
    '(define define-values define-syntax define-syntaxes define-syntax-rule define-for-syntax begin-for-syntax
       struct define-struct require provide module module+ module* #%require #%provide #%declare))
  ;; defined : syntax -> (listof symbol)   the names a top-level form defines itself
  (define (defined form)
    (define ps (syntax->list form))
    (cond [(and ps (>= (length ps) 2) (memq (head form) '(define define-syntax)))
           (let loop ([target (cadr ps)])
             (cond [(identifier? target) (list (syntax-e target))]
                   [(syntax->list target) => (lambda (inner) (if (pair? inner) (loop (car inner)) '()))]
                   [(pair? (syntax-e target)) (loop (car (syntax-e target)))]
                   [else '()]))]
          [(and ps (>= (length ps) 2) (eq? (head form) 'define-values))
           (map syntax-e (or (syntax->list (cadr ps)) '()))]
          [else '()])))

(define-syntax (ig-module-begin stx)
  (syntax-case stx ()
    [(_ spec form ...)
     (string? (syntax-e #'spec))
     (let* ([source (syntax-source #'spec)]
            [dir (and (path? source) (let-values ([(base _name _dir?) (split-path source)]) (and (path? base) (path->string base))))]
            [name (syntax-e #'spec)]
            [forms (syntax->list #'(form ...))]
            [own (apply append (map defined forms))]
            ;; a name the module defines itself is the module's
            [guide (module-words name dir #'spec)]
            [version (car guide)]
            [words (filter (lambda (w) (not (memq w own))) (cdr guide))]
            [ids (map (lambda (w) (datum->syntax stx w)) words)]
            ;; a top-level form that defines or declares nothing is an expression, and its value —
            ;; a resource, or a list of them — is one of the module's resources
            [body (for/list ([f (in-list forms)])
                    (if (memq (head f) declaring)
                        (cons #f f)
                        (let ([r (car (generate-temporaries '(resources)))]) (cons r #`(define #,r (top-level-value #,f))))))])
       #`(#%module-begin
          #,@(for/list ([id (in-list ids)])
               #`(define-syntax #,id (word-transformer '#,name '#,dir)))
          #,@(map cdr body)
          (define resources (append #,@(filter values (map car body))))
          (provide resources)
          (module+ main (print-resources resources '#,version))))]
    [(_ . _)
     (raise-syntax-error 'fhir/ig "a module in a guide's language begins `#lang fhir/ig <guide>`: the guide's package name, its file or its folder" stx)]))
