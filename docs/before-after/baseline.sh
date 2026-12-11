#!/bin/bash
# baseline.sh <dir> : the family as it was before the Core IR work (the last commits of 2026-12-09),
# checked out side by side under <dir> and compiled, with <dir>/env.sh the environment that puts it
# ahead of the installed packages (collection paths come before package links). Run from the directory
# that holds the repositories (fhir, fhirpath, cql, fml, sql-on-fhir, vcl).
set -e
out=$(mkdir -p "$1" && cd "$1" && pwd); here=$(pwd); scripts=$(cd "$(dirname "$0")" && pwd)
while read repo commit; do
  mkdir -p "$out/$repo"; (cd "$here/$repo" && git archive "$commit") | tar -x -C "$out/$repo"
done <<'COMMITS'
fhir 6fcba61
fhirpath b855491
cql 759f12d
fml 7e4d815
sql-on-fhir c54c3ad
vcl 8c5cee4
COMMITS
# one root a package of the `fhir` collection (a collection is spliced across roots), one for the rest
mkdir -p "$out/roots"/{a,b,c,d,e}
ln -sfn "$out/fhir/fhir" "$out/roots/a/fhir"; ln -sfn "$out/fhir/fhir-tx" "$out/roots/b/fhir"
ln -sfn "$out/fhir/fhir-validation" "$out/roots/c/fhir"; ln -sfn "$out/fhir/fhir-server" "$out/roots/d/fhir"
for r in fhirpath cql fml sql-on-fhir vcl; do ln -sfn "$out/$r" "$out/roots/e/$r"; done
echo "export PLTCOLLECTS=\"$out/roots/a:$out/roots/b:$out/roots/c:$out/roots/d:$out/roots/e:\"" > "$out/env.sh"
# the scripts, compiled against the baseline in a copy of their own (a compiled file knows one tree)
rm -rf "$out/scripts"; mkdir "$out/scripts"; cp "$scripts"/*.rkt "$out/scripts/"
( . "$out/env.sh"; cd "$out/scripts"; raco make fp.rkt index.rkt validate.rkt views.rkt cql.rkt fml.rkt )
# and the commands commands.sh times (a module not compiled is compiled at every start)
( . "$out/env.sh"; cd "$out"; raco make fhirpath/cli.rkt fhirpath/tests/run-r5.rkt fhirpath/tests/run-r4.rkt cql/cli.rkt \
    cql/tests/run.rkt fml/cli.rkt fml/tests/run.rkt sql-on-fhir/cli.rkt sql-on-fhir/tests/run.rkt sql-on-fhir/operations.rkt \
    fhir/fhir-validation/validate-cli.rkt )
echo "baseline in $out"
