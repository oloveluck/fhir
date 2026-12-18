#lang racket/base
;;; ip-statements.rkt — the intellectual property a resource uses: each code system whose codes it
;;; holds, or whose codes a value set it binds or composes takes, with that code system's
;;; copyright (IPStatementsRenderer.genIpStatements, HL7/fhir-ig-publisher at the commit its
;;; 3.0.11 jar was built from). A statement the publisher writes from its own code, not from a
;;; package, is read from `publisher-copyrights.rktd`, with its provenance.
;;;
;;; Data:
;;;   A Use is (use system description code-system): a code system a resource uses — its url, how
;;;   it is named, and its CodeSystem's Def when the definitions hold one.
;;;   Lookups are what the site holds: `defs` (canonical -> Def|#f, definitions.rkt) and
;;;   `fetched` (url -> (cons ValueSet page)|#f: a value set only the terminology server holds).

(require racket/contract racket/list racket/string racket/match racket/runtime-path
         fhir/site/phrases fhir/site/definitions fhir/site/xhtml
         (only-in fhir/site/commonmark commonmark->html)
         (only-in fhir/core/r4/codes code:structure-definition-kind))

(provide (contract-out
          [ip-statements (-> hash? (or/c hash? #f) string? boolean?
                             (-> string? (or/c def? #f)) (-> string? (or/c pair? #f))
                             string?)]
          [guide-ip-statements (-> (listof hash?) (-> hash? (or/c hash? #f)) string?
                                   (-> string? (or/c def? #f)) (-> string? (or/c pair? #f))
                                   string?)]))

(define-runtime-path copyrights-file "publisher-copyrights.rktd")
(define copyrights (call-with-input-file copyrights-file read))
(define before (cdr (assq 'before copyrights)))   ; (system description statement)
(define after (cdr (assq 'after copyrights)))     ; (system statement)
(define tho (cdr (assq 'tho copyrights)))         ; (needle statement)

;; ip-statements : Resource SD|#f package-id example? defs fetched -> string
;; `sd` is the resource with the snapshot drawn when it is a StructureDefinition (the publisher
;; walks the resource as it holds it, its snapshot included)
(define (ip-statements r sd package-id example? defs fetched)
  (define whole (or sd r))
  (define systems
    (remove-duplicates
     (append (coding-systems whole) (definition-systems whole defs fetched))))
  (define title (if example? "example" (describe r)))
  (render (for/list ([sys (in-list systems)]) (cons sys (list (cons (resource-title r) (page-of r)))))
          title package-id defs fetched))

;; guide-ip-statements : (listof Resource) (Resource -> SD|#f) package-id defs fetched -> string
;; the intellectual property the whole guide uses (genIpStatements over the file list): every
;; resource's code systems, each with the resources that use it
(define (guide-ip-statements resources sd-of package-id defs fetched)
  (define users (make-hash))     ; system -> (listof (cons title page)), in the order seen
  (define order '())
  (for ([r (in-list resources)])
    (define whole (or (sd-of r) r))
    (for ([sys (in-list (remove-duplicates (append (coding-systems whole) (definition-systems whole defs fetched))))])
      (unless (hash-has-key? users sys) (set! order (cons sys order)))
      (hash-update! users sys (lambda (l) (append l (list (cons (resource-title r) (page-of r))))) '())))
  (render (for/list ([sys (in-list (reverse order))]) (cons sys (hash-ref users sys)))
          "publication" package-id defs fetched))

;; coding-systems : json -> (listof string)   the system of every Coding and Quantity in the
;; resource, its contained resources and entries (listAllCodeSystems over the element). A Coding
;; and a Quantity are told by their shape: a `system` beside a code, a display, a unit or a
;; number, and no text `value` (an Identifier's, a ContactPoint's)
(define (coding-systems j)
  (cond
    [(hash? j)
     (append (let ([sys (hash-ref j 'system #f)] [v (hash-ref j 'value #f)])
               (if (and (string? sys)
                        (not (string? v))
                        (or (hash-has-key? j 'code) (hash-has-key? j 'display) (hash-has-key? j 'unit)
                            (number? v) (hash-has-key? j 'userSelected))
                        (not (hash-has-key? j 'concept)) (not (hash-has-key? j 'filter)))
                   (list sys)
                   '()))
             (append* (map coding-systems (hash-values j))))]
    [(list? j) (append* (map coding-systems j))]
    [else '()]))

;; definition-systems : Resource defs fetched -> (listof string)   the code systems the resource's
;; definitions name: a profile's bound value sets, an operation's, a questionnaire's answer value
;; sets, a value set's compose and expansion, a code system's supplement (listAllCodeSystems over
;; the resource)
(define (definition-systems r defs fetched)
  (define (value-set url)
    (and (string? url)
         (let* ([u (car (string-split url "|"))] [d (defs u)])
           (cond [(and d (equal? (hash-ref (def-resource d) 'resourceType #f) "ValueSet")) (def-resource d)]
                 [(fetched u) => (lambda (f) (and (equal? (hash-ref (car f) 'resourceType #f) "ValueSet") (car f)))]
                 [else #f]))))
  (define (vs-systems vs)
    (if (not vs) '()
        (append (for*/list ([k (in-list '(include exclude))]
                            [inc (in-list (hash-ref (hash-ref vs 'compose (hasheq)) k '()))]
                            #:when (string? (hash-ref inc 'system #f)))
                  (hash-ref inc 'system))
                (let loop ([cs (hash-ref (hash-ref vs 'expansion (hasheq)) 'contains '())])
                  (append* (for/list ([c (in-list cs)])
                             (append (if (string? (hash-ref c 'system #f)) (list (hash-ref c 'system)) '())
                                     (loop (hash-ref c 'contains '())))))))))
  (match (hash-ref r 'resourceType #f)
    ["StructureDefinition"
     (append* (for/list ([e (in-list (hash-ref (hash-ref r 'differential (hasheq)) 'element '()))])
                (vs-systems (value-set (hash-ref (hash-ref e 'binding (hasheq)) 'valueSet #f)))))]
    ["OperationDefinition"
     (append* (for/list ([p (in-list (hash-ref r 'parameter '()))])
                (vs-systems (value-set (hash-ref (hash-ref p 'binding (hasheq)) 'valueSet #f)))))]
    ["ValueSet" (vs-systems r)]
    ["Questionnaire"
     (let loop ([items (hash-ref r 'item '())])
       (append* (for/list ([i (in-list items)])
                  (append (vs-systems (value-set (hash-ref i 'answerValueSet #f))) (loop (hash-ref i 'item '()))))))]
    ["CodeSystem" (let ([s (hash-ref r 'supplements #f)]) (if (string? s) (list s) '()))]
    [_ '()]))

;; describe : Resource -> string   what a resource is called in the statement's sentence
(define (describe r)
  (match (hash-ref r 'resourceType "")
    ["StructureDefinition"
     (cond [(equal? (hash-ref r 'type #f) "Extension") (phrase "KIND_EXTENSION")]
           [(equal? (hash-ref r 'kind #f) (code:structure-definition-kind "logical")) (phrase "KIND_LOGICAL")]
           [else (phrase "KIND_PROFILE")])]
    [t t]))

;; page-of, resource-title : Resource -> string   how the publisher links and names a resource
(define (page-of r) (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id)))
(define (resource-title r)
  (let ([n (hash-ref r 'name #f)]) (if (string? n) n (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id)))))

;; statement : string defs fetched -> (values statement|#f description|#f def|#f)
;; getCopyRightStatement: the code system the definitions hold, else the one the terminology
;; server supplied (as a Def of its page there)
(define (statement system defs fetched)
  (define (code-system? r) (equal? (hash-ref r 'resourceType #f) "CodeSystem"))
  (define d (or (let ([d (defs system)]) (and d (code-system? (def-resource d)) d))
                (let ([f (fetched system)]) (and f (code-system? (car f)) (def (car f) (cdr f) #f #f #f)))))
  (cond
    [(assoc system before) => (lambda (b) (values (caddr b) (cadr b) d))]
    [else
     (define cs (and d (def-resource d)))
     (define desc (and cs (or (hash-ref cs 'title #f) (hash-ref cs 'name #f))))
     (define copyright (and cs (hash-ref cs 'copyright #f)))
     (cond
       [(string? copyright) (values (copyright-html copyright) desc d)]
       [(assoc system after) => (lambda (a) (values (cadr a) desc d))]
       [else (values #f desc d)])]))

;; copyright-html : string -> string   a copyright's markdown as the publisher writes it: one
;; paragraph's content (parseMDFragmentStripParas), the HL7 Terminology's in its fixed words, its
;; web addresses made links (XhtmlComposer's autoLinks)
(define (copyright-html md)
  (define text (if (string-contains? md (car tho)) (cadr tho) md))
  (define nodes (or (parse-xhtml-fragment (or (commonmark->html text) "")) '()))
  (define content
    (match (filter (lambda (n) (not (and (txt? n) (string=? (string-trim (txt-content n)) "")))) nodes)
      [(list (el "p" _ kids)) kids]
      [ns ns]))
  ;; XhtmlComposer(false, true): an element written pretty (a line break after it), a web address in
  ;; text made a link inline, as part of the text
  (if (null? content) "?"
      (apply string-append
             (for/list ([n (in-list content)])
               (if (txt? n)
                   (compose-xhtml (linked-text (txt-content n)) #:breaks? #f)
                   (compose-xhtml (flatten-groups (list (auto-link n))) #:pretty? #t))))))

;; auto-link : Node -> Node|(listof Node)   every http(s) address in text outside a link as a link
(define (auto-link n)
  (cond
    [(txt? n) (let ([parts (linked-text (txt-content n))]) (if (= (length parts) 1) (car parts) (el-group parts)))]
    [(and (el? n) (not (equal? (el-name n) "a"))) (el (el-name n) (el-attrs n) (flatten-groups (map auto-link (el-children n))))]
    [else n]))
(struct el-group (nodes))
(define (flatten-groups ns) (append* (for/list ([n (in-list ns)]) (if (el-group? n) (el-group-nodes n) (list n)))))

;; linked-text : string -> (listof Node)   the text, each address in it a link (writeText)
(define (linked-text s)
  (define n (string-length s))
  (define (url-char? c)
    (or (char-alphabetic? c) (char-numeric? c) (memv c (string->list ";,/?:@&=+$-_.!~*'()"))))
  (let loop ([i 0] [start 0] [acc '()])
    (define (text-upto j) (if (> j start) (list (txt (substring s start j))) '()))
    (cond
      [(>= i n) (reverse (append (text-upto n) acc))]
      [(and (char=? (string-ref s i) #\h)
            (or (string-prefix? (substring s i) "http://") (string-prefix? (substring s i) "https://")))
       (define end (let scan ([j i]) (if (and (< j n) (url-char? (string-ref s j))) (scan (add1 j)) j)))
       (define end* (if (memv (string-ref s (sub1 end)) '(#\. #\,)) (sub1 end) end))
       (define url (substring s i end*))
       (loop end* end* (cons (el "a" (list (cons "href" url)) (list (txt url))) (append (reverse (text-upto i)) acc)))]
      [else (loop (add1 i) start acc)])))

;; render : (listof (cons system (listof (cons title page)))) string package-id defs fetched -> string
;; each code system with the resources that use it; the statements, sorted, each with the systems
;; it covers (by url) and, for each, the resources by title (one link a title; past three of more
;; than five, the rest behind a button)
(define (render users title package-id defs fetched)
  (define uses
    (for*/list ([u (in-list users)]
                [v (in-value (call-with-values (lambda () (statement (car u) defs fetched)) list))]
                #:when (car v))
      (list (car v) (car u) (cadr v) (caddr v) (cdr u))))
  (define statements (sort (remove-duplicates (map car uses)) string<?))
  (define key2 0)
  (if (null? statements)
      (phrase (if (string-prefix? package-id "hl7.") "IP_NONE" "IP_NONE_EXT"))
      (string-append
       "<p>" (phrase "IP_INTRO" title) "</p>\r\n<ul>\r\n"
       (apply string-append
              (for/list ([stmt (in-list statements)] [k (in-naturals 1)])
                (define n (number->string k))
                (string-append
                 "<li>" stmt
                 "<div data-fhir=\"generated\" id=\"ipp_" n "\"> <button type=\"button\" style=\"cursor: pointer; border: 1px grey solid; background-color: #fcdcb3; padding: 0 3px; margin: 0; color: black; font: inherit\" data-fhir-action=\"show-usage\" data-fhir-target=\"ipp_" n "\" data-fhir-source=\"ipp2_" n "\">Show Usage</button></div><div id=\"ipp2_" n "\" style=\"display: none\">"
                 "\r\n<ul>\r\n"
                 (apply string-append
                        (for/list ([u (in-list (sort (filter (lambda (u) (equal? (car u) stmt)) uses) string<? #:key cadr))])
                          (define desc (or (caddr u) ""))
                          (define d (cadddr u))
                          (set! key2 (add1 key2))
                          (string-append
                           "<li>"
                           (if (and d (def-path d))
                               (string-append "<a href=\"" (escape (def-path d)) "\">" (escape desc) "</a>")
                               (escape desc))
                           ": " (user-links (list-ref u 4) key2) "</li>\r\n")))
                 "</ul>\r\n</div></li>\r\n")))
       "</ul>\r\n")))

;; user-links : (listof (cons title page)) natural -> string   the resources using a system, by
;; title (the last page given for a title), joined by ", " and " and "
(define (user-links users key2)
  (define links (for/fold ([h (hash)]) ([u (in-list users)]) (hash-set h (car u) (cdr u))))
  (define titles (sort (hash-keys links) string<?))
  (define size (length titles))
  (define o (open-output-string))
  (for ([t (in-list titles)] [c (in-naturals 1)])
    (when (and (= c 3) (> size 5))
      (write-string (format "<span id=\"ips_~a\">... <button type=\"button\" style=\"cursor: pointer; border: 1px grey solid; background-color: #fcdcb3; padding: 0 3px; margin: 0; color: black; font: inherit\" data-fhir-action=\"show-more\" data-fhir-target=\"ips_~a\" data-fhir-source=\"ips2_~a\">Show ~a more</button></span><span id=\"ips2_~a\" style=\"display: none\">"
                            key2 key2 key2 (+ (- size 3) 1) key2) o))
    (cond [(and (= c size) (not (= c 1))) (write-string " and " o)]
          [(> c 1) (write-string ", " o)])
    (define page (hash-ref links t))
    (write-string (if page (string-append "<a href=\"" (escape page) "\">" (escape t) "</a>") (escape t)) o))
  (when (> size 5) (write-string "</span>" o))
  (get-output-string o))

;; escape : string -> string   Utilities.escapeXml (not the apostrophe)
(define (escape s)
  (let* ([s (string-replace s "&" "&amp;")] [s (string-replace s "<" "&lt;")]
         [s (string-replace s ">" "&gt;")] [s (string-replace s "\"" "&quot;")])
    s))

(module+ test
  (require rackunit)
  (define none (lambda (u) #f))
  (check-equal? (coding-systems (hasheq 'code (hasheq 'coding (list (hasheq 'system "s" 'code "c")))
                                        'identifier (list (hasheq 'system "i" 'value "1"))
                                        'valueQuantity (hasheq 'value 1 'system "u" 'code "kg")))
                '("s" "u"))
  (check-equal? (ip-statements (hasheq 'resourceType "Patient" 'id "p") #f "hl7.x" #t none none) "No use of external IP")
  (check-regexp-match #rx"SNOMED International"
                      (ip-statements (hasheq 'resourceType "Condition" 'id "c"
                                             'code (hasheq 'coding (list (hasheq 'system "http://snomed.info/sct" 'code "1"))))
                                     #f "hl7.x" #t none none)))
