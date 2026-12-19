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
;;;   A Source is a site's source opened (`open-source`): its folder and the base's under it,
;;;   `site.data` (and the same told of each look-up, with what the page being rendered has looked
;;;   up so far), and the includes parsed so far, by path.
;;;   A File is (cons rel own?): a file of the site by its relative path, a string, and whether it
;;;   is the source's own or the base's.
;;;   A Report is (report pages copied warnings seconds from-base includes reads): pages rendered,
;;;   files copied, what Liquid said (unknown filters, includes not found) with how often, the time
;;;   taken, what came from the base (how many files written, the include files read, by name,
;;;   and how many data files), and for each
;;;   page rendered the include files it asked for, found or not, and what it looked up in
;;;   `site.data` (`watched`, below): a page is the same while its source, those files and those
;;;   values are. A Report is plain data (a prefab): a worker process hands one back.
;;;
;;; A site is rendered whole by `build-site`, or in parts: `open-source`, then `render-files` for
;;; any of its `source-files` — in this process or, the pages being independent of one another,
;;; in several (build-project.rkt) — and the parts' Reports as one by `merge-reports`.

(require racket/file racket/path racket/string racket/list racket/match json
         "liquid.rkt" (only-in fhir/serialize/fast-json fast-read-json))

(provide build-site open-source source? source-files page-file? render-files merge-reports
         (struct-out report) read-site-data front-matter-split)

