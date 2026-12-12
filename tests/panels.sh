#!/bin/bash
# Manual test (needs an unlocked screen and Accessibility permission for this shell, so it isn't run
# in CI) of Mac Open and Save panels (FERRY_MAC_PANELS=on, docs/panels.md).
# tests/programs/filedlgtest.c, 64- and 32-bit, opens one file dialog per run from its window; the
# test works the Mac panel through Accessibility (tests/panels.swift: the panel's "Show:" pop-up,
# check box, Go to Folder, Open/Save/Cancel) and checks what the API returned:
#   - open-filters: the pop-up shows "Text (*.txt)" and "All (*.*)", returns Z:\…\a.txt (64-bit),
#     and with "All (*.*)" picked Z:\…\Résumé ✓.txt and filter 2 (32-bit); the owner is disabled and
#     the program's thread keeps processing messages while the panel is open;
#   - open-multi: the folder, then each name, NUL-separated; save-defext: Z:\…\notes.txt;
#   - open-small-buffer: FALSE, FNERR_BUFFERTOOSMALL and the size needed;
#   - item-open: the check box's value; item-folder, browse-folder: the folder;
#   - ansi: GetOpenFileNameA on "Résumé ✓.txt": the name in the program's code page (é intact and ✓,
#     which code page 1252 hasn't, as "?"; with the UTF-8 code page, from a manifest, all of it);
#   - open-no-owner: a panel of its own; second: a dialog asked for while the Mac panel is open is
#     the Windows one; owner-closed: the owner destroyed while the panel is open cancels it;
#   - open-multi with files from two folders: refused (the result names one folder);
#   - open-no-owner starts in the Mac's Downloads folder; fullscreen windows, captured or not, with
#     or without an owner: whatever shows is in front;
#   - hook, customize-edit, createprompt, item-createprompt, fullscreen (display captured): the Windows
#     dialog, in front, and the log line "macpanel: fallback: <reason>";
#   - with FERRY_MAC_PANELS unset: the Windows dialog in every mode;
#   - __wine_mac_item_panel (patch 0026, Show for Ferry's Explorer-style helper): item-strict shows the
#     Mac panel and returns the choice; item-strict-edit (a static fallback) and item-strict-second (a
#     late one: another Mac panel is open) return 0x80070032 with no dialog and the fallback line; unset,
#     0x80070032 and nothing logged.
#
# Usage: tests/panels.sh <ferry-wine-*.tar.xz | unpacked folder> <filedlgtest.exe> <filedlgtest32.exe>
#   <MacPorts>/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -municode -mwindows -o filedlgtest.exe tests/programs/filedlgtest.c -lcomdlg32 -lole32 -lshell32 -luuid
#   <MacPorts>/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -municode -mwindows -o filedlgtest32.exe tests/programs/filedlgtest.c -lcomdlg32 -lole32 -lshell32 -luuid
#
# The engine and the test files are unpacked under ~/Library/Caches/ferry-wine-tests (or
# $FERRY_WINE_TMP), outside temporary folders, and removed afterwards. While it runs (about 6
# minutes), leave the Mac alone: the test moves the focus, types and clicks. The fullscreen case
# captures the display for a few seconds (the screen goes black around the test's window).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
export FERRY_WINE_TMP=${FERRY_WINE_TMP:-$HOME/Library/Caches/ferry-wine-tests}
mkdir -p "$FERRY_WINE_TMP"
. "$HERE/lib.sh"

