#lang racket/base

;;; describe.rkt — the verb describe: a result (paged, as CSV, diffed against another), a stored
;;; resource (as JSON, as FSH, as the source that wrote it), its history, a type's trail, a
;;; definition by canonical, an element, an operation, the stages not committed.

(require racket/list racket/string racket/match fhir/lang/workspace (only-in fhir/suggest did-you-mean)
         (only-in net/base64 base64-decode)
         (only-in fhir/registry registered-resource registered-resources registered-kinds)
         (only-in fhir/data-source current-data-source data-source-all data-source-read)
         (only-in racket/lazy-require lazy-require)
         (only-in fhir/sd/sd-index resolve-canonical-raw sd-index-available?)
         (only-in fhir/operation operation operation-definition operation-code operation-url operation-levels
                  operation-resource-types)
         "sql.rkt" "trail.rkt" "views.rkt" "fsh-source.rkt" "tools.rkt" "calls.rkt" "json-diff.rkt"
         "results.rkt" "hub.rkt" "data.rkt" "run.rkt" "check.rkt" "artifacts.rkt" "digest.rkt"
         (only-in fhir/ig-config parse-ig-config ig-config-version ig-config-id))

;; Contracted in workspace.rkt; stage reads a history and the definition kinds.
;; the database library, loaded when a store is first read (sql.rkt says why)
(lazy-require [db (sqlite3-connect query-value disconnect)])

(provide conformance-kinds (struct-out text-answer) hub-describe describe-history hub-edit!
         artifact-text as-source as-fsh)                       ; export.rkt writes definitions as their text

