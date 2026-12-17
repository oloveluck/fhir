#lang racket/base
;;; regexps.rkt — kramdown's regular expressions, as Ruby writes them, in Racket's spelling.
;;;
;;; Part of a port of kramdown 2.6.1 and kramdown-parser-gfm 1.1.0 (MIT; Copyright (C) 2009-2013
;;; Thomas Leitner and contributors; see base.rkt). Each definition names the Ruby constant it is
;;; and the file it comes from. The spelling rules are base.rkt's.

(require racket/string "base.rkt")
(provide (all-defined-out))

;; Unicode classes Ruby writes inside brackets
(define ALPHA "\\p{L}")
(define WORD "(?:\\p{L}|\\p{M}|\\p{Nd}|\\p{Pc})")            ; \p{Word}
(define ALNUM "(?:\\p{L}|\\p{N})")                           ; [[:alnum:]]

;; REXML::Parsers::BaseParser::UNAME_STR
(define NCNAME "(?:\\p{L}|_)(?:[-._\u00B7\u0387]|\\p{L}|\\p{N}|\\p{M})*")
(define UNAME (string-append "(?:" NCNAME ":)?" NCNAME))

;; parser/kramdown.rb
(define OPT_SPACE " {0,3}")
(define INDENT (make-rx "^(?:\\t| {4})"))

;; blank_line.rb, eob.rb
(define BLANK_LINE (make-rx "(?>^\\s*\\n)+"))
(define EOB_MARKER (make-rx "^\\^\\s*?\\n"))

;; extensions.rb
(define ALD_ANY_CHARS "\\\\\\}|[^}]")
(define ALD_ID_NAME "\\w[\\w-]*")
(define ALD_CLASS_NAME "[^\\s.#]+")
(define ALD_TYPE_KEY_VALUE_PAIR
  (string-append "(" ALD_ID_NAME ")=(\"|')((?:\\\\\\}|\\\\\\2|[^}\u0002])*?)\\2"))
(define ALD_TYPE_CLASS_NAME (string-append "\\.(" ALD_CLASS_NAME ")"))
(define ALD_TYPE_ID_NAME "#([A-Za-z][\\w:-]*)")
(define ALD_TYPE_ID_OR_CLASS (make-rx ALD_TYPE_ID_NAME "|" ALD_TYPE_CLASS_NAME))
(define ALD_TYPE_ID_OR_CLASS_MULTI (string-append "((?:" ALD_TYPE_ID_NAME "|" ALD_TYPE_CLASS_NAME ")+)"))
(define ALD_TYPE_REF (string-append "(" ALD_ID_NAME ")"))
(define ALD_TYPE_ANY
  (make-rx "(?:(?-m:^)|\\s)(?:" ALD_TYPE_KEY_VALUE_PAIR "|" ALD_TYPE_REF "|" ALD_TYPE_ID_OR_CLASS_MULTI
           "|(\\S+))(?=\\s|\\n?(?-m:$))"))
(define ALD_START
  (make-rx "^" OPT_SPACE "\\{:(" ALD_ID_NAME "):((?:" ALD_ANY_CHARS ")+)\\}\\s*?\\n"))
(define (EXT_STOP_STR name) (string-append "\\{:/(" name ")?\\}"))
(define EXT_START_STR (string-append "\\{::(\\w+)(?:\\s((?:" ALD_ANY_CHARS ")*?)|)(\\/)?\\}"))
(define EXT_BLOCK_START
  (make-rx "^" OPT_SPACE "(?:" EXT_START_STR "|" (EXT_STOP_STR ALD_ID_NAME) ")\\s*?\\n"))
;; EXT_BLOCK_STOP_STR: Ruby's double-quoted "\s" is a space
(define (EXT_BLOCK_STOP name) (make-rx "^" OPT_SPACE (EXT_STOP_STR name) " *?\\n"))
(define (EXT_SPAN_STOP name) (make-rx (EXT_STOP_STR name)))
(define IAL_BLOCK (string-append "\\{:(?!:|\\/)((?:" ALD_ANY_CHARS ")+)\\}\\s*?\\n"))
(define IAL_BLOCK_START (make-rx "^" OPT_SPACE IAL_BLOCK))
(define BLOCK_EXTENSIONS_START (make-rx "^" OPT_SPACE "\\{:"))
(define EXT_SPAN_START (make-rx EXT_START_STR "|" (EXT_STOP_STR ALD_ID_NAME)))
(define IAL_SPAN_START (make-rx "\\{:((?:" ALD_ANY_CHARS ")+)\\}"))
(define SPAN_EXTENSIONS_START (make-rx "\\{:"))

