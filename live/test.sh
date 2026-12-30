#!/bin/sh
# Builds vexxeld-live and runs the live scenarios against the compiler.
# usage: sh live/test.sh DIR COMPILER [--generate] [BLOOD TEST ARGS...]
#   DIR        a scratch folder for the assembled workspace and the program
#   COMPILER   the compiler (native/build.sh): it builds vexxeld-live too, as the image's server is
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
"$compiler" build live.main -o "$ws/vexxeld-live"
export LIVE_BIN="$ws/vexxeld-live" LIVE_COMPILER="$compiler" LIVE_EXAMPLE="$live/examples/greet"
# The native scenarios need a compiler that builds native apps too, as the image's does
# (native/build.sh puts `repo` and the shim beside it).
dir_of_compiler=$(dirname "$compiler")
native=
if [ -d "$dir_of_compiler/repo" ] && [ -f "$dir_of_compiler/shim.so" ]; then
    native=1
else
    echo "live/test.sh: the compiler builds no native apps; their scenarios are left out" >&2
fi
# Each case starts its own compiler and builds cold, about 20 s on a quiet machine: more than the
# runner's 30 s on a slow or busy one. A native case builds several versions, about two minutes
# each on 16 quiet cores and over four on a busy machine.
others=${BLOOD_TEST_TIMEOUT_MS:-180000}
natives=${BLOOD_TEST_TIMEOUT_MS:-1800000}
suite=pkg/live/scenarios_tests.blood
if [ $# != 0 ]; then
    # What was asked for, in one run.
    [ -n "$native" ] || set -- --skip-tag native-compiler "$@"
    BLOOD_TEST_TIMEOUT_MS=$natives blood test $suite "$@"
    exit
fi
BLOOD_TEST_TIMEOUT_MS=$others blood test $suite --skip-tag native-compiler
# Alone: a native build beside them slows the writes that other cases time against a try.
[ -z "$native" ] || BLOOD_TEST_TIMEOUT_MS=$natives blood test $suite --tag native-compiler
