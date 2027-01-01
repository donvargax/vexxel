#!/usr/bin/env bash
# Runs every scenario of pkg/vexxeld against the built server in one mode, inside the image of
# image.sh. The scenarios, their steps and what they expect are the same in every mode; only the
# server's flag and each app's packaging differ (steps_tests.blood).
#
# usage: run.sh wasm|native|child OUT
#   OUT/test.json         what `blood test` found, one entry a scenario
#   OUT/infrastructure    why nothing could be compared, when the setup failed
# Exit 0 when the scenarios ran, whatever they found; 3 when they could not run.
set -euo pipefail
mode=${1:?usage: run.sh wasm|native|child OUT}
mkdir -p "${2:?usage: run.sh wasm|native|child OUT}"
out=$(cd "$2" && pwd)
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -f "$out/infrastructure" "$out/test.json" "$out/test.log"
step() {
    local name=$1
    shift
    echo "== $name"
    if ! "$@" >"$out/$name.log" 2>&1; then
        tail -n 60 "$out/$name.log"
        echo "$name failed" >"$out/infrastructure"
        echo "INFRASTRUCTURE FAILURE ($mode): $name" >&2
        exit 3
    fi
}
# The scenarios that in this repository run only against fakes (@only-in-process) get a variant
# against the built server here, in a copy, so that the comparison asks them too.
mkdir "$work/src"
tar -c --exclude=./.git --exclude=./.blood . | tar -x -C "$work/src"
cd "$work/src"
sed -i 's/ @only-in-process//' pkg/vexxeld/features/*.feature
cp .github/modes/fixtures_tests.blood .github/modes/unseen_tests.blood pkg/vexxeld/
step packages blood pkg fetch
step generate blood run vexxeldgen.main
# A step that cannot observe something in a mode records it and goes on (steps_tests.blood). Each
# scenario then ends by failing if any did; without that wiring such a step fails at once.
wire() {
    local tests=pkg/vexxeld/scenarios_tests.blood calls
    calls=$(grep -cE 'try \{ sc_[a-z0-9_]+\(mut bdd_at\)\? \} catch' "$tests")
    sed -i -E -e 's/try \{ (sc_[a-z0-9_]+\(mut bdd_at\)\?) \} catch \{/try { \1\n observed_all()? } catch {/' \
        -e 's/bdd_failure = "\$bdd_at: \$msg"/bdd_failure = "$bdd_at: $msg${unseen_note()}"/' "$tests"
    [ "$calls" -gt 0 ] && [ "$(grep -c 'observed_all()? } catch' "$tests")" = "$calls" ] || return 1
    # The approved exceptions are Wasm's alone: each listed scenario is told its group, and only
    # the steps of that group leave anything out (excepted in steps_tests.blood).
    [ "$mode" = wasm ] || return 0
    local id group function
    while IFS=$'\t' read -r id group _; do
        function=sc_$(tr 'A-Z-' 'a-z_' <<<"$id")
        sed -i -E "s/try \{ ($function\(mut bdd_at\)\?)/try { Driver.keep(\"except\", \"$group\")\n \1/" "$tests"
        grep -A1 "Driver.keep(\"except\", \"$group\")" "$tests" | grep -q "$function(" || { echo "no scenario $id"; return 1; }
    done <.github/modes/exceptions.tsv
}
step wire wire
export VEXXEL_UNSEEN=continue
step server blood build vexxeld.main -o "$work/vexxeld"
step guests bash .github/scripts/build-guests.sh "$work/guests"
devour() { bash .github/scripts/fetch-devour.sh "$work/devour" >"$work/devour.path"; }
step devour devour
export VEXXELD_BIN=$work/vexxeld GUESTS_DIR=$work/guests TWINS_DIR=$PWD/testdata/twins VEXXEL_MODE=$mode
DEVOUR_BIN=$(cat "$work/devour.path")
export DEVOUR_BIN
unset NATIVE_DIR PROCS_DIR
case $mode in
wasm) step wasm-twins bash .github/modes/build-wasm-twins.sh "$work/guests" ;;
native)
    step native-compiler env COMPILER=/opt/blood-suspend sh native/build.sh "$work/native"
    export NATIVE_DIR=$work/native
    ;;
child)
    step child-toolchain env COMPILER=/opt/blood-live sh native/procs.sh "$work/procs"
    export PROCS_DIR=$work/procs
    ;;
*) echo "run.sh: no mode $mode" >&2; exit 2 ;;
esac
# The scenarios' code must compile before a failure can mean anything about a mode.
step scenarios-compile blood test pkg/vexxeld --tag binary --list
echo "== scenarios ($mode)"
# No cached verdicts: the modes differ only in the environment. The timeout is full-tests.sh's for
# native builds, the same in every mode.
BLOOD_NO_VERDICT_CACHE=1 BLOOD_TEST_TIMEOUT_MS=${BLOOD_TEST_TIMEOUT_MS:-1800000} \
    blood test pkg/vexxeld --tag binary --format=json >"$out/test.json" 2>"$out/test.log" || true
if ! jq -e '.picked > 0 and (.refusals | length) == 0' "$out/test.json" >/dev/null; then
    tail -n 40 "$out/test.log"
    echo "blood test ran no scenario" >"$out/infrastructure"
    echo "INFRASTRUCTURE FAILURE ($mode): blood test ran no scenario" >&2
    exit 3
fi
jq -r '"\(.passed) passed, \(.failed) failed of \(.picked) picked"' "$out/test.json"
