# The workspace as a Racket session

The tool `eval` (offered with `raco fhir-mcp --eval`, or alone with `--verbs eval`) and
`raco fhir-mcp repl` at a terminal evaluate Racket over a FHIR workspace. Names, words and data stay
from one call to the next, and every answer is a value: a resource is its JSON, a table a list of
rows. This page is one clinic from a rule to an answer; each block runs after the one before it.
`(help)` is the vocabulary on one page. The languages keep their own guides (`(help 'cql)`,
`(help 'fsh)`), and those call `keep!` "stage and commit".

It is not a sandbox: the code runs with your files and permissions, as a shell's would.

## Patients, in a guide's words

A resource is written in words: the element's name, then what it holds. The types of FHIR are words
from the start; `use` adds a guide's profiles, and what is wrong is said when it is written.

```racket
(use "hl7.fhir.us.core")
(define (person id given family sex born)
  (us-core-patient (id ,id) (identifier (system "http://clinic.example/mrn") (value ,id))
                   (name (given ,given) (family ,family)) (gender ,sex) (birthDate ,born)))
(define people (list (person "dee" "Dee" "Park" "female" "1949-03-12")
                     (person "eli" "Eli" "Novak" "male" "1962-09-30")
                     (person "fay" "Fay" "Ito" "female" "1988-01-05")))
(keep! people #:why "registered at the front desk" #:by "Front desk")
```

A comma puts a computed value in: `(id ,id)`. `(words 'us-core-patient)` says what may be written.

## A rule, enforced

A rule is an FSH profile. Written, it only describes; `enforce!` makes it hold for everything kept
from then on, and says what is stored already that breaks it. It holds for every resource of its
type, so a rule about one kind of Observation says which: `code … implies …`, as here, and no fixed
`code`, which would refuse every other Observation.

```racket
(write! "potassium.fsh" "Profile: ClinicPotassium
Parent: Observation
Id: clinic-potassium
* subject 1..1
* obeys potassium-range

Invariant: potassium-range
Description: \"A potassium (LOINC 2823-3) is between 1 and 12 mmol/L, unless entered in error\"
Severity: #error
Expression: \"(status != 'entered-in-error' and code.coding.exists(system = 'http://loinc.org' and code = '2823-3')) implies (value.ofType(Quantity).exists(code = 'mmol/L' and value >= 1 and value <= 12))\"
")
(enforce! "potassium.fsh")
```

## Results: tried, then kept

```racket
(define (potassium id who day value)
  (Observation (id ,id) (status final)
               (code (coding (system "http://loinc.org") (code "2823-3")) (text "Potassium"))
               (subject (reference ,(string-append "Patient/" who))) (effectiveDateTime ,day)
               (valueQuantity (value ,value) (unit "mmol/L") (system "http://unitsofmeasure.org") (code "mmol/L"))))
(check (potassium "k9" "dee" "2026-03-09" 41))
(keep! (potassium "k1" "dee" "2026-03-01" 5.9) (potassium "k2" "dee" "2026-04-01" 4.8)
       (potassium "k3" "eli" "2026-03-05" 4.1)
       #:why "laboratory report" #:by "Lab")
```

`check` answers what `keep!` would, and writes nothing. `keep!` writes all of what it is given or
none of it.

## Questions

A few resources are asked in Racket; a table in SQL; a rule about each patient in CQL
(`(help 'cql)` has the latest value for each).

```racket
(define results (resources "Observation?code=2823-3&_sort=-date"))
(define (level r) (hash-ref (hash-ref r 'valueQuantity) 'value))
(count (lambda (r) (>= (level r) 5.5)) results)
(for/list ([p (resources "Patient")])
  (define mine (filter (lambda (r) (member (string-append "Patient/" (hash-ref p 'id)) (fhirpath "subject.reference" r))) results))
  (hasheq 'name (car (fhirpath "name.first().given.first() + ' ' + name.first().family" p))
          'potassium (if (null? mine) "never tested" (level (car mine)))))
(sql "SELECT p.id, max(o.valueQuantity.value) AS highest FROM fhir.Patient p JOIN fhir.Observation o ON o.subject.reference = 'Patient/' || p.id GROUP BY p.id")
```

## A correction

Say what changes, and why. The old version stays.

```racket
(keep! "Instance: Observation/k3
* status = #corrected
* valueQuantity.value = 5.1" #:why "typing mistake: 5.1, not 4.1" #:by "Dr Ng")
(history "Observation/k3")
```

Nothing is deleted. A record that should not exist gets the status `entered-in-error` the same way,
which is why the rule above lets that status pass.
