#lang racket/base

;;; kernel/spec-driven.rkt — the check behind the repository's first rule (the root CLAUDE.md, "The
;;; rule: everything is spec driven"): a module of behaviour names what a specification publishes
;;; through the generated modules, and types no published url or code as text. This reads a
;;; module's SOURCE and answers what breaks the rule; a package's `tests/spec-driven-test.rkt`
;;; holds its behaviour modules to '().
;;;
;;; What is read: every string literal of the module outside its `module+` submodules (tests and
;;; mains are examples, not behaviour) and outside a `(code:<set> "…")` form (which the compiler
;;; has checked against the generated code set).
;;;   - A literal that begins like a canonical of FHIR's (`http://hl7.org/fhir/…`,
;;;     `http://terminology.hl7.org/…`) is a published url typed by hand.
;;;   - A literal that is a code of one of the code sets the module is held to is a published code
;;;     typed by hand.
;;;   - The code given to a function that makes an issue (`operation-error`, `note!`: by default)
;;;     is held the other way: it MUST be a code of the issue-type set given.
;;; A literal that coincides with a code and is something else (a datatype's name, an HTTP
;;; method of the wire, another specification's own word) is allowed BY NAME WITH ITS REASON: the
;;; list is the module's stated exceptions, and an exception that no longer occurs is itself a
;;; problem (the list does not rot).

(require racket/contract racket/list racket/string
         "code-set.rkt")

(provide (contract-out
          ;; module-literals : path -> (values plain issue)   the string literals of a module's
          ;; behaviour, and those given as an issue's code
          [module-literals (->* (path-string?) (#:issue-makers (listof symbol?)) (values (listof string?) (listof string?)))]
          ;; literal-problems : path #:code-sets #:issue-types #:allowed -> (listof string)
          ;;   allowed : (listof (cons literal reason))
          [literal-problems (->* (path-string? #:code-sets (listof code-set?))
                                 (#:issue-types (or/c code-set? #f) #:allowed (listof (cons/c string? string?))
                                  #:issue-makers (listof symbol?))
                                 (listof string?))]))

(define default-issue-makers '(operation-error note!))

(define (module-literals file #:issue-makers [makers default-issue-makers])
  (define form
    (parameterize ([read-accept-reader #t] [read-accept-lang #t])
      (call-with-input-file file (lambda (in) (port-count-lines! in) (read in)))))
  (define plain '())
  (define issue '())
  (let walk ([x form])
    (cond
      [(string? x) (set! plain (cons x plain))]
      [(and (pair? x) (eq? (car x) 'module+)) (void)]
      ;; a code form, also under a prefix (`(prefix-in r5: …)` makes `r5:code:<set>`)
      [(and (pair? x) (symbol? (car x)) (regexp-match? #rx"(^|:)code:" (symbol->string (car x)))) (void)]
      ;; an issue's code: the first text among the maker's arguments, when only names and quoted
      ;; symbols stand before it (a code that is computed is read as any other expression)
      [(and (pair? x) (memq (car x) makers) (list? x))
       (define code
         (let loop ([as (cdr x)])
           (cond [(null? as) #f]
                 [(string? (car as)) (car as)]
                 [(or (symbol? (car as)) (and (pair? (car as)) (eq? (caar as) 'quote))) (loop (cdr as))]
                 [else #f])))
       (when code (set! issue (cons code issue)))
       (for ([a (in-list (cdr x))] #:unless (eq? a code)) (walk a))]
      [(pair? x) (walk (car x)) (walk (cdr x))]
      [(vector? x) (for ([y (in-vector x)]) (walk y))]
      [else (void)]))
  (values (reverse plain) (reverse issue)))

(define published-url #rx"^https?://(hl7[.]org/fhir|terminology[.]hl7[.]org)/")

(define (literal-problems file #:code-sets sets #:issue-types [issue-types #f] #:allowed [allowed '()]
                          #:issue-makers [makers default-issue-makers])
  (define-values (plain issue) (module-literals file #:issue-makers makers))
  (define name (let-values ([(_b n _d) (split-path file)]) (path->string n)))
  (define (allowed? s) (and (assoc s allowed) #t))
  (define (sets-of s) (for/list ([set (in-list sets)] #:when (code-of? set s)) (code-set-name set)))
  (append
   (for/list ([s (in-list (remove-duplicates plain))]
              #:when (and (regexp-match? published-url s) (not (allowed? s))))
     (format "~a types the published url ~s: name it through a generated module" name s))
   (for*/list ([s (in-list (remove-duplicates plain))]
               [in (in-value (sets-of s))]
               #:when (and (pair? in) (not (allowed? s)) (not (regexp-match? published-url s))))
     (format "~a types ~s, a code of ~a: write (code:~a ~s), or allow it with its reason" name s (string-join in ", ") (car in) s))
   (if issue-types
       (for/list ([s (in-list (remove-duplicates issue))] #:unless (code-of? issue-types s))
         (format "~a gives an issue the code ~s, which is no code of ~a" name s (code-set-name issue-types)))
       '())
   (for/list ([a (in-list allowed)]
              #:unless (member (car a) plain))
     (format "~a: the exception ~s is allowed and does not occur" name (car a)))))

(module+ test
  (require rackunit racket/file)
  (define-code-set sample "http://example.org/ValueSet/sample" "p#1"
    ("http://example.org/cs" "draft" #f) ("http://example.org/cs" "active" #f))
  (define-code-set issues "http://example.org/ValueSet/issues" "p#1"
    ("http://example.org/cs" "invalid" #f))
  (define file (make-temporary-file "spec-driven-~a.rkt"))
  (define (problems text #:allowed [allowed '()])
    (display-to-file text file #:exists 'truncate)
    (literal-problems file #:code-sets (list codes:sample) #:issue-types codes:issues #:allowed allowed))
  (define (module . body) (string-append "#lang racket/base\n" (apply string-append body)))
  ;; nothing typed: nothing said
  (check-equal? (problems (module "(define s (code:sample \"draft\"))\n(define t \"a sentence\")\n")) '())
  ;; a code typed as text; in a test it is an example
  (check-equal? (length (problems (module "(define s \"draft\")\n"))) 1)
  (check-regexp-match #rx"types \"draft\", a code of sample: write [(]code:sample \"draft\"[)]"
                      (car (problems (module "(define s (list 'x \"draft\"))\n"))))
  (check-equal? (problems (module "(module+ test (define s \"draft\"))\n")) '())
  ;; allowed with its reason; an exception that does not occur is said
  (check-equal? (problems (module "(define s \"draft\")\n") #:allowed '(("draft" . "a beer"))) '())
  (check-regexp-match #rx"the exception \"draft\" is allowed and does not occur"
                      (car (problems (module "(define s 1)\n") #:allowed '(("draft" . "a beer")))))
  ;; a published url
  (check-regexp-match #rx"types the published url \"http://hl7.org/fhir/StructureDefinition/x\""
                      (car (problems (module "(define u \"http://hl7.org/fhir/StructureDefinition/x\")\n"))))
  (check-equal? (problems (module "(define u \"http://example.org/x\")\n")) '())
  ;; an issue's code is a code of the issue types, and is not held as a typed code
  (check-equal? (problems (module "(define (f) (operation-error \"invalid\" \"no ~a\" \"draft\"))\n"))
                (list (car (problems (module "(define s \"draft\")\n")))))
  (check-equal? (problems (module "(define (f) (operation-error \"invalid\" \"no\"))\n")) '())
  ;; a computed code is no literal to hold: what it is made of is read as any text
  (check-equal? (problems (module "(define (f x) (operation-error (if x \"invalid\" \"invalid\") \"no ~a\"))\n")) '())
  (check-equal? (length (problems (module "(define (f x) (operation-error (if x \"draft\" \"invalid\") \"no\"))\n"))) 1)
  (check-regexp-match #rx"gives an issue the code \"nope\", which is no code of issues"
                      (car (problems (module "(define (f) (note! r 'error \"nope\" \"words\"))\n"))))
  (delete-file file))
