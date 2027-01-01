#lang racket/base

;;; transform-logical-test.rkt — `StructureMap/$transform` over HTTP of a form in a shape of the
;;; guide's own (a logical model): it was answered "the content is not a FHIR resource". The guide's
;;; model and map are the server's, so the content is read by the model the map names.

(module+ test
  (require rackunit racket/file json
           fhir/store/fhir-sqlite fhir/store/ig-server
           (only-in fhir/http/server answer response-status response-body)
           racket/port racket/system)

  (define dir (make-temporary-directory "transform-logical-~a"))
  (define guide (build-path dir "guide"))
  (make-directory* guide)
  (define (file! name text) (display-to-file text (build-path guide name)))
  (file! "sushi-config.yaml" "id: example.slip\ncanonical: http://example.org/slip\nname: Slip\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n")
  (file! "slip.fsh" "Logical: IntakeSlip\nTitle: \"Intake slip\"\nDescription: \"What the desk writes down\"\n* sex 0..1 string \"Sex\" \"As said\"\n")
  (file! "slip.map"
         (string-append
          "map \"http://example.org/slip/StructureMap/SlipToPatient\" = \"SlipToPatient\"\n\n"
          "uses \"http://example.org/slip/StructureDefinition/IntakeSlip\" alias Slip as source\n"
          "uses \"http://hl7.org/fhir/StructureDefinition/Patient\" alias Patient as target\n\n"
          "group SlipToPatient(source src : Slip, target tgt : Patient) {\n  src.sex as s -> tgt.gender = s \"sex\";\n}\n"))
  (define tgz (build-path dir "slip.tgz"))
  ;; packed by a process of its own: compiling the guide here would register its model in this one,
  ;; where a server finds it only in the package
  (check-true (parameterize ([current-output-port (open-output-nowhere)])
                (system* (find-executable-path "raco") "fsh" (path->string guide) "--pack" (path->string tgz))))
  (define store (open-fhir-store (build-path dir "slip.db")))
  (define srv (make-ig-server store tgz #:url "https://example.org/fhir" #:capability "held"))
  (define-values (loaded problems) (load-ig-examples! srv))
  (check-equal? problems (list))
  (define (ask body)
    (define r (answer (ig-server-app srv) "POST" "/StructureMap/$transform"
                      '(("host" . "example.org") ("content-type" . "application/fhir+json")) (jsexpr->string body)))
    (values (response-status r) (bytes->jsexpr (response-body r))))
  (define (asked slip)
    (hasheq 'resourceType "Parameters"
            'parameter (list (hasheq 'name "source" 'valueUri "http://example.org/slip/StructureMap/SlipToPatient")
                             (hasheq 'name "content" 'resource slip))))

  (define-values (status patient) (ask (asked (hasheq 'resourceType "IntakeSlip" 'sex "female"))))
  (check-equal? (list status (hash-ref patient 'resourceType #f) (hash-ref patient 'gender #f)) '(200 "Patient" "female"))
  (define-values (refused why) (ask (asked (hasheq 'resourceType "IntakeSlp" 'sex "female"))))
  (check-equal? refused 400)
  (check-regexp-match #rx"IntakeSlp" (jsexpr->string why))
  (close-fhir-store store)
  (delete-directory/files dir))
