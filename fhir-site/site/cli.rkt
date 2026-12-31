#lang racket/base
;;; cli.rkt — `raco fhir-site`: an implementation guide's site from its project directory.
;;;
;;;   raco fhir-site build <project> [-o <out>] [--jobs n] [--snapshots own|published]
;;;                                  [--shell own|template] [--full] [--full-ig-zip]
;;;
;;; <project> is a guide's directory (project.rkt says what it holds); the site is written to
;;; <out>/site (default: <project>/fhir-site). The summary says what was made here, what was taken
;;; from an official run found in the project, and how long each part took. Usage errors: exit 2.

(require racket/list racket/string racket/format
         fhir/site/build-project (only-in fhir/parallel default-workers))

(provide main)

(define usage
  (string-append
   "usage: raco fhir-site build <project> [-o <out>] [--jobs n] [--snapshots own|published]\n"
   "                            [--shell own|template] [--full] [--full-ig-zip]\n"
   "  <project>    a guide's folder: sushi-config.yaml, input/, and fsh-generated/resources,\n"
   "               which `fsh <project> -o <project>/fsh-generated/resources` writes from input/fsh\n"
   "  -o <out>     where the site goes (<out>/site; default <project>/fhir-site)\n"
   "  --jobs n     worker processes for the fragments and the pages (default: one per core)\n"
   "  --snapshots  own: each profile drawn from the snapshot generated here (the default);\n"
   "               published: from the one an official run wrote into <project>/output\n"
   "  --shell      own: fhir-site's page frame and look, with no logo (the default);\n"
   "               template: the guide template's header, footer and look as they are\n"
   "  --full       make everything, whatever the last build into <out> left\n"
   "  --full-ig-zip  also write full-ig.zip, the whole site as one download (adds seconds)\n"
   "Building into the same <out> again makes only what a change since reaches.\n"))

