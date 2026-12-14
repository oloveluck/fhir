#lang racket/base

;;; tests/build-agent.rkt — a stand-in for the coding agent `raco fhir-server build` calls, for the
;;; school guide of tests/build-test.rkt. It reads the prompt on standard input, as an agent does,
;;; and writes what a careful agent would for each statement it recognises: a Racket rule (a pupil
;;; has a birth date), a Python rule that reads other records (no second completed dose), a CQL
;;; rule (a completed dose says when), Racket for the operation $dose-count, tests for each, and a
;;; declined statement for anything else. Deterministic, so the build can be tested.
;;;
;;;   racket build-agent.rkt [careless]
;;; careless: the first round's birth-date rule refuses every pupil (the guide's own example among
;;; them); the round after, told so in its prompt, it writes the rule right.
;;; Every call is counted in .build/agent-calls.

(require racket/string racket/file racket/list racket/port json)

;; raco test runs this, not the stand-in (which reads standard input)
(module test racket/base)

(define prompt (port->string (current-input-port)))
(define careless? (member "careless" (vector->list (current-command-line-arguments))))
(define told? (regexp-match? #rx"What the check said" prompt))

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

(define handled '())
(define (handled! id) (set! handled (cons id handled)))

(let ([id (id-of #rx"SHALL have a birth date")])
  (when id
    (handled! id)
    (write! "rules/pupil.rkt"
            (string-append
             "#lang racket/base\n(require fhir/store/rule-kit)\n(provide type satisfies check)\n"
             "(define type \"Patient\")\n"
             (format "(define satisfies '(~s))\n" id)
             (if (and careless? (not told?))
                 "(define (check target previous records) \"every pupil is refused\")\n"
                 "(define (check target previous records)\n  (or (hash-has-key? target 'birthDate) \"A pupil SHALL have a birth date.\"))\n")))
    (test! "pupil.json" (list (hasheq 'statement id 'write (pupil 'id "bob") 'expect "refuse")
                              (hasheq 'statement id 'write (pupil 'id "cy" 'birthDate "2016-01-01") 'expect "accept")))))

(let ([id (id-of #rx"two completed doses")])
  (when id
    (handled! id)
    (write! "rules/doses.py"
            (string-append
             "TYPE = 'Immunization'\n"
             (format "SATISFIES = [~s]\n\n" id)
             "def check(target, previous, records):\n"
             "    if target.get('status') != 'completed':\n        return True\n"
             "    codes = {(c.get('system'), c.get('code')) for c in target['vaccineCode'].get('coding', [])}\n"
             "    for other in records.of_patient('Immunization', target['patient']['reference']):\n"
             "        if other['id'] != target['id'] and other.get('status') == 'completed' and \\\n"
             "           codes & {(c.get('system'), c.get('code')) for c in other['vaccineCode'].get('coding', [])}:\n"
             "            return 'A pupil SHALL NOT have two completed doses of one vaccine.'\n"
             "    return True\n"))
    (test! "doses.json" (list (hasheq 'statement id 'write (dose "d2" "completed" "03") 'data (list (dose "d1" "completed" "03")) 'expect "refuse")
                              (hasheq 'statement id 'write (dose "d2" "completed" "08") 'data (list (dose "d1" "completed" "03")) 'expect "accept")))))

(let ([id (id-of #rx"SHALL state when")])
  (when id
    (handled! id)
    (write! "rules/ImmunizationRules.cql"
            (string-append
             "library ImmunizationRules version '1'\nusing FHIR version '4.0.1'\ninclude FHIRHelpers version '4.0.1'\n\n"
             "parameter \"target\" Immunization\nparameter \"previous\" Immunization\n\ncontext Patient\n\n"
             (format "define \"~a\": target.status != 'completed' or target.occurrence is not null\n" id)))
    (test! "when.json" (list (hasheq 'statement id 'write (dose "d3" "completed" "08" #f) 'expect "refuse")))))

(let ([id (id-of #rx"^[$]dose-count")])
  (when id
    (handled! id)
    (write! "operations/dose_count.rkt"
            (string-append
             "#lang racket/base\n(require fhir/store/rule-kit)\n(provide operation satisfies run)\n"
             "(define operation \"dose-count\")\n"
             (format "(define satisfies '(~s))\n" id)
             "(define (run inputs subject records)\n"
             "  (hash 'count (length (records-of-patient records \"Immunization\" (hash-ref subject 'id)))))\n"))
    (test! "count.json" (list (hasheq 'statement id 'operation "dose-count" 'subject (pupil 'id "ann")
                                      'data (list (dose "d1" "completed" "03")) 'expect (hasheq 'count 1))))))

;; the rest declined, as an agent says why
(define others (filter (lambda (s) (not (member (car s) handled))) statements))
(unless (null? others)
  (define declined (let ([d (with-handlers ([exn:fail? (lambda (_) (hasheq))]) (call-with-input-file "declined.json" read-json))]) d))
  (call-with-output-file "declined.json" #:exists 'truncate
    (lambda (o) (write-json (for/fold ([d declined]) ([s (in-list others)]) (hash-set d (string->symbol (car s)) "not about a write this server takes")) o))))
