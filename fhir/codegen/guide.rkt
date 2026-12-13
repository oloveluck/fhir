#lang racket/base

;;; guide.rkt — what an implementation guide's package states that code is written against,
;;; GENERATED into a directory of modules. A guide without resource types of its own (profiles,
;;; extensions and operations over the core types: Structured Data Capture) has no tower to
;;; generate (gen.rkt); it has:
;;;
;;;   operations.rkt   the package's OperationDefinitions as data, with the scaffold constructors
;;;                    the towers get (gen.rkt `operations-source`): only a handler is written by hand
;;;   extensions.rkt   a catalogue: an `extension-definition` (fhir/kernel/extension-definition) for
;;;                    each extension the package defines, and for each extension of another
;;;                    package that the guide's profiles of the named resource types use — its url,
;;;                    the types its value takes, its parts, where it may stand
;;;
;;; What a guide says only in prose (how a form is populated) is not in its package and is not
;;; generated; the code that implements it names the guide's extensions and operations through
;;; these modules, and a table beside it says of each whether it is implemented.
;;;
;;; A GuideTarget is (guide-target id package package-name bases out-root collection profiled also
;;; check):
;;;   package   : (-> path)   the guide's package
;;;   bases     : (listof (cons (-> path) name))   the packages the guide is built on, in the order
;;;               an extension the guide uses and does not define is looked up in them (the core
;;;               package, then the extensions package the guide declares). One that is only a
;;;               generator's input lives in fhir-spec/inputs/, where no dependency is looked for
;;;   out-root  : the directory under the collection, as path segments ("questionnaire" "sdc")
;;;   profiled  : the resource types whose profiles' extensions are catalogued | #f (every profile)
;;;   also      : (listof url)   extensions of the bases that the code written against the guide
;;;               reads or writes though no profile of the guide slices them in (an older name of
;;;               one; one the guide's text names). Each must be defined by a base: generation
;;;               fails otherwise, so this list is the one place such a url is written
;;;   check     : the command that holds the committed files to a fresh generation, as the
;;;               generated files' first line names it ("raco fhir check")
;;; A target of another package (a language's own guide) is made there, with this struct.
;;; Deterministic: the files are a function of the packages (names sorted, data by `~s`), and
;;; `check-guide` byte-compares them with the committed ones.

(require racket/contract racket/list racket/string racket/file racket/path
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/package read-package)
         (only-in "gen.rkt" operations-source banner check-command committed-path))

(provide
 (struct-out guide-target)
 (contract-out
  [target-sdc guide-target?]
  [target-cpg guide-target?]
  [target-backport guide-target?]
  [guide-target-for (-> symbol? (or/c guide-target? #f))]
  [guide-targets (listof guide-target?)]
  ;; guide-files : GuideTarget -> (listof (relpath . content))   pure: nothing is written
  [guide-files (-> guide-target? (listof (cons/c (listof string?) string?)))]
  [generate-guide (-> guide-target? void?)]
  ;; check-guide : GuideTarget -> (listof relpath-text)   the files that differ from a fresh generation
  [check-guide (-> guide-target? (listof string?))]
  [check-guide/id (-> symbol? (listof string?))]))

(struct guide-target (id package package-name bases out-root collection profiled also check) #:transparent)

(define target-sdc
  (guide-target 'sdc
                (lambda () (spec-package-path "hl7.fhir.uv.sdc-4.0.0.tgz")) "hl7.fhir.uv.sdc"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("questionnaire" "sdc") "fhir"
                '("Questionnaire" "QuestionnaireResponse")
                ;; the name `itemWeight` had before (FHIRPath's weight() reads either)
                '("http://hl7.org/fhir/StructureDefinition/ordinalValue")
                "raco fhir check"))

;; Clinical Practice Guidelines: its `$apply` operations, and the extensions it defines or its
;; profiles of PlanDefinition and ActivityDefinition use (fhir/reasoning/)
(define target-cpg
  (guide-target 'cpg
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.cpg-2.0.0.tgz")) "hl7.fhir.uv.cpg"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("reasoning" "cpg") "fhir"
                '("PlanDefinition" "ActivityDefinition")
                ;; on a result: what applying a definition could not compute; the goals a
                ;; group of requests pertains to (a RequestGroup has no element for them);
                '("http://hl7.org/fhir/StructureDefinition/cqf-messages"
                  "http://hl7.org/fhir/StructureDefinition/resource-pertainsToGoal"
                  ;; a prohibition, on a request type that has no element for one
                  "http://hl7.org/fhir/StructureDefinition/request-doNotPerform"
                  ;; a Library's parameter given with a call (a hook's draft orders): that it is
                  ;; a list, whatever the number of values given, and a list of none
                  "http://hl7.org/fhir/StructureDefinition/cqf-cqlType"
                  "http://hl7.org/fhir/StructureDefinition/cqf-isEmptyList")
                "raco fhir check"))

;; The Subscriptions backport for R4: its three operations (`$status`, `$events`,
;; `$get-ws-binding-token`) and the extensions an R4 Subscription carries what R5 has elements for
;; (fhir/subscriptions/)
(define target-backport
  (guide-target 'backport
                (lambda () (spec-package-path "inputs/hl7.fhir.uv.subscriptions-backport.r4-1.1.0.tgz"))
                "hl7.fhir.uv.subscriptions-backport.r4"
                (list (cons (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core")
                      (cons (lambda () (spec-package-path "inputs/hl7.fhir.uv.extensions.r4-5.3.0-ballot-tc1.tgz"))
                            "hl7.fhir.uv.extensions.r4"))
                '("subscriptions" "backport") "fhir"
                '("Subscription" "Bundle" "Parameters" "CapabilityStatement")
                '()
                "raco fhir check"))

(define guide-targets (list target-sdc target-cpg target-backport))
(define (guide-target-for id) (findf (lambda (t) (eq? (guide-target-id t) id)) guide-targets))

;; ---- reading the packages ---------------------------------------------------------------------------
;; definitions-of : path regexp -> (values version (listof resource))   the package's resources whose
;; file name matches, in url order
(define (definitions-of file rx)
  (define-values (manifest resources _examples)
    (read-package file #:select (lambda (name) (regexp-match? rx name))))
  (values (and manifest (hash-ref manifest 'version #f))
          (sort (map cdr resources) string<? #:key (lambda (r) (hash-ref r 'url "")))))

(define (extension-definition? sd)
  (and (equal? (hash-ref sd 'resourceType #f) "StructureDefinition") (equal? (hash-ref sd 'type #f) "Extension")))

(define (elements sd)
  (define (of key) (let ([es (hash-ref (hash-ref sd key (hasheq)) 'element '())]) (if (list? es) es '())))
  (if (pair? (of 'snapshot)) (of 'snapshot) (of 'differential)))

;; value-types : (listof ElementDefinition) id -> (listof string) | 'any   the types of the
;; `value[x]` with that id; '() when it is not there or may not be given
(define (value-types es id)
  (define e (findf (lambda (e) (equal? (hash-ref e 'id #f) id)) es))
  (define codes
    (if (and e (not (equal? (hash-ref e 'max #f) "0")))
        (sort (remove-duplicates (filter string? (map (lambda (t) (hash-ref t 'code #f)) (hash-ref e 'type '())))) string<?)
        '()))
  (if (> (length codes) 20) 'any codes))

;; An Entry is (list name url types parts contexts package): `extension-definition`'s fields as data
;; entry-of : StructureDefinition package-name -> Entry
(define (entry-of sd package)
  (define es (elements sd))
  (define parts
    (for/list ([e (in-list es)]
               #:when (and (string? (hash-ref e 'sliceName #f))
                           (regexp-match? #rx"^Extension[.]extension:[^.]+$" (hash-ref e 'id ""))))
      (list (hash-ref e 'sliceName)
            (value-types es (string-append (hash-ref e 'id) ".value[x]"))
            (hash-ref e 'min 0)
            (hash-ref e 'max "*"))))
  (list (last (string-split (hash-ref sd 'url) "/"))
        (hash-ref sd 'url)
        (value-types es "Extension.value[x]")
        parts
        (for/list ([c (in-list (hash-ref sd 'context '()))] #:when (string? (hash-ref c 'expression #f)))
          (hash-ref c 'expression))
        package))

;; used-urls : (listof StructureDefinition) (listof type) -> (listof url)   the extensions the
;; profiles of those resource types slice in, without a version
(define (used-urls sds types)
  (sort
   (remove-duplicates
    (for*/list ([sd (in-list sds)] #:when (or (not types) (member (hash-ref sd 'type #f) types))
                [e (in-list (elements sd))]
                [t (in-list (hash-ref e 'type '()))] #:when (equal? (hash-ref t 'code #f) "Extension")
                [p (in-list (hash-ref t 'profile '()))])
      (car (string-split p "|"))))
   string<?))

;; ---- the files ----------------------------------------------------------------------------------------
(define (guide-files t)
  (parameterize ([check-command (guide-target-check t)])
    (define-values (version guide-sds) (definitions-of ((guide-target-package t)) #rx"StructureDefinition-"))
    (define-values (_v ods) (definitions-of ((guide-target-package t)) #rx"OperationDefinition-"))
    (define own (filter extension-definition? guide-sds))
    (define own-urls (map (lambda (sd) (hash-ref sd 'url)) own))
    (define outside
      (filter (lambda (u) (not (member u own-urls)))
              (remove-duplicates (append (used-urls guide-sds (guide-target-profiled t)) (guide-target-also t)))))
    ;; each base: its name, version and extension definitions by url
    (define bases
      (for/list ([b (in-list (guide-target-bases t))])
        (define-values (base-version base-sds) (definitions-of ((car b)) #rx"StructureDefinition-"))
        (list (cdr b) base-version
              (for/hash ([sd (in-list base-sds)] #:when (extension-definition? sd)) (values (hash-ref sd 'url) sd)))))
    (define entries
      (sort (append (map (lambda (sd) (entry-of sd (guide-target-package-name t))) own)
                    (for/list ([u (in-list outside)])
                      (or (for/or ([b (in-list bases)])
                            (let ([sd (hash-ref (caddr b) u #f)]) (and sd (entry-of sd (car b)))))
                          (and (member u (guide-target-also t))
                               (raise-user-error 'guide "~a names ~a among `also`, and none of its bases defines it"
                                                 (guide-target-id t) u))
                          (list (last (string-split u "/")) u '() '() '() #f))))
            string<? #:key car))
    (define provenance
      (format "~a#~a (and ~a for the extensions of theirs that ~a use)"
              (guide-target-package-name t) (or version "?")
              (string-join (for/list ([b (in-list bases)]) (format "~a#~a" (car b) (or (cadr b) "?"))) ", ")
              (if (guide-target-profiled t)
                  (format "the guide's profiles of ~a" (string-join (guide-target-profiled t) " and "))
                  "the guide's profiles")))
    (define root (guide-target-out-root t))
    (append
     ;; without the publisher's generated narrative (`text`: the same facts again, as HTML)
     (if (pair? ods)
         (list (cons (append root '("operations.rkt"))
                     (operations-source (map (lambda (od) (hash-remove od 'text)) ods))))
         '())
     (list (cons (append root '("extensions.rkt")) (extensions-source entries provenance)))
     ;; a guide that profiles Parameters says what such a resource holds: its profiles as data
     (if (member "Parameters" (or (guide-target-profiled t) '()))
         (list (cons (append root '("profiles.rkt"))
                     (profiles-source guide-sds (format "~a#~a" (guide-target-package-name t) (or version "?")))))
         '()))))

;; ---- profiles of resources, and of Parameters -----------------------------------------------------------
;; parameters-of : StructureDefinition -> (listof Param)   a profile of Parameters read as data: each
;; slice of `parameter` that fixes its name — (list name min max types parts), parts the same of its
;; slices of `part`
(define (parameters-of sd)
  (define es (elements sd))
  (define (by-id i) (findf (lambda (e) (equal? (hash-ref e 'id #f) i)) es))
  (define (slices-under prefix kind)
    (define rx (regexp (string-append "^" (regexp-quote prefix) "[.]" kind ":[^.]+$")))
    (filter (lambda (e) (regexp-match? rx (hash-ref e 'id ""))) es))
  (define (param e)
    (define i (hash-ref e 'id))
    (define name-element (by-id (string-append i ".name")))
    (define name (and name-element (or (hash-ref name-element 'fixedString #f) (hash-ref name-element 'patternString #f))))
    (and (string? name)
         (list name (hash-ref e 'min 0) (hash-ref e 'max "*")
               (value-types es (string-append i ".value[x]"))
               (filter values (map param (slices-under i "part"))))))
  (filter values (map param (slices-under "Parameters" "parameter"))))

;; profiles-source : (listof StructureDefinition) provenance -> module text
(define (profiles-source sds provenance)
  (define profiles
    (filter (lambda (sd) (and (equal? (hash-ref sd 'kind #f) "resource") (equal? (hash-ref sd 'derivation #f) "constraint")))
            sds))
  (define (id sd) (last (string-split (hash-ref sd 'url) "/")))
  (define of-parameters (filter (lambda (sd) (equal? (hash-ref sd 'type #f) "Parameters")) profiles))
  (define (param-text p indent)
    (define-values (name low high types parts) (apply values p))
    (string-append
     indent "(profiled-parameter " (format "~s ~s ~s " name low high) (if (eq? types 'any) "'any" (format "'~s" types))
     (if (null? parts)
         " (list))"
         (string-append "\n" indent "  (list\n"
                        (string-join (for/list ([q (in-list parts)]) (param-text q (string-append indent "   "))) "\n")
                        "))"))))
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; " provenance ".\n"
   ";; The canonical of each profile of a resource the guide defines (`profile:<id>`), and each of its\n"
   ";; profiles of Parameters as data (`params:<id>`): the parameters it names, each with its\n"
   ";; cardinality, the types its value takes and its parts.\n"
   "(require fhir/kernel/parameters-profile)\n"
   "(provide\n"
   (string-join (append (for/list ([sd (in-list profiles)]) (string-append "         profile:" (id sd)))
                        (for/list ([sd (in-list of-parameters)]) (string-append "         params:" (id sd))))
                "\n")
   ")\n"
   (apply string-append
          (for/list ([sd (in-list profiles)])
            (format "(define profile:~a ~s)\n" (id sd) (hash-ref sd 'url))))
   (apply string-append
          (for/list ([sd (in-list of-parameters)])
            (string-append
             "(define params:" (id sd) "\n"
             "  (parameters-profile " (format "~s ~s" (id sd) (hash-ref sd 'url)) "\n"
             "    (list\n"
             (string-join (for/list ([q (in-list (parameters-of sd))]) (param-text q "     ")) "\n")
             ")))\n")))))

;; extensions-source : (listof Entry) provenance -> module text
(define (extensions-source entries provenance)
  (define (identifier e) (string-append "ext:" (car e)))
  (string-append
   "#lang racket/base\n" (banner) "\n"
   ";; " provenance ".\n"
   ";; An `extension-definition` for each extension the guide defines or its profiles use: its\n"
   ";; name, url, the types its value takes, its parts (name types min max), where it may stand,\n"
   ";; and the package it was read from (#f: a dependency that was not read; only the url is known).\n"
   "(require fhir/kernel/extension-definition)\n"
   "(provide extension-definitions\n"
   (string-join (for/list ([e (in-list entries)]) (string-append "         " (identifier e))) "\n")
   ")\n"
   (apply string-append
          (for/list ([e (in-list entries)])
            (define-values (name url types parts contexts package) (apply values e))
            (string-append
             "(define " (identifier e) "\n"
             "  (extension-definition " (format "~s" name) "\n"
             "                        " (format "~s" url) "\n"
             "                        '" (format "~s" types) "\n"
             "                        (list" (apply string-append
                                                    (for/list ([p (in-list parts)])
                                                      (format "\n                         (extension-part ~s '~s ~s ~s)"
                                                              (car p) (cadr p) (caddr p) (cadddr p))))
             ")\n"
             "                        '" (format "~s" contexts) "\n"
             "                        " (format "~s" package) "))\n")))
   "(define extension-definitions\n  (list"
   (apply string-append (for/list ([e (in-list entries)]) (string-append "\n   " (identifier e))))
   "))\n"))

(define (generate-guide t)
  (define files (guide-files t))
  (for ([f (in-list files)])
    (define p (committed-path (car f) (guide-target-collection t)))
    (make-directory* (path-only p))
    (call-with-output-file p #:exists 'replace (lambda (o) (display (cdr f) o))))
  (printf "generated ~a/~a from ~a: ~a files\n" (guide-target-collection t) (string-join (guide-target-out-root t) "/")
          (guide-target-package-name t) (length files)))

(define (check-guide t)
  (for/list ([f (in-list (guide-files t))]
             #:unless (let ([p (committed-path (car f) (guide-target-collection t))])
                        (and (file-exists? p) (string=? (file->string p) (cdr f)))))
    (string-join (car f) "/")))
(define (check-guide/id id) (check-guide (guide-target-for id)))

(module+ test
  (require rackunit)
  ;; the emitter is a function of its entries
  (define text
    (extensions-source (list (list "a-b" "http://example.org/StructureDefinition/a-b" '("Expression") '() '("Questionnaire.item") "p")
                             (list "c" "http://example.org/StructureDefinition/c" '() '(("name" ("Coding") 1 "1") ("type" ("code") 0 "*")) '() #f))
                       "p#1"))
  (check-regexp-match #rx"[(]provide extension-definitions\n         ext:a-b\n         ext:c[)]" text)
  (check-regexp-match #rx"[(]extension-part \"name\" '[(]\"Coding\"[)] 1 \"1\"[)]" text)
  (check-regexp-match #rx"'[(]\"Questionnaire.item\"[)]\n +\"p\"[)][)]" text)
  ;; reading: an extension's value types and parts from its snapshot
  (define sd
    (hasheq 'resourceType "StructureDefinition" 'type "Extension" 'url "http://example.org/StructureDefinition/launch"
            'context (list (hasheq 'type "element" 'expression "Questionnaire"))
            'snapshot (hasheq 'element (list (hasheq 'id "Extension")
                                             (hasheq 'id "Extension.extension:name" 'sliceName "name" 'min 1 'max "1")
                                             (hasheq 'id "Extension.extension:name.value[x]" 'type (list (hasheq 'code "Coding")))
                                             (hasheq 'id "Extension.value[x]" 'max "0" 'type (list (hasheq 'code "string")))))))
  (check-equal? (entry-of sd "p")
                (list "launch" "http://example.org/StructureDefinition/launch" '() '(("name" ("Coding") 1 "1")) '("Questionnaire") "p"))
  (check-equal? (used-urls (list (hasheq 'type "Questionnaire"
                                         'snapshot (hasheq 'element (list (hasheq 'id "Questionnaire.extension:x"
                                                                                  'type (list (hasheq 'code "Extension" 'profile (list "http://e/x|1.0"))))))))
                           '("Questionnaire"))
                '("http://e/x")))
