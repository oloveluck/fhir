#lang racket/base

;;; print.rkt — a resource written as the form that states it (the reverse of build.rkt), and a
;;; form as text.
;;;
;;; `resource->form` writes each entry of a sliced element by its slice's name where the guide's
;;; words for the slice hold in it, leaves out what the builder would put there by itself (the
;;; values a profile settles, the claim in meta.profile), and writes a code as a word. It answers
;;; a form only for a resource the words can state; `plain?` writes every value by its element.
;;; A caller holds the answer to the law: built again, the form is the resource (guide.rkt).

(require racket/list racket/string
         "build.rkt")

(provide resource->form form->text)

;; inexpressible : the words cannot state this value
(struct inexpressible ())
(define (give-up) (raise (inexpressible)))

;; word-safe? : string -> boolean   can a slice's name stand as a word of a form
(define (word-safe? name)
  (and (regexp-match? #px"^[A-Za-z_][A-Za-z0-9_.:/-]*$" name) (not (member name '("null" "unquote" "quote")))))

;; contains? : jsexpr pattern -> boolean   FHIR's pattern: every part of the pattern is in the value
(define (contains? v pattern)
  (cond [(hash? pattern) (and (hash? v) (for/and ([(k p) (in-hash pattern)]) (and (hash-has-key? v k) (contains? (hash-ref v k) p))))]
        [(list? pattern) (and (list? v) (for/and ([p (in-list pattern)]) (ormap (lambda (x) (contains? x p)) v)))]
        [else (equal? v pattern)]))

;; values-at : jsexpr (listof step) -> (listof jsexpr)   the values a path reaches, through lists
(define (values-at v steps)
  (cond [(null? steps) (list v)]
        [(list? v) (append-map (lambda (x) (values-at x steps)) v)]
        [(and (hash? v) (hash-has-key? v (string->symbol (car steps)))) (values-at (hash-ref v (string->symbol (car steps))) (cdr steps))]
        [else '()]))

;; resource->form : Structure object symbol [#:nested (object -> (cons symbol Structure) | #f)] [#:plain? b] -> Form | #f
;; `word`: the word that names the structure. `nested`: the word and Structure of a resource
;; inside this one. #f when the words cannot state the resource.
(define (resource->form s json word #:nested [nested (lambda (_) #f)] #:plain? [plain? #f])
  (define-values (default _fill) (defaults-of s))
  (define elements (element-shape s))
  (define none (gensym))

  ;; literal : Field value -> Item   a primitive's value as a form writes it
  (define (literal f v)
    (define code (hash-ref (hash-ref f 'type) 'primitive))
    (cond [(eq? v 'null) 'null]
          [(not (primitive-kind-ok? code v)) (give-up)]
          [(and (hash-ref f 'codes #f) (not (member v (hash-ref f 'codes)))) (give-up)]
          [(and (equal? code "code") (code-word? v)) (string->symbol v)]
          [else v]))

  ;; object-clauses : Shape object -> (listof Clause)
  (define (object-clauses shape obj)
    (unless (hash? obj) (give-up))
    (define fields (hash-ref shape 'elements))
    (define known
      (for*/hasheq ([f (in-list fields)] [k (in-list (list (hash-ref f 'name) (string-append "_" (hash-ref f 'name))))])
        (values (string->symbol k) #t)))
    (unless (for/and ([k (in-hash-keys obj)]) (hash-ref known k #f)) (give-up))
    (append*
     (for/list ([f (in-list fields)])
       (define name (hash-ref f 'name))
       (define key (string->symbol name))
       (define side (string->symbol (string-append "_" name)))
       (define v (hash-ref obj key none))
       (append
        (cond [(eq? v none) '()]
              ;; what the builder puts there by itself is not said
              [(and (not plain?) (>= (hash-ref f 'min) 1) (not (hash-has-key? obj side)) (equal? (default f) v)) '()]
              [else (field-clauses shape f v)])
        (if (hash-has-key? obj side) (side-clauses f (hash-ref obj side)) '())))))

  ;; field-clauses : Shape Field value -> (listof Clause)
  (define (field-clauses shape f v)
    (define name (string->symbol (hash-ref f 'name)))
    (define t (hash-ref f 'type))
    (define many? (hash-ref f 'many))
    (unless (eq? many? (list? v)) (give-up))
    (when (null? v) (give-up))
    (cond
      [(hash-ref t 'primitive #f)
       (list (cons name (map (lambda (x) (literal f x)) (if many? v (list v)))))]
      [(hash-ref t 'shape #f)
       => (lambda (n)
            (define sub (shape-of s n))
            (for/list ([entry (in-list (if many? v (list v)))])
              (or (and (not plain?) (slice-clause shape f entry))
                  (cons name (object-clauses sub entry)))))]
      [else
       (for/list ([entry (in-list (if many? v (list v)))])
         (define other (and (hash? entry) (string? (hash-ref entry 'resourceType #f)) (nested entry)))
         (define inner (and other (resource->form (cdr other) entry (car other) #:nested nested #:plain? plain?)))
         (cond [inner (list name inner)]
               [(hash? entry) (list name entry)]
               [else (give-up)]))]))

  ;; side-clauses : Field value -> (listof Clause)   `_name`
  (define (side-clauses f v)
    (define name (string->symbol (string-append "_" (hash-ref f 'name))))
    (unless (eq? (hash-ref f 'many) (list? v)) (give-up))
    (for/list ([entry (in-list (if (list? v) v (list v)))])
      (cond [(eq? entry 'null) (list name)]
            [else (let ([cs (object-clauses elements entry)]) (if (null? cs) (list name entry) (cons name cs)))])))

  ;; slice-clause : Shape Field object -> Clause | #f   the entry by the name of the first slice
  ;; whose words hold in it
  (define (slice-clause shape f entry)
    (for/or ([sl (in-list (hash-ref f 'slices '()))])
      (define word (slice-word shape f sl))
      (define sshape (slice-shape s f sl))
      (and sshape (word-safe? word) (hash? entry) (agrees? sl sshape entry)
           (with-handlers ([inexpressible? (lambda (_) #f)])
             (define clauses (object-clauses sshape entry))
             (define value-field (value-field-of sshape))
             (cond [(and value-field (= (length clauses) 1) (= (length (car clauses)) 2)
                         (eq? (car (car clauses)) (string->symbol (hash-ref value-field 'name)))
                         (not (pair? (cadr (car clauses)))) (not (hash? (cadr (car clauses)))))
                    (list (string->symbol word) (cadr (car clauses)))]
                   [else (cons (string->symbol word) clauses)])))))

  ;; agrees? : Slice Shape object -> boolean   the entry holds what tells the slice's entries from
  ;; the others: the values the guide says they hold, and what the slice's shape assigns
  (define (agrees? sl sshape entry)
    (and (for/and ([h (in-list (hash-ref sl 'holds '()))] #:when (hash-has-key? h 'value))
           (define found (values-at entry (string-split (hash-ref h 'path) ".")))
           (and (pair? found) (ormap (lambda (x) (contains? x (hash-ref h 'value))) found)))
         (for/and ([f (in-list (hash-ref sshape 'elements))])
           (define v (hash-ref entry (string->symbol (hash-ref f 'name)) none))
           (cond [(hash-has-key? f 'fixed) (equal? v (if (hash-ref f 'many) (list (hash-ref f 'fixed)) (hash-ref f 'fixed)))]
                 [(hash-has-key? f 'pattern) (and (not (eq? v none)) (contains? v (if (hash-ref f 'many) (list (hash-ref f 'pattern)) (hash-ref f 'pattern))))]
                 [else #t]))
         ;; a slice that says nothing of its entries names none of them
         (or (pair? (filter (lambda (h) (hash-has-key? h 'value)) (hash-ref sl 'holds '())))
             (for/or ([f (in-list (hash-ref sshape 'elements))]) (or (hash-has-key? f 'fixed) (hash-has-key? f 'pattern))))))

  ;; unstamped : object -> object   without the claim the builder makes by itself
  (define (unstamped obj)
    (define meta (hash-ref obj 'meta #f))
    (cond [(and (hash-ref s 'profile #f) (hash? meta) (equal? (hash-ref meta 'profile #f) (list (hash-ref s 'url #f))))
           (define rest (hash-remove meta 'profile))
           (if (zero? (hash-count rest)) (hash-remove obj 'meta) (hash-set obj 'meta rest))]
          [else obj]))

  (with-handlers ([inexpressible? (lambda (_) #f)])
    (define root (shape-of s (hash-ref s 'root)))
    (cons word (object-clauses root (unstamped (hash-remove json 'resourceType))))))

;; ---- text -------------------------------------------------------------------------------------------
;; form->text : Form [indent] [#:width n] -> string   a clause on one line when it fits, else its
;; items one to a line under its word
(define (form->text form [indent 0] #:width [width 100])
  (define flat (format "~s" form))
  (cond [(or (not (pair? form)) (not (symbol? (car form))) (<= (+ indent (string-length flat)) width)) flat]
        [else
         (define pad (make-string (+ indent 2) #\space))
         (string-append "(" (format "~s" (car form))
                        (apply string-append
                               (for/list ([item (in-list (cdr form))])
                                 (string-append "\n" pad (form->text item (+ indent 2) #:width width))))
                        ")")]))

(module+ test
  (require rackunit)
  (check-equal? (form->text '(a (b "x") (c 1 2))) "(a (b \"x\") (c 1 2))")
  (check-equal? (form->text '(a (b "x") (c 1 2)) #:width 10) "(a\n  (b \"x\")\n  (c 1 2))")
  (check-equal? (read (open-input-string (form->text '(a (b #hasheq((k . "v"))) (c null d:e)) #:width 12)))
                '(a (b #hasheq((k . "v"))) (c null d:e)))
  (check-true (contains? (hasheq 'coding (list (hasheq 'system "s" 'code "c" 'display "d")) 'text "t")
                         (hasheq 'coding (list (hasheq 'system "s" 'code "c")))))
  (check-false (contains? (hasheq 'coding (list (hasheq 'system "s" 'code "x"))) (hasheq 'coding (list (hasheq 'system "s" 'code "c")))))
  (check-equal? (values-at (hasheq 'coding (list (hasheq 'code "a") (hasheq 'code "b"))) '("coding" "code")) '("a" "b")))
