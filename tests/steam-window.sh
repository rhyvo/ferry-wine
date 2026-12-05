#!/bin/bash
# Manual test (needs a display, so it isn't run in CI): does Steam's "Sign in to Steam" window
# show real content, with the arguments Ferry starts Steam with?
#
# Usage: tests/steam-window.sh <ferry-wine-*.tar.xz | unpacked folder | path/to/bin/wine> [extra Steam args…]
#
# Installs Steam silently into a throwaway prefix, starts it with Ferry's arguments
# (AppModel.steamArguments), waits for the on-screen "Sign in to Steam" window of this prefix,
# captures only that window (screencapture -l) and measures it with tests/wincheck.swift.
# PASS: under 50% near-black and over 50 colours (an undrawn window is dark=100% colours=1).
# Look at the saved capture too: the sign-in form must be visible. Never sign in.
#
# Environment:
#   STEAM_SETUP   SteamSetup.exe to use (default: downloaded from Valve's CDN into a temp folder)
#   SHOTS         folder for the capture and logs (default: a temp folder, kept)
#   STEAM_CACHE   optional folder: the first run saves the updated Steam there, later runs copy it
#                 instead of installing and updating again (never signed in, so nothing personal)
#   STEAM_WAIT    seconds to wait for the sign-in window (default 900; the first start updates Steam)
#   PROCLIST_EXE, WINLIST_EXE   if set, tests/programs/proclist.c and winlist.c built 64-bit; run
#                 while the window is up, they save every process's full command line and the
#                 window list into SHOTS
#   WINEDEBUG     passed to Steam (default -all), e.g. warn+process
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -ge 1 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder | bin/wine> [extra Steam args…]" >&2; exit 2; }
if [[ -f "$1" && -x "$1" && "$(basename "$1")" == wine ]]; then
    WINE=$1; WINESERVER=$(dirname "$1")/wineserver   # another engine, e.g. one installed by Ferry
else
    use_engine "$1"
fi
shift
STEAM_ARGS=(-cef-disable-gpu -cef-disable-gpu-compositing -no-cef-sandbox "$@")
STEAM_WAIT=${STEAM_WAIT:-900}
SHOTS=${SHOTS:-$(mktemp -d "$TEST_TMP/ferry-wine-steam-window.XXXXXX")}
mkdir -p "$SHOTS"

wincheck=$(mktemp -d "$TEST_TMP/ferry-wine-wincheck.XXXXXX")
_cleanup_dirs+=("$wincheck")
swiftc -O -o "$wincheck/wincheck" "$HERE/wincheck.swift"

new_prefix prefix
# Processes of this prefix only: other Wine programs (games started by Ferry) are left alone.
# Windows processes rename themselves (ps then no longer shows their environment), so a process is
# also this prefix's if it has a file (its working folder, its .exe…) inside the prefix.
prefix_pids() {
    {
        ps -axwwE -o pid=,command= | grep -E " WINEPREFIX=$prefix( |\$)" | awk '{print $1}'
        lsof -nP -w -u "$(id -u)" -F pn 2>/dev/null |
            awk -v p="$prefix" '/^p/ {pid = substr($0, 2)} /^n/ && (substr($0, 2) == p || index(substr($0, 2), p "/") == 1) {print pid}'
    } | sort -un || true
}
in_prefix() { prefix_pids | grep -qx "$1"; }
stop_prefix() {
    WINEPREFIX="$prefix" with_timeout 60 "$WINESERVER" -k >/dev/null 2>&1 || true
    sleep 3
    local left; left=$(prefix_pids)
    [[ -z "$left" ]] || { echo "killing leftover processes: $left"; kill -9 $left 2>/dev/null || true; sleep 1; }
    left=$(prefix_pids)
    [[ -z "$left" ]] && echo "no processes of the test prefix left" || echo "WARNING: still running: $left"
}

echo "==> Prefix $prefix, capture and logs in $SHOTS"
run_wine "$prefix" wineboot -u >"$SHOTS/wineboot.log" 2>&1 && wait_wineserver "$prefix"

