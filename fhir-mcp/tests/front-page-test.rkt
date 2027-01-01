#lang racket/base

;;; front-page-test.rkt: the docs front page (docs/index.scrbl) and the README show real commands
;;; with their real output. This makes the files the page shows, runs each command as `raco <tool>`,
;;; and holds what it prints to the page, line for line.

(require rackunit racket/file racket/list racket/port racket/string racket/system racket/runtime-path
         json (only-in compiler/find-exe find-exe))

(define-runtime-path index "../../docs/index.scrbl")
(define-runtime-path readme "../../README.md")

;; blocks : string -> (listof string)   the page's literal blocks
(define (blocks text)
  (map cadr (regexp-match* #px"(?s:@verbatim\\|\\{\n(.*?)\n\\}\\|)" text #:match-select values)))

;; A Shown is (cons command (listof line)): a command of a block, with the lines printed under it
(define (shown block)
  (let loop ([lines (string-split block "\n")] [acc '()])
    (cond [(null? lines) (reverse acc)]
          [(string-prefix? (car lines) "$ ")
           (define-values (out rest) (splitf-at (cdr lines) (lambda (l) (not (string-prefix? l "$ ")))))
           (loop rest (cons (cons (substring (car lines) 2) out) acc))]
          [else (loop (cdr lines) acc)])))

(define page (blocks (file->string index)))
(define (block-of start) (or (findf (lambda (b) (string-prefix? b start)) page) (error 'front-page "no block starts ~s" start)))

(define dir (make-temporary-file "front-page~a" 'directory))
(define (put! name text)
  (define p (build-path dir name))
  (make-parent-directory* p)
  (display-to-file (string-append text "\n") p))

(put! "patient.json" (block-of "{\"resourceType\""))
(put! "clinic/a1c.fsh" (block-of "Profile: HbA1cResult"))
(put! "diabetes.cql" (block-of "library Diabetes"))
(put! "intake.map" (block-of "/// url"))
(put! "results.sof" (block-of "CREATE VIEW"))
(put! "my-guide/sushi-config.yaml" (block-of "id: example.clinic"))
(put! "my-guide/input/fsh/patient.fsh" (block-of "Profile: ClinicPatient"))
;; what the page describes in words: Ann's record, her result of 9.4 %, the form she filled in
(put! "data/ann.json" (jsexpr->string (hasheq 'resourceType "Patient" 'id "ann" 'name (list (hasheq 'given '("Ann") 'family "Lee")))))
(put! "data/a1c.json"
      (jsexpr->string
       (hasheq 'resourceType "Observation" 'id "a1c" 'status "final" 'effectiveDateTime "2026-11-02"
               'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "4548-4")))
               'subject (hasheq 'reference "Patient/ann")
               'valueQuantity (hasheq 'value 9.4 'unit "%" 'system "http://unitsofmeasure.org" 'code "%"))))
(put! "form.json"
      (jsexpr->string (hasheq 'resourceType "QuestionnaireResponse" 'status "completed"
                              'item (list (hasheq 'linkId "born" 'answer (list (hasheq 'valueDate "1980-02-01")))))))

;; printed : command -> (listof line)   what it prints, either way, without the note about a default
;; canonical that the page leaves out (CSV ends its lines in CR LF)
(define (printed command)
  (define out (open-output-string))
  (define racket (path->string (find-exe)))
  (parameterize ([current-directory dir] [current-output-port out] [current-error-port out])
    (system (format "'~a' -N raco -l- raco ~a" racket command)))
  (filter (lambda (l) (not (string-prefix? l "  canonical: "))) (regexp-split #rx"\r?\n" (string-trim (get-output-string out) #:left? #f))))

(define (check-shown text-blocks)
  (for* ([b (in-list text-blocks)] [s (in-list (shown b))]
         #:when (pair? (cdr s))
         ;; the agent's build and the Racket program are measured and tested elsewhere
         #:unless (regexp-match? #rx"^(raco|racket|cat|fhir-server build) " (car s)))
    (check-equal? (printed (car s)) (cdr s) (car s))))

(check-shown page)
;; the README's fences hold the same example
(define fences (map cadr (regexp-match* #px"(?s:```[a-z]*\n(.*?)\n```)" (file->string readme) #:match-select values)))
(check-equal? (findf (lambda (b) (string-prefix? b "Profile: HbA1cResult")) fences) (block-of "Profile: HbA1cResult"))
(check-shown fences)
;; the guide of "Build a guide's web site" passes its check
(check-true (ormap (lambda (l) (string-prefix? l "fsh check: 1 example, 0 with errors; 0 errors")) (printed "fsh check my-guide")))

(delete-directory/files dir)
