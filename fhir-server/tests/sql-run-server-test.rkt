#lang racket/base
;;; A generated server that serves SQL on FHIR's operations (`make-ig-server #:operations`,
;;; `raco fhir-server serve-ig … --operation '$sql-run'`): a query written as SQL, compiled to the
;;; guide's SQLQuery and the ViewDefinitions it reads, sent as $sql-run's own inputs (the subject
;;; inline, the views as `context`, a parameter in `parameters`) and answered over the store's data
;;; as a raw stream; /metadata names the operations; a server not asked serves neither.

(module+ test
  (require rackunit racket/file racket/string json
           fhir/store/fhir-sqlite fhir/store/ig-server
           (only-in fhir/store/ig-plan server-rest)
           (only-in fhir/http/server answer response-status response-body response-content-type)
           (only-in sql-on-fhir/script sql->resources)
           fsh/project)

  (define dir (make-temporary-directory "sql-run-server-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (display-to-file "id: example.sql\ncanonical: http://example.org/sql\nname: Sql\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n"
                   (build-path guide "sushi-config.yaml"))
  (display-to-file
   (string-append
    "Instance: ann\nInstanceOf: Patient\nUsage: #example\n* gender = #female\n* birthDate = \"1970-02-03\"\n\n"
    "Instance: bo\nInstanceOf: Patient\nUsage: #example\n* gender = #male\n* birthDate = \"1985-06-07\"\n\n"
    "Instance: cy\nInstanceOf: Patient\nUsage: #example\n* gender = #female\n* birthDate = \"1990-01-01\"\n")
   (build-path guide "guide.fsh"))
  (define tgz (build-path dir "sql.tgz"))
  (void (pack-project! (compile-project guide) tgz))

  (define (server ops)
    (define srv (make-ig-server (open-fhir-store (build-path dir (format "s~a.db" (length ops))))
                                tgz #:url "http://example.org/fhir" #:operations ops))
    (load-ig-examples! srv)
    (ig-server-app srv))
  (define host '(("host" . "example.org") ("content-type" . "application/fhir+json")))
  (define (ask app method target [body #f])
    (answer app method target host (if body (jsexpr->string body) "")))

  (define query
    (string-append "-- @name: by_sex\n-- @param: born_before date\n"
                   "SELECT p.gender AS sex, count(*) AS n FROM fhir.Patient p\n"
                   "WHERE p.birthDate < :born_before GROUP BY p.gender ORDER BY p.gender\n"))
  (define-values (libraries views)
    (let ([rs (sql->resources query "by_sex.sql")])
      (values (filter (lambda (r) (equal? (hash-ref r 'resourceType) "Library")) rs)
              (filter (lambda (r) (equal? (hash-ref r 'resourceType) "ViewDefinition")) rs))))
  (define (run-body format)
    (hasheq 'resourceType "Parameters"
            'parameter (append (list (hasheq 'name "subjectResource" 'resource (car libraries)))
                               (for/list ([v (in-list views)]) (hasheq 'name "context" 'resource v))
                               (list (hasheq 'name "parameters"
                                             'resource (hasheq 'resourceType "Parameters"
                                                               'parameter (list (hasheq 'name "born_before" 'valueDate "1989-01-01"))))
                                     (hasheq 'name "_format" 'valueCode format)))))

  (define app (server '("$sql-run" "$sql-export")))

  (test-case "/metadata names the operations asked for, at the system level"
    (define cs (bytes->jsexpr (response-body (ask app "GET" "/metadata"))))
    (define names (map (lambda (o) (hash-ref o 'name)) (hash-ref (car (hash-ref cs 'rest)) 'operation '())))
    (check-not-false (member "sql-run" names))
    (check-not-false (member "sql-export" names)))

  (test-case "a query sent as the spec's inputs, over the store's data: a raw stream"
    (define r (ask app "POST" "/$sql-run" (run-body "csv")))
    (check-equal? (response-status r) 200)
    (check-regexp-match #rx"csv" (response-content-type r))
    ;; CSV as RFC 4180 writes it: a CRLF after each record
    (check-equal? (bytes->string/utf-8 (response-body r)) "sex,n\r\nfemale,1\r\nmale,1\r\n"))

  (test-case "a parameter of the wrong type is the client's mistake"
    (define body (run-body "csv"))
    (define bad (hash-set body 'parameter
                          (for/list ([p (in-list (hash-ref body 'parameter))])
                            (if (equal? (hash-ref p 'name) "parameters")
                                (hash-set p 'resource (hasheq 'resourceType "Parameters"
                                                              'parameter (list (hasheq 'name "born_before" 'valueString "soon"))))
                                p))))
    (check-equal? (response-status (ask app "POST" "/$sql-run" bad)) 400))

  (test-case "a server not asked serves neither"
    (define plain (server '()))
    (define cs (bytes->jsexpr (response-body (ask plain "GET" "/metadata"))))
    (check-false (member "sql-run" (map (lambda (o) (hash-ref o 'name)) (hash-ref (car (hash-ref cs 'rest)) 'operation '()))))
    (check-not-equal? (response-status (ask plain "POST" "/$sql-run" (run-body "csv"))) 200))

  (test-case "an operation nothing implements is said, with the ones that are"
    (check-exn #rx"no operation [$]nothing is implemented here [(]the operations: .*[$]sql-run"
               (lambda () (server '("$nothing")))))

  (delete-directory/files dir))