;; parser/html.rb (Constants)
(define DOTALL "(?:.|\\n)")
(define HTML_COMMENT_RE (make-rx "<!--(" DOTALL "*?)-->"))
(define HTML_INSTRUCTION_RE (make-rx "<\\?(" DOTALL "*?)\\?>"))
(define HTML_CDATA_RE (make-rx "<!\\[CDATA\\[(" DOTALL "*?)\\]\\]>"))
(define HTML_ATTRIBUTE_RE
  (make-rx "\\s*(" UNAME ")(?:\\s*=\\s*(?:(" WORD "+)|(\"|')(" DOTALL "*?)\\3))?"))
(define HTML_TAG_RE
  (make-rx "<((?>" UNAME "))\\s*((?>\\s+" UNAME "(?:\\s*=\\s*(?:" WORD "+|(\"|')" DOTALL "*?\\3))?)*)\\s*(\\/)?>"))
(define HTML_TAG_CLOSE_RE (make-rx "<\\/(" UNAME ")\\s*>"))
(define HTML_ENTITY_RE (make-rx "&([\\w:][\\w.:-]*);|&#(\\d+);|&\\#x([0-9a-fA-F]+);"))

(define HTML_CONTENT_MODEL_BLOCK
  '("address" "applet" "article" "aside" "blockquote" "body" "dd" "details" "div" "dl" "fieldset"
    "figure" "figcaption" "footer" "form" "header" "hgroup" "iframe" "li" "main" "map" "menu" "nav"
    "noscript" "object" "section" "summary" "td"))
(define HTML_CONTENT_MODEL_SPAN
  '("a" "abbr" "acronym" "b" "bdo" "big" "button" "cite" "caption" "del" "dfn" "dt" "em" "h1" "h2"
    "h3" "h4" "h5" "h6" "i" "ins" "label" "legend" "optgroup" "p" "q" "rb" "rbc" "rp" "rt" "rtc"
    "ruby" "select" "small" "span" "strong" "sub" "sup" "th" "tt"))
