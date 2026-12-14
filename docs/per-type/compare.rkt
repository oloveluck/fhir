#lang racket/base
;;; compare.rkt — step 2: the generated readers held to today's lenient read with every field read
;;; (`equal?` nodes, the same node-drops), over the material and over copies with one change each;
;;; then W-read timed both ways.   racket compare.rkt [rounds]
(require racket/list racket/format
         (only-in fhir/r4/schemas)
         (only-in fhir/serialize/lenient node-drops)
         "baseline.rkt" "readers.rkt"
         (only-in fhir/serialize/from-json from-json) (only-in fhir/result/result ok-value) (only-in fhir/model/node fhir-ref no-field) (only-in (submod fhir/model/node unchecked) lazy-fhir make-reader) "lazy-readers.rkt" (only-in "readers-support.rkt" fields-of))

;; changed : json natural -> (listof json)   copies with one change each
(define (changed js i)
  (define first-key (for/first ([k (in-list (sort (hash-keys js) symbol<?))] #:unless (eq? k 'resourceType)) k))
  (filter values
          (list (hash-set js 'notAnElement (list 1 "x"))                       ; a key the type lacks
                (hash-set js 'status 42)                                     ; a value that does not read
                (and (hash-ref js 'effectiveDateTime #f) (hash-set js 'effectiveDateTime "12/31/2020"))
                (hash-set js 'issued "2020-02-30T10:00:00Z")                ; a day the calendar lacks
                (hash-set (hash-remove js 'status) '_status (hasheq 'extension (list (hasheq 'url "http://e/x" 'valueString "s"))))
                (hash-set js '_status (hasheq 'id "s1"))                      ; a sibling beside a value
                (hash-set js '_nothing (hasheq 'id "n"))                      ; a `_name` of no element
                (hash-set js 'code (list (hash-ref js 'code (hasheq))))       ; a list where one belongs
                (hash-set js 'category (hasheq 'text "one"))                  ; one where a list belongs
                (hash-set js 'contained (list (hasheq 'resourceType "Patient" 'id "p" 'gendr "x")
                                              (hasheq 'resourceType "Observation" 'id "o" 'status "final" 'bogus 1)))
                (let ([c (hash-ref js 'code #f)])                            ; a coding's code a number
                  (and (hash? c) (pair? (hash-ref c 'coding '()))
                       (hash-set js 'code (hash-set c 'coding (cons (hash-set (car (hash-ref c 'coding)) 'code 7) (cdr (hash-ref c 'coding)))))))
                (and first-key (hash-remove js first-key)))))

(define (same? js)
  (define a (read-all js))
  (define b (read-observation js))
  (and (equal? a b) (equal? (node-drops a) (node-drops b))))

(module+ main
  (define rounds (let ([a (current-command-line-arguments)]) (if (> (vector-length a) 0) (string->number (vector-ref a 0)) 5)))
  (define cases (append jsons (append* (for/list ([j (in-list jsons)] [i (in-naturals)] #:when (zero? (modulo i 5))) (changed j i)))))
  (define bad (for/list ([j (in-list cases)] #:unless (same? j)) j))
  (printf "held: ~a of ~a the same (~a resources, ~a changed copies)\n"
          (- (length cases) (length bad)) (length cases) (length jsons) (- (length cases) (length jsons)))
  (unless (null? bad) (printf "first differing: ~s\n" (car bad)))
  (define (cpu thunk)
    (collect-garbage 'minor)
    (define t0 (current-process-milliseconds)) (define g0 (current-gc-milliseconds))
    (thunk)
    (- (current-process-milliseconds) t0 (- (current-gc-milliseconds) g0)))
  (define (lazy/g j) (define one (one:Observation j))
    (lazy-fhir 'Observation (make-reader (lambda () (error "not used")) one (lambda () (hasheq)) (lambda () '()))))
  (define (four/g j) (define n (lazy/g j)) (for ([f '(status code subject effectiveDateTime)]) (fhir-ref n f)))
  (define names (map car (fields-of 'Observation)))
  (define lazy-bad (for*/sum ([j (in-list cases)] [f (in-list names)])
                     (define a (fhir-ref (ok-value (from-json j #:lenient? #t)) f no-field))
                     (define b (fhir-ref (lazy/g j) f no-field))
                     (if (equal? a b) 0 1)))
  (printf "lazy, field by field: ~a differing (field, case) pairs of ~a\n" lazy-bad (* (length names) (length cases)))
  (define (four j) (define n (ok-value (from-json j #:lenient? #t))) (for ([f '(status code subject effectiveDateTime)]) (fhir-ref n f)))
  (define arms (list (cons 'today (lambda () (for ([j (in-list jsons)]) (read-all j))))
                     (cons 'today-4-fields (lambda () (for ([j (in-list jsons)]) (four j))))
                     (cons 'generated-4-fields (lambda () (for ([j (in-list jsons)]) (four/g j))))
                     (cons 'generated (lambda () (for ([j (in-list jsons)]) (read-observation j))))))
  (for ([a arms]) ((cdr a)) ((cdr a)))
  (define times (make-hasheq))
  (for ([r (in-range rounds)])
    (for ([a (in-list (if (even? r) arms (reverse arms)))])
      (hash-update! times (car a) (lambda (l) (cons (cpu (cdr a)) l)) '())))
  (for ([a arms])
    (printf "~a ~a µs a resource\n" (~a (car a) #:width 10)
            (~r (/ (* 1000.0 (apply min (hash-ref times (car a)))) (length jsons)) #:precision 2))))
