#lang racket/base
;;; A profile's mappings, as the mappings view draws them (core's StructureDefinitionRenderer
;;; scanForMappings and genElementMappings, StructureDefinitionMappingProvider): a column for each
;;; mapping, and in each element's row what the element maps to.
;;;
;;; Data:
;;;   A Profile is a StructureDefinition (jsexpr).
;;;   A Mapping is (mapping dest dest-path decl reverse? sd):
;;;     dest the StructureDefinition the mapping is to (#f: its uri names none the guide's context
;;;     holds); dest-path its web page or #f; decl the StructureDefinition.mapping entry that states
;;;     it (the profile's own, or, reversed, dest's naming the profile); sd the profile drawn.
;;;   A Mode is 'in-list (to the guide's own structures), 'not-in-list (to others the context holds)
;;;     or 'other (to nothing the context holds): the publisher's three tables (MapStructureMode).
;;;   A Space is (cons link title): a mapping space of the core package (mappingSpaces.details).
;;;
;;; Not drawn: mappings stated by ConceptMaps (ConceptMapMappingProvider), and, reversed, the
;;; mappings that structures outside the guide state to it (the publisher walks every structure of
;;; its context; no guide compared here has one).

(require racket/contract racket/string racket/list
         (only-in fhir/kernel/extension-definition extension-definition-url)
         (only-in fhir/igtools/extensions ext:mapping-reference)
         fhir/site/xhtml)

