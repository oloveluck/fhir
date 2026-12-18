#lang racket/base
;;; tests/build-project-test.rkt — the law of an incremental build, on a small guide.
;;;
;;; THE LAW: a site built again after an edit is, file for file, the site built from nothing over
;;; the edited guide; and with the edit undone, the first site again. Held here on the guide of
;;; fixture-guide.rkt (seven resources, built in seconds), for an edit of each kind of link a
;;; build follows: an example's own value; a profile another profile is built on; a value set a
;;; profile binds to; a resource taken out of the guide. (fhir-examples' ig-site/incremental-law.rkt
;;; holds the same law on a published guide, where an official run is at hand.)

(require rackunit racket/file racket/list racket/string racket/path
         fhir/site/build-project
         "fixture-guide.rkt")

;; tree : path -> (hash relative-path bytes)   the pages and the site a build left
(define (tree out)
  (for*/hash ([part (in-list '("pages" "site"))]
              [f (in-directory (build-path out part))]
              #:when (file-exists? f))
    (values (path->string (find-relative-path (simplify-path (path->complete-path out)) (simplify-path (path->complete-path f))))
            (file->bytes f))))

;; differing : tree tree -> (listof string)   the files two trees do not share byte for byte
(define (differing a b)
  (sort (append (for/list ([(k v) (in-hash a)] #:unless (equal? v (hash-ref b k #f))) k)
                (for/list ([k (in-hash-keys b)] #:unless (hash-has-key? a k)) k))
        string<?))

(define (resource stem) (cdr (assoc stem fixture-resources)))

;; an Edit is (list name stem (json -> json) (tree -> boolean)): a resource rewritten, and a fact
;; of the site that shows the edit reached where it must
(define (page-holds page text) (lambda (t) (string-contains? (bytes->string/utf-8 (hash-ref t page #"")) text)))
(define edits
  (list
   (list "an example's value" "Patient-bob"
         (lambda (r) (hash-set r 'gender "other"))
         (page-holds "site/en/Patient-bob.html" "other"))
   ;; the profile `member` is built on `person`: its snapshot shows what `person` says of the name
   (list "a profile another is built on" "StructureDefinition-person"
         (lambda (r)
           (hash-set r 'differential
                     (hasheq 'element
                             (for/list ([e (in-list (hash-ref (hash-ref r 'differential) 'element))])
                               (if (equal? (hash-ref e 'id) "Patient.name") (hash-set e 'short "The name the person goes by") e)))))
         (page-holds "site/en/StructureDefinition-member.html" "The name the person goes by"))
   ;; `person` binds an element to the value set: its terminology table names it by its title
   (list "a value set a profile binds to" "ValueSet-moods"
         (lambda (r) (hash-set r 'title "States of mind"))
         (page-holds "site/en/StructureDefinition-person.html" "States of mind"))))

(define root (make-temporary-file "fhir-site-law~a" 'directory))
(define (at . parts) (apply build-path root parts))

(test-case "a site built again is the site built from nothing"
  (write-fixture! (at "guide"))
  (define first-built (build-project (at "guide") (at "out")))
  (check-equal? (built-kept first-built) 0)
  (check-equal? (built-pages first-built) 14)
  (check-equal? (built-warnings first-built) '())
  (define first-tree (tree (at "out")))
  (define all (built-fragments first-built))

  ;; nothing changed: nothing is made
  (let ([again (build-project (at "guide") (at "out"))])
    (check-equal? (built-fragments again) 0)
    (check-equal? (built-kept again) all)
    (check-equal? (built-pages again) 0)
    (check-equal? (differing (tree (at "out")) first-tree) '()))

  (for ([e (in-list edits)])
    (define-values (name stem change holds?) (apply values e))
    (define edited (change (resource stem)))
    ;; built again, in place
    (write-resource! (at "guide") stem edited)
    (define again (build-project (at "guide") (at "out")))
    ;; built from nothing, elsewhere
    (write-fixture! (at "fresh"))
    (write-resource! (at "fresh") stem edited)
    (build-project (at "fresh") (at "fresh-out") #:full? #t)
    (define now (tree (at "out")))
    (check-equal? (differing now (tree (at "fresh-out"))) '() name)
    (check-true (holds? now) name)
    (check-false (holds? first-tree) name)
    ;; less than everything was made, and the rest kept
    (check-true (< 0 (built-fragments again) all) name)
    (check-equal? (+ (built-fragments again) (built-kept again)) all name)
    ;; undone
    (write-resource! (at "guide") stem (resource stem))
    (build-project (at "guide") (at "out"))
    (check-equal? (differing (tree (at "out")) first-tree) '() (string-append name ", undone"))))

(test-case "a resource taken out of the guide leaves nothing behind"
  ;; the guide lists its resources, so this is another guide: everything is built again, and what
  ;; the last build left under <out> is gone
  (define without
    (for/list ([r (in-list fixture-resources)] #:unless (equal? (car r) "Patient-bob"))
      (if (equal? (car r) "ImplementationGuide-example.guide")
          (cons (car r)
                (hash-update (cdr r) 'definition
                             (lambda (d)
                               (hash-update d 'resource
                                            (lambda (rs) (filter (lambda (x) (not (equal? (hash-ref (hash-ref x 'reference) 'reference) "Patient/bob"))) rs))))))
          r)))
  (write-fixture! (at "guide") #:resources without)
  (define again (build-project (at "guide") (at "out")))
  (write-fixture! (at "fresh") #:resources without)
  (build-project (at "fresh") (at "fresh-out") #:full? #t)
  (define now (tree (at "out")))
  (check-equal? (built-kept again) 0)
  (check-equal? (differing now (tree (at "fresh-out"))) '())
  (check-false (hash-has-key? now "site/Patient-bob.html"))
  (check-equal? (filter (lambda (f) (regexp-match? #rx"Patient-bob" f)) (hash-keys now)) '()))

(test-case "--full builds everything whatever the last build left"
  (define full (build-project (at "guide") (at "out") #:full? #t))
  (check-equal? (built-kept full) 0)
  (check-true (> (built-fragments full) 0)))

(delete-directory/files root #:must-exist? #f)
