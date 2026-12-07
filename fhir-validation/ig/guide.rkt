#lang racket/base

;;; guide.rkt — an implementation guide as the language it defines.
;;;
;;; A Guide is a published package (or a folder of FHIR Shorthand, compiled and packed for the
;;; occasion) with the packages it depends on. Its WORDS are its resource profiles, each by its id
;;; and by its name, and the resource types of its FHIR version; a word's Structure
;;; (fhir/sd/structure) is what a form of it may say. This module opens a guide, builds a form in
;;; its words into the resource it states (build.rkt), holds the resource to the guide's profiles
;;; with the validator, and writes a resource back as the form that states it (print.rkt).
;;;
;;; The law (`guide-form`): the form it answers for a resource, written as text and read and
;;; built again, is that resource.

(require racket/list racket/string racket/file racket/port
         (only-in fhir/package-set package-file find-package package-set package-fhir-version)
         (only-in fhir/package-store package-entries package-entry-kind package-entry-url package-entry-name package-entry-id entry-bytes)
         (only-in fhir/release release? release-of release-core-package release-name release-version load-release-types!)
         (only-in fhir/model/registry all-types type-schema-of)
         (only-in fhir/model/schema type-schema-parent)
         (only-in fhir/sd/sd-index current-sd-packages resolve-sd-raw)
         (only-in fhir/sd/structure structure-of)
         (only-in fhir/terminology/service packages->resolver expand/json)
         (only-in fhir/conformance/validate validate-issues issue-severity issue-code issue-path issue-msg issue-location)
         (only-in fhir/suggest did-you-mean)
         "build.rkt" "print.rkt")

(provide (struct-out guide) (struct-out finding)
         open-guide guide-words guide-profile-words guide-word-url guide-structure in-guide
         guide-build guide-check guide-findings guide-resource
         guide-form guide-form/how guide-form-text guide-word-of
         (struct-out exn:fail:guide))

