#!/bin/bash
# Manual test (needs a display and Accessibility permission for this shell, so it isn't run in CI):
# Command-Q always does something (patches/0027-winemac-quit-always-does-something.patch), and a
# launcher's helpers quit with it (patches/0022-cw-cmdq-helpers.patch).
#
# Usage: tests/quit.sh <ferry-wine-*.tar.xz | unpacked folder> <quittest.exe>
# quittest.exe is tests/programs/quittest.c:
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o quittest.exe tests/programs/quittest.c
#
# Runs quittest.exe in a throwaway prefix, one mode after another, and sends Command-Q to it (a key
# event to that process only, through tests/menubar.swift). It also works with the screen locked.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <quittest.exe>" >&2; exit 2; }
use_engine "$1"
QUITTEST=$2
[[ -f "$QUITTEST" ]] || { echo "No $QUITTEST" >&2; exit 2; }
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

tools=$(mktemp -d "$TEST_TMP/ferry-wine-quit.XXXXXX")
_cleanup_dirs+=("$tools")
swiftc -O -o "$tools/menubar" "$HERE/menubar.swift"
mb() { "$tools/menubar" "$@"; }
mb trusted || { echo "This shell has no Accessibility permission (System Settings > Privacy & Security > Accessibility)" >&2; exit 2; }

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 [log: $(messages)]"; failures=$((failures + 1)); }
# wait_until <seconds> <command…>: retries the command every 0.2 s until it succeeds.
wait_until() {
    local end=$((SECONDS + $1)); shift
    until "$@" >/dev/null 2>&1; do (( SECONDS < end )) || return 1; sleep 0.2; done
}

new_prefix prefix
WINE_TIMEOUT=300 run_wine "$prefix" wineboot -u >"$tools/wineboot.log" 2>&1 && wait_wineserver "$prefix"
cp "$QUITTEST" "$prefix/drive_c/quittest.exe"
log="$prefix/drive_c/quit.log"

# start <mode> [<exe name>]: starts quittest.exe (under that name) and sets pid. With others set (pids
# of earlier ones that still run) the log isn't cleared.
pid=
find_window() {
    local p
    for p in $(pids_of_prefix "$prefix" | grep -vxF "${others:-none}"); do
        [[ "$(ps -o comm= -p "$p")" == "C:\\$1" ]] && pid=$p
    done
    [[ -n "$pid" && $(count shown) == "$2" ]]
}
start() {
    local exe=${2:-quittest.exe}
    [[ -f "$prefix/drive_c/$exe" ]] || cp "$QUITTEST" "$prefix/drive_c/$exe"
    [[ -n "${others:-}" ]] || rm -f "$log"
    local shown=$(($(count shown) + 1))
    pid=
    WINE_TIMEOUT=300 run_wine "$prefix" "C:\\$exe" "$1" 'C:\quit.log' >>"$tools/run.log" 2>&1 &
    wait_until 60 find_window "$exe" "$shown" || { echo "FAIL: $1: no window"; stop_prefix_processes "$prefix"; exit 1; }
    mb front "$pid" || true
    sleep 1.5
}
messages() { { tr -d '\r' <"$log" 2>/dev/null || true; } | paste -sd ' ' -; }
count() { { [[ ! -f "$log" ]] || tr -d '\r' <"$log"; } | grep -c "^$1" || true; }
logged() { [[ $(count "$1") != 0 ]]; }
running() { kill -0 "${1:-$pid}" 2>/dev/null; }
gone() { ! running "$@"; }
cmdq() { mb key "$pid" 12 "${1:-cmd}"; }
dialog() { (( $(count asking) > $(count answer) )); }
answer() { run_wine "$prefix" 'C:\quittest.exe' answer 'C:\quit.log' "$1" >>"$tools/run.log" 2>&1; wait_until 5 no_dialog || true; }
no_dialog() { ! dialog; }
finish() { if running; then kill -9 "$pid" 2>/dev/null || true; fi; wait_until 10 gone || true; }

echo "==> Prefix $prefix"

# (a) Agrees: ends at once, without WM_CLOSE. Command-Option-Q and the Dock's Quit do the same.
for how in cmd cmd-opt dock; do
    start agree
    if [[ $how == dock ]]; then mb quit "$pid"; else cmdq $how; fi
    if wait_until 2 gone && logged 'WM_ENDSESSION 1' && ! logged WM_CLOSE; then pass "(a) agrees ($how): ends at once"
    else fail "(a) agrees ($how): still running, or not by agreeing"; fi
    finish
done

# (b) Refuses: gets WM_CLOSE at once and closes by itself.
start refuse; cmdq
if wait_until 3 gone && logged 'WM_ENDSESSION 0' && logged end; then pass "(b) refuses: closed by WM_CLOSE: $(messages)"
else fail "(b) refuses: not closed by WM_CLOSE"; fi
finish

