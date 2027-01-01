#!/usr/bin/env bash
# tools-smoke-test.sh — the standalone tools, run as someone without Racket runs them.
#
#   ./tools-smoke-test.sh [dist-dir]     (default: dist, as ./build-tools.sh writes it)
#
# Each of the fifteen executables is asked for one real piece of work, with a PATH that holds only
# the tools themselves (so no racket and no raco), from a scratch folder outside the source checkout. A line per check: ok, or
# FAIL with what the tool said. Exit 1 when any failed.
set -uo pipefail

dist=$(cd "${1:-dist}" && pwd) || { echo "FAIL  no build at ${1:-dist}"; exit 1; }
bin="$dist/bin"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
failed=0

# run : name expected-regexp command…   the command's output (both streams) must match
run() {
  local name=$1 want=$2; shift 2
  local out
  out=$(env -i PATH="$bin" HOME="$work/home" "$@" 2>&1)
  if grep -Eq -- "$want" <<< "$out"; then echo "ok    $name"
  else echo "FAIL  $name"; echo "      wanted: $want"; sed 's/^/      | /' <<< "$out" | head -12; failed=$((failed + 1)); fi
}
mkdir -p home data

# the tools run with a PATH that holds nothing but themselves: no racket, no raco, whatever the
# machine has installed
if env -i PATH="$bin" /bin/sh -c 'command -v racket || command -v raco' > /dev/null; then
  echo "FAIL  $bin itself holds racket or raco: the tools would not be shown to run without it"; exit 1
fi

cat > data/ann.json <<'EOF'
{"resourceType":"Patient","id":"ann","gender":"female","birthDate":"1980-02-01","name":[{"family":"Lee","given":["Ann"]}]}
EOF
cat > bad.json <<'EOF'
{"resourceType":"Patient","id":"bea","gender":"femme"}
EOF
mkdir -p proj
cat > proj/bp.fsh <<'EOF'
Profile: BloodPressure
Parent: Observation
Id: blood-pressure
* subject 1..1
* efective[x] 1..1
EOF
cat > t.map <<'EOF'
/// url = "http://example.org/StructureMap/m"
/// name = "M"
uses "http://hl7.org/fhir/StructureDefinition/Patient" alias Patient as source
uses "http://hl7.org/fhir/StructureDefinition/Patient" alias Patient as target
group g(source s : Patient, target t : Patient) { s.gender as g -> t.gender = g; }
EOF
cat > t.cql <<'EOF'
library T version '1.0'
using FHIR version '4.0.1'
include FHIRHelpers version '4.0.1'
context Patient
define "Female": Patient.gender = 'female'
EOF
cat > patients.view.json <<'EOF'
{"resourceType":"ViewDefinition","name":"patients","status":"active","resource":"Patient",
 "select":[{"column":[{"name":"id","path":"id"},{"name":"family","path":"name.family.first()"}]}]}
