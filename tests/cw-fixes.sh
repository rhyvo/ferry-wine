#!/bin/bash
# Tests the fixes from CodeWeavers' open-source Wine that a test program can show, most of them for
# Rosetta 2:
#   - patch 0007: XGETBV works, an exception handler and a direct system call (syscall
#     instruction) keep the program's MXCSR, and setting debug registers succeeds
#     (tests/programs/cpucheck.c, 64-bit);
#   - patch 0008: 10,000 suspensions of threads switching between 32- and 64-bit code, without a
#     crash or hang (tests/programs/wow64switch.c, 32-bit);
#   - patch 0018: a 32-bit program sets a flat 32-bit LDT entry and reads it back (not refused), and
#     a 16-bit one is set or, where Rosetta 2 doesn't support it, refused without hanging
#     (wow64switch.exe ldt);
#   - patch 0010: the display-mode count from EnumDisplaySettings (tests/programs/modecount.c). With
#     a baseline engine as 6th argument, it must be higher than the baseline's on Apple silicon when
#     the display has valid modes macOS doesn't mark safe (counted by tests/displaymodes.swift), and
#     the same otherwise; without one the count is only printed;
#   - patch 0009: a 32-bit program's GL buffer map is mapped below 4 GB instead of copied, and
#     reads and writes through it are right (tests/programs/glmap.c, 32-bit; skipped without GL);
#   - patch 0014: code another process changed with WriteProcessMemory runs in its new form
#     (tests/programs/xprocwrite.c, 64-bit);
#   - patch 0015: run as EpicGamesLauncher.exe, an owner-only GetNamedSecurityInfoW query (no DACL
#     pointer) doesn't crash, and the owner and ACL come back rewritten (tests/programs/aclcheck.c);
#   - patch 0019: WINENCPU=2 reports 2 processors, WINE_HEAP_ZERO_MEMORY=1 zeroes heap blocks
#     (cpucheck.exe knobs).
# On an Intel Mac everything runs natively and must pass too.
# Usage: tests/cw-fixes.sh <engine .tar.xz | folder> <cpucheck.exe> <wow64switch.exe> <modecount.exe> <xprocwrite.exe> <glmap.exe> <aclcheck.exe> [baseline engine]
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o cpucheck.exe tests/programs/cpucheck.c
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o wow64switch.exe tests/programs/wow64switch.c
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o modecount.exe tests/programs/modecount.c
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o xprocwrite.exe tests/programs/xprocwrite.c
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o glmap.exe tests/programs/glmap.c -lopengl32 -lgdi32
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o aclcheck.exe tests/programs/aclcheck.c -ladvapi32
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 7 || $# -eq 8 ]] || { echo "Usage: $0 <engine> <cpucheck.exe> <wow64switch.exe> <modecount.exe> <xprocwrite.exe> <glmap.exe> <aclcheck.exe> [baseline engine]" >&2; exit 2; }
CPUCHECK=$2 SWITCH=$3 MODECOUNT=$4 XPROC=$5 GLMAP=$6 ACLCHECK=$7 BASELINE=${8:-}
for f in "$CPUCHECK" "$SWITCH" "$MODECOUNT" "$XPROC" "$GLMAP" "$ACLCHECK"; do [[ -f "$f" ]] || { echo "No $f" >&2; exit 2; }; done
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi
apple_silicon=$([[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == 1 ]] && echo 1 || echo 0)

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# mode_count <engine> <variable>: MODES= from modecount.exe under that engine (empty if none
# printed), stored in <variable>. Not `$(mode_count)`: a subshell would lose the cleanup
# registration of the engine and prefix it makes.
mode_count() {
    local prefix out
    use_engine "$1"
    new_prefix prefix
    out=$(WINE_TIMEOUT=120 run_wine "$prefix" "$MODECOUNT" 2>/dev/null | tr -d '\r' | sed -n 's/^MODES=//p') || true
    WINEPREFIX="$prefix" with_timeout 60 "$WINESERVER" -k >/dev/null 2>&1 || true
    printf -v "$2" '%s' "$out"
}

baseline_modes=
if [[ -n "$BASELINE" ]]; then mode_count "$BASELINE" baseline_modes; fi

