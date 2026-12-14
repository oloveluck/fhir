#lang racket/base
;;; gen.rkt — writes readers.rkt: one reader per R4 type an Observation reaches, as a generator
;;; written with the towers would (docs/ir-optimization-plan.md section 8, step 2). Read from the
;;; registered schemas (the towers are generated from the core package): each type's fields, its
;;; inherited fields, each field's kind and type, fixed in the code. What a reader does is
;;; from-json's lenient read with every field read (lenient-fields), the same rules in the same
;;; order, decided when generated where the schema decides them.
(require racket/list racket/pretty racket/set
         (only-in fhir/r4/schemas)
         (only-in fhir/primitives/primitives)
         (only-in fhir/model/schema
                  type-schema-parent type-schema-fields
                  schema-field-name schema-field-min schema-field-max schema-field-ftype
                  card->kind ftype-tag ftype-prim-code ftype-type-name
                  inherited-field-names inherited-field-ftype inherited-field-min inherited-field-max)
         (only-in fhir/model/registry type-schema-of type-registered?)
         (only-in "readers-support.rkt" fields-of))

;; fields-of (readers-support.rkt): a type's fields as from-json's build-field-index lists them

;; reachable : symbol -> (listof symbol)   the complex types a type reaches, itself first
(define (reachable root)
  (let loop ([todo (list root 'Extension)] [seen '()])
    (cond [(null? todo) (reverse seen)]
          [(memq (car todo) seen) (loop (cdr todo) seen)]
          [else
           (define t (car todo))
           (define more (for/list ([f (in-list (fields-of t))]
                                   #:when (eq? (ftype-tag (cadr f)) 'type)
                                   #:when (type-registered? (ftype-type-name (cadr f))))
                          (ftype-type-name (cadr f))))
           (loop (append (cdr todo) more) (cons t seen))])))

(define (sym . parts) (string->symbol (apply string-append (map (lambda (p) (if (symbol? p) (symbol->string p) p)) parts))))
(define (reader-name t) (sym "r:" t))
(define (under n) (sym "_" n))

;; value-code : ftype id-of-js id-of-sib -> s-expression   one value read (a value or `fail`)
(define (value-code ft js sib)
  (case (ftype-tag ft)
    [(prim) `(,(sym "p:" (ftype-prim-code ft)) ,js ,sib)]
    [(type) (if (type-registered? (ftype-type-name ft))
                `(,(reader-name (ftype-type-name ft)) ,js)
                `(strip-jnum ,js))]
    [(resource) `(read-contained ,js)]
    [else `(strip-jnum ,js)]))

;; field-code : Field -> s-expression over v and js   the field's value or `fail`
(define (field-code f)
  (define-values (n ft kind) (apply values f))
  (define prim? (eq? (ftype-tag ft) 'prim))
  (define sib (if prim? `(hash-ref js ',(under n) #f) #f))
  (if (eq? kind 'list)
      `(if (list? v)
           ,(if prim?
                `(let ([sib ,sib])
                   (let loop ([xs v] [i 0] [acc '()])
                     (if (null? xs) (reverse acc)
                         (let ([r ,(value-code ft '(car xs) '(nth-sib sib i))])
                           (if (eq? r fail) fail (loop (cdr xs) (add1 i) (cons r acc)))))))
                `(let loop ([xs v] [acc '()])
                   (if (null? xs) (reverse acc)
                       (let ([r ,(value-code ft '(car xs) #f)])
                         (if (eq? r fail) fail (loop (cdr xs) (cons r acc)))))))
           fail)
      (if (memq (ftype-tag ft) '(prim type resource))
          `(if (list? v) fail ,(value-code ft 'v (if prim? `(let ([s ,sib]) (and (hash? s) s)) #f)))
          (value-code ft 'v #f))))

;; reader-code : symbol -> s-expression   the type's reader
(define (reader-code t)
  (define fs (fields-of t))
  (define prims (for/list ([f (in-list fs)] #:when (eq? (ftype-tag (cadr f)) 'prim)) (car f)))
  `(define (,(reader-name t) js)
     (if (not (hash? js)) fail
         (let-values ([(fields unknown failed unders?)
                       (for/fold ([fields (hasheq)] [unknown '()] [failed '()] [unders? #f])
                                 ([(k v) (in-hash js)])
                         (case k
                           [(resourceType) (values fields unknown failed unders?)]
                           ,@(for/list ([f (in-list fs)])
                               `[(,(car f))
                                 (let ([r ,(field-code f)])
                                   (if (eq? r fail)
                                       (values fields unknown (append (reverse (cons (cons k v) (sibling-of js ',(under (car f))))) failed) unders?)
                                       (values (hash-set fields k r) unknown failed unders?)))])
                           ,@(if (null? prims) '() `([,(map under prims) (values fields unknown failed #t)]))
                           [else
                            (if (underscore-key? k)
                                (values fields unknown failed #t)
                                (values fields (append (reverse (cons (cons k v) (sibling-of js (underscore-of k)))) unknown) failed unders?))]))])
           (if unders?
               (absent-pass ',t js fields unknown failed)
               (finish ',t fields (append (reverse unknown) (reverse failed))))))))

(module+ main
  (define types (reachable 'Observation))
  (define codes (remove-duplicates
                 (for*/list ([t (in-list types)] [f (in-list (fields-of t))] #:when (eq? (ftype-tag (cadr f)) 'prim))
                   (ftype-prim-code (cadr f)))))
  (call-with-output-file "readers.rkt" #:exists 'replace
    (lambda (o)
      (displayln "#lang racket/base" o)
      (displayln ";; GENERATED by gen.rkt (scratch): one reader per R4 type an Observation reaches." o)
      (pretty-write '(require "readers-support.rkt") o)
      (pretty-write `(provide read-observation types) o)
      (pretty-write `(define types ',types) o)
      (for ([c (in-list codes)]) (pretty-write `(define-prim ,(sym "p:" c) ,c) o))
      (for ([t (in-list types)]) (pretty-write (reader-code t) o))
      (pretty-write `(define (read-observation js) (,(reader-name 'Observation) js)) o)
      (pretty-write `(install-readers! (hasheq ,@(append* (for/list ([t types]) (list `',t (reader-name t)))))) o)))
  (printf "~a types, ~a primitive codes\n" (length types) (length codes)))

;; one-code : symbol -> s-expression   a lazy node's `one` for the type: a field alone, by name
(define (one-code t)
  `(define (,(sym "one:" t) js)
     (define seen '())
     (lambda (name)
       (define kept (assq name seen))
       (if kept (cdr kept)
           (let ([v (hash-ref js name unasked)])
             (define r
               (if (eq? v unasked)
                   (let ([u (hash-ref js (underscore-of name) unasked)])
                     (if (eq? u unasked) no-field
                         (let ([r (absent-field ',t name u)]) (if (eq? r fail) no-field r))))
                   (case name
                     ,@(for/list ([f (in-list (fields-of t))])
                         `[(,(car f)) (let ([r ,(field-code f)]) (if (eq? r fail) no-field r))])
                     [else no-field])))
             (set! seen (cons (cons name r) seen))
             r)))))
(module+ lazy
  (call-with-output-file "lazy-readers.rkt" #:exists 'replace
    (lambda (o)
      (displayln "#lang racket/base" o)
      (pretty-write '(require "readers-support.rkt" (only-in fhir/model/node no-field)) o)
      (pretty-write '(provide one:Observation) o)
      (pretty-write '(define unasked (string->uninterned-symbol "unasked")) o)
      (for ([c (in-list (remove-duplicates (for*/list ([t (in-list (reachable 'Observation))] [f (in-list (fields-of t))] #:when (eq? (ftype-tag (cadr f)) 'prim)) (ftype-prim-code (cadr f)))))])
        (pretty-write `(define-prim ,(sym "p:" c) ,c) o))
      (for ([t (in-list (reachable 'Observation))]) (pretty-write (reader-code t) o))
      (pretty-write (one-code 'Observation) o)
      (pretty-write `(install-readers! (hasheq ,@(append* (for/list ([t (reachable 'Observation)]) (list `',t (reader-name t)))))) o))))
