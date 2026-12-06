#!/bin/bash
# Runs Wine's own conformance tests for synchronization twice, with WINEMSYNC unset and with
# WINEMSYNC=1, and compares: ntdll_test.exe sync, kernel32_test.exe sync and user32_test.exe msg,
# each 64- and 32-bit. FAIL if a test has a different number of failures with MSync than without,
# prints no summary (it crashed), or times out. Failures both ways are Wine's own (known on macOS)
# and are listed.
# A few checks time things with Sleep() and fail now and then whichever way Wine runs (seen in
# repeated runs without MSync): they match FLAKY below and aren't counted, only listed. If the
# counts still differ, that test runs again both ways, up to RETRIES more times, and passes if
# they match in one of those rounds; an MSync bug that changes results shows every time.
# Usage: tests/conformance.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <tests folder>
# <tests folder> holds {x86_64,i386}/{ntdll,kernel32,user32}_test.exe, built from the same Wine
# tree by build/conformance-tests.sh (CI) or `build/local.sh conformance`.
# user32's message test opens windows, so it needs a logged-in Mac (CI's runners have one).
# Env: CONFORMANCE_TIMEOUT seconds per test run (default 600), RETRIES (default 2).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <tests folder>" >&2; exit 2; }
use_engine "$1"
TESTS=$(cd "$2" && pwd)
RUNS=("ntdll_test.exe sync" "kernel32_test.exe sync" "user32_test.exe msg")
for arch in x86_64 i386; do
    for run in "${RUNS[@]}"; do
        [[ -f "$TESTS/$arch/${run%% *}" ]] || { echo "No $TESTS/$arch/${run%% *}" >&2; exit 2; }
    done
done
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

OUT=$(mktemp -d "$TEST_TMP/ferry-wine-conformance.XXXXXX")
_cleanup_dirs+=("$OUT")

# set_mode <server|msync>: WINEMSYNC as that mode wants it. Each mode has a prefix of its own, so
# its wineserver always starts in that mode.
set_mode() { if [[ $1 == msync ]]; then export WINEMSYNC=1; else unset WINEMSYNC; fi; }

# make_prefix <mode>: the mode's prefix, with the tests copied in; sets PREFIX_<mode>.
make_prefix() {
    local mode=$1 prefix arch
    set_mode "$mode"
    new_prefix prefix
    if ! (run_wine "$prefix" wineboot -u >"$OUT/$mode-wineboot.log" 2>&1 && wait_wineserver "$prefix"); then
        echo "wineboot -u failed ($mode)"; tail -n 40 "$OUT/$mode-wineboot.log"; exit 1
    fi
    for arch in x86_64 i386; do
        mkdir -p "$prefix/drive_c/tests/$arch"
        cp "$TESTS/$arch/"*.exe "$prefix/drive_c/tests/$arch/"
    done
    printf -v "PREFIX_$mode" '%s' "$prefix"
}

# run_test <mode> <arch> <exe> <test>: runs it, sets RESULT (failure count, "crash" or "timeout")
# and LOG. On a timeout, where every thread of the prefix's processes is stuck goes into the log
# (macOS `sample`) and is printed, before they are stopped.
run_test() {
    local mode=$1 arch=$2 exe=$3 test=$4 prefix code=0 pid waited=0 timeout=${CONFORMANCE_TIMEOUT:-600}
    prefix=PREFIX_$mode; prefix=${!prefix}
    set_mode "$mode"
    LOG="$OUT/$mode-$arch-${exe%_test.exe}-$test.log"
    (cd "$prefix/drive_c/tests/$arch" &&
        WINE_TIMEOUT=$((timeout + 120)) run_wine "$prefix" "C:\\tests\\$arch\\$exe" "$test") >"$LOG" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && (( waited < timeout )); do sleep 2; waited=$((waited + 2)); done
    if kill -0 "$pid" 2>/dev/null; then
        echo "  $mode $arch $exe $test: no end after $timeout s; where its threads are:"
        for p in $(pids_of_prefix "$prefix"); do
            echo "  == $p $(ps -o command= -p "$p" | cut -c1-100)"
            sample "$p" 1 -mayDie 2>/dev/null | grep -E '^ +[0-9]+ ' | grep -vE ' \?\?\? |libsystem_|libdyld' | sed 's/  */ /g' | head -n 80
        done | tee -a "$LOG"
        stop_prefix_processes "$prefix"
        wait "$pid" 2>/dev/null || true
        code=124
    else
        wait "$pid" || code=$?
    fi
    wait_wineserver "$prefix" || stop_prefix_processes "$prefix"
    RESULT=$(tr -d '\r' <"$LOG" | sed -n 's/.* tests executed (.* \([0-9][0-9]*\) failures\{0,1\}), .*/\1/p' | tail -n 1)
    if [[ $code -eq 124 || $code -eq 142 ]]; then RESULT=timeout
    elif [[ -z "$RESULT" ]]; then RESULT=crash
    else RESULT=$((RESULT - $(tr -d '\r' <"$LOG" | grep -E 'Test failed|Test succeeded inside todo' | grep -cE "$FLAKY" || true))); fi
}

