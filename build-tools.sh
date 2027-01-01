#!/usr/bin/env bash
# build-tools.sh — the family's command-line tools as standalone executables that run without Racket.
#
#   ./build-tools.sh [out-dir] [tool…]  (default: dist, every tool; with names, those tools only)
#
# Run it once on a machine with Racket and the family's packages installed (README: "Build from
# source"); copy out-dir anywhere — it needs no Racket. Each tool whose package is installed is
# built from the module its `raco` command runs, with `raco exe`, and the tools are gathered with
# `raco distribute` into out-dir/bin (the executables) and out-dir/lib (the runtime they share).
#
# The tools' modules are NOT embedded in the executables: they are compiled files in one directory
# the tools share (out-dir/lib/plt/<tool>/collects; `raco exe --collects-dest`), each loaded when it
# is first required. An embedded module is read when the process starts, wanted or not, and a tool
# embeds two to three thousand: one FHIRPath answer took 0.6 s embedded and 0.45 s this way, which
# is what the installed command takes. The files those modules read at run time (guides, data
# models, bundled libraries, a SQLite built for the store) are put beside them by
# fhir/standalone (the foundation's module of that name), which also writes the test submodules
# out of the copied modules.
#
# A tool loads some modules by name at run time — the FHIR version towers, the languages' editor
# support, optional features — so those are named explicitly (++lib, the third column below).
# The HL7 packages from fhir-spec go to out-dir/share/fhir-packages, where the tools look for them
# beside the executable (fhir/spec-package; FHIR_PACKAGE_PATH names more directories).
#
# ./tools-smoke-test.sh [out-dir] then asks each executable for one real piece of work with a PATH
# that holds only the tools: run it after a build (it found `fhir guide` missing its guides).
#
# Not in the executables: the conformance runners (--tck, tck) and the generators (regen, check,
# fetch), which read the source checkout, and anything that loads a .rkt file of yours (a
# `#lang sql-on-fhir` view, a `#lang fhir/capability` app) — those are for Racket.
set -euo pipefail

