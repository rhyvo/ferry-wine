#!/bin/bash
# Long MSync validation (manual, or CI's build workflow run with "soak"): kernel32's sync test,
# 64- and 32-bit, SOAK_RUNS times each with WINEMSYNC=1, then tests/msync.sh at 16 threads x 8
# processes for SOAK_STRESS_SECONDS. FAIL on any hang (its threads are sampled into the output),
# crash or failure outside conformance.sh's FLAKY timing checks.
# Usage: tests/msync-soak.sh <ferry-wine-*.tar.xz | folder> <tests folder> <syncstress.exe> <syncstress32.exe>
# Env: SOAK_RUNS (default 25), SOAK_STRESS_SECONDS (default 1800), SOAK_TIMEOUT per run (default 600),
#      SOAK_BASELINE=1 also runs kernel32's test as often with WINEMSYNC unset (reported, for comparison),
#      SOAK_LOGS: folder that keeps the full log of every failed run (default: a new temp folder).
# The runs log Wine's errors for sync, seh, server and module, so a crash shows why.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 4 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <tests folder> <syncstress.exe> <syncstress32.exe>" >&2; exit 2; }
ENGINE=$1 TESTS=$(cd "$2" && pwd)
use_engine "$ENGINE"
RUNS=${SOAK_RUNS:-25}
FLAKY=$(sed -n "s/^FLAKY='\(.*\)'$/\1/p" "$HERE/conformance.sh")
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi
export WINEDEBUG=-all,err+sync,err+seh,err+server,err+module
export WATCH_BACKTRACE=1   # a hung run also gets winedbg backtraces
LOGS=${SOAK_LOGS:-$(mktemp -d "$TEST_TMP/ferry-wine-soak-logs.XXXXXX")}; mkdir -p "$LOGS"
failed=0

# soak_mode <msync|unset>: the kernel32 runs in a prefix of that mode. Failures with MSync fail the
# soak; without it (SOAK_BASELINE=1) they are Wine's own and only reported, for comparison.
soak_mode() {
    local mode=$1 prefix log arch ok flaky i code summary n f bad
    if [[ $mode == msync ]]; then export WINEMSYNC=1; else unset WINEMSYNC; fi
    new_prefix prefix
    log="$prefix.log"; _cleanup_dirs+=("$log" "$log.samples" "$log.winedbg")
    run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix" || { echo "wineboot failed"; exit 1; }
    if [[ $mode == msync ]]; then grep -q '^msync: up and running' "$log" || { echo "FAIL: MSync not in use"; exit 1; }; fi
    for arch in x86_64 i386; do
        mkdir -p "$prefix/drive_c/t/$arch"; cp "$TESTS/$arch/kernel32_test.exe" "$prefix/drive_c/t/$arch/"
        ok=0 flaky=0
        for i in $(seq 1 "$RUNS"); do
            code=0
            (cd "$prefix/drive_c/t/$arch" && run_wine_watched "${SOAK_TIMEOUT:-600}" "$log" "$prefix" "C:\\t\\$arch\\kernel32_test.exe" sync) || code=$?
            summary=$(tr -d '\r' <"$log" | grep 'tests executed' | tail -n 1 | sed 's/^[0-9a-f]*://') || true
            n=$(sed -n 's/.* \([0-9][0-9]*\) failures\{0,1\}), .*/\1/p' <<<"$summary")
            f=$(tr -d '\r' <"$log" | grep -E 'Test failed|Test succeeded inside todo' | grep -cE "$FLAKY" || true)
            bad=
            if [[ $code -eq 124 ]]; then bad="hung"
            elif [[ -z "$n" ]]; then bad="crashed (exit $code)"
            elif (( n - f > 0 )); then bad="$summary"
            else ok=$((ok + 1)); flaky=$((flaky + f)); fi
            if [[ -n "$bad" ]]; then
                [[ $mode == msync ]] && failed=1
                cp "$log" "$LOGS/$mode-$arch-run$i.log"
                [[ ! -f "$log.samples" ]] || mv "$log.samples" "$LOGS/$mode-$arch-run$i.samples"
                [[ ! -f "$log.winedbg" ]] || mv "$log.winedbg" "$LOGS/$mode-$arch-run$i.winedbg"
                echo "FAIL ($mode): $arch run $i: $bad (full log: $LOGS/$mode-$arch-run$i.log)"
                tr -d '\r' <"$log" | grep -E 'Test failed|inside todo|err:|msync|exception|tests executed' | sort | uniq -c | sort -rn | head -n 25
            fi
            wait_wineserver "$prefix" || stop_prefix_processes "$prefix"
        done
        echo "$arch kernel32_test.exe sync ($mode): $ok of $RUNS runs clean ($flaky FLAKY timing checks failed in all)"
    done
}

[[ "${SOAK_BASELINE:-}" != 1 && "${SOAK_BASELINE:-}" != true ]] || soak_mode unset
soak_mode msync

export WINEMSYNC=1
SYNCSTRESS_SECONDS=${SOAK_STRESS_SECONDS:-1800} SYNCSTRESS_THREADS=16 SYNCSTRESS_PROCS=8 \
    "$HERE/msync.sh" "$ENGINE" "$3" "$4" || failed=1

if [[ $failed -eq 0 ]]; then echo "MSync soak PASSED"; else echo "MSync soak FAILED"; exit 1; fi
