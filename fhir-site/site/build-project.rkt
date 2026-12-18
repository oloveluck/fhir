#lang racket/base
;;; build-project.rkt — an implementation guide's site built whole, by one call.
;;;
;;;   (build-project <project> <out>)        raco fhir-site build <project> -o <out>
;;;
;;; A project is a guide's directory as project.rkt reads it. The build writes, under <out>:
;;;   pages/          the site's source, as the IG Publisher hands one to Jekyll: `_data/*.json`,
;;;                   a page stub for each page, `_includes/` with each resource's fragments
;;;   site/           the pages rendered (build.rkt: Liquid and Markdown)
;;;   .fhir-site/     what this build wrote, for the next one
;;;
;;; What this toolkit does not make yet — the template's own files, the fragment kinds with no
;;; generator here (fragment-features.rkt lists them), the pages of the XML and Turtle views — is
;;; taken from the official run's site source when the project holds one (<project>/temp/pages),
;;; read in place and never copied, and COUNTED in the answer: a Built says how many pages,
;;; fragments and data files were the official run's. With no official run the site holds what is
;;; made here, and a page that includes something else says so in the warnings.
;;;
;;; The fragments are most of a build's work and each resource's are made apart from every other's,
;;; so with `#:jobs n` they are made by n worker processes (fhir/parallel), each of which opens the
;;; project itself; the answer is the same files.
;;;
;;; Data:
;;;   A Built is (built fragments stubs data pages copied official warnings phases): how many
;;;   fragments, page stubs and data files were made here; pages rendered and files copied; an
;;;   Official — (official pages includes data): the pages, include files and data files taken from
;;;   the official run — ; Liquid's warnings (text . count); and the seconds each phase took
;;;   (name . seconds), in order.

(require racket/contract racket/file racket/list racket/path racket/string json
         (only-in fhir/parallel make-worker-pool pool-map close-worker-pool)
         fhir/site/project fhir/site/build (only-in fhir/site/markdown markdown->html))

