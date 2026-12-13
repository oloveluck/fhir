#lang racket/base

;;; sql-files.rkt — a workspace's `.sql` files as SQL on FHIR defines them.
;;;
;;; A `.sql` file is a script of the SQL on FHIR guide (sql-on-fhir's script.rkt; its LANGUAGE.md,
;;; "SQL files"): `CREATE VIEW name AS <query>` is a SQLView, a table other SQL selects from by
;;; its name; a statement that reads is a SQLQuery, which is run (`run path=q.sql`, with its
;;; `@param`s) and selected from by nothing. `fhir.<Type> alias` reads a resource type as a table,
;;; `alias.<FHIRPath>` its values: a ViewDefinition is derived for each alias, and the statement's
;;; SQL reads it under the name the derived view is given. Compiling reads no data.
;;;
;;; Data definitions.
;;; A Stmt is (stmt kind name sql derived library): 'view | 'query, its name, its SQL as it is run
;;;   (each `fhir.<Type> alias` read through its derived view), the ViewDefinitions derived for it
;;;   and its Library (SQLView or SQLQuery).
;;; Known is (hash name -> canonical): the tables a statement may name that its file does not
;;;   define — the workspace's views and the SQL views of its other `.sql` files.

(require racket/contract racket/list racket/string racket/path racket/match
         (only-in sql-on-fhir/script compile-sql scripted-resource)
         (only-in sql-on-fhir/library library->artifact library-kind artifact-contents content-sql artifact-name)
         (only-in sql-on-fhir/sql-text sql-words))

(provide (struct-out stmt)
         (contract-out
          ;; file-statements : path text canonical Known -> (values (listof Stmt) (listof diagnostic))
          ;; raises exn:fail:diagnostic at the first problem of the text
          [file-statements (-> path-string? string? string? (hash/c string? string?) (values (listof stmt?) list?))]
          ;; view-names-of : text -> (listof name)   the names the file's `CREATE VIEW`s give (read
          ;; without compiling: what the other files may name)
          [view-names-of (-> string? (listof string?))]
          ;; statement-resources : (listof Stmt) -> (listof jsexpr)   each statement's derived views
          ;; and its Library, in order
          [statement-resources (-> (listof stmt?) (listof hash?))]
          ;; fhir-sources? : text -> boolean   does the text read a resource type as a table
          ;; (`fhir.<Type>`)?
          [fhir-sources? (-> string? boolean?)]))

(struct stmt (kind name sql derived library) #:transparent)

;; file-statements : path text canonical Known -> (values (listof Stmt) warnings)
(define (file-statements path text canonical known)
  (define-values (scripted warnings) (compile-sql text path #:canonical canonical #:tables known))
  (values
   (let loop ([rs (map scripted-resource scripted)] [views '()] [acc '()])
     (match rs
       ['() (reverse acc)]
       [(cons r more)
        (if (equal? (hash-ref r 'resourceType #f) "ViewDefinition")
            (loop more (cons r views) acc)
            (let ([a (library->artifact r)])
              (loop more '() (cons (stmt (library-kind r) (artifact-name a) (content-sql (car (artifact-contents a)))
                                         (reverse views) r)
                                   acc))))]))
   warnings))

;; view-names-of : text -> (listof name)
(define (view-names-of text)
  (for/list ([m (in-list (regexp-match* #px"(?i:\\bcreate\\s+view\\s+)([A-Za-z_][A-Za-z0-9_]*)" (strip-comments text) #:match-select cadr))])
    m))

;; strip-comments : text -> text   (`--` to the end of a line, `/* … */`)
(define (strip-comments text)
  (regexp-replace* #px"--[^\n]*|/\\*.*?\\*/" text " "))

(define (statement-resources stmts)
  (append* (for/list ([s (in-list stmts)]) (append (stmt-derived s) (list (stmt-library s))))))

;; fhir-sources? : text -> boolean
(define (fhir-sources? text)
  (and (member "fhir" (map string-downcase (sql-words text)))
       (regexp-match? #px"(?i:\\bfhir)\\.[A-Z]" text)
       #t))

(module+ test
  (require rackunit)
  (define known (hash "patients" "http://x.org/ViewDefinition/patients"))
  (define-values (ss ws)
    (file-statements "report.sql"
                     (string-append "CREATE VIEW women AS\nSELECT p.id, p.birthDate AS born FROM fhir.Patient p WHERE p.gender = 'female';\n\n"
                                    "-- @name: born_since\n-- @param: since date\nSELECT id, born FROM women WHERE born >= :since")
                     "http://x.org" known))
  (check-equal? (map stmt-kind ss) '(view query))
  (check-equal? (map stmt-name ss) '("women" "born_since"))
  (check-equal? (map (lambda (v) (hash-ref v 'name)) (stmt-derived (car ss))) '("women_p"))
  (check-regexp-match #rx"FROM women_p" (stmt-sql (car ss)))
  (check-equal? (map (lambda (r) (hash-ref r 'resourceType)) (statement-resources ss)) '("ViewDefinition" "Library" "Library"))
  (check-equal? (view-names-of "-- CREATE VIEW no AS SELECT 1\ncreate view Yes as select 1; CREATE  VIEW b AS SELECT 2") '("Yes" "b"))
  (check-true (fhir-sources? "SELECT p.id FROM fhir.Patient p"))
  (check-false (fhir-sources? "SELECT 'fhir.Patient' FROM t"))
  (check-false (fhir-sources? "SELECT fhir_id FROM t")))
