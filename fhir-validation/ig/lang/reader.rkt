#lang s-exp syntax/module-reader
fhir/ig/base
#:read ig-read
#:read-syntax ig-read-syntax
#:whole-body-readers? #t

;;; `#lang fhir/ig <guide>` — the rest of the first line names the implementation guide whose
;;; language the module is written in: a package's name (hl7.fhir.us.core), its name and version
;;; (hl7.fhir.us.core 6.1.0), a package file, or a guide's folder (its FSH and sushi-config.yaml).
;;; The body is Racket: forms that begin with a profile of the guide (by its id or its name) or a
;;; resource type are resources (fhir/ig/base).

(require racket/base racket/string)

;; guide-line : port source -> syntax   the rest of the `#lang` line, as a string placed where it stands
(define (guide-line in src)
  (define-values (line col pos) (port-next-location in))
  (define text (let ([l (read-line in 'any)]) (if (eof-object? l) "" l)))
  (define lead (- (string-length text) (string-length (string-trim text #:right? #f))))
  (define spec (string-trim text))
  (datum->syntax #f spec (list src line (and col (+ col lead)) (and pos (+ pos lead)) (string-length spec))))

(define (ig-read-syntax src in)
  (define spec (guide-line in src))
  (cons spec
        (let loop ()
          (define form (read-syntax src in))
          (if (eof-object? form) '() (cons form (loop))))))

(define (ig-read in) (map syntax->datum (ig-read-syntax #f in)))
