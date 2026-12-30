#!/usr/bin/env bash
# On Linux, builds every program and runs every test, in process and against the programs. A
# package with `entry:` in its package.blood is a program, and its path is in <PACKAGE>_BIN.
# Elsewhere the server (pkg/apps and pkg/vexxeld) does not build, so this builds the vexxel command
# alone, runs it (cli-test.sh) and runs its package's tests that need no server: all but those
# tagged binary. Tests there tagged linux are skipped too, and on Windows those tagged posix.
#
# On Linux, those tagged native-compiler run after the rest, and only with NATIVE_DIR, a compiler
# such as .github/actions/native-compiler leaves: the server's, then the live way's.
# NATIVE_LLVM_BIN, the LLVM it was built with, goes first on PATH for them. With NATIVE_DIR its
# compiler builds the server too, as the image's does.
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
native=${NATIVE_DIR:-}
native_path=${NATIVE_LLVM_BIN:+$NATIVE_LLVM_BIN:}$PATH
for manifest in pkg/*/package.blood; do
  name=$(basename "$(dirname "$manifest")")
  case $name in *gen) continue ;; esac
  entry=$(sed -n 's/^ *entry: *"\([^"]*\)".*/\1/p' "$manifest")
  [ -n "$entry" ] || continue
  if [ "$name" = vexxeld ] && [ -n "$native" ]; then
    PATH=$native_path "$native/blood" build "$entry" -o "$bins/$name$exe"
  else
    blood build "$entry" -o "$bins/$name$exe"
  fi
  export "$(printf %s "$name" | tr 'a-z.-' 'A-Z__')_BIN=$bins/$name$exe"
done
# The server scenarios' apps, and the collector they send to.
guests=$bins/guests
bash "$(dirname "$0")/build-guests.sh" "$guests"
devour=$(bash "$(dirname "$0")/fetch-devour.sh" "${DEVOUR_DIR:-$bins/devour}")
if command -v cygpath >/dev/null; then guests=$(cygpath -m "$guests"); fi
export GUESTS_DIR=$guests DEVOUR_BIN=$devour
# The scenarios of `vexxel trust` need certutil (libnss3-tools), on a store in a folder of their own.
command -v certutil >/dev/null || { echo "no certutil: the scenarios tagged certutil are skipped"; skip+=(--skip-tag certutil); }
# With NATIVE_DIR set the server takes native apps, so the rest run without it.
unset NATIVE_DIR
blood test ${skip[@]+"${skip[@]}"} --skip-tag native-compiler
if [ -n "$native" ]; then
  script=$(dirname "$0")/native-compiler.sh
  bash "$script" memory "after the other tests"
  started=$SECONDS
  # A native case builds several versions of an app, past blood test's 30 s default: the 30
  # minutes live/test.sh gives its own.
  PATH=$native_path NATIVE_DIR=$native BLOOD_TEST_TIMEOUT_MS=${BLOOD_TEST_TIMEOUT_MS:-1800000} \
    blood test ${skip[@]+"${skip[@]}"} --tag native-compiler
  PATH=$native_path sh live/test.sh "$bins/live" "$native/blood" --tag native-compiler
  echo "native tests: ran in $((SECONDS - started)) s"
  bash "$script" memory "after the native tests"
fi
