#lang racket/base

;;; init.rkt — `raco fhir-mcp init [dir]`: a directory made ready for an agent to work in, in one step.
;;; It writes what is missing and never overwrites:
;;;   workspace.yaml  the FHIR version, the canonical base, the data: `fhir.db`, a SQLite FHIR store
;;;                   (resources as JSONB, created on first use; fhir-server's store)
;;;   .mcp.json       registers this server for Claude Code (and other clients that read the file):
;;;                   the standalone `fhir-mcp` when it is on PATH, else `raco fhir-mcp`
;;;   CLAUDE.md       three lines for the agent: what the directory is and where to start
;;; The answer is one line per file, written or kept, so the agent sees what is there.

(require racket/contract racket/file racket/list racket/string json)

(provide
 (contract-out
  ;; init-workspace! : dir [#:fhir-version #:eval?] -> (listof (cons file 'written|'kept))
  ;; #:eval? registers the server with its session offered beside the nine tools (mcp/eval.rkt)
  [init-workspace! (->* (path-string?) (#:fhir-version string? #:eval? boolean?) (listof (cons/c string? symbol?)))]
  ;; mcp-server-entry : -> jsexpr   how a client starts this server over the current directory
  [mcp-server-entry (-> hash?)]))

;; carried-command : -> (listof string) | #f   the command line that runs this server, said by a
;; program that carries it under a name of its own (FHIR_MCP_COMMAND: `agentfhir mcp`, or a JSON
;; list of its words when one of them holds a space)
(define (carried-command)
  (define said (getenv "FHIR_MCP_COMMAND"))
  (define words
    (cond [(not said) '()]
          [(regexp-match? #rx"^ *\\[" said)
           (with-handlers ([exn:fail? (lambda (_) '())])
             (let ([v (string->jsexpr said)]) (if (and (list? v) (andmap string? v)) v '())))]
          [else (string-split said)]))
  (and (pair? words) words))

;; program-of-its-own? : -> boolean   is `fhir-mcp` a program here: one on the PATH, or this process
;; itself (the downloaded tools, whose folder a new user may not have put on the PATH yet)
(define (program-of-its-own?)
  (define-values (_dir name _) (split-path (find-system-path 'run-file)))
  (or (and (path? name) (regexp-match? #rx"^fhir-mcp(?:[.]exe)?$" (path->string name)))
      (and (find-executable-path "fhir-mcp") #t)))

(define (mcp-server-entry)
  (cond [(carried-command) => (lambda (words) (hasheq 'command (car words) 'args (append (cdr words) '("--workspace" "."))))]
        [(program-of-its-own?) (hasheq 'command "fhir-mcp" 'args '("--workspace" "."))]
        [else (hasheq 'command "raco" 'args '("fhir-mcp" "--workspace" "."))]))

(define (workspace-yaml fhir-version)
  (string-append "fhirVersion: " fhir-version "\n"
                 "canonical: http://example.org/fhir\n"
                 "data: fhir.db                # a SQLite FHIR store (resources as JSONB); or a directory of JSON, or a FHIR server's url\n"
                 "export: export/              # the store's definitions as text, rewritten when a commit changes one: what git holds\n"
                 "# packages:                  # FHIR packages in context, by file or name\n"
                 "#   - hl7.fhir.us.core-6.1.0\n"
                 "# profiles:                  # rules the data keeps: FSH profiles (or an IG's) by type\n"
                 "#   Observation: http://example.org/fhir/StructureDefinition/my-rule\n"
                 "# audit: all                  # every run, query and apply leaves an AuditEvent (default: commits)\n"
                 "# parameters:                # CQL parameters, as CQL expressions\n"
                 "#   Measurement Period: Interval[@2025-01-01T00:00:00.000, @2025-12-31T23:59:59.999]\n"))

(define (claude-md)
  ;; the shell's way to the same guides and tools, by the command this installation has
  (define-values (guide tool)
    (cond [(carried-command) => (lambda (words) (let ([c (string-join words " ")]) (values (string-append c " guide") c)))]
          [(program-of-its-own?) (values "fhir guide" "fhir-mcp")]
          [else (values "raco fhir guide" "raco fhir-mcp")]))
  (string-append "# FHIR workspace\n\n"
                 "This directory is a FHIR workspace served by the `fhir` MCP server (.mcp.json). Read the resource\n"
                 "`learn://workspace` first, then the guide of the language you write (`learn://fsh`, `learn://cql`, …).\n"
                 "The loop: `write` a file, fix the problems it answers at their lines, `run` it, `explain` a surprise.\n"
                 "The data is fhir.db (SQLite, resources as JSONB): `stage` then `commit` writes it; `query` searches it or runs SQL on it.\n"
                 "Data you have not seen: `describe ref=data`, `describe ref=data/<Type>` and `query language=find text=<words>` first.\n"
                 "Without the MCP tools, from the shell: `" guide " workspace` (or `" guide " fsh`, `… cql`, …) prints a\n"
                 "guide, and `" tool " call <tool> key=value …` (or `" tool " batch -`, one call per line) runs a tool.\n"))

(define (init-workspace! dir #:fhir-version [fv "4.0.1"] #:eval? [eval? #f])
  (make-directory* dir)
  ;; put! : name thunk -> (cons name 'written|'kept)   the file unless it is already there
  (define (put! name write-it)
    (define p (build-path dir name))
    (cond [(or (file-exists? p) (directory-exists? p)) (cons name 'kept)]
          [else (write-it p) (cons name 'written)]))
  (define (text s) (lambda (p) (call-with-output-file p (lambda (o) (write-string s o)) #:exists 'error)))
  (list (put! "workspace.yaml" (text (workspace-yaml fv)))
        (put! ".mcp.json" (lambda (p) (call-with-output-file p #:exists 'error
                                        (lambda (o) (write-json (hasheq 'mcpServers (hasheq 'fhir (let ([e (mcp-server-entry)]) (if eval? (hash-set e 'args (append (hash-ref e 'args) '("--eval"))) e)))) o)
                                                    (newline o)))))
        (put! "CLAUDE.md" (text (claude-md)))
        ;; what the tools keep between calls and the store are not sources: git cannot diff or merge
        ;; a SQLite file, and one committed while writes sit in its WAL lacks them (the store keeps
        ;; its own history; what git should hold is text)
        (put! ".gitignore" (text ".fhir-mcp/\nfhir.db\nfhir.db-wal\nfhir.db-shm\n"))))

(module+ test
  (require rackunit)
  (define d (make-temporary-directory))
  (define first (init-workspace! d))
  (check-equal? (map cdr first) '(written written written written))
  (check-regexp-match #rx"fhirVersion: 4.0.1" (file->string (build-path d "workspace.yaml")))
  (check-regexp-match #rx"(?m:^data: fhir[.]db )" (file->string (build-path d "workspace.yaml")))
  (define mcp (call-with-input-file (build-path d ".mcp.json") read-json))
  (check-true (hash? (hash-ref (hash-ref mcp 'mcpServers) 'fhir)))
  ;; a program that carries the server under its own name is the command the files name
  (parameterize ([current-environment-variables (make-environment-variables #"FHIR_MCP_COMMAND" #"agentfhir mcp")])
    (check-equal? (mcp-server-entry) (hasheq 'command "agentfhir" 'args '("mcp" "--workspace" ".")))
    (check-regexp-match #rx"`agentfhir mcp guide workspace`.*`agentfhir mcp call <tool>" (claude-md)))
  (parameterize ([current-environment-variables (make-environment-variables #"FHIR_MCP_COMMAND" #"[\"/opt/my env/bin/agentfhir\", \"mcp\"]")])
    (check-equal? (hash-ref (mcp-server-entry) 'command) "/opt/my env/bin/agentfhir"))
  (check-regexp-match #rx"`raco fhir guide workspace`" (claude-md))
  ;; a second run keeps everything; an existing file is never overwritten
  (void (call-with-output-file (build-path d "CLAUDE.md") (lambda (o) (write-string "mine" o)) #:exists 'truncate))
  (check-equal? (map cdr (init-workspace! d)) '(kept kept kept kept))
  (let ([e (make-temporary-file "init-eval-~a" 'directory)])
    (init-workspace! e #:eval? #t)
    (check-equal? (last (hash-ref (hash-ref (hash-ref (call-with-input-file (build-path e ".mcp.json") read-json) 'mcpServers) 'fhir) 'args)) "--eval")
    (delete-directory/files e))
  (check-equal? (file->string (build-path d "CLAUDE.md")) "mine")
  (delete-directory/files d))
