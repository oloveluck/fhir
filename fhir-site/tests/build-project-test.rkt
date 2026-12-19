#lang racket/base
;;; tests/build-project-test.rkt — the law of an incremental build, on a small guide.
;;;
;;; THE LAW: a site built again after an edit is, file for file, the site built from nothing over
;;; the edited guide; and with the edit undone, the first site again. Held here on the guide of
;;; fixture-guide.rkt (seven resources, built in seconds), for an edit of each kind of link a
;;; build follows: an example's own value; a profile another profile is built on; a value set a
;;; profile binds to; a resource taken out of the guide. (fhir-examples' ig-site/incremental-law.rkt
;;; holds the same law on a published guide, where an official run is at hand.) And the page shell:
;;; fhir-site's own by default, the guide template's when asked for. And a build with worker
;;; processes: the same files as a build without.

(require rackunit racket/file racket/list racket/string racket/path file/gunzip
         fhir/site/build-project
         (only-in fhir/site/project open-project project-kept-snapshots project-resources)
         (only-in json jsexpr->string)
         "fixture-guide.rkt")

;; tree : path -> (hash relative-path bytes)   the pages and the site a build left
(define (tree out)
  (for*/hash ([part (in-list '("pages" "site"))]
              [f (in-directory (build-path out part))]
              #:when (file-exists? f))
    (values (path->string (find-relative-path (simplify-path (path->complete-path out)) (simplify-path (path->complete-path f))))
            (file->bytes f))))

;; differing : tree tree -> (listof string)   the files two trees do not share byte for byte
(define (differing a b)
  (sort (append (for/list ([(k v) (in-hash a)] #:unless (equal? v (hash-ref b k #f))) k)
                (for/list ([k (in-hash-keys b)] #:unless (hash-has-key? a k)) k))
        string<?))

(define (resource stem) (cdr (assoc stem fixture-resources)))

;; an Edit is (list name stem (json -> json) (tree -> boolean)): a resource rewritten, and a fact
;; of the site that shows the edit reached where it must
(define (page-holds page text) (lambda (t) (string-contains? (bytes->string/utf-8 (hash-ref t page #"")) text)))
(define edits
  (list
   (list "an example's value" "Patient-bob"
         (lambda (r) (hash-set r 'gender "other"))
         (page-holds "site/en/Patient-bob.html" "other"))
   ;; the profile `member` is built on `person`: its snapshot shows what `person` says of the name
   (list "a profile another is built on" "StructureDefinition-person"
         (lambda (r)
           (hash-set r 'differential
                     (hasheq 'element
                             (for/list ([e (in-list (hash-ref (hash-ref r 'differential) 'element))])
                               (if (equal? (hash-ref e 'id) "Patient.name") (hash-set e 'short "The name the person goes by") e)))))
         (page-holds "site/en/StructureDefinition-member.html" "The name the person goes by"))
   ;; `person` binds an element to the value set: its terminology table names it by its title
   (list "a value set a profile binds to" "ValueSet-moods"
         (lambda (r) (hash-set r 'title "States of mind"))
         (page-holds "site/en/StructureDefinition-person.html" "States of mind"))
   ;; `person` uses the guide's own extension `mood`: its table reads the extension's root from the
   ;; snapshot generated for it (Da Vinci CRD's profiles failed to draw until the guide's own
   ;; definitions carried theirs)
   (list "an extension a profile uses" "StructureDefinition-mood"
         (lambda (r)
           (hash-set r 'differential
                     (hasheq 'element
                             (for/list ([e (in-list (hash-ref (hash-ref r 'differential) 'element))])
                               (if (equal? (hash-ref e 'id) "Extension") (hash-set e 'short "How the person feels today") e)))))
         (page-holds "site/en/StructureDefinition-person.html" "How the person feels today"))))

(define root (make-temporary-file "fhir-site-law~a" 'directory))
(define (at . parts) (apply build-path root parts))

(test-case "a site built again is the site built from nothing"
  (write-fixture! (at "guide"))
  (define first-built (build-project (at "guide") (at "out")))
  (check-equal? (built-kept first-built) 0)
  (check-equal? (built-pages first-built) 16)
  (check-equal? (built-warnings first-built) '())
  (define first-tree (tree (at "out")))
  (define all (built-fragments first-built))

  ;; nothing changed: nothing is made
  (let ([again (build-project (at "guide") (at "out"))])
    (check-equal? (built-fragments again) 0)
    (check-equal? (built-kept again) all)
    (check-equal? (built-pages again) 0)
    (check-equal? (differing (tree (at "out")) first-tree) '()))

  (for ([e (in-list edits)])
    (define-values (name stem change holds?) (apply values e))
    (define edited (change (resource stem)))
    ;; built again, in place
    (write-resource! (at "guide") stem edited)
    (define again (build-project (at "guide") (at "out")))
    ;; built from nothing, elsewhere
    (write-fixture! (at "fresh"))
    (write-resource! (at "fresh") stem edited)
    (build-project (at "fresh") (at "fresh-out") #:full? #t)
    (define now (tree (at "out")))
    (check-equal? (differing now (tree (at "fresh-out"))) '() name)
    (check-true (holds? now) name)
    (check-false (holds? first-tree) name)
    ;; less than everything was made, and the rest kept
    (check-true (< 0 (built-fragments again) all) name)
    (check-equal? (+ (built-fragments again) (built-kept again)) all name)
    ;; undone
    (write-resource! (at "guide") stem (resource stem))
    (build-project (at "guide") (at "out"))
    (check-equal? (differing (tree (at "out")) first-tree) '() (string-append name ", undone"))))

(test-case "the guide's NPM package beside the site"
  (write-fixture! (at "packaged"))
  (build-project (at "packaged") (at "packaged-out"))
  ;; package-entries : path -> (listof (cons name bytes))   a package's files, in order
  (define (package-entries f)
    (define o (open-output-bytes))
    (call-with-input-file f (lambda (in) (gunzip-through-ports in o)))
    (define tar (get-output-bytes o))
    (let loop ([at 0] [acc '()])
      (define h (subbytes tar at (+ at 512)))
      (if (zero? (bytes-ref h 0))
          (reverse acc)
          (let* ([name (bytes->string/utf-8 (car (regexp-match #rx#"^[^\0]*" h)))]
                 [size (string->number (string-trim (bytes->string/utf-8 (subbytes h 124 135))) 8)])
            (loop (+ at 512 (* 512 (quotient (+ size 511) 512)))
                  (cons (cons name (subbytes tar (+ at 512) (+ at 512 size))) acc))))))
  (define entries (package-entries (at "packaged-out" "site" "package.tgz")))
  (define names (map car entries))
  (check-equal? (first names) "package/package.json")
  (check-equal? (take-right names 2) '("package/.index.json" "package/.index.db"))
  (check-true (and (member "package/other/spec.internals" names) #t))
  ;; every resource of the guide is there, an example among the examples, as its JSON file holds it
  (check-true (and (member "package/examples/Patient-bob.json" names) #t))
  (check-equal? (cdr (assoc "package/examples/Patient-bob.json" entries))
                (let ([t (file->string (at "packaged-out" "pages" "_includes" "Patient-bob.json"))])
                  (string->bytes/utf-8 (substring t 9 (- (string-length t) 12)))))
  (check-true (file-exists? (at "packaged-out" "site" "package.manifest.json")))
  ;; the archive of the examples holds each example's download as the site does
  (let ([z (file->bytes (at "packaged-out" "site" "examples.json.zip"))])
    (check-equal? (subbytes z 0 4) #"PK\3\4")
    (check-true (regexp-match? #rx#"Patient-bob[.]json" z)))
  ;; the guide's spreadsheets beside the pages, and their archive
  (let ([x (file->bytes (at "packaged-out" "site" "observations-summary.xlsx"))]
        [z (file->bytes (at "packaged-out" "site" "excels.zip"))])
    (check-equal? (subbytes x 0 4) #"PK\3\4")
    (check-true (regexp-match? #rx#"observations-summary[.]xlsx" z)))
  ;; the whole site as one archive only when asked for, and gone when no longer asked for
  (check-false (file-exists? (at "packaged-out" "site" "full-ig.zip")))
  (build-project (at "packaged") (at "packaged-out") #:zip-site? #t)
  (let ([z (file->bytes (at "packaged-out" "site" "full-ig.zip"))])
    (check-true (regexp-match? #rx#"site/en/Patient-bob[.]html" z))
    (check-true (regexp-match? #rx#"index[.]html" z))
    (check-false (regexp-match? #rx#"site/full-ig[.]zip" z)))
  (build-project (at "packaged") (at "packaged-out"))
  (check-false (file-exists? (at "packaged-out" "site" "full-ig.zip")))
  ;; made again from nothing, the same bytes
  (build-project (at "packaged") (at "packaged-again"))
  (check-equal? (file->bytes (at "packaged-again" "site" "package.tgz")) (file->bytes (at "packaged-out" "site" "package.tgz"))))

(test-case "the snapshots generated here are kept between builds, by what they are made of"
  (write-fixture! (at "kept"))
  (build-project (at "kept") (at "kept-out"))
  (define folder (at "kept-out" ".fhir-site" "snapshots"))
  (define (kept) (sort (map path->string (directory-list folder)) string<?))
  ;; one for each of the guide's profiles, named as the project names them
  (define first-kept (kept))
  (check-equal? (length first-kept) 3)
  (check-equal? first-kept (sort (project-kept-snapshots (open-project (at "kept") #:kept-snapshots folder)) string<?))
  ;; an edit to the profile another is built on: both are named anew, and their old files are
  ;; gone; the extension's, which is built on neither, is kept
  (write-resource! (at "kept") "StructureDefinition-person"
                   (hash-set (resource "StructureDefinition-person") 'description "Edited"))
  (build-project (at "kept") (at "kept-out"))
  (check-equal? (length (kept)) 3)
  (check-equal? (length (filter (lambda (f) (member f first-kept)) (kept))) 1)
  ;; an edit to an example names none anew
  (write-resource! (at "kept") "StructureDefinition-person" (resource "StructureDefinition-person"))
  (build-project (at "kept") (at "kept-out"))
  (check-equal? (kept) first-kept)
  (write-resource! (at "kept") "Patient-bob" (hash-set (resource "Patient-bob") 'gender "other"))
  (build-project (at "kept") (at "kept-out"))
  (check-equal? (kept) first-kept)
  ;; the summary of the guide is made at the end, from the downloads
  (check-true (file-exists? (at "kept-out" "site" "usage-stats.json"))))

(test-case "the guide's predefined resources: input/resources and its kin, JSON resources only"
  (write-fixture! (at "predefined"))
  (put! (at "predefined") "input/resources/Patient-carl.json"
        (jsexpr->string (hasheq 'resourceType "Patient" 'id "carl" 'gender "male")))
  (put! (at "predefined") "input/resources/notes.json" (jsexpr->string (hasheq 'note "no resource")))
  ;; one the FSH also made (the same type and id) is the FSH's
  (put! (at "predefined") "input/examples/Patient-bob.json"
        (jsexpr->string (hasheq 'resourceType "Patient" 'id "bob" 'gender "unknown")))
  (define rs (project-resources (open-project (at "predefined"))))
  (check-equal? (for/list ([r (in-list rs)] #:when (equal? (hash-ref r 'resourceType) "Patient")) (hash-ref r 'id))
                '("ann" "bob" "carl"))
  (check-equal? (for/first ([r (in-list rs)] #:when (equal? (hash-ref r 'id) "bob")) (hash-ref r 'gender)) "male"))

(test-case "a resource taken out of the guide leaves nothing behind"
  ;; the guide lists its resources, so this is another guide: everything is built again, and what
  ;; the last build left under <out> is gone
  (define without
    (for/list ([r (in-list fixture-resources)] #:unless (equal? (car r) "Patient-bob"))
      (if (equal? (car r) "ImplementationGuide-example.guide")
          (cons (car r)
                (hash-update (cdr r) 'definition
                             (lambda (d)
                               (hash-update d 'resource
                                            (lambda (rs) (filter (lambda (x) (not (equal? (hash-ref (hash-ref x 'reference) 'reference) "Patient/bob"))) rs))))))
          r)))
  (write-fixture! (at "guide") #:resources without)
  (define again (build-project (at "guide") (at "out")))
  (write-fixture! (at "fresh") #:resources without)
  (build-project (at "fresh") (at "fresh-out") #:full? #t)
  (define now (tree (at "out")))
  (check-equal? (built-kept again) 0)
  (check-equal? (differing now (tree (at "fresh-out"))) '())
  (check-false (hash-has-key? now "site/Patient-bob.html"))
  (check-equal? (filter (lambda (f) (regexp-match? #rx"Patient-bob" f)) (hash-keys now)) '()))

(test-case "--full builds everything whatever the last build left"
  (define full (build-project (at "guide") (at "out") #:full? #t))
  (check-equal? (built-kept full) 0)
  (check-true (> (built-fragments full) 0)))

(test-case "the page shell: fhir-site's own, or the guide template's"
  (define page "site/en/Patient-bob.html")
  (define (shell-files t) (filter (lambda (f) (regexp-match? #rx"fhir-site/" f)) (hash-keys t)))
  (write-fixture! (at "framed") #:framed? #t)
  ;; its own: the page names the shell's stylesheet and script, which stand beside the page, and
  ;; shows the guide's title where the template shows its logo
  (define own (build-project (at "framed") (at "framed-out")))
  (define own-tree (tree (at "framed-out")))
  (check-equal? (built-warnings own) '())
  (check-true ((page-holds page "assets/fhir-site/site.css") own-tree))
  (check-true ((page-holds page "assets/fhir-site/site.js") own-tree))
  (check-true (hash-has-key? own-tree "site/en/assets/fhir-site/site.css"))
  (check-true ((page-holds page "class=\"fs-title\"") own-tree))
  (check-false ((page-holds page "template-logo.png") own-tree))
  ;; what the guide adds to any frame is kept: its stylesheet, its menu, its footer links
  (for ([kept (in-list '("guide.css" "<a href=\"index.html\">Home</a>" "Propose a change"))])
    (check-true ((page-holds page kept) own-tree) kept))
  ;; the template's, asked for: everything is made again, nothing of the other shell is left, and
  ;; the site is the one a build from nothing writes
  (define template (build-project (at "framed") (at "framed-out") #:shell 'template))
  (define template-tree (tree (at "framed-out")))
  (check-equal? (built-kept template) 0)
  (check-true ((page-holds page "template-logo.png") template-tree))
  (check-equal? (shell-files template-tree) '())
  (build-project (at "framed") (at "framed-fresh") #:shell 'template #:full? #t)
  (check-equal? (differing template-tree (tree (at "framed-fresh"))) '())
  ;; and back
  (build-project (at "framed") (at "framed-out"))
  (check-equal? (differing (tree (at "framed-out")) own-tree) '()))

(test-case "with workers: the same site, file for file"
  ;; enough resources for a build to start its workers: they make the fragments and render the
  ;; pages, this process copies the other files
  (define more
    (append fixture-resources
            (for/list ([name (in-list '("carl" "dana" "eve" "finn"))])
              (cons (format "Patient-~a" name) (hash-set (resource "Patient-bob") 'id name)))))
  (write-fixture! (at "many") #:resources more #:framed? #t)
  (define alone (build-project (at "many") (at "many-1")))
  (define together (build-project (at "many") (at "many-2") #:jobs 2))
  (check-equal? (differing (tree (at "many-1")) (tree (at "many-2"))) '())
  (check-true ((page-holds "site/en/Patient-finn.html" "finn") (tree (at "many-2"))))
  (for ([count (in-list (list built-fragments built-stubs built-data built-pages built-copied built-official built-warnings))])
    (check-equal? (count together) (count alone)))
  ;; what the workers' build left is built again like any other: nothing to make, then one edit
  (let ([again (build-project (at "many") (at "many-2") #:jobs 2)])
    (check-equal? (list (built-fragments again) (built-pages again)) '(0 0)))
  (write-resource! (at "many") "Patient-finn" (hash-set (cdr (assoc "Patient-finn" more)) 'gender "other"))
  (build-project (at "many") (at "many-1"))
  (build-project (at "many") (at "many-2") #:jobs 2)
  (check-equal? (differing (tree (at "many-1")) (tree (at "many-2"))) '()))

(delete-directory/files root #:must-exist? #f)
