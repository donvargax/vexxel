#!/usr/bin/env bash
# On Linux, builds every program and runs every test, in process and against the programs. A
# package with `entry:` in its package.blood is a program, and its path is in <PACKAGE>_BIN.
# Elsewhere the server (pkg/apps and pkg/vexxeld) does not build, so this builds the vexxel command
# alone, runs it (cli-test.sh) and runs its package's tests that need no server: all but those
# tagged binary. Tests there tagged linux are skipped too, and on Windows those tagged posix.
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
if [ "$(uname -s)" != Linux ]; then
  blood build vexxel.main -o "$bins/vexxel$exe"
  bash "$(dirname "$0")/cli-test.sh" "$bins/vexxel$exe"
  blood test pkg/vexxel --skip-tag binary "${skip[@]}"
  exit
fi
for manifest in pkg/*/package.blood; do
  name=$(basename "$(dirname "$manifest")")
  case $name in *gen) continue ;; esac
  entry=$(sed -n 's/^ *entry: *"\([^"]*\)".*/\1/p' "$manifest")
  [ -n "$entry" ] || continue
  blood build "$entry" -o "$bins/$name$exe"
  export "$(printf %s "$name" | tr 'a-z.-' 'A-Z__')_BIN=$bins/$name$exe"
done
# The server scenarios' apps, and the collector they send to.
guests=$bins/guests
bash "$(dirname "$0")/build-guests.sh" "$guests"
devour=$(bash "$(dirname "$0")/fetch-devour.sh" "${DEVOUR_DIR:-$bins/devour}")
if command -v cygpath >/dev/null; then guests=$(cygpath -m "$guests"); fi
export GUESTS_DIR=$guests DEVOUR_BIN=$devour
# The scenarios that build native apps need the compiler of native/build.sh, in NATIVE_DIR.
[ -n "${NATIVE_DIR:-}" ] || skip+=(--skip-tag native-compiler)
# The scenarios of `vexxel trust` need certutil (libnss3-tools), on a store in a folder of their own.
command -v certutil >/dev/null || { echo "no certutil: the scenarios tagged certutil are skipped"; skip+=(--skip-tag certutil); }
blood test ${skip[@]+"${skip[@]}"}
