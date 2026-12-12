#!/bin/bash
# Manual test (needs a display and Accessibility permission for this shell, so it isn't run in CI):
# Command-Q always does something (patches/0027-winemac-quit-always-does-something.patch), and a
# launcher's helpers quit with it (patches/0022-cw-cmdq-helpers.patch).
#
# Usage: tests/quit.sh <ferry-wine-*.tar.xz | unpacked folder> <quittest.exe>
# quittest.exe is tests/programs/quittest.c:
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o quittest.exe tests/programs/quittest.c -lcomdlg32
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
swiftc -O -o "$tools/panels" "$HERE/panels.swift"
mb trusted || { echo "This shell has no Accessibility permission (System Settings > Privacy & Security > Accessibility)" >&2; exit 2; }

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 [log: $(messages)]"; failures=$((failures + 1)); }
skip() { echo "SKIP: $1"; }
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
answer() { run_wine "$prefix" 'C:\quittest.exe' answer 'C:\quit.log' "$1" >>"$tools/run.log" 2>&1 || true; wait_until 5 no_dialog || true; }
no_dialog() { ! dialog; }
finish() { if running; then kill -9 "$pid" 2>/dev/null || true; fi; wait_until 10 gone || true; }

# registry <value>=<data>…: string values of Wine's Mac Driver key.
registry() {
    local v
    for v in "$@"; do run_wine "$prefix" reg add 'HKCU\Software\Wine\Mac Driver' /v "${v%%=*}" /d "${v#*=}" /f >>"$tools/run.log" 2>&1; done
    wait_wineserver "$prefix"
}

echo "==> Prefix $prefix"

# (a) Nothing to ask: the window gets WM_CLOSE and the program ends by itself. Command-Option-Q and
#     the Dock's Quit do the same.
for how in cmd cmd-opt dock; do
    start plain
    if [[ $how == dock ]]; then mb quit "$pid"; else cmdq $how; fi
    if wait_until 3 gone && logged WM_CLOSE && logged end && ! logged WM_QUERYENDSESSION; then pass "(a) plain ($how): closes by itself"
    else fail "(a) plain ($how): still running, or not by WM_CLOSE"; fi
    finish
done

# (b) Agrees to WM_QUERYENDSESSION but asks about unsaved work on WM_CLOSE: one Command-Q, then two
#     quick ones, then more while it asks, also after 10 s, must leave it there. After Cancel,
#     Command-Q asks again, however soon; Yes closes it.
#     Also with its window owned by one that can't be seen, or without a working close button.
for mode in edit box owned owned0 noclose; do
    start $mode; cmdq; sleep 1
    if running && dialog && ! logged WM_QUERYENDSESSION; then pass "(b) $mode: one Command-Q asks about unsaved work"
    else fail "(b) $mode: one Command-Q didn't ask"; fi
    answer 2; sleep 0.3; cmdq; sleep 0.2; cmdq; sleep 1
    if running && dialog && [[ $(count asking) == 2 ]]; then pass "(b) $mode: after Cancel, two quick ones ask again, once"
    else fail "(b) $mode: after Cancel, two quick ones ended it, or it wasn't asked once"; fi
    sleep 3; cmdq; sleep 4; cmdq; sleep 5; cmdq; sleep 4; cmdq; sleep 1
    if running && dialog && [[ $(count answer) == 1 && $(count asking) == 2 && $(count WM_CLOSE) == 2 ]]; then
        pass "(b) $mode: Command-Q leaves the open question alone, also after 10 s"
    else fail "(b) $mode: Command-Q while it asks ended it, closed the question or asked twice"; fi
    answer 2; sleep 4; cmdq; wait_until 5 dialog || true; answer 6
    if wait_until 5 gone && logged end; then pass "(b) $mode: answered Yes, it closes by itself"
    else fail "(b) $mode: answered Yes, still open"; fi
    finish
done

# (c) The question comes late: a press before it is too soon to count, with the window up or hidden.
for mode in late traylate; do
    start $mode; cmdq; sleep 1.5; cmdq; sleep 3; cmdq; sleep 4; cmdq; sleep 1
    if running && dialog && [[ $(count answer) == 0 ]] && ! logged WM_QUERYENDSESSION; then pass "(c) $mode: a question 2 s after WM_CLOSE is reached"
    else fail "(c) $mode: ended before or while it asked"; fi
    finish
done

