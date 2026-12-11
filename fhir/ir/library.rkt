#lang racket/base

;;; ir/library.rkt — a library-program's fields (docs/core-ir.md 3.3, phase 6): what a CQL library is
;;; once it is to be RUN. CQL lowers into it (cql/ir/lower.rkt).
;;;
;;; ir/ast declares the form `(library-program Defs Functions Params)`; this module says what its
;;; fields hold, and verifies them (errors as values, as ir/check: `verify-library` answers Problems
;;; and raises nothing). A library is named definitions evaluated per SUBJECT (each at most once:
;;; the language's runtime keeps a definition's value for the subject it was asked for), functions
;;; by overload, and parameters with their defaults. How a library is LINKED (its includes, the
;;; parameters an evaluation gives, its terminology) and how a call picks its overload are the
;;; language's runtime's: each body is an IR Expr, and what it reads of the library (a definition by
;;; name, a function call, a parameter, a term, a retrieve) is a catalogue operation of the language.
;;;
;;;   Defs      : (listof LibDef)
;;;   Functions : (listof LibFunction)   overloads of one name in declaration order
;;;   Params    : (listof LibParam)
;;; A LibDef is (lib-def Name Expr): Name a String, Expr an Expr of ir/ast over no bound name.
;;; A LibFunction is (lib-function Name Operands Body): Name a String; Operands (listof String), the
;;;   names its body reads its arguments by (through the language's operations: a call binds them in
;;;   the language's environment, not in the IR's frames); Body an Expr over no bound name, or
;;;   'external (a function the library declares and does not define: an error when called).
;;; A LibParam is (lib-param Name Default): Name a String; Default an Expr, or #f (none).
;;; Every Expr is verified as the body of an `(expr-program '() 'Any Expr)` by ir/check's `verify`,
;;; with what the caller asks (the language's dialect, a back end, addressed slots).

(require racket/contract racket/match racket/list
         "ast.rkt" (only-in "check.rkt" problem problem? problem-where problem-message verify dialect?))

(provide (struct-out lib-def) (struct-out lib-function) (struct-out lib-param)
         (contract-out
          [verify-library (->* (any/c) (#:dialect (or/c #f dialect?) #:backend (or/c #f symbol?)
                                        #:addressed? boolean?)
                               (listof problem?))]
          [library-exprs  (-> library-program? (listof any/c))]))

(struct lib-def      (name expr)              #:prefab)
(struct lib-function (name operands body)     #:prefab)
(struct lib-param    (name default)           #:prefab)

;; library-exprs : LibraryProgram -> (listof Expr)   every body of the program, in its fields' order
(define (library-exprs p)
  (match p
    [(library-program defs fns params)
     (append (map lib-def-expr defs)
             (for/list ([f (in-list fns)] #:unless (eq? (lib-function-body f) 'external)) (lib-function-body f))
             (filter values (map lib-param-default params)))]))

;; verify-library : Any [#:dialect Dialect] [#:backend Symbol] [#:addressed? Boolean] -> (listof Problem)
;; a library-program whose fields are lists of their structs, named by strings, every body an Expr
;; that verifies
(define (verify-library p #:dialect [d #f] #:backend [b #f] #:addressed? [addressed? #f])
  (define (body-problems x where)
    (for/list ([pr (in-list (verify (expr-program '() 'Any x) #:dialect d #:backend b #:addressed? addressed?))])
      (problem (append where (drop-expr (problem-where pr))) (problem-message pr))))
  (define (one where msg) (list (problem where msg)))
  (match p
    [(library-program defs fns params)
     (append
      (if (and (list? defs) (andmap lib-def? defs))
          (append* (for/list ([d (in-list defs)] [i (in-naturals)])
                     (append (if (string? (lib-def-name d)) '() (one (list 'defs i 'name) "a definition is named by a string"))
                             (body-problems (lib-def-expr d) (list 'defs i 'expr)))))
          (one '(defs) "the defs are a list of lib-def"))
      (if (and (list? fns) (andmap lib-function? fns))
          (append* (for/list ([f (in-list fns)] [i (in-naturals)])
                     (match f
                       [(lib-function name ops body)
                        (append (if (string? name) '() (one (list 'functions i 'name) "a function is named by a string"))
                                (if (and (list? ops) (andmap string? ops)) '() (one (list 'functions i 'operands) "operands are named by strings"))
                                (if (eq? body 'external) '() (body-problems body (list 'functions i 'body))))])))
          (one '(functions) "the functions are a list of lib-function"))
      (if (and (list? params) (andmap lib-param? params))
          (append* (for/list ([q (in-list params)] [i (in-naturals)])
                     (append (if (string? (lib-param-name q)) '() (one (list 'params i 'name) "a parameter is named by a string"))
                             (if (lib-param-default q) (body-problems (lib-param-default q) (list 'params i 'default)) '()))))
          (one '(params) "the params are a list of lib-param")))]
    [_ (one '() (format "~s is no library-program" p))]))

;; drop-expr : Where -> Where   a body's problem's place without the wrapping program's `expr`
(define (drop-expr where) (if (and (pair? where) (eq? (car where) 'expr)) (cdr where) where))

(module+ test
  (require rackunit (only-in "catalogue.rkt" make-op-entry register-op-entry!))
  (register-op-entry! (make-op-entry 'library-test.add #:min 2 #:max 2 #:owner 'tests))
  (define (lit v) (ir-lit v 'Any #f))
  (define good (library-program (list (lib-def "A" (ir-call 'library-test.add (list (lit 1) (lit 2)) #f)))
                                (list (lib-function "F" '("x") (lit 1)) (lib-function "G" '() 'external))
                                (list (lib-param "P" #f) (lib-param "Q" (lit 3)))))
  (check-equal? (verify-library good) '())
  (check-equal? (length (library-exprs good)) 3)
  ;; a body's problem is placed under the definition it is in
  (define bad (library-program (list (lib-def "A" (ir-var 'x #f #f))) '() '()))
  (check-equal? (map problem-where (verify-library bad)) '((defs 0 expr)))
  (check-equal? (length (verify-library (library-program (list (lib-def 'A (lit 1))) '() '()))) 1)
  (check-equal? (length (verify-library (library-program '() (list (lib-function "F" '(x) 'external)) '()))) 1)
  (check-equal? (length (verify-library 'nothing)) 1)
  ;; it is literal data
  (check-equal? (read (open-input-string (format "~s" good))) good))