(define conformance-kinds '("StructureDefinition" "ValueSet" "CodeSystem" "ConceptMap" "StructureMap"))

;; ---- answers that are text ---------------------------------------------------------------------
;; A TextAnswer is (text-answer string): an answer that is text, not JSON (an FSH rendering), sent
;; as it is (as JSON every newline would be escaped)
(struct text-answer (text))
;; as-fsh : resource -> TextAnswer   the resource as an FSH Instance (fsh/decompile, loaded on demand:
;; fhir-mcp does not depend on fsh) — a third shorter than its JSON for coded data, and the form FSH files use
(define (as-fsh r [stamped '()])
  (define fhir->fsh (with-handlers ([exn:fail? (lambda (_) (error 'describe "as \"fsh\" needs the fsh package"))])
                      (dynamic-require 'fsh/decompile 'fhir->fsh)))
  ;; `Usage: #example` is what an Instance means without it: not said; nor the store's bookkeeping
  ;; (meta.versionId, meta.lastUpdated — describe as JSON shows them), nor the profiles staging claims
  ;; by itself (workspace.yaml's `profiles`: a correction staged again gets them again)
  (define meta (let ([m (hash-ref r 'meta #f)])
                 (and (hash? m)
                      (let* ([m (hash-remove (hash-remove m 'versionId) 'lastUpdated)]
                             [ps (let ([p (hash-ref m 'profile '())]) (if (list? p) (filter (lambda (u) (not (member u stamped))) p) p))])
                        (if (null? ps) (hash-remove m 'profile) (hash-set m 'profile ps))))))
  (define r* (cond [(not meta) r] [(zero? (hash-count meta)) (hash-remove r 'meta)] [else (hash-set r 'meta meta)]))
  (text-answer (regexp-replace #rx"\nUsage: #example(?=\n|$)" (fhir->fsh r*) "")))

;; stamped-profiles : hub resource -> (listof canonical)   the profiles staging claims by itself
(define (stamped-profiles h r)
  (hash-ref (ws-config-profiles (workspace-config (hub-ws h))) (hash-ref r 'resourceType) '()))

;; fsh-aliased : string [#:more line] -> string   FSH whose code systems are named once: each url
;; written before a code (`http://…/mimic-chartevents-d-items#223943`) becomes an alias
;; (`$mimic-chartevents-d-items#223943`) declared at the top — a system said in every coding was
;; most of an instance's text. The aliased text compiles to the same resources.
(define (fsh-aliased text #:more [more #f])
  ;; a url written once is left as it is: its alias would cost more than it saves
  (define found (map cadr (regexp-match* #px"(?<=[ (=])(https?://[^\\s#\"|()]+)(?=[|#])" text #:match-select values)))
  (define urls (filter (lambda (u) (> (count (lambda (x) (equal? x u)) found) 1)) (remove-duplicates found)))
  (define names
    (for/fold ([acc '()] #:result (reverse acc)) ([u (in-list urls)])
      (define base (let* ([seg (last (string-split u "/"))]
                             [seg (if (regexp-match? #rx"[.]" seg) (car (string-split seg ".")) seg)]   ; loinc.org -> loinc
                             [b (regexp-replace* #px"[^A-Za-z0-9_-]" seg "")])
                        (if (string=? b "") "cs" b)))
      (define name (let loop ([n 1]) (let ([c (if (= n 1) (string-append "$" base) (format "$~a~a" base n))])
                                       (if (assoc c (map (lambda (p) (cons (cdr p) #t)) acc)) (loop (add1 n)) c))))
      (cons (cons u name) acc)))
  (define body
    (for/fold ([t text]) ([p (in-list names)])
      (regexp-replace* (pregexp (string-append "(?<=[ (=])" (regexp-quote (car p)) "(?=[|#])")) t (regexp-replace-quote (cdr p)))))
  (string-append
   (if (null? names) "" (string-append (string-join (for/list ([p (in-list names)]) (format "Alias: ~a = ~a" (cdr p) (car p))) "\n") "\n\n"))
   body
   (if more (string-append "\n\n" more) "")))

;; as-source : resource -> text-answer   the text a resource carries as an attachment: the source a
;; commit's Provenance holds (a contained DocumentReference, base64), a DocumentReference's, a Binary's
(define (as-source r)
  (define (attachments x)
    (match (hash-ref x 'resourceType #f)
      ["Binary" (list (hasheq 'data (hash-ref x 'data "") 'contentType (hash-ref x 'contentType "")))]
      ["DocumentReference" (for/list ([c (in-list (hash-ref x 'content '()))] #:when (hash? (hash-ref c 'attachment #f))) (hash-ref c 'attachment))]
      [_ (append-map attachments (filter hash? (hash-ref x 'contained '())))]))
  (define a (for/first ([a (in-list (attachments r))] #:when (string? (hash-ref a 'data #f))) a))
  (unless a (error 'describe (format "~a/~a carries no source text (as: \"source\" reads a commit's Provenance, a DocumentReference or a Binary)"
                                     (hash-ref r 'resourceType "?") (hash-ref r 'id "?"))))
  (text-answer (bytes->string/utf-8 (base64-decode (string->bytes/utf-8 (hash-ref a 'data))) #\?)))

;; ---- describe ----------------------------------------------------------------------------------
(define (hub-describe h ref args)
  (define fsh? (equal? (hash-ref args 'as #f) "fsh"))
  (define source? (equal? (hash-ref args 'as #f) "source"))
  (define (shown r) (cond [(and fsh? (hash? r) (string? (hash-ref r 'resourceType #f)))
                                (text-answer (fsh-aliased (text-answer-text (as-fsh r (stamped-profiles h r)))))]
                          [(and source? (hash? r)) (as-source r)]
                          [else r]))
  (define offset (let ([o (hash-ref args 'offset 0)]) (if (exact-nonnegative-integer? o) o 0)))
  (define limit (let ([l (hash-ref args 'limit 20)]) (if (exact-positive-integer? l) l 20)))
  (define against (let ([a (hash-ref args 'against #f)]) (and (string? a) a)))
  ;; what the workspace's files define is read first, as run and query read it: a shell's first
  ;; call is a new process, and a canonical the workspace defines was "no definition" there.
  ;; Results, stages and the data's census are not the files'.
  (unless (or (regexp-match? #rx"^result://" ref) (member ref '("stages" "data")) (regexp-match? #rx"^data/" ref))
    (refresh-unless-settled! h))
  (with-hub h
    (lambda ()
      (cond
        [(and (regexp-match? #rx"^result://" ref) (equal? (hash-ref args 'as #f) "csv") (not against))
         (result-csv h ref offset (let ([l (hash-ref args 'limit #f)]) (if (exact-positive-integer? l) l 1000))
                     #:columns (column-list (hash-ref args 'columns #f))
                     #:sort (let ([v (hash-ref args 'sort #f)]) (and (string? v) v)))]
        ;; a page of a search's resources as FSH: one Alias block for the code systems they share
        [(and (regexp-match? #rx"^result://" ref) fsh? (not against))
         (define st (or (result-of h ref) (error 'describe (format "no result ~a (results: ~a)" ref (result-listing h)))))
         (define rows (run-result-rows (stored-result st)))
         (define page (take (drop rows (min offset (length rows))) (min limit (max 0 (- (length rows) offset)))))
         (define rs (for/list ([row (in-list page)] #:when (and (hash? row) (hash? (hash-ref row 'json #f)))) (hash-ref row 'json)))
         (when (null? rs) (error 'describe (format "~a holds no resources to write as FSH (as=\"csv\" gives its rows)" ref)))
         (text-answer
          (fsh-aliased
           (string-join (for/list ([r (in-list rs)]) (text-answer-text (as-fsh r (stamped-profiles h r)))) "\n\n")
           #:more (and (> (length rows) (+ offset (length page)))
                       (format "// ~a more: ~a" (- (length rows) offset (length page))
                               (call-text "describe" (list (cons 'ref ref) (cons 'as "fsh") (cons 'offset (+ offset (length page))))))))) ]
        [(regexp-match? #rx"^result://" ref) (describe-result h ref offset limit against)]
        [(equal? ref "stages") (describe-stages h)]
        ;; what the data holds: its types and how many (`data`); one type's search parameters with
        ;; their commonest values, and the elements its resources carry (`data/Observation`)
        [(equal? ref "data") (describe-data h)]
        [(regexp-match #px"^data/([A-Z][A-Za-z]+)$" ref) => (lambda (m) (describe-data-type h (cadr m)))]
        [(regexp-match #px"^(?:([A-Za-z]+)/)?[$]([A-Za-z-]+)$" ref) (describe-operation ref)]
        [(regexp-match? #rx"/OperationDefinition/" ref) (describe-operation ref)]
        ;; where each stored value came from, for a type: its current version with who, when, why and
        ;; from which file and line (a join copied from deep in the guide answered it before)
        ;; (`describe ref=Observation as=trail`), or every version of one (`ref=Observation/a1/_history
        ;; as=trail`, as=csv too), with its value; `columns`/`sort` as for any table
        [(and (member (hash-ref args 'as #f) '("trail" "csv"))
              (or (and (equal? (hash-ref args 'as #f) "trail") (regexp-match #px"^([A-Z][A-Za-z]+)$" ref))
                  (regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)/_history$" ref)))
         => (lambda (m)
              (define name (if (pair? (cddr m))
                               (string-append (string-downcase (cadr m)) "_" (string-replace (caddr m) "-" "_") "_history")
                               (string-append (string-downcase (cadr m)) "_trail")))
              (define uri (hash-ref (parameterize ([current-extra-tables (apply trail-tables h (cdr m))])
                                      (hub-query h "sql" (apply trail-sql h (cdr m)) (hasheq 'name name)))
                                    'result))
              ;; called from elsewhere, a source file and its line read from where the call was made
              ;; (`patients.fsh:22`, not the workspace's `../patients.fsh:22`): this answer is for
              ;; opening; SQL's `trail` keeps the one form
              (unless (at-root? h) (paths-from-here! h uri))
              (define csv (hub-describe h uri
                                        (for/hasheq ([k (in-list '(as columns sort limit))] #:when (hash-ref args k #f))
                                          (values k (if (eq? k 'as) "csv" (hash-ref args k))))))
              ;; CSV only (a `#` note line after it was a junk row in a CSV tool); `source`/`at` are the
              ;; trail's own paths, relative to the workspace — the skill and history's `paths` say so
              csv)]
        ;; a definition as the text that states it, to edit (`write path=… ref=…` saves it as a file)
        [(and source? (artifact-of h ref)) => (lambda (r) (text-answer (cdr (artifact-text h r))))]
        ;; the source text a stored resource was written from, read through its newest Provenance —
        ;; no id to copy (`describe ref=Observation/a1/_history as=source`, or the resource itself)
        [(and source? (let ([m (regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)(?:/_history)?$" ref)])
                        (and m (not (member (cadr m) '("Provenance" "DocumentReference" "Binary"))) m)))
         => (lambda (m)
              (define pv (let ([vs (hash-ref (describe-history h (cadr m) (caddr m)) 'versions '())])
                           (for/first ([v (in-list vs)] #:when (hash-ref v 'provenance #f)) (hash-ref v 'provenance))))
              (define read (data-source-read (current-data-source)))
              ;; data no commit kept a text for (loaded, or staged as JSON): the resource itself, as
              ;; the FSH an author writes — an instance of its profile — to edit and stage again
              (define stored (and (not (regexp-match? #rx"/_history$" ref)) (read (cadr m) (caddr m))))
              (define (provenance-text) (as-source (read "Provenance" (cadr (regexp-match #rx"^Provenance/(.+)$" pv)))))
              (define whole
                (cond [(and stored (not pv)) #f]
                      [stored (with-handlers ([exn:fail? (lambda (_) #f)]) (provenance-text))]
                      [pv (provenance-text)]
                      [else (error 'describe (format "~a was not written by a commit: no Provenance holds its source" ref))]))
              ;; this resource's own Instance, not the whole file it came in (six instances answered
              ;; for one); `describe ref=<the Provenance> as=source` gives the whole text
              (define block (and whole (instance-block (text-answer-text whole) (caddr m))))
              (cond [block (text-answer block)]
                    [whole whole]
                    [else (text-answer (instance-fsh h stored))]))]
        [(regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)/_history$" ref)
         => (lambda (m) (history-from-here h (describe-history h (cadr m) (caddr m))))]
        ;; what is recorded about one patient (or any resource others name as their subject)
        [(and (equal? (hash-ref args 'as #f) "summary") (regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)$" ref))
         => (lambda (m) (describe-subject h (cadr m) (caddr m) #:asof (hash-ref args 'asof #f)))]
        [(regexp-match #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)$" ref)
         => (lambda (m) (shown (or ((data-source-read (current-data-source)) (cadr m) (caddr m))
                                   (registered-resource (cadr m) (caddr m))
                                   (error 'describe (format "no ~a in the data or the workspace" ref)))))]
        [(regexp-match? #rx"://" ref)
         ;; a canonical: the version asked for among the stored ones (`url|0.1.0`), else the
         ;; workspace's working copy, the store's current version, the packages
         (define r (or (and (regexp-match? #rx"[|]" ref) (stored-artifact h ref))
                       (for/or ([k (in-list (registered-kinds))]) (registered-resource k ref))
                       (stored-artifact h ref)
                       (and (sd-index-available?) (for/or ([k (in-list conformance-kinds)]) (resolve-canonical-raw k ref)))))
         (if r (shown (trim-definition r)) (error 'describe (format "no definition ~a in the workspace, the store or the packages" ref)))]
        [(regexp-match #px"^([A-Z][A-Za-z]+)(?:[.](.+))?$" ref)
         => (lambda (m) (describe-element (cadr m) (caddr m) ref))]
        [else (search-definitions ref)]))))

;; ---- a definition as its text (edit) ------------------------------------------------------------
;; The store holds each definition as a resource; the languages are how it is read and written. A
;; stored definition comes back as the text that states it, so a working file deleted, or never
;; here, is one call away.

;; artifact-of : hub ref -> artifact | #f   the stored definition a canonical (`url`, `url|version`)
;; or a Type/id names; else the one a workspace file defines
(define (artifact-of h ref)
  (define r
    (match ref
      [(pregexp #px"^([A-Z][A-Za-z]+)/([A-Za-z0-9.-]+)$" (list _ type id))
       (and (member type artifact-types) ((data-source-read (current-data-source)) type id))]
      [(regexp #rx"://") (or (stored-artifact h ref) (for/or ([k (in-list artifact-types)]) (registered-resource k ref)))]
      [_ #f]))
  (and (hash? r) (artifact? r) r))

;; artifact-text : hub artifact -> (cons language string)   the language a definition is written in
;; and its text: the text its commit kept (kept-text), else written from the resource — a library's
;; CQL (FHIR keeps it as the library's content), the guide's sushi-config.yaml, a StructureMap as
;; the mapping language, FSH for the rest (decompiled). An archived version is written under its own id.
(define (artifact-text h stored)
  (define r (unarchived stored))
  (or (kept-text h stored)
      (match (hash-ref r 'resourceType #f)
        ["ImplementationGuide" (cons "ig" (guide-text r))]
        ["Library" (cond [(library-cql r) => (lambda (cql) (cons "cql" cql))]
                         [else (cons "fsh" (definition-fsh r))])]
        ["StructureMap" (cons "fml" (map-text r))]
        ;; a definition by what defines it; data as an instance of its profile
        [_ (cons "fsh" (if (string? (hash-ref r 'url #f)) (definition-fsh r) (instance-fsh h r)))])))

;; kept-text : hub stored -> (cons language string) | #f   the text the commit of this version kept
;; for it — its own file (a guide's commit names each definition's; a file or FSH staged alone is
;; the source) — when that is a text of the language that defines such a resource: the author's own
;; lines, comments and RuleSets included. A released version archived by a later commit has none.
(define (kept-text h stored)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define type (hash-ref stored 'resourceType))
    (define id (hash-ref stored 'id))
    (define newest (car (hash-ref (describe-history h type id) 'versions)))
    (define pv ((data-source-read (current-data-source)) "Provenance" (cadr (regexp-match #rx"^Provenance/(.+)$" (hash-ref newest 'provenance)))))
    (define text (text-answer-text (as-source pv)))
    (match (list (source-language pv) type)
      [(list "fsh" _) (let ([block (definition-block text id)]) (and block (cons "fsh" block)))]
      [(list "cql" "Library") (cons "cql" text)]
      [(list "vcl" "ValueSet") (cons "vcl" text)]
      [(list "fml" "StructureMap") (cons "fml" text)]
      ;; the guide's file, when it is the file of this version of this guide
      [(list "ig" "ImplementationGuide")
       (define c (parse-ig-config text))
       (and (equal? (ig-config-version c) (hash-ref stored 'version #f))
            (equal? (ig-config-id c) (or (hash-ref stored 'packageId #f) id))
            (cons "ig" text))]
      [_ #f])))

;; source-language : Provenance -> language | #f   the workspace language of the source text it
;; holds: by the file's name, else by the content type (FSH written in a stage has no file)
(define (source-language pv)
  (define attachment
    (for*/first ([c (in-list (hash-ref pv 'contained '()))] [d (in-list (hash-ref c 'content '()))]
                 [a (in-value (hash-ref d 'attachment #f))] #:when (hash? a))
      a))
  (and attachment
       (or (let ([title (hash-ref attachment 'title #f)]) (and (string? title) (regexp-match? #rx"[.]" title) (workspace-language-of title)))
           (match (hash-ref attachment 'contentType #f) ["text/fsh" "fsh"] ["text/cql" "cql"] ["text/fhir-mapping" "fml"] [_ #f]))))

;; library-cql : Library -> string | #f   its CQL, when it carries one
(define (library-cql r)
  (for/first ([c (in-list (hash-ref r 'content '()))]
              #:when (and (hash? c) (equal? (hash-ref c 'contentType #f) "text/cql") (string? (hash-ref c 'data #f))))
    (bytes->string/utf-8 (base64-decode (string->bytes/utf-8 (hash-ref c 'data))) #\?)))

;; definition-fsh : artifact -> string   as FSH, without what its collection gives it (version,
;; status, experimental flag, publisher — artifacts.rkt): stated in the text, they would no longer
;; follow the guide
(define (definition-fsh r)
  (text-answer-text (as-fsh (for/fold ([r r]) ([k (in-list '(version status experimental publisher))]) (hash-remove r k)))))

;; instance-fsh : hub resource -> string   a resource that is data, as the FSH an author writes: an
;; Instance OF the profile it claims, its entries by the profile's slices, nothing the profile fixes
;; (fsh/instance-of: each shortening kept only when the text compiles, in this workspace's context,
;; to exactly the resource); as `as-fsh` writes it when it claims no profile the workspace knows
(define (instance-fsh h r)
  (define plain (text-answer-text (as-fsh r)))
  (with-handlers ([exn:fail? (lambda (_) plain)])
    (define of-profile (dynamic-require 'fsh/instance-of 'fhir->fsh/of-profile))
    (define version (dynamic-require 'fsh/compile 'fsh-fhir-version))
    (define meta (let ([m (hash-ref r 'meta #f)]) (and (hash? m) (hash-remove (hash-remove m 'versionId) 'lastUpdated))))
    (define r* (cond [(not meta) r] [(zero? (hash-count meta)) (hash-remove r 'meta)] [else (hash-set r 'meta meta)]))
    (parameterize ([version (ws-config-fhir-version (workspace-config (hub-ws h)))])
      (regexp-replace #rx"\nUsage: #example(?=\n|$)" (of-profile r*) ""))))

;; map-text : StructureMap -> string   as the mapping language (fml's printer: the specified language)
(define (map-text sm)
  (define (fml module name)
    (with-handlers ([exn:fail:filesystem? (lambda (_) (error 'describe "a StructureMap is written back as the mapping language by the fml package"))])
      (dynamic-require module name)))
  ((fml 'fml/print 'fml->text) ((fml 'fml/structuremap 'structuremap->fml) sm)))

(define (guide-text g)
  ((with-handlers ([exn:fail? (lambda (_) (error 'describe "an implementation guide is written back as sushi-config.yaml by the fsh package"))])
     (dynamic-require 'fsh/ig 'implementation-guide->config-text))
   g))

;; hub-edit! : hub path ref -> jsexpr   a stored definition written into the workspace as the file
;; that states it (write's answer: its problems), under a path of its language
(define (hub-edit! h p ref)
  (define-values (language text)
    (with-hub h (lambda ()
                  (define r (or (artifact-of h ref)
                                (error 'write (format "no definition ~a in the store or the workspace (`ref` is a canonical, or the Type/id of a definition)" ref))))
                  (define lt (artifact-text h r))
                  (values (car lt) (cdr lt)))))
  (unless (equal? (workspace-language-of (inside h p)) language)
    (error 'write (format "~a is written as ~a" ref
                          (match language
                            ["ig" (format "the workspace's ~a" ig-file-name)] ["cql" "CQL: a .cql file"] ["vcl" "VCL: a .vcl file"]
                            ["fml" "FML: a .map file"] [_ "FSH: a .fsh file"]))))
  (hash-set (hub-write! h p text) 'from ref))

;; ---- history -----------------------------------------------------------------------------------
;; describe-history : hub type id -> jsexpr   every version of a stored resource, newest first: when,
;; what changed since the one before, and the Provenance that wrote it (who, why, from what)
(define (describe-history h type id)
  (define p (or (data-store-path h) (error 'describe "history is kept by the workspace's store: data: fhir.db")))
  (define-values (store catalog) (open-store p (hub-packages h)))
  (define versions (reverse ((dynamic-require 'fhir/store/fhir-engine 'fhir-history) store type id)))   ; oldest first
  (when (null? versions) (error 'describe (format "no ~a/~a in the store" type id)))
  (define (vid r) (hash-ref (hash-ref r 'meta (hasheq)) 'versionId "?"))
  ;; the Provenances naming this resource, by the version they name
  (define provs
    (for*/hash ([pv (in-list ((dynamic-require 'fhir/store/fhir-engine 'fhir-search) store "Provenance"
                                                                                    (list (cons "target" (format "~a/~a" type id)))
                                                                                    #:search-params catalog))]
                [t (in-list (hash-ref pv 'target '()))]
                [m (in-value (regexp-match #px"^([A-Za-z]+)/([^/]+)/_history/([^/]+)$" (hash-ref t 'reference "")))]
                #:when (and m (equal? (cadr m) type) (equal? (caddr m) id)))
      (values (cadddr m) pv)))
  (define entries
    (for/list ([cur (in-list versions)] [prev (in-list (cons #f versions))])
      (define pv (hash-ref provs (vid cur) #f))
      (for/fold ([e (hasheq 'version (vid cur)
                            'recorded (hash-ref (hash-ref cur 'meta (hasheq)) 'lastUpdated "?")
                            'changed (if prev (json-diff prev cur) "created"))])
                ([kv (in-list (if pv
                                  (list (cons 'provenance (format "Provenance/~a" (hash-ref pv 'id "?")))
                                        ;; the commit's time, as the trail and the Provenance say it
                                        (cons 'recorded (hash-ref pv 'recorded #f))
                                        (cons 'agent (let ([a (hash-ref pv 'agent '())]) (and (pair? a) (let ([w (hash-ref (car a) 'who (hasheq))]) (or (hash-ref w 'display #f) (hash-ref w 'reference #f))))))
                                        (cons 'reason (provenance-reason pv))
                                        ;; the source as the trail keeps it (relative to the workspace), its
                                        ;; SHA-1 apart, and where in it this version was written — the same
                                        ;; values as SQL's `trail` (one form everywhere)
                                        (cons 'source (provenance-display pv))
                                        (cons 'sha1 (provenance-sha1 pv))
                                        (cons 'at (or (target-at pv (format "~a/~a/_history/~a" type id (vid cur))) (source-line pv id))))
                                  '()))]
                 #:when (cdr kv))
        (hash-set e (car kv) (cdr kv)))))
  ;; `source`/`at` are the trail's own paths (relative to the workspace, as SQL's `trail` has them):
  ;; say where that is when the call was made from elsewhere (a rerun's agent, in the folder above)
  (hasheq 'resource (format "~a/~a" type id) 'versions (reverse entries)))

;; history-from-here : hub history -> history   what `describe … /_history` answers: called from another
;; folder, each version's `source` and `at` read from there, as the trail CSV's do (the JSON said
;; `../bp-a1.fsh` and the CSV beside it `bp-a1.fsh`); SQL's `trail` keeps the workspace's form
(define (history-from-here h hist)
  (if (at-root? h)
      hist
      (hash-set hist 'versions
                (for/list ([v (in-list (hash-ref hist 'versions '()))])
                  (for/fold ([v v]) ([k '(source at)] #:when (string? (hash-ref v k #f)))
                    (hash-set v k (path-from-here h (hash-ref v k))))))))

;; source-line : Provenance id -> "file:line" | #f   the line of the FSH a commit's source holds where
;; the Instance with this id begins (a batch file of many resources: which lines made this one)
(define (source-line pv id [h #f])
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define text (text-answer-text (as-source pv)))
    (define line (instance-line text id))
    (define title (for*/first ([c (in-list (hash-ref pv 'contained '()))]
                               [d (in-list (hash-ref c 'content '()))]
                               [t (in-value (hash-ref (hash-ref d 'attachment (hasheq)) 'title #f))] #:when (string? t))
                    t))
    (and line (format "~a:~a" (if (and title (not (equal? title "fsh"))) (if h (shown-path h title) title) "fsh") line))))

;; provenance-display : Provenance -> string|#f   its source, as written (`../src/a.fsh`)
(define (provenance-display pv)
  (let ([en (hash-ref pv 'entity '())]) (and (pair? en) (hash-ref (hash-ref (car en) 'what (hasheq)) 'display #f))))
;; provenance-sha1 : Provenance -> string|#f   the source's SHA-1, its identifier (as the trail view reads it)
(define (provenance-sha1 pv)
  (let* ([en (hash-ref pv 'entity '())]
         [id (and (pair? en) (hash-ref (hash-ref (car en) 'what (hasheq)) 'identifier #f))])
    (and (hash? id) (equal? (hash-ref id 'system #f) sha1-system) (hash-ref id 'value #f))))
;; target-at : Provenance Type/id/_history/v -> string|#f   the source line the commit wrote this version from
(define (target-at pv ref)
  (for*/first ([t (in-list (hash-ref pv 'target '()))]
               #:when (equal? (hash-ref t 'reference #f) ref)
               [e (in-list (hash-ref t 'extension '()))]
               #:when (equal? (hash-ref e 'url #f) source-line-url))
    (hash-ref e 'valueString #f)))

;; paths-from-here! : hub uri -> void   the result's `source` and `at` cells (a file the trail keeps
;; relative to the workspace, `../patients.fsh:22`) as seen from the current directory, when the file
;; is there to open
(define (paths-from-here! h uri)
  (define st (hash-ref (hub-results h) uri #f))
  (when st
    (define (here v) (path-from-here h v))
    (define r (stored-result st))
    (define rows (for/list ([row (in-list (run-result-rows r))])
                   (if (hash? row)
                       (for/fold ([row row]) ([k '(source at)] #:when (hash-has-key? row k))
                         (hash-set row k (here (hash-ref row k))))
                       row)))
    (hash-set! (hub-results h) uri (struct-copy stored st [result (run-result (run-result-kind r) (run-result-columns r) rows (run-result-summary r))]))))

;; ---- definitions, elements, operations ---------------------------------------------------------
;; trim-definition : resource -> resource   a StructureDefinition without its snapshot (the elements
;; are a describe of Type.path away); the narrative dropped
(define (trim-definition r)
  (define r1 (hash-remove r 'text))
  (if (and (equal? (hash-ref r 'resourceType #f) "StructureDefinition") (hash-has-key? r 'snapshot))
      (hash-set (hash-remove r1 'snapshot) 'snapshot (format "~a elements: ~a" (length (hash-ref (hash-ref r 'snapshot) 'element '())) (call-text "describe" (list (cons 'ref (format "~a.<path>" (hash-ref r 'type "Type")))))))
      r1))

(define (describe-element type path ref)
  (define r (element-info type path))
  (if (string? r) (search-definitions ref) r))

(define (search-definitions q)
  (define rx (regexp (regexp-quote (string-downcase q))))
  (define (hit? s) (and (string? s) (regexp-match? rx (string-downcase s))))
  (define own (for*/list ([k (in-list (registered-kinds))] [r (in-list (registered-resources k))]
                          #:when (or (hit? (hash-ref r 'id #f)) (hit? (hash-ref r 'name #f)) (hit? (hash-ref r 'url #f))))
                (for/hasheq ([key '(resourceType id url name title)] #:when (hash-has-key? r key)) (values key (hash-ref r key)))))
  (hasheq 'query q 'workspace own 'packages (if (sd-index-available?) (find-definitions q #f 30) '())))

(define (describe-operation ref)
  (define o (with-handlers ([exn:fail? (lambda (e) (error 'describe (format "no operation ~a (~a)" ref (exn-message e))))]) (operation ref)))
  (define od (operation-definition o))
  (hasheq 'operation (string-append "$" (operation-code o)) 'url (or (operation-url o) 'null)
          'levels (map symbol->string (operation-levels o)) 'types (operation-resource-types o)
          'title (hash-ref od 'title 'null)
          'inputs (for/list ([p (in-list (hash-ref od 'parameter '()))] #:when (equal? (hash-ref p 'use #f) "in"))
                    (hasheq 'name (hash-ref p 'name) 'type (hash-ref p 'type 'null) 'min (hash-ref p 'min 0) 'max (hash-ref p 'max "1")
                            'documentation (let ([d (hash-ref p 'documentation "")]) (if (> (string-length d) 240) (string-append (substring d 0 240) "…") d))))))

;; ---- results -----------------------------------------------------------------------------------
;; result-csv : hub uri offset limit -> text-answer   a result's rows as CSV, a header line first: the
;; compact form of a table (JSON rows repeat every column name); a last line says what is left
;; #:columns: only these, in this order (a CQL run's table of the defines a person reads: `columns=
;; "Name,Latest Number,Latest Date"`); a name the result lacks is an error listing its columns
;; #:sort: a column to order the rows by (`-Name` descending), numbers as numbers, nulls last
;; ---- the data, described -----------------------------------------------------------------------
;; describe-data : hub -> jsexpr   the data's resource types, largest first, and where to look next
(define (describe-data h)
  (define-values (store _catalog) (search-store h 'describe))
  (define census ((dynamic-require 'fhir/store/census 'store-census) store))
  (hasheq 'data (hub-data-label h)
          'resources (hash-ref census 'resources)
          'types (for/hasheq ([t (in-list (hash-ref census 'types))]) (values (string->symbol (hash-ref t 'type)) (hash-ref t 'count)))
          'next (format "~a: what a type's resources hold (its codes with their names, references, dates, elements); ~a: where a word occurs and the search that finds it"
                        (call-text "describe" (list (cons 'ref "data/<Type>")))
                        (call-text "query" (list (cons 'language "find") (cons 'text "<words>"))))))

;; describe-data-type : hub type -> jsexpr   one type's census (store/census `type-census`): each
;; search parameter that has values with what it holds, the elements the resources carry
(define (describe-data-type h type)
  (define-values (store catalog) (search-store h 'describe))
  (define census ((dynamic-require 'fhir/store/census 'type-census) store catalog type))
  (when (zero? (hash-ref census 'count))
    (define types (map (lambda (t) (hash-ref t 'type)) (hash-ref ((dynamic-require 'fhir/store/census 'store-census) store) 'types)))
    (error 'describe (format "the data holds no ~a~a (it holds: ~a)" type (did-you-mean type types) (string-join types ", "))))
  (hash-set census 'next
            (format "~a for one as FSH; ~a for a page of them; ~a for a count"
                    (call-text "describe" (list (cons 'ref (hash-ref census 'example (string-append type "/<id>"))) (cons 'as "fsh")))
                    (call-text "query" (list (cons 'language "search") (cons 'text (string-append type "?<parameter>=<value>&_count=20"))))
                    (call-text "query" (list (cons 'language "search") (cons 'text (string-append type "?<parameter>=<value>&_summary=count")))))))

;; describe-subject : hub type id -> jsexpr   what is recorded about one resource — a Patient,
;; usually — in one answer: the resource in a line, how many resources of each type name it as
;; their patient or subject (store/census `subject-census`: a lookup per type), and for a Patient
;; the latest encounters (class, period, status), so "the current stay" and "the last visit" are
;; read, not searched for
(define (describe-subject h type id #:asof [asof #f])
  (define r (or ((data-source-read (current-data-source)) type id)
                (error 'describe (format "no ~a/~a in the data" type id))))
  (define-values (store catalog) (search-store h 'describe))
  (define ref (format "~a/~a" type id))
  (define counts ((dynamic-require 'fhir/store/census 'subject-census) store catalog type id))
  (define (row x) (for/hasheq ([kv (in-list (digest x))] #:unless (memq (car kv) '(subject patient))) (values (car kv) (cdr kv))))
  ;; the trail's own records (a commit's Provenance and AuditEvent name what they wrote) apart from
  ;; what is recorded about the patient
  (define-values (trail held) (partition (lambda (c) (member (car c) '("Provenance" "AuditEvent"))) counts))
  (define base0
    (hasheq 'resource ref
            'is (row r)
            'holds (for/hasheq ([c (in-list held)]) (values (string->symbol (car c)) (cdr c)))
            'next (format "~a for a page of one type, newest first (date is the type's own date parameter: ~a names it)"
                          (call-text "query" (list (cons 'language "search") (cons 'text (format "<Type>?patient=~a&_sort=-date&_count=20" ref))))
                          (call-text "describe" (list (cons 'ref "data/<Type>"))))))
  (define base (if (null? trail) base0
                   (hash-set base0 'trail (for/hasheq ([c (in-list trail)]) (values (string->symbol (car c)) (cdr c))))))
  (cond
    [(and (equal? type "Patient") (assoc "Encounter" counts) (not asof))
     (define-values (encounters _ignored total)
       ((dynamic-require 'fhir/store/fhir-engine 'fhir-search/page) store "Encounter"
        (list (cons "patient" ref) (cons "_sort" "-date") (cons "_count" "1000")) #:search-params catalog))
     (hash-set* base
                'current (encounters-open ref encounters)
                'encounters
                (hasheq 'total total
                        'latest (for/list ([e (in-list (take encounters (min 10 (length encounters))))])
                                  (hash-set (row e) 'resource (format "Encounter/~a" (hash-ref e 'id "?"))))))]
    [(and (equal? type "Patient") (assoc "Encounter" counts))
     (define-values (encounters _ignored _total)
       ((dynamic-require 'fhir/store/fhir-engine 'fhir-search/page) store "Encounter"
        (list (cons "patient" ref) (cons "_sort" "-date") (cons "_count" "1000")) #:search-params catalog))
     (define at (instant-text asof))
     (define-values (said listed) (encounters-at at encounters row))
     ;; the time comes first and in words: what was open then, and that nothing later had happened
     (hash-set* base
                'asof said
                'encounters listed
                'next (format "~a for a page of one type as it stood then, newest first: a date with no zone is the record's own clock, and nothing dated after ~a had happened (date is the type's own date parameter: ~a names it)"
                              (call-text "query" (list (cons 'language "search")
                                                       (cons 'text (format "<Type>?patient=~a&date=le~a&_sort=-date&_count=20" ref at))))
                              at
                              (call-text "describe" (list (cons 'ref "data/<Type>")))))]
    [else base]))

;; ---- a patient as of a time ----------------------------------------------------------------------
;; "During this hospital visit", "the current ICU stay": a question asked at a time means the
;; encounters open then. Every encounter of a dataset recorded after the fact has ended, so a
;; reader that computes from "the last stay" answers a question whose true answer is that there is
;; no open stay. The summary as of a time says which began by then, and which of those were open.

;; instant-text : string -> string   "2116-12-31 23:59" -> "2116-12-31T23:59", comparable as text
;; with a FHIR dateTime's leading part (the zone is not compared: a few hours at most)
(define (instant-text s) (string-replace (string-trim s) " " "T"))

;; period-bound : Encounter key -> string | #f   its period's start or end, as written
(define (period-bound e k)
  (let* ([p (hash-ref e 'period (hasheq))] [v (and (hash? p) (hash-ref p k #f))]) (and (string? v) v)))

;; encounters-open : patient-ref (listof Encounter) -> string   with no time named: which
;; encounters are recorded as still open (no end), or that none is
(define (encounters-open ref encounters)
  (define open (filter (lambda (e) (not (period-bound e 'end))) encounters))
  (define ends (sort (filter values (map (lambda (e) (period-bound e 'end)) encounters)) string>?))
  (if (pair? open)
      (format "open (no end recorded): ~a"
              (string-join (for/list ([e (in-list open)])
                             (format "Encounter/~a (since ~a)" (hash-ref e 'id "?") (or (period-bound e 'start) "?")))
                           ", "))
      (format "NO encounter is open: each has ended, the last ~a. There is no current stay, visit or admission; ~a answers for an earlier time"
              (if (pair? ends) (car ends) "?") (call-text "describe" (list (cons 'ref ref) (cons 'as "summary") (cons 'asof "<time>"))))))

;; encounters-at : asof (listof Encounter) (Encounter -> row) -> (values statement jsexpr)
;; The statement is the answer to "which stay is the current one": the encounters open at the
;; time, or that none was and when the last had ended — said in a sentence, because a list of the
;; latest encounters beside `open: none` was read as "the current stay is the latest" (six of
;; FHIR-AgentBench's questions, round 5: each agent had asked for this summary).
(define (encounters-at asof encounters row)
  (define bound period-bound)
  (define (before? a b) (string<=? (substring a 0 (min (string-length a) (string-length b))) b))
  (define begun (filter (lambda (e) (let ([s (bound e 'start)]) (and s (before? s asof)))) encounters))
  (define open (filter (lambda (e) (let ([end (bound e 'end)]) (or (not end) (not (before? end asof))))) begun))
  (define later (- (length encounters) (length begun)))
  (define (ref e) (format "Encounter/~a" (hash-ref e 'id "?")))
  (define (listed es) (for/list ([e (in-list es)]) (hash-set (row e) 'resource (ref e))))
  (define ends (sort (filter values (map (lambda (e) (bound e 'end)) begun)) string>?))
  (define said
    (string-append
     (cond
       [(pair? open)
        (format "at ~a, open: ~a" asof
                (string-join (for/list ([e (in-list open)]) (format "~a (since ~a)" (ref e) (bound e 'start))) ", "))]
       [(null? begun) (format "at ~a no encounter had begun: there is no current or earlier stay, visit or admission then" asof)]
       [else (format "at ~a NO encounter was open: the last had ended ~a. There is no current stay, visit or admission then; `latest` lists the earlier ones"
                     asof (if (pair? ends) (car ends) "(no end recorded)"))])
     (if (zero? later) "" (format "; ~a encounter~a began after it and had not happened then" later (if (= later 1) "" "s")))))
  (values said
          (hasheq 'open (if (null? open) "none" (listed open))
                  'begun (length begun)
                  'later later
                  'latest (listed (take begun (min 10 (length begun)))))))

(define (result-csv h uri offset limit #:columns [wanted #f] #:sort [sort-by #f])
  (define st (or (result-of h uri) (error 'describe (format "no result ~a (results: ~a)" uri (result-listing h)))))
  (define r (stored-result st))
  (define all-cols (map (lambda (c) (format "~a" c)) (run-result-columns r)))
  (define cols
    ;; a search's rows as a table are their digests; the JSON is a column only when asked for
    (cond [(not wanted) (if (equal? (run-result-kind r) "resources") (remove "json" all-cols) all-cols)]
          [else (for ([c (in-list wanted)] #:unless (member c all-cols))
                  (error 'describe (format "~a has no column ~s~a (columns: ~a)" uri c (did-you-mean c all-cols) (string-join all-cols ", "))))
                wanted]))
  (define rows (sorted-rows (run-result-rows r) sort-by all-cols uri))
  (define page (take (drop rows (min offset (length rows))) (min limit (max 0 (- (length rows) offset)))))
  (define (line cells) (string-join (map csv-cell cells) ","))
  (text-answer
   (string-append
    (string-join (cons (line cols)
                       (for/list ([row (in-list page)])
                         (line (for/list ([c (in-list cols)]) (if (hash? row) (hash-ref row (string->symbol c) 'null) row)))))
                 "\n")
    (let ([next (+ offset (length page))])
      (if (< next (length rows)) (format "\n… ~a more rows: ~a" (- (length rows) next) (call-text "describe" (list (cons 'ref uri) (cons 'as "csv") (cons 'offset next)))) "")))))

(define (describe-result h uri0 offset limit against)
  (define st (or (result-of h uri0) (error 'describe (format "no result ~a (results: ~a)" uri0 (result-listing h)))))
  (define uri (or (result-uri h uri0) uri0))                ; result://latest, a name: the numbered result
  (define r (stored-result st))
  (cond
    [against
     (define other (or (result-of h against) (error 'describe (format "no result ~a" against))))
     (diff-results (stored-result other) r against uri)]
    [else
     (define rows (run-result-rows r))
     (define page (take (drop rows (min offset (length rows))) (min limit (max 0 (- (length rows) offset)))))
     (hasheq 'result uri 'kind (run-result-kind r) 'columns (run-result-columns r) 'total (length rows)
             'offset offset 'rows page 'summary (run-result-summary r)
             'source (result-source h st))]))

;; result-source : hub stored -> jsexpr   what a result came from: the file (or query), its hash, the
;; options, and the data it ran over (the store's latest write) — enough to run it again and compare
(define (result-source h st)
  (for/fold ([src (hasheq 'language (stored-language st) 'sha1 (text-sha1 (stored-text st)))])
            ([kv (in-list (list (cons 'file (or (and (stored-path st) (rel h (stored-path st)))
                                                (let ([f (hash-ref (stored-options st) 'textFile #f)]) (and f (shown-path h f)))))
                                (cons 'reads (hash-ref (stored-options st) 'reads #f))
                                (cons 'entry (hash-ref (stored-options st) 'entry #f))
                                (cons 'over (hash-ref (stored-options st) 'over #f))
                                (cons 'data (hub-data-label h))
                                (cons 'dataAsOf (store-as-of h))))]
             #:when (or (string? (cdr kv)) (pair? (cdr kv))))
    (hash-set src (car kv) (cdr kv))))

;; store-as-of : hub -> string | #f   the instant of the store's latest write
(define (store-as-of h)
  (define p (data-store-path h))
  (and p (file-exists? p)
       (with-handlers ([exn:fail? (lambda (_) #f)])
         (define c (sqlite3-connect #:database p #:mode 'read-only))
         (begin0 (let ([v (query-value c "SELECT max(last_updated) FROM fhir_history")]) (and (string? v) v))
                 (disconnect c)))))

;; ---- the trail of a type -----------------------------------------------------------------------
;; trail-tables : hub type [id] -> (listof (cons name thunk))   what trail-sql joins, each a
;; ViewDefinition's rows: `trail_values` (values-view: the type's subject, value and date — over the
;; current resources, or every version of one), `patient_names` (names-view)
(define (trail-tables h type [id #f])
  (define resources
    (if id
        (filter (lambda (r) (equal? (hash-ref r 'id #f) id))
                (if (data-store-path h) (history-resources (data-store-path h) type)
                    ((data-source-all (hub-data h)) type)))
        ((data-source-all (hub-data h)) type)))
  (list (cons "trail_values" (lambda () (view-table (values-view type (element? type)) resources)))
        (cons "patient_names" (lambda () (view-table (names-view) ((data-source-all (hub-data h)) "Patient"))))))

;; trail-sql : hub type [id] -> sql   each stored resource of the type at its current version, with the
;; trail (who, when, why, from which file and line) — or, given an id, every version of that one
;; resource, newest first. The columns are views' (views.rkt): `value` reads a value[x], else the
;; components' values in order (a blood pressure: `120 mm[Hg] / 80 mm[Hg]`); `name` is the subject's
;; (a Patient's own name for a Patient). Only what the type has is a column.
(define (trail-sql h type [id #f])
  (define has? (element? type))
  (define patient? (equal? type "Patient"))
  (define subject? (or (has? 'subject) (has? 'patient)))
  (string-append
   "SELECT v.id, "
   (if subject? "v.subject, " "")
   (cond [patient? "v.name, "] [subject? "n.name, "] [else ""])
   (if (or (has? 'value) (has? 'component)) "v.value, " "")
   (if (for/or ([e '(effective issued authoredOn recordedDate birthDate)]) (has? e)) "v.date, " "")
   "CAST(v.versionId AS INTEGER) AS versionId, t.recorded, t.agent, t.reason, t.source, t.at, t.provenance "
   "FROM trail_values v "
   (if (and subject? (not patient?)) "LEFT JOIN patient_names n ON v.subject = 'Patient/' || n.id " "")
   (format "LEFT JOIN trail t ON t.type = '~a' AND t.id = v.id AND t.versionId = CAST(v.versionId AS INTEGER) " (string-replace type "'" "''"))
   (if id "ORDER BY CAST(v.versionId AS INTEGER) DESC" "ORDER BY v.id")))

;; ---- stages ------------------------------------------------------------------------------------
;; describe-stages : hub -> jsexpr   each stage not committed: its changes, errors and source
(define (describe-stages h)
  (define all
    (for/list ([id (in-list (pending-stage-ids h))] #:when (stage-of h id))
      (define st (stage-of h id))
      (define cs (staged-changes st))
      (hasheq 'stage id
              'changes (length cs)
              'errors (for/sum ([c (in-list cs)]) (length (change-errors c)))
              'resources (for/list ([c (in-list cs)])
                           (format "~a ~a/~a" (change-action c) (hash-ref (change-resource c) 'resourceType "?") (hash-ref (change-resource c) 'id "(new id)")))
              'source (let ([src (staged-source st)]) (or (hash-ref src 'path #f) (hash-ref src 'kind "resources"))))))
  ;; a stage with errors can never be committed: listed apart, with the call that discards them
  ;; (a rerun's agent found its refused stage among the ones waiting to be committed)
  (define-values (refused open) (partition (lambda (s) (positive? (hash-ref s 'errors))) all))
  (define base (hasheq 'stages open))
  (if (null? refused)
      base
      (hash-set* base 'refused refused
                 'next (call-text "stage" (list (cons 'drop (if (= 1 (length refused)) (hash-ref (car refused) 'stage) "refused")))))))

(module+ test
  (require rackunit)
  ;; with no time named, what is open is what has no end; when each has one, that is said outright
  (define (stay id start end)
    (hasheq 'resourceType "Encounter" 'id id 'period (if end (hasheq 'start start 'end end) (hasheq 'start start))))
  (check-equal? (encounters-open "Patient/a" (list (stay "e2" "2125-03-01T10:00:00Z" #f) (stay "e1" "2125-01-01" "2125-01-04")))
                "open (no end recorded): Encounter/e2 (since 2125-03-01T10:00:00Z)")
  (check-regexp-match #rx"^NO encounter is open: each has ended, the last 2125-03-04. There is no current stay, visit or admission; describe.*Patient/a.*asof.*<time>.* answers for an earlier time$"
                      (encounters-open "Patient/a" (list (stay "e2" "2125-03-01" "2125-03-04") (stay "e1" "2125-01-01" "2125-01-04"))))
  ;; as of a time: the sentence, then the lists
  (define-values (said listed)
    (encounters-at "2125-02-01" (list (stay "e2" "2125-03-01" "2125-03-04") (stay "e1" "2125-01-01" "2125-01-04")) (lambda (e) (hasheq))))
  (check-equal? said (string-append "at 2125-02-01 NO encounter was open: the last had ended 2125-01-04. There is no current stay, visit or "
                                    "admission then; `latest` lists the earlier ones; 1 encounter began after it and had not happened then"))
  (check-equal? (list (hash-ref listed 'open) (hash-ref listed 'begun) (hash-ref listed 'later)) '("none" 1 1)))
