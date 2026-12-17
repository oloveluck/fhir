#lang racket/base
;;; build.rkt — a Jekyll site source rendered into pages: what Jekyll does for the IG Publisher.
;;;
;;; The IG Publisher writes `temp/pages` and runs `jekyll build --safe` over it. Jekyll's rules, as
;;; that site uses them: a file whose text begins with front matter (`---` … `---`) is a page — its
;;; front matter is taken off, the rest rendered with Liquid (and a `.md` page with Markdown after),
;;; and written at the same path (`.md` as `.html`); any other file is copied as it is; a file or
;;; folder whose name begins with `_` or `.` is not written (`_includes`, `_data`, `_layouts`).
;;; `site.data.<name>` is `_data/<name>.json`; `page` has the page's `path`, `url`, `name` and its
;;; front matter. An include is a file of `_includes`, parsed once by its path.
;;;
;;; Data:
;;;   A Site is (site src data includes) — the source folder, `site.data` as a hasheq, and a table
;;;   path -> Template|#f of the includes read so far.
;;;   A Report is (report pages copied warnings seconds): pages rendered, files copied, what Liquid
;;;   said (unknown filters, includes not found) with how often, the time taken.

(require racket/file racket/path racket/string racket/list racket/match json
         "liquid.rkt")

(provide build-site (struct-out report) read-site-data front-matter-split)

