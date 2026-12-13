#lang racket/base

;;; sql-tables-test.rkt — a table defined by a SQL statement over the workspace's views.
;;;
;;; A ViewDefinition reads ONE resource type. A relational schema someone hands you does not: its
;;; `admissions` table has the patient's number, which FHIR keeps on the Patient. So a workspace's
;;; `.sql` files are SQL on FHIR's (sql-files.rkt): `CREATE VIEW admissions AS …` is the table
;;; `admissions` (a SQLView) over the views (and over other such tables, and `fhir.<Type>`), a join
;;; under the column names the schema asks for. Queries then name it as they name a view, and a
;;; query written for that schema runs unchanged. A statement that is no CREATE VIEW is a query
;;; (a SQLQuery): run, with its parameters, and selected from by nothing.

(require rackunit racket/file racket/string json
         fhir/mcp/workspace fhir/mcp/verbs fhir/mcp/init
         (only-in fhir/mcp/tools tool-name tool-run)
         (only-in fhir/mcp/resources learn-text guide-block-text))

;; caller : hub -> (name args -> (values answer error?))
(define ((caller h) name args)
  (define tools (for/hash ([t (in-list (workspace-tools h))]) (values (tool-name t) t)))
  (define-values (text err?) ((tool-run (hash-ref tools name)) args))
  (values (with-handlers ([exn:fail? (lambda (_) text)]) (string->jsexpr text)) err?))

