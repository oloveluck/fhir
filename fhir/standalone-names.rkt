#lang racket/base

;;; standalone-names.rkt: a standalone tool speaks of itself by the name it was run by.
;;;
;;; The tools' help and messages name the commands as Racket has them (`raco fsh check`). Someone who
;;; downloaded the programs has no `raco`: for them the command is `fsh check`. build-tools.sh's
;;; launchers require this module before the tool itself, and from then on, in that process:
;;;   - what the tool writes on standard error (usage errors, notes) names the commands plainly;
;;;   - so does standard output when it is text for a reader: `--help`, `fhir guide`, what
;;;     `fhir-mcp init` says to do next, and `sql-on-fhir features`.
;;; Any other standard output is the tool's answer and is never touched.

(provide plain-names standalone? as-run)

;; standalone? : -> boolean   is this process one of the downloaded programs (its launcher installed
;; this module)
(define installed (box #f))
(define (standalone?) (unbox installed))

;; as-run : string -> string   a text that names this family's commands, as they are run here
(define (as-run text)
  (if (standalone?) (bytes->string/utf-8 (plain-names (string->bytes/utf-8 text))) text))

;; plain-names : bytes -> bytes   `raco <tool>` as `<tool>`, for this family's tools alone
(define (plain-names text)
  (regexp-replace* #px#"\\braco (?=(?:fhir(?:-[a-z]+)?|fhirpath|ucum|cql|vcl|fml|fsh|sql-on-fhir)\\b)" text #""))

;; naming-plainly : output-port -> output-port   writes through to `out`, a piece at a time
(define (naming-plainly out)
  (make-output-port
   (object-name out) out
   (lambda (bytes start end non-block? breakable?)
     (write-bytes (plain-names (subbytes bytes start end)) out)
     (flush-output out)
     (- end start))
   void))

;; for-a-reader? : (vectorof string) -> boolean   is what these arguments ask for text to be read
(define (for-a-reader? args)
  (or (and (member "--help" (vector->list args)) #t)
      (and (member "-h" (vector->list args)) #t)
      (and (> (vector-length args) 0)
           ;; these two guides are about programs in Racket: there `raco` is what the reader has
           (not (and (> (vector-length args) 1) (equal? (vector-ref args 0) "guide")
                     (member (vector-ref args 1) '("racket" "capability"))))
           (member (vector-ref args 0) '("guide" "init" "features")) #t)))

(module+ install
  (set-box! installed #t)
  (current-error-port (naming-plainly (current-error-port)))
  (when (for-a-reader? (current-command-line-arguments))
    (current-output-port (naming-plainly (current-output-port)))))

(module+ test
  (require rackunit)
  (check-equal? (plain-names #"usage: raco fhir-validate <f>\n  raco fsh check, raco sql-on-fhir run\n")
                #"usage: fhir-validate <f>\n  fsh check, sql-on-fhir run\n")
  (check-equal? (plain-names #"raco ucum 4 g mg; raco make x; raco fshx; raco pkg install fhir") #"ucum 4 g mg; raco make x; raco fshx; raco pkg install fhir")
  (check-true (for-a-reader? #("check" "--help")))
  (check-true (for-a-reader? #("guide" "cql")))
  (check-true (for-a-reader? #("init" "ws")))
  (check-false (for-a-reader? #("guide" "racket" "--blocks")))
  (check-false (for-a-reader? #("run" "guide")))
  (check-false (for-a-reader? #()))
  (define o (open-output-bytes))
  (define p (naming-plainly o))
  (fprintf p "~a: raco ~a\n" "error" "cql")
  (check-equal? (get-output-bytes o) #"error: raco cql\n" "a name written in pieces stays as it is")
  (write-string "raco cql --tck\n" p)
  (check-equal? (get-output-bytes o) #"error: raco cql\ncql --tck\n"))
