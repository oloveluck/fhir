#lang racket/base
;;; reads.rkt — what a piece of a build read, recorded as it reads: the basis of incremental builds.
;;;
;;; A fragment is a function of the resource it is about and of whatever else its maker asked for on
;;; the way: another definition of the guide by its canonical, every resource of a type (a "used by"
;;; list), a file of an official run. A later build may keep the fragment exactly when none of
;;; those changed, so each thing asked for is recorded as a Read while the maker runs
;;; (`call/reads`), by the code that answers it (`read!`).
;;;
;;; Two rules keep the record true:
;;;   - a value kept from an earlier computation (a memo) brings the reads of that computation
;;;     with it: `tracked` keeps a function's answers with the reads each took and records them
;;;     again for every later asker;
;;;   - a Read names what was ASKED, found or not: a canonical nothing in the guide answers is
;;;     still a read, so a resource added later under that canonical is seen.
;;;
;;; Data:
;;;   A Read is one of
;;;     (cons 'url string)    a guide resource asked for by canonical (no `|version`), read whole
;;;     (cons 'ref string)    a guide resource "Type/id", read whole
;;;     (cons 'held string)   whether the guide holds a resource of this canonical or "Type/id", and which
;;;     (cons 'field string)  one top-level element of a guide resource: "<element> <Type/id>"
;;;     (cons 'snapshot string)  the snapshot the build generates for the guide's StructureDefinition "Type/id"
;;;     (cons 'type string)   every guide resource of a type
;;;     'all                  every guide resource
;;;     (cons 'names string)  which resources of a type the guide holds: each one's id, url and name
;;;     (cons 'file string)   a file of the project, by its path relative to the project
;;;   A Reads is a list of Reads with no repeat.
;;;
;;; A resource LOOKED UP on the way (a profile a table links to, a value set a binding names) is
;;; handed out `observed`: the same value, telling which of its top-level elements are read. A
;;; table that shows another profile's title depends on that title, not on the profile's elements,
;;; and is kept when only those change.

(require racket/contract)

(provide (contract-out
          [read! (-> read/c void?)]
          [call/reads (-> (-> any/c) (values any/c (listof read/c)))]
          [replay! (-> (listof read/c) void?)]
          [tracked (-> procedure? procedure?)]
          [kept/reads (-> hash? any/c (-> any/c) any/c)]
          [recording? (-> boolean?)]
          [without-reads (-> (-> any/c) any/c)]
          [observed (-> (and/c hash? immutable?) string? hash?)])
         read/c)

(define read/c
  (or/c 'all (cons/c (or/c 'url 'ref 'type 'names 'file 'held 'field 'snapshot) string?)))

;; the reads of the computation in hand: #f (nobody asks), or a table Read -> #t
(define current-reads (make-parameter #f))

;; recording? : -> boolean
(define (recording?) (and (current-reads) #t))

;; read! : Read -> void
(define (read! key)
  (define h (current-reads))
  (when h (hash-set! h key #t)))

;; without-reads : (-> X) -> X   a computation whose reads are nobody's (its caller records what it
;; stands for by another Read)
(define (without-reads thunk) (parameterize ([current-reads #f]) (thunk)))

;; observed : Resource string -> Resource   the resource "Type/id" as a value that tells what is
;; read of it: an element looked up, there or not, is a `field` Read; going through its elements
;; is a read of the whole (`ref`). One observed value a resource (it is found again by identity).
;; Not told, for nothing here can see it: how many elements it has, asked without a look-up.
(define observed-resources (make-weak-hasheq))
(define (observed r key)
  (hash-ref! observed-resources r
             (lambda ()
               (define fields (make-hasheq))
               (define whole (cons 'ref key))
               (define (as-is h k v) v)
               (chaperone-hash r
                               (lambda (h k)
                                 (define now (current-reads))
                                 (when now
                                   (hash-set! now (hash-ref! fields k (lambda () (cons 'field (format "~a ~a" k key)))) #t))
                                 (values k as-is))
                               (lambda (h k v) (values k v))
                               (lambda (h k) k)
                               (lambda (h k)
                                 (define now (current-reads))
                                 (when now (hash-set! now whole #t))
                                 k)))))

;; replay! : Reads -> void   the reads of a kept answer, for whoever uses it now
(define (replay! keys)
  (define h (current-reads))
  (when h (for ([k (in-list keys)]) (hash-set! h k #t))))

;; call/reads : (-> X) -> (values X Reads)   a computation with what it read; the reads are also
;; those of the computation around it
(define (call/reads thunk)
  (define h (make-hash))
  (define v (parameterize ([current-reads h]) (thunk)))
  (define keys (hash-keys h))
  (replay! keys)
  (values v keys))

;; tracked : (A … -> X) -> (A … -> X)   the function with its answers kept by its arguments
;; (equal?), each with the reads it took, which every later asker of that answer is given
(define (tracked f)
  (define kept (make-hash))
  (lambda args
    (define e (hash-ref kept args #f))
    (cond
      [e (replay! (cdr e)) (car e)]
      [else
       (define-values (v keys) (call/reads (lambda () (apply f args))))
       (hash-set! kept args (cons v keys))
       v])))

;; kept/reads : table key (-> X) -> X   the table's answer for the key, computed once with the
;; reads it took, which every asker is given
(define (kept/reads table key thunk)
  (define e (hash-ref table key #f))
  (cond
    [e (replay! (cdr e)) (car e)]
    [else
     (define-values (v keys) (call/reads thunk))
     (hash-set! table key (cons v keys))
     v]))

(module+ test
  (require rackunit racket/list)
  (let ([table (make-hasheq)])
    (let-values ([(v keys) (call/reads (lambda () (kept/reads table 'k (lambda () (read! 'all) 1))))])
      (check-equal? (list v keys) '(1 (all))))
    (let-values ([(v keys) (call/reads (lambda () (kept/reads table 'k (lambda () (error "computed twice")))))])
      (check-equal? (list v keys) '(1 (all)))))
  (define (sorted keys) (sort keys string<? #:key (lambda (k) (format "~s" k))))
  ;; nothing is recorded when nobody asks
  (check-false (recording?))
  (check-equal? (read! 'all) (void))
  ;; a computation's reads, once each
  (let-values ([(v keys) (call/reads (lambda () (read! (cons 'url "u")) (read! (cons 'url "u")) (read! 'all) 7))])
    (check-equal? v 7)
    (check-equal? (sorted keys) (sorted (list 'all (cons 'url "u")))))
  ;; an inner computation's reads are the outer one's too
  (let-values ([(v keys) (call/reads (lambda ()
                                       (let-values ([(w inner) (call/reads (lambda () (read! (cons 'ref "Patient/a")) 1))])
                                         (check-equal? inner (list (cons 'ref "Patient/a")))
                                         (read! (cons 'type "ValueSet"))
                                         w)))])
    (check-equal? (sorted keys) (sorted (list (cons 'ref "Patient/a") (cons 'type "ValueSet")))))
  ;; a kept answer brings its reads to a later asker, and is computed once
  (let* ([calls 0]
         [f (tracked (lambda (u) (set! calls (add1 calls)) (read! (cons 'url u)) (string-append u "!")))])
    (let-values ([(v keys) (call/reads (lambda () (f "a")))])
      (check-equal? (list v keys) (list "a!" (list (cons 'url "a")))))
    (let-values ([(v keys) (call/reads (lambda () (f "a")))])
      (check-equal? (list v keys) (list "a!" (list (cons 'url "a")))))
    (check-equal? calls 1)
    (check-equal? (f "a") "a!"))
  ;; an observed resource: the same value, each element looked up told, a walk told as the whole
  (let* ([r (hasheq 'id "a" 'title "T" 'differential (hasheq 'element '()))]
         [o (observed r "StructureDefinition/a")])
    (check-eq? (observed r "StructureDefinition/a") o)
    (check-equal? o r)
    (let-values ([(v keys) (call/reads (lambda () (list (hash-ref o 'title) (hash-ref o 'name #f))))])
      (check-equal? v '("T" #f))
      (check-equal? (sorted keys) (sorted (list (cons 'field "title StructureDefinition/a") (cons 'field "name StructureDefinition/a")))))
    (let-values ([(v keys) (call/reads (lambda () (hash-keys o)))])
      (check-not-false (member (cons 'ref "StructureDefinition/a") keys)))
    ;; with an element set it still tells
    (let-values ([(v keys) (call/reads (lambda () (hash-ref (hash-set o 'x 1) 'id)))])
      (check-equal? (list v keys) (list "a" (list (cons 'field "id StructureDefinition/a")))))
    ;; nobody asks: nothing is told, the value is the same
    (check-equal? (hash-ref o 'title) "T")
    (let-values ([(v keys) (call/reads (lambda () (without-reads (lambda () (hash-ref o 'title)))))])
      (check-equal? (list v keys) '("T" ())))))
