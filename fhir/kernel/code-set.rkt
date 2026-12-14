#lang racket/base

;;; kernel/code-set.rkt — the codes of a published value set, as data and as a compile-time check.
;;; A specification lists its codes (a subscription's status, a Bundle's type, how much a
;;; notification carries) in CodeSystems and ValueSets. The code sets here are GENERATED from the
;;; packages (codegen/guide.rkt, `<guide>/codes.rkt`), so the hand-written code names a code
;;; through its set and never types one on its own authority:
;;;
;;;   (code:subscription-status "active")     ; the string "active"; a code the set lacks does
;;;                                           ; not compile
;;;   (match status [(code:subscription-status "active") …])   ; the same check, as a pattern
;;;   (coding-of codes:backport-content-value-set "id-only")   ; {system, code, display}
;;;
;;; A Coded is (vector system code display)   display a string or #f
;;; A CodeSet is (code-set name url package codeds)
;;;   name    : string     the value set's id
;;;   url     : string     its canonical
;;;   package : string     `name#version` of the package it was read from
;;;   codeds  : (listof Coded), in the value set's own order

(require racket/contract racket/list racket/match
         (for-syntax racket/base racket/syntax racket/list))

(provide define-code-set
         (struct-out code-set)
         (contract-out
          ;; code-set-codes : CodeSet -> (listof string)
          [code-set-codes (-> code-set? (listof string?))]
          ;; code-of? : CodeSet any -> boolean   is it one of the set's codes
          [code-of? (-> code-set? any/c boolean?)]
          ;; code-system-of : CodeSet code -> string | #f   the code system that defines the code
          [code-system-of (-> code-set? string? (or/c string? #f))]
          ;; code-set-systems : CodeSet -> (listof string)   the code systems its codes are of, in order
          [code-set-systems (-> code-set? (listof string?))]
          ;; coding-of : CodeSet code -> Coding   {system, code, display}; a code the set lacks is an error
          [coding-of (-> code-set? string? hash?)]
          ;; concept-of : CodeSet code -> CodeableConcept   of that one coding
          [concept-of (-> code-set? string? hash?)]
          ;; checked-code : CodeSet any -> string   the code, or an error naming the set and its codes
          [checked-code (-> code-set? any/c string?)]))

(struct code-set (name url package codeds) #:transparent)

(define (code-set-codes s) (map (lambda (c) (vector-ref c 1)) (code-set-codeds s)))
(define (coded s code) (findf (lambda (c) (equal? (vector-ref c 1) code)) (code-set-codeds s)))
(define (code-of? s x) (and (string? x) (coded s x) #t))
(define (code-system-of s code) (let ([c (coded s code)]) (and c (vector-ref c 0))))
(define (code-set-systems s)
  (for/fold ([seen '()] #:result (reverse seen)) ([c (in-list (code-set-codeds s))])
    (if (member (vector-ref c 0) seen) seen (cons (vector-ref c 0) seen))))

(define (checked-code s x)
  (if (code-of? s x)
      x
      (error 'code "~s is no code of ~a (~a): its codes are ~a" x (code-set-name s) (code-set-url s)
             (code-set-codes s))))

(define (coding-of s code)
  (define c (coded s (checked-code s code)))
  (define base (hasheq 'system (vector-ref c 0) 'code (vector-ref c 1)))
  (if (vector-ref c 2) (hash-set base 'display (vector-ref c 2)) base))
(define (concept-of s code) (hasheq 'coding (list (coding-of s code))))

;; (define-code-set name url package (system code display) ...)
;; defines `codes:<name>` (the CodeSet) and the form `code:<name>`:
;;   (code:<name> "literal")  is the literal, checked when the module is compiled; in a `match`
;;                            pattern it is the pattern of that literal, checked the same way
;;   (code:<name> expr)       is `checked-code` of the value when it runs
(define-syntax (define-code-set stx)
  (syntax-case stx ()
    [(_ name url package (system code display) ...)
     (with-syntax ([set-id (format-id #'name "codes:~a" (syntax-e #'name))]
                   [form-id (format-id #'name "code:~a" (syntax-e #'name))])
       #'(begin
           (define set-id (code-set (symbol->string 'name) url package (list (vector system code display) ...)))
           (define-match-expander form-id
             ;; as a pattern: a literal code, checked
             (lambda (use)
               (syntax-case use ()
                 [(_ given)
                  (string? (syntax-e #'given))
                  (if (member (syntax-e #'given) '(code ...))
                      #'given
                      (raise-syntax-error #f
                                          (format "~s is no code of ~a (~a): its codes are ~a"
                                                  (syntax-e #'given) 'name 'url '(code ...))
                                          use #'given))]))
             ;; as an expression
             (lambda (use)
               (syntax-case use ()
                 [(_ given)
                  (string? (syntax-e #'given))
                  (if (member (syntax-e #'given) '(code ...))
                      #'given
                      (raise-syntax-error #f
                                          (format "~s is no code of ~a (~a): its codes are ~a"
                                                  (syntax-e #'given) 'name 'url '(code ...))
                                          use #'given))]
                 [(_ given) #'(checked-code set-id given)])))))]))

(module+ test
  (require rackunit)
  (define-code-set sample "http://example.org/ValueSet/sample" "p#1"
    ("http://example.org/cs" "a" "A")
    ("http://example.org/cs" "b" #f))
  (check-equal? (code:sample "a") "a")
  ;; as a pattern
  (check-equal? (match "b" [(code:sample "a") 1] [(or (code:sample "b") (code:sample "a")) 2]) 2)
  (check-equal? (code-set-codes codes:sample) '("a" "b"))
  (check-true (code-of? codes:sample "b"))
  (check-false (code-of? codes:sample "c"))
  (check-false (code-of? codes:sample 'a))
  (check-equal? (coding-of codes:sample "a") (hasheq 'system "http://example.org/cs" 'code "a" 'display "A"))
  (check-equal? (coding-of codes:sample "b") (hasheq 'system "http://example.org/cs" 'code "b"))
  (check-equal? (concept-of codes:sample "b") (hasheq 'coding (list (hasheq 'system "http://example.org/cs" 'code "b"))))
  (check-equal? (code-system-of codes:sample "a") "http://example.org/cs")
  (check-false (code-system-of codes:sample "z"))
  (check-equal? (code-set-systems codes:sample) '("http://example.org/cs"))
  ;; a computed code is checked when it runs
  (define (given x) (code:sample x))
  (check-equal? (given "b") "b")
  (check-exn #rx"\"c\" is no code of sample" (lambda () (given "c")))
  ;; a literal the set lacks does not compile
  (check-exn #rx"\"c\" is no code of sample [(]http://example.org/ValueSet/sample[)]: its codes are [(]a b[)]"
             (lambda ()
               (parameterize ([current-namespace (make-base-namespace)])
                 (eval '(module m racket/base
                          (require fhir/kernel/code-set)
                          (define-code-set sample "http://example.org/ValueSet/sample" "p#1"
                            ("http://example.org/cs" "a" "A") ("http://example.org/cs" "b" #f))
                          (code:sample "c")))))))
