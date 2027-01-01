#!/usr/bin/env bash
# Builds the image as the README's "from source" says, then runs its quick start as written on that
# image, the live edit that follows it included, then checks that
# the sample app answers, at its hostname on port 443 too, that the edit is served and is still there after a restart, that no
# process in the container runs as root, that Devour holds the app's log, that the
# control door wants the key, and that the server never wrote the key to its log. It takes the
# names, ports and volume the quick start uses, and stops before doing anything when the container,
# the volume or hello.wasm is already there: what it removes at the end is what it made.
#
# The key is only ever in files: nothing here may expand it into a command, which a trace shows.
set -euo pipefail
cd "$(dirname "$0")/../.."
block() { sed -n "/^<!-- $1 -->\$/,/^\`\`\`\$/p" README.md | sed '1,2d;$d'; }
source=$(block from-source)
quickstart=$(block quick-start)
live=$(block live-quick-start)
children=$(block child-processes)
if [ -z "$source" ] || [ -z "$quickstart" ] || [ -z "$live" ] || [ -z "$children" ]; then
    echo "README.md lacks the source build or the quick start" >&2
    exit 1
fi
quickstart=$source$'\n'$quickstart$'\n'$live
there=
if docker container inspect vexxel >/dev/null 2>&1; then there+=' the container vexxel,'; fi
for volume in vexxel-data vexxel-procs-data; do
    if docker volume inspect "$volume" >/dev/null 2>&1; then there+=" the volume $volume,"; fi
