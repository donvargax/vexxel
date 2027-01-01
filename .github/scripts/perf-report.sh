#!/usr/bin/env bash
# Writes perf-measure.sh's results as Markdown: for each load, main beside the change, and for a
# native app that is a process of its own, through the server beside direct, and built by the
# shipping compiler beside the suspend compiler. Each figure is the
# median of the rounds with the lowest and highest. It judges nothing. A round in which no request
# completed has no latency: wrk writes 0 for it, which is not one.
#
# usage: perf-report.sh OUT
#   BASE_SHA, HEAD_SHA    the two revisions, named in the report; no BASE_SHA when there is no main
#   PERF_WHERE, PERF_CPUS where it ran and what it was pinned to
#   COMPILERS             Markdown lines naming the compilers of each side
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
            function used(prefix, ticks, peak) {
                if (!(ticks in meta)) return
                cpu = meta[ticks] / meta["hz"]
                print id, prefix "memory", meta[peak] / 1024
                print id, prefix "cpu", 100 * cpu / seconds
                if (done_ > 0) print id, prefix "cpu_request", 1000000 * cpu / done_
            }
            FNR == NR { split($0, kv, "="); meta[kv[1]] = kv[2]; next }
            $1 == "50%" { p50 = ms($2) }
            $1 == "99%" { p99 = ms($2) }
            $2 == "requests" && $3 == "in" { done_ = $1 }
            $1 == "Requests/sec:" { rps = $2 }
            /Non-2xx or 3xx responses:/ { errors += $NF }
            /Socket errors:/ { gsub(/,/, ""); errors += $4 + $6 + $8 + $10 }
            /Latency Distribution/ { seen = 1 }
            END {
                if (!seen) exit
                print id, "rps", rps
                print id, "errors", errors + 0
                print id, "empty", (done_ > 0 ? 0 : 1)
                if (done_ > 0) { print id, "p50", p50; print id, "p99", p99 }
                used("", "ticks", "peak_kib")
                used("app_", "app_ticks", "app_peak_kib")
                if ("threads" in meta) print id, "threads", meta["threads"]
                if ("app_threads" in meta) print id, "app_threads", meta["app_threads"]
                if ("asked" in meta) print id, "asked", 1
                if ("probe_s" in meta) print id, "probe", 1000 * meta["probe_s"]
            }
        ' seconds="$SECONDS_LOAD" "$run/meta" "$run/wrk.log"
    done
}

echo '## Performance'
echo
[ -z "${BASE_SHA:-}" ] || echo "main: \`$BASE_SHA\`."
echo "This change: \`${HEAD_SHA:-unknown}\`."
echo
cpu_model=$(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | head -n 1)
echo "Run ${PERF_WHERE:-by hand, not in CI}, $(date -u +%Y-%m-%d). ${cpu_model:-unknown CPU}, $(nproc --all) logical CPUs, $(awk '/^MemTotal:/{printf "%.1f", $2 / 1048576}' /proc/meminfo) GiB.${PERF_CPUS:+ Pinned to CPUs $PERF_CPUS.}"
echo
echo 'Nothing here fails a build or blocks a merge. Each cell is the median of the rounds (lowest to'
echo 'highest). A shared machine is noisy: a difference inside the spread of the rounds says nothing.'
echo 'The load runs on the same machine as what it loads, and every request has its own connection.'
echo
if [ -n "${COMPILERS:-}" ]; then
    echo "$COMPILERS"
    echo
