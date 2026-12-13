#lang racket/base

;;; tests/hooks-spec-test.rkt — the generated CDS Hooks definitions (fhir/reasoning/hooks/spec.rkt)
;;; held to the specification they are generated from: the committed file is a fresh generation,
;;; and the tables, read as definitions, accept the specification's OWN JSON examples — every
;;; context example of every hook page, and each whole request, response and discovery document
;;; of the specification but three, named below, that leave out a field their own table requires.

(module+ test
  (require rackunit json racket/list racket/string
           fhir/codegen/hooks-spec fhir/kernel/hook-definition fhir/reasoning/hooks/spec)

  ;; parsed : string -> hash | #f   an example block as one JSON object (a block that is one
  ;; member, `"context": {…}`, is read as the object holding it)
  (define (parsed text)
    (with-handlers ([(lambda (e) #t) (lambda (e) #f)])
      (define t (string-trim text))
      (define v (string->jsexpr (if (regexp-match? #rx"^\"" t) (string-append "{" t "}") t)))
      (and (hash? v) v)))
  (define (hook-named name) (findf (lambda (h) (equal? (hook-definition-name h) name)) hook-definitions))
  (define examples (for/list ([ex (in-list (json-examples))]) (cons (car ex) (parsed (cdr ex)))))

  (test-case "the committed file is a fresh generation"
    (check-equal? (check-hooks-spec) '()))

  (test-case "what the specification defines"
    (check-equal? (map wire-object-name wire-objects)
                  '("Response" "HTTP Request" "Passing the Access Token to the CDS Service" "HTTP Response"
                    "Card Attributes" "Source" "Suggestion" "Action" "Link" "Feedback" "Suggestion accepted"
                    "OverrideReason" "Coding"))
    (check-equal? (length hook-definitions) 12)
    (check-equal? (hook-definition-context (hook-named "order-sign"))
                  (list (context-field "userId" 'required #t 'string) (context-field "patientId" 'required #t 'string)
                        (context-field "encounterId" 'optional #t 'string) (context-field "draftOrders" 'required #f 'object))))

  (test-case "every context example of a hook's page is a context of that hook"
    (define held
      (for/list ([ex (in-list examples)]
                 #:unless (regexp-match? #rx"^specification" (car ex))
                 #:when (and (cdr ex) (hash-has-key? (cdr ex) 'context)))
        (define hook (hook-named (car (string-split (car ex) ".md"))))
        (cons (car ex) (context-problems hook (hash-ref (cdr ex) 'context)))))
    (check-equal? (length held) 25)
    ;; five examples, of three pages at maturity 0 or 1, do not fit their own page's table: a
    ;; field under another name (`allergyIntolerances`, `dispatched-orders`), a list where the
    ;; table has a Bundle
    (check-equal? (for/list ([h (in-list held)] #:when (pair? (cdr h))) (cons (car h) (length (cdr h))))
                  '(("allergyintolerance-create.md#2" . 1) ("allergyintolerance-create.md#3" . 1)
                    ("appointment-book.md#1" . 1) ("appointment-book.md#2" . 1) ("order-dispatch.md#1" . 1)))
    ;; and every example of the hooks published content calls fits
    (for ([h (in-list held)] #:when (regexp-match? #rx"^(patient-view|order-sign|order-select)" (car h)))
      (check-equal? (cdr h) '() (car h))))

  (test-case "the specification's whole examples: discovery, requests, responses"
    (define (problems v)
      (cond [(hash-has-key? v 'services)
             (append* (for/list ([s (in-list (hash-ref v 'services))]) (wire-problems wire-objects "Response" s "service")))]
            [(hash-has-key? v 'cards) (wire-problems wire-objects "HTTP Response" v "response")]
            [(hash-has-key? v 'hookInstance)
             (append (wire-problems wire-objects "HTTP Request" v "request")
                     (context-problems (hook-named (hash-ref v 'hook)) (hash-ref v 'context #f)))]
            [else #f]))
    (define found
      (for*/list ([ex (in-list examples)] #:when (cdr ex)
                  [ps (in-value (problems (cdr ex)))] #:when ps)
        (cons (car ex) ps)))
    (check-equal? (length found) 8)
    ;; the three that are the specification's own: an example shorter than its table
    (check-equal? (filter (lambda (f) (pair? (cdr f))) found)
                  '(("specification.md#16" "response.systemActions[0].description is REQUIRED and is not there")
                    ("specification.md#18" "response.cards[0].indicator is REQUIRED and is not there")
                    ("specification.md#23" "context.patientId is REQUIRED by the hook `patient-view` and is not there")))))
