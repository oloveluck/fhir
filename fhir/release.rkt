#lang racket/base

;;; release.rkt — the FHIR releases this toolkit reads, as ONE table.
;;;
;;; A FHIR version reaches the toolkit by many routes: a command line's `--fhir-version`, a
;;; workspace's or a guide's `fhirVersion`, a package's `fhirVersions`, a Python context, a `uses`
;;; line. Each route needs the same facts about it: which release it is, the module whose loading
;;; registers that release's types, the release's core package, and the version that package
;;; states. Those were worked out in a dozen places, each with its own pattern and its own list of
;;; what it accepts — so one command took `6.0.0` and refused `6.0.0-ballot4`, another the
;;; reverse, and a route could lack a release the others had. They are a row of `releases` now,
;;; and a route asks `release-of`.
;;;
;;; Adding a release (its types generated under fhir/<name>/, its core package in fhir-spec) is a
;;; row here. What is NOT here: R4B (4.3.0) has no types of its own and is read as R4, which it
;;; differs from in a few resources; STU3 and DSTU2 are not read at all.

(require racket/contract racket/list racket/string
         (only-in "model/registry.rkt" type-spec-of fhir-spec-url)
         (only-in "spec-package.rkt" spec-package-path))

(provide
 (struct-out release)
 (contract-out
  ;; the releases, oldest first
  [releases (listof release?)]
  ;; release-of : string -> Release | #f   the release a text names: a version ("4.0.1", "4.0",
  ;; "6.0.0", "6.0.0-ballot4"; any 4.x is R4) or a release's name in either case ("R5", "r5")
  [release-of (-> string? (or/c release? #f))]
  ;; release-named : string -> Release   as release-of; a text that names none is a user error
  ;; that lists the versions there are
  [release-named (->* (string?) (#:who symbol?) release?)]
  ;; release-core-package : Release -> path | #f   the release's core package, when it is installed
  [release-core-package (-> release? (or/c path? #f))]
  ;; load-release-types! : Release -> void   the release's types registered in this process (a
  ;; process holds one release's: fhir/model/registry)
  [load-release-types! (-> release? void?)]
  ;; release-in-force : -> Release | #f   the release whose types this process reads by now
  [release-in-force (-> (or/c release? #f))]
  ;; the versions a `--fhir-version` takes, as a usage line writes them: "4.0.1|5.0.0|6.0.0-ballot4"
  [fhir-version-choices string?]
  ;; … and as a sentence lists them: "4.0.1, 5.0.0 or 6.0.0-ballot4"
  [fhir-version-list string?]))

;; A Release is (release name version types core label)
;;   name    : string   "R4" | "R5" | "R6"
;;   version : string   the version its core package states ("6.0.0-ballot4": R6 is a ballot)
;;   types   : symbol   the module whose loading registers the release's types
;;   core    : string   the core package's file name (found through fhir/spec-package)
;;   label   : string   how a message names it: "FHIR R4 (4.0.1)"
(struct release (name version types core label) #:transparent)

(define releases
  (list (release "R4" "4.0.1" 'fhir/r4/schemas "hl7.fhir.r4.core.tgz" "FHIR R4 (4.0.1)")
        (release "R5" "5.0.0" 'fhir/r5/schemas "hl7.fhir.r5.core.tgz" "FHIR R5 (5.0.0)")
        (release "R6" "6.0.0-ballot4" 'fhir/r6/types "hl7.fhir.r6.core.tgz" "FHIR R6 (6.0.0-ballot4)")))

;; major : Release -> string   "4" for R4: the first number of every version of the release
(define (major r) (substring (release-name r) 1))

(define (release-of text)
  (define t (string-trim text))
  (for/first ([r (in-list releases)]
              #:when (or (string-ci=? t (release-name r))
                         (string=? t (major r))
                         (string-prefix? t (string-append (major r) "."))))
    r))

(define fhir-version-choices (string-join (map release-version releases) "|"))
(define fhir-version-list
  (let ([vs (map release-version releases)])
    (string-append (string-join (drop-right vs 1) ", ") " or " (last vs))))

(define (release-named text #:who [who 'fhir])
  (or (release-of text)
      (raise-user-error who "FHIR version ~a is not one this toolkit reads (~a)" text fhir-version-list)))

(define (release-core-package r) (spec-package-path (release-core r) #:optional? #t))

(define (load-release-types! r) (void (dynamic-require (release-types r) #f)))

;; A released version's types name their specification by its release (…/fhir/R4/patient.html);
;; a ballot's name the build (build.fhir.org), which no release does: the newest release here.
(define (release-in-force)
  (define spec (type-spec-of 'Patient))
  (define url (and spec (fhir-spec-url spec)))
  (cond [(not url) #f]
        [(regexp-match #rx"/fhir/(R[0-9]+)/" url) => (lambda (m) (release-of (cadr m)))]
        [(regexp-match? #rx"^https?://build[.]fhir[.]org/" url) (last releases)]
        [else #f]))

(module+ test
  (require rackunit)
  (define (name-of text) (let ([r (release-of text)]) (and r (release-name r))))
  ;; versions: the one a core package states, a shorter one, a later patch, a ballot
  (check-equal? (map name-of '("4.0.1" "4.0" "4" "4.3.0" "5.0.0" "5.0" "6.0.0" "6.0.0-ballot4" "6.0.0-ballot3"))
                '("R4" "R4" "R4" "R4" "R5" "R5" "R6" "R6" "R6"))
  ;; names, either case, spaces around
  (check-equal? (map name-of '("R4" "r4" "R5" "r6" " R6 ")) '("R4" "R4" "R5" "R6" "R6"))
  ;; what is not read
  (check-equal? (map name-of '("3.0.2" "1.0.2" "R3" "40.1" "" "fhir" "R4B")) '(#f #f #f #f #f #f #f))
  (check-equal? (map release-version releases) '("4.0.1" "5.0.0" "6.0.0-ballot4"))
  (check-equal? fhir-version-choices "4.0.1|5.0.0|6.0.0-ballot4")
  (check-equal? fhir-version-list "4.0.1, 5.0.0 or 6.0.0-ballot4")
  (check-exn #rx"FHIR version 3.0.2 is not one this toolkit reads \\(4.0.1, 5.0.0 or 6.0.0-ballot4\\)"
             (lambda () (release-named "3.0.2")))
  (check-equal? (release-name (release-named "6.0.0")) "R6")
  ;; each release's core package is the one that states its version (where fhir-spec is installed)
  (for ([r (in-list releases)])
    (define core (release-core-package r))
    (when core
      (check-regexp-match (regexp (regexp-quote (release-core r))) (path->string core))))
  ;; a process that has loaded a release's types reads by that release
  (check-false (release-in-force) "no types are loaded by this module itself")
  (load-release-types! (release-of "R4"))
  (check-equal? (release-name (release-in-force)) "R4"))