(struct report (pages copied warnings seconds) #:transparent)

;; build-site : path path #:markdown (string -> string) #:only (path -> boolean) -> Report
;; every page of `src` rendered into `dst`, every other file copied. `only` keeps the files to
;; write (a relative path), for a part of a site.
(define (build-site src dst #:markdown [markdown (lambda (s) s)] #:only [only (lambda (_) #t)])
  (define start (current-inexact-milliseconds))
  (define data (read-site-data src))
  (define includes (make-hash))
  (define (include-of name)
    (hash-ref! includes name
               (lambda ()
                 (define f (build-path src "_includes" name))
                 (and (file-exists? f) (parse-liquid (file->string f))))))
  (define warnings (make-hash))
  (define-values (pages copied)
    (for/fold ([pages 0] [copied 0]) ([rel (in-list (site-files src))] #:when (only rel))
      (define from (build-path src rel))
      (define text (file->bytes from))
      (define fm (and (front-matter? text) (front-matter-split (bytes->string/utf-8 text #\?))))
      (cond
        [fm
         (define out-rel (if (regexp-match? #rx"[.]md$" (path->string rel))
                             (path-replace-extension rel #".html")
                             rel))
         (define ctx (liquid-context (page-globals data rel (car fm)) include-of markdown (box '())))
         (define html
           (with-handlers ([exn:fail:liquid? (lambda (e) (note! warnings (format "~a: ~a" rel (exn-message e))) "")])
             (render-liquid (cdr fm) ctx)))
         (for ([w (in-list (unbox (liquid-context-warnings ctx)))]) (note! warnings w))
         (write-out (build-path dst out-rel)
                    (string->bytes/utf-8
                     (if (regexp-match? #rx"[.]md$" (path->string rel)) (markdown html) html)))
         (values (add1 pages) copied)]
        [else
         (write-out (build-path dst rel) text)
         (values pages (add1 copied))])))
  (report pages copied
          (sort (hash->list warnings) > #:key cdr)
          (/ (- (current-inexact-milliseconds) start) 1000.0)))

(define (note! table w) (hash-update! table w add1 0))

;; site-files : path -> (listof path)   relative paths of the files Jekyll writes, sorted
(define (site-files src)
  (sort
   (for/list ([f (in-directory src (lambda (d) (not (hidden? d))))]
              #:when (file-exists? f)
              #:unless (hidden? f))
     (find-relative-path (simple-form-path src) (simple-form-path f)))
   string<? #:key path->string))

(define (hidden? p)
  (define-values (_b name _d) (split-path p))
  (regexp-match? #rx"^[_.]" (path->string name)))

;; front-matter? : bytes -> boolean
(define (front-matter? b) (regexp-match? #rx#"^---[ \t]*\r?\n" b))

;; front-matter-split : string -> (cons hasheq string)   the front matter's keys (simple `key: value`
;; lines; the IG Publisher writes none) and the rest
(define (front-matter-split s)
  (match (regexp-match #px"^---[ \t]*\r?\n(.*?)\r?\n?---[ \t]*\r?\n?(.*)$" s)
    [(list _ head body)
     (cons (for*/hasheq ([line (in-list (string-split head "\n"))]
                         [m (in-value (regexp-match #px"^([A-Za-z_][\\w-]*):\\s*(.*?)\\s*$" line))]
                         #:when m)
             (values (string->symbol (cadr m)) (unquote-yaml (caddr m))))
           body)]
    [_ (cons (hasheq) s)]))

(define (unquote-yaml v)
  (cond [(regexp-match #px"^\"(.*)\"$" v) => cadr]
        [(regexp-match #px"^'(.*)'$" v) => cadr]
        [(equal? v "true") #t]
        [(equal? v "false") #f]
        [else v]))

;; read-site-data : path -> hasheq   `_data/<name>.json` as `<name>`
(define (read-site-data src)
  (define dir (build-path src "_data"))
  (if (directory-exists? dir)
      (for/hasheq ([f (in-list (directory-list dir #:build? #t))]
                   #:when (regexp-match? #rx"[.]json$" (path->string f)))
        (values (string->symbol (path->string (path-replace-extension (file-name-from-path f) #"")))
                (call-with-input-file f read-json)))
      (hasheq)))

;; page-globals : hasheq path hasheq -> mutable-hasheq   what a page's Liquid sees
(define (page-globals data rel front)
  (define p (path->string rel))
  (define page
    (for/fold ([h (hasheq 'path p
                          'url (string-append "/" (regexp-replace #rx"[.]md$" p ".html"))
                          'name (path->string (file-name-from-path rel)))])
              ([(k v) (in-hash front)])
      (hash-set h k v)))
  (make-hasheq (list (cons 'site (hasheq 'data data)) (cons 'page page))))

;; write-out : path bytes -> void
(define (write-out f b)
  (define-values (dir _n _d) (split-path f))
  (when (path? dir) (make-directory* dir))
  (call-with-output-file f (lambda (o) (write-bytes b o)) #:exists 'truncate/replace))

(module+ test
  (require rackunit)
  (check-equal? (front-matter-split "---\n---\nbody") (cons (hasheq) "body"))
  (check-equal? (front-matter-split "---\ntitle: \"A\"\nn: x\n---\nb") (cons (hasheq 'title "A" 'n "x") "b"))
  ;; a small site: a page with an include and site.data, a static file, a hidden folder
  (define src (make-temporary-file "site~a" 'directory))
  (define dst (make-temporary-file "out~a" 'directory))
  (make-directory* (build-path src "_includes"))
  (make-directory* (build-path src "_data"))
  (make-directory* (build-path src "en"))
  (with-output-to-file (build-path src "_includes" "hi.html") (lambda () (display "Hi {{include.who}}")))
  (with-output-to-file (build-path src "_data" "info.json") (lambda () (display "{\"title\":\"Guide\"}")))
  (with-output-to-file (build-path src "en" "index.html")
    (lambda () (display "---\n---\n{{site.data.info.title}}: {% include hi.html who='you' %} ({{page.path}})")))
  (with-output-to-file (build-path src "logo.png") (lambda () (display "PNG")))
  (define r (build-site src dst))
  (check-equal? (file->string (build-path dst "en" "index.html")) "Guide: Hi you (en/index.html)")
  (check-equal? (file->string (build-path dst "logo.png")) "PNG")
  (check-false (directory-exists? (build-path dst "_includes")))
  (check-equal? (list (report-pages r) (report-copied r)) '(1 1))
  (delete-directory/files src)
  (delete-directory/files dst))
