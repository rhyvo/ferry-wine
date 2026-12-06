#!/bin/bash
# Long MSync validation (manual, or CI's build workflow run with "soak"): kernel32's sync test,
# 64- and 32-bit, SOAK_RUNS times each with WINEMSYNC=1, then tests/msync.sh at 16 threads x 8
# processes for SOAK_STRESS_SECONDS. FAIL on any hang (its threads are sampled into the output),
# crash or failure outside conformance.sh's FLAKY timing checks.
# Usage: tests/msync-soak.sh <ferry-wine-*.tar.xz | folder> <tests folder> <syncstress.exe> <syncstress32.exe>
# Env: SOAK_RUNS (default 25), SOAK_STRESS_SECONDS (default 1800), SOAK_TIMEOUT per run (default 600).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 4 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <tests folder> <syncstress.exe> <syncstress32.exe>" >&2; exit 2; }
ENGINE=$1 TESTS=$(cd "$2" && pwd)
use_engine "$ENGINE"
RUNS=${SOAK_RUNS:-25}
FLAKY=$(sed -n "s/^FLAKY='\(.*\)'$/\1/p" "$HERE/conformance.sh")
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi
export WINEMSYNC=1

failed=0
new_prefix prefix
log="$prefix.log"; _cleanup_dirs+=("$log")
run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix" || { echo "wineboot failed"; exit 1; }
grep -q '^msync: up and running' "$log" || { echo "FAIL: MSync not in use"; exit 1; }
for arch in x86_64 i386; do
    mkdir -p "$prefix/drive_c/t/$arch"; cp "$TESTS/$arch/kernel32_test.exe" "$prefix/drive_c/t/$arch/"
    ok=0 flaky=0
    for i in $(seq 1 "$RUNS"); do
        code=0
        (cd "$prefix/drive_c/t/$arch" && run_wine_watched "${SOAK_TIMEOUT:-600}" "$log" "$prefix" "C:\\t\\$arch\\kernel32_test.exe" sync) || code=$?
        summary=$(tr -d '\r' <"$log" | grep 'tests executed' | tail -n 1 | sed 's/^[0-9a-f]*://')
        n=$(sed -n 's/.* \([0-9][0-9]*\) failures\{0,1\}), .*/\1/p' <<<"$summary")
        f=$(tr -d '\r' <"$log" | grep -E 'Test failed|Test succeeded inside todo' | grep -cE "$FLAKY" || true)
        if [[ $code -eq 124 ]]; then echo "FAIL: $arch run $i hung"; failed=1
        elif [[ -z "$n" ]]; then echo "FAIL: $arch run $i crashed (exit $code)"; tr -d '\r' <"$log" | tail -n 15; failed=1
        elif (( n - f > 0 )); then echo "FAIL: $arch run $i: $summary"; tr -d '\r' <"$log" | grep -E 'Test failed|inside todo'; failed=1
        else ok=$((ok + 1)); flaky=$((flaky + f)); fi
        wait_wineserver "$prefix" || stop_prefix_processes "$prefix"
    done
    echo "$arch kernel32_test.exe sync with WINEMSYNC=1: $ok of $RUNS runs clean ($flaky FLAKY timing checks failed in all)"
done

SYNCSTRESS_SECONDS=${SOAK_STRESS_SECONDS:-1800} SYNCSTRESS_THREADS=16 SYNCSTRESS_PROCS=8 \
    "$HERE/msync.sh" "$ENGINE" "$3" "$4" || failed=1

if [[ $failed -eq 0 ]]; then echo "MSync soak PASSED"; else echo "MSync soak FAILED"; exit 1; fi
