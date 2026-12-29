#!/usr/bin/env bash
# Runs the built vexxel command (the first argument) on what needs no server: the rows of
# ID-CLI-DEPLOY-07 in pkg/vexxel/features/deploy.feature except `rollback ghost`, and those of
# ID-CLI-TRUST-06 in trust.feature, with the same statuses and lines. For macOS and Windows, where the server does not build; Linux runs the
# scenarios against the built programs instead.
set -euo pipefail
vexxel=$1
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cli.XXXXXX")
trap 'rm -rf "$work"' EXIT
printf nope > "$work/key"
unset VEXXEL_SERVER VEXXEL_CA
export VEXXEL_KEY_FILE=$work/key
failed=0

# check STATUS TEXT ARGUMENT...
check() {
  local want=$1 text=$2 rc=0 out
  shift 2
  out=$("$vexxel" "$@" 2>&1) || rc=$?
  if [ "$rc" -eq "$want" ] && [[ $out == *"$text"* ]]; then
    echo "ok: vexxel $*"
  else
    printf 'FAIL: vexxel %s: exit %s, wanted %s and "%s"\n%s\n' "$*" "$rc" "$want" "$text" "$out"
    failed=1
  fi
}

check 75 'cannot reach' list --server https://127.0.0.1:1
check 80 'is not HTTPS' list --server http://127.0.0.1:1
check 80 'key.unreadable' list --key-file /nowhere --json
check 80 'folder.invalid' deploy /nowhere --json
check 80 'app.name-invalid' rollback Bad_Name --json
check 80 'args.missing' deploy --json
check 80 'unknown flag: --bogus' list --bogus
check 80 '--server needs a value' list --server
check 75 'cannot reach' trust --server https://127.0.0.1:1
check 80 'is not HTTPS' trust --server http://127.0.0.1:1
check 80 'unexpected argument: me' trust me
check 80 'trust takes no --app' trust --app web
check 81 'command.unknown' frobnicate --json
check 0 'usage: vexxel deploy FOLDER' --help
check 0 'vexxel 0.1.0' --version
exit "$failed"
