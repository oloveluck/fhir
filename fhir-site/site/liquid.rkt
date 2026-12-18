#lang racket/base
;;; liquid.rkt — Liquid, as Jekyll runs it over an implementation guide's site source.
;;;
;;; The IG Publisher writes a Jekyll site (temp/pages) and Jekyll renders it with Liquid. This is that
;;; Liquid: what the HL7 templates and the guides' pages use (docs/ig-publisher-plan.md, step 1),
;;; with Liquid's own rules (lax mode, as Jekyll runs it): an unknown variable is nil, an unknown
;;; filter leaves its input (and is recorded), `and`/`or` group from the right, nil and false are
;;; the only false values, `assign` sets a variable for the whole render. Jekyll's `include`: a file
;;; of the includes directory, its path itself Liquid, its parameters as `include.<name>`.
;;;
;;; Data:
;;;   A Value is the data a template reads: a JSON value as racket/json reads it (a hasheq of
;;;   symbols, a list, a string, a number, #t/#f, 'null for nil), or a Range.
;;;   A Template is a (listof Node). A Node is one of
;;;     string                                text, as it stands
;;;     (output Expr (listof Filter))         {{ expr | filter: arg, … }}
;;;     (if-node (listof (cons Cond Template)) Template|#f)     if / elsif … / else; unless is a negated if
;;;     (for-node symbol Expr Params Template Template|#f)      for x in xs limit:… offset:… reversed … else
;;;     (assign symbol Expr (listof Filter))
;;;     (capture symbol Template)
;;;     (include Template (listof (cons symbol Expr)))          the path (Liquid), the parameters
;;;     (loop-jump 'break|'continue)
;;;   A Cond is (cnd-or Cond Cond) | (cnd-and Cond Cond) | (cnd-cmp op Expr Expr) | (cnd-val Expr).
;;;   An Expr is (lit Value) | (var (listof Step)) | (rng Expr Expr) | 'empty | 'blank;
;;;   a Step is a symbol (`.name`) or an Expr (`[expr]`).
;;;   A Filter is (filt symbol (listof Expr)).

(require racket/string racket/list racket/match racket/math json racket/date)

(provide (struct-out liquid-context)
         parse-liquid parse-liquid/bytes render-liquid render-template render-template/bytes
         value->string truthy? liquid-escape liquid-escape-once
         (struct-out exn:fail:liquid))

(struct exn:fail:liquid exn:fail () #:transparent)
;; liquid-error : string any … -> none   a template Liquid refuses, said as `format` would
(define (liquid-error fmt . args)
  (raise (exn:fail:liquid (apply format fmt args) (current-continuation-marks))))

;; ---------------------------------------------------------------------------------------------
;; The nodes

(struct output (expr filters) #:transparent)
(struct if-node (branches else) #:transparent)
(struct for-node (name coll params body else) #:transparent)
(struct assign (name expr filters) #:transparent)
(struct capture (name body) #:transparent)
(struct include (path params) #:transparent)
(struct loop-jump (kind) #:transparent)
(struct cnd-or (a b) #:transparent)
(struct cnd-and (a b) #:transparent)
(struct cnd-cmp (op a b) #:transparent)
(struct cnd-val (e) #:transparent)
(struct lit (v) #:transparent)
(struct var (steps) #:transparent)
(struct rng (lo hi) #:transparent)
(struct filt (name args) #:transparent)

;; A Range is (range-value lo hi), both inclusive integers.
(struct range-value (lo hi) #:transparent)

;; ---------------------------------------------------------------------------------------------
;; Tokens of a template: text, {{ output }}, {% tag %}, with Liquid's whitespace control

;; A Tok is (tok kind body) with kind 'text | 'out | 'tag; a tag's body is its words after `{%`.
(struct tok (kind body) #:transparent)

;; scan : string -> (listof Tok)
(define (scan s)
  (define n (string-length s))
  (let loop ([i 0] [acc '()] [strip-next? #f])
    (define open (find-open s i))
    (cond
      [(not open)
       (reverse (cons (tok 'text (maybe-lstrip (substring s i) strip-next?)) acc))]
      [else
       (define kind (if (char=? (string-ref s (add1 open)) #\{) 'out 'tag))
       (define close-str (if (eq? kind 'out) "}}" "%}"))
       (define close (find-string s close-str (+ open 2)))
       (unless close (liquid-error "a ~a that is not closed" (if (eq? kind 'out) "{{" "{%")))
       (define left-trim? (and (< (+ open 2) n) (char=? (string-ref s (+ open 2)) #\-)))
       (define right-trim? (and (> close (+ open 2)) (char=? (string-ref s (sub1 close)) #\-)))
       (define inner (substring s (+ open (if left-trim? 3 2)) (if right-trim? (sub1 close) close)))
       (define text (maybe-lstrip (substring s i open) strip-next?))
       (define acc1 (cons (tok 'text (if left-trim? (string-trim text #:left? #f) text)) acc))
       (define after (+ close 2))
       (cond
         ;; raw and comment take their text as it stands, to their end tag
         [(and (eq? kind 'tag) (regexp-match? #px"^\\s*(raw|comment)\\s*$" inner))
          (define name (cadr (regexp-match #px"^\\s*(raw|comment)" inner)))
          (define-values (body-end end-after end-trim?) (find-end-tag s after name))
          (define body (substring s after body-end))
          (loop end-after
                (if (equal? name "raw") (cons (tok 'text body) acc1) acc1)
                end-trim?)]
         [else (loop after (cons (tok kind inner) acc1) right-trim?)])])))

;; maybe-lstrip : string boolean -> string   the text without its leading white space, when asked
;; (what a tag's `-%}` does to the text after it)
(define (maybe-lstrip t strip?) (if strip? (string-trim t #:right? #f) t))

;; find-open : string natural -> natural|#f   the next `{{` or `{%`
;; (scans of characters: a regular expression matched on a string from an offset costs the rest
;; of the string each time, and a page is scanned tag by tag)
(define (find-open s i)
  (define n (string-length s))
  (let loop ([k i])
    (cond [(>= (add1 k) n) #f]
          [(and (char=? (string-ref s k) #\{) (memv (string-ref s (add1 k)) '(#\{ #\%))) k]
          [else (loop (add1 k))])))

;; find-string : string string natural -> natural|#f   where a needle of two characters stands next
(define (find-string s needle from)
  (define n (string-length s))
  (define a (string-ref needle 0))
  (define b (string-ref needle 1))
  (let loop ([k from])
    (cond [(>= (add1 k) n) #f]
          [(and (char=? (string-ref s k) a) (char=? (string-ref s (add1 k)) b)) k]
          [else (loop (add1 k))])))

;; find-end-tag : string natural string -> (values body-end after-end trim-after?)
;; for comment, nested comments count; raw does not nest
(define (find-end-tag s from name)
  (define-values (open-rx end-rx) (apply values (hash-ref! end-tag-rxs name (lambda () (end-tag-patterns name)))))
  (let loop ([from from] [depth 0])
    (define e (regexp-match-positions end-rx s from))
    (unless e (liquid-error "a {% ~a %} with no {% end~a %}" name name))
    (define o (and (equal? name "comment") (regexp-match-positions open-rx s from)))
    (cond
      [(and o (< (caar o) (caar e))) (loop (cdar o) (add1 depth))]
      [(> depth 0) (loop (cdar e) (sub1 depth))]
      [else (values (caar e) (cdar e) (and (cadr e) (< (caadr e) (cdadr e))))])))

;; end-tag-patterns : string -> (list regexp regexp)   a block tag's opening and closing tags
(define (end-tag-patterns name)
  (list (pregexp (string-append "\\{%-?\\s*" name "\\s*-?%\\}"))
        (pregexp (string-append "\\{%(-?)\\s*end" name "\\s*(-?)%\\}"))))
(define end-tag-rxs (make-hash))

;; ---------------------------------------------------------------------------------------------
;; Expressions: a small lexer, then descent

;; An ETok is a string (a word, an operator or punctuation), (estr s) or (enum n).
(struct estr (s) #:transparent)
(struct enum (n) #:transparent)

;; lex-expr : string -> (listof ETok)
(define (lex-expr s)
  (define n (string-length s))
  (let loop ([i 0] [acc '()])
    (cond
      [(>= i n) (reverse acc)]
      [else
       (define c (string-ref s i))
       (cond
         [(char-whitespace? c) (loop (add1 i) acc)]
         ;; lax mode (Jekyll's): braces in a tag's expression are not read — `assign x = {{a.b}} | f`
         ;; is `assign x = a.b | f` (the HL7 template's fragment-pagebegin writes that)
         [(memv c '(#\{ #\})) (loop (add1 i) acc)]
         ;; and `x.size()` is `x.size` (the template's fragment-pagebegin writes `langs.size()`)
         [(regexp-match? #rx"^\\(\\)" s i) (loop (+ i 2) acc)]
         [(memv c '(#\" #\'))
          (define j (let find ([j (add1 i)]) (cond [(>= j n) (liquid-error "a string that does not end: ~a" s)]
                                                     [(char=? (string-ref s j) c) j]
                                                     [else (find (add1 j))])))
          (loop (add1 j) (cons (estr (substring s (add1 i) j)) acc))]
         [(regexp-match #px"^-?[0-9]+(\\.[0-9]+)?(?![0-9a-zA-Z_])" s i)
          => (lambda (m)
               (define text (car m))
               ;; a range's `..` is not a decimal point
               (if (and (regexp-match? #rx"\\." text) (regexp-match? #rx"^\\.\\." s (+ i (string-length (cadr (regexp-match #px"^(-?[0-9]+)" text))))))
                   (let ([int (cadr (regexp-match #px"^(-?[0-9]+)" text))])
                     (loop (+ i (string-length int)) (cons (enum (string->number int)) acc)))
                   (loop (+ i (string-length text)) (cons (enum (string->number text)) acc))))]
         [(regexp-match #px"^(==|!=|<>|<=|>=|\\.\\.)" s i)
          => (lambda (m) (loop (+ i 2) (cons (car m) acc)))]
         [(memv c '(#\< #\> #\. #\[ #\] #\| #\: #\, #\( #\) #\=))
          (loop (add1 i) (cons (string c) acc))]
         [(regexp-match #px"^[A-Za-z_][\\w-]*\\??" s i)
          => (lambda (m) (loop (+ i (string-length (car m))) (cons (car m) acc)))]
         [else (liquid-error "unexpected `~a` in `~a`" c s)])])))

;; A cursor over ETok: (box (listof ETok))
(define (peek c) (let ([l (unbox c)]) (if (null? l) #f (car l))))
(define (next! c) (let ([l (unbox c)]) (set-box! c (cdr l)) (car l)))
(define (accept! c t) (and (equal? (peek c) t) (next! c)))
(define (expect! c t) (or (accept! c t) (liquid-error "expected `~a`, found ~s" t (peek c))))

;; parse-expr : cursor -> Expr
(define (parse-expr c)
  (define t (peek c))
  (match t
    [#f (liquid-error "an expression is missing")]
    [(estr s) (next! c) (lit s)]
    [(enum n) (next! c) (lit n)]
    ["(" (next! c)
         (define lo (parse-expr c))
         (expect! c "..")
         (define hi (parse-expr c))
         (expect! c ")")
         (rng lo hi)]
    ["[" (parse-path c '())]
    [(? string? w)
     (cond
       [(member w '("true")) (next! c) (lit #t)]
       [(member w '("false")) (next! c) (lit #f)]
       [(member w '("nil" "null")) (next! c) (lit 'null)]
       [(equal? w "empty") (next! c) 'empty]
       [(equal? w "blank") (next! c) 'blank]
       [(regexp-match? #px"^[A-Za-z_]" w) (next! c) (parse-path c (list (string->symbol w)))]
       [else (liquid-error "unexpected `~a`" w)])]))

;; parse-path : cursor (listof Step) -> Expr
(define (parse-path c steps)
  (cond
    ;; lax: `a.[b]` is `a[b]` (the HL7 template's navtabs write `structuredefinitions.[include.id]`)
    [(and (equal? (peek c) ".") (let ([l (unbox c)]) (and (pair? (cdr l)) (equal? (cadr l) "["))))
     (next! c)
     (parse-path c steps)]
    [(accept! c ".")
     (define w (next! c))
     (unless (string? w) (liquid-error "a name after `.`"))
     (parse-path c (append steps (list (string->symbol w))))]
    [(accept! c "[")
     (define e (parse-expr c))
     (expect! c "]")
     (parse-path c (append steps (list e)))]
    [else (var steps)]))

;; parse-filters : cursor -> (listof Filter)
(define (parse-filters c)
  (let loop ([acc '()])
    (cond
      [(accept! c "|")
       (define name (next! c))
       (unless (string? name) (liquid-error "a filter's name after `|`"))
       (define args
         (if (accept! c ":")
             (let args-loop ([args (list (parse-arg c))])
               (if (accept! c ",") (args-loop (cons (parse-arg c) args)) (reverse args)))
             '()))
       (loop (cons (filt (string->symbol name) args) acc))]
      [else (reverse acc)])))

;; parse-arg : cursor -> Expr   a filter's argument; a `key: value` keyword argument is read as its value
(define (parse-arg c)
  (define l (unbox c))
  (if (and (pair? l) (string? (car l)) (pair? (cdr l)) (equal? (cadr l) ":")
           (regexp-match? #px"^[A-Za-z_]" (car l)))
      (begin (next! c) (next! c) (parse-expr c))
      (parse-expr c)))

;; parse-cond : cursor -> Cond   `and` and `or` group from the right, as Liquid evaluates them
(define (parse-cond c)
  (define left (parse-cmp c))
  (cond [(accept! c "and") (cnd-and left (parse-cond c))]
        [(accept! c "or") (cnd-or left (parse-cond c))]
        [else left]))

(define comparison-ops '("==" "!=" "<>" "<" ">" "<=" ">=" "contains"))

;; parse-cmp : Cursor -> Cond   an expression, or two with a comparison between them
(define (parse-cmp c)
  (define a (parse-expr c))
  (define op (peek c))
  (if (member op comparison-ops)
      (begin (next! c) (cnd-cmp (string->symbol (if (equal? op "<>") "!=" op)) a (parse-expr c)))
      (cnd-val a)))

;; cursor : string -> Cursor   over an expression's tokens
(define (cursor s) (box (lex-expr s)))
;; done! : Cursor string -> void   nothing is left to read, or the template is refused
(define (done! c what) (unless (null? (unbox c)) (liquid-error "unexpected ~s after ~a" (peek c) what)))

;; ---------------------------------------------------------------------------------------------
;; Parsing a template

;; parse-liquid : string -> Template
(define (parse-liquid s)
  (define-values (nodes end rest) (parse-nodes (scan s) '()))
  (when end (liquid-error "an unexpected {% ~a %}" end))
  nodes)

;; parse-liquid/bytes : bytes -> Template
;; a template given as UTF-8 bytes. What `{% raw %}` holds stays bytes, read and written as it is
;; (the IG Publisher wraps every fragment so, and fragments are most of a site's text): text up to
;; the first other tag, and each raw block, need no decoding. From any other tag on, the rest is
;; parsed as text by `parse-liquid`. A raw tag with whitespace control is such another tag.
(define (parse-liquid/bytes b)
  (let loop ([i 0] [acc '()])
    (define p (find-opener b i))
    (define (text from to acc) (if (< from to) (cons (subbytes b from to) acc) acc))
    (define after (and p (raw-open-end b p)))
    (define e (and after (raw-close b after)))
    (cond
      [(not p) (reverse (text i (bytes-length b) acc))]
      [e (loop (cdr e) (text after (car e) (text i p acc)))]
      [else (append (reverse (text i p acc)) (parse-liquid (bytes->string/utf-8 (subbytes b p) #\?)))])))

;; find-opener : bytes natural -> natural|#f   the next `{{` or `{%`
(define (find-opener b from)
  (define n (bytes-length b))
  (let loop ([i from])
    (cond [(>= (add1 i) n) #f]
          [(and (eq? (bytes-ref b i) 123) (memv (bytes-ref b (add1 i)) '(123 37))) i]
          [else (loop (add1 i))])))

;; raw-open-end : bytes natural -> natural|#f   past `{% raw %}` (no whitespace control) at `p`
(define (raw-open-end b p)
  (define m (regexp-match-positions #rx#"^{%[ \t\r\n]*raw[ \t\r\n]*%}" b p (min (bytes-length b) (+ p 40))))
  (and m (cdar m)))

;; raw-close : bytes natural -> (cons natural natural)|#f   where the first `{% endraw %}` begins
;; and ends; one with whitespace control is #f (the text route says what it trims)
(define (raw-close b from)
  (let loop ([i from])
    (define p (find-opener b i))
    (cond
      [(not p) #f]
      [(regexp-match-positions #rx#"^{%(-?)[ \t\r\n]*endraw[ \t\r\n]*(-?)%}" b p (min (bytes-length b) (+ p 40)))
       => (lambda (m) (and (= (caadr m) (cdadr m)) (= (caaddr m) (cdaddr m)) (cons p (cdar m))))]
      [else (loop (+ p 2))])))

;; parse-nodes : (listof Tok) (listof string) -> (values Template (string|#f) (listof Tok))
;; the nodes up to one of the end words (consumed and answered, with its tag's rest in the result's head)
(define (parse-nodes toks ends)
  (let loop ([toks toks] [acc '()])
    (match toks
      ['() (if (null? ends) (values (reverse acc) #f '())
               (liquid-error "a block not closed (expected one of ~a)" (string-join ends ", ")))]
      [(cons (tok 'text s) rest) (loop rest (if (equal? s "") acc (cons s acc)))]
      [(cons (tok 'out body) rest)
       (define c (cursor body))
       (define e (parse-expr c))
       (define fs (parse-filters c))
       (done! c "an output")
       (loop rest (cons (output e fs) acc))]
      [(cons (tok 'tag body) rest)
       (define-values (word args) (tag-parts body))
       (cond
         [(member word ends) (values (reverse acc) word (cons (tok 'args args) rest))]
         [else
          (define-values (node rest1) (parse-tag word args rest))
          (loop rest1 (if node (cons node acc) acc))])])))

;; tag-parts : string -> (values string string)
(define (tag-parts body)
  (define n (string-length body))
  (define (word-char? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (char=? c #\_)))
  (define (space? c) (memv c '(#\space #\tab #\newline #\vtab #\page #\return)))   ; \s: ASCII's
  (define start (let loop ([i 0]) (if (and (< i n) (space? (string-ref body i))) (loop (add1 i)) i)))
  (define end (let loop ([i start]) (if (and (< i n) (word-char? (string-ref body i))) (loop (add1 i)) i)))
  (when (= start end) (liquid-error "an empty tag"))
  (define from (let loop ([i end]) (if (and (< i n) (space? (string-ref body i))) (loop (add1 i)) i)))
  (define to (let loop ([i n]) (if (and (> i from) (space? (string-ref body (sub1 i)))) (loop (sub1 i)) i)))
  (values (substring body start end) (substring body from to)))

;; parse-tag : string string (listof Tok) -> (values Node|#f (listof Tok))
(define (parse-tag word args rest)
  (match word
    [(or "if" "unless")
     (define first-cond (let ([c (cursor args)]) (begin0 (parse-cond c) (done! c word))))
     (let loop ([branches (list (cons (if (equal? word "unless") (negate-cond first-cond) first-cond) #f))]
                [rest rest])
       (define-values (body end rest1) (parse-nodes rest (list "elsif" "else" (string-append "end" word))))
       (define branches1 (cons (cons (car (car branches)) body) (cdr branches)))
       (match end
         ["elsif"
          (define-values (cargs rest2) (take-args rest1))
          (define c (cursor cargs))
          (loop (cons (cons (begin0 (parse-cond c) (done! c "elsif")) #f) branches1) rest2)]
         ["else"
          (define-values (_ rest2) (take-args rest1))
          (define-values (else-body _end rest3) (parse-nodes rest2 (list (string-append "end" word))))
          (define-values (_2 rest4) (take-args rest3))
          (values (if-node (reverse branches1) else-body) rest4)]
         [_ (define-values (_ rest2) (take-args rest1))
            (values (if-node (reverse branches1) #f) rest2)]))]
    ["for"
     (define m (regexp-match #px"^(\\S+)\\s+in\\s+(.*)$" args))
     (unless m (liquid-error "a for tag reads `for x in xs`: ~a" args))
     (define-values (coll params) (for-parts (caddr m)))
     (define-values (body end rest1) (parse-nodes rest (list "else" "endfor")))
     (define-values (_ rest2) (take-args rest1))
     (cond
       [(equal? end "else")
        (define-values (else-body _e rest3) (parse-nodes rest2 (list "endfor")))
        (define-values (_2 rest4) (take-args rest3))
        (values (for-node (string->symbol (cadr m)) coll params body else-body) rest4)]
       [else (values (for-node (string->symbol (cadr m)) coll params body #f) rest2)])]
    ["assign"
     (define m (regexp-match #px"^([\\w-]+)\\s*=\\s*(.*)$" args))
     (unless m (liquid-error "an assign reads `assign name = value`: ~a" args))
     (define c (cursor (caddr m)))
     (define e (parse-expr c))
     (define fs (parse-filters c))
     (done! c "an assign")
     (values (assign (string->symbol (cadr m)) e fs) rest)]
    ["capture"
     (define-values (body _e rest1) (parse-nodes rest (list "endcapture")))
     (define-values (_ rest2) (take-args rest1))
     (values (capture (string->symbol (string-trim args)) body) rest2)]
    ["include" (values (parse-include args) rest)]
    [(or "break" "continue") (values (loop-jump (string->symbol word)) rest)]
    [_ (liquid-error "an unknown tag: {% ~a %}" word)]))

;; take-args : (listof Tok) -> (values string (listof Tok))   the end tag's rest, left by parse-nodes
(define (take-args toks)
  (match toks [(cons (tok 'args a) rest) (values a rest)] [_ (values "" toks)]))

;; negate-cond : Cond -> Cond
(define (negate-cond c) (cnd-cmp 'not c (lit #t)))

;; for-parts : string -> (values Expr Params)   `xs limit:2 offset:1 reversed`
;; A Params is (listof (cons symbol Expr|#t)).
(define (for-parts s)
  (define c (cursor s))
  (define coll (parse-expr c))
  (let loop ([params '()])
    (define t (peek c))
    (cond
      [(not t) (values coll (reverse params))]
      [(equal? t "reversed") (next! c) (loop (cons (cons 'reversed #t) params))]
      [(member t '("limit" "offset"))
       (next! c) (expect! c ":")
       (loop (cons (cons (string->symbol t) (parse-expr c)) params))]
      [(equal? t ",") (next! c) (loop params)]
      [else (liquid-error "unexpected ~s in a for tag" t)])))

;; two? : string natural char -> boolean   whether the character stands twice at i
(define (two? s i c)
  (and (< (add1 i) (string-length s)) (char=? (string-ref s i) c) (char=? (string-ref s (add1 i)) c)))

;; parse-include : string -> Node   `path key=value key="text" …`; the path may hold {{ }}
(define (parse-include args)
  (define s (string-trim args))
  (define path-end
    (let loop ([i 0] [depth 0])
      (cond [(>= i (string-length s)) i]
            [(and (= depth 0) (char-whitespace? (string-ref s i))) i]
            [(two? s i #\{) (loop (+ i 2) (add1 depth))]
            [(two? s i #\}) (loop (+ i 2) (max 0 (sub1 depth)))]
            [else (loop (add1 i) depth)])))
  (define path-text (let ([p (substring s 0 path-end)]) (if (regexp-match? #px"^['\"].*['\"]$" p) (substring p 1 (sub1 (string-length p))) p)))
  (define rest (substring s path-end))
  (define params
    (for/list ([m (in-list (regexp-match* #px"([\\w-]+)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s]+)" rest #:match-select cdr))])
      (define v (cadr m))
      (cons (string->symbol (car m))
            (if (regexp-match? #px"^['\"]" v)
                (lit (substring v 1 (sub1 (string-length v))))
                (let ([c (cursor v)]) (begin0 (parse-expr c) (done! c "an include parameter")))))))
  (include (parse-liquid path-text) params))

;; ---------------------------------------------------------------------------------------------
;; Rendering

;; A LiquidContext:
;;   globals   : mutable hasheq symbol -> Value   (assign, capture, and what the caller gives)
;;   include   : (string -> string|Template|#f)  an include file by its path: its text, or its
;;               template already parsed (a caller that keeps them, by path; its text nodes may be
;;               bytes: parse-liquid/bytes), #f when there is none
;;   markdown  : (string -> string)     what `markdownify` does
;;   warnings  : (box (listof string))  unknown filters, includes not found
(struct liquid-context (globals include markdown warnings) #:transparent)

;; render-liquid : string LiquidContext -> string
(define (render-liquid text ctx) (render-template (parse-liquid text) ctx))

;; render-template : Template LiquidContext -> string
(define (render-template tpl ctx) (bytes->string/utf-8 (render-template/bytes tpl ctx) #\?))

;; render-template/bytes : Template LiquidContext -> bytes   the same, as UTF-8 (nothing decoded)
(define (render-template/bytes tpl ctx)
  (define out (open-output-bytes))
  (parameterize ([current-frames '()] [current-ctx ctx])
    (let/ec escape
      (parameterize ([current-jump escape]) (render-nodes tpl out))))
  (get-output-bytes out))

(define current-frames (make-parameter '()))   ; (listof mutable-hasheq): for-loop and include scopes
(define current-ctx (make-parameter #f))
(define current-jump (make-parameter #f))       ; (symbol -> none): break / continue out of a loop

(define include-cache (make-weak-hash))          ; text -> Template

;; render-nodes : Template output-port -> void
(define (render-nodes tpl out)
  (for ([n (in-list tpl)]) (render-node n out)))

;; render-node : Node output-port -> void   one node written: text as it stands, a tag by its rule
(define (render-node n out)
  (match n
    [(? string? s) (write-string s out)]
    [(? bytes? b) (write-bytes b out)]
    [(output e fs) (write-string (value->string (apply-filters (eval-expr e) fs)) out)]
    [(if-node branches else-body)
     (let loop ([bs branches])
       (cond [(null? bs) (when else-body (render-nodes else-body out))]
             [(eval-cond (car (car bs))) (render-nodes (cdr (car bs)) out)]
             [else (loop (cdr bs))]))]
    [(for-node name coll params body else-body) (render-for name coll params body else-body out)]
    [(assign name e fs) (hash-set! (liquid-context-globals (current-ctx)) name (apply-filters (eval-expr e) fs))]
    [(capture name body)
     (define o (open-output-string))
     (render-nodes body o)
     (hash-set! (liquid-context-globals (current-ctx)) name (get-output-string o))]
    [(include path params) (render-include path params out)]
    [(loop-jump kind) ((current-jump) kind)]))

;; render-for : symbol Expr Params Template Template|#f port -> void
(define (render-for name coll params body else-body out)
  (define items0 (collection-items (eval-expr coll)))
  (define offset (let ([p (assq 'offset params)]) (if p (as-integer (eval-expr (cdr p))) 0)))
  (define limit (let ([p (assq 'limit params)]) (and p (as-integer (eval-expr (cdr p))))))
  (define items1 (let ([l (if (< offset (length items0)) (drop items0 (max 0 offset)) '())])
                   (if (and limit (< limit (length l))) (take l (max 0 limit)) l)))
  (define items (if (assq 'reversed params) (reverse items1) items1))
  (define len (length items))
  (cond
    [(and (zero? len) else-body) (render-nodes else-body out)]
    [else
     (define frame (make-hasheq))
     (parameterize ([current-frames (cons frame (current-frames))])
       (let/ec break
         (for ([item (in-list items)] [i (in-naturals)])
           (hash-set! frame name item)
           (hash-set! frame 'forloop
                      (hasheq 'index (add1 i) 'index0 i 'rindex (- len i) 'rindex0 (- len i 1)
                              'first (= i 0) 'last (= i (sub1 len)) 'length len))
           (let/ec continue
             (parameterize ([current-jump (lambda (k) (if (eq? k 'break) (break (void)) (continue (void))))])
               (render-nodes body out))))))]))

;; collection-items : Value -> (listof Value)   a hash is its [key, value] pairs, a key as text
(define (collection-items v)
  (match v
    [(? list? l) l]
    [(? hash? h) (for/list ([k (in-list (sort (hash-keys h) symbol<?))]) (list (symbol->string k) (hash-ref h k)))]
    [(range-value lo hi) (if (> lo hi) '() (range lo (add1 hi)))]
    ['null '()]
    [(? string? s) (if (equal? s "") '() (list s))]
    [_ (list v)]))

;; render-include : Template (listof (cons symbol Expr)) port -> void
(define (render-include path params out)
  (define ctx (current-ctx))
  (define name (string-trim (render-template* path)))
  (define text ((liquid-context-include ctx) name))
  (cond
    [(not text)
     (set-box! (liquid-context-warnings ctx) (cons (format "include not found: ~a" name) (unbox (liquid-context-warnings ctx))))]
    [else
     (define tpl (if (string? text)
                     (or (hash-ref include-cache text #f)
                         (let ([t (parse-liquid text)]) (hash-set! include-cache text t) t))
                     text))
     (define frame (make-hasheq (list (cons 'include (for/hasheq ([p (in-list params)]) (values (car p) (eval-expr (cdr p))))))))
     (parameterize ([current-frames (cons frame (current-frames))])
       (render-nodes tpl out))]))

;; render-template* : Template -> string   inside a render (the same scopes)
(define (render-template* tpl)
  (define o (open-output-string))
  (render-nodes tpl o)
  (get-output-string o))

;; eval-expr : Expr -> Value
(define (eval-expr e)
  (match e
    [(lit v) v]
    ['empty 'empty]
    ['blank 'blank]
    [(rng lo hi) (range-value (as-integer (eval-expr lo)) (as-integer (eval-expr hi)))]
    [(var (cons (? symbol? head) steps))
     (for/fold ([v (lookup head)]) ([s (in-list steps)])
       (property v (if (symbol? s) (symbol->string s) (eval-expr s))))]
    [(var (cons first-expr steps))
     (for/fold ([v (let ([k (eval-expr first-expr)]) (if (string? k) (lookup (string->symbol k)) 'null))])
               ([s (in-list steps)])
       (property v (if (symbol? s) (symbol->string s) (eval-expr s))))]))

;; lookup : symbol -> Value   the innermost scope that has it, then the globals
(define (lookup name)
  (or (for/first ([f (in-list (current-frames))] #:when (hash-has-key? f name)) (hash-ref f name))
      (hash-ref (liquid-context-globals (current-ctx)) name 'null)))

;; property : Value Value -> Value
(define (property v key)
  (match v
    [(? hash? h)
     (define k (cond [(string? key) (string->symbol key)] [(symbol? key) key] [else (string->symbol (value->string key))]))
     (cond [(hash-has-key? h k) (hash-ref h k)]
           [(eq? k 'size) (hash-count h)]
           [else 'null])]
    [(? list? l)
     (cond [(exact-integer? key) (let ([i (if (< key 0) (+ (length l) key) key)]) (if (< -1 i (length l)) (list-ref l i) 'null))]
           [(equal? key "size") (length l)]
           [(equal? key "first") (if (null? l) 'null (car l))]
           [(equal? key "last") (if (null? l) 'null (last l))]
           [else 'null])]
    [(? string? s) (if (equal? key "size") (string-length s) 'null)]
    [_ 'null]))

;; eval-cond : Cond -> boolean
(define (eval-cond c)
  (match c
    [(cnd-or a b) (or (eval-cond a) (eval-cond b))]
    [(cnd-and a b) (and (eval-cond a) (eval-cond b))]
    [(cnd-cmp 'not inner _) (not (eval-cond inner))]
    [(cnd-cmp op a b) (compare op (eval-expr a) (eval-expr b))]
    [(cnd-val e) (truthy? (eval-expr e))]))

;; truthy? : Value -> boolean   nil and false are false, everything else true
(define (truthy? v) (not (or (eq? v #f) (eq? v 'null))))

;; empty-value? : Value -> boolean
(define (empty-value? v) (or (equal? v "") (null? v) (and (hash? v) (zero? (hash-count v)))))
(define (blank-value? v)
  (or (eq? v 'null) (eq? v #f) (empty-value? v) (and (string? v) (regexp-match? #px"^\\s*$" v))))

;; compare : symbol Value Value -> boolean
(define (compare op a b)
  (match op
    ['== (liquid-equal? a b)]
    ['!= (not (liquid-equal? a b))]
    ['contains
     (cond [(string? a) (and (not (eq? b 'null)) (string-contains? a (value->string b)))]
           [(list? a) (for/or ([x (in-list a)]) (liquid-equal? x b))]
           [(hash? a) (hash-has-key? a (string->symbol (value->string b)))]
           [else #f])]
    [_
     (define (cmp x y)
       (cond [(and (real? x) (real? y)) (case op [(<) (< x y)] [(>) (> x y)] [(<=) (<= x y)] [(>=) (>= x y)])]
             [(and (string? x) (string? y)) (case op [(<) (string<? x y)] [(>) (string>? x y)] [(<=) (string<=? x y)] [(>=) (string>=? x y)])]
             [else #f]))
     (cmp a b)]))

;; liquid-equal? : Value Value -> boolean   Liquid's `==`: `empty` and `blank` are met by whatever
;; is empty or blank, numbers by their value, anything else by equality
(define (liquid-equal? a b)
  (cond [(eq? b 'empty) (empty-value? a)]
        [(eq? a 'empty) (empty-value? b)]
        [(eq? b 'blank) (blank-value? a)]
        [(eq? a 'blank) (blank-value? b)]
        [(and (real? a) (real? b)) (= a b)]
        [else (equal? a b)]))

;; ---------------------------------------------------------------------------------------------
;; Values as text, and the filters

;; value->string : Value -> string
(define (value->string v)
  (match v
    [(? string? s) s]
    ['null ""]
    [#t "true"]
    [#f "false"]
    [(? exact-integer? n) (number->string n)]
    [(? real? n) (ruby-float n)]
    [(? list? l) (apply string-append (map value->string l))]
    [(? hash? h) (jsexpr->string h)]
    [(range-value lo hi) (format "~a..~a" lo hi)]
    [_ ""]))

;; ruby-float : real -> string   as Ruby writes a Float: 3.0, 0.5, 1.25
(define (ruby-float n)
  (define x (exact->inexact n))
  (if (and (integer? x) (< (abs x) 1e16))
      (string-append (number->string (inexact->exact x)) ".0")
      (number->string x)))

;; as-integer : Value -> integer   a number or a string as a whole number (truncated; 0 when it is none)
(define (as-integer v)
  (cond [(exact-integer? v) v]
        [(real? v) (exact-truncate v)]
        [(string? v) (let ([n (string->number (string-trim v))]) (if (real? n) (exact-truncate n) 0))]
        [else 0]))

;; as-number : Value -> real   a number or a string as a number (0 when it is none)
(define (as-number v)
  (cond [(real? v) v]
        [(string? v) (let ([n (string->number (string-trim v))]) (if (real? n) n 0))]
        [else 0]))

;; liquid-escape : string -> string
(define (liquid-escape s)
  (regexp-replace* #rx"[&<>\"']" s
                   (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [(">") "&gt;"] [("\"") "&quot;"] [else "&#39;"]))))

;; liquid-escape-once : string -> string   as escape, an entity already written left as it is
(define (liquid-escape-once s)
  (regexp-replace* #px"&(?!(?:[a-zA-Z]+|#[0-9]+|#x[0-9a-fA-F]+);)|[<>\"']" s
                   (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [(">") "&gt;"] [("\"") "&quot;"] [else "&#39;"]))))

;; apply-filters : Value (listof Filter) -> Value
(define (apply-filters v fs)
  (for/fold ([v v]) ([f (in-list fs)])
    (apply-filter (filt-name f) v (map eval-expr (filt-args f)))))

;; ruby-split : string string -> (listof string)   Ruby's String#split: trailing empty strings dropped
(define (ruby-split s sep)
  (define parts
    (cond [(equal? sep "") (map string (string->list s))]
          [(equal? sep " ") (string-split s)]
          [else (string-split s sep #:trim? #f)]))
  (let loop ([l (reverse parts)])
    (if (and (pair? l) (equal? (car l) "")) (loop (cdr l)) (reverse l))))

;; str : Value -> string   a value as Liquid writes it
(define (str v) (value->string v))

;; apply-filter : symbol Value (listof Value) -> Value
(define (apply-filter name v args)
  (define (arg i [default 'null]) (if (< i (length args)) (list-ref args i) default))
  (case name
    [(escape) (if (eq? v 'null) 'null (liquid-escape (str v)))]
    [(escape_once) (if (eq? v 'null) 'null (liquid-escape-once (str v)))]
    [(replace) (string-replace (str v) (str (arg 0)) (str (arg 1)))]
    [(replace_first) (string-replace (str v) (str (arg 0)) (str (arg 1)) #:all? #f)]
    [(remove) (string-replace (str v) (str (arg 0)) "")]
    [(remove_first) (string-replace (str v) (str (arg 0)) "" #:all? #f)]
    [(append) (string-append (str v) (str (arg 0)))]
    [(prepend) (string-append (str (arg 0)) (str v))]
    [(downcase) (string-downcase (str v))]
    [(upcase) (string-upcase (str v))]
    [(capitalize) (let ([s (str v)]) (if (equal? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))]
    [(strip) (string-trim (str v))]
    [(lstrip) (string-trim (str v) #:right? #f)]
    [(rstrip) (string-trim (str v) #:left? #f)]
    [(split) (ruby-split (str v) (str (arg 0)))]
    [(first) (cond [(list? v) (if (null? v) 'null (car v))] [(string? v) (if (equal? v "") 'null (substring v 0 1))] [else 'null])]
    [(last) (cond [(list? v) (if (null? v) 'null (last v))] [(string? v) (if (equal? v "") 'null (substring v (sub1 (string-length v))))] [else 'null])]
    [(size) (cond [(list? v) (length v)] [(string? v) (string-length v)] [(hash? v) (hash-count v)] [else 0])]
    [(join) (string-join (map str (collection-items v)) (str (arg 0 " ")))]
    [(slice)
     (define off (as-integer (arg 0 0)))
     (define len (as-integer (arg 1 1)))
     (cond [(list? v) (let* ([n (length v)] [o (if (< off 0) (+ n off) off)])
                        (if (or (< o 0) (> o n)) '() (take (drop v o) (min len (- n o)))))]
           [else (let* ([s (str v)] [n (string-length s)] [o (if (< off 0) (+ n off) off)])
                   (if (or (< o 0) (> o n)) "" (substring s o (min n (+ o len)))))])]
    [(default) (if (or (eq? v 'null) (eq? v #f) (equal? v "") (null? v)) (arg 0) v)]
    [(plus) (+ (as-number v) (as-number (arg 0)))]
    [(minus) (- (as-number v) (as-number (arg 0)))]
    [(times) (* (as-number v) (as-number (arg 0)))]
    [(divided_by) (let ([d (as-number (arg 0))]) (if (and (exact-integer? (as-number v)) (exact-integer? d)) (quotient (as-number v) d) (/ (as-number v) d)))]
    [(uniq) (if (list? v) (remove-duplicates v) v)]
    [(sort) (if (list? v)
                (let ([key (arg 0 #f)])
                  (sort v (lambda (a b) (sort-before? (if key (property a (str key)) a) (if key (property b (str key)) b)))))
                v)]
    [(reverse) (if (list? v) (reverse v) v)]
    [(compact) (if (list? v) (filter (lambda (x) (not (eq? x 'null))) v) v)]
    [(map) (if (list? v) (map (lambda (x) (property x (str (arg 0)))) v) v)]
    [(where) (if (list? v)
                 (filter (lambda (x) (let ([p (property x (str (arg 0)))])
                                       (if (eq? (arg 1 #f) 'null) (truthy? p) (liquid-equal? p (arg 1)))))
                         v)
                 v)]
    [(find) (if (list? v)
                (or (for/first ([x (in-list v)] #:when (liquid-equal? (property x (str (arg 0))) (arg 1))) x) 'null)
                'null)]
    [(markdownify) ((liquid-context-markdown (current-ctx)) (str v))]
    [(strip_html) (regexp-replace* #px"<[^>]*>" (str v) "")]
    [(newline_to_br) (string-replace (str v) "\n" "<br />\n")]
    [(url_encode) (uri-encode-form (str v))]
    [(jsonify) (jsexpr->string (if (range-value? v) (collection-items v) v))]
    [(date) (format-date v (str (arg 0)))]
    [else
     (define w (liquid-context-warnings (current-ctx)))
     (set-box! w (cons (format "unknown filter: ~a" name) (unbox w)))
     v]))

;; sort-before? : Value Value -> boolean   the `sort` filter's order: numbers by value, nil last,
;; anything else by its text
(define (sort-before? a b)
  (cond [(and (real? a) (real? b)) (< a b)]
        [(eq? a 'null) #f]
        [(eq? b 'null) #t]
        [else (string<? (str a) (str b))]))

;; uri-encode-form : string -> string   `url_encode`: as a form encodes it (a space is `+`)
(define (uri-encode-form s)
  (apply string-append
         (for/list ([c (in-string s)])
           (cond [(or (char-alphabetic? c) (char-numeric? c) (memv c '(#\- #\_ #\. #\*))) (string c)]
                 [(char=? c #\space) "+"]
                 [else (apply string-append (for/list ([b (in-bytes (string->bytes/utf-8 (string c)))])
                                              (string-upcase (format "%~a" (if (< b 16) (format "0~x" b) (format "~x" b))))))]))))

;; format-date : Value string -> string   strftime over "now"/"today", an ISO date or date-time, or
;; a date as people write one ("Thu, Dec 17, 2026 11:34+0000": the IG Publisher's genDate), as Ruby's
;; Time.parse reads them; the zone kept for %z (+0000 when none is written)
(define months '("January" "February" "March" "April" "May" "June" "July" "August" "September" "October" "November" "December"))
(define (month-number name)
  (for/first ([m (in-list months)] [i (in-naturals 1)]
              #:when (string-ci=? (substring m 0 3) (substring name 0 (min 3 (string-length name)))))
    i))
;; A Moment is (list year month day hour minute second zone-string).
(define (parse-moment s)
  (match s
    [(or "now" "today")
     (define d (current-date))
     (list (date-year d) (date-month d) (date-day d) (date-hour d) (date-minute d) (date-second d) (zone-string (date-time-zone-offset d)))]
    [(pregexp #px"^(\\d{4})-(\\d{2})-(\\d{2})(?:[T ](\\d{2}):(\\d{2})(?::(\\d{2}))?(?:\\.\\d+)?\\s*(Z|[+-]\\d{2}:?\\d{2})?)?" (list _ y m d hh mi ss z))
     (list (string->number y) (string->number m) (string->number d)
           (if hh (string->number hh) 0) (if mi (string->number mi) 0) (if ss (string->number ss) 0) (zone-text z))]
    [(pregexp #px"^(?:[A-Za-z]+,?\\s+)?([A-Za-z]+)\\s+(\\d{1,2}),?\\s+(\\d{4})(?:\\s+(\\d{1,2}):(\\d{2})(?::(\\d{2}))?)?\\s*([+-]\\d{2}:?\\d{2}|Z)?" (list _ mon d y hh mi ss z))
     (define m (month-number mon))
     (and m (list (string->number y) m (string->number d)
                  (if hh (string->number hh) 0) (if mi (string->number mi) 0) (if ss (string->number ss) 0) (zone-text z)))]
    [_ #f]))
;; zone-text : string|#f -> string   a date's zone as `%z` writes it (`+0100`; none or Z: `+0000`);
;; zone-string : integer -> string   the same of an offset in seconds; p2 : natural -> string   two digits
(define (zone-text z) (cond [(not z) "+0000"] [(equal? z "Z") "+0000"] [else (string-replace z ":" "")]))
(define (zone-string secs)
  (define a (abs secs))
  (format "~a~a~a" (if (< secs 0) "-" "+") (p2 (quotient a 3600)) (p2 (quotient (remainder a 3600) 60))))
(define (p2 n) (if (< n 10) (format "0~a" n) (number->string n)))

(define (format-date v fmt)
  (define m (parse-moment (str v)))
  (cond
    [(not m) (str v)]
    [else
     (match-define (list y mo d hh mi ss z) m)
     (regexp-replace* #px"%([a-zA-Z%])" fmt
                      (lambda (all c)
                        (case c
                          [("Y") (number->string y)]
                          [("y") (p2 (remainder y 100))]
                          [("m") (p2 mo)]
                          [("d") (p2 d)]
                          [("e") (number->string d)]
                          [("H") (p2 hh)]
                          [("M") (p2 mi)]
                          [("S") (p2 ss)]
                          [("z") z]
                          [("B") (list-ref months (sub1 mo))]
                          [("b") (substring (list-ref months (sub1 mo)) 0 3)]
                          [("%") "%"]
                          [else all])))]))

;; ---------------------------------------------------------------------------------------------

(module+ test
  (require rackunit)
  (define (ctx [vars '()] #:includes [incs (hash)])
    (liquid-context (make-hasheq vars) (lambda (p) (hash-ref incs p #f)) (lambda (s) (string-append "<p>" s "</p>")) (box '())))
  (define (r text [vars '()] #:includes [incs (hash)]) (render-liquid text (ctx vars #:includes incs)))
  ;; output, paths, filters
  (check-equal? (r "a {{ x }} b" '((x . "1"))) "a 1 b")
  (check-equal? (r "{{ site.data.pages['x.html'].title }}" `((site . ,(hasheq 'data (hasheq 'pages (hasheq '|x.html| (hasheq 'title "T"))))))) "T")
  (check-equal? (r "{{ nothing.here }}") "")
  (check-equal? (r "{{ 'a/b/c' | split: '/' | last }}") "c")
  (check-equal? (r "{{ 'a/b/' | split: '/' | size }}") "2")
  (check-equal? (r "{{ '<a> & &amp;' | escape_once }}") "&lt;a&gt; &amp; &amp;")
  (check-equal? (r "{{ '<a>' | escape }}") "&lt;a&gt;")
  (check-equal? (r "{{ 'Ab' | downcase | append: '.html' | replace: 'ab', 'x' }}") "x.html")
  (check-equal? (r "{{ 'abcdef' | slice: 0,2 }}|{{ 'abc' | slice: 0 }}") "ab|a")
  (check-equal? (r "{{ x | default: 'none' }}") "none")
  (check-equal? (r "{{ 1 | plus: 1 }}") "2")
  (check-equal? (r "{{ '*x*' | markdownify }}") "<p>*x*</p>")
  ;; a template read as bytes renders as the same template read as text
  (for ([t (in-list (list "" "plain é text" "a{% raw %}{{ x }} é{% endraw %}b" "{% raw %}{% if %}{% endraw %}"
                          "x{% raw %}1{% endraw %}{{ x }}{% raw %}2{% endraw %}"
                          "{% raw %}1{%- endraw %}  b" "{% raw -%}  1{% endraw %}" "{% if x %}{% raw %}y{% endraw %}{% endif %}"
                          "{%raw%}a{% endraw   %}{{x}}"))])
    (define c (ctx '((x . "X"))))
    (check-equal? (render-template (parse-liquid/bytes (string->bytes/utf-8 t)) c) (render-liquid t c) t))
  (check-equal? (parse-liquid/bytes #"a{% raw %}b{% endraw %}c") (list #"a" #"b" #"c"))
  (check-equal? (r "{{ l | map: 'n' | join: ',' }}" `((l . ,(list (hasheq 'n 1) (hasheq 'n 2))))) "1,2")
  (check-equal? (r "{{ l | where: 'n', 2 | size }}" `((l . ,(list (hasheq 'n 1) (hasheq 'n 2))))) "1")
  (check-equal? (r "{{ l | find: 'n', 2 }}" `((l . ,(list (hasheq 'n 1) (hasheq 'n 2))))) "{\"n\":2}")
  (check-equal? (r "{{ 1.5 }} {{ 2.0 }}") "1.5 2.0")
  (check-equal? (r "{{ d | date: '%Y-%m-%d %H:%M:%S %z' }}" '((d . "Thu, Dec 17, 2026 11:34+0000"))) "2026-12-17 11:34:00 +0000")
  (check-equal? (r "{{ d | date: '%b %e, %Y' }}" '((d . "2026-01-05T10:00:00Z"))) "Jan 5, 2026")
  ;; conditions: right-grouped and/or, contains, unless, elsif, else, empty
  (check-equal? (r "{% if a == 1 %}one{% elsif a == 2 %}two{% else %}other{% endif %}" '((a . 2))) "two")
  (check-equal? (r "{% if false and false or true %}y{% else %}n{% endif %}") "n")
  (check-equal? (r "{% if true or false and false %}y{% else %}n{% endif %}") "y")
  (check-equal? (r "{% unless x %}none{% endunless %}") "none")
  (check-equal? (r "{% if 'abc' contains 'b' %}y{% endif %}") "y")
  (check-equal? (r "{% if l contains 2 %}y{% endif %}" '((l . (1 2)))) "y")
  (check-equal? (r "{% if s == empty %}e{% endif %}" '((s . ""))) "e")
  (check-equal? (r "{% if s %}t{% endif %}" '((s . ""))) "t")
  (check-equal? (r "{% if n > 3 %}big{% endif %}" '((n . 4))) "big")
  ;; assign, capture
  (check-equal? (r "{% assign y = 'a-b' | split: '-' | first %}{{ y }}") "a")
  (check-equal? (r "{% capture c %}x{{ 1 }}{% endcapture %}[{{ c }}]") "[x1]")
  (check-equal? (r "{% assign root-path = '../' %}{{ root-path }}") "../")
  (check-equal? (r "{{ h.['a'] }}" `((h . ,(hasheq 'a "A")))) "A")
  (check-equal? (r "{% if l.size() != 1 %}y{% endif %}" '((l . (1 2)))) "y")
  (check-equal? (r "{% assign l = {{a.b}} | split: '.0' | join: '' %}{{ l }}" `((a . ,(hasheq 'b "1.0")))) "1")
  ;; for: forloop, limit, offset, reversed, else, break, a hash, a range
  (check-equal? (r "{% for i in l %}{{ i }}{% unless forloop.last %},{% endunless %}{% endfor %}" '((l . (1 2 3)))) "1,2,3")
  (check-equal? (r "{% for i in l limit:2 offset:1 %}{{ i }}{% endfor %}" '((l . (1 2 3 4)))) "23")
  (check-equal? (r "{% for i in l reversed %}{{ i }}{% endfor %}" '((l . (1 2 3)))) "321")
  (check-equal? (r "{% for i in l %}x{% else %}none{% endfor %}" '((l . ()))) "none")
  (check-equal? (r "{% for i in l %}{% if i == 2 %}{% break %}{% endif %}{{ i }}{% endfor %}" '((l . (1 2 3)))) "1")
  (check-equal? (r "{% for p in h %}{{ p[0] }}={{ p[1] }};{% endfor %}" `((h . ,(hasheq 'b 2 'a 1)))) "a=1;b=2;")
  (check-equal? (r "{% for i in (1..3) %}{{ i }}{% endfor %}") "123")
  ;; raw, comment, whitespace control
  (check-equal? (r "{% raw %}{{ x }}{% endraw %}") "{{ x }}")
  (check-equal? (r "a{% comment %} {% if %} {% endcomment %}b") "ab")
  (check-equal? (r "a  {%- assign x = 1 -%}  b") "ab")
  (check-equal? (r "a {{- 'x' -}} b") "axb")
  ;; include: a path that is Liquid, parameters as include.*, assigns are the render's
  (check-equal? (r "{% include f.html p='v' q=x %}" '((x . "X")) #:includes (hash "f.html" "{{ include.p }}{{ include.q }}"))
                "vX")
  (check-equal? (r "{% include {{n}}.html %}" '((n . "f")) #:includes (hash "f.html" "F"))
                "F")
  (check-equal? (r "{% include f.html %}{{ z }}" '() #:includes (hash "f.html" "{% assign z = 'set' %}"))
                "set")
  (let ([c (ctx)])
    (render-liquid "{% include missing.html %}{{ 'x' | nosuch }}" c)
    (check-equal? (sort (unbox (liquid-context-warnings c)) string<?) '("include not found: missing.html" "unknown filter: nosuch"))))
