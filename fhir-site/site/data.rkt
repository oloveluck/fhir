#lang racket/base
;;; data.rkt — the guide's definitions as the site's data (`_data/*.json`) the IG Publisher writes
;;; from its own Java, read off the guide's resources:
;;;   canonicals             _data/canonicals.json
;;;   structure-definitions  _data/structuredefinitions.json
;;; Pure over JSON: the caller reads the guide's resources and the packages it builds on.
;;;
;;; Data:
;;;   A Resource is a FHIR resource as a jsexpr (the guide's own: what its sources compile to).
;;;   An IG is the guide's ImplementationGuide, a Resource.
;;;   A Base is (base name version path): a definition another one is built on, as a page of the
;;;   site links to it — its name, its version, and its web address (a page of the guide, or the
;;;   page of the package that publishes it).
;;;   A Known is (url -> Base | #f): the definitions a site can link to.

(require racket/contract racket/list racket/string racket/match racket/date
         fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:structuredefinition-fmm ext:obligation))

(provide (struct-out base)
         (contract-out
          [canonicals (-> (listof hash?) hash? (listof hash?))]
          [with-guide-defaults (-> hash? hash? hash?)]
          [package-paths (-> hash? hash? hash?)]
          [known-definitions (->* ((listof hash?) hash?)
                                  (#:packages (listof (cons/c hash? hash?))
                                   #:definition (-> string? (or/c hash? #f)))
                                  (-> string? (or/c base? #f)))]
          [structure-definitions (->* ((listof hash?) hash? (-> string? (or/c base? #f)))
                                      (#:languages (listof string?) #:generated string?)
                                      hash?)]
          [java-date (-> string? string?)]))

(struct base (name version path) #:transparent)

(define (str r k) (let ([v (hash-ref r k #f)]) (and (string? v) v)))

;; ---------------------------------------------------------------------------------------------
;; what the IG Publisher fills in

;; with-guide-defaults : Resource IG -> Resource   a definition of the guide as the publisher holds
;; it: the guide's version, whatever it stated (a guide's definitions are published at the guide's
;; version), and the guide's publisher where it states none
(define (with-guide-defaults r ig)
  (let* ([r (if (str ig 'version) (hash-set r 'version (hash-ref ig 'version)) r)]
         [r (if (or (hash-has-key? r 'publisher) (not (str ig 'publisher))) r (hash-set r 'publisher (hash-ref ig 'publisher)))])
    r))

;; ---------------------------------------------------------------------------------------------
;; canonicals.json

;; canonicals : (listof Resource) IG -> (listof json)   each resource with a url: its id, type,
;; url, version (the guide's) and name, by type then id
(define (canonicals resources ig)
  (define rows
    (for/list ([r0 (in-list resources)] #:when (str r0 'url) [r (in-value (with-guide-defaults r0 ig))])
      (hasheq 'id (hash-ref r 'id) 'type (hash-ref r 'resourceType) 'url (hash-ref r 'url)
              'version (hash-ref r 'version 'null) 'name (hash-ref r 'name 'null))))
  (sort rows (lambda (a b)
               (define ta (hash-ref a 'type)) (define tb (hash-ref b 'type))
               (or (string<? ta tb) (and (string=? ta tb) (string<? (hash-ref a 'id) (hash-ref b 'id)))))))

;; ---------------------------------------------------------------------------------------------
;; where definitions are on the web

;; package-paths : json json -> (hash url -> web address)   a package's definitions at their pages:
;; its spec.internals' paths under the package's own web address (package.json's url)
(define (package-paths manifest internals)
  (define web (let ([u (or (str manifest 'url) (str internals 'webUrl) "")])
                (if (or (string=? u "") (string-suffix? u "/")) u (string-append u "/"))))
  (for/hash ([(u p) (in-hash (hash-ref internals 'paths (hasheq)))])
    (values (symbol->string u) (string-append web p))))

;; R4 defines no StructureDefinition for Base, the type a logical model is built on when it names no
;; other; the IG Publisher makes one, at the place the core package's own web address gives the
;; type's definition
(define base-url "http://hl7.org/fhir/StructureDefinition/Base")
(define base-page "types.html#Base")

;; known-definitions : (listof Resource) IG #:packages #:definition -> Known
;; the guide's own definitions, at their pages here (the guide's version where they state none);
;; then a package's, at its page there, named and versioned as the package's definition says
;; (#:definition finds it); then FHIR's Base, as the IG Publisher makes it for R4
(define (known-definitions resources ig
                           #:packages [packages '()]
                           #:definition [definition (lambda (u) #f)])
  (define own
    (for/hash ([r (in-list resources)] #:when (str r 'url))
      (define r* (with-guide-defaults r ig))
      (values (hash-ref r 'url)
              (base (hash-ref r 'name (hash-ref r 'id)) (hash-ref r* 'version 'null)
                    (format "~a-~a.html" (hash-ref r 'resourceType) (hash-ref r 'id))))))
  (define paths (for/fold ([h (hash)]) ([p (in-list packages)]) (hash-union h (package-paths (car p) (cdr p)))))
  (define core-web
    (for/or ([p (in-list packages)])
      (and (equal? (hash-ref (car p) 'canonical #f) "http://hl7.org/fhir") (str (cdr p) 'webUrl))))
  (define fhir-version (let ([vs (hash-ref ig 'fhirVersion '())]) (if (pair? vs) (car vs) vs)))
  (lambda (u)
    (define url (car (string-split u "|")))
    (cond
      [(hash-ref own url #f)]
      [(hash-ref paths url #f)
       => (lambda (path)
            (define d (definition url))
            (base (or (and d (str d 'name)) (last (string-split url "/")))
                  (or (and d (str d 'version)) 'null) path))]
      [(and (string=? url base-url) core-web (string? fhir-version))
       (base "Base" fhir-version (string-append core-web base-page))]
      [else #f])))

(define (hash-union a b) (for/fold ([a a]) ([(k v) (in-hash b)]) (if (hash-has-key? a k) a (hash-set a k v))))

;; ---------------------------------------------------------------------------------------------
;; structuredefinitions.json

;; structure-definitions : (listof Resource) IG Known #:languages #:generated -> json
;; each StructureDefinition of the guide by id (in id order, numbered), and every definition's
;; maturity (its own, else the guide's) under `maturities`. #:generated is the date the build
;; gives a definition that states none (the IG Publisher's: when it ran)
(define (structure-definitions resources ig known
                               #:languages [languages '("en")]
                               #:generated [generated ""])
  (define sds (sort (filter (lambda (r) (equal? (hash-ref r 'resourceType #f) "StructureDefinition")) resources)
                    string<? #:key (lambda (r) (hash-ref r 'id))))
  (define (per-language v) (for/hasheq ([l (in-list languages)]) (values (string->symbol l) v)))
  (define entries
    (for/list ([sd0 (in-list sds)] [i (in-naturals)])
      (define sd (with-guide-defaults sd0 ig))
      (define b (let ([u (str sd 'baseDefinition)]) (and u (known u))))
      (define title (hash-ref sd 'title (hash-ref sd 'name 'null)))
      (define copyright (hash-ref sd 'copyright 'null))
      (define publisher (hash-ref sd 'publisher 'null))
      (cons
       (string->symbol (hash-ref sd 'id))
       (hasheq 'index i
               'url (hash-ref sd 'url) 'name (hash-ref sd 'name 'null) 'title title
               'titlelang (per-language (hash-ref sd0 'title 'null))
               'uml #f 'adl #f
               'path (format "StructureDefinition-~a.html" (hash-ref sd 'id))
               'kind (hash-ref sd 'kind 'null) 'type (hash-ref sd 'type 'null)
               'base (if b (format "~a|~a" (car (string-split (hash-ref sd 'baseDefinition) "|")) (base-version b))
                         (hash-ref sd 'baseDefinition 'null))
               'basename (if b (base-name b) 'null) 'basepath (if b (base-path b) 'null)
               'status (hash-ref sd 'status 'null)
               'date (let ([d (str sd 'date)]) (if d (java-date d) generated))
               'abstract (hash-ref sd 'abstract #f) 'derivation (hash-ref sd 'derivation 'null)
               'publisher publisher 'publisherlang (per-language publisher)
               'copyright copyright 'copyrightlang (per-language copyright)
               'description (hash-ref sd 'description 'null) 'descriptionlang (per-language "")
               'obligations (holds-extension? sd ext:obligation)))))
  (for/fold ([h (hasheq 'maturities (maturities resources ig))]) ([e (in-list entries)])
    (hash-set h (car e) (cdr e))))

;; holds-extension? : json ExtensionDefinition -> boolean   an extension of that definition anywhere
(define (holds-extension? j def)
  (define url (extension-definition-url def))
  (let walk ([j j])
    (cond [(hash? j) (or (equal? (hash-ref j 'url #f) url)
                         (for/or ([v (in-hash-values j)]) (walk v)))]
          [(list? j) (ormap walk j)]
          [else #f])))

;; maturities : (listof Resource) IG -> json   "<Type>-<id>" -> the definition's maturity level as
;; text (its own structuredefinition-fmm, else the guide's), for each definition with a url
(define (maturities resources ig)
  (define (fmm r) (for/first ([v (in-list (extension-values r ext:structuredefinition-fmm))]) v))
  (define guide (fmm ig))
  (for*/hasheq ([r (in-list resources)] #:when (str r 'url)
                [m (in-value (or (fmm r) guide))] #:when m)
    (values (string->symbol (format "~a-~a" (hash-ref r 'resourceType) (hash-ref r 'id)))
            (format "~a" m))))

;; ---------------------------------------------------------------------------------------------
;; dates as Java writes them

(define days #("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat"))
(define months #("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))

;; java-date : string -> string   a FHIR date or dateTime as the IG Publisher writes it (Java's
;; Date.toString, in UTC): "Wed Jun 19 15:50:07 UTC 2024". A date with no time is its midnight.
(define (java-date s)
  (match (regexp-match #px"^(\\d{4})(?:-(\\d{2}))?(?:-(\\d{2}))?(?:T(\\d{2}):(\\d{2})(?::(\\d{2}))?(?:[.]\\d+)?(Z|[+-]\\d{2}:\\d{2})?)?$" s)
    [(list _ y mo d h mi se z)
     (define (n x dflt) (if x (string->number x) dflt))
     (define offset
       (match z
         [(or #f "Z") 0]
         [(pregexp #px"^([+-])(\\d{2}):(\\d{2})$" (list _ sign hh mm))
          (* (if (string=? sign "-") -1 1) (+ (* 3600 (string->number hh)) (* 60 (string->number mm))))]))
     (define secs (- (find-seconds (n se 0) (n mi 0) (n h 0) (n d 1) (n mo 1) (n y 0) #f) offset))
     (define t (seconds->date secs #f))
     (define (2d x) (if (< x 10) (format "0~a" x) (number->string x)))
     (format "~a ~a ~a ~a:~a:~a UTC ~a"
             (vector-ref days (date-week-day t)) (vector-ref months (sub1 (date-month t)))
             (2d (date-day t)) (2d (date-hour t)) (2d (date-minute t)) (2d (date-second t))
             (date-year t))]
    [_ s]))

(module+ test
  (require rackunit)
  (check-equal? (java-date "2024-06-19T10:50:07-05:00") "Wed Jun 19 15:50:07 UTC 2024")
  (check-equal? (java-date "2021-05-14T21:56:28-05:00") "Sat May 15 02:56:28 UTC 2021")
  (check-equal? (java-date "2020-01-02") "Thu Jan 02 00:00:00 UTC 2020")
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "g" 'url "http://x/ImplementationGuide/g"
                     'version "1.0" 'publisher "P" 'fhirVersion '("4.0.1")
                     'extension (list (hasheq 'url (extension-definition-url ext:structuredefinition-fmm)
                                              'valueInteger 2))))
  (define p1 (hasheq 'resourceType "StructureDefinition" 'id "p1" 'url "http://x/StructureDefinition/p1"
                     'name "P1" 'kind "resource" 'type "Patient" 'derivation "constraint" 'status "active"
                     'baseDefinition "http://hl7.org/fhir/StructureDefinition/Patient"))
  (define lm (hasheq 'resourceType "StructureDefinition" 'id "LM" 'url "http://x/StructureDefinition/LM"
                     'name "LM" 'title "A model" 'kind "logical" 'type "http://x/StructureDefinition/LM"
                     'derivation "specialization" 'baseDefinition base-url))
  (define known
    (known-definitions (list ig p1 lm) ig
                       #:packages (list (cons (hasheq 'url "http://hl7.org/fhir/R4" 'canonical "http://hl7.org/fhir")
                                              (hasheq 'webUrl "http://build.fhir.org/"
                                                      'paths (hasheq (string->symbol "http://hl7.org/fhir/StructureDefinition/Patient")
                                                                     "patient.html"))))
                       #:definition (lambda (u) (hasheq 'name "Patient" 'version "4.0.1"))))
  (check-equal? (known "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1")
                (base "Patient" "4.0.1" "http://hl7.org/fhir/R4/patient.html"))
  (check-equal? (known base-url) (base "Base" "4.0.1" "http://build.fhir.org/types.html#Base"))
  (check-equal? (known "http://x/StructureDefinition/p1") (base "P1" "1.0" "StructureDefinition-p1.html"))
  (define sds (structure-definitions (list ig p1 lm) ig known #:generated "now"))
  (check-equal? (hash-ref sds 'maturities) (hasheq 'ImplementationGuide-g "2" 'StructureDefinition-p1 "2"
                                                   'StructureDefinition-LM "2"))
  (define e (hash-ref sds 'p1))
  (check-equal? (hash-ref (hash-ref sds 'LM) 'index) 0)
  (check-equal? (hash-ref e 'base) "http://hl7.org/fhir/StructureDefinition/Patient|4.0.1")
  (check-equal? (hash-ref e 'title) "P1")
  (check-equal? (hash-ref e 'titlelang) (hasheq 'en 'null))
  (check-equal? (hash-ref e 'publisher) "P")
  (check-equal? (hash-ref e 'date) "now")
  (check-equal? (map (lambda (r) (hash-ref r 'id)) (canonicals (list p1 ig lm) ig))
                '("g" "LM" "p1")))