# (d) A question was open before the first Command-Q, with and without an owner.
for mode in open openbox; do
    start $mode; wait_until 5 dialog || true; sleep 0.5
    cmdq; sleep 4; cmdq; sleep 4; cmdq; sleep 1
    if running && dialog && ! logged WM_CLOSE && ! logged WM_QUERYENDSESSION; then pass "(d) $mode: an open question stays, nothing is closed"
    else fail "(d) $mode: ended, or something was closed"; fi
    answer 2; cmdq
    if wait_until 5 gone && logged WM_CLOSE; then pass "(d) $mode: once answered, Command-Q quits"
    else fail "(d) $mode: once answered, Command-Q didn't quit"; fi
    finish
done

# (e) Hides its window on WM_CLOSE and goes on: asked after that, it agrees and ends. Command-Q while
#     it saves (WM_ENDSESSION) doesn't cut it off. That takes 10 s without a window. traybox asks on WM_QUERYENDSESSION: Cancel stays.
start tray; cmdq; wait_until 15 logged 'WM_ENDSESSION 1' || true
sleep 0.5; cmdq; sleep 3.7; cmdq
if wait_until 5 gone && logged saved; then pass "(e) tray: one Command-Q ends it, and it finishes saving: $(messages)"
else fail "(e) tray: not ended, or cut off while saving"; fi
finish
start traybox; cmdq; wait_until 15 dialog || true
sleep 4; cmdq; sleep 7; cmdq; sleep 4; cmdq; sleep 1
if running && dialog && [[ $(count WM_QUERYENDSESSION) == 1 && $(count answer) == 0 ]]; then pass "(e) traybox: its question stays"
else fail "(e) traybox: ended, or its question was closed"; fi
answer 2; sleep 1
if running && [[ $(count WM_QUERYENDSESSION) == 1 ]]; then pass "(e) traybox: Cancel keeps it running"
else fail "(e) traybox: Cancel didn't keep it running"; fi
finish

# (f) No window that can be seen: asked 10 s after the last one went, or at once if that is over.
start hidden; cmdq; sleep 6; cmdq; sleep 0.5
if running && ! logged WM_QUERYENDSESSION && wait_until 6 gone && logged 'WM_ENDSESSION 1' && ! logged WM_CLOSE; then pass "(f) hidden: asked after 10 s, agrees and ends"
else fail "(f) hidden: ended or asked too early, still running, or got WM_CLOSE"; fi
finish
start hidden; sleep 11; cmdq
if wait_until 2 gone && logged 'WM_ENDSESSION 1' && ! logged WM_CLOSE; then pass "(f) hidden for longer: agrees and ends at once"
else fail "(f) hidden for longer: still running, or got WM_CLOSE"; fi
finish

# (m) Hides its window on WM_CLOSE and asks in a box the hidden window owns: that stays, also when
#     Command-Q comes more than 10 s later.
start hidebox; cmdq; wait_until 5 dialog || true
sleep 11; cmdq; sleep 4; cmdq; sleep 1
if running && dialog && [[ $(count answer) == 0 ]] && ! logged WM_QUERYENDSESSION; then pass "(m) hidebox: a question owned by a hidden window stays"
else fail "(m) hidebox: ended, or its question was closed"; fi
finish

# (n) Saves with its window disabled and no dialog: one Command-Q doesn't cut it off.
start busy; cmdq; sleep 5
if running && logged saved && ! logged WM_CLOSE && ! logged WM_QUERYENDSESSION; then pass "(n) busy: one Command-Q doesn't end it while it saves"
else fail "(n) busy: ended while it saved, or asked"; fi
finish

# (o) Asked about the session's end since its window is hidden, but busy; it agrees only once its
#     question is up: too late, the question stays.
start twothread; cmdq; wait_until 16 dialog || true; sleep 2
if running && dialog && logged WM_QUERYENDSESSION && ! logged 'WM_ENDSESSION 1'; then pass "(o) twothread: an agreement after its question came up doesn't end it"
else fail "(o) twothread: ended with its question up, or it wasn't asked"; fi
finish

# (p) Other windows don't stand in the way: an owner of 1 x 1 (its window is asked, not destroyed with
#     it), a disabled window beside the main one, a second window beside a main window that is a dialog
#     box. A message box or a disabled owner is what makes a question.
for mode in owned1 overlay; do
    start $mode; cmdq; sleep 1
    if running && dialog && [[ $(count WM_CLOSE) == 1 ]]; then pass "(p) $mode: one Command-Q asks about unsaved work"
    else fail "(p) $mode: one Command-Q didn't ask"; fi
    finish
