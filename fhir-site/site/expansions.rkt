#lang racket/base
;;; expansions.rkt — a value set's codes, as the IG Publisher has them when it draws a page. It
;;; expands a value set itself when the packages hold every code system the value set names, and asks
;;; its terminology server otherwise; a guide keeps the server's answers in input-cache/txcache
;;; (txcache.rkt reads them). So: the server's answer when the cache holds one, else this toolkit's
;;; terminology service ($expand, fhir-tx, loaded by name: fhir-site does not depend on it) over the
;;; build's definitions.
;;;
;;; Data: an Expansion is (listof Contains) — the expansion's `contains`, flat — or (cons 'error
;;; message): the value set could not be expanded (an expansion that is not every code of the value
;;; set is one: the packages lack a code system's content and the server was not asked).
;;; An Expander is a procedure (url -> Expansion), each url expanded once.
;;; A Page-Expander is a procedure (url language -> (cons ValueSet source)|#f): a value set as
;;; expanded for its page — the server's answer the cache keeps (its source the server), else
;;; expanded here (its source "internal", as the IG Publisher marks its own expansions), else #f.

(require racket/contract racket/string racket/list
         fhir/site/definitions
         (only-in fhir/core/r4/extensions ext:valueset-unclosed)
         (only-in fhir/kernel/extension-definition extension-definition-url))

(provide (contract-out
          [make-expander (-> (-> string? (or/c (listof hash?) #f)) (-> string? (or/c def? #f))
                             (-> string? (or/c (listof hash?) (cons/c 'error string?))))]
          [make-page-expander (-> (-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)) (-> string? (or/c def? #f))
                                  (-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)))]))

(define-namespace-anchor here)
(define unclosed-url (extension-definition-url ext:valueset-unclosed))

;; expand/json : -> (resolver url -> ValueSet)|#f   fhir-tx's $expand as FHIR JSON, refusing what it
;; cannot answer (strict), or #f when it is not installed
(define expand/json
  (let ([kept 'unloaded])
    (lambda ()
      (when (eq? kept 'unloaded)
        (set! kept (parameterize ([current-namespace (namespace-anchor->empty-namespace here)])
                     (with-handlers ([exn:fail? (lambda (_) #f)])
                       (define expand (dynamic-require 'fhir/terminology/service 'expand/json))
                       (define strict (dynamic-require 'fhir/terminology/service 'current-terminology-strict?))
                       (lambda (resolver url) (parameterize ([strict #t]) (expand resolver url)))))))
      kept)))

;; make-expander : Expanded Definitions -> Expander
(define (make-expander cached defs)
  (define done (make-hash))
  (define (resolver u [v #f])
    (define d (or (and v (defs (string-append u "|" v))) (defs u)))
    (and d (def-resource d)))
  (define (local url)
    (define expand (expand/json))
    (cond
      [(not expand) (cons 'error "no terminology service is installed (fhir-tx)")]
      [else
       (with-handlers ([exn:fail? (lambda (e) (cons 'error (exn-message e)))])
         (define vs (expand resolver url))
         (define ex (hash-ref vs 'expansion (hash)))
         (if (for/or ([x (in-list (hash-ref ex 'extension '()))]) (equal? (hash-ref x 'url #f) unclosed-url))
             (cons 'error (format "the value set ~a names a code system whose content is not here" url))
             ;; the publisher's own expansion names no version on a code (the server's answers keep theirs)
             (for/list ([c (in-list (flat (hash-ref ex 'contains '())))]) (hash-remove c 'version))))]))
  (lambda (url)
    (define u (car (string-split url "|")))
    (hash-ref! done u (lambda () (or (cached u) (local u))))))

;; make-page-expander : (url language -> (cons ValueSet source)|#f) Definitions -> Page-Expander
(define (make-page-expander cached defs)
  (define done (make-hash))
  (define (resolver u [v #f])
    (define d (or (and v (defs (string-append u "|" v))) (defs u)))
    (and d (def-resource d)))
  (define (local url lang)
    (define expand (expand/json))
    (and expand
         (with-handlers ([exn:fail? (lambda (e) #f)])
           (define vs (expand resolver url))
           (define ex (hash-ref vs 'expansion (hash)))
           (and (not (for/or ([x (in-list (hash-ref ex 'extension '()))]) (equal? (hash-ref x 'url #f) unclosed-url)))
                ;; the publisher's own expansion names each code system's version once, as a
                ;; parameter, and none on a code
                (let* ([cs (hash-ref ex 'contains '())]
                       [used (remove-duplicates
                              (for/list ([c (in-list (flat cs))] #:when (and (hash-ref c 'system #f) (hash-ref c 'version #f)))
                                (string-append (hash-ref c 'system) "|" (hash-ref c 'version))))])
                  (cons (hash-set vs 'expansion
                                  (hash-set (hash-set ex 'contains (unversioned cs))
                                            'parameter (cons (hasheq 'name "displayLanguage" 'valueCode lang)
                                                             (for/list ([u (in-list used)]) (hasheq 'name "used-codesystem" 'valueUri u)))))
                        "internal"))))))
  (lambda (url lang)
    (hash-ref! done (cons url lang) (lambda () (or (cached url lang) (local url lang))))))

;; unversioned : (listof Contains) -> (listof Contains)   no version on a code, at any depth
(define (unversioned cs)
  (for/list ([c (in-list cs)])
    (define c* (hash-remove c 'version))
    (if (hash-has-key? c 'contains) (hash-set c* 'contains (unversioned (hash-ref c 'contains))) c*)))

;; flat : (listof Contains) -> (listof Contains)   nested codes listed after their parent
(define (flat cs)
  (for*/list ([c (in-list cs)] [x (in-list (cons (hash-remove c 'contains) (flat (hash-ref c 'contains '()))))]) x))

(module+ test
  (require rackunit)
  (define vs (hasheq 'resourceType "ValueSet" 'url "http://x/vs" 'status "active"
                     'compose (hasheq 'include (list (hasheq 'system "http://x/cs" 'concept (list (hasheq 'code "a") (hasheq 'code "b")))))))
  (define cs (hasheq 'resourceType "CodeSystem" 'url "http://x/cs" 'status "active" 'content "complete"
                     'concept (list (hasheq 'code "a" 'display "A") (hasheq 'code "b" 'display "B"))))
  (define (defs u) (cond [(equal? u "http://x/vs") (def vs "vs.html" #f #f #f)]
                         [(equal? u "http://x/cs") (def cs "cs.html" #f #f #f)]
                         [else #f]))
  (define e (make-expander (lambda (u) (and (equal? u "http://x/cached") (list (hasheq 'code "c")))) defs))
  ;; the server's answer first
  (check-equal? (e "http://x/cached|1.0") (list (hasheq 'code "c")))
  ;; else expanded here, when fhir-tx is installed
  (when (expand/json)
    (check-equal? (map (lambda (c) (hash-ref c 'code)) (e "http://x/vs")) '("a" "b"))
    (check-equal? (car (e "http://x/nothing")) 'error)))
