#lang racket/base
;;; readers-support.rkt — what the generated readers share (scratch; section 8, step 2): the rules
;;; of from-json's lenient read that do not depend on a type, written once. The rare paths (a
;;; `_name` alone, a contained resource of another type) are read here at run time, as from-json
;;; reads them.
(require racket/set
         (only-in fhir/model/node fhir fhir? fhir-fields)
         (only-in (submod fhir/model/node unchecked) lazy-fhir)
         (only-in fhir/model/base element? element-extension)
         fhir/result/result
         (only-in fhir/serialize/read-json jnum? jnum-lexeme jnum-value strip-jnum)
         (only-in fhir/serialize/from-json from-json)
         (only-in fhir/model/schema
                  type-schema-parent type-schema-fields
                  schema-field-name schema-field-min schema-field-max schema-field-ftype
                  card->kind ftype-tag ftype-prim-code ftype-type-name
                  inherited-field-names inherited-field-ftype inherited-field-min inherited-field-max)
         (only-in (submod fhir/model/registry unchecked)
                  type-schema-of type-registered? constructor-of absent-constructor-of))
(provide fail define-prim nth-sib sibling-of underscore-of underscore-key? read-contained
         absent-pass finish install-readers! strip-jnum fields-of absent-field)

(define fail (string->uninterned-symbol "fail"))
(define readers (hasheq))
(define (install-readers! h) (set! readers h))

