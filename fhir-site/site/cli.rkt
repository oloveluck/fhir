#lang racket/base
;;; cli.rkt — `raco fhir-site`: an implementation guide's site from its project directory.
;;;
;;;   raco fhir-site build <project> [-o <out>] [--jobs n] [--snapshots own|published]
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
   "  <project>    a guide's directory: fsh-generated/resources, template/, input/\n"
   "  -o <out>     where the site goes (<out>/site; default <project>/fhir-site)\n"
   "  --jobs n     worker processes for the fragments (default: one per core)\n"
   "  --snapshots  own: each profile drawn from the snapshot generated here (the default);\n"
   "               published: from the one an official run wrote into <project>/output\n"))

;; A Command is (list 'build project out jobs snapshots) | (list 'help) | (list 'error message)

;; parse-args : (listof string) -> Command
(define (parse-args args)
  (define (option-value rest name) (if (pair? (cdr rest)) (cadr rest) #f))
  (cond
    [(or (null? args) (member (car args) '("-h" "--help"))) (list 'help)]
    [(not (equal? (car args) "build")) (list 'error (format "unknown command `~a`" (car args)))]
    [else
     (let loop ([rest (cdr args)] [project #f] [out #f] [jobs #f] [snapshots 'own])
       (cond
         [(null? rest)
          (if project
              (list 'build project (or out (path->string (build-path project "fhir-site"))) (or jobs (default-workers)) snapshots)
              (list 'error "no project directory given"))]
         [(member (car rest) '("-h" "--help")) (list 'help)]
         [(member (car rest) '("-o" "--out"))
          (if (option-value rest "-o") (loop (cddr rest) project (cadr rest) jobs snapshots) (list 'error "-o needs a directory"))]
         [(equal? (car rest) "--jobs")
          (let ([n (and (option-value rest "--jobs") (string->number (cadr rest)))])
            (if (exact-positive-integer? n)
                (loop (cddr rest) project out n snapshots)
                (list 'error "--jobs needs a whole number of 1 or more")))]
         [(equal? (car rest) "--snapshots")
          (let ([v (option-value rest "--snapshots")])
            (if (member v '("own" "published"))
                (loop (cddr rest) project out jobs (string->symbol v))
                (list 'error "--snapshots is own or published")))]
         [(string-prefix? (car rest) "-") (list 'error (format "unknown option `~a`" (car rest)))]
         [project (list 'error (format "one project directory is built at a time (got `~a` and `~a`)" project (car rest)))]
         [else (loop (cdr rest) (car rest) out jobs snapshots)]))]))

;; seconds : real -> string
(define (seconds s) (~r s #:precision '(= 1)))

;; summary : string string Built -> string   what a build did, as the command prints it
(define (summary project out b)
  (define o (built-official b))
  (define total (for/sum ([p (in-list (built-phases b))]) (cdr p)))
  (string-append
   (format "~a -> ~a\n" project (path->string (build-path out "site")))
   (format "  ~a pages rendered, ~a files copied\n" (built-pages b) (built-copied b))
   (format "  made here: ~a fragments, ~a page stubs, ~a data files\n" (built-fragments b) (built-stubs b) (built-data b))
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
     (for ([needed (in-list '("fsh-generated/resources" "template/onGenerate-ig-working.json" "template/config.json"))])
       (unless (or (directory-exists? (build-path project needed)) (file-exists? (build-path project needed)))
         (eprintf "fhir-site: ~a has no ~a (a project is a guide's directory after SUSHI and the template's scripts have run)\n" project needed)
         (exit 2)))
     (define b (build-project project (third c) #:jobs (fourth c) #:snapshots (fifth c)))
     (display (summary project (third c) b))]))

(module+ main
  (apply main (vector->list (current-command-line-arguments))))

(module+ test
  (require rackunit)
  (check-equal? (parse-args '()) '(help))
  (check-equal? (parse-args '("build" "g" "-o" "out" "--jobs" "2")) '(build "g" "out" 2 own))
  (check-equal? (parse-args '("build" "g" "--snapshots" "published" "--jobs" "1")) (list 'build "g" (path->string (build-path "g" "fhir-site")) 1 'published))
  (check-equal? (car (parse-args '("build"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "--jobs" "0"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "h"))) 'error)
  (check-equal? (car (parse-args '("render" "g"))) 'error)
  (check-equal? (car (parse-args '("build" "g" "--frob"))) 'error)
  (check-true (regexp-match? #rx"made here: 3 fragments, 2 page stubs, 1 data files"
                             (summary "g" "o" (built 3 2 1 4 5 (official 0 0 0) '() '(("guide" . 0.5)))))))