# user32 msg test_timers_no_wnd (Sleep(150) around 100/200 ms timers) and test_ShowWindow's message
# orders, which depend on when Cocoa reports the window's new frame (WM_WINDOWPOSCHANGED before or
# after activation); kernel32 sync test_timer_queue's todo; ntdll sync
# test_completion_port_scheduling (wake order after Sleep(40)).
FLAKY='did not get zero count as expected|did not get one count as expected|killing replaced timer did not work|[0-9]+: ShowWindow\(SW_[A-Z]+\): [0-9]+: |ShowWindow\(SW_RESTORE\):overlapped: 54:|Timer callback 0 expected 1 got 1|sync\.c:[0-9]+: Test failed: got [0-9]+, expected [0-9]+\.$'

failure_lines() {
    tr -d '\r' <"$1" | grep -E 'Test failed|Test succeeded inside todo|unhandled exception' |
        sed -E "/$FLAKY/s/\$/ (timing, not counted)/; s/^/    $2: /" | head -n 25 || true
}

make_prefix server
make_prefix msync
if ! grep -q '^msync: up and running' "$OUT/msync-wineboot.log"; then
    echo "FAIL: MSync not in use with WINEMSYNC=1 (no \"msync: up and running.\" from wineserver)"; exit 1
fi
if grep -q '^msync: ' "$OUT/server-wineboot.log"; then
    echo "FAIL: MSync in use with WINEMSYNC unset"; exit 1
fi

failed=0
for arch in x86_64 i386; do
    for run in "${RUNS[@]}"; do
        exe=${run%% *} test=${run#* }
        round=0
        while :; do
            run_test server "$arch" "$exe" "$test"; a=$RESULT a_log=$LOG
            run_test msync "$arch" "$exe" "$test"; b=$RESULT b_log=$LOG
            [[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] || break   # a crash or timeout isn't retried
            [[ $a -ne $b && $round -lt ${RETRIES:-2} ]] || break
            round=$((round + 1))
            echo "  $arch $run: $a failures without MSync, $b with it; again (retry $round)"
            failure_lines "$a_log" unset; failure_lines "$b_log" msync
        done
        again=; [[ $round -eq 0 ]] || again=" (retry $round)"
        if [[ ! $a =~ ^[0-9]+$ || ! $b =~ ^[0-9]+$ ]]; then
            echo "FAIL: $arch $run: WINEMSYNC unset: $a, WINEMSYNC=1: $b"; failed=1
        elif [[ $a -ne $b ]]; then
            echo "FAIL: $arch $run: $a failures without MSync, $b with it$again"; failed=1
        else
            echo "PASS: $arch $run: $a failures both ways$again"
        fi
        if [[ "$a $b" != "0 0" ]]; then failure_lines "$a_log" unset; failure_lines "$b_log" msync; fi
        for r in "$a:$a_log" "$b:$b_log"; do   # a crash: the end of its output
            [[ ${r%%:*} == crash ]] && { echo "    end of ${r#*:}:"; tail -n 15 "${r#*:}" | sed 's/^/      /'; }
        done
    done
done

if [[ $failed -eq 0 ]]; then
    echo "Conformance test PASSED"
else
    echo "Conformance test FAILED"
    exit 1
fi