;; A Command is (list 'build project Settings) | (list 'help) | (list 'error message).
;; A Settings is a hasheq of what a build is asked: 'out, 'jobs, 'snapshots, 'shell, 'full?, 'zip-site?.
;; An Option is (option flags key read problem): the words that name it, the key of Settings it
;; sets, how the word after it is read (to a value, or #f when it does not read; #f itself for an
;; option that takes no word and is #t when given), and what to say when that word is not there
;; or does not read.
(struct option (flags key read problem))

;; one-of : (listof string) -> (string -> symbol|#f)   one of these words, as a symbol
(define (one-of words) (lambda (s) (and (member s words) (string->symbol s))))

(define options
  (list (option '("-o" "--out") 'out values "-o needs a directory")
        (option '("--jobs") 'jobs (lambda (s) (let ([n (string->number s)]) (and (exact-positive-integer? n) n)))
                "--jobs needs a whole number of 1 or more")
        (option '("--snapshots") 'snapshots (one-of '("own" "published")) "--snapshots is own or published")
        (option '("--shell") 'shell (one-of '("own" "template")) "--shell is own or template")
        (option '("--full") 'full? #f #f)
        (option '("--full-ig-zip") 'zip-site? #f #f)))

;; settings : string hasheq -> Settings   what was given, and the default of each thing that was not
(define (settings project given)
  (hasheq 'out (hash-ref given 'out (lambda () (path->string (build-path project "fhir-site"))))
          'jobs (hash-ref given 'jobs default-workers)
          'snapshots (hash-ref given 'snapshots 'own)
          'shell (hash-ref given 'shell 'own)
          'full? (hash-ref given 'full? #f)
          'zip-site? (hash-ref given 'zip-site? #f)))

;; parse-args : (listof string) -> Command
(define (parse-args args)
  (cond
    [(or (null? args) (member (car args) '("-h" "--help"))) (list 'help)]
    [(not (equal? (car args) "build")) (list 'error (format "unknown command `~a`" (car args)))]
    [else
     (let loop ([rest (cdr args)] [project #f] [given (hasheq)])
       (define o (and (pair? rest) (findf (lambda (o) (member (car rest) (option-flags o))) options)))
       (cond
         [(null? rest) (if project (list 'build project (settings project given)) (list 'error "no project directory given"))]
         [(member (car rest) '("-h" "--help")) (list 'help)]
         [(and o (not (option-read o))) (loop (cdr rest) project (hash-set given (option-key o) #t))]
         [o (define value (and (pair? (cdr rest)) ((option-read o) (cadr rest))))
            (if value
                (loop (cddr rest) project (hash-set given (option-key o) value))
                (list 'error (option-problem o)))]
         [(string-prefix? (car rest) "-") (list 'error (format "unknown option `~a`" (car rest)))]
         [project (list 'error (format "one project directory is built at a time (got `~a` and `~a`)" project (car rest)))]
         [else (loop (cdr rest) (car rest) given)]))]))

;; seconds : real -> string
(define (seconds s) (~r s #:precision '(= 1)))

;; summary : string string Built -> string   what a build did, as the command prints it
(define (summary project out b)
  (define o (built-official b))
  (define total (for/sum ([p (in-list (built-phases b))]) (cdr p)))
  (string-append
   (format "~a -> ~a\n" project (path->string (build-path out "site")))
   (format "  ~a pages rendered, ~a files copied\n" (built-pages b) (built-copied b))
   (format "  made here: ~a fragments~a, ~a page stubs, ~a data files\n" (built-fragments b)
           (if (zero? (built-kept b)) "" (format " (~a kept from the last build)" (built-kept b)))
           (built-stubs b) (built-data b))
   (if (zero? (+ (official-pages o) (official-includes o) (official-data o)))
       ""
       (format "  taken from the official run (~a): ~a files, ~a includes, ~a data files\n"
               (path->string (build-path project "temp" "pages")) (official-pages o) (official-includes o) (official-data o)))
   (let ([ws (built-warnings b)])
     (if (null? ws)
         ""
         (string-append
          (format "  ~a warnings (~a kinds)~a\n" (for/sum ([w (in-list ws)]) (cdr w)) (length ws) (if (> (length ws) 5) ", the commonest:" ":"))
          (apply string-append (for/list ([w (in-list (take ws (min 5 (length ws))))]) (format "    x~a ~a\n" (cdr w) (car w)))))))
   (format "  ~a s (~a)\n" (seconds total)
           (string-join (for/list ([p (in-list (built-phases b))]) (format "~a ~a" (car p) (seconds (cdr p)))) ", "))))

;; main : string … -> void
(define (main . args)
  (define c (parse-args args))
  (case (car c)
    [(help) (display usage)]
    [(error) (eprintf "fhir-site: ~a\n~a" (cadr c) usage) (exit 2)]
    [(build)
     (define project (second c))
     (unless (directory-exists? project)
       (eprintf "fhir-site: cannot read ~a\n" project) (exit 2))
     (unless (directory-exists? (build-path project "fsh-generated" "resources"))
       (eprintf (string-append "fhir-site: ~a has no fsh-generated/resources: compile the guide first\n"
                               "  fsh ~a -o ~a\n")
                project project (path->string (build-path project "fsh-generated" "resources")))
       (exit 2))
     (define asked (third c))
     (define b (build-project project (hash-ref asked 'out)
                              #:jobs (hash-ref asked 'jobs) #:snapshots (hash-ref asked 'snapshots)
                              #:full? (hash-ref asked 'full?) #:shell (hash-ref asked 'shell)
                              #:zip-site? (hash-ref asked 'zip-site?)))
     (display (summary project (hash-ref asked 'out) b))]))

(module+ main
  (apply main (vector->list (current-command-line-arguments))))

(module+ test
  (require rackunit)
  (check-equal? (parse-args '()) '(help))
  (check-equal? (parse-args '("build" "g" "-o" "out" "--jobs" "2"))
                (list 'build "g" (hasheq 'out "out" 'jobs 2 'snapshots 'own 'shell 'own 'full? #f 'zip-site? #f)))
  (check-equal? (parse-args '("build" "g" "--full" "--out" "out" "--jobs" "2"))
                (list 'build "g" (hasheq 'out "out" 'jobs 2 'snapshots 'own 'shell 'own 'full? #t 'zip-site? #f)))
  (check-equal? (parse-args '("build" "--snapshots" "published" "--shell" "template" "g" "--jobs" "1"))
                (list 'build "g" (hasheq 'out (path->string (build-path "g" "fhir-site")) 'jobs 1 'snapshots 'published
                                         'shell 'template 'full? #f 'zip-site? #f)))
  (check-equal? (hash-ref (third (parse-args '("build" "g"))) 'jobs) (default-workers))
  (check-equal? (parse-args '("build" "g" "--help")) '(help))
  ;; an option's word missing, or one that does not read
  (check-equal? (parse-args '("build" "g" "-o")) '(error "-o needs a directory"))
  (check-equal? (parse-args '("build" "g" "--shell" "mine")) '(error "--shell is own or template"))
  (check-equal? (hash-ref (caddr (parse-args '("build" "g" "--full-ig-zip"))) 'zip-site?) #t)
  (check-equal? (parse-args '("build" "g" "--snapshots")) '(error "--snapshots is own or published"))
  (check-equal? (car (parse-args '("build"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "--jobs" "0"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "h"))) 'error)
  (check-equal? (car (parse-args '("render" "g"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "--frob"))) 'error)
  (check-true (regexp-match? #rx"made here: 3 fragments, 2 page stubs, 1 data files"
                             (summary "g" "o" (built 3 0 2 1 4 5 (official 0 0 0) '() '(("guide" . 0.5))))))
  (check-true (regexp-match? #rx"made here: 3 fragments \\(7 kept from the last build\\)"
                             (summary "g" "o" (built 3 7 2 1 4 5 (official 0 0 0) '() '(("guide" . 0.5)))))))
