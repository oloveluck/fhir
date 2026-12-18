#lang racket/base
;;; usage-stats.rkt — `usage-stats.json`, the summary of a guide the IG Publisher writes beside its
;;; site (org.hl7.fhir.igtools.publisher.ExtensionTracker): the guide's package, version, FHIR
;;; release and jurisdiction; its extensions, with the types of their values; its profiles of
;;; resources, by type; and where each extension is used — in the guide's resources as published,
;;; and in its definitions' snapshots. Pure over JSON: the caller gives the resources as the
;;; guide's downloads write them, the ImplementationGuide among them.
;;;
;;; Data:
;;;   A Published is a resource as its download writes it, a jsexpr.
;;;   A Usage is (usage extension location): an extension's url, and where it stands — the path of
;;;   the element that holds it, from the resource's type, by element names (no index).
;;;   Gson is a jsexpr written as Gson's pretty printer writes it (`gson-json`).

(require racket/contract racket/list racket/string
         fhir/kernel/extension-definition
         (only-in fhir/core/r4/extensions ext:structuredefinition-fhir-type)
         (only-in fhir/core/r4/codes code:structure-definition-kind))

(provide
 (contract-out
  [usage-stats (-> (listof hash?) hash? string?)]
  [extension-usages (-> (listof hash?) (listof (cons/c string? string?)))]
  [gson-json (-> any/c string?)]))

;; ---------------------------------------------------------------------------------------------
;; usage-stats.json

