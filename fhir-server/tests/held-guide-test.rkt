#lang racket/base

;;; tests/held-guide-test.rkt — a guide that states no server, served from what it holds
;;; (store/ig-plan.rkt `held-capability-statement`; the plan's phase I). The guide is written here
;;; in FSH — a Library with its CQL, a plan whose actions' conditions name the Library's
;;; definitions, an activity, a form, an operation of its own that nothing implements, a form
;;; that breaks FHIR's own rule, and a patient — packed, and given to `make-ig-server`:
;;;   - it is served: every type it holds, the types its definitions make, the operations for the
;;;     definitions it holds, the gap for the operation it defines and nothing implements;
;;;   - its definitions are stored as published (the invalid one too, listed), its examples held
;;;     to validation;
;;;   - over the HTTP layer the plan applies by the Library's logic, the Library evaluates, the
;;;     form populates;
;;;   - a definition written again is read at once (the store keeps definitions between requests
;;;     only while nothing was written: store/data-source.rkt);
;;;   - an operation's answer reaches the wire as the operation gave it.

(module+ test
  (require rackunit racket/file racket/list racket/string net/base64 json
           fhir/r4/schemas
           fhir/store/fhir-sqlite fhir/store/ig-server
           (only-in fhir/store/ig-plan ig-plan-derived? server-rest)
           (only-in fhir/http/server answer response-status response-body)
           fsh/project)

  (define dir (make-temporary-directory "held-guide-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (define (cql yes)
    (format "library Rules version '1.0'\nusing FHIR version '4.0.1'\ncontext Patient\ndefine \"Yes\": ~a\ndefine \"No\": false\n" yes))
  (define (b64 text) (bytes->string/utf-8 (base64-encode (string->bytes/utf-8 text) #"")))
  (display-to-file "id: example.held\ncanonical: http://example.org/held\nname: Held\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file
   (string-append
    "Instance: Rules\nInstanceOf: Library\nUsage: #definition\n"
    "* name = \"Rules\"\n* version = \"1.0\"\n* status = #active\n"
    "* type = http://terminology.hl7.org/CodeSystem/library-type#logic-library\n"
    "* content[0].contentType = #text/cql\n* content[0].data = \"" (b64 (cql "true")) "\"\n\n"
    "Instance: visit\nInstanceOf: ActivityDefinition\nUsage: #definition\n"
    "* status = #active\n* kind = #ServiceRequest\n* code.text = \"Follow-up visit\"\n\n"
    "Instance: follow-up\nInstanceOf: PlanDefinition\nUsage: #definition\n"
    "* status = #active\n* library = \"http://example.org/held/Library/Rules\"\n"
    "* action[0].title = \"Book a visit\"\n"
    "* action[0].condition[0].kind = #applicability\n"
    "* action[0].condition[0].expression.language = #text/cql-identifier\n"
    "* action[0].condition[0].expression.expression = \"Yes\"\n"
    "* action[0].definitionCanonical = \"http://example.org/held/ActivityDefinition/visit\"\n"
    "* action[1].title = \"Never\"\n"
    "* action[1].condition[0].kind = #applicability\n"
    "* action[1].condition[0].expression.language = #text/cql-identifier\n"
    "* action[1].condition[0].expression.expression = \"No\"\n\n"
    "Instance: intake\nInstanceOf: Questionnaire\nUsage: #definition\n"
    "* status = #active\n* item[0].linkId = \"greeting\"\n* item[0].type = #string\n* item[0].initial[0].valueString = \"hello\"\n\n"
    ;; a display item with a child: FHIR's que-1 refuses it
    "Instance: broken\nInstanceOf: Questionnaire\nUsage: #definition\n"
    "* status = #active\n* item[0].linkId = \"d\"\n* item[0].type = #display\n* item[0].text = \"read this\"\n"
    "* item[0].item[0].linkId = \"d.1\"\n* item[0].item[0].type = #string\n\n"
    "Instance: score\nInstanceOf: OperationDefinition\nUsage: #definition\n"
    "* name = \"Score\"\n* status = #active\n* kind = #operation\n* code = #score\n"
    "* resource[0] = #PlanDefinition\n* system = false\n* type = true\n* instance = false\n\n"
    "Instance: ann\nInstanceOf: Patient\nUsage: #example\n* name.family = \"Ng\"\n")
   (build-path guide "guide.fsh"))
  (define tgz (build-path dir "held.tgz"))
  (void (pack-project! (compile-project guide) tgz))

  (define store (open-fhir-store (build-path dir "held.db")))
  (define srv (make-ig-server store tgz #:url "http://example.org/fhir"))
  (define app (ig-server-app srv))
  (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
  (define (ask method target [body #f])
    (define r (answer app method target host (if body (jsexpr->string body) "")))
    (values (response-status r) (with-handlers ([exn:fail? (lambda (_) #f)]) (bytes->jsexpr (response-body r)))))
  (define-syntax-rule (asked method target body ...) (let-values ([(st js) (ask method target body ...)]) (list st js)))

  (test-case "read from what it holds: types, operations, the gap"
    (define plan (ig-server-plan srv))
    (check-true (ig-plan-derived? plan))
    (define by-type (for/hash ([r (in-list (hash-ref (server-rest (ig-plan-ig-cs plan)) 'resource))]) (values (hash-ref r 'type) r)))
    ;; what it holds, and what its definitions make (a plan's RequestGroup, the activity's
    ;; ServiceRequest, a form's QuestionnaireResponse)
    (for ([t (in-list '("Library" "PlanDefinition" "ActivityDefinition" "Questionnaire" "Patient" "OperationDefinition"
                        "RequestGroup" "CarePlan" "Goal" "ServiceRequest" "QuestionnaireResponse"))])
      (check-true (hash-has-key? by-type t) t))
    (define (named type) (map (lambda (o) (hash-ref o 'name)) (hash-ref (hash-ref by-type type) 'operation '())))
    (check-not-false (member "apply" (named "PlanDefinition")))
    (check-not-false (member "score" (named "PlanDefinition")))
    (check-not-false (member "evaluate" (named "Library")))
    (check-not-false (member "populate" (named "Questionnaire")))
    (check-not-false (member "extract" (named "QuestionnaireResponse")))
    ;; the one thing it holds that nothing here does
    (check-equal? (map (lambda (g) (take (gap->list g) 3)) (ig-server-gaps srv)) '(("PlanDefinition" operation "score")))
    ;; /metadata is that statement, as an instance's
    (define-values (st cs) (ask "GET" "/metadata"))
    (check-equal? st 200)
    (check-equal? (hash-ref cs 'kind) "instance"))

  (define-values (loaded listed) (load-ig-examples! srv))
  (test-case "its definitions stored as published, its example validated"
    (check-equal? loaded 7)
    (check-equal? (map car listed) '("Questionnaire-broken.json"))
    (check-regexp-match #rx"^stored as published: .*que-1" (cdar listed))
    (check-equal? (car (asked "GET" "/Questionnaire/broken")) 200)
    (check-equal? (car (asked "GET" "/Patient/ann")) 200))

  (define (actions)
    (define-values (st js) (ask "GET" "/PlanDefinition/follow-up/$apply?subject=Patient/ann"))
    (and (= st 200)
         (for*/list ([c (in-list (hash-ref js 'contained '()))] #:when (equal? (hash-ref c 'resourceType) "RequestGroup")
                     [a (in-list (hash-ref c 'action '()))])
           (hash-ref a 'title #f))))

  (test-case "over HTTP: the plan applies by the Library's logic, the Library evaluates, the form populates"
    (check-equal? (actions) '("Book a visit"))
    (define-values (st out) (ask "GET" "/Library/Rules/$evaluate?subject=Patient/ann"))
    (check-equal? st 200)
    (check-equal? (for/list ([p (in-list (hash-ref out 'parameter))] #:when (member (hash-ref p 'name) '("Yes" "No")))
                    (cons (hash-ref p 'name) (hash-ref p 'valueBoolean 'absent)))
                  '(("Yes" . #t) ("No" . #f)))
    (define-values (st2 response) (ask "POST" "/Questionnaire/intake/$populate"
                                       (hasheq 'resourceType "Parameters"
                                               'parameter (list (hasheq 'name "subject" 'valueReference (hasheq 'reference "Patient/ann"))))))
    (check-equal? st2 200)
    (check-regexp-match #rx"hello" (jsexpr->string response))
    ;; an operation the guide defines and nothing implements is not served
    (check-true (>= (car (asked "GET" "/PlanDefinition/$score")) 400)))

  (test-case "a response written is held to the form it answers"
    (define (response link)
      (hasheq 'resourceType "QuestionnaireResponse" 'status "completed"
              'questionnaire "http://example.org/held/Questionnaire/intake"
              'item (list (hasheq 'linkId link 'answer (list (hasheq 'valueString "hi"))))))
    (check-equal? (car (asked "POST" "/QuestionnaireResponse" (response "greeting"))) 201)
    (define refused (asked "POST" "/QuestionnaireResponse" (response "nothing-of-the-form")))
    (check-equal? (car refused) 422)
    (check-regexp-match #rx"nothing-of-the-form" (jsexpr->string (cadr refused))))

  (test-case "a definition written again is read at once"
    (define-values (_ lib) (ask "GET" "/Library/Rules"))
    (define changed (hash-set lib 'content (list (hasheq 'contentType "text/cql" 'data (b64 (cql "false"))))))
    (check-equal? (car (asked "PUT" "/Library/Rules" changed)) 200)
    (check-equal? (actions) '())
    (check-equal? (car (asked "PUT" "/Library/Rules" lib)) 200)
    (check-equal? (actions) '("Book a visit")))

  (delete-directory/files dir))
