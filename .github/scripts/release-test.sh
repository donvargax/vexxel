#!/usr/bin/env bash
# Runs release.sh against a fake docker and a fake gh, in a repository of its own whose remote is a
# folder: nothing is published anywhere. It also holds ci.yml's release job to every other job.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL=$work/gitconfig GIT_CONFIG_SYSTEM=/dev/null
git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main

# The fakes. $FAKE holds what a registry and GitHub would: an image per tag, a note per release.
mkdir -p "$work/bin"
cat >"$work/bin/docker" <<'FAKE_DOCKER'
#!/usr/bin/env bash
set -euo pipefail
key() { printf %s "$1" | tr '/:' '__'; }
case $1 in
  tag) cp "$FAKE/local/$(key "$2")" "$FAKE/local/$(key "$3")" ;;
  pull) cp "$FAKE/remote/$(key "${@: -1}")" "$FAKE/local/$(key "${@: -1}")" ;;
  push)
    if [[ $2 == *:${FAIL_PUSH:-none} ]]; then echo "denied" >&2; exit 1; fi
    cp "$FAKE/local/$(key "$2")" "$FAKE/remote/$(key "$2")"
    echo "${2##*:}: digest: sha256:$(sha256sum <"$FAKE/local/$(key "$2")" | cut -d' ' -f1) size: 1"
    ;;
  *) echo "fake docker: $*" >&2; exit 2 ;;
esac
FAKE_DOCKER
cat >"$work/bin/gh" <<'FAKE_GH'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'api --paginate') ls "$FAKE/releases" ;;
  'release create')
    if [ -n "${FAIL_RELEASE:-}" ]; then echo "HTTP 500" >&2; exit 1; fi
    tag=$3
    git ls-remote --exit-code origin "refs/tags/$tag" >/dev/null
    [ ! -e "$FAKE/releases/$tag" ]
    while [ "$1" != --notes-file ]; do shift; done
    cp "$2" "$FAKE/releases/$tag"
    ;;
  *) echo "fake gh: $*" >&2; exit 2 ;;
esac
FAKE_GH
chmod +x "$work/bin/docker" "$work/bin/gh"
export PATH=$work/bin:$PATH GITHUB_REPOSITORY=Owner/App
unset GITHUB_STEP_SUMMARY

failed=0
check() { # WHAT WANTED GOT
  if [ "$2" = "$3" ]; then
    echo "ok: $1"
  else
    printf 'FAIL: %s: wanted "%s", got "%s"\n' "$1" "$2" "$3"
    failed=1
  fi
}

# A fresh repository, registry and release list, with one commit: what 0.1.0 came from.
start() {
  rm -rf "$work/origin" "$work/repo" "$work/fake"
  export FAKE=$work/fake
  mkdir -p "$FAKE/local" "$FAKE/remote" "$FAKE/releases"
  git init -q --bare "$work/origin"
  git clone -q "$work/origin" "$work/repo" 2>/dev/null
  cd "$work/repo"
  commit 'docs: the start'
  RELEASE_BASELINE=$(git rev-parse HEAD)
  export RELEASE_BASELINE
}
commit() { git commit -q --allow-empty -m "$1"; git push -q origin HEAD:main; }
# Runs the release of a commit, with an image made from it; says ok or failed.
release() {
  git checkout -q "${1:-main}"
  echo "image of $(git rev-parse HEAD)" >"$FAKE/local/vexxel_local"
  if bash "$here/release.sh" >"$work/log" 2>&1; then echo ok; else echo failed; fi
  git checkout -q main
}
tags() { git ls-remote --tags origin | sed 's|.*refs/tags/||' | sort -V | paste -sd' '; }
releases() { find "$FAKE/releases" -type f -printf '%f\n' | sort -V | paste -sd' '; }
images() { find "$FAKE/remote" -type f -printf '%f\n' | sed 's/.*_//' | sort -V | paste -sd' '; }
holds() { sed 's/image of //' "$FAKE/remote/ghcr.io_owner_app_$1"; }

