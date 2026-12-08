#!/bin/bash
# Manual test (needs an unlocked screen and Accessibility permission for this shell, so it isn't run
# in CI) of patch 0023, Mac notifications. tests/programs/balloontest.c, 64- and 32-bit, shows a
# tray balloon titled "Ferry test" with the text "Hello":
#   - with FERRY_MAC_NOTIFICATIONS=on, it shows as a Mac notification from "Ferry Notifications"; clicking it
#     sends the program NIN_BALLOONUSERCLICK and brings its window to the front, and Wine's own
#     balloon isn't shown;
#   - with the variable unset, Wine's own balloon window shows instead, and no Mac notification.
# Notification permission for "Ferry Notifications" is given by hand, once per Mac: the first run asks for it
# (macOS shows "“Ferry Notifications” Notifications": click Allow), then stops; run it again. If it was
# refused: System Settings > Notifications > Ferry Notifications > Allow notifications.
#
# Usage: tests/notify.sh <ferry-wine-*.tar.xz | unpacked folder> <balloontest.exe> <balloontest32.exe>
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o balloontest.exe tests/programs/balloontest.c
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -mwindows -o balloontest32.exe tests/programs/balloontest.c
#
# macOS refuses notifications to apps in temporary folders, so the engine is unpacked under
# ~/Library/Caches/ferry-wine-tests (or $FERRY_WINE_TMP), and removed afterwards.
# While it runs, leave the Mac alone: the test moves the focus and clicks the notification.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
export FERRY_WINE_TMP=${FERRY_WINE_TMP:-$HOME/Library/Caches/ferry-wine-tests}
mkdir -p "$FERRY_WINE_TMP"
. "$HERE/lib.sh"

