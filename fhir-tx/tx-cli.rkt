#lang racket/base

;;; tx-cli.rkt — `raco fhir-tx`: the terminology service from the command line.
;;;
;;;   raco fhir-tx expand <ValueSet url> [--package <tgz|name>]… [--filter <text>] [--count <n>] [--offset <n>]
;;;   raco fhir-tx validate-code <ValueSet url> <system> <code> [--display <text>] [--package …]…
;;;   raco fhir-tx lookup <system> <code> [--package …]…
;;;   raco fhir-tx translate <ConceptMap url> <code> [--system <system>] [--package …]…
;;;   raco fhir-tx subsumes <system> <codeA> <codeB> [--package …]…
;;;   raco fhir-tx serve [--package <tgz|name>]… [--port <n>] [--url <base url>]
;;;                                    a terminology server over the packages (needs fhir-server)
;;;   raco fhir-tx tck [-v]            the official hl7.fhir.uv.tx-ecosystem suite (floor-ratcheted)
;;;
;;; The resources come from the packages named (a .tgz path, or a file in fhir-spec such as
;;; hl7.fhir.us.core-6.1.0.tgz), searched in order; with none, a core package. Which core is
;;; `--fhir-version` (4.0.1, 5.0.0, 6.0.0-ballot4; R5's unless said), and with packages named too
;;; that core is searched after them. The answer is the operation's FHIR JSON (a ValueSet or a
;;; Parameters) on stdout.
;;; Exit codes: 0 ok · 1 the operation failed / a suite regression · 2 usage.

(require racket/list racket/string (only-in racket/os getpid)
         (only-in json jsexpr->string)
         (only-in fhir/subcommands run-subcommands usage-error run-from-source)
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/release release-of release-name release-core-package load-release-types! fhir-version-choices fhir-version-list)
         (only-in fhir/sd/sd-index current-sd-packages)
         (only-in fhir/terminology/service packages->resolver expand/json validate-code/json
                  lookup/json translate/json subsumes/json
                  implicit-vcl-valueset rule-systems-without-content current-terminology-strict?))

(provide resolver-of split-options)

;; what every command but the suite takes: the packages, and the FHIR version whose core is read
(define context-options (string-append "[--package <tgz|name>]… [--fhir-version " fhir-version-choices "]"))
(define usages
  (list (list "expand"        (string-append "raco fhir-tx expand <ValueSet url> " context-options " [--filter <text>] [--count <n>] [--offset <n>]"))
        (list "validate-code" (string-append "raco fhir-tx validate-code <ValueSet url> <system> <code> [--display <text>] " context-options))
        (list "lookup"        (string-append "raco fhir-tx lookup <system> <code> " context-options))
        (list "translate"     (string-append "raco fhir-tx translate <ConceptMap url> <code> [--system <system>] " context-options))
        (list "subsumes"      (string-append "raco fhir-tx subsumes <system> <codeA> <codeB> " context-options))
        (list "serve"         (string-append "raco fhir-tx serve " context-options " [--port <n>] [--url <base url>]"))
        (list "tck"           "raco fhir-tx tck [-v]")))

