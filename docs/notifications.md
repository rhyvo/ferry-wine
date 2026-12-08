# Mac notifications (patch 0023)

[← Back to the README](../README.md)

With `FERRY_MAC_NOTIFICATIONS=on` in a program's environment, its tray balloons (`Shell_NotifyIcon` with `NIF_INFO`) show as Mac notifications from **Ferry Notifications**. Clicking one brings the program forward and sends it `NIN_BALLOONUSERCLICK`; closing one sends `NIN_BALLOONTIMEOUT`. When the notification isn't posted, Wine's own balloon shows instead, near the top right of the screen (under the Mac menu bar's icons). Anything else than `on`, or unset, is off: Wine's balloon. Tested by `tests/notify.sh` ([Testing](testing.md)).

Before this patch Wine showed no balloon at all on a Mac: the Mac driver shows tray icons in the menu bar, and explorer only drew balloons for icons in its own tray.

## The spike: who can post a notification

macOS posts notifications only for an app bundle. Checked on macOS 27 with `UNUserNotificationCenter` (2026-12-07):

1. **The engine's own processes: no.** Wine's processes run `Contents/Resources/wine/lib/wine/x86_64-unix/wine`, which has an Info.plist built in (`org.winehq.wine`) but isn't an app bundle. Asking for permission fails at once ("Notifications are not allowed for this application"), with no prompt, and so does posting. The same with a "Ferry Wine" name and id built in.
2. **A small notifier app inside the engine's bundle: yes.** `Ferry Wine.app/Contents/Helpers/Ferry Notifications.app` (an `LSUIElement` app, signed ad hoc, started directly by a Wine process, not through `open`) gets macOS's question, "“Ferry Notifications” Notifications", and posts once allowed. (The spike's app was still called "Ferry Wine"; see the rename below.) What the spike also found:
   - The app must not be in a temporary folder (`/private/tmp`, `/var/folders`): there macOS refuses at once. Ferry installs engines under Application Support; `tests/notify.sh` unpacks under `~/Library/Caches`.
   - If the app quits while the question is unanswered, macOS records Don't Allow. So the notifier stays until the question is answered, even when the Wine program has ended.
3. Not needed: restructuring the package so Wine runs from inside the bundle.

**Renamed "Ferry Notifications"** (`Contents/Helpers/Ferry Notifications.app`, id `com.rhyvo.ferry-wine.notifications`; it was "Ferry Wine", `com.rhyvo.ferry-wine.notifier`, during the spike and first builds). The engine's own bundle is also an app called "Ferry Wine" (`com.rhyvo.ferry-wine`, an `APPL` bundle that LaunchServices registers each time an engine copy is used), so two apps had one name. After the first Allow, macOS kept reporting the notifier as "not decided" while System Settings showed "Ferry Wine" allowed, and further requests returned at once without asking. A name and id of its own avoid that.

## How it works

```
program (shell32)  --WM_COPYDATA-->  explorer (tray)  --__wine_macdrv_request-->  winemac.so (Mac driver, in explorer)
                                                                                     |  stdin/stdout, JSON lines
                                                                                     v
program's window  <--NIN_BALLOON*--  explorer  <--posted message--  winemac.so  <--  Ferry Notifications.app  <-->  macOS
```

- **shell32** (in the program) adds a private flag to the balloon when the program's own environment has `FERRY_MAC_NOTIFICATIONS=on`. Explorer is shared by every program in the prefix, so each program's choice travels with its balloons.
- **explorer** keeps a hidden record of each icon the Mac driver shows in the menu bar (it had none before), for its balloons. For a flagged balloon it asks the driver to post a Mac notification (below); the driver answers at once whether it did. If not, explorer shows Wine's balloon. Events come back as messages to the icon's hidden window, which explorer turns into `NIN_BALLOONSHOW`, `NIN_BALLOONUSERCLICK`, `NIN_BALLOONTIMEOUT` (closed) and `NIN_BALLOONHIDE` (the program took the balloon away) for the program, as Windows sends them.
- **winemac** starts the notifier on the first notification and talks to it over its stdin and stdout (`dlls/winemac.drv/cocoa_notify.m`). It waits at most 5 seconds for an answer.
- **the notifier** (`notifier/notifier.m`, built universal by `build/package.sh`: macOS 27 warns that an Intel-only app "will not open in macOS 28") posts with `UNUserNotificationCenter`. Not posted: permission not decided yet (the first balloon also asks: Wine's balloon shows while macOS asks), turned off, no notifier app, or no answer (no Mac session).
- **A click** reaches the notifier macOS picks (a notifier that didn't post it passes it on to the others with a distributed notification), then explorer's thread, which tells the program's process to come forward (`tryToActivateIgnoringOtherApps:`, Wine's own way) and sends `NIN_BALLOONUSERCLICK`. macOS makes the notifier the active app after the click, usually only after the program has asked to come forward (Wine's `WineAppWillActivateNotification`); so the notifier hands the activation to that program once both have happened (within 5 seconds of the click).

Notification permission is the user's: macOS asks once, for "Ferry Notifications". Refused or turned off later (System Settings > Notifications > Ferry Notifications), balloons are Wine's again.

## The request interface (for Tasks 3 and 4)

How a Windows-side module (explorer here; comdlg32 for Mac Open and Save panels next) reaches Cocoa in the Mac driver: `include/wine/macdrv_request.h`.

- **Call:** winemac.drv exports `NTSTATUS CDECL __wine_macdrv_request(UINT code, void *data, UINT size)`. Find it with `GetProcAddress(GetModuleHandleW(L"winemac.drv"), "__wine_macdrv_request")`, never `LoadLibrary`: winemac.drv is loaded only when it is the display driver, so NULL means "not on a Mac".
- **Synchronous:** it returns when the driver is done, with `STATUS_SUCCESS` or why not; the driver fills in the struct's reply fields. It runs on the calling thread (a unix call into `winemac.so`), which can wait on Cocoa (`OnMainThread`) as the driver's other calls do.
- **32-bit programs:** each request's struct has the same layout in 32- and 64-bit code (no pointers; handles as `UINT32`; strings as fixed `WCHAR` arrays), so the WoW64 side passes it unchanged (the unix call's params are `{UINT code; UINT size; UINT64 data}`, the same in both).
- **Events later:** a request names a window and a message; the driver posts `PostMessage(hwnd, msg, MACDRV_EVENT_*, 0)` to it, through the requesting thread's Mac event queue (a `REQUEST_EVENT`), so it arrives on that window's thread like any message. The event can also bring another window's program forward (`activate`).
- **Adding a request:** a code in `enum macdrv_request_code`, its struct in the header, and a case in `macdrv_request()` (`dlls/winemac.drv/macdrv_main.c`) that checks `size`.

Requests now: `MACDRV_REQUEST_NOTIFY` (post or replace the notification of a window; `STATUS_SUCCESS` if posted, `STATUS_ACCESS_DENIED` if not allowed or still asking, `STATUS_NOT_FOUND` without the notifier app, `STATUS_UNSUCCESSFUL` without an answer) and `MACDRV_REQUEST_NOTIFY_REMOVE`; patch 0024 adds `MACDRV_REQUEST_PANEL`, `MACDRV_REQUEST_PANEL_STATE` and `MACDRV_REQUEST_PANEL_CANCEL` for Mac Open and Save panels ([panels.md](panels.md)), whose request carries its strings after a fixed header (its `size` says how long), the first 32-bit caller.

## Limits

- Notifications have the generic app icon and show the balloon's title and text; the balloon's own icon isn't passed.
- A Mac banner goes away after a few seconds into Notification Center; it stays clickable there, so no `NIN_BALLOONTIMEOUT` is sent when the banner hides, only when it's closed.
- A notification clicked after its program (or prefix) has ended only opens Notification Center's entry; there's no one to tell.
- A notifier that doesn't answer within 5 seconds isn't asked again (Wine's balloons show at once) until it says something or quits; a new one starts after it quits. If its answer comes after all and says posted, winemac takes that notification away again, since Wine's balloon showed instead. Left: a hung notifier that never answers keeps the prefix on Wine's balloons until explorer restarts.
- A replacement that isn't posted (for example, notifications were turned off meanwhile) leaves the previous notification on screen and clickable. If the notifier ends, the notifications it posted stay in Notification Center but their clicks reach no one.
- While macOS's question is unanswered, the notifier ("Ferry Notifications", outside the prefix) keeps running, even after the prefix's programs have ended: quitting would make macOS record Don't Allow. It quits once the question is answered.
