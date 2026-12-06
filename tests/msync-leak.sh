#!/bin/bash
# Leak check for MSync (patches/0005-msync.patch): a launcher-like process stays up while helper
# processes (tests/programs/leakcheck.c) start, use shared and private events, mutexes and
# semaphores, and exit, half of them without closing anything. Two sessions, SHORT and LONG rounds.
# wineserver's objects in use, peak, highest index and mutex list (WINEMSYNC_STATS=1, printed when
# it exits) and its memory (physical footprint) must not grow with the number of rounds.
# Usage: tests/msync-leak.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <leakcheck.exe>
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o leakcheck.exe tests/programs/leakcheck.c
# Env: SHORT (default 50) and LONG (default 250) rounds; SLACK objects allowed between them (64)
#      and RSS_SLACK_KB of wineserver footprint between round SHORT and LONG of the long session (2048).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <leakcheck.exe>" >&2; exit 2; }
use_engine "$1"
[[ -f "$2" ]] || { echo "No $2" >&2; exit 2; }
SHORT=${SHORT:-50} LONG=${LONG:-250} SLACK=${SLACK:-64} RSS_SLACK_KB=${RSS_SLACK_KB:-2048}
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi
export WINEMSYNC=1 WINEMSYNC_STATS=1

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

server_mem() {   # wineserver's physical footprint in KB (RSS alone drops when macOS compresses memory)
    local p
    for p in $(pids_of_prefix "$1"); do
        ps -o comm= -p "$p" | grep -q wineserver || continue
        vmmap --summary "$p" 2>/dev/null | awk '/^Physical footprint:/ { v = $3; u = substr(v, length(v)); v += 0;
            if (u == "M") v *= 1024; else if (u == "G") v *= 1048576; else if (u != "K") v /= 1024; printf "%d\n", v; exit }'
        return
    done
    echo 0
}

# session <rounds> <name>: sets STATS ("in_use peak highest mutexes"), RSS_AT_SHORT and RSS_AT_END.
session() {
    local rounds=$1 name=$2 prefix log hold k bad=0
    new_prefix prefix
    log="$prefix.log"; _cleanup_dirs+=("$log" "$log.hold")
    run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix" || { echo "wineboot failed"; tail -n 20 "$log"; exit 1; }
    cp "$LEAKCHECK" "$prefix/drive_c/leakcheck.exe"
    run_wine "$prefix" 'C:\leakcheck.exe' hold "$name" >"$log.hold" 2>&1 &
    hold=$!
    for k in $(seq 1 30); do grep -q "HOLD OK" "$log.hold" && break; sleep 1; done
    for k in $(seq 1 "$rounds"); do
        run_wine "$prefix" 'C:\leakcheck.exe' round "$name" "$k" >"$log" 2>&1 || true
        grep -q "ROUND OK" "$log" || { bad=$((bad + 1)); [[ $bad -gt 1 ]] || { echo "round $k:"; tr -d '\r' <"$log" | tail -n 5; }; }
        [[ $k -ne $SHORT ]] || RSS_AT_SHORT=$(server_mem "$prefix")
    done
    RSS_AT_END=$(server_mem "$prefix")
    run_wine "$prefix" 'C:\leakcheck.exe' stop "$name" >/dev/null 2>&1 || true
    wait "$hold" || true
    wait_wineserver "$prefix" || stop_prefix_processes "$prefix"
    [[ $bad -eq 0 ]] && pass "$rounds rounds: every helper got the results Windows guarantees" || fail "$bad of $rounds rounds went wrong"
    STATS=$(tr -d '\r' <"$log.hold" | sed -n 's/^msync: stats: \([0-9]*\) objects in use (peak \([0-9]*\)), highest index \([0-9]*\), \([0-9]*\) mutex entries$/\1 \2 \3 \4/p' | tail -n 1)
    grep -q '^msync: up and running' "$log.hold" || fail "MSync not in use"
    [[ -n "$STATS" ]] || { fail "no msync stats line from wineserver"; STATS="0 0 0 0"; }
    echo "  $rounds rounds: objects in use at exit, peak, highest index, mutex entries: $STATS; wineserver footprint ${RSS_AT_SHORT:-?} KB at round $SHORT, $RSS_AT_END KB at the end"
}

LEAKCHECK=$2
session "$SHORT" "leak-a"; read -r a_use a_peak a_high a_mx <<<"$STATS"
session "$LONG" "leak-b"; read -r b_use b_peak b_high b_mx <<<"$STATS"; b_rss_short=${RSS_AT_SHORT:-0} b_rss_end=$RSS_AT_END

check() {   # check <what> <short> <long>
    if (( $3 <= $2 + SLACK )); then pass "$1: $2 after $SHORT rounds, $3 after $LONG (allowed +$SLACK)"
    else fail "$1 grows with the rounds: $2 after $SHORT, $3 after $LONG"; fi
}
check "objects in use at exit" "$a_use" "$b_use"
check "peak objects in use" "$a_peak" "$b_peak"
check "highest shared memory index" "$a_high" "$b_high"
check "mutex list entries at exit" "$a_mx" "$b_mx"
if (( b_rss_end <= b_rss_short + RSS_SLACK_KB )); then pass "wineserver memory: ${b_rss_short} KB at round $SHORT, ${b_rss_end} KB at round $LONG (allowed +$RSS_SLACK_KB KB)"
else fail "wineserver memory grows: ${b_rss_short} KB at round $SHORT, ${b_rss_end} KB at round $LONG"; fi

if [[ $failures -eq 0 ]]; then
    echo "MSync leak test PASSED"
else
    echo "MSync leak test FAILED ($failures failed)"
    exit 1
fi
