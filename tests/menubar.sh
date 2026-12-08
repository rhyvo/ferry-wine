#!/bin/bash
# Manual test (needs a display and Accessibility permission for this shell, so it isn't run in CI):
# a Windows program's menus show in the Mac menu bar (patches/0004-winemac-menu-bar.patch), with the
# menu-loop messages, key labels, Window menu and MNS_NOTIFYBYPOS of patch 0025, and the Mac Edit
# menu (patch 0021) shows only while they don't, so there is never a second Edit menu.
#
# Usage: tests/menubar.sh <ferry-wine-*.tar.xz | unpacked folder> <menutest.exe>
# menutest.exe is tests/programs/menutest.c built 32-bit with Wine's mingw:
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -mwindows -o menutest.exe tests/programs/menutest.c
#
# Runs menutest.exe in a throwaway prefix and reads the menu bar through tests/menubar.swift.
# While it runs, menutest is the frontmost app and owns the menu bar: leave the Mac alone.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

[[ $# -eq 2 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <menutest.exe>" >&2; exit 2; }
use_engine "$1"
MENUTEST=$2
[[ -f "$MENUTEST" ]] || { echo "No $MENUTEST" >&2; exit 2; }
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

tools=$(mktemp -d "$TEST_TMP/ferry-wine-menubar.XXXXXX")
_cleanup_dirs+=("$tools")
swiftc -O -o "$tools/menubar" "$HERE/menubar.swift"
mb() { "$tools/menubar" "$@"; }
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

new_prefix prefix
log="$prefix/drive_c/menutest.log"
WINE_TIMEOUT=300 run_wine "$prefix" wineboot -u >"$prefix.wineboot.log" 2>&1 && wait_wineserver "$prefix"
_cleanup_dirs+=("$prefix.wineboot.log")
cp "$MENUTEST" "$prefix/drive_c/menutest.exe"

# start_menutest: starts menutest.exe and sets pid to its process, once its window is up.
pid=
find_menutest() { pid=$(mb find "Ferry menu test" $(pids_of_prefix "$prefix")); }
start_menutest() {
    WINE_TIMEOUT=900 run_wine "$prefix" 'C:\menutest.exe' 'C:\menutest.log' >>"$prefix.menutest.log" 2>&1 &
    wait_until 120 find_menutest || { echo "FAIL: menutest's window didn't appear"; stop_prefix_processes "$prefix"; exit 1; }
    find_menutest
    mb front "$pid" || true
    sleep 2
}
_cleanup_dirs+=("$prefix.menutest.log")

bar() { mb bar "$pid"; }
# program_menus: the menu bar's titles after the Apple and application menus, on one line.
program_menus() { bar | sed 1,2d | paste -sd ' ' -; }
has_menu() { bar | grep -qx "$1"; }
no_program_menus() { ! bar | grep -qxE 'File|View|Help'; }
logged() { [[ -f "$log" ]] && tr -d '\r' <"$log" | grep -qx "$1"; }
# menu_loop_idle: every WM_ENTERMENULOOP logged so far has had its WM_EXITMENULOOP.
menu_loop_idle() {
    [[ -f "$log" ]] || return 0
    [[ "$(tr -d '\r' <"$log" | grep -c '^WM_ENTERMENULOOP ')" == "$(tr -d '\r' <"$log" | grep -c '^WM_EXITMENULOOP ')" ]]
}
log_lines() { if [[ -f "$log" ]]; then wc -l <"$log" | tr -d ' '; else echo 0; fi; }
# menu_loop_since <n>: the menu-loop messages logged after the log's first n lines, comma-separated.
menu_loop_since() {
    { tail -n +$(($1 + 1)) "$log" 2>/dev/null || true; } | tr -d '\r' |
        { grep -E '^WM_(INITMENU|ENTERMENULOOP|INITMENUPOPUP|EXITMENULOOP) ' || true; } | paste -sd ',' -
}
# shortcut_of <menu> <item>: the shortcut shown for that item.
shortcut_of() { { mb items "$pid" "$1" 2>/dev/null || true; } | awk -F '\t' -v t="$2" '$1 == t {print $4; exit}'; }
window_menus() { bar | grep -cx Window || true; }
edit_menus() { bar | grep -cx Edit || true; }
# edit_copy_shortcut: the shortcut shown for Edit > Copy (⌃C: menutest's own menu; ⌘C: the Mac one).
edit_copy_shortcut() { { mb items "$pid" Edit 2>/dev/null || true; } | awk -F '\t' '$1 == "Copy" {print $4; exit}'; }

echo "==> Prefix $prefix"
start_menutest
echo "==> menutest is pid $pid; menu bar: $(bar | paste -sd '|' -)"

# (a) File, View, Help right after the application menu.
wait_until 10 has_menu File || true
menus=$(program_menus)
if [[ "$menus" == "File View Help"* ]]; then pass "(a) the menu bar shows File, View, Help after the application menu: $menus"
else fail "(a) the menu bar shows '$menus' after the application menu, expected File, View, Help first"; fi

# (n) The program's menus are shown, so the Mac Edit menu isn't: one Edit menu, menutest's own.
n=$(edit_menus) copy=$(edit_copy_shortcut)
if [[ "$n" == 1 && "$copy" == "⌃C" ]]; then pass "(n) one Edit menu, the program's (Copy ⌃C)"
else fail "(n) $n Edit menus, Copy shows '$copy': $(bar | paste -sd ' ' -)"; fi

# (b) File: New, a separator, Exit. Its Ctrl+N shows as ⌃N: by default Wine's Command key is Alt,
#     so ⌃N is the key that works (with LeftCommandIsCtrl it is ⌘N, see (i)).
items=$(mb items "$pid" File 2>&1 || true)
if [[ "$(cut -f1,4 <<<"$items")" == $'New\t⌃N\n\t\nExit\t' ]]; then pass "(b) File shows New ⌃N, a separator, Exit"
else fail "(b) File shows: $(tr '\t\n' ' |' <<<"$items")"; fi

# (c) Help > About is disabled.
items=$(mb items "$pid" Help 2>&1 || true)
if grep -qx $'About\tdisabled\t.*' <<<"$items"; then pass "(c) Help > About is disabled"
else fail "(c) Help shows: $(tr '\t\n' ' |' <<<"$items")"; fi

# (d) Opening View sends WM_INITMENUPOPUP first, which unchecks Status Bar.
items=$(mb items "$pid" View 2>&1 || true)
if grep -qx $'Status Bar\tenabled\t-\t' <<<"$items"; then pass "(d) View shows Status Bar unchecked (WM_INITMENUPOPUP ran before the menu showed)"
else fail "(d) View shows: $(tr '\t\n' ' |' <<<"$items")"; fi

# (j) Opening File sends WM_ENTERMENULOOP and WM_INITMENU (the menu bar) before WM_INITMENUPOPUP,
#     in Windows' order, and closing it WM_EXITMENULOOP; opening only the Apple menu sends none.
#     The menus opened before may still be ending: wait for their exit first.
wait_until 10 menu_loop_idle || true
n0=$(log_lines)
mb items "$pid" File >/dev/null 2>&1 || true
wait_until 10 eval '[[ "$(menu_loop_since $n0)" == *WM_EXITMENULOOP* ]]' || true
seq=$(menu_loop_since "$n0")
if [[ "$seq" == "WM_ENTERMENULOOP 0,WM_INITMENU bar,WM_INITMENUPOPUP 0,WM_EXITMENULOOP 0" ]]; then
    pass "(j) opening and closing File logged $seq"
else fail "(j) opening and closing File logged '$seq', expected WM_ENTERMENULOOP 0,WM_INITMENU bar,WM_INITMENUPOPUP 0,WM_EXITMENULOOP 0"; fi
n0=$(log_lines)
if apple=$(mb items "$pid" Apple 2>&1) && (( $(grep -c . <<<"$apple") >= 3 )); then
    sleep 2
    seq=$(menu_loop_since "$n0")
    if [[ -z "$seq" ]]; then pass "(j) opening only the Apple menu ($(grep -c . <<<"$apple") items) logged no menu-loop message"
    else fail "(j) opening only the Apple menu logged '$seq'"; fi
else
    fail "(j) the Apple menu didn't open: $(tr '\t\n' ' |' <<<"$apple")"
fi

# (k) Keys that map one-to-one get a label: "Find &Next\tF3" shows F3, "Find &Previous\tShift+F3"
#     ⇧F3, "&Delete\tDel" ⌦ (forward delete) and "&Insert Mode\tIns" the Help key (Wine's Insert).
#     A command item of the menu bar itself ("&Refresh\tF5", not shown by macOS) has no key
#     equivalent, so F5 reaches the program as a key, not as WM_COMMAND 701.
next=$(shortcut_of Edit "Find Next") prev=$(shortcut_of Edit "Find Previous") del=$(shortcut_of Edit Delete)
ins=$(shortcut_of Edit "Insert Mode")
if [[ "$next" == F3 && "$prev" == ⇧F3 && "$del" == ⌦ && "$ins" == Help ]]; then
    pass "(k) Edit shows Find Next F3, Find Previous ⇧F3, Delete ⌦, Insert Mode Help"
else fail "(k) Edit shows Find Next '$next', Find Previous '$prev', Delete '$del', Insert Mode '$ins' (expected F3, ⇧F3, ⌦, Help)"; fi
mb key "$pid" 96 || true   # kVK_F5
if wait_until 10 logged "WM_KEYDOWN 116" && ! logged 701; then pass "(k) F5 reached the program as a key, not as the menu bar's own Refresh item"
else fail "(k) F5: $({ tail -n 3 "$log" 2>/dev/null || true; } | tr -d '\r' | paste -sd ',' -)"; fi

# (l) menutest has a top-level Window menu: the bar shows one Window menu, the program's.
n=$(window_menus) items=$({ mb items "$pid" Window 2>/dev/null || true; } | cut -f1 | paste -sd ' ' -)
if [[ "$n" == 1 && "$items" == "Cascade Tile" ]]; then pass "(l) one Window menu, the program's ($items)"
else fail "(l) $n Window menus, the first shows '$items': $(bar | paste -sd ' ' -)"; fi

# (m) Window has MNS_NOTIFYBYPOS: Tile sends WM_MENUCOMMAND with its position (1) and the menu,
#     not WM_COMMAND 602.
mb press "$pid" Window Tile || true
if wait_until 10 logged "WM_MENUCOMMAND 1 window" && ! logged 602; then pass "(m) Window > Tile logged WM_MENUCOMMAND 1 (the Window menu), no WM_COMMAND"
else fail "(m) Window > Tile logged: $({ tail -n 3 "$log" 2>/dev/null || true; } | tr -d '\r' | paste -sd ',' -)"; fi

# (e) File > New logs 101 and opens a modal dialog without menus: the program's menus leave the
#     menu bar while it is in front and come back when it closes.
mb press "$pid" File New || true
if wait_until 10 logged 101; then pass "(e) File > New logged 101"; else fail "(e) File > New didn't log 101"; fi
if wait_until 10 eval 'mb windows "$pid" | grep -qx "Ferry menu test dialog"'; then
    if wait_until 5 no_program_menus; then pass "(e) with the dialog in front the menu bar has no File/View/Help: $(program_menus)"
    else fail "(e) with the dialog in front the menu bar still shows: $(program_menus)"; fi
    # (l) Without the program's menus, Wine's own Window menu is back.
    n=$(window_menus)
    if [[ "$n" == 1 ]]; then pass "(l) with the dialog in front, one Window menu (Wine's)"
    else fail "(l) with the dialog in front, $n Window menus: $(bar | paste -sd ' ' -)"; fi
    # (o) A window without menus in front: the Mac Edit menu shows, once.
    n=$(edit_menus) copy=$(edit_copy_shortcut)
    if [[ "$n" == 1 && "$copy" == "⌘C" ]]; then pass "(o) with the dialog in front, one Edit menu, the Mac one (Copy ⌘C)"
    else fail "(o) with the dialog in front, $n Edit menus, Copy shows '$copy': $(bar | paste -sd ' ' -)"; fi
    mb close "$pid" "Ferry menu test dialog" || true
    if wait_until 10 has_menu File; then pass "(e) after the dialog closed the menu bar shows again: $(program_menus)"
    else fail "(e) after the dialog closed the menu bar shows: $(program_menus)"; fi
else
    fail "(e) the dialog didn't appear"
fi

# (f) File > Exit logs 102 and adds Tools > Options at runtime; choosing it logs 401.
mb press "$pid" File Exit || true
if wait_until 10 logged 102; then pass "(f) File > Exit logged 102"; else fail "(f) File > Exit didn't log 102"; fi
if wait_until 10 has_menu Tools; then
    pass "(f) Tools appeared after DrawMenuBar: $(program_menus)"
    mb press "$pid" Tools Options || true
    if wait_until 10 logged 401; then pass "(f) Tools > Options logged 401"; else fail "(f) Tools > Options didn't log 401"; fi
else
    fail "(f) Tools didn't appear: $(program_menus)"
fi

# (g) Help shows the bitmap item's text and skips the owner-drawn item without text.
items=$(mb items "$pid" Help 2>&1 || true)
if grep -q $'^Logo\t' <<<"$items" && ! grep -q $'^\t' <<<"$items"; then pass "(g) Help shows Logo and no empty item"
else fail "(g) Help shows: $(tr '\t\n' ' |' <<<"$items")"; fi
if kill -0 "$pid" 2>/dev/null; then pass "(g) menutest is still running"; else fail "(g) menutest exited"; fi

# (i) With LeftCommandIsCtrl=y the Command key is Ctrl, so Ctrl+N shows as ⌘N.
stop_prefix_processes "$prefix" >/dev/null
WINE_TIMEOUT=120 run_wine "$prefix" reg add 'HKCU\Software\Wine\Mac Driver' /v LeftCommandIsCtrl /t REG_SZ /d y /f >/dev/null 2>&1
start_menutest
wait_until 10 has_menu File || true
items=$(mb items "$pid" File 2>&1 || true)
if [[ "$(head -n 1 <<<"$items" | cut -f1,4)" == $'New\t⌘N' ]]; then pass "(i) with LeftCommandIsCtrl=y File shows New ⌘N"
else fail "(i) with LeftCommandIsCtrl=y File shows: $(tr '\t\n' ' |' <<<"$items")"; fi

# (h) With WindowsMenusInMenuBar=n the program's menus stay out of the menu bar.
stop_prefix_processes "$prefix" >/dev/null
WINE_TIMEOUT=120 run_wine "$prefix" reg add 'HKCU\Software\Wine\Mac Driver' /v WindowsMenusInMenuBar /t REG_SZ /d n /f >/dev/null 2>&1
start_menutest
sleep 3
if no_program_menus && [[ "$(program_menus)" == "Edit Window" ]]; then
    pass "(h) with WindowsMenusInMenuBar=n the menu bar shows only Wine's own menus: $(bar | paste -sd ' ' -)"
else
    fail "(h) with WindowsMenusInMenuBar=n the menu bar shows: $(bar | paste -sd ' ' -)"
fi

# (p) The Mac Edit menu's Copy reaches the program as Ctrl+C (menutest's accelerator logs 501).
copy=$(edit_copy_shortcut)
if [[ "$copy" == "⌘C" ]]; then pass "(p) with WindowsMenusInMenuBar=n the Mac Edit menu shows Copy ⌘C"
else fail "(p) with WindowsMenusInMenuBar=n Edit > Copy shows '$copy'"; fi
mb press "$pid" Edit Copy || true
if wait_until 10 logged 501; then pass "(p) the Mac Edit menu's Copy reached menutest as Ctrl+C (501)"
else fail "(p) the Mac Edit menu's Copy didn't reach menutest (no 501 logged)"; fi

stop_prefix_processes "$prefix"
if [[ $failures -eq 0 ]]; then
    echo "Menu bar test PASSED"
else
    echo "Menu bar test FAILED ($failures failed)"
    exit 1
fi
