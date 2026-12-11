#lang racket/base
;; CQL: (1) populations of two QI-Core measures, each MADiE case copied 60 times, a patient at a time
;; through one linker (cql's own population-bench, timed by CPU outside collection, the least round);
;; (2) eight decision-support rules over three whole patients (3,398 to 54,427 records, synthetic, in
;; MIMIC's shape). Each tree's default evaluator.
(require racket/list racket/format json
         (only-in cql/run library-linker directory-resolver caching-resolver valuesets->terminology
                  read-json-files cql-value resources->data measure-populations)
         (only-in cql/interp rlib-value) "common.rkt")
(define root (collection-file-path "tests/vendor/qicore-2024" "cql"))
(define (cases-of measure-name)
  (for/list ([d (in-list (directory-list (build-path root "tests" measure-name) #:build? #t))] #:when (directory-exists? d))
    (define jsons (for/list ([f (in-list (directory-list d #:build? #t))] #:when (regexp-match? #rx"[.]json$" f)) (call-with-input-file f read-json)))
    (define report (findf (lambda (r) (equal? (hash-ref r 'resourceType) "MeasureReport")) jsons))
    (list (remove report jsons) (hash-ref (hash-ref report 'period) 'start) (hash-ref (hash-ref report 'period) 'end))))
(define (copy rs tag)
  (define (walk v)
    (cond [(hash? v) (for/hasheq ([(k x) (in-hash v)])
                       (values k (if (and (memq k '(id reference)) (string? x) (not (regexp-match? #rx"^(http|urn:)" x))) (format "~a-~a" x tag) (walk x))))]
          [(list? v) (map walk v)] [else v]))
  (map walk rs))
(define (population measure-name copies)
  (define cases (cases-of measure-name)) (define c0 (car cases))
  (define period (format "Interval[@~aT00:00:00.000Z, @~aT23:59:59.999Z]" (cadr c0) (caddr c0)))
  (define resolver (caching-resolver (directory-resolver (build-path root "elm-corpus" "ecqm-content-qicore-2024"))))
  (define measure (call-with-input-file (build-path root "measure" (format "~a.json" measure-name)) read-json))
  (define link (library-linker (resolver (string->symbol measure-name) #f) #:resolver resolver #:offset 0
                               #:valuesets (valuesets->terminology (read-json-files (build-path root "valueset")))
                               #:parameters (hash "Measurement Period" (cql-value period #:offset 0))))
  (define patients (for*/list ([(c i) (in-indexed cases)] [k (in-range copies)]) (resources->data (copy (car c) (format "c~ak~a" i k)))))
  (define (run) (for ([p (in-list patients)]) (measure-populations measure (link p))))
  (report (format "cql measure ~a (per patient; ~a patients)" measure-name (length patients)) (/ (* 1000 (least 7 1 run)) (length patients)) "µs"))
(population "ControllingHighBloodPressureFHIR" 60)
(population "BreastCancerScreeningFHIR" 60)
(define rules '("Potassium Results" "Latest Potassium Value" "Any High Potassium" "Stays With High Potassium"
                "Creatinine Count" "Low Hemoglobin" "Observation Count" "Lab Count"))
;; whole patients in the shape of MIMIC-IV on FHIR (the demo is not vendored): a Patient, Encounters with
;; periods, Observations of laboratory items and chart events, seeded, so the same on every run
(define (pad n) (~r n #:min-width 2 #:pad-string "0"))
(define (stamp mins) ; minutes since 2110-01-01
  (define d (quotient mins 1440)) (define m (remainder mins 1440))
  (define y (+ 2110 (quotient d 336))) (define dy (remainder d 336))
  (format "~a-~a-~aT~a:~a:00-05:00" y (pad (add1 (quotient dy 28))) (pad (add1 (remainder dy 28))) (pad (quotient m 60)) (pad (remainder m 60))))
(define lab "http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-labitems")
(define chart "http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items")
(define cat "http://terminology.hl7.org/CodeSystem/observation-category")
(define (patient id records encounters seed)
  (random-seed seed)
  (define pid (format "p~a" seed))
  (define pref (hasheq 'reference (format "Patient/~a" pid)))
  (define span (* 1440 336 3))
  (define encs (for/list ([i encounters])
                 (define s (random span)) (define e (+ s 60 (random (* 1440 14))))
                 (hasheq 'resourceType "Encounter" 'id (format "~a-e~a" pid i) 'status "finished"
                         'class (hasheq 'system "http://terminology.hl7.org/CodeSystem/v3-ActCode" 'code (if (zero? (random 3)) "EMER" "IMP"))
                         'subject pref 'period (hasheq 'start (stamp s) 'end (stamp e)))))
  (define labs (append '("50971" "50912" "51222") (for/list ([k 200]) (number->string (+ 50800 k)))))
  (define obs (for/list ([i (- records encounters 1)])
                (define labq (< (random) 0.4))
                (define code (if labq (if (< (random) 0.3) (list-ref labs (random 3)) (list-ref labs (random (length labs)))) (number->string (+ 220000 (random 300)))))
                (define t (random span))
                (define enc (and (positive? encounters) (< (random) 0.7) (list-ref encs (random encounters))))
                (for/fold ([h (hasheq 'resourceType "Observation" 'id (format "~a-o~a" pid i)
                                      'status (if (< (random) 0.95) "final" "preliminary")
                                      'category (list (hasheq 'coding (list (hasheq 'system cat 'code (if labq "laboratory" "vital-signs")))))
                                      'code (hasheq 'coding (list (hasheq 'system (if labq lab chart) 'code code)))
                                      'subject pref 'effectiveDateTime (stamp t))])
                          ([_ 1])
                  (let* ([h (if enc (hash-set h 'encounter (hasheq 'reference (format "Encounter/~a" (hash-ref enc 'id)))) h)]
                         [r (random)])
                    (cond [(< r 0.9) (hash-set h 'valueQuantity (hasheq 'value (/ (round (* 100 (* 10 (random)))) 100.0) 'unit "mEq/L"))]
                          [(< r 0.95) (hash-set h 'valueString "see note")]
                          [else h])))))
  (cons (hasheq 'resourceType "Patient" 'id pid 'gender "female" 'birthDate "2050-01-01") (append encs obs)))
(define cds (collection-file-path "tests/cds-bench" "cql"))
(define resolver (caching-resolver (directory-resolver cds)))
(define link (library-linker (resolver 'CdsRules #f) #:resolver resolver #:offset 0))
(for ([spec (in-list '((3398 20 1) (6180 35 2) (54427 120 3)))])
  (define records (patient #f (car spec) (cadr spec) (caddr spec)))
  (define (run) (define rl (link (resources->data records))) (for ([d rules]) (rlib-value rl d)))
  (report (format "cql eight rules over one patient of ~a records" (length records)) (least 5 1 run) "ms"))
