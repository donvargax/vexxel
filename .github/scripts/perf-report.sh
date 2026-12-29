#!/usr/bin/env bash
# Writes perf-measure.sh's results as Markdown: for each load, main beside the change, the median
# of the rounds with the lowest and highest. It judges nothing.
#
# usage: perf-report.sh OUT
#   BASE_SHA, HEAD_SHA    the two revisions, named in the report
set -euo pipefail
out=$(cd "${1:?usage: perf-report.sh OUT}" && pwd)
results=$out/results
export LC_ALL=C

# One line a run: scenario side round metric value.
values() {
    local run name
    for run in "$results"/*.*.*; do
        [ -f "$run/meta" ] && [ -f "$run/wrk.log" ] || continue
        name=${run##*/}
        awk -v id="${name//./ }" '
            function ms(t) {
                if (t ~ /us$/) return t / 1000
                if (t ~ /ms$/) return t + 0
                if (t ~ /m$/) return t * 60000
                return t * 1000
            }
            FNR == NR { split($0, kv, "="); meta[kv[1]] = kv[2]; next }
            $1 == "50%" { print id, "p50", ms($2) }
            $1 == "99%" { print id, "p99", ms($2) }
            $2 == "requests" && $3 == "in" { done_ = $1 }
            $1 == "Requests/sec:" { rps = $2 }
            /Non-2xx or 3xx responses:/ { errors += $NF }
            /Socket errors:/ { gsub(/,/, ""); errors += $4 + $6 + $8 + $10 }
            /Latency Distribution/ { seen = 1 }
            END {
                if (!seen) exit
                cpu = meta["ticks"] / meta["hz"]
                print id, "rps", rps
                print id, "errors", errors + 0
                print id, "memory", meta["peak_kib"] / 1024
                print id, "cpu", 100 * cpu / seconds
                if (done_ > 0) print id, "cpu_request", 1000000 * cpu / done_
                if ("probe_s" in meta) print id, "probe", 1000 * meta["probe_s"]
            }
        ' seconds="$SECONDS_LOAD" "$run/meta" "$run/wrk.log"
    done
}

echo '## Performance: main and this change'
echo
echo "main: \`${BASE_SHA:-unknown}\`. This change: \`${HEAD_SHA:-unknown}\`."
echo
cpu_model=$(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | head -n 1)
echo "Runner: ${cpu_model:-unknown CPU}, $(nproc) logical CPUs, $(awk '/^MemTotal:/{printf "%.1f", $2 / 1048576}' /proc/meminfo) GiB."
echo
echo 'Nothing here fails a build or blocks a merge. Each cell is the median of the rounds (lowest to'
echo 'highest). Shared runners are noisy: a change inside the spread of the rounds says nothing.'
echo
if [ -s "$results/settings" ]; then
    # shellcheck disable=SC1091
    . "$results/settings"
    export SECONDS_LOAD
    echo "$ROUNDS rounds of $SECONDS_LOAD s after $SECONDS_WARM s of warm-up, a fresh server each time."
    values | awk -v clients="$CLIENTS" -v waiting="$WAITING_CLIENTS" '
        { key = $1 SUBSEP $2 SUBSEP $4; n[key]++; v[key, n[key]] = $5 + 0; have[$1] = 1 }
        function sorted(key,    i, j, t) {
            for (i = 2; i <= n[key]; i++)
                for (j = i; j > 1 && v[key, j] < v[key, j - 1]; j--) { t = v[key, j]; v[key, j] = v[key, j - 1]; v[key, j - 1] = t }
        }
        function median(key,    c) {
            c = n[key]
            return c % 2 ? v[key, (c + 1) / 2] : (v[key, c / 2] + v[key, c / 2 + 1]) / 2
        }
        function num(x) { if (x == 0) return "0"; return sprintf(x >= 1000 ? "%.0f" : x >= 10 ? "%.1f" : "%.3f", x) }
        function cell(key) {
            if (!n[key]) return "not measured"
            sorted(key)
            return num(median(key)) " (" num(v[key, 1]) " to " num(v[key, n[key]]) ")"
        }
        function row(s, metric, label,    b, c, change) {
            b = s SUBSEP "base" SUBSEP metric
            c = s SUBSEP "candidate" SUBSEP metric
            if (!n[b] && !n[c]) return
            left = cell(b); right = cell(c)
            change = "n/a"
            if (n[b] && n[c] && median(b) != 0) change = sprintf("%+.1f%%", 100 * (median(c) - median(b)) / median(b))
            print "| " label " | " left " | " right " | " change " |"
        }
        function table(s, title) {
            print ""
            print "### " title
            print ""
            if (!have[s]) { print "Not measured: see below."; return }
            print "| | main | this change | change |"
            print "| --- | ---: | ---: | ---: |"
            row(s, "rps", "Requests/s (higher is better)")
            row(s, "p50", "Latency p50, ms")
            row(s, "p99", "Latency p99, ms")
            row(s, "memory", "Server peak memory, MiB")
            row(s, "cpu", "Server CPU, % of one CPU")
            row(s, "cpu_request", "Server CPU per request, µs")
            row(s, "probe", "A quick request meanwhile, ms (one a round)")
            row(s, "errors", "Failed replies and socket errors, per round")
            if (s == "waiting") {
                print ""
                print "The 3 s wait caps requests/s at a third of the clients: read latency over 3,000 ms, memory and CPU."
            }
        }
        END {
            table("native", "Native app: one row read from SQLite, " clients " clients")
            table("wasm", "Wasm app: a small page, " clients " clients")
            table("waiting", "Waiting route: a 3 s wait each, " waiting " clients")
        }
    '
else
    echo 'No load was run.'
fi

problems=$(cat "$out/problems" "$out"/base/problems 2>/dev/null | sed "s/^base:/main:/; s/^candidate:/this change:/; s/^\(server\|command\|packages\|wasm-app\|native-compiler\)$/main: could not build or set up \1/" || :)
problems_new=$(sed 's/^/this change: could not build or set up /' "$out/candidate/problems" 2>/dev/null || :)
if [ -n "$problems$problems_new${SETUP_PROBLEMS:-}" ]; then
    echo
    echo '### What was not measured'
    echo
    printf '%s\n%s\n%s\n' "${SETUP_PROBLEMS:-}" "$problems" "$problems_new" | sed '/^$/d; s/^/- /'
    echo
    echo "The job's log has the output of each failure."
fi
