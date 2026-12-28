#!/usr/bin/env bash
# Runs fake tests: those `blood test` lists as starting no process. No program is built.
#
#   On a pull request (GITHUB_EVENT_NAME=pull_request, on GitHub's merge commit): the tests
#   tagged smoke and those that reach a changed .blood file. All of them when a manifest or the
#   lock changed, or when no fake test is tagged smoke.
#   Otherwise: all of them, less those a receipt ($RECEIPT, a list of names) says passed.
#
# The names it ran, or was spared by the receipt's absence, go to $PASSED when that is set.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The names in a listing. Exit 2 is blood's "no test matches" (or one file of several that no
# test reaches, the others still listed); any other failure stops the script.
list() {
  local rc=0
  blood test --list --json "$@" > "$work/list.json" || rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then cat "$work/list.json" >&2; return "$rc"; fi
}

list
jq -r '.choices[] | select(.process | not) | .name' "$work/list.json" | sort -u > "$work/fake"

if [ "${GITHUB_EVENT_NAME:-}" = pull_request ]; then
  list --tag smoke
  jq -r '.choices[].name' "$work/list.json" | sort -u | comm -12 "$work/fake" - > "$work/smoke"
  # HEAD is GitHub's merge of the pull request into its base, its first parent. A file where only
  # @tag lines changed is not touched: a tag changes no test's behaviour.
  changed=()
  while IFS= read -r file; do
    if git diff -I'^@tag\(' HEAD^1 HEAD -- "$file" | grep '^@@' >/dev/null; then changed+=("$file"); fi
  done < <(git diff --name-only --diff-filter=d HEAD^1 HEAD -- '*.blood' ':!*package.blood' ':!workspace.blood')
  if [ ! -s "$work/smoke" ] || ! git diff --quiet HEAD^1 HEAD -- '*package.blood' workspace.blood package.lock; then
    cp "$work/fake" "$work/picked"
  else
    : > "$work/reaching"
    # --all-reaching: callers in other packages too.
    if [ "${#changed[@]}" -gt 0 ]; then
      list --all-reaching "${changed[@]}"
      jq -r '.choices[].name' "$work/list.json" > "$work/reaching"
    fi
    sort -u "$work/smoke" "$work/reaching" | comm -12 "$work/fake" - > "$work/picked"
  fi
elif [ -n "${RECEIPT:-}" ] && [ -f "$RECEIPT" ]; then
  sort -u "$RECEIPT" | comm -23 "$work/fake" - > "$work/picked"
else
  cp "$work/fake" "$work/picked"
fi

echo "$(wc -l < "$work/picked") of $(wc -l < "$work/fake") fake tests to run." |
  tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
args=()
while IFS= read -r name; do args+=(-k "$name"); done < "$work/picked"
if [ "${#args[@]}" -gt 0 ]; then
  # The server scenarios run real app modules, built but never run as programs.
  bash "$(dirname "$0")/build-guests.sh" "$work/guests"
  GUESTS_DIR=$work/guests blood test --exact "${args[@]}"
fi
if [ -n "${PASSED:-}" ]; then cp "$work/picked" "$PASSED"; fi
