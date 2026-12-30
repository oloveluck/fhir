#!/usr/bin/env bash
# test-install.sh: install.sh, run against an archive of this machine's tools.
#
#   release/test-install.sh <fhir-tools-platform.tar.gz>
#
# In a scratch home: a file that is not ours is left alone, a damaged archive installs nothing, the
# tools run from their launchers, installing twice is an update, and uninstalling leaves nothing.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
archive=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/release" "$work/home with space/.local/bin"
ln -s "$archive" "$work/release/$(basename "$archive")"
export HOME="$work/home with space" FHIR_TOOLS_URL="file://$work/release"
unset FHIR_TOOLS_HOME FHIR_TOOLS_BIN
bin="$HOME/.local/bin" tools="$HOME/.local/share/fhir-tools"
sum() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; exit 1; fi; }

echo "mine" > "$bin/cql"
echo "$(printf '0%.0s' {1..64})  $(basename "$archive")" > "$work/release/SHA256SUMS"
check "an archive that is not the one listed is refused" '! sh "$root/install.sh" > "$work/log" 2>&1 && grep -q "nothing was installed" "$work/log"'
check "and leaves nothing behind" '[ ! -e "$tools" ] && [ "$(ls -A "$bin")" = cql ] && [ -z "$(ls -A "$HOME/.local/share")" ]'
(cd "$work/release" && sum "$(basename "$archive")" > SHA256SUMS)
sh "$root/install.sh"
check "a file of a tool's name is left alone" '[ "$(cat "$bin/cql")" = mine ]'
rm "$bin/cql"
sh "$root/install.sh" > "$work/log" 2>&1
check "installing again updates, and links what was left out" '[ -x "$bin/cql" ] && [ "$(ls "$bin" | wc -l)" -eq "$(ls "$tools/bin" | wc -l)" ]'
echo '{"resourceType":"Patient","gender":"femle"}' > "$work/patient.json"
check "a tool runs from its launcher" 'env -i HOME="$HOME" PATH="$bin:/usr/bin:/bin" fhir-validate --format text "$work/patient.json" > "$work/log" 2>&1; [ $? -eq 1 ] && grep -q "did you mean .female" "$work/log"'
check "a path over a resource" '[ "$(cd "$work"; env -i HOME="$HOME" PATH="$bin:/usr/bin:/bin" fhirpath gender patient.json)" = femle ]'
sh "$root/install.sh" --uninstall
check "uninstalling leaves nothing" '[ ! -e "$tools" ] && [ -z "$(ls -A "$bin")" ]'
echo "all ok: install.sh installs, updates and removes the tools"