[[ $# -eq 3 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <balloontest.exe> <balloontest32.exe>" >&2; exit 2; }
for f in "$2" "$3"; do [[ -f "$f" ]] || { echo "No $f" >&2; exit 2; }; done
use_engine "$1"
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

tools=$(mktemp -d "$TEST_TMP/ferry-wine-notify.XXXXXX")
_cleanup_dirs+=("$tools")
swiftc -O -o "$tools/menubar" "$HERE/menubar.swift"
swiftc -O -o "$tools/notify" "$HERE/notify.swift"
mb() { "$tools/menubar" "$@"; }
nc() { "$tools/notify" "$@"; }
mb trusted || { echo "This shell has no Accessibility permission (System Settings > Privacy & Security > Accessibility)" >&2; exit 2; }
mb unlocked || { echo "The screen is locked: unlock it and run the test again" >&2; exit 2; }

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
# wait_until <seconds> <command…>: retries the command every half second until it succeeds.
wait_until() {
    local end=$((SECONDS + $1)); shift
    until "$@" >/dev/null 2>&1; do (( SECONDS < end )) || return 1; sleep 0.5; done
}

notifier="${ENGINE_DIR%/Contents/Resources/wine}/Contents/Helpers/Ferry Notifications.app"
permission=none
if [[ -x "$notifier/Contents/MacOS/Ferry Notifications" ]]; then
    permission=$("$notifier/Contents/MacOS/Ferry Notifications" --status) || permission=error
    echo "Notification permission for Ferry Notifications: $permission"
else
    fail "the engine has no notifier app (Contents/Helpers/Ferry Notifications.app)"
fi

new_prefix prefix
WINE_TIMEOUT=300 run_wine "$prefix" wineboot -u >"$prefix.wineboot.log" 2>&1 && wait_wineserver "$prefix"
_cleanup_dirs+=("$prefix.wineboot.log" "$prefix.balloontest.log")
cp "$2" "$prefix/drive_c/balloontest64.exe"
cp "$3" "$prefix/drive_c/balloontest32.exe"
log="$prefix/drive_c/balloon.log"

# start <exe> [on]: starts it (with FERRY_MAC_NOTIFICATIONS=on if asked) and sets pid to its
# process once its window is up.
pid=
find_window() { pid=$(mb find "Ferry balloon test" $(pids_of_prefix "$prefix")); }
start() {
    rm -f "$log"
    (
        [[ "${2:-}" == on ]] && export FERRY_MAC_NOTIFICATIONS=on
        WINE_TIMEOUT=300 run_wine "$prefix" "C:\\$1" 'C:\balloon.log' 60
    ) >>"$prefix.balloontest.log" 2>&1 &
    wait_until 120 find_window || { fail "$1: its window didn't appear"; return 1; }
    find_window
}
# stop: closes the program's window; it removes its tray icon and logs DONE.
stop() {
    mb close "$pid" "Ferry balloon test" || true
    wait_until 20 logged DONE || echo "  (the program didn't log DONE)"
}
logged() { [[ -f "$log" ]] && tr -d '\r' <"$log" | grep -qx "$1"; }   # the log has CRLF line ends
frontmost_is() { [[ "$(nc frontmost)" == "$1" ]]; }

# 1. FERRY_MAC_NOTIFICATIONS=on, 64- and 32-bit: a Mac notification, clicked.
for exe in balloontest64.exe balloontest32.exe; do
    [[ "$permission" == granted ]] || break
    start "$exe" on || continue
    open -a Finder   # so the click has to bring the program forward
    center=
    if ! wait_until 15 nc find "Ferry test"; then
        # not on screen as a banner (Notification Center only, as with banners turned off): look there
        nc center && center=1
    fi
    if desc=$(nc find "Ferry test"); then
        echo "  notification: $(head -n 1 <<<"$desc")"
        if [[ "$desc" == "Ferry Notifications, Ferry test, Hello"* ]]; then pass "$exe: a Mac notification \"Ferry test\" from Ferry Notifications"
        else fail "$exe: the notification isn't Ferry Notifications' \"Ferry test\" ($desc)"; fi
        nc press "Ferry test" || true
        [[ -z "$center" ]] || nc center
        if wait_until 15 logged NIN_BALLOONUSERCLICK; then pass "$exe: the click sent NIN_BALLOONUSERCLICK"
        else fail "$exe: no NIN_BALLOONUSERCLICK after the click"; fi
        if wait_until 10 frontmost_is "$pid"; then pass "$exe: the click brought the program to the front"
        else fail "$exe: after the click the frontmost app is $(nc frontmost), not the program ($pid)"; fi
        logged NIN_BALLOONSHOW && pass "$exe: NIN_BALLOONSHOW" || fail "$exe: no NIN_BALLOONSHOW"
        if logged WINE_BALLOON; then fail "$exe: Wine's balloon showed too"; else pass "$exe: no Wine balloon"; fi
    else
        [[ -z "$center" ]] || nc center
        fail "$exe: no Mac notification \"Ferry test\" appeared"
    fi
    stop
done

# 2. FERRY_MAC_NOTIFICATIONS=on without permission: Wine's balloon (and the first one asks).
# 3. Unset: Wine's balloon, no Mac notification.
for exe in balloontest64.exe balloontest32.exe; do
    if [[ "$permission" != granted ]] && start "$exe" on; then
        if wait_until 20 logged WINE_BALLOON; then pass "$exe, permission $permission: Wine's balloon showed instead"
        else fail "$exe, permission $permission: Wine's balloon didn't show"; fi
        stop
    fi
    if start "$exe"; then
        if wait_until 20 logged WINE_BALLOON; then pass "$exe, unset: Wine's balloon showed"
        else fail "$exe, unset: Wine's balloon didn't show"; fi
        if nc find "Ferry test" >/dev/null; then fail "$exe, unset: a Mac notification showed"
        else pass "$exe, unset: no Mac notification"; fi
        stop
    fi
done

stop_prefix_processes "$prefix"
# A notifier still asking macOS's question keeps running: leave its app on disk, or the answer has
# no app to go to (macOS then still reports "undecided").
if pgrep -f "$notifier/Contents/MacOS/Ferry Notifications" >/dev/null; then
    keep=()
    for d in "${_cleanup_dirs[@]}"; do [[ "$notifier" == "$d"/* ]] && echo "Left in place while macOS asks: $d" || keep+=("$d"); done
    _cleanup_dirs=("${keep[@]}")
fi
case "$permission" in
    granted) ;;
    undecided|asking)
        echo "Notification permission for Ferry Notifications isn't decided yet: in the notification macOS shows,"
        echo "\"“Ferry Notifications” Notifications\", click Allow, then run this test again."
        failures=$((failures + 1)) ;;
    denied)
        echo "Notifications for Ferry Notifications are turned off: System Settings > Notifications > Ferry Notifications >"
        echo "Allow notifications, then run this test again."
        failures=$((failures + 1)) ;;
esac
if [[ $failures -eq 0 ]]; then echo "ALL PASSED"; else echo "$failures FAILED"; exit 1; fi
