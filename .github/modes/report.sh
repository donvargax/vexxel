#!/usr/bin/env bash
# One table of every scenario by mode, from the OUT folders of run.sh, as Markdown.
# usage: report.sh RESULTS   RESULTS/{wasm,native,child} are run.sh's OUT folders
#
# A scenario's cell is one of:
#   pass     every step held
#   FAIL     the server did not do what a step expects of it
#   FIXTURE  the test could not ask the question: no app of this mode's kind for it, or it did not
#            build. It says nothing about the server's behaviour either way.
#   INFRA    the setup failed, so nothing was compared
set -euo pipefail
cd "$(dirname "$0")/../.."
results=${1:?usage: report.sh RESULTS}
features=pkg/vexxeld/features
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# ID, then `process` for a scenario with a built variant or `only-in-process`, then `native-source`
# when its steps deploy a native app, which has no Wasm packaging.
awk '
    function flush() { if (id != "") print id, (only ? "only-in-process" : "built"), (native ? "native-source" : "guests"); id = "" }
    /^ *@ID-/ { flush(); id = $1; sub(/^@/, "", id); only = /@only-in-process/; native = 0; next }
    /^Feature:/ { flush() }
    /a native app/ { native = 1 }
    END { flush() }
' "$features"/*.feature > "$work/scenarios"
for mode in wasm native child; do
    : > "$work/$mode"
    if [ -f "$results/$mode/test.json" ]; then
        # ID, outcome, and the first line that says what was missing.
        jq -r '.choices[] | [
            (.name | capture("(?<id>ID-[A-Z]+-[0-9]+)").id),
            .observation.stop,
            ((.observation.detail // "") | split("\n") | map(select(length > 0 and (startswith("blood failure") | not))) | .[0] // "")
        ] | @tsv' "$results/$mode/test.json" > "$work/$mode"
    fi
done
cell() { # MODE ID KIND
    if [ ! -s "$work/$1" ]; then echo INFRA; return; fi
    # Every row of an outline must pass.
    local bad
    bad=$(awk -F'\t' -v id="$2" '$1 == id { seen = 1; if ($2 != "Complete") { print $2 "\t" $3; exit } } END { if (!seen) print "absent\t" }' "$work/$1")
    if [ -z "$bad" ]; then echo pass
    elif [ "${bad%%$'\t'*}" = absent ]; then echo INFRA
    elif [ "$1" = wasm ] && [ "$3" = native-source ]; then echo FIXTURE
    elif grep -qE 'build failed|did not start|cannot start|is not set' <<< "$bad"; then echo FIXTURE
    else echo FAIL
    fi
}
echo '## The same scenarios in the three modes'
echo
echo 'Reports only: nothing here blocks a merge. No exception has been approved.'
for mode in wasm native child; do
    [ ! -f "$results/$mode/infrastructure" ] || echo "**Infrastructure failure, $mode:** $(cat "$results/$mode/infrastructure")"
done
echo
echo '| Scenario | Wasm | In-process native | Child |'
echo '|---|---|---|---|'
: > "$work/details"
while read -r id built kind; do
    [ "$built" = built ] || continue
    row="| $id |"
    for mode in wasm native child; do
        got=$(cell "$mode" "$id" "$kind")
        row+=" $got |"
        if [ "$got" = FAIL ] || [ "$got" = FIXTURE ]; then
            why=$(awk -F'\t' -v id="$id" '$1 == id && $2 != "Complete" { print ($3 != "" ? $3 : $2); exit }' "$work/$mode")
            echo "- $id, $mode, $got: ${why:0:400}" >> "$work/details"
        fi
    done
    echo "$row"
done < "$work/scenarios"
echo
echo '### What did not pass'
echo
cat "$work/details"
echo
echo '### Not run in any mode'
echo
echo 'These scenarios exist only against fakes in process, so no mode is tested by them:'
awk '$2 == "only-in-process" { printf "- %s\n", $1 }' "$work/scenarios"
echo
echo 'Not in this set either: the live edit scenarios (live/pkg/live/features) and the command'"'"'s (pkg/vexxel/features).'
