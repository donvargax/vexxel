#!/usr/bin/env bash
# Puts the same load on the server of each side built by perf-build.sh, one server at a time, the
# sides taking turns to go first. It judges nothing: it writes what wrk and /proc say under
# OUT/results, for perf-report.sh. Linux only; needs wrk and curl.
#
# usage: perf-measure.sh KIT OUT
#
# ROUNDS, SECONDS_WARM, SECONDS_LOAD, CLIENTS and WAITING_CLIENTS set the load. A waiting request
# takes 3 s, so the waiting route's requests finish in batches: SECONDS_LOAD is kept away from a
# multiple of 3, where a few milliseconds would add or drop a whole batch from the count.
set -euo pipefail
kit=$(cd "${1:?usage: perf-measure.sh KIT OUT}" && pwd)
out=$(cd "${2:?}" && pwd)
results=$out/results
mkdir -p "$results"
export ROUNDS=${ROUNDS:-3} SECONDS_WARM=${SECONDS_WARM:-5} SECONDS_LOAD=${SECONDS_LOAD:-16}
export CLIENTS=${CLIENTS:-16} WAITING_CLIENTS=${WAITING_CLIENTS:-1000}
public=127.0.0.1:${PERF_PORT:-18080}
control=127.0.0.1:${PERF_CONTROL_PORT:-18081}
ulimit -Sn "$(ulimit -Hn)"
# The Wasm app's own rate limit would refuse most of the load.
echo '{"apps":{"page":{"fuel_per_sec":1000000000000}}}' >"$out/limits.json"
printf 'ROUNDS=%s\nSECONDS_WARM=%s\nSECONDS_LOAD=%s\nCLIENTS=%s\nWAITING_CLIENTS=%s\n' \
    "$ROUNDS" "$SECONDS_WARM" "$SECONDS_LOAD" "$CLIENTS" "$WAITING_CLIENTS" >"$results/settings"

server=
dir=
# Stops the server this script started, by its pid.
stop() {
    [ -n "$server" ] || return 0
    kill -TERM "$server" 2>/dev/null || :
    wait "$server" 2>/dev/null || :
    server=
    if [ -d "$dir/native-home-in-use" ]; then
        mv "$(cat "$dir/native-home")" "$dir/native"
        rmdir "$dir/native-home-in-use"
    fi
}
trap stop EXIT

# SIDE: a fresh server process over that side's data folder.
start() {
    dir=$out/$1
    local native=() path=$PATH llvm
    if [ -d "$dir/native" ]; then
        mv "$dir/native" "$(cat "$dir/native-home")"
        mkdir "$dir/native-home-in-use"
        native=(--native "$(cat "$dir/native-home")")
        # Each side's compiler has an LLVM of its own.
        llvm=$(cat "$dir/native-llvm" 2>/dev/null) || llvm=
        path=${llvm:+$llvm:}$path
    fi
    PATH=$path "$dir/vexxeld" serve --public "$public" --control "$control" --data "$dir/data" \
        --limits "$out/limits.json" ${native[@]+"${native[@]}"} >"$dir/server.log" 2>&1 &
    server=$!
    # Until it answers, for as long as it runs.
    while kill -0 "$server" 2>/dev/null; do
        if curl -s -o /dev/null "http://$public/"; then return 0; fi
        sleep 0.1
    done
    tail -n 20 "$dir/server.log"
    stop
    return 1
}

# The control door, with that side's key.
control_curl() {
    { printf 'Authorization: Bearer '; cat "$dir/data/key"; } >"$dir/header"
    curl -sS --cacert "$dir/data/tls/ca.pem" -H @"$dir/header" "$@"
}

# APP FOLDER: a native app, built by the server.
deploy_native() {
    [ -d "$dir/native-home-in-use" ] && [ -x "$dir/vexxel" ] || return 1
    VEXXEL_SERVER=https://$control VEXXEL_KEY_FILE=$dir/data/key VEXXEL_CA=$dir/data/tls/ca.pem \
        "$dir/vexxel" deploy "$kit/apps/$2" --native --app "$1"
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

url_of() {
    case $1 in
        native) echo "http://$public/todo/todos" ;;
        wasm) echo "http://$public/page/x" ;;
        waiting) echo "http://$public/waits/sleep" ;;
    esac
}

scenarios="native wasm waiting"
# Deploy once on each side: a native build takes minutes, and a restart finds it built.
for side in base candidate; do
    [ -x "$out/$side/vexxeld" ] || continue
    if ! start "$side"; then echo "$side: the server did not start" >>"$out/problems"; continue; fi
    for scenario in $scenarios; do
        if deploy "$scenario" >"$dir/deploy-$scenario.log" 2>&1; then
            : >"$dir/deployed-$scenario"
        else
            echo "$side: the $scenario app was not deployed" >>"$out/problems"
            tail -n 20 "$dir/deploy-$scenario.log"
        fi
    done
    stop
done

# SIDE SCENARIO ROUND
measure() {
    local side=$1 scenario=$2 run=$results/$2.$1.$3
    local clients=$CLIENTS url threads before after load probe=
    [ -f "$out/$side/deployed-$scenario" ] || return 0
    [ "$scenario" != waiting ] || clients=$WAITING_CLIENTS
    url=$(url_of "$scenario")
    threads=$((clients < 4 ? clients : 4))
    mkdir "$run"
    start "$side" || return 1
    # The app answers before it is loaded; this also runs a native app's `main`.
    local first=$url
    [ "$scenario" != waiting ] || first=http://$public/waits/fast
    curl -sS --fail -o "$run/first" "$first" || return 1
    wrk -t"$threads" -c"$clients" -d"${SECONDS_WARM}s" --timeout 30s "$url" >"$run/warm.log" 2>&1 || return 1
    # Let the warm-up's last waits end.
    [ "$scenario" != waiting ] || sleep 3.5
    before=$(awk '{print $14 + $15}' "/proc/$server/stat") || return 1
    wrk -t"$threads" -c"$clients" -d"${SECONDS_LOAD}s" --latency --timeout 30s "$url" >"$run/wrk.log" 2>&1 &
    load=$!
    if [ "$scenario" = waiting ]; then
        # One quick request while the others wait.
        sleep $((SECONDS_LOAD / 2))
        probe=$(curl -sS --fail -o /dev/null -w '%{time_total}' "http://$public/waits/fast") || probe=
    fi
    wait "$load" || return 1
    after=$(awk '{print $14 + $15}' "/proc/$server/stat") || return 1
    {
        echo "ticks=$((after - before))"
        echo "hz=$(getconf CLK_TCK)"
        echo "peak_kib=$(awk '/^VmHWM:/{print $2}' "/proc/$server/status")"
        [ -z "$probe" ] || echo "probe_s=$probe"
    } >"$run/meta"
}

for round in $(seq "$ROUNDS"); do
    order="base candidate"
    [ $((round % 2)) = 1 ] || order="candidate base"
    for scenario in $scenarios; do
        for side in $order; do
            echo "round $round: $scenario, $side"
            if ! measure "$side" "$scenario" "$round"; then
                echo "$side: the $scenario load failed in round $round" >>"$out/problems"
                tail -n 20 "$out/$side/server.log" || :
            fi
            stop
        done
    done
done
