#lang racket/base
;;; tests/fixture-guide.rkt — a small guide's project directory, written for a test.
;;;
;;; A project (site/project.rkt) is what SUSHI and a template's scripts leave: the guide's
;;; resources, the ImplementationGuide the template is handed, the template's configuration and
;;; layouts. This one is written by hand and is no published guide's: two profiles of Patient (one
;;; built on the other, bound to a value set of the guide's own code system), and two examples.
;;; Small enough to build in seconds, and holding each kind of link an incremental build must
;;; follow: a profile built on a profile, a binding to a value set, an example of a profile.
;;; No official run, no terminology cache, no dependency but the core specification.

(require racket/file json)

(provide write-fixture! write-resource! fixture-resources put!)

(define canonical "http://example.org/guide")

(define (profile id name title base elements)
  (hasheq 'resourceType "StructureDefinition" 'id id 'url (string-append canonical "/StructureDefinition/" id)
          'name name 'title title 'status "draft" 'description (string-append title ", for the test.")
          'fhirVersion "4.0.1" 'kind "resource" 'abstract #f 'type "Patient"
          'baseDefinition base 'derivation "constraint"
          'differential (hasheq 'element (cons (hasheq 'id "Patient" 'path "Patient") elements))))

;; fixture-resources : (listof (cons file-stem json))   the guide's resources, as SUSHI names them
(define fixture-resources
  (list
   (cons "ImplementationGuide-example.guide"
         (hasheq 'resourceType "ImplementationGuide" 'id "example.guide"
                 'url (string-append canonical "/ImplementationGuide/example.guide")
                 'version "0.1.0" 'name "ExampleGuide" 'title "Example Guide" 'status "draft"
                 'packageId "example.guide" 'fhirVersion '("4.0.1")
                 'definition
                 (hasheq 'resource
                         (list (hasheq 'reference (hasheq 'reference "StructureDefinition/person") 'name "Person" 'exampleBoolean #f)
                               (hasheq 'reference (hasheq 'reference "StructureDefinition/member") 'name "Member" 'exampleBoolean #f)
                               (hasheq 'reference (hasheq 'reference "StructureDefinition/mood") 'name "Mood" 'exampleBoolean #f)
                               (hasheq 'reference (hasheq 'reference "CodeSystem/moods") 'name "Moods" 'exampleBoolean #f)
                               (hasheq 'reference (hasheq 'reference "ValueSet/moods") 'name "Moods" 'exampleBoolean #f)
                               (hasheq 'reference (hasheq 'reference "Patient/ann") 'name "Ann"
                                       'exampleCanonical (string-append canonical "/StructureDefinition/member"))
                               (hasheq 'reference (hasheq 'reference "Patient/bob") 'name "Bob" 'exampleBoolean #t)))))
   (cons "StructureDefinition-person"
         (profile "person" "Person" "A person" "http://hl7.org/fhir/StructureDefinition/Patient"
                  (list (hasheq 'id "Patient.extension" 'path "Patient.extension"
                                'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open"))
                        (hasheq 'id "Patient.extension:mood" 'path "Patient.extension" 'sliceName "mood"
                                'type (list (hasheq 'code "Extension" 'profile (list (string-append canonical "/StructureDefinition/mood")))))
                        (hasheq 'id "Patient.name" 'path "Patient.name" 'min 1 'short "What the person is called")
                        (hasheq 'id "Patient.maritalStatus" 'path "Patient.maritalStatus"
                                'binding (hasheq 'strength "required" 'valueSet (string-append canonical "/ValueSet/moods"))))))
   (cons "StructureDefinition-member"
         (profile "member" "Member" "A member" (string-append canonical "/StructureDefinition/person")
                  (list (hasheq 'id "Patient.birthDate" 'path "Patient.birthDate" 'min 1 'mustSupport #t))))
   ;; an extension of the guide's own, which `person` uses: another profile's table reads its root
   ;; and value from its snapshot (generated here, as the guide's own profiles' are)
   (cons "StructureDefinition-mood"
         (hasheq 'resourceType "StructureDefinition" 'id "mood" 'url (string-append canonical "/StructureDefinition/mood")
                 'name "Mood" 'title "Mood" 'status "draft" 'description "A mood, for the test."
                 'fhirVersion "4.0.1" 'kind "complex-type" 'abstract #f 'type "Extension"
                 'context (list (hasheq 'type "element" 'expression "Patient"))
                 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Extension" 'derivation "constraint"
                 'differential (hasheq 'element
                                       (list (hasheq 'id "Extension" 'path "Extension" 'short "How the person feels")
                                             (hasheq 'id "Extension.extension" 'path "Extension.extension" 'max "0")
                                             (hasheq 'id "Extension.url" 'path "Extension.url"
                                                     'fixedUri (string-append canonical "/StructureDefinition/mood"))
                                             (hasheq 'id "Extension.value[x]" 'path "Extension.value[x]"
                                                     'type (list (hasheq 'code "code")))))))
   (cons "CodeSystem-moods"
         (hasheq 'resourceType "CodeSystem" 'id "moods" 'url (string-append canonical "/CodeSystem/moods")
                 'name "Moods" 'title "Moods" 'status "draft" 'content "complete" 'caseSensitive #t
                 'concept (list (hasheq 'code "happy" 'display "Happy") (hasheq 'code "sad" 'display "Sad"))))
   (cons "ValueSet-moods"
         (hasheq 'resourceType "ValueSet" 'id "moods" 'url (string-append canonical "/ValueSet/moods")
                 'name "Moods" 'title "Moods" 'status "draft"
                 'compose (hasheq 'include (list (hasheq 'system (string-append canonical "/CodeSystem/moods"))))))
   (cons "Patient-ann"
         (hasheq 'resourceType "Patient" 'id "ann"
                 'meta (hasheq 'profile (list (string-append canonical "/StructureDefinition/member")))
                 'name (list (hasheq 'family "Archer" 'given '("Ann"))) 'gender "female" 'birthDate "1980-02-03"))
   (cons "Patient-bob"
         (hasheq 'resourceType "Patient" 'id "bob" 'name (list (hasheq 'family "Baker")) 'gender "male"))))

;; the ImplementationGuide as a template is handed it: dated, each resource with the kind of
;; artifact it is and its page
(define (working-guide resources)
  (define ig (cdr (car resources)))
  (define info
    (hash "StructureDefinition/person" "StructureDefinition:resource" "StructureDefinition/member" "StructureDefinition:resource"
          "StructureDefinition/mood" "StructureDefinition:extension"))
  (hash-set*
   ig
   'date "2026-01-02T03:04:05+00:00"
   'definition
   (hasheq 'resource
           (for/list ([e (in-list (hash-ref (hash-ref ig 'definition) 'resource))])
             (define ref (hash-ref (hash-ref e 'reference) 'reference))
             (define type (car (regexp-split #rx"/" ref)))
             (hash-set e 'extension
                       (list (hasheq 'url "http://hl7.org/fhir/tools/StructureDefinition/resource-information"
                                     'valueString (hash-ref info ref type))
                             (hasheq 'url "http://hl7.org/fhir/StructureDefinition/implementationguide-page"
                                     'valueUri (string-append (regexp-replace #rx"/" ref "-") ".html")))))
           'page (hasheq 'nameUrl "toc.html" 'title "Table of Contents" 'generation "html"
                         'page (list (hasheq 'nameUrl "index.html" 'title "Home" 'generation "markdown")))
           'parameter (list (hasheq 'code "path-resource" 'value "input/resources")))))

;; a layout: the page of a resource, with some of its fragments. `framed?`: between the two
;; includes a template's layouts reach the page's frame through (else a bare page of its own)
(define (layout kinds [framed? #f])
  (string-append
   "---\n---\n"
   (if framed?
       "{% assign localPage = page.path | split: \"/\" | last %}{% include fragment-pagebegin.html lang=\"en\" %}\n"
       "<html><body>\n")
   "<h1>{{[title]}}</h1>\n"
   (apply string-append (for/list ([k (in-list kinds)]) (format "{% include {{[type]}}-{{[id]}}-~a.xhtml %}\n" k)))
   (if framed? "{% include fragment-pageend.html lang=\"en\" %}\n" "</body></html>\n")))

;; what a template's scripts leave in the site's source for a page's frame (an official run's
;; `temp/pages/_includes`): the template's own frame, with its logo, and the parts a guide adds to
;; whatever frame it is given: its stylesheet, its menu, its footer links
(define frame-includes
  '(("fragment-pagebegin.html" . "<html><body><img src=\"template-logo.png\"/>{% include fragment-css.html %}{% include en/menu.xml %}\n")
    ("fragment-pageend.html" . "<p>{% include fragment-footer.html %}</p></body></html>\n")
    ("fragment-css.html" . "<link href=\"guide.css\" rel=\"stylesheet\"/>")
    ("fragment-language.html" . "")
    ("fragment-footer.html" . "<a href=\"issues.html\">Propose a change</a>")
    ("en/menu.xml" . "<ul class=\"nav navbar-nav\"><li><a href=\"index.html\">Home</a></li></ul>")))

(define config
  (hasheq 'extraTemplates '()
          'defaults
          (hasheq 'Any (hasheq 'template-base "template/layouts/layout-instance.html" 'base "{{[type]}}-{{[id]}}.html")
                  'StructureDefinition (hasheq 'template-base "template/layouts/layout-profile.html" 'base "{{[type]}}-{{[id]}}.html")
                  'ValueSet (hasheq 'template-base "template/layouts/layout-valueset.html" 'base "{{[type]}}-{{[id]}}.html"))))

;; put! : path string string -> void   a file of the project
(define (put! dir rel text)
  (define f (build-path dir rel))
  (let-values ([(base name must-be-dir?) (split-path f)]) (make-directory* base))
  (call-with-output-file f #:exists 'truncate/replace (lambda (o) (void (write-string text o)))))

;; write-resource! : path string json -> void   one resource of the project, as an edit writes it
(define (write-resource! dir stem json)
  (put! dir (format "fsh-generated/resources/~a.json" stem) (jsexpr->string json)))

;; write-fixture! : path [#:resources (listof (cons file-stem json))] [#:framed? boolean] -> void
;; the project, written under `dir` (made, or made empty); the guide comes first among the resources.
;; `framed?`: its pages stand in a template's frame, whose files an official run left (temp/pages)
(define (write-fixture! dir #:resources [resources fixture-resources] #:framed? [framed? #f])
  (delete-directory/files dir #:must-exist? #f)
  (for ([r (in-list resources)]) (write-resource! dir (car r) (cdr r)))
  (put! dir "template/onGenerate-ig-working.json" (jsexpr->string (working-guide resources)))
  (put! dir "template/config.json" (jsexpr->string config))
  (put! dir "template/scripts/groupings.txt"
        "<grouping xmlns=\"http://hl7.org/fhir\" id=\"-str-resource\" name=\"Resource\"/>\n")
  (put! dir "template/translations/stringsArtifacts.json" "{}")
  (put! dir "template/translations/stringsBase.json" "{}")
  (put! dir "template/layouts/layout-instance.html" (layout '("json-html") framed?))
  (put! dir "template/layouts/layout-profile.html" (layout '("summary-table" "snapshot" "tx" "uses" "sd-xref") framed?))
  (put! dir "template/layouts/layout-valueset.html" (layout '("summary-table" "cld" "xref") framed?))
  (when framed?
    (for ([f (in-list frame-includes)])
      (put! dir (string-append "temp/pages/_includes/" (car f)) (cdr f)))))