out=${1:-dist}
shift || true
only=("$@")                       # the tools to build; none named: all of them
wanted() {
  [ ${#only[@]} -eq 0 ] && return 0
  local t; for t in "${only[@]}"; do [ "$t" = "$1" ] && return 0; done
  return 1
}
work=$(mktemp -d)
# keep the exit status: macOS's bash 3.2 ended a failed build with the trap's 0
trap 'status=$?; rm -rf "$work"; exit $status' EXIT
# on Windows (Git Bash) `raco exe` writes <name>.exe, and `raco distribute` puts the executables
# at the top of out-dir, not in out-dir/bin
exe=""
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) exe=".exe" ;; esac

towers="fhir/r4/schemas fhir/r5/schemas"
languages="fsh/support cql/support fml/support vcl/support fhirpath/support ucum/support"
# what fhir-mcp's workspace loads by name: each language's workspace support
workspaces="fsh/workspace fsh/ig-workspace cql/workspace fml/workspace vcl/workspace fhirpath/workspace sql-on-fhir/workspace ucum/guide fhir/capability/guide-text"
# what the CQL engine loads by name: the ModelInfo reader, for models given as ModelInfo documents
cqlmodels="cql/model/modelinfo-xml"
# the last two: what fhir/expression loads by name, the evaluators of FHIR's Expression languages
operations="fhir/sd/operations fhir/conformance/operations fhir/terminology/operations fml/operations cql/measure cql/operations sql-on-fhir/operations fhir/mcp/crmi fhir/questionnaire/operations fhir/reasoning/operations fhirpath/expression cql/expression"
store="fhir/store/fhir-sqlite fhir/store/ig-server fhir/store/load fhir/store/fhir-engine fhir/store/measure fhir/http/server"

# what the hub (fhir-mcp's, which the function server is built on) loads by name beside the languages
hub="fml/project fml/print fsh/compile fsh/decompile fsh/ig fsh/instance-of fsh/project sql-on-fhir/compile fhir/store/bulk fhir/store/bundle fhir/store/census fhir/store/data-source fhir/store/ig-params fhir/package fhir/sd/sd-index fhir/conformance/validate"

# what `eval` (fhir/mcp/eval) loads by name: the languages of the session's namespace, its own
# vocabulary, and what that asks for when first used
session="racket/base racket/list racket/string racket/match fhir/mcp/session fhir/mcp/eval fhir/ig/guide fhir/ig/describe fhirpath/parser/parse fhirpath/eval fhirpath/render fhir/serialize/from-json fhir/result/result"

# tool | the module its raco command runs | the modules it loads by name
tools=(
  "ucum|ucum/cli|"
  "fhirpath|fhirpath/cli|$towers fhir/r6/types"
  "cql|cql/cli|$cqlmodels"
  "vcl|vcl/cli|"
  "fml|fml/cli|$towers fhir/r6/types fhir/conformance/validate"
  "fsh|fsh/cli|$towers fhir/r6/types fml/project $store"
  "sql-on-fhir|sql-on-fhir/cli|$towers sql-on-fhir/operations sql-on-fhir/workspace"
  "fhir|fhir/cli|fhir/r6/types $towers fhir/sd/sd-index fhir/sd/snapshot fhir/mcp/resources fhir/package-fetch fhir/package-set fhir/ig/guide fhir/ig/describe fhir/suggest $workspaces"
  "fhir-validate|fhir/validate-cli|$towers fhir/r6/types"
  "fhir-tx|fhir/tx-cli|$towers fhir/r6/types fhir/capability/operations fhir/terminology/operations fhir/http/server"
  # a server generated from a guide loads the operations it may serve by name (store/ig-server.rkt
  # `operation-modules`), and the evaluators their expressions ask; `build` and a build served load
  # store/build.rkt and what it asks by name
  "fhir-server|fhir/server-cli|$towers fhir/r6/schemas fhir/r6/types fhir/store/ig-params fhir/spec-package fhir/package-set fhir/conformance/validate fhir/sd/sd-index fhir/store/ig-plan fml/operations cql/operations fhir/questionnaire/operations fhir/reasoning/operations fhirpath/expression cql/expression fhir/store/build fhir/auth/authority fhir/auth/compartment fhir/package cql/fhir-values fhir/reasoning/defined-operation $store"
  "fhir-lsp|fhir/lsp-cli|$towers $languages fml/project"
  "fhir-site|fhir/site/cli|$towers fhir/r6/types fhir/terminology/service"
  "fhir-mcp|fhir/mcp-main|fhir/mcp-cli fhir/mcp-daemon $towers fhir/r6/types $workspaces $cqlmodels $hub $operations $store $session"
  # the function server (clients/python's wheel carries this one): the hub's languages and
  # operations, and the store behind a `data` that names one
  "fhir-api|fhir/api-cli|$towers fhir/r6/types $workspaces $cqlmodels $hub $operations $store $session"
)

# installed? : module-path -> status   the module's source file exists in an installed collection
installed() {
  racket -l racket/base -e "(exit (if (file-exists? (resolved-module-path-name (module-path-index-resolve (module-path-index-join '$1 #f)))) 0 1))" 2>/dev/null
}

built=()
for entry in "${tools[@]}"; do
  IFS='|' read -r name module libs <<< "$entry"
  wanted "$name" || continue
  if ! installed "$module"; then echo "skip $name ($module is not installed)"; continue; fi
  embed=()
  for lib in $libs; do installed "$lib" && embed+=(++lib "$lib"); done
  printf '#lang racket/base\n(require (submod fhir/standalone-names install) (submod %s main))\n' "$module" > "$work/$name.rkt"
  echo "build $name"
  # fhir/standalone-names first: its help then says `fsh`, not `raco fsh`
  # ${a[@]+…}: an empty array is an unbound variable to macOS's bash 3.2 under set -u
  raco exe --collects-dest "$work/collects" ${embed[@]+"${embed[@]}"} -o "$work/$name" "$work/$name.rkt"
  built+=("$work/$name$exe")
done

# a module named only at run time (a lazy require) is not always among the copied ones: add what
# the copied modules name and the directory lacks, until nothing is lacking
printf '#lang racket/base\n' > "$work/named.rkt"
for round in 1 2 3 4 5 6; do
  named=$(racket -l- fhir/standalone --missing "$work/collects")
  [ -z "$named" ] && break
  echo "named at run time: $(echo $named)"
  more=(); for lib in $named; do more+=(++lib "$lib"); done
  raco exe --collects-dest "$work/collects" "${more[@]}" -o "$work/named" "$work/named.rkt"
done
if [ -n "$(racket -l- fhir/standalone --missing "$work/collects")" ]; then
  echo "modules named at run time are still missing after six rounds" >&2; exit 1
fi

rm -rf "$out"
raco distribute ++collects-copy "$work/collects" "$out" "${built[@]}"
# the one collects directory of the build (raco distribute names it after the first tool)
collects=$(find "$out/lib/plt" -mindepth 2 -maxdepth 2 -type d -name collects | head -1)
racket -l- fhir/standalone "$collects"

core=$(racket -l racket/base -e '(display (collection-file-path "hl7.fhir.r5.core.tgz" "fhir-spec" #:fail (lambda (_) "")))')
if [ -n "$core" ] && [ -f "$core" ]; then
  mkdir -p "$out/share/fhir-packages"
  cp "$(dirname "$core")"/*.tgz "$out/share/fhir-packages/"
  echo "packages: $(ls "$out/share/fhir-packages" | wc -l) from fhir-spec into $out/share/fhir-packages"
else
  echo "packages: fhir-spec is not installed; set FHIR_PACKAGE_PATH to a directory of FHIR packages (.tgz) when running the tools"
fi
if [ -d "$out/bin" ]; then echo "done: $out/bin has ${#built[@]} tools"; else echo "done: $out has ${#built[@]} tools"; fi
