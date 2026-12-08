#!/bin/bash
# Smoke test for a built engine.
# Usage: tests/smoke.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <vkcheck.exe>
# vkcheck.exe is tests/programs/vkcheck.c built 64-bit with Wine's mingw:
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o vkcheck.exe tests/programs/vkcheck.c
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <vkcheck.exe>" >&2; exit 2; }
use_engine "$1"
VKCHECK=$2
[[ -f "$VKCHECK" ]] || { echo "No $VKCHECK" >&2; exit 2; }

VERSION=$(tr -d '[:space:]' < "$HERE/../VERSION")
failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
# skip: loud on purpose, in the log, as a CI annotation and in the job summary.
skip() {
    echo "SKIP: $1"
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        echo "::warning title=smoke.sh skipped a check::$1"
        [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || echo "**SKIP:** $1" >> "$GITHUB_STEP_SUMMARY"
    fi
}

# Without a Metal GPU that MoltenVK can use (CI's virtual machines), the Wine checks run with
# Vulkan turned off and the Vulkan check is skipped; see no_usable_metal in lib.sh.
if vulkan_off_why=$(no_usable_metal); then
    vulkan_off
    skip "Vulkan: $vulkan_off_why, so this run has Vulkan turned off and doesn't check patch 0003"
fi

# 0. Runs on Ferry's minimum macOS: no binary in the engine may need a newer one.
MIN_MACOS=14.0
too_new=$(macho_too_new "${ENGINE_DIR%/Contents/Resources/wine}" "$MIN_MACOS")   # Wine and the notifier app
if [[ -z "$too_new" ]]; then pass "every Mach-O runs on macOS $MIN_MACOS"
else fail "Mach-O files need a macOS newer than $MIN_MACOS:"; sed "s|${ENGINE_DIR%/Contents/Resources/wine}/||" <<<"$too_new"; fi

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

# 5. Vulkan finds a device through the engine's own MoltenVK (patch 0003), not a driver elsewhere
#    on the machine (CI's /opt/local, a local build's MacPorts). With VK_LOADER_DEBUG=driver the
#    loader names every driver manifest it found; each must be inside the engine, and the library
#    each one names must resolve to a file inside the engine too.
vklog="$prefix.vulkan.log"
_cleanup_dirs+=("$vklog")
if [[ -z "${vulkan_off_why:-}" ]]; then
engine_real=$(cd "$ENGINE_DIR" && pwd -P)
out=$( (unset VK_DRIVER_FILES VK_ICD_FILENAMES; VK_LOADER_DEBUG=driver run_wine "$prefix" "$VKCHECK") 2>"$vklog" | tr -d '\r') || true
devices=$(sed -n 's/^VULKAN_DEVICES=//p' <<<"$out")
manifests=$(tr -d '\r' < "$vklog" | sed -n 's/.*Found ICD manifest file \(.*\), version.*/\1/p' | sort -u)
bad=
while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    lib=$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$m" 2>/dev/null)
    [[ "$lib" == /* ]] || lib="$(dirname "$m")/$lib"
    lib_real=$( (cd "$(dirname "$lib")" 2>/dev/null && echo "$(pwd -P)/$(basename "$lib")") || true)
    [[ "$m" == "$engine_real"/* && -f "$lib_real" && "$lib_real" == "$engine_real"/* ]] || bad+="$m -> ${lib_real:-$lib}; "
done <<<"$manifests"
if [[ "${devices:-0}" -ge 1 && -n "$manifests" && -z "$bad" ]]; then
    pass "Vulkan: $devices device(s) ($(sed -n 's/^VULKAN_DEVICE=//p' <<<"$out")) through the engine's own MoltenVK"
else
    fail "Vulkan: ${out:-no output}; driver manifests found: ${manifests:-none}${bad:+; outside the engine or missing: $bad}"
    grep -a "ERROR" "$vklog" | sort -u | head -n 5
fi
fi

# 6. Windows libraries install: Microsoft Visual C++ redistributables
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
