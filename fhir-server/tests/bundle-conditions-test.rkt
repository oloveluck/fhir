#lang racket/base

;;; bundle-conditions-test.rkt — the conditions a Bundle's entries carry
;;; (https://hl7.org/fhir/http.html#trules): `ifNoneExist` on a create and `ifMatch` on an update or
;;; delete. Neither was read: a Bundle sent twice stored its patients twice, and an update over a
;;; version somebody else had replaced went through.

(require rackunit racket/file racket/string
         fhir/r4/schemas
         fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/bundle)

(define tmp (make-temporary-file "bundle-conditions-~a.db"))
(define store (open-fhir-store tmp))

(define (bundle type . entries) (hasheq 'resourceType "Bundle" 'type type 'entry entries))
(define (patient mrn #:urn [urn #f] #:if-none-exist [criteria #f])
  (define e (hasheq 'resource (hasheq 'resourceType "Patient" 'identifier (list (hasheq 'system "urn:mrn" 'value mrn)))
                    'request (let ([q (hasheq 'method "POST" 'url "Patient")])
                               (if criteria (hash-set q 'ifNoneExist criteria) q))))
  (if urn (hash-set e 'fullUrl urn) e))
(define (observation of)
  (hasheq 'resource (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'subject (hasheq 'reference of))
          'request (hasheq 'method "POST" 'url "Observation")))
(define (responses b) (map (lambda (e) (hash-ref e 'response)) (hash-ref (process-bundle! store b) 'entry)))
(define (statuses b) (map (lambda (r) (hash-ref r 'status)) (responses b)))
(define (patients mrn) (fhir-search store "Patient" (list (cons "identifier" (string-append "urn:mrn|" mrn)))))
(define (subjects) (for/list ([o (fhir-search store "Observation" '())]) (hash-ref (hash-ref o 'subject) 'reference)))

(test-case "a transaction sent twice makes its patient once, and both observations are theirs"
  (define b (bundle "transaction" (patient "1" #:urn "urn:uuid:p" #:if-none-exist "identifier=urn:mrn|1")
                    (observation "urn:uuid:p")))
  (check-equal? (statuses b) '("201 Created" "201 Created"))
  (define again (responses b))
  (check-equal? (map (lambda (r) (hash-ref r 'status)) again) '("200 OK" "201 Created"))
  (define ann (car (patients "1")))
  (check-equal? (length (patients "1")) 1)
  (check-equal? (hash-ref (car again) 'location) (format "Patient/~a/_history/1" (hash-ref ann 'id)))
  (check-equal? (subjects) (list (format "Patient/~a" (hash-ref ann 'id)) (format "Patient/~a" (hash-ref ann 'id)))))

(test-case "the criteria as FHIR lets them be written"
  (for ([c '("?identifier=urn:mrn|1" "Patient?identifier=urn:mrn|1" "identifier=urn%3Amrn%7C1")])
    (check-equal? (statuses (bundle "batch" (patient "1" #:if-none-exist c))) '("200 OK") c)))

(test-case "two entries that ask for one patient are one create, in a transaction and in a batch"
  (for ([type '("transaction" "batch")] [mrn '("2" "3")])
    (define c (string-append "identifier=urn:mrn|" mrn))
    (check-equal? (statuses (bundle type (patient mrn #:if-none-exist c) (patient mrn #:if-none-exist c)))
                  '("201 Created" "200 OK"))
    (check-equal? (length (patients mrn)) 1))
  ;; written differently: a batch's entries are one after another, so the second finds the first
  (check-equal? (statuses (bundle "batch" (patient "4") (patient "4" #:if-none-exist "identifier=urn:mrn|4")))
                '("201 Created" "200 OK")))

(test-case "criteria that find several, or that cannot be searched, write nothing"
  (void (process-bundle! store (bundle "batch" (patient "5") (patient "5"))))
  (define several (bundle "transaction" (patient "6") (patient "5" #:if-none-exist "identifier=urn:mrn|5")))
  (check-exn #rx"entry 1 [(]ifNoneExist: identifier=urn:mrn[|]5[)]: 2 Patient resources match" (lambda () (process-bundle! store several)))
  (check-equal? (patients "6") '())
  (check-equal? (statuses (hash-set several 'type "batch")) '("201 Created" "412 Precondition Failed"))
  (check-exn #rx"cannot search Patient by shoe" (lambda () (process-bundle! store (bundle "transaction" (patient "7" #:if-none-exist "shoe=9")))))
  (check-exn #rx"no search parameter" (lambda () (process-bundle! store (bundle "transaction" (patient "7" #:if-none-exist "")))))
  (check-equal? (patients "7") '()))

(test-case "ifMatch: an update or delete over another version is refused, whole in a transaction"
  (define id (hash-ref (car (patients "1")) 'id))
  (define (write method if-match)
    (hasheq 'resource (hasheq 'resourceType "Patient" 'id id 'gender "female")
            'request (hasheq 'method method 'url (string-append "Patient/" id) 'ifMatch if-match)))
  (check-equal? (statuses (bundle "transaction" (write "PUT" "W/\"1\""))) '("200 OK"))
  (check-exn #rx"the current version is W/\"2\"" (lambda () (process-bundle! store (bundle "transaction" (patient "8") (write "PUT" "W/\"1\"")))))
  (check-equal? (patients "8") '())
  (check-equal? (statuses (bundle "batch" (write "DELETE" "W/\"1\""))) '("412 Precondition Failed"))
  (check-not-false (fhir-read store "Patient" id))
  (check-equal? (statuses (bundle "batch" (write "DELETE" "W/\"2\""))) '("204 No Content")))

(close-fhir-store store)
(for ([suffix '("" "-wal" "-shm")])
  (define f (string-append (path->string tmp) suffix))
  (when (file-exists? f) (delete-file f)))
