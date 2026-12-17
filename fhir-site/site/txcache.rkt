#lang racket/base
;;; txcache.rkt — the answers of a terminology server that a guide keeps beside itself. The IG
;;; Publisher writes every $validate-code it asks into input-cache/txcache/*.cache, and a guide may
;;; commit the folder so that a build needs no server. A file holds entries separated by a line of
;;; dashes; an entry is the request as JSON, "####", then "v: " and the answer as JSON (or "e: "
;;; and an error). Only answers about one coding (the request's `code`) are read here: what the
;;; renderers ask (a code's display).
;;;
;;; And the value sets the publisher fetched from the server (vs-externals.json: a url to the server
;;; and the file the answer is kept in), each with its page on that server.
;;;
;;; Data: a Displays is a procedure (system version|#f code -> display|#f); a Fetched is a procedure
;;; (url -> (cons ValueSet page) | #f).

(require racket/contract racket/string racket/list racket/file json)

(provide (contract-out
          [txcache-displays (-> path-string? (-> string? (or/c string? #f) string? (or/c string? #f)))]
          [txcache-entries (-> string? (listof (cons/c hash? hash?)))]
          [txcache-value-sets (-> path-string? (-> string? (or/c (cons/c hash? string?) #f)))]))

;; txcache-entries : string -> (listof (cons Request Answer))   a cache file's answered entries
(define (txcache-entries text)
  (for*/list ([chunk (in-list (regexp-split #rx"(?m:^-+\r?$)" text))]
              [parts (in-value (regexp-match #rx"^(.*)####\r?\nv: (.*)$" (string-trim chunk)))]
              #:when parts
              [req (in-value (parse (cadr parts)))]
              [ans (in-value (parse (caddr parts)))]
              #:when (and (hash? req) (hash? ans)))
    (cons req ans)))

(define (parse s) (with-handlers ([exn:fail? (λ (_) #f)]) (string->jsexpr s)))

;; txcache-displays : path -> Displays   the displays the cache's answers give, by system, version
;; and code (a code asked without a version is found by any)
(define (txcache-displays dir)
  (define table (make-hash))
  (when (directory-exists? dir)
    (for ([f (in-list (sort (directory-list dir #:build? #t) string<? #:key path->string))]
          #:when (regexp-match? #rx"[.]cache$" (path->string f)))
      (for ([e (in-list (txcache-entries (file->string f)))])
        (define c (hash-ref (car e) 'code #f))
        (define d (hash-ref (cdr e) 'display #f))
        (when (and (hash? c) (string? d) (string? (hash-ref c 'system #f)) (string? (hash-ref c 'code #f)))
          (define k (list (hash-ref c 'system) (hash-ref c 'version #f) (hash-ref c 'code)))
          (unless (hash-has-key? table k) (hash-set! table k d))))))
  (λ (system version code)
    (or (hash-ref table (list system version code) #f)
        (and version (hash-ref table (list system #f code) #f)))))

;; txcache-value-sets : path -> Fetched   the value sets the cache holds, each with its page on the
;; server it came from (<server>/ValueSet/<id>)
(define (txcache-value-sets dir)
  (define index (build-path dir "vs-externals.json"))
  (define table
    (if (file-exists? index)
        (for*/hash ([(k v) (in-hash (call-with-input-file index read-json))]
                    #:when (hash? v)
                    [f (in-value (build-path dir (hash-ref v 'filename "")))]
                    #:when (file-exists? f)
                    [vs (in-value (call-with-input-file f read-json))]
                    #:when (and (hash? vs) (string? (hash-ref vs 'id #f)) (string? (hash-ref v 'server #f))))
          (values (symbol->string k)
                  (cons vs (string-append (hash-ref v 'server) "/ValueSet/" (hash-ref vs 'id)))))
        (hash)))
  (λ (url) (hash-ref table url #f)))

(module+ test
  (require rackunit)
  (define text (string-append
                "-------------------------------------------------------------------------------------\n"
                "{\"code\" : {\"system\" : \"http://loinc.org\", \"code\" : \"74013-4\"}, \"valueSet\" :null}####\n"
                "v: {\"display\" : \"Alcoholic drinks per day\", \"code\" : \"74013-4\"}\n"
                "-------------------------------------------------------------------------------------\n"
                "{\"code\" : {\"system\" : \"http://x\", \"code\" : \"y\"}}####\n"
                "e: {\"error\" : \"no\"}\n"))
  (check-equal? (length (txcache-entries text)) 1)
  (define dir (make-temporary-directory))
  (call-with-output-file (build-path dir "loinc.cache") (λ (o) (write-string text o)))
  (define d (txcache-displays dir))
  (check-equal? (d "http://loinc.org" #f "74013-4") "Alcoholic drinks per day")
  (check-equal? (d "http://loinc.org" "2.83" "74013-4") "Alcoholic drinks per day")
  (check-false (d "http://x" #f "y"))
  (call-with-output-file (build-path dir "vs-externals.json")
    (λ (o) (write-string "{\"http://x/vs\": {\"server\": \"http://tx.example/r4\", \"filename\": \"vs-1.json\"}, \"http://y\": null}" o)))
  (call-with-output-file (build-path dir "vs-1.json")
    (λ (o) (write-string "{\"resourceType\": \"ValueSet\", \"id\": \"x\", \"url\": \"http://x/vs\"}" o)))
  (define f (txcache-value-sets dir))
  (check-equal? (cdr (f "http://x/vs")) "http://tx.example/r4/ValueSet/x")
  (check-false (f "http://y"))
  (delete-directory/files dir))
