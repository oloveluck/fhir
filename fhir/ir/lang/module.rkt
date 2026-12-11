#lang racket/base

;;; module.rkt — the module language of `#lang fhir/ir <dialect>` (docs/core-ir.md 3.6).
;;;
;;; The reader (fhir/ir/lang/reader) read and verified the program when the module was BUILT and
;;; hands over (ir-module-form Dialect Unit). The built module holds the unit as a literal: loading
;;; it reads and verifies nothing, and neither the reader nor the dialect's language is loaded (this
;;; module requires neither, at any phase: fhir/lang/kept's rule). The dialect's module is registered
;;; as what the build depended on, so `raco make` builds the file again when the language changes.
;;; The module provides:
;;;   program  the IR program (fhir/ir/ast's prefab structs)
;;;   unit     the ir-unit: the IR's version, the FHIR release, the program
;;;   release  the release named, or #f
;;;   dialect  the dialect's name
;;; `main` (racket file.ir [--backend b] [input.json]) runs the program over a JSON resource or
;;; Bundle on a back end of its dialect and prints the answer as JSON; with no input it prints the
;;; program's canonical text (fhir/ir/lang/run).

(require (for-syntax racket/base syntax/parse compiler/cm-accomplice
                     (only-in fhir/ir/lang/dialect dialect-module))
         (only-in fhir/lang/kept define-reader-form))

(provide (except-out (all-from-out racket/base) #%module-begin)
         (rename-out [ir-module-begin #%module-begin])
         ir-module-form)

;; the reader's form means something only as a module's whole body
(define-reader-form ir-module-form "fhir/ir")

;; registered! : Symbol -> Void   the dialect's module as a dependency of the build (when installed)
(begin-for-syntax
  (define (registered! name)
    (with-handlers ([exn:fail? void])
      (define p (resolved-module-path-name
                 (module-path-index-resolve (module-path-index-join (dialect-module name) #f))))
      (when (path? p) (register-external-module p)))))

(define-syntax (ir-module-begin stx)
  (syntax-parse stx
    [(_ ((~datum ir-module-form) name:id kept-unit))
     (registered! (syntax-e #'name))
     #'(#%module-begin
        (define unit 'kept-unit)
        (define program (vector-ref (struct->vector unit) 3))
        (define release (vector-ref (struct->vector unit) 2))
        (define dialect 'name)
        (provide program unit release dialect)
        (module+ main
          ((dynamic-require 'fhir/ir/lang/run 'run-main) 'name unit)))]))