[[ $# -eq 3 ]] || { echo "Usage: $0 <ferry-wine-*.tar.xz | folder> <filedlgtest.exe> <filedlgtest32.exe>" >&2; exit 2; }
for f in "$2" "$3"; do [[ -f "$f" ]] || { echo "No $f" >&2; exit 2; }; done
use_engine "$1"
if why=$(no_usable_metal); then vulkan_off; echo "NOTE: $why, so this run has Vulkan turned off"; fi

tools=$(mktemp -d "$TEST_TMP/ferry-wine-panels.XXXXXX")
tools=$(cd "$tools" && pwd -P)
_cleanup_dirs+=("$tools")
swiftc -O -o "$tools/menubar" "$HERE/menubar.swift"
swiftc -O -o "$tools/panels" "$HERE/panels.swift"
mb() { "$tools/menubar" "$@"; }
pn() { "$tools/panels" "$@"; }
mb trusted || { echo "This shell has no Accessibility permission (System Settings > Privacy & Security > Accessibility)" >&2; exit 2; }
mb unlocked || { echo "The screen is locked: unlock it and run the test again" >&2; exit 2; }

failures=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }
wait_until() {
    local end=$((SECONDS + $1)); shift
    until "$@" >/dev/null 2>&1; do (( SECONDS < end )) || return 1; sleep 0.5; done
}

# The Mac folders the panel picks from.
files=$tools/files
mkdir -p "$files/pick" "$files/multi"
echo a >"$files/a.txt"; echo c >"$files/c.dat"; echo r >"$files/Résumé ✓.txt"
echo a >"$files/multi/a.txt"; echo b >"$files/multi/b.txt"
win() { local p=${1//\//\\}; printf 'Z:%s' "$p"; }   # a Mac path as Wine shows it (Z: is /)
W=$(win "$files")

new_prefix prefix
WINE_TIMEOUT=300 run_wine "$prefix" wineboot -u >"$prefix.wineboot.log" 2>&1 && wait_wineserver "$prefix"
_cleanup_dirs+=("$prefix.wineboot.log" "$prefix.filedlgtest.log")
cp "$2" "$prefix/drive_c/filedlgtest64.exe"
cp "$3" "$prefix/drive_c/filedlgtest32.exe"
# the same programs with the UTF-8 code page (a manifest beside them, as Windows 10 allows), so the
# A call can carry every character
for bits in 64 32; do
    cp "$prefix/drive_c/filedlgtest$bits.exe" "$prefix/drive_c/filedlgutf8-$bits.exe"
    cat >"$prefix/drive_c/filedlgutf8-$bits.exe.manifest" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <application>
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    </windowsSettings>
  </application>
</assembly>
EOF
done
log="$prefix/drive_c/filedlg.log"
wine_log="$prefix.filedlgtest.log"

# start <exe> <mode> [on [no-folder]]: starts that mode (with FERRY_MAC_PANELS=on if asked, else
# unset; with no start folder if asked) and sets pid to its process once its window is up.
pid=
find_window() { pid=$(mb find "Ferry file dialog test" $(pids_of_prefix "$prefix")); }
start() {
    rm -f "$log"
    : >"$wine_log"
    (
        if [[ "${3:-}" == on ]]; then export FERRY_MAC_PANELS=on; else unset FERRY_MAC_PANELS; fi
        if [[ "${4:-}" == no-folder ]]; then WINE_TIMEOUT=300 run_wine "$prefix" "C:\\$1" "$2" 'C:\filedlg.log'
        else WINE_TIMEOUT=300 run_wine "$prefix" "C:\\$1" "$2" 'C:\filedlg.log' "$W"; fi
    ) >>"$wine_log" 2>&1 &
    wait_until 120 find_window || { fail "$1 $2: its window didn't appear"; return 1; }
    find_window
}
logged() { [[ -f "$log" ]] && tr -d '\r' <"$log" | grep -qxF -- "$1"; }
logged_re() { [[ -f "$log" ]] && tr -d '\r' <"$log" | grep -qE -- "$1"; }
value_of() { tr -d '\r' <"$log" | sed -n "s/^$1=//p" | head -n 1; }
done_() { wait_until "${1:-30}" logged DONE || { fail "$what: the program didn't end"; stop_prefix_processes "$prefix" >/dev/null; }; }
has_panel() { pn find "$pid" >/dev/null; }
no_panel() { ! has_panel; }
# expect <key> <value>: the log's key has that value.
expect() {
    local got; got=$(value_of "$1")
    if [[ "$got" == "$2" ]]; then pass "$what: $1=$2"; else fail "$what: $1 is \"$got\", not \"$2\""; fi
}
# panel_up: waits for the Mac panel; prints how it shows.
panel_up() {
    if wait_until 20 has_panel; then
        how=$(pn find "$pid")
        pass "$what: a Mac panel ($how)"
        return 0
    fi
    fail "$what: no Mac panel$(logged_re '^WINDOWS_DIALOG' && echo ' (the Windows dialog showed)')"
    return 1
}
# windows_dialog [reason]: the Windows dialog shows instead of a Mac panel, with the fallback line.
windows_dialog() {
    if wait_until 20 logged_re '^WINDOWS_DIALOG'; then pass "$what: the Windows dialog showed"
    else fail "$what: no Windows dialog"; fi
    if has_panel; then fail "$what: a Mac panel showed too"; else pass "$what: no Mac panel"; fi
    if [[ -n "${1:-}" ]]; then
        if grep -qF "macpanel: fallback: $1" "$wine_log"; then pass "$what: logged \"macpanel: fallback: $1\""
        else fail "$what: no \"macpanel: fallback: $1\" line in Wine's log ($(grep -m1 'macpanel:' "$wine_log" || echo none))"; fi
        if [[ $(grep -c 'macpanel: fallback:' "$wine_log") == 1 ]]; then pass "$what: one fallback line"
        else fail "$what: $(grep -c 'macpanel: fallback:' "$wine_log") fallback lines"; fi
    elif grep -q 'macpanel:' "$wine_log"; then
        fail "$what: unset, but Wine logged $(grep -m1 'macpanel:' "$wine_log")"
    fi
}
owner_disabled() {
    if wait_until 5 logged "open owner_enabled=0"; then pass "$what: owner disabled, the program's thread processing messages"
    else fail "$what: no \"open owner_enabled=0\" while the panel was open ($(tr -d '\r' <"$log" | grep '^open' || echo nothing))"; fi
}

for bits in 64 32; do
    exe=filedlgtest$bits.exe

    what="$exe open-filters"
    if start "$exe" open-filters on; then
        if panel_up; then
            [[ "$how" == *" sheet open-panel "* ]] && pass "$what: a sheet on the program's window" || fail "$what: not a sheet on its window ($how)"
            owner_disabled
            items=$(pn popup "$pid" || true)
            if [[ "$items" == $'* Text (*.txt)\nText (*.txt)\nAll (*.*)' ]]; then pass "$what: \"Show:\" has Text (*.txt), All (*.*), Text chosen"
            else fail "$what: \"Show:\" is: $(tr '\n' '/' <<<"$items")"; fi
            if [[ $bits == 64 ]]; then
                pn goto "$pid" "$files/a.txt"; pn press "$pid" OK || true
                done_
                expect ret 1; expect file "$W\\a.txt"; expect offset $(( ${#W} + 1 )); expect ext $(( ${#W} + 3 ))
                expect filter 1; expect title a.txt
            else
                pn choose "$pid" "All (*.*)" || true
                pn goto "$pid" "$files/Résumé ✓.txt"; pn press "$pid" OK || true
                done_
                expect ret 1; expect file "$W\\Résumé ✓.txt"; expect filter 2; expect title "Résumé ✓.txt"
            fi
        else done_ 40; fi
    fi

    what="$exe open-multi"
    if start "$exe" open-multi on && panel_up; then
        pn goto "$pid" "$files/multi"; pn select "$pid" a.txt b.txt || true; pn press "$pid" OK || true
        done_
        expect ret 1; expect file "$W\\multi|a.txt|b.txt|"; expect offset $(( ${#W} + 7 ))
    else done_ 40; fi

    # files in two folders (list view, a folder opened under its parent): GetOpenFileName's result
    # names one folder, so the panel refuses and stays open
    what="$exe open-multi, two folders"
    if start "$exe" open-multi on && panel_up; then
        pn goto "$pid" "$files"; pn view "$pid" list; pn expand "$pid" multi || true
        pn select "$pid" a.txt b.txt || true; pn press "$pid" OK || true
        if wait_until 5 pn alert "$pid"; then pass "$what: refused: $(pn alert "$pid" | head -n 1)"
        else fail "$what: no refusal"; fi
        if has_panel; then pass "$what: the panel stayed open"; else fail "$what: the panel closed"; fi
        pn dismiss "$pid" || true; pn view "$pid" icons; pn press "$pid" Cancel || true
        done_
        expect ret 0
    else done_ 40; fi

    what="$exe save-defext"
    rm -f "$files/notes.txt"
    if start "$exe" save-defext on && panel_up; then
        [[ "$how" == *" save-panel "* ]] && pass "$what: a Save panel" || fail "$what: not a Save panel ($how)"
        pn goto "$pid" "$files"; pn press "$pid" OK || true
        done_
        expect ret 1; expect file "$W\\notes.txt"; expect ext $(( ${#W} + 7 ))
    else done_ 40; fi

    what="$exe open-small-buffer"
    if start "$exe" open-small-buffer on && panel_up; then
        pn goto "$pid" "$files/a.txt"; pn press "$pid" OK || true
        done_
        expect ret 0; expect err 0x3003; expect size $(( ${#W} + 7 ))
    else done_ 40; fi

    what="$exe item-open"
    if start "$exe" item-open on && panel_up; then
        if [[ "$(pn checkbox "$pid" "Read only" || true)" == 0 ]]; then pass "$what: check box \"Read only\", off"
        else fail "$what: no check box \"Read only\" that is off"; fi
        pn checkbox "$pid" "Read only" on || true
        pn goto "$pid" "$files/a.txt"; pn press "$pid" OK || true
        done_
        expect hr 0x00000000; expect path "$W\\a.txt"; expect check 1; expect filter 1
    else done_ 40; fi

    what="$exe item-folder"
    if start "$exe" item-folder on && panel_up; then
        pn goto "$pid" "$files/pick"; pn press "$pid" OK || true
        done_
        expect hr 0x00000000; expect path "$W\\pick"
    else done_ 40; fi

    what="$exe browse-folder"
    if start "$exe" browse-folder on && panel_up; then
        pn goto "$pid" "$files/pick"; pn press "$pid" OK || true
        done_
        expect ret 1; expect path "$W\\pick"; expect name pick
    else done_ 40; fi

    what="$exe ansi"
    if start "$exe" ansi on && panel_up; then
        pn goto "$pid" "$files/Résumé ✓.txt"; pn press "$pid" OK || true
        done_
        expect ret 1; expect acp 1252
        expect bytes "$(printf '%s' "$W\\Résumé ?.txt" | iconv -f UTF-8 -t CP1252 | xxd -p | tr -d '\n')"
        expect offset $(( ${#W} + 1 ))
    else done_ 40; fi

    what="$exe ansi, UTF-8 code page"
    if start "filedlgutf8-$bits.exe" ansi on && panel_up; then
        pn goto "$pid" "$files/Résumé ✓.txt"; pn press "$pid" OK || true
        done_
        expect ret 1; expect acp 65001
        expect bytes "$(printf '%s' "$W\\Résumé ✓.txt" | xxd -p | tr -d '\n')"
    else done_ 40; fi

    what="$exe open-no-owner"
    if start "$exe" open-no-owner on no-folder && panel_up; then
        [[ "$how" == *" window open-panel "* ]] && pass "$what: a panel of its own" || fail "$what: not a panel of its own ($how)"
        where=$(pn where "$pid" || true)
        [[ "$where" == Downloads ]] && pass "$what: no start folder given: the Mac's Downloads folder" || fail "$what: starts in \"$where\", not Downloads"
        # the user switches to another app: the panel doesn't float over it, nor come forward; back
        # in the program, it is in front again (the other app is the test's own, nothing is clicked)
        panel_level() { pn windows "$pid" | awk '$4 != 640 && $5 > 100 {print $1; exit}'; }
        "$tools/panels" other & other=$!   # not through pn: $! must be the app
        other_app_front() { mb front "$other"; sleep 0.5; [[ "$(pn frontmost)" == "$other" ]]; }
        wait_until 10 other_app_front || true; sleep 2
        level=$(panel_level)
        if [[ "$level" == 0 && "$(pn frontmost)" != "$pid" ]]; then pass "$what: another app in front: the panel at the normal level, not brought forward"
        else fail "$what: another app in front: the panel's level is \"$level\", frontmost $(pn frontmost) (program $pid)"; fi
        mb front "$pid" || true; sleep 2
        kill "$other" 2>/dev/null || true
        level=$(panel_level)
        if [[ -n "$level" ]] && (( level >= 8 )); then pass "$what: the program in front again: the panel in front (level $level)"
        else fail "$what: the program in front again: the panel's level is \"$level\""; fi
        pn press "$pid" Cancel || true
        done_
        expect ret 0; expect err 0x0000
    else done_ 40; fi

    what="$exe second"
    if start "$exe" second on && panel_up; then
        if wait_until 15 logged_re '^WINDOWS_DIALOG'; then pass "$what: the dialog asked for while the Mac panel was open is the Windows one"
        else fail "$what: no Windows dialog for the second dialog"; fi
        wait_until 15 logged_re '^second ret=' || true
        grep -qF "macpanel: fallback: another Mac panel is open" "$wine_log" && pass "$what: logged why" || fail "$what: no \"another Mac panel is open\" line"
        pn press "$pid" Cancel || true
        done_
    else done_ 40; fi

    # patch 0026: __wine_mac_item_panel, Show for Ferry's Explorer-style helper. A fallback returns
    # HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED) instead of opening Wine's dialog.
    no_windows_dialog() {
        if logged_re '^WINDOWS_DIALOG'; then fail "$what: a Windows dialog showed"; else pass "$what: no Windows dialog"; fi
    }
    what="$exe item-strict"
    if start "$exe" item-strict on && panel_up; then
        pn checkbox "$pid" "Read only" on || true
        pn goto "$pid" "$files/a.txt"; pn press "$pid" OK || true
        done_
        expect hr 0x00000000; expect path "$W\\a.txt"; expect check 1
    else done_ 40; fi

    what="$exe item-strict-edit"
    if start "$exe" item-strict-edit on; then
        done_
        expect hr 0x80070032; no_windows_dialog
        grep -qF "macpanel: fallback: unsupported customize control (edit box)" "$wine_log" && pass "$what: logged why" || fail "$what: no fallback line"
    fi

    what="$exe item-strict-second"
    if start "$exe" item-strict-second on && panel_up; then
        wait_until 15 logged_re '^hr=' || true
        expect hr 0x80070032; no_windows_dialog
        grep -qF "macpanel: fallback: another Mac panel is open" "$wine_log" && pass "$what: logged why" || fail "$what: no \"another Mac panel is open\" line"
        pn press "$pid" Cancel || true
        done_
    else done_ 40; fi

    what="$exe hidden-owner"
    if start "$exe" hidden-owner on && panel_up; then
        [[ "$how" == *" window open-panel "* ]] && pass "$what: an owner never shown: a panel of its own" || fail "$what: not a panel of its own ($how)"
        sleep 2
        if has_panel; then pass "$what: the panel stays open"; else fail "$what: the panel went away"; fi
        pn goto "$pid" "$files/a.txt"; pn press "$pid" OK || true
        done_
        expect ret 1; expect file "$W\\a.txt"
    else done_ 40; fi

    what="$exe hide-owner"
    if start "$exe" hide-owner on && panel_up; then
        wait_until 15 logged "hiding the owner" || fail "$what: the program didn't hide its window"
        if wait_until 10 no_panel; then pass "$what: owner hidden while its sheet was open: the panel went away"; else fail "$what: the panel is still open"; fi
        done_ 20
        expect ret 0; expect err 0x0000
    else done_ 40; fi

    what="$exe owner-closed"
    if start "$exe" owner-closed on && panel_up; then
        wait_until 15 logged "destroying the owner" || fail "$what: the program didn't destroy its window"
        if wait_until 10 no_panel; then pass "$what: the panel went away"; else fail "$what: the panel is still open"; fi
        done_ 20
        expect ret 0; expect err 0x0000
    else done_ 40; fi

    what="$exe hook"; start "$exe" hook on && { windows_dialog "the program uses a hook (OFN_ENABLEHOOK)"; done_; }
    what="$exe customize-edit"; start "$exe" customize-edit on && { windows_dialog "unsupported customize control (edit box)"; done_; }
    what="$exe createprompt"; start "$exe" createprompt on && { windows_dialog "the program lets the user type a new name (OFN_CREATEPROMPT)"; done_; }
    what="$exe item-createprompt"; start "$exe" item-createprompt on && { windows_dialog "the program lets the user type a new name (FOS_CREATEPROMPT)"; done_; }

    # A fullscreen window the display isn't captured for (Wine's default): the panel is a sheet on
    # it, in front of it.
    what="$exe fullscreen, display not captured"
    if start "$exe" fullscreen on && panel_up; then
        wins=$(pn windows "$pid")
        # the front window (the panel, whose size the Mac remembers) isn't the fullscreen one (at 0 0)
        read -r level frame <<<"$(head -n 1 <<<"$wins")"
        read -r flevel fframe <<<"$(grep -E "^[0-9-]+ 0 0 [0-9]+ [0-9]+$" <<<"$wins" | head -n 1)"
        if [[ -n "$flevel" && "$frame" != "$fframe" ]] && (( level >= flevel )); then pass "$what: the panel is in front of the fullscreen window"
        else fail "$what: the panel isn't in front of the fullscreen window ($(tr '\n' '/' <<<"$wins"))"; fi
        pn press "$pid" Cancel || true
        done_
    else done_ 40; fi

    # The same without an owner: a panel of its own, which must stay above the topmost fullscreen
    # window, also once Wine raises that window's level (when the program is active).
    what="$exe fullscreen-no-owner, display not captured"
    if start "$exe" fullscreen-no-owner on && panel_up; then
        [[ "$how" == *" window open-panel "* ]] && pass "$what: a panel of its own" || fail "$what: not a panel of its own ($how)"
        for when in shown "the program brought forward"; do
            [[ "$when" == shown ]] || { mb front "$pid" || true; sleep 2; }
            wins=$(pn windows "$pid")
            read -r level frame <<<"$(head -n 1 <<<"$wins")"
            read -r flevel fframe <<<"$(grep -E "^[0-9-]+ 0 0 [0-9]+ [0-9]+$" <<<"$wins" | head -n 1)"
            if [[ -n "$flevel" && "$frame" != "$fframe" ]] && (( level > flevel )); then pass "$what, $when: the panel is in front of the fullscreen window"
            else fail "$what, $when: the panel isn't in front of the fullscreen window ($(tr '\n' '/' <<<"$wins"))"; fi
        done
        pn press "$pid" Cancel || true
        done_
    else done_ 40; fi

    what="$exe fullscreen"
    WINE_TIMEOUT=60 run_wine "$prefix" reg add 'HKCU\Software\Wine\Mac Driver' /v CaptureDisplaysForFullscreen /d y /f >/dev/null 2>&1
    if start "$exe" fullscreen on; then
        mb front "$pid" || true   # Wine captures the display only while the app is active
        windows_dialog "the display is captured by a fullscreen program"
        if layer=$(pn layer "$pid" Open 2>/dev/null); then
            read -r level shield <<<"$layer"
            if (( level >= shield )); then pass "$what: the Windows dialog is in front of the captured display (level $level, shield $shield)"
            else fail "$what: the Windows dialog is behind the captured display (level $level, shield $shield)"; fi
        else fail "$what: the Windows dialog isn't on screen"; fi
        done_
    fi
    WINE_TIMEOUT=60 run_wine "$prefix" reg delete 'HKCU\Software\Wine\Mac Driver' /v CaptureDisplaysForFullscreen /f >/dev/null 2>&1

    # FERRY_MAC_PANELS unset: the Windows dialog everywhere, and nothing logged.
    for mode in open-filters open-multi save-defext open-small-buffer item-open item-folder browse-folder ansi hook customize-edit createprompt; do
        what="$exe $mode, unset"
        start "$exe" "$mode" && { windows_dialog; done_; }
    done
    what="$exe item-strict, unset"
    if start "$exe" item-strict; then
        done_
        expect hr 0x80070032; no_windows_dialog
        if grep -q 'macpanel:' "$wine_log"; then fail "$what: Wine logged $(grep -m1 'macpanel:' "$wine_log")"; else pass "$what: nothing logged"; fi
    fi
done

stop_prefix_processes "$prefix"
if [[ $failures -eq 0 ]]; then echo "ALL PASSED"; else echo "$failures FAILED"; exit 1; fi
