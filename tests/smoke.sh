#!/bin/bash
# Smoke test for a built engine.
# Usage: tests/smoke.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder>
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 1 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder>" >&2; exit 2; }
use_engine "$1"

VERSION=$(tr -d '[:space:]' < "$HERE/../VERSION")
failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# 0. Runs on Ferry's minimum macOS: no binary in the engine may need a newer one.
MIN_MACOS=14.0
too_new=$(macho_too_new "$ENGINE_DIR" "$MIN_MACOS")
if [[ -z "$too_new" ]]; then pass "every Mach-O runs on macOS $MIN_MACOS"
else fail "Mach-O files need a macOS newer than $MIN_MACOS:"; sed "s|$ENGINE_DIR/||" <<<"$too_new"; fi

new_prefix prefix
log="$prefix.log"
_cleanup_dirs+=("$log")

# 1. Version string
out=$(run_wine "$prefix" --version | tr -d '\r') || true
if [[ "$out" == "wine-$VERSION (Staging)" ]]; then pass "wine --version: $out"
else fail "wine --version printed '$out', expected 'wine-$VERSION (Staging)'"; fi

# 2. Environment setup. Keep Wine's own diagnostics for the FreeType check below.
if WINEDEBUG=-all,err+winediag run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix"; then
    pass "wineboot -u exits 0"
    if grep -q "cannot find the FreeType font library" "$log"; then
        fail "Wine can't find its bundled FreeType"
    else
        pass "FreeType found"
    fi
else
    fail "wineboot -u failed"; tail -n 40 "$log"
fi

# 3. 64-bit cmd
out=$(run_wine "$prefix" cmd /c echo ok 2>&1 | tr -d '\r') || true
if grep -qx ok <<<"$out"; then pass "cmd /c echo ok"
else fail "cmd /c echo ok printed: $out"; fi

# 4. 32-bit cmd (WoW64)
out=$(run_wine "$prefix" 'C:\windows\syswow64\cmd.exe' /c echo ok32 2>&1 | tr -d '\r') || true
if grep -qx ok32 <<<"$out"; then pass "32-bit cmd /c echo ok32"
else fail "32-bit cmd /c echo ok32 printed: $out"; fi

# 5. Windows libraries install: Microsoft Visual C++ redistributables
downloads=$(mktemp -d "$TEST_TMP/ferry-wine-downloads.XXXXXX")
_cleanup_dirs+=("$downloads")
for arch in x86 x64; do
    exe="$downloads/vc_redist.$arch.exe"
    if ! curl -fsSL --retry 3 -o "$exe" "https://aka.ms/vs/17/release/vc_redist.$arch.exe"; then
        fail "download vc_redist.$arch.exe"; continue
    fi
    code=0
    WINE_TIMEOUT=900 run_wine "$prefix" "$exe" /install /quiet /norestart >>"$log" 2>&1 || code=$?
    wait_wineserver "$prefix" || true
    if [[ $code -eq 0 ]]; then pass "vc_redist.$arch.exe /install /quiet /norestart"
    else fail "vc_redist.$arch.exe exited $code"; fi
done

if [[ $failures -eq 0 ]]; then
    echo "Smoke test PASSED"
else
    echo "Smoke test FAILED ($failures failed)"
    exit 1
fi
