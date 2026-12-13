#lang racket/base

;;; tests/kept-definitions-test.rkt — the store as a data source keeps its definitions while the
;;; store is what it was (store/data-source.rkt): the same resources, as objects, from one reading
;;; to the next, so what an engine keeps by a resource's identity outlives a request; and any
;;; write — a create, an update, a delete, of any type — is read at once. Data is never kept.

(module+ test
  (require rackunit racket/file racket/list
           fhir/r4/schemas fhir/data-source
           fhir/store/fhir-sqlite fhir/store/fhir-engine fhir/store/data-source)

  (define dir (make-temporary-directory "kept-~a"))
  (define store (open-fhir-store (build-path dir "s.db")))
  (define source (store->data-source store))
  (define (all type) ((data-source-all source) type))
  (define (by-url type url) ((data-source-search source) type (list (cons "url" url))))
  (define (library id text) (hasheq 'resourceType "Library" 'id id 'url (format "http://example.org/Library/~a" id)
                                    'status "active" 'type (hasheq 'text "logic") 'title text))

  (fhir-update! store (library "a" "first"))
  (fhir-update! store (library "b" "second"))
  (fhir-update! store (hasheq 'resourceType "Patient" 'id "p1"))

  (test-case "definitions: the same objects from one reading to the next"
    (define one (all "Library"))
    (define two (all "Library"))
    (check-equal? (sort (map (lambda (r) (hash-ref r 'id)) one) string<?) '("a" "b"))
    (check-true (andmap eq? one two))
    ;; a definition asked by its url is one of them
    (check-true (and (memq (car (by-url "Library" "http://example.org/Library/a")) one) #t))
    (check-equal? (by-url "Library" "http://example.org/Library/none") '()))

  (test-case "a write is read at once: an update, a create, a delete"
    (fhir-update! store (library "a" "changed"))
    (check-equal? (hash-ref (car (by-url "Library" "http://example.org/Library/a")) 'title) "changed")
    (fhir-update! store (library "c" "third"))
    (check-equal? (length (all "Library")) 3)
    (fhir-delete! store "Library" "b")
    (check-equal? (sort (map (lambda (r) (hash-ref r 'id)) (all "Library")) string<?) '("a" "c"))
    (check-equal? (by-url "Library" "http://example.org/Library/b") '())
    ;; a write of another type moves the stamp too: the definitions are read again, and are equal
    (define before (all "Library"))
    (fhir-update! store (hasheq 'resourceType "Patient" 'id "p2"))
    (check-equal? (all "Library") before))

  (test-case "a search that says more than a url is the store's own; data is not kept"
    (check-equal? (map (lambda (r) (hash-ref r 'id))
                       ((data-source-search source) "Library" (list (cons "url" "http://example.org/Library/a") (cons "_id" "a"))))
                  '("a"))
    (define one (all "Patient"))
    (define two (all "Patient"))
    (check-equal? one two)
    (check-false (ormap eq? one two)))

  (delete-directory/files dir))
