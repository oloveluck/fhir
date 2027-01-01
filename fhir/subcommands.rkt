#lang racket/base

;;; subcommands.rkt — the shape of a `raco <tool> <command> …` CLI, shared by `raco fhir` and
;;; `raco fhir-server`: one usage line per command; `-h`/`--help` (on the tool or any command) prints
;;; usage on stdout, exit 0; no command, an unknown one, or a usage error prints on stderr, exit 2.
;;;
;;; run-subcommands : tool usages handlers args -> any
;;;   usages   : (listof (list command usage-line))
;;;   handlers : (hash command -> (args-after-command -> any))
;;; usage-error : tool usages command [message] -> exits 2
;;; require-files! : tool usages command files -> void   a missing file is a usage error
;;; run-from-source : string module-path [symbol|#f] -> any   a command whose module is not in the
;;;   downloaded programs (a conformance suite, a generator): runs it, or says where to get it
;;; counted : number noun [plural] -> string   "1 file", "3 files", "2 queries"

(require)

(provide run-subcommands usage-error require-files! run-from-source counted)

(define (counted n noun [plural (string-append noun "s")]) (format "~a ~a" n (if (eqv? n 1) noun plural)))

(define (overview tool usages)
  (string-append (format "usage: raco ~a <command> …\n" tool)
                 (apply string-append (for/list ([u (in-list usages)]) (format "  ~a\n" (cadr u))))))

(define (usage-error tool usages cmd [msg #f])
  ;; in one piece each: a standalone tool names itself in what it writes (fhir/standalone-names)
  (when msg (write-string (format "raco ~a ~a: ~a\n" tool cmd msg) (current-error-port)))
  (write-string (format "usage: ~a\n" (cadr (assoc cmd usages))) (current-error-port))
  (exit 2))

(define (run-from-source what module [export #f])
  (cond [(with-handlers ([exn:fail? (lambda (_) #f)]) (module-declared? module #t)) (dynamic-require module export)]
        [else
         (eprintf "~a runs only from a source install: https://oloveluck.github.io/fhir/#(part._source)\n" what)
         (exit 2)]))

(define (require-files! tool usages cmd files)
  (for ([f (in-list files)] #:unless (file-exists? f))
    (usage-error tool usages cmd (format "no such file: ~a" f))))

(define (help? a) (and (member a '("-h" "--help")) #t))

(define (run-subcommands tool usages handlers args)
  (define cmd (and (pair? args) (car args)))
  (cond
    [(not cmd) (eprintf "~a" (overview tool usages)) (exit 2)]
    [(help? cmd) (display (overview tool usages)) (exit 0)]
    [(not (hash-ref handlers cmd #f))
     (write-string (format "raco ~a: unknown command ~a\n~a" tool cmd (overview tool usages)) (current-error-port)) (exit 2)]
    [(ormap help? (cdr args)) (printf "usage: ~a\n" (cadr (assoc cmd usages))) (exit 0)]
    [else
     ;; `raco fhir guide workspace | head` closes the pipe early: end quietly, as a shell tool
     ;; does (it printed "error writing to stream port … Broken pipe" and a stack trace)
     (let ([default (uncaught-exception-handler)])
       (uncaught-exception-handler (lambda (e) (if (broken-pipe? e) (exit 0) (default e)))))
     ((hash-ref handlers cmd) (cdr args))]))

;; broken-pipe? : exn -> boolean   stdout closed by its reader: not an error of ours
(define (broken-pipe? e)
  (and (exn:fail:filesystem:errno? e) (equal? (exn:fail:filesystem:errno-errno e) '(32 . posix))))

(module+ test
  (require rackunit)
  (define usages '(("go" "raco t go <x>")))
  (define ran #f)
  (run-subcommands "t" usages (hash "go" (lambda (as) (set! ran as))) '("go" "1"))
  (check-equal? ran '("1"))
  (check-true (broken-pipe? (exn:fail:filesystem:errno "write" (current-continuation-marks) '(32 . posix))))
  (check-false (broken-pipe? (exn:fail "other" (current-continuation-marks)))))
