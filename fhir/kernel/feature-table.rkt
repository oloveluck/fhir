#lang racket/base

;;; feature-table.rkt — what of a guide is implemented, said of EVERY extension and operation its
;;; package gives: the struct, how a table is written and printed, and the laws a table is held to.
;;;
;;; A guide's package states what an extension IS and what an operation TAKES and ANSWERS; that is
;;; generated (codegen/guide.rkt). What a system DOES with them is the guide's prose, written by
;;; hand in the modules a row points to. A table is the index between the two, held both ways: a
;;; row for each thing the package gives and none for anything else; each row that says something
;;; is done names a definition its file has; and an extension the hand-written code names is a row
;;; that says so. A newer package regenerated fails there until a row says what is done with what
;;; is new. questionnaire/features.rkt (Structured Data Capture) and reasoning/features.rkt
;;; (Clinical Practice Guidelines) are the tables.
;;;
;;; A Feature is (feature kind name use state where note)
;;;   kind  : 'extension | 'operation | a kind of the table's own for whatever else its guide's
;;;           package gives and is generated ('code-set, 'profile, 'statement, 'search-parameter)
;;;   name  : the extension's name (the last step of its url) | the operation's code, or its
;;;           definition's id where a guide defines one code twice | the id of anything else
;;;   use   : what it is for, a symbol of the table's own
;;;   state : 'yes | 'partly | 'no | 'shown (about showing something: not in the plan)
;;;           | 'carried (the code names it for what the guide says of it in ANOTHER step, and what
;;;             it means otherwise is not done)
;;;   where : (list collection file definition) | #f   the definition to read
;;;   note  : what is and is not done, in a line; "" when the state says it

(require racket/contract racket/file racket/list racket/string)

