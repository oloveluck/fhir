#lang racket/base

;;; extension-definition.rkt — what a generated guide catalogue says of one extension
;;; (codegen/guide.rkt emits `<guide>/extensions.rkt`: a definition per extension a guide's package
;;; defines or its profiles use), and reading an element's extensions BY their definition. Code
;;; that reads an extension names it through its definition: a url and a `value[x]` key are never
;;; typed by hand, and a guide that drops or retypes an extension breaks the build or the reading.

(provide (struct-out extension-definition) (struct-out extension-part)
         extensions-of extension-values extension-value part-value part-values
         extension-json extension-json/parts (struct-out of-type))

;; name     : string   the last step of its url ("sdc-questionnaire-initialExpression")
;; url      : string   its canonical
;; types    : (listof string) | 'any   the types its value may take ('() when it holds extensions
;;                     instead); 'any when the definition lists every type
;; parts    : (listof extension-part)   a complex extension's own extensions, in the definition's order
;; contexts : (listof string)   where it may stand ("Questionnaire.item"); '() when not read
;; package  : string | #f   the package its definition was read from; #f when it is a dependency's
;;                     that was not among the generator's inputs (then only name and url are known)
(struct extension-definition (name url types parts contexts package) #:transparent)

;; name : string ("name", "type"); types as above; min : natural; max : string ("1", "*")
(struct extension-part (name types min max) #:transparent)

;; ---- reading by definition ------------------------------------------------------------------------
;; value-under : extension-json types -> value | #f   its `value[x]`, under a key one of the types
;; names (any `value…` key when the types are 'any or were not read)
(define (value-under e types)
  (define (key type) (string->symbol (string-append "value" (string-upcase (substring type 0 1)) (substring type 1))))
  (if (and (pair? types) (list? types))
      (for/or ([t (in-list types)]) (let ([v (hash-ref e (key t) (void))]) (and (not (void? v)) (box v))))
      (for/first ([(k v) (in-hash e)] #:when (regexp-match? #rx"^value[A-Z]" (symbol->string k))) (box v))))

;; extensions-of : element-json ExtensionDefinition -> (listof extension-json)
(define (extensions-of j def)
  (define es (if (hash? j) (hash-ref j 'extension '()) '()))
  (for/list ([e (in-list (if (list? es) es '()))]
             #:when (and (hash? e) (equal? (hash-ref e 'url #f) (extension-definition-url def))))
    e))

;; extension-values : element-json ExtensionDefinition -> (listof value)   the value of each
;; extension of that definition the element carries, in order (one of another type is left out)
(define (extension-values j def)
  (for*/list ([e (in-list (extensions-of j def))]
              [b (in-value (value-under e (extension-definition-types def)))] #:when b)
    (unbox b)))

;; extension-value : element-json ExtensionDefinition -> value | #f   the first
(define (extension-value j def)
  (define vs (extension-values j def))
  (and (pair? vs) (car vs)))

;; part-value : extension-json ExtensionDefinition part-name -> value | #f   a complex extension's
;; part, by the name and types its definition gives it
(define (part-value e def name)
  (define vs (part-values e def name))
  (and (pair? vs) (car vs)))

;; part-values : extension-json ExtensionDefinition part-name -> (listof value)   every value of a
;; part that may repeat (an obligation's actors), in order
(define (part-values e def name)
  (define part (for/first ([p (in-list (extension-definition-parts def))] #:when (equal? (extension-part-name p) name)) p))
  (unless part
    (raise-arguments-error 'part-value "the extension has no such part" "extension" (extension-definition-name def) "part" name))
  (define subs (let ([es (hash-ref e 'extension '())]) (if (list? es) es '())))
  (for*/list ([s (in-list subs)]
              #:when (and (hash? s) (equal? (hash-ref s 'url #f) name))
              [b (in-value (value-under s (extension-part-types part)))] #:when b)
    (unbox b)))

;; ---- writing by definition ------------------------------------------------------------------------
;; value-key : types who [type] -> Symbol   the `value[x]` key: the definition's one type, or the
;; one of its types the caller names
(define (value-key types who [type #f])
  (define t
    (cond [(and type (or (not (list? types)) (null? types) (member type types))) type]
          [type (raise-arguments-error 'extension-json "the extension's value is not of that type" "extension" who "type" type "types" types)]
          [(and (list? types) (pair? types) (null? (cdr types))) (car types)]
          [else (raise-arguments-error 'extension-json "the extension's value may be of several types, or none: say which" "extension" who "types" types)]))
  (string->symbol (string-append "value" (string-upcase (substring t 0 1)) (substring t 1))))

;; extension-json : ExtensionDefinition value [#:type type] -> extension-json   an extension of that
;; definition holding the value, under the key the definition's type names
(define (extension-json def value #:type [type #f])
  (hasheq 'url (extension-definition-url def)
          (value-key (extension-definition-types def) (extension-definition-name def) type) value))

;; A part's value may be given with its type, where the part's definition allows several:
;; (of-type "boolean" #t)
(struct of-type (type value) #:transparent)

;; extension-json/parts : ExtensionDefinition (listof (cons part-name value)) -> extension-json   a
;; complex extension: each part given, in the order given, under the key its definition names
(define (extension-json/parts def parts)
  (hasheq 'url (extension-definition-url def)
          'extension
          (for/list ([p (in-list parts)])
            (define part (for/first ([x (in-list (extension-definition-parts def))] #:when (equal? (extension-part-name x) (car p))) x))
            (unless part
              (raise-arguments-error 'extension-json/parts "the extension has no such part" "extension" (extension-definition-name def) "part" (car p)))
            (define typed? (of-type? (cdr p)))
            (hasheq 'url (car p)
                    (value-key (extension-part-types part) (format "~a.~a" (extension-definition-name def) (car p))
                               (and typed? (of-type-type (cdr p))))
                    (if typed? (of-type-value (cdr p)) (cdr p))))))

(module+ test
  (require rackunit)
  (define d (extension-definition "x" "http://e/x" '("Expression" "string") '() '("Questionnaire.item") "p"))
  (define item (hasheq 'extension (list (hasheq 'url "http://e/x" 'valueExpression (hasheq 'expression "1"))
                                        (hasheq 'url "http://e/other" 'valueString "no")
                                        (hasheq 'url "http://e/x" 'valueString "two")
                                        (hasheq 'url "http://e/x" 'valueInteger 3))))
  (check-equal? (extension-values item d) (list (hasheq 'expression "1") "two") "a value of a type the definition lacks is left out")
  (check-equal? (extension-value item d) (hasheq 'expression "1"))
  (check-false (extension-value (hasheq) d))
  (check-equal? (extension-value (hasheq 'extension (list (hasheq 'url "http://e/b" 'valueBoolean #f)))
                                 (extension-definition "b" "http://e/b" '("boolean") '() '() "p"))
                #f "a false value is the value")
  (check-equal? (extension-values (hasheq 'extension (list (hasheq 'url "http://e/b" 'valueBoolean #f)))
                                  (extension-definition "b" "http://e/b" '("boolean") '() '() "p"))
                '(#f))
  (define complex (extension-definition "c" "http://e/c" '() (list (extension-part "name" '("Coding") 1 "1") (extension-part "type" '("code") 1 "*")) '() "p"))
  (define e (hasheq 'url "http://e/c" 'extension (list (hasheq 'url "name" 'valueCoding (hasheq 'code "patient")) (hasheq 'url "type" 'valueCode "Patient"))))
  (check-equal? (part-value e complex "name") (hasheq 'code "patient"))
  (check-equal? (part-value e complex "type") "Patient")
  (check-exn #rx"no such part" (lambda () (part-value e complex "nope")))
  ;; writing: the key is the definition's
  (check-equal? (extension-json (extension-definition "b" "http://e/b" '("boolean") '() '() "p") #t) (hasheq 'url "http://e/b" 'valueBoolean #t))
  (check-equal? (extension-json d "two" #:type "string") (hasheq 'url "http://e/x" 'valueString "two"))
  (check-exn #rx"several types" (lambda () (extension-json d "two")))
  (check-exn #rx"not of that type" (lambda () (extension-json d 2 #:type "integer")))
  (check-equal? (extension-json/parts complex (list (cons "name" (hasheq 'code "patient")) (cons "type" "Patient"))) e)
  (check-exn #rx"no such part" (lambda () (extension-json/parts complex (list (cons "nope" 1)))))
  ;; a definition that was not read: any value key
  (check-equal? (extension-value (hasheq 'extension (list (hasheq 'url "http://e/u" 'valueDecimal 2)))
                                 (extension-definition "u" "http://e/u" '() '() '() #f))
                2))
