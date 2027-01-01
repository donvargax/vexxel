#!/usr/bin/env bash
# Puts the same load on each side built by perf-build.sh, one server at a time, the sides taking
# turns to go first. It judges nothing: it writes what wrk and /proc say under OUT/results, for
# perf-report.sh. Linux only; needs wrk, curl and jq.
#
#   native, wasm, waiting    apps inside the server (--native) and a Wasm app
#   relay-*, direct-*        a native app as a process of its own: through the server (--procs), and
#                            the same program run by itself and asked on its own port. The two take
#                            turns to go first.
#   the suspend side         relay-* and direct-* again, with the app built by the state-machine
#                            compiler, under the candidate's server. It takes turns with the others.
#
# A step is named before it starts, so that the log of a run that stops moving says where. The
# quick request of a waiting load has until that load ends: one not answered by then is given up
# and reported. Processes are stopped with SIGKILL, as the server stops an app: how they shut down
# is not measured here.
#
# Every request asks for the connection to close, as the server's plain door carries one request on
# each connection.
#
# usage: perf-measure.sh KIT OUT
#
# ROUNDS, SECONDS_WARM, SECONDS_LOAD, CLIENTS, BUSY_CLIENTS and WAITING_CLIENTS set the load;
# ROUNDS=0 deploys every app and loads none. A waiting request takes 3 s, so the waiting route's
# requests finish in batches: SECONDS_LOAD is kept away from a multiple of 3, where a few
# milliseconds would add or drop a whole batch from the count.
set -euo pipefail
kit=$(cd "${1:?usage: perf-measure.sh KIT OUT}" && pwd)
out=$(cd "${2:?}" && pwd)
results=$out/results
mkdir -p "$results"
export ROUNDS=${ROUNDS:-3} SECONDS_WARM=${SECONDS_WARM:-5} SECONDS_LOAD=${SECONDS_LOAD:-16}
export CLIENTS=${CLIENTS:-16} BUSY_CLIENTS=${BUSY_CLIENTS:-256} WAITING_CLIENTS=${WAITING_CLIENTS:-1000}
public=127.0.0.1:${PERF_PORT:-18080}
control=127.0.0.1:${PERF_CONTROL_PORT:-18081}
close='Connection: close'
ulimit -Sn "$(ulimit -Hn)"
# The Wasm app's own rate limit would refuse most of the load.
echo '{"apps":{"page":{"fuel_per_sec":1000000000000}}}' >"$out/limits.json"
for name in ROUNDS SECONDS_WARM SECONDS_LOAD CLIENTS BUSY_CLIENTS WAITING_CLIENTS; do
    echo "$name=${!name}"
done >"$results/settings"

server=
app=
load=
asked=
dir=
data=
say() { echo "  $(date -u +%T) $*"; }

# Stops what this script started, by pid. A child of the server dies with it, and so does the
# server's compiler, whose socket closes.
stop() {
    local pid
    for pid in $asked $load $app $server; do
        kill -KILL "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    done
    asked=
    load=
    app=
    server=
}
trap stop EXIT

# SIDE: the side whose server, command and LLVM it uses. The suspend side has a toolchain of its
# own for apps and nothing else.
server_side() {
    if [ "$1" = suspend ]; then echo candidate; else echo "$1"; fi
}

# SIDE MODE: a fresh server process. MODE is inside (apps in the server) or child.
start() {
    dir=$out/$1
    data=$dir/data-$2
    mkdir -p "$dir"
    local from=$out/$(server_side "$1")
    local program=$from/vexxeld args=(--native "$from/native") log=$dir/server-$2.log
    if [ "$2" = child ]; then
        # The live compiler is the shipping one; only the apps' toolchain is this side's.
        program=$from/vexxeld-live
        args=(--compiler "$from/procs/blood" --procs "$dir/procs")
    fi
    PATH=$from/llvm/bin:$PATH "$program" serve --public "$public" --control "$control" --data "$data" \
        --limits "$out/limits.json" "${args[@]}" >"$log" 2>&1 &
    server=$!
    # Until it answers, for as long as it runs.
    while kill -0 "$server" 2>/dev/null; do
        if curl -s -o /dev/null "http://$public/"; then return 0; fi
        sleep 0.1
    done
    tail -n 20 "$log"
    stop
    return 1
}

# The control door, with that server's key.
control_curl() {
    { printf 'Authorization: Bearer '; cat "$data/key"; } >"$data/header"
    curl -sS --cacert "$data/tls/ca.pem" -H @"$data/header" "$@"
}

