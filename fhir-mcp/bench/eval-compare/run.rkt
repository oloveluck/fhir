#lang racket/base

;;; run.rkt — the sessions of PROTOCOL.md: `racket run.rkt <out-dir> <runs> [--workers n]`.
;;; One JSON line a session in <out-dir>/sessions.jsonl; its transcript and workspace beside it. A session
;;; already there is not run again.

(require racket/list racket/file racket/port racket/string racket/system json "tasks.rkt")

(define args (vector->list (current-command-line-arguments)))
(define out (path->complete-path (car args)))
(define runs (string->number (cadr args)))
(define workers (cond [(member "--workers" args) => (lambda (l) (string->number (cadr l)))] [else 4]))
(define limit 600)
(define arms '("eval" "nine"))
(make-directory* out)

(define (template broken?)
  (define d (build-path out (if broken? "template-broken" "template")))
  (unless (directory-exists? d) (make-directory* d) (make-workspace! d broken?))
  d)

;; answer-of : text -> jsexpr | #f   the last {…} of a message
(define (answer-of text)
  (for/or ([m (in-list (reverse (regexp-match* #px"\\{[^{}]*\\}" text)))])
    (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr m))))

(define (session! arm t n)
  (define name (format "~a-~a-~a" (task-name t) arm n))
  (define ws (build-path out name))
  (when (directory-exists? ws) (delete-directory/files ws))
  (copy-directory/files (template (task-broken? t)) ws)
  (define config (build-path out (string-append name ".mcp.json")))
  (call-with-output-file config #:exists 'truncate
    (lambda (o) (write-json (hasheq 'mcpServers (hasheq 'fhir (hasheq 'command "raco" 'args (append '("fhir-mcp") (if (equal? arm "eval") '("--verbs" "eval") '()) (list "--workspace" (path->string ws)))))) o)))
  (define empty (build-path out "empty")) (make-directory* empty)
  (define log (build-path out (string-append name ".jsonl")))
  (define start (current-inexact-milliseconds))
  (define-values (sp _o in _e)
    (parameterize ([current-directory empty])
      (define lo (open-output-file log #:exists 'truncate))
      (define-values (a b c d)
        (subprocess lo #f lo (find-executable-path "timeout") "--foreground" (number->string limit) (find-executable-path "claude") "-p" (task-prompt t)
                  "--model" "sonnet" "--strict-mcp-config" "--mcp-config" (path->string config)
                  "--tools" "ListMcpResourcesTool,ReadMcpResourceTool" "--allowedTools" "mcp__fhir,ListMcpResourcesTool,ReadMcpResourceTool"
                  "--setting-sources" "" "--output-format" "stream-json" "--verbose"))
      (close-output-port lo) (values a b c d)))
  (close-output-port in)
  (subprocess-wait sp)
  (define seconds (/ (- (current-inexact-milliseconds) start) 1000))
  (define events (for*/list ([l (in-list (file->lines log))] [e (in-value (with-handlers ([exn:fail? (lambda (_) #f)]) (string->jsexpr l)))] #:when (hash? e)) e))
  (define result (or (findf (lambda (e) (equal? (hash-ref e 'type #f) "result")) events) (hasheq)))
  (define (blocks type kind) (for*/list ([e events] #:when (equal? (hash-ref e 'type #f) type) [b (in-list (let ([c (hash-ref (hash-ref e 'message (hasheq)) 'content '())]) (if (list? c) c '())))] #:when (equal? (hash-ref b 'type #f) kind)) b))
  (define calls (blocks "assistant" "tool_use"))
  (define u (hash-ref result 'usage (hasheq)))
  (define answer (answer-of (format "~a" (hash-ref result 'result ""))))
  (define wrong (with-handlers ([exn:fail? (lambda (e) (list (format "grading failed: ~a" (exn-message e))))]) ((task-grade t) ws answer)))
  (hasheq 'task (task-name t) 'arm arm 'run n 'right (null? wrong) 'wrong wrong 'answer (or answer (json-null))
          'ended (hash-ref result 'subtype "no result")
          'input (+ (hash-ref u 'input_tokens 0) (hash-ref u 'cache_creation_input_tokens 0) (hash-ref u 'cache_read_input_tokens 0))
          'output (hash-ref u 'output_tokens 0) 'turns (hash-ref result 'num_turns 0) 'usd (hash-ref result 'total_cost_usd 0)
          'calls (length calls) 'failed (count (lambda (b) (eq? #t (hash-ref b 'is_error #f))) (blocks "user" "tool_result"))
          'guides (count (lambda (b) (regexp-match? #rx"ReadMcpResource" (hash-ref b 'name ""))) calls)
          'seconds (exact->inexact (/ (round (* 10 seconds)) 10))))

(define results (build-path out "sessions.jsonl"))
(define done (if (file-exists? results) (map string->jsexpr (file->lines results)) '()))
(define todo
  (for*/list ([n (in-range 1 (+ runs 1))] [t tasks] [arm (if (odd? n) arms (reverse arms))]
              #:unless (for/or ([d done]) (and (equal? (hash-ref d 'task) (task-name t)) (equal? (hash-ref d 'arm) arm) (equal? (hash-ref d 'run) n))))
    (list arm t n)))
(for-each template '(#f #t))
(define queue (make-channel)) (define lock (make-semaphore 1))
(define feeder (thread (lambda () (for ([x todo]) (channel-put queue x)) (for ([_ workers]) (channel-put queue #f)))))
(for-each thread-wait
          (for/list ([_ workers])
            (thread (lambda ()
                      (let loop ()
                        (define x (channel-get queue))
                        (when x
                          (define r (apply session! x))
                          (call-with-semaphore lock (lambda ()
                            (call-with-output-file results #:exists 'append (lambda (o) (write-json r o) (newline o)))
                            (printf "~a ~a ~a: ~a, ~a in, ~a calls (~a failed, ~a guides), ~a s, $~a ~a\n" (hash-ref r 'task) (hash-ref r 'arm) (hash-ref r 'run) (if (hash-ref r 'right) "right" "WRONG")
                                    (hash-ref r 'input) (hash-ref r 'calls) (hash-ref r 'failed) (hash-ref r 'guides) (hash-ref r 'seconds) (hash-ref r 'usd) (hash-ref r 'wrong))
                            (flush-output)))
                          (loop)))))))
