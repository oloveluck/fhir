#lang racket/base

;;; reasoning/triggers.rkt — when a plan's actions are to be considered: its triggers, read as data.
;;;
;;; FHIR's TriggerDefinition has eight types. Published plans use two (the census of fhir-examples'
;;; ecosystem/: 15 `named-event` in CDC's opioid rules, 9 `periodic` in Clinical Practice
;;; Guidelines — every one of those `timingTiming.repeat {frequency 1, period 1, periodUnit d}`).
;;; A named event is a CDS Hook (reasoning/hooks.rkt asks this module which). A periodic trigger is
;;; a question of time, decided here for the plain repetition and for nothing else: a timing that
;;; states bounds, days of the week, times of day, a count or an offset from an event is 'unknown,
;;; and whoever runs plans decides what an unknown is worth. Nothing here runs anything: a process
;;; that asks `due?` now and then is the application's.
;;;
;;; DATA
;;;   A Trigger is (trigger kind name timing action)
;;;     kind   : Symbol            'named-event | 'periodic | 'data-changed | … (FHIR's code)
;;;     name   : String | #f       a named event's name
;;;     timing : JSON | #f         a periodic trigger's Timing (timingTiming), else its other
;;;                                timing[x] value as written
;;;     action : (listof Natural)  where the action that carries it stands: the index at each depth
;;;   A Moment is a Real: seconds since the epoch.

(require racket/contract racket/list "cpg/codes.rkt")
(provide (struct-out trigger)
         (contract-out
          [plan-triggers (-> hash? (listof trigger?))]
          [named-events (-> hash? (listof string?))]
          [periodic-triggers (-> hash? (listof trigger?))]
          [interval-seconds (-> any/c (or/c (and/c rational? positive?) #f))]
          [due? (-> trigger? (or/c real? #f) real? (or/c boolean? 'unknown))]))

(struct trigger (kind name timing action) #:transparent)

(define (hashes v) (if (list? v) (filter hash? v) '()))

;; plan-triggers : PlanDefinition -> (listof Trigger)   in the plan's order, nested actions after
;; the action that holds them
(define (plan-triggers plan)
  (let of ([actions (hashes (hash-ref plan 'action '()))] [at '()])
    (append*
     (for/list ([a (in-list actions)] [i (in-naturals)])
       (define here (append at (list i)))
       (append (for/list ([t (in-list (hashes (hash-ref a 'trigger '())))] #:when (string? (hash-ref t 'type #f)))
                 (trigger (string->symbol (hash-ref t 'type))
                          (let ([n (hash-ref t 'name #f)]) (and (string? n) n))
                          (for/first ([k (in-list '(timingTiming timingReference timingDate timingDateTime))]
                                      #:when (hash-has-key? t k))
                            (hash-ref t k))
                          here))
               (of (hashes (hash-ref a 'action '())) here))))))

;; the two kinds decided here, each a code of FHIR's trigger types (generated: cpg/codes.rkt)
(define kind:named-event (string->symbol (code:trigger-type "named-event")))
(define kind:periodic (string->symbol (code:trigger-type "periodic")))

;; named-events : PlanDefinition -> (listof String)   each once, in order
(define (named-events plan)
  (remove-duplicates
   (for/list ([t (in-list (plan-triggers plan))] #:when (and (eq? (trigger-kind t) kind:named-event) (trigger-name t)))
     (trigger-name t))))

(define (periodic-triggers plan)
  (filter (lambda (t) (eq? (trigger-kind t) kind:periodic)) (plan-triggers plan)))

;; unit-seconds : UCUM's units of time that Timing.repeat.periodUnit takes (FHIR's UnitsOfTime)
(define unit-seconds
  (hash "s" 1 "min" 60 "h" 3600 "d" 86400 "wk" 604800 "mo" 2629800 "a" 31557600))

;; interval-seconds : Timing -> Rational | #f
;; the time between two occurrences of a plain repetition (`frequency` times every `period`
;; `periodUnit`), #f for any timing that says more or less than that
(define (interval-seconds timing)
  (define repeat (and (hash? timing) (hash-ref timing 'repeat #f)))
  (and (hash? repeat)
       (null? (remove 'repeat (hash-keys timing)))
       (null? (remove* '(frequency period periodUnit) (hash-keys repeat)))
       (let ([frequency (hash-ref repeat 'frequency 1)]
             [period (hash-ref repeat 'period #f)]
             [unit (hash-ref unit-seconds (hash-ref repeat 'periodUnit #f) #f)])
         (and (exact-positive-integer? frequency) (rational? period) (positive? period) unit
              (/ (* (inexact->exact period) unit) frequency)))))

;; due? : Trigger Moment|#f Moment -> Boolean | 'unknown
;; is a periodic trigger to be considered now, having last been considered at `last` (#f: never)?
;; #f for a trigger that is not periodic: time does not raise it.
(define (due? t last now)
  (cond
    [(not (eq? (trigger-kind t) kind:periodic)) #f]
    [(interval-seconds (trigger-timing t))
     => (lambda (interval) (or (not last) (>= (- now last) interval)))]
    [else 'unknown]))

(module+ test
  (require rackunit)
  (define daily (hasheq 'repeat (hasheq 'frequency 1 'period 1 'periodUnit "d")))
  (define plan
    (hasheq 'resourceType "PlanDefinition"
            'action (list (hasheq 'trigger (list (hasheq 'type "named-event" 'name "order-sign")
                                                 (hasheq 'type "named-event" 'name "order-sign"))
                                  'action (list (hasheq 'trigger (list (hasheq 'type "periodic" 'timingTiming daily)))))
                          (hasheq 'trigger (list (hasheq 'type "named-event" 'name "patient-view")
                                                 (hasheq 'type "data-changed"))))))
  (check-equal? (map trigger-kind (plan-triggers plan)) '(named-event named-event periodic named-event data-changed))
  (check-equal? (map trigger-action (plan-triggers plan)) '((0) (0) (0 0) (1) (1)))
  (check-equal? (named-events plan) '("order-sign" "patient-view"))
  (check-equal? (map trigger-timing (periodic-triggers plan)) (list daily))
  (check-equal? (plan-triggers (hasheq 'resourceType "PlanDefinition")) '())
  ;; intervals
  (check-equal? (interval-seconds daily) 86400)
  (check-equal? (interval-seconds (hasheq 'repeat (hasheq 'frequency 3 'period 1 'periodUnit "d"))) 28800)
  (check-equal? (interval-seconds (hasheq 'repeat (hasheq 'period 0.5 'periodUnit "h"))) 1800)
  (check-false (interval-seconds (hasheq 'repeat (hasheq 'frequency 1 'period 1 'periodUnit "d" 'dayOfWeek '("mon")))))
  (check-false (interval-seconds (hasheq 'repeat (hasheq 'frequency 1 'period 1 'periodUnit "d") 'event '("2026-01-01"))))
  (check-false (interval-seconds (hasheq 'repeat (hasheq 'frequency 1 'period 1 'periodUnit "fortnight"))))
  (check-false (interval-seconds (hasheq 'code (hasheq 'text "daily"))))
  (check-false (interval-seconds "2026-01-01"))
  ;; due
  (define t (car (periodic-triggers plan)))
  (check-true (due? t #f 1000))
  (check-false (due? t 1000 (+ 1000 86399)))
  (check-true (due? t 1000 (+ 1000 86400)))
  (check-false (due? (car (plan-triggers plan)) #f 1000))
  (check-equal? (due? (trigger 'periodic #f (hasheq 'repeat (hasheq 'period 1 'periodUnit "d" 'count 3)) '(0)) #f 0) 'unknown))