# APP FOLDER: a native app, built by the server.
deploy_native() {
    local command=$out/$(server_side "${dir##*/}")/vexxel
    [ -x "$command" ] || return 1
    VEXXEL_SERVER=https://$control VEXXEL_KEY_FILE=$data/key VEXXEL_CA=$data/tls/ca.pem \
        "$command" deploy "$kit/apps/$2" --native --app "$1"
}

deploy() {
    case $1 in
        native)
            deploy_native todo todobackend || return 1
            # One row to read.
            curl -sS --fail -o /dev/null --data-binary '{"title":"one row"}' \
                -H 'content-type: application/json' "http://$public/todo/todos"
            ;;
        wasm)
            [ -f "$dir/page.wasm" ] || return 1
            control_curl --fail-with-body --data-binary @"$dir/page.wasm" "https://$control/control/apps/page/deploy"
            ;;
        waiting) deploy_native waits perf-waits ;;
    esac
}

# Deploy once on each side: a native build takes minutes, and a restart finds it built.
for side in base candidate suspend; do
    for mode in inside child; do
        scenarios="native waiting"
        [ "$mode" = child ] || scenarios="native wasm waiting"
        [ -d "$out/$side" ] || continue
        [ "$side" != suspend ] || [ "$mode" = child ] || continue
        echo "deploying: $side ($mode)"
        say "starting the server"
        if ! start "$side" "$mode"; then echo "$side: the server did not start ($mode)" >>"$out/problems"; continue; fi
        for scenario in $scenarios; do
            say "deploying $scenario"
            if deploy "$scenario" >"$dir/deploy-$mode-$scenario.log" 2>&1; then
                : >"$dir/deployed-$mode-$scenario"
            else
                echo "$side: the $scenario app was not deployed ($mode)" >>"$out/problems"
                tail -n 20 "$dir/deploy-$mode-$scenario.log"
            fi
        done
        say "stopping"
        stop
    done
done

