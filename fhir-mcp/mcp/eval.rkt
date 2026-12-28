#lang racket/base

;;; eval.rkt — one tool in place of nine: `eval`, a Racket session over the workspace.
;;;
;;; An agent that has it writes programs whose names, words and data stay between calls
;;; (session.rkt has the vocabulary), and the answer is what they print and the values they give:
;;; a table as aligned rows, a resource as FHIR JSON, an error as its message.
;;;
;;; It is NOT a sandbox: the code runs with this process's files and permissions, as a shell's
;;; would. So it is offered only when asked for (`raco fhir-mcp --eval`, or `--verbs eval`), and
;;; its annotations say that it may do anything.

(require racket/contract racket/list racket/pretty racket/string
         (only-in "tools.rkt" tool with-hints)
         (only-in "workspace.rkt" hub? hub-root with-hub)
         (only-in fhir/serialize/fhir-json fhir-json->string)
         (only-in fhir/diagnostic exn:fail:diagnostic? exn:fail:diagnostic-diagnostic diagnostic->string)
         (only-in json jsexpr?) (only-in "verbs.rkt" answer-json)
         "session.rkt")

(provide
 (contract-out
  ;; eval-tool : hub -> Tool   the session over a hub, made at the first call
  [eval-tool    (-> hub? any/c)]
  [make-session (-> hub? namespace?)]
  ;; evaluate : namespace text -> (values text ok?)   what the forms printed and answered; the first
  ;; that fails ends them, and what was done before it stays done
  [evaluate     (->* (namespace? string?) (#:seconds (or/c real? #f)) (values string? boolean?))]
  ;; interact : the session at a terminal, or over what is piped in: #f when a form failed
  [interact     (-> hub? boolean?)]))

(define-namespace-anchor anchor)
(define (make-session h)
  (start-session! h)
  (define ns (namespace-anchor->empty-namespace anchor))
  (parameterize ([current-namespace ns])
    (for ([m '(racket/base racket/list racket/string racket/match racket/port fhir/mcp/session)]) (namespace-require m)))
  ns)

(define call-seconds 120)
(define most 12000)          ; characters an answer holds: a session's context is the agent's

(define (evaluate ns text #:seconds [seconds #f])
  (define out (open-output-string))
  (define ok? #t)
  (define (failed e)
    (set! ok? #f)
    (define s (get-output-string out))
    (unless (or (equal? s "") (regexp-match? #rx"\n$" s)) (newline out))
    (fprintf out "error: ~a\n"
             (cond [(exn:fail:contract:variable? e)
                    (format "there is no `~a`~a" (exn:fail:contract:variable-id e) (nearest-name (exn:fail:contract:variable-id e)))]
                   ;; wrong arguments: whose, and how it is called
                   [(or (regexp-match #px"^([^\\s:]+): arity mismatch" (exn-message* e))
                        (regexp-match #px"^application: procedure does not.*\n  procedure: ([^\\s>]+)" (exn-message* e)))
                    => (lambda (m) (string-join (cons (format "~a is not called so~a" (cadr m) (if (null? (usage (cadr m))) (string-append ": " (plain (exn-message e))) ":")) (usage (cadr m))) "\n"))]
                   [(exn:break? e) (format "stopped after ~a seconds" seconds)]
                   [(exn:fail:diagnostic? e) (diagnostic->string (exn:fail:diagnostic-diagnostic e))]
                   [(exn? e) (plain (exn-message e))]
                   [else (format "~s was raised" e)])))
  (define (work)
    (define in (open-input-string text))
    (port-count-lines! in)
    ;; what is left unread when a form fails is said: nothing after it ran
    (define (left e)
      (failed e)
      (define more (with-handlers ([void (lambda (_) 0)]) (for/sum ([_ (in-port read in)]) 1)))
      (when (positive? more) (fprintf out "(~a after it did not run)\n" (if (= more 1) "the form" (format "the ~a forms" more)))))
    (with-handlers ([(lambda (_) #t) left])
      (parameterize ([current-namespace ns] [current-output-port out] [current-error-port out] [current-input-port (open-input-string "")]
                     [exit-handler (lambda (_) (raise-user-error "the session goes on: there is nothing to exit"))])
        (let loop ()
          (define f (parameterize ([read-accept-lang #f] [read-accept-reader #f]) (read-syntax "input" in)))
          (unless (eof-object? f)
            (words-for! (syntax->datum f))
            (call-with-values
             (lambda () (call-with-continuation-prompt (lambda () (eval (namespace-syntax-introduce (datum->syntax #f (syntax->datum f)))))))
             (lambda vs (for ([v (in-list vs)]) (show v))))
            (loop))))))
  (cond
    [seconds
     (define t (thread work))
     (unless (sync/timeout seconds t)
       (break-thread t)
       (unless (sync/timeout 5 t) (kill-thread t) (failed (exn:break "" (current-continuation-marks) void))))]
    [else (work)])
  (values (get-output-string out) ok?))

;; plain : an error's message without the name of the procedure that raised it, and without a contract's
;; account of itself (whose, where, blaming whom), which is about this toolkit's insides
(define (plain m)
  (regexp-replace #px"\n  (in: |contract from:|arguments\\.\\.\\.:).*$" (regexp-replace #px"^[a-z-]+: (?=[^ ]+ [^ ]+)" m "") ""))

;; show : a value as a reader takes it in
(define (show v)
  (cond [(void? v) (void)]
        [(resource? v) (displayln (fhir-json->string v))]
        [(table? v) (display (table-text v))]
        ;; what a verb answers (an explanation, a history): JSON, as it writes it
        [(and (hash? v) (jsexpr? v)) (displayln (answer-json v))]
        [else (parameterize ([pretty-print-columns 110] [print-hash-table #t]) (pretty-print v))]))

(define (exn-message* e) (if (exn? e) (exn-message e) ""))

(define (cut s)
  (cond [(string=? s "") "(nothing to show)"]
        [(> (string-length s) most) (format "~a\n… ~a more characters: ask for less of it" (substring s 0 most) (- (string-length s) most))]
        [else s]))

(define (eval-tool h)
  (define ns #f)
  (with-hints
   (tool "eval" session-brief
         (hasheq 'type "object" 'properties (hasheq 'code (hasheq 'type "string" 'description "Racket: one form or several")) 'required '("code"))
         (lambda (args)
           (define code (hash-ref args 'code #f))
           (cond [(not (string? code)) (values "eval takes `code`, a text" #t)]
                 [else
                  (define first? (not ns))
                  (when first? (set! ns (make-session h)))
                  (define-values (text ok?) (parameterize ([current-directory (hub-root h)]) (evaluate ns code #:seconds call-seconds)))
                  (values (string-append (if first? (session-warnings) "") (cut text)) (not ok?))])))
   ;; it can do what a shell can, and says so
   (hasheq 'title "Evaluate in the workspace's session" 'readOnlyHint #f 'destructiveHint #t 'idempotentHint #f 'openWorldHint #t)))

(define (interact h)
  (define ns (make-session h))
  (eprintf "~a" (session-warnings))
  (define in (current-input-port))
  (define terminal? (terminal-port? in))
  (when terminal?
    (printf "A FHIR workspace: ~a. (help) says what there is; Ctrl-D ends it.\n" (hub-root h))
    ;; editing and history, where this Racket has them
    (with-handlers ([void void]) (dynamic-require 'readline #f)))
  (parameterize ([current-directory (hub-root h)])
    (let loop ()
      (when terminal? (display "> ") (flush-output))
      (define f (with-handlers ([exn:fail:read? (lambda (e) (eprintf "error: ~a\n" (exn-message e)) e)]) (read in)))
      (cond [(eof-object? f) #t]
            [(exn? f) (if terminal? (loop) #f)]
            [else
             (define-values (text ok?) (evaluate ns (format "~s" f)))
             (display text) (flush-output)
             (if (or ok? terminal?) (loop) #f)]))))
