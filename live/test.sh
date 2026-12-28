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
blood test pkg/live/scenarios_tests.blood "$@"
