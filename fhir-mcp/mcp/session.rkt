#lang racket/base

;;; session.rkt — the workspace as a Racket session: what `eval` (eval.rkt) evaluates in.
;;;
;;; The nine verbs answer text about results; here each is a procedure whose answer is a VALUE — a
;;; resource, a list of resources, a table's rows — so one call's answer goes into the next without
;;; being written out and read back. Everything is done by the hub (workspace.rkt) as the verbs do
;;; it: results are kept, writes are validated and leave their Provenance.
;;;
;;; A guide's profiles are words (fhir/ig/guide): (us-core-patient (name (family "Lee"))) is a
;;; resource, built and validated, or an error naming every problem. The core specification's types
;;; are words from the start, and (use "hl7.fhir.us.core") adds a guide's.
;;;
;;; A Row is a hasheq, column -> value; a table is a list of them. A resource is its JSON (jsexpr).

(require (for-syntax racket/base) racket/list racket/match racket/string racket/lazy-require
         "workspace.rkt" (only-in "hub.rkt" hub-ws hub-warnings hub-packages add-package! result-of stored-result)
         (only-in "digest.rkt" digest digest-columns)
         (only-in "data.rkt" validation-issues with-profiles)
         (only-in "resources.rkt" learn-text learn-topics guide-block-text)
         racket/file racket/port
         (only-in fhir/package-set package-manifest package-file find-package)
         (only-in fhir/lang/workspace workspace-config ws-config-fhir-version ws-config-canonical workspace-core-package run-result-rows run-result-columns)
         (only-in fhir/data-source current-data-source data-source-read)
         (only-in fhir/serialize/fhir-json fhir-json->string)
         (only-in fhir/release release-of release-name)
         (only-in fhir/suggest did-you-mean)
         json)
;; loaded when first asked for: a session that only asks SQL needs no guide
(lazy-require [fhir/ig/guide (open-guide guide-words guide-profile-words guide-resource guide-form guide-release guide-name)]
              [fhir/ig/describe (word-description)])
(provide use words form
         resource resources fhirpath cql sql vcl view run explain history describe operation
         check enforce! keep! write! pick help
         ;; for eval.rkt
         start-session! words-for! nearest-name session-warnings session-brief usage table? table-text resource? the-resource)

