#!/bin/sh
# Builds vexxeld-live and runs the live scenarios against the patched compiler.
# usage: sh live/test.sh DIR COMPILER [--generate] [BLOOD TEST ARGS...]
#   DIR        a scratch folder for the assembled workspace and the program
#   COMPILER   the patched compiler (live/compiler/build.sh)
#   --generate write the scenario tests from the feature file first, and copy them back here
set -eu
live=$(cd "$(dirname "$0")" && pwd)
dir=$1 compiler=$(realpath "$2")
shift 2
sh "$live/workspace.sh" "$dir"
ws=$(cd "$dir/ws" && pwd)
cd "$ws"
blood pkg fetch >/dev/null
if [ "${1:-}" = --generate ]; then
    shift
    blood run livegen.main
    cp pkg/live/scenarios_tests.blood "$live/pkg/live/"
else
    blood run livegen.main -- --check
fi
blood build live.main -o "$ws/vexxeld-live"
export LIVE_BIN="$ws/vexxeld-live" LIVE_COMPILER="$compiler" LIVE_EXAMPLE="$live/examples/greet"
# The native scenarios need a compiler that builds native apps too, as the image's does
# (native/build.sh puts `repo` and the pass beside it).
native=$(dirname "$compiler")
if [ ! -d "$native/repo" ] || [ ! -f "$native/blood_suspend.so" ]; then
    echo "live/test.sh: the compiler builds no native apps; their scenarios are left out" >&2
    set -- --skip-tag native-compiler "$@"
fi
# Each case starts its own compiler and builds cold, about 20 s on a quiet machine: more than the
# runner's 30 s on a slow or busy one.
# A native case builds several versions, minutes each.
BLOOD_TEST_TIMEOUT_MS=${BLOOD_TEST_TIMEOUT_MS:-1800000} blood test pkg/live/scenarios_tests.blood "$@"
