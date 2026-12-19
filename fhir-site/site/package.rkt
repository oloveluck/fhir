#lang racket/base
;; package.rkt — a guide's NPM package (`package.tgz`) as the IG Publisher writes it
;; (org.hl7.fhir.services.utilities.NPMPackageGenerator, NpmPackageIndexBuilder,
;; PackageDependencyPlanner). Pure but for the SQLite index, made in a temporary file.
;;
;; A package is a gzipped tar of files under `package/`: package.json first, then each file in
;; the order it was added, each in its category's folder (a resource at the top, an example in
;; `examples/`, an OpenAPI file in `openapi/`, other files in `other/`), then `.index.json` and
;; `.index.db`, which list the resources at the top that are JSON with a resourceType.
;;
;; Data:
;;   An Entry is (entry category name bytes): a file of the package, category one of
;;     'resource 'example 'openapi 'schematron 'other, name relative to its folder.
;;   A Date is a string "yyyyMMddHHmmss": when the package was made, as package.json writes it.

(require racket/list racket/string racket/port racket/file racket/lazy-require
         json file/gzip racket/contract (only-in fhir/site/zlib deflate-bytes)
         (only-in fhir/site/data java-json)
         (only-in fhir/serialize/fast-json fast-bytes->jsexpr)
         (only-in fhir/core/r4/codes code:contact-point-system))

(lazy-require [db/base (query-exec disconnect)]
              [db/sqlite3 (sqlite3-connect)])