done
if [ -e hello.wasm ]; then there+=' the file hello.wasm,'; fi
if [ -n "$there" ]; then echo "already there, left alone:${there%,}" >&2; exit 1; fi
# The quick start's own temporary folder, where it copies the key, is made inside this one.
scratch=$(mktemp -d)
finish() {
    status=$?
    if [ "$status" != 0 ]; then docker logs vexxel >&2 || true; fi
    # `gap`'s two loops, when the script ends while they still ask.
    [ -z "${probes:-}" ] || kill $probes 2>/dev/null || true
    docker rm -f vexxel >/dev/null 2>&1 || true
    docker volume rm vexxel-data vexxel-procs-data >/dev/null 2>&1 || true
    rm -f hello.wasm
    rm -rf "$scratch"
}
trap finish EXIT
# -v prints the lines as written, not what they expand to.
TMPDIR=$scratch bash -euvo pipefail -c "$quickstart"
answer=$(curl -sS -o - -w '\n%{http_code}' "http://127.0.0.1:${VEXXEL_PORT:-8080}/hello")
echo "GET /hello: $answer"
[ "$answer" = $'hi\n200' ]
# At the app's hostname, for a client that trusts the hostnames' authority alone. The quick start does
# not publish port 443, so the container is asked at its own address, which a Linux host reaches.
docker cp vexxel:/data/vexxel/hostnames/ca.pem "$scratch/hostnames.pem"
address=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' vexxel)
answer=$(curl -sS --cacert "$scratch/hostnames.pem" --resolve "hello.localhost:443:$address" https://hello.localhost/)
echo "GET https://hello.localhost/: $answer"
[ "$answer" = hi ]
# Every process in the container, by its real, effective, saved and file system user: none is root.
processes=$(docker exec vexxel bash -c 'for p in /proc/[0-9]*; do
    uid=$(sed -n "s/^Uid:[[:space:]]*//p" "$p/status" 2>/dev/null | tr "\t" " ")
    cmd=$(tr "\0" " " 2>/dev/null < "$p/cmdline")
    if [ -n "$uid" ]; then echo "uid $uid: $cmd"; fi
done')
echo "$processes"
for wanted in 'devour serve' 'devour web' 'vexxeld serve' '/opt/vexxel/compiler/blood --truth-serve'; do
    grep -qF ": $wanted " <<< "$processes" || { echo "not running: $wanted" >&2; exit 1; }
done
if grep -qE '^uid ([0-9]+ )*0[ :]' <<< "$processes"; then echo "a process runs as root" >&2; exit 1; fi
echo "no process runs as root"
# The server's user reads the whole compiler folder, whatever modes its files came with.
unreadable=$(docker exec vexxel find /opt/vexxel/compiler ! -readable -print)
[ -z "$unreadable" ] || { echo "the server's user cannot read: $unreadable" >&2; exit 1; }
logs=$(docker exec vexxel devour logs --data-dir /data/devour --service hello)
echo "$logs"
grep -qw hi <<< "$logs" || { echo "Devour does not hold the sample app's log" >&2; exit 1; }
echo "Devour holds the sample app's log"
control="127.0.0.1:${VEXXEL_CONTROL_PORT:-8081}"
docker cp vexxel:/data/vexxel/tls/ca.pem "$scratch/ca.pem"
docker cp vexxel:/data/vexxel/key "$scratch/key"
status=$(curl -sS -o /dev/null -w '%{http_code}' --cacert "$scratch/ca.pem" "https://$control/control/apps")
echo "GET /control/apps without the key: $status"
[ "$status" = 401 ]
if curl -sS "http://$control/control/apps" >/dev/null 2>&1; then echo "plain HTTP was answered" >&2; exit 1; fi
echo "plain HTTP: no answer"
greet() { curl -sS "http://127.0.0.1:${VEXXEL_PORT:-8080}/greet/ana"; }
answer=$(greet)
echo "GET /greet/ana: $answer"
[ "$answer" = 'hello there, ana' ]
# The same volume, a new start: the edit is still served, and the store takes another one.
docker restart vexxel >/dev/null
control_api() {
    curl -sS --cacert "$scratch/ca.pem" -H @"$scratch/header" "$@"
}
{ printf 'Authorization: Bearer '; cat "$scratch/key"; } > "$scratch/header"
control_api --retry 30 --retry-delay 1 --retry-all-errors -o /dev/null "https://$control/control/apps"
answer=$(greet)
echo "after a restart, GET /greet/ana: $answer"
[ "$answer" = 'hello there, ana' ]
again='{"base":"","targets":["greetcore"],"ops":[{"kind":"update","file":"greetcore/text.blood","label":"pub fn greeting","after":"","text":"pub fn greeting() -> str { \"still here, \" }\n"}]}'
control_api --data-binary "$again" "https://$control/control/more/publish"
answer=$(greet)
echo "after another publish, GET /greet/ana: $answer"
[ "$answer" = 'still here, ana' ]
docker logs vexxel > "$scratch/log" 2>&1
if grep -qF -f "$scratch/key" "$scratch/log"; then echo "the key is in the server's log" >&2; exit 1; fi
echo "the key is not in the log"
# Apps as child processes: the README's block as written, then what it claims.
public="http://127.0.0.1:${VEXXEL_PORT:-8080}"
port=${VEXXEL_PORT:-8080} control=${VEXXEL_CONTROL_PORT:-8081} image=vexxel:local keep=$scratch \
    TMPDIR=$scratch bash -euvo pipefail -c "$children" | tee "$scratch/children"
is() { # WHAT GOT WANTED
    echo "$1: $2"
    [ "$2" = "$3" ] || { echo "wanted $1: $3" >&2; exit 1; }
}
# The block's calls answer with an error as readily as with success: each must have done its work.
grep -qE '(^| )passed=1( |$)' "$scratch/children" || { echo "the try did not pass" >&2; exit 1; }
if grep -qE '^(conflict|unchecked_path|no package)|deployment failed' "$scratch/children"; then
    echo "a call of the child-processes block was refused" >&2
    exit 1
fi
header_of() { curl -sS -D - -o /dev/null "$public/web/ana" | tr -d '\r' | sed -n "s/^$1: //ip"; }
web() { curl -sS "$public/web/ana"; }
is "in a process of its own" "$(web)" 'howdy, ana'
pid=$(header_of x-child-pid)
[ -n "$pid" ] || { echo "no x-child-pid: the app is not in a process of its own" >&2; exit 1; }
is "the same process again" "$(header_of x-child-pid)" "$pid"
# The reply streams: its first bytes come well before its last, 2 s later.
times=$(curl -sS -N -o /dev/null -w '%{time_starttransfer} %{time_total}' "$public/stream/slow/2")
echo "stream: first byte and end after $times s"
awk '{ exit !($1 < 1 && $2 >= 2) }' <<< "$times"
# A process that ends is replaced.
is "a crash" "$(curl -sS -o /dev/null -w '%{http_code}' "$public/web/crash")" 503
is "after it" "$(web)" 'howdy, ana'
[ "$(header_of x-child-pid)" != "$pid" ]
# A reply that had begun when its process ended is cut short, and not turned into a 503.
curl -sS -N -D "$scratch/cut.head" -o "$scratch/cut" "$public/stream/slow/30" &
cut=$!
until grep -q first "$scratch/cut" 2>/dev/null; do sleep 0.1; done
streaming=$(tr -d '\r' < "$scratch/cut.head" | sed -n 's/^x-child-pid: //ip')
docker exec vexxel bash -c "kill -KILL $streaming"
ended=0
wait "$cut" || ended=$?
is "a reply cut short, curl's exit code" "$ended" 18
is "its status" "$(sed -n '1s/^[^ ]* \([0-9]*\).*/\1/p' "$scratch/cut.head")" 200
# Roll back to the sample's first version, which the control door's rollback does for any app.
# From here, the key and certificate of the block's own data.
cp "$scratch/procs/ca.pem" "$scratch/ca.pem"
cp "$scratch/procs/header" "$scratch/header"
control_api --retry 30 --retry-delay 1 --retry-all-errors -o /dev/null -X POST "https://$control/control/apps/web/rollback"
is "rolled back" "$(web)" 'hello, ana'
# The reply names the whole version, as it does from the server's process.
id=$(header_of x-deployment)
[ "${#id}" = 64 ] || { echo "x-deployment is not the whole id: $id" >&2; exit 1; }
# A restart on the same data: the built programs are served again, by new processes.
# The live way reads its store again before the doors open, so this takes longer than a first start.
restarted=$SECONDS
docker restart vexxel >/dev/null
control_api --retry 120 --retry-delay 1 --retry-all-errors -o /dev/null "https://$control/control/apps"
echo "ready $((SECONDS - restarted)) s after the restart"
is "after a restart" "$(web)" 'hello, ana'
is "the same version's id" "$(header_of x-deployment)" "$id"
# --- child switch ---
# One process at a time: an app may hold what only one process can. `web` now takes a lock in its
# folder before it serves, and ends when it cannot have it.
publish() { control_api --data-binary "$1" "https://$control/control/more/publish"; }
op() { # FILE LABEL TEXT
    printf '{"base":"","targets":[],"ops":[{"kind":"update","file":"%s","label":"%s","after":"","text":"%s\\n"}]}' "$1" "$2" "$3"
}
succeeded() { # ANSWER
    echo "$1"
    grep -qF '"error":""' <<< "$1" || { echo "the publish did not deploy" >&2; exit 1; }
}
locking=$(op web/main.blood 'pub fn main' 'pub fn main() -> u8 {\n    provide { std.sys.Host } {\n        provide { Web } {\n            try {\n                let .Some(held) = std.sys.Fs.try_lock_path(\"only-one\")? else { return 1u8 }\n                defer std.sys.Fs.Lock.release(move held)\n                http.serve(3000)?\n                0u8\n            } catch { _ => 1u8 }\n        }\n    }\n}')
succeeded "$(publish "$locking")"
is "the version with the lock" "$(web)" 'howdy, ana'
pid=$(header_of x-child-pid)
# A request the old process has not answered is answered by it: this one's body takes 5 s to come.
{ printf a; sleep 5; printf b; } | curl -sS -X POST -T - -D "$scratch/slow.head" -o /dev/null "$public/web/ana" &
slow=$!
sleep 1
succeeded "$(publish "$(op greeting/lib.blood 'pub fn word' 'pub fn word() -> str { \"hey\" }')")"
wait "$slow"
is "the request under way was answered by the process it began on" \
    "$(tr -d '\r' < "$scratch/slow.head" | sed -n 's/^x-child-pid: //ip')" "$pid"
is "a change to an app that holds a lock" "$(curl -sS -w ' %{http_code}' "$public/web/ana")" 'hey, ana 200'
[ "$(header_of x-child-pid)" != "$pid" ]
# --- same version again ---
# Deploying the version that is served leaves its process as it is, while that still runs.
redeploy() { control_api --data-binary '{"app":"web","file":"","label":"","dir":"","native":true}' "https://$control/control/more/deploy"; }
pid=$(header_of x-child-pid)
succeeded "$(redeploy)"
is "the same version again keeps its process" "$(header_of x-child-pid)" "$pid"
# One that listened and then ended is started again, and the deploy says when that fails: here its
# lock file is made unusable between the two, with no request that would find the process gone.
sidecar=/data/vexxel/apps/web/files/.only-one.lock
docker exec vexxel bash -c "kill -KILL $pid"
while docker exec vexxel bash -c "grep -q '^State:[[:space:]]*[^Z[:space:]]' /proc/$pid/status 2>/dev/null"; do sleep 0.1; done
docker exec vexxel sh -c "rm $sidecar && mkdir $sidecar"
answer=$(redeploy)
docker exec vexxel rmdir "$sidecar"
echo "$answer"
grep -qF 'saved, deployment failed: start.failed' <<< "$answer" || { echo "an ended process was taken to serve" >&2; exit 1; }
is "once the lock can be had" "$(curl -sS -w ' %{http_code}' "$public/web/ana")" 'hey, ana 200'
# --- end of same version again ---
# A version that ends before it listens is refused, and the one before it serves again.
served=$(header_of x-deployment)
answer=$(publish "$(op web/main.blood 'pub fn main' 'pub fn main() -> u8 { 1u8 }')")
echo "$answer"
grep -qF 'saved, deployment failed: start.failed' <<< "$answer" || { echo "the failed start was not told" >&2; exit 1; }
is "after a version that does not start" "$(curl -sS -w ' %{http_code}' "$public/web/ana")" 'hey, ana 200'
is "the version served" "$(header_of x-deployment)" "$served"
control_api -o /dev/null -X POST "https://$control/control/apps/web/rollback"
is "a rollback between versions that hold the lock" "$(curl -sS -w ' %{http_code}' "$public/web/ana")" 'howdy, ana 200'
# A first deploy that cannot start leaves no app.
file() { printf '//vexxel:file %s %s\n%s\n' "$(printf %s "$2" | wc -c)" "$1" "$2"; }
{
    printf '//vexxel:native 1\n'
    file never/main.blood $'namespace never\npub fn main() -> u8 { 1u8 }\n'
    file never/package.blood $'Package {\n    name: "never"\n    entry: "never.main"\n}\n'
    file workspace.blood $'Workspace { members: ["never"] }\n'
} > "$scratch/never"
answer=$(control_api -w ' %{http_code}' --data-binary @"$scratch/never" "https://$control/control/apps/never/deploy")
echo "$answer"
[[ $answer == *start.failed*' 409' ]]
is "the app that never started" "$(curl -sS -o /dev/null -w '%{http_code}' "$public/never/x")" 404
# A stream does not hold up a switch: it is cut short.
curl -sS -N -o "$scratch/stream" "$public/stream/slow/600" &
stream=$!
until grep -q first "$scratch/stream" 2>/dev/null; do sleep 0.1; done
succeeded "$(publish "$(op stream/main.blood 'priv fn number' 'priv fn number(text: str) -> u64 {\n    try { std.text.parse_u64(text)? } catch { _ => 1u64 }\n}')")"
ended=0
wait "$stream" || ended=$?
is "the stream cut by a switch, curl's exit code" "$ended" 18
# --- child stop ---
# A switch and a server stop ask a process to stop, with SIGTERM, and give it time to save.
# `gap` publishes CHANGE while `web` and another app are each asked one request after another, both
# at once: `waited` is the longest `web` request in ms, what a client sees of the switch, `other` the
# longest of the other app, and `during` how many of those began and ended while `web`'s longest was
# open. The times are printed, not judged: what the server did is read from the app and the log.
asking() { # PATH FILE: a line of start and end in ms for each request, until the switch is over
    local from last=0
    while [ "$last" = 0 ]; do
        [ ! -e "$scratch/switched" ] || last=1
        from=$(date +%s%3N)
        curl -fsS -o /dev/null "$public$1" # an HTTP error is no answer: it fails the test
        echo "$from $(date +%s%3N)"
        sleep 0.05
    done > "$2"
}
gap() { # CHANGE
    rm -f "$scratch/switched"
    asking /web/ana "$scratch/web.times" &
    local web_asking=$!
    asking /stream/slow/0 "$scratch/other.times" &
    local other_asking=$!
    probes="$web_asking $other_asking"
    succeeded "$(publish "$1")"
    touch "$scratch/switched"
    wait "$web_asking"
    wait "$other_asking"
    probes=
    read -r waited other during < <(awk '
        NR == FNR { if ($2 - $1 >= longest) { longest = $2 - $1; from = $1; to = $2 }; next }
        { if ($2 - $1 > other) other = $2 - $1; if ($1 >= from && $2 <= to) during++ }
        END { print longest + 0, other + 0, during + 0 }' "$scratch/web.times" "$scratch/other.times")
}
said() { grep -qE "$1" <<< "$(docker logs vexxel 2>&1)" || { echo "the server did not say: $1" >&2; exit 1; }; }
word() { op greeting/lib.blood 'pub fn word' "pub fn word() -> str { \\\"$1\\\" }"; }
# `web` with a lock, so that no two of it run at once, and `BEFORE`, then `SERVE`.
main_with() { # BEFORE SERVE
    op web/main.blood 'pub fn main' "pub fn main() -> u8 {\\n    provide { std.sys.Host } {\\n        provide { Web } {\\n            try {\\n                let .Some(held) = std.sys.Fs.try_lock_path(\\\"only-one\\\")? else { return 1u8 }\\n                defer std.sys.Fs.Lock.release(move held)\\n                $1\\n                $2\\n                0u8\\n            } catch { _ => 1u8 }\\n        }\\n    }\\n}"
}
# The store keeps the `main` that did not start: a rollback moves the deployment alone. Put a valid
# one back, or the next publish builds that one again.
succeeded "$(publish "$locking")"
is "with a program that starts again" "$(web)" 'hey, ana'
gap "$(word ho)"
echo "switch from an app with nothing to save: a client waited ${waited} ms"
# This one holds what it has to save until it is asked to stop, and takes a second to write it.
signals='let signals = std.sys.Signals.open([std.sys.Signal.Term])?\n                defer std.sys.Signals.close(move signals) ?? ()'
saves='let listener = http.listen_on(http.LOOPBACK, 3000u16)?\n                defer std.sys.Net.close(move listener) ?? ()\n                http.serve_on_signals(listener, signals, http.ServeOptions {}, { _ => .Continue })?\n                std.sys.Clock.sleep(std.time.millis(1000))\n                std.sys.write_text(\"saved-${std.sys.Process.pid()}\", \"saved\")?'
succeeded "$(publish "$(main_with "$signals" "$saves")")"
saved() { # PID: what that process wrote when it was asked to stop
    docker cp "vexxel:/data/vexxel/apps/web/files/saved-$1" "$scratch/saved" && cat "$scratch/saved"
}
pid=$(header_of x-child-pid)
gap "$(word yo)"
is "what the replaced process saved" "$(saved "$pid")" saved
said "child $pid ended when asked to stop, after [0-9]+ ms: exit code 0"
is "served by the new one" "$(web)" 'yo, ana'
echo "switch from an app that saves for 1000 ms: a client waited ${waited} ms"
pid=$(header_of x-child-pid)
control_api -o /dev/null -X POST "https://$control/control/apps/web/rollback"
is "served after a rollback" "$(web)" 'ho, ana'
is "what the rolled back process saved" "$(saved "$pid")" saved
# A server stop asks each process too, and waits for it. The store's program still saves, and one
# more publish puts it in place of the version rolled back to.
succeeded "$(publish "$(word hi)")"
pid=$(header_of x-child-pid)
docker stop vexxel >/dev/null
is "the stopped server's exit code" "$(docker inspect -f '{{.State.ExitCode}}' vexxel)" 0
is "what the process saved at the server's stop" "$(saved "$pid")" saved
docker start vexxel >/dev/null
control_api --retry 120 --retry-delay 1 --retry-all-errors -o /dev/null "https://$control/control/apps"
is "served after the stop" "$(web)" 'hi, ana'
# One that takes the signal and never reads it does not hold up a switch beyond the time given.
ignores=$(main_with "$signals" 'http.serve(3000)?')
succeeded "$(publish "$ignores")"
pid=$(header_of x-child-pid)
gap "$(word yes)"
is "served after an app that ignores the request" "$(web)" 'yes, ana'
said "child $pid did not stop within 5 s and is killed"
[ "$during" -gt 0 ] || { echo "another app answered nothing while web waited ${waited} ms" >&2; exit 1; }
echo "switch from an app that ignores the request: a client waited ${waited} ms, another app answered $during times meanwhile, at most ${other} ms"
# The operator sets the time, on the same data.
docker rm -f vexxel >/dev/null
docker run -d --name vexxel -p "127.0.0.1:${VEXXEL_PORT:-8080}:8080" -p "127.0.0.1:${VEXXEL_CONTROL_PORT:-8081}:8081" \
    -v vexxel-procs-data:/data vexxel:local --stop-grace-seconds 1 >/dev/null
control_api --retry 120 --retry-delay 1 --retry-all-errors -o /dev/null "https://$control/control/apps"
is "served with another grace" "$(web)" 'yes, ana'
pid=$(header_of x-child-pid)
gap "$(word aye)"
said "child $pid did not stop within 1 s and is killed"
echo "with --stop-grace-seconds 1: a client waited ${waited} ms"
# --- end of child stop ---
