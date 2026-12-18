#lang racket/base
;;; txcache.rkt — the answers of a terminology server that a guide keeps beside itself. The IG
;;; Publisher writes every $validate-code it asks into input-cache/txcache/*.cache, and a guide may
;;; commit the folder so that a build needs no server. A file holds entries separated by a line of
;;; dashes; an entry is the request as JSON, "####", then "v: " and the answer as JSON (or "e: "
;;; and an error). Only answers about one coding (the request's `code`) are read here: what the
;;; renderers ask (a code's display).
;;;
;;; And the value sets and code systems the publisher fetched from the server (vs-externals.json,
;;; cs-externals.json: a url to the server and the file the answer is kept in), each with its page
;;; on that server.
;;;
;;; Data: a Displays is a procedure (system version|#f code -> display|#f); a Fetched is a procedure
;;; (url -> (cons ValueSet|CodeSystem page) | #f).
;;;
;;; And the expansions the server made of whole value sets: an entry whose request names a `url`
;;; and whose answer is "e: " and the expanded ValueSet (its `source` written unquoted, which is
;;; read). An Expanded is a procedure (url -> (listof Contains) | #f), the expansion's `contains`.

(require racket/contract racket/string racket/list racket/file json
         (only-in fhir/serialize/fast-json fast-string->jsexpr))

(provide (contract-out
          [txcache-displays (-> path-string? (-> string? (or/c string? #f) string? (or/c string? #f)))]
          [txcache-entries (-> string? (listof (cons/c hash? hash?)))]
          [txcache-value-sets (-> path-string? (-> string? (or/c (cons/c hash? string?) #f)))]
          [txcache-expansions (-> path-string? (-> string? (or/c (listof hash?) #f)))]
          [txcache-expanded-value-sets (-> path-string? (-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)))]
          [txcache-include-expansions (-> path-string? (-> string? string? (or/c (cons/c hash? (or/c string? #f)) #f)))]))

;; txcache-entries : string -> (listof (cons Request Answer))   a cache file's answered entries
(define (txcache-entries text)
  (for*/list ([e (in-list (entry-texts text))]
              #:when (eq? (car e) 'v)
              [req (in-value (parse (cadr e)))]
              [ans (in-value (parse (caddr e)))]
              #:when (and (hash? req) (hash? ans)))
    (cons req ans)))


