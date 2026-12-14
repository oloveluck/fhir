#lang racket/base

;;; python-rules.rkt — Python code a guide's build wrote, asked through one worker process.
;;;
;;; store/rule-worker.py is started the first time Python code is asked (`FHIR_PYTHON`, else
;;; `python3` on the PATH, run with -I so nothing beside the code is imported by accident and -B so
;;; nothing is written beside it) and kept
;;; for the process; calls are one at a time. While a call runs the code may read records: each read
;;; is answered here from the Records the call was given (rule-kit.rkt).
;;;
;;; An Answer is (list 'ok jsexpr) | (list 'error message).

(require racket/contract racket/port racket/runtime-path json
         "rule-kit.rkt")

(provide
 (contract-out
  [python-describe (-> path-string? any/c)]
  [python-check (-> path-string? hash? (or/c hash? #f) records? any/c)]
  [python-run (-> path-string? hash? (or/c hash? #f) records? any/c)]))

(define-runtime-path worker-file "rule-worker.py")

;; A Worker is (worker process in out)
(struct worker (process in out))
(define current #f)
(define lock (make-semaphore 1))

;; python-command : -> path | #f
(define (python-command)
  (define named (getenv "FHIR_PYTHON"))
  (if (and named (not (equal? named ""))) (find-executable-path named) (find-executable-path "python3")))

;; the-worker : -> Worker | string   a running worker, started when there is none; a message when
;; it cannot be
(define (the-worker)
  (cond
    [(and current (eq? (subprocess-status (worker-process current)) 'running)) current]
    [(python-command)
     => (lambda (py)
          ;; what the code prints goes to this process's standard error (copied when that is no file)
          (define to (current-error-port))
          (define-values (p out in err)
            (subprocess #f #f (and (file-stream-port? to) to) py "-I" "-B" (path->string worker-file)))
          (when err (thread (lambda () (copy-port err to))))
          (set! current (worker p in out))
          current)]
    [else "Python code cannot be run: no python3 on the PATH (or name one with FHIR_PYTHON)"]))

;; ask : request Records -> Answer
(define (ask request records)
  (call-with-semaphore
   lock
   (lambda ()
     (define w (the-worker))
     (cond
       [(string? w) (list 'error w)]
       [else
        (with-handlers ([exn:fail? (lambda (e) (set! current #f) (list 'error (format "the Python worker failed: ~a" (exn-message e))))])
          (write-json request (worker-in w))
          (newline (worker-in w))
          (flush-output (worker-in w))
          (let loop ()
            (define line (read-line (worker-out w)))
            (cond
              [(eof-object? line) (set! current #f) (list 'error "the Python worker ended")]
              [else
               (define m (string->jsexpr line))
               (cond
                 [(hash-has-key? m 'ask)
                  (write-json (hasheq 'result (answer-read m records)) (worker-in w))
                  (newline (worker-in w))
                  (flush-output (worker-in w))
                  (loop)]
                 [(hash-has-key? m 'error) (list 'error (hash-ref m 'error))]
                 [else (list 'ok (hash-ref m 'result (json-null)))])])))]))))

;; answer-read : ask-message Records -> jsexpr
(define (answer-read m records)
  (define type (hash-ref m 'type ""))
  (case (hash-ref m 'ask)
    [("all") (if records (records-all records type) '())]
    [("read") (or (and records (records-read records type (hash-ref m 'id ""))) (json-null))]
    [("of_patient") (if records (records-of-patient records type (hash-ref m 'patient "")) '())]
    [else (json-null)]))

(define (file-string f) (path->string (path->complete-path f)))

;; python-describe : file -> Answer   its TYPE, OPERATION and SATISFIES
(define (python-describe f) (ask (hasheq 'call "describe" 'file (file-string f)) #f))

;; python-check : file target previous Records -> Answer
(define (python-check f target previous records)
  (ask (hasheq 'call "check" 'file (file-string f) 'target target 'previous (or previous (json-null))) records))

;; python-run : file inputs subject Records -> Answer
(define (python-run f inputs subject records)
  (ask (hasheq 'call "run" 'file (file-string f) 'inputs inputs 'subject (or subject (json-null))) records))

(module+ test
  (require rackunit racket/file fhir/data-source)
  (when (python-command)
    (define dir (make-temporary-directory "python-rules-~a"))
    (define f (build-path dir "dose.py"))
    (display-to-file (string-append
                      "TYPE = 'Immunization'\nSATISFIES = ['s1']\n"
                      "def check(target, previous, records):\n"
                      "    print('noise goes to stderr')\n"
                      "    same = [r for r in records.all('Immunization') if r['id'] != target['id']]\n"
                      "    return 'a second dose' if same else True\n")
                     f)
    (check-equal? (python-describe f) (list 'ok (hasheq 'type "Immunization" 'operation (json-null) 'satisfies '("s1"))))
    (define d1 (hasheq 'resourceType "Immunization" 'id "d1"))
    (define d2 (hasheq 'resourceType "Immunization" 'id "d2"))
    (check-equal? (python-check f d2 #f (records-of (resources->data-source (list d1 d2)))) '(ok "a second dose"))
    (check-equal? (python-check f d1 #f (records-of (resources->data-source (list d1)))) '(ok #t))
    ;; an error is an answer, placed at its line; the file is loaded again when it changes
    (sleep 0.01)
    (display-to-file "TYPE = 'Immunization'\ndef check(t, p, r):\n    return 1 / 0\n" f #:exists 'truncate)
    (check-match (python-check f d1 #f (records-of (resources->data-source '())))
                 (list 'error (regexp #rx"dose.py:3: ZeroDivisionError")))
    (display-to-file "def check(t, p, r)\n" f #:exists 'truncate)
    (check-match (python-check f d1 #f (records-of (resources->data-source '())))
                 (list 'error (regexp #rx"dose.py:1: SyntaxError")))
    (define g (build-path dir "count.py"))
    (display-to-file "OPERATION = 'dose-count'\ndef run(inputs, subject, records):\n    return {'count': len(records.of_patient('Immunization', subject['id']))}\n" g)
    (check-equal? (python-run g (hasheq) (hasheq 'resourceType "Patient" 'id "ann")
                              (records-of (resources->data-source (list (hash-set d1 'patient (hasheq 'reference "Patient/ann"))))))
                  (list 'ok (hasheq 'count 1)))
    (delete-directory/files dir)))
