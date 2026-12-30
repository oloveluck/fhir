#!/usr/bin/env bash
# Prints `tag=<v…>`, what this run of the wheels workflow releases, or `tag=` for nothing:
# the version tag that was pushed; or, on main, v<version> when no such tag exists.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${GITHUB_REF:-}" in
  refs/tags/v*) echo "tag=${GITHUB_REF#refs/tags/}"; exit ;;
  refs/heads/main) ;;
  *) echo "tag="; exit ;;
esac

version=$(sed -n 's/^version = "\(.*\)"$/\1/p' clients/python/pyproject.toml)
module=$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' clients/python/src/agentfhir/__init__.py)
if [ -z "$version" ] || [ "$version" != "$module" ]; then
  echo "the versions differ: pyproject.toml says '$version', agentfhir says '$module'" >&2
  exit 1
fi

# a remote that cannot be asked stops the run here, rather than reading as "no such tag"
found=$(git ls-remote --tags origin "refs/tags/v$version")
if [ -n "$found" ]; then echo "tag="; else echo "tag=v$version"; fi