;; usage-stats : (listof Published) Published -> string   the file, for the guide's resources as
;; published and its ImplementationGuide as its download writes it (one of the resources too)
(define (usage-stats resources ig)
  (define sds (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "StructureDefinition")) resources))
  (define (by-url l) (sort l string<? #:key (lambda (sd) (hash-ref sd 'url ""))))
  (define extensions (by-url (filter (lambda (sd) (equal? (hash-ref sd 'type #f) "Extension")) sds)))
  (define profiles (by-url (filter (lambda (sd) (and (not (equal? (hash-ref sd 'type #f) "Extension"))
                                                     (equal? (hash-ref sd 'kind #f) (code:structure-definition-kind "resource"))))
                                   sds)))
  (define jurisdiction
    (let* ([j (hash-ref ig 'jurisdiction '())]
           [c (and (pair? j) (hash-ref (car j) 'coding '()))])
      (and (pair? c) (hash-ref (car c) 'code #f))))
  (gson-json
   (present-only
    `((package . ,(hash-ref ig 'packageId #f))
      (version . ,(hash-ref ig 'version #f))
      (fhirVersion . ,(let ([v (hash-ref ig 'fhirVersion '())]) (and (pair? v) (car v))))
      (jurisdiction . ,jurisdiction)
      (extensions . ,(for/list ([sd (in-list extensions)])
                       (present-only `((url . ,(hash-ref sd 'url #f)) (title . ,(presented sd))
                                       (types . ,(let ([t (value-types sd)]) (and (pair? t) t)))))))
      (profiles . ,(profiles-by-type profiles))
      (usage . ,(usage-table (extension-usages resources)))))))

;; present-only : (listof (cons symbol any)) -> (listof (cons symbol any))   the pairs with a value
;; (Gson leaves out a property whose value is null)
(define (present-only pairs) (filter cdr pairs))

;; presented : Published -> string|#f   a definition as the publisher presents it: its title, else
;; its name
(define (presented sd)
  (define t (hash-ref sd 'title #f))
  (if (and (string? t) (not (string=? t ""))) t (hash-ref sd 'name #f)))

;; value-types : Published -> (listof string)   the types every element of an extension's snapshot
;; under its value may take, in order (a type's working code: the FHIR type a System type stands for)
(define (value-types sd)
  (for*/list ([e (in-list (hash-ref (hash-ref sd 'snapshot (hasheq)) 'element '()))]
              #:when (string-contains? (hash-ref e 'path "") ".value")
              [t (in-list (hash-ref e 'type '()))])
    (define fhir-type (let ([v (extension-values t ext:structuredefinition-fhir-type)]) (and (pair? v) (car v))))
    (if (string? fhir-type) fhir-type (hash-ref t 'code ""))))

;; profiles-by-type : (listof Published) -> (listof (cons symbol (listof json)))   the profiles,
;; in url order, under their types. A type met again after another starts its list again, in the
;; place it first had (the publisher's sort compares only urls, then replaces a type's list)
(define (profiles-by-type profiles)
  (define-values (table _)
    (for/fold ([table '()] [last #f]) ([sd (in-list profiles)])
      (define type (string->symbol (hash-ref sd 'type "")))
      (define item (present-only `((url . ,(hash-ref sd 'url #f)) (title . ,(presented sd)))))
      (values (if (eq? type last)
                  (assq-update table type (lambda (items) (append items (list item))))
                  (if (assq type table)
                      (assq-update table type (lambda (items) (list item)))
                      (append table (list (cons type (list item))))))
              type)))
  table)

;; assq-update : (listof (cons symbol X)) symbol (X -> X) -> (listof (cons symbol X))
(define (assq-update table key f)
  (for/list ([p (in-list table)]) (if (eq? (car p) key) (cons key (f (cdr p))) p)))

;; usage-table : (listof (cons url location)) -> (listof (cons symbol (listof string)))   each
;; extension and the places it is used, both in order, each place once
(define (usage-table usages)
  (define sorted (sort usages (lambda (a b) (or (string<? (car a) (car b))
                                                 (and (string=? (car a) (car b)) (string<? (cdr a) (cdr b)))))))
  (for/fold ([table '()] #:result (reverse (for/list ([p (in-list table)]) (cons (car p) (reverse (cdr p))))))
            ([u (in-list sorted)])
    (define key (string->symbol (car u)))
    (if (and (pair? table) (eq? (caar table) key))
        (if (member (cdr u) (cdar table)) table (cons (cons key (cons (cdr u) (cdar table))) (cdr table)))
        (cons (list key (cdr u)) table))))

;; extension-usages : (listof Published) -> (listof (cons url location))   where extensions are
;; used: every extension or modifier extension that names a url, in every resource as published,
;; at the path of the element that holds it; and every element of a definition's snapshot of the
;; one type Extension with a profile, at its parent's path
(define (extension-usages resources)
  (append*
   (for/list ([r (in-list resources)])
     (append (element-usages (hash-ref r 'resourceType "") r)
             (if (equal? (hash-ref r 'resourceType #f) "StructureDefinition")
                 (for*/list ([e (in-list (hash-ref (hash-ref r 'snapshot (hasheq)) 'element '()))]
                             [types (in-value (hash-ref e 'type '()))]
                             #:when (and (= (length types) 1) (equal? (hash-ref (car types) 'code #f) "Extension")
                                         (pair? (hash-ref (car types) 'profile '()))))
                   (define path (hash-ref e 'path ""))
                   (cons (car (hash-ref (car types) 'profile))
                         (substring path 0 (or (last-dot path) 0))))
                 '())))))

;; last-dot : string -> natural|#f
(define (last-dot s)
  (for/first ([i (in-range (sub1 (string-length s)) -1 -1)] #:when (char=? (string-ref s i) #\.)) i))

;; element-usages : string json -> (listof (cons url location))   the extensions an element holds,
;; at `path`, and those of its children at theirs. A primitive's `_name` sibling is the element
;; `name`; an extension is not looked into
(define (element-usages path v)
  (append*
   (for*/list ([(k x) (in-hash v)]
               #:unless (eq? k 'resourceType)
               [key (in-value (symbol->string k))]
               [sibling? (in-value (string-prefix? key "_"))]
               [name (in-value (if sibling? (substring key 1) key))]
               [y (in-list (if (list? x) x (list x)))]
               #:when (hash? y))
     (if (and (not sibling?) (member name '("extension" "modifierExtension")))
         (let ([url (hash-ref y 'url #f)]) (if (string? url) (list (cons url path)) '()))
         (element-usages (string-append path "." name) y)))))

;; ---------------------------------------------------------------------------------------------
;; Gson's pretty printer

;; gson-json : json -> string   a value as Gson writes it pretty (setPrettyPrinting): two spaces a
;; level, `"name": value`, an array's items each on a line, `[]` and `{}` when empty, with Gson's
;; escapes (a control character, the five characters it keeps out of HTML, U+2028 and U+2029). An
;; object is a hash (its keys in name order) or a list of (symbol . value) pairs (in their order).
(define (gson-json v)
  (define o (open-output-string))
  (define (indent d) (write-string (make-string (* 2 d) #\space) o))
  (define (pairs? v) (and (pair? v) (andmap (lambda (x) (and (pair? x) (symbol? (car x)))) v)))
  (define (members d items write-item)
    (cond [(null? items) (void)]
          [else (newline o)
                (for ([x (in-list items)] [i (in-naturals)])
                  (unless (zero? i) (write-string ",\n" o))
                  (indent (add1 d))
                  (write-item x))
                (newline o)
                (indent d)]))
  (let value ([v v] [d 0])
    (cond
      [(or (hash? v) (pairs? v))
       (define ps (if (hash? v)
                      (sort (hash->list v) string<? #:key (lambda (p) (symbol->string (car p))))
                      v))
       (write-string "{" o)
       (members d ps (lambda (p) (write-string (gson-string (symbol->string (car p))) o)
                       (write-string ": " o) (value (cdr p) (add1 d))))
       (write-string "}" o)]
      [(list? v)
       (write-string "[" o)
       (members d v (lambda (x) (value x (add1 d))))
       (write-string "]" o)]
      [(string? v) (write-string (gson-string v) o)]
      [(eq? v #t) (write-string "true" o)]
      [(eq? v #f) (write-string "false" o)]
      [(eq? v 'null) (write-string "null" o)]
      [(exact-integer? v) (write-string (number->string v) o)]
      [else (write-string (number->string v) o)]))
  (get-output-string o))

;; gson-string : string -> string   a string as Gson writes it
(define (gson-string s)
  (define o (open-output-string))
  (write-char #\" o)
  (for ([c (in-string s)])
    (case c
      [(#\") (write-string "\\\"" o)]
      [(#\\) (write-string "\\\\" o)]
      [(#\tab) (write-string "\\t" o)]
      [(#\backspace) (write-string "\\b" o)]
      [(#\newline) (write-string "\\n" o)]
      [(#\return) (write-string "\\r" o)]
      [(#\page) (write-string "\\f" o)]
      [(#\< #\> #\& #\= #\' #\u2028 #\u2029) (write-string (unicode-escape c) o)]
      [else (if (< (char->integer c) 32) (write-string (unicode-escape c) o) (write-char c o))]))
  (write-char #\" o)
  (get-output-string o))

;; unicode-escape : char -> string   `\uXXXX`, in lower-case hexadecimal
(define (unicode-escape c)
  (define h (number->string (char->integer c) 16))
  (string-append "\\u" (make-string (- 4 (string-length h)) #\0) h))

(module+ test
  (require rackunit)
  (check-equal? (gson-json (list (cons 'a "x<y") (cons 'b '()) (cons 'c (hasheq)) (cons 'd (list 1 "z"))))
                "{\n  \"a\": \"x\\u003cy\",\n  \"b\": [],\n  \"c\": {},\n  \"d\": [\n    1,\n    \"z\"\n  ]\n}")
  (check-equal? (gson-string "a\u0001'") "\"a\\u0001\\u0027\"")
  ;; where extensions are used: on the resource, on a primitive, in a list; not inside an extension
  (define pat (hasheq 'resourceType "Patient"
                      'extension (list (hasheq 'url "u1" 'extension (list (hasheq 'url "inner"))))
                      '_birthDate (hasheq 'extension (list (hasheq 'url "u2")))
                      'name (list (hasheq 'given (list "a") '_given (list 'null (hasheq 'extension (list (hasheq 'url "u3"))))))))
  (check-equal? (sort (extension-usages (list pat)) string<? #:key car)
                '(("u1" . "Patient") ("u2" . "Patient.birthDate") ("u3" . "Patient.name.given")))
  ;; a snapshot's element of type Extension with a profile, at its parent's path
  (define sd (hasheq 'resourceType "StructureDefinition" 'url "http://x/p1" 'type "Patient" 'kind "resource" 'name "P1"
                     'snapshot (hasheq 'element (list (hasheq 'path "Patient.extension"
                                                              'type (list (hasheq 'code "Extension" 'profile (list "u9"))))))))
  (check-equal? (extension-usages (list sd)) '(("u9" . "Patient")))
  ;; a type met again after another starts its list again, where it first stood
  (define (prof url type) (hasheq 'url url 'type type 'kind "resource" 'name url))
  (check-equal? (profiles-by-type (list (prof "a" "Patient") (prof "b" "Patient") (prof "c" "Bundle") (prof "d" "Patient")))
                '((Patient ((url . "d") (title . "d"))) (Bundle ((url . "c") (title . "c")))))
  (check-equal? (usage-table '(("b" . "Y") ("a" . "X") ("b" . "X") ("b" . "Y")))
                '((a "X") (b "X" "Y")))
  (define ig (hasheq 'resourceType "ImplementationGuide" 'packageId "p" 'version "1" 'fhirVersion '("4.0.1")))
  (check-equal? (usage-stats (list ig sd) ig)
                (string-append "{\n  \"package\": \"p\",\n  \"version\": \"1\",\n  \"fhirVersion\": \"4.0.1\",\n"
                               "  \"extensions\": [],\n  \"profiles\": {\n    \"Patient\": [\n      {\n"
                               "        \"url\": \"http://x/p1\",\n        \"title\": \"P1\"\n      }\n    ]\n  },\n"
                               "  \"usage\": {\n    \"u9\": [\n      \"Patient\"\n    ]\n  }\n}")))
