#lang racket/base

;;; validate-test.rkt — authored validation cases, one per check. Each asserts the exact set of
;;; ERROR issues by {code, path}. The primary oracle (the official corpus can't be matched message-for-
;;; message against the Java validator).

(require rackunit
         racket/list racket/file json (only-in file/tar tar-gzip)
         (only-in fhir/r5/schemas)
         (only-in fhir/terminology/service make-r5-terminology resources->resolver)
         (only-in fhir/sd/sd-index current-sd-packages resolve-sd-raw)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/conformance/validate
                  validate-issues issue-severity issue-code issue-path issue-msg issue-location))

;; the set of (code . path) for ERROR-severity issues
(define (errs js #:profiles [ps '()] #:terminology [tx #f] #:invariants? [inv? #f] #:duplicates [dups '()])
  (sort (for/list ([i (in-list (validate-issues js #:profiles ps #:terminology tx #:invariants? inv? #:duplicates dups))]
                   #:when (equal? (issue-severity i) "error"))
          (cons (issue-code i) (issue-path i)))
        string<? #:key (lambda (p) (format "~a~a" (car p) (cdr p)))))

;; ---- valid resources: no errors -------------------------------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male"
                            'name (list (hasheq 'family "Chalmers" 'given (list "Peter")))))
              '() "a valid Patient has no errors")
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final"
                            'code (hasheq 'text "x")))
              '() "a valid Observation has no errors")

;; ---- cardinality: missing required (Observation.status/code are 1..1) ------------------------
(check-equal? (errs (hasheq 'resourceType "Observation"))
              '(("required" . "Observation.code") ("required" . "Observation.status")))

;; ---- cardinality: over max (gender is 0..1) -------------------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender (list "male" "female")))
              '(("structure" . "Patient.gender")))

;; ---- unknown element ------------------------------------------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'notAField 1))
              '(("structure" . "Patient.notAField")))

;; ---- primitive format (birthDate is a `date`) ----------------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'birthDate "not-a-date"))
              '(("invalid" . "Patient.birthDate")))

;; ---- duplicate JSON keys (supplied by read-fhir-json/duplicates) -----------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'active #t) #:duplicates '("Patient.active"))
              '(("invalid" . "Patient.active")))
(check-equal? (errs (hasheq 'resourceType "Patient" 'active #t) #:duplicates '())  ; none reported -> clean
              '())

;; ---- fixed[x] on a profile ------------------------------------------------------------------
(define fixed-gender-profile
  (hasheq 'resourceType "StructureDefinition" 'id "fg" 'url "http://ex/fg" 'name "FG"
          'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
          'derivation "constraint"
          'differential (hasheq 'element (list (hasheq 'id "Patient.gender" 'path "Patient.gender"
                                                       'fixedCode "female")))))
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male") #:profiles (list fixed-gender-profile))
              '(("value" . "Patient.gender")) "gender must equal the fixed value")
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "female") #:profiles (list fixed-gender-profile))
              '() "matching fixed value is fine")

;; ---- invariant (opt-in), with an expression our engine evaluates cleanly --------------------
(define name-required-profile
  (hasheq 'resourceType "StructureDefinition" 'id "nr" 'url "http://ex/nr" 'name "NR"
          'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
          'derivation "constraint"
          'differential (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient"
                                                       'constraint (list (hasheq 'key "nr-1" 'severity "error"
                                                                                 'human "must have a name"
                                                                                 'expression "name.exists()")))))))
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male")
                    #:profiles (list name-required-profile) #:invariants? #t)
              '(("invariant" . "Patient")) "failing invariant fires when invariants are on")
(check-equal? (errs (hasheq 'resourceType "Patient" 'name (list (hasheq 'family "X")))
                    #:profiles (list name-required-profile) #:invariants? #t)
              '() "satisfied invariant does not fire")
;; an invariant that is false only because resolve() could not follow a reference is not decided:
;; the Practitioner is another resource (of a server, a package), not part of what is validated.
;; CARIN Blue Button's `provider.all(resolve() is Practitioner)` refused its own six examples.
(define gp-practitioner-profile
  (hasheq 'resourceType "StructureDefinition" 'id "gp" 'url "http://ex/gp" 'name "GP"
          'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
          'derivation "constraint"
          'differential (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient"
                                                       'constraint (list (hasheq 'key "gp-1" 'severity "error"
                                                                                 'human "the general practitioner is a Practitioner"
                                                                                 'expression "generalPractitioner.all(resolve() is Practitioner)")))))))
(check-equal? (errs (hasheq 'resourceType "Patient" 'generalPractitioner (list (hasheq 'reference "Practitioner/p1")))
                    #:profiles (list gp-practitioner-profile) #:invariants? #t)
              '() "a reference that cannot be followed here: undecided, not reported")
(check-equal? (errs (hasheq 'resourceType "Patient"
                            'contained (list (hasheq 'resourceType "Organization" 'id "o1" 'name "Clinic"))
                            'generalPractitioner (list (hasheq 'reference "#o1")))
                    #:profiles (list gp-practitioner-profile) #:invariants? #t)
              '(("invariant" . "Patient")) "a reference that resolves to something else: broken")
(check-equal? (errs (hasheq 'resourceType "Patient"
                            'contained (list (hasheq 'resourceType "Practitioner" 'id "p1"))
                            'generalPractitioner (list (hasheq 'reference "#p1")))
                    #:profiles (list gp-practitioner-profile) #:invariants? #t)
              '() "a reference that resolves to a Practitioner: holds")

;; invariants are OFF by default (fail-open) — same failing resource, no #:invariants?
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male") #:profiles (list name-required-profile))
              '() "invariants off by default")

;; ---- required binding via the terminology service -------------------------------------------
(define tx (make-r5-terminology))
;; Patient.gender is required-bound to administrative-gender; a bogus code is code-invalid
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "notagender") #:terminology tx)
              '(("code-invalid" . "Patient.gender")))
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male") #:terminology tx)
              '() "a valid bound code passes")

;; ---- choice types (value[x]) ---------------------------------------------------------------
;; a valid single variant is accepted
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueQuantity (hasheq 'value 5 'unit "mg")))
              '() "a valid value[x] variant is fine")
;; two variants present at once -> exactly-one (max cardinality) on value[x]
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueString "a" 'valueInteger 2))
              '(("structure" . "Observation.value[x]")) "only one choice variant allowed")
;; a bad primitive inside a chosen variant is validated on the narrowed type
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueBoolean 1))
              '(("invalid" . "Observation.value[x]")) "valueBoolean must be a boolean")
;; a profile that narrows value[x] to Quantity rejects a disallowed variant as an unknown element
(define qty-only
  (hasheq 'resourceType "StructureDefinition" 'id "oq" 'url "http://ex/oq" 'name "OQ"
          'type "Observation" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
          'derivation "constraint"
          'differential (hasheq 'element (list (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]"
                                                       'type (list (hasheq 'code "Quantity")))))))
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueString "hi") #:profiles (list qty-only))
              '(("structure" . "Observation.valueString")) "disallowed choice variant is unknown")
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueQuantity (hasheq 'value 5 'unit "mg")) #:profiles (list qty-only))
              '() "the allowed narrowed variant passes")

;; ---- slice members: an entry matching exactly one slice is held to that slice's children ------
(define sliced-components
  (hasheq 'resourceType "StructureDefinition" 'id "sc" 'url "http://ex/sc" 'name "SC"
          'type "Observation" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
          'derivation "constraint"
          'differential
          (hasheq 'element
                  (list (hasheq 'id "Observation.component" 'path "Observation.component"
                                'slicing (hasheq 'discriminator (list (hasheq 'type "pattern" 'path "code")) 'rules "open"))
                        (hasheq 'id "Observation.component:size" 'path "Observation.component" 'sliceName "size" 'min 0 'max "1")
                        (hasheq 'id "Observation.component:size.code" 'path "Observation.component.code"
                                'patternCodeableConcept (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "33728-7"))))
                        (hasheq 'id "Observation.component:size.value[x]" 'path "Observation.component.value[x]"
                                'min 1 'type (list (hasheq 'code "Quantity")))))))
(define (obs-with component)
  (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x") 'component (list component)))
(define size-code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "33728-7"))))
(check-equal? (errs (obs-with (hasheq 'code size-code 'valueQuantity (hasheq 'value 2 'unit "cm")))
                    #:profiles (list sliced-components))
              '() "a member with the slice's type passes")
(check-equal? (errs (obs-with (hasheq 'code size-code 'valueString "big")) #:profiles (list sliced-components))
              '(("required" . "Observation.component.value[x]") ("structure" . "Observation.component.value[x]"))
              "the slice's type and min apply to its member")
(check-equal? (errs (obs-with (hasheq 'code (hasheq 'text "other") 'valueString "big")) #:profiles (list sliced-components))
              '() "an entry matching no slice is only held to the unsliced element")

;; ---- required binding WITHOUT a tx-service: the generated offline expansions decide -----------
;; (model/binding.rkt, populated by fhir/r5's terminology.rkt — required via fhir/r5/schemas)
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "notagender"))
              '(("code-invalid" . "Patient.gender")) "offline expansion catches a bad required-bound code")
(check-equal? (errs (hasheq 'resourceType "Patient" 'gender "male"))
              '() "a valid code passes offline")

;; ---- a Quantity coded in UCUM carries a UCUM code ------------------------------------------
;; (a new user wrote `130 'mmHg'`: nothing said it is not UCUM, only their own rule refused it)
(define (bp-with unit) (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                               'valueQuantity (hasheq 'value 130 'system "http://unitsofmeasure.org" 'code unit)))
(check-equal? (errs (bp-with "mmHg")) '() "a warning: HL7's published examples write m^2")
(check-equal? (map issue-severity (validate-issues (bp-with "mmHg"))) '("warning"))
(check-equal? (errs (bp-with "mm[Hg]")) '())
(check-equal? (map issue-msg (validate-issues (bp-with "mmHg"))) '("`mmHg` is not a UCUM unit (mercury is written mm[Hg])"))
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'valueQuantity (hasheq 'value 130 'unit "mmHg")))
              '() "no system: the unit is free text")

;; ---- the calendar: the regex allows day 31 in every month (a new user's 1940-02-30 was "All OK") ---
(check-equal? (errs (hasheq 'resourceType "Patient" 'birthDate "1940-02-30"))
              '(("invalid" . "Patient.birthDate")))
(check-equal? (errs (hasheq 'resourceType "Patient" 'birthDate "2000-02-29")) '())
(check-equal? (errs (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                            'effectiveDateTime "2024-04-31T10:00:00Z"))
              '(("invalid" . "Observation.effective[x]")))
(check-regexp-match #rx"'1940-02-30' is not a valid date [(]February 1940 has 29 days[)]"
                    (issue-msg (car (validate-issues (hasheq 'resourceType "Patient" 'birthDate "1940-02-30")))))

;; ---- a claimed profile the resource was not held to is said (a Patient claiming US Core, validated
;; with the core package alone, was "All OK") -------------------------------------------------------
(let* ([claims (lambda (url) (hasheq 'resourceType "Patient" 'gender "female" 'meta (hasheq 'profile (list url))))]
       [unknown "http://example.org/StructureDefinition/nowhere"]
       [warnings (lambda (js #:profiles [ps '()])
                   (for/list ([i (in-list (validate-issues js #:profiles ps))] #:when (equal? (issue-severity i) "warning"))
                     (list (issue-code i) (issue-path i))))])
  (check-equal? (warnings (claims unknown)) '(("not-found" "Patient.meta.profile[0]")))
  (check-regexp-match #rx"claims profile `http://example.org/StructureDefinition/nowhere`, but nothing in context defines it: it was not checked"
                      (issue-msg (car (validate-issues (claims unknown)))))
  (check-equal? (errs (claims unknown)) '() "a warning: what was checked is still clean")
  ;; a profile given in the call, or one the packages define, is checked and nothing is said
  (check-equal? (warnings (claims (hash-ref fixed-gender-profile 'url)) #:profiles (list fixed-gender-profile)) '())
  (check-equal? (warnings (hasheq 'resourceType "Patient" 'gender "female")) '()))

;; ---- a slice of `extension` typed by an extension's profile is the entries with that url: a profile
;; requiring one particular extension was met by any extension at all -------------------------------
(let* ([ward "http://ex/StructureDefinition/ward"]
       [profile (hasheq 'resourceType "StructureDefinition" 'id "wp" 'url "http://ex/wp" 'name "WP"
                        'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                        'derivation "constraint"
                        'differential
                        (hasheq 'element
                                (list (hasheq 'id "Patient.extension" 'path "Patient.extension" 'min 1
                                              'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open"))
                                      (hasheq 'id "Patient.extension:ward" 'path "Patient.extension" 'sliceName "ward"
                                              'min 1 'max "1"
                                              'type (list (hasheq 'code "Extension" 'profile (list ward)))))))]
       [patient (lambda (url) (hasheq 'resourceType "Patient"
                                      'extension (list (hasheq 'url url 'valueString "3B"))))])
  (check-equal? (errs (patient ward) #:profiles (list profile)) '())
  (check-equal? (errs (patient "http://ex/StructureDefinition/bed") #:profiles (list profile))
                '(("required" . "Patient.extension"))))

;; ---- inside an extension: it was skipped whole (an abstract type), so nothing in one was checked.
;; An extension is held to the Extension datatype — or to its own definition, when the packages
;; hold the one its url names — and to ext-1 (a value or extensions: one of the two) ---------------
(let ([patient (lambda (ext) (hasheq 'resourceType "Patient" 'extension (list ext)))]
      [url "http://example.org/StructureDefinition/shoe-size"])
  (check-equal? (errs (patient (hasheq 'url url 'valueInteger 42))) '())
  (check-equal? (errs (patient (hasheq 'url url 'valueInteger 42 'notAnElement "x")))
                '(("structure" . "Extension.notAnElement")))
  (check-equal? (errs (patient (hasheq 'url url 'valueDate "2024-02-30")))
                '(("invalid" . "Extension.value[x]")))
  (check-equal? (errs (patient (hasheq 'url url 'valueColour "red")))
                '(("structure" . "Extension.valueColour")) "no such type of value")
  ;; ext-1, decided on the JSON
  (check-equal? (errs (patient (hasheq 'url url))) '(("invariant" . "Patient.extension")))
  (check-equal? (errs (patient (hasheq 'url url 'valueInteger 1 'extension (list (hasheq 'url "part" 'valueInteger 2)))))
                '(("invariant" . "Patient.extension")))
  (check-equal? (errs (patient (hasheq 'url url 'extension (list (hasheq 'url "part" 'valueInteger 2))))) '())
  (check-equal? (errs (patient (hasheq 'url url '_valueString (hasheq 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/data-absent-reason" 'valueCode "unknown"))))))
                '() "a value given by its _value sibling is a value")
  ;; an extension the packages define is held to its definition: patient-birthPlace (in the R4
  ;; core package; R5's holds no extension) takes an Address
  (parameterize ([current-sd-packages (list (path->string (spec-package-path "hl7.fhir.r4.core.tgz")))])
    (define birth-place "http://hl7.org/fhir/StructureDefinition/patient-birthPlace")
    (check-equal? (errs (patient (hasheq 'url birth-place 'valueAddress (hasheq 'city "Leiden")))) '())
    (check-equal? (errs (patient (hasheq 'url birth-place 'valueString "Leiden")))
                  '(("required" . "Extension.value[x]") ("structure" . "Extension.valueString"))
                  "not the type its definition gives, so the value it requires is not there")
    ;; a core package's copy of an extension is held for its shape, not for its bindings: the
    ;; value sets have grown since (US Core's and mCODE's own value sets carry work group `cgp`,
    ;; which FHIR 4.0.1's hl7-work-group lacks)
    (define work-group "http://hl7.org/fhir/StructureDefinition/structuredefinition-wg")
    (check-equal? (errs (patient (hasheq 'url work-group 'valueCode "cgp"))) '())
    (check-equal? (errs (patient (hasheq 'url work-group 'valueInteger 3)))
                  '(("required" . "Extension.value[x]") ("structure" . "Extension.valueInteger")))
    ;; one nobody defines is held to the Extension datatype alone
    (check-equal? (errs (patient (hasheq 'url url 'valueString "Leiden"))) '())))

;; ---- `{}` holds nothing --------------------------------------------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'managingOrganization (hasheq)))
              '(("structure" . "Patient.managingOrganization")))

;; ---- a code its code system does not have: the packages hold administrative-gender whole, so a
;; Coding of it with another code names nothing — whatever the binding (maritalStatus's is
;; extensible). A system nothing here defines decides nothing. -------------------------------------
(let ([married (lambda (system code) (hasheq 'resourceType "Patient" 'maritalStatus (hasheq 'coding (list (hasheq 'system system 'code code)))))])
  (check-equal? (errs (married "http://hl7.org/fhir/administrative-gender" "female")) '())
  (check-equal? (errs (married "http://hl7.org/fhir/administrative-gender" "florp")) '(("code-invalid" . "CodeableConcept.coding.code")))
  (check-regexp-match #rx"`florp` is not a code of http://hl7.org/fhir/administrative-gender"
                      (issue-msg (car (validate-issues (married "http://hl7.org/fhir/administrative-gender" "florp")))))
  (check-equal? (errs (married "http://example.org/nobody-knows" "florp")) '())
  ;; … under a binding whose value set cannot say (nothing here defines it — a VSAC set offline)
  ;; a code of a terminology.hl7.org system is left undecided when what is at hand is the core
  ;; package's copy of that system (a release's snapshot; no terminology package in context):
  ;; a code added since is not in it. FHIR's own systems are whole as they stand, and a code they
  ;; lack is refused whatever the binding. With a profile walked, its binding is the one in force
  ;; (the base's, extensible to marital-status here, is not asked again)
  (define vsac (hasheq 'resourceType "StructureDefinition" 'id "vsac" 'url "http://ex/vsac" 'name "VSAC"
                       'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                       'derivation "constraint"
                       'differential (hasheq 'element (list (hasheq 'id "Patient.maritalStatus" 'path "Patient.maritalStatus"
                                                                    'binding (hasheq 'strength "extensible" 'valueSet "http://cts.nlm.nih.gov/fhir/ValueSet/nowhere"))))))
  (check-equal? (errs (married "http://hl7.org/fhir/administrative-gender" "florp") #:profiles (list vsac))
                '(("code-invalid" . "CodeableConcept.coding.code")) "FHIR's own system decides its codes under any binding")
  ;; (the terminology.hl7.org half is held where R4's core package, which copies those systems,
  ;; is the context: fhir-examples' verify/profile-cases.rkt, US Core's third set — a v2 table's
  ;; unknown code under a VSAC binding is not refused — and ig-driven/given.rkt, AU Core with its
  ;; terminology package fetched, where it is)
  (define known (hash-set vsac 'differential (hasheq 'element (list (hasheq 'id "Patient.maritalStatus" 'path "Patient.maritalStatus"
                                                                           'binding (hasheq 'strength "extensible" 'valueSet "http://hl7.org/fhir/ValueSet/marital-status"))))))
  (check-equal? (errs (married "http://hl7.org/fhir/administrative-gender" "florp") #:profiles (list (hash-set known 'url "http://ex/known")))
                '(("code-invalid" . "CodeableConcept.coding.code")) "a binding that can be decided decides the code"))

;; ---- a required binding on a coded value counts the coding's SYSTEM: `female` of some other
;; system is not a code of the value set (membership was asked by the code alone) -----------------
(let* ([profile (hasheq 'resourceType "StructureDefinition" 'id "ms" 'url "http://ex/ms" 'name "MS"
                        'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                        'derivation "constraint"
                        'differential
                        (hasheq 'element
                                (list (hasheq 'id "Patient.maritalStatus" 'path "Patient.maritalStatus"
                                              'binding (hasheq 'strength "required" 'valueSet "http://hl7.org/fhir/ValueSet/administrative-gender")))))]
       [patient (lambda (system) (hasheq 'resourceType "Patient" 'maritalStatus (hasheq 'coding (list (hasheq 'system system 'code "female")))))])
  (check-equal? (errs (patient "http://hl7.org/fhir/administrative-gender") #:profiles (list profile)) '())
  (check-equal? (errs (patient "http://example.org/not-a-code-system") #:profiles (list profile))
                '(("code-invalid" . "Patient.maritalStatus"))))

;; a value set that NAMES the coding's system but whose expansion holds none of its codes (the
;; system's content is not in context) cannot say: CARIN Blue Button's payee types are the guide's
;; own code and codes of a terminology.hl7.org system; its own examples were refused
(let* ([mixed (hasheq 'resourceType "ValueSet" 'id "mixed" 'url "http://ex/ValueSet/mixed" 'status "active"
                      'compose (hasheq 'include (list (hasheq 'system "http://hl7.org/fhir/administrative-gender" 'concept (list (hasheq 'code "female")))
                                                      (hasheq 'system "http://example.org/a-system-not-here"))))]
       [profile (hasheq 'resourceType "StructureDefinition" 'id "mx" 'url "http://ex/mx" 'name "MX"
                        'type "Patient" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                        'derivation "constraint"
                        'differential
                        (hasheq 'element
                                (list (hasheq 'id "Patient.maritalStatus" 'path "Patient.maritalStatus"
                                              'binding (hasheq 'strength "required" 'valueSet "http://ex/ValueSet/mixed")))))]
       [tx (resources->resolver (list mixed))]
       [patient (lambda (system code) (hasheq 'resourceType "Patient" 'maritalStatus (hasheq 'coding (list (hasheq 'system system 'code code)))))])
  (check-equal? (errs (patient "http://hl7.org/fhir/administrative-gender" "female") #:profiles (list profile) #:terminology tx) '())
  (check-equal? (errs (patient "http://example.org/a-system-not-here" "y") #:profiles (list profile) #:terminology tx) '()
                "a system the value set takes whole and nothing here holds: cannot say")
  (check-equal? (errs (patient "http://example.org/another-system" "x") #:profiles (list profile) #:terminology tx)
                '(("code-invalid" . "Patient.maritalStatus")) "a system the value set never names"))

;; ---- a slice told by the value set its codes come from (a value discriminator, a required binding
;; and no pattern: US Core's Condition.category:us-core), and a slice's maximum ---------------------
(let* ([profile (hasheq 'resourceType "StructureDefinition" 'id "sx" 'url "http://ex/sx" 'name "SX"
                        'type "Observation" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
                        'derivation "constraint"
                        'differential
                        (hasheq 'element
                                (list (hasheq 'id "Observation.category" 'path "Observation.category" 'min 1
                                              'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "$this")) 'rules "open"))
                                      (hasheq 'id "Observation.category:sex" 'path "Observation.category" 'sliceName "sex"
                                              'min 1 'max "1"
                                              'binding (hasheq 'strength "required" 'valueSet "http://hl7.org/fhir/ValueSet/administrative-gender")))))]
       [gender (lambda (code) (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/administrative-gender" 'code code))))]
       [observation (lambda categories (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x") 'category categories))])
  (check-equal? (errs (observation (gender "female")) #:profiles (list profile)) '())
  (check-equal? (errs (observation (gender "female") (hasheq 'text "another kind")) #:profiles (list profile)) '())
  (check-equal? (errs (observation (hasheq 'coding (list (hasheq 'system "http://example.org/other" 'code "x")))) #:profiles (list profile))
                '(("required" . "Observation.category")) "no category of the slice's value set")
  (check-equal? (errs (observation (gender "female") (gender "male")) #:profiles (list profile))
                '(("structure" . "Observation.category")) "more of the slice than it allows"))

;; ---- a datatype's own invariants, at each value of the type (a ContactPoint's cpt-2 is on
;; ContactPoint's definition, not on the elements typed by it) --------------------------------------
(check-equal? (errs (hasheq 'resourceType "Patient" 'telecom (list (hasheq 'system "phone" 'value "555"))) #:invariants? #t) '())
(check-equal? (errs (hasheq 'resourceType "Patient" 'telecom (list (hasheq 'system "phone" 'value "555") (hasheq 'value "556"))) #:invariants? #t)
              '(("invariant" . "Patient.telecom[1]")))
(check-regexp-match #rx"cpt-2"
                    (issue-msg (car (validate-issues (hasheq 'resourceType "Patient" 'telecom (list (hasheq 'value "556")))))))

;; ---- a coding that names no system is in no value set the validator can decide; a required
;; CodeableConcept holds a code (its text is not one) ----------------------------------------------
(let* ([profile (hasheq 'resourceType "StructureDefinition" 'id "rq" 'url "http://ex/rq" 'name "RQ"
                        'type "Observation" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
                        'derivation "constraint"
                        'differential
                        (hasheq 'element
                                (list (hasheq 'id "Observation.code" 'path "Observation.code"
                                              'binding (hasheq 'strength "required" 'valueSet "http://hl7.org/fhir/ValueSet/administrative-gender")))))]
       [observation (lambda (code) (hasheq 'resourceType "Observation" 'status "final" 'code code))])
  (check-equal? (errs (observation (hasheq 'coding (list (hasheq 'system "http://hl7.org/fhir/administrative-gender" 'code "female"))))
                      #:profiles (list profile))
                '())
  (check-equal? (errs (observation (hasheq 'coding (list (hasheq 'code "female")))) #:profiles (list profile))
                '(("code-invalid" . "Observation.code")) "a coding with no system")
  (check-equal? (errs (observation (hasheq 'text "female")) #:profiles (list profile))
                '(("code-invalid" . "Observation.code")) "text alone under a required binding"))
;; a value set whose code systems are not here decides nothing, with or without a system
(check-equal? (errs (hasheq 'resourceType "Condition" 'subject (hasheq 'reference "Patient/x")
                            'clinicalStatus (hasheq 'coding (list (hasheq 'code "active")))))
              '())

;; ---- where an issue is in the instance -------------------------------------------------------
;; the definition's path is what tracing to a rule reads; the location names the JSON's own keys
;; and each list entry's index, inside a datatype too, and is the OperationOutcome's expression
(let ([located (lambda (js)
                 (sort (for/list ([i (in-list (validate-issues js #:invariants? #f))] #:when (equal? (issue-severity i) "error"))
                         (list (issue-path i) (issue-location i)))
                       string<? #:key cadr))])
  (check-equal? (located (hasheq 'resourceType "Patient"
                                 'name (list (hasheq 'family "A") (hasheq 'given (list "x" 1) 'nmae 1))
                                 'contact (list (hasheq 'name (hasheq 'family "B" 'nope #t)))))
                '(("HumanName.nope" "Patient.contact[0].name.nope")
                  ("HumanName.given" "Patient.name[1].given[1]")
                  ("HumanName.nmae" "Patient.name[1].nmae")))
  ;; two entries with the same mistake are two issues
  (check-equal? (length (located (hasheq 'resourceType "Patient" 'name (list (hasheq 'nmae 1) (hasheq 'nmae 1))))) 2)
  ;; a choice element by the key the JSON writes
  (check-equal? (located (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                                 'valueQuantity (hasheq 'value "5")))
                '(("Quantity.value" "Observation.valueQuantity.value"))))

;; ---- a best practice rule is a warning -------------------------------------------------------
;; a constraint with the elementdefinition-bestpractice extension, whatever its own severity, is
;; reported as a warning (SDC's sdcqr-2 in US Core's QuestionnaireResponse profile is one)
(let* ([rule (lambda (best?)
               (hasheq 'resourceType "StructureDefinition" 'url (if best? "http://example.org/bp" "http://example.org/strict")
                       'type "Patient" 'derivation "constraint" 'kind "resource" 'abstract #f
                       'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                       'differential
                       (hasheq 'element
                               (list (hasheq 'id "Patient" 'path "Patient"
                                             'constraint
                                             (list (let ([c (hasheq 'key "bp-1" 'severity "error" 'human "a name"
                                                                    'expression "name.exists()")])
                                                     (if best?
                                                         (hash-set c 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/elementdefinition-bestpractice" 'valueBoolean #t)))
                                                         c))))))))]
       [severities (lambda (best?)
                     (for/list ([i (in-list (validate-issues (hasheq 'resourceType "Patient") #:profiles (list (rule best?)) #:invariants? #t))]
                                #:when (regexp-match? #rx"^bp-1" (issue-msg i)))
                       (issue-severity i)))])
  (check-equal? (severities #f) '("error"))
  (check-equal? (severities #t) '("warning")))

;; ---- a constraint on a choice element; nested items; a primitive's `_` object ---------------
(let ([located (lambda (js #:profiles [ps '()])
                 (sort (for/list ([i (in-list (validate-issues js #:profiles ps #:invariants? #t))] #:when (equal? (issue-severity i) "error"))
                         (issue-location i))
                       string<?))])
  ;; a constraint on value[x] is evaluated on the value (it found nothing: `value[x]` as FHIRPath)
  (let ([rule (hasheq 'resourceType "StructureDefinition" 'url "http://example.org/ucum-obs"
                      'type "Observation" 'derivation "constraint" 'kind "resource" 'abstract #f
                      'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
                      'differential (hasheq 'element (list (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]"
                                                                   'constraint (list (hasheq 'key "u-1" 'severity "error" 'human "UCUM"
                                                                                             'expression "ofType(Quantity).system.empty() or ofType(Quantity).system = 'http://unitsofmeasure.org'"))))))]
        [obs (lambda (system) (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")
                                      'valueQuantity (hasheq 'value 1 'system system 'code "ms")))])
    (check-equal? (located (obs "http://unitsofmeasure.org") #:profiles (list rule)) '())
    (check-equal? (length (located (obs "http://example.org/other") #:profiles (list rule))) 1))
  ;; a QuestionnaireResponse's nested items are items (contentReference)
  (check-equal? (located (hasheq 'resourceType "QuestionnaireResponse" 'status "completed" 'questionnaire "http://example.org/Questionnaire/q"
                                 'item (list (hasheq 'linkId "a" 'item (list (hasheq 'linkId "b" 'item (list (hasheq 'text "no linkId") (hasheq 'linkId "c" 'nope 1))))))))
                '("QuestionnaireResponse.item[0].item[0].item[0].linkId" "QuestionnaireResponse.item[0].item[0].item[1].nope"))
  ;; a primitive's `_` object holds an id and extensions, each checked
  (check-equal? (located (hasheq 'resourceType "Patient" '_birthDate (hasheq)))
                '("Patient.birthDate"))
  (check-equal? (located (hasheq 'resourceType "Patient" '_birthDate (hasheq 'nope 1)))
                '("Patient.birthDate.nope"))
  (check-equal? (located (hasheq 'resourceType "Patient" 'birthDate "1990-01-01"
                                 '_birthDate (hasheq 'extension (list (hasheq 'url "http://x" 'valueString "a" 'nope 1)))))
                '("Patient.birthDate.extension[0].nope"))
  (check-equal? (located (hasheq 'resourceType "Patient" 'birthDate "1990-01-01"
                                 '_birthDate (hasheq 'id "b" 'extension (list (hasheq 'url "http://x" 'valueString "a")))))
                '()))

;; ---- a guide written new, held as HL7's validator holds it (fhir-examples' value experiment N:
;; sixteen guides written in FSH and checked here were right on 86.9% of records by HL7's verdict,
;; the same written as JSON and checked by HL7's validator on 99.1%) ----------------------------
;; (1) a constraint that answers NOTHING is not met; (2) one this engine cannot evaluate is said,
;; as a warning; (3) what a slice says below its direct children is held; (4) a constraint on a
;; slice's element is evaluated on the slice's entries; (5) a slice told by a value below its
;; discriminator cannot be evaluated, which is an error of every record with an entry.
(define (new-guide . elements)
  (hasheq 'resourceType "StructureDefinition" 'id "ng" 'url "http://ex/ng" 'name "NG"
          'type "Observation" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Observation"
          'derivation "constraint" 'differential (hasheq 'element elements)))
(define (rule key expression) (hasheq 'key key 'severity "error" 'human key 'expression expression 'source "http://ex/ng"))
(define (issues-of js profile)
  (for/list ([i (in-list (validate-issues js #:profiles (list profile) #:invariants? #t))])
    (list (issue-severity i) (issue-code i) (or (issue-location i) (issue-path i)) (issue-msg i))))
(define (said js profile severity) (for/list ([i (in-list (issues-of js profile))] #:when (equal? (car i) severity)) (cddr i)))
(define plain (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x")))
;; (1) `value > 5` of a record with no value answers nothing
(let ([p (new-guide (hasheq 'id "Observation" 'path "Observation"
                            'constraint (list (rule "ng-1" "value.ofType(integer) > 5"))))])
  (check-equal? (said (hash-set plain 'valueInteger 7) p "error") '())
  (check-regexp-match #rx"ng-1: ng-1.*found" (cadar (said (hash-set plain 'valueInteger 3) p "error")))
  (check-regexp-match #rx"gave no answer, which counts as not met" (cadar (said plain p "error")))
  ;; written as its author meant it, a record with no value passes
  (check-equal? (said plain (new-guide (hasheq 'id "Observation" 'path "Observation"
                                               'constraint (list (rule "ng-1" "value.exists() implies value.ofType(integer) > 5"))))
                      "error")
                '()))
;; a profile written by hand states no `source` for its constraint: the snapshot states the profile
(let ([p (new-guide (hasheq 'id "Observation" 'path "Observation"
                            'constraint (list (hash-remove (rule "ng-1h" "value.ofType(integer) > 5") 'source))))])
  (check-regexp-match #rx"ng-1h.*gave no answer" (cadar (said plain p "error"))))
;; a constraint of the core specification that answers nothing is not reported (R4's ref-1 of a
;; Reference with no `reference`, que-0 of a Questionnaire with no name)
(check-equal? (said (hash-set plain 'code (hasheq 'text "x")) (new-guide (hasheq 'id "Observation" 'path "Observation" 'constraint
                                                                               (list (hash-set (rule "core-1" "value.ofType(integer) > 5")
                                                                                               'source "http://hl7.org/fhir/StructureDefinition/Observation"))))
                    "error")
              '())
;; (2) a constraint that fails while it is evaluated (a text function asked of a date) is not met;
;; one this engine does not evaluate at all (an element the type lacks) is a warning: not checked
(let ([p (new-guide (hasheq 'id "Observation.effective[x]" 'path "Observation.effective[x]"
                            'constraint (list (rule "ng-2" "matches('^[0-9]{4}')"))))]
      [dated (hash-set plain 'effectiveDateTime "2026-01-05")])
  (check-regexp-match #rx"ng-2.*failed when evaluated, which counts as not met: fhirpath: expected a String"
                      (cadar (said dated p "error"))))
(let ([p (new-guide (hasheq 'id "Observation" 'path "Observation"
                            'constraint (list (rule "ng-2b" "value.ofType(Quantity).nosuch.exists()"))))]
      [measured (hash-set plain 'valueQuantity (hasheq 'value 1))])
  (check-equal? (said measured p "error") '())
  (check-regexp-match #rx"ng-2b.*not checked: the expression could not be evaluated" (cadar (said measured p "warning"))))
;; (3)-(5) slices
(define weight-code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "29463-7"))))
(define (sliced-by-code . below-the-slice)
  (apply new-guide
         (hasheq 'id "Observation.component" 'path "Observation.component"
                 'slicing (hasheq 'discriminator (list (hasheq 'type "pattern" 'path "code")) 'rules "open"))
         (hasheq 'id "Observation.component:weight" 'path "Observation.component" 'sliceName "weight" 'min 0 'max "1")
         (hasheq 'id "Observation.component:weight.code" 'path "Observation.component.code" 'patternCodeableConcept weight-code)
         below-the-slice))
(define (weighing quantity) (hash-set plain 'component (list (hasheq 'code weight-code 'valueQuantity quantity))))
(let ([p (sliced-by-code
          (hasheq 'id "Observation.component:weight.value[x]" 'path "Observation.component.value[x]" 'type (list (hasheq 'code "Quantity")))
          (hasheq 'id "Observation.component:weight.value[x].system" 'path "Observation.component.value[x].system"
                  'min 1 'fixedUri "http://unitsofmeasure.org")
          (hasheq 'id "Observation.component:weight.value[x].value" 'path "Observation.component.value[x].value"
                  'constraint (list (rule "ng-3" "$this > 20 and $this < 300"))))])
  (check-equal? (said (weighing (hasheq 'value 70 'system "http://unitsofmeasure.org" 'code "kg")) p "error") '())
  ;; (3) two levels below the slice: the system is required, and fixed
  (check-equal? (said (weighing (hasheq 'value 70 'unit "kg")) p "error")
                '(("Observation.component[0].valueQuantity.system" "minimum required = 1, but found 0 (slice 'weight')")))
  (check-regexp-match #rx"fixed|must be|expected"
                      (cadar (said (weighing (hasheq 'value 70 'system "http://example.org/units" 'code "kg")) p "error")))
  ;; (4) the constraint on the slice's value, on the slice's entry and on no other
  (check-regexp-match #rx"ng-3" (cadar (said (weighing (hasheq 'value 700 'system "http://unitsofmeasure.org" 'code "kg")) p "error")))
  (check-equal? (said (hash-set plain 'component (list (hasheq 'code (hasheq 'text "height") 'valueQuantity (hasheq 'value 700)))) p "error")
                '()))
;; (5) the slice's value given below its discriminator
(let ([p (new-guide
          (hasheq 'id "Observation.component" 'path "Observation.component"
                  'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "code")) 'rules "open"))
          (hasheq 'id "Observation.component:weight" 'path "Observation.component" 'sliceName "weight" 'min 0 'max "1")
          (hasheq 'id "Observation.component:weight.code.coding.code" 'path "Observation.component.code.coding.code" 'fixedCode "29463-7"))])
  (check-regexp-match #rx"slicing of `component` cannot be evaluated: slice 'weight' gives a value at `code.coding.code`, below its discriminator `code`"
                      (cadar (said (weighing (hasheq 'value 70)) p "error")))
  (check-equal? (said plain p "error") '() "a record with no entry is not refused"))
;; (5, the other way) sliced by `code.coding.code` with the value given above it, on `code`
(let ([p (new-guide
          (hasheq 'id "Observation.component" 'path "Observation.component"
                  'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "code.coding.code")) 'rules "open"))
          (hasheq 'id "Observation.component:weight" 'path "Observation.component" 'sliceName "weight" 'min 0 'max "1")
          (hasheq 'id "Observation.component:weight.code" 'path "Observation.component.code" 'patternCodeableConcept weight-code)
          (hasheq 'id "Observation.component:pulse" 'path "Observation.component" 'sliceName "pulse" 'min 0 'max "1")
          (hasheq 'id "Observation.component:pulse.code" 'path "Observation.component.code"
                  'patternCodeableConcept (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "8867-4")))))])
  (define refused (said (weighing (hasheq 'value 70)) p "error"))
  (check-equal? (length refused) 1 "said once for the element")
  (check-regexp-match #rx"slice 'weight' gives a value at `code`, above its discriminator `code.coding.code`.*Slice by `code`"
                      (cadar refused)))
;; a constraint that names a choice element as the JSON names it is evaluated (HL7's validator
;; reads it so), and a closed slicing holds no entry outside its slices
(let ([p (new-guide (hasheq 'id "Observation" 'path "Observation"
                            'constraint (list (rule "ng-6" "valueInteger.empty() or valueInteger > 5"))))])
  (check-equal? (said (hash-set plain 'valueInteger 7) p "error") '())
  (check-regexp-match #rx"ng-6" (cadar (said (hash-set plain 'valueInteger 3) p "error")))
  (check-equal? (said (hash-set plain 'valueInteger 3) p "warning") '()))
(let ([p (new-guide
          (hasheq 'id "Observation.component" 'path "Observation.component"
                  'slicing (hasheq 'discriminator (list (hasheq 'type "pattern" 'path "code")) 'rules "closed"))
          (hasheq 'id "Observation.component:weight" 'path "Observation.component" 'sliceName "weight" 'min 0 'max "1")
          (hasheq 'id "Observation.component:weight.code" 'path "Observation.component.code" 'patternCodeableConcept weight-code))])
  (check-equal? (said (weighing (hasheq 'value 70)) p "error") '())
  (check-equal? (said (hash-set plain 'component (list (hasheq 'code (hasheq 'text "height") 'valueQuantity (hasheq 'value 170)))) p "error")
                '(("Observation.component[0]" "this entry is of none of the slices of `component` (weight), and the slicing is closed"))))
;; an extension's own definition's constraints are evaluated on the extension
(let* ([ext (hasheq 'resourceType "StructureDefinition" 'id "dose" 'url "http://ex/dose" 'name "Dose"
                    'type "Extension" 'kind "complex-type" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Extension"
                    'derivation "constraint" 'context (list (hasheq 'type "element" 'expression "Element"))
                    'differential
                    (hasheq 'element
                            (list (hasheq 'id "Extension.url" 'path "Extension.url" 'fixedUri "http://ex/dose")
                                  (hasheq 'id "Extension.value[x]" 'path "Extension.value[x]" 'min 1
                                          'type (list (hasheq 'code "integer"))
                                          'constraint (list (rule "ng-7" "$this >= 50 and $this <= 1000"))))))]
       [with-dose (lambda (n) (hash-set plain 'extension (list (hasheq 'url "http://ex/dose" 'valueInteger n))))]
       ;; an extension's definition is found in the packages in context: a package of this one
       [dir (make-temporary-file "ng-ext-~a" 'directory)]
       [package (begin
                  (make-directory (build-path dir "package"))
                  (call-with-output-file (build-path dir "package" "package.json")
                    (lambda (o) (write-json (hasheq 'name "ex.dose" 'version "0.1.0" 'fhirVersions (list "5.0.0")) o)))
                  (call-with-output-file (build-path dir "package" "StructureDefinition-dose.json")
                    (lambda (o) (write-json ext o)))
                  (parameterize ([current-directory dir]) (tar-gzip "dose.tgz" "package"))
                  (path->string (build-path dir "dose.tgz")))]
       [issues (lambda (n)
                 (parameterize ([current-sd-packages (list package (path->string (spec-package-path "hl7.fhir.r5.core.tgz")))])
                   (for/list ([i (in-list (validate-issues (with-dose n) #:invariants? #t))] #:when (equal? (issue-severity i) "error"))
                     (list (or (issue-location i) (issue-path i)) (issue-msg i)))))])
  (check-equal? (issues 500) '())
  (check-regexp-match #rx"ng-7" (cadar (issues 5000)))
  (check-equal? (caar (issues 5000)) "Observation.extension[0].value[x]")
  (delete-directory/files dir))

;; ---- what fhir-examples' experiment N2 found unread: an element's least and greatest value, a
;; choice's slice by type outside a named slice, and where an extension may be used -------------
;; minValue[x] / maxValue[x] on an element narrowed to one type
(let ([p (new-guide (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]" 'type (list (hasheq 'code "integer"))
                            'minValueInteger 3 'maxValueInteger 24))])
  (check-equal? (said (hash-set plain 'valueInteger 24) p "error") '())
  (check-equal? (said (hash-set plain 'valueInteger 3) p "error") '())
  (check-regexp-match #rx"value 25 is greater than permitted maximum value of 24" (cadar (said (hash-set plain 'valueInteger 25) p "error")))
  (check-regexp-match #rx"value 2 is less than permitted minimum value of 3" (cadar (said (hash-set plain 'valueInteger 2) p "error"))))
;; on a slice by type, as FSH's `* valueInteger ^maxValueInteger = 5` compiles; a Quantity against
;; a limit of its own unit; a pattern below the slice
(let* ([type-slicing (hasheq 'discriminator (list (hasheq 'type "type" 'path "$this")) 'rules "open")]
       [kg (lambda (n code) (hasheq 'value n 'system "http://unitsofmeasure.org" 'code code))]
       [p (new-guide (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]" 'slicing type-slicing)
                     (hasheq 'id "Observation.value[x]:valueInteger" 'path "Observation.value[x]" 'sliceName "valueInteger"
                             'min 0 'max "1" 'type (list (hasheq 'code "integer")) 'maxValueInteger 5)
                     (hasheq 'id "Observation.value[x]:valueQuantity" 'path "Observation.value[x]" 'sliceName "valueQuantity"
                             'min 0 'max "1" 'type (list (hasheq 'code "Quantity")) 'maxValueQuantity (kg 10 "kg"))
                     (hasheq 'id "Observation.value[x]:valueQuantity.system" 'path "Observation.value[x].system"
                             'patternUri "http://unitsofmeasure.org"))])
  (check-equal? (said (hash-set plain 'valueInteger 5) p "error") '())
  (check-regexp-match #rx"greater than permitted maximum" (cadar (said (hash-set plain 'valueInteger 9) p "error")))
  (check-equal? (said (hash-set plain 'valueQuantity (kg 10 "kg")) p "error") '())
  (check-regexp-match #rx"greater than permitted maximum" (cadar (said (hash-set plain 'valueQuantity (kg 11 "kg")) p "error")))
  ;; another unit is not converted: nothing is said of the range
  (check-equal? (said (hash-set plain 'valueQuantity (kg 11000 "g")) p "error") '())
  ;; what the slice says below itself is held
  (check-regexp-match #rx"pattern"
                      (cadar (said (hash-set plain 'valueQuantity (hasheq 'value 1 'system "http://example.org/units" 'code "kg")) p "error")))
  ;; a value of another type is not the slice's
  (check-equal? (said (hash-set plain 'valueString "nine") p "error") '()))
;; dates of one precision are compared; a partial date against a full one is not
(let ([p (new-guide (hasheq 'id "Observation.effective[x]" 'path "Observation.effective[x]" 'type (list (hasheq 'code "dateTime"))
                            'minValueDateTime "2020-01-01"))])
  (check-equal? (said (hash-set plain 'effectiveDateTime "2020-01-01") p "error") '())
  (check-regexp-match #rx"less than permitted minimum" (cadar (said (hash-set plain 'effectiveDateTime "2019-12-31") p "error")))
  (check-equal? (said (hash-set plain 'effectiveDateTime "2019") p "error") '()))
;; an extension defined for one element of a resource is refused on another; inside a datatype,
;; or with a context that is no resource's element, nothing is said
(let* ([extension-of
        (lambda (id context)
          (hasheq 'resourceType "StructureDefinition" 'id id 'url (string-append "http://ex/" id) 'name id
                  'type "Extension" 'kind "complex-type" 'baseDefinition "http://hl7.org/fhir/StructureDefinition/Extension"
                  'derivation "constraint" 'context (list (hasheq 'type "element" 'expression context))
                  'differential
                  (hasheq 'element (list (hasheq 'id "Extension.url" 'path "Extension.url" 'fixedUri (string-append "http://ex/" id))
                                         (hasheq 'id "Extension.value[x]" 'path "Extension.value[x]" 'type (list (hasheq 'code "boolean")))))))]
       [dir (make-temporary-file "ng-ctx-~a" 'directory)]
       [package (begin
                  (make-directory (build-path dir "package"))
                  (call-with-output-file (build-path dir "package" "package.json")
                    (lambda (o) (write-json (hasheq 'name "ex.ctx" 'version "0.1.0" 'fhirVersions (list "5.0.0")) o)))
                  (for ([e (in-list (list (extension-of "furcation" "Observation.component") (extension-of "anywhere" "Element")))])
                    (call-with-output-file (build-path dir "package" (format "StructureDefinition-~a.json" (hash-ref e 'id)))
                      (lambda (o) (write-json e o))))
                  (parameterize ([current-directory dir]) (tar-gzip "ctx.tgz" "package"))
                  (path->string (build-path dir "ctx.tgz")))]
       [flag (lambda (id) (hasheq 'url (string-append "http://ex/" id) 'valueBoolean #t))]
       [errors (lambda (js)
                 (parameterize ([current-sd-packages (list package (path->string (spec-package-path "hl7.fhir.r5.core.tgz")))])
                   (for/list ([i (in-list (validate-issues js #:invariants? #t))] #:when (equal? (issue-severity i) "error"))
                     (list (or (issue-location i) (issue-path i)) (issue-msg i)))))]
       [component (lambda (extensions) (hasheq 'code (hasheq 'text "c") 'valueBoolean #t 'extension extensions))])
  (check-equal? (errors (hash-set plain 'component (list (component (list (flag "furcation")))))) '())
  (let ([on-root (errors (hash-set plain 'extension (list (flag "furcation"))))])
    (check-equal? (map car on-root) '("Observation.extension[0]"))
    (check-regexp-match #rx"not allowed here, on Observation: its definition allows it on Observation.component" (cadar on-root)))
  (check-equal? (errors (hash-set plain 'extension (list (flag "anywhere")))) '())
  (check-equal? (errors (hash-set plain 'valueQuantity (hasheq 'value 1 'extension (list (flag "furcation"))))) '())
  (delete-directory/files dir))

;; ---- a profile written by hand that names a choice by one of its types ------------------------
;; (fhir-examples' value experiment N2, a JSON lineage: `Observation.component.valueCodeableConcept`
;; with `.coding` and `.coding.system` below it. The reference reads that as the type slice
;; `value[x]:valueCodeableConcept` under a CLOSED slicing by type. Read as written it was a new
;; element holding only the children the differential named: every conforming record with a
;; `display` in that coding was refused, "element 'display' is not defined".)
(let* ([p (new-guide (hasheq 'id "Observation.component.valueCodeableConcept" 'path "Observation.component.valueCodeableConcept" 'min 1 'max "1")
                     (hasheq 'id "Observation.component.valueCodeableConcept.coding" 'path "Observation.component.valueCodeableConcept.coding" 'min 1 'max "1")
                     (hasheq 'id "Observation.component.valueCodeableConcept.coding.system" 'path "Observation.component.valueCodeableConcept.coding.system" 'min 1))]
       [component (lambda (value) (hash-set plain 'component (list (apply hasheq 'code (hasheq 'text "c") value))))]
       [coding (lambda keys (list 'valueCodeableConcept (hasheq 'coding (list (apply hasheq keys)))))])
  ;; every element of the datatype is there: a display beside the system and code is no error
  (check-equal? (said (component (coding 'system "http://ex/s" 'code "1" 'display "One")) p "error") '())
  ;; what the differential says below the typed path is held
  (check-equal? (map car (said (component (coding 'code "1")) p "error")) '("Observation.component[0].valueCodeableConcept.coding[0].system"))
  ;; the slicing is closed and the slice required: another type, and no value, are refused
  (check-true (pair? (said (component (list 'valueString "four")) p "error")))
  (check-true (pair? (said (component '()) p "error"))))
;; a typed path below which nothing is required leaves the other types to the choice only when the
;; author states the choice element itself
(let ([p (new-guide (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]" 'min 0)
                    (hasheq 'id "Observation.valueQuantity" 'path "Observation.valueQuantity")
                    (hasheq 'id "Observation.valueQuantity.code" 'path "Observation.valueQuantity.code" 'min 1))])
  (check-equal? (said (hash-set plain 'valueString "x") p "error") '())
  (check-equal? (map car (said (hash-set plain 'valueQuantity (hasheq 'value 1)) p "error")) '("Observation.valueQuantity.code")))

;; ---- a datatype profile named by a type (fhir-examples' value experiment J) -------------------
;; `Observation.referenceRange.low` is a Quantity `SimpleQuantity`: the profile forbids a
;; comparator, which the Quantity datatype allows. Nothing held a value to the profile its
;; element's type names; AU Core types its identifier slices with AU Base's Identifier profiles,
;; and a provider number of another system, or with no value, went through (the slice route is
;; held to HL7's verdicts on AU Core in fhir-examples' ig-driven/given.rkt, which has the guide).
(let* ([range (lambda (low) (hash-set plain 'referenceRange (list (hasheq 'low low))))]
       [errors (lambda (js) (for/list ([i (in-list (validate-issues js #:invariants? #f))] #:when (equal? (issue-severity i) "error"))
                              (list (issue-path i) (issue-msg i))))])
  (check-equal? (errors (range (hasheq 'value 3 'unit "mmol/L"))) '())
  ;; with invariants off (sqty-1 says the same): the profile's own `comparator 0..0`
  (check-equal? (map car (errors (range (hasheq 'value 3 'unit "mmol/L" 'comparator "<")))) '("Quantity.comparator")))

;; ---- a slice inside a typed choice's slice (fhir-examples' value experiment J) -----------------
;; AU Core's `medication[x]:medicationCodeableConcept.coding.extension:medicationClass` allows one;
;; the ordinary walk never reaches the elements of a slice, and the slice's own walk held only the
;; elements without a slice name, so the extension given twice passed.
(let* ([ext "http://ex/StructureDefinition/kind"]
       [p (new-guide (hasheq 'id "Observation.value[x]" 'path "Observation.value[x]"
                             'slicing (hasheq 'discriminator (list (hasheq 'type "type" 'path "$this")) 'rules "open"))
                     (hasheq 'id "Observation.value[x]:valueCodeableConcept" 'path "Observation.value[x]" 'sliceName "valueCodeableConcept"
                             'type (list (hasheq 'code "CodeableConcept")))
                     (hasheq 'id "Observation.value[x]:valueCodeableConcept.coding.extension" 'path "Observation.value[x].coding.extension"
                             'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open"))
                     (hasheq 'id "Observation.value[x]:valueCodeableConcept.coding.extension:kind" 'path "Observation.value[x].coding.extension"
                             'sliceName "kind" 'min 0 'max "1"
                             'type (list (hasheq 'code "Extension" 'profile (list ext)))))]
       [kind (hasheq 'url ext 'valueString "a")]
       [with (lambda (exts) (hash-set plain 'valueCodeableConcept
                                      (hasheq 'coding (list (hasheq 'system "http://ex/cs" 'code "x" 'extension exts)))))])
  (check-equal? (said (with (list kind)) p "error") '())
  (check-regexp-match #rx"slice 'kind' allows 1, found 2" (format "~a" (said (with (list kind kind)) p "error"))))

;; ---- found opening AU Core's third set and SDC (fhir-examples' "the gaps J left", second pass) --
;; (1) A slice told by a value pinned INSIDE a slice of its discriminator's path: FHIR's blood
;; pressure profile tells `component` by `code.coding.code` and fixes the code at
;; `component:SystolicBP.code.coding:SBPCode.code`. Nothing was read at the discriminator's own
;; path, so the slice was undecided and its minimum, its maximum and what it fixes held nothing.
(let* ([p (new-guide (hasheq 'id "Observation.component" 'path "Observation.component"
                             'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "code.coding.code")) 'rules "open"))
                     (hasheq 'id "Observation.component:sys" 'path "Observation.component" 'sliceName "sys" 'min 1 'max "1")
                     (hasheq 'id "Observation.component:sys.code.coding" 'path "Observation.component.code.coding"
                             'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "code")) 'rules "open"))
                     (hasheq 'id "Observation.component:sys.code.coding:loinc" 'path "Observation.component.code.coding" 'sliceName "loinc" 'min 1 'max "1")
                     (hasheq 'id "Observation.component:sys.code.coding:loinc.code" 'path "Observation.component.code.coding.code" 'min 1 'fixedCode "8480-6")
                     (hasheq 'id "Observation.component:sys.code.coding:local" 'path "Observation.component.code.coding" 'sliceName "local" 'min 0 'max "1")
                     (hasheq 'id "Observation.component:sys.code.coding:local.code" 'path "Observation.component.code.coding.code" 'min 1 'fixedCode "sys"))]
       [component (lambda (code) (hasheq 'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code code))) 'valueInteger 1))]
       [with (lambda codes (hash-set plain 'component (map component codes)))])
  (check-equal? (said (with "8480-6") p "error") '())
  (check-equal? (said (with "8480-6" "8462-4") p "error") '() "another component is no entry of the slice")
  ;; the required slice is missing; the slice given twice is one too many
  (check-regexp-match #rx"sys" (format "~a" (said (with "8462-4") p "error")))
  (check-regexp-match #rx"slice 'sys' allows 1, found 2" (format "~a" (said (with "8480-6" "8480-6") p "error"))))

;; (2) A Quantity that names a system names a code of it (a dose in a code system of forms).
(let ([dose (lambda (code) (hash-set plain 'valueQuantity (hasheq 'value 1 'system "http://hl7.org/fhir/administrative-gender" 'code code)))]
      [errors (lambda (js) (for/list ([i (in-list (validate-issues js #:invariants? #f))] #:when (equal? (issue-severity i) "error")) (issue-msg i)))])
  (check-equal? (errors (dose "female")) '())
  (check-regexp-match #rx"`florp` is not a code of http://hl7.org/fhir/administrative-gender" (format "~a" (errors (dose "florp")))))

;; (3) A canonical written `#id` names a resource contained in this one.
;; (4) What an element says is said of the elements defined as it (`contentReference`): a
;; Questionnaire's que-6 (a display item is neither required nor repeating) on an item inside an
;; item, at any depth. It was evaluated on the outermost items alone.
(let* ([q (lambda (items . more) (apply hasheq 'resourceType "Questionnaire" 'status "draft" 'item items more))]
       [errors (lambda (js) (for/list ([i (in-list (validate-issues js))] #:when (equal? (issue-severity i) "error")) (issue-msg i)))]
       [choice (hasheq 'linkId "1" 'type "coding" 'answerValueSet "#vs")]
       [vs (hasheq 'resourceType "ValueSet" 'id "vs" 'status "draft")]
       [display (lambda (required?) (if required? (hasheq 'linkId "d" 'type "display" 'text "t" 'required #t) (hasheq 'linkId "d" 'type "display" 'text "t")))]
       [group (lambda (id . items) (hasheq 'linkId id 'type "group" 'item items))])
  (check-regexp-match #rx"`#vs` names a resource contained in this one, and none contained here has the id `vs`" (format "~a" (errors (q (list choice)))))
  (check-false (regexp-match? #rx"names a resource contained" (format "~a" (errors (q (list choice) 'contained (list vs))))))
  (check-false (regexp-match? #rx"que-6" (format "~a" (errors (q (list (group "g" (group "h" (display #f)))))))))
  (check-regexp-match #rx"que-6" (format "~a" (errors (q (list (display #t))))))
  (check-regexp-match #rx"que-6" (format "~a" (errors (q (list (group "g" (display #t)))))))
  (check-regexp-match #rx"que-6" (format "~a" (errors (q (list (group "g" (group "h" (display #t)))))))))

;; A choice of several types whose definition lists under it only the children every type shares
;; (`id`, `extension`): what a published snapshot holds for QI-Core's `medication[x]` when the
;; profile slices its extensions. The value's own type says which elements there are — QI-Core's
;; own example was refused ("element 'text' is not defined at MedicationDispense.medication[x]")
;; — and an element that type lacks is still refused.
(let* ([base (resolve-sd-raw "Observation")]
       [kid (lambda (name type max)
              (hasheq 'id (string-append "Observation.value[x]." name) 'path (string-append "Observation.value[x]." name)
                      'min 0 'max max 'base (hasheq 'path (string-append "Element." name) 'min 0 'max max)
                      'type (list (hasheq 'code type))))]
       [listed (append* (for/list ([e (in-list (hash-ref (hash-ref base 'snapshot) 'element))])
                          (if (equal? (hash-ref e 'path) "Observation.value[x]")
                              (list e (kid "id" "http://hl7.org/fhirpath/System.String" "1") (kid "extension" "Extension" "*"))
                              (list e))))]
       [profile (hash-set* base 'url "http://example.org/StructureDefinition/shared-children" 'id "shared-children"
                           'derivation "constraint" 'baseDefinition (hash-ref base 'url) 'snapshot (hasheq 'element listed))]
       [obs (lambda (key value) (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x") key value))]
       [errors (lambda (js) (for/list ([i (in-list (validate-issues js #:profiles (list profile)))] #:when (equal? (issue-severity i) "error")) (issue-msg i)))])
  (check-equal? (errors (obs 'valueCodeableConcept (hasheq 'text "fine" 'coding (list (hasheq 'system "http://loinc.org" 'code "1-8"))))) '())
  (check-equal? (errors (obs 'valueQuantity (hasheq 'value 1 'unit "kg"))) '())
  (check-regexp-match #rx"element 'txet' is not defined" (format "~a" (errors (obs 'valueCodeableConcept (hasheq 'txet "x"))))))

;; A slicing with SEVERAL discriminators: a slice is told by the ones at which it says something.
;; FR Core slices `Organization.identifier` by `system` and `type`; its `finess` slice pins the
;; system and, below `type`, a coding's system. HL7's validator (asked: 7.0.9) accepts FR Core's
;; own examples and refuses such a slicing only when the slice says nothing at ANY discriminator;
;; this validator refused both published Organizations ("the slicing … cannot be evaluated").
(let* ([two (lambda (discriminators . more)
              (apply new-guide
                     (hasheq 'id "Observation.component" 'path "Observation.component"
                             'slicing (hasheq 'discriminator discriminators 'rules "open"))
                     (hasheq 'id "Observation.component:weight" 'path "Observation.component" 'sliceName "weight" 'min 0 'max "1")
                     (hasheq 'id "Observation.component:weight.code.coding.code" 'path "Observation.component.code.coding.code" 'fixedCode "29463-7")
                     more))]
       [both (list (hasheq 'type "value" 'path "code") (hasheq 'type "pattern" 'path "interpretation"))]
       [high (hasheq 'coding (list (hasheq 'system "http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation" 'code "H")))]
       [pinned (two both (hasheq 'id "Observation.component:weight.interpretation" 'path "Observation.component.interpretation"
                                 'patternCodeableConcept high))]
       [entry (lambda (interpretation quantity)
                (hash-set plain 'component (list (hasheq 'code weight-code 'interpretation (list interpretation) 'valueQuantity quantity))))])
  ;; the slice says nothing on `code` and something on `interpretation`: it is told by that
  (check-equal? (said (entry high (hasheq 'value 70)) pinned "error") '())
  ;; … and its entries are held to what the slice says of them (two of them are one too many)
  (check-regexp-match #rx"slice 'weight' allows 1, found 2"
                      (format "~a" (said (hash-set plain 'component (for/list ([_ (in-range 2)]) (hasheq 'code weight-code 'interpretation (list high))))
                                         pinned "error")))
  ;; nothing at either discriminator: the slicing cannot be evaluated, as before
  (check-regexp-match #rx"slicing of `component` cannot be evaluated"
                      (format "~a" (said (entry high (hasheq 'value 70)) (two both) "error"))))

;; FHIR JSON writes an element that may repeat as a list and one that holds one value as the
;; value: a list of one where one value belongs was passed (HL7's validator: "must be a simple
;; value, not an array"), and a list where a date belongs raised from the lenient read.
(let ([errors (lambda (js) (for/list ([i (in-list (validate-issues js))] #:when (equal? (issue-severity i) "error"))
                             (list (or (issue-location i) (issue-path i)) (issue-msg i))))]
      [patient (hasheq 'resourceType "Patient")])
  (check-equal? (errors (hash-set* patient 'gender "female" 'name (list (hasheq 'family "Chalmers" 'given (list "Peter"))))) '())
  (check-regexp-match #rx"`gender` holds one value, but a list of one was given" (format "~a" (errors (hash-set patient 'gender (list "female")))))
  (check-regexp-match #rx"`birthDate` holds one value" (format "~a" (errors (hash-set patient 'birthDate (list "1990-01-01")))))
  (check-regexp-match #rx"`family` holds one value" (format "~a" (errors (hash-set patient 'name (list (hasheq 'family (list "Chalmers")))))))
  (check-regexp-match #rx"`maritalStatus` holds one value" (format "~a" (errors (hash-set patient 'maritalStatus (list (hasheq 'text "M"))))))
  (check-regexp-match #rx"`name` may repeat, so its values are written as a list" (format "~a" (errors (hash-set patient 'name (hasheq 'family "Chalmers")))))
  (check-regexp-match #rx"`given` may repeat" (format "~a" (errors (hash-set patient 'name (list (hasheq 'given "Peter")))))))

;; ---- a resource inside a resource (2026-12-07) ------------------------------------------------
;; A Bundle's entry and a contained resource were walked against their base type and no more.
;; Found setting this validator beside HL7's on CH Core 6.0.0's documents (fhir-examples'
;; compare/python): 20 of the 29 cases it passed and HL7's refuses. Each case below is one of
;; the rules: the profiles a resource inside another claims itself; the profiles a reference to
;; it takes, when the reference is resolved inside the instance; a slice told by a `profile`
;; discriminator; a datatype profile named inside a slice; an extension slice typed with a
;; profile OF another extension; a `_name` entry that holds nothing.
(let* ([sd (lambda (id type kind base . elements)
             (hasheq 'resourceType "StructureDefinition" 'id id 'url (string-append "http://ex/" id) 'name id 'status "draft"
                     'fhirVersion "5.0.0" 'kind kind 'abstract #f 'type type 'baseDefinition base 'derivation "constraint"
                     'differential (hasheq 'element elements)))]
       [core (lambda (t) (string-append "http://hl7.org/fhir/StructureDefinition/" t))]
       [el (lambda (id . more) (apply hasheq 'id id 'path (regexp-replace* #rx":[^.]+" id "") more))]
       [definitions
        (list
         ;; a Patient with a name
         (sd "named-patient" "Patient" "resource" (core "Patient") (el "Patient.name" 'min 1))
         ;; an Observation of such a Patient
         (sd "owned-observation" "Observation" "resource" (core "Observation")
             (el "Observation.subject" 'min 1 'type (list (hasheq 'code "Reference" 'targetProfile (list "http://ex/named-patient")))))
         ;; a Bundle that holds one such Patient, told by its profile
         (sd "doc" "Bundle" "resource" (core "Bundle")
             (el "Bundle.entry" 'slicing (hasheq 'discriminator (list (hasheq 'type "profile" 'path "resource")) 'rules "open"))
             (el "Bundle.entry:subject" 'sliceName "subject" 'min 1 'max "1")
             (el "Bundle.entry:subject.resource" 'min 1 'type (list (hasheq 'code "Resource" 'profile (list "http://ex/named-patient")))))
         ;; the same, told by the resource's type as well (IPS's document: a `type` and a
         ;; `profile` discriminator at one path)
         (sd "typed-doc" "Bundle" "resource" (core "Bundle")
             (el "Bundle.entry" 'slicing (hasheq 'discriminator (list (hasheq 'type "type" 'path "resource") (hasheq 'type "profile" 'path "resource"))
                                                 'rules "open"))
             (el "Bundle.entry:subject" 'sliceName "subject" 'min 1 'max "1")
             (el "Bundle.entry:subject.resource" 'min 1 'type (list (hasheq 'code "Patient" 'profile (list "http://ex/named-patient"))))
             (el "Bundle.entry:device" 'sliceName "device" 'min 0 'max "1")
             (el "Bundle.entry:device.resource" 'min 1 'type (list (hasheq 'code "Device"))))
         ;; an Address with a city
         (sd "city-address" "Address" "complex-type" (core "Address") (el "Address.city" 'min 1))
         ;; an extension that holds an Address, and a profile OF it: the same url, its value an
         ;; Address with a city
         (sd "place" "Extension" "complex-type" (core "Extension")
             (el "Extension.url" 'fixedUri "http://ex/place")
             (el "Extension.value[x]" 'min 1 'type (list (hasheq 'code "Address"))))
         (sd "place-in-a-city" "Extension" "complex-type" "http://ex/place"
             (el "Extension.url" 'fixedUri "http://ex/place")
             (el "Extension.value[x]" 'min 1 'type (list (hasheq 'code "Address" 'profile (list "http://ex/city-address")))))
         ;; a Patient born at most once, in a city; whose next of kin has an address with a city
         (sd "born-patient" "Patient" "resource" (core "Patient")
             (el "Patient.extension" 'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url")) 'rules "open"))
             (el "Patient.extension:birth" 'sliceName "birth" 'min 0 'max "1"
                 'type (list (hasheq 'code "Extension" 'profile (list "http://ex/place-in-a-city"))))
             (el "Patient.contact" 'slicing (hasheq 'discriminator (list (hasheq 'type "pattern" 'path "relationship")) 'rules "open"))
             (el "Patient.contact:kin" 'sliceName "kin" 'min 0 'max "*")
             (el "Patient.contact:kin.relationship" 'min 1 'patternCodeableConcept (hasheq 'text "kin"))
             (el "Patient.contact:kin.address" 'type (list (hasheq 'code "Address" 'profile (list "http://ex/city-address"))))))]
       [dir (make-temporary-file "nested-~a" 'directory)]
       [package (begin
                  (make-directory (build-path dir "package"))
                  (call-with-output-file (build-path dir "package" "package.json")
                    (lambda (o) (write-json (hasheq 'name "ex.nested" 'version "0.1.0" 'fhirVersions (list "5.0.0")) o)))
                  (for ([d (in-list definitions)])
                    (call-with-output-file (build-path dir "package" (format "StructureDefinition-~a.json" (hash-ref d 'id)))
                      (lambda (o) (write-json d o))))
                  (parameterize ([current-directory dir]) (tar-gzip "nested.tgz" "package"))
                  (path->string (build-path dir "nested.tgz")))]
       [errors (lambda (js)
                 (parameterize ([current-sd-packages (list package (path->string (spec-package-path "hl7.fhir.r5.core.tgz")))])
                   (for/list ([i (in-list (validate-issues js #:invariants? #t))] #:when (equal? (issue-severity i) "error"))
                     (list (or (issue-location i) (issue-path i)) (issue-msg i)))))]
       [claiming (lambda (resource . profiles) (hash-set resource 'meta (hasheq 'profile (map (lambda (p) (string-append "http://ex/" p)) profiles))))]
       [uuid (lambda (n) (format "urn:uuid:00000000-0000-4000-8000-00000000000~a" n))]
       [entry (lambda (n resource) (hasheq 'fullUrl (uuid n) 'resource resource))]
       [bundle (lambda entries (hasheq 'resourceType "Bundle" 'type "collection" 'entry entries))]
       [named (hasheq 'resourceType "Patient" 'name (list (hasheq 'family "Chalmers")))]
       [nameless (hasheq 'resourceType "Patient" 'gender "female")]
       [observation (lambda (subject . more)
                      (apply hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x") 'subject (hasheq 'reference subject) more))])
  ;; (1) the profile an entry claims itself
  (check-equal? (errors (bundle (entry 1 (claiming named "named-patient")))) '())
  (check-equal? (errors (bundle (entry 1 nameless))) '())
  (check-equal? (errors (bundle (entry 1 (claiming nameless "named-patient"))))
                '(("Bundle.entry[0].resource.name" "minimum required = 1, but found 0")))
  ;; … and a contained resource claims
  (check-regexp-match #rx"Observation.contained\\[0\\].name minimum required = 1, but found 0"
                      (format "~a" (errors (observation "#p" 'contained (list (hash-set (claiming nameless "named-patient") 'id "p"))))))
  ;; (2) a reference resolved inside the instance is held to what it may point at
  (check-equal? (errors (bundle (entry 1 (claiming (observation (uuid 2)) "owned-observation")) (entry 2 named))) '())
  (check-regexp-match #rx"is an entry of this Bundle and meets none of what this reference takes \\(named-patient\\): Patient.name: minimum required = 1, but found 0"
                      (format "~a" (errors (bundle (entry 1 (claiming (observation (uuid 2)) "owned-observation")) (entry 2 nameless)))))
  ;; a resource of a type the element does not take, by the base type alone
  (check-regexp-match #rx"meets none of what this reference takes .*: it is a Encounter"
                      (format "~a" (errors (bundle (entry 1 (observation (uuid 2))) (entry 2 (hasheq 'resourceType "Encounter" 'status "planned"))))))
  ;; a relative reference under a RESTful fullUrl is the entry at that base; under a urn it is not resolved
  (check-regexp-match #rx"`Encounter/m` is an entry of this Bundle"
                      (format "~a" (errors (bundle (hasheq 'fullUrl "http://ex.org/fhir/Observation/a" 'resource (hash-set (observation "Encounter/m") 'id "a"))
                                                   (hasheq 'fullUrl "http://ex.org/fhir/Encounter/m" 'resource (hasheq 'resourceType "Encounter" 'id "m" 'status "planned"))))))
  (check-equal? (errors (bundle (entry 1 (observation "Encounter/m")) (entry 2 (hasheq 'resourceType "Encounter" 'id "m" 'status "planned")))) '())
  ;; a reference that leads out of the instance decides nothing
  (check-equal? (errors (bundle (entry 1 (claiming (observation "Patient/elsewhere") "owned-observation")))) '())
  (check-equal? (errors (claiming (observation "Encounter/elsewhere") "owned-observation")) '())
  ;; a contained resource, named `#id`
  (check-equal? (errors (claiming (observation "#p" 'contained (list (hash-set named 'id "p"))) "owned-observation")) '())
  (check-regexp-match #rx"`#p` is contained here and meets none of what this reference takes \\(named-patient\\)"
                      (format "~a" (errors (claiming (observation "#p" 'contained (list (hash-set nameless 'id "p"))) "owned-observation"))))
  ;; (3) a slice told by the profile of what its entry holds
  (check-equal? (errors (claiming (bundle (entry 1 named)) "doc")) '())
  (check-equal? (errors (claiming (bundle (entry 1 nameless) (entry 2 named)) "doc")) '())
  (check-regexp-match #rx"slice 'subject' requires 1, found 0" (format "~a" (errors (claiming (bundle (entry 1 nameless)) "doc"))))
  (check-regexp-match #rx"slice 'subject' allows 1, found 2" (format "~a" (errors (claiming (bundle (entry 1 named) (entry 2 named)) "doc"))))
  ;; … and by the type of the resource it holds: a slice that names a type and no profile is
  ;; told by the type
  (let ([device (hasheq 'resourceType "Device")])
    (check-equal? (errors (claiming (bundle (entry 1 named) (entry 2 device)) "typed-doc")) '())
    (check-regexp-match #rx"slice 'subject' requires 1, found 0" (format "~a" (errors (claiming (bundle (entry 1 nameless) (entry 2 device)) "typed-doc"))))
    (check-regexp-match #rx"slice 'device' allows 1, found 2" (format "~a" (errors (claiming (bundle (entry 1 named) (entry 2 device) (entry 3 device)) "typed-doc")))))
  ;; (4) a datatype profile named by an element of a slice
  (let ([kin (lambda (address) (claiming (hash-set named 'contact (list (hasheq 'relationship (list (hasheq 'text "kin")) 'address address))) "born-patient"))])
    (check-equal? (errors (kin (hasheq 'city "Bern"))) '())
    (check-regexp-match #rx"Patient.contact\\[0\\].address.city minimum required = 1, but found 0" (format "~a" (errors (kin (hasheq 'country "CH"))))))
  ;; (5) an extension slice typed with a profile OF another extension: told by the url the
  ;; profile fixes, its entries held to the profile
  (let ([born (lambda addresses
                (claiming (hash-set named 'extension (for/list ([a (in-list addresses)]) (hasheq 'url "http://ex/place" 'valueAddress a))) "born-patient"))])
    (check-equal? (errors (born (hasheq 'city "Bern"))) '())
    (check-regexp-match #rx"Patient.extension\\[0\\].valueAddress.city minimum required = 1, but found 0" (format "~a" (errors (born (hasheq 'country "CH")))))
    (check-regexp-match #rx"slice 'birth' allows 1, found 2" (format "~a" (errors (born (hasheq 'city "Bern") (hasheq 'city "Biel"))))))
  ;; (6) an entry of a `_name` list that is null where the values have nothing holds nothing
  (let ([qualified (hasheq 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/iso21090-EN-qualifier" 'valueCode "AC")))])
    (check-equal? (errors (hash-set nameless 'name (list (hasheq 'family "W" 'prefix (list "Herr" "Dr.") '_prefix (list 'null qualified))))) '())
    (check-regexp-match #rx"entry 0 of `_prefix` is null and `prefix` has no value at that position"
                        (format "~a" (errors (hash-set nameless 'name (list (hasheq 'family "W" '_prefix (list 'null qualified))))))))
  ;; (7) a choice element given only by its `_` sibling (a date known by its data-absent-reason)
  ;; is walked: what it holds was never checked
  (let ([absent (lambda (under) (hasheq 'resourceType "Observation" 'status "final" 'code (hasheq 'text "x") '_effectiveDateTime under))]
        [reason (hasheq 'url "http://hl7.org/fhir/StructureDefinition/data-absent-reason" 'valueCode "unknown")])
    (check-equal? (errors (absent (hasheq 'extension (list reason)))) '())
    (check-regexp-match #rx"element 'notAnElement' is not defined" (format "~a" (errors (absent (hasheq 'extension (list reason) 'notAnElement "x")))))
    (check-regexp-match #rx"ext-1" (format "~a" (errors (absent (hasheq 'extension (list (hasheq 'url "http://hl7.org/fhir/StructureDefinition/data-absent-reason")))))))
    (check-true (pair? (errors (absent (hasheq))))))
  (delete-directory/files dir))

;; A slice told by the TYPE of a value that is no resource is not told here, whatever else it
;; pins: two slices of one url that differ by their value's type are not taken for each other
;; (read by the url alone, two such extensions were "slice 'a' allows 1, found 2").
(let* ([slice (lambda (name) (list (hasheq 'id (format "Observation.extension:~a" name) 'path "Observation.extension" 'sliceName name 'min 0 'max "1")
                                   (hasheq 'id (format "Observation.extension:~a.url" name) 'path "Observation.extension.url" 'fixedUri "http://ex/either")))]
       [p (apply new-guide
                 (hasheq 'id "Observation.extension" 'path "Observation.extension"
                         'slicing (hasheq 'discriminator (list (hasheq 'type "value" 'path "url") (hasheq 'type "type" 'path "value")) 'rules "open"))
                 (append (slice "a") (slice "b")))])
  (check-equal? (said (hash-set plain 'extension (list (hasheq 'url "http://ex/either" 'valueString "x") (hasheq 'url "http://ex/either" 'valueCode "y")))
                      p "error")
                '()))