;; trimmed : string natural natural -> string   the text between two places without the white space
;; (space, tab, line ends, form feed: what string-trim takes) at either end
(define (trimmed text start end)
  (define (space? c) (memv c '(#\space #\tab #\newline #\return #\page)))
  (define a (let loop ([i start]) (if (and (< i end) (space? (string-ref text i))) (loop (add1 i)) i)))
  (define b (let loop ([i end]) (if (and (> i a) (space? (string-ref text (sub1 i)))) (loop (sub1 i)) i)))
  (substring text a b))

;; entry-texts : string -> (listof (list kind string string))   a cache file's entries: the
;; request's text and the answer's, for each entry `<request>####` then a line `v: ` or `e: `;
;; entries are separated by lines of dashes. A scan, not a regular expression over each entry
;; (the entries hold whole expansions: matching `(.*)####` backtracked over each, seconds a guide)
(define (entry-texts text)
  (define n (string-length text))
  ;; dash-line? : index index -> boolean   whether text[a, b) is a line of dashes (a `\r` may end it)
  (define (dash-line? a b)
    (let ([b (if (and (> b a) (char=? (string-ref text (sub1 b)) #\return)) (sub1 b) b)])
      (and (> b a) (for/and ([i (in-range a b)]) (char=? (string-ref text i) #\-)))))
  ;; the chunks between separator lines, as [start, end) pairs
  (define chunks
    (let loop ([line 0] [start 0] [acc '()])
      (cond
        [(>= line n) (reverse (cons (cons start n) acc))]
        [else
         (define nl (let find ([i line]) (cond [(>= i n) n] [(char=? (string-ref text i) #\newline) i] [else (find (add1 i))])))
         (if (dash-line? line nl)
             (loop (add1 nl) (add1 nl) (cons (cons start line) acc))
             (loop (add1 nl) start acc))])))
  (for*/list ([c (in-list chunks)]
              [chunk (in-value (trimmed text (car c) (cdr c)))]
              [at (in-value (let ([m (regexp-match-positions #rx"####\r?\n([ve]): " chunk)]) m))]
              #:when at)
    (list (string->symbol (substring chunk (car (cadr at)) (cdr (cadr at))))
          (substring chunk 0 (car (car at)))
          (substring chunk (cdr (car at))))))

(define (parse s) (with-handlers ([exn:fail? (λ (_) #f)]) (fast-string->jsexpr s)))

;; An Answer is (vector kind Request Answer): an entry of a cache file, kind 'v (an answer) or 'e
;; (an error, which holds a whole expansion when one was asked: its `source` written unquoted)

;; cache-answers : path -> (listof Answer)   every entry of the folder's *.cache files, in the files'
;; order, read once for as long as no file changed (each reader asks the same folder)
(define answers-memo (make-hash))
(define (cache-answers dir)
  (define files (if (directory-exists? dir)
                    (for/list ([f (in-list (sort (directory-list dir #:build? #t) string<? #:key path->string))]
                               #:when (regexp-match? #rx"[.]cache$" (path->string f)))
                      f)
                    '()))
  (define stamp (for/list ([f (in-list files)]) (list (path->string f) (file-or-directory-modify-seconds f) (file-size f))))
  (define key (path->string (path->complete-path dir)))
  (define kept (hash-ref answers-memo key #f))
  (if (and kept (equal? (car kept) stamp))
      (cdr kept)
      (let ([answers (for*/list ([f (in-list files)]
                                 [e (in-list (entry-texts (file->string f)))]
                                 [kind (in-value (car e))]
                                 [req (in-value (parse (cadr e)))]
                                 [ans (in-value (parse (if (eq? kind 'e)
                                                           (regexp-replace #rx"\"source\" : ([^\",\r\n]+)," (caddr e) "\"source\" : \"\\1\",")
                                                           (caddr e))))]
                                 #:when (and (hash? req) (hash? ans)))
                       (vector kind req ans))])
        (hash-set! answers-memo key (cons stamp answers))
        answers)))

;; txcache-displays : path -> Displays   the displays the cache's answers give, by system, version
;; and code (a code asked without a version is found by any)
(define (txcache-displays dir)
  (define table (make-hash))
  (for ([a (in-list (cache-answers dir))] #:when (eq? (vector-ref a 0) 'v))
    (define c (hash-ref (vector-ref a 1) 'code #f))
    (define d (hash-ref (vector-ref a 2) 'display #f))
    (when (and (hash? c) (string? d) (string? (hash-ref c 'system #f)) (string? (hash-ref c 'code #f)))
      (define k (list (hash-ref c 'system) (hash-ref c 'version #f) (hash-ref c 'code)))
      (unless (hash-has-key? table k) (hash-set! table k d))))
  (λ (system version code)
    (or (hash-ref table (list system version code) #f)
        (and version (hash-ref table (list system #f code) #f)))))

;; txcache-value-sets : path -> Fetched   the value sets the cache holds (vs-externals.json) and
;; the code systems (cs-externals.json), each with its page on the server it came from
;; (<server>/ValueSet/<id>, <server>/CodeSystem/<id>); a value set's url first
(define (txcache-value-sets dir)
  (define (externals file type)
    (define index (build-path dir file))
    (if (file-exists? index)
        (for*/hash ([(k v) (in-hash (call-with-input-file index read-json))]
                    #:when (hash? v)
                    [f (in-value (build-path dir (hash-ref v 'filename "")))]
                    #:when (file-exists? f)
                    [r (in-value (call-with-input-file f read-json))]
                    #:when (and (hash? r) (string? (hash-ref r 'id #f)) (string? (hash-ref v 'server #f))))
          (values (symbol->string k)
                  (cons r (string-append (hash-ref v 'server) "/" type "/" (hash-ref r 'id)))))
        (hash)))
  (define value-sets (externals "vs-externals.json" "ValueSet"))
  (define code-systems (externals "cs-externals.json" "CodeSystem"))
  (λ (url) (or (hash-ref value-sets url #f) (hash-ref code-systems url #f))))

;; txcache-expansions : path -> Expanded   the whole value sets the server expanded, by url; of
;; several answers for one url, the one with the most codes (a page asked of a large one is fewer)
(define (txcache-expansions dir)
  (define table (make-hash))
  (for ([a (in-list (cache-answers dir))]
        #:when (and (eq? (vector-ref a 0) 'e) (string? (hash-ref (vector-ref a 1) 'url #f))
                    (hash? (hash-ref (vector-ref a 2) 'valueSet #f))))
    (define ex (hash-ref (hash-ref (vector-ref a 2) 'valueSet) 'expansion (hash)))
    (define cs (let ([c (and (hash? ex) (hash-ref ex 'contains '()))]) (if (list? c) c '())))
    (define u (hash-ref (vector-ref a 1) 'url))
    (when (> (length cs) (length (hash-ref table u '())))
      (hash-set! table u cs))
    (unless (hash-has-key? table u) (hash-set! table u cs)))
  (λ (url) (hash-ref table url #f)))

;; expansion-answers : path -> (listof (list Request ValueSet source))   every entry of the cache
;; whose answer is an expanded ValueSet ("e: " and its `valueSet`, with the server that made it), in
;; the files' order
(define (expansion-answers dir)
  (for/list ([a (in-list (cache-answers dir))]
             #:when (and (eq? (vector-ref a 0) 'e) (hash? (hash-ref (vector-ref a 2) 'valueSet #f))))
    (define ans (vector-ref a 2))
    (list (vector-ref a 1) (hash-ref ans 'valueSet) (let ([v (hash-ref ans 'source #f)]) (and (string? v) v)))))

;; txcache-expanded-value-sets : path -> (url language -> (cons ValueSet source|#f) | #f)   the
;; expansion a page shows, and the server that made it: the IG Publisher asks the server for a value set by url, hierarchical, in the page's
;; language (ExpansionOptions withHierarchical(true).withLanguage(lang)); the answer it kept
(define (txcache-expanded-value-sets dir)
  (define table
    (for/fold ([t (hash)]) ([e (in-list (expansion-answers dir))])
      (define req (car e))
      (define u (hash-ref req 'url #f))
      (define lang (hash-ref req 'language #f))
      (if (and (string? u) (string? lang) (eq? #t (hash-ref req 'hierarchical #f))
               (not (hash-has-key? t (cons u lang))))
          (hash-set t (cons u lang) (cons (cadr e) (caddr e)))
          t)))
  (λ (url lang) (hash-ref table (cons url lang) #f)))

;; txcache-include-expansions : path -> (url language -> (cons ValueSet source|#f) | #f)   the
;; server's answer for one include of a value set the IG Publisher expands itself: it sends that
;; include alone, as a value set given in the request, and the answer is named `<url>-inc-<i>`
;; (i the include's place, from 0)
(define (txcache-include-expansions dir)
  (define table
    (for/fold ([t (hash)]) ([e (in-list (expansion-answers dir))])
      (define u (hash-ref (cadr e) 'url #f))
      (define lang (hash-ref (car e) 'language #f))
      (if (and (string? u) (string? lang) (regexp-match? #rx"-inc-[0-9]+$" u) (not (hash-has-key? t (cons u lang))))
          (hash-set t (cons u lang) (cons (cadr e) (caddr e)))
          t)))
  (λ (url lang) (hash-ref table (cons url lang) #f)))

(module+ test
  (require rackunit)
  ;; trimmed is string-trim of the part
  (for ([t (in-list '("" " " "a" "  a b \r\n" "\n\t x\f\v" "\u00A0a\u00A0" " \n "))])
    (check-equal? (trimmed t 0 (string-length t)) (string-trim t) t))
  (check-equal? (trimmed "xx a yy" 2 5) "a")
  (define (call-with-output-file* p f) (void (call-with-output-file p f)))
  (define text (string-append
                "-------------------------------------------------------------------------------------\n"
                "{\"code\" : {\"system\" : \"http://loinc.org\", \"code\" : \"74013-4\"}, \"valueSet\" :null}####\n"
                "v: {\"display\" : \"Alcoholic drinks per day\", \"code\" : \"74013-4\"}\n"
                "-------------------------------------------------------------------------------------\n"
                "{\"code\" : {\"system\" : \"http://x\", \"code\" : \"y\"}}####\n"
                "e: {\"error\" : \"no\"}\n"))
  (check-equal? (length (txcache-entries text)) 1)
  (define dir (make-temporary-directory))
  (call-with-output-file* (build-path dir "loinc.cache") (λ (o) (write-string text o)))
  (define d (txcache-displays dir))
  (check-equal? (d "http://loinc.org" #f "74013-4") "Alcoholic drinks per day")
  (check-equal? (d "http://loinc.org" "2.83" "74013-4") "Alcoholic drinks per day")
  (check-false (d "http://x" #f "y"))
  (call-with-output-file* (build-path dir "vs-externals.json")
    (λ (o) (write-string "{\"http://x/vs\": {\"server\": \"http://tx.example/r4\", \"filename\": \"vs-1.json\"}, \"http://y\": null}" o)))
  (call-with-output-file* (build-path dir "vs-1.json")
    (λ (o) (write-string "{\"resourceType\": \"ValueSet\", \"id\": \"x\", \"url\": \"http://x/vs\"}" o)))
  (define f (txcache-value-sets dir))
  (check-equal? (cdr (f "http://x/vs")) "http://tx.example/r4/ValueSet/x")
  (check-false (f "http://y"))
  (call-with-output-file* (build-path dir "x.cache")
    (λ (o) (write-string (string-append
                          "-------------------------------------------------------------------------------------\n"
                          "{\"hierarchical\" : false, \"language\": \"en\", \"url\": \"http://x/vs\"}####\n"
                          "e: {\"valueSet\" : {\"resourceType\": \"ValueSet\", \"id\": \"flat\"}}\n"
                          "-------------------------------------------------------------------------------------\n"
                          "{\"hierarchical\" : true, \"language\": \"en\", \"url\": \"http://x/vs\"}####\n"
                          "e: {\"valueSet\" : {\"resourceType\": \"ValueSet\", \"id\": \"tree\"}, \"source\" : tx.example,\n\"x\": 1}\n") o)))
  (define ex (txcache-expanded-value-sets dir))
  (check-equal? (hash-ref (car (ex "http://x/vs" "en")) 'id) "tree")
  (check-equal? (cdr (ex "http://x/vs" "en")) "tx.example")
  (check-false (ex "http://x/vs" "fr"))
  (call-with-output-file* (build-path dir "y.cache")
    (λ (o) (write-string (string-append
                          "-------------------------------------------------------------------------------------\n"
                          "{\"hierarchical\" : false, \"language\": \"en\", \"valueSet\" : {\"resourceType\": \"ValueSet\"}}####\n"
                          "e: {\"source\" : tx.example,\n\"valueSet\" : {\"resourceType\": \"ValueSet\", \"url\": \"http://x/vs-inc-2\"}}\n") o)))
  (define inc (txcache-include-expansions dir))
  (check-equal? (hash-ref (car (inc "http://x/vs-inc-2" "en")) 'url) "http://x/vs-inc-2")
  (check-false (inc "http://x/vs" "en"))
  (delete-directory/files dir))