EOF
# a guide with one rule in English, and a stand-in for the coding agent: it writes the rule in Racket
mkdir -p school
printf 'id: example.school\ncanonical: http://example.org/school\nname: School\nversion: 0.1.0\nfhirVersion: 4.0.1\nstatus: draft\n' > school/sushi-config.yaml
printf 'Profile: Pupil\nParent: Patient\nDescription: "A pupil SHALL have a birth date."\n' > school/pupil.fsh
cat > agent.sh <<'EOF'
PATH=/usr/bin:/bin
id=$(grep -oE 's[0-9a-f]{8}' | head -1)
mkdir -p rules tests
cat > rules/pupil.rkt <<RULE
#lang racket/base
(require fhir/store/rule-kit)
(provide type satisfies check)
(define type "Patient")
(define satisfies '("$id"))
(define (check target previous records) (or (hash-has-key? target 'birthDate) "A pupil SHALL have a birth date."))
RULE
echo '[{"statement":"'$id'","write":{"resourceType":"Patient","id":"a"},"expect":"refuse"},{"statement":"'$id'","write":{"resourceType":"Patient","id":"b","birthDate":"2015-01-01"},"expect":"accept"}]' > tests/pupil.json
EOF
# a guide's project as SUSHI and a template leave it, as small as one can be
mkdir -p guide/fsh-generated/resources guide/template/{layouts,translations,scripts}
cat > guide/fsh-generated/resources/ImplementationGuide-g.json <<'EOF'
{"resourceType":"ImplementationGuide","id":"g","url":"http://example.org/ImplementationGuide/g","version":"0.1.0","name":"G","title":"G","status":"draft","packageId":"g","fhirVersion":["4.0.1"],
 "definition":{"resource":[{"reference":{"reference":"Patient/ann"},"name":"Ann","exampleBoolean":true}],
               "page":{"nameUrl":"toc.html","title":"Contents","generation":"html","page":[{"nameUrl":"index.html","title":"Home","generation":"markdown"}]},
               "parameter":[{"code":"path-resource","value":"input/resources"}]}}
EOF
cp data/ann.json guide/fsh-generated/resources/Patient-ann.json
echo '{"defaults":{"Any":{"base":"{{[type]}}-{{[id]}}.html","template-base":"template/layouts/layout-instance.html"}},"extraTemplates":[]}' > guide/template/config.json
echo '{}' | tee guide/template/translations/stringsArtifacts.json > guide/template/translations/stringsBase.json
echo '<grouping xmlns="http://hl7.org/fhir" id="-str-resource" name="Resource"/>' > guide/template/scripts/groupings.txt
printf -- '---\n---\n<html><body>{%% include {{[type]}}-{{[id]}}-json-html.xhtml %%}</body></html>\n' > guide/template/layouts/layout-instance.html

run "ucum: a value in another unit"          '^4000 mg$'                 ucum 4 g mg
run "fhirpath: a path over a resource"       '^Ann$'                      fhirpath 'name.given' data/ann.json
run "cql: a define over a patient"           'Female.*(true|#t)'          cql t.cql --data data/ann.json
run "vcl: an expression to its ValueSet"     '"system": ?"http://loinc.org"' vcl '(http://loinc.org)(4548-4)'
run "fml: a map transforms a resource"       '"gender": ?"female"'        fml t.map --transform data/ann.json
run "fml: check a map"                       'no findings|0 findings'     fml check t.map
run "fsh: check a project"                   'efective. is not an element of Observation' fsh check proj
run "sql-on-fhir: a view over a folder"      'ann,Lee'                    sql-on-fhir run patients.view.json data --format csv
run "fhir: a guide"                          '^# FHIR for agents'         fhir guide fhir
run "fhir: a language's guide"               'Clinical Quality Language'  fhir guide cql
run "fhir-validate: a valid resource"        'All OK'                     fhir-validate data/ann.json
run "fhir-validate: an invalid one"          'femme'                      fhir-validate bad.json
run "fhir-validate: a guide in context"      'All OK|warning|error'       fhir-validate data/ann.json --package hl7.fhir.us.core
run "fhir-tx: expand a value set"            'female'                     fhir-tx expand http://hl7.org/fhir/ValueSet/administrative-gender
run "fhir-server: load, validated"           'loaded 1 resource into'         fhir-server load a.db data --validate
run "fhir-server: read the store with SQL"   'ann'                        fhir-server sql a.db "SELECT id FROM Patient"
run "fhir-server: a guide's gaps"            'no unmet requirement'       fhir-server serve-ig hl7.fhir.us.core --gaps
run "fhir-server: a guide's English, built"    '1 statement: 1 implemented' fhir-server build school -o app --agent '/bin/sh ../agent.sh'
run "fhir-lsp: the languages"                'fsh'                        fhir-lsp languages
run "fhir-lsp: check an FSH file"            'efective. is not an element of Observation' fhir-lsp check proj/bp.fsh
run "fhir-lsp: check a map"                  '^$|no problems|ok'          fhir-lsp check t.map
run "fhir-mcp: a workspace"                  'workspace.yaml'             fhir-mcp init ws
run "fhir-mcp: the tools"                    'stage'                      fhir-mcp tools
run "fhir-mcp: a call"                       'fhirVersion|problems|files' fhir-mcp call check --workspace ws
sleep 4   # the first call started the workspace's warm process: this one is answered by it
run "fhir-mcp: a call to the warm process"   'fhirVersion|problems|files' fhir-mcp call check --workspace ws
# the store: a build that lacked its code opened every fhir.db as no data at all
run "fhir-mcp: a workspace's store, in a session" 'kept: 1'            fhir-mcp call eval --eval --workspace ws "code=(keep! (Patient (id \"ann\") (name (family \"Lee\")))) (printf \"kept: ~a\" (length (resources \"Patient\")))"
run "fhir-api: the functions"                '^compile — '                fhir-api functions
run "fhir-api: one call"                     '"values":\["Lee"\]'          fhir-api call fhirpath '{"expression":"name.family","resource":{"resourceType":"Patient","name":[{"family":"Lee"}]}}'
run "fhir-api: a profile checked"            'is not an element of Patient' fhir-api call compile '{"files":{"p.fsh":"Profile: P\nParent: Patient\n* nmae 1..1\n"}}'
run "fhir-site: a guide's web site"           '[1-9][0-9]* pages rendered' fhir-site build guide -o site
run "fhir-site: a page of it"                'Lee'                        /bin/cat site/site/en/Patient-ann.html
run "a tool's help names the tool, not raco" '^usage: fhir-validate '     fhir-validate --help

if [ "$failed" -eq 0 ]; then echo "all ok: the tools in $bin run without Racket"
else echo "$failed check(s) failed"; exit 1; fi
