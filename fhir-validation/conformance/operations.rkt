#lang racket/base

;;; conformance/operations.rkt — Resource/$validate as an operation value (fhir/operation).
;;;
;;;   ($validate resource)                         against its base type and its meta.profile
;;;   ($validate resource #:profile canonical)     … and that profile (an OperationOutcome either way)
;;;   (ensure-valid resource [#:profile canonical]) the resource itself when valid, else
;;;                                                exn:fail:operation carrying the outcome — a
;;;                                                pipeline step: (~> r … (ensure-valid) …)
;;; Profiles resolve through the current data source (fhir/data-source) and `current-sd-packages`;
;;; a StructureDefinition in the data source that the resource claims in meta.profile is applied too.
;;; Required bindings are checked against the value sets of the data source and the packages (the
;;; terminology service); a value set nothing can expand stays undecided (fail-open).

(require racket/list racket/string
         (only-in fhir/r5/operations validate-definition)
         fhir/operation fhir/data-source
         (only-in fhir/sd/operations resolve-structure-definition)
         (only-in fhir/sd/sd-index current-sd-packages sd-context)
         (only-in fhir/release releases release-of release-in-force release-name release-version release-core)
         (only-in fhir/registry registered-resources)
         (only-in fhir/serialize/read-json strip-jnum)
         (only-in fhir/conformance/validate validate-issues issue-severity issue-code issue-path issue-msg issue-location)
         (only-in fhir/terminology/operations current-terminology-resolver))

(provide $validate ensure-valid)

;; issues->outcome : (listof issue) -> OperationOutcome
(define (issues->outcome issues)
  (hasheq 'resourceType "OperationOutcome"
          'issue (if (null? issues)
                     (list (hasheq 'severity "information" 'code "informational"
                                  ;; which FHIR it was held to (an R6 server's "All OK" for data written as R4)
                                  'diagnostics (let ([v (validated-in)]) (if v (format "All OK (FHIR ~a)" v) "All OK"))))
                     ;; the expression is where the issue is in the instance, else in the definition
                     (for/list ([i (in-list issues)])
                       (define where (or (issue-location i) (issue-path i)))
                       (define base (hasheq 'severity (issue-severity i) 'code (issue-code i) 'diagnostics (issue-msg i)))
                       (if where (hash-set base 'expression (list where)) base)))))

(define $validate
  (make-operation
   validate-definition #:subject "resource"
   (lambda (in _)
     (define r (or (input in "resource") (operation-error "required" "$validate needs a resource")))
     (define profile
       (let ([u (input in "profile")])
         (and u (or (resolve-structure-definition u)
                    (operation-error "not-found" "$validate: profile ~a is not in the data source or the packages" u)))))
     ;; the data source's and the registered modules' own profiles that the resource claims (the
     ;; packages' resolve by themselves)
     (define claimed
       (let ([urls (let ([m (hash-ref r 'meta #f)]) (if (hash? m) (hash-ref m 'profile '()) '()))])
         ;; (a resource that claims nothing asks nothing of the data source and the registry)
         (if (pair? urls)
             (filter (lambda (sd) (member (hash-ref sd 'url #f) urls))
                     (append ((data-source-all (current-data-source)) "StructureDefinition")
                             (registered-resources "StructureDefinition")))
             '())))
     (issues->outcome (validate-issues (strip-jnum r) #:profiles (remove-duplicates (append (if profile (list profile) '()) claimed))
                                       ;; the resolver itself: asked as JSON, so a required code is
                                       ;; checked whether or not the caller loaded a FHIR version
                                       #:terminology (current-terminology-resolver))))))

;; ensure-valid : resource [#:profile canonical] -> resource   or exn:fail:operation with the outcome
(define (ensure-valid r #:profile [profile #f])
  (define oo (if profile ($validate r #:profile profile) ($validate r)))
  (if (outcome-errors? oo)
      ;; every error, one per line: a resource missing two required elements says both
      (raise (exn:fail:operation
              (format "invalid ~a~a:~a" (hash-ref r 'resourceType "resource") (against-what r profile)
                      (apply string-append
                             (for/list ([i (in-list (hash-ref oo 'issue))] #:when (member (hash-ref i 'severity) '("error" "fatal")))
                               (format "\n  ~a ~a" (car (hash-ref i 'expression '(""))) (hash-ref i 'diagnostics "")))))
              (current-continuation-marks) oo))
      r))

;; against-what : resource profile -> string   which profiles held it: the one asked for, the claimed
(define (against-what r profile)
  (define asked (cond [(string? profile) (list profile)]
                      [(hash? profile) (list (hash-ref profile 'url (hash-ref profile 'id "a profile")))]
                      [else '()]))
  (define claimed (let* ([m (hash-ref r 'meta #f)] [p (and (hash? m) (hash-ref m 'profile '()))]) (if (list? p) p '())))
  (define all (remove-duplicates (append asked claimed)))
  (string-append (if (null? all) "" (format " against ~a" (string-join all ", ")))
                 (let ([v (validated-in)]) (if v (format " (FHIR ~a)" v) ""))))

;; validated-in : -> string|#f   the FHIR version of the core package validation reads, as a message
;; says it ("R4 (4.0.1)"): the last core package of the packages in context — those the caller set,
;; else the default, which is the core of the release whose types the program loaded (sd-index)
(define (validated-in)
  (define pkgs (or (current-sd-packages) (sd-context)))
  ;; the same list is asked about for every resource validated: found by identity first
  (define kept (hash-ref versions-of-lists pkgs #f))
  (cond [kept (unbox kept)]
        [else (define v (hash-ref! versions-read pkgs (lambda () (version-read pkgs))))
              (hash-set! versions-of-lists pkgs (box v))
              v]))
(define versions-of-lists (make-weak-hasheq))     ; the package list itself -> (box answer)
(define versions-read (make-weak-hash))           ; package list -> what validated-in answers for it
;; version-read : (listof path-string) -> string|#f   the release whose core package is the last
;; core package named (fhir/release's table); with no package at all, the release in force, else R5
(define (version-read pkgs)
  (define (core-of p)
    (define name (if (path? p) (path->string p) p))
    (for/first ([r (in-list releases)] #:when (regexp-match? (regexp-quote (release-core r)) name)) r))
  (define r (or (for/last ([p (in-list pkgs)] #:when (core-of p)) (core-of p))
                (and (null? pkgs) (or (release-in-force) (release-of "R5")))))
  (and r (format "~a (~a)" (release-name r) (release-version r))))

(register-operation! $validate)

(module+ test
  (require rackunit (only-in fhir/r5/schemas))
  (define ok (hasheq 'resourceType "Patient" 'gender "male"))
  (define bad (hasheq 'resourceType "Patient" 'gender "male" 'nmae "x"))
  (check-false (outcome-errors? ($validate ok)))
  ;; a clean result says which FHIR it was held to (a server's "All OK" did not)
  (check-equal? (hash-ref (car (hash-ref ($validate ok) 'issue)) 'diagnostics) "All OK (FHIR R5 (5.0.0))")
  (check-true (outcome-errors? ($validate bad)))
  (check-equal? (ensure-valid ok) ok)
  (check-exn #rx"invalid Patient [(]FHIR R5 [(]5.0.0[)][)]:\n  Patient.nmae" (lambda () (ensure-valid bad)))
  (check-exn #rx"nmae.*\n  .*birthDate" (lambda () (ensure-valid (hash-set bad 'birthDate "1965-13-45"))))
  (check-equal? (~> ok (ensure-valid) ($validate) (outcome-errors?)) #f)
  ;; a profile from the data source, by reference
  (define sd (hasheq 'resourceType "StructureDefinition" 'url "http://example.org/StructureDefinition/named"
                     'type "Patient" 'derivation "constraint" 'kind "resource" 'abstract #f
                     'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"
                     'differential (hasheq 'element (list (hasheq 'id "Patient" 'path "Patient")
                                                          (hasheq 'id "Patient.name" 'path "Patient.name" 'min 1)))))
  (parameterize ([current-data-source (resources->data-source (list sd))])
    (check-true (outcome-errors? (apply-operation "$validate" ok #:profile "http://example.org/StructureDefinition/named")))
    (check-false (outcome-errors? (apply-operation "Resource/$validate" (hash-set ok 'name (list (hasheq 'family "X")))
                                                   #:profile "http://example.org/StructureDefinition/named")))
    ;; the error names the profile it broke
    (check-exn #rx"^invalid Patient against http://example.org/StructureDefinition/named [(]FHIR R5 [(]5.0.0[)][)]:\n  Patient.name"
               (lambda () (ensure-valid ok #:profile "http://example.org/StructureDefinition/named")))))
