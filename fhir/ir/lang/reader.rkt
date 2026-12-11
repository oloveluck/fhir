#lang s-exp syntax/module-reader

;;; reader.rkt — the `#lang fhir/ir <dialect>` reader (docs/core-ir.md 3.6).
;;;
;;; A file is ONE IR program in the IR's complete text (fhir/ir/print's grammar): an `(ir-unit
;;; Version Release Program)`, or a bare Program (the IR's version, the dialect's release). The rest
;;; of the `#lang` line names the dialect (fhir/ir/lang/dialect: fhirpath, sof, fml, cql …). The
;;; reader does the build's work (fhir/lang/kept's rule): the text read (fhir/ir/read: a part that
;;; is no IR is refused where it stands), the unit's version held to this IR's, the program
;;; VERIFIED as its dialect asks (fhir/ir/check's `verify` with the language's truth rule, its back
;;; end's operations and FHIR's step check) — the first problem a build error at the node's line
;;; and column, through the reader's places — and it hands the module language one form,
;;; (ir-module-form Dialect Unit), which the module keeps as a literal.

fhir/ir/lang/module

#:read        ir-read
#:read-syntax ir-read-syntax
#:whole-body-readers? #t

(require (only-in racket/string string-trim)
         (only-in fhir/ir/ast ir-unit ir-unit? ir-unit-version ir-unit-release ir-unit-program ir-version program?)
         (only-in fhir/ir/read read-ir place-of)
         (only-in fhir/ir/check problem-where problem-message)
         (only-in fhir/ir/lang/dialect dialect-named ir-dialect-forms ir-dialect-default-release
                  ir-dialect-prepare! ir-dialect-verify)
         (only-in fhir/diagnostic diagnostic loc raise-diagnostic))

;; dialect-line : Input-Port Any -> (values Symbol srcloc)   the rest of the `#lang` line
(define (dialect-line in src)
  (define-values (line col pos) (port-next-location in))
  (define text (string-trim (let ([l (read-line in 'any)]) (if (eof-object? l) "" l))))
  (define where (srcloc src line col pos (string-length text)))
  (when (string=? text "")
    (refuse where "name the dialect the program is written in: #lang fhir/ir fhirpath (or sof, fml, cql)"))
  (values (string->symbol text) where))

;; refuse : srcloc String -> !   a build error at a place
(define (refuse s msg)
  (raise-diagnostic
   (diagnostic 'ir 'compile 'error msg
               (and s (srcloc-line s)
                    (loc (let ([x (srcloc-source s)]) (if (path? x) (path->string x) x))
                         (srcloc-line s) (add1 (or (srcloc-column s) 0)) (srcloc-position s) (or (srcloc-span s) 0))))))

(define (ir-read-syntax src in)
  (port-count-lines! in)
  (define-values (name name-place) (dialect-line in src))
  (define d (dialect-named name))
  (define-values (x places) (read-ir in #:source src))
  (define whole (place-of places '()))
  (define u (if (ir-unit? x) x (ir-unit ir-version (ir-dialect-default-release d) x)))
  (unless (equal? (ir-unit-version u) ir-version)
    (refuse (or (place-of places '(unit version)) whole) (format "the program is of IR version ~s; this reader reads version ~a" (ir-unit-version u) ir-version)))
  (define p (ir-unit-program u))
  (unless (and (program? p) (memq (prefab-struct-key p) (ir-dialect-forms d)))
    (refuse whole (format "the dialect ~a takes ~a, not ~a" name (ir-dialect-forms d) (if (program? p) (prefab-struct-key p) p))))
  ((ir-dialect-prepare! d) (ir-unit-release u))
  (define problems ((ir-dialect-verify d) p))
  (unless (null? problems)
    (define pr (car problems))
    (refuse (or (place-of places (problem-where pr)) whole)
            (format "~a~a" (problem-message pr)
                    (if (null? (cdr problems)) "" (format " (and ~a more problem~a)" (length (cdr problems)) (if (null? (cddr problems)) "" "s"))))))
  (list (datum->syntax #f (list 'ir-module-form name u))))

(define (ir-read in) (map syntax->datum (ir-read-syntax #f in)))