fi
if [ -s "$results/settings" ]; then
    # shellcheck disable=SC1091
    . "$results/settings"
    export SECONDS_LOAD
    echo "$ROUNDS rounds of $SECONDS_LOAD s after $SECONDS_WARM s of warm-up, a fresh process each time."
    values | awk -v clients="$CLIENTS" -v busy="$BUSY_CLIENTS" -v waiting="$WAITING_CLIENTS" -v has_base="${BASE_SHA:+1}" '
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
            if (!n[key]) return "—"
            sorted(key)
            return num(median(key)) " (" num(v[key, 1]) " to " num(v[key, n[key]]) ")"
        }
        # How much more `to` is than `from`.
        function diff(from, to) {
            if (!n[from] || !n[to] || median(from) == 0) return "n/a"
            return sprintf("%+.1f%%", 100 * (median(to) - median(from)) / median(from))
        }
        function column(title, scenario, side) { cols++; head[cols] = title; cs[cols] = scenario; cd[cols] = side }
        function compare(title, from_s, from_d, to_s, to_d) {
            diffs++; dhead[diffs] = title; fs[diffs] = from_s; fd[diffs] = from_d; ts[diffs] = to_s; td[diffs] = to_d
        }
        # How many of a column s rounds completed no request.
        function empties(scenario, side,    key, i, c) {
            key = scenario SUBSEP side SUBSEP "empty"
            for (i = 1; i <= n[key]; i++) c += v[key, i]
            return c + 0
        }
        function emptied(    i, line, any) {
            line = "| Rounds that completed no request |"
            for (i = 1; i <= cols; i++) {
                if (empties(cs[i], cd[i])) any = 1
                line = line " " (n[cs[i] SUBSEP cd[i] SUBSEP "empty"] ? empties(cs[i], cd[i]) " of " n[cs[i] SUBSEP cd[i] SUBSEP "empty"] : "—") " |"
            }
            for (i = 1; i <= diffs; i++) line = line " |"
            if (any) print line
        }
        function row(metric, label,    i, line, any, latency, text) {
            latency = metric == "p50" || metric == "p99"
            line = "| " label " |"
            for (i = 1; i <= cols; i++) {
                if (n[cs[i] SUBSEP cd[i] SUBSEP metric]) any = 1
                text = cell(cs[i] SUBSEP cd[i] SUBSEP metric)
                if (latency && !n[cs[i] SUBSEP cd[i] SUBSEP metric] && empties(cs[i], cd[i])) { text = "no reply"; any = 1 }
                if (metric == "probe" && !n[cs[i] SUBSEP cd[i] SUBSEP metric] && n[cs[i] SUBSEP cd[i] SUBSEP "asked"]) { text = "no answer"; any = 1 }
                line = line " " text " |"
            }
            for (i = 1; i <= diffs; i++)
                line = line " " diff(fs[i] SUBSEP fd[i] SUBSEP metric, ts[i] SUBSEP td[i] SUBSEP metric) " |"
            if (any) print line
        }
        function table(title,    i, line, rule, measured) {
            print ""
            print "### " title
            print ""
            for (i = 1; i <= cols; i++) if (have[cs[i]]) measured = 1
            if (!measured) { print "Not measured."; cols = diffs = 0; return }
            line = "| |"; rule = "| --- |"
            for (i = 1; i <= cols; i++) { line = line " " head[i] " |"; rule = rule " ---: |" }
            for (i = 1; i <= diffs; i++) { line = line " " dhead[i] " |"; rule = rule " ---: |" }
            print line
            print rule
            row("rps", "Requests/s (higher is better)")
            emptied()
            row("p50", "Latency p50, ms")
            row("p99", "Latency p99, ms")
            row("memory", "Vexxel server peak memory, MiB")
            row("cpu", "Vexxel server CPU, % of one CPU")
            row("cpu_request", "Vexxel server CPU per request, µs")
            row("threads", "Vexxel server threads, halfway through the load")
            row("app_memory", "App process peak memory, MiB")
            row("app_threads", "App process threads, halfway through the load")
            row("app_cpu", "App process CPU, % of one CPU")
            row("app_cpu_request", "App process CPU per request, µs")
            row("probe", "A quick request meanwhile, ms (one a round)")
            row("errors", "Failed replies and socket errors, per round (a request still waiting is neither)")
            cols = diffs = 0
        }
        function inside(scenario, title) {
            if (has_base) column("main", scenario, "base")
            column("this change", scenario, "candidate")
            if (has_base) compare("change", scenario, "base", scenario, "candidate")
            table(title)
        }
        function child(kind, title) {
            if (has_base) {
                column("main, through Vexxel", "relay-" kind, "base")
                column("main, direct", "direct-" kind, "base")
            }
            column("this change, through Vexxel", "relay-" kind, "candidate")
            column("this change, direct", "direct-" kind, "candidate")
            column("suspend compiler, through Vexxel", "relay-" kind, "suspend")
            column("suspend compiler, direct", "direct-" kind, "suspend")
            compare("through Vexxel, suspend vs shipping", "relay-" kind, "candidate", "relay-" kind, "suspend")
            compare("direct, suspend vs shipping", "direct-" kind, "candidate", "direct-" kind, "suspend")
            compare("through Vexxel vs direct", "direct-" kind, "candidate", "relay-" kind, "candidate")
            if (has_base) compare("through Vexxel, change vs main", "relay-" kind, "base", "relay-" kind, "candidate")
            table(title)
        }
        END {
            child("native", "Native app as a child process: one row read from SQLite, " clients " clients")
            child("busy", "Native app as a child process: one row read from SQLite, " busy " clients")
            child("waiting", "Native app as a child process: a 3 s wait each, " waiting " clients")
            inside("native", "Native app inside the server: one row read from SQLite, " clients " clients")
            inside("waiting", "Native app inside the server: a 3 s wait each, " waiting " clients")
            inside("wasm", "Wasm app: a small page, " clients " clients")
            print ""
            print "Direct is the program the server built, run by itself and asked on its own port. The server"
            print "CPU of a child-process load is what Vexxel adds; the app process has its own row."
            print "The suspend columns are the same app source under this change\047s server, built by the suspend"
            print "compiler: a different fork, so its standard library and loop checks differ too, not only its waits."
            print "A 3 s wait caps requests/s at a third of the clients: read latency over 3,000 ms, memory and CPU."
            print "A load that completed no request did no work: its zero failures are no success."
        }
    '
else
    echo 'No load was run.'
fi

# The loads of which a round completed nothing, one line each.
unanswered=$([ ! -s "$results/settings" ] || values | awk '
    $4 == "empty" { rounds[$2 " " $1]++; none[$2 " " $1] += $5 }
    END {
        for (key in none) {
            if (!none[key]) continue
            split(key, part, " ")
            who = part[1] == "base" ? "main" : part[1] == "suspend" ? "suspend child" : "this change"
            printf "%s: the %s load completed no request in %d of %d rounds, which have no latency\n", who, part[2], none[key], rounds[key]
        }
    }' | sort)

problems=$({
    printf '%s\n' "${SETUP_PROBLEMS:-}" "$unanswered"
    sed 's/^base:/main:/; s/^candidate:/this change:/; s/^suspend:/suspend child:/' "$out/problems" 2>/dev/null || :
    sed 's/^/main: could not build or set up /' "$out/base/problems" 2>/dev/null || :
    sed 's/^/this change: could not build or set up /' "$out/candidate/problems" 2>/dev/null || :
    sed 's/^/suspend child: could not build or set up /' "$out/suspend/problems" 2>/dev/null || :
} | sed '/^$/d; s/^/- /')
if [ -n "$problems" ]; then
    echo
    echo '### What was not measured'
    echo
    echo "$problems"
    echo
    echo "The run's output and logs have each failure."
fi