# PID: the port of the first TCP socket it listens on, from /proc.
listening_port() {
    local fd link held=' ' hex
    for fd in "/proc/$1/fd"/*; do
        link=$(readlink "$fd" 2>/dev/null) || continue
        case $link in
            'socket:['*) link=${link#'socket:['}; held+="${link%']'} " ;;
        esac
    done
    hex=$(awk -v held="$held" '$4 == "0A" && index(held, " " $10 " ") { split($2, a, ":"); print a[2]; exit }' /proc/net/tcp)
    [ -n "$hex" ] && echo $((16#$hex))
}

ticks() { awk '{print $14 + $15}' "/proc/$1/stat"; }
peak() { awk '/^VmHWM:/{print $2}' "/proc/$1/status"; }
threads() { awk '/^Threads:/{print $2}' "/proc/$1/status"; }

# WHY: the quick request of the load that is running gave no figure.
unanswered() {
    say "the quick request $1"
    echo "$side: in round $round of the $scenario load, the quick request $1" >>"$out/problems"
}

# SIDE SCENARIO ROUND
measure() {
    local side=$1 scenario=$2 round=$3 run=$results/$2.$1.$3
    local kind=${scenario#*-} route=inside mode=inside clients=$CLIENTS
    case $scenario in relay-* | direct-*) route=${scenario%-*} mode=child ;; esac
    case $kind in busy) clients=$BUSY_CLIENTS ;; waiting) clients=$WAITING_CLIENTS ;; esac
    local deployed=$kind name=todo path=todos
    [ "$kind" != busy ] || deployed=native
    [ -f "$out/$side/deployed-$mode-$deployed" ] || return 0
    case $kind in
        waiting) name=waits path=sleep ;;
        wasm) name=page path=x ;;
    esac
    local url=http://$public/$name/$path quick=http://$public/$name/fast
    local threads=$((clients < 4 ? clients : 4)) child= port program
    local before= app_before= probe= answer server_threads= app_threads=
    mkdir "$run"
    if [ "$route" = direct ]; then
        # The program the server built, in the folder the server runs it in, with no server.
        dir=$out/$side
        data=$dir/data-child
        program=("$data/apps/$name/native/"*.proc)
        say "starting the app"
        (cd "$data/apps/$name/files" && exec "${program[0]}") >"$dir/direct.log" 2>&1 &
        app=$!
        while ! port=$(listening_port "$app"); do
            kill -0 "$app" 2>/dev/null || { tail -n 20 "$dir/direct.log"; return 1; }
            sleep 0.1
        done
        url=http://127.0.0.1:$port/$path
        quick=http://127.0.0.1:$port/fast
        child=$app
    else
        say "starting the server"
        start "$side" "$mode" || return 1
    fi
    # The app answers before it is loaded; this also runs a native app's `main`.
    local first=$url
    [ "$kind" != waiting ] || first=$quick
    say "first request"
    curl -sS --fail -H "$close" -D "$run/headers" -o "$run/first" "$first" || return 1
    if [ "$route" = relay ]; then
        child=$(tr -d '\r' <"$run/headers" | sed -n 's/^x-child-pid: //ip')
        [ -n "$child" ] || { echo "no x-child-pid: the app is not a process of its own"; return 1; }
    fi
    if [ "$route" = direct ]; then
        # Like the server's door, the app must end each connection.
        say "checking that the app closes connections"
        if curl -sS -v -H "$close" -o /dev/null -o /dev/null "$first" "$first" 2>&1 | grep -qi 're-\?using'; then
            echo "$side: run directly, the $kind app kept a connection open" >>"$out/problems"
        fi
    fi
    say "warming up"
    wrk -t"$threads" -c"$clients" -d"${SECONDS_WARM}s" --timeout 30s -H "$close" "$url" >"$run/warm.log" 2>&1 || return 1
    # Let the warm-up's last waits end.
    [ "$kind" != waiting ] || sleep 3.5
    [ -z "$server" ] || before=$(ticks "$server") || return 1
    [ -z "$child" ] || app_before=$(ticks "$child") || return 1
    say "loading"
    wrk -t"$threads" -c"$clients" -d"${SECONDS_LOAD}s" --latency --timeout 30s -H "$close" "$url" >"$run/wrk.log" 2>&1 &
    load=$!
    # Halfway through: the threads of each process. One that has ended has none to count.
    sleep $((SECONDS_LOAD / 2))
    [ -z "$server" ] || server_threads=$(threads "$server") || :
    [ -z "$child" ] || app_threads=$(threads "$child") || :
    if [ "$kind" = waiting ]; then
        # One quick request while the others wait, beside the script: it may never be answered.
        say "quick request"
        curl -sS --fail -H "$close" -o /dev/null -w '%{time_total}' "$quick" >"$run/probe" 2>"$run/probe.log" &
        asked=$!
    fi
    wait "$load" || return 1
    load=
    if [ -n "$asked" ]; then
        # The load is over. A request still unanswered is given up; the kill changes nothing for
        # one that has ended, and its own exit status is what wait gives.
        kill -KILL "$asked" 2>/dev/null || :
        answer=0
        wait "$asked" 2>/dev/null || answer=$?
        asked=
        case $answer in
            0) probe=$(<"$run/probe") ;;
            137) unanswered "got no answer before the load ended" ;;
            *) unanswered "failed, curl exit $answer: $(tail -n 1 "$run/probe.log")" ;;
        esac
    fi
    {
        echo "hz=$(getconf CLK_TCK)"
        if [ -n "$server" ]; then
            echo "ticks=$(($(ticks "$server") - before))"
            echo "peak_kib=$(peak "$server")"
        fi
        if [ -n "$child" ]; then
            echo "app_ticks=$(($(ticks "$child") - app_before))"
            echo "app_peak_kib=$(peak "$child")"
        fi
        [ -z "$server_threads" ] || echo "threads=$server_threads"
        [ -z "$app_threads" ] || echo "app_threads=$app_threads"
        [ "$kind" != waiting ] || echo "asked=1"
        [ -z "$probe" ] || echo "probe_s=$probe"
    } >"$run/meta"
}

for round in $(seq "$ROUNDS"); do
    sides="base candidate suspend"
    routes="relay direct"
    if [ $((round % 2)) = 0 ]; then
        sides="suspend candidate base"
        routes="direct relay"
    fi
    pairs=(native wasm waiting)
    for kind in native busy waiting; do
        pairs+=("$(for route in $routes; do printf '%s-%s ' "$route" "$kind"; done)")
    done
    for pair in "${pairs[@]}"; do
        for side in $sides; do
            [ -d "$out/$side" ] || continue
            # The suspend side has child apps only.
            case $side:$pair in suspend:native | suspend:wasm | suspend:waiting) continue ;; esac
            for scenario in $pair; do
                echo "round $round: $scenario, $side"
                if ! measure "$side" "$scenario" "$round"; then
                    echo "$side: the $scenario load failed in round $round" >>"$out/problems"
                    tail -n 20 "$out/$side"/server-*.log "$out/$side"/direct.log 2>/dev/null || :
                fi
                say "stopping"
                stop
            done
        done
    done
done