setup=${STEAM_SETUP:-}
if [[ -z "$setup" ]]; then
    setup=$(mktemp -d "$TEST_TMP/ferry-wine-steam-setup.XXXXXX")/SteamSetup.exe
    _cleanup_dirs+=("$(dirname "$setup")")
    curl -fsSL --retry 3 -o "$setup" https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe
fi
steam_dir="$prefix/drive_c/Program Files (x86)/Steam"
if [[ -n "${STEAM_CACHE:-}" && -d "$STEAM_CACHE/Steam" ]]; then
    echo "==> Copying the updated Steam from $STEAM_CACHE"
    mkdir -p "$(dirname "$steam_dir")" && cp -R "$STEAM_CACHE/Steam" "$steam_dir"
else
    echo "==> Installing Steam silently"
    WINE_TIMEOUT=600 run_wine "$prefix" "$setup" /S >"$SHOTS/install.log" 2>&1 || true
    WINE_TIMEOUT=600 wait_wineserver "$prefix" || stop_prefix
fi
steam='C:\Program Files (x86)\Steam\steam.exe'
[[ -f "$steam_dir/steam.exe" ]] || { echo "FAIL: Steam didn't install"; tail -n 20 "$SHOTS/install.log"; exit 1; }

# Steam updates itself on its first start and may exit (or crash) on the way; it's started again
# then, as a user would, at most 3 times.
starts=0
start_steam() {
    starts=$((starts + 1))
    echo "==> Starting Steam ($starts): ${STEAM_ARGS[*]}"
    WINE_TIMEOUT=$((STEAM_WAIT + 180)) run_wine "$prefix" "$steam" "${STEAM_ARGS[@]}" >>"$SHOTS/steam.log" 2>&1 &
}
start_steam

# Waits for this prefix's on-screen "Sign in to Steam" window.
id=
deadline=$((SECONDS + STEAM_WAIT))
while [[ -z "$id" ]] && (( SECONDS < deadline )); do
    sleep 5
    if [[ -z "$(prefix_pids)" ]]; then
        (( starts < 3 )) || break
        start_steam; continue
    fi
    while IFS=$'\t' read -r wid pid _ size title; do
        [[ "$title" == "Sign in to Steam" ]] || continue
        in_prefix "$pid" && { id=$wid; break; }
    done < <("$wincheck/wincheck" list)
done
if [[ -z "$id" ]]; then
    echo "FAIL: no \"Sign in to Steam\" window within $STEAM_WAIT s"
    stop_prefix; exit 1
fi
echo "==> Window $id is up after $SECONDS s"

# Gives the page up to a minute to draw; stops as soon as it has. The first capture waits 15 s,
# past Steam's loading screen (which has content too, but not the form).
shot="$SHOTS/sign-in.png"
result=; ok=0
sleep 10
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    sleep 5
    result=$("$wincheck/wincheck" measure "$id" "$shot") || { result="window $id gone"; break; }
    dark=$(sed -n 's/^dark=\([0-9]*\)%.*/\1/p' <<<"$result")
    colours=$(sed -n 's/.*colours=\([0-9]*\).*/\1/p' <<<"$result")
    if (( dark < 50 && colours > 50 )); then ok=1; break; fi
done
echo "$result ($shot)"

if [[ -n "${PROCLIST_EXE:-}" ]]; then
    WINE_TIMEOUT=60 run_wine "$prefix" "$PROCLIST_EXE" >"$SHOTS/proclist.txt" 2>/dev/null || true
    echo "==> Command lines: $SHOTS/proclist.txt"
fi
if [[ -n "${WINLIST_EXE:-}" ]]; then
    WINE_TIMEOUT=60 run_wine "$prefix" "$WINLIST_EXE" >"$SHOTS/winlist.txt" 2>/dev/null || true
    echo "==> Windows: $SHOTS/winlist.txt"
fi

stop_prefix
if [[ -n "${STEAM_CACHE:-}" && ! -d "$STEAM_CACHE/Steam" ]]; then
    mkdir -p "$STEAM_CACHE" && cp -R "$steam_dir" "$STEAM_CACHE/Steam" && echo "==> Updated Steam saved in $STEAM_CACHE"
fi
if (( ok )); then
    echo "Steam window test PASSED: $result. Check $shot: the sign-in form must be visible."
else
    echo "Steam window test FAILED: $result"
    exit 1
fi
