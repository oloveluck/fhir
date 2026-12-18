#lang racket/base
;;; table-images.rkt — the images a table of elements draws inline (HL7's HierarchicalTableGenerator
;;; with inLineGraphics: its srcFor and checkExists): the publisher's static images, read from the
;;; package that ships them (hl7.fhir.pubpack, `package/other/`), and the tree lines behind a row,
;;; made as the generator makes them (genImage: an 800 by 2 image, every pixel clear but the lines of
;;; the first row) and written as Java's ImageIO writes a PNG (RGBA, 8 bits, no filter, the data
;;; deflated by zlib at level 4: what javax.imageio's PNG writer uses by default).
;;;
;;; Data:
;;;   Indents are (listof natural): a row's place in the tree, a number a level (table.rkt).
;;;   An Image is the bytes of a PNG or GIF file.

(require racket/contract racket/list racket/string (rename-in ffi/unsafe [-> f->]) net/base64 file/gunzip file/untar
         (only-in fhir/package-set [package-file named-package]))

(provide (contract-out
          [tree-background (-> (listof exact-nonnegative-integer?) boolean? exact-nonnegative-integer? (or/c bytes? #f))]
          [static-image (-> string? (or/c bytes? #f))]
          [named-background (-> string? (or/c bytes? #f))]
          [data-uri (-> bytes? string?)]))

;; ---- zlib ---------------------------------------------------------------------------------------
;; libz : the system's zlib, or #f where there is none (then no tree line is drawn inline)
(define libz (with-handlers ([exn:fail? (lambda (_) #f)]) (ffi-lib "libz" '("1" #f))))
(define compress2
  (and libz (get-ffi-obj "compress2" libz (_fun _bytes (len : (_ptr io _ulong)) _bytes _ulong _int f-> (r : _int) f-> (values r len)))))
(define crc32*
  (and libz (get-ffi-obj "crc32" libz (_fun _ulong _bytes _uint f-> _ulong))))

;; deflate : bytes natural -> bytes   a zlib stream of the data at a level
(define (deflate data level)
  (define out (make-bytes (+ (bytes-length data) (quotient (bytes-length data) 100) 64)))
  (define-values (r n) (compress2 out (bytes-length out) data (bytes-length data) level))
  (unless (zero? r) (error 'deflate "zlib answered ~a" r))
  (subbytes out 0 n))

;; ---- PNG ----------------------------------------------------------------------------------------
(define (u32 n) (integer->integer-bytes n 4 #f #t))
;; chunk : string bytes -> bytes   a chunk: its length, its type, its data, the CRC of type and data
(define (chunk type data)
  (define td (bytes-append (string->bytes/latin-1 type) data))
  (bytes-append (u32 (bytes-length data)) td (u32 (crc32* 0 td (bytes-length td)))))

;; png : natural natural bytes -> bytes   an RGBA image of rows of `width` pixels, unfiltered
(define (png width height rgba)
  (define stride (* 4 width))
  (define raw (apply bytes-append (for/list ([y (in-range height)]) (bytes-append #"\0" (subbytes rgba (* y stride) (* (add1 y) stride))))))
  (bytes-append #"\211PNG\r\n\32\n"
                (chunk "IHDR" (bytes-append (u32 width) (u32 height) (bytes 8 6 0 0 0)))
                (chunk "IDAT" (deflate raw 4))
                (chunk "IEND" #"")))

;; ---- the tree lines -----------------------------------------------------------------------------
;; the generator's colours: the line of an element, of a slicer, of a slice; a clear background
(define colours (vector (bytes 0 0 0 255) (bytes 14 209 69 255) (bytes 212 168 21 255)))
(define clear (bytes 99 99 99 0))

;; tree-background : Indents boolean natural -> bytes|#f   genImage: a line at 12 + 16i for each
;; level that continues (1 an element, 3 a slicer, 5 a slice), and one below the row when it has
;; children, in its own colour (#f where there is no zlib)
(define (tree-background indents has-children? line-color)
  (and compress2
       (let ([px (make-bytes (* 4 800 2))])
         (for ([i (in-range (* 800 2))]) (bytes-copy! px (* 4 i) clear))
         (define (line! x c) (when (< x 800) (bytes-copy! px (* 4 x) (vector-ref colours c))))
         (for ([v (in-list indents)] [i (in-naturals)])
           (case v [(1) (line! (+ 12 (* 16 i)) 0)] [(3) (line! (+ 12 (* 16 i)) 1)] [(5) (line! (+ 12 (* 16 i)) 2)] [else (void)]))
         (when (and has-children? (<= line-color 2)) (line! (+ 12 (* 16 (length indents))) line-color))
         (png 800 2 px))))

;; named-background : string -> bytes|#f   the image a table names by its file
;; (`tbl_bck<indents><2 x colour + children>.png`: HierarchicalTableGenerator.checkExists), drawn
;; as the generator draws it; #f for a name of no such form
(define (named-background name)
  (define m (regexp-match #rx"^tbl_bck([0-5]*)([0-5])[.]png$" name))
  (and m
       (let ([indents (for/list ([c (in-string (cadr m))]) (- (char->integer c) 48))]
             [flag (- (char->integer (string-ref (caddr m) 0)) 48)])
         (tree-background indents (odd? flag) (quotient flag 2)))))

;; ---- the static images --------------------------------------------------------------------------
;; images : -> (hash string -> bytes)   pubpack's `package/other/` images, read once
(define images
  (let ([kept #f])
    (lambda ()
      (unless kept
        (set! kept (make-hash))
        (define pkg (named-package "hl7.fhir.pubpack"))
        (when pkg
          (with-handlers ([exn:fail? void])
            (call-with-input-file pkg
              (lambda (in)
                (define-values (pin pout) (make-pipe))
                (thread (lambda () (gunzip-through-ports in pout) (close-output-port pout)))
                (untar pin
                       #:filter (lambda (path . _) (regexp-match? #rx"^package/other/[^/]+[.](png|gif)$" (path->string path)))
                       #:handle-entry (lambda (kind path content size attribs)
                                        (when (eq? kind 'file)
                                          (hash-set! kept (cadr (regexp-match #rx"([^/]+)$" (path->string path))) (read-bytes size content)))
                                        '())))))))
      kept)))

;; static-image : string -> bytes|#f   an image the publisher ships, by its file name
(define (static-image name) (hash-ref (images) name #f))

;; data-uri : bytes -> string   the generator's inline form, whatever the image (it says png)
(define (data-uri bs) (string-append "data:image/png;base64," (bytes->string/latin-1 (base64-encode bs #""))))

(module+ test
  (check-equal? (named-background "tbl_bck155.png") (tree-background '(1 5) #t 2))
  (check-equal? (named-background "tbl_bck0.png") (tree-background '() #f 0))
  (check-false (named-background "tbl_bck.png"))
  (require rackunit)
  ;; an image the official run wrote inline: a level that continues as an element's, with children
  (when compress2
    (check-equal? (data-uri (tree-background '(1) #t 0))
                  (string-append "data:image/png;base64,"
                                 "iVBORw0KGgoAAAANSUhEUgAAAyAAAAACCAYAAACg/LjIAAAAMUlEQVR4Xu3LMQoAIBADwftr/v8GtdbqEAthAtMspJJUx9rYW8ftHwAA+NcRAAAAXplLq0BWj/rZigAAAABJRU5ErkJggg=="))
    (check-true (bytes? (tree-background '() #f 0))))
  (when (static-image "tbl_spacer.png")
    (check-equal? (subbytes (static-image "tbl_spacer.png") 0 4) #"\211PNG")
    (check-equal? (subbytes (static-image "icon_element.gif") 0 3) #"GIF")))
