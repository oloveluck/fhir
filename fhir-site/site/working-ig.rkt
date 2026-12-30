#lang racket/base
;;; working-ig.rkt — the ImplementationGuide as the IG Publisher hands it to the template
;;; (template/onGenerate-ig-working.json), made from the guide's own ImplementationGuide:
;;;
;;;   - the template's onLoad.xslt, read from the template and done here: a licence when the
;;;     guide states none, and the parameters it fills in (each `setParameter` of its
;;;     `addParameters`, in order, unless the guide states the code — or, for a parameter that may
;;;     be given several times, the code with that value). For a guide of FHIR R4 or older the
;;;     stylesheet writes the parameters R4 does not know as ig-parameter extensions, which the
;;;     publisher reads back as parameters after the ones R4 knows: so the parameters are R4's own
;;;     (the guide's, then the defaults), then the guide's others, then the other defaults;
;;;   - the publisher's own (PublisherIGLoader, PublisherProcessor): HL7 Terminology and the HL7
;;;     Extension Pack as dependencies when the guide does not name them (the newest version the
;;;     package cache holds, first in the list, with the comment that says why); the tools package
;;;     it was built with, as an internal dependency; the guide's language (en unless stated);
;;;     the time of the run; each page's standards status (its own, else its parent's, else
;;;     informative); each resource's kind (resource-information: its type, a StructureDefinition
;;;     by its kind) and the page it is rendered at; an example's profile pinned to its version
;;;     when the guide pins canonicals (`pin-canonicals`: pin-all); descriptions without trailing
;;;     white space.
;;; Not made: the guide's narrative (no page of the site reads it).
;;;
;;; Data:
;;;   An IG is FHIR JSON (hasheq). A Default is (default code value supplement? condition): a
;;;   parameter onLoad.xslt fills in, the condition #f or the code of a parameter that must be
;;;   `true` for it to be filled in.

(require racket/contract racket/list racket/string racket/file (prefix-in x: xml) (only-in json read-json)
         (only-in fhir/kernel/extension-definition extension-json extension-definition-url)
         (only-in fhir/core/r4/extensions ext:structuredefinition-standards-status)
         (only-in fhir/core/r4/codes code:spdx-license code:standards-status code:structure-definition-kind code:type-derivation-rule
                  codes:guide-parameter-code)
         (only-in fhir/kernel/code-set code-set-codes)
         (only-in fhir/igtools/extensions ext:implementationguide-dependency-comment ext:ig-internal-dependency)
         (only-in fhir/igtools/codes code:ig-parameters)
         (only-in fhir/site/template page-url information-url))

