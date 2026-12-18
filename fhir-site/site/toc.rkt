#lang racket/base
;;; toc.rkt — the table of contents the IG Publisher writes as `_includes/toc.xml`.
;;;
;;; The publisher's PublisherGenerator.createToc: the finished page tree (pages.rkt's finished-ig,
;;; rooted at the table of contents) as one table, a row a page, each row's id the path of
;;; positions to it (`toc0.`, `toc0.1.`, `toc0.1.2.`: prefix-free, which the table's script relies
;;; on to fold a row's descendants), its label the numbers below the root (`1.2`), the tree drawn
;;; with the table images. Written once under `_includes` and once under each language's folder;
;;; the language changes nothing in the text.
;;;
;;; Data:
;;;   A Page is an ImplementationGuide.definition.page as a jsexpr: nameUrl, title, page (children).

(require racket/contract racket/string)

(provide (contract-out
          [toc-xml (-> hash? string?)]
          [toc-includes (-> hash? (listof string?) (listof (cons/c string? string?)))]))

;; toc-includes : Page (listof lang) -> (listof (cons name text))   toc.xml, and the same under
;; each language's folder
(define (toc-includes root languages)
  (define text (toc-xml root))
  (cons (cons "toc.xml" text)
        (for/list ([l (in-list languages)]) (cons (string-append l "/toc.xml") text))))

;; toc-xml : Page -> string   the table of contents of a page tree
(define (toc-xml root)
  (string-append
   "<?xml version=\"1.0\" encoding=\"UTF-8\"?><div style=\"col-12\"><table style=\"border:0px;font-size:11px;font-family:verdana;vertical-align:top;\" cellpadding=\"0\" border=\"0\" cellspacing=\"0\"><tbody>"
   (rows root "" "0" #f "" 0)
   "</tbody></table></div>"))

;; image : string -> string   one of the table's images
(define (image src)
  (string-append "<img style=\"background-color:inherit\" alt=\"\" class=\"hierarchy\" src=\"" src "\"/>"))

;; opener : string -> string   the image a row with children is folded by
(define (opener src)
  (string-append "<img data-fhir-action=\"ht-row\" src=\"" src "\" alt=\"\" style=\"background-color: inherit\" class=\"hierarchy\"/>"))

;; rows : Page string string boolean string natural -> string   a page's row and its descendants';
;; indents is the images drawn before the page's own, label its number, last? whether it is its
;; parent's last child, prefix the id of its parent's row (createTocPage)
(define (rows page indents label last? prefix position)
  (define id (string-append (if (equal? prefix "") "toc" prefix) (number->string position) "."))
  (define children (hash-ref page 'page '()))
  (define root? (equal? label "0"))
  (define title (escape (hash-ref page 'title "")))
  (define name (hash-ref page 'nameUrl #f))
  (string-append
   "<tr style=\"border:0px;padding:0px;vertical-align:top;background-color:inherit;\" id=\"" (escape id) "\">"
   "<td style=\"vertical-align:top;text-align:var(--ig-left,left);background-color:inherit;padding:0px 4px 0px 4px;white-space:nowrap;background-image:url(tbl_bck0.png)\" class=\"hierarchy\">"
   (image "tbl_spacer.png")
   indents
   (cond [root? ""]
         [(null? children) (image (if last? "tbl_vjoin_end.png" "tbl_vjoin.png"))]
         [else (opener (if last? "tbl_vjoin_end-open.png" "tbl_vjoin-open.png"))])
   (image (if (null? children) "icon_page.gif" "icon_page-child.gif"))
   "<a title=\"" title "\"" (if name (string-append " href=\"" name "\"") "") "> " label " " title "</a></td></tr>"
   (let ([total (length children)]
         [inner (if root? indents (string-append indents (image (if last? "tbl_blank.png" "tbl_vline.png"))))])
     (string-append*
      (for/list ([child (in-list children)] [i (in-naturals 1)])
        (rows child inner (string-append (if root? "" (string-append label ".")) (number->string i))
              (= i total) id i))))))

;; escape : string -> string   as the publisher's Utilities.escapeXml: & < > "
(define (escape s)
  (regexp-replace* #rx"[&<>\"]" s
                   (lambda (c) (case c [("&") "&amp;"] [("<") "&lt;"] [(">") "&gt;"] [else "&quot;"]))))

(module+ test
  (require rackunit)
  (define tree (hasheq 'nameUrl "toc.html" 'title "Table of Contents"
                       'page (list (hasheq 'nameUrl "index.html" 'title "Home")
                                   (hasheq 'nameUrl "a.html" 'title "A & B"
                                           'page (list (hasheq 'nameUrl "c.html" 'title "C"))))))
  (define x (toc-xml tree))
  (check-true (string-prefix? x "<?xml version=\"1.0\" encoding=\"UTF-8\"?><div style=\"col-12\">"))
  (for ([id '("toc0." "toc0.1." "toc0.2." "toc0.2.1.")])
    (check-true (string-contains? x (format "id=\"~a\"" id))))
  (check-true (string-contains? x "> 0 Table of Contents</a>"))
  (check-true (string-contains? x "href=\"c.html\"> 2.1 C</a>"))
  (check-true (string-contains? x "title=\"A &amp; B\""))
  (check-true (string-contains? x "tbl_vjoin_end-open.png"))
  (check-equal? (map car (toc-includes tree '("en"))) '("toc.xml" "en/toc.xml")))
