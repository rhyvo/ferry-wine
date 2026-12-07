#!/bin/bash
# Tests the launcher rule table of patch 0002 (kernelbase CreateProcessInternalW): a table entry's
# browser process (its image name, under its folder hint, started without --type=) gets exactly
# that entry's switches appended; everything else keeps its command line.
# Usage: tests/launchers.sh <ferry-wine-*-macos-x64.tar.xz | unpacked folder> <proclist.exe>
# proclist.exe is tests/programs/proclist.c (64-bit). The test copies it under each image name into
# each folder and starts it there, and it prints its own command line as it got it. It is started
# both ways a launcher's browser process can start: from cmd /c, so through CreateProcess, as a
# launcher starts it; and as `wine C:\…\<image>`, which Ferry uses: Wine's loader then maps a
# same-arch exe itself, GUI or console, without CreateProcess (dlls/ntdll/unix/env.c), so the
# switches must come from kernelbase's start-up.
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o proclist.exe tests/programs/proclist.c -lntdll
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <proclist.exe>" >&2; exit 2; }
use_engine "$1"
PROCLIST=$2
[[ -f "$PROCLIST" ]] || { echo "No $PROCLIST" >&2; exit 2; }
unset FERRY_STEAM_CEF FERRY_LAUNCHER_CEF
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

# The table in patch 0002, as image|folder under C:\ (Windows path)|switches. Steam's row is the
# default FERRY_STEAM_CEF mode. Only rows verified in docs/launcher-findings.md belong here.
STEAM_SINGLE="--disable-gpu --disable-gpu-compositing --single-process --no-sandbox"
STEAM_INPROCESS="--disable-gpu --disable-gpu-compositing --in-process-gpu --no-sandbox"
LAUNCHER_ROWS=(
    'EADesktop.exe|Program Files\Electronic Arts\EA Desktop\13.841.0.6354\EA Desktop|--in-process-gpu --disable-gpu-compositing'
    'Battle.net.exe|Program Files (x86)\Battle.net|--in-process-gpu --disable-gpu-compositing'
)

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

new_prefix prefix
log="$prefix.log"
_cleanup_dirs+=("$log")
if ! { run_wine "$prefix" wineboot -u >"$log" 2>&1 && wait_wineserver "$prefix"; }; then
    echo "wineboot -u failed"; tail -n 40 "$log"; exit 1
fi

# args_of <folder> <image> <args…>: copies proclist.exe to C:\<folder>\<image>, starts it from
# cmd (or directly with START=direct) with <args…> and prints the arguments it got (its command
# line after the exe, spaces squeezed).
args_of() {
    local folder=$1 image=$2 unix line; shift 2
    unix="$prefix/drive_c/${folder//\\//}"
    mkdir -p "$unix" && cp "$PROCLIST" "$unix/$image"
    local via=(cmd /c); [[ "${START:-}" == direct ]] && via=()
    line=$(WINE_TIMEOUT=120 run_wine "$prefix" "${via[@]+"${via[@]}"}" "C:\\$folder\\$image" "$@" 2>/dev/null | tr -d '\r' |
        awk -F '\t' -v img="$image" 'tolower($2) == tolower(img) {print $3; exit}') || true
    [[ -n "$line" ]] || { echo "<no line for $image>"; return; }
    # drop the exe (quoted or not), then squeeze spaces
    if [[ "$line" == \"* ]]; then line=${line#\"*\"}; else line=${line#* }; [[ "$line" == *"$image"* ]] && line=; fi
    echo $line
}

# expect <what> <expected args> <folder> <image> <args…>
expect() {
    local what=$1 want=$2 got; shift 2
    got=$(args_of "$@")
    if [[ "$got" == "$want" ]]; then pass "$what: '${got}'"; else fail "$what: got '$got', want '$want'"; fi
}

steam='Program Files (x86)\Steam\bin\cef\cef.win7x64'

# Steam keeps its behaviour, whatever FERRY_LAUNCHER_CEF says.
expect "Steam browser process" "$STEAM_SINGLE" "$steam" steamwebhelper.exe
expect "Steam, a switch already there isn't added again" "--no-sandbox --disable-gpu --disable-gpu-compositing --single-process" "$steam" steamwebhelper.exe --no-sandbox
expect "Steam child (--type=)" "--type=renderer" "$steam" steamwebhelper.exe --type=renderer
expect "steamwebhelper.exe outside \\Steam\\bin\\cef\\" "" "Other\\bin" steamwebhelper.exe
START=direct expect "Steam browser process started directly" "$STEAM_SINGLE" "$steam" steamwebhelper.exe
START=direct expect "Steam child started directly" "--type=renderer" "$steam" steamwebhelper.exe --type=renderer
FERRY_STEAM_CEF=inprocess expect "Steam, FERRY_STEAM_CEF=inprocess" "$STEAM_INPROCESS" "$steam" steamwebhelper.exe
FERRY_STEAM_CEF=off expect "Steam, FERRY_STEAM_CEF=off" "" "$steam" steamwebhelper.exe
FERRY_LAUNCHER_CEF=off expect "Steam, FERRY_LAUNCHER_CEF=off" "$STEAM_SINGLE" "$steam" steamwebhelper.exe

# Review Focus 5: a game (not a launcher) that embeds CEF keeps its command line.
mkdir -p "$prefix/drive_c/Games/Some Game" && : >"$prefix/drive_c/Games/Some Game/libcef.dll"
expect "a game-named exe next to libcef.dll" "-windowed" "Games\\Some Game" SomeGame.exe -windowed
expect "a game-named exe next to libcef.dll, no arguments" "" "Games\\Some Game" SomeGame.exe
START=direct expect "a game-named exe next to libcef.dll, started directly" "-windowed" "Games\\Some Game" SomeGame.exe -windowed

if (( ${#LAUNCHER_ROWS[@]} == 0 )); then
    echo "NOTE: no launcher rows in the table (docs/launcher-findings.md says why); Steam only"
fi
for row in "${LAUNCHER_ROWS[@]+"${LAUNCHER_ROWS[@]}"}"; do
    IFS='|' read -r image folder switches <<<"$row"
    expect "$image browser process" "$switches" "$folder" "$image"
    START=direct expect "$image browser process started directly" "$switches" "$folder" "$image"
    START=direct expect "$image started directly with a switch already there" "--disable-gpu-compositing --in-process-gpu" "$folder" "$image" --disable-gpu-compositing
    START=direct FERRY_LAUNCHER_CEF=off expect "$image started directly, FERRY_LAUNCHER_CEF=off" "" "$folder" "$image"
    START=direct expect "$image elsewhere, started directly" "" "Elsewhere" "$image"
    expect "$image child (--type=)" "--type=gpu-process" "$folder" "$image" --type=gpu-process
    expect "$image elsewhere" "" "Elsewhere" "$image"
    FERRY_LAUNCHER_CEF=off expect "$image, FERRY_LAUNCHER_CEF=off" "" "$folder" "$image"
    FERRY_STEAM_CEF=off expect "$image, FERRY_STEAM_CEF=off (Steam only)" "$switches" "$folder" "$image"
done

wait_wineserver "$prefix" || true
if (( failures )); then echo "Launcher rule test FAILED ($failures)"; exit 1; fi
echo "Launcher rule test PASSED"
