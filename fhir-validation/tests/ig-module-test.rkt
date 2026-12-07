#lang racket/base

;;; ig-module-test.rkt — `#lang fhir/ig <guide>` modules, built: a form whose values are all
;;; written is a literal of the built module, which loads neither the guide nor the validator; a
;;; mistake fails the build at the piece that made it; a form with computed values is built and
;;; held to the guide when it runs; the guide's package is what the module was built from.

(module+ test
  (require rackunit racket/file racket/string racket/port
           (only-in fhir/package-set package-file)
           (submod fhir/lang/kept testing))

  (define dir (make-temporary-directory "ig-module-~a"))
  (define (module! name . lines)
    (define f (build-path dir name))
    (display-lines-to-file (cons "#lang fhir/ig hl7.fhir.us.core" lines) f #:exists 'replace)
    f)
  ;; build-error : path -> exn | #f   what building the module raises
  (define (build-error f)
    (with-handlers ([exn:fail? values]) (build! f) #f))
  ;; where : exn -> (list line column)   the place a build error names first (columns from 1). The
  ;; build runs in a namespace of its own, so the error is read by its message
  (define (where e)
    (define m (regexp-match #px"^[^\n]*?:([0-9]+):([0-9]+): fhir/ig build error" (exn-message e)))
    (and m (list (string->number (cadr m)) (string->number (caddr m)))))
  (define (build-error? e) (and (exn:fail? e) (where e) #t))

  (when (package-file "hl7.fhir.us.core")
    ;; ---- written forms: built and checked by the build, literals afterwards ----------------------
    (define written
      (module! "written.rkt"
               "(us-core-patient"
               "  (id \"ann\")"
               "  (identifier (system \"http://hospital.example/mrn\") (value \"1234\"))"
               "  (name (family \"Chalmers\") (given \"Ann\"))"
               "  (gender female))"
               "(us-core-blood-pressure"
               "  (id \"bp1\")"
               "  (status final)"
               "  (subject (reference \"Patient/ann\"))"
               "  (effectiveDateTime \"2026-01-05\")"
               "  (systolic (valueQuantity (value 120) (unit \"mmHg\")))"
               "  (diastolic (valueQuantity (value 80) (unit \"mmHg\"))))"
               ;; by a profile's name, and by a resource type
               "(define org (Organization (id \"clinic\") (name \"The Clinic\")))"
               "(USCoreOrganizationProfile (id \"lab\") (active #t) (name \"The Lab\"))"
               "(provide org)"))
    (check-false (build-error written))
    (define-values (resources org loaded)
      (in-new-namespace
       (lambda ()
         (values (dynamic-require written 'resources) (dynamic-require written 'org)
                 (list (declared? "fhir/ig/guide.rkt") (declared? "fhir/conformance/validate.rkt") (declared? "fhir/ig/build.rkt"))))))
    (check-equal? (map (lambda (r) (hash-ref r 'id)) resources) '("ann" "bp1" "lab"))
    (check-equal? loaded '(#f #f #f) "a built module of written forms loads no guide and no validator")
    (define bp (cadr resources))
    ;; what the profile settles was not written and is there
    (check-equal? (hash-ref bp 'code) (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code "85354-9"))))
    (check-equal? (map (lambda (c) (hash-ref (hash-ref c 'valueQuantity) 'code)) (hash-ref bp 'component)) '("mm[Hg]" "mm[Hg]"))
    (check-equal? (hash-ref (hash-ref bp 'meta) 'profile) '("http://hl7.org/fhir/us/core/StructureDefinition/us-core-blood-pressure"))
    (check-equal? org (hasheq 'resourceType "Organization" 'id "clinic" 'name "The Clinic"))
    (check-equal? (hash-ref (hash-ref (caddr resources) 'meta) 'profile) '("http://hl7.org/fhir/us/core/StructureDefinition/us-core-organization"))
    ;; the guide's package is a dependency of the build
    (check-true (for/or ([d (in-list (external-dependencies written))]) (regexp-match? #rx"hl7[.]fhir[.]us[.]core" d)))
    ;; run, it prints its resources as FHIR JSON
    (let ([printed (with-output-to-string (lambda () (in-new-namespace (lambda () (dynamic-require `(submod ,written main) #f)))))])
      (check-regexp-match #rx"\"resourceType\": \"Patient\"" printed)
      ;; in the order FHIR defines the elements, though the built module loaded no types until it printed
      (check-regexp-match #rx"\"status\": \"final\",\n  \"category\"" printed))

    ;; ---- mistakes fail the build, at their pieces ----------------------------------------------------
    ;; words and values: all of a form's at once, the first as the error's place
    (let ([e (build-error (module! "words.rkt"
                                   "(us-core-blood-pressure"
                                   "  (status finl)"
                                   "  (subject (reference \"Patient/ann\"))"
                                   "  (systolic (valueQuantity (value \"120\")))"
                                   "  (diastolc))"))])
      (check-true (build-error? e))
      (check-equal? (where e) '(3 11))
      (check-regexp-match #rx"`status` is \"finl\", which is not one of its codes \\(did you mean `final`\\?\\)" (exn-message e))
      (check-regexp-match #rx"words.rkt:5:35: `value` is a decimal: write a number, not \"120\"" (exn-message e))
      (check-regexp-match #rx"words.rkt:6:4: USCoreBloodPressureProfile has no element or slice `diastolc` \\(did you mean `diastolic`\\?\\)" (exn-message e)))
    ;; the profile's rules: a date the calendar lacks at its string, a slice's required unit at the
    ;; clause that wrote the quantity, a missing slice at the form
    (let ([e (build-error (module! "rules.rkt"
                                   "(us-core-blood-pressure"
                                   "  (status final)"
                                   "  (subject (reference \"Patient/ann\"))"
                                   "  (effectiveDateTime \"2026-02-30\")"
                                   "  (systolic (valueQuantity (value 120))))"))])
      (check-true (build-error? e))
      (check-equal? (where e) '(5 22))
      (check-regexp-match #rx"'2026-02-30' is not a valid dateTime \\(February 2026 has 28 days\\)" (exn-message e))
      (check-regexp-match #rx"rules.rkt:2:1: Observation.component: slice 'diastolic' requires 1, found 0" (exn-message e))
      (check-regexp-match #rx"rules.rkt:6:13: Observation.component\\[0\\].valueQuantity.unit: minimum required = 1" (exn-message e)))
    ;; a guide nothing here provides, at its name
    (let* ([f (build-path dir "noguide.rkt")]
           [_ (display-lines-to-file '("#lang fhir/ig hl7.fhir.nowhere" "(Patient (id \"x\"))") f #:exists 'replace)]
           [e (build-error f)])
      (check-true (build-error? e))
      (check-equal? (where e) '(1 15))
      (check-regexp-match #rx"no package `hl7.fhir.nowhere` is installed" (exn-message e)))

    ;; ---- computed values: words checked by the build, the resource built and held when it runs ----
    (define computed
      (module! "computed.rkt"
               "(define (reading id patient date sys dia)"
               "  (us-core-blood-pressure"
               "    (id ,id)"
               "    (status final)"
               "    (subject (reference ,(string-append \"Patient/\" patient)))"
               "    (effectiveDateTime ,date)"
               "    (systolic (valueQuantity (value ,sys) (unit \"mmHg\")))"
               "    (diastolic (valueQuantity (value ,dia) (unit \"mmHg\")))))"
               "(for/list ([n (in-list '(118 121))] [i (in-naturals 1)])"
               "  (reading (format \"bp~a\" i) \"ann\" \"2026-01-05\" n 80))"
               "(provide reading)"))
    (check-false (build-error computed))
    (define-values (made reading)
      (in-new-namespace (lambda () (values (dynamic-require computed 'resources) (dynamic-require computed 'reading)))))
    (check-equal? (map (lambda (r) (hash-ref r 'id)) made) '("bp1" "bp2") "a list of resources at the top level is the module's")
    (check-equal? (hash-ref (hash-ref (car (hash-ref (car made) 'component)) 'valueQuantity) 'value) 118)
    ;; a computed value the profile refuses is an error when the form runs, naming the form's place
    (check-exn (lambda (e) (and (exn:fail:user? e)
                                (regexp-match? #rx"computed.rkt:3:3: the resource is not a valid us-core-blood-pressure of hl7.fhir.us.core" (exn-message e))
                                (regexp-match? #rx"'2026-02-30' is not a valid dateTime" (exn-message e))))
               (lambda () (reading "x" "ann" "2026-02-30" 120 80)))
    (check-exn #rx"`value` is a decimal: write a number" (lambda () (reading "x" "ann" "2026-01-05" "120" 80)))
    ;; its words are still the build's to check
    (let ([e (build-error (module! "computed-words.rkt" "(define (p name) (us-core-patient (nmae (family ,name))))"))])
      (check-true (build-error? e))
      (check-regexp-match #rx"has no element or slice `nmae` \\(did you mean `name`\\?\\)" (exn-message e)))

    ;; ---- a name the module defines itself is the module's ---------------------------------------------
    (let ([f (module! "own.rkt" "(define (Patient x) (list 'mine x))" "(define p (Patient 1))" "(provide p)")])
      (check-false (build-error f))
      (check-equal? (in-new-namespace (lambda () (dynamic-require f 'p))) '(mine 1))))

  (delete-directory/files dir))
