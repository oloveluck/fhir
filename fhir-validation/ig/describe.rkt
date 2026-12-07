#lang racket/base

;;; describe.rkt — a guide's language, said: its words, and for one word what a form of it may
;;; say — each element, the slices by their names with what the guide settles for each, and a
;;; form to start from (what the profile requires and does not settle).

(require racket/list racket/string
         (only-in fhir/sd/sd-index resolve-sd-raw)
         (only-in fhir/release release-name release-version)
         "guide.rkt" "build.rkt")

(provide guide-summary word-description starting-form)

;; guide-summary : Guide -> string   the guide and its own words: each profile by its id, with its
;; name and the resource type it profiles
(define (guide-summary g)
  (define by-url
    (for/fold ([t (hash)]) ([w (in-list (guide-profile-words g))])
      (hash-update t (guide-word-url g w) (lambda (ws) (cons w ws)) '())))
  (define rows
    (sort (for/list ([(url ws) (in-hash by-url)])
            (define id (last (string-split url "/")))
            (define sd (in-guide g (lambda () (resolve-sd-raw url))))
            (list (if (memq (string->symbol id) ws) id (symbol->string (car ws)))
                  (if sd (hash-ref sd 'type "") "")
                  (string-join (sort (for/list ([w (in-list ws)] #:unless (equal? (symbol->string w) id)) (symbol->string w)) string<?) ", ")))
          string<? #:key car))
  (define width (apply max 1 (map (lambda (r) (string-length (car r))) rows)))
  (define type-width (apply max 1 (map (lambda (r) (string-length (cadr r))) rows)))
  (string-append
   (format "#lang fhir/ig ~a\n" (guide-spec g))
   (format "~a ~a, FHIR ~a (~a): ~a profiles are words of the language, and every resource type of ~a.\n\n"
           (guide-name g) (guide-version g) (release-name (guide-release g)) (release-version (guide-release g))
           (length rows) (release-name (guide-release g)))
   (apply string-append
          (for/list ([r (in-list rows)])
            (format "  ~a  ~a  ~a\n" (pad (car r) width) (pad (cadr r) type-width) (caddr r))))))

(define (pad text width) (string-append text (make-string (max 0 (- width (string-length text))) #\space)))

;; brief : jsexpr -> string   a value the guide assigns, short
(define (brief v)
  (cond [(string? v) v]
        [(and (hash? v) (hash-ref v 'coding #f)) (string-join (map brief (hash-ref v 'coding)) ", ")]
        [(and (hash? v) (hash-ref v 'code #f)) (format "~a#~a" (hash-ref v 'system "") (hash-ref v 'code))]
        [else (let ([o (open-output-string)]) (write v o) (get-output-string o))]))

;; type-words : Field -> string
(define (type-words f)
  (define t (hash-ref f 'type))
  (cond [(hash-ref f 'codes #f) => (lambda (codes) (string-join codes " | "))]
        [(hash-ref t 'primitive #f)]
        [(hash-ref f 'targets #f) => (lambda (ts) (format "Reference(~a)" (string-join (map (lambda (u) (last (string-split u "/"))) ts) " | ")))]
        [(hash-ref t 'shape #f)]
        [else (format "any ~a" (hash-ref t 'any ""))]))

;; shown? : Field boolean -> boolean   is the element listed: all of them, or what the guide
;; requires, marks must-support, assigns or slices
(define (shown? f all?)
  (or all? (>= (hash-ref f 'min) 1) (hash-ref f 'mustSupport #f) (hash-has-key? f 'fixed) (hash-has-key? f 'pattern)
      (pair? (hash-ref f 'slices '())) (>= (hash-ref f 'choiceMin 0) 1)))

;; word-description : Guide symbol [#:all? b] -> string | #f   (#f: the guide has no such word)
(define (word-description g word #:all? [all? #f])
  (define s (guide-structure g word))
  (and s
       (let ()
         (define-values (default _fill) (defaults-of s))
         (define root (shape-of s (hash-ref s 'root)))
         (define (settled? f) (and (>= (hash-ref f 'min) 1) (not (symbol? (default f)))))
         ;; lines : Shape indent depth -> (listof string)
         (define (lines shape indent depth)
           (append*
            (for/list ([f (in-list (hash-ref shape 'elements))] #:when (shown? f all?))
              (define assigned (hash-ref f 'fixed (lambda () (hash-ref f 'pattern #f))))
              (define sub (let ([n (hash-ref (hash-ref f 'type) 'shape #f)]) (and n (shape-of s n))))
              (append
               (list (format "~a~a  ~a..~a  ~a~a~a~a" indent (pad (hash-ref f 'name) (max 1 (- 26 (string-length indent))))
                             (hash-ref f 'min) (hash-ref f 'max) (type-words f)
                             (if assigned (format "  = ~a" (brief assigned)) "")
                             (cond [(and (settled? f) (not assigned)) "  (settled by the guide)"]
                                   [(settled? f) "  (need not be written)"]
                                   [else ""])
                             (if (>= (hash-ref f 'choiceMin 0) 1) (format "  (one ~a is required)" (hash-ref f 'choice)) "")))
               ;; a backbone element's own elements, and a datatype's where the guide says something inside it
               (if (and sub (< depth 3) (or (equal? (hash-ref sub 'kind) "backbone") (inline? sub))
                        (null? (hash-ref f 'slices '())))
                   (lines sub (string-append indent "  ") (add1 depth))
                   '())
               (append*
                (for/list ([sl (in-list (hash-ref f 'slices '()))])
                  (define sshape (slice-shape s f sl))
                  (cons (format "~a  ~a  ~a..~a  a slice of ~a~a" indent
                                (pad (format "(~a …)" (slice-word shape f sl)) (max 1 (- 24 (string-length indent))))
                                (hash-ref sl 'min) (hash-ref sl 'max) (hash-ref f 'name)
                                (let ([vf (and sshape (value-field-of sshape))])
                                  (if vf (format ": takes its ~a, (~a value)" (hash-ref (hash-ref vf 'type) 'primitive) (slice-word shape f sl)) "")))
                        (if (and sshape (hash-ref sl 'shape #f) (< depth 3))
                            (lines sshape (string-append indent "    ") (add1 depth))
                            '())))))))
           )
         ;; inline? : Shape -> boolean   a shape the guide made for one place (it says something inside)
         (define (inline? shape) (not (equal? (hash-ref shape 'name) (hash-ref shape 'type))))
         (string-append
          (format "(~a …)   ~a~a\n  ~a\n\n" word (hash-ref root 'name)
                  (if (hash-ref s 'profile #f) (format ": a profile of ~a" (hash-ref s 'type)) "")
                  (hash-ref s 'url ""))
          (string-join (lines root "  " 0) "\n")
          (if all? "" "\n\n  (what the guide requires, marks must-support, assigns or slices; --all lists every element)")
          "\n\nA form to start from:\n\n"
          (starting-form g word)
          "\n"))))

;; starting-form : Guide symbol -> string   a form of what the word requires and the guide does
;; not settle, each value to write shown as ‹its kind›
(define (starting-form g word)
  (define s (guide-structure g word))
  (define-values (default _fill) (defaults-of s))
  ;; needed : Shape depth -> (listof datum)
  (define (needed shape depth)
    (append*
     (for/list ([f (in-list (hash-ref shape 'elements))])
       (define name (string->symbol (hash-ref f 'name)))
       (define sub (let ([n (hash-ref (hash-ref f 'type) 'shape #f)]) (and n (shape-of s n))))
       (define demanded (filter (lambda (sl) (>= (hash-ref sl 'min) 1)) (hash-ref f 'slices '())))
       (define slice-forms
         (for/list ([sl (in-list demanded)])
           (define sshape (slice-shape s f sl))
           (define w (string->symbol (slice-word shape f sl)))
           (cond [(and sshape (value-field-of sshape)) => (lambda (vf) (list w (placeholder vf)))]
                 [sshape (cons w (append (needed sshape (add1 depth)) (supported sshape (add1 depth))))]
                 [else (list w '…)])))
       (cond [(< (hash-ref f 'min) 1) '()]
             ;; settled: nothing to write, but for a required slice the guide expects more inside of
             [(not (symbol? (default f))) (filter (lambda (c) (pair? (cdr c))) slice-forms)]
             [(> depth 4) (list (list name '…))]
             [(pair? demanded) slice-forms]
             [(hash-ref (hash-ref f 'type) 'primitive #f) (list (list name (placeholder f)))]
             [sub (list (let ([inner (needed sub (add1 depth))]) (if (null? inner) (list name '…) (cons name inner))))]
             [else (list (list name '…))]))))
  ;; supported : Shape depth -> (listof datum)   inside a required slice: what the guide marks
  ;; must-support and says something inside of (a blood pressure's systolic value), as a form
  ;; would write it
  (define (supported shape depth)
    (append*
     (for/list ([f (in-list (hash-ref shape 'elements))])
       (define sub (let ([n (hash-ref (hash-ref f 'type) 'shape #f)]) (and n (shape-of s n))))
       (if (and sub (< (hash-ref f 'min) 1) (hash-ref f 'mustSupport #f)
                (not (equal? (hash-ref sub 'name) (hash-ref sub 'type))))
           (let ([inner (needed sub (add1 depth))])
             (if (null? inner) '() (list (cons (string->symbol (hash-ref f 'name)) inner))))
           '()))))
  (define (placeholder f)
    (string->symbol (format "‹~a›" (cond [(hash-ref f 'codes #f) => (lambda (cs) (string-join (take cs (min 4 (length cs))) "|"))]
                                         [else (hash-ref (hash-ref f 'type) 'primitive "value")]))))
  (define root (shape-of s (hash-ref s 'root)))
  (define form (cons word (needed root 0)))
  ;; a choice the profile requires one member of is said after the form
  (define choices (remove-duplicates (for/list ([f (in-list (hash-ref root 'elements))]
                                            #:when (and (>= (hash-ref f 'choiceMin 0) 1) (< (hash-ref f 'min) 1)))
                                   (hash-ref f 'choice))))
  (string-append
   (let loop ([form form] [indent 0])
     (define flat (format "~a" form))
     (if (or (not (pair? form)) (<= (+ indent (string-length flat)) 96))
         flat
         (string-append "(" (format "~a" (car form))
                        (apply string-append (for/list ([i (in-list (cdr form))]) (string-append "\n" (make-string (+ indent 2) #\space) (loop i (+ indent 2)))))
                        ")")))
   (if (null? choices) "" (format "\n\n  and one of ~a" (string-join choices ", ")))))
