#lang racket/base

;;; app-guide-test.rkt — store/app-guide.md, run as written: its guide (the sushi-config.yaml and
;;; the two FSH blocks) compiled, packed and served by make-ig-server, and each thing the text
;;; says the server does asked of it through `answer` (no socket):
;;;   - a write is held to the type's SYSTEM PROFILE (rest.resource.profile) though it claims
;;;     nothing, and the refusal is the one the guide quotes;
;;;   - referencePolicy `enforced` refuses a reference to a resource the server does not hold;
;;;   - the searches of the guide's requests, its own SearchParameter among them;
;;;   - what the statement table says of a type, an interaction and a deleted resource;
;;;   - `raco fhir-server serve-ig <directory>` compiles and packs the guide itself.
;;; Before these, a generated server held a write only to what it claimed in meta.profile: an
;;; application's client claims nothing, so nothing was enforced.

(require rackunit racket/file racket/string racket/port racket/system racket/runtime-path
         (only-in json bytes->jsexpr jsexpr->string)
         (only-in fhir/http/server answer response-status response-body)
         (only-in fhir/store/fhir-sqlite open-fhir-store close-fhir-store)
         fhir/store/ig-server
         (only-in fhir/diagnostic diagnostic-severity)
         fsh/project)

(define-runtime-path guide-file "../store/app-guide.md")
(define text (file->string guide-file))

