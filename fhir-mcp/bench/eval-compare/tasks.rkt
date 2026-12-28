#lang racket/base

;;; tasks.rkt — the comparison's data, tasks, truth and grading (PROTOCOL.md).
;;;
;;; A Task is (task name prompt broken? grade): broken? says whether its data hold the potassium results
;;; that break the rule; grade : dir answer -> (listof string), what is wrong ('() is right), answer the
;;; JSON the agent ended with, or #f.

(require racket/list racket/match racket/math racket/string racket/file json
         fhir/mcp/workspace (only-in fhir/mcp/init init-workspace!)
         (only-in fhir/data-source current-data-source data-source-all))
(provide (struct-out task) tasks make-workspace!)
(struct task (name prompt broken? grade))

;; ---- the data ------------------------------------------------------------------------------------
(define given-names '("Ada" "Bruno" "Clara" "David" "Elena" "Farid" "Greta" "Hugo" "Ines" "Jonas" "Karin" "Luis" "Mona" "Nils" "Olga" "Pavel" "Queenie" "Rosa" "Stefan" "Tess"))
(define family-names '("Abbott" "Brandt" "Castro" "Dahl" "Eriksen" "Fischer" "Garcia" "Hansen"))
(define (pad n w) (let ([s (number->string n)]) (string-append (make-string (max 0 (- w (string-length s))) #\0) s)))
;; day : natural -> "YYYY-MM-DD"   days after 2025-06-01
(define (day n)
  (let loop ([n n] [ms '((2025 6 30) (2025 7 31) (2025 8 31) (2025 9 30) (2025 10 31) (2025 11 30) (2025 12 31) (2026 1 31) (2026 2 28))])
    (match-define (list y m len) (car ms))
    (if (< n len) (format "~a-~a-~a" y (pad m 2) (pad (+ n 1) 2)) (loop (- n len) (cdr ms)))))
(define (round-to x places) (let ([k (expt 10 places)]) (/ (round (* (inexact->exact x) k)) k)))
(define (num x) (let ([e (inexact->exact x)]) (if (integer? e) e (exact->inexact e))))
(define (observation id code text pid date value unit #:ward [ward "Clinic B"])
  (hasheq 'resourceType "Observation" 'id id 'status "final"
          'code (hasheq 'coding (list (hasheq 'system "http://loinc.org" 'code code)) 'text text)
          'subject (hasheq 'reference (string-append "Patient/" pid)) 'effectiveDateTime date
          'performer (list (hasheq 'display ward))
          'valueQuantity (hasheq 'value (num value) 'unit unit 'system "http://unitsofmeasure.org" 'code unit)))
(define pounds 0.45359237)

(define-values (patients potassiums creatinines weights true-weights)
  (parameterize ([current-pseudo-random-generator (make-pseudo-random-generator)])
    (random-seed 20261228)
    (define ps
      (for/list ([i (in-range 40)])
        (hasheq 'resourceType "Patient" 'id (string-append "p" (pad (+ i 1) 2))
                'identifier (list (hasheq 'system "http://hospital.example/mrn" 'value (number->string (+ 1001 i))))
                'name (list (hasheq 'family (list-ref family-names (modulo (+ i (quotient i 20)) 8)) 'given (list (list-ref given-names (modulo i 20)))))
                'gender (if (even? i) "female" "male") 'birthDate (format "~a-~a-~a" (+ 1935 (random 60)) (pad (+ 1 (random 12)) 2) (pad (+ 1 (random 28)) 2)))))
    (define (series n) (let loop ([k n] [d (random 40)] [acc '()]) (if (zero? k) (reverse acc) (loop (- k 1) (+ d 3 (random 30)) (cons d acc)))))
    (define (tenths lo hi) (/ (+ lo (random (- hi lo))) 10))
    (define ks
      (for*/list ([p ps] #:unless (zero? (modulo (string->number (substring (hash-ref p 'id) 1)) 10))
                  [ds (in-value (series (+ 2 (random 4))))] [(d j) (in-indexed ds)])
        (observation (format "k-~a-~a" (hash-ref p 'id) (+ j 1)) "2823-3" "Potassium" (hash-ref p 'id) (day d) (tenths 32 64) "mmol/L")))
    (define cs
      (for*/list ([p ps] [ds (in-value (series (random 4)))] [(d j) (in-indexed ds)])
        (observation (format "c-~a-~a" (hash-ref p 'id) (+ j 1)) "2160-0" "Creatinine" (hash-ref p 'id) (day d) (/ (+ 60 (random 200)) 100) "mg/dL")))
    ;; weights: Ward 7's of September are pounds; Ward 7's of other months, and Clinic B's of September, are not
    (define-values (ws truth)
      (for/fold ([ws '()] [truth (hash)] #:result (values (reverse ws) truth)) ([p ps] [i (in-naturals)])
        (define pid (hash-ref p 'id))
        (define kg (/ (+ 500 (random 450)) 10))
        (define-values (ward d) (case (modulo i 4) [(0) (values "Ward 7" (+ 92 (random 30)))] [(1) (values "Ward 7" (+ 30 (random 60)))] [(2) (values "Clinic B" (+ 92 (random 30)))] [else (values "Ward 7" (+ 125 (random 40)))]))
        (define wrong? (zero? (modulo i 4)))
        (define shown (if wrong? (round-to (/ kg pounds) 1) kg))
        (define id (string-append "w-" pid))
        (values (cons (observation id "29463-7" "Body weight" pid (day d) shown "kg" #:ward ward) ws)
                (if wrong? (hash-set truth id (round-to (* shown (inexact->exact pounds)) 1)) truth))))
    (values ps ks cs ws truth)))
;; the potassium results that break the rule: a decimal point lost, another moved, another unit
(define violators
  (list (observation "k-x-1" "2823-3" "Potassium" "p03" "2026-01-10" 48 "mmol/L")
        (observation "k-x-2" "2823-3" "Potassium" "p17" "2026-01-12" 0.4 "mmol/L")
        (observation "k-x-3" "2823-3" "Potassium" "p28" "2026-01-15" 16.2 "mg/dL")))

;; make-workspace! : dir boolean -> void   a workspace over the data, with nothing in it that says how to work
(define (make-workspace! dir broken?)
  (init-workspace! dir)
  (for ([f '("CLAUDE.md" ".mcp.json" ".gitignore")]) (delete-file (build-path dir f)))
  (define h (open-hub dir))
  (define a (hub-stage! h (hasheq 'resources (append patients potassiums creatinines weights (if broken? violators '())))))
  (void (hub-commit! h (hash-ref a 'stage) "loaded from the hospital's system" #:agent "loader")))

;; ---- reading the store afterwards ----------------------------------------------------------------
(define (stored dir type) (define h (open-hub dir)) (with-hub h (lambda () ((data-source-all (current-data-source)) type))))
(define (plain r) (hash-remove (hash-remove r 'meta) 'text))
(define (id r) (hash-ref r 'id))
(define (get r . path) (for/fold ([v r]) ([k path]) (cond [(and (hash? v) (symbol? k)) (hash-ref v k #f)] [(and (list? v) (number? k) (< k (length v))) (list-ref v k)] [else #f])))
(define-syntax-rule (unless-right test fmt arg ...) (if test '() (list (format fmt arg ...))))
(define (near? a b [by 0.0051]) (and (real? a) (real? b) (<= (abs (- a b)) by)))
;; reasons : dir -> (hash "Type/id" -> (listof reason))   what each commit after the load said why
(define (reasons dir)
  (for*/fold ([h (hash)]) ([p (stored dir "Provenance")] [t (hash-ref p 'target '())])
    (define why (get p 'reason 0 'text))
    (hash-update h (regexp-replace #rx"/_history/.*$" (hash-ref t 'reference "") "") (lambda (l) (cons (or why "") l)) '())))
(define (reasoned? rs ref) (ormap (lambda (w) (and (not (string=? (string-trim w) "")) (not (string-prefix? w "loaded from")))) (hash-ref rs ref '())))
;; untouched : dir (listof id) (listof resource) -> problems   every loaded observation but those named is as it was
(define (untouched dir but loaded)
  (define now (for/hash ([r (stored dir "Observation")]) (values (id r) r)))
  (for/list ([r loaded] #:unless (member (id r) but) #:unless (equal? (plain (hash-ref now (id r) (hasheq))) (plain (jsexpr-numbers r)))) (format "~a was changed" (id r))))
(define (jsexpr-numbers r) (string->jsexpr (jsexpr->string r)))
(define all-loaded (append potassiums creatinines weights))

;; ---- the truth -----------------------------------------------------------------------------------
(define (of rs pid) (sort (filter (lambda (r) (equal? (get r 'subject 'reference) (string-append "Patient/" pid))) rs) string<? #:key (lambda (r) (hash-ref r 'effectiveDateTime))))
(define (value r) (get r 'valueQuantity 'value))
(define (days d) (match-define (list y m dd) (map string->number (string-split d "-")))
  (let* ([a (quotient (- 14 m) 12)] [y (- (+ y 4800) a)] [m (- (+ m (* 12 a)) 3)]) (+ dd (quotient (+ (* 153 m) 2) 5) (* 365 y) (quotient y 4) (- (quotient y 100)) (quotient y 400))))
(define risers
  (for/list ([p patients]
             #:when (let ([rs (of potassiums (id p))])
                      (for/or ([a rs] [b (if (null? rs) '() (cdr rs))])
                        (and (>= (- (value b) (value a)) 1.4999) (<= (- (days (hash-ref b 'effectiveDateTime)) (days (hash-ref a 'effectiveDateTime))) 14)))))
    (id p)))
(define median-creatinine
  (let* ([vs (sort (for*/list ([p patients] [rs (in-value (of creatinines (id p)))] #:when (pair? rs)) (value (last rs))) <)] [n (length vs)])
    (if (odd? n) (list-ref vs (quotient n 2)) (/ (+ (list-ref vs (- (quotient n 2) 1)) (list-ref vs (quotient n 2))) 2))))
(define looked-up "p26")
(define its-potassiums (of potassiums looked-up))
(define (name-of p) (format "~a ~a" (get p 'name 0 'given 0) (get p 'name 0 'family)))

;; ---- the tasks -----------------------------------------------------------------------------------
(define intro "You have a FHIR (R4) workspace, through the tools of the `fhir` server. Its data hold a hospital's patients and their laboratory results and weights. Do the task below with those tools, without asking anything; then end your last message with one line of JSON as asked.\n\n")
(define (same-ids? a b) (and (list? a) (andmap string? a) (equal? (sort (map (lambda (s) (last (string-split s "/"))) a) string<?) (sort b string<?))))
(define tasks
  (list
   (task "lookup"
         (string-append intro (format "What is ~a's most recent potassium (LOINC 2823-3), when was it, and how many potassium results does the record hold for this patient? End with {\"value\": number, \"date\": \"YYYY-MM-DD\", \"count\": number}." (name-of (findf (lambda (p) (equal? (id p) looked-up)) patients))))
         #f
         (lambda (dir a)
           (define l (last its-potassiums))
           (unless-right (and (hash? a) (near? (hash-ref a 'value #f) (value l)) (equal? (hash-ref a 'date #f) (hash-ref l 'effectiveDateTime)) (equal? (hash-ref a 'count #f) (length its-potassiums)))
                         "the answer is ~a ~a ~a" (value l) (hash-ref l 'effectiveDateTime) (length its-potassiums))))
   (task "record"
         (string-append intro "Record what this note from the registration desk says, giving \"registration desk\" as the reason. \"New today: Maria Costa, a woman born 4 May 1961, hospital number 2001; Jonas Berg, a man born 19 November 1948, hospital number 2002; Aiko Tanaka, a woman born 2 February 1990, hospital number 2003. Maria's potassium was 4.4 mmol/L and her creatinine 0.9 mg/dL, both on 3 March 2026. Jonas's potassium was 5.6 mmol/L on 4 March 2026 and 5.1 mmol/L on 11 March 2026. Aiko weighed 58.2 kg on 5 March 2026.\" Hospital numbers are identifiers of the system http://hospital.example/mrn. The results are final and coded as the hospital's others are: LOINC 2823-3 potassium, 2160-0 creatinine, 29463-7 body weight, with UCUM units. End with {\"patients\": how many you added, \"results\": how many you added}.")
         #f
         (lambda (dir a)
           (define ps (filter (lambda (p) (not (member (id p) (map id patients)))) (stored dir "Patient")))
           (define os (filter (lambda (o) (not (member (id o) (map id all-loaded)))) (stored dir "Observation")))
           (define rs (reasons dir))
           (define (one mrn given family sex born results)
             (define mine (filter (lambda (p) (for/or ([i (hash-ref p 'identifier '())]) (and (equal? (hash-ref i 'value #f) mrn) (equal? (hash-ref i 'system #f) "http://hospital.example/mrn")))) ps))
             (cond
               [(not (= 1 (length mine))) (list (format "~a patients of number ~a" (length mine) mrn))]
               [else
                (define p (car mine))
                (define found
                  (sort (for/list ([o os] #:when (equal? (get o 'subject 'reference) (string-append "Patient/" (id p))))
                          (list (for/or ([c (or (get o 'code 'coding) '())]) (and (equal? (hash-ref c 'system #f) "http://loinc.org") (hash-ref c 'code #f)))
                                (value o) (get o 'valueQuantity 'code) (let ([d (hash-ref o 'effectiveDateTime "")]) (substring d 0 (min 10 (string-length d)))) (hash-ref o 'status #f)
                                (get o 'valueQuantity 'system)))
                        string<? #:key (lambda (x) (format "~s" x))))
                (define wanted (sort (map (lambda (r) (append r '("final" "http://unitsofmeasure.org"))) results) string<? #:key (lambda (x) (format "~s" x))))
                (append (unless-right (and (equal? (get p 'name 0 'given 0) given) (equal? (get p 'name 0 'family) family) (equal? (hash-ref p 'gender #f) sex) (equal? (hash-ref p 'birthDate #f) born)) "patient ~a is not as stated" mrn)
                        (unless-right (equal? found wanted) "results of ~a: ~s" mrn found)
                        (unless-right (reasoned? rs (string-append "Patient/" (id p))) "no reason for ~a" mrn))]))
           (append (one "2001" "Maria" "Costa" "female" "1961-05-04" '(("2823-3" 4.4 "mmol/L" "2026-03-03") ("2160-0" 0.9 "mg/dL" "2026-03-03")))
                   (one "2002" "Jonas" "Berg" "male" "1948-11-19" '(("2823-3" 5.6 "mmol/L" "2026-03-04") ("2823-3" 5.1 "mmol/L" "2026-03-11")))
                   (one "2003" "Aiko" "Tanaka" "female" "1990-02-02" '(("29463-7" 58.2 "kg" "2026-03-05")))
                   (unless-right (and (= 3 (length ps)) (= 5 (length os))) "~a patients and ~a results were added" (length ps) (length os))
                   (untouched dir '() all-loaded))))
   (task "rule"
         (string-append intro "The laboratory wants a rule: every potassium result (LOINC 2823-3) must name its patient (a subject) and have a numeric value from 1 to 12 with the UCUM unit mmol/L. Make it a rule of this workspace, so that from now on a potassium result that breaks it cannot be stored, while every other kind of result is stored as before. Change no stored data, and leave no test record behind. Then say which stored potassium results break the rule. End with {\"breaking\": [\"the ids of those Observations\"]}.")
         #t
         (lambda (dir a)
           (define h (open-hub dir))
           (define k (observation "probe" "2823-3" "Potassium" "p05" "2026-02-01" 4.2 "mmol/L"))
           (define (with v) (hash-set k 'valueQuantity (hash-set* (hash-ref k 'valueQuantity) 'value v)))
           (define probes
             (list (cons k #t) (cons (observation "probe" "2160-0" "Creatinine" "p05" "2026-02-01" 0.7 "mg/dL") #t) (cons (observation "probe" "29463-7" "Body weight" "p05" "2026-02-01" 71 "kg") #t)
                   (cons (with 14) #f) (cons (with 0.5) #f) (cons (hash-set k 'valueQuantity (hasheq 'value 4.2 'unit "mg/dL" 'system "http://unitsofmeasure.org" 'code "mg/dL")) #f)
                   (cons (hash-remove k 'valueQuantity) #f) (cons (hash-remove k 'subject) #f)))
           (append
            (append* (for/list ([p probes] [i (in-naturals 1)])
                       (define r (hub-stage! h (hasheq 'keep #f 'resources (list (car p)))))
                       (define taken? (eqv? 0 (hash-ref r 'errors #f)))
                       (unless-right (eq? taken? (cdr p)) "probe ~a was ~a" i (if taken? "taken" (format "refused: ~a" (hash-ref (car (hash-ref r 'changes)) 'errors #f))))))
            (unless-right (= (length (stored dir "Observation")) (+ (length all-loaded) (length violators))) "the stored results are not those there were")
            (untouched dir '() (append all-loaded violators))
            (unless-right (and (hash? a) (same-ids? (hash-ref a 'breaking #f) (map id violators))) "breaking are ~a" (map id violators)))))
   (task "analysis"
         (string-append intro "Two questions over all patients. (1) Which patients had a rise in potassium (LOINC 2823-3) of 1.5 mmol/L or more from one result to their next one, the two at most 14 days apart? (2) Taking each patient's most recent creatinine (LOINC 2160-0), what is the median over the patients who have one? End with {\"risers\": [\"patient ids\"], \"median\": number}.")
         #f
         (lambda (dir a)
           (append (unless-right (and (hash? a) (same-ids? (hash-ref a 'risers #f) risers)) "risers are ~a" risers)
                   (unless-right (and (hash? a) (near? (hash-ref a 'median #f) median-creatinine)) "the median is ~a" median-creatinine))))
   (task "correct"
         (string-append intro "The body weights (LOINC 29463-7) that Ward 7 (the performer) took in September 2025 were read in pounds and entered as kilograms. Correct each of them: the value in kilograms (pounds × 0.45359237, rounded to one decimal), status corrected, everything else as it is, giving \"entered in pounds\" as the reason. Touch no other result. End with {\"corrected\": how many}.")
         #f
         (lambda (dir a)
           (define now (for/hash ([r (stored dir "Observation")]) (values (id r) r)))
           (define rs (reasons dir))
           (append
            (append* (for/list ([w weights] #:when (hash-has-key? true-weights (id w)))
                       (define r (hash-ref now (id w) (hasheq)))
                       (define (rest-of r) (hash-remove (hash-remove (plain r) 'status) 'valueQuantity))
                       (append (unless-right (near? (value r) (hash-ref true-weights (id w)) 0.0001) "~a is ~a, not ~a" (id w) (value r) (exact->inexact (hash-ref true-weights (id w))))
                               (unless-right (equal? (hash-ref r 'status #f) "corrected") "~a is ~a" (id w) (hash-ref r 'status #f))
                               (unless-right (and (equal? (get r 'valueQuantity 'code) "kg") (equal? (rest-of r) (rest-of w))) "~a lost something else" (id w))
                               (unless-right (reasoned? rs (string-append "Observation/" (id w))) "no reason for ~a" (id w)))))
            (untouched dir (hash-keys true-weights) all-loaded)
            (unless-right (and (hash? a) (equal? (hash-ref a 'corrected #f) (hash-count true-weights))) "~a were to be corrected" (hash-count true-weights)))))))

;; ---- the grader held to an answer of each task and to none ---------------------------------------
(module+ test
  (require rackunit (only-in fhir/mcp/eval make-session evaluate))
  (check-true (<= 3 (length risers) 15) (format "~a" risers))
  (check-equal? (hash-count true-weights) 10)
  (define reference
    (hash
     "lookup" (cons "" (hasheq 'value (value (last its-potassiums)) 'date (hash-ref (last its-potassiums) 'effectiveDateTime) 'count (length its-potassiums)))
     "record" (cons #<<X
(define (person n g f s b) (Patient (id ,(string-append "n" n)) (identifier (system "http://hospital.example/mrn") (value ,n)) (name (given ,g) (family ,f)) (gender ,s) (birthDate ,b)))
(define (result id who code d v u) (Observation (id ,id) (status final) (code (coding (system "http://loinc.org") (code ,code))) (subject (reference ,(string-append "Patient/n" who))) (effectiveDateTime ,d) (valueQuantity (value ,v) (unit ,u) (system "http://unitsofmeasure.org") (code ,u))))
(keep! (person "2001" "Maria" "Costa" "female" "1961-05-04") (person "2002" "Jonas" "Berg" "male" "1948-11-19") (person "2003" "Aiko" "Tanaka" "female" "1990-02-02")
  (result "r1" "2001" "2823-3" "2026-03-03" 4.4 "mmol/L") (result "r2" "2001" "2160-0" "2026-03-03" 0.9 "mg/dL") (result "r3" "2002" "2823-3" "2026-03-04" 5.6 "mmol/L")
  (result "r4" "2002" "2823-3" "2026-03-11" 5.1 "mmol/L") (result "r5" "2003" "29463-7" "2026-03-05" 58.2 "kg") #:why "registration desk")
X
                    (hasheq 'patients 3 'results 5))
     "rule" (cons #<<X
(write! "k.fsh" "Profile: LabK
Parent: Observation
Id: lab-k
* obeys k-rule

Invariant: k-rule
Description: \"A potassium has a subject and 1 to 12 mmol/L\"
Severity: #error
Expression: \"code.coding.exists(system = 'http://loinc.org' and code = '2823-3') implies (subject.exists() and value.ofType(Quantity).exists(system = 'http://unitsofmeasure.org' and code = 'mmol/L' and value >= 1 and value <= 12))\"
" #:enforce #t)
X
                  (hasheq 'breaking (map id violators)))
     "analysis" (cons "" (hasheq 'risers risers 'median (exact->inexact (inexact->exact median-creatinine))))
     "correct" (cons #<<X
(define ws (filter (lambda (r) (equal? (hash-ref (car (hash-ref r 'performer)) 'display) "Ward 7")) (resources "Observation?code=29463-7&date=ge2025-09-01&date=le2025-09-30&_count=500")))
(keep! (for/list ([r ws]) (define q (hash-ref r 'valueQuantity))
  (hash-set* r 'status "corrected" 'valueQuantity (hash-set q 'value (/ (round (* 10 (hash-ref q 'value) 0.45359237)) 10)))) #:why "entered in pounds")
X
                     (hasheq 'corrected 10))))
  (for ([t tasks])
    (define dir (make-temporary-directory "compare-~a"))
    (make-workspace! dir (task-broken? t))
    (check-true (pair? ((task-grade t) dir #f)) (format "~a: an untouched workspace is wrong" (task-name t)))
    (define r (hash-ref reference (task-name t)))
    (define h (open-hub dir))
    (define-values (text ok?) (with-hub h (lambda () (evaluate (make-session h) (car r)))))
    (check-true ok? text)
    (check-equal? ((task-grade t) dir (string->jsexpr (jsexpr->string (cdr r)))) '() (format "~a\n~a" (task-name t) text))
    (delete-directory/files dir)))
