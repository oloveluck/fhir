#!/bin/sh
# install.sh: the FHIR command-line tools as ready-made programs. No Racket, no Java, no sudo.
#
#   curl -fsSL https://raw.githubusercontent.com/oloveluck/fhir/main/install.sh | sh
#
# It downloads the newest release for this system, checks it against the release's SHA256SUMS,
# unpacks it into ~/.local/share/fhir-tools and puts one small launcher a tool in ~/.local/bin.
# Run it again to update. A file of a tool's name that this script did not write is left alone.
#
#   sh install.sh --version v0.1.0     that release, not the newest
#   sh install.sh --uninstall          remove what it installed
#
# FHIR_TOOLS_HOME  where the tools go      (default ~/.local/share/fhir-tools)
# FHIR_TOOLS_BIN   where the launchers go  (default ~/.local/bin)
# FHIR_TOOLS_URL   where the archive and SHA256SUMS are fetched from (default: the GitHub release)
set -eu

repository="https://github.com/oloveluck/fhir"
from_source="$repository#build-from-source"
marker="# written by fhir-tools install.sh"

say() { printf '%s\n' "$*"; }
fail() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

# platform: the name of this system's archive, or a failure that says why there is none
platform() {
  system=$(uname -s) machine=$(uname -m)
  case "$system" in
    Darwin)
      # a shell run under Rosetta calls Apple silicon x86_64
      [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] && machine=arm64
      case "$machine" in
        arm64) echo macos-arm64 ;;
        x86_64) echo macos-x64 ;;
        *) fail "there is no download for macOS on $machine. To build the tools: $from_source" ;;
      esac ;;
    Linux)
      case "$machine" in
        x86_64|amd64) ;;
        *) fail "there is no download for Linux on $machine yet. To build the tools: $from_source" ;;
      esac
      glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}') || glibc=""
      [ -n "$glibc" ] || fail "the download needs glibc 2.35 or newer, and this Linux has another C library. To build the tools: $from_source"
      echo "$glibc" | awk -F. '{exit !($1 > 2 || ($1 == 2 && $2 >= 35))}' ||
        fail "the download needs glibc 2.35 or newer (Ubuntu 22.04, Debian 12, Fedora 36); this system has $glibc. To build the tools: $from_source"
      echo linux-x64 ;;
    *) fail "there is no download for $system (on Windows, use WSL). To build the tools: $from_source" ;;
  esac
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
  else fail "sha256sum or shasum is needed to check the download"; fi
}

ours() { [ -f "$1" ] && grep -qF "$marker" "$1" 2>/dev/null; }

remove_launchers() {
  [ -d "$bin" ] || return 0
  for launcher in "$bin"/*; do if ours "$launcher"; then rm -f "$launcher"; fi; done
}

# a directory is replaced or removed only when it holds the tools
holds_tools() { [ -x "$1/bin/fhir-validate" ] && [ -d "$1/lib" ]; }

# everything is in a function called on the last line: a download cut short runs nothing
main() {
  version=latest uninstall=no
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) [ $# -ge 2 ] || fail "--version needs a release, such as v0.1.0"; version=$2; shift 2 ;;
      --uninstall) uninstall=yes; shift ;;
      -h|--help) say "usage: install.sh [--version <release>] [--uninstall]"; exit 0 ;;
      *) fail "unknown option $1 (usage: install.sh [--version <release>] [--uninstall])" ;;
    esac
  done
  home=${FHIR_TOOLS_HOME:-$HOME/.local/share/fhir-tools}
  bin=${FHIR_TOOLS_BIN:-$HOME/.local/bin}
  case "$home" in /*) ;; *) home=$PWD/$home ;; esac
  case "$bin" in /*) ;; *) bin=$PWD/$bin ;; esac

  if [ -e "$home" ] && ! holds_tools "$home"; then
    fail "$home is there and does not hold the tools; move it, or set FHIR_TOOLS_HOME"
  fi
  if [ "$uninstall" = yes ]; then
    remove_launchers; rm -rf "$home"
    say "removed $home and its launchers in $bin"; exit 0
  fi

  name="fhir-tools-$(platform)" || exit 1
  if [ -n "${FHIR_TOOLS_URL:-}" ]; then url=$FHIR_TOOLS_URL
  elif [ "$version" = latest ]; then url="$repository/releases/latest/download"
  else url="$repository/releases/download/$version"; fi

  # unpacked beside its place, so that it is moved there whole or not at all
  mkdir -p "$(dirname "$home")" "$bin"
  work=$(mktemp -d "$(dirname "$home")/.fhir-tools.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  trap 'exit 1' HUP INT TERM

  say "downloading $name ($version)"
  curl -fsSL --retry 3 -o "$work/SHA256SUMS" "$url/SHA256SUMS" ||
    fail "no release found at $url. To build the tools: $from_source"
  curl -fL --retry 3 --progress-bar -o "$work/$name.tar.gz" "$url/$name.tar.gz" ||
    fail "could not download $url/$name.tar.gz"
  wanted=$(awk -v f="$name.tar.gz" '$2 == f || $2 == "*" f {print $1}' "$work/SHA256SUMS")
  [ -n "$wanted" ] || fail "SHA256SUMS does not list $name.tar.gz; nothing was installed"
  [ "$(sha256 "$work/$name.tar.gz")" = "$wanted" ] ||
    fail "$name.tar.gz is not the file SHA256SUMS lists; nothing was installed"
  tar -xzf "$work/$name.tar.gz" -C "$work"
  holds_tools "$work/$name" || fail "$name.tar.gz does not hold the tools; nothing was installed"

  remove_launchers
  rm -rf "$home"
  mv "$work/$name" "$home"
  installed="" skipped=""
  for tool in "$home"/bin/*; do
    t=$(basename "$tool")
    if [ -e "$bin/$t" ] || [ -L "$bin/$t" ]; then skipped="$skipped $t"; continue; fi
    printf '#!/bin/sh\n%s\nexec "%s" "$@"\n' "$marker" "$tool" > "$bin/$t"
    chmod 755 "$bin/$t"
    installed="$installed $t"
  done

  say "installed$([ -f "$home/VERSION" ] && printf ' %s' "$(cat "$home/VERSION")") in $bin:"
  say " $installed"
  [ -z "$skipped" ] || say "left alone, because $bin already has a file of that name:$skipped (run those from $home/bin)"
  case ":$PATH:" in
    *":$bin:"*) say "try: fhir-validate --help" ;;
    *) say "$bin is not on your PATH. Add this line to your shell's profile, then open a new terminal:"
       say "  export PATH=\"$bin:\$PATH\"" ;;
  esac
}

main "$@"
