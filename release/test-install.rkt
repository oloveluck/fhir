#lang racket/base

;;; test-install.rkt: install.sh, run against an archive of this machine's tools.
;;;
;;;   racket release/test-install.rkt <fhir-tools-platform.tar.gz>
;;;
;;; install.sh is a shell script because the people who run it have no Racket; its test is not one.
;;; In a scratch home: a damaged archive installs nothing, a file that is not ours is left alone, the
;;; tools run from their launchers (with no racket on the PATH), installing twice is an update, and
;;; uninstalling leaves nothing. Prints a line a check; exit 1 when any failed.

(require racket/file racket/list racket/runtime-path racket/string racket/system file/sha1)

(define-runtime-path installer "../install.sh")

;; An Outcome is (outcome code text): a finished program's exit code, and both its output streams.
(struct outcome (code text))

;; run : environment-variables path string … -> Outcome   a program run with exactly that environment
(define (run env program . args)
  (define out (open-output-string))
  (define code
    (parameterize ([current-environment-variables env] [current-output-port out] [current-error-port out]
                   [current-input-port (open-input-string "")])
      (apply system*/exit-code program args)))
  (outcome code (get-output-string out)))

;; environment : hash -> environment-variables   these variables and no others
(define (environment vars)
  (apply make-environment-variables
         (append* (for/list ([(k v) (in-hash vars)]) (list (string->bytes/utf-8 k) (string->bytes/utf-8 v))))))

(define failed 0)
;; check : string boolean [Outcome] -> void   says whether it held; what the program said when it did not
(define (check what held? [o #f])
  (printf "~a  ~a\n" (if held? "ok  " "FAIL") what)
  (unless held?
    (set! failed (add1 failed))
    (when o (printf "      exit ~a\n~a\n" (outcome-code o) (outcome-text o)))))

;; names : path -> (listof string)   what a directory holds; nothing when it is not there
(define (names dir) (if (directory-exists? dir) (map path->string (directory-list dir)) '()))

;; test-install : path path -> void   the whole sequence, in the scratch directory `work`
(define (test-install archive work)
  (define-values (_base archive-name _dir?) (split-path archive))
  (define release (build-path work "release"))
  (define home (build-path work "home with space"))
  (define bin (build-path home ".local" "bin"))
  (define share (build-path home ".local" "share"))
  (define tools (build-path share "fhir-tools"))
  (make-directory* release)
  (make-directory* bin)
  (make-file-or-directory-link archive (build-path release archive-name))

  (define (publish-sum! sum)
    (display-to-file (format "~a  ~a\n" sum archive-name) (build-path release "SHA256SUMS") #:exists 'truncate))
  (define shell-env
    (environment (hash "HOME" (path->string home) "PATH" (getenv "PATH")
                       "FHIR_TOOLS_URL" (format "file://~a" release))))
  (define (install . args) (apply run shell-env "/bin/sh" (path->string installer) args))
  ;; a tool as its user runs it: by its launcher, with nothing else but the system's own programs
  (define (tool name . args)
    (apply run (environment (hash "HOME" (path->string home) "PATH" (format "~a:/usr/bin:/bin" bin)))
           (build-path bin name) args))

  (display-to-file "mine" (build-path bin "cql"))
  (publish-sum! (make-string 64 #\0))
  (define refused (install))
  (check "an archive that is not the one listed is refused"
         (and (= (outcome-code refused) 1) (string-contains? (outcome-text refused) "nothing was installed")) refused)
  (check "and leaves nothing behind" (and (equal? (names bin) '("cql")) (null? (names share))))

  (publish-sum! (bytes->hex-string (call-with-input-file archive sha256-bytes)))
  (define first-time (install))
  (check "it installs" (and (zero? (outcome-code first-time)) (pair? (names (build-path tools "bin")))) first-time)
  (check "a file of a tool's name is left alone"
         (and (equal? (file->string (build-path bin "cql")) "mine")
              (string-contains? (outcome-text first-time) "left alone")) first-time)

  (delete-file (build-path bin "cql"))
  (define again (install))
  (check "installing again updates, and adds what was left out"
         (and (zero? (outcome-code again)) (equal? (names bin) (names (build-path tools "bin")))) again)

  (define patient (build-path work "patient.json"))
  (display-to-file "{\"resourceType\":\"Patient\",\"gender\":\"femle\"}" patient)
  (define validated (tool "fhir-validate" "--format" "text" (path->string patient)))
  (check "fhir-validate finds the mistake, and exits 1"
         (and (= (outcome-code validated) 1) (string-contains? (outcome-text validated) "did you mean `female`")) validated)
  (define path-answer (tool "fhirpath" "gender" (path->string patient)))
  (check "fhirpath answers" (equal? (string-trim (outcome-text path-answer)) "femle") path-answer)

  (define removed (install "--uninstall"))
  (check "uninstalling leaves nothing"
         (and (zero? (outcome-code removed)) (null? (names bin)) (null? (names share))) removed))

(module+ main
  (define args (current-command-line-arguments))
  (unless (and (= (vector-length args) 1) (file-exists? (vector-ref args 0)))
    (eprintf "usage: racket release/test-install.rkt <fhir-tools-platform.tar.gz>\n")
    (exit 2))
  (define work (make-temporary-directory "test-install-~a"))
  (dynamic-wind
   void
   (lambda () (test-install (path->complete-path (vector-ref args 0)) work))
   (lambda () (delete-directory/files work)))
  (cond [(zero? failed) (printf "all ok: install.sh installs, updates and removes the tools\n")]
        [else (printf "~a check(s) failed\n" failed) (exit 1)]))
