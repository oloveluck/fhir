#lang racket/base
;;; table.rkt — the IG Publisher's tables of elements: HL7's HierarchicalTableGenerator
;;; (org.hl7.fhir.utilities 7.0.10, xhtml/HierarchicalTableGenerator), as the publisher runs it —
;;; active tables, tree lines drawn as background images, no inline scripts (data-fhir-*
;;; attributes in their place), links marked as not external — written as xhtml.rkt's nodes.
;;;
;;; A table is built as the renderers build one (StructureDefinitionRenderer: a row an element,
;;; its cells made of pieces) and then written by `generate`. The builders are mutable, as the
;;; renderers' are: a row is styled after its cells are made (a slicer's pieces in italics, an
;;; unused one struck out).
;;;
;;; Data:
;;;   A Piece is (piece tag ref text hint classes style tag-img attrs children underived? symbol?):
;;;     tag a tag name or #f; ref a link or #f; text a string or #f; hint a title or #f;
;;;     classes the named styles (a set: written in a Java HashSet's order); style a string or #f;
;;;     attrs (listof (cons string string)) — a "class" among them adds to the classes; children
;;;     xhtml nodes written after the text.
;;;   A Cell is (cell pieces span attrs id left-line?): pieces in order; span the columns it takes;
;;;     left-line? a line on its left (the mapping columns); set after it is made.
;;;   A Title is a Cell with (width filter? checkboxes anchor): checkboxes (listof (cons label value));
;;;     anchor a name on the heading (no prefix: Title.getAnchor), set after it is made.
;;;   A Row is (row cells sub-rows icon hint anchor id color line-color transparent?):
;;;     line-color 0 an element, 1 a slicer, 2 a slice.
;;;   A Model is (model id titles rows doco-ref doco-img alternating? prefix xhtml? separator):
;;;     prefix the generator's unique local prefix (a row's id, an anchor and a local link carry
;;;     it), or #f; xhtml? the generator's XHTML mode (links in the table marked no-external);
;;;     separator what joins a row's ancestors' names for a screen reader.

(require racket/contract racket/list racket/string
         "xhtml.rkt" "phrases.rkt" "table-images.rkt")

(provide (struct-out piece) (struct-out cell) (struct-out title) (struct-out row) (struct-out model)
         make-piece make-cell text-cell make-row
         piece-style-as! cell-add! cell-add-text! row-add-cell! row-add-sub!
         style-names
         normal-table custom-table generate prefix-anchor set-model-active?! set-column-toggles!
         set-model-layout! set-model-inline! set-model-no-css! current-tree-images current-named-backgrounds generate-attribute
         (contract-out
          [java-hash-order (-> (listof string?) (listof string?))]))