(provide (struct-out entry)
         (contract-out
          [package-json-text (->* (hash? #:date string? #:fhir-versions (listof string?) #:url string?)
                                  (#:not-for-publication? boolean? #:built string?)
                                  string?)]
          [package-manifest-text (->* (hash? #:date string? #:fhir-versions (listof string?)) string?)]
          [index-entries (-> (listof entry?) (listof hash?))]
          [index-json-text (-> (listof hash?) string?)]
          [index-db-bytes (-> (listof hash?) bytes?)]
          [package-tgz (->* ((listof entry?) #:package-json string? #:mtime exact-nonnegative-integer?)
                            (#:index? boolean?) bytes?)]
          [tar-bytes (-> (listof (cons/c string? bytes?)) exact-nonnegative-integer? bytes?)]
          [write-zip (-> (listof (cons/c string? (-> bytes?)))
                         (list/c exact-nonnegative-integer? exact-nonnegative-integer? exact-nonnegative-integer?
                                 exact-nonnegative-integer? exact-nonnegative-integer? exact-nonnegative-integer?)
                         output-port? void?)]
          [zip-bytes (-> (listof (cons/c string? bytes?)) (list/c exact-nonnegative-integer? exact-nonnegative-integer? exact-nonnegative-integer?
                                                                 exact-nonnegative-integer? exact-nonnegative-integer? exact-nonnegative-integer?)
                         bytes?)]
          [core-package-for (-> string? (or/c string? #f))]
          [top-level-primitives (-> bytes? (hash/c symbol? string?))]
          [spec-internals-text (->* (#:name string? #:fhir-version string? #:web string? #:date string?
                                     #:date-time string? #:paths (listof (cons/c string? string?))
                                     #:targets (listof string?))
                                    string?)]))

(struct entry (category name bytes) #:transparent)

;; ---- package.json and the manifest ------------------------------------------------------------

;; core-package-for : string -> string|#f   the core package of a FHIR version, as the publisher's
;; dependency planner names it (by the version's leading numbers)
(define core-prefixes
  '(("hl7.fhir.r2.core" "1.0") ("hl7.fhir.r2b.core" "1.4") ("hl7.fhir.r3.core" "3.0")
    ("hl7.fhir.r4.core" "4.0") ("hl7.fhir.r4b.core" "4.1" "4.3") ("hl7.fhir.r5.core" "4.5" "5.0")
    ("hl7.fhir.r6.core" "6.0")))
(define (core-package-for version)
  (for/first ([row (in-list core-prefixes)]
              #:when (for/or ([p (in-list (cdr row))]) (string-prefix? version (string-append p "."))))
    (car row)))

;; str : json symbol -> string|#f   a string element
(define (str o k) (let ([v (and (hash? o) (hash-ref o k #f))]) (and (string? v) (not (string=? v "")) v)))

;; dependencies : IG (listof string) -> (listof (cons string (or/c string 'null)))   package.json's
;; dependencies as PackageDependencyPlanner plans them: each version's core package unless the
;; guide names it itself, then each dependsOn in order (one with no version only once, and not
;; when another names it with a version). A dependsOn's alias and no-save marks are not read.
(define (dependencies ig versions)
  (define deps (filter hash? (hash-ref ig 'dependsOn '())))
  (define named (for/hash ([d (in-list deps)] #:when (and (str d 'packageId) (str d 'version)))
                  (values (str d 'packageId) #t)))
  (define cores
    (remove-duplicates
     (for*/list ([v (in-list versions)] [c (in-value (core-package-for v))]
                 #:when (and c (not (hash-ref named c #f))))
       (cons c v))
     #:key car))
  (let loop ([ds deps] [seen (for/hash ([c (in-list cores)]) (values (car c) #t))] [acc (reverse cores)])
    (cond
      [(null? ds) (reverse acc)]
      [else
       (define d (car ds))
       (define id (str d 'packageId))
       (cond
         [(not id) (loop (cdr ds) seen acc)]
         [(str d 'version) (loop (cdr ds) (hash-set seen id #t) (cons (cons id (str d 'version)) acc))]
         [(or (hash-ref seen id #f) (hash-ref named id #f)) (loop (cdr ds) seen acc)]
         [else (loop (cdr ds) (hash-set seen id #t) (cons (cons id 'null) acc))])])))

;; telecom-of : ContactDetail string -> string|#f   the first telecom of a system
(define (telecom-of c system)
  (for/first ([t (in-list (hash-ref c 'telecom '()))]
              #:when (and (hash? t) (equal? (hash-ref t 'system #f) system) (str t 'value)))
    (str t 'value)))

;; maintainers : IG -> (listof hash)   each contact with a name and an email or a web address
(define (maintainers ig)
  (for*/list ([c (in-list (hash-ref ig 'contact '()))]
              #:when (and (hash? c) (str c 'name))
              [email (in-value (telecom-of c (code:contact-point-system "email")))]
              [url (in-value (telecom-of c (code:contact-point-system "url")))]
              #:when (or email url))
    (for/fold ([m (hasheq 'name (str c 'name))]) ([k (in-list '(email url))] [v (in-list (list email url))] #:when v)
      (hash-set m k v))))

;; jurisdiction : IG -> string|#f   "system#code" of the guide's one jurisdiction of one coding
(define (jurisdiction ig)
  (define js (hash-ref ig 'jurisdiction '()))
  (and (list? js) (= (length js) 1) (hash? (car js))
       (let ([cs (hash-ref (car js) 'coding '())])
         (and (list? cs) (= (length cs) 1) (hash? (car cs))
              (format "~a#~a" (hash-ref (car cs) 'system "") (hash-ref (car cs) 'code ""))))))

;; package-json-text : IG #:date #:fhir-versions #:url -> string   package.json
;; (buildPackageJson). `url` is where the package's guide is: the publisher writes its output
;; folder for a build that is not a publication; this toolkit writes the guide's canonical (no local
;; path in what it ships). `built` is the time a description's "(built …)" names.
(define (package-json-text ig #:date date #:fhir-versions versions #:url url
                           #:not-for-publication? [nfp? #t] #:built [built date])
  (define deps (dependencies ig versions))
  (define ms (maintainers ig))
  (define rendering (let ([m (hash-ref ig 'manifest #f)]) (and (hash? m) (str m 'rendering))))
  (define j (jurisdiction ig))
  (define fields
    (filter cdr
            (list (cons 'name (str ig 'packageId))
                  (cons 'version (str ig 'version))
                  (cons 'tools-version 3)
                  (cons 'type "IG")
                  (cons 'date date)
                  (cons 'license (str ig 'license))
                  (cons 'canonical (or (canonical-of ig) ""))
                  (cons 'notForPublication (and nfp? #t))
                  (cons 'url url)
                  (cons 'title (str ig 'title))
                  (cons 'description (let ([d (str ig 'description)]) (and d (format "~a (built ~a)" d built))))
                  (cons 'fhirVersions versions)
                  (cons 'dependencies (and (pair? deps)
                                           (for/hasheq ([d (in-list deps)]) (values (string->symbol (car d)) (cdr d)))))
                  (cons 'author (str ig 'publisher))
                  (cons 'maintainers (and (pair? ms) ms))
                  (cons 'homepage rendering)
                  (cons 'directories (hasheq 'lib "package" 'example "examples"))
                  (cons 'jurisdiction j))))
  (string-append
   (java-json (for/hasheq ([f (in-list fields)]) (values (car f) (cdr f)))
             #:order (append (map car fields) (map (lambda (d) (string->symbol (car d))) deps)
                             '(name email url lib example)))
   "\n"))

;; canonical-of : IG -> string|#f   the guide's canonical: its url up to /ImplementationGuide/
(define (canonical-of ig)
  (define u (str ig 'url))
  (and u (let ([m (regexp-match #rx"^(.*)/ImplementationGuide/[^/]*$" u)]) (if m (cadr m) u))))

;; package-manifest-text : IG #:date #:fhir-versions -> string   package.manifest.json, beside the
;; package
(define (package-manifest-text ig #:date date #:fhir-versions versions)
  (define j (jurisdiction ig))
  (define fields (filter cdr (list (cons 'version (str ig 'version)) (cons 'fhirVersion versions)
                                   (cons 'date date) (cons 'name (str ig 'packageId)) (cons 'jurisdiction j))))
  (string-append (java-json (for/hasheq ([f (in-list fields)]) (values (car f) (cdr f))) #:order (map car fields)) "\n"))

;; ---- spec.internals -------------------------------------------------------------------------

;; spec-internals-text : ... -> string   `other/spec.internals` (SpecMapManager): what a guide built
;; on this one reads to link to its pages — each canonical with the page it is on (a canonical named
;; again keeps its first place and takes the later page), and the site's pages. The publisher names
;; itself in tool-version and tool-build; this toolkit names itself there.
(define (spec-internals-text #:name name #:fhir-version fhir-version #:web web #:date date #:date-time date-time
                             #:paths paths #:targets targets)
  (define keys (remove-duplicates (map car paths)))
  (define last-page (for/hash ([p (in-list paths)]) (values (car p) (cdr p))))
  (define path-obj (for/hasheq ([k (in-list keys)]) (values (string->symbol k) (hash-ref last-page k))))
  (string-append
   (java-json (hasheq 'npm-name name 'ig-version fhir-version 'tool-version "0.1" 'tool-build "fhir-site"
                      'webUrl web 'date date 'date-time date-time 'paths path-obj 'pages (hasheq)
                      'targets (sort (remove-duplicates targets) string<?) 'images '())
              #:order (append '(npm-name ig-version tool-version tool-build webUrl date date-time paths pages targets images)
                              (map string->symbol keys)))
   "\n"))

;; ---- the indexes ------------------------------------------------------------------------------

(define indexed '(resourceType id url version kind type supplements content valueSet derivation))

;; index-entries : (listof Entry) -> (listof hash)   the index's rows: of the resources at the
;; top that are JSON objects with a resourceType, the file name and each indexed element that is a
;; primitive, as its text
(define (index-entries entries)
  (for*/list ([e (in-list entries)]
              #:when (and (eq? (entry-category e) 'resource) (string-suffix? (entry-name e) ".json"))
              [j (in-value (top-level-primitives (entry-bytes e)))]
              #:when (hash-ref j 'resourceType #f))
    (for/fold ([row (hasheq 'filename (entry-name e))]) ([k (in-list indexed)])
      (define t (hash-ref j k #f))
      (if t (hash-set row k t) row))))

;; top-level-primitives : bytes -> (hash symbol string)   of a JSON object, each top-level element
;; whose value is a primitive, as its text (a string as itself, `true`, a number as written), its
;; first value where a name is given twice — what Jackson's stream gives NpmPackageIndexBuilder,
;; without parsing what is nested. Anything that is no object gives nothing.
(define (top-level-primitives bs)
  (define n (bytes-length bs))
  (define (ws? b) (memv b '(32 9 10 13)))
  (define (skip-ws i) (if (and (< i n) (ws? (bytes-ref bs i))) (skip-ws (add1 i)) i))
  ;; string-end : index of an opening quote -> index after the closing one
  (define (string-end i)
    (let loop ([j (add1 i)])
      (cond [(>= j n) n]
            [(= (bytes-ref bs j) 92) (loop (+ j 2))]
            [(= (bytes-ref bs j) 34) (add1 j)]
            [else (loop (add1 j))])))
  ;; value-end : index of a value -> index after it
  (define (value-end i)
    (define b (bytes-ref bs i))
    (cond
      [(= b 34) (string-end i)]
      [(or (= b 123) (= b 91))
       (let loop ([j (add1 i)] [depth 1])
         (cond [(or (>= j n) (zero? depth)) j]
               [else (define c (bytes-ref bs j))
                     (cond [(= c 34) (loop (string-end j) depth)]
                           [(or (= c 123) (= c 91)) (loop (add1 j) (add1 depth))]
                           [(or (= c 125) (= c 93)) (loop (add1 j) (sub1 depth))]
                           [else (loop (add1 j) depth)])]))]
      [else (let loop ([j i]) (if (or (>= j n) (memv (bytes-ref bs j) '(44 125 93 32 9 10 13))) j (loop (add1 j))))]))
  (define (text-of from to)
    (define raw (subbytes bs from to))
    (if (memv 92 (bytes->list raw))
        (fast-bytes->jsexpr raw)
        (bytes->string/utf-8 (subbytes raw 1 (sub1 (bytes-length raw))))))
  (define start (skip-ws 0))
  (if (not (and (< start n) (= (bytes-ref bs start) 123)))
      (hasheq)
      (let loop ([i (skip-ws (add1 start))] [acc (hasheq)])
        (cond
          [(or (>= i n) (not (= (bytes-ref bs i) 34))) acc]
          [else
           (define kend (string-end i))
           (define key (string->symbol (text-of i kend)))
           (define v (skip-ws (add1 (skip-ws kend))))
           (define vend (value-end v))
           (define b (bytes-ref bs v))
           (define t (cond [(= b 34) (text-of v vend)]
                           [(or (= b 123) (= b 91)) #f]
                           [else (let ([w (bytes->string/utf-8 (subbytes bs v vend))]) (and (not (equal? w "null")) w))]))
           (define acc* (if (and t (not (hash-ref acc key #f))) (hash-set acc key t) acc))
           (define next (skip-ws vend))
           (if (and (< next n) (= (bytes-ref bs next) 44)) (loop (skip-ws (add1 next)) acc*) acc*)]))))

;; index-json-text : (listof hash) -> string   .index.json
(define (index-json-text rows)
  (string-append (java-json (hasheq 'index-version 2 'files rows) #:order (append '(index-version files filename) indexed))
                 "\n"))

(define index-db-schema
  (string-join '("CREATE TABLE ResourceList ("
                 "FileName       nvarchar NOT NULL,"
                 "ResourceType   nvarchar NOT NULL,"
                 "Id             nvarchar NULL,"
                 "Url            nvarchar NULL,"
                 "Version        nvarchar NULL,"
                 "Kind           nvarchar NULL,"
                 "Type           nvarchar NULL,"
                 "Supplements    nvarchar NULL,"
                 "Content        nvarchar NULL,"
                 "ValueSet       nvarchar NULL,"
                 "Derivation     nvarchar NULL,"
                 "PRIMARY KEY (FileName))")
               "\r\n"))
;; index-db-bytes : (listof hash) -> bytes   .index.db: the same rows as a SQLite table, made by
;; the schema's own text (its lines end as the publisher's do, in CR LF)
(define (index-db-bytes rows)
  (define f (make-temporary-file "fhir-site-index-~a.db"))
  (delete-file f)
  (dynamic-wind
   void
   (lambda ()
     (define c (sqlite3-connect #:database f #:mode 'create))
     (query-exec c index-db-schema)
     (for ([r (in-list rows)])
       ;; a column the row has no value for is left out, so NULL
       (define ks (cons 'filename (filter (lambda (k) (hash-has-key? r k)) indexed)))
       (apply query-exec c
              (format "INSERT INTO ResourceList (~a) VALUES (~a)"
                      (string-join (map column-of ks) ", ")
                      (string-join (map (lambda (k) "?") ks) ","))
              (map (lambda (k) (hash-ref r k)) ks)))
     (disconnect c)
     (file->bytes f))
   (lambda () (when (file-exists? f) (delete-file f)))))

;; column-of : symbol -> string   an indexed element's column
(define (column-of k)
  (case k
    [(filename) "FileName"] [(resourceType) "ResourceType"] [(valueSet) "ValueSet"]
    [else (let ([t (symbol->string k)]) (string-append (string-upcase (substring t 0 1)) (substring t 1)))]))

;; ---- the archive ------------------------------------------------------------------------------

;; folder-of : symbol -> string   a category's folder
(define (folder-of c)
  (case c
    [(resource) "package/"] [(example) "package/examples/"] [(openapi) "package/openapi/"]
    [(schematron) "package/xml/"] [else "package/other/"]))

;; package-tgz : (listof Entry) #:package-json #:mtime -> bytes   the package: package.json, the
;; entries in order, then the two indexes (`index?`) — gzipped
(define (package-tgz entries #:package-json pj #:mtime mtime #:index? [index? #t])
  (define rows (index-entries entries))
  (define files
    (append (list (cons "package/package.json" (string->bytes/utf-8 pj)))
            (for/list ([e (in-list entries)])
              (cons (string-append (folder-of (entry-category e)) (entry-name e)) (entry-bytes e)))
            (if index?
                (list (cons "package/.index.json" (string->bytes/utf-8 (index-json-text rows)))
                      (cons "package/.index.db" (index-db-bytes rows)))
                '())))
  (gzip-bytes (tar-bytes files mtime) mtime))

;; tar-bytes : (listof (cons name bytes)) natural -> bytes   a POSIX tar (ustar) of the files, each
;; owned by 0/0 with mode 0644, as Apache Commons Compress writes them
(define (tar-bytes files mtime)
  ;; each file is a header, its bytes and zeros to a multiple of 512; the archive ends in 1024 zeros
  (define (padded n) (+ n (modulo (- n) 512)))
  (define out (make-bytes (+ 1024 (for/sum ([f (in-list files)]) (+ 512 (padded (bytes-length (cdr f)))))) 0))
  (for/fold ([at 0]) ([f (in-list files)])
    (bytes-copy! out at (tar-header (car f) (bytes-length (cdr f)) mtime))
    (bytes-copy! out (+ at 512) (cdr f))
    (+ at 512 (padded (bytes-length (cdr f)))))
  out)

;; tar-header : string natural natural -> bytes   one entry's 512-byte header; a name longer
;; than 100 bytes is split at a slash into ustar's prefix and name
(define (tar-header name size mtime)
  (define nb (string->bytes/utf-8 name))
  (define-values (prefix base)
    (if (<= (bytes-length nb) 100)
        (values #"" nb)
        (let ([cut (for/last ([i (in-range (bytes-length nb))]
                              #:when (and (= (bytes-ref nb i) 47) (<= i 155) (<= (- (bytes-length nb) i 1) 100)))
                     i)])
          (unless cut (error 'package "a file name the archive cannot hold: ~a" name))
          (values (subbytes nb 0 cut) (subbytes nb (add1 cut))))))
  (define h (make-bytes 512 0))
  (define (put! at b) (bytes-copy! h at b))
  (define (octal n width) (string->bytes/utf-8 (string-append (~r-pad (number->string n 8) (sub1 width)) " ")))
  (put! 0 base)
  (put! 100 #"0100644 ")
  (put! 108 #"0000000 ")
  (put! 116 #"0000000 ")
  (put! 124 (octal size 12))
  (put! 136 (octal mtime 12))
  (put! 148 #"        ")
  (put! 156 #"0")
  (put! 257 #"ustar\00000")
  (put! 329 #"0000000 ")
  (put! 337 #"0000000 ")
  (put! 345 prefix)
  (define sum (for/sum ([b (in-bytes h)]) b))
  (put! 148 (string->bytes/utf-8 (string-append (~r-pad (number->string sum 8) 6) "\0 ")))
  h)

;; ---- zip archives ---------------------------------------------------------------------------

;; zip-bytes : (listof (cons name bytes)) (list y mo d h mi s) -> bytes   a zip of the files, each
;; deflated and stamped with the time given (local, as a zip's DOS time holds it): the archives the
;; IG Publisher offers beside its package (ZipGenerator)
(define (zip-bytes files when)
  (define out (open-output-bytes))
  (write-zip (for/list ([f (in-list files)]) (cons (car f) (lambda () (cdr f)))) when out)
  (get-output-bytes out))

;; write-zip : (listof (cons name (-> bytes))) (list y mo d h mi s) output-port -> void   the same,
;; written as it goes: each file's bytes asked for when its turn comes, so an archive of a whole
;; site is never held in memory
(define (write-zip files when out)
  (define-values (y mo d h mi sec) (apply values when))
  (define dos-time (+ (arithmetic-shift h 11) (arithmetic-shift mi 5) (quotient sec 2)))
  (define dos-date (+ (arithmetic-shift (max 0 (- y 1980)) 9) (arithmetic-shift mo 5) d))
  (define (u16 n) (integer->integer-bytes n 2 #f #f))
  (define (u32 n) (integer->integer-bytes n 4 #f #f))
  (define written 0)
  (define (emit! bs) (write-bytes bs out) (set! written (+ written (bytes-length bs))))
  (define central
    (for/list ([f (in-list files)])
      (define name (string->bytes/utf-8 (car f)))
      (define body ((cdr f)))
      (define-values (data crc) (deflate-bytes body))
      (define offset written)
      (define common (bytes-append (u16 20) (u16 #x0800) (u16 8) (u16 dos-time) (u16 dos-date)
                                   (u32 crc) (u32 (bytes-length data)) (u32 (bytes-length body))
                                   (u16 (bytes-length name)) (u16 0)))
      (emit! (bytes-append (u32 #x04034b50) common name))
      (emit! data)
      (bytes-append (u32 #x02014b50) (u16 20) common (u16 0) (u16 0) (u16 0) (u32 0) (u32 offset) name)))
  (define start written)
  (for ([c (in-list central)]) (emit! c))
  (emit! (bytes-append (u32 #x06054b50) (u16 0) (u16 0) (u16 (length files)) (u16 (length files))
                       (u32 (- written start)) (u32 start) (u16 0))))

;; ---- deflating (zlib.rkt) -----------------------------------------------------------------

;; gzip-bytes : bytes natural -> bytes   the bytes gzipped (RFC 1952), stamped with the time given,
;; with the header file/gzip writes: no name, no flags, made on Unix
(define (gzip-bytes body mtime)
  (define-values (data crc) (deflate-bytes body))
  (bytes-append (bytes #x1f #x8b 8 0) (integer->integer-bytes (bitwise-and mtime #xffffffff) 4 #f #f) (bytes 0 3)
                data
                (integer->integer-bytes crc 4 #f #f)
                (integer->integer-bytes (bitwise-and (bytes-length body) #xffffffff) 4 #f #f)))

;; ~r-pad : string natural -> string   left-padded with zeros to a width
(define (~r-pad s w) (string-append (make-string (max 0 (- w (string-length s))) #\0) s))

(module+ test
  (require rackunit file/gunzip racket/system racket/port)
  (define ig (hasheq 'resourceType "ImplementationGuide" 'id "x" 'url "http://e.org/ig/ImplementationGuide/x"
                     'packageId "e.ig" 'version "1.0.0" 'license "CC0-1.0" 'title "T" 'publisher "P"
                     'contact (list (hasheq 'name "P" 'telecom (list (hasheq 'system "url" 'value "http://p"))))
                     'jurisdiction (list (hasheq 'coding (list (hasheq 'system "http://s" 'code "001"))))
                     'dependsOn (list (hasheq 'packageId "a.b" 'version "1.1.0") (hasheq 'packageId "c.d"))))
  (define pj (package-json-text ig #:date "20261217113422" #:fhir-versions '("4.0.1") #:url "http://e.org/ig"))
  (check-equal? pj (string-join
                    '("{"
                      "  \"name\" : \"e.ig\","
                      "  \"version\" : \"1.0.0\","
                      "  \"tools-version\" : 3,"
                      "  \"type\" : \"IG\","
                      "  \"date\" : \"20261217113422\","
                      "  \"license\" : \"CC0-1.0\","
                      "  \"canonical\" : \"http://e.org/ig\","
                      "  \"notForPublication\" : true,"
                      "  \"url\" : \"http://e.org/ig\","
                      "  \"title\" : \"T\","
                      "  \"fhirVersions\" : [\"4.0.1\"],"
                      "  \"dependencies\" : {"
                      "    \"hl7.fhir.r4.core\" : \"4.0.1\","
                      "    \"a.b\" : \"1.1.0\","
                      "    \"c.d\" : null"
                      "  },"
                      "  \"author\" : \"P\","
                      "  \"maintainers\" : [{"
                      "    \"name\" : \"P\","
                      "    \"url\" : \"http://p\""
                      "  }],"
                      "  \"directories\" : {"
                      "    \"lib\" : \"package\","
                      "    \"example\" : \"examples\""
                      "  },"
                      "  \"jurisdiction\" : \"http://s#001\""
                      "}" "") "\n"))
  ;; a core package named by the guide itself is its own
  (check-equal? (dependencies (hasheq 'dependsOn (list (hasheq 'packageId "hl7.fhir.r4.core" 'version "4.0.0"))) '("4.0.1"))
                '(("hl7.fhir.r4.core" . "4.0.0")))
  (check-equal? (core-package-for "4.3.0") "hl7.fhir.r4b.core")
  (check-equal? (package-manifest-text ig #:date "d" #:fhir-versions '("4.0.1"))
                "{\n  \"version\" : \"1.0.0\",\n  \"fhirVersion\" : [\"4.0.1\"],\n  \"date\" : \"d\",\n  \"name\" : \"e.ig\",\n  \"jurisdiction\" : \"http://s#001\"\n}\n")
  (define es (list (entry 'resource "OperationDefinition-o.json" #"{\"resourceType\":\"OperationDefinition\",\"id\":\"o\",\"type\":true,\"kind\":{\"x\":1}}")
                   (entry 'example "Patient-p.json" #"{\"resourceType\":\"Patient\",\"id\":\"p\"}")
                   (entry 'resource "no-type.json" #"{\"id\":\"n\"}")))
  (check-equal? (index-entries es)
                (list (hasheq 'filename "OperationDefinition-o.json" 'resourceType "OperationDefinition" 'id "o" 'type "true")))
  ;; the archive: names, folders, contents
  (define tgz (package-tgz es #:package-json "{}" #:mtime 1765970062))
  (define tar (let ([o (open-output-bytes)]) (gunzip-through-ports (open-input-bytes tgz) o) (get-output-bytes o)))
  (define names (let loop ([at 0] [acc '()])
                  (define h (subbytes tar at (+ at 512)))
                  (if (zero? (bytes-ref h 0))
                      (reverse acc)
                      (let* ([n (bytes->string/utf-8 (car (regexp-match #rx#"^[^\0]*" h)))]
                             [size (string->number (string-trim (bytes->string/utf-8 (subbytes h 124 135))) 8)])
                        (loop (+ at 512 (* 512 (quotient (+ size 511) 512))) (cons n acc))))))
  (check-equal? names '("package/package.json" "package/OperationDefinition-o.json" "package/examples/Patient-p.json"
                        "package/no-type.json" "package/.index.json" "package/.index.db"))
  (check-equal? (top-level-primitives #"{ \"a\" : {\"url\":\"x\"}, \"url\":\"h\\/t\",\"n\":1.50,\"b\":false,\"z\":null,\"url\":\"y\",\"l\":[\"]\"]}")
                (hasheq 'url "h/t" 'n "1.50" 'b "false"))
  (check-equal? (top-level-primitives #"[1]") (hasheq))
  ;; a zip, read back by the system's unzip where there is one
  (let ([z (zip-bytes (list (cons "a.txt" #"hello hello hello") (cons "b/c.json" #"{}")) '(2026 12 17 11 34 22))]
        [unzip (find-executable-path "unzip")])
    (when unzip
      (define f (make-temporary-file "fhir-site-zip-~a.zip"))
      (call-with-output-file f (lambda (o) (write-bytes z o)) #:exists 'truncate)
      (check-equal? (with-output-to-string (lambda () (system* unzip "-p" f "a.txt"))) "hello hello hello")
      (check-equal? (with-output-to-string (lambda () (system* unzip "-p" f "b/c.json"))) "{}")
      (delete-file f)))
  ;; the same inputs, the same bytes
  (check-equal? (package-tgz es #:package-json "{}" #:mtime 1765970062) tgz))
