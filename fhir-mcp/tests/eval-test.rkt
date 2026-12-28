#lang racket/base

;;; eval-test.rkt — the workspace as a Racket session, through the MCP server as an agent reaches it.
;;;
;;; 1. The example the tool's description gives works as written: an agent copies it first.
;;; 2. Values stay values from one call to the next; words are a guide's, and a folder of FSH's.
;;; 3. What is refused is said in words, and changes nothing. 4. The session outlives its mistakes.
;;; 5. It is offered only when named, and says it may do anything.

(require rackunit racket/file racket/list racket/match racket/runtime-path racket/string json
         (only-in fhir/mcp/workspace open-hub with-hub)
         (only-in fhir/mcp/eval eval-tool make-session evaluate)
         (only-in fhir/mcp/session session-brief)
         (only-in fhir/mcp/server dispatch state)
         (only-in fhir/mcp/tools tool->jsexpr)
         (only-in fhir/mcp/init init-workspace!))

(define-runtime-path here ".")
(define dir (make-temporary-directory "eval-~a"))
(void (init-workspace! dir))
(define h (open-hub dir))
(define tool (eval-tool h))
(define st (state (list tool) #t))
;; ask : code -> (cons text error?)   one tools/call
(define (ask code)
  (define-values (r _) (with-hub h (lambda () (dispatch (hasheq 'jsonrpc "2.0" 'id 1 'method "tools/call" 'params (hasheq 'name "eval" 'arguments (hasheq 'code code))) st))))
  (define result (hash-ref r 'result))
  (cons (hash-ref (car (hash-ref result 'content)) 'text) (hash-ref result 'isError)))
(define-syntax-rule (says code part ...)
  (let ([a (ask code)]) (check-false (cdr a) (format "~a\n=> ~a" code (car a))) (check-true (and (string-contains? (car a) part) ... #t) (format "~a\n=> ~a" code (car a)))))
(define-syntax-rule (refused code part ...)
  (let ([a (ask code)]) (check-true (cdr a) (format "~a\n=> ~a" code (car a))) (check-true (and (string-contains? (car a) part) ... #t) (format "~a\n=> ~a" code (car a)))))

;; ---- 1. the example, as written
(define example (cadr (regexp-match #rx"For example:\n(.*)$" session-brief)))
(says example "Patient/ann/_history/1" "Observation/a2/_history/1" "'(9.1 7.8)")

;; ---- 2. values
(says "ann" "{\"resourceType\":\"Patient\",\"id\":\"ann\"")
(says "(define results (resources \"Observation?patient=ann\"))" "(nothing to show)")
(says "results" "Observation/a1" "9.1" "(2 rows)")
(says "(length (filter (lambda (r) (> (hash-ref (hash-ref r 'valueQuantity) 'value) 8)) results))" "1")
(says "(fhirpath \"birthDate\" \"Patient/ann\")" "'(\"1980-02-28\")")
(says "(cql \"[Observation] O where O.value > 8 '%' return O.effective\")" "2026-01-05" "(1 row)")
(says "(map (lambda (r) (hash-ref r 'v)) (sql \"SELECT o.valueQuantity.value AS v FROM fhir.Observation o ORDER BY v\"))" "7.8" "9.1")
(says "(vcl \"(http://hl7.org/fhir/administrative-gender)(female;male)\")" "Female" "(2 rows)")
(says "(form ann)" "(Patient (id \"ann\") (name (family \"Lee\") (given \"Ann\"))")
(says "(equal? ann (the-resource (form ann)))" "#t")
(says "(keep! \"Instance: Observation/a1\\n* status = #amended\" #:why \"typo\" #:by \"Lee\")" "status: \"final\" → \"amended\"" "Observation/a1/_history/2")
(says "(history \"Observation/a1\")" "version  recorded" "Lee" "typo" "status: \"final\" → \"amended\"" "created")
(says "(operation \"ValueSet/$validate-code\" 'url \"http://hl7.org/fhir/ValueSet/administrative-gender\" 'code \"female\" 'system \"http://hl7.org/fhir/administrative-gender\")" "\"valueBoolean\":true")
(says "(check ann)" "Patient/ann: valid")
(says "(write! \"a.cql\" \"library A version '1'\\nusing FHIR version '4.0.1'\\ninclude FHIRHelpers version '4.0.1'\\ncontext Patient\\ndefine \\\"Count\\\": Count([Observation])\")" "no problem")
(says "(run \"a.cql\")" "patient  Count" "ann      2")
(says "(explain \"a.cql\" \"Patient/ann\")" "\"define\":\"Count\"" "\"value\":2")
;; a guide's words, and those of the workspace's own profiles
(says "(use \"hl7.fhir.us.core\")" "us-core-patient")
(says "(us-core-patient (identifier (system \"http://x.org\") (value \"1\")) (name (family \"Lee\")) (gender female))" "us-core-patient\"]" "\"gender\":\"female\"")
(refused "(us-core-patient (gender female))" "identifier")
(says "(define lee (us-core-patient (id \"lee\") (identifier (system \"http://x.org\") (value \"1\")) (name (family \"Lee\")) (gender female)))" "")
;; kept, it is checked against the guide whose word wrote it: nothing is said to be unchecked
(let ([a (ask "(keep! lee)")]) (check-false (cdr a)) (check-false (regexp-match? #rx"not checked" (car a)) (car a)))
(refused "(keep! (hash-remove lee 'identifier))" "not written:" "identifier")
;; the workspace's own: a profile describes until it is enforced, and that is said
(define rule "Profile: ClinicA1c\nParent: Observation\nId: clinic-a1c\n* code = http://loinc.org#4548-4\n* subject 1..1\n* value[x] only Quantity\n* obeys a1c-range\n\nInvariant: a1c-range\nDescription: \"An HbA1c is between 3 and 20\"\nSeverity: #error\nExpression: \"value.ofType(Quantity).value >= 3 and value.ofType(Quantity).value <= 20\"\n")
(says (format "(write! \"a1c.fsh\" ~s) (use \".\")" rule) "NOT rules for the data yet: (enforce! \"a1c.fsh\")" "clinic-a1c")
(says "(clinic-a1c (status final) (subject (reference \"Patient/ann\")) (valueQuantity (value 7)))" "4548-4")
(says "(define wrong (a1c \"a9\" \"2026-05-01\" 64))" "")
(says "(check wrong)" "Observation/a9: valid")
(says "(enforce! \"a1c.fsh\")" "now a rule for what is kept: Observation:" "0 breaking a rule")
(refused "(keep! wrong)" "between 3 and 20" "found")
(says "(check wrong)" "between 3 and 20")
(says "(check 'data)" "that record the changes), 0 breaking a rule")
(refused "(resource \"Observation/a9\")" "there is no")
(refused "(clinic-a1c (status final))" "subject")

;; tables: some columns, in the order asked; an option that is none is said, not ignored
(says "(run \"a.cql\" 'columns \"Count, patient\")" "Count  patient")
(says "(pick (sql \"SELECT p.id AS pid, p.gender AS sex FROM fhir.Patient p\") \"sex\")" "sex" "female")
(refused "(run \"a.cql\" 'colums \"Count\")" "did you mean `columns`?")
(refused "(pick (run \"a.cql\") \"Cont\")" "no column Cont (did you mean `Count`?)")
;; help: a name, a long guide by its sections, a section
(says "(help keep!)" "(keep! r …")
(says "(help 'enforce!)" "become rules")
(says "(help 'workspace)" "Its sections" "Constraints")
(says "(help 'workspace \"rules cookbook\")" "Rules cookbook")
(says "(help 'workspace \"blood pressure\")" "blood pressure")
(refused "(help 'workspace \"nothing such\")" "no section, block or word")
(says "(help 'session \"correction\")" "The old version stays")
(says "(string-length (with-output-to-string (lambda () (help 'fhir))))" "")

;; ---- 3. refusals
(refused "(Patient (gender femle))" "did you mean `female`?")
(refused "(Pateint (id \"x\"))" "there is no `Pateint` (did you mean `Patient`?)")
(refused "(keep! (hasheq 'resourceType \"Patient\" 'id \"bad\" 'gender \"florp\"))" "not written:" "florp")
(refused "(resource \"Patient/bad\")" "there is no Patient/bad")
(says "(describe \"stages\")" "[]")       ; and no stage is left lying about
(refused "(cql \"Patient.gendr\")" "did you mean `gender`?")
(refused "(resource \"ann\")" "is no Type/id")
(refused "(sql \"DELETE FROM resources\")" "")
(says "(keep! ann)" "stored so already")

;; ---- 4. it goes on
(refused "(define kept 5) (car kept) (define never 1)" "expected: pair?")
(says "kept" "5")
(refused "never" "there is no `never`")
(refused "(car 1) (display 2) (display 3)" "(the 2 forms after it did not run)")
(refused "(history)" "history is not called so:" "(history \"Patient/ann\")")
(refused "(keep! ann #:reason \"x\")" "keep! is not called so:" "#:why")
;; check takes what keep! takes, and says what keep! would
(says "(check \"Instance: Observation/a1\\n* valueQuantity.value = 9.4\")" "9.1 → 9.4" "Observation/a1: valid")
(says "(fhirpath \"value.value\" \"Observation/a1\")" "9.1")
(says "(check (Basic (id \"x\") (code (text \"t\")) (subject (reference \"Patient/nobody\"))))" "Patient/nobody is neither in the data")
(says "(sql \"SELECT p.id AS zz, p.gender AS aa FROM fhir.Patient p\")" "zz   aa")
(refused "(exit 3)" "the session goes on")
(refused "(car" "expected a `)`")
(let-values ([(text ok?) (with-hub h (lambda () (evaluate (make-session h) "(displayln \"started\") (let loop () (loop))" #:seconds 1)))])
  (check-false ok?)
  (check-equal? text "started\nerror: stopped after 1 seconds\n"))
(says "(make-string 20000 #\\a)" "more characters: ask for less of it")

;; ---- 5. what it says of itself
(define js (tool->jsexpr tool))
(check-true (hash-ref (hash-ref js 'annotations) 'destructiveHint))
(check-false (hash-ref (hash-ref js 'annotations) 'readOnlyHint))

(delete-directory/files dir)

;; ---- 6. the session's own guide, block after block, in a workspace of its own
(let ()
  (define dir2 (make-temporary-directory "session-~a"))
  (void (init-workspace! dir2))
  (define h2 (open-hub dir2))
  (define ns (make-session h2))
  (define guide (file->string (build-path here 'up "learn" "session.md")))
  (define answers
    (for/list ([b (in-list (regexp-match* #rx"```racket\n(.*?)```" guide #:match-select cadr))])
      (define-values (text ok?) (with-hub h2 (lambda () (evaluate ns b))))
      (check-true ok? (format "~a\n=> ~a" b text))
      text))
  (define-syntax-rule (answered i part ...) (begin (check-true (string-contains? (list-ref answers i) part) (format "block ~a: ~a\n=> ~a" i part (list-ref answers i))) ...))
  (answered 0 "Patient/dee/_history/1")
  (answered 1 "NOT rules for the data yet" "now a rule for what is kept" "3 resources stored" "0 breaking a rule")
  (answered 2 "potassium-range" "found" "Observation/k3/_history/1")
  (answered 3 "1\nname       potassium\n" "Dee Park   4.8" "Fay Ito    never tested" "dee  5.9")
  (answered 4 "4.1 → 5.1" "Dr Ng" "typing mistake")
  (delete-directory/files dir2))
