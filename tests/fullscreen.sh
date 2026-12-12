#!/bin/bash
# Manual test (needs a display, so it isn't run in CI): a program that goes full screen at start has
# its window where it put it, so clicks land where the pointer is
# (patches/0028-winemac-fullscreen-at-start-position.patch), and doesn't hang when it sets the display
# mode with a resizable window open (patches/0029-winemac-display-mode-deadlock.patch).
#
# Usage: tests/fullscreen.sh <ferry-wine-*.tar.xz | unpacked folder> <fstest.exe>
# fstest.exe is tests/programs/fstest.c:
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o fstest.exe tests/programs/fstest.c -lgdi32
#
# Starts fstest.exe in a throwaway prefix in each of the orders programs use: the display mode before
# the window, after it, right after it. With the screen unlocked the display really changes its mode,
# and the test clicks in the window, and only there (it moves the pointer, and needs Accessibility
# permission for this shell): leave the Mac alone while it runs. With the screen locked macOS refuses the mode, which
# Wine then keeps for when the program is active, and only the window's position is checked.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <fstest.exe>" >&2; exit 2; }
use_engine "$1"
FSTEST=$2
[[ -f "$FSTEST" ]] || { echo "No $FSTEST" >&2; exit 2; }
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

tools=$(mktemp -d "$TEST_TMP/ferry-wine-fullscreen.XXXXXX")
_cleanup_dirs+=("$tools")
swiftc -O -o "$tools/fs" "$HERE/fullscreen.swift"
swiftc -O -o "$tools/menubar" "$HERE/menubar.swift"
fs() { "$tools/fs" "$@"; }
locked=0
if ! "$tools/menubar" unlocked; then
    locked=1
    echo "NOTE: the screen is locked: no display mode change and no clicks, only the window's position"
elif ! "$tools/menubar" trusted; then
    echo "This shell has no Accessibility permission (System Settings > Privacy & Security > Accessibility)" >&2; exit 2
fi

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); { tr -d '\r' <"$log" | sed 's/^/    /'; } 2>/dev/null || true; }

read -r screen_w screen_h <<<"$(fs screen)"
# the largest mode smaller than the desktop's both ways
read -r w h <<<"$(fs modes | awk -v w="$screen_w" -v h="$screen_h" '$1 < w && $2 < h' | sort -n | tail -n 1)"
[[ -n "$w" ]] || { echo "No display mode smaller than the desktop's $screen_w x $screen_h" >&2; exit 2; }
echo "==> Desktop $screen_w x $screen_h, full screen $w x $h"

new_prefix prefix
WINE_TIMEOUT=300 run_wine "$prefix" wineboot -u >"$tools/wineboot.log" 2>&1 && wait_wineserver "$prefix"
cp "$FSTEST" "$prefix/drive_c/fstest.exe"
log="$prefix/drive_c/fs.log"

# end_program: ends fstest.exe, also one that hangs; macOS then puts the display's mode back.
end_program() {
    local p end=$((SECONDS + 15))
    for p in $(pids_of_prefix "$prefix"); do [[ "$(ps -o comm= -p "$p")" != 'C:\fstest.exe' ]] || kill -9 "$p" 2>/dev/null || true; done
    until [[ "$(fs screen)" == "$screen_w $screen_h" ]]; do
        (( SECONDS < end )) || { echo "FAIL: the display didn't go back to $screen_w x $screen_h"; exit 1; }
        sleep 0.5
    done
    sleep 2
}

# check <what> <step…>: runs fstest.exe with these steps and checks its window, then its clicks.
# It has 20 seconds to get through the steps, and is ended after 60 in any case.
check() {
    local what=$1 p pid='' end=$((SECONDS + 20)) now clicks expected; shift
    rm -f "$log"
    WINE_TIMEOUT=60 run_wine "$prefix" 'C:\fstest.exe' 'C:\fs.log' "$w" "$h" "$@" >>"$tools/run.log" 2>&1 &
    until grep -q '^now' "$log" 2>/dev/null; do
        if (( SECONDS >= end )); then fail "$what: hangs, or no window, after:"; end_program; return 0; fi
        # forward as soon as it shows: the mode is set at once only while the program is the active app
        if [[ -z "$pid" ]] && grep -q '^show' "$log" 2>/dev/null; then
            for p in $(pids_of_prefix "$prefix"); do [[ "$(ps -o comm= -p "$p")" != 'C:\fstest.exe' ]] || pid=$p; done
            [[ -z "$pid" ]] || "$tools/menubar" front "$pid" || true
        fi
        sleep 0.2
    done
    sleep 3
    for p in $(pids_of_prefix "$prefix"); do [[ "$(ps -o comm= -p "$p")" != 'C:\fstest.exe' ]] || pid=$p; done

    now=$(tr -d '\r' <"$log" | grep '^now' | tail -n 1)
    if [[ "$now" == "now: window 0,0,$w,$h client 0,0,$w,$h screen "* ]]; then pass "$what: the program has its window at 0,0"
    else fail "$what: ${now#now: }"; fi

    if [[ $locked == 0 ]]; then
        # Wine changes the mode once the program is the active app.
        "$tools/menubar" front "$pid" || true
        end=$((SECONDS + 10))
        until [[ "$(fs screen)" == "$w $h" ]] || (( SECONDS >= end )); do sleep 0.5; done
        sleep 2
        if [[ "$(fs screen)" == "$w $h" && "$(fs window "$pid")" == "0 0 $w $h" ]]; then pass "$what: the Mac has it there too"
        else fail "$what: the Mac's screen $(fs screen), window $(fs window "$pid")"; fi
        fs click "$pid" 300 400 && sleep 0.5 && fs click "$pid" 300 10 || true
        sleep 0.5
        clicks=$(tr -d '\r' <"$log" | grep '^click' || true)
        expected=$'click client 300,400 screen 300,400 cursor 300,400\nclick client 300,10 screen 300,10 cursor 300,10'
        if [[ "$clicks" == "$expected" ]]; then pass "$what: clicks land where the pointer is"
        else fail "$what: clicked at 300,400 and 300,10"; fi
    fi
    end_program
}

check "the display mode, then the window" mode popup show
check "the window, then the display mode" popup show wait mode wait
check "the window, right after it the display mode" popup show mode
check "a window made borderless, then the display mode" caption show strip pos wait mode wait
# patch 0029: macOS fits a resizable window to the smaller screen while the mode is being set
check "the display mode with a window larger than it, made borderless after" \
    caption show wait wait wait wait wait wait wait wait mode strip pos

stop_prefix_processes "$prefix"
if [[ $failures -eq 0 ]]; then echo "Full screen test PASSED"; else echo "Full screen test FAILED ($failures failed)"; exit 1; fi
