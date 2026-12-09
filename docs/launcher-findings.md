# Launcher windows: findings

Task 2 of the 1.6 engine additions. Which launchers show a blank window, which process draws it, and whether the launcher rule of patch 0002 fixes it.

How it was tested (2026-12-07):

- Engine: a local build of `main` at 2f3637b (patches 0001 to 0022, so CodeWeavers' launcher fixes 0015, 0016, 0017 and 0022 too), not the `11.23-ferry1` archive.
- Each launcher: its official installer from the vendor's own site, a throwaway prefix, no sign-in. The prefix and the installer were deleted afterwards.
- Every run had `WINEDLLOVERRIDES=winedbg.exe=d` and a timeout.
- Windows: `tests/wincheck.swift` (`list`, then `measure`: share of near-black pixels and number of colours), plus a look at the capture. An undrawn window is one flat colour (`colours=1`); it can be dark grey or navy rather than black, so `dark=0%` alone doesn't mean it drew.
- Processes: `tests/programs/proclist.c` (every process's full command line).
- The fix tried by hand: `--in-process-gpu --disable-gpu-compositing` added to the browser process's own command line.

## Summary

| Launcher | Version | Browser process (CEF) | Window without the rule | With `--in-process-gpu --disable-gpu-compositing` | In the table |
|---|---|---|---|---|---|
| Epic Games Launcher | 20.3.3 | none reached (see below) | none: the launcher exits at start-up | not applicable | no |
| EA app | 13.841.0.6354 | `EADesktop.exe` itself (`libcef.dll` beside it); children `EACefSubProcess.exe --type=…` | blank: `dark=0% colours=1` (flat navy) | **sign-in page drawn**: `colours=347`, no GPU process | **yes** |
| Ubisoft Connect | installer of 2026-12-07 | `upc.exe` itself (`libcef.dll` beside it); children `UplayWebCore.exe --type=…` | blank: `dark=0% colours=1` (flat dark grey) | still blank: `upc.exe` doesn't pass its command line to CEF (it still starts `--type=gpu-process`) | no |
| Battle.net | 2.54.0.18074 (Chrome 108) | `Battle.net.exe` (Qt window, CEF inside); children `Battle.net.exe --type=…` | the Qt half of "Battle.net Login" draws, the web half (the login form) stays one flat colour: `colours=82` in all | **login page drawn**: `colours=357`, no GPU process | **yes** |
| Rockstar Games Launcher | not installed: its installer stops at "Preparing to Install" (11.23-ferry2 and plain Wine Staging 11.23) | not reached | not reached | not reached | no |

WEBVIEW2_ARGS: none

None of the launchers tested drew its sign-in through WebView2: the EA app, Ubisoft Connect and Battle.net use CEF, and no `msedgewebview2.exe` ran in any prefix. So there was no WebView2 login to try `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS` on, and Ferry sets none.

## Per launcher

### Epic Games Launcher

- Installer: `EpicInstaller-20.3.3.msi` (`msiexec /i … /qn`). It installs `EpicGamesLauncher.exe` under `Program Files\Epic Games\Launcher\Portal\Binaries\Win64`. The only `libcef.dll` is the overlay's (`Portal\Extras\Overlay\Win64`); there is no `EpicWebHelper.exe`, before or after its self-update.
- First start: a null-pointer crash in `EpicGamesLauncher.exe` right after `LogStandaloneRenderer: Failed to create device [0x80004005]`. Its Slate renderer couldn't create a D3D11 device in a plain prefix (wined3d reported the fallback "NVIDIA GeForce 6800").
- With `-opengl`: a 614x346 "Epic Games Launcher" splash, then a 414x148 "Epic Games Store" window while it updated itself, then the same crash on its next start: `Assertion failed: Data` in `SlateOpenGLVertexBuffer.cpp`.
- So Epic never got as far as drawing web content. Its problem here is its own renderer (D3D11, or OpenGL buffer mapping), not CEF's GPU process. Ferry runs it with its own graphics layers, which this test doesn't have. No table entry.
- Patches 0015 and 0017: not shown either way. The crash comes before any window station or security work that 0015/0017 change would matter for; no crash in a security query was seen. ⌘Q (0022) couldn't be tried: there was no window to quit from.

### EA app

- Installer: `EAappInstaller.exe` (a WiX bundle), `/quiet /norestart`. It installs `EALauncher.exe`, which starts `EADesktop.exe -updater_call -ls=LaunchHelper …` from `Program Files\Electronic Arts\EA Desktop\<version>\EA Desktop\`.
- `EADesktop.exe` is the CEF browser process; `libcef.dll` is in its folder. Its children are `EACefSubProcess.exe` with `--type=gpu-process`, `--type=renderer` and `--type=utility`.
- Without the rule: a 520x707 "EA" window, `dark=0% colours=1`, flat navy, for over 2 minutes.
- With `--in-process-gpu --disable-gpu-compositing` added to `EADesktop.exe`'s command line: no `--type=gpu-process` child any more, and the window shows the "Sign in to your EA Account" page (`dark=0% colours=347`). Nothing was entered.
- Table entry: `{ L"EADesktop.exe", L"\\Electronic Arts\\EA Desktop\\", { L"--in-process-gpu", L"--disable-gpu-compositing" } }`.

### Ubisoft Connect

- Installer: `UbisoftConnectInstaller.exe /S`. It installs `upc.exe` under `Program Files (x86)\Ubisoft\Ubisoft Game Launcher\`.
- `upc.exe` is the CEF browser process (`libcef.dll` beside it). Its children are `UplayWebCore.exe --type=…`, one of them `--type=gpu-process`.
- Without the rule: a 714x454 splash, then a 1408x786 "Ubisoft Connect" window, `dark=0% colours=1` (flat dark grey), for over 2 minutes.
- With `--in-process-gpu --disable-gpu-compositing` on `upc.exe`'s command line: the same blank window, and `upc.exe` still started `UplayWebCore.exe --type=gpu-process`. Ubisoft Connect builds CEF's command line itself and doesn't pass its own switches on, so a rule that changes `upc.exe`'s command line can't help. No table entry.

### Battle.net

- Installer: `Battle.net-Setup.exe` 1.0.69 (`--lang=enUS`). It has no silent mode; its one page shows the install location and a Continue button (no agreement on it). Continue was pressed with a posted click from a small test program, as nothing else can reach a Wine window. It then installed `Battle.net.exe` under `Program Files (x86)\Battle.net\` and the agent under `ProgramData\Battle.net\Agent\`, and started both.
- `Battle.net.exe` is the browser process: a Qt window with CEF 108 inside. Its children are `Battle.net.exe --type=gpu-process|renderer|utility`.
- Without the rule: the "Battle.net Login" window (722x631) draws its Qt half (a maintenance notice), but the web half, where the login form goes, stays one flat colour. `colours=82` on two captures a minute apart.
- With `--in-process-gpu --disable-gpu-compositing` on `Battle.net.exe`'s command line: no `--type=gpu-process` child, and the window shows "Log in or sign up" with its sign-in buttons (`colours=357`). Nothing was entered.
- Table entry: `{ L"Battle.net.exe", L"\\Battle.net\\", { L"--in-process-gpu", L"--disable-gpu-compositing" } }`. The setup starts it as `C:/Program Files (x86)/Battle.net/Battle.net.exe` (forward slashes), which the folder check takes too.
- Patch 0015: Battle.net's `Agent.exe` started and kept running in both runs, with no crash (the owner-only security query 0015 fixes is the agent's). ⌘Q (0022) doesn't cover Battle.net and wasn't tried.

### Rockstar Games Launcher

**Can't be installed under Wine** (tested by hand 2026-12-09, the owner clicking through Rockstar's licence in a throwaway setup).

- Installer: `Rockstar-Games-Launcher.exe`, Rockstar's official download. Even with its `/silent` switch it opens its "Language select" page and waits; its next pages ask the user to accept Rockstar's licence agreement, which the owner did by hand.
- What it finishes: the launcher's files, Visual C++ and Rockstar's background service. Then it stops for good at "Preparing to Install" and never installs Social Club.
- The same on Ferry's Wine Engine 11.23-ferry2 and on plain Wine Staging 11.23, so it's a Wine problem, not one of this engine's patches.
- Without Social Club the launcher can't open: it shows Rockstar's error asking the user to visit rockstar.com, and closes. So its window, its browser process and the CEF rule were never reached, and it has no table entry.
- CodeWeavers' open-source Wine has no working fix for it either: its "heap tail" change for this installer (CodeWeavers bug 18582, `docs/codeweavers-changes-catalog.md`) is unused code in 26.3, so it wasn't ported.
- Rockstar games bought on Steam get the launcher and Social Club from Steam, without this installer. That route hasn't been tested on this engine.
- Patch 0022's Rockstar part (⌘Q quits Social Club's helpers) is in the code but unverified, since the launcher can't be installed (`docs/patches.md`).

## Checked with the rule built in

After the table was built into the engine (local build of the commit that adds it), each launcher in it was started the way a user starts it, in the same throwaway prefix, with `WINEDEBUG=warn+process`:

- EA app, from `EALauncher.exe`: `launcher CEF rule applied to L"EADesktop.exe" (FERRY_LAUNCHER_CEF=L"on")`; `EADesktop.exe`'s command line ends in `--in-process-gpu --disable-gpu-compositing`; the sign-in page drew (`dark=0% colours=347`).
- Battle.net, from `Battle.net Launcher.exe`: `launcher CEF rule applied to L"Battle.net.exe"`; its children (`--type=…`) were left alone; the login page drew (`dark=0% colours=357`). The agent ran without a crash.

Started straight from `wine`, as a Ferry library entry would be (build with the start-up path added), in fresh throwaway prefixes:

- `wine "C:\…\EA Desktop\EADesktop.exe"`: 64-bit, so Wine's loader mapped it itself; it was the prefix's first process (no `start.exe`, no `CreateProcess`). The rule fired from kernelbase's start-up (`launcher CEF rule applied to L"EADesktop.exe"`), its command line ends in `--in-process-gpu --disable-gpu-compositing`, no GPU process ran, and the sign-in page drew (`dark=0% colours=347`).
- `wine "C:\…\Battle.net\Battle.net.exe"`: this exe is 32-bit, so Wine went through `start.exe /exec` and `CreateProcess`; the rule fired there, and the login page drew (`dark=0% colours=357`).

## What the rule does

Patch 0002's table: when a program in the table (exe name, and its folder, in the path or the command line) is started without `--type=`, the table's switches it lacks are appended. `CreateProcessInternalW` does it when a launcher starts its browser process. When Wine starts the exe itself (`wine Battle.net.exe`, as Ferry does for a library entry), Wine's loader maps a same-arch exe without `CreateProcess` (`dlls/ntdll/unix/env.c`), so kernelbase's start-up (`init_startup_info`) adds them before the program reads its command line. `FERRY_LAUNCHER_CEF=off` turns off every entry but Steam's; Steam keeps `FERRY_STEAM_CEF`. A program not in the table, such as a game that ships `libcef.dll`, keeps its command line. `tests/launchers.sh` checks all of this.