(provide (struct-out mapping)
         (contract-out
          [profile-mappings (->* (hash? (or/c 'in-list 'not-in-list 'other)
                                        (-> string? (or/c (cons/c hash? (or/c string? #f)) #f)))
                                 (#:local? (-> string? any/c) #:locals (listof hash?))
                                 (listof mapping?))]
          [mapping-column (-> mapping? hash? (list/c string? string? (or/c string? #f) (or/c string? #f)))]
          [mapping-key (-> mapping? (or/c string? #f))]
          [mapping-comment (-> mapping? (or/c string? #f))]
          [mapping-nodes (-> mapping? hash? (-> string? (or/c (cons/c hash? (or/c string? #f)) #f)) list?)]))

(struct mapping (dest dest-path decl reverse? sd) #:transparent)

(define (ref h k [d #f]) (if (hash? h) (hash-ref h k d) d))
(define (str h k) (let ([v (ref h k)]) (and (string? v) v)))
(define (lst h k) (let ([v (ref h k)]) (if (list? v) v '())))
(define (has? h k) (let ([v (ref h k)]) (and v (not (equal? v "")))))
(define (present r) (or (str r 'title) (str r 'name) ""))
(define (elements-of sd) (lst (ref sd 'snapshot) 'element))

;; linkable? : string|#f -> boolean   Utilities.isAbsoluteUrlLinkable
(define (linkable? s) (and s (regexp-match? #rx"^(https?|ftp):" s)))

;; profile-mappings : Profile Mode Resolve -> (listof Mapping)   scanForMappings: the profile's
;; mappings whose target belongs to the mode, then (to the guide's own structures) those its own
;; structures state to it; a mapping with no value in any element is left out
(define (profile-mappings sd mode resolve #:local? [local? (lambda (u) #f)] #:locals [locals '()])
  (define (structure url)
    (define found (and url (resolve url)))
    (and found (equal? (str (car found) 'resourceType) "StructureDefinition") found))
  (define (include? found ok-for-null?)
    (case mode
      [(in-list) (and found (local? (str (car found) 'url)) #t)]
      [(not-in-list) (and found (not (local? (str (car found) 'url))))]
      [else (and (not found) ok-for-null?)]))
  (define forward
    (for*/list ([decl (in-list (lst sd 'mapping))]
                #:when (str decl 'uri)
                [found (in-value (structure (str decl 'uri)))]
                #:when (include? found #t))
      (mapping (and found (car found)) (and found (cdr found)) decl #f sd)))
  (define items (filter values (map mapping-dest forward)))
  (define reverse
    (if (eq? mode 'in-list)
        (for*/list ([src (in-list locals)]
                    #:unless (memq src items)
                    [decl (in-list (lst src 'mapping))]
                    #:when (equal? (str decl 'uri) (str sd 'url)))
          (define found (structure (str src 'url)))
          (mapping src (and found (cdr found)) decl #t sd))
        '()))
  (filter (lambda (m) (> (value-count m) 0)) (append forward reverse)))

;; identity-map : Element string -> hash|#f   the element's (last) mapping of that identity
(define (identity-map e identity)
  (for/last ([m (in-list (lst e 'mapping))] #:when (equal? (str m 'identity) identity)) m))

;; process-map : string -> string|#f   processMap: what a reverse mapping's text names (the part
;; before a colon, else the text as a path with its function calls taken off)
(define (process-map s)
  (cond [(string-contains? s ":") (car (string-split s ":" #:trim? #f))]
        [else (let loop ([s (string-trim s)])
                (define m (regexp-match #rx"^(.*)\\.[A-Za-z]+\\([^()]*\\)$" s))
                (if m (loop (cadr m)) s))]))

;; value-count : Mapping -> natural   valueCount
(define (value-count m)
  (define identity (str (mapping-decl m) 'identity))
  (cond
    [(mapping-reverse? m)
     (define targets
       (for*/list ([ed (in-list (elements-of (mapping-dest m)))]
                   [x (in-list (lst ed 'mapping))]
                   #:when (equal? (str x 'identity) identity)
                   [s (in-list (string-split (or (str x 'map) "") "," #:trim? #f))]
                   [t (in-value (process-map s))] #:when t)
         t))
     (for/sum ([e (in-list (elements-of (mapping-sd m)))])
       (if (or (member (str e 'id) targets) (member (str e 'path) targets)) 1 0))]
    [else
     (for/sum ([e (in-list (elements-of (mapping-sd m)))])
       (if (for/or ([x (in-list (lst e 'mapping))])
             (and (equal? (str x 'identity) identity) (or (has? x 'map) (has? x 'comment))))
           1 0))]))

;; mapping-column : Mapping (hash string -> Space) -> (list title hint link anchor)   makeColumn
(define (mapping-column m spaces)
  (define decl (mapping-decl m))
  (define name (or (str decl 'name) ""))
  (cond
    [(mapping-dest m) (list name (present (mapping-dest m)) (mapping-dest-path m) (str decl 'identity))]
    [else
     (define ms (and (str decl 'uri) (hash-ref spaces (str decl 'uri) #f)))
     (define hint (cond [(and ms (cdr ms) (not (string=? (cdr ms) ""))) (cdr ms)]
                        [(str decl 'uri)]
                        [else name]))
     (list name hint (mapping-link decl ms) (str decl 'identity))]))

;; mapping-link : decl Space|#f -> string|#f   mappingLink: the tools package's mapping-reference,
;; the mapping space's link, the uri itself, whichever is first an address
(define mapping-reference-url (extension-definition-url ext:mapping-reference))
(define (mapping-link decl ms)
  (define r (for/last ([x (in-list (lst decl 'extension))] #:when (equal? (str x 'url) mapping-reference-url))
              (or (str x 'valueUri) (str x 'valueUrl) (str x 'valueString))))
  (cond [(linkable? r) r]
        [(and ms (linkable? (car ms))) (car ms)]
        [(linkable? (str decl 'uri)) (str decl 'uri)]
        [else #f]))

;; mapping-key : Mapping -> string|#f   getColumnKey
(define (mapping-key m) (let ([i (str (mapping-decl m) 'identity)]) (and i (string-append "map-" i))))
;; mapping-comment : Mapping -> string|#f
(define (mapping-comment m) (str (mapping-decl m) 'comment))

;; lines : string -> (listof Node)   textWithBreaks: a br between lines
(define (lines s)
  (add-between (map txt (regexp-split #rx"\r\n|\n|\r" s)) (el "br" '() '())))

;; mapping-nodes : Mapping Element Resolve -> (listof Node)   render: what goes in the element's div
(define (mapping-nodes m e resolve)
  (define identity (str (mapping-decl m) 'identity))
  (define dest (mapping-dest m))
  (define (in-dest? id) (and dest (for/or ([d (in-list (elements-of dest))]) (equal? (str d 'id) id))))
  (define (dest-ref) (or (mapping-dest-path m) "null"))
  (cond
    [(mapping-reverse? m)
     (define sources
       (for/list ([ed (in-list (elements-of dest))]
                  #:when (let ([x (identity-map ed identity)])
                           (and x (for/or ([s (in-list (string-split (or (str x 'map) "") "," #:trim? #f))])
                                    (let ([t (process-map s)]) (and t (or (equal? t (str e 'id)) (equal? t (str e 'path)))))))))
         ed))
     (define (link ed) (el "a" (list (cons "href" (string-append (dest-ref) "#" (or (str ed 'id) "")))) (list (txt (or (str ed 'path) "")))))
     (if (= (length sources) 1)
         (list (link (car sources)))
         (list (el "ul" '() (for/list ([ed (in-list sources)]) (el "li" '() (list (link ed)))))))]
    [else
     (define x (identity-map e identity))
     (cond
       [(not x) '()]
       [else
        (append
         (if (has? x 'map) (render-map (string-trim (str x 'map)) dest in-dest? dest-ref resolve) '())
         (if (has? x 'comment)
             (append (if (has? x 'map) (list (el "br" '() '())) '())
                     (list (el "span" (list (cons "style" "background-color: #fffde7"))
                               (list (el "i" '() (list (txt (str x 'comment))))))))
             '()))])]))

;; render-map : string … -> (listof Node)   renderMap
(define (render-map s dest in-dest? dest-ref resolve)
  (cond
    [(equal? s "n/a") (list (txt s))]
    [(and (regexp-match? #rx"^https?:" s) (linkable? s) (not (regexp-match? #rx"[\r\n]" s)))
     (define found (resolve s))
     (if (and found (has? (car found) 'url))
         (list (el "a" (list (cons "href" (or (cdr found) s))) (list (txt (present (car found))))))
         (list (el "a" (list (cons "href" s)) (list (txt s)))))]
    [(string-contains? s ":")
     (define l (car (string-split s ":" #:trim? #f)))
     (define r (substring s (add1 (string-length l))))
     (if (in-dest? l)
         (list (el "a" (list (cons "href" (string-append (dest-ref) "#" l)) (cons "title" l)) (lines r)))
         (lines s))]
    [else
     (define p (process-map s))
     (if (and p (in-dest? p))
         (list (el "a" (list (cons "href" (string-append (dest-ref) "#" p)) (cons "title" p)) (lines s)))
         (lines s))]))

(module+ test
  (require rackunit)
  (define sd (hasheq 'url "http://example.org/p"
                     'mapping (list (hasheq 'identity "rim" 'uri "http://hl7.org/v3" 'name "RIM Mapping")
                                    (hasheq 'identity "none" 'uri "http://example.org/none" 'name "Unused"))
                     'snapshot (hasheq 'element (list (hasheq 'id "P" 'path "P" 'mapping (list (hasheq 'identity "rim" 'map "Act\nline two")))))))
  (define spaces (hash "http://hl7.org/v3" (cons "http://www.hl7.org/rim" "RIM Mapping")))
  ;; a mapping to nothing the context holds is an 'other one; one with no value anywhere is dropped
  (define ms (profile-mappings sd 'other (lambda (u) #f)))
  (check-equal? (length ms) 1)
  (check-equal? (mapping-column (car ms) spaces) (list "RIM Mapping" "RIM Mapping" "http://www.hl7.org/rim" "rim"))
  (check-equal? (mapping-key (car ms)) "map-rim")
  (check-equal? (profile-mappings sd 'in-list (lambda (u) #f)) '())
  ;; a map's lines are broken
  (check-equal? (mapping-nodes (car ms) (car (elements-of sd)) (lambda (u) #f))
                (list (txt "Act") (el "br" '() '()) (txt "line two"))))
