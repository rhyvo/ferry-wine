#!/bin/bash
# Tests WINE_LARGE_ADDRESS_AWARE=1 (patches/0001-ntdll-WINE_LARGE_ADDRESS_AWARE.patch): it makes a
# 32-bit program large address aware, so it can use up to 4 GB.
# Usage: tests/laa.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <laa.exe>
# laa.exe is tests/programs/laa.c built with Wine's mingw, explicitly not large address aware
# (lld's MinGW driver has no --disable-large-address-aware; -Xlink passes the switch to its PE linker):
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -Wl,-Xlink=-largeaddressaware:no -o laa.exe tests/programs/laa.c
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <laa.exe>" >&2; exit 2; }
use_engine "$1"
LAA_EXE=$2
[[ -f "$LAA_EXE" ]] || { echo "No $LAA_EXE" >&2; exit 2; }
unset WINE_LARGE_ADDRESS_AWARE
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

new_prefix prefix
log="$prefix.log"
_cleanup_dirs+=("$log")
if ! { run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix"; }; then
    echo "wineboot -u failed"; tail -n 40 "$log"; exit 1
fi

# max_address: laa.exe's MAX_ADDRESS, in hex without the 0x.
max_address() { run_wine "$prefix" "$LAA_EXE" 2>&1 | tr -d '\r' | sed -n 's/^MAX_ADDRESS=0x//p'; }

# 1. Without the variable: the usual 2 GB.
max=$(max_address) || true
if [[ -z "$max" ]]; then fail "laa.exe printed no MAX_ADDRESS"
elif (( 16#$max < 0x80000000 )); then pass "without the variable, MAX_ADDRESS=0x$max is below 0x80000000"
else fail "without the variable, MAX_ADDRESS=0x$max should be below 0x80000000"; fi

# 2. With WINE_LARGE_ADDRESS_AWARE=1: above 2 GB.
max=$(WINE_LARGE_ADDRESS_AWARE=1 max_address) || true
if [[ -z "$max" ]]; then fail "with WINE_LARGE_ADDRESS_AWARE=1, laa.exe printed no MAX_ADDRESS"
elif (( 16#$max > 0x80000000 )); then pass "with WINE_LARGE_ADDRESS_AWARE=1, MAX_ADDRESS=0x$max is above 0x80000000"
else fail "with WINE_LARGE_ADDRESS_AWARE=1, MAX_ADDRESS=0x$max should be above 0x80000000"; fi

# 3. 64-bit programs are unaffected by it.
out=$(WINE_LARGE_ADDRESS_AWARE=1 run_wine "$prefix" cmd /c echo ok64 2>&1 | tr -d '\r') || true
if grep -qx ok64 <<<"$out"; then pass "with WINE_LARGE_ADDRESS_AWARE=1, 64-bit cmd /c echo ok64"
else fail "with WINE_LARGE_ADDRESS_AWARE=1, 64-bit cmd /c echo ok64 printed: $out"; fi

if [[ $failures -eq 0 ]]; then
    echo "LAA test PASSED"
else
    echo "LAA test FAILED ($failures failed)"
    exit 1
fi