;; fields-of : symbol -> (listof (list name ftype kind))   as from-json's build-field-index
(define (fields-of type)
  (let loop ([sch (type-schema-of type)] [acc '()] [seen (seteq)])
    (define-values (acc2 seen2)
      (for/fold ([acc acc] [seen seen]) ([f (in-list (type-schema-fields sch))])
        (define n (schema-field-name f))
        (if (set-member? seen n) (values acc seen)
            (values (cons (list n (schema-field-ftype f) (card->kind (schema-field-min f) (schema-field-max f))) acc)
                    (set-add seen n)))))
    (define parent (type-schema-parent sch))
    (define psch (type-schema-of parent))
    (if psch
        (loop psch acc2 seen2)
        (reverse
         (for/fold ([acc acc2]) ([fn (in-list (inherited-field-names parent))] #:unless (set-member? seen2 fn))
           (cons (list fn (inherited-field-ftype fn) (card->kind (inherited-field-min fn) (inherited-field-max fn))) acc))))))

(define (unwrap r) (if (ok? r) (ok-value r) fail))
(define (sib-id sib) (and (hash? sib) (let ([v (hash-ref sib 'id #f)]) (and (string? v) v))))
(define (sib-ext sib)
  (define raw (if (hash? sib) (hash-ref sib 'extension '()) '()))
  (cond [(null? raw) '()]
        [(not (and (list? raw) (type-registered? 'Extension))) (strip-jnum raw)]
        [else (define rx (hash-ref readers 'Extension))
              (for/list ([e (in-list raw)]) (let ([r (rx e)]) (if (eq? r fail) (strip-jnum e) r)))]))

;; (define-prim name code): the reader of one value of a primitive type
(define-syntax-rule (define-prim name code)
  (define name
    (let* ([c (string->symbol code)]
           [ctor (constructor-of c)]
           [actor (absent-constructor-of c)]
           [decimal? (equal? code "decimal")])
      (lambda (js sib)
        (cond [(eq? js 'null) (if actor (actor #:id (sib-id sib) #:extension (sib-ext sib)) 'null)]
              [(or (hash? js) (list? js)) fail]
              [(not ctor) (strip-jnum js)]
              [else
               (define raw (if decimal?
                               (cond [(jnum? js) (jnum-lexeme js)] [(number? js) (number->string js)] [else js])
                               (if (jnum? js) (jnum-value js) js)))
               (unwrap (ctor raw #:id (sib-id sib) #:extension (sib-ext sib)))])))))

(define (nth-sib sib i)
  (and (list? sib) (< i (length sib)) (let ([s (list-ref sib i)]) (and (hash? s) s))))
(define (sibling-of js u) (if (hash-has-key? js u) (list (cons u (hash-ref js u))) '()))

(define underscored (hasheq))
(define (underscore-of k)
  (or (hash-ref underscored k #f)
      (let ([u (string->symbol (string-append "_" (symbol->string k)))])
        (set! underscored (hash-set underscored k u)) u)))
(define bases (hasheq))
(define (underscore-base k)
  (define known (hash-ref bases k 'unknown))
  (cond [(not (eq? known 'unknown)) known]
        [else (define s (symbol->string k))
              (define b (and (positive? (string-length s)) (char=? (string-ref s 0) #\_) (string->symbol (substring s 1))))
              (set! bases (hash-set bases k b)) b]))
(define (underscore-key? k) (and (underscore-base k) #t))

;; read-contained : json -> value | fail   a resource inside a resource
(define (read-contained js)
  (cond [(not (and (hash? js) (hash-ref js 'resourceType #f))) (strip-jnum js)]
        [else
         (define rt (hash-ref js 'resourceType))
         (define r (and (string? rt) (hash-ref readers (string->symbol rt) #f)))
         (cond [r (r js)]
               [else (define res (from-json js #:lenient? #t)) (if (ok? res) (ok-value res) fail)])]))

;; the generic value reader, for the rare paths
(define (value-of ft js sib)
  (case (ftype-tag ft)
    [(prim) (define c (string->symbol (ftype-prim-code ft)))
            (define ctor (constructor-of c))
            (cond [(eq? js 'null) (define ac (absent-constructor-of c))
                                  (if ac (ac #:id (sib-id sib) #:extension (sib-ext sib)) 'null)]
                  [(or (hash? js) (list? js)) fail]
                  [(not ctor) (strip-jnum js)]
                  [else (define raw (if (equal? (ftype-prim-code ft) "decimal")
                                        (cond [(jnum? js) (jnum-lexeme js)] [(number? js) (number->string js)] [else js])
                                        (if (jnum? js) (jnum-value js) js)))
                        (unwrap (ctor raw #:id (sib-id sib) #:extension (sib-ext sib)))])]
    [(type) (define tn (ftype-type-name ft))
            (cond [(not (type-registered? tn)) (strip-jnum js)]
                  [(hash-ref readers tn #f) => (lambda (r) (r js))]
                  [else (define res (from-json js #:type tn #:lenient? #t)) (if (ok? res) (ok-value res) fail)])]
    [(resource) (read-contained js)]
    [else (strip-jnum js)]))

;; absent-pass : type json fields unknown failed -> node   the value-less primitives, as
;; lenient-fields reads them: a `_name` whose base has no value
(define indexes (make-hasheq))
(define (index-of t) (hash-ref! indexes t (lambda () (for/hasheq ([f (fields-of t)]) (values (car f) (cdr f))))))
(define (absent-pass t js fields unknown failed)
  (define unders (for/hasheq ([(k v) (in-hash js)] #:when (underscore-key? k)) (values (underscore-base k) v)))
  (define-values (fields* failed*)
    (for/fold ([fields fields] [failed failed]) ([(base sibval) (in-hash unders)] #:unless (hash-has-key? js base))
      (define spec (hash-ref (index-of t) base #f))
      (define r (and spec
                     (let ([ft (car spec)] [kind (cadr spec)])
                       (if (eq? kind 'list)
                           (let loop ([ss (if (list? sibval) sibval (list sibval))] [acc '()])
                             (if (null? ss) (reverse acc)
                                 (let ([x (value-of ft 'null (and (hash? (car ss)) (car ss)))])
                                   (if (eq? x fail) fail (loop (cdr ss) (cons x acc))))))
                           (value-of ft 'null (and (hash? sibval) sibval))))))
      (if (and spec (not (eq? r fail)))
          (values (hash-set fields base r) failed)
          (values fields (cons (cons (underscore-of base) (hash-ref js (underscore-of base))) failed)))))
  (finish t fields* (append (reverse unknown) (reverse failed*))))

;; finish : type fields drops -> node
(define (finish t fields drops)
  (define ds (filter (lambda (d) (not (eq? (cdr d) 'null))) drops))
  (if (null? ds) (fhir t fields) (lazy-fhir t (lambda () (values fields ds)))))

;; absent-field : type name sibval -> value | fail   a field given by its `_name` alone
(define (absent-field t base sibval)
  (define spec (hash-ref (index-of t) base #f))
  (if (not spec) fail
      (let ([ft (car spec)] [kind (cadr spec)])
        (if (eq? kind 'list)
            (let loop ([ss (if (list? sibval) sibval (list sibval))] [acc '()])
              (if (null? ss) (reverse acc)
                  (let ([x (value-of ft 'null (and (hash? (car ss)) (car ss)))])
                    (if (eq? x fail) fail (loop (cdr ss) (cons x acc))))))
            (value-of ft 'null (and (hash? sibval) sibval))))))
