#!/bin/bash
# run.sh <baseline dir> [rounds] > results.tsv : each script on the baseline and on the installed
# family, alternately; a line is  arm <tab> round <tab> what <tab> value <tab> unit.
# `new-optin` is the installed family with the routes that are not defaults switched on.
base=$(cd "$1" && pwd); scripts=$(cd "$(dirname "$0")" && pwd)
( cd "$scripts"; raco make fp.rkt index.rkt validate.rkt views.rkt cql.rkt fml.rkt )
for r in $(seq 1 ${2:-2}); do
  for f in fp index validate views cql fml; do
    ( . "$base/env.sh"; cd "$base/scripts"; racket $f.rkt 2>&1 | sed "s/^/old\t$r\t/" )
    ( cd "$scripts"; racket $f.rkt 2>&1 | sed "s/^/new\t$r\t/" )
    [ $f = views ] && ( cd "$scripts"; SQL_ON_FHIR_ENGINE=ir racket $f.rkt 2>&1 | sed "s/^/new-optin\t$r\t/" )
    [ $f = fml ] && ( cd "$scripts"; FML_ENGINE=ir racket $f.rkt 2>&1 | sed "s/^/new-optin\t$r\t/" )
  done
done
