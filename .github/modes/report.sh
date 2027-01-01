#!/usr/bin/env bash
# One table of every scenario by mode, from the OUT folders of run.sh, as Markdown, and under it
# every test that did not pass: each example of an outline, with all it said.
# usage: report.sh RESULTS   RESULTS/{wasm,native,child} are run.sh's OUT folders
#
# A test is one of:
#   pass     every step held
#   FAIL     the server did not do what a step expects of it. FAIL (wording): the step that failed
#            expects a text that only one way of running apps says.
#   NO-APP   a gap in the test's apps: none of this mode's kind can do what the scenario needs, so
#            the product was not asked
#   UNSEEN   every step that could be observed held; something could not be observed
#   EXCEPTION  Wasm only: every step that was asked held; what an exception the project owner
#            approved leaves out (exceptions.tsv) was not asked. Not a pass.
#   FIXTURE  the test's app did not build, or the test lacked what it needs: nothing was asked
#   INFRA    the setup failed, so nothing was compared
# A test stops at its first step that does not hold: the steps after it were not asked.
# A cell of the table is `pass` when every example passed, and otherwise the gravest of them (in
# the order FAIL, FIXTURE, FAIL (wording), NO-APP, UNSEEN, EXCEPTION), with how many did not pass.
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
        # ID, outcome, what the test said on one line, and its name.
        jq -r '.choices[] | [
            (.name | capture("(?<id>ID-[A-Z]+-[0-9]+)").id),
            .observation.stop,
            ((.observation.detail // "") | split("\n") | map(select(length > 0 and (startswith("blood failure") | not))) | join(" ") | gsub("\t"; " ")),
            .name
        ] | @tsv' "$results/$mode/test.json" > "$work/$mode"
    fi
done
rows() { # MODE ID: one line a test of that ID
    awk -F'\t' -v id="$2" '$1 == id' "$work/$1"
}
kind() { # OUTCOME TEXT: what one test that did not complete is
    local unseen_too=${2%%' [not observed:'*}
    unseen_too=${unseen_too%%' [excepted:'*}
    local asked=${2%%' [excepted:'*}
    if grep -qF 'everything else held [not observed:' <<< "$2"; then echo UNSEEN
    elif grep -qF 'everything else held [excepted:' <<< "$2"; then echo EXCEPTION
    elif grep -qE 'no Wasm counterpart|a Wasm app cannot' <<< "$unseen_too"; then echo NO-APP
    elif grep -qE 'build failed|is not set|cannot read [^ ]*[.]wasm' <<< "$2"; then echo FIXTURE
    elif grep -qE "the app's code trapped|main ended without serving|>(Native|WebAssembly)<|says \"(Native|WebAssembly)\" is its kind|guest[.]run" <<< "$asked"; then echo 'FAIL (wording)'
    else echo FAIL
    fi
}
failures() { # MODE ID: every test that did not complete, as KIND<tab>NAME<tab>TEXT
    local id outcome text name
    # Not split by `read` on tabs, which would run an empty text into the name.
    rows "$1" "$2" | while IFS= read -r line; do
        IFS=$'\x1f' read -r id outcome text name <<< "${line//$'\t'/$'\x1f'}"
        [ "$outcome" = Complete ] || printf '%s\t%s\t%s\n' "$(kind "$outcome" "$text")" "$name" "${text:-$outcome}"
    done
}
cell() { # MODE ID
    local all bad worst
    all=$(rows "$1" "$2" | wc -l)
    if [ "$all" -eq 0 ]; then echo INFRA; return; fi
    bad=$(failures "$1" "$2")
    if [ -z "$bad" ]; then echo pass; return; fi
    for worst in FAIL FIXTURE 'FAIL (wording)' NO-APP UNSEEN EXCEPTION; do
        if cut -f1 <<< "$bad" | grep -qxF "$worst"; then break; fi
    done
    if [ "$all" -eq 1 ]; then echo "$worst"; else echo "$worst, $(wc -l <<< "$bad") of $all"; fi
}
echo '## The same scenarios in the three modes'
echo
echo 'Reports only: nothing here blocks a merge. An approved exception is not a pass.'
for mode in wasm native child; do
    [ ! -f "$results/$mode/infrastructure" ] || echo "**Infrastructure failure, $mode:** $(cat "$results/$mode/infrastructure")"
    echo "- Apps of the $mode mode deploy and answer: $(cell "$mode" ID-FIXTURE-00) $(failures "$mode" ID-FIXTURE-00 | cut -f3)"
done
echo
for mode in wasm native child; do
    # Every example of the features, without ID-FIXTURE-00 above; what is neither a pass nor an
    # approved exception failed.
    passed=0 excepted=0 total=0
    while read -r id _; do
        total=$((total + $(rows "$mode" "$id" | wc -l)))
        passed=$((passed + $(rows "$mode" "$id" | awk -F'\t' '$2 == "Complete"' | wc -l)))
        excepted=$((excepted + $(failures "$mode" "$id" | awk -F'\t' '$1 == "EXCEPTION"' | wc -l)))
    done < "$work/scenarios"
    echo "- $mode: $passed passed, $excepted approved exceptions, $((total - passed - excepted)) failed of $total feature examples (ID-FIXTURE-00 is apart, above)"
done
echo
echo '| Scenario | Wasm | In-process native | Child |'
echo '|---|---|---|---|'
: > "$work/failed"
: > "$work/unasked"
: > "$work/gaps"
while read -r id kind; do
    row="| $id |"
    for mode in wasm native child; do
        got=$(cell "$mode" "$id")
        row+=" $got |"
        while IFS=$'\t' read -r one name text; do
            case $one in
                FAIL | FIXTURE | 'FAIL (wording)') into=$work/failed ;;
                NO-APP) into=$work/gaps ;;
                EXCEPTION) continue ;;
                *) into=$work/unasked ;;
            esac
            echo "- $name, $mode, $one: $text" >> "$into"
        done < <(failures "$mode" "$id")
    done
    echo "$row"
done < "$work/scenarios"
echo
echo '### What did not pass'
echo
cat "$work/failed"
echo
echo '### Fixture gaps (NO-APP): not product failures, and not passes'
echo
echo 'No app of the mode can be written to do what these need (a Wasm app has no way to listen, wait,'
echo 'sleep, hold a lock, read a clock or call out), so a stand-in refuses and the test fails at that'
echo 'step. The product was not asked, there or in the steps after it. Each needs the owner'"'"'s decision.'
echo
cat "$work/gaps"
echo
echo '### Approved exceptions (Wasm only), none of them a pass'
echo
echo 'The project owner approved these. Only what the reason names is left out; the rest of each'
echo 'case ran. The result is what that rest did.'
echo
while IFS=$'\t' read -r id _ reason; do
    name=$(awk -F'\t' -v id="$id" 'index($4, id " ") { print $4; exit }' "$work/wasm")
    name=${name#vexxeld.}
    got=$(cell wasm "$id")
    case $got in
        EXCEPTION) rest='the rest held' ;;
        INFRA) rest='not run' ;;
        pass) rest='passed with nothing left out' ;;
        UNSEEN) rest='the rest held where observed; something no exception names was not observed' ;;
        *) rest="the rest did not hold: $got" ;;
    esac
    echo "- ${name:-$id}: $reason Result: $rest."
done < .github/modes/exceptions.tsv
echo
echo '### Not observed, with no exception'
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
