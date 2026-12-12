#lang racket/base

;;; coded-source-test.rkt — the store answers a patient's resources of a type BY CODE
;;; (store/data-source.rkt `coded`, the foundation's `data-source-coded`), and a CQL retrieve that
;;; names codes reads the store's index through it (cql's `coded-data`).
;;;
;;; The law: asked by code, the store gives every resource `of-patient` gives that holds one of the
;;; codes at the element, in `of-patient`'s order (it may give more; here it gives exactly those).
;;; It answers only where that pays — the patient holds more resources of the type than
;;; `coded-threshold` — and only where the type has a token parameter for exactly that element and
;;; a patient parameter; a code that a search value cannot hold as it stands is not asked. And
;;; `Library/$evaluate` over the store answers the same with the threshold at 0 (every retrieve by
;;; code a search) and beyond reach (every class read whole).
;;; The measurement that kept it is in store/data-source.rkt's header (the MIMIC-IV demo store).

(require rackunit racket/file racket/list
         fhir/r4/schemas fhir/data-source fhir/operation
         (only-in fhir/spec-package spec-package-path)
         "../store/fhir-sqlite.rkt" "../store/fhir-engine.rkt" "../store/ig-params.rkt" "../store/data-source.rkt")

(define core (spec-package-path "hl7.fhir.r4.core.tgz" #:optional? #t))
(define cql-operations (with-handlers ([exn:fail? (lambda (_) #f)]) (dynamic-require 'cql/operations '$evaluate)))

(cond
  [(not core) (printf "  the R4 core package is not installed: skipped\n")]
  [else
   (define dir (make-temporary-directory "coded-~a"))
   (define store (open-fhir-store (build-path dir "store.db")))
   (define catalog (search-params-from-package core))
   (define (put! r) (fhir-update! store r #:search-params catalog))
   (define loinc "http://loinc.org")
   (define (observation id patient . codings)
     (hasheq 'resourceType "Observation" 'id id 'status "final"
             'subject (hasheq 'reference (string-append "Patient/" patient))
             'code (hasheq 'coding (for/list ([c (in-list codings)])
                                     (if (pair? c) (hasheq 'system (car c) 'code (cdr c)) (hasheq 'code c))))
             'valueQuantity (hasheq 'value 7.5 'unit "%" 'system "http://unitsofmeasure.org" 'code "%")))
   (put! (hasheq 'resourceType "Patient" 'id "ann"))
   (put! (hasheq 'resourceType "Patient" 'id "bob"))
   ;; ann: a1 a3 a5 … hold 4548-4, the even ones 2339-0; one holds both, one a code with no system
   (for ([i (in-range 1 21)])
     (put! (observation (format "a~a" (if (< i 10) (format "0~a" i) i)) "ann"
                        (cons loinc (if (odd? i) "4548-4" "2339-0")))))
   (put! (observation "a21" "ann" (cons loinc "2339-0") (cons loinc "4548-4")))
   (put! (observation "a22" "ann" "4548-4"))
   (put! (observation "a23" "ann" (cons "http://example.org/local" "4548-4")))
   (put! (observation "b01" "bob" (cons loinc "4548-4")))
   (put! (hasheq 'resourceType "Encounter" 'id "e1" 'status "finished" 'class (hasheq 'code "AMB")
                 'subject (hasheq 'reference "Patient/ann")))

   (define ds (store->data-source store #:search-params catalog))
   (define coded (data-source-coded ds))
   (define (ids rs) (map (lambda (r) (hash-ref r 'id)) rs))
   (define (holding code) (filter (lambda (r) (for/or ([c (hash-ref (hash-ref r 'code) 'coding)]) (equal? (hash-ref c 'code #f) code)))
                                  ((data-source-of-patient ds) "Observation" "ann")))

   (test-case "the store says it answers by code"
     (check-true (procedure? coded)))

   (test-case "above the threshold: the patient's resources that hold the code, in of-patient's order"
     (parameterize ([coded-threshold 5])
       (check-equal? (ids (coded "Observation" "ann" "code" '("4548-4"))) (ids (holding "4548-4")))
       (check-equal? (length (coded "Observation" "ann" "code" '("4548-4"))) 13)        ; with the system-less and the local one
       (check-equal? (ids (coded "Observation" "ann" "code" '("2339-0"))) (ids (holding "2339-0")))
       (check-equal? (ids (coded "Observation" "ann" "code" '("4548-4" "2339-0")))
                     (ids ((data-source-of-patient ds) "Observation" "ann")))
       (check-equal? (coded "Observation" "ann" "code" '("nothing")) '())))

   (test-case "not answered: few resources, no parameter for the element, a code a search cannot hold"
     (check-false (coded "Observation" "ann" "code" '("4548-4")))                        ; 23 < 2000, the default
     (parameterize ([coded-threshold 5])
       (check-false (coded "Observation" "bob" "code" '("4548-4")))                      ; bob holds one
       (check-false (coded "Observation" "ann" "interpretation.coding" '("H")))          ; no parameter indexes exactly that
       (check-false (coded "Observation" "ann" "code" '("a,b")))
       (check-false (coded "Observation" "ann" "code" '("a|b")))
       (check-false (coded "Observation" "ann" "code" '()))
       (check-false (coded "Patient" "ann" "code" '("x")))
       (parameterize ([coded-limit 1])
         (check-false (coded "Observation" "ann" "code" '("4548-4" "2339-0"))))))

   (cond
     [(not cql-operations) (printf "  cql is not installed: the retrieve through the store is not run\n")]
     [else
      (define cql->library (dynamic-require 'cql/library 'cql->library))
      (define library
        (cql->library
         (string-append "library Labs version '1'\nusing FHIR version '4.0.1'\ninclude FHIRHelpers version '4.0.1'\n"
                        "codesystem \"LOINC\": 'http://loinc.org'\n"
                        "code \"A1c\": '4548-4' from \"LOINC\"\ncode \"Glucose\": '2339-0' from \"LOINC\"\n"
                        "context Patient\n"
                        "define \"A1cs\": [Observation: \"A1c\"]\n"
                        "define \"A1c ids\": \"A1cs\" O return O.id.value\n"
                        "define \"Glucose count\": Count([Observation: \"Glucose\"])\n"
                        "define \"First A1c\": First(\"A1cs\").id.value\n"
                        "define \"All\": Count([Observation])\n"
                        "define \"Encounters\": Count([Encounter])\n")
         #:library-base "http://example.org"))
      (define (evaluated patient threshold)
        (parameterize ([current-data-source ds] [coded-threshold threshold])
          (for/list ([p (in-list (hash-ref (apply-operation "Library/$evaluate" #:library library
                                                            #:subject (string-append "Patient/" patient)
                                                            #:expression (list "A1c ids" "Glucose count" "First A1c" "All" "Encounters"))
                                           'parameter))])
            (cons (hash-ref p 'name)
                  (for/first ([(k v) (in-hash p)] #:when (regexp-match? #rx"^_?value" (symbol->string k))) v)))))
      (test-case "Library/$evaluate over the store: by code as read whole"
        (for ([patient '("ann" "bob")])
          (define whole (evaluated patient 1000000))
          (check-equal? (evaluated patient 0) whole patient))
        (define ann (evaluated "ann" 0))
        ;; a coding with no system holds the code; one of another system does not
        (check-equal? (length (filter (lambda (p) (equal? (car p) "A1c ids")) ann)) 12)
        (check-equal? (cdr (assoc "Glucose count" ann)) 11)
        (check-equal? (cdr (assoc "First A1c" ann)) "a01")
        (check-equal? (cdr (assoc "All" ann)) 23))])

   (close-fhir-store store)
   (delete-directory/files dir)])