(provide (struct-out default)
         (contract-out
          [template-defaults (-> bytes? (listof default?))]
          [working-ig (->* (hash? (listof hash?) (listof default?) hash?)
                           (#:now string? #:latest (-> string? (or/c string? #f)))
                           hash?)]
          [newest-cached-version (-> string? (or/c string? #f))]
          [current-run-time (-> string?)]))

(struct default (code value supplement? condition) #:transparent)

;; ---- the template's onLoad.xslt --------------------------------------------------------------------
;; template-defaults : bytes -> (listof Default)   the parameters onLoad.xslt's addParameters fills in,
;; in order, read from its text
(define (template-defaults xslt)
  (define doc (parameterize ([x:collapse-whitespace #t]) (x:read-xml (open-input-bytes xslt))))
  (define (els e) (filter x:element? (x:element-content e)))
  (define (attr e n) (for/first ([a (x:element-attributes e)] #:when (eq? (x:attribute-name a) n)) (x:attribute-value a)))
  (define (literal s) (and s (let ([m (regexp-match #rx"^'(.*)'$" s)]) (and m (cadr m)))))
  (define add
    (for/first ([t (els (x:document-element doc))]
                #:when (and (eq? (x:element-name t) 'xsl:template) (equal? (attr t 'mode) "addParameters")))
      t))
  (define (calls e condition)
    (append*
     (for/list ([c (els e)])
       (case (x:element-name c)
         [(xsl:call-template)
          (define ps (for/hash ([p (els c)]) (values (attr p 'name) (attr p 'select))))
          (if (and (equal? (attr c 'name) "setParameter") (literal (hash-ref ps "code" #f)))
              (list (default (literal (hash-ref ps "code")) (literal (hash-ref ps "value" #f))
                             (equal? (literal (hash-ref ps "supplement" #f)) "Y") condition))
              '())]
         [(xsl:if)
          (define test (attr c 'test))
          (define m (regexp-match #rx"^f:parameter\\[f:code/@value='([^']+)'\\]/f:value/@value='true'$" test))
          (cond
            [m (calls c (cadr m))]
            [(equal? test "$addResources='true'") (calls c condition)]
            [else '()])]
         [else '()]))))
  (if add (calls add #f) '()))

;; ---- the parameters ---------------------------------------------------------------------------------
;; old-parameter? : string -> boolean   a parameter onLoad.xslt keeps as a parameter in an R4 guide
(define (old-parameter? code)
  (and (member code (code-set-codes codes:guide-parameter-code)) #t))

;; parameters : (listof Param) (listof Default) boolean -> (listof Param)
(define (parameters given defaults old-fhir?)
  (define (code p) (hash-ref p 'code #f))
  (define (value p) (hash-ref p 'value #f))
  (define (stated? d)
    (for/or ([p (in-list given)])
      (and (equal? (code p) (default-code d)) (or (not (default-supplement? d)) (equal? (value p) (default-value d))))))
  (define (on? d)
    (or (not (default-condition d))
        (for/or ([p (in-list given)]) (and (equal? (code p) (default-condition d)) (equal? (value p) "true")))))
  (define added
    (for/list ([d (in-list defaults)] #:when (and (on? d) (not (stated? d))))
      (hasheq 'code (default-code d) 'value (default-value d))))
  (cond
    [old-fhir?
     (define-values (given-old given-new) (partition (lambda (p) (old-parameter? (code p))) given))
     (define-values (added-old added-new) (partition (lambda (p) (old-parameter? (code p))) added))
     (append given-old added-old given-new added-new)]
    [else (append given added)]))

;; ---- the publisher's additions ----------------------------------------------------------------------
;; package-cache : -> path
(define (package-cache) (build-path (find-system-path 'home-dir) ".fhir" "packages"))

;; version<? : string string -> boolean   by their numbers, a label after them sorting first
(define (version<? a b)
  (define (parts v) (for/list ([s (string-split (car (string-split v "-")) ".")]) (or (string->number s) 0)))
  (let loop ([x (parts a)] [y (parts b)])
    (cond [(and (null? x) (null? y)) #f] [(null? x) #t] [(null? y) #f]
          [(< (car x) (car y)) #t] [(> (car x) (car y)) #f] [else (loop (cdr x) (cdr y))])))

;; newest-cached-version : string -> string|#f   the newest release of a package the cache holds
(define (newest-cached-version id)
  (define d (package-cache))
  (define vs
    (if (directory-exists? d)
        (for*/list ([f (in-list (directory-list d))]
                    [m (in-value (regexp-match (pregexp (string-append "^" (regexp-quote id) "#([0-9][0-9.]*)$")) (path->string f)))]
                    #:when m)
          (cadr m))
        '()))
  (and (pair? vs) (last (sort vs version<?))))

;; release-of : IG -> string   "r4" | "r5" by the guide's FHIR version
(define (release-of ig)
  (define v (let ([f (hash-ref ig 'fhirVersion '())]) (if (pair? f) (car f) (if (string? f) f "4.0.1"))))
  (if (regexp-match? #rx"^[1-4][.]" v) "r4" "r5"))

;; package-canonical : string string -> string|#f   the canonical a cached package's manifest states
(define (package-canonical package version)
  (define f (build-path (package-cache) (string-append package "#" version) "package" "package.json"))
  (and (file-exists? f)
       (let ([j (with-input-from-file f read-json)]) (and (hash? j) (hash-ref j 'canonical #f)))))

;; auto-dependencies : IG (string -> string|#f) -> (listof Dependency)   PublisherIGLoader's
(define (with-auto-dependencies ig latest)
  (define deps (hash-ref ig 'dependsOn '()))
  (define (has? prefix) (for/or ([d deps]) (string-prefix? (hash-ref d 'packageId "") prefix)))
  (define own (hash-ref ig 'packageId ""))
  (define r (release-of ig))
  ;; the guide a package is named, as its ImplementationGuide's url says it: the package's canonical,
  ;; then the package's name without its release
  (define (dep id guide package comment)
    (define v (latest package))
    (define canonical (and v (package-canonical package v)))
    (and canonical
         (hasheq 'id id 'packageId package 'uri (string-append canonical "/ImplementationGuide/" guide) 'version v
                 'extension (list (extension-json ext:implementationguide-dependency-comment comment)))))
  (define ext
    (and (not (has? "hl7.fhir.uv.extensions")) (not (string-prefix? own "hl7.fhir.uv.extensions"))
         (dep "hl7ext" "hl7.fhir.uv.extensions" (string-append "hl7.fhir.uv.extensions." r)
              "Automatically added as a dependency - all IGs depend on the HL7 Extension Pack")))
  (define tx
    (and (not (has? "hl7.terminology")) (not (string-contains? own "hl7.terminology"))
         (dep "hl7tx" "hl7.terminology" (string-append "hl7.terminology." r)
              "Automatically added as a dependency - all IGs depend on HL7 Terminology")))
  (append (if tx (list tx) '()) (if ext (list ext) '()) deps))

;; with-page-status : Page string|#f -> Page   updatePageStatus: each page's standards status, its
;; own else its parent's
(define (with-page-status page parent)
  (define own (for/first ([e (hash-ref page 'extension '())]
                          #:when (equal? (hash-ref e 'url #f) (extension-definition-url ext:structuredefinition-standards-status)))
                (hash-ref e 'valueCode #f)))
  (define status (or own parent))
  (define p (if own page
                (hash-set page 'extension (append (hash-ref page 'extension '())
                                                  (list (extension-json ext:structuredefinition-standards-status status))))))
  (if (hash-has-key? p 'page)
      (hash-set p 'page (for/list ([c (in-list (hash-ref p 'page))]) (with-page-status c status)))
      p))

;; information : Resource -> string   resource-information: a resource's type, a StructureDefinition
;; by its kind (getSDType)
(define (information r)
  (define t (hash-ref r 'resourceType))
  (cond
    [(not (equal? t "StructureDefinition")) t]
    [(equal? (hash-ref r 'type #f) "Extension") (string-append t ":extension")]
    [(and (equal? (hash-ref r 'kind #f) (code:structure-definition-kind "resource"))
          (equal? (hash-ref r 'derivation #f) (code:type-derivation-rule "specialization")))
     (string-append t ":resourcedefn")]
    [else (string-append t ":" (hash-ref r 'kind "") (if (eq? (hash-ref r 'abstract #f) #t) ":abstract" ""))]))

;; page-of : string string string -> string   a resource's page by the template's pattern
(define (page-of pattern type id)
  (string-replace (string-replace pattern "{{[type]}}" type) "{{[id]}}" id))

;; working-ig : IG (listof Resource) (listof Default) Config #:now #:latest -> IG
(define (working-ig ig resources defaults config
                    #:now [now (current-run-time)] #:latest [latest newest-cached-version])
  (define d (hash-ref ig 'definition (hasheq)))
  (define old-fhir? (equal? (release-of ig) "r4"))
  (define params (parameters (hash-ref d 'parameter '()) defaults old-fhir?))
  (define pin-all?
    (for/or ([p params]) (and (equal? (hash-ref p 'code #f) (code:ig-parameters "pin-canonicals")) (equal? (hash-ref p 'value #f) "pin-all"))))
  (define by-key (for/hash ([r resources]) (values (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id "")) r)))
  ;; with `apply-version` (a default) every resource of the guide takes the guide's version
  (define apply-version?
    (for/or ([p params]) (and (equal? (hash-ref p 'code #f) (code:ig-parameters "apply-version")) (equal? (hash-ref p 'value #f) "true"))))
  (define versions (for/hash ([r resources] #:when (and (hash-ref r 'url #f) (or apply-version? (hash-ref r 'version #f))))
                     (values (hash-ref r 'url) (if apply-version? (hash-ref ig 'version) (hash-ref r 'version)))))
  (define pattern (or (hash-ref (hash-ref (hash-ref config 'defaults (hasheq)) 'Any (hasheq)) 'base #f) "{{[type]}}-{{[id]}}.html"))
  (define (entry e)
    (define ref (hash-ref (hash-ref e 'reference (hasheq)) 'reference ""))
    (define r (hash-ref by-key ref #f))
    (define m (regexp-match #rx"^([^/]+)/(.+)$" ref))
    (define exts
      (append (hash-ref e 'extension '())
              (if r (list (hasheq 'url information-url 'valueString (information r))) '())
              (if m (list (hasheq 'url page-url 'valueUri (page-of pattern (cadr m) (caddr m)))) '())))
    (let* ([e (hash-set e 'extension exts)]
           [e (let ([c (hash-ref e 'exampleCanonical #f)])
                (if (and pin-all? c (not (string-contains? c "|")) (hash-ref versions c #f))
                    (hash-set e 'exampleCanonical (string-append c "|" (hash-ref versions c)))
                    e))]
           [e (let ([s (hash-ref e 'description #f)]) (if (string? s) (hash-set e 'description (string-trim s #:left? #f)) e))])
      e))
  (define tools (latest (string-append "hl7.fhir.uv.tools." (release-of ig))))
  (define definition
    (let* ([d (hash-set d 'parameter params)]
           [d (if (hash-has-key? d 'resource) (hash-set d 'resource (map entry (hash-ref d 'resource))) d)]
           [d (if (hash-has-key? d 'page)
                  (hash-set d 'page (with-page-status (hash-ref d 'page) (code:standards-status "informative")))
                  d)]
           [d (if (and tools (not (for/or ([x (hash-ref d 'extension '())])
                                    (equal? (hash-ref x 'url #f) (extension-definition-url ext:ig-internal-dependency)))))
                  (hash-set d 'extension (append (hash-ref d 'extension '())
                                                 (list (extension-json ext:ig-internal-dependency
                                                                       (format "hl7.fhir.uv.tools.~a#~a" (release-of ig) tools)))))
                  d)])
      d))
  (let* ([ig (hash-set ig 'definition definition)]
         [depends-on (with-auto-dependencies ig latest)]
         ;; none at all (a guide of the core alone, on a machine with no HL7 packages): no empty list
         [ig (if (null? depends-on) (hash-remove ig 'dependsOn) (hash-set ig 'dependsOn depends-on))]
         [ig (if (hash-has-key? ig 'license) ig (hash-set ig 'license (code:spdx-license "CC0-1.0")))]
         [ig (if (hash-has-key? ig 'language) ig (hash-set ig 'language "en"))]
         [ig (if (hash-has-key? ig 'date) ig (hash-set ig 'date now))])
    ig))

;; current-run-time : -> string   the time of the run as the publisher writes it (UTC, to the second)
(define (current-run-time)
  (define d (seconds->date (current-seconds) #f))
  (define (pad n) (if (< n 10) (format "0~a" n) (number->string n)))
  (format "~a-~a-~aT~a:~a:~a+00:00" (date-year d) (pad (date-month d)) (pad (date-day d))
          (pad (date-hour d)) (pad (date-minute d)) (pad (date-second d))))

(module+ test
  (require rackunit)
  (define xslt #"<xsl:stylesheet xmlns:xsl='x'><xsl:template match='node()' mode='addParameters'><xsl:if test=\"$addResources='true'\"><xsl:call-template name='setParameter'><xsl:with-param name='code' select=\"'autoload-resources'\"/><xsl:with-param name='value' select=\"'true'\"/><xsl:with-param name='supplement' select=\"'Y'\"/></xsl:call-template></xsl:if><xsl:call-template name='setParameter'><xsl:with-param name='code' select=\"'path-resource'\"/><xsl:with-param name='value' select=\"'input/a'\"/><xsl:with-param name='supplement' select=\"'Y'\"/></xsl:call-template><xsl:if test=\"f:parameter[f:code/@value='excludexml']/f:value/@value='true'\"><xsl:call-template name='setParameter'><xsl:with-param name='code' select=\"'wantGen-xml'\"/><xsl:with-param name='value' select=\"'false'\"/></xsl:call-template></xsl:if></xsl:template></xsl:stylesheet>")
  (define ds (template-defaults xslt))
  (check-equal? ds (list (default "autoload-resources" "true" #t #f) (default "path-resource" "input/a" #t #f)
                         (default "wantGen-xml" "false" #f "excludexml")))
  (check-equal? (parameters (list (hasheq 'code "copyrightyear" 'value "2020+")) ds #t)
                (list (hasheq 'code "path-resource" 'value "input/a") (hasheq 'code "copyrightyear" 'value "2020+")
                      (hasheq 'code "autoload-resources" 'value "true")))
  (check-equal? (length (parameters (list (hasheq 'code "excludexml" 'value "true")) ds #f)) 4)
  (check-true (version<? "7.4.0" "7.5.0"))
  (check-false (version<? "6.10.0" "6.10.0-ballot"))
  (check-equal? (information (hasheq 'resourceType "StructureDefinition" 'kind "resource" 'derivation "constraint"))
                "StructureDefinition:resource")
  (check-equal? (information (hasheq 'resourceType "StructureDefinition" 'type "Extension")) "StructureDefinition:extension")
  (check-false (hash-has-key? (working-ig (hasheq 'resourceType "ImplementationGuide" 'version "1" 'fhirVersion '("4.0.1")
                                                  'definition (hasheq 'resource '()))
                                          '() '() (hasheq) #:latest (lambda (name) #f))
                              'dependsOn)
               "a guide that depends on nothing has no dependsOn"))
