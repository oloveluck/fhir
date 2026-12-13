#lang racket/base

;;; codegen/hooks-spec.rkt — CDS Hooks as data, GENERATED from the specification's own tables.
;;;
;;; CDS Hooks is in no FHIR package as data: it is published as prose with tables (the vendored
;;; Markdown source, fhir-spec/inputs/cds-hooks/, SOURCE.txt). The tables are regular — an object's
;;; is `Field | Optionality | Type | Description` under the heading that names it, a hook's context
;;; `Field | Optionality | Prefetch Token | Type | Description` on the hook's page — so they are
;;; READ, not retyped: `raco fhir regen cds-hooks` writes fhir/reasoning/hooks/spec.rkt, `raco fhir
;;; check cds-hooks` holds the committed file to a fresh generation. A newer specification is
;;; vendored, regenerated, and whatever it changed shows as a diff of that file.
;;;
;;; A Table is (table heading columns rows)
;;;   heading : string            the nearest heading above it, as written (without its #s)
;;;   columns : (listof string)   the header's cells
;;;   rows    : (listof (listof string))   each row's cells, as written
;;;
;;; What is generated: a `wire-object` for each four-column table of the specification (named by
;;; its heading; a second table under one heading is `<heading>/2`), each field's kind the first
;;; emphasised word of its Type and its `ref` the object whose heading the Type links to; and a
;;; `hook-definition` for each hook page (its name from the page's title, version and maturity
;;; from its metadata table, its context from the five-column table).

(require racket/contract racket/file racket/list racket/match racket/path racket/string
         fhir/spec-package
         (only-in "gen.rkt" committed-path))

(provide
 (contract-out
  ;; hooks-spec-files : -> (listof (relpath . content))   pure: nothing is written
  [hooks-spec-files (-> (listof (cons/c (listof string?) string?)))]
  [generate-hooks-spec (-> void?)]
  ;; check-hooks-spec : -> (listof relpath-text)   the files that differ from a fresh generation
  [check-hooks-spec (-> (listof string?))]
  ;; tables-of : string -> (listof Table)   the pipe tables of a Markdown text whose header begins `Field`
  [tables-of (-> string? (listof (list/c string? (listof string?) (listof (listof string?)))))]
  ;; json-examples : -> (listof (cons place string))   every ```json block of the vendored files
  [json-examples (-> (listof (cons/c string? string?)))]))

(define out-root '("reasoning" "hooks"))
(define (input . parts) (apply build-path (path-only (spec-package-path "inputs/cds-hooks/SOURCE.txt")) parts))

;; ---- reading Markdown tables --------------------------------------------------------------------------
;; cells : string -> (listof string)   a table line's cells, trimmed (a leading or trailing pipe is no cell)
(define (cells line)
  (define parts (map string-trim (string-split line "|" #:trim? #f)))
  (let* ([parts (if (and (pair? parts) (string=? (car parts) "")) (cdr parts) parts)]
         [parts (if (and (pair? parts) (string=? (last parts) "")) (drop-right parts 1) parts)])
    parts))

(define (separator? line) (regexp-match? #px"^\\s*\\|?\\s*:?-{3,}" line))

(define (tables-of text)
  (let loop ([lines (string-split text "\n" #:trim? #f)] [heading ""] [tables '()])
    (match lines
      ['() (reverse tables)]
      [(list* (regexp #px"^#+\\s+(.*?)\\s*$" (list _ h)) more) (loop more h tables)]
      [(list* header sep more)
       #:when (and (regexp-match? #px"^\\s*\\|?\\s*Field\\s*\\|" header) (separator? sep))
       (define-values (rows after) (splitf-at more (lambda (l) (and (regexp-match? #rx"[|]" l) (not (string=? (string-trim l) ""))))))
       (loop after heading (cons (list heading (cells header) (map cells rows)) tables))]
      [(cons _ more) (loop more heading tables)])))

;; plain : string -> string   a cell without its Markdown: tags, emphasis and code marks out, a
;; link as its text
(define (plain cell)
  (let* ([t (regexp-replace* #rx"<[^>]*>" cell "")]
         [t (regexp-replace* #rx"\\[([^]]*)\\]\\([^)]*\\)" t "\\1")]
         [t (regexp-replace* #rx"[*`]" t "")])
    (string-trim t)))

