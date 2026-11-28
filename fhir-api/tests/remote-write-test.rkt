#lang racket/base

;;; remote-write-test.rkt — stage and commit with a FHIR server as the data: a server of this
;;; process (fhir-server's store behind its HTTP layer, on a free port), written to only when the
;;; call says `remote`.

(require rackunit racket/file racket/string json
         fhir/r4/schemas
         (only-in fhir/spec-package spec-package-path)
         (only-in fhir/http/server serve-app)
         (only-in fhir/store/fhir-sqlite open-fhir-store close-fhir-store)
         (only-in fhir/store/fhir-engine fhir-read)
         (only-in fhir/store/serve make-store-app)
         "../api/session.rkt" "../api/server.rkt")

(define s (open-session))
(define n 0)
(define (call name args)
  (set! n (add1 n))
  (define reply (answer s (hasheq 'jsonrpc "2.0" 'id n 'method name 'params args)))
  (cond [(hash-ref reply 'error #f) => (lambda (e) (cons 'error (string->jsexpr (jsexpr->string e))))]
        [else (string->jsexpr (jsexpr->string (hash-ref reply 'result)))]))
(define (failed? r) (and (pair? r) (eq? (car r) 'error)))

(define file (make-temporary-file "remote-write-~a.db"))
(define store (open-fhir-store file))
(define app (make-store-app store #:package (spec-package-path "hl7.fhir.r4.core.tgz") #:types '(Patient Observation) #:fhir-version "4.0.1"))
(define port #f)
(define stop (serve-app app #:port 0 #:on-listen (lambda (p) (set! port p))))
(define base (format "http://127.0.0.1:~a" port))

(define ann (hasheq 'resourceType "Patient" 'id "ann" 'gender "female" 'birthDate "1980-02-28"))

(dynamic-wind
 void
 (lambda ()
   ;; staged against what the server holds: nothing yet, so a create
   (define staged (call "stage" (hasheq 'data base 'resources (list ann))))
   (check-false (failed? staged) (format "~s" staged))
   (check-equal? (hash-ref staged 'errors) 0)
   (check-equal? (map (lambda (c) (hash-ref c 'action)) (hash-ref staged 'changes)) '("create"))
   ;; a commit that does not say `remote` writes nothing, and says how
   (define refused (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'data base)))
   (check-true (failed? refused))
   (check-regexp-match #rx"is a FHIR server: give `remote: true`" (hash-ref (cdr refused) 'message))
   (check-false (fhir-read store "Patient" "ann"))
   ;; with it, the resource is the server's
   (define written (call "commit" (hasheq 'stage (hash-ref staged 'stage) 'data base 'remote #t 'reason "intake")))
   (check-false (failed? written) (format "~s" written))
   (check-true (for/and ([w (hash-ref written 'written)]) (hash-ref w 'ok)))
   (check-equal? (hash-ref (fhir-read store "Patient" "ann") 'gender) "female")
   ;; and the next stage is compared with it: unchanged, then an update
   (check-equal? (map (lambda (c) (hash-ref c 'action))
                      (hash-ref (call "stage" (hasheq 'data base 'resources (list ann) 'keep #f)) 'changes '()))
                 '("unchanged"))
   (define changed (call "stage" (hasheq 'data base 'resources (list (hash-set ann 'gender "other")))))
   (check-equal? (map (lambda (c) (hash-ref c 'action)) (hash-ref changed 'changes)) '("update"))
   (check-false (failed? (call "commit" (hasheq 'stage (hash-ref changed 'stage) 'data base 'remote #t))))
   (check-equal? (hash-ref (fhir-read store "Patient" "ann") 'gender) "other")
   ;; what is wrong is refused before anything is sent
   (define bad (call "stage" (hasheq 'data base 'resources (list (hash-set ann 'gender "florp")))))
   (check-true (positive? (hash-ref bad 'errors)))
   (check-true (failed? (call "commit" (hasheq 'stage (hash-ref bad 'stage) 'data base 'remote #t))))
   (check-equal? (hash-ref (fhir-read store "Patient" "ann") 'gender) "other")
   ;; a store or a directory needs no such word, as before
   (define local (make-temporary-file "remote-write-local-~a.db"))
   (delete-file local)
   (define here (call "stage" (hasheq 'data (path->string local) 'resources (list ann))))
   (check-false (failed? (call "commit" (hasheq 'stage (hash-ref here 'stage) 'data (path->string local)))))
   (for ([f (list local (string-append (path->string local) "-wal") (string-append (path->string local) "-shm"))])
     (when (file-exists? f) (delete-file f))))
 (lambda ()
   (stop)
   (close-fhir-store store)
   (for ([f (list file (string-append (path->string file) "-wal") (string-append (path->string file) "-shm"))])
     (when (file-exists? f) (delete-file f)))))
