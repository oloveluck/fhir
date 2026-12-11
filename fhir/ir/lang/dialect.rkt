#lang racket/base

;;; ir/lang/dialect.rkt — what `#lang fhir/ir <dialect>` asks of a language (docs/core-ir.md 3.6).
;;;
;;; A file in the IR's text names its DIALECT on the `#lang` line: the language whose catalogue,
;;; truth rule, verifier and back ends the program is held to and run by. The foundation knows no
;;; language, so a dialect is found BY NAME: a module of the language's own collection, loaded when a
;;; file names it (`dialect-named`), which provides `dialect`, an IrDialect.
;;;
;;; An IrDialect is (ir-dialect name forms default-release prepare! verify ready backends run):
;;;   name     : Symbol                     as the `#lang` line names it (fhirpath, sof, fml …)
;;;   forms    : (listof Symbol)            the program forms it takes ('expr-program …)
;;;   prepare! : (Release|#f -> Void)       what verifying and running need loaded: the release's
;;;                                         types (Release a symbol, 'R4 …; #f: the dialect's own
;;;                                         choice), the language's catalogue and back ends
;;;   verify   : (Program -> (listof Problem))   everything the language asks of a program AS
;;;                                         WRITTEN (fhir/ir/check's Problems: a slot written is
;;;                                         checked, a slot left out is not asked for)
;;;   ready    : (Program -> Program)       the program as it runs (its slots given: ir/address)
;;;   backends : (listof Symbol)            the back ends a file may name, the default first
;;;   run      : (Program Symbol JSON -> JSON) | #f   the program run on a back end over input given
;;;                                         as JSON (a resource, a Bundle, a list of resources), its
;;;                                         answer as JSON; #f when the language's programs cannot be
;;;                                         run from their text alone
;;; Where a language keeps its dialect: `dialect-module` (a table, then `<name>/ir/dialect`).

(require racket/contract)

(provide (struct-out ir-dialect)
         (contract-out
          [dialect-module (-> symbol? module-path?)]
          [dialect-named  (-> symbol? ir-dialect?)]
          [known-dialects (listof symbol?)]))

(struct ir-dialect (name forms default-release prepare! verify ready backends run))

;; dialect-table : the dialects of the family, by the name a `#lang` line gives
(define dialect-table
  '((fhirpath . fhirpath/ir/dialect)
    (sof . sql-on-fhir/ir/dialect)
    (fml . fml/ir/dialect)
    (cql . cql/ir/dialect)))
(define known-dialects (map car dialect-table))

;; dialect-module : Symbol -> ModulePath   the module that provides a dialect's `dialect`
(define (dialect-module name)
  (cond [(assq name dialect-table) => cdr]
        [else (string->symbol (format "~a/ir/dialect" name))]))

;; dialect-named : Symbol -> IrDialect   loaded; a name no installed language answers is a user error
;; naming the dialects there are
(define (dialect-named name)
  (define m (dialect-module name))
  (define d (with-handlers ([exn:fail:filesystem? (lambda (_) #f)]
                            [exn:fail:syntax? (lambda (_) #f)]
                            [(lambda (e) (and (exn:fail? e) (regexp-match? #rx"(cannot open|not found|no such)" (exn-message e))))
                             (lambda (_) #f)])
              (dynamic-require m 'dialect (lambda () #f))))
  (unless (ir-dialect? d)
    (raise-user-error 'fhir/ir "no dialect `~a` is installed (the module ~a provides none); the family's are ~a"
                      name m known-dialects))
  d)

(module+ test
  (require rackunit)
  (check-equal? (dialect-module 'fhirpath) 'fhirpath/ir/dialect)
  (check-equal? (dialect-module 'mine) 'mine/ir/dialect)
  (check-exn #rx"no dialect `nonesuch` is installed" (lambda () (dialect-named 'nonesuch))))
