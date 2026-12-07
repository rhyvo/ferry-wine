#!/bin/bash
# Tests WINE_LARGE_ADDRESS_AWARE=1 (patches/0001-ntdll-WINE_LARGE_ADDRESS_AWARE.patch): it makes a
# 32-bit program large address aware, so it can use up to 4 GB. Also patch 0012: the same from
# HKCU\Software\Wine\AppDefaults\<app.exe>\LargeAddressAware, and GlobalMemoryStatus agreeing.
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

# total_virtual: laa.exe's TOTAL_VIRTUAL (GlobalMemoryStatus), in hex without the 0x.
total_virtual() { run_wine "$prefix" "$LAA_EXE" 2>&1 | tr -d '\r' | sed -n 's/^TOTAL_VIRTUAL=0x//p'; }

# 4. GlobalMemoryStatus agrees (patch 0012): 2 GB at most without the variable, more with it.
tv=$(total_virtual) || true
if [[ -z "$tv" ]]; then fail "laa.exe printed no TOTAL_VIRTUAL"
elif (( 16#$tv <= 0x7fffffff )); then pass "without the variable, GlobalMemoryStatus total virtual 0x$tv is 2 GB at most"
else fail "without the variable, GlobalMemoryStatus total virtual 0x$tv should be 2 GB at most"; fi
tv=$(WINE_LARGE_ADDRESS_AWARE=1 total_virtual) || true
if [[ -z "$tv" ]]; then fail "with WINE_LARGE_ADDRESS_AWARE=1, laa.exe printed no TOTAL_VIRTUAL"
elif (( 16#$tv > 0x7fffffff )); then pass "with WINE_LARGE_ADDRESS_AWARE=1, GlobalMemoryStatus total virtual 0x$tv is above 2 GB"
else fail "with WINE_LARGE_ADDRESS_AWARE=1, GlobalMemoryStatus total virtual 0x$tv should be above 2 GB"; fi

# 5. HKCU\Software\Wine\AppDefaults\laa.exe\LargeAddressAware (patch 0012): 0 changes nothing, 1 is
# the same as the variable.
key="HKCU\\Software\\Wine\\AppDefaults\\$(basename "$LAA_EXE")"
for v in 0 1; do
    if ! run_wine "$prefix" reg add "$key" /v LargeAddressAware /t REG_DWORD /d $v /f >/dev/null 2>&1; then
        fail "reg add $key LargeAddressAware=$v failed"; continue
    fi
    max=$(max_address) || true
    tv=$(total_virtual) || true
    if [[ -z "$max" || -z "$tv" ]]; then fail "with LargeAddressAware=$v, laa.exe printed no MAX_ADDRESS or TOTAL_VIRTUAL"
    elif [[ $v == 0 ]] && (( 16#$max < 0x80000000 && 16#$tv <= 0x7fffffff )); then
        pass "with LargeAddressAware=0, MAX_ADDRESS=0x$max and total virtual 0x$tv stay below 2 GB"
    elif [[ $v == 1 ]] && (( 16#$max > 0x80000000 && 16#$tv > 0x7fffffff )); then
        pass "with LargeAddressAware=1, MAX_ADDRESS=0x$max and total virtual 0x$tv are above 2 GB"
    else fail "with LargeAddressAware=$v, MAX_ADDRESS=0x$max, total virtual 0x$tv"; fi
done
run_wine "$prefix" reg delete "$key" /f >/dev/null 2>&1 || true

if [[ $failures -eq 0 ]]; then
    echo "LAA test PASSED"
else
    echo "LAA test FAILED ($failures failed)"
    exit 1
fi
