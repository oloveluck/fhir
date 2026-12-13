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
;;; A GuideTarget is (guide-target id package-file package-name base-file base-name out-root
;;; collection profiled):
;;;   base-file : the core package the guide is built on (an extension the guide uses is looked up
;;;               there when the guide does not define it)
;;;   out-root  : the directory under the collection, as path segments ("questionnaire" "sdc")
;;;   profiled  : the resource types whose profiles' extensions are catalogued
;;; Deterministic: the files are a function of the two packages (names sorted, data by `~s`), and
;;; `check-guide` byte-compares them with the committed ones.

(require racket/contract racket/list racket/string racket/file racket/path
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/package read-package)
         (only-in "gen.rkt" operations-source banner check-command committed-path))

(provide
 (struct-out guide-target)
 (contract-out
  [target-sdc guide-target?]
  [guide-target-for (-> symbol? (or/c guide-target? #f))]
  [guide-targets (listof guide-target?)]
  ;; guide-files : GuideTarget -> (listof (relpath . content))   pure: nothing is written
  [guide-files (-> guide-target? (listof (cons/c (listof string?) string?)))]
  [generate-guide (-> guide-target? void?)]
  ;; check-guide : GuideTarget -> (listof relpath-text)   the files that differ from a fresh generation
  [check-guide (-> guide-target? (listof string?))]
  [check-guide/id (-> symbol? (listof string?))]))

(struct guide-target (id package-file package-name base-file base-name out-root collection profiled) #:transparent)

(define target-sdc
  (guide-target 'sdc
                (lambda () (spec-package-path "hl7.fhir.uv.sdc-4.0.0.tgz")) "hl7.fhir.uv.sdc"
                (lambda () (spec-package-path "hl7.fhir.r4.core.tgz")) "hl7.fhir.r4.core"
                '("questionnaire" "sdc") "fhir"
                '("Questionnaire" "QuestionnaireResponse")))

(define guide-targets (list target-sdc))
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
    (for*/list ([sd (in-list sds)] #:when (member (hash-ref sd 'type #f) types)
                [e (in-list (elements sd))]
                [t (in-list (hash-ref e 'type '()))] #:when (equal? (hash-ref t 'code #f) "Extension")
                [p (in-list (hash-ref t 'profile '()))])
      (car (string-split p "|"))))
   string<?))

;; ---- the files ----------------------------------------------------------------------------------------
(define (guide-files t)
  (parameterize ([check-command (format "raco ~a check" (guide-target-collection t))])
    (define-values (version guide-sds) (definitions-of ((guide-target-package-file t)) #rx"StructureDefinition-"))
    (define-values (_v ods) (definitions-of ((guide-target-package-file t)) #rx"OperationDefinition-"))
    (define own (filter extension-definition? guide-sds))
    (define own-urls (map (lambda (sd) (hash-ref sd 'url)) own))
    (define outside (filter (lambda (u) (not (member u own-urls))) (used-urls guide-sds (guide-target-profiled t))))
    (define-values (base-version base-sds)
      (definitions-of ((guide-target-base-file t)) #rx"StructureDefinition-"))
    (define base-by-url (for/hash ([sd (in-list base-sds)] #:when (extension-definition? sd)) (values (hash-ref sd 'url) sd)))
    (define entries
      (sort (append (map (lambda (sd) (entry-of sd (guide-target-package-name t))) own)
                    (for/list ([u (in-list outside)])
                      (cond [(hash-ref base-by-url u #f) => (lambda (sd) (entry-of sd (guide-target-base-name t)))]
                            [else (list (last (string-split u "/")) u '() '() '() #f)])))
            string<? #:key car))
    (define provenance
      (format "~a#~a (and ~a#~a for the extensions of it that the guide's profiles of ~a use)"
              (guide-target-package-name t) (or version "?") (guide-target-base-name t) (or base-version "?")
              (string-join (guide-target-profiled t) " and ")))
    (define root (guide-target-out-root t))
    (append
     ;; without the publisher's generated narrative (`text`: the same facts again, as HTML)
     (if (pair? ods)
         (list (cons (append root '("operations.rkt"))
                     (operations-source (map (lambda (od) (hash-remove od 'text)) ods))))
         '())
     (list (cons (append root '("extensions.rkt")) (extensions-source entries provenance))))))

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
