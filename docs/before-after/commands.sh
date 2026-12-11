#!/bin/bash
# commands.sh <baseline dir> [runs] : whole commands, wall time in ms, the least of `runs` (default 5),
# the baseline and the installed family alternately. A line is  arm <tab> command <tab> ms.
base=$(cd "$1" && pwd); runs=${2:-5}; tmp=$(mktemp -d)
racket -l racket/base -l fhir/package -l fhir/spec-package -l json -e \
  '(define-values (m r ex) (read-package (spec-package-path "hl7.fhir.us.core.tgz")))
   (define j (for/first ([e ex] #:when (equal? (hash-ref (if (pair? e) (cdr e) e) (quote resourceType) #f) "Observation")) (if (pair? e) (cdr e) e)))
   (call-with-output-file (vector-ref (current-command-line-arguments) 0) (lambda (o) (write-json j o)))' "$tmp/observation.json"
cmds=("raco fhirpath --tck r5" "raco fhirpath --tck r4" "raco cql --tck" "raco fml --tck" "raco sql-on-fhir tck"
      "raco fhir-validate $tmp/observation.json --package hl7.fhir.us.core")
ms() { local s=$(date +%s%N); eval "$1" > /dev/null 2>&1; echo $(( ($(date +%s%N) - s) / 1000000 )); }
for c in "${cmds[@]}"; do
  bo=999999; bn=999999
  for r in $(seq 1 $runs); do
    o=$( . "$base/env.sh"; ms "$c" ); n=$(ms "$c")
    [ $o -lt $bo ] && bo=$o; [ $n -lt $bn ] && bn=$n
  done
  printf "old\t%s\t%s\nnew\t%s\t%s\n" "${c/$tmp\//}" $bo "${c/$tmp\//}" $bn
done
rm -rf "$tmp"
