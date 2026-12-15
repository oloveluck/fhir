#lang racket/base

;;; tests/build-agent.rkt — a stand-in for the coding agent `raco fhir-server build` calls, for the
;;; school guide of tests/build-test.rkt. It reads the prompt on standard input, as an agent does,
;;; and plays the pass the prompt asks for. The TEST pass writes tests for each statement it
;;; recognises: a pupil has a birth date; no second completed dose of one vaccine; a completed dose
;;; says when (R4 requires it: the generated server holds it); doses are found by patient (a
;;; search); $dose-count. The CODE pass writes a Racket rule, a CQL rule (it reads the patient's
;;; other records) and Racket for the operation, and declines anything else. The REVIEW pass agrees
;;; with each decline but one given the stand-in's stock reason for a statement about a nurse.
;;; Deterministic, so the build can be tested.
;;;
;;;   racket build-agent.rkt [careless]
;;; careless, in a first build (no build.lock yet): the test pass writes a wrong doses test, which
;;; the code pass disputes; the code pass's birth-date rule refuses every pupil (the guide's own
;;; example among them) and it deletes one of the test pass's files. Told so, each pass puts it
;;; right the round after.
;;; Every call is counted in .build/agent-calls.

(require racket/string racket/file racket/list racket/port json)

;; raco test runs this, not the stand-in (which reads standard input)
(module test racket/base)