;; ---- data -------------------------------------------------------------------------------------------
;; A Guide is (guide spec name version file packages release profiles sources structures):
;;   spec      the text that named it
;;   name, version   the package's
;;   file      the package's archive
;;   packages  the packages a resource of it is validated in: the guide, what it depends on, the core
;;   release   its FHIR release (fhir/release)
;;   profiles  (hash word-symbol url): each resource profile by its id and by its name
;;   sources   the files it was read from (a build's dependencies)
;;   structures  a table kept per word, filled when a word is first used
(struct guide (spec name version file packages release profiles sources structures))

;; A Finding is (finding severity message piece): what the guide's profiles say of a built
;; resource, with the piece of the form that wrote the value it is about (#f when none did).
(struct finding (severity message piece) #:transparent)

(struct exn:fail:guide exn:fail:user ())
(define (refuse fmt . args) (raise (exn:fail:guide (apply format fmt args) (current-continuation-marks))))

;; ---- opening ----------------------------------------------------------------------------------------
;; open-guide : string [#:relative-to dir] -> Guide
;; `spec`: a package's name (`hl7.fhir.us.core`: its newest version here), its name and version
;; (`hl7.fhir.us.core 6.1.0`), a package file (`./guide.tgz`), or a guide's folder (its FSH and
;; sushi-config.yaml). The same Guide for the same files, for as long as the process lives.
(define opened (make-hash))
(define (open-guide spec #:relative-to [dir #f])
  (define words (string-split spec))
  (define (here p) (if dir (path->complete-path p dir) (path->complete-path p)))
  (define-values (file sources)
    (cond [(null? words) (refuse "no guide is named: write a package's name (hl7.fhir.us.core), its name and version, a package file or a guide's folder")]
          [(and (null? (cdr words)) (directory-exists? (here (car words)))) (packed-folder (here (car words)))]
          [(and (null? (cdr words)) (file-exists? (here (car words)))) (values (here (car words)) (list (here (car words))))]
          [(null? (cdr words))
           (define f (or (package-file (car words))
                         (refuse "no package `~a` is installed (raco fhir fetch ~a gets one), and no file or folder of that name is here" (car words) (car words))))
           (values f (list f))]
          [(null? (cddr words))
           (define f (or (find-package (car words) (cadr words))
                         (refuse "no package `~a` of version ~a is installed (raco fhir fetch ~a ~a gets it)" (car words) (cadr words) (car words) (cadr words))))
           (values f (list f))]
          [else (refuse "a guide is named by a package's name, its name and version, a package file or a folder; got `~a`" spec)]))
  (define key (list (path->string file) (file-or-directory-modify-seconds file)))
  (hash-ref! opened key (lambda () (read-guide spec file sources))))

;; packed-folder : path -> (values path (listof path))   a guide's folder compiled and packed (the
;; fsh package, loaded when a folder is given), once per state of its files
(define packed (make-hash))
(define (packed-folder dir)
  (define files (sort (for/list ([f (in-directory dir)] #:when (regexp-match? #rx"[.](fsh|yaml|map)$" (path->string f))) f) string<? #:key path->string))
  (define key (cons (path->string dir) (for/list ([f (in-list files)]) (cons (path->string f) (file-or-directory-modify-seconds f)))))
  (values
   (hash-ref! packed key
              (lambda ()
                (define (fsh name)
                  (with-handlers ([exn:fail:filesystem? (lambda (_) (refuse "a guide's folder is compiled by the fsh package, which is not installed"))])
                    (dynamic-require 'fsh/project name)))
                (define p ((fsh 'compile-project) dir))
                (define errors (filter (lambda (d) (eq? ((dynamic-require 'fhir/diagnostic 'diagnostic-severity) d) 'error)) ((fsh 'project-diagnostics) p)))
                (unless (null? errors)
                  (refuse "the guide in ~a does not compile:~a" dir
                          (apply string-append
                                 (for/list ([d (in-list errors)])
                                   (string-append "\n  " ((dynamic-require 'fhir/diagnostic 'diagnostic->string) d))))))
                (unless ((fsh 'project-config) p)
                  (refuse "~a has no sushi-config.yaml (the guide's id, canonical and FHIR version)" dir))
                (define packed-file ((fsh 'pack-project!) p (make-temporary-file "guide-~a.tgz")))
                ;; the package is this process's: gone with it
                (plumber-add-flush! (current-plumber)
                                    (lambda (_) (with-handlers ([exn:fail? void]) (delete-file packed-file))))
                packed-file))
   files))

;; read-guide : string path (listof path) -> Guide
(define (read-guide spec file sources)
  (define version (package-fhir-version file))
  (define release (or (and version (release-of version))
                      (refuse "the package ~a states no FHIR version this toolkit reads" file)))
  (define core (release-core-package release))
  (define packages (remove-duplicates (append (package-set file) (if core (list core) '()))))
  (define-values (name pkg-version) (package-name+version file))
  (guide spec name pkg-version file packages release (profile-words file) sources (make-hasheq)))

;; package-name+version : path -> (values string string)
(define (package-name+version file)
  (define manifest ((dynamic-require 'fhir/package-set 'package-manifest) file))
  (values (if manifest (hash-ref manifest 'name "") "") (if manifest (hash-ref manifest 'version "") "")))

;; profile-words : path -> (hash symbol url)   the package's resource profiles (a constraint on a
;; resource, not abstract), each by its id and by its name. Decided from each definition's bytes:
;; `kind` and `derivation` are keys of a StructureDefinition alone.
(define (profile-words file)
  (for/fold ([words (hasheq)]) ([e (in-list (package-entries file))]
                                #:when (equal? (package-entry-kind e) "StructureDefinition"))
    (define bytes (entry-bytes e))
    (define url (package-entry-url e))
    (cond [(and url
                (regexp-match? #rx#"\"kind\"[ \t\r\n]*:[ \t\r\n]*\"resource\"" bytes)
                (regexp-match? #rx#"\"derivation\"[ \t\r\n]*:[ \t\r\n]*\"constraint\"" bytes)
                (not (regexp-match? #rx#"\"abstract\"[ \t\r\n]*:[ \t\r\n]*true" bytes)))
           (for/fold ([words words]) ([w (in-list (list (package-entry-id e) (package-entry-name e)))]
                                      #:when (and w (regexp-match? #px"^[A-Za-z][A-Za-z0-9_.-]*$" w)))
             (hash-set words (string->symbol w) url))]
          [else words])))

;; ---- words ------------------------------------------------------------------------------------------
;; in-guide : Guide (-> a) -> a   the thunk with the guide's FHIR version's types loaded and its
;; packages as the definitions in context
(define (in-guide g thunk)
  (load-release-types! (guide-release g))
  (parameterize ([current-sd-packages (guide-packages g)]) (thunk)))

;; resource-types : Guide -> (listof symbol)   the resource types of the guide's FHIR version
(define type-lists (make-hasheq))
(define (resource-types g)
  (hash-ref! type-lists (guide-release g)
             (lambda ()
               (load-release-types! (guide-release g))
               (define (resource? t)
                 (let loop ([t t])
                   (define schema (type-schema-of t))
                   (define parent (and schema (type-schema-parent schema)))
                   (cond [(memq parent '(Resource DomainResource)) #t] [parent (loop parent)] [else #f])))
               (sort (filter resource? (all-types)) symbol<?))))

;; guide-profile-words : Guide -> (listof symbol)   the guide's own words, in name order
(define (guide-profile-words g) (sort (hash-keys (guide-profiles g)) symbol<?))

;; guide-words : Guide -> (listof symbol)   every word a form may begin with
(define (guide-words g) (append (guide-profile-words g) (resource-types g)))

;; guide-word-url : Guide symbol -> canonical | #f   the definition a word names
(define (guide-word-url g word)
  (or (hash-ref (guide-profiles g) word #f)
      (and (memq word (resource-types g)) (format "http://hl7.org/fhir/StructureDefinition/~a" word))))

;; guide-structure : Guide symbol -> Structure | #f   what a form of the word may say (#f: no word)
(define (guide-structure g word)
  (define url (guide-word-url g word))
  (and url
       (hash-ref! (guide-structures g) word
                  (lambda ()
                    (in-guide g
                      (lambda ()
                        (define sd (or (resolve-sd-raw url) (refuse "the guide ~a names ~a, which nothing in its packages defines" (guide-spec g) url)))
                        (structure-of sd #:codes (codes-in g) #:resolve resolve-sd-raw)))))))

;; codes-in : Guide -> (url -> (listof Coding) | #f)   a value set's codes when the guide's
;; packages list them all
(define (codes-in g)
  (define resolver (packages->resolver (guide-packages g)))
  (lambda (url)
    (with-handlers ([exn:fail? (lambda (_) #f)])
      (define expansion (hash-ref (expand/json resolver url) 'expansion #f))
      (define unclosed?
        (and (hash? expansion)
             (for/or ([x (in-list (hash-ref expansion 'extension '()))]) (regexp-match? #rx"valueset-unclosed$" (hash-ref x 'url "")))))
      (and (hash? expansion) (not unclosed?)
           (let loop ([contains (hash-ref expansion 'contains '())])
             (append* (for/list ([c (in-list contains)])
                        (append (if (and (hash-ref c 'code #f) (not (hash-ref c 'abstract #f)))
                                    (list (for/hasheq ([k '(system code display)] #:when (hash-ref c k #f)) (values k (hash-ref c k))))
                                    '())
                                (loop (hash-ref c 'contains '()))))))))))

;; no-word : Guide symbol -> string   what to say of a word the guide lacks
(define (no-word g word)
  (format "`~a` is no profile of ~a and no resource type of FHIR ~a~a" word (guide-name g) (release-name (guide-release g))
          (did-you-mean (symbol->string word) (map symbol->string (guide-words g)))))

;; ---- building and checking --------------------------------------------------------------------------
;; head-of : Form -> symbol | #f
(define (head-of form)
  (define ps (if (syntax? form) (syntax->list form) (and (list? form) form)))
  (define h (and ps (pair? ps) (if (syntax? (car ps)) (syntax-e (car ps)) (car ps))))
  (and (symbol? h) h))

;; guide-build : Guide Form [#:escape (Item -> any)] -> Built   the form built by the guide's words
;; for its head; a form whose head is no word is a Built with that problem and no resource
(define (guide-build g form #:escape [escape (lambda (_) hole)])
  (define word (head-of form))
  (define s (and word (guide-structure g word)))
  (cond [s (build-form s form #:escape escape #:nested (lambda (w) (guide-structure g w)))]
        [else (built #f (list (problem form (if word (no-word g word) "a form begins with a profile of the guide or a resource type"))) (make-hash))]))

;; guide-check : Guide Form object -> (listof Finding)   what the guide's profiles say of the
;; resource a form built: the validator's issues, each with the piece of the form that wrote the
;; value it is about. The resource is held to its type, the profiles it claims, and the profile
;; its word names.
(define (guide-check g form b)
  (define json (built-json b))
  (define word (head-of form))
  (define url (guide-word-url g word))
  (in-guide g
    (lambda ()
      (define profile (and url (hash-ref (guide-profiles g) word #f) (resolve-sd-raw url)))
      (for/list ([i (in-list (validate-issues json #:profiles (if profile (list profile) '())))])
        (define where (or (issue-location i) (issue-path i)))
        (finding (issue-severity i)
                 (string-append (if where (string-append where ": ") "") (issue-msg i))
                 (and where (piece-at (built-places b) where)))))))

;; piece-at : places place -> piece | #f   the piece that wrote the value at a place, else the
;; nearest piece that holds it
(define (piece-at places where)
  (let loop ([w where])
    (cond [(hash-ref places w #f)]
          [(regexp-match #px"^(.*)(\\[[0-9]+\\]|[.][^.\\[]+)$" w) => (lambda (m) (loop (cadr m)))]
          [else #f])))

;; guide-findings : Guide Form [#:escape] -> (values object | #f (listof Finding))   the form
;; built and held to the guide: its own problems as errors (and then nothing is validated), else
;; the validator's findings
(define (guide-findings g form #:escape [escape (lambda (_) hole)])
  (define b (guide-build g form #:escape escape))
  (cond [(pair? (built-problems b))
         (values #f (for/list ([p (in-list (built-problems b))]) (finding "error" (problem-message p) (problem-piece p))))]
        [else (values (built-json b) (guide-check g form b))]))

;; guide-resource : Guide Form [#:escape] -> object   the resource a form states, valid in the
;; guide, or exn:fail:guide naming every error
(define (guide-resource g form #:escape [escape (lambda (_) hole)] #:where [where #f])
  (define-values (json findings) (guide-findings g form #:escape escape))
  (define errors (filter (lambda (f) (member (finding-severity f) '("error" "fatal"))) findings))
  (cond [(pair? errors)
         (refuse "~a~a is not a valid ~a of ~a:~a" (if where (string-append where ": ") "") (if json "the resource" "the form")
                 (or (head-of form) "resource") (guide-name g)
                 (apply string-append (for/list ([f (in-list errors)]) (string-append "\n  " (finding-message f)))))]
        [else json]))

;; ---- writing a resource as its form -----------------------------------------------------------------
;; guide-word-of : Guide object -> symbol | #f   the word a resource is written with: the first
;; profile of the guide it claims, by id; else its type
(define (guide-word-of g json)
  (define claimed (let ([m (hash-ref json 'meta #f)]) (if (hash? m) (let ([p (hash-ref m 'profile '())]) (if (list? p) p '())) '())))
  (define by-url (for/hash ([(w u) (in-hash (guide-profiles g))] #:when (id-word? g w u)) (values u w)))
  (or (for/or ([u (in-list claimed)]) (and (string? u) (hash-ref by-url (car (string-split u "|")) #f)))
      (let ([t (hash-ref json 'resourceType #f)])
        (and (string? t) (memq (string->symbol t) (resource-types g)) (string->symbol t)))))

;; id-word? : Guide symbol url -> boolean   is the word the profile's id (its url's last step),
;; or its only word
(define (id-word? g w u)
  (or (equal? (symbol->string w) (last (string-split u "/")))
      (= 1 (for/sum ([(_ o) (in-hash (guide-profiles g))]) (if (equal? o u) 1 0)))))

;; guide-form/how : Guide object [word] -> (values Form | #f how)   the form that states the
;; resource, and how it is said: 'words (in the guide's words: slices by name, what a profile
;; settles left out), 'plain (every value by its element), 'type (by its resource type: it does
;; not claim what the word would), #f (the words cannot state it). The law holds for every
;; answer: written as text, read and built again, the form is the resource. `plain?`: not in
;; the guide's words (what a form costs without them).
(define (guide-form/how g json [word (guide-word-of g json)] #:plain? [plain? #f])
  (define s (and word (guide-structure g word)))
  (define (nested inner) (let ([w (guide-word-of g inner)]) (and w (let ([st (guide-structure g w)]) (and st (cons w st))))))
  (define (states? form)
    (and form
         (let ([b (guide-build g (read (open-input-string (form->text form))))])
           (and (null? (built-problems b)) (equal? (built-json b) json)))))
  (define (attempt st w plain?)
    (define form (and st (resource->form st json w #:nested nested #:plain? plain?)))
    (and (states? form) form))
  (define type (let ([t (hash-ref json 'resourceType #f)]) (and (string? t) (string->symbol t))))
  (cond [(not s) (values #f #f)]
        [(and (not plain?) (attempt s word #f)) => (lambda (form) (values form 'words))]
        [(attempt s word #t) => (lambda (form) (values form 'plain))]
        [(and type (not (eq? type word)) (attempt (guide-structure g type) type #f)) => (lambda (form) (values form 'type))]
        [else (values #f #f)]))

;; guide-form : Guide object [word] -> Form | #f
(define (guide-form g json [word (guide-word-of g json)])
  (define-values (form _how) (guide-form/how g json word))
  form)

;; guide-form-text : Guide object [word] -> string | #f
(define (guide-form-text g json [word (guide-word-of g json)])
  (define form (guide-form g json word))
  (and form (form->text form)))

;; ---- tests ------------------------------------------------------------------------------------------
(module+ test
  (require rackunit)
  (when (package-file "hl7.fhir.us.core")
    (define g (open-guide "hl7.fhir.us.core"))
    (check-eq? (open-guide "hl7.fhir.us.core") g "the same guide for the same package")
    (check-equal? (guide-name g) "hl7.fhir.us.core")
    ;; a profile by its id and by its name, a resource type, and nothing else
    (check-equal? (guide-word-url g 'us-core-patient) "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient")
    (check-equal? (guide-word-url g 'USCorePatientProfile) "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient")
    (check-equal? (guide-word-url g 'Organization) "http://hl7.org/fhir/StructureDefinition/Organization")
    (check-false (guide-word-url g 'us-core-pateint))
    (check-false (guide-word-url g 'HumanName) "a datatype is no word")
    (check-false (guide-word-url g 'us-core-race) "an extension is no word: it is a slice's name where a profile uses it")
    ;; a form built, held to the guide, and written back
    (define form '(us-core-blood-pressure
                   (status final)
                   (subject (reference "Patient/ann"))
                   (effectiveDateTime "2026-01-05")
                   (systolic (valueQuantity (value 120) (unit "mmHg")))
                   (diastolic (valueQuantity (value 80) (unit "mmHg")))))
    (define-values (json findings) (guide-findings g form))
    (check-equal? findings '())
    (check-equal? (hash-ref (car (hash-ref json 'category)) 'coding)
                  (list (hasheq 'system "http://terminology.hl7.org/CodeSystem/observation-category" 'code "vital-signs")))
    (check-equal? (guide-word-of g json) 'us-core-blood-pressure)
    (check-equal? (guide-form g json) form "the form that states the resource is the form that made it")
    ;; a finding names the piece that wrote the value it is about; one about nothing written, none
    (define-values (_j problems)
      (guide-findings g '(us-core-blood-pressure (status final) (subject (reference "Patient/ann")) (effectiveDateTime "2026-02-30")
                                                 (systolic (valueQuantity (value 120))))))
    (check-equal? (for/list ([f (in-list problems)]) (finding-piece f))
                  '("2026-02-30" #f #f (valueQuantity (value 120))))
    ;; a head that is no word
    (define-values (_k unknown) (guide-findings g '(us-core-pateint (id "x"))))
    (check-regexp-match #rx"`us-core-pateint` is no profile of hl7.fhir.us.core and no resource type of FHIR R4 \\(did you mean `us-core-patient`\\?\\)"
                        (finding-message (car unknown)))
    ;; a resource of no profile of the guide is written by its type
    (check-equal? (guide-form g (hasheq 'resourceType "Organization" 'id "o" 'name "Clinic")) '(Organization (id "o") (name "Clinic")))
    (check-exn exn:fail:guide? (lambda () (guide-resource g '(us-core-patient (id "x")))))
    (check-exn exn:fail:guide? (lambda () (open-guide "hl7.fhir.nowhere")))))
