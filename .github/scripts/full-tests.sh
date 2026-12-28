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
blood test ${skip[@]+"${skip[@]}"}
