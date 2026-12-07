#lang racket/base

;;; ig-language-harness.rkt — a published guide as the oracle of the language derived from it
;;; (fhir/ig). Three laws, each over every resource of the guide's package that claims one of its
;;; profiles:
;;;
;;;   stated   the resource is written as a form in the guide's words, and that form, as text, read
;;;            and built again, is the resource (guide-form/how answers 'words only then);
;;;   valid    the form, held to the guide as a module's build holds it, has no error — the
;;;            guide's own examples are programs of its language that compile;
;;;   shorter  what the guide's words save: the form's text beside the same resource written with
;;;            every value by its element.

(require racket/list racket/string
         fhir/package
         fhir/ig/guide fhir/ig/build fhir/ig/print)

(provide language-law report-law)

;; language-law : string [#:check? b] -> (hash …)   the laws over the guide `spec` names, counted:
;;   'guide "name version"   'claiming n   'words n   'plain n   'type n   'unstated (listof "Type/id")
;;   'differ n     forms the guide's words write otherwise than element by element
;;   'chars-words n  'chars-plain n
;;   'checked n  'invalid (listof (cons "Type/id" first-error))     (with check?)
(define (language-law spec #:check? [check? #t])
  (define g (open-guide spec))
  (define-values (_manifest resources examples) (read-package (guide-file g)))
  (define claiming
    (filter (lambda (j) (and (hash? j) (let ([w (guide-word-of g j)]) (and w (hash-ref (guide-profiles g) w #f)))))
            (map cdr (append resources examples))))
  (define (label j) (format "~a/~a" (hash-ref j 'resourceType "?") (hash-ref j 'id "?")))
  (for/fold ([t (hasheq 'guide (format "~a ~a" (guide-name g) (guide-version g)) 'claiming (length claiming)
                        'words 0 'plain 0 'type 0 'unstated '() 'differ 0 'chars-words 0 'chars-plain 0
                        'checked 0 'invalid '())])
            ([j (in-list claiming)])
    (define-values (form how) (guide-form/how g j))
    (define-values (plain _how) (if (eq? how 'words) (guide-form/how g j #:plain? #t) (values #f #f)))
    (define errors
      (if (and check? form)
          (let-values ([(_json findings) (guide-findings g form)])
            (filter (lambda (f) (member (finding-severity f) '("error" "fatal"))) findings))
          '()))
    (let* ([t (case how
                [(words plain type) (hash-update t how add1)]
                [else (hash-update t 'unstated (lambda (l) (append l (list (label j)))))])]
           [t (if (and form plain)
                  (let ([a (form->text form)] [b (form->text plain)])
                    (hash-update (hash-update (hash-update t 'chars-words (lambda (n) (+ n (string-length a))))
                                              'chars-plain (lambda (n) (+ n (string-length b))))
                                 'differ (lambda (n) (if (equal? a b) n (add1 n)))))
                  t)]
           [t (if (and check? form) (hash-update t 'checked add1) t)]
           [t (if (pair? errors)
                  (hash-update t 'invalid (lambda (l) (append l (list (cons (label j) (finding-message (car errors)))))))
                  t)])
      t)))

;; report-law : (hash …) -> void   one line a law, and each resource that breaks one
(define (report-law t)
  (printf "~a: ~a resources claim a profile of the guide\n" (hash-ref t 'guide) (hash-ref t 'claiming))
  (printf "  stated in the guide's words ~a, element by element ~a, by type ~a, not at all ~a\n"
          (hash-ref t 'words) (hash-ref t 'plain) (hash-ref t 'type) (length (hash-ref t 'unstated)))
  (for ([u (in-list (hash-ref t 'unstated))]) (printf "    not stated: ~a\n" u))
  (printf "  ~a of ~a forms compile with no error\n" (- (hash-ref t 'checked) (length (hash-ref t 'invalid))) (hash-ref t 'checked))
  (for ([i (in-list (hash-ref t 'invalid))]) (printf "    ~a: ~a\n" (car i) (cdr i)))
  (printf "  the guide's words: ~a forms written otherwise; ~a characters where element by element takes ~a (~a%)\n"
          (hash-ref t 'differ) (hash-ref t 'chars-words) (hash-ref t 'chars-plain)
          (if (zero? (hash-ref t 'chars-plain)) 100 (round (/ (* 100.0 (hash-ref t 'chars-words)) (hash-ref t 'chars-plain))))))

(module+ main
  (for ([spec (in-vector (current-command-line-arguments))])
    (report-law (language-law spec))))