done
start dialog; cmdq
if wait_until 3 gone && logged WM_CLOSE && logged end; then pass "(p) dialog: closes by itself"
else fail "(p) dialog: still open"; fi
finish

# (q) Busy with a dialog open: no further Command-Q ends it.
start busybox; wait_until 5 dialog || true; sleep 2
cmdq; sleep 4; cmdq; sleep 4; cmdq; sleep 1
if running; then pass "(q) busybox: a dialog protects a busy program too"
else fail "(q) busybox: ended with its dialog open"; fi
finish

# (r) Hides its window on WM_CLOSE and saves for 8 s before it ends: not cut off.
start traysave; cmdq; sleep 4; cmdq
if wait_until 8 gone && logged saved && logged end; then pass "(r) traysave: finishes saving and ends by itself"
else fail "(r) traysave: cut off while saving, or still running"; fi
finish

# (s) The answer to "is this a question" follows the owner. A message box for the whole task disables
#     and enables every window of the thread, the hidden owner of the main window last: once it is
#     answered, the main window is no question. A window disabled after its dialog showed makes that
#     dialog one.
start taskmodal; wait_until 5 dialog || true; sleep 1; answer 2; sleep 0.5; cmdq
if wait_until 3 gone && [[ $(count WM_CLOSE) == 1 ]] && logged end; then pass "(s) taskmodal: after its question was answered, Command-Q closes it"
else fail "(s) taskmodal: after its question was answered, Command-Q didn't close it"; fi
finish
start latebox; wait_until 5 dialog || true; sleep 2
cmdq; sleep 4; cmdq; sleep 4; cmdq; sleep 1
if running; then pass "(s) latebox: a dialog whose owner was disabled after it showed protects a busy program"
else fail "(s) latebox: ended with its dialog open"; fi
finish

# (t) Hides its window on WM_CLOSE and saves for 8 s on its only thread: a second Command-Q doesn't
#     cut it off.
start closesave; cmdq; sleep 4; cmdq
if wait_until 8 gone && logged saved && logged end; then pass "(t) closesave: finishes saving on its only thread and ends by itself"
else fail "(t) closesave: cut off while saving, or still running"; fi
finish

# (g) Never handles messages: nothing on the first Command-Q, ended by the second.
start hang; wait_until 5 logged hung || true
cmdq; sleep 1.5; cmdq; sleep 2.5
running && first=1 || first=0
cmdq
if [[ $first == 1 ]] && wait_until 3 gone; then pass "(g) hang: the second Command-Q ends it, not before 3 s"
else fail "(g) hang: still running before 3 s: $first, after the second: $(running && echo yes || echo no)"; fi
finish

# (h) Ignores WM_CLOSE: a press within 3 s and a repeating key don't end it; after 10 s a Command-Q is
#     a first one again; the second one ends it.
start stubborn; cmdq; sleep 0.3; cmdq; sleep 2; cmdq; sleep 1.5; cmdq cmd-repeat; sleep 0.5
if running && [[ $(count WM_CLOSE) == 1 ]]; then pass "(h) stubborn: too early a press and a repeating key don't end it"
else fail "(h) stubborn: an early press or a repeating key ended it or counted"; fi
sleep 8; cmdq; sleep 1
if running && [[ $(count WM_CLOSE) == 2 ]]; then pass "(h) stubborn: after 10 s Command-Q is a first one again"
else fail "(h) stubborn: after 10 s Command-Q wasn't a first one"; fi
sleep 3; cmdq
if wait_until 3 gone; then pass "(h) stubborn: the second Command-Q ends it"
else fail "(h) stubborn: the second Command-Q didn't end it"; fi
finish

# (i) A launcher's helpers (patch 0022): quitting EpicGamesLauncher.exe, which closes by itself, hides
#     and is asked, or is ended by the second Command-Q, also quits EpicWebHelper.exe; another
#     program stays.
for mode in plain tray stubborn; do
    others= ; start plain EpicWebHelper.exe; helper=$pid
    others=$helper; start plain; other=$pid
    others=$(printf '%s\n' "$helper" "$other"); start $mode EpicGamesLauncher.exe
    cmdq
    [[ $mode != stubborn ]] || { sleep 4; cmdq; }
    if wait_until 20 gone "$pid" && wait_until 5 gone "$helper" && running "$other"; then pass "(i) the launcher ($mode) takes its helper along, not another program"
    else fail "(i) the launcher ($mode): launcher $(gone && echo gone || echo runs), helper $(gone "$helper" && echo gone || echo runs), other $(gone "$other" && echo gone || echo runs)"; fi
    for pid in "$pid" "$helper" "$other"; do finish; done
