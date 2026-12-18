#lang racket/base
;;; shell.rkt — the page shell that is fhir-site's own: what stands around a page's content.
;;;
;;; A guide's template gives every page its frame through two include files, `fragment-pagebegin.html`
;;; and `fragment-pageend.html` (the head, the header with the publisher's logos, the menu, the
;;; breadcrumb; the scripts and the footer). The shell is this package's files of those two names
;;; (shell/), with a stylesheet and a script of its own: laid into a site's source they take the
;;; template's place, since a source's own include is read before the template's (build.rkt).
;;;
;;; What the shell changes: no logo is shown (a guide's title, version and status are its header:
;;; a logo is its owner's to place); the look (shell/site.css, loaded after the template's
;;; stylesheets, which the content is written for); and what a reader's browser fetches (the syntax
;;; highlighter only where a page has code; no shims for browsers long gone). A page's content, the
;;; template's layouts and the guide's own additions (its stylesheets, its footer links) are as
;;; they were.
;;;
;;; Data:
;;;   A ShellFile is (cons relative-path bytes): a file of a site's source.

(require racket/contract racket/file racket/list racket/runtime-path)

(provide (contract-out
          [shell-files (-> (listof string?) (listof (cons/c string? bytes?)))]
          [shell-names (listof symbol?)]))

(define-runtime-path shell-dir "shell")

;; the shells a build may be given: fhir-site's own, or the guide template's as it stands
(define shell-names '(own template))

;; the two include files a page reaches its frame through, and what a page loads beside them
(define includes '("fragment-pagebegin.html" "fragment-pageend.html"))
(define assets '("site.css" "site.js"))

;; shell-files : (listof string) -> (listof ShellFile)
;; the shell as files of a site's source whose pages stand in `folders` ("" is the source's root):
;; the includes once, the assets beside each folder's own `assets` (a page names its assets
;; relative to itself)
(define (shell-files folders)
  (define (bytes-of name) (file->bytes (build-path shell-dir name)))
  (append
   (for/list ([name (in-list includes)]) (cons (string-append "_includes/" name) (bytes-of name)))
   (for*/list ([folder (in-list (remove-duplicates folders))] [name (in-list assets)])
     (cons (string-append folder (if (equal? folder "") "" "/") "assets/fhir-site/" name) (bytes-of name)))))

(module+ test
  (require rackunit racket/string)
  (define files (shell-files '("" "en" "en")))
  (check-equal? (map car files)
                '("_includes/fragment-pagebegin.html" "_includes/fragment-pageend.html"
                  "assets/fhir-site/site.css" "assets/fhir-site/site.js"
                  "en/assets/fhir-site/site.css" "en/assets/fhir-site/site.js"))
  (define (text name) (bytes->string/utf-8 (cdr (assoc name files))))
  ;; the frame opens what it closes, names its own stylesheet and script, and shows no logo
  (define begin-text (text "_includes/fragment-pagebegin.html"))
  (define end-text (text "_includes/fragment-pageend.html"))
  (check-true (string-contains? begin-text "assets/fhir-site/site.css"))
  (check-true (string-contains? end-text "assets/fhir-site/site.js"))
  (check-false (regexp-match? #rx"<img|fragment-header|favicon|-logo" begin-text))
  (check-equal? (length (regexp-match* #rx"<(?:div|main|header|nav|ul|span|a|html|body)[ >]" (string-append begin-text end-text)))
                (length (regexp-match* #rx"</(?:div|main|header|nav|ul|span|a|html|body)>" (string-append begin-text end-text))))
  ;; the shell is light: its stylesheet and script together are a few kilobytes
  (check-true (< (for/sum ([f (in-list files)] #:when (regexp-match? #rx"^assets/" (car f))) (bytes-length (cdr f))) 16000))
  ;; what the page end and the content rely on is assigned
  (for ([name (in-list '("dir" "label" "shownav"))])
    (check-true (regexp-match? (regexp (string-append "{% assign " name " = ")) begin-text) name)))
