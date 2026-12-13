#lang racket/base

;;; kernel/parameters-profile.rkt — a profile of Parameters, as data: the parameters it names, each
;;; with the type its value takes and its parts. A guide that defines what a Parameters resource
;;; holds (the Subscriptions backport's notification status) says it as such a profile; the values
;;; here are GENERATED from the package (codegen/guide.rkt, `<guide>/profiles.rkt`), and the
;;; writers below build an entry from the definition — so the hand-written code names a parameter
;;; and never types its `value[x]` key.
;;;
;;; A ProfiledParameter is (profiled-parameter name min max types parts)
;;;   name  : string                    the fixed `name`
;;;   min   : natural, max : string     its cardinality ("1", "*")
;;;   types : (listof string) | 'any    the types its value[x] takes; '() when it only has parts
;;;   parts : (listof ProfiledParameter)
;;; A ParametersProfile is (parameters-profile name url parameters)

(require racket/contract racket/list racket/string)

(provide (struct-out profiled-parameter) (struct-out parameters-profile)
         (contract-out
          ;; parameter-entry : ParametersProfile name value -> parameter   `{name, value<Type>: value}`,
          ;; the key by the one type the profile gives the parameter (#:type among several)
          [parameter-entry (->* (parameters-profile? string? any/c) (#:type (or/c string? #f)) hash?)]
          ;; parameter-entry/parts : ParametersProfile name (listof (cons part-name value)) -> parameter
          ;; a parameter of parts, each written as the profile types it, in the order given
          [parameter-entry/parts (-> parameters-profile? string? (listof (cons/c string? any/c)) hash?)]
          ;; parameter-values : ParametersProfile Parameters name -> (listof value)   the values of that name
          [parameter-values (-> parameters-profile? hash? string? list?)]
          ;; profile-problems : ParametersProfile Parameters -> (listof string)   a required
          ;; parameter or part that is not there, one given more often than its maximum
          [profile-problems (-> parameters-profile? hash? (listof string?))]))

(struct profiled-parameter (name min max types parts) #:transparent)
(struct parameters-profile (name url parameters) #:transparent)

(define (cap s) (string-append (string-upcase (substring s 0 1)) (substring s 1)))

(define (named ps name who)
  (or (findf (lambda (p) (equal? (profiled-parameter-name p) name)) ps)
      (error who "the profile names no parameter `~a` (it names ~a)" name
             (string-join (map profiled-parameter-name ps) ", "))))

;; value-key : ProfiledParameter type|#f who -> symbol
(define (value-key p type who)
  (define types (profiled-parameter-types p))
  (cond [(and type (or (eq? types 'any) (member type types))) (string->symbol (string-append "value" (cap type)))]
        [type (error who "`~a` takes ~a, not ~a" (profiled-parameter-name p) (string-join types ", ") type)]
        [(and (list? types) (= (length types) 1)) (string->symbol (string-append "value" (cap (car types))))]
        [else (error who "`~a` takes several types: say which with #:type" (profiled-parameter-name p))]))

(define (entry p value type who)
  (hasheq 'name (profiled-parameter-name p) (value-key p type who) value))

(define (parameter-entry profile name value #:type [type #f])
  (entry (named (parameters-profile-parameters profile) name 'parameter-entry) value type 'parameter-entry))

(define (parameter-entry/parts profile name parts)
  (define p (named (parameters-profile-parameters profile) name 'parameter-entry/parts))
  (hasheq 'name name
          'part (for/list ([part (in-list parts)])
                  (entry (named (profiled-parameter-parts p) (car part) 'parameter-entry/parts) (cdr part) #f 'parameter-entry/parts))))

(define (entries-of resource) (let ([ps (hash-ref resource 'parameter '())]) (if (list? ps) (filter hash? ps) '())))

(define (parameter-values profile resource name)
  (define p (named (parameters-profile-parameters profile) name 'parameter-values))
  (for*/list ([e (in-list (entries-of resource))] #:when (equal? (hash-ref e 'name #f) name)
              [k (in-list (hash-keys e))] #:when (regexp-match? #rx"^value[A-Z]" (symbol->string k)))
    (hash-ref e k)))

(define (count-problems ps entries where)
  (append*
   (for/list ([p (in-list ps)])
     (define mine (filter (lambda (e) (equal? (hash-ref e 'name #f) (profiled-parameter-name p))) entries))
     (define at (string-append where (profiled-parameter-name p)))
     (append
      (cond [(< (length mine) (profiled-parameter-min p)) (list (format "`~a` is required and is not there" at))]
            [(and (not (equal? (profiled-parameter-max p) "*")) (> (length mine) (string->number (profiled-parameter-max p))))
             (list (format "`~a` is given ~a times; at most ~a" at (length mine) (profiled-parameter-max p)))]
            [else '()])
      (append* (for/list ([e (in-list mine)] #:when (pair? (profiled-parameter-parts p)))
                 (count-problems (profiled-parameter-parts p)
                                 (let ([parts (hash-ref e 'part '())]) (if (list? parts) (filter hash? parts) '()))
                                 (string-append at "."))))))))

(define (profile-problems profile resource)
  (count-problems (parameters-profile-parameters profile) (entries-of resource) ""))

(module+ test
  (require rackunit)
  (define profile
    (parameters-profile "status" "http://example.org/StructureDefinition/status"
                        (list (profiled-parameter "subscription" 1 "1" '("Reference") '())
                              (profiled-parameter "type" 1 "1" '("code") '())
                              (profiled-parameter "note" 0 "1" '("string" "markdown") '())
                              (profiled-parameter "event" 0 "*" 'any
                                                  (list (profiled-parameter "event-number" 1 "1" '("string") '())
                                                        (profiled-parameter "focus" 0 "1" '("Reference") '()))))))
  (check-equal? (parameter-entry profile "type" "handshake") (hasheq 'name "type" 'valueCode "handshake"))
  (check-equal? (parameter-entry profile "note" "x" #:type "markdown") (hasheq 'name "note" 'valueMarkdown "x"))
  (check-exn #rx"several types" (lambda () (parameter-entry profile "note" "x")))
  (check-exn #rx"names no parameter `typ`" (lambda () (parameter-entry profile "typ" "x")))
  (check-equal? (parameter-entry/parts profile "event" (list (cons "event-number" "2") (cons "focus" (hasheq 'reference "Encounter/1"))))
                (hasheq 'name "event" 'part (list (hasheq 'name "event-number" 'valueString "2")
                                                  (hasheq 'name "focus" 'valueReference (hasheq 'reference "Encounter/1")))))
  (define resource
    (hasheq 'resourceType "Parameters"
            'parameter (list (parameter-entry profile "type" "handshake") (parameter-entry profile "type" "heartbeat")
                             (hasheq 'name "event" 'part (list (hasheq 'name "focus" 'valueReference (hasheq)))))))
  (check-equal? (parameter-values profile resource "type") '("handshake" "heartbeat"))
  (check-equal? (profile-problems profile resource)
                '("`subscription` is required and is not there" "`type` is given 2 times; at most 1"
                  "`event.event-number` is required and is not there")))