done
others=

# (j) A Mac Save panel counts as a question, also once it has been cancelled: then Command-Q is a
#     first one again.
export FERRY_MAC_PANELS=on
start panel; cmdq; wait_until 8 dialog || true; sleep 4; cmdq; sleep 1
if running && dialog && [[ $(count WM_CLOSE) == 1 ]]; then pass "(j) panel: Command-Q leaves the Mac Save panel alone"
else fail "(j) panel: ended, or closed twice"; fi
"$tools/panels" press "$pid" Cancel >>"$tools/run.log" 2>&1 || true   # not with the screen locked
if wait_until 5 no_dialog; then
    sleep 4; cmdq; sleep 1
    if running && dialog && [[ $(count WM_CLOSE) == 2 ]]; then pass "(j) panel: after it was cancelled, Command-Q asks again"
    else fail "(j) panel: after it was cancelled, Command-Q didn't ask again"; fi
else skip "(j) panel: couldn't press the panel's Cancel button (is the screen locked?), so the press after it wasn't checked"; fi
finish
unset FERRY_MAC_PANELS

# (k) A quit with a reason (logout, restart, shutdown) is Wine's own: asked once, no WM_CLOSE, and a
#     second one doesn't end it.
for reason in logo rrst rsdn rest shut; do
    start stubborn
    if ! mb quit "$pid" $reason 2>>"$tools/run.log"; then
        skip "(k) reasons: this shell has no permission to send Apple events with one: $(tail -n 1 "$tools/run.log")"; finish; break
    fi
    sleep 4; mb quit "$pid" $reason; sleep 1
    if running && ! logged WM_CLOSE && [[ $(count WM_QUERYENDSESSION) == 2 ]]; then pass "(k) $reason: asked each time, not closed or ended"
    else fail "(k) $reason: closed, ended or not asked"; fi
    finish
done

start plain
if mb quit "$pid" shut 2>>"$tools/run.log"; then
    if wait_until 3 gone && logged 'WM_ENDSESSION 1' && ! logged WM_CLOSE; then pass "(k) shut: a program that agrees ends at once"
    else fail "(k) shut: a program that agrees didn't end by agreeing"; fi
fi
finish

# (l) Command is Ctrl: Command-Q is the program's Ctrl+Q, and Command-Option-Q quits. With only the
#     left one as Ctrl, the right one's Command-Q quits.
# quits <what> <modifiers> yes|no
quits() {
    local got=no
    start plain; cmdq "$2"
    if wait_until 3 gone; then got=yes; fi
    if [[ $got == "$3" && ( $3 == yes || $(count WM_CLOSE) == 0 ) ]]; then pass "(l) $1: $2-Q quits: $3 [$(messages)]"
    else fail "(l) $1: $2-Q quits: $got, expected $3"; fi
    finish
}
# shows <what> <shortcut>: the Quit item's shortcut in the menu (needs an unlocked screen)
shows() {
    local menu got
    mb unlocked || { skip "(l) $1: the menu's shortcut (the screen is locked)"; return 0; }
    start plain
    menu=$(mb bar "$pid" | sed -n 2p)
    got=$(mb items "$pid" "$menu" | awk -F '\t' '$4 ~ /Q$/ {print $4}' | paste -sd ' ' -) || true
    if [[ "$got" == "$2" ]]; then pass "(l) $1: the menu shows $got for Quit"
    else fail "(l) $1: the menu shows '$got' for Quit, expected $2"; fi
    finish
}
shows "no Command key is Ctrl" "⌘Q"
registry LeftCommandIsCtrl=y RightCommandIsCtrl=y
shows "both Command keys are Ctrl" "⌥⌘Q"
quits "both Command keys are Ctrl" cmd no
quits "both Command keys are Ctrl" rcmd no
quits "both Command keys are Ctrl" cmd-opt yes
registry RightCommandIsCtrl=n
shows "the left Command is Ctrl" "⌥⌘Q"
quits "the left Command is Ctrl" cmd no
quits "the left Command is Ctrl" rcmd yes
quits "the left Command is Ctrl" cmd-opt yes
registry LeftCommandIsCtrl=n RightCommandIsCtrl=y
quits "the right Command is Ctrl" rcmd no
quits "the right Command is Ctrl" cmd yes

stop_prefix_processes "$prefix"
if [[ $failures -eq 0 ]]; then echo "Quit test PASSED"; else echo "Quit test FAILED ($failures failed)"; exit 1; fi