;; ---- the builders -------------------------------------------------------------------------------
(struct piece (tag ref text hint classes style tag-img attrs children underived? symbol?)
  #:mutable #:transparent)
(struct cell (pieces span attrs id [left-line? #:auto] [min-width #:auto] [inner-table? #:auto]) #:mutable #:transparent #:auto-value #f)
(struct title cell (width filter? checkboxes [anchor #:auto]) #:mutable #:transparent #:auto-value #f)
(struct row (cells sub-rows icon hint anchor id color line-color transparent? [top-line-silver? #:auto]) #:mutable #:transparent
  #:auto-value #f)
(struct model (id titles rows doco-ref doco-img alternating? prefix xhtml? separator [active? #:auto]) #:mutable #:transparent
  #:auto-value #t)

;; make-piece : [#:tag] [#:ref] [#:text] [#:hint] -> Piece
(define (make-piece #:tag [tag #f] #:ref [ref #f] #:text [text #f] #:hint [hint #f])
  (piece tag ref text hint '() #f #f '() '() #f #f))
;; make-cell : Piece … -> Cell
(define (make-cell . pieces) (cell pieces 1 '() #f))
;; text-cell : prefix ref text hint suffix -> Cell   the generator's Cell(prefix, reference, text, hint, suffix)
(define (text-cell prefix ref text hint suffix)
  (cell (append (if (non-blank? prefix) (list (make-piece #:text prefix)) '())
                (list (make-piece #:ref ref #:text text #:hint hint))
                (if (non-blank? suffix) (list (make-piece #:text suffix)) '()))
        1 '() #f))
;; make-row : -> Row
(define (make-row) (row '() '() #f #f #f #f #f 0 #f))

(define (non-blank? s) (and (string? s) (not (string=? s ""))))

;; the named styles a piece takes (addNamedStyle: a class, as the publisher uses CSS classes)
(define style-names
  (hash 'bold "xhtPieceBold" 'italic "xhtPieceItalic" 'code "xhtPieceCode" 'pre "xhtPiecePre"
        'de-emphasized "xhtPieceDeEmphasized" 'strikeout "xhtPieceStrikeout"
        'dark-green "xhtPieceDarkGreen" 'baseline "xhtPieceBaseline"))
;; piece-style-as! : Piece symbol -> Piece
(define (piece-style-as! p which)
  (define c (hash-ref style-names which))
  (unless (member c (piece-classes p)) (set-piece-classes! p (append (piece-classes p) (list c))))
  p)
;; cell-add! : Cell Piece -> Cell ; cell-add-text! : Cell string -> Piece
(define (cell-add! c p) (set-cell-pieces! c (append (cell-pieces c) (list p))) c)
(define (cell-add-text! c s) (define p (make-piece #:text s)) (cell-add! c p) p)
;; row-add-cell! : Row Cell -> Row ; row-add-sub! : Row Row -> Row
(define (row-add-cell! r c) (set-row-cells! r (append (row-cells r) (list c))) r)
(define (row-add-sub! r s) (set-row-sub-rows! r (append (row-sub-rows r) (list s))) r)

;; java-hash-order : (listof string) -> (listof string)   a Java HashSet's iteration order
(define (java-hash-order names) (map car (hash-map-order (map (lambda (n) (cons n "")) names))))

;; ---- the table of elements ----------------------------------------------------------------------
(define doco-ref "https://build.fhir.org/ig/FHIR/ig-guidance/readingIgs.html#table-views")

;; normal-table : string string -> Model   initNormalTable: Name, Flags, Card., Type, and the
;; description with its filter (obligations, constraints, bindings)
(define (normal-table id core-path #:prefix [prefix #f])
  (define (t key desc-key [width 0])
    (title (list (make-piece #:ref doco-ref #:text (phrase key) #:hint (phrase desc-key))) 1 '() #f width #f '()))
  (define desc (t "GENERAL_DESC_CONST" "SD_HEAD_DESC_DESC"))
  (set-title-filter?! desc #t)
  (set-title-checkboxes! desc (list (cons (phrase "GENERAL_OBLIGATIONS") "obligation")
                                    (cons (phrase "GENERAL_CONSTRAINTS") "constraint")
                                    (cons (phrase "GENERAL_BINDINGS") "binding")))
  (model id
         (list (t "GENERAL_NAME" "GENERAL_LOGICAL_NAME") (t "GENERAL_FLAGS" "SD_HEAD_FLAGS_DESC")
               (t "GENERAL_CARD" "SD_HEAD_CARD_DESC") (t "GENERAL_TYPE" "SD_GRID_HEAD_TYPE_DESC" 100) desc)
         '() doco-ref (string-append (secure-ref core-path) "help16.png") #t prefix #t "."))

;; A Column is (cons title hint), or (list title hint link anchor): a heading linked to `link` (else
;; to the legend) with a name `anchor` on it (StructureDefinitionRenderer.Column)
;; custom-table : string string (listof Column) #:prefix -> Model   initCustomTable: the Name column,
;; then a column each — the bindings, obligations and mappings views
(define (custom-table id core-path columns #:prefix [prefix #f])
  (define (t text hint [link #f] [anchor #f])
    (define h (title (list (make-piece #:ref (or link doco-ref) #:text text #:hint hint)) 1 '() #f 0 #f '()))
    (set-title-anchor! h anchor)
    h)
  (model id
         (cons (t (phrase "GENERAL_NAME") (phrase "GENERAL_LOGICAL_NAME"))
               (for/list ([c (in-list columns)])
                 (if (pair? (cdr c)) (apply t c) (t (car c) (cdr c)))))
         '() doco-ref (string-append core-path "help16.png") #t prefix #f " / "))

;; A table written with no CSS classes (setNoUseCssClasses: the dependency tables): each look a
;; class gives is written as the style it stands for; kept beside the model
(define no-css (make-weak-hasheq))
;; set-model-no-css! : Model -> void ; model-no-css? : Model -> boolean
(define (set-model-no-css! m) (hash-set! no-css m #t))
(define (model-no-css? m) (hash-ref no-css m #f))

;; A table's column toggles (TableModel.columnToggles): a label and the (key . label) of each column
;; that can be shown and hidden; kept beside the model
(define toggles (make-weak-hasheq))
;; set-column-toggles! : Model string (listof (cons string string)) -> void
(define (set-column-toggles! m label keys) (hash-set! toggles m (cons label keys)))
(define (column-toggles m) (hash-ref toggles m #f))

;; A table's layout beyond the model's fields (TableModel.border, showHeadings and the generator's
;; treelines): `border2?` the heavier table border, `headings?` a visible row of titles (else one
;; for screen readers alone), `treelines?` the tree's images (else blanks). Kept beside the model.
(define layouts (make-weak-hasheq))
;; set-model-layout! : Model #:border2? #:headings? #:treelines? -> void
(define (set-model-layout! m #:border2? [border2? #f] #:headings? [headings? #t] #:treelines? [treelines? #t])
  (hash-set! layouts m (list border2? headings? treelines?)))
(define (model-border2? m) (car (hash-ref layouts m '(#f #t #t))))
(define (model-headings? m) (cadr (hash-ref layouts m '(#f #t #t))))
(define (model-treelines? m) (caddr (hash-ref layouts m '(#f #t #t))))

;; A table whose images are inline (the generator's inLineGraphics): its static images as data
;; (the publisher's, by file name) and its tree lines made as images, not named files. Kept beside
;; the model.
(define inline (make-weak-hasheq))
;; set-model-inline! : Model -> void
(define (set-model-inline! m) (hash-set! inline m #t))
(define (model-inline? m) (hash-ref inline m #f))
;; inline-src : string -> string|#f   srcFor: an image the publisher ships, as data
(define (inline-src f) (let ([bs (static-image f)]) (and bs (data-uri bs))))

;; secure-ref : string -> string   ManagedWebAccess.makeSecureRef: an http address as https
(define (secure-ref u) (if (string-prefix? u "http://") (string-append "https://" (substring u 7)) u))

;; ---- writing it ---------------------------------------------------------------------------------
(define background-alt-color "#F7F7F7")
(define sr-only-style "position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px; overflow: hidden; clip: rect(0, 0, 0, 0); white-space: nowrap; border: 0")
(define new-regular 0) (define continue-regular 1) (define new-slicer 2)
(define continue-slicer 3) (define new-slice 4) (define continue-slice 5)

;; An Element under construction is a mutable box of an el (name, attrs, children), so the
;; generator's "set an attribute, add a child" reads as it does in Java.
(struct node (name [attrs #:mutable] [children #:mutable]))
(define (new-node name) (node name '() '()))
(define (set-attr! n k v)
  (set-node-attrs! n (if (assoc k (node-attrs n))
                         (map (lambda (p) (if (equal? (car p) k) (cons k v) p)) (node-attrs n))
                         (append (node-attrs n) (list (cons k v))))))
(define (get-attr n k) (cond [(assoc k (node-attrs n)) => cdr] [else #f]))
;; style: XhtmlNode.style appends to a style already there, with "; "
(define (add-style! n s) (set-attr! n "style" (if (get-attr n "style") (string-append (get-attr n "style") "; " s) s)))
;; clssList: the classes given (#f left out) added to the class there
(define (add-classes! n . cs)
  (define given (filter values cs))
  (unless (null? given)
    (define now (get-attr n "class"))
    (set-attr! n "class" (string-join (if now (cons now given) given) " "))))
(define (add-child! n c) (set-node-children! n (append (node-children n) (list c))) c)
(define (add-tag! n name) (add-child! n (new-node name)))
(define (add-text! n s) (add-child! n (txt s)))
(define (freeze n)
  (if (node? n) (el (node-name n) (node-attrs n) (map freeze (node-children n))) n))

;; generate : Model -> el   the table (HierarchicalTableGenerator.generate, as the publisher runs it)
(define (generate m #:image-path [image-path ""] #:border? [border? #f])
  (identify! m)
  (define active? (model-active? m))
  (define table (new-node "table"))
  (set-attr! table "border" (if border? "1" "0")) (set-attr! table "cellspacing" "0") (set-attr! table "cellpadding" "0")
  (when active?
    (set-attr! table "fhir" "generated-heirarchy") (set-attr! table "data-fhir" "generated-heirarchy")
    (set-attr! table "id" (model-id m)))
  (if (model-no-css? m)
      (add-style! table (if (model-border2? m)
                            "border: 2px black solid; font-size: 11px; font-family: verdana; vertical-align: top;"
                            (format "border: ~apx #F0F0F0 solid; font-size: 11px; font-family: verdana; vertical-align: top;" (if border? 1 0))))
      (add-classes! table (cond [(model-border2? m) "xhtTableBorder2"] [border? "xhtTableBorder1"] [else "xhtTableBorder0"])))
  (define checkboxes (for/or ([t (in-list (model-titles m))]) (and (pair? (title-checkboxes t)) (title-checkboxes t))))
  ;; the headings, or a row of them for screen readers alone
  (unless (model-headings? m)
    (define tr (add-tag! table "tr"))
    (for ([t (in-list (model-titles m))])
      (define th (add-tag! tr "th"))
      (set-attr! th "scope" "col") (add-style! th "padding: 0; border: 0; height: 0; line-height: 0")
      (define s (add-tag! th "span"))
      (set-attr! s "class" "sr-only") (add-style! s sr-only-style) (add-text! s (plain-text t))))
  (define htr (and (model-headings? m) (add-tag! table "tr")))
  (when (and htr active?) (set-attr! htr "fhir" "generated-heirarchy") (set-attr! htr "data-fhir" "generated-heirarchy"))
  (when htr
    (if (model-no-css? m)
        (add-style! htr (format "border: ~apx #F0F0F0 solid; font-size: 11px; font-family: verdana; vertical-align: top" (if border? 2 1)))
        (add-classes! htr (if border? "xhtRowBorder2" "xhtRowBorder1"))))
  (define last-th
    (for/last ([t (in-list (if htr (model-titles m) '()))])
      (define th (render-cell! htr t "th" #f #f #f #f (title-anchor t) "white" 0 image-path m #t (and active? (title-filter? t)) (title-checkboxes t) #f border?))
      (set-attr! th "scope" "col")
      (unless (zero? (title-width t)) (add-style! th (format "width: ~apx" (title-width t))))
      th))
  (when (and last-th (model-doco-ref m))
    (define span (add-tag! last-th "span"))
    (add-style! span "float: right")
    (define a (add-tag! span "a"))
    (set-attr! a "title" "Legend for this format") (set-attr! a "href" (model-doco-ref m))
    (when (model-xhtml? m) (set-attr! a "no-external" "true") (set-attr! a "data-no-external" "true"))
    (define img (add-tag! a "img"))
    (set-attr! img "alt" "doco") (add-style! img "background-color: inherit") (set-attr! img "src" (model-doco-img m))
    (when active? (set-attr! img "data-fhir-table-init" "true")))
  ;; the rows
  (define counter (box -1))
  (for ([r (in-list (model-rows m))])
    (render-row! table r '() image-path counter m '() border?))
  ;; the legend
  (when (model-doco-ref m)
    (define tr (add-tag! table "tr"))
    (when active? (set-attr! tr "fhir" "generated-heirarchy") (set-attr! tr "data-fhir" "generated-heirarchy"))
    (define tc (add-tag! tr "td"))
    (set-attr! tc "class" "hierarchy")
    (set-attr! tc "colspan" (number->string (length (model-titles m))))
    (add-tag! tc "br")
    (define a (add-tag! tc "a"))
    (set-attr! a "title" (phrase "SD_LEGEND")) (set-attr! a "href" (model-doco-ref m))
    (define img (add-tag! a "img"))
    (set-attr! img "alt" "doco") (add-style! img "background-color: inherit") (set-attr! img "src" (model-doco-img m))
    (add-text! a (string-append " " (phrase "SD_DOCO"))))
  (when (and checkboxes active?)
    (set-attr! table "data-fhir-ht-table" (model-id m))
    (set-attr! table "data-fhir-ht-filters" (string-join (sort (map cdr checkboxes) string<?) " ")))
  (define ct (and active? (column-toggles m)))
  (if (and ct (pair? (cdr ct)))
      (el "div" '() (list (toggle-fieldset m ct) (freeze table)))
      (freeze table)))

;; generate-attribute : Model -> el   generateAttributeTable: the first row's children as a flat
;; table, no headings, no tree, no row ids — what a class table holds
(define (generate-attribute m #:image-path [image-path ""] #:border? [border? #f])
  (identify! m)
  (define table (new-node "table"))
  (set-attr! table "border" (if border? "1" "0")) (set-attr! table "cellspacing" "0") (set-attr! table "cellpadding" "0")
  (define counter (box -1))
  (for ([r (in-list (if (null? (model-rows m)) '() (row-sub-rows (car (model-rows m)))))])
    (set-box! counter (add1 (unbox counter)))
    (define tr (add-tag! table "tr"))
    (define-values (color color-class use-color?)
      (cond [(row-color r) (values (row-color r) "xhtRowEven" #t)]
            [(and (model-alternating? m) (odd? (unbox counter))) (values background-alt-color "xhtRowOdd" #f)]
            [else (values "white" "xhtRowEven" #f)]))
    (add-classes! tr (if border? "xhtRowBorder1" "xhtRowBorder0") color-class (and (row-top-line-silver? r) "xhtRowTopSilver ")
                  (and (row-transparent? r) "xhtRowGreyedOut"))
    (when use-color? (add-style! tr (string-append "background-color: " color)))
    (for ([c (in-list (row-cells r))] [i (in-naturals)])
      (define first? (zero? i))
      (render-cell! tr c "td" (and first? (row-icon r)) (and first? (row-hint r)) #f
                    (pair? (row-sub-rows r)) (and first? (row-anchor r)) color (row-line-color r)
                    image-path m first? #f #f #f border? (row-top-line-silver? r)))
    (add-child! table (txt "\r\n")))
  (freeze table))

;; toggle-fieldset : Model (cons string (listof (cons string string))) -> el   addColumnToggles: a
;; checkbox a column above the table, every one checked
(define (toggle-fieldset m ct)
  (define fs (new-node "fieldset"))
  (set-attr! fs "id" (string-append "ct" (model-id m)))
  (set-attr! fs "data-fhir-ht-col-toggles" "true")
  (add-style! fs "border: none; padding: 0; margin: 0 0 4px 0; font-size: 11px; font-family: verdana")
  (define lg (add-tag! fs "legend"))
  (add-style! lg "float: left; padding: 0 6px 0 0; font-weight: bold")
  (add-text! lg (or (car ct) (phrase "GENERAL_SHOW")))
  (for ([k (in-list (cdr ct))])
    (define lbl (add-tag! fs "label"))
    (add-style! lbl "margin-right: 12px; white-space: nowrap")
    (define input (add-tag! lbl "input"))
    (set-attr! input "type" "checkbox") (set-attr! input "checked" "checked")
    (set-attr! input "data-col-toggle" (car k)) (set-attr! input "data-fhir-action" "ht-col-toggle")
    (add-text! lbl (string-append " " (cdr k))))
  (freeze fs))

;; identify! : Model -> void   checkModel: each row's id is its place (a letter each level when a
;; level has 26 rows or fewer, else its number and a dot)
(define (identify! m)
  (let loop ([rows (model-rows m)] [path ""])
    (define total (length rows))
    (for ([r (in-list rows)] [i (in-naturals)])
      (define id (if (<= total 26) (string (integer->char (+ 97 i))) (format "~a." i)))
      (set-row-id! r (prefix-anchor m (string-append path id)))
      (loop (row-sub-rows r) (string-append path id)))))

;; prefix-anchor : Model string -> string   the generator's prefixAnchor
(define (prefix-anchor m a) (if (non-blank? (model-prefix m)) (string-append (model-prefix m) "-" a) a))

;; render-row! : Node Row (listof int) string (boxof int) Model (listof string) -> void
(define (render-row! table r indents image-path counter m path [border? #f])
  (set-box! counter (add1 (unbox counter)))
  (define active? (model-active? m))
  (define tr (add-tag! table "tr"))
  (when active? (set-attr! tr "fhir" "generated-heirarchy") (set-attr! tr "data-fhir" "generated-heirarchy"))
  (define-values (color color-class use-color?)
    (cond [(row-color r) (values (row-color r) "xhtRowEven" #t)]
          [(and (model-alternating? m) (odd? (unbox counter))) (values background-alt-color "xhtRowOdd" #f)]
          [else (values "white" "xhtRowEven" #f)]))
  (cond
    [(model-no-css? m)
     (add-style! tr (format "border: ~apx #F0F0F0 solid; padding:0px; vertical-align: top; background-color: ~a~a"
                            (if border? 1 0) color (if (row-top-line-silver? r) "; border-top: 1px solid silver" "")))]
    [else
     (add-classes! tr (if border? "xhtRowBorder1" "xhtRowBorder0") color-class (and (row-top-line-silver? r) "xhtRowTopSilver ")
                   (and (row-transparent? r) "xhtRowGreyedOut"))
     (when use-color? (add-style! tr (string-append "background-color: " color)))])
  (when active? (set-attr! tr "id" (row-id r)))
  (define sr-prefix (and (pair? path) (model-separator m) (let ([sep (model-separator m)]) (string-append (string-join path sep) sep))))
  (for ([c (in-list (row-cells r))] [i (in-naturals)])
    (define first? (zero? i))
    (define tc (render-cell! tr c "td" (and first? (row-icon r)) (and first? (row-hint r)) (and first? indents)
                             (pair? (row-sub-rows r)) (and first? (row-anchor r)) color (row-line-color r)
                             image-path m first? #f #f (and first? sr-prefix) border? (row-top-line-silver? r)))
    (when (and first? active?) (set-attr! tc "role" "rowheader")))
  (add-child! table (txt "\r\n"))
  (define name (if (null? (row-cells r)) "" (plain-text (car (row-cells r)))))
  (define child-path (if (string=? name "") path (append path (list name))))
  (define subs (row-sub-rows r))
  (for ([s (in-list subs)] [i (in-naturals)])
    (render-row! table s
                 (append indents (list (if (= i (sub1 (length subs))) (* 2 (row-line-color r)) (add1 (* 2 (row-line-color r))))))
                 image-path counter m child-path border?)))

;; plain-text : Cell -> string   its pieces' text but the symbols', trimmed
(define (plain-text c)
  (string-trim (apply string-append (for/list ([p (in-list (cell-pieces c))] #:when (and (piece-text p) (not (piece-symbol? p))))
                                      (piece-text p)))))

;; render-cell! : … -> Node   renderCell
(define (render-cell! tr c name icon hint indents has-children? anchor color line-color image-path m
                      suppress-externals? filter? checkboxes sr-prefix [border? #f] [top-silver? #f])
  (define tc (add-tag! tr name))
  (set-attr! tc "class" "hierarchy")
  (when (> (cell-span c) 1) (set-attr! tc "colspan" (number->string (cell-span c))))
  (for ([kv (in-list (sort (cell-attrs c) string<? #:key car))]) (set-attr! tc (car kv) (cdr kv)))
  (when (cell-id c) (set-attr! tc "id" (cell-id c)))
  (define treelines? (model-treelines? m))
  ;; srcFor: with no tree lines, every tree image is a blank (or the open and closed marks)
  (define (src-for f)
    (cond [(or treelines? (not (string-prefix? f "tbl"))) f]
          [(string-contains? f "-open") "tbl-open.png"]
          [(string-contains? f "-closed") "tbl-closed.png"]
          [else "tbl_blank.png"]))
  (define (img! where src)
    (define i (add-tag! where "img"))
    (set-attr! i "src" (or (and (model-inline? m) (inline-src (src-for src))) (string-append image-path (src-for src))))
    (add-style! i "background-color: inherit")
    (set-attr! i "class" "hierarchy") (set-attr! i "alt" "")
    i)
  (define line-class (and top-silver? "xhtRowTopSilver"))
  ;; an inner table holds the cell's content when it spans lines: the tree images in one cell,
  ;; the rest in the next
  (define itr (and (cell-inner-table? c)
                   (let ([t (add-tag! tc "table")]) (set-attr! t "class" "none presentation") (add-tag! t "tr"))))
  (define itc (if itr (add-tag! itr "td") tc))
  ;; with no CSS classes, the cell's look (its classes' styles) is written with its other styles
  (define no-css? (model-no-css? m))
  (define (looks nowrap?)
    (if no-css?
        (list (string-append "background-color: " color) (format "border: ~apx #F0F0F0 solid" (if border? 1 0))
              "padding: 0px 4px 0px 4px" "text-align : var(--ig-left,left)" "vertical-align: top"
              (and nowrap? "white-space: nowrap"))
        '()))
  (define (styles . ss) (string-join (sort (filter values ss) string<?) "; "))
  (cond
    [indents
     (img! itc "tbl_spacer.png")
     (unless no-css? (add-classes! tc (if border? "xhtCellBorder1" "xhtCellBorder0") "xhtCellNoWrap" line-class (and (cell-left-line? c) "xhtCellLeftLine")))
     (add-style! tc (apply styles (and treelines? (string-append "background-image: url(" image-path (background-src m indents has-children? line-color) ")"))
                           (and (cell-min-width c) (string-append "min-width: " (cell-min-width c)))
                           (looks #t)))
     (for ([i (in-list (if (null? indents) '() (drop-right indents 1)))])
       (img! itc (cond [(memv i (list new-regular new-slicer new-slice)) "tbl_blank.png"]
                       [(= i continue-regular) "tbl_vline.png"]
                       [(= i continue-slicer) "tbl_vline_slicer.png"]
                       [else "tbl_vline_slice.png"])))
     (unless (null? indents)
       (define sfx (if (and (model-active? m) has-children?) "-open" ""))
       (define last-indent (last indents))
       (define im (img! itc (string-append
                            (cond [(= last-indent new-regular) "tbl_vjoin_end"]
                                  [(= last-indent new-slicer) "tbl_vjoin_end_slicer"]
                                  [(= last-indent new-slice) "tbl_vjoin_end_slice"]
                                  [(= last-indent continue-regular) "tbl_vjoin"]
                                  [(= last-indent continue-slicer) "tbl_vjoin_slicer"]
                                  [else "tbl_vjoin_slice"])
                            sfx ".png")))
       (when (and has-children? (model-active? m)) (set-attr! im "data-fhir-action" "ht-row")))]
    [else
     (unless no-css? (add-classes! tc (if border? "xhtCellBorder1" "xhtCellBorder0") line-class (and (cell-left-line? c) "xhtCellLeftLine")))
     (add-style! tc (apply styles (and (cell-min-width c) (string-append "min-width: " (cell-min-width c))) (looks #f)))])
  (let ([outer tc] [tc (if itr (add-tag! itr "td") tc)])
  (when (non-blank? icon)
    (define i (add-tag! tc "img"))
    (set-attr! i "alt" "") (set-attr! i "src" (or (and (model-inline? m) (inline-src icon)) (string-append image-path icon)))
    (set-attr! i "class" "hierarchy")
    (add-style! i (string-append "background-color: " color "; background-color: inherit"))
    (when hint (set-attr! i "title" hint))
    (add-text! tc " "))
  (when sr-prefix
    (define s (add-tag! tc "span"))
    (set-attr! s "class" "sr-only") (add-style! s sr-only-style) (add-text! s sr-prefix))
  (for ([p (in-list (cell-pieces c))])
    (render-piece! tc p (and suppress-externals? (model-xhtml? m)) (model-prefix m)))
  (when (non-blank? anchor)
    (define a (add-tag! outer "a"))
    (set-attr! a "name" (nm-tokenize anchor)) (add-text! a " "))
  (when filter?
    (for ([_ 4]) (add-text! tc "\u00A0"))
    (define mid (model-id m))
    (define span (add-tag! tc "span"))
    (add-style! span "font-weight: normal")
    (add-text! span "Filter: ")
    (define input (add-tag! span "input"))
    (set-attr! input "name" "filter") (set-attr! input "type" "text") (set-attr! input "size" "10")
    (add-style! input "border: 1px #F0F0F0 solid; background-color: rgb(254, 254, 231);")
    (set-attr! input "aria-label" "Filter")
    (set-attr! input "data-fhir-action" "ht-filter") (set-attr! input "data-fhir-table" mid)
    (when (pair? checkboxes)
      (add-text! span " ")
      (define btn (add-tag! span "button"))
      (set-attr! btn "type" "button") (set-attr! btn "aria-label" "Filters") (set-attr! btn "title" "Filters")
      (set-attr! btn "aria-controls" (string-append "pp" mid))
      (add-style! btn "background: none; border: 0; padding: 0; margin: 0; cursor: pointer")
      (set-attr! btn "data-fhir-action" "ht-filter-panel") (set-attr! btn "data-fhir-table" mid)
      (define bi (add-tag! btn "img"))
      (set-attr! bi "src" "tree-filter.png") (set-attr! bi "alt" "")
      (define panel (add-tag! span "div"))
      (set-attr! panel "id" (string-append "pp" mid))
      (add-style! panel "display: none; position: fixed; opacity : 1.0; background-color: rgb(254, 254, 231); border: 1px solid #ccc; padding: 10px; boxShadow: 0 2px 5px rgba(0,0,0,0.2); zIndex: 1000; borderRadius: 4px")
      (for ([kv (in-list (sort checkboxes string<? #:key car))])
        (define lbl (add-tag! panel "label"))
        (add-text! lbl (car kv)) (add-text! lbl " ")
        (define in (add-tag! lbl "input"))
        (set-attr! in "name" (cdr kv)) (set-attr! in "type" "checkbox") (set-attr! in "size" "1")
        (set-attr! in "id" (string-append "cb" mid "-" (cdr kv))) (set-attr! in "checked" "true")
        (set-attr! in "aria-label" (cdr kv))
        (for ([kv2 (list (cons "data-fhir-action" "ht-filter-desc") (cons "data-fhir-table" mid) (cons "data-fhir-value" (cdr kv)))])
          (set-attr! in (car kv2) (cdr kv2)))
        (add-tag! panel "br")))))
  tc)

;; render-piece! : Node Piece boolean -> void
(define (render-piece! tc p suppress-externals? [prefix #f])
  (cond
    [(non-blank? (piece-tag p))
     (define t (add-tag! tc (piece-tag p)))
     (apply-piece-attributes! t p) (when (piece-style p) (add-style! t (piece-style p)))
     (for ([c (in-list (piece-children p))]) (add-child! t c))]
    [(non-blank? (piece-ref p))
     (define a (add-tag! tc "a"))
     (when (piece-style p) (add-style! a (piece-style p)))
     (apply-piece-attributes! a p)
     (set-attr! a "href" (local-href prefix (piece-ref p)))
     (when suppress-externals? (set-attr! a "no-external" "true") (set-attr! a "data-no-external" "true"))
     (when (and (non-blank? (piece-hint p)) (piece-symbol? p)) (set-attr! a "aria-label" (piece-hint p)))
     (if (piece-text p) (add-text! a (piece-text p)) (for ([c (in-list (piece-children p))]) (add-child! a c)))
     (when (piece-tag-img p) (add-text! a " ") (let ([i (add-tag! a "img")]) (set-attr! i "src" (piece-tag-img p)) (set-attr! i "alt" "")))
     (when (and (piece-text p) (pair? (piece-children p))) (for ([c (in-list (piece-children p))]) (add-child! tc c)))]
    [else
     (cond
       [(or (non-blank? (piece-hint p)) (pair? (piece-attrs p)))
        (define s (add-tag! tc "span"))
        (when (piece-style p) (add-style! s (piece-style p)))
        (apply-piece-attributes! s p)
        (add-text! s (or (piece-text p) ""))
        (when (and (piece-symbol? p) (non-blank? (piece-hint p)))
          (set-attr! s "aria-hidden" "true")
          (define sr (add-tag! tc "span"))
          (set-attr! sr "class" "sr-only") (add-style! sr sr-only-style)
          (add-text! sr (string-append " " (piece-hint p) (if (string-suffix? (piece-hint p) ".") " " ". "))))]
       [(or (piece-style p) (pair? (piece-classes p)))
        (define s (add-tag! tc "span"))
        (when (piece-style p) (add-style! s (piece-style p)))
        (apply-piece-attributes! s p)
        (add-text! s (or (piece-text p) ""))]
       [(piece-text p) (add-text! tc (piece-text p))])
     (for ([c (in-list (piece-children p))]) (add-child! tc c))
     (when (piece-tag-img p) (add-text! tc " ") (let ([i (add-tag! tc "img")]) (set-attr! i "src" (piece-tag-img p)) (set-attr! i "alt" "")))]))

;; local-href : string|#f string -> string   a link to an anchor of this table carries its prefix
(define (local-href prefix ref)
  (if (and (non-blank? prefix) (string-prefix? ref "#")) (string-append "#" prefix "-" (substring ref 1)) ref))

;; apply-piece-attributes! : Node Piece -> void   classes (the named styles in a HashSet's order,
;; then those the attributes give), the other attributes, the hint as the title
(define (apply-piece-attributes! n p)
  (define classes
    (remove-duplicates
     (append (java-hash-order (piece-classes p))
             (append* (for/list ([kv (in-list (piece-attrs p))] #:when (equal? (car kv) "class")) (string-split (cdr kv)))))))
  (for ([kv (in-list (piece-attrs p))] #:unless (equal? (car kv) "class")) (set-attr! n (car kv) (cdr kv)))
  (unless (null? classes) (set-attr! n "class" (string-join classes " ")))
  (when (non-blank? (piece-hint p)) (set-attr! n "title" (piece-hint p))))

(define (nm-tokenize a) (string-replace (string-replace a "[" "_") "]" "_"))

;; current-tree-images : (parameter (hash (listof int) -> string) | #f)   how an inline table's tree
;; images are kept. #f (a build's): each row has the image its indents, children and colour make,
;; so a table is the same whatever was drawn before it. A table (a comparison's): the IG
;; Publisher's way — its generator keeps the images made inline by a row's indents ALONE and for
;; the whole run (its static `files`, keyed "indents:…"), so the first row drawn with an indent
;; list fixes the image of every later row with that list, whatever its children and colour, in
;; that table and in every table after it. An official run's bytes are reproduced only with one
;; table kept over the resources in the run's order.
(define current-tree-images (make-parameter #f))

;; the images made for rows, by everything an image depends on
(define row-images (make-hash))

;; background-src : Model (listof int) boolean int -> string   checkExists: the tree lines' image of a
;; row, named, or made inline
(define (background-src m indents has-children? line-color)
  (define (inline) (let ([made (tree-background indents has-children? line-color)]) (and made (data-uri made))))
  (cond
    [(not (model-inline? m)) (background-name indents has-children? line-color)]
    [(current-tree-images)
     => (lambda (kept)
          (or (hash-ref kept indents #f)
              (let ([u (inline)])
                (if u
                    (begin (hash-set! kept indents u) u)
                    (background-name indents has-children? line-color)))))]
    [else
     (hash-ref! row-images (list indents has-children? line-color)
                (lambda () (or (inline) (background-name indents has-children? line-color))))]))

;; current-named-backgrounds : (parameter (box (listof string)) | #f)   where the names of the tree
;; images a table names (rather than holds inline) are put as it is drawn: the IG Publisher draws
;; each such image as a file beside the page (HierarchicalTableGenerator.checkExists)
(define current-named-backgrounds (make-parameter #f))

;; background-name : (listof int) boolean int -> string   the tree lines' image of a row
(define (background-name indents has-children? line-color)
  (define name (string-append "tbl_bck" (apply string-append (map number->string indents))
                              (number->string (+ (* 2 line-color) (if has-children? 1 0))) ".png"))
  (define named (current-named-backgrounds))
  (when named (set-box! named (cons name (unbox named))))
  name)

(module+ test
  (require rackunit)
  (define m (normal-table "X" "http://hl7.org/fhir/R4/"))
  ;; an inline table's tree images: a build's are each row's own; a comparison's table keeps the
  ;; first image drawn for an indent list, as the IG Publisher's run does
  (let ([inline (normal-table "Y" "http://hl7.org/fhir/R4/")])
    (set-model-inline! inline)
    (define with (background-src inline '(0) #t 0))
    (define without (background-src inline '(0) #f 0))
    (check-false (equal? with without))
    (check-equal? (background-src inline '(0) #t 0) with)
    (parameterize ([current-tree-images (make-hash)])
      (check-equal? (background-src inline '(0) #t 0) with)
      (check-equal? (background-src inline '(0) #f 0) with))
    (parameterize ([current-tree-images (make-hash)])
      (check-equal? (background-src inline '(0) #f 0) without)
      (check-equal? (background-src inline '(0) #t 0) without)))
  (define r (make-row))
  (set-row-icon! r "icon_resource.png") (set-row-hint! r "Resource") (set-row-anchor! r "Flag")
  (row-add-cell! r (make-cell (make-piece #:ref "x.html#Flag" #:text "Flag")))
  (for ([_ 4]) (row-add-cell! r (make-cell)))
  (set-model-rows! m (list r))
  (define html (compose-xhtml (generate m)))
  (check-true (string-prefix? html "<table border=\"0\" fhir=\"generated-heirarchy\" cellpadding=\"0\" cellspacing=\"0\" data-fhir-ht-filters=\"binding constraint obligation\" id=\"X\""))
  (check-regexp-match #rx"<tr fhir=\"generated-heirarchy\" id=\"a\" class=\"xhtRowBorder0 xhtRowEven\" data-fhir=\"generated-heirarchy\">" html)
  (check-equal? (java-hash-order '("xhtPieceItalic" "xhtPieceDeEmphasized")) (java-hash-order '("xhtPieceDeEmphasized" "xhtPieceItalic"))))