(define dir (make-temporary-directory "sql-tables-~a"))
(void (init-workspace! dir))
(define h (open-hub dir))
(define call* (caller h))
(define (call name args) (let-values ([(a err?) (call* name args)]) (check-false err? (format "~a: ~a" name a)) a))
(define (refused name args) (let-values ([(a err?) (call* name args)]) (check-true err? (format "~a" a)) (format "~a" a)))
(define (rows sql) (hash-ref (call "query" (hasheq 'language "sql" 'text sql)) 'rows))

(with-hub h
  (lambda ()
    (define st
      (call "stage"
            (hasheq 'fsh
                    (string-append
                     "Instance: ann\nInstanceOf: Patient\n* identifier.value = \"1001\"\n* gender = #female\n\n"
                     "Instance: bob\nInstanceOf: Patient\n* identifier.value = \"1002\"\n* gender = #male\n\n"
                     "Instance: stay1\nInstanceOf: Encounter\n* status = #finished\n* class = http://terminology.hl7.org/CodeSystem/v3-ActCode#IMP\n"
                     "* identifier.value = \"5001\"\n* subject = Reference(Patient/ann)\n"
                     "* period.start = \"2125-01-01T10:00:00-05:00\"\n* period.end = \"2125-01-04T09:30:00-05:00\"\n\n"
                     "Instance: stay2\nInstanceOf: Encounter\n* status = #in-progress\n* class = http://terminology.hl7.org/CodeSystem/v3-ActCode#EMER\n"
                     "* identifier.value = \"5002\"\n* subject = Reference(Patient/bob)\n* period.start = \"2125-03-01T23:50:00-05:00\"\n"))))
    (call "commit" (hasheq 'stage (hash-ref st 'stage) 'reason "intake"))
    ;; the guide's own files (`raco fhir guide tables`): two views, each of one resource with its
    ;; keys, and the table the schema asks for — the admission with its patient's number
    (define guide (learn-text "tables"))
    (call "write" (hasheq 'path "fhir_patients.view.json" 'text (guide-block-text guide "fhir_patients")))
    (call "write" (hasheq 'path "fhir_admissions.view.json" 'text (guide-block-text guide "fhir_admissions")))
    (define written (call "write" (hasheq 'path "admissions.sql" 'text (guide-block-text guide "admissions"))))
    (check-equal? (hash-ref written 'language) "sql")
    (check-equal? (hash-ref written 'problems) '())
    ;; a query written for that schema, as it stands (the guide's)
    (check-true (regexp-match? (regexp-quote "SELECT admissions.hadm_id FROM admissions WHERE admissions.subject_id = 1001 AND admissions.dischtime IS NOT NULL") guide))
    (check-equal? (rows "SELECT admissions.hadm_id FROM admissions WHERE admissions.subject_id = 1001 AND admissions.dischtime IS NOT NULL")
                  (list (hasheq 'hadm_id 5001)))
    (check-equal? (rows "SELECT COUNT(*) AS open FROM admissions WHERE admissions.dischtime IS NULL") (list (hasheq 'open 1)))
    (check-equal? (rows "SELECT strftime('%Y-%m-%d', admittime) AS day FROM admissions ORDER BY 1")
                  (list (hasheq 'day "2125-01-01") (hasheq 'day "2125-03-01"))
                  "the day as the record wrote it: 23:50 at -05:00 is the 1st, not the 2nd of UTC")
    ;; the file runs as any file does, its result named by it
    (define ran (call "run" (hasheq 'path "admissions.sql")))   ; a file of one view runs the view
    (check-equal? (hash-ref ran 'columns) '("subject_id" "hadm_id" "admittime" "dischtime"))
    (check-equal? (hash-ref (hash-ref ran 'summary) 'rows) 2)
    ;; a table defined over another defined table
    (call "write" (hasheq 'path "stays_per_patient.sql" 'text "CREATE VIEW stays_per_patient AS SELECT subject_id, COUNT(*) AS stays FROM admissions GROUP BY subject_id"))
    (check-equal? (rows "SELECT stays FROM stays_per_patient WHERE subject_id = 1002") (list (hasheq 'stays 1)))
    ;; a commit shows in the table: its views are made again, the table is only a statement
    (define st2 (call "stage" (hasheq 'fsh (string-append "Instance: stay3\nInstanceOf: Encounter\n* status = #finished\n"
                                                           "* class = http://terminology.hl7.org/CodeSystem/v3-ActCode#IMP\n* identifier.value = \"5003\"\n"
                                                           "* subject = Reference(Patient/bob)\n* period.start = \"2125-04-01T08:00:00-05:00\"\n* period.end = \"2125-04-02T08:00:00-05:00\"\n"))))
    (call "commit" (hasheq 'stage (hash-ref st2 'stage) 'reason "second stay"))
    (check-equal? (rows "SELECT stays FROM stays_per_patient WHERE subject_id = 1002") (list (hasheq 'stays 2)))

    ;; the resource behind a row (the guide's advice): an answer computed over the schema can say
    ;; what it rests on, and the resource is one call away
    (call "write" (hasheq 'path "stays.sql" 'text "CREATE VIEW stays AS SELECT CAST(a.hadm_id AS INTEGER) AS hadm_id, 'Encounter/' || a.id AS fhir_id FROM fhir_admissions a"))
    (check-equal? (rows "SELECT fhir_id FROM stays WHERE hadm_id = 5001") (list (hasheq 'fhir_id "Encounter/stay1")))
    (let-values ([(text err?) (call* "describe" (hasheq 'ref "Encounter/stay1" 'as "fsh"))])
      (check-false err?)
      (check-regexp-match #rx"InstanceOf: Encounter" (format "~a" text)))

    ;; ---- what is wrong is said -----------------------------------------------------------------
    ;; not a reading statement: a problem of the file, when it is written
    (define bad (call "write" (hasheq 'path "wipe.sql" 'text "DELETE FROM admissions")))
    (check-regexp-match #rx"wipe.sql:1:1 error: a statement of a SQL file is a query" (car (hash-ref bad 'problems)))
    (call "write" (hasheq 'path "wipe.sql" 'text ""))
    ;; a column its views lack: said when the table is used, naming the table
    (call "write" (hasheq 'path "broken.sql" 'text "CREATE VIEW broken AS SELECT a.shoe_size FROM fhir_admissions a"))
    (check-regexp-match #rx"no such column: a.shoe_size" (refused "query" (hasheq 'language "sql" 'text "SELECT * FROM broken")))
    (call "write" (hasheq 'path "broken.sql" 'text ""))
    ;; one name, one definition
    (call "write" (hasheq 'path "fhir_patients.sql" 'text "CREATE VIEW fhir_patients AS SELECT 1 AS x"))
    (check-regexp-match #rx"fhir_patients.sql and a view are both named fhir_patients" (refused "query" (hasheq 'language "sql" 'text "SELECT * FROM admissions")))
    (call "write" (hasheq 'path "fhir_patients.sql" 'text ""))
    (check-equal? (length (rows "SELECT * FROM admissions")) 3)

    ;; ---- as SQL on FHIR writes it ---------------------------------------------------------------
    ;; a query is no table: run with its parameters; selected from, it is said what it is
    (call "write" (hasheq 'path "stays-of.sql" 'text (guide-block-text guide "stays-of")))
    (define of (call "run" (hasheq 'path "stays-of.sql" 'parameters (hasheq 'subject 1002))))
    (check-equal? (map (lambda (r) (hash-ref r 'hadm_id)) (hash-ref of 'rows)) '(5002 5003))
    (check-regexp-match #rx"subject is an integer, and \"many\" is no number"
                        (refused "run" (hasheq 'path "stays-of.sql" 'parameters (hasheq 'subject "many"))))
    (define unset (call "run" (hasheq 'path "stays-of.sql")))
    (check-equal? (hash-ref unset 'rows) '())
    (check-regexp-match #rx"no value was given for the parameter `subject`" (car (hash-ref (hash-ref unset 'summary) 'notes)))
    (call "write" (hasheq 'path "latest.sql" 'text "SELECT max(admittime) AS t FROM admissions"))
    (check-regexp-match #rx"latest.sql states `latest` as a query.*CREATE VIEW latest AS"
                        (refused "query" (hasheq 'language "sql" 'text "SELECT * FROM latest")))
    ;; several statements in one file: each view a table; a query names itself
    (call "write" (hasheq 'path "schema.sql" 'text (string-append "CREATE VIEW women AS SELECT subject_id FROM fhir_patients WHERE gender = 'female';\n"
                                                                    "CREATE VIEW men AS SELECT subject_id FROM fhir_patients WHERE gender = 'male';\n"
                                                                    "-- @name: everyone\nSELECT * FROM women UNION ALL SELECT * FROM men")))
    (check-equal? (rows "SELECT subject_id FROM men") (list (hasheq 'subject_id "1002")))
    (check-equal? (hash-ref (call "run" (hasheq 'path "schema.sql")) 'rows) (list (hasheq 'subject_id "1001") (hasheq 'subject_id "1002")))
    (check-equal? (hash-ref (call "run" (hasheq 'path "schema.sql" 'entry "women")) 'rows) (list (hasheq 'subject_id "1001")))
    ;; and the resources a file compiles to are the workspace's, as the guide defines them
    (let ([d (call "describe" (hasheq 'ref "http://example.org/fhir/Library/women"))])
      (check-equal? (hash-ref d 'resourceType #f) "Library"))
    (call "write" (hasheq 'path "schema.sql" 'text ""))
    ;; a resource type read as a table, no view written (the guide's own block)
    (call "write" (hasheq 'path "admissions.sql" 'text (guide-block-text guide "admissions-direct")))
    (check-equal? (rows "SELECT admissions.hadm_id FROM admissions WHERE admissions.subject_id = 1001 AND admissions.dischtime IS NOT NULL")
                  (list (hasheq 'hadm_id 5001)))
    (check-equal? (rows "SELECT count(*) AS n FROM admissions") (list (hasheq 'n 3)))
    ;; and asked without a file
    (check-equal? (rows "SELECT e.status, count(*) AS n FROM fhir.Encounter e GROUP BY e.status ORDER BY 1")
                  (list (hasheq 'status "finished" 'n 2) (hasheq 'status "in-progress" 'n 1)))))

;; a new process's first call is a new hub: describe reads the workspace's files as run and query
;; do (from the shell, a canonical the workspace defines was "no definition")
(let* ([fresh (open-hub dir)] [call2 (caller fresh)])
  (call "write" (hasheq 'path "kinds.sql" 'text "CREATE VIEW kinds AS SELECT DISTINCT e.status FROM fhir.Encounter e"))
  (with-hub fresh
    (lambda ()
      (define-values (d err?) (call2 "describe" (hasheq 'ref "http://example.org/fhir/Library/kinds")))
      (check-false err? (format "~a" d))
      (check-equal? (hash-ref d 'name #f) "kinds"))))

(delete-directory/files dir)