(define prompt (port->string (current-input-port)))
(define careless? (and (member "careless" (vector->list (current-command-line-arguments))) (not (file-exists? "build.lock"))))
(define first-code? (not (file-exists? "rules/pupil.rkt")))   ; the code pass has not run yet
(define pass (cond [(regexp-match? #rx"^# Tests for" prompt) 'tests]
                   [(regexp-match? #rx"^# Review of declined" prompt) 'review]
                   [else 'code]))

(make-directory* ".build")
(display-to-file "x" ".build/agent-calls" #:exists 'append)

;; statements : (listof (list id text))
(define statements
  (map (lambda (m) (list (cadr m) (caddr m)))
       (regexp-match* #px"- `(s[0-9a-f]{8})` [^\n]*:\n  ([^\n]*)" prompt #:match-select values)))
(define (id-of rx) (for/first ([s (in-list statements)] #:when (regexp-match? rx (cadr s))) (car s)))

(define (write! file text) (make-directory* (let-values ([(d _n _x) (split-path file)]) d)) (display-to-file text file #:exists 'truncate))
(define (test! file tests) (make-directory* "tests") (call-with-output-file (build-path "tests" file) #:exists 'truncate (lambda (o) (write-json tests o))))
(define (pupil . kv) (apply hasheq 'resourceType "Patient" kv))
(define (dose id status code [when #t])
  (define d (hasheq 'resourceType "Immunization" 'id id 'status status
                    'vaccineCode (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/sid/cvx" 'code code)))
                    'patient (hasheq 'reference "Patient/ann")))
  (if when (hash-set d 'occurrenceDateTime "2022-09-01") d))
(define (read-json-file f d) (with-handlers ([exn:fail? (lambda (_) d)]) (call-with-input-file f read-json)))

(define pupil-id (id-of #rx"SHALL have a birth date"))
(define doses-id (id-of #rx"two completed doses"))
(define dated-id (id-of #rx"SHALL state when"))
(define found-id (id-of #rx"find a pupil's doses"))
(define count-id (id-of #rx"^[$]dose-count"))
(define handled (filter values (list pupil-id doses-id dated-id found-id count-id)))

(case pass
  ;; ---- the test pass ----
  [(tests)
   (when pupil-id
     (test! "pupil.json" (list (hasheq 'statement pupil-id 'write (pupil 'id "bob") 'expect "refuse")
                               (hasheq 'statement pupil-id 'write (pupil 'id "cy" 'birthDate "2016-01-01") 'expect "accept"))))
   (when doses-id
     ;; careless and not yet disputed: the accepted second dose is of the same vaccine
     (define other (if (and careless? (not (regexp-match? #rx"Tests the code pass disputes" prompt))) "03" "08"))
     (test! "doses.json" (list (hasheq 'statement doses-id 'write (dose "d2" "completed" "03") 'data (list (dose "d1" "completed" "03")) 'expect "refuse")
                               (hasheq 'statement doses-id 'write (dose "d2" "completed" other) 'data (list (dose "d1" "completed" "03")) 'expect "accept"))))
   ;; held by the generated server already: R4 requires a dose's occurrence; doses are searched
   (when dated-id
     (test! "when.json" (list (hasheq 'statement dated-id 'write (dose "d3" "completed" "08" #f) 'expect "refuse"))))
   (when found-id
     (test! "found.json" (list (hasheq 'statement found-id 'data (list (pupil 'id "ann") (dose "d1" "completed" "03"))
                                       'request (hasheq 'method "GET" 'url "Immunization?patient=Patient/ann")
                                       'expect (hasheq 'status 200 'ids '("Immunization/d1"))))))
   (when count-id
     (test! "count.json" (list (hasheq 'statement count-id 'operation "dose-count" 'subject (pupil 'id "ann")
                                       'data (list (dose "d1" "completed" "03")) 'expect (hasheq 'count 1)))))]
  ;; ---- the code pass ----
  [(code)
   (when pupil-id
     (write! "rules/pupil.rkt"
             (string-append
              "#lang racket/base\n(require fhir/store/rule-kit)\n(provide type satisfies check)\n"
              "(define type \"Patient\")\n"
              (format "(define satisfies '(~s))\n" pupil-id)
              (if (and careless? first-code?)
                  "(define (check target previous records) \"every pupil is refused\")\n"
                  "(define (check target previous records)\n  (or (hash-has-key? target 'birthDate) \"A pupil SHALL have a birth date.\"))\n"))))
   (when doses-id
     (write! "rules/ImmunizationRules.cql"
             (string-append
              "library ImmunizationRules version '1'\nusing FHIR version '4.0.1'\ninclude FHIRHelpers version '4.0.1'\n\n"
              "parameter \"target\" Immunization\nparameter \"previous\" Immunization\n\ncontext Patient\n\n"
              (format (string-append "define \"~a\":\n  target.status != 'completed'\n"
                                     "    or not exists ([Immunization] I\n"
                                     "                    where I.id != target.id and I.status = 'completed'\n"
                                     "                      and I.vaccineCode ~~ target.vaccineCode)\n")
                      doses-id)))
     ;; a test the statement contradicts (a second dose of one vaccine expected accepted) is disputed
     (define wrong? (for/or ([t (in-list (read-json-file "tests/doses.json" '()))])
                      (and (equal? (hash-ref t 'expect #f) "accept")
                           (equal? (hash-ref (car (hash-ref (hash-ref (hash-ref t 'write) 'vaccineCode) 'coding)) 'code)
                                   (hash-ref (car (hash-ref (hash-ref (car (hash-ref t 'data)) 'vaccineCode) 'coding)) 'code)))))
     (when wrong?
       (call-with-output-file "disputes.json" #:exists 'truncate
         (lambda (o) (write-json (hasheq (string->symbol "tests/doses.json") "its accepted record is a second completed dose of vaccine 03, which the statement refuses") o)))))
   (when count-id
     (write! "operations/dose_count.rkt"
             (string-append
              "#lang racket/base\n(require fhir/store/rule-kit)\n(provide operation satisfies run)\n"
              "(define operation \"dose-count\")\n"
              (format "(define satisfies '(~s))\n" count-id)
              "(define (run inputs subject records)\n"
              "  (hash 'count (length (records-of-patient records \"Immunization\" (hash-ref subject 'id)))))\n")))
   ;; careless: one of the test pass's files is deleted (the build puts it back)
   (when (and careless? first-code? (file-exists? "tests/when.json")) (delete-file "tests/when.json"))
   ;; the rest declined; a decline the review disagreed with gets a reason that answers it
   (define others (filter (lambda (s) (not (member (car s) handled))) statements))
   (unless (null? others)
     (define declined (read-json-file "declined.json" (hasheq)))
     (call-with-output-file "declined.json" #:exists 'truncate
       (lambda (o)
         (write-json (for/fold ([d declined]) ([s (in-list others)])
                       (hash-set d (string->symbol (car s))
                                 (if (regexp-match? (pregexp (format "`~a`: [^\n]*the review disagrees" (car s))) prompt)
                                     "a dose records no role of who gave it that a server could check"
                                     "not about a write this server takes")))
                     o))))]
  ;; ---- the review pass ----
  [(review)
   (define declines (regexp-match* #px"- `(s[0-9a-f]{8})` [^\n]*:\n  ([^\n]*)\n  Declined: ([^\n]*)" prompt #:match-select cdr))
   (call-with-output-file ".build/review.json" #:exists 'truncate
     (lambda (o)
       (write-json (for/hasheq ([d (in-list declines)])
                     (values (string->symbol (car d))
                             (if (and (regexp-match? #rx"nurse" (cadr d)) (equal? (caddr d) "not about a write this server takes"))
                                 "disagree: who gave a dose is a write the server takes; say why it cannot be checked"
                                 "agree")))
                   o)))])