use_engine "$1"
new_prefix prefix
log="$prefix.log"
_cleanup_dirs+=("$log")
if ! { run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix"; }; then
    echo "wineboot -u failed"; tail -n 40 "$log"; exit 1
fi

# 1. cpucheck.exe (patch 0007)
out=$(WINE_TIMEOUT=120 run_wine "$prefix" "$CPUCHECK" 2>&1 | tr -d '\r') || true
echo "$out" | grep -E '^[A-Z_]+=' | sed 's/^/  /'
val() { sed -n "s/^$1=//p" <<<"$out" | head -n 1; }
[[ "$(val ROSETTA)" == 1 ]] && echo "  (Rosetta 2)" || echo "  (no Rosetta 2: native x86_64)"
x=$(val XGETBV)
if [[ -z "$x" ]]; then fail "cpucheck.exe printed no XGETBV line (crashed?)"
elif [[ "$x" == crash ]]; then fail "XGETBV raised an exception"
elif (( (x & 3) == 3 )); then pass "XGETBV returns $x"
else fail "XGETBV returns $x (x87 and SSE bits should be set)"; fi
for k in MXCSR_EXCEPTION MXCSR_AFTER_EXCEPTION MXCSR_SYSCALL; do
    x=$(val $k)
    if [[ "$x" == skip ]]; then echo "NOTE: $k skipped (no syscall number found in ntdll)"
    elif [[ "$x" == 0xffc0 ]]; then pass "$k is the program's 0xffc0"
    else fail "$k is ${x:-missing}, should be the program's 0xffc0"; fi
done
for k in SET_DEBUG_REGS SET_DEBUG_REGS_SELF; do
    x=$(val $k)
    if [[ "$x" == ok ]]; then pass "$k: setting debug registers succeeds"
    else fail "$k: setting debug registers: ${x:-no result} $(val ${k}_ERROR)"; fi
done

# 2. wow64switch.exe (patch 0008)
out=$(WINE_TIMEOUT=300 run_wine "$prefix" "$SWITCH" 2>&1 | tr -d '\r') || true
if line=$(grep -m1 '^SWITCH_OK' <<<"$out"); then pass "32-bit: $line"
else fail "32-bit switch test didn't finish: $(tail -n 5 <<<"$out" | tr '\n' ' ')"; fi

# 2b. wow64switch.exe ldt (patch 0018): a flat 32-bit LDT entry is set and reads back (not refused); a
#     16-bit one gets an answer instead of hanging: set, or refused where Rosetta 2 doesn't support it
out=$(WINE_TIMEOUT=60 run_wine "$prefix" "$SWITCH" ldt 2>&1 | tr -d '\r') || true
ldt() { { grep -o "$1=[0-9a-zx]*" <<<"$out" || true; } | head -n 1 | sed "s/^$1=//"; }  # Rosetta may print on the same line
x=$(ldt LDT32_STATUS)
if [[ "$x" == 0x00000000 && "$(ldt LDT32_READBACK)" == ok ]]; then pass "flat 32-bit LDT entry is set and reads back (not refused)"
else fail "flat 32-bit LDT entry: status ${x:-none (hung?)}, read back $(ldt LDT32_READBACK)"; fi
x=$(ldt LDT16_STATUS)
if [[ "$x" == 0x00000000 && "$(ldt LDT16_READBACK)" == ok ]]; then pass "16-bit LDT entry is set and reads back"
elif [[ "$x" == 0xc0000002 && "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]]; then pass "16-bit LDT entry refused without hanging (Rosetta 2 doesn't support it here)"
else fail "16-bit LDT entry: status ${x:-none, it hung}, read back $(ldt LDT16_READBACK)"; fi
WINEPREFIX="$prefix" with_timeout 60 "$WINESERVER" -k >/dev/null 2>&1 || true

# 3. xprocwrite.exe (patch 0014)
out=$(WINE_TIMEOUT=180 run_wine "$prefix" "$XPROC" 2>&1 | tr -d '\r') || true
x=$(sed -n 's/^XPROC_WRITE=//p' <<<"$out")
if [[ "$x" == 2 ]]; then pass "code changed by another process runs in its new form"
elif [[ "$x" == 1 ]]; then fail "code changed by another process still ran in its old form"
else fail "xprocwrite.exe gave no result: $(tail -n 3 <<<"$out" | tr '\n' ' ')"; fi

# 3b. glmap.exe (patch 0009): the map is right, and on macOS remapped rather than copied
out=$(WINEDEBUG=trace+opengl WINE_TIMEOUT=120 run_wine "$prefix" "$GLMAP" 2>&1 | tr -d '\r') || true
x=$(sed -n 's/^GLMAP=//p' <<<"$out")
if [[ "$x" == skip* ]]; then echo "NOTE: 32-bit GL map test skipped: ${x#skip }"
elif [[ "$x" != ok ]]; then fail "32-bit GL buffer map: ${x:-no result}"
elif grep -q 'wow64_map_buffer remapped pointer' <<<"$out"; then pass "32-bit GL buffer map is remapped below 4 GB, reads and writes are right"
elif grep -q 'wow64_map_buffer returning copy buffer' <<<"$out"; then fail "32-bit GL buffer map was copied instead of remapped"
else pass "32-bit GL buffer map reads and writes are right (the driver's pointer was below 4 GB already)"; fi

# 3c. aclcheck.exe as EpicGamesLauncher.exe (patch 0015)
mkdir -p "$prefix/drive_c/acltest"
cp "$ACLCHECK" "$prefix/drive_c/acltest/EpicGamesLauncher.exe"
out=$(WINE_TIMEOUT=120 run_wine "$prefix" 'C:\acltest\EpicGamesLauncher.exe' 2>&1 | tr -d '\r') || true
acl() { { grep -o "^$1=.*" <<<"$out" || true; } | head -n 1 | sed "s/^$1=//"; }
if ! grep -qx ACL_DONE <<<"$out"; then fail "EpicGamesLauncher.exe's security queries crashed: $(tail -n 3 <<<"$out" | tr '\n' ' ')"
elif [[ "$(acl ACL_OWNER_ONLY)" != ok ]]; then fail "owner-only GetNamedSecurityInfoW failed"
elif [[ "$(acl OWNER)" != S-1-5-32-544 ]]; then fail "EpicGamesLauncher.exe sees owner $(acl OWNER), expected Administrators (S-1-5-32-544)"
elif (( $(acl ACL_ENTRIES) < 3 )); then fail "EpicGamesLauncher.exe sees $(acl ACL_ENTRIES) ACL entries, expected the 3 added"
else pass "as EpicGamesLauncher.exe, an owner-only query works, owner S-1-5-32-544, $(acl ACL_ENTRIES) ACL entries"; fi

# 4. cpucheck.exe knobs (patch 0019)
out=$(WINE_TIMEOUT=120 run_wine "$prefix" "$CPUCHECK" knobs 2>&1 | tr -d '\r') || true
nproc=$(val NPROC) zeroed=$(val HEAP_ZEROED)
out=$(WINENCPU=2 WINE_HEAP_ZERO_MEMORY=1 WINE_TIMEOUT=120 run_wine "$prefix" "$CPUCHECK" knobs 2>&1 | tr -d '\r') || true
echo "  without: NPROC=$nproc HEAP_ZEROED=$zeroed; with WINENCPU=2 WINE_HEAP_ZERO_MEMORY=1: NPROC=$(val NPROC) HEAP_ZEROED=$(val HEAP_ZEROED)"
if [[ -z "$nproc" ]]; then fail "cpucheck.exe knobs printed no NPROC"
elif (( nproc <= 2 )); then echo "NOTE: only $nproc processors here, WINENCPU=2 can't lower it"
elif [[ "$(val NPROC)" == 2 ]]; then pass "WINENCPU=2 reports 2 of $nproc processors"
else fail "WINENCPU=2 reports $(val NPROC) of $nproc processors"; fi
if [[ "$(val HEAP_ZEROED)" == 1 ]]; then pass "WINE_HEAP_ZERO_MEMORY=1: reused heap blocks come back zeroed"
else fail "WINE_HEAP_ZERO_MEMORY=1: reused heap blocks aren't zeroed (${zeroed:-?} without it)"; fi

# 5. modecount.exe (patch 0010)
modes=$(WINE_TIMEOUT=120 run_wine "$prefix" "$MODECOUNT" 2>/dev/null | tr -d '\r' | sed -n 's/^MODES=//p') || true
if [[ -z "$modes" && -z "$baseline_modes" ]]; then echo "NOTE: no display modes reported (no display here?)"
elif [[ -z "$modes" ]]; then fail "modecount.exe printed no MODES"
elif [[ -z "$baseline_modes" ]]; then echo "NOTE: $modes display modes (no baseline engine to compare with)"
elif (( apple_silicon )); then
    unsafe=
    if tools=$(mktemp -d "$TEST_TMP/ferry-wine-modes.XXXXXX") && _cleanup_dirs+=("$tools") &&
       swiftc -O -o "$tools/displaymodes" "$HERE/displaymodes.swift" 2>/dev/null; then
        info=$("$tools/displaymodes")
        unsafe=$(sed -n 's/.*unsafe=//p' <<<"$info")
        echo "  main display (macOS): $info"
    fi
    if [[ -z "$unsafe" ]]; then echo "NOTE: Apple silicon: $modes display modes, baseline $baseline_modes (no swiftc to count the display's modes)"
    elif (( unsafe > 0 )); then
        if (( modes > baseline_modes )); then pass "Apple silicon: $modes display modes, baseline $baseline_modes"
        else fail "Apple silicon: $modes display modes, should be more than the baseline's $baseline_modes ($unsafe valid modes aren't marked safe)"; fi
    elif (( modes == baseline_modes )); then
        pass "Apple silicon: $modes display modes as the baseline; this display marks every valid mode safe, so there is nothing to add"
    else fail "Apple silicon: $modes display modes, the baseline has $baseline_modes, and the display has no unsafe modes"; fi
else
    if (( modes == baseline_modes )); then pass "Intel: $modes display modes, as the baseline"
    else fail "Intel: $modes display modes, the baseline has $baseline_modes"; fi
fi

if [[ $failures -eq 0 ]]; then
    echo "cw-fixes test PASSED"
else
    echo "cw-fixes test FAILED ($failures failed)"
    exit 1
fi
