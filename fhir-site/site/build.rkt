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
;;;   A Report is (report pages copied warnings seconds from-base includes reads): pages rendered,
;;;   files copied, what Liquid said (unknown filters, includes not found) with how often, the time
;;;   taken, what came from the base, and for each page rendered the include files it asked for,
;;;   found or not, and what it looked up in `site.data` (`watched`, below): a page is the same
;;;   while its source, those files and those values are.

(require racket/file racket/path racket/string racket/list racket/match json
         "liquid.rkt" (only-in fhir/serialize/fast-json fast-read-json))

(provide build-site (struct-out report) read-site-data front-matter-split)

(struct report (pages copied warnings seconds from-base includes reads) #:transparent)

;; build-site : path path #:markdown (string -> string) #:only (path -> boolean) -> Report
;; every page of `src` rendered into `dst`, every other file copied. `only` keeps the files to
;; write (a relative path), for a part of a site.
;; `#:base`: a second source under this one — a file, an include or a `_data` file is `src`'s when
;; `src` has it, else the base's (a site whose parts come from two places, nothing copied)
(define (build-site src dst #:markdown [markdown (lambda (s) s)] #:only [only (lambda (_) #t)] #:base [base #f])
  (define start (current-inexact-milliseconds))
  (define own-data (read-site-data src))
  (define base-data (if base (read-site-data base #:but own-data) (hasheq)))
  (define data (for/fold ([d base-data]) ([(k v) (in-hash own-data)]) (hash-set d k v)))
  ;; what the page being rendered looks up in `site.data`
  (define looked-up (box (make-hash)))
  (define seen-data (watched data (lambda (file key) (hash-set! (unbox looked-up) (cons file key) #t))))
  (define page-reads (make-hash))
  (define includes (make-hash))
  (define base-includes 0)
  (define (include-of name)
    (hash-ref! includes name
               (lambda ()
                 (define f (let ([own (build-path src "_includes" name)])
                             (if (or (not base) (file-exists? own)) own (build-path base "_includes" name))))
                 (and (file-exists? f)
                      (begin (unless (or (not base) (file-exists? (build-path src "_includes" name)))
                               (set! base-includes (add1 base-includes)))
                             (parse-liquid/bytes (file->bytes f)))))))
  (define warnings (make-hash))
  (define page-includes (make-hash))
  (define own-files (site-files src))
  (define files
    (if base
        (let ([own (for/hash ([r (in-list own-files)]) (values r #t))])
          (sort (append own-files (filter (lambda (r) (not (hash-ref own r #f))) (site-files base))) string<? #:key path->string))
        own-files))
  (define own? (if base (let ([own (for/hash ([r (in-list own-files)]) (values r #t))]) (lambda (r) (hash-ref own r #f))) (lambda (r) #t)))
  (define-values (pages copied)
    (for/fold ([pages 0] [copied 0]) ([rel (in-list files)] #:when (only rel))
      (define from (build-path (if (own? rel) src base) rel))
      (define fm (and (front-matter? (file-head from))
                      (front-matter-split (bytes->string/utf-8 (file->bytes from) #\?))))
      (cond
        [fm
         (define out-rel (if (regexp-match? #rx"[.]md$" (path->string rel))
                             (path-replace-extension rel #".html")
                             rel))
         (define asked (make-hash))
         (set-box! looked-up (make-hash))
         (define ctx (liquid-context (page-globals seen-data rel (car fm))
                                     (lambda (name) (hash-set! asked name #t) (include-of name))
                                     markdown (box '())))
         (define md? (regexp-match? #rx"[.]md$" (path->string rel)))
         (define html
           (with-handlers ([exn:fail:liquid? (lambda (e) (note! warnings (format "~a: ~a" rel (exn-message e))) #"")])
             (render-template/bytes (parse-liquid (cdr fm)) ctx)))
         (for ([w (in-list (unbox (liquid-context-warnings ctx)))]) (note! warnings w))
         (hash-set! page-includes (path->string rel) (hash-keys asked))
         (hash-set! page-reads (path->string rel) (hash-keys (unbox looked-up)))
         (write-out (build-path dst out-rel)
                    (if md? (string->bytes/utf-8 (markdown (bytes->string/utf-8 html #\?))) html))
         (values (add1 pages) copied)]
        [else
         (copy-out from (build-path dst rel))
         (values pages (add1 copied))])))
  (report pages copied
          (sort (hash->list warnings) > #:key cdr)
          (/ (- (current-inexact-milliseconds) start) 1000.0)
          ;; what came from the base: its files written (rendered or copied), the include files
          ;; read from it, its `_data` files
          (list (for/sum ([rel (in-list files)] #:when (only rel)) (if (own? rel) 0 1))
                base-includes
                (hash-count base-data))
          (for/hash ([(k v) (in-hash page-includes)]) (values k v))
          (for/hash ([(k v) (in-hash page-reads)]) (values k v))))

;; watched : hasheq (symbol symbol|#t -> void) -> hasheq   `site.data` with each look-up told: a key
;; of a file that is an object as (file key) — found or not —, a file read any other way (one that
;; is no object, an object gone through key by key, its `size`) as (file #t), the files gone
;; through as ('* #t). The values are the data's own (a chaperone tells and changes nothing).
;; Not told, for nothing here can see it: how many keys an object has, asked without a look-up.
(define (watched data tell)
  (define (as-is h k v) v)
  (define files
    (for/hasheq ([(name v) (in-hash data)] #:when (and (hash? v) (immutable? v)))
      (values name
              (chaperone-hash v
                              (lambda (h k) (tell name (if (eq? k 'size) #t k)) (values k as-is))
                              (lambda (h k v) (values k v))
                              (lambda (h k) k)
                              (lambda (h k) (tell name #t) k)))))
  (chaperone-hash data
                  (lambda (h k)
                    (unless (hash-ref files k #f) (tell k #t))
                    (values k (lambda (h k v) (hash-ref files k v))))
                  (lambda (h k v) (values k v))
                  (lambda (h k) k)
                  (lambda (h k) (tell '* #t) k)))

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
  (match (front-matter-bounds s)
    [(list head-start head-end body-start)
     (cons (for*/hasheq ([line (in-list (string-split (substring s head-start head-end) "\n"))]
                         [m (in-value (regexp-match #px"^([A-Za-z_][\\w-]*):\\s*(.*?)\\s*$" line))]
                         #:when m)
             (values (string->symbol (cadr m)) (unquote-yaml (caddr m))))
           (substring s body-start))]
    [_ (cons (hasheq) s)]))

;; front-matter-bounds : string -> (list natural natural natural)|#f   where the front matter's
;; lines begin and end, and where the body begins: the text between a first line `---` and the
;; next line that is `---` (trailing blanks allowed)
(define (front-matter-bounds s)
  (define first (regexp-match-positions #px"^---[ \t]*\r?\n" s))
  (and first
       (let loop ([i (cdar first)])
         (define at (and (< i (string-length s)) (regexp-match-positions #px"^---[ \t]*(?:\r?\n|$)" s i)))
         (cond
           [at (list (cdar first) (max (cdar first) (sub1 i)) (cdar at))]
           [else (define nl (let find ([k i]) (cond [(>= k (string-length s)) #f]
                                                    [(char=? (string-ref s k) #\newline) k]
                                                    [else (find (add1 k))])))
                 (and nl (loop (add1 nl)))]))))

(define (unquote-yaml v)
  (cond [(regexp-match #px"^\"(.*)\"$" v) => cadr]
        [(regexp-match #px"^'(.*)'$" v) => cadr]
        [(equal? v "true") #t]
        [(equal? v "false") #f]
        [else v]))

;; read-site-data : path -> hasheq   `_data/<name>.json` as `<name>`
;; (`#:but`: names already read from a source laid over this one: those files are not read)
(define (read-site-data src #:but [but (hasheq)])
  (define dir (build-path src "_data"))
  (if (directory-exists? dir)
      (for*/hasheq ([f (in-list (directory-list dir #:build? #t))]
                    #:when (regexp-match? #rx"[.]json$" (path->string f))
                    [name (in-value (string->symbol (path->string (path-replace-extension (file-name-from-path f) #""))))]
                    #:unless (hash-has-key? but name))
        (values name (call-with-input-file f fast-read-json)))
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

;; file-head : path -> bytes   a file's first bytes, enough to see front matter
(define (file-head f) (call-with-input-file f (lambda (i) (let ([b (read-bytes 8 i)]) (if (eof-object? b) #"" b)))))

;; copy-out : path path -> void   a file copied as it is
(define (copy-out from to)
  (define-values (dir _n _d) (split-path to))
  (when (path? dir) (make-directory* dir))
  (copy-file from to #t))

;; write-out : path bytes -> void
(define (write-out f b)
  (define-values (dir _n _d) (split-path f))
  (when (path? dir) (make-directory* dir))
  (call-with-output-file f (lambda (o) (write-bytes b o)) #:exists 'truncate/replace))

(module+ test
  (require rackunit)
  (check-equal? (front-matter-split "---\n---\nbody") (cons (hasheq) "body"))
  (check-equal? (front-matter-split "---\ntitle: \"A\"\nn: x\n---\nb") (cons (hasheq 'title "A" 'n "x") "b"))
  (check-equal? (front-matter-split "---\r\nn: x\r\n---\r\nb\n---\nc") (cons (hasheq 'n "x") "b\n---\nc"))
  (check-equal? (front-matter-split "---\nn: x\n") (cons (hasheq) "---\nn: x\n"))
  (check-equal? (front-matter-split "---\n---") (cons (hasheq) ""))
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
  ;; what the page asked for: its include, and one key of one data file
  (check-equal? (hash-ref (report-includes r) "en/index.html") '("hi.html"))
  (check-equal? (hash-ref (report-reads r) "en/index.html") (list (cons 'info 'title)))
  ;; each way of looking into site.data is told: a key found or not, a file that is no object or
  ;; is not there, an object gone through, its size
  (let* ([told '()]
         [d (watched (hasheq 'a (hasheq 'x 1 'y 2) 'l '(1 2)) (lambda (f k) (set! told (cons (cons f k) told))))]
         [asked (lambda (thunk) (set! told '()) (thunk) (reverse told))])
    (check-equal? (asked (lambda () (hash-ref (hash-ref d 'a) 'x))) '((a . x)))
    (check-equal? (asked (lambda () (hash-ref (hash-ref d 'a) 'z #f))) '((a . z)))
    (check-equal? (asked (lambda () (hash-has-key? (hash-ref d 'a) 'size))) '((a . #t)))
    (check-equal? (asked (lambda () (hash-ref d 'l))) '((l . #t)))
    (check-equal? (asked (lambda () (hash-ref d 'none #f))) '((none . #t)))
    (check-not-false (member '(a . #t) (asked (lambda () (for ([(k v) (in-hash (hash-ref d 'a))]) k)))))
    (check-not-false (member '(* . #t) (asked (lambda () (hash-keys d)))))
    (check-equal? (hash-ref (hash-ref d 'a) 'y) 2))
  (delete-directory/files src)
  (delete-directory/files dst))