# (c) Another thread's window never answers: WM_CLOSE after 2 s.
start silent; cmdq; sleep 1
early=$(count WM_CLOSE)
if [[ $early == 0 ]] && wait_until 4 logged end; then pass "(c) no answer: WM_CLOSE after 2 s: $(messages)"
else fail "(c) no answer: WM_CLOSE after 1 s: $early"; fi
finish

# (d) Never handles messages: nothing on the first Command-Q, ended by the second.
start hang; wait_until 5 logged hung || true
cmdq; sleep 4
running && first=1 || first=0
cmdq
if [[ $first == 1 ]] && wait_until 3 gone; then pass "(d) hung: the second Command-Q ends it"
else fail "(d) hung: still running after the first: $first, after the second: $(running && echo yes || echo no)"; fi
finish

# (e) Refuses and ignores WM_CLOSE: a double press and a repeating key don't end it, a second one does;
#     after 10 s a Command-Q is a first one again.
start stubborn; cmdq; sleep 0.3; cmdq; sleep 2; cmdq cmd-repeat; sleep 0.5
if running && [[ $(count WM_CLOSE) == 1 ]]; then pass "(e) a double press and a repeating key don't end the process"
else fail "(e) a double press or a repeating key ended the process or counted twice"; fi
sleep 9; cmdq; sleep 1
if running && [[ $(count WM_CLOSE) == 2 ]]; then pass "(e) after 10 s Command-Q asks again"
else fail "(e) after 10 s Command-Q didn't ask again"; fi
sleep 0.5; cmdq
if wait_until 3 gone; then pass "(e) ignores WM_CLOSE: the second Command-Q ends it"
else fail "(e) ignores WM_CLOSE: the second Command-Q didn't end it"; fi
finish

# (f) Asks "save changes?" on WM_CLOSE: no Command-Q ends it while it asks, also after 10 s; Cancel
#     keeps it open and the next Command-Q asks again; an answer closes it.
start save; cmdq
wait_until 5 dialog || true
sleep 1.5; cmdq; sleep 1; cmdq; sleep 10; cmdq; sleep 1.5; cmdq; sleep 1
if running && dialog && [[ $(count WM_CLOSE) == 1 ]]; then pass "(f) asks about unsaved changes: Command-Q doesn't end it while it asks"
else fail "(f) asks about unsaved changes: ended, or asked twice"; fi
answer 2; sleep 0.5; cmdq; sleep 1.5
if running && dialog && [[ $(count WM_CLOSE) == 2 ]]; then pass "(f) after Cancel, Command-Q asks again"
else fail "(f) after Cancel, Command-Q didn't ask again"; fi
answer 2; sleep 0.5; cmdq; wait_until 5 dialog || true; answer 6
if wait_until 5 gone && logged end; then pass "(f) answered Yes: closes by itself"
else fail "(f) answered Yes: still open"; fi
finish

# (g) Asks on WM_QUERYENDSESSION itself, longer than the 2 s: not asked twice, and Cancel stays.
start ask; cmdq; sleep 4
if running && dialog && [[ $(count WM_CLOSE) == 0 ]]; then pass "(g) asks on WM_QUERYENDSESSION: no WM_CLOSE while it asks"
else fail "(g) asks on WM_QUERYENDSESSION: ended or got WM_CLOSE"; fi
answer 2; sleep 2
if running && no_dialog && [[ $(count WM_CLOSE) == 0 && $(count WM_QUERYENDSESSION) == 1 ]]; then pass "(g) Cancel keeps it open, without asking again"
else fail "(g) Cancel: ended or asked again"; fi
finish

# (h) A launcher's helpers (patch 0022): quitting EpicGamesLauncher.exe, by agreeing or by the second
#     Command-Q, also quits EpicWebHelper.exe; another program stays.
for mode in agree stubborn; do
    others= ; start agree EpicWebHelper.exe; helper=$pid
    others=$helper; start agree; other=$pid
    others=$(printf '%s\n' "$helper" "$other"); start $mode EpicGamesLauncher.exe
    cmdq
    [[ $mode == agree ]] || { sleep 1.5; cmdq; }
    if wait_until 5 gone "$pid" && wait_until 5 gone "$helper" && running "$other"; then pass "(h) the launcher ($mode) takes its helper along, not another program"
    else fail "(h) the launcher ($mode): launcher $(gone && echo gone || echo runs), helper $(gone "$helper" && echo gone || echo runs), other $(gone "$other" && echo gone || echo runs)"; fi
    for pid in "$pid" "$helper" "$other"; do finish; done
done

stop_prefix_processes "$prefix"
if [[ $failures -eq 0 ]]; then echo "Quit test PASSED"; else echo "Quit test FAILED ($failures failed)"; exit 1; fi