# Numbering, from the untagged 0.1.0.
start
commit 'fix: one'
fix=$(git rev-parse HEAD)
check 'a fix releases' ok "$(release)"
check 'a fix raises the patch' v0.1.1 "$(tags)"
check 'the release is made' v0.1.1 "$(releases)"
check 'the image and latest are pushed' '0.1.1 latest' "$(images)"
check 'the version is that commit' "$fix" "$(holds 0.1.1)"
check 'latest is that commit' "$fix" "$(holds latest)"
check 'the notes name the commit' 1 "$(grep -c "Built and tested from commit $fix" "$FAKE/releases/v0.1.1")"
check 'the notes list the fix' 1 "$(grep -c '^- fix: one' "$FAKE/releases/v0.1.1")"
check 'the notes leave out what 0.1.0 had' 0 "$(grep -c 'the start' "$FAKE/releases/v0.1.1" || true)"
rule=$(sed -n '/^Versions:/,$p' "$FAKE/releases/v0.1.1" | paste -sd' ')
check 'the notes say how versions are numbered' \
  'Versions: before 1.0.0, a feature or a breaking change raises the minor number. From 1.0.0, a breaking change raises the major number and a feature the minor number. A fix, a performance change, a refactor or a revert raises the patch number. Other changes make no release.' \
  "$rule"
# What calls for no release, after a release.
quiet() { # MESSAGE
  commit "$1"
  check "${1%%$'\n'*}: passes" ok "$(release)"
  check "${1%%$'\n'*}: publishes nothing" 'v0.1.1|v0.1.1|0.1.1 latest' "$(tags)|$(releases)|$(images)"
  check "${1%%$'\n'*}: says so" 1 "$(grep -c '^No commit since v0.1.1 calls for a release' "$work/log")"
}
quiet 'docs: a page'
quiet 'ci: a job'
quiet 'chore: a tidy'
quiet 'build: a pin'
quiet 'test: a case'
quiet 'Let a route pause'
check 'latest stays on the fix' "$fix" "$(holds latest)"
commit 'feat(host): two'
release >/dev/null
check 'a feature raises the minor' 'v0.1.1 v0.2.0' "$(tags)"
check 'the notes cover what had no release' 1 "$(grep -c '^- docs: a page' "$FAKE/releases/v0.2.0")"
commit 'perf: three'
release >/dev/null
check 'a performance change raises the patch' v0.2.1 "$(git describe --tags)"
commit 'refactor: three'
release >/dev/null
check 'so does a refactor' v0.2.2 "$(git describe --tags)"
commit 'revert: three'
release >/dev/null
check 'so does a revert' v0.2.3 "$(git describe --tags)"
commit 'refactor!: four'
release >/dev/null
check 'a breaking change raises the minor before 1.0' v0.3.0 "$(git describe --tags)"
commit $'chore: five\n\nBREAKING CHANGE: the flag is gone'
release >/dev/null
check 'so does a breaking footer' v0.4.0 "$(git describe --tags)"
check 'which the notes list as breaking' 1 "$(grep -c '^## Breaking changes' "$FAKE/releases/v0.4.0")"
commit 'feat: six'
commit 'docs: seven'
release >/dev/null
check 'a feature under later commits counts' v0.5.0 "$(git describe --tags)"
commit 'docs: eight'
commit 'fix: nine'
commit 'ci: ten'
release >/dev/null
check 'a fix among quiet commits raises the patch' v0.5.1 "$(git describe --tags)"
commit 'fix: eleven'
commit 'feat: twelve'
commit 'fix: thirteen'
release >/dev/null
check 'the largest change decides' v0.6.0 "$(git describe --tags)"
git tag v1.0.0 && git push -q origin v1.0.0
commit 'ci: after 1.0'
release >/dev/null
check 'from 1.0.0 too, ci releases nothing' 1 "$(grep -c '^No commit since v1.0.0 calls for a release' "$work/log")"
commit 'feat!: fourteen'
release >/dev/null
check 'from 1.0.0 a breaking change raises the major' v2.0.0 "$(git describe --tags)"

