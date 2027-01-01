#!/usr/bin/env bash
# One table of every scenario by mode, from the OUT folders of run.sh, as Markdown.
# usage: report.sh RESULTS   RESULTS/{wasm,native,child} are run.sh's OUT folders
#
# A scenario's cell is one of:
#   pass     every step held
#   FAIL     the server did not do what a step expects of it. FAIL (wording): the step that failed
#            expects a text that only one way of running apps says.
#   NO-APP   no app of this mode's kind can do what the scenario needs, so it was not asked
#   UNSEEN   every step that could be observed held; something could not be observed
#   FIXTURE  the test's app did not build, or the test lacked what it needs: nothing was asked
#   INFRA    the setup failed, so nothing was compared
# A scenario stops at its first step that does not hold: the steps after it were not asked.
set -euo pipefail
cd "$(dirname "$0")/../.."
results=${1:?usage: report.sh RESULTS}
features=pkg/vexxeld/features
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# ID, and `fake` for a scenario the repository's other runs ask only of fakes.
awk '/^ *@ID-/ { id = $1; sub(/^@/, "", id); print id, (/@only-in-process/ ? "fake" : "built") }' "$features"/*.feature > "$work/scenarios"
for mode in wasm native child; do
    : > "$work/$mode"
    if [ -f "$results/$mode/test.json" ]; then
        # ID, outcome, and what the test said, on one line.
        jq -r '.choices[] | [
            (.name | capture("(?<id>ID-[A-Z]+-[0-9]+)").id),
            .observation.stop,
            ((.observation.detail // "") | split("\n") | map(select(length > 0 and (startswith("blood failure") | not))) | join(" ") | gsub("\t"; " "))
        ] | @tsv' "$results/$mode/test.json" > "$work/$mode"
    fi
done
failure() { # MODE ID: the first row that did not complete, as OUTCOME<tab>TEXT
    awk -F'\t' -v id="$2" '$1 == id { seen = 1; if ($2 != "Complete") { print $2 "\t" $3; exit } } END { if (!seen) print "absent\t" }' "$work/$1"
}
cell() { # MODE ID
    if [ ! -s "$work/$1" ]; then echo INFRA; return; fi
    local bad
    bad=$(failure "$1" "$2")
    local unseen_too=${bad%%' [not observed:'*}
    if [ -z "$bad" ]; then echo pass
    elif [ "${bad%%$'\t'*}" = absent ]; then echo INFRA
    elif grep -qF 'everything else held [not observed:' <<< "$bad"; then echo UNSEEN
    elif grep -qE 'no Wasm counterpart|a Wasm app cannot' <<< "$unseen_too"; then echo NO-APP
    elif grep -qE 'build failed|is not set|cannot read [^ ]*[.]wasm' <<< "$bad"; then echo FIXTURE
    elif grep -qE "the app's code trapped|main ended without serving|>(Native|WebAssembly)<|says \"(Native|WebAssembly)\" is its kind|guest[.]run" <<< "$bad"; then echo 'FAIL (wording)'
    else echo FAIL
    fi
}
echo '## The same scenarios in the three modes'
echo
echo 'Reports only: nothing here blocks a merge. No exception has been approved.'
for mode in wasm native child; do
    [ ! -f "$results/$mode/infrastructure" ] || echo "**Infrastructure failure, $mode:** $(cat "$results/$mode/infrastructure")"
    echo "- Apps of the $mode mode deploy and answer: $(cell "$mode" ID-FIXTURE-00) $(failure "$mode" ID-FIXTURE-00 2>/dev/null | cut -f2 | head -c 600)"
done
echo
echo '| Scenario | Wasm | In-process native | Child |'
echo '|---|---|---|---|'
: > "$work/failed"
: > "$work/unasked"
while read -r id kind; do
    row="| $id |"
    for mode in wasm native child; do
        got=$(cell "$mode" "$id")
        row+=" $got |"
        case $got in
            pass | INFRA) continue ;;
            FAIL | FIXTURE) into=$work/failed ;;
            *) into=$work/unasked ;;
        esac
        why=$(failure "$mode" "$id")
        outcome=${why%%$'\t'*} text=${why#*$'\t'}
        echo "- $id, $mode, $got: ${text:-$outcome}" | cut -c1-500 >> "$into"
    done
    echo "$row"
done < "$work/scenarios"
echo
echo '### What did not pass'
echo
cat "$work/failed"
echo
echo '### Exceptions asked for, none approved'
echo
cat "$work/unasked"
echo
echo 'Only this comparison asks these of a built server; elsewhere they meet fakes:'
awk '$2 == "fake" { printf "- %s\n", $1 }' "$work/scenarios"
echo
echo '### Tests of app behaviour that are not in this comparison'
echo
echo '- live/pkg/live/features: changing, trying and publishing an app in the live store.'
echo '- pkg/vexxel/features: `vexxel deploy`, rollback and trust, from the command.'
echo '- .github/scripts/image-test.sh: the README'"'"'s quick start against the image: a child process that'
echo '  crashes is replaced, a reply streams and is cut short, a rollback and a restart keep serving.'
echo '- pkg/apps and pkg/vexxeld test files beside the features: checks, limits, data and queues in parts.'