(provide (struct-out feature)
         (contract-out
          ;; rows : kind use state name|(list name where note) … -> (listof Feature)
          [rows (->* (symbol? symbol? symbol?) () #:rest list? (listof feature?))]
          [print-features (-> (listof feature?) string? void?)]
          ;; table-problems : features, the generated extension names, the generated operation names,
          ;; how many files the rows point into -> (listof string)   every way the table and the
          ;; code disagree; '() is the law
          ;; #:more: the generated names of each further kind the table has rows for
          [table-problems (->* ((listof feature?) (listof string?) (listof string?) exact-nonnegative-integer?)
                               (#:more (listof (cons/c symbol? (listof string?))))
                               (listof string?))]))

(struct feature (kind name use state where note) #:transparent)

(define (rows kind use state . names+)
  (for/list ([n (in-list names+)])
    (if (string? n)
        (feature kind n use state #f "")
        (feature kind (car n) use state (cadr n) (caddr n)))))

(define (print-features features last-words)
  (define (padded text width) (string-append text (make-string (max 1 (- width (string-length text))) #\space)))
  (for ([f (in-list features)])
    (printf "~a ~a  ~a  ~a~a~a\n"
            (if (eq? (feature-kind f) 'operation) "$" " ")
            (padded (feature-name f) 52)
            (padded (symbol->string (feature-use f)) 12)
            (padded (symbol->string (feature-state f)) 7)
            (if (feature-where f) (format "~a ~a" (cadr (feature-where f)) (caddr (feature-where f))) "")
            (if (string=? (feature-note f) "") "" (string-append "  — " (feature-note f)))))
  (define (count-of state) (count (lambda (f) (eq? (feature-state f) state)) features))
  (printf "\n~a features: ~a done, ~a in part, ~a carried by another step, ~a not, ~a ~a\n"
          (length features) (count-of 'yes) (count-of 'partly) (count-of 'carried) (count-of 'no) (count-of 'shown) last-words))

;; file-of : where -> path | #f   (a package that is not installed: nothing to hold the row to)
(define (file-of where)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (let ([p (collection-file-path (cadr where) (car where))]) (and (file-exists? p) p))))

(define (table-problems features extension-names operation-names file-count #:more [more '()])
  (define (names kind) (sort (for/list ([f (in-list features)] #:when (eq? (feature-kind f) kind)) (feature-name f)) string<?))
  (define (both-ways kind given)
    (append (for/list ([n (in-list (remove* given (names kind)))]) (format "a row for the ~a ~a, which the package does not give" kind n))
            (for/list ([n (in-list (remove* (names kind) given))]) (format "no row for the ~a ~a" kind n))
            (let ([twice (check-duplicates (names kind))]) (if twice (list (format "two rows for the ~a ~a" kind twice)) '()))))
  (define done? (lambda (f) (memq (feature-state f) '(yes partly carried))))
  (define pointers
    (append*
     (for/list ([f (in-list features)])
       (cond
         [(and (done? f) (not (feature-where f))) (list (format "~a says something is done and names no definition" (feature-name f)))]
         [(done? f)
          (define file (file-of (feature-where f)))
          (if (and file
                   (not (regexp-match? (regexp (string-append "[(]define [(]?" (regexp-quote (caddr (feature-where f))) "[ )\n]"))
                                       (file->string file))))
              (list (format "~a: ~a defines no ~a" (feature-name f) (cadr (feature-where f)) (caddr (feature-where f))))
              '())]
         [(feature-where f) (list (format "~a says nothing is done and names a definition" (feature-name f)))]
         [else '()]))))
  ;; `ext:<name>` in the files the rows point to, against the rows
  (define files (remove-duplicates (filter values (for/list ([f (in-list features)] #:when (feature-where f)) (file-of (feature-where f))))))
  (define named
    (remove-duplicates
     (for*/list ([file (in-list files)]
                 [m (in-list (regexp-match* #px"ext:([A-Za-z0-9.-]+)" (file->string file) #:match-select cadr))])
       m)))
  (define done (for/list ([f (in-list features)] #:when (and (eq? (feature-kind f) 'extension) (done? f))) (feature-name f)))
  (append (both-ways 'extension extension-names)
          (both-ways 'operation operation-names)
          (append* (for/list ([kind+names (in-list more)]) (both-ways (car kind+names) (cdr kind+names))))
          (for/list ([f (in-list features)]
                     #:unless (memq (feature-kind f) (append '(extension operation) (map car more))))
            (format "a row of kind ~a, which nothing generated is given for" (feature-kind f)))
          pointers
          ;; (a name that is none of this table's is another guide's: a file may serve several)
          (for/list ([n (in-list named)] #:when (member n extension-names) #:unless (member n done))
            (format "~a is named in the code and its row does not say it is done" n))
          ;; only when every package the rows point into is installed
          (if (= (length files) file-count)
              (for/list ([n (in-list done)] #:unless (member n named))
                (format "~a's row says it is done and no code names it" n))
              '())))

(module+ test
  (require rackunit)
  (define table
    (append (rows 'extension 'x 'yes (list "a" '("fhir" "kernel/feature-table.rkt" "rows") "")) (rows 'extension 'x 'no "b")
            (rows 'operation 'x 'no "op")))
  ;; this file names no extension, so with its one file installed the row for a is the one problem
  (check-equal? (table-problems table '("a" "b") '("op") 1) '("a's row says it is done and no code names it"))
  (check-equal? (table-problems table '("a" "b") '("op") 2) '())
  (check-equal? (table-problems table '("a" "c") '("op") 2)
                '("a row for the extension b, which the package does not give" "no row for the extension c"))
  (check-equal? (table-problems (rows 'extension 'x 'yes "a") '("a") '() 1) '("a says something is done and names no definition"))
  ;; further kinds are held both ways too, and a kind nothing is given for is said
  (check-equal? (table-problems (rows 'code-set 'x 'no "s") '() '() 0 #:more '((code-set "s" "t"))) '("no row for the code-set t"))
  (check-equal? (table-problems (rows 'code-set 'x 'no "s") '() '() 0) '("a row of kind code-set, which nothing generated is given for"))
  (check-equal? (table-problems (rows 'extension 'x 'no (list "a" '("fhir" "kernel/feature-table.rkt" "rows") "")) '("a") '() 0)
                '("a says nothing is done and names a definition"))
  (check-equal? (table-problems (rows 'extension 'x 'yes (list "a" '("fhir" "kernel/feature-table.rkt" "nope") "")) '("a") '() 0)
                '("a: kernel/feature-table.rkt defines no nope")))