(define HTML_CONTENT_MODEL_RAW
  '("script" "style" "math" "option" "textarea" "pre" "code" "kbd" "samp" "var"))
;; html-content-model : string -> (or 'block 'span 'raw)
(define (html-content-model name)
  (cond [(member name HTML_CONTENT_MODEL_BLOCK) 'block]
        [(member name HTML_CONTENT_MODEL_SPAN) 'span]
        [else 'raw]))
(define HTML_SPAN_ELEMENTS
  '("a" "abbr" "acronym" "b" "big" "bdo" "br" "button" "cite" "code" "del" "dfn" "em" "i" "img"
    "input" "ins" "kbd" "label" "mark" "option" "q" "rb" "rbc" "rp" "rt" "rtc" "ruby" "samp"
    "select" "small" "span" "strong" "sub" "sup" "time" "tt" "u" "var"))
(define HTML_BLOCK_ELEMENTS
  '("address" "article" "aside" "applet" "body" "blockquote" "caption" "col" "colgroup" "dd" "div"
    "dl" "dt" "fieldset" "figcaption" "footer" "form" "h1" "h2" "h3" "h4" "h5" "h6" "header"
    "hgroup" "hr" "html" "head" "iframe" "legend" "menu" "li" "main" "map" "nav" "ol" "optgroup" "p"
    "pre" "section" "summary" "table" "tbody" "td" "th" "thead" "tfoot" "tr" "ul"))
(define HTML_ELEMENTS_WITHOUT_BODY
  '("area" "base" "br" "col" "command" "embed" "hr" "img" "input" "keygen" "link" "meta" "param"
    "source" "track" "wbr"))
(define html-element-names
  (for/hash ([n (in-list (append HTML_SPAN_ELEMENTS HTML_BLOCK_ELEMENTS HTML_ELEMENTS_WITHOUT_BODY
                                  HTML_CONTENT_MODEL_BLOCK HTML_CONTENT_MODEL_SPAN HTML_CONTENT_MODEL_RAW))])
    (values n #t)))
;; html-element? : string -> boolean   HTML_ELEMENT
(define (html-element? n) (hash-ref html-element-names n #f))
(define HTML_RAW_START (make-rx "(?=<(" UNAME "|\\/|!--|\\?|!\\[CDATA\\[))"))

;; parser/kramdown/html.rb
(define LAZY_END_HTML_SPAN_ELEMENTS (append HTML_SPAN_ELEMENTS '("script")))
(define LAZY_END_HTML_START
  (string-append "<(?>(?!(?:" (string-join LAZY_END_HTML_SPAN_ELEMENTS "|") ")\\b)" UNAME ")"))
(define LAZY_END_HTML_STOP
  (string-append "<\\/(?!(?:" (string-join LAZY_END_HTML_SPAN_ELEMENTS "|") ")\\b)" UNAME "\\s*>"))
(define TRAILING_WHITESPACE (make-rx "[ \\t]*\\n"))
(define HTML_BLOCK_START (make-rx "^" OPT_SPACE "<(" UNAME "|!--|\\/)"))
(define HTML_BLOCK_TAG (make-rx "^" OPT_SPACE HTML_TAG_RE))
(define HTML_BLOCK_CLOSE (make-rx "^" OPT_SPACE HTML_TAG_CLOSE_RE))
(define HTML_SPAN_START (make-rx "<(" UNAME "|!--|\\/|!\\[CDATA\\[)"))
(define COMMENT_OPEN (make-rx "<!--"))
(define COMMENT_CLOSE (make-rx "-->"))
(define CDATA_OPEN (make-rx "<!\\[CDATA\\["))
(define CDATA_CLOSE (make-rx "\\]\\]>"))
(define PI_OPEN (make-rx "<\\?"))
(define PI_CLOSE (make-rx "\\?>"))

;; paragraph.rb, list.rb, header.rb, blockquote.rb (the order the constants need)
(define LAZY_END
  (make-rx BLANK_LINE "|" IAL_BLOCK_START "|" EOB_MARKER "|^" OPT_SPACE LAZY_END_HTML_STOP
           "|^" OPT_SPACE LAZY_END_HTML_START "|\\n?(?-m:$)"))
(define PARAGRAPH_START (make-rx "^" OPT_SPACE "[^ \\t].*?\\n"))
(define PARAGRAPH_MATCH (make-rx "^.*?\\n"))
(define PATTERN_TAIL "[\\t| ].*?\\n")
(define LIST_START_UL (make-rx "^(" OPT_SPACE "[+*-])(" PATTERN_TAIL ")"))
(define LIST_START_OL (make-rx "^(" OPT_SPACE "\\d+\\.)(" PATTERN_TAIL ")"))
(define LIST_START (make-rx LIST_START_UL "|" LIST_START_OL))
(define DEFINITION_LIST_START (make-rx "^(" OPT_SPACE ":)(" PATTERN_TAIL ")"))
(define LIST_ITEM_IAL
  (make-rx "^\\s*(?:\\{:(?!(?:" ALD_ID_NAME ")?:|\\/)((?:" ALD_ANY_CHARS ")+)\\})\\s*"))
(define LIST_ITEM_IAL_CHECK (make-rx "^" LIST_ITEM_IAL "?\\s*\\n"))
(define SETEXT_HEADER_START (make-rx "^" OPT_SPACE "([^ \\t].*)\\n([-=])[-=]*[ \\t\\r\\f\\v]*\\n"))
(define HEADER_ID
  (make-rx "[\\t ]\\{#([:A-Z_a-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02FF\u0370-\u037D\u037F-\u1FFF\u200C-\u200D\u2070-\u218F\u2C00-\u2FEF\u3001-\uD7FF\uF900-\uFDCF\uFDF0-\uFFFD]"
           "[:A-Z_a-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02FF\u0370-\u037D\u037F-\u1FFF\u200C-\u200D\u2070-\u218F\u2C00-\u2FEF\u3001-\uD7FF\uF900-\uFDCF\uFDF0-\uFFFD.0-9\u00B7\u0300-\u036F\u203F-\u2040-]*)\\}(?-m:$)"))
(define BLOCKQUOTE_START (make-rx "^" OPT_SPACE "> ?"))
;; GFM
(define ATX_HEADER_START (make-rx "^(\\#{1,6})[\\t ]+(.*)\\n"))
(define FENCED_CODEBLOCK_START (make-rx "^[ ]{0,3}[~`]{3,}"))
(define FENCED_CODEBLOCK_MATCH
  (make-rx "^[ ]{0,3}(([~`]){3,})\\s*?((\\S+?)(?:\\?\\S*)?)?\\s*?\\n(" DOTALL "*?)^[ ]{0,3}\\1\\2*\\s*?\\n"))
(define PARAGRAPH_END_GFM
  (rx-union LAZY_END LIST_START ATX_HEADER_START DEFINITION_LIST_START BLOCKQUOTE_START
            FENCED_CODEBLOCK_START))

;; codeblock.rb
(define CODEBLOCK_MATCH
  (make-rx "(?:" BLANK_LINE "?(?:" INDENT "[ \\t]*\\S.*\\n)+(?:(?!" IAL_BLOCK_START "|" EOB_MARKER
           "|^" OPT_SPACE LAZY_END_HTML_STOP "|^" OPT_SPACE LAZY_END_HTML_START ")^[ \\t]*\\S.*\\n)*)*"))

;; horizontal_rule.rb
(define HR_START (make-rx "^" OPT_SPACE "(\\*|-|_)[ \\t]*\\1[ \\t]*\\1(\\1|[ \\t])*\\n"))

;; table.rb
(define TABLE_SEP_LINE (make-rx "^([+|: \\t-]*?-[+|: \\t-]*?)[ \\t]*\\n"))
(define TABLE_HSEP_ALIGN (make-rx "[ \\t]?(:?)-+(:?)[ \\t]?"))
(define TABLE_FSEP_LINE (make-rx "^[+|: \\t=]*?=[+|: \\t=]*?[ \\t]*\\n"))
(define TABLE_ROW_LINE (make-rx "^(.*?)[ \\t]*\\n"))
(define TABLE_PIPE_CHECK "(?:\\||.*?[^\\\\\\n]\\|)")
(define TABLE_LINE (make-rx TABLE_PIPE_CHECK ".*?\\n"))
(define TABLE_START (make-rx "^" OPT_SPACE "(?=\\S)" TABLE_LINE))
(define TABLE_PIPE_LINE (make-rx "^" TABLE_PIPE_CHECK))

;; block_boundary.rb
(define BLOCK_BOUNDARY (make-rx BLANK_LINE "|" EOB_MARKER "|" IAL_BLOCK_START "|\\n?(?-m:$)"))

;; math.rb
(define BLOCK_MATH_START (make-rx "^" OPT_SPACE "(\\\\)?\\$\\$(" DOTALL "*?)\\$\\$(\\s*?\\n)?"))
(define INLINE_MATH_START (make-rx "\\$\\$(" DOTALL "*?)\\$\\$"))

;; footnote.rb
(define FOOTNOTE_DEFINITION_START
  (make-rx "^" OPT_SPACE "\\[\\^(" ALD_ID_NAME ")\\]:\\s*?(.*?\\n" CODEBLOCK_MATCH ")"))
(define FOOTNOTE_MARKER_START (make-rx "\\[\\^(" ALD_ID_NAME ")\\]"))

;; link.rb
(define LINK_DEFINITION_START
  (make-rx "^" OPT_SPACE "\\[([^\\n\\]]+)\\]:[ \\t]*(?:<(.*?)>|([^\\n]*?\\S[^\\n]*?))(?:(?:[ \\t]*?\\n|[ \\t]+?)[ \\t]*?([\"'])(.+?)\\4)?[ \\t]*?\\n"))
(define LINK_BRACKET_STOP_RE (make-rx "(\\])|!?\\["))
(define LINK_PAREN_STOP_RE (make-rx "(\\()|(\\))|\\s(?=['\"])"))
(define LINK_INLINE_ID_RE (make-rx "\\s*?\\[([^\\]]+)?\\]"))
(define LINK_INLINE_TITLE_RE (make-rx "\\s*?([\"'])(" DOTALL "+?)\\1\\s*?\\)"))
(define LINK_START (make-rx "!?\\[(?=[^^])"))

;; abbreviation.rb
(define ABBREV_DEFINITION_START (make-rx "^" OPT_SPACE "\\*\\[(.+?)\\]:(.*?)\\n"))

;; span parsers
(define EMPHASIS_START (make-rx "(?:\\*\\*?|__?)"))
(define CODESPAN_DELIMITER (make-rx "`+"))
(define ACHARS "(?:\\p{L}|\\p{N}|[-_.])")
(define AUTOLINK_START
  (make-rx "<((mailto|https?|ftps?):.+?|" ACHARS "+?@" ACHARS "+?)>"))
(define SQ_PUNCT "[!\"#$%'()*+,\\-./:;<=>?@\\[\\\\\\]^_`{|}~]")
(define SQ_CLOSE "[^ \\\\\t\r\n\\[{(-]")
(define SQ_RULES
  (list (cons (make-rx "(\"|')(?=[_*]{1,2}\\S)") '(lquote1))
        (cons (make-rx "(\"|')(?=" SQ_PUNCT "(?!\\.\\.)\\B)") '(rquote1))
        (cons (make-rx "(\\s?)\"'(?=\\w)") '(1 ldquo lsquo))
        (cons (make-rx "(\\s?)'\"(?=\\w)") '(1 lsquo ldquo))
        (cons (make-rx "(\\s?)'(?=\\d\\ds)") '(1 rsquo))
        (cons (make-rx "(\\s)('|\")(?=\\w)") '(1 lquote2))
        (cons (make-rx "(" SQ_CLOSE ")('|\")") '(1 rquote2))
        (cons (make-rx "(\"|')(?=\\s|s\\b|$)") '(rquote1))
        (cons (make-rx "(" DOTALL "?)'") '(1 lsquo))
        (cons (make-rx "(" DOTALL "?)\"") '(1 ldquo))))
(define SMART_QUOTES_RE (make-rx "[^\\\\]?[\"']"))
(define (regexp-quote* s)
  (apply string-append (for/list ([c (in-string s)])
                         (if (memv c '(#\\ #\. #\* #\+ #\? #\( #\) #\[ #\] #\{ #\} #\| #\^ #\$))
                             (string #\\ c) (string c)))))
(define TYPOGRAPHIC_SYMS
  '(("---" . mdash) ("--" . ndash) ("..." . hellip) ("\\<<" . "&lt;&lt;") ("\\>>" . "&gt;&gt;")
    ("<< " . laquo_space) (" >>" . raquo_space) ("<<" . laquo) (">>" . raquo)))
(define TYPOGRAPHIC_SYMS_RE
  (make-rx (string-join (for/list ([p (in-list TYPOGRAPHIC_SYMS)]) (regexp-quote* (car p))) "|")))
(define LINE_BREAK (make-rx "(  |\\\\\\\\)(?=\\n)"))
(define ESCAPED_CHARS_GFM (make-rx "\\\\([\\\\.*_+`<>()\\[\\]{}#!:|\"'$=\\-~])"))
(define ESCAPED_CHARS (make-rx "\\\\([\\\\.*_+`<>()\\[\\]{}#!:|\"'$=-])"))
(define STRIKETHROUGH_MATCH (make-rx "~~(?!\\s|~)" DOTALL "*?[^\\s~]~~"))

;; the span parsers' start strings (span_start), GFM's order
(define SPAN_STARTS
  '((emphasis . "\\*|_") (codespan . "`") (autolink . "<") (span_html . "<") (footnote_marker . "\\[")
    (link . "!?\\[") (smart_quotes . "[^\\\\]?[\"']") (inline_math . "\\$") (span_extensions . "\\{:")
    (html_entity . "&") (typographic_syms . "--|\\.\\.\\.|(?:\\\\| )?(?:<<|>>)")
    (line_break . "(  |\\\\)(?=\\n)") (escaped_chars_gfm . "\\\\") (strikethrough_gfm . "~~")))

(module+ test
  (require rackunit)
  (define (anchored? r s) (and (regexp-match (rx-anchored r) s) #t))
  (check-true (anchored? ATX_HEADER_START "### A\n"))
  (check-false (anchored? ATX_HEADER_START "#A\n"))
  (check-true (anchored? HR_START "* * *\n"))
  (check-true (anchored? FENCED_CODEBLOCK_MATCH "```json\n{}\n```\n"))
  (check-equal? (cadr (regexp-match (rx-anchored HTML_TAG_RE) "<div class=\"x\">")) "div")
  (check-true (anchored? BLANK_LINE "  \n\n"))
  (check-true (anchored? LAZY_END "")))