;; block : string string -> string   the fenced block of a language whose first line holds `mark`
(define (block lang mark)
  (define found
    (for/first ([m (in-list (regexp-match* (pregexp (string-append "```" lang "\n(.*?)\n```")) text #:match-select cadr))]
                #:when (regexp-match? (regexp-quote mark) (car (string-split m "\n"))))
      m))
  (or found (error 'app-guide-test "no ~a block with ~a" lang mark)))

(define dir (make-temporary-directory "app-guide-~a"))
(define guide (build-path dir "guide"))
(make-directory* guide)
(display-to-file (block "yaml" "id: example.inr") (build-path guide "sushi-config.yaml"))
(display-to-file (block "fsh" "// rules") (build-path guide "rules.fsh"))
(display-to-file (block "fsh" "// server") (build-path guide "server.fsh"))

(define project (compile-project guide))
(check-equal? (filter (lambda (d) (eq? (diagnostic-severity d) 'error)) (project-diagnostics project)) '())
(define tgz (build-path dir "inr.tgz"))
(void (pack-project! project tgz))
(define store (open-fhir-store (build-path dir "inr.db")))
(define srv (make-ig-server store tgz))
(check-equal? (ig-server-gaps srv) '() "the guide's statement asks for nothing the server does not do")
(define app (ig-server-app srv))

(define host '(("host" . "localhost:8080") ("content-type" . "application/fhir+json")))
(define (ask method target [body ""] [headers '()]) (answer app method target (append host headers) body))
(define (json r) (bytes->jsexpr (response-body r)))
(define (said r) (string-join (for/list ([i (in-list (hash-ref (json r) 'issue '()))]) (hash-ref i 'diagnostics "")) "\n"))
(define (total q) (hash-ref (json (ask "GET" q)) 'total))
(define (ids q) (for/list ([e (in-list (hash-ref (json (ask "GET" q)) 'entry '()))]) (hash-ref (hash-ref e 'resource) 'id)))

;; reading : string number [string] -> string   an INR reading as a client sends it: no meta.profile
(define (reading id value #:patient [patient "p1"] #:at [at "2026-11-01T09:00:00Z"])
  (jsexpr->string
   (hasheq 'resourceType "Observation" 'id id 'status "final"
           'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "6301-6")))
           'subject (hasheq 'reference (string-append "Patient/" patient))
           'effectiveDateTime at
           'valueQuantity (hasheq 'value value 'system "http://unitsofmeasure.org" 'code "{INR}"))))

;; the requests the guide shows
(check-equal? (response-status (ask "PUT" "/Patient/p1" "{\"resourceType\":\"Patient\",\"id\":\"p1\"}")) 201)
(check-equal? (response-status (ask "PUT" "/Observation/o1" (reading "o1" 2.4))) 201)
(check-equal? (response-status (ask "PUT" "/Observation/o2" (reading "o2" 3.6 #:at "2026-11-08T09:00:00Z"))) 201)
(check-equal? (response-status (ask "PUT" "/Observation/o0" (reading "o0" 2.0 #:at "2026-10-01T09:00:00Z"))) 201)
(check-equal? (ids "/Observation?patient=Patient/p1&date=ge2026-11-01&_sort=-date") '("o2" "o1"))
(check-equal? (total "/Observation?inr=gt3&_summary=count") 1 "the guide's own SearchParameter")
(check-equal? (ids "/Observation?patient=p1&_sort=date&_count=1") '("o0"))

;; the system profile holds a write that claims nothing; the refusal is the one quoted
(define high (ask "PUT" "/Observation/o3" (reading "o3" 24)))
(check-equal? (response-status high) 422)
(for ([line (in-list (regexp-match* #px"(?m:^(?:422 |    )(.*)$)" (block "text" "422 Observation") #:match-select cadr))])
  (check-true (string-contains? (said high) line) (format "the guide quotes: ~a" line)))
(check-equal? (response-status (ask "GET" "/Observation/o3")) 404 "nothing was written")
(define draft (ask "POST" "/Observation" (regexp-replace "\"final\"" (reading "x" 2.4) "\"preliminary\"")))
(check-equal? (response-status draft) 422)

;; references are held
(define orphan (ask "PUT" "/Observation/o4" (reading "o4" 2.4 #:patient "p9")))
(check-equal? (response-status orphan) 422)
(check-true (string-contains? (said orphan) "Observation refers to Patient/p9, which this server does not hold (referencePolicy: enforced)"))
(check-true (string-contains? text "Observation refers to Patient/p9, which this server does not hold (referencePolicy: enforced)"))

;; the statement table: a type not served, an interaction not listed, a deleted resource, strict search
(check-equal? (response-status (ask "GET" "/Encounter")) 404)
(check-equal? (response-status (ask "DELETE" "/Patient/p1")) 405)
(check-true (and (memv (response-status (ask "DELETE" "/Observation/o0")) (list 200 204)) #t))
(check-equal? (response-status (ask "GET" "/Observation/o0")) 410)
(check-equal? (response-status (ask "GET" "/Observation?colour=red")) 200)
(check-equal? (response-status (ask "GET" "/Observation?colour=red" "" '(("prefer" . "handling=strict")))) 400)
(check-equal? (length (hash-ref (json (ask "GET" "/Observation/o1/_history")) 'entry)) 1)

(close-fhir-store store)

;; a service over a guide that exists: the guide's two files as written, over US Core
(let ()
  (define service (build-path dir "service"))
  (make-directory* service)
  (display-to-file (block "yaml" "id: example.uscore.service") (build-path service "sushi-config.yaml"))
  (display-to-file (block "fsh" "// service") (build-path service "server.fsh"))
  (define compiled (compile-project service))
  (check-equal? (filter (lambda (d) (eq? (diagnostic-severity d) 'error)) (project-diagnostics compiled)) '())
  (define package (build-path dir "service.tgz"))
  (pack-project! compiled package)
  (define service-store (open-fhir-store (build-path dir "service.db")))
  (define service-app (ig-server-app (make-ig-server service-store package)))
  (define (put id body) (answer service-app "PUT" (string-append "/Patient/" id) host (jsexpr->string body)))
  (define bare (hasheq 'resourceType "Patient" 'id "a" 'gender "female" 'name (list (hasheq 'family "Ng"))))
  (define refused (put "a" bare))
  (check-equal? (response-status refused) 422 "no identifier: US Core's profile holds a write that claims nothing")
  (check-true (string-contains? (bytes->string/utf-8 (response-body refused)) "us-core-patient"))
  (check-equal? (response-status (put "a" (hash-set bare 'identifier (list (hasheq 'system "http://example.org/mrn" 'value "1"))))) 201)
  (check-equal? (response-status (answer service-app "DELETE" "/Patient/a" host "")) 405)
  (close-fhir-store service-store))

;; the command takes the guide's directory
(define racket (find-system-path 'exec-file))
(define-values (out err status)
  (let ([o (open-output-string)] [e (open-output-string)])
    (define ok? (parameterize ([current-output-port o] [current-error-port e])
                  (system* racket "-l-" "raco" "fhir-server" "serve-ig" (path->string guide) "--gaps")))
    (values (get-output-string o) (get-output-string e) ok?)))
(check-true status err)
(check-regexp-match #rx"no unmet requirement" err)

(delete-directory/files dir)