;; ---- the session ---------------------------------------------------------------------------------
(define h #f)                 ; the Hub
(define guides '())           ; (listof (cons spec Guide)), the newest first
(define owners (make-hasheq)) ; word -> Guide
(define ours (make-hasheq))   ; the words this session bound
(define (start-session! hub) (set! h hub) (set! guides '()) (hash-clear! owners) (hash-clear! ours))

(define (text-of x) (cond [(symbol? x) (symbol->string x)] [(path? x) (path->string x)] [else x]))
(define (say fmt . args) (raise-user-error (apply format fmt args)))
(define (resource? x) (and (hash? x) (string? (hash-ref x 'resourceType #f))))
(define (reference-of r) (format "~a/~a" (hash-ref r 'resourceType) (hash-ref r 'id "?")))

;; session-warnings : -> text   what is wrong with the workspace's own settings (data that cannot be
;; opened reads as no data), "" when nothing is
(define (session-warnings)
  (apply string-append (for/list ([w (in-list (hub-warnings h))]) (format "warning: ~a\n" w))))

;; ---- words ---------------------------------------------------------------------------------------
;; core! : the types of the workspace's FHIR version, as words, the first time a word is wanted
(define (version) (ws-config-fhir-version (workspace-config (hub-ws h))))
(define (core!)
  (when (null? guides)
    (define core (workspace-core-package (hub-ws h)))
    (when core (add! "FHIR" (open-guide (text-of core)) #f))))
;; words-for! : a form about to be evaluated -> void   the types are made words when a form first
;; has a capitalised name in it: opening the core package takes most of a second, and a session that
;; asks SQL never writes one
(define (words-for! f)
  (when (null? guides)
    (when (let has? ([f f]) (cond [(pair? f) (or (has? (car f)) (has? (cdr f)))] [(symbol? f) (regexp-match? #rx"^[A-Z]" (symbol->string f))] [else #f]))
      (core!))))
;; nearest-name : symbol -> string   what an unknown name was meant to be: a word, or the session's own
(define (nearest-name id)
  (did-you-mean (symbol->string id)
                (map symbol->string (append (hash-keys owners) '(use words form resource resources fhirpath cql sql vcl view run explain history describe operation check enforce! keep! write! pick help)))))
(define (add! spec g announce?)
  (define mine (release-name (guide-release g)))
  (define here (release-name (release-of (version))))
  (unless (equal? mine here) (say "~a is a guide for FHIR ~a, and this workspace reads ~a" (guide-name g) mine here))
  (set! guides (cons (cons spec g) (filter (lambda (p) (not (equal? (car p) spec))) guides)))
  (define-values (new taken)
    (for/fold ([new '()] [taken '()]) ([w (in-list (guide-words g))])
      (define id (namespace-symbol->identifier w))
      (cond
        ;; a word of Racket's or the session's own stays what it is
        [(and (list? (identifier-binding id)) (not (hash-ref ours w #f))) (values new (cons w taken))]
        [else
         (hash-set! owners w g)
         (unless (hash-ref ours w #f)
           (hash-set! ours w #t)
           (eval #`(define-syntax (#,id stx)
                     (syntax-case stx ()
                       [(_ . items) #'(the-resource (quasiquote (#,id . items)))]
                       [_ #'(words '#,id)]))))
         (values (cons w new) taken)])))
  (when announce?
    (define ps (own-words g))
    (printf "~a: ~a words\n  ~a\n" (guide-name g) (length ps) (listed (map symbol->string ps) 60))
    (when (pair? taken) (printf "  bound already, so write (the-resource '(~a …)): ~a\n" (car taken) (listed (map symbol->string taken) 10)))))
;; own-words : a guide's profiles, each once: by its id, where it has both an id and a Name
(define (own-words g)
  (define ps (guide-profile-words g))
  (define ids (filter (lambda (w) (regexp-match? #rx"^[a-z]" (symbol->string w))) ps))
  (define (plain w) (string-downcase (regexp-replace* #rx"[^A-Za-z0-9]" (symbol->string w) "")))
  (define short (map plain ids))
  (append ids (filter (lambda (w) (and (not (memq w ids)) (not (ormap (lambda (s) (string-prefix? (plain w) s)) short)))) ps)))
(define (listed ws most)
  (define long? (> (length ws) (+ most 10)))
  (string-append (string-join (if long? (take ws most) ws) ", ") (if long? (format ", and ~a more: (words) lists them" (- (length ws) most)) "")))

;; use : a guide's profiles as words. A package's name, name-version or .tgz, or a folder of FSH
(define (use . specs)
  (core!)
  (for ([s (in-list specs)])
    (define t (text-of s))
    (define spec (if (directory-exists? (build-path (hub-root h) t)) (path->string (simplify-path (path->complete-path t (hub-root h)))) t))
    (define own? (and (directory-exists? spec) (equal? (simplify-path (path->directory-path spec)) (simplify-path (path->directory-path (hub-root h))))))
    (add! spec (if own? (own-guide spec) (open-guide spec #:relative-to (hub-root h))) #t)
    ;; what is written with a guide's words is checked against that guide when it is kept, too: its
    ;; package joins the workspace's context (its own files are there already)
    (unless own?
      (define p (match (string-split spec)
                  [(list n v) (find-package n v)]
                  [_ (cond [(directory-exists? spec) #f] [(file-exists? (path->complete-path t (hub-root h))) (path->complete-path t (hub-root h))] [else (package-file t)])]))
      (when (and p (not (member (path->string p) (map (lambda (q) (if (path? q) (path->string q) q)) (hub-packages h)))))
        (add-package! h (path->string p))
        (printf "  what is kept is checked against it, for this session; `packages:` in workspace.yaml keeps it so\n")))))
;; own-guide : folder -> Guide   the workspace's own profiles. A guide states an id, a canonical and a FHIR
;; version; a workspace with no sushi-config.yaml has them in workspace.yaml, so they are read there
(define (own-guide dir)
  (cond
    [(file-exists? (build-path dir "sushi-config.yaml")) (open-guide dir)]
    [else
     (define c (workspace-config (hub-ws h)))
     (define tmp (make-temporary-directory "workspace-guide-~a"))
     (for ([f (in-list (hash-ref (hub-check h '()) 'files))] #:when (regexp-match? #rx"[.]fsh$" f))
       (copy-file (build-path dir f) (build-path tmp (string-replace f "/" "_")) #t))
     (define deps
       (for*/list ([p (in-list (hub-packages h))] [m (in-value (package-manifest p))]
                   #:when (and m (not (regexp-match? #rx"[.]core$" (hash-ref m 'name "")))))
         (format "  ~a: ~a\n" (hash-ref m 'name) (hash-ref m 'version))))
     (call-with-output-file (build-path tmp "sushi-config.yaml")
       (lambda (o)
         (fprintf o "id: workspace\ncanonical: ~a\nname: Workspace\nstatus: draft\nversion: 0.1.0\nfhirVersion: ~a\nFSHOnly: true\n" (ws-config-canonical c) (version))
         (when (pair? deps) (fprintf o "dependencies:\n~a" (apply string-append deps)))))
     (dynamic-wind void
                   (lambda () (open-guide (path->string tmp)))
                   (lambda () (delete-directory/files tmp)))]))
(define (words [w #f])
  (core!)
  (cond
    [w (define word (if (string? w) (string->symbol w) w))
       (define g (hash-ref owners word #f))
       (unless g (say "no word `~a`~a: (words) lists those there are" word (did-you-mean (symbol->string word) (map symbol->string (hash-keys owners)))))
       (display (word-description g word))]
    [else
     (for ([p (in-list (reverse guides))])
       (printf "~a: ~a\n" (car p) (listed (map symbol->string (if (equal? (car p) "FHIR") (filter (lambda (w) (regexp-match? #rx"^[A-Z]" (symbol->string w))) (guide-words (cdr p))) (own-words (cdr p)))) 200)))]))
;; the-resource : a form in a guide's words -> the resource it states, valid, or every error
(define (the-resource f)
  (core!)
  (define g (and (pair? f) (hash-ref owners (car f) #f)))
  (unless g (say "a form begins with a word: ~s~a" (if (pair? f) (car f) f) (if (and (pair? f) (symbol? (car f))) (did-you-mean (symbol->string (car f)) (map symbol->string (hash-keys owners))) "")))
  (guide-resource g f))
;; form : a resource as the form that writes it, in the newest guide that can
(define (form x)
  (core!)
  ;; without what the store stamps, which nobody writes
  (define r
    (let* ([r (one x)] [m (hash-ref r 'meta #f)] [m2 (and (hash? m) (hash-remove (hash-remove m 'versionId) 'lastUpdated))])
      (cond [(not m2) r] [(hash-empty? m2) (hash-remove r 'meta)] [else (hash-set r 'meta m2)])))
  (or (for/or ([p (in-list guides)]) (guide-form (cdr p) r)) (say "no guide in use has words for ~a" (reference-of r))))

;; ---- reading -------------------------------------------------------------------------------------
;; one : a resource, or the Type/id of one
(define (one x) (cond [(resource? x) x] [(or (string? x) (symbol? x)) (resource x)] [else (say "~e is no resource, and no Type/id" x)]))
(define (resource ref)
  (match (regexp-match #px"^([A-Za-z]+)/([A-Za-z0-9.-]+)$" (text-of ref))
    [(list _ type id) (or (with-hub h (lambda () ((data-source-read (current-data-source)) type id))) (say "there is no ~a" ref))]
    [_ (say "~a is no Type/id" ref)]))

;; asked : a query's answer -> rows. What it left out or could not say is printed, since a value
;; does not carry it
(define (asked language text args)
  (define a (hub-query h language text args))
  (answered a))
(define (answered a)
  (for ([k (in-list '(note ignored warnings))])
    (define v (hash-ref a k #f))
    (when v (printf "~a: ~a\n" k (if (list? v) (string-join (map (lambda (x) (format "~a" x)) v) "; ") v))))
  (define summary (hash-ref a 'summary (hasheq)))
  (for ([k (in-list '(notes matches problems))])
    (define v (and (hash? summary) (hash-ref summary k #f)))
    (when (and v (not (equal? v '()))) (printf "~a: ~a\n" k (if (string? v) v (jsexpr->string v)))))
  (stored-rows (hash-ref a 'result)))
(define (stored-rows uri)
  (define r (stored-result (result-of h uri)))
  (define cs (map (lambda (c) (if (symbol? c) c (string->symbol c))) (or (run-result-columns r) '())))
  (for/list ([row (in-list (run-result-rows r))])
    (cond [(hash? row) (define r (row-of row))
                       (when (andmap (lambda (c) (hash-has-key? r c)) cs) (hash-set! orders r cs))
                       r]
          [else row])))
(define (row-of row) (for/hasheq ([(k v) (in-hash row)] #:unless (eq? k '_resource)) (values k v)))
(define (options pairs)
  (let loop ([ps pairs] [o (hasheq)])
    (match ps ['() o]
      [(list* (? symbol? k) v more) (loop more (hash-set o k v))]
      [_ (say "options come in pairs, a name and its value: 'limit 140")])))

;; resources : a FHIR search -> the resources it finds, whole
(define (resources search)
  (define a (hub-query h "search" (text-of search) (hasheq)))
  (define total (hash-ref a 'total #f))
  (define rows (answered a))
  (define found (filter values (for/list ([r (in-list rows)]) (define ref (hash-ref r 'resource #f)) (cond [(resource? ref) ref] [(string? ref) (with-handlers ([exn:fail:user? (lambda (_) #f)]) (resource ref))] [else #f]))))
  (when (and total (> total (length found))) (printf "~a of ~a: the next are ~a\n" (length found) total (hash-ref a 'next (format "~a&_offset=~a" search (length found)))))
  found)
;; fhirpath : an expression over a resource, or several -> their values; over the data -> rows
(define (fhirpath expression [x #f])
  (cond
    [(not x) (asked "fhirpath" expression (hasheq))]
    [(resource? x) (values-at expression x)]
    [(list? x) (append-map (lambda (r) (values-at expression (one r))) x)]
    [(regexp-match? #rx"/" (text-of x)) (values-at expression (resource x))]
    [else (asked "fhirpath" expression (hasheq 'over (text-of x)))]))
(define (values-at expression r)
  (with-hub h (lambda ()
                (define ast ((dynamic-require 'fhirpath/parser/parse 'parse-fhirpath) expression))
                (define node ((dynamic-require 'fhir/serialize/from-json 'from-json) r #:lenient? #t))
                (map (dynamic-require 'fhirpath/render 'item->fhir-json)
                     ((dynamic-require 'fhirpath/eval 'eval-fhirpath) ast (list ((dynamic-require 'fhir/result/result 'ok-value) node)))))))
(define (cql text . opts)
  (define o (options opts))
  (asked "cql" text (for/hasheq ([(k v) (in-hash o)] ) (values k v))))
(define (sql text . opts) (asked "sql" text (if (null? opts) (hasheq) (hasheq 'parameters (options opts)))))
(define (vcl text) (asked "vcl" text (hasheq)))
(define (view text) (asked "view" text (hasheq)))
(define run-options '(name parameters entry over subject limit columns))
(define (run path . opts)
  (define o (options opts))
  (for ([k (in-hash-keys o)] #:unless (memq k run-options))
    (say "run takes no `~a`~a (it takes ~a)" k (did-you-mean (symbol->string k) (map symbol->string run-options)) (string-join (map symbol->string run-options) ", ")))
  (define rows (answered (hub-run h (text-of path) (hash-remove o 'columns))))
  (define cs (hash-ref o 'columns #f))
  (cond [cs (apply pick rows (if (list? cs) cs (map string-trim (string-split (text-of cs) ","))))] [else rows]))
;; pick : rows column … -> rows   with those columns alone, in that order
(define (pick rows . columns)
  (define cs (map (lambda (c) (string->symbol (text-of c))) columns))
  (define there (remove-duplicates (append-map hash-keys rows)))
  (for ([c (in-list cs)] #:unless (or (null? rows) (memq c there)))
    (say "no column ~a~a: ~a" c (did-you-mean (symbol->string c) (map symbol->string there)) (string-join (map symbol->string there) ", ")))
  (for/list ([r (in-list rows)]) (let ([p (for/hasheq ([c (in-list cs)]) (values c (hash-ref r c (json-null))))]) (hash-set! orders p cs) p)))
;; the order each picked row was asked in, for showing it: a hash has none
(define orders (make-weak-hasheq))
(define (explain ref subject . opts) (hub-explain h (text-of ref) (text-of subject) (options opts)))
(define (describe ref . opts) (let ([a (hub-describe h (text-of ref) (options opts))]) (cond [(text-answer? a) (displayln (text-answer-text a))]
        ;; its `next` names another interface's call
        [(and (hash? a) (not (resource? a))) (hash-remove a 'next)]
        [else a])))
;; history : Type/id -> rows   its versions, newest first: who, when, why, and what changed
(define (history ref)
  (define a (hub-describe h (format "~a/_history" (text-of ref)) (hasheq)))
  (pick (for/list ([v (in-list (hash-ref a 'versions '()))])
          (define c (hash-ref v 'changed ""))
          (for/hasheq ([k (in-list '(version recorded agent reason changed))])
            (values k (if (eq? k 'changed) (if (list? c) (string-join (map (lambda (x) (format "~a" x)) c) "; ") c) (hash-ref v k "")))))
        'version 'recorded 'agent 'reason 'changed))
;; operation : any FHIR operation, on a resource or on none; its inputs in pairs
(define (operation ref . more)
  (define-values (r inputs) (if (and (pair? more) (hash? (car more))) (values (car more) (cdr more)) (values #f more)))
  (hub-apply h (text-of ref) (options inputs) r))

;; ---- checking and writing ------------------------------------------------------------------------
;; check : the workspace's files; or a resource (or several, or Type/id) held to the profiles it
;; claims and the workspace's rules for its type
(define (check . xs)
  (define (lines ref problems) (for ([p (in-list problems)]) (printf "~a: ~a\n" ref p)))
  (cond
    [(null? xs)
     (define a (hub-check h '()))
     (define ps (hash-ref a 'problems '()))
     (for ([p (in-list ps)]) (displayln (if (string? p) p (jsexpr->string p))))
     (when (null? ps) (displayln "no problem in the workspace's files ((check 'data) holds what is stored to the rules)"))]
    [(equal? xs '(data))
     (define d (hash-ref (hub-check h '() #:data? #t) 'data))
     (for ([p (in-list (hash-ref d 'problems '()))]) (displayln p))
     (define trail (for/sum ([t '(Provenance AuditEvent)]) (hash-ref (hash-ref (hash-ref d 'byType (hasheq)) t (hasheq)) 'checked 0)))
     (printf "~a resources stored~a, ~a breaking a rule. Rules for their type: ~a\n" (- (hash-ref d 'checked) trail)
             (if (zero? trail) "" (format " (and ~a that record the changes)" trail)) (hash-ref d 'invalid)
             (let ([ps (hash-ref d 'profiles (hasheq))])
               (if (hash-empty? ps) "none ((enforce! \"a.fsh\") makes a profile one)"
                   (string-join (for/list ([(t us) (in-hash ps)]) (format "~a ~a" t (if (list? us) (string-join us " ") us))) "; "))))]
    ;; what keeping would answer, with nothing written: the same stage, not kept
    [else
     (define flat (append-map (lambda (x) (if (list? x) x (list x))) xs))
     (define-values (texts rest) (partition fsh-text? flat))
     (define rs (map one rest))
     (define answers
       (append (if (pair? texts) (list (hub-stage! h (hasheq 'keep #f 'fsh (string-join texts "\n\n")))) '())
               (if (pair? rs) (list (hub-stage! h (hasheq 'keep #f 'resources rs))) '())))
     (for ([a (in-list answers)])
       (for-each displayln (append (said a 'errors) (said a 'warnings " (warning)") (said a 'changed) (map (lambda (r) (format "warning: ~a" r)) (hash-ref a 'references '())))))
     (define bad (for*/list ([a (in-list answers)] [c (in-list (hash-ref a 'changes '()))] #:when (pair? (hash-ref c 'errors '()))) (hash-ref c 'resource "")))
     (for ([ref (in-list (append (map reference-of rs)
                                 (if (pair? texts) (map (lambda (c) (hash-ref c 'resource "")) (hash-ref (car answers) 'changes '())) '())))]
           #:unless (or (member ref bad) (and (regexp-match? #rx"/[?]$" ref) (pair? bad))))
       (printf "~a: valid\n" ref))]))
;; fsh-text? : FSH given as text, not a Type/id
(define (fsh-text? x) (and (string? x) (regexp-match? #px"(?m:^\\s*(Instance|Alias|RuleSet|Profile|//))" x)))
;; said : a stage's answer, what of each change -> lines
(define (said a k [mark ""])
  (append* (for/list ([c (in-list (hash-ref a 'changes '()))])
             (define v (hash-ref c k '()))
             (for/list ([m (in-list (if (list? v) v (list v)))] #:unless (equal? m "created")) (format "~a~a: ~a" (hash-ref c 'resource "") mark m)))))
;; keep! : write to the data, whole or not at all: resources, lists of them, and FSH text (an
;; Instance, or `Instance: Type/id` with the rules that change it). -> the versions written
(define (keep! #:why [why #f] #:by [by #f] . xs)
  (define flat (append-map (lambda (x) (if (list? x) x (list x))) xs))
  (define-values (texts rs) (partition string? flat))
  (for ([r (in-list rs)]) (unless (resource? r) (say "~e is no resource and no FSH text" r)))
  (when (and (pair? texts) (pair? rs)) (say "give resources, or FSH text: one or the other in a call"))
  (define a (hub-stage! h (if (pair? texts) (hasheq 'fsh (string-join texts "\n\n")) (hasheq 'resources rs))))
  (define id (let ([i (hash-ref a 'stage #f)]) (and (string? i) i)))      ; null when nothing changes
  (define (each k) (map (lambda (l) (string-append "  " l)) (said a k)))
  (define errors (hash-ref a 'errors 0))
  (cond
    [(and (number? errors) (positive? errors))
     (when id (void (hub-stage! h (hasheq 'drop id))))
     (raise-user-error (string-join (cons "not written:" (let ([es (each 'errors)]) (if (null? es) (list (jsexpr->string a)) es))) "\n"))]
    [(not id) (printf "nothing to write: it is stored so already\n") '()]
    [else
     (for ([w (in-list (append (each 'warnings) (each 'changed) (map (lambda (r) (format "  warning: ~a" r)) (hash-ref a 'references '()))))]) (displayln w))
     (define c (hub-commit! h id why #:agent by))
     (for/list ([w (in-list (hash-ref c 'written '()))]) (hash-ref w 'version (hash-ref w 'resource "")))]))
;; write! : a workspace file (FSH, CQL, …) and its problems. A profile only describes until it is
;; enforced, which is said: data that broke a rule just written was stored without a word
(define (write! path text #:enforce [enforce? #f])
  (define a (hub-write! h (text-of path) text #:enforce? enforce?))
  (define ps (hash-ref a 'problems '()))
  (for ([p (in-list ps)]) (displayln (if (string? p) p (jsexpr->string p))))
  (when (null? ps) (printf "~a: written, no problem\n" path))
  (for ([e (in-list (hash-ref a 'enforced '()))]) (printf "  now a rule for what is kept: ~a\n" e))
  (when (pair? (hash-ref a 'notes '()))
    (printf "  its profiles are NOT rules for the data yet: (enforce! ~s) makes them so\n" (text-of path))))
;; enforce! : an FSH file of the workspace -> its profiles hold every resource of their type from now on
(define (enforce! path)
  (define f (build-path (hub-root h) (text-of path)))
  (unless (file-exists? f) (say "there is no file ~a: (write! \"a.fsh\" \"Profile: …\" #:enforce #t) writes a rule and enforces it" path))
  (define a (hub-write! h (text-of path) (file->string f) #:enforce? #t))
  (define es (hash-ref a 'enforced '()))
  (cond [(null? es) (printf "~a: its profiles are rules already, or it has none\n" path)]
        [else (for ([e (in-list es)]) (printf "now a rule for what is kept: ~a\n" e))])
  (check 'data))

;; ---- showing -------------------------------------------------------------------------------------
;; table? : rows that read as one: hashes of plain values, or resources
(define (table? v) (and (pair? v) (list? v) (andmap hash? v)))
(define most-rows 20)
(define widest 60)
(define (table-text rows)
  (define picked (hash-ref orders (car rows) #f))
  (define digests (and (andmap resource? rows) (map (lambda (r) (cons (cons 'resource (reference-of r)) (digest r))) rows)))
  (define cells (if digests (map (lambda (d) (for/hasheq ([p (in-list d)]) (values (car p) (cdr p)))) digests) rows))
  (define cs
    (if picked picked (if digests (cons 'resource (digest-columns digests))
        (let ([ks (remove-duplicates (append-map hash-keys rows))]) (sort ks (lambda (a b) (string<? (rank a) (rank b))))))))
  (define shown (if (> (length cells) most-rows) (take cells most-rows) cells))
  (define (cell v) (define s (cond [(eq? v 'none) ""] [(string? v) v] [(or (hash? v) (list? v) (eq? v (json-null))) (if (eq? v (json-null)) "" (jsexpr->string v))] [else (format "~a" v)]))
    (define flat (string-replace s "\n" " ")) (if (> (string-length flat) widest) (string-append (substring flat 0 (- widest 1)) "…") flat))
  (define columns (remove-duplicates cs))
  (define texts (cons (map symbol->string columns) (for/list ([r (in-list shown)]) (for/list ([c (in-list columns)]) (cell (hash-ref r c 'none))))))
  (define widths (for/list ([i (in-range (length columns))]) (apply max (map (lambda (t) (string-length (list-ref t i))) texts))))
  (define (line t) (string-trim (string-join (for/list ([s (in-list t)] [w (in-list widths)]) (string-append s (make-string (- w (string-length s)) #\space))) "  ") #:left? #f))
  (string-append (string-join (map line texts) "\n") "\n"
                 (if (> (length rows) most-rows) (format "(the first ~a of ~a rows)\n" most-rows (length rows)) (format "(~a row~a)\n" (length rows) (if (= 1 (length rows)) "" "s")))))
;; who a row is about comes first
(define (rank k) (string-append (case k [(patient) "0"] [(resource id) "1"] [(value) "9"] [else "5"]) (symbol->string k)))

;; ---- help ----------------------------------------------------------------------------------------
;; help : what there is; a name of the session's; a guide, or a section or block of one. The guides are
;; written for the nine tools and the shell, so each begins with how to read them here
(define longest 9000)
(define (help [topic #f] [part #f])
  (define t (cond [(procedure? topic) (symbol->string (object-name topic))] [topic (text-of topic)] [else #f]))
  (define about (if t (usage t) '()))
  (cond
    [(not t) (display session-brief)]
    [(learn-text t)
     => (lambda (text)
          (printf "(Here: `write` is write!, `stage` and `commit` together are keep!, `query` is cql, sql, search … by name, `apply` is operation.)\n\n")
          (cond
            [(number? part) (display (guide-block-text text part))]
            [part (define s (or (section-of text (text-of part)) (let ([b (guide-block-text text (text-of part))]) (and (string? b) b))
                                (mentioned text (text-of part))
                                (say "~a has no section, block or word ~a~a:\n~a" t part (did-you-mean (text-of part) (headings text)) (contents text))))
                  (display (outlined s))]
            [(> (string-length text) longest)
             (printf "~a\n\nIts sections, each by (help '~a \"a part of its name\"):\n~a" (car (regexp-split #rx"\n## " text)) t (contents text))]
            [else (display text)]))]
    [(pair? about) (display (string-join about "\n"))]
    [else (say "no guide and no name ~a~a. The guides: ~a" t (did-you-mean t (map car learn-topics)) (string-join (map car learn-topics) ", "))])
  (newline))
;; headings, contents, section-of : a guide's Markdown by its headings, code blocks not looked into
(define (heading-lines text)
  (define-values (hs _)
    (for/fold ([hs '()] [code? #f]) ([l (in-list (string-split text "\n" #:trim? #f))] [i (in-naturals)])
      (cond [(regexp-match? #rx"^ *```" l) (values hs (not code?))]
            [(and (not code?) (regexp-match #px"^(#{2,4}) (.*)$" l)) => (lambda (m) (values (cons (list i (string-length (cadr m)) (caddr m)) hs) #f))]
            [else (values hs code?)])))
  (reverse hs))
(define (headings text) (map caddr (heading-lines text)))
(define (contents text) (string-join (for/list ([x (in-list (heading-lines text))]) (string-append (make-string (* 2 (- (cadr x) 1)) #\space) (caddr x))) "\n"))
(define (section-of text name)
  (define hs (heading-lines text))
  (define (has? x) (string-contains? (string-downcase (caddr x)) (string-downcase name)))
  (define x (findf has? hs))
  (and x
       (let* ([ls (string-split text "\n" #:trim? #f)]
              [next (findf (lambda (y) (and (> (car y) (car x)) (<= (cadr y) (cadr x)))) hs)])
         (string-join (take (drop ls (car x)) (- (if next (car next) (length ls)) (car x))) "\n"))))
;; mentioned : the section whose text says it most, when no heading does
(define (mentioned text name)
  (define hs (heading-lines text))
  (define ls (string-split text "\n" #:trim? #f))
  (define ends (append (if (pair? hs) (map car (cdr hs)) '()) (list (length ls))))
  (define scored
    (for/list ([x (in-list hs)] [e (in-list ends)])
      (define body (string-join (take (drop ls (car x)) (- e (car x))) "\n"))
      (cons (length (regexp-match* (regexp-quote (string-downcase name)) (string-downcase body))) body)))
  (define best (and (pair? scored) (argmax car scored)))
  (and best (positive? (car best)) (cdr best)))
;; usage : a name -> its lines of the description
(define (usage t)
  (filter (lambda (l) (regexp-match? (regexp (string-append "[(]" (regexp-quote t) "[ )]")) l)) (string-split (car (string-split session-brief "\nFor example:")) "\n")))
;; outlined : a section too long to read at once is its beginning and the names of its parts
(define (outlined s)
  (define subs (heading-lines s))
  (if (or (<= (string-length s) longest) (null? (cdr subs))) s
      (let ([ls (string-split s "\n" #:trim? #f)])
        (string-append (string-join (take ls (car (cadr subs))) "\n") "\nIts parts:\n" (contents (string-join (drop ls (car (cadr subs))) "\n"))))))
(define session-brief #<<X
A FHIR workspace as a Racket session ((help 'session) is a whole one, from a rule to an answer): names, words and data stay from one call to the next. Every answer is a
value: a resource is its JSON (a hash by symbol), a table a list of rows (a hash by column: (hash-ref row 'Name)).

  (words)  (words 'Patient)      the words resources are written in; what one may say, with its codes
  (use "hl7.fhir.us.core")       a guide's profiles as words too; (use ".") the workspace's own
  (Patient (name (given "Ann") (family "Lee")) (gender female))     a resource, built and validated.
                                 ,x is a computed value; a code is a plain word
  (form r)                       a resource as the form that writes it
  (keep! r … #:why "…" #:by "…") write to the data, all or nothing, validated, with its Provenance.
                                 Or FSH text: (keep! "Instance: Observation/a1\n* status = #amended")
  (resource "Patient/ann")  (resources "Observation?patient=ann&code=4548-4")    from the data, whole
  (fhirpath "name.given" r)      its values in a resource or a list of them; without r, over the data
  (cql "[Observation: \"HbA1c\"]")  (sql "SELECT …" 'limit 9)  (vcl "…")  (view "CREATE VIEW …")   rows
  (write! "a.fsh" "…")  (check)  a workspace file, its problems; the problems of all files
  (enforce! "a.fsh")             its profiles become rules for EVERY resource of their type; what stored data breaks them
  (check x …)  (check 'data)     would keep! take it? nothing is written; everything stored
  (run "a.cql" 'columns "Name,Age")  a file's rows;  (pick rows "Name" "Age")  some columns of any
  (operation "$expand" 'url "…") any FHIR operation; a resource it is about comes first
  (explain "a.cql" "Patient/ann")  (history "Patient/ann")  (describe "data")    why; versions; what there is
  (help 'cql)  (help 'cql "latest")   a guide, a section of it: fhir, workspace, search, fsh, cql, fhirpath, vcl, fml
Nothing is deleted: a mistaken record gets the status entered-in-error, so let a rule of yours allow that one.

For example:
  (define ann (Patient (id "ann") (name (given "Ann") (family "Lee")) (birthDate "1980-02-28")))
  (define (a1c id date v) (Observation (id ,id) (status final) (subject (reference "Patient/ann"))
    (code (coding (system "http://loinc.org") (code "4548-4"))) (effectiveDateTime ,date)
    (valueQuantity (value ,v) (unit "%") (system "http://unitsofmeasure.org") (code "%"))))
  (keep! ann (a1c "a1" "2026-01-05" 9.1) (a1c "a2" "2026-04-02" 7.8) #:why "clinic letter")
  (sort (fhirpath "value.value" (resources "Observation?patient=ann")) >)
X
  )