(provide (struct-out built) (struct-out official)
         (contract-out
          [build-project (->* (path-string? path-string?)
                              (#:jobs exact-positive-integer? #:snapshots (or/c 'own 'published))
                              built?)])
         fragment-writer)

(struct built (fragments stubs data pages copied official warnings phases) #:transparent)
(struct official (pages includes data) #:transparent)

;; write-if-changed! : path bytes -> boolean   the file holds these bytes; #t when it was written
(define (write-if-changed! f bs)
  (cond
    [(and (file-exists? f) (= (file-size f) (bytes-length bs)) (equal? (file->bytes f) bs)) #f]
    [else
     (let-values ([(dir name must-be-dir?) (split-path f)]) (when (path? dir) (make-directory* dir)))
     (call-with-output-file f #:exists 'truncate/replace (lambda (o) (write-bytes bs o)))
     #t]))

;; official-formats : path|#f -> (listof string)   the views the pages link: the official run's
;; pages name the XML and Turtle views as well when it wrote them
(define (official-formats base)
  (if (and base (for/or ([f (in-list (directory-list base))]) (regexp-match? #rx"[.]xml[.]html$" (path->string f))))
      '("xml" "json" "ttl")
      '("json")))

;; fragment-writer : (list dir snapshots formats includes) -> ((listof natural) -> (listof string))
;; in a worker process: the project opened once, then for each batch of resources (by their place
;; in the project's list) their fragments written, the names answered
(define (fragment-writer init)
  (define p (open-project (first init) #:snapshots (second init) #:formats (third init)))
  (define resources (list->vector (project-resources p)))
  (define includes (string->path (fourth init)))
  (lambda (indexes)
    (for*/list ([i (in-list indexes)] [f (in-list (project-fragments p (vector-ref resources i)))])
      (write-if-changed! (build-path includes (car f)) (string->bytes/utf-8 (cdr f)))
      (car f))))

;; batches : natural natural -> (listof (listof natural))   0 … n-1 in runs of at most `size`
(define (batches n size)
  (for/list ([start (in-range 0 n size)]) (range start (min n (+ start size)))))

;; build-project : path path #:jobs #:snapshots -> Built
(define (build-project dir out #:jobs [jobs 1] #:snapshots [snapshots 'own])
  (define phases '())
  (define (timed name thunk)
    (define t0 (current-inexact-milliseconds))
    (begin0 (thunk)
            (set! phases (cons (cons name (/ (- (current-inexact-milliseconds) t0) 1000.0)) phases))))
  (define base (let ([d (build-path dir "temp" "pages")]) (and (directory-exists? d) d)))
  (define formats (official-formats base))
  (define pages (build-path out "pages"))
  (define includes (build-path pages "_includes"))
  (make-directory* includes)
  (define p (timed "guide" (lambda () (open-project dir #:snapshots snapshots #:formats formats))))
  (define count (length (project-resources p)))
  ;; the fragments: here, or on worker processes (which start while this process goes on)
  (define init (list (path->string (path->complete-path dir)) snapshots formats
                     (path->string (path->complete-path includes))))
  (define pool (and (> jobs 1)
                    (make-worker-pool (list 'fhir/site/build-project 'fragment-writer) #:workers jobs #:init init)))
  (define fragment-names
    (if pool
        (let ([result #f])
          (define t (thread (lambda () (set! result (append* (pool-map pool (batches count 4)))))))
          (begin0 (lambda () (thread-wait t) (close-worker-pool pool) result)))
        #f))
  (define data
    (timed "data"
           (lambda ()
             (for/list ([d (in-list (project-data p #:run-facts? #t))])
               (write-if-changed! (build-path pages "_data" (car d)) (jsexpr->bytes (cdr d)))
               (car d)))))
  (define stubs
    (timed "stubs"
           (lambda ()
             (for/list ([s (in-list (project-stubs p))])
               (write-if-changed! (build-path pages (car s)) (string->bytes/utf-8 (cdr s)))
               (car s)))))
  (define fragments
    (timed "fragments"
           (lambda ()
             (if fragment-names
                 (fragment-names)
                 ((fragment-writer init) (range count))))))
  ;; what an earlier build wrote and this one did not is no part of the site
  (define state (build-path out ".fhir-site"))
  (define wrote (append (map (lambda (n) (string-append "_data/" n)) data) stubs
                        (map (lambda (n) (string-append "_includes/" n)) fragments)))
  (define before (let ([f (build-path state "files")]) (if (file-exists? f) (file->lines f) '())))
  (let ([now (for/hash ([w (in-list wrote)]) (values w #t))])
    (for ([b (in-list before)] #:unless (hash-ref now b #f))
      (define f (build-path pages b))
      (when (file-exists? f) (delete-file f))))
  (make-directory* state)
  (display-lines-to-file wrote (build-path state "files") #:exists 'truncate/replace)
  (define site (build-path out "site"))
  (define r (timed "pages" (lambda () (build-site pages site #:markdown markdown->html #:base base))))
  (built (length fragments) (length stubs) (length data) (report-pages r) (report-copied r)
         (let ([b (report-from-base r)]) (official (first b) (second b) (third b)))
         (report-warnings r) (reverse phases)))

(module+ test
  (require rackunit)
  (check-equal? (batches 5 2) '((0 1) (2 3) (4)))
  (check-equal? (batches 0 2) '())
  (check-equal? (official-formats #f) '("json"))
  (let ([d (make-temporary-file "fhir-site-w~a" 'directory)])
    (check-true (write-if-changed! (build-path d "a" "b.txt") #"x"))
    (check-false (write-if-changed! (build-path d "a" "b.txt") #"x"))
    (check-true (write-if-changed! (build-path d "a" "b.txt") #"y"))
    (check-equal? (file->bytes (build-path d "a" "b.txt")) #"y")
    (delete-directory/files d)))