;; split-options : args -> (values positionals (hash option -> (listof value)))
;;   every `--name value` pair is an option (repeatable); the rest are positional, in order
(define (split-options args)
  (let loop ([as args] [pos '()] [opts (hash)])
    (cond
      [(null? as) (values (reverse pos) opts)]
      [(and (regexp-match? #rx"^--" (car as)) (pair? (cdr as)))
       (loop (cddr as) pos (hash-update opts (car as) (lambda (vs) (append vs (list (cadr as)))) '()))]
      [else (loop (cdr as) (cons (car as) pos) opts)])))

;; package-paths : (listof tgz|name) [Release | #f] -> (listof path)
;; The packages in order. With a release asked for, its core package after them; with neither
;; packages nor a release, the R5 core (as before there was a choice).
(define (package-paths names [release #f])
  (define named
    (for/list ([n (in-list names)])
      (if (file-exists? n) n (spec-package-path (if (regexp-match? #rx"[.]tgz$" n) n (string-append n ".tgz"))))))
  (define core (cond [release (release-core-package release)]
                     [(null? names) (release-core-package (release-of "R5"))]
                     [else #f]))
  (append named (if (and core (not (member core named))) (list core) '())))

;; resolver-of : (listof tgz|name) [Release | #f] -> resolver
(define (resolver-of names [release #f]) (packages->resolver (package-paths names release)))

;; asked-release : options command -> Release | #f   --fhir-version's release, #f when not given;
;; a version that names none is a usage error
(define (asked-release opts cmd)
  (define v (option opts "--fhir-version"))
  (and v (or (release-of v)
             (usage-error "fhir-tx" usages cmd (format "--fhir-version takes ~a (got ~a)" fhir-version-list v)))))

;; serve : packages release port url -> never   the terminology operations over HTTP (fhir-server,
;; loaded on demand), its resources built by the release's types (R5's unless asked)
(define (serve names release port url)
  (define serve-operations
    (with-handlers ([exn:fail:filesystem:missing-module?
                     (lambda (_) (eprintf "fhir-tx serve needs the fhir-server package: raco pkg install fhir-server\n") (exit 2))])
      (dynamic-require 'fhir/capability/operations 'serve-operations)))
  (load-release-types! (or release (release-of "R5")))   ; the types the served resources build against
  (current-sd-packages (package-paths names release))    ; what the operations resolve from
  (define ops (dynamic-require 'fhir/terminology/operations 'terminology-operations))
  (define capabilities ((dynamic-require 'fhir/terminology/operations 'current-terminology-capabilities) #:url url))
  (define stop (serve-operations ops #:port port #:url url #:terminology-capabilities capabilities))
  (printf "terminology server on http://localhost:~a  (GET /metadata, /metadata?mode=terminology; Ctrl-C, or kill ~a, to stop)\n"
          port (getpid))
  (flush-output)                                   ; a script waiting on a log file reads the line now
  (with-handlers ([exn:break? (lambda (_) (stop))]) (sync/enable-break never-evt)))

(define (option opts name [default #f])
  (let ([vs (hash-ref opts name '())]) (if (pair? vs) (last vs) default)))

(define (print-json js) (displayln (jsexpr->string js)))

;; known! : resolver kind url -> void   exits 1 with one line when the packages read define no such
;; resource: an empty expansion or an empty Parameters said nothing of a misspelt url
(define (known! r kind url packages [release #f])
  (unless (or (r url) (and (equal? kind "ValueSet") (implicit-vcl-valueset url)))
    (define core (format "the ~a core package" (release-name (or release (release-of "R5")))))
    (eprintf "fhir-tx: no ~a ~a in ~a\n" kind url
             (cond [(null? packages) (string-append core " (name others with --package)")]
                   [release (string-append (string-join packages ", ") " or " core)]
                   [else (string-join packages ", ")]))
    (exit 1)))

(define (run cmd args)
  (define-values (pos opts) (split-options args))
  (define (need n) (unless (= (length pos) n) (usage-error "fhir-tx" usages cmd)))
  (define packages (hash-ref opts "--package" '()))
  (define release (asked-release opts cmd))
  (define r (resolver-of packages release))
  (with-handlers ([exn:fail? (lambda (e) (eprintf "fhir-tx: ~a\n" (exn-message e)) (exit 1))])
    (case cmd
      [("expand")
       (need 1)
       (define params
         (for/hash ([k '("filter" "count" "offset")] #:when (option opts (string-append "--" k)))
           (values k (let ([v (option opts (string-append "--" k))])
                       (if (member k '("count" "offset")) (or (string->number v) v) v)))))
       (known! r "ValueSet" (car pos) packages release)
       (define absent (rule-systems-without-content r (car pos)))
       (unless (null? absent)
         (eprintf "fhir-tx: not every code is listed: the value set selects from ~a by rule, and that content is not in the packages (the expansion is marked valueset-unclosed)\n"
                  (string-join absent ", ")))
       (print-json (expand/json r (car pos) #f params))]
      [("validate-code")
       (need 3)
       (known! r "ValueSet" (car pos) packages release)
       (print-json (validate-code/json r (car pos) (caddr pos) (cadr pos) #:display (option opts "--display")))]
      [("lookup")
       (need 2)
       (known! r "CodeSystem" (car pos) packages release)
       ;; a code the system lacks is said, as $lookup says it (it printed the system's name alone)
       (print-json (parameterize ([current-terminology-strict? #t]) (lookup/json r (car pos) (cadr pos))))]
      [("translate")
       (need 2)
       (known! r "ConceptMap" (car pos) packages release)
       (print-json (translate/json r (car pos) (cadr pos) (option opts "--system")))]
      [("subsumes")
       (need 3)
       (known! r "CodeSystem" (car pos) packages release)
       (print-json (subsumes/json r (car pos) (cadr pos) (caddr pos)))])))

(module+ main
  (define args (vector->list (current-command-line-arguments)))
  (run-subcommands
   "fhir-tx" usages
   (hash "expand"        (lambda (as) (run "expand" as))
         "validate-code" (lambda (as) (run "validate-code" as))
         "lookup"        (lambda (as) (run "lookup" as))
         "translate"     (lambda (as) (run "translate" as))
         "subsumes"      (lambda (as) (run "subsumes" as))
         "serve"         (lambda (as)
                           (define-values (pos opts) (split-options as))
                           (unless (null? pos) (usage-error "fhir-tx" usages "serve"))
                           (serve (hash-ref opts "--package" '())
                                  (asked-release opts "serve")
                                  (or (string->number (option opts "--port" "8080")) (usage-error "fhir-tx" usages "serve" "--port needs a number"))
                                  (option opts "--url")))
         "tck"           (lambda (as) (parameterize ([current-command-line-arguments (list->vector as)])
                                        (run-from-source "fhir-tx tck" '(submod fhir/terminology/tests/run-tx main)))))
   args))

(module+ test
  (require rackunit)
  (define-values (pos opts) (split-options '("http://x" "--package" "a.tgz" "--package" "b.tgz" "--count" "5")))
  (check-equal? pos '("http://x"))
  (check-equal? (hash-ref opts "--package") '("a.tgz" "b.tgz"))
  (check-equal? (hash-ref opts "--count") '("5"))
  ;; which core package is read: R5's when nothing says, the release's when one is asked for, and
  ;; after the packages named when both are given
  (define (names paths) (map (lambda (p) (let-values ([(_b n _d) (split-path p)]) (path->string n))) paths))
  (check-equal? (names (package-paths '())) '("hl7.fhir.r5.core.tgz"))
  (check-equal? (names (package-paths '() (release-of "4.0.1"))) '("hl7.fhir.r4.core.tgz"))
  (check-equal? (names (package-paths '() (release-of "6.0.0"))) '("hl7.fhir.r6.core.tgz"))
  (check-equal? (names (package-paths '("hl7.fhir.us.core-6.1.0"))) '("hl7.fhir.us.core-6.1.0.tgz"))
  (check-equal? (names (package-paths '("hl7.fhir.us.core-6.1.0") (release-of "R4")))
                '("hl7.fhir.us.core-6.1.0.tgz" "hl7.fhir.r4.core.tgz")))
