#!/usr/bin/env bash
# Runs the README's quick start as written, then checks that the sample app answers. It takes the
# names, ports and volume the quick start uses, so run it where they are free.
set -euo pipefail
cd "$(dirname "$0")/../.."
quickstart=$(sed -n '/^<!-- quick-start -->$/,/^```$/p' README.md | sed '1,2d;$d')
if [ -z "$quickstart" ]; then echo "README.md has no quick start" >&2; exit 1; fi
finish() {
    status=$?
    if [ "$status" != 0 ]; then docker logs vexxel >&2 || true; fi
    docker rm -f vexxel >/dev/null 2>&1 || true
    docker volume rm vexxel-data >/dev/null 2>&1 || true
    rm -f hello.wasm
}
trap finish EXIT
bash -euxo pipefail -c "$quickstart"
answer=$(curl -sS -o - -w '\n%{http_code}' http://127.0.0.1:8080/hello)
echo "GET /hello: $answer"
[ "$answer" = $'hi\n200' ]
