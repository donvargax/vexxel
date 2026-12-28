#!/usr/bin/env bash
# Builds every program and runs every test, in process and against the programs. A package with
# `entry:` in its package.blood is a program, and its path is in <PACKAGE>_BIN. Tests tagged
# linux are skipped elsewhere, and on Windows those tagged posix too.
set -euo pipefail
bins=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/bins.XXXXXX")
trap 'rm -rf "$bins"' EXIT
exe=
skip=()
case $(uname -s) in
  Linux) ;;
  Darwin) skip=(--skip-tag linux) ;;
  *) exe=.exe skip=(--skip-tag linux --skip-tag posix) ;; # Git for Windows' bash
esac
for manifest in pkg/*/package.blood; do
  name=$(basename "$(dirname "$manifest")")
  case $name in *gen) continue ;; esac
  entry=$(sed -n 's/^ *entry: *"\([^"]*\)".*/\1/p' "$manifest")
  [ -n "$entry" ] || continue
  blood build "$entry" -o "$bins/$name$exe"
  export "$(printf %s "$name" | tr 'a-z.-' 'A-Z__')_BIN=$bins/$name$exe"
done
# The server scenarios' apps, and the collector they send to (Linux only).
guests=$bins/guests
bash "$(dirname "$0")/build-guests.sh" "$guests"
devour=$(bash "$(dirname "$0")/fetch-devour.sh" "${DEVOUR_DIR:-$bins/devour}")
if command -v cygpath >/dev/null; then guests=$(cygpath -m "$guests"); fi
export GUESTS_DIR=$guests DEVOUR_BIN=$devour
# The scenarios that build native apps need the compiler of native/build.sh, in NATIVE_DIR.
[ -n "${NATIVE_DIR:-}" ] || skip+=(--skip-tag native-compiler)
blood test ${skip[@]+"${skip[@]}"}