# Nothing but quiet commits since the untagged 0.1.0.
start
commit 'ci: one'
check 'quiet commits after 0.1.0 pass' ok "$(release)"
check 'and publish and tag nothing' '||' "$(tags)|$(releases)|$(images)"

# A failed push or release, run again.
start
commit 'fix: one'
check 'a refused image push fails' failed "$(FAIL_PUSH=0.1.1 release)"
check 'and makes no release' '' "$(releases)"
check 'and no latest' '' "$(images)"
check 'its rerun releases' ok "$(release)"
check 'with the same version' v0.1.1 "$(tags)"
commit 'fix: two'
check 'a refused release fails' failed "$(FAIL_RELEASE=1 release)"
check 'and latest stays' "$(git rev-parse HEAD^)" "$(holds latest)"
release >/dev/null
check 'its rerun makes the release' 'v0.1.1 v0.1.2' "$(releases)"
commit 'fix: three'
check 'a refused latest fails' failed "$(FAIL_PUSH=latest release)"
check 'its rerun passes' ok "$(release)"
check 'and moves latest' "$(git rev-parse HEAD)" "$(holds latest)"

# Reruns and order.
start
commit 'fix: older'
older=$(git rev-parse HEAD)
commit 'fix: newer'
newer=$(git rev-parse HEAD)
release "$newer" >/dev/null
check 'a rerun of a released commit passes' ok "$(release "$newer")"
check 'and makes nothing more' 'v0.1.1|v0.1.1' "$(tags)|$(releases)"
check 'an older run finishing later passes' ok "$(release "$older")"
check 'and publishes nothing' 'v0.1.1|0.1.1 latest' "$(tags)|$(images)"
check 'so latest stays on the newer' "$newer" "$(holds latest)"
commit 'fix: third'
third=$(git rev-parse HEAD)
release >/dev/null
release "$newer" >/dev/null
check 'a rerun of an older release leaves latest' "$third" "$(holds latest)"

# A release left unfinished when the next commit comes.
start
commit 'feat: unfinished'
unfinished=$(git rev-parse HEAD)
FAIL_PUSH=0.2.0 release >/dev/null
commit 'fix: next'
release >/dev/null
check 'its number is not taken again' 'v0.2.0 v0.2.1' "$(tags)"
check 'the next notes cover it' 1 "$(grep -c '^- feat: unfinished' "$FAKE/releases/v0.2.1")"
check 'its late rerun passes' ok "$(release "$unfinished")"
check 'and publishes nothing' v0.2.1 "$(releases)"

# A release left unfinished when a quiet commit comes.
start
commit 'feat: unfinished'
unfinished=$(git rev-parse HEAD)
FAIL_PUSH=0.2.0 release >/dev/null
commit 'ci: quiet'
check 'a quiet commit does not finish it' ok "$(release)"
check 'nor publish anything' '|' "$(releases)|$(images)"
check 'its own rerun does' ok "$(release "$unfinished")"
check 'with its number' v0.2.0 "$(releases)"

# ci.yml: the release job waits for every other job, and runs on a push to main only.
ci=$here/../workflows/ci.yml
jobs=$(sed -n '/^jobs:/,$s/^  \([a-z0-9_-]*\):$/\1/p' "$ci" | grep -vx release | sort | paste -sd' ')
needs=$(sed -n '/^  release:$/,$s/^    needs: \[\(.*\)\]$/\1/p' "$ci" | tr -d ' ' | tr , '\n' | sort | paste -sd' ')
check 'the release job needs every other job' "$jobs" "$needs"
check 'and runs on a push to main only' "    if: github.event_name == 'push' && github.ref == 'refs/heads/main'" \
  "$(sed -n '/^  release:$/,$p' "$ci" | grep '^    if:')"

exit "$failed"
