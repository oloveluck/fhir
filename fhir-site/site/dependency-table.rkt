#lang racket/base
;;; dependency-table.rkt — the guide's dependency tables, as the IG Publisher makes them
;;; (org.hl7.fhir.igtools.renderers.DependencyRenderer, outside QA mode): the packages the guide
;;; depends on, each with the packages it depends on below it, as a table of the hierarchical
;;; generator written with no CSS classes (`dependency-table-short`); the same with each
;;; package's description after it (`dependency-table`); and a plain table of the guide's
;;; dependencies by title, each version with why it is there (`dependency-table-nontech`).
;;;
;;; Data:
;;;   A Manifest is (manifest name version title url canonical fhir-version description deps):
;;;     a package's package.json — title, url (where it is published), canonical, the FHIR
;;;     version it is for, description (or #f), deps its dependencies in the order written,
;;;     (listof (cons name version)).
;;;   A Lookup is (string string -> Manifest|#f): a package at hand by name and version.
;;;
;;; A package is "loaded" when it is at hand and the guide reaches it: a dependency the guide
;;; states, an internal dependency, or one of theirs (the publisher's spec maps: the packages it
;;; loaded). The publisher's ArtifactDependency lists (which of the guide's resources use which
;;; package) are not written: they need the dependency analysis of every resource, and IPS's
;;; official run writes none.

(require racket/contract racket/list racket/string
         fhir/release fhir/kernel/extension-definition
         (only-in fhir/igtools/extensions ext:implementationguide-dependency-comment ext:ig-internal-dependency)
         "xhtml.rkt" "table.rkt" "commonmark.rkt"
         (only-in "profile-table.rkt" markdown-pieces))

(provide (struct-out manifest)
         (contract-out
          [dependency-includes (->* (hash? (-> string? string? (or/c manifest? #f)) string?)
                                    (#:languages (listof string?))
                                    (listof (cons/c string? string?)))]
          [read-manifest (-> string? (or/c manifest? #f))]))

(struct manifest (name version title url canonical fhir-version description deps) #:transparent)

;; ---- reading a package.json ---------------------------------------------------------------------

(require (only-in fhir/serialize/fast-json fast-string->jsexpr))

;; read-manifest : string -> Manifest|#f   a package.json's text (its dependencies kept in the
;; order written, which a JSON object read into a table loses)
(define (read-manifest text)
  (define j (with-handlers ([exn:fail? (lambda (e) #f)]) (fast-string->jsexpr (regexp-replace #rx"^\uFEFF" text ""))))
  (define (str k) (let ([v (and (hash? j) (hash-ref j k #f))]) (and (string? v) v)))
  (and (hash? j) (str 'name) (str 'version)
       (manifest (str 'name) (str 'version) (str 'title) (str 'url) (str 'canonical)
                 (let ([v (hash-ref j 'fhirVersions #f)]) (and (pair? v) (string? (car v)) (car v)))
                 (str 'description)
                 (ordered-dependencies text))))

;; ordered-dependencies : string -> (listof (cons string string))   the "dependencies" object's
;; entries in the order of the text
(define (ordered-dependencies text)
  (define m (regexp-match-positions #rx"\"dependencies\"[ \t\r\n]*:[ \t\r\n]*{" text))
  (cond
    [(not m) '()]
    [else
     (define start (cdar m))
     (define end (let loop ([i start] [in-string? #f])
                   (cond [(>= i (string-length text)) i]
                         [in-string? (case (string-ref text i)
                                       [(#\\) (loop (+ i 2) #t)] [(#\") (loop (add1 i) #f)] [else (loop (add1 i) #t)])]
                         [(char=? (string-ref text i) #\") (loop (add1 i) #t)]
                         [(char=? (string-ref text i) #\}) i]
                         [else (loop (add1 i) #f)])))
     (for/list ([e (in-list (regexp-match* #rx"\"([^\"]*)\"[ \t\r\n]*:[ \t\r\n]*\"([^\"]*)\"" (substring text start end) #:match-select cdr))])
       (cons (car e) (cadr e)))]))

;; ---- the guide's facts --------------------------------------------------------------------------

(define internal-dependency-url (extension-definition-url ext:ig-internal-dependency))
(define dependency-comment-url (extension-definition-url ext:implementationguide-dependency-comment))

;; depends-on : IG -> (listof (list name version reason))   the dependencies the guide states
(define (depends-on ig)
  (for/list ([d (in-list (hash-ref ig 'dependsOn '()))]
             #:when (and (string? (hash-ref d 'packageId #f)) (string? (hash-ref d 'version #f))))
    (list (hash-ref d 'packageId) (hash-ref d 'version)
          (or (let ([r (hash-ref d 'reason #f)]) (and (string? r) r))
              (for/or ([e (in-list (hash-ref d 'extension '()))] #:when (equal? (hash-ref e 'url #f) dependency-comment-url))
                (hash-ref e 'valueMarkdown (hash-ref e 'valueString #f)))))))

;; internal-dependencies : IG -> (listof (cons name version))
(define (internal-dependencies ig)
  (for*/list ([e (in-list (hash-ref (hash-ref ig 'definition (hasheq)) 'extension '()))]
              #:when (equal? (hash-ref e 'url #f) internal-dependency-url)
              [v (in-value (hash-ref e 'valueCode (hash-ref e 'valueString #f)))]
              #:when (and (string? v) (regexp-match? #rx"#" v)))
    (define i (car (regexp-match-positions #rx"#" v)))
    (cons (substring v 0 (car i)) (substring v (cdr i)))))

;; core? / tx? : string -> boolean   NpmPackage.isCore, isTx
(define (core? name) (regexp-match? #rx"^hl7[.]fhir[.]r[0-9a-z]+[.](core|expansions|examples|search|elements|corexml)$" name))
(define (tx? name) (string-prefix? name "hl7.terminology"))

;; loaded-set : IG Lookup -> (hash string -> #t)   name#version of every package reached
(define (loaded-set ig lookup)
  (define seen (make-hash))
  (let walk ([ds (append (map (lambda (d) (cons (car d) (cadr d))) (depends-on ig)) (internal-dependencies ig))])
    (for ([d (in-list ds)])
      (define key (string-append (car d) "#" (cdr d)))
      (define m (and (not (hash-ref seen key #f)) (lookup (car d) (cdr d))))
      (when m
        (hash-set! seen key #t)
        (walk (manifest-deps m)))))
  seen)

;; spec-link : string Lookup -> (values string|#f string)   VersionUtilities.getSpecUrl and
;; getNameForVersion: where the release's core package says it is published, and its name
(define (spec-link version lookup)
  (define r (release-of version))
  (define core (and r (lookup (regexp-replace #rx"[.]tgz$" (release-core r) "") (release-version r))))
  (values (and core (manifest-url core)) (if r (release-name r) version)))

;; ---- the tables of the hierarchical generator ---------------------------------------------------

(define (heading text hint) (title (list (make-piece #:text text #:hint hint)) 1 '() #f 0 #f '()))

;; tree-table : IG Lookup (hash) (mutable-hash) -> (values Model string)   render: the table, and
;; each package's description in the order the rows were made (details). `seen` is the renderer's
;; memory of the packages it has listed (its PackageUsageInfo ids), kept from one table to the
;; next: a package listed before has no rows of its dependencies below it — the publisher renders
;; the long table first, so the short one is the guide's dependencies alone
(define (tree-table ig lookup loaded [seen (make-hash)])
  (define deps (depends-on ig))
  (define has-desc? (for/or ([d (in-list deps)]) (and (caddr d) #t)))
  (define fhir-version (let ([v (hash-ref ig 'fhirVersion '())]) (if (pair? v) (car v) "")))
  (define m (model "dep"
                   (append (list (heading "IG" "Implementation Guide Reference")
                                 (heading "Package" "The NPM Package Id")
                                 (heading "FHIR" "The version of FHIR that the package is based on"))
                           (if has-desc? (list (heading "Comment" "Explains why this dependency exists")) '()))
                   '() #f #f #t "dep" #f " / "))
  (set-model-inline! m)
  (set-model-no-css! m)
  (define details (open-output-string))
  (define listed (make-hash))
  (define processed (make-hash))
  ;; add-row! : (Row -> void) id title version fhir canonical web desc loaded? internal? -> Row
  (define (add-row! add! id title ver fver canonical web desc internal?)
    (define r (make-row))
    (cond [internal? (set-row-icon! r "icon-fhir-16-grey.png") (set-row-hint! r "NPM Package IG Dependency")
                     (set-row-color! r "#fcf7c0")]
          [else (set-row-icon! r "icon-fhir-16.png") (set-row-hint! r "NPM Package")])
    (row-add-cell! r (text-cell #f web (or title id) (string-append "Canonical: " canonical) #f))
    (row-add-cell! r (text-cell #f (string-append "https://simplifier.net/packages/" id "/" ver) (string-append id "#" ver) #f #f))
    (define-values (spec-url spec-name) (spec-link fver lookup))
    (row-add-cell! r (text-cell #f spec-url spec-name #f #f))
    (when has-desc?
      (row-add-cell! r (apply make-cell (if desc
                                            (append (markdown-pieces desc) (list (make-piece #:tag "br") (make-piece #:tag "br")))
                                            '()))))
    (add! r)
    r)
  ;; package-row! : (Row -> void) Manifest string|#f boolean -> void   addPackageRow
  (define (package-row! add! p desc internal?)
    (define key (string-append (manifest-name p) "#" (manifest-version p)))
    (unless (or (core? (manifest-name p)) (hash-ref listed key #f))
      (hash-set! listed key #t)
      (define r (add-row! add! (manifest-name p) (manifest-title p) (manifest-version p) (or (manifest-fhir-version p) "")
                          (or (manifest-canonical p) "") (manifest-url p) desc internal?))
      (define new? (not (hash-ref seen key #f)))
      (hash-set! seen key #t)
      (when (and new? (not internal?))
        (for ([d (in-list (manifest-deps p))]
              #:when (hash-ref loaded (string-append (car d) "#" (cdr d)) #f))
          (define dp (lookup (car d) (cdr d)))
          (when dp (package-row! (lambda (s) (row-add-sub! r s)) dp #f #f)))))
    (define description (manifest-description p))
    (unless (or (core? (manifest-name p)) (tx? (manifest-name p)) (not description) (hash-ref processed key #f))
      (hash-set! processed key #t)
      (write-string (string-append "<table class=\"grid\"><tr><td><p><b>Package " key "</b></p>\r\n"
                                   (if (regexp-match? #rx"<br|<li|<p|<td|<span" description)
                                       (if (regexp-match? #rx"<p |<p>" description) description (string-append "<p>" description "</p>"))
                                       (or (commonmark->html description) ""))
                                   "</td></tr></table>")
                    details)))
  ;; the guide's own row
  (define canonical (let* ([u (hash-ref ig 'url "")] [i (regexp-match-positions #rx"/ImplementationGuide/" u)])
                      (if i (substring u 0 (caar i)) u)))
  (define base (add-row! (lambda (r) (set-model-rows! m (append (model-rows m) (list r))))
                         (hash-ref ig 'packageId "") (hash-ref ig 'title (hash-ref ig 'name #f)) (hash-ref ig 'version "")
                         fhir-version canonical (hash-ref (hash-ref ig 'manifest (hasheq)) 'rendering #f) #f #f))
  (define (under-base r) (row-add-sub! base r))
  (for ([d (in-list deps)] #:when (hash-ref loaded (string-append (car d) "#" (cadr d)) #f))
    (define p (lookup (car d) (cadr d)))
    (when p (package-row! under-base p (caddr d) #f)))
  (for ([d (in-list (internal-dependencies ig))] #:when (hash-ref loaded (string-append (car d) "#" (cdr d)) #f))
    (define p (lookup (car d) (cdr d)))
    (when p (package-row! under-base p "for example references" #t)))
  (values m (get-output-string details)))

;; ---- the plain table ----------------------------------------------------------------------------

;; A Version is (version-info manifest direct? reason parent)
(struct version-info (manifest [direct? #:mutable] [reason #:mutable] parent))

;; package-title : Manifest -> string   addPackage's title
(define (package-title p)
  (let* ([t (cond [(manifest-title p) => values]
                  [(string-suffix? (manifest-name p) ".vsac") "Value Set Authority Center (VSAC)"]
                  [(string-suffix? (manifest-name p) ".phinvads")
                   "Public Health Information Network Vocabulary Access and Distribution System (PHIN VADS)"]
                  [else (manifest-name p)])]
         [t (if (string-contains? t "Wrapper)") (string-trim (substring t 0 (car (car (regexp-match-positions #rx"[(]" t))))) t)]
         [t (if (string-suffix? t "Implementation Guide") (string-trim (substring t 0 (- (string-length t) 20))) t)])
    t))

;; escape : string -> string   Utilities.escapeXml
(define (escape s)
  (for/fold ([s s]) ([kv (in-list '(("&" . "&amp;") ("<" . "&lt;") (">" . "&gt;") ("\"" . "&quot;")))])
    (string-replace s (car kv) (cdr kv))))

;; plain-table : IG Lookup (hash) -> string   renderNonTech
(define (plain-table ig lookup loaded)
  ;; by title: (cons Manifest (mutable hash version -> Version)), and whether any version is direct
  (define by-title (make-hash))
  (define direct-titles (make-hash))
  (define (add! p reason direct? parent)
    (define title (package-title p))
    (define entry (hash-ref by-title title #f))
    (define fresh?
      (cond
        [(not entry)
         (hash-set! by-title title (cons p (make-hash (list (cons (manifest-version p) (version-info p direct? reason parent))))))
         #t]
        [(hash-ref (cdr entry) (manifest-version p) #f)
         => (lambda (v) (when direct? (set-version-info-direct?! v #t) (set-version-info-reason! v reason)) #f)]
        [else (hash-set! (cdr entry) (manifest-version p) (version-info p direct? reason parent)) #t]))
    (when direct? (hash-set! direct-titles title #t))
    (when fresh?
      (for ([d (in-list (manifest-deps p))] #:when (hash-ref loaded (string-append (car d) "#" (cdr d)) #f))
        (define dp (lookup (car d) (cdr d)))
        (when dp (add! dp #f #f title)))))
  (for ([d (in-list (depends-on ig))] #:when (hash-ref loaded (string-append (car d) "#" (cadr d)) #f))
    (define p (lookup (car d) (cadr d)))
    (when p (add! p (caddr d) #t #f)))
  (cond
    [(zero? (hash-count by-title)) ""]
    [else
     (define o (open-output-string))
     (write-string "<table style=\"border: 1px #F0F0F0 solid;\"><thead><tr style=\"border: 1px #F0F0F0 solid; font-size: 11px; font-family: verdana; vertical-align: top;\"><th><b>Implementation Guide</b></th><th><b>Version(s)</b></th><th><b>Reason</b></th></tr></thead><tbody>" o)
     (for ([name (in-list (sort (hash-keys by-title) string<?))] [line (in-naturals 1)])
       (define p (car (hash-ref by-title name)))
       (define versions (cdr (hash-ref by-title name)))
       (define new-row (string-append "<tr style=\"font-size: 11px; font-family: verdana; vertical-align: top; background-color: "
                                      (if (even? line) "#F7F7F7" "white") "\"><td"))
       (define canonical (or (manifest-canonical p) "null"))
       (write-string new-row o)
       (unless (= (hash-count versions) 1) (write-string (format " rowspan=\"~a\"" (hash-count versions)) o))
       (write-string (string-append "><span class=\"copy-text\" title=\"canonical: " canonical "\"><a style=\"font-size: 11px; font-family: verdana; font-weight:"
                                    (if (hash-ref direct-titles name #f) "bold" "normal") "\""
                                    " href=\"" (or (manifest-url p) "null") "\">" (escape name)
                                    "</a><button class=\"btn-copy\" aria-label=\"copy\" title=\"Click to copy URL\" data-clipboard-text=\"" canonical "\"/></span></td><td>")
                     o)
       (for ([v (in-list (sort (hash-keys versions) string>?))] [i (in-naturals)])
         (define info (hash-ref versions v))
         (define pv (string-append (manifest-name (version-info-manifest info)) "#" v))
         (unless (zero? i) (write-string (string-append new-row ">") o))
         (write-string (string-append "<span class=\"copy-text\" title=\"package: " pv "\"><a style=\"font-size: 11px; font-family: verdana; font-weight: "
                                      (if (version-info-direct? info) "bold" "normal") "\""
                                      " href=\"https://simplifier.net/packages/" (manifest-name p) "/" v "\">" v
                                      "</a><button class=\"btn-copy\" aria-label=\"copy\" title=\"Click to copy package\" data-clipboard-text=\"" pv "\"/></span>"
                                      "</td><td" (if (version-info-direct? info) "" " style=\"font-style: italic;\"") ">"
                                      (cond [(version-info-reason info) => (lambda (r) (or (commonmark->html r) ""))]
                                            [(version-info-parent info) => (lambda (t) (string-append "Imported by " (escape t) " (and potentially others)"))]
                                            [else ""])
                                      "</td></tr>")
                       o)))
     (write-string "</tbody></table>" o)
     (get-output-string o)]))

;; ---- the includes -------------------------------------------------------------------------------

;; dependency-includes : IG Lookup string [#:languages] -> (listof (cons name text))   the three
;; tables as the guide's includes, each a tracked fragment (3), in each language and without one;
;; image-path where the tables' images are (the publisher's own is its output folder, which it
;; writes before an inline image: a broken url this build does not write)
(define (dependency-includes ig lookup image-path #:languages [languages '()])
  (define loaded (loaded-set ig lookup))
  (define seen (make-hash))
  (define (table m) (compose-xhtml (el "div" '() (list (generate m #:image-path image-path)))))
  (define-values (long details) (tree-table ig lookup loaded seen))
  (define long-text (table long))
  (define-values (short _) (tree-table ig lookup loaded seen))
  (define (wrapped body) (string-append "{% raw %}" body "<!--$$3$$-->{% endraw %}"))
  (define texts (list (cons "dependency-table" (wrapped (string-append long-text details)))
                      (cons "dependency-table-short" (wrapped (table short)))
                      (cons "dependency-table-nontech" (wrapped (plain-table ig lookup loaded)))))
  (append*
   (for/list ([t (in-list texts)])
     (append (for/list ([l (in-list languages)]) (cons (format "~a-~a.xhtml" (car t) l) (cdr t)))
             (list (cons (string-append (car t) ".xhtml") (cdr t)))))))

(module+ test
  (require rackunit)
  (define (mf name version title deps #:desc [desc #f])
    (manifest name version title (string-append "http://x.org/" name "/" version) (string-append "http://x.org/" name)
              "4.0.1" desc deps))
  (define packs
    (hash "a#1.0.0" (mf "a" "1.0.0" "A Guide" '(("hl7.fhir.r4.core" . "4.0.1") ("b" . "2.0.0")) #:desc "About *a*.")
          "b#2.0.0" (mf "b" "2.0.0" "B Implementation Guide" '(("hl7.fhir.r4.core" . "4.0.1")))
          "b#1.0.0" (mf "b" "1.0.0" "B Implementation Guide" '())
          "hl7.fhir.r4.core#4.0.1" (manifest "hl7.fhir.r4.core" "4.0.1" "FHIR R4 package : Core" "http://x.org/R4"
                                             "http://x.org/core" "4.0.1" #f '())))
  (define (lookup n v) (hash-ref packs (string-append n "#" v) #f))
  (define ig (hasheq 'url "http://x.org/me/ImplementationGuide/me" 'packageId "me" 'version "0.1.0" 'title "Me"
                     'fhirVersion '("4.0.1")
                     'dependsOn (list (hasheq 'packageId "a" 'version "1.0.0" 'reason "Because")
                                      (hasheq 'packageId "b" 'version "1.0.0")
                                      (hasheq 'packageId "gone" 'version "9.9.9"))))
  (check-equal? (ordered-dependencies "{\"name\":\"x\",\"dependencies\" : {\"z\": \"1\", \"a\":\"2\"}, \"y\":{}}")
                '(("z" . "1") ("a" . "2")))
  (check-equal? (manifest-deps (read-manifest "{\"name\":\"x\",\"version\":\"1\",\"dependencies\":{\"q\":\"3\"}}")) '(("q" . "3")))
  (define loaded (loaded-set ig lookup))
  (check-equal? (sort (hash-keys loaded) string<?) '("a#1.0.0" "b#1.0.0" "b#2.0.0" "hl7.fhir.r4.core#4.0.1"))
  (define-values (m details) (tree-table ig lookup loaded))
  ;; the guide, its two loaded dependencies, a's own b below a; core left out
  (check-equal? (length (row-sub-rows (car (model-rows m)))) 2)
  (check-equal? (length (row-sub-rows (car (row-sub-rows (car (model-rows m)))))) 1)
  (check-equal? details
                "<table class=\"grid\"><tr><td><p><b>Package a#1.0.0</b></p>\r\n<p>About <em>a</em>.</p>\n</td></tr></table>")
  (define html (compose-xhtml (generate m)))
  (check-regexp-match #rx"id=\"dep-ab\"" html)
  (check-regexp-match #rx"Because<br/><br/>" html)
  (check-regexp-match #rx"<a href=\"http://x.org/R4\">R4</a>" html)
  (check-false (regexp-match? #rx"class=\"xht" html))
  (define plain (plain-table ig lookup loaded))
  ;; B by its title less "Implementation Guide": two versions, the direct one bold with no reason
  (check-regexp-match #rx"rowspan=\"2\"[^<]*<span class=\"copy-text\" title=\"canonical: http://x.org/b\"><a style=\"font-size: 11px; font-family: verdana; font-weight:bold\" href=\"http://x.org/b/2.0.0\">B</a>" plain)
  (check-regexp-match #rx"Imported by A Guide [(]and potentially others[)]" plain)
  (check-regexp-match #rx"<p>Because</p>\n</td>" plain)
  ;; a second table of the same renderer lists no package's dependencies again (the short table)
  (let ([seen (make-hash)])
    (tree-table ig lookup loaded seen)
    (define-values (short _) (tree-table ig lookup loaded seen))
    (check-equal? (map (lambda (r) (length (row-sub-rows r))) (row-sub-rows (car (model-rows short)))) '(0 0)))
  (check-equal? (map car (dependency-includes ig lookup "" #:languages '("en")))
                '("dependency-table-en.xhtml" "dependency-table.xhtml" "dependency-table-short-en.xhtml"
                  "dependency-table-short.xhtml" "dependency-table-nontech-en.xhtml" "dependency-table-nontech.xhtml")))