;; slug : string -> string   a heading as the anchor a link names it by
(define (slug heading)
  (regexp-replace* #rx"[^a-z0-9-]" (regexp-replace* #rx" +" (string-downcase (plain heading)) "-") ""))

;; optionality : string -> symbol
(define (optionality cell) (string->symbol (string-downcase (plain cell))))

;; kind : string -> symbol   the first word of a Type, as a JSON kind; a Type that is only a link
;; to an object is an object
(define (kind cell)
  (match (regexp-match #px"^\\s*\\*([A-Za-z]+)\\*" cell)
    [(list _ word)
     (case (string-downcase word)
       [("string") 'string] [("url") 'url] [("array") 'array] [("object") 'object]
       [("boolean") 'boolean] [("number" "integer") 'number]
       [else 'any])]
    [_ (if (regexp-match? #rx"\\]\\(#" cell) 'object 'any)]))

;; anchor : string -> string | #f   the anchor of the first link of a Type to this document
(define (anchor cell)
  (match (regexp-match #rx"\\]\\(#([a-z0-9-]+)\\)" cell) [(list _ a) a] [_ #f]))

;; ---- the specification's objects ---------------------------------------------------------------------
;; An ObjectEntry is (list name (listof (list field optionality kind ref)))
;; object-entries : string -> (listof ObjectEntry)
(define (object-entries text)
  (define tables
    (for/list ([t (in-list (tables-of text))]
               #:when (equal? (cadr t) '("Field" "Optionality" "Type" "Description")))
      t))
  ;; a second table under one heading is `<heading>/2`
  (define names
    (for/fold ([seen (hash)] [names '()] #:result (reverse names)) ([t (in-list tables)])
      (define h (plain (car t)))
      (define n (add1 (hash-ref seen h 0)))
      (values (hash-set seen h n) (cons (if (= n 1) h (format "~a/~a" h n)) names))))
  (define by-anchor
    (for/hash ([t (in-list (reverse tables))] [name (in-list (reverse names))]) (values (slug (car t)) name)))
  (for/list ([t (in-list tables)] [name (in-list names)])
    (list name
          (for/list ([row (in-list (caddr t))] #:when (>= (length row) 3))
            (list (plain (car row)) (optionality (cadr row)) (kind (caddr row))
                  (let ([a (anchor (caddr row))]) (and a (hash-ref by-anchor a #f))))))))

;; ---- the hooks ----------------------------------------------------------------------------------------
;; A HookEntry is (list name version maturity (listof (list field optionality token? kind)))
;; hook-entry : string -> HookEntry | #f   a hook page; #f when it has no title naming a hook
(define (hook-entry text)
  (define name (match (regexp-match #px"(?m:^#\\s+`([^`]+)`)" text) [(list _ n) n] [_ #f]))
  (define (metadata key)
    (match (regexp-match (pregexp (string-append "(?mi:^\\|\\s*" key "\\s*\\|\\s*(.*?)\\s*\\|?\\s*$)")) text)
      [(list _ v) (plain v)]
      [_ #f]))
  (define context
    (for*/list ([t (in-list (tables-of text))]
                #:when (equal? (cadr t) '("Field" "Optionality" "Prefetch Token" "Type" "Description"))
                [row (in-list (caddr t))] #:when (>= (length row) 4))
      (list (plain (car row)) (optionality (cadr row)) (equal? (string-downcase (plain (caddr row))) "yes")
            (kind (cadddr row)))))
  (and name (list name (metadata "hookVersion") (or (metadata "hookMaturity") (metadata "Hook maturity")) context)))

(define (hook-pages)
  (sort (for/list ([p (in-directory (input "hooks"))] #:when (regexp-match? #rx"[.]md$" (path->string p))) p)
        string<? #:key path->string))

;; json-examples : -> (listof (cons place text))   place: the file's name and the block's number
(define (json-examples)
  (for*/list ([p (in-list (cons (input "specification.md") (hook-pages)))]
              [(block i) (in-indexed (regexp-match* #px"(?s:```json\\s*\n(.*?)```)" (file->string p) #:match-select cadr))])
    (cons (format "~a#~a" (path->string (file-name-from-path p)) (add1 i)) block)))

;; ---- the file ---------------------------------------------------------------------------------------
(define (source-commit)
  (match (regexp-match #px"(?m:^Commit:\\s+([0-9a-f]{40}))" (file->string (input "SOURCE.txt")))
    [(list _ c) c]
    [_ "an unnamed commit"]))

(define (spec-source)
  (define objects (object-entries (file->string (input "specification.md"))))
  (define hooks (filter values (map (lambda (p) (hook-entry (file->string p))) (hook-pages))))
  (string-append
   "#lang racket/base\n"
   ";;; GENERATED — DO NOT EDIT (verified by raco fhir check).\n"
   ";; CDS Hooks, from the tables of its specification's Markdown source (cds-hooks/docs at\n"
   ";; " (source-commit) ", CC BY 4.0; fhir-spec/inputs/cds-hooks/):\n"
   ";; a `wire-object` for each object the specification defines (its fields, their optionality and\n"
   ";; JSON kind, and the object a field's Type links to) and a `hook-definition` for each hook page\n"
   ";; (its context fields, and which may stand in a prefetch template).\n"
   "(require fhir/kernel/hook-definition)\n"
   "(provide wire-objects hook-definitions)\n\n"
   "(define wire-objects\n  (list"
   (apply string-append
          (for/list ([o (in-list objects)])
            (string-append
             "\n   (wire-object " (format "~s" (car o)) "\n     (list"
             (apply string-append
                    (for/list ([f (in-list (cadr o))])
                      (match-define (list name opt kind ref) f)
                      (format "\n      (wire-field ~s '~a '~a ~s)" name opt kind ref)))
             "))")))
   "))\n\n"
   "(define hook-definitions\n  (list"
   (apply string-append
          (for/list ([h (in-list hooks)])
            (match-define (list name version maturity context) h)
            (string-append
             "\n   (hook-definition " (format "~s ~s ~s" name version maturity) "\n     (list"
             (apply string-append
                    (for/list ([f (in-list context)])
                      (match-define (list field opt token? kind) f)
                      (format "\n      (context-field ~s '~a ~a '~a)" field opt (if token? "#t" "#f") kind)))
             "))")))
   "))\n"))

(define (hooks-spec-files) (list (cons (append out-root '("spec.rkt")) (spec-source))))

(define (generate-hooks-spec)
  (for ([f (in-list (hooks-spec-files))])
    (define p (committed-path (car f) "fhir"))
    (make-directory* (path-only p))
    (call-with-output-file p #:exists 'replace (lambda (o) (display (cdr f) o))))
  (printf "generated fhir/~a from the CDS Hooks specification's tables: 1 file\n" (string-join out-root "/")))

(define (check-hooks-spec)
  (for/list ([f (in-list (hooks-spec-files))]
             #:unless (let ([p (committed-path (car f) "fhir")])
                        (and (file-exists? p) (string=? (file->string p) (cdr f)))))
    (string-join (car f) "/")))

(module+ test
  (require rackunit)
  (define text
    (string-append "## Card Attributes\n\nwords\n\nField | Optionality | Type | Description\n----- | ----- | ----- | --------\n"
                   "`summary` | REQUIRED | *string* | One | two\n"
                   "<nobr>`source`</nobr>| REQUIRED | **[Source](#source)** | where from\n"
                   "`links` | OPTIONAL | *array* of **[Links](#link)** | more\n\nafter\n"
                   "#### Source\n\nField | Optionality | Type | Description\n----- | ----- | ----- | --------\n"
                   "`label` | REQUIRED | *string* | A label\n`url` | OPTIONAL | *URL* | A url\n"
                   "### Other\n\nField | Description\n--- | ---\n`x` | y\n"))
  (check-equal? (map car (tables-of text)) '("Card Attributes" "Source" "Other"))
  (check-equal? (object-entries text)
                '(("Card Attributes" (("summary" required string #f) ("source" required object "Source") ("links" optional array #f)))
                  ("Source" (("label" required string #f) ("url" optional url #f)))))
  (check-equal? (hook-entry (string-append "# `patient-view`\n\n| Metadata | Value\n| ---- | ----\n| hookVersion | 1.0\n"
                                           "| hookMaturity | [5 - Mature](../x)\n\n## Context\n\n"
                                           "Field | Optionality | Prefetch Token | Type | Description\n----- | -------- | ---- | ---- | ----\n"
                                           "`userId` | REQUIRED | Yes | *string* | The user\n`draftOrders` | REQUIRED | No | *object* | A Bundle\n"))
                '("patient-view" "1.0" "5 - Mature" (("userId" required #t string) ("draftOrders" required #f object))))
  (check-false (hook-entry "no title")))
