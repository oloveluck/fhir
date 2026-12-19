#lang racket/base
;;; zlib.rkt — bytes deflated (RFC 1951) by the system's zlib when there is one, else by Racket's
;;; file/gzip: the package and the zip archives a site build writes. zlib is three to four times
;;; faster (IPS's package, 6.5 MB of tar: 84 ms against 280). Either writes a valid stream; their
;;; bytes differ, as any two deflaters' do. Apart from the archive writers because the foreign
;;; function interface's `->` is not the contract library's.

(require ffi/unsafe racket/promise (only-in file/gzip deflate))

(provide deflate-bytes)

;; zlib : (promise (or/c #f (list compress2 compress-bound crc32)))
(define zlib
  (delay
    (let ([lib (ffi-lib "libz" '("1" #f) #:fail (lambda () #f))])
      (and lib
           (list (get-ffi-obj "compress2" lib (_fun _bytes (n : (_ptr io _ulong)) _bytes _ulong _int -> (r : _int) -> (values r n)))
                 (get-ffi-obj "compressBound" lib (_fun _ulong -> _ulong))
                 (get-ffi-obj "crc32" lib (_fun _ulong _bytes _uint -> _ulong)))))))

;; deflate-bytes : bytes [#:zlib? boolean] -> (values bytes natural)   the bytes as a raw deflate
;; stream, and their CRC-32; `zlib?` #f asks for Racket's deflater whatever the system has
(define (deflate-bytes body #:zlib? [zlib? #t])
  (define z (and zlib? (force zlib)))
  (cond
    [z
     (define-values (compress2 bound crc32) (apply values z))
     (define out (make-bytes (bound (bytes-length body))))
     (define-values (status n) (compress2 out (bytes-length out) body (bytes-length body) 6))
     (unless (zero? status) (error 'deflate-bytes "zlib's compress2 answered ~a" status))
     ;; compress2 writes the zlib format (RFC 1950): two bytes of header, the deflate stream, four
     ;; bytes of checksum
     (values (subbytes out 2 (- n 4)) (crc32 0 body (bytes-length body)))]
    [else
     (define packed (open-output-bytes))
     (define-values (read-count packed-count crc) (deflate (open-input-bytes body) packed))
     (values (get-output-bytes packed) crc)]))

(module+ test
  (require rackunit (only-in file/gunzip inflate))
  (define (inflated bs) (let ([o (open-output-bytes)]) (inflate (open-input-bytes bs) o) (get-output-bytes o)))
  (define samples (list #"" #"a" (make-bytes 100000 65)
                        (apply bytes-append (for/list ([i 5000]) (string->bytes/utf-8 (format "line ~a of text\n" (* i i)))))))
  (for ([b (in-list samples)])
    (define-values (z zc) (deflate-bytes b))
    (define-values (r rc) (deflate-bytes b #:zlib? #f))
    ;; each inflates back to the bytes, and the two agree on the CRC
    (check-equal? (inflated z) b)
    (check-equal? (inflated r) b)
    (check-equal? zc rc)))
