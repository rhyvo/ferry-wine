#!/bin/bash
# Tests MSync (WINEMSYNC=1, patches/0005-msync.patch) under load: tests/programs/syncstress.c runs
# for 120 s with 8 threads in each of 4 processes (with a 32-bit build, every other child process is
# 32-bit, so 32- and 64-bit programs share the objects), checking every result.
# Usage: tests/msync.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <syncstress.exe> [syncstress32.exe]
# syncstress.exe is built 64-bit, syncstress32.exe 32-bit, with Wine's mingw:
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o syncstress.exe tests/programs/syncstress.c
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o syncstress32.exe tests/programs/syncstress.c
# PASS: wineserver says "msync: up and running.", the program ends with "SYNCSTRESS OK", nothing
# logs an MSync error or warning, and no process of the test prefix is left afterwards.
# Env: SYNCSTRESS_SECONDS (default 120), SYNCSTRESS_THREADS (8), SYNCSTRESS_PROCS (4).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 || $# -eq 3 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <syncstress.exe> [syncstress32.exe]" >&2; exit 2; }
use_engine "$1"
for f in "${@:2}"; do [[ -f "$f" ]] || { echo "No $f" >&2; exit 2; }; done
SECS=${SYNCSTRESS_SECONDS:-120}
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi
export WINEMSYNC=1

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

new_prefix prefix
log="$prefix.log"
_cleanup_dirs+=("$log")
if ! { run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix"; }; then
    echo "wineboot -u failed"; tail -n 40 "$log"; exit 1
fi
cp "$2" "$prefix/drive_c/syncstress.exe"
args=("C:\\syncstress.exe" "$SECS" "${SYNCSTRESS_THREADS:-8}" "${SYNCSTRESS_PROCS:-4}")
if [[ $# -eq 3 ]]; then cp "$3" "$prefix/drive_c/syncstress32.exe"; args+=("C:\\syncstress32.exe"); fi

# wineserver has exited after wineboot, so this run starts a new one and its log line shows here.
echo "Running syncstress for $SECS s with WINEMSYNC=1…"
code=0
WINEDEBUG=-all,err+sync WINE_TIMEOUT=$((SECS + 300)) run_wine "$prefix" "${args[@]}" >"$log" 2>&1 || code=$?
tr -d '\r' <"$log" | grep -E '^(msync|SYNCSTRESS)' | head -n 20 || true

# 1. MSync was in use.
if grep -q '^msync: up and running' "$log"; then pass "wineserver uses MSync"
else fail "MSync not in use (no \"msync: up and running.\" from wineserver)"; fi

# 2. Every operation gave the result Windows guarantees, and the run ended.
result=$(tr -d '\r' <"$log" | grep '^SYNCSTRESS' | tail -n 1 || true)
if [[ $code -eq 0 && "$result" == "SYNCSTRESS OK ops="* ]]; then pass "$result"
else fail "syncstress exited with $code: ${result:-no result}"; tail -n 30 "$log"; fi

# 3. MSync logged no error or warning (wineserver's "msync: error/warn…", and the programs' err:sync
#    lines from MSync's own functions). Other err:sync lines (e.g. a critical section waited on for
#    more than 5 s on a loaded machine) are Wine's and only shown.
if errs=$(grep -E '^msync: (error|warn)|:err:sync:(msync_|server_register_wait|server_remove_wait|request_shm_from_server|get_shm_slow)' "$log"); then
    fail "MSync logged: $(head -n 5 <<<"$errs")"
else pass "no MSync errors or warnings"; fi
grep ':err:sync:' "$log" | grep -vE ':err:sync:(msync_|server_register_wait|server_remove_wait|request_shm_from_server|get_shm_slow)' |
    sed 's/^/NOTE: /' | head -n 5 || true

# 4. Nothing of the prefix is left running: wineserver exits by itself once the last process is gone.
if ! wait_wineserver "$prefix"; then fail "wineserver didn't exit"; fi
sleep 2
left=$(pids_of_prefix "$prefix")
if [[ -z "$left" ]]; then pass "no process of the test prefix left"
else fail "processes of the test prefix still running: $left"; stop_prefix_processes "$prefix"; fi

if [[ $failures -eq 0 ]]; then
    echo "MSync test PASSED"
else
    echo "MSync test FAILED ($failures failed)"
    exit 1
fi