(struct report (pages copied warnings seconds from-base includes reads) #:prefab)
(struct source (src base data seen looked-up includes base-read base-data))

;; build-site : path path #:markdown (string -> string) #:only (path -> boolean) #:base path|#f -> Report
;; every page of `src` rendered into `dst`, every other file copied. `only` keeps the files to
;; write (a relative path), for a part of a site.
;; `#:base`: a second source under this one — a file, an include or a `_data` file is `src`'s when
;; `src` has it, else the base's (a site whose parts come from two places, nothing copied)
(define (build-site src dst #:markdown [markdown (lambda (s) s)] #:only [only (lambda (_) #t)] #:base [base #f])
  (define s (open-source src #:base base))
  (render-files s dst
                (filter (lambda (f) (only (string->path (car f)))) (source-files s))
                #:markdown markdown))

;; open-source : path #:base path|#f -> Source   the site's data read; nothing else yet
(define (open-source src #:base [base #f])
  (define own-data (read-site-data src))
  (define base-data (if base (read-site-data base #:but own-data) (hasheq)))
  (define data (for/fold ([d base-data]) ([(k v) (in-hash own-data)]) (hash-set d k v)))
  (define looked-up (box (make-hash)))
  (source src base data
          (watched data (lambda (file key) (hash-set! (unbox looked-up) (cons file key) #t)))
          looked-up (make-hash) (make-hash) (hash-count base-data)))

;; source-files : Source -> (listof File)   the files Jekyll writes, sorted by path: the source's
;; own, and the base's that the source does not have — but the official run's own products that
;; it leaves in its pages folder (`run-products`), which are of the official site, not this one
(define (source-files s)
  (define own (map path->string (site-files (source-src s))))
  (define own? (for/hash ([rel (in-list own)]) (values rel #t)))
  (define under
    (if (source-base s)
        (for/list ([rel (in-list (map path->string (site-files (source-base s))))]
                   #:unless (or (hash-ref own? rel #f) (member rel run-products)))
          rel)
        '()))
  (sort (append (for/list ([rel (in-list own)]) (cons rel #t)) (for/list ([rel (in-list under)]) (cons rel #f)))
        string<? #:key car))

;; run-products : (listof string)   what the IG Publisher writes into its pages folder as it ends a
;; run (the whole site as one archive: Publisher's "Build final .zip", into its temp folder)
(define run-products '("full-ig.zip"))

;; file-path : Source File -> path   where a file is read from
(define (file-path s f) (build-path (if (cdr f) (source-src s) (source-base s)) (car f)))

;; page-file? : Source File -> boolean   whether a file is a page: it begins with front matter
(define (page-file? s f) (front-matter? (file-head (file-path s f))))

;; include-of : Source string -> Template|#f   an include file, parsed once: the source's own, else
;; the base's
(define (include-of s name)
  (hash-ref! (source-includes s) name
             (lambda ()
               (define own (build-path (source-src s) "_includes" name))
               (define own? (or (not (source-base s)) (file-exists? own)))
               (define f (if own? own (build-path (source-base s) "_includes" name)))
               (and (file-exists? f)
                    (begin (unless own? (hash-set! (source-base-read s) name #t))
                           (parse-liquid/bytes (file->bytes f)))))))

;; render-files : Source path (listof File) #:markdown (string -> string) -> Report
;; these files written into `dst`: a page rendered, any other file copied
(define (render-files s dst files #:markdown [markdown (lambda (s) s)])
  (define start (current-inexact-milliseconds))
  (define warnings (make-hash))
  (define page-includes (make-hash))
  (define page-reads (make-hash))
  (define-values (pages copied)
    (for/fold ([pages 0] [copied 0]) ([f (in-list files)])
      (define rel (car f))
      (define from (file-path s f))
      (cond
        [(front-matter? (file-head from))
         (define-values (asked looked-up) (render-page! s from rel (build-path dst (written-as rel)) markdown warnings))
         (hash-set! page-includes rel asked)
         (hash-set! page-reads rel looked-up)
         (values (add1 pages) copied)]
        [else
         (copy-out from (build-path dst rel))
         (values pages (add1 copied))])))
  (report pages copied
          (sort (hash->list warnings) > #:key cdr)
          (/ (- (current-inexact-milliseconds) start) 1000.0)
          (list (for/sum ([f (in-list files)]) (if (cdr f) 0 1))
                (sort (hash-keys (source-base-read s)) string<?)
                (source-base-data s))
          (for/hash ([(k v) (in-hash page-includes)]) (values k v))
          (for/hash ([(k v) (in-hash page-reads)]) (values k v))))

;; written-as : string -> string   the path a page is written at (`.md` as `.html`)
(define (written-as rel) (if (markdown-page? rel) (regexp-replace #rx"[.]md$" rel ".html") rel))
(define (markdown-page? rel) (regexp-match? #rx"[.]md$" rel))

;; render-page! : Source path string path (string -> string) mutable-hash -> (values (listof string) (listof Read))
;; one page rendered and written; a page Liquid refuses is written empty and the refusal noted.
;; Answers the include files the page asked for and what it looked up in `site.data`.
(define (render-page! s from rel to markdown warnings)
  (define fm (front-matter-split (bytes->string/utf-8 (file->bytes from) #\?)))
  (define asked (make-hash))
  (set-box! (source-looked-up s) (make-hash))
  (define ctx (liquid-context (page-globals (source-seen s) (string->path rel) (car fm))
                              (lambda (name) (hash-set! asked name #t) (include-of s name))
                              markdown (box '())))
  (define html
    (with-handlers ([exn:fail:liquid? (lambda (e) (note! warnings (format "~a: ~a" rel (exn-message e))) #"")])
      (render-template/bytes (parse-liquid (cdr fm)) ctx)))
  (for ([w (in-list (unbox (liquid-context-warnings ctx)))]) (note! warnings w))
  (write-out to (if (markdown-page? rel) (string->bytes/utf-8 (markdown (bytes->string/utf-8 html #\?))) html))
  (values (hash-keys asked) (hash-keys (unbox (source-looked-up s)))))

;; merge-reports : (listof Report) number -> Report   the Reports of a site's parts as the site's:
;; the counts added, the warnings added by their text, the base's include files read by any part,
;; each page's record kept (a page is in one part), and the seconds given (the parts may have
;; been rendered side by side)
(define (merge-reports reports seconds)
  (define warnings (make-hash))
  (for* ([r (in-list reports)] [w (in-list (report-warnings r))])
    (hash-update! warnings (car w) (lambda (n) (+ n (cdr w))) 0))
  (define (joined field) (for*/hash ([r (in-list reports)] [(k v) (in-hash (field r))]) (values k v)))
  (define (from-base i) (map (lambda (r) (list-ref (report-from-base r) i)) reports))
  (report (apply + (map report-pages reports))
          (apply + (map report-copied reports))
          (sort (hash->list warnings) > #:key cdr)
          seconds
          (list (apply + (from-base 0))
                (sort (remove-duplicates (append* (from-base 1))) string<?)
                (apply max 0 (from-base 2)))
          (joined report-includes)
          (joined report-reads)))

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

;; note! : mutable-hash string -> void   one more of a warning
(define (note! table w) (hash-update! table w add1 0))

;; site-files : path -> (listof path)   relative paths of the files Jekyll writes, sorted
(define (site-files src)
  (sort
   (for/list ([f (in-directory src (lambda (d) (not (hidden? d))))]
              #:when (file-exists? f)
              #:unless (hidden? f))
     (find-relative-path (simple-form-path src) (simple-form-path f)))
   string<? #:key path->string))

;; hidden? : path -> boolean   a file or folder Jekyll does not write: its name begins with `_` or `.`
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

;; unquote-yaml : string -> string|boolean   a front-matter value: without its quotes, or the
;; boolean it spells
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
  ;; a site rendered in parts is the site: the same files, and the parts' Reports as one
  (let* ([dst2 (make-temporary-file "out~a" 'directory)]
         [s (open-source src)]
         [files (source-files s)]
         [pages (filter (lambda (f) (page-file? s f)) files)]
         [others (filter (lambda (f) (not (page-file? s f))) files)]
         [parts (list (render-files s dst2 pages) (render-files (open-source src) dst2 others))])
    (check-equal? files '(("en/index.html" . #t) ("logo.png" . #t)))
    (check-equal? pages '(("en/index.html" . #t)))
    (check-equal? (file->string (build-path dst2 "en" "index.html")) (file->string (build-path dst "en" "index.html")))
    (check-equal? (file->string (build-path dst2 "logo.png")) "PNG")
    (check-equal? (struct-copy report (merge-reports parts 0) [seconds 0]) (struct-copy report r [seconds 0]))
    (delete-directory/files dst2))
  ;; two parts that each read the base's `x.html` read one file of the base
  (check-equal? (merge-reports (list (report 1 0 '(("w" . 2)) 1.0 '(1 ("x.html") 3) (hash "a" '()) (hash "a" '((info . title))))
                                     (report 2 1 '(("w" . 1) ("v" . 4)) 2.0 '(0 ("x.html" "y.html") 3) (hash "b" '("i")) (hash)))
                               5)
                (report 3 1 '(("v" . 4) ("w" . 3)) 5 '(1 ("x.html" "y.html") 3) (hash "a" '() "b" '("i")) (hash "a" '((info . title)))))
  (delete-directory/files src)
  (delete-directory/files dst))
