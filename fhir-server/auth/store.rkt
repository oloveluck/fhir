#lang racket/base

;;; auth/store.rkt — what the authorization server keeps between requests: tables whose entries
;;; may expire, safe to use from the server's threads (each request is answered on its own).
;;;
;;; RFC 6749 4.1.2: an authorization code "MUST NOT be used more than once"; client-confidential-
;;; asymmetric.md: a `jti` is not to be accepted twice. A look-up followed by a removal lets two
;;; requests at once both pass, so `store-take!` and `store-claim!` decide under the table's lock.
;;; An expired entry is never answered, and expired entries are swept when the table has doubled
;;; since the last sweep, so a table holds what is live and at most as much again.
;;;
;;; A Store is (store lock table sweep-at)
;;;   table : mutable hash key -> (cons value expires)   expires: seconds, or #f for never
;;;   sweep-at : the size at which put! sweeps next

(require racket/contract)

(provide
 (contract-out
  [make-store (-> store?)]
  [store? (-> any/c boolean?)]
  ;; store-put! : Store key value expires now -> void
  [store-put! (-> store? any/c any/c (or/c real? #f) real? void?)]
  ;; store-ref : Store key now -> value | #f   a live entry
  [store-ref (-> store? any/c real? any/c)]
  ;; store-take! : Store key now -> value | #f   a live entry, removed: one caller gets it
  [store-take! (-> store? any/c real? any/c)]
  ;; store-claim! : Store key value expires now -> boolean   put the entry when no live one has
  ;;   the key, and say whether it was put: one caller gets #t
  [store-claim! (-> store? any/c any/c (or/c real? #f) real? boolean?)]
  ;; store-count : Store -> natural   entries held, live or not yet swept
  [store-count (-> store? exact-nonnegative-integer?)]))

(struct store (lock table [sweep-at #:mutable]))

(define least-sweep 64)

(define (make-store) (store (make-semaphore 1) (make-hash) least-sweep))

(define (locked s thunk) (call-with-semaphore (store-lock s) thunk))

(define (live? entry now) (let ([exp (cdr entry)]) (or (not exp) (> exp now))))

;; live : Store key now -> (cons value expires) | #f   (under the lock) an expired entry removed
(define (live s key now)
  (define e (hash-ref (store-table s) key #f))
  (cond [(not e) #f]
        [(live? e now) e]
        [else (hash-remove! (store-table s) key) #f]))

;; put : (under the lock) the entry set, and a sweep when the table has doubled
(define (put s key value expires now)
  (hash-set! (store-table s) key (cons value expires))
  (when (>= (hash-count (store-table s)) (store-sweep-at s))
    (for ([k (in-list (for/list ([(k e) (in-hash (store-table s))] #:unless (live? e now)) k))])
      (hash-remove! (store-table s) k))
    (set-store-sweep-at! s (max least-sweep (* 2 (hash-count (store-table s)))))))

(define (store-put! s key value expires now) (locked s (lambda () (put s key value expires now))))

(define (store-ref s key now) (locked s (lambda () (let ([e (live s key now)]) (and e (car e))))))

(define (store-take! s key now)
  (locked s (lambda () (let ([e (live s key now)]) (and e (hash-remove! (store-table s) key) (car e))))))

(define (store-claim! s key value expires now)
  (locked s (lambda () (and (not (live s key now)) (begin (put s key value expires now) #t)))))

(define (store-count s) (hash-count (store-table s)))

(module+ test
  (require rackunit)
  (define s (make-store))
  (store-put! s 'a 1 10 0)
  (check-equal? (store-ref s 'a 5) 1)
  (check-false (store-ref s 'a 10) "expired at its time")
  (check-equal? (store-count s) 0 "an expired entry looked at is removed")
  (store-put! s 'b 2 #f 0)
  (check-equal? (store-take! s 'b 100) 2)
  (check-false (store-take! s 'b 100) "taken once")
  (check-true (store-claim! s 'j 'x 50 0))
  (check-false (store-claim! s 'j 'y 50 10) "claimed while live")
  (check-true (store-claim! s 'j 'z 80 60) "claimable again once expired")
  ;; a table of expired entries is swept as it grows
  (define t (make-store))
  (for ([i (in-range 1000)]) (store-put! t i i (+ i 1) i))
  (check-true (< (store-count t) 200) (format "~a held" (store-count t)))
  ;; one code, fifty threads at once: one of them takes it
  (define w (make-store))
  (store-put! w 'code 'grant 100 0)
  (define taken (box 0))
  (define count-lock (make-semaphore 1))
  (for-each thread-wait
            (for/list ([i 50])
              (thread (lambda () (when (store-take! w 'code 1)
                                   (call-with-semaphore count-lock (lambda () (set-box! taken (add1 (unbox taken))))))))))
  (check-equal? (unbox taken) 1))
