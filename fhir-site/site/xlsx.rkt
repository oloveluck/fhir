#lang racket/base
;;; xlsx.rkt — a workbook written as the spreadsheets the IG Publisher writes beside its pages
;;; (Apache POI's XSSFWorkbook, as the publisher's SpreadsheetGenerator drives it): Office Open XML,
;;; every cell a string kept once in the shared strings table, two cell styles (a bold header on a
;;; light blue fill, a body; both bordered in grey, top-aligned, wrapping), Calibri 11.
;;;
;;; What is written as POI writes it: the parts and their order in the archive, the content types
;;; and relationships, the workbook's sheets and the filter's defined name, the styles (with the two
;;; differential formats when a sheet holds conditional formatting), each sheet's dimension, view,
;;; frozen pane, columns, rows, cells, auto-filter and conditional formatting, the shared strings
;;; (in the order the cells are written, each once, `xml:space="preserve"` where the text begins or
;;; ends with white space as Java tells it, a carriage return as `&#13;`).
;;;
;;; What is not: a column POI sizes to its contents (`autoSizeColumn`) measures the text with
;;; java.awt in the font the JVM finds for "Calibri", which differs from machine to machine; here it
;;; is measured with Calibri's own advance widths (calibri-widths.rktd), the way POI measures:
;;; each line of a cell with a "0" after it, in units of the width of "0", the widest line of the
;;; column's cells; so the widths are close to the publisher's and not equal to them.
;;;
;;; Data:
;;;   A Workbook is a (listof Sheet); the first is the one selected.
;;;   A Sheet is (sheet name rows columns view autofilter):
;;;     rows     (listof Row)
;;;     columns  (listof ColumnOp), applied in order, as the publisher calls POI:
;;;              (list 'auto i)         autoSizeColumn: the widest of the column's cells
;;;              (list 'width i chars)  setColumnWidth(i, columnPixels(chars))
;;;              (list 'hide i)         setColumnHidden(i, true)
;;;     view     #f | (list columns rows) — createFreezePane(columns, rows), the first cell below
;;;              the header active
;;;     autofilter #f | AutoFilter
;;;   A Row is (row style cells hidden?): style 'header | 'body; cells (listof (or/c string #f)) from
;;;   column A (#f a cell with no value).
;;;   An AutoFilter is (autofilter ref columns cf-ref rules): the auto-filter's range, its filter
;;;   columns ((cons column-index 'not-space) — a custom filter "not equal to a space" — or
;;;   (cons column-index 'blank)), the conditional formatting's range and its rules
;;;   ((cons formula dxf-index): dxf 0 a grey fill, 1 grey italic text).

(require racket/contract racket/list racket/string racket/runtime-path racket/promise
         (only-in fhir/site/package zip-bytes))

(provide (struct-out sheet) (struct-out row) (struct-out autofilter)
         (contract-out
          [workbook-bytes (-> (listof sheet?) #:created exact-nonnegative-integer? bytes?)]
          [column-name (-> exact-nonnegative-integer? string?)]
          [columns-xml (-> sheet? (listof (list/c exact-nonnegative-integer? exact-nonnegative-integer? boolean? boolean?)))]
          [text-width (-> string? boolean? real?)]))

(struct sheet (name rows columns view autofilter) #:transparent)
(struct row (style cells hidden?) #:transparent)
(struct autofilter (ref columns cf-ref rules) #:transparent)

;; ---- measuring text (SheetUtil.getCellWidth) ------------------------------------------------

;; A Widths is a (vectorof (vector first count regular bold)) by first code point.
(define-runtime-path widths-file "calibri-widths.rktd")
(define widths (delay (list->vector (map list->vector (call-with-input-file widths-file read)))))

(define zero-width 1038)   ; "0" in 1/2048 em, regular (the font of every cell but a header)

;; advance : char boolean -> natural   a character's advance in 1/2048 em: from the table, else 0
;; for a mark or a format character, a full em for a wide (East Asian) character, the width of "0"
(define table-end #x3000)   ; below this, a character's advances are looked up in two vectors
(define tables
  (delay
    (define ws (force widths))
    (define regular (make-vector table-end #f))
    (define bold (make-vector table-end #f))
    (for ([r (in-vector ws)])
      (for ([cp (in-range (vector-ref r 0) (min table-end (+ (vector-ref r 0) (vector-ref r 1))))])
        (vector-set! regular cp (vector-ref r 2))
        (vector-set! bold cp (vector-ref r 3))))
    (cons regular bold)))

(define (advance ch bold?)
  (define cp (char->integer ch))
  (define known
    (if (< cp table-end)
        (vector-ref (let ([t (force tables)]) (if bold? (cdr t) (car t))) cp)
        (looked-up cp bold?)))
  (or known
      (cond [(memq (char-general-category ch) '(mn me cf)) 0]
            [(wide? cp) 2048]
            [else zero-width])))

;; looked-up : natural boolean -> natural|#f   the table's advance by a search of its runs
(define (looked-up cp bold?)
  (define ws (force widths))
  (let loop ([lo 0] [hi (vector-length ws)])
    (and (< lo hi)
         (let* ([mid (quotient (+ lo hi) 2)] [r (vector-ref ws mid)] [first (vector-ref r 0)])
           (cond [(< cp first) (loop lo mid)]
                 [(>= cp (+ first (vector-ref r 1))) (loop (add1 mid) hi)]
                 [else (vector-ref r (if bold? 3 2))])))))

(define (wide? cp)
  (or (<= #x1100 cp #x115F) (<= #x2E80 cp #xA4CF) (<= #xAC00 cp #xD7A3) (<= #xF900 cp #xFAFF)
      (<= #xFE30 cp #xFE4F) (<= #xFF00 cp #xFF60) (<= #xFFE0 cp #xFFE6) (<= #x20000 cp #x3FFFD)))

;; text-width : string boolean -> real   a cell's width in widths of "0": its widest line with a
;; "0" after it (Java's split on "\n", which drops empty lines at the end: so an empty line counts
;; only as wide as "0", which every line is at least)
(define (text-width s bold?)
  (define zero (advance #\0 bold?))
  (define widest
    (for/fold ([widest 0] [line 0] #:result (max widest line)) ([ch (in-string s)])
      (if (char=? ch #\newline)
          (values (max widest line) 0)
          (values widest (+ line (advance ch bold?))))))
  (/ (+ widest zero) zero-width))

;; ---- columns --------------------------------------------------------------------------------

;; columns-xml : Sheet -> (listof (list index width/256 best-fit? hidden?))   the columns as POI
;; holds them after the sheet's operations, by index
(define (columns-xml s)
  (define cols (make-hasheqv))   ; index -> (vector width best-fit? hidden?)
  (define (col i) (hash-ref! cols i (lambda () (vector #f #f #f))))
  (for ([op (in-list (sheet-columns s))])
    (case (car op)
      [(auto)
       (define i (cadr op))
       (define w (for*/fold ([w -1]) ([r (in-list (sheet-rows s))]
                                      [c (in-value (and (< i (length (row-cells r))) (list-ref (row-cells r) i)))]
                                      #:when (string? c))
                   (max w (text-width c (eq? (row-style r) 'header)))))
       (when (>= w 0)
         (define v (col i))
         (vector-set! v 0 (min (* 255 256) (exact-round (* w 256))))
         (vector-set! v 1 #t))]
      [(width) (vector-set! (col (cadr op)) 0 (exact-floor (+ (* (caddr op) 256) 180)))]
      [(hide) (vector-set! (col (cadr op)) 2 #t)]))
  (for/list ([i (in-list (sort (hash-keys cols) <))])
    (define v (hash-ref cols i))
    (list i (or (vector-ref v 0) (* 8 256)) (vector-ref v 1) (vector-ref v 2))))

(define (exact-round x) (inexact->exact (floor (+ x 1/2))))
(define (exact-floor x) (inexact->exact (floor x)))

;; ---- XML --------------------------------------------------------------------------------------

(define head "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
(define head-standalone "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>")
(define main-ns "http://schemas.openxmlformats.org/spreadsheetml/2006/main")
(define rel-ns "http://schemas.openxmlformats.org/officeDocument/2006/relationships")

;; escaped : string -> string   text as XMLBeans writes it: `<` and `&` escaped, a carriage return
;; as a character reference, `>` only after `]]`
(define (escaped s)
  (let* ([s (string-replace s "&" "&amp;")]
         [s (string-replace s "<" "&lt;")]
         [s (string-replace s "]]>" "]]&gt;")]
         [s (string-replace s "\r" "&#13;")])
    s))
(define (attr s) (string-replace (string-replace (escaped s) "\"" "&quot;") "\n" "&#10;"))

;; utf-encoded : string -> string   XSSFRichTextString.utfEncode: a control character other than tab,
;; line feed and carriage return as `_xHHHH_`, and a text that would read as one escaped first
(define (utf-encoded s)
  (if (for/and ([ch (in-string s)]) (let ([n (char->integer ch)]) (or (>= n 32) (memv n '(9 10 13)))))
      (regexp-replace* #rx"_x([0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])_" s "_x005F_x\\1_")
      (apply string-append
             (for/list ([ch (in-string (regexp-replace* #rx"_x([0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f])_" s "_x005F_x\\1_"))])
               (define n (char->integer ch))
               (if (or (>= n 32) (memv n '(9 10 13))) (string ch)
                   (format "_x~a_" (string-upcase (pad (number->string n 16) 4))))))))
(define (pad s w) (string-append (make-string (max 0 (- w (string-length s))) #\0) s))

;; java-space? : char -> boolean   Character.isWhitespace
(define (java-space? ch)
  (define n (char->integer ch))
  (or (<= 9 n 13) (<= 28 n 31)
      (and (memq (char-general-category ch) '(zs zl zp)) (not (memv n '(#xA0 #x2007 #x202F))))))

(define (preserve? s)
  (and (> (string-length s) 0)
       (or (java-space? (string-ref s 0)) (java-space? (string-ref s (sub1 (string-length s)))))))

;; column-name : natural -> string   0 -> "A", 26 -> "AA"
(define (column-name i)
  (let loop ([i (add1 i)] [acc '()])
    (if (zero? i) (list->string acc)
        (let ([q (quotient (sub1 i) 26)] [r (remainder (sub1 i) 26)])
          (loop q (cons (integer->char (+ 65 r)) acc))))))

;; column-name/cached : natural -> string   the same, the first columns' names made once
(define column-names (for/vector ([i (in-range 64)]) (column-name i)))
(define (column-name/cached i) (if (< i 64) (vector-ref column-names i) (column-name i)))

;; java-double : real -> string   a width as Java's Double.toString writes it (they are 1/256s)
(define (java-double x)
  (define s (number->string (exact->inexact x)))
  (if (regexp-match? #rx"[.]" s) s (string-append s ".0")))

;; ---- the parts --------------------------------------------------------------------------------

(define (content-types n)
  (string-append
   head-standalone
   "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
   "<Default ContentType=\"application/vnd.openxmlformats-package.relationships+xml\" Extension=\"rels\"/>"
   "<Default ContentType=\"application/xml\" Extension=\"xml\"/>"
   "<Override ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\" PartName=\"/docProps/app.xml\"/>"
   "<Override ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\" PartName=\"/docProps/core.xml\"/>"
   "<Override ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\" PartName=\"/xl/sharedStrings.xml\"/>"
   "<Override ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\" PartName=\"/xl/styles.xml\"/>"
   "<Override ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\" PartName=\"/xl/workbook.xml\"/>"
   (apply string-append
          (for/list ([i (in-range 1 (add1 n))])
            (format "<Override ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\" PartName=\"/xl/worksheets/sheet~a.xml\"/>" i)))
   "</Types>"))

(define rels
  (string-append
   head-standalone
   "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
   "<Relationship Id=\"rId1\" Target=\"xl/workbook.xml\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\"/>"
   "<Relationship Id=\"rId2\" Target=\"docProps/app.xml\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties\"/>"
   "<Relationship Id=\"rId3\" Target=\"docProps/core.xml\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\"/>"
   "</Relationships>"))

(define app
  (string-append head "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>Apache POI</Application></Properties>"))

(define (core created)
  (define d (seconds->date created #f))
  (define (p2 n) (pad (number->string n) 2))
  (string-append
   head-standalone
   "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
   (format "<dcterms:created xsi:type=\"dcterms:W3CDTF\">~a-~a-~aT~a:~a:~aZ</dcterms:created>"
           (date-year d) (p2 (date-month d)) (p2 (date-day d)) (p2 (date-hour d)) (p2 (date-minute d)) (p2 (date-second d)))
   "<dc:creator>Apache POI</dc:creator></cp:coreProperties>"))

(define (workbook-rels n)
  (string-append
   head-standalone
   "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
   "<Relationship Id=\"rId1\" Target=\"sharedStrings.xml\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\"/>"
   "<Relationship Id=\"rId2\" Target=\"styles.xml\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\"/>"
   (apply string-append
          (for/list ([i (in-range 1 (add1 n))])
            (format "<Relationship Id=\"rId~a\" Target=\"worksheets/sheet~a.xml\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\"/>"
                    (+ i 2) i)))
   "</Relationships>"))

(define (quoted-sheet-name name)
  (if (regexp-match? #px"^[A-Za-z_][A-Za-z0-9_.]*$" name) name
      (string-append "'" (string-replace name "'" "''") "'")))

(define (workbook-xml sheets)
  (string-append
   head
   "<workbook xmlns=\"" main-ns "\" xmlns:r=\"" rel-ns "\"><workbookPr date1904=\"false\"/>"
   "<bookViews><workbookView activeTab=\"0\"/></bookViews><sheets>"
   (apply string-append
          (for/list ([s (in-list sheets)] [i (in-naturals 1)])
            (format "<sheet name=\"~a\" r:id=\"rId~a\" sheetId=\"~a\"/>" (attr (sheet-name s)) (+ i 2) i)))
   "</sheets>"
   (let ([names (for/list ([s (in-list sheets)] [i (in-naturals)] #:when (sheet-autofilter s))
                  (define ref (autofilter-ref (sheet-autofilter s)))
                  (define m (regexp-match #px"^([A-Z]+)([0-9]+):([A-Z]+)([0-9]+)$" ref))
                  (format "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"~a\" hidden=\"true\">~a!$~a$~a:$~a$~a</definedName>"
                          i (escaped (quoted-sheet-name (sheet-name s))) (cadr m) (caddr m) (cadddr m) (list-ref m 4)))])
     (if (null? names) "" (string-append "<definedNames>" (apply string-append names) "</definedNames>")))
   "</workbook>"))

(define styles-start
  (string-append
   head
   "<styleSheet xmlns=\"" main-ns "\"><numFmts count=\"0\"/>"
   "<fonts count=\"2\"><font><sz val=\"11.0\"/><color indexed=\"8\"/><name val=\"Calibri\"/><family val=\"2\"/><scheme val=\"minor\"/></font>"
   "<font><name val=\"Calibri\"/><sz val=\"11.0\"/><b val=\"true\"/></font></fonts>"
   "<fills count=\"4\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"darkGray\"/></fill>"
   "<fill><patternFill patternType=\"none\"><fgColor indexed=\"31\"/></patternFill></fill>"
   "<fill><patternFill patternType=\"solid\"><fgColor indexed=\"31\"/></patternFill></fill></fills>"
   ;; the borders POI makes on the way to the bordered style, one side at a time
   "<borders count=\"9\"><border><left/><right/><top/><bottom/><diagonal/></border>"
   "<border><right style=\"thin\"/></border>"
   "<border><right style=\"thin\"><color indexed=\"23\"/></right></border>"
   "<border><right style=\"thin\"><color indexed=\"23\"/></right><bottom style=\"thin\"/></border>"
   "<border><right style=\"thin\"><color indexed=\"23\"/></right><bottom style=\"thin\"><color indexed=\"23\"/></bottom></border>"
   "<border><left style=\"thin\"/><right style=\"thin\"><color indexed=\"23\"/></right><bottom style=\"thin\"><color indexed=\"23\"/></bottom></border>"
   "<border><left style=\"thin\"><color indexed=\"23\"/></left><right style=\"thin\"><color indexed=\"23\"/></right><bottom style=\"thin\"><color indexed=\"23\"/></bottom></border>"
   "<border><left style=\"thin\"><color indexed=\"23\"/></left><right style=\"thin\"><color indexed=\"23\"/></right><top style=\"thin\"/><bottom style=\"thin\"><color indexed=\"23\"/></bottom></border>"
   "<border><left style=\"thin\"><color indexed=\"23\"/></left><right style=\"thin\"><color indexed=\"23\"/></right><top style=\"thin\"><color indexed=\"23\"/></top><bottom style=\"thin\"><color indexed=\"23\"/></bottom></border></borders>"
   "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
   "<cellXfs count=\"3\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
   "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"3\" borderId=\"8\" xfId=\"0\" applyBorder=\"true\" applyFill=\"true\" applyAlignment=\"true\" applyFont=\"true\"><alignment vertical=\"top\" wrapText=\"true\"/></xf>"
   "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"8\" xfId=\"0\" applyBorder=\"true\" applyAlignment=\"true\"><alignment vertical=\"top\" wrapText=\"true\"/></xf></cellXfs>"))

(define (styles-xml dxfs?)
  (string-append
   styles-start
   (if dxfs?
       (string-append "<dxfs count=\"2\"><dxf><fill><patternFill patternType=\"solid\"><bgColor indexed=\"22\"/></patternFill></fill></dxf>"
                      "<dxf><font><color indexed=\"22\"/><i val=\"true\"/></font></dxf></dxfs>")
       "")
   "</styleSheet>"))

;; A Strings is a mutable table of text -> index, with its order and the number of string cells.
(struct strings (index [order #:mutable] [count #:mutable]))
(define (string-index! st s)
  (set-strings-count! st (add1 (strings-count st)))
  (hash-ref! (strings-index st) s
             (lambda () (let ([i (hash-count (strings-index st))])
                          (set-strings-order! st (cons s (strings-order st))) i))))

(define (shared-strings-xml st)
  (define out (open-output-string))
  (write-string head out)
  (fprintf out "<sst count=\"~a\" uniqueCount=\"~a\" xmlns=\"~a\">" (strings-count st) (hash-count (strings-index st)) main-ns)
  (for ([s (in-list (reverse (strings-order st)))])
    (write-string (if (preserve? s) "<si><t xml:space=\"preserve\">" "<si><t>") out)
    (write-text s out)
    (write-string "</t></si>" out))
  (write-string "</sst>" out)
  (get-output-string out))

;; write-text : string output-port -> void   (escaped (utf-encoded s)) written in one pass, the
;; common text (no control character, no `_x`) without making new strings
(define (write-text s out)
  (if (or (string-contains? s "_x")
          (for/or ([ch (in-string s)]) (let ([n (char->integer ch)]) (and (< n 32) (not (memv n '(9 10 13)))))))
      (write-string (escaped (utf-encoded s)) out)
      (let ([n (string-length s)])
        (let loop ([start 0] [i 0])
          (cond
            [(= i n) (write-string s out start n)]
            [else
             (define ch (string-ref s i))
             (define rep (case ch
                           [(#\&) "&amp;"]
                           [(#\<) "&lt;"]
                           [(#\return) "&#13;"]
                           [(#\>) (and (>= i 2) (char=? (string-ref s (- i 1)) #\]) (char=? (string-ref s (- i 2)) #\]) "&gt;")]
                           [else #f]))
             (cond [rep (write-string s out start i) (write-string rep out) (loop (add1 i) (add1 i))]
                   [else (loop start (add1 i))])])))))

(define (sheet-xml s selected? st)
  (define out (open-output-string))
  (define rows (sheet-rows s))
  (define width (for/fold ([w 0]) ([r (in-list rows)]) (max w (length (row-cells r)))))
  (write-string head out)
  (fprintf out "<worksheet xmlns=\"~a\">" main-ns)
  (fprintf out "<dimension ref=\"~a\"/>"
           (if (or (null? rows) (zero? width)) "A1"
               (format "A1:~a~a" (column-name (sub1 width)) (length rows))))
  (write-string "<sheetViews><sheetView workbookViewId=\"0\"" out)
  (when selected? (write-string " tabSelected=\"true\"" out))
  (match-view (sheet-view s) rows out)
  (write-string "</sheetViews><sheetFormatPr defaultRowHeight=\"15.0\"/>" out)
  (define cols (columns-xml s))
  (unless (null? cols)
    (write-string "<cols>" out)
    (for ([c (in-list cols)])
      (define-values (i w best hidden) (apply values c))
      (fprintf out "<col min=\"~a\" max=\"~a\" width=\"~a\" customWidth=\"true\"~a~a/>" (add1 i) (add1 i) (java-double (/ w 256))
               (if best " bestFit=\"true\"" "") (if hidden " hidden=\"true\"" "")))
    (write-string "</cols>" out))
  (write-string "<sheetData>" out)
  (for ([r (in-list rows)] [n (in-naturals 1)])
    (fprintf out "<row r=\"~a\"~a>" n (if (row-hidden? r) " hidden=\"true\"" ""))
    (define style (if (eq? (row-style r) 'header) "1" "2"))
    (define rn (number->string n))
    (for ([c (in-list (row-cells r))] [i (in-naturals)])
      (write-string "<c r=\"" out) (write-string (column-name/cached i) out) (write-string rn out)
      (cond [(string? c)
             (write-string "\" t=\"s\" s=\"" out) (write-string style out) (write-string "\"><v>" out)
             (write-string (number->string (string-index! st c)) out) (write-string "</v></c>" out)]
            [else (write-string "\" s=\"" out) (write-string style out) (write-string "\"/>" out)]))
    (write-string "</row>" out))
  (write-string "</sheetData>" out)
  (define f (sheet-autofilter s))
  (when f
    (fprintf out "<autoFilter ref=\"~a\">" (autofilter-ref f))
    (for ([c (in-list (autofilter-columns f))])
      (fprintf out "<filterColumn colId=\"~a\">~a</filterColumn>" (car c)
               (case (cdr c)
                 [(not-space) "<customFilters><customFilter operator=\"notEqual\" val=\" \"/></customFilters>"]
                 [(blank) "<filters blank=\"true\"/>"])))
    (write-string "</autoFilter>" out)
    (fprintf out "<conditionalFormatting sqref=\"~a\">" (autofilter-cf-ref f))
    (for ([r (in-list (autofilter-rules f))] [p (in-naturals 1)])
      (fprintf out "<cfRule type=\"expression\" dxfId=\"~a\" priority=\"~a\"><formula>~a</formula></cfRule>" (cdr r) p (escaped (car r))))
    (write-string "</conditionalFormatting>" out))
  (write-string "<pageMargins bottom=\"0.75\" footer=\"0.3\" header=\"0.3\" left=\"0.7\" right=\"0.7\" top=\"0.75\"/></worksheet>" out)
  (get-output-string out))

;; the sheet view's pane and selection (createFreezePane, setActiveCell on the second row's first cell)
(define (match-view v rows out)
  (cond
    [(not v) (write-string "/>" out)]
    [else
     (define-values (cs rs) (values (car v) (cadr v)))
     (fprintf out "><pane xSplit=\"~a\" ySplit=\"~a\" state=\"frozen\" topLeftCell=\"~a~a\" activePane=\"bottomRight\"/>"
              (java-double cs) (java-double rs) (column-name cs) (add1 rs))
     (if (> (length rows) 1)
         (write-string "<selection pane=\"bottomRight\" activeCell=\"A2\" sqref=\"A2\"/>" out)
         (write-string "<selection pane=\"bottomRight\"/>" out))
     (write-string "</sheetView>" out)]))

;; workbook-bytes : Workbook #:created natural -> bytes   the .xlsx file, its parts stamped with the
;; time given (seconds since 1970, UTC), as its creation time too
(define (workbook-bytes sheets #:created created)
  (define st (strings (make-hash) '() 0))
  (define sheet-texts (for/list ([s (in-list sheets)] [i (in-naturals)]) (sheet-xml s (zero? i) st)))
  (define d (seconds->date created #f))
  (define when (list (date-year d) (date-month d) (date-day d) (date-hour d) (date-minute d) (date-second d)))
  (define (b s) (string->bytes/utf-8 s))
  (zip-bytes (append (list (cons "[Content_Types].xml" (b (content-types (length sheets))))
                           (cons "_rels/.rels" (b rels))
                           (cons "docProps/app.xml" (b app))
                           (cons "docProps/core.xml" (b (core created)))
                           (cons "xl/sharedStrings.xml" (b (shared-strings-xml st)))
                           (cons "xl/styles.xml" (b (styles-xml (for/or ([s (in-list sheets)]) (and (sheet-autofilter s) #t)))))
                           (cons "xl/workbook.xml" (b (workbook-xml sheets)))
                           (cons "xl/_rels/workbook.xml.rels" (b (workbook-rels (length sheets)))))
                     (for/list ([t (in-list sheet-texts)] [i (in-naturals 1)])
                       (cons (format "xl/worksheets/sheet~a.xml" i) (b t))))
             when))

(module+ test
  (require rackunit file/unzip racket/port)
  (check-equal? (column-name 0) "A")
  (check-equal? (column-name 25) "Z")
  (check-equal? (column-name 26) "AA")
  (check-equal? (column-name 40) "AO")
  (check-equal? (java-double 255) "255.0")
  (check-equal? (java-double (/ 8184 256)) "31.96875")
  ;; "0" is one width of "0" and the "0" after it another
  (check-equal? (text-width "0" #f) 2)
  (check-equal? (text-width "" #f) 1)
  (check-true (< (text-width "iii" #f) (text-width "MMM" #f)))
  (check-true (< (text-width "Max" #f) (text-width "Max" #t)))
  (check-equal? (text-width "ab\ncdef\n" #f) (text-width "cdef" #f))
  (check-equal? (utf-encoded "a\u0001b") "a_x0001_b")
  (check-equal? (utf-encoded "_x0041_") "_x005F_x0041_")
  (check-true (preserve? " a"))
  (check-true (preserve? "a\n"))
  (check-false (preserve? "a\u00A0"))
  (check-equal? (escaped "a<b>&c\r]]>") "a&lt;b>&amp;c&#13;]]&gt;")
  ;; the one-pass writer writes what the two steps make
  (for ([t (in-list '("" "plain" "a<b>&c\r\n]]>x" "]>" "]]" "_x0041_ & <" "a\u0001<" "\u00e9\u2013\u200b"))])
    (check-equal? (call-with-output-string (lambda (o) (write-text t o))) (escaped (utf-encoded t))))
  ;; columns as POI holds them: sized, then a fixed width keeps the best fit, hidden kept
  (define s (sheet "S" (list (row 'header '("ID" "Short") #f) (row 'body (list "Patient.identifier" #f) #t))
                   '((auto 0) (auto 1) (hide 1) (width 1 20) (auto 2)) '(2 1) #f))
  (define cs (columns-xml s))
  (check-equal? (map car cs) '(0 1))
  (check-equal? (cadr (cadr cs)) (+ (* 20 256) 180))
  (check-equal? (cddr (cadr cs)) '(#t #t))
  ;; a workbook reads back: its parts in POI's order, the strings shared
  (define bs (workbook-bytes (list (sheet "Metadata" (list (row 'header '("Property" "Value") #f) (row 'body '("URL" #f) #f))
                                          '((width 0 15) (width 1 80)) #f #f)
                                   s)
                             #:created 1797507369))
  (define parts '())
  (unzip (open-input-bytes bs) (lambda (name dir? in) (set! parts (cons (cons (bytes->string/utf-8 name) (port->string in)) parts))))
  (set! parts (reverse parts))
  (check-equal? (map car parts)
                '("[Content_Types].xml" "_rels/.rels" "docProps/app.xml" "docProps/core.xml" "xl/sharedStrings.xml"
                  "xl/styles.xml" "xl/workbook.xml" "xl/_rels/workbook.xml.rels" "xl/worksheets/sheet1.xml" "xl/worksheets/sheet2.xml"))
  (check-equal? (cdr (assoc "xl/sharedStrings.xml" parts))
                (string-append head "<sst count=\"6\" uniqueCount=\"6\" xmlns=\"" main-ns "\">"
                               "<si><t>Property</t></si><si><t>Value</t></si><si><t>URL</t></si><si><t>ID</t></si>"
                               "<si><t>Short</t></si><si><t>Patient.identifier</t></si></sst>"))
  (check-true (regexp-match? #rx"<dcterms:created xsi:type=\"dcterms:W3CDTF\">2026-12-17T11:36:09Z</dcterms:created>"
                             (cdr (assoc "docProps/core.xml" parts))))
  (define sheet1 (cdr (assoc "xl/worksheets/sheet1.xml" parts)))
  (check-true (regexp-match? #rx"<sheetView workbookViewId=\"0\" tabSelected=\"true\"/>" sheet1))
  (check-true (regexp-match? #rx"<col min=\"1\" max=\"1\" width=\"15.703125\" customWidth=\"true\"/>" sheet1))
  (check-true (regexp-match? #rx"<c r=\"B2\" s=\"2\"/>" sheet1))
  (define sheet2 (cdr (assoc "xl/worksheets/sheet2.xml" parts)))
  (check-true (regexp-match? #rx"<pane xSplit=\"2.0\" ySplit=\"1.0\" state=\"frozen\" topLeftCell=\"C2\" activePane=\"bottomRight\"/><selection pane=\"bottomRight\" activeCell=\"A2\" sqref=\"A2\"/>" sheet2))
  (check-true (regexp-match? #rx"<row r=\"2\" hidden=\"true\">" sheet2))
  (check-false (regexp-match? #rx"dxfs" (cdr (assoc "xl/styles.xml" parts)))))
