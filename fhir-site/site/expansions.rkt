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
;;; expanded here (its source "internal", as the IG Publisher marks its own expansions), else
;;; composed include by include as the IG Publisher composes it (`composed`), else #f.

(require racket/contract racket/string racket/list
         fhir/site/definitions
         (only-in fhir/core/r4/extensions ext:valueset-unclosed)
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/core/r4/codes code:publication-status))

(provide (contract-out
          [make-expander (-> (-> string? (or/c (listof hash?) #f)) (-> string? (or/c def? #f))
                             (-> string? (or/c (listof hash?) (cons/c 'error string?))))]
          [make-page-expander (->* ((-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)) (-> string? (or/c def? #f)))
                                   (#:parts (-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)))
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

;; make-page-expander : (url language -> (cons ValueSet source)|#f) Definitions
;;                        [#:parts (url language -> (cons ValueSet source)|#f)] -> Page-Expander
;; `parts` is the server's answer for one include sent alone (txcache-include-expansions)
(define (make-page-expander cached defs #:parts [parts (lambda (u l) #f)])
  (define done (make-hash))
  (define (resolver u [v #f])
    (define d (or (and v (defs (string-append u "|" v))) (defs u)))
    (and d (def-resource d)))
  ;; local : url language [resolver] -> (cons ValueSet "internal")|#f   expanded here, when every
  ;; code system it names is here whole
  (define (local url lang [resolve resolver])
    (define expand (expand/json))
    (and expand
         (with-handlers ([exn:fail? (lambda (e) #f)])
           (define vs (expand resolve url))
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
  ;; composed : url language -> (cons ValueSet source)|#f   the IG Publisher's own expansion of a
  ;; value set whose whole expansion it did not ask a server for (ValueSetExpander): each include
  ;; in turn — an import as that value set's page expansion, a system's codes expanded here or, when
  ;; the code system is not here, the server's answer for the include alone (`<url>-inc-<i>`) — the
  ;; codes one after another, at most `page-size` kept, the total every code the parts gave; the
  ;; source the first server a part came from. A value set that excludes is not composed.
  (define (composed url lang)
    (define vs (resolver url))
    (define compose (and vs (hash-ref vs 'compose #f)))
    (and (hash? compose)
         (null? (hash-ref compose 'exclude '()))
         (let ([found
                (for/list ([inc (in-list (hash-ref compose 'include '()))] [i (in-naturals)])
                  (cond
                    [(and (pair? (hash-ref inc 'valueSet '())) (not (hash-ref inc 'system #f)))
                     (for/list ([u (in-list (hash-ref inc 'valueSet))])
                       (define e (page u lang))
                       (and e (let* ([d (resolver u)]
                                     [v (and d (hash-ref d 'version #f))])
                                (cons (hash-update (car e) 'expansion
                                                   (lambda (x) (hash-update x 'parameter
                                                                            (lambda (ps) (append ps (list (hasheq 'name "used-valueset"
                                                                                                                  'valueUri (if (string? v) (string-append (car (string-split u "|")) "|" v) u)))))
                                                                            '())))
                                      (cdr e)))))]
                    [(hash-ref inc 'system #f)
                     (define part (format "~a-inc-~a" url i))
                     (list (or (parts part lang)
                               (local part lang (lambda (u [v #f])
                                                  (if (equal? u part)
                                                      (hasheq 'resourceType "ValueSet" 'url part 'status (code:publication-status "active")
                                                              'compose (hasheq 'include (list inc)))
                                                      (resolver u v))))))]
                    [else (list #f)]))])
           (define pieces (append* found))
           (and (pair? pieces) (andmap values pieces)
                (let* ([codes (append* (for/list ([p (in-list pieces)]) (hash-ref (hash-ref (car p) 'expansion) 'contains '())))]
                       [params (append* (for/list ([p (in-list pieces)])
                                          (for/list ([x (in-list (hash-ref (hash-ref (car p) 'expansion) 'parameter '()))]
                                                     #:unless (equal? (hash-ref x 'name #f) "displayLanguage"))
                                            x)))]
                       [source (or (for/first ([p (in-list pieces)] #:when (and (cdr p) (not (equal? (cdr p) "internal")))) (cdr p))
                                   "internal")])
                  (cons (hash-set vs 'expansion
                                  (hasheq 'total (length codes)
                                          'parameter (cons (hasheq 'name "displayLanguage" 'valueCode lang) params)
                                          'contains (take codes (min page-size (length codes)))))
                        source))))))
  (define (page url lang)
    (hash-ref! done (cons url lang) (lambda () (or (cached url lang) (local url lang) (composed url lang)))))
  page)

;; page-size : natural   how many codes the IG Publisher keeps of an expansion it makes for a page
;; (the `count` its requests carry)
(define page-size 1000)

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
    (check-equal? (car (e "http://x/nothing")) 'error))
  ;; composed: an import (the server's answer), a system here, a system only the server knows (the
  ;; whole cannot be expanded here: http://far's content is not here)
  (define whole (hasheq 'resourceType "ValueSet" 'url "http://x/whole" 'status "active"
                        'compose (hasheq 'include (list (hasheq 'valueSet (list "http://x/imp"))
                                                        (hasheq 'system "http://x/cs" 'concept (list (hasheq 'code "a")))
                                                        (hasheq 'system "http://far" 'filter (list (hasheq 'property "concept" 'op "is-a" 'value "z")))))))
  (define imp (hasheq 'resourceType "ValueSet" 'url "http://x/imp" 'version "2" 'status "active"
                      'compose (hasheq 'include (list (hasheq 'system "http://far" 'filter (list (hasheq 'property "concept" 'op "is-a" 'value "i")))))))
  (define (defs2 u) (cond [(equal? u "http://x/whole") (def whole "w.html" #f #f #f)]
                          [(equal? u "http://x/imp") (def imp "i.html" #f #f #f)]
                          [else (defs u)]))
  (define (answer url codes) (cons (hasheq 'url url 'expansion (hasheq 'total (length codes) 'contains (map (lambda (c) (hasheq 'code c)) codes)))
                                   "tx.example"))
  (define page (make-page-expander (lambda (u l) (and (equal? u "http://x/imp") (answer u '("i1" "i2"))))
                                   defs2
                                   #:parts (lambda (u l) (and (equal? u "http://x/whole-inc-2") (answer u '("z"))))))
  (when (expand/json)
    (define c (page "http://x/whole" "en"))
    (check-equal? (cdr c) "tx.example")
    (check-equal? (map (lambda (x) (hash-ref x 'code)) (hash-ref (hash-ref (car c) 'expansion) 'contains)) '("i1" "i2" "a" "z"))
    (check-equal? (hash-ref (hash-ref (car c) 'expansion) 'total) 4)
    (check-not-false (member (hasheq 'name "used-valueset" 'valueUri "http://x/imp|2")
                             (hash-ref (hash-ref (car c) 'expansion) 'parameter)))
    ;; a part the server did not answer, of a system not here: not composed
    (check-false ((make-page-expander (lambda (u l) #f) defs2) "http://x/whole" "en"))))
