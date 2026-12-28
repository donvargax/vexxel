#!/usr/bin/env bash
# Runs the README's quick start as written, then checks that the sample app answers, that the
# control door wants the key, and that the server never wrote the key to its log. It takes the
# names, ports and volume the quick start uses, and stops before doing anything when the container,
# the volume or hello.wasm is already there: what it removes at the end is what it made.
#
# The key is only ever in files: nothing here may expand it into a command, which a trace shows.
set -euo pipefail
cd "$(dirname "$0")/../.."
quickstart=$(sed -n '/^<!-- quick-start -->$/,/^```$/p' README.md | sed '1,2d;$d')
if [ -z "$quickstart" ]; then echo "README.md has no quick start" >&2; exit 1; fi
there=
if docker container inspect vexxel >/dev/null 2>&1; then there+=' the container vexxel,'; fi
if docker volume inspect vexxel-data >/dev/null 2>&1; then there+=' the volume vexxel-data,'; fi
if [ -e hello.wasm ]; then there+=' the file hello.wasm,'; fi
if [ -n "$there" ]; then echo "already there, left alone:${there%,}" >&2; exit 1; fi
# The quick start's own temporary folder, where it copies the key, is made inside this one.
scratch=$(mktemp -d)
finish() {
    status=$?
    if [ "$status" != 0 ]; then docker logs vexxel >&2 || true; fi
    docker rm -f vexxel >/dev/null 2>&1 || true
    docker volume rm vexxel-data >/dev/null 2>&1 || true
    rm -f hello.wasm
    rm -rf "$scratch"
}
trap finish EXIT
# -v prints the lines as written, not what they expand to.
TMPDIR=$scratch bash -euvo pipefail -c "$quickstart"
answer=$(curl -sS -o - -w '\n%{http_code}' "http://127.0.0.1:${VEXXEL_PORT:-8080}/hello")
echo "GET /hello: $answer"
[ "$answer" = $'hi\n200' ]
control="127.0.0.1:${VEXXEL_CONTROL_PORT:-8081}"
docker cp vexxel:/data/vexxel/tls/ca.pem "$scratch/ca.pem"
docker cp vexxel:/data/vexxel/key "$scratch/key"
status=$(curl -sS -o /dev/null -w '%{http_code}' --cacert "$scratch/ca.pem" "https://$control/control/apps")
echo "GET /control/apps without the key: $status"
[ "$status" = 401 ]
if curl -sS "http://$control/control/apps" >/dev/null 2>&1; then echo "plain HTTP was answered" >&2; exit 1; fi
echo "plain HTTP: no answer"
docker logs vexxel > "$scratch/log" 2>&1
if grep -qF -f "$scratch/key" "$scratch/log"; then echo "the key is in the server's log" >&2; exit 1; fi
echo "the key is not in the log"
