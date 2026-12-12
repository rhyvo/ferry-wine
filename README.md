<div align="center">

<img src="docs/media/ferry-wine-logo-v3.png" width="96" height="96" alt="Ferry's Wine Engine">

# Ferry's Wine Engine

[![Release](https://img.shields.io/github/v/release/rhyvo/ferry-wine?include_prereleases&style=for-the-badge&label=release&color=1D7F9E)](https://github.com/rhyvo/ferry-wine/releases)
[![Release build](https://img.shields.io/github/actions/workflow/status/rhyvo/ferry-wine/build.yml?event=push&style=for-the-badge&label=release%20build)](https://github.com/rhyvo/ferry-wine/actions/workflows/build.yml)
[![License: LGPL-2.1](https://img.shields.io/badge/License-LGPL--2.1-blue?style=for-the-badge)](COPYING.LIB)
[![Made for Ferry](https://img.shields.io/badge/Made%20for-Ferry-2E86DE?style=for-the-badge)](https://github.com/rhyvo/Ferry)

**Windows games and programs on Intel and Apple silicon Macs.**

The Wine engine behind [Ferry](https://github.com/rhyvo/Ferry).

</div>

---

## What it is

Ferry's Wine Engine is [Wine Staging](https://gitlab.winehq.org/wine/wine-staging) with Ferry's own fixes, built for macOS x86_64. It runs directly on Intel Macs, and through Rosetta 2 on Apple silicon.

- **64-bit and 32-bit Windows programs**, in Wine's WoW64 mode, with a 4 GB switch for 32-bit games that run out of memory.
- **MSync:** waits and signals between a game's threads go through Mach semaphores and shared memory instead of a round trip to wineserver.
- **Fixes from CodeWeavers' open-source Wine:** Rosetta 2, the 32↔64-bit switch, 32-bit OpenGL, every display mode, PlayStation rumble over Bluetooth, video colours, microphone permission, and the Steam, Epic, GOG and Battle.net launchers (the Rockstar Games Launcher can't be installed under Wine yet: [docs/launcher-findings.md](docs/launcher-findings.md)).
- **Mac integration:** a Windows program's menus show in the Mac menu bar, with the messages and shortcut labels Windows menus have and one Window menu, a Mac Edit menu when it has none, its tray notifications can show as Mac notifications, and its Open and Save dialogs as the Mac's own panels. ⌘Q quits it as its close button does, so it can ask about unsaved work, and if nothing happens another ⌘Q force-quits it (⌥⌘Q when Command is set to act as Ctrl).
- **Graphics:** WineD3D for DirectX 11 and older, and Vulkan through the bundled MoltenVK, on Metal. In Ferry, DirectX 10 and 11 games can use DXVK too.
- **DirectX 12 and newer Vulkan on Intel Macs:** through MetalVulkan, an optional download in Ferry (vkd3d-proton and a more capable Vulkan driver), with a Vulkan driver picker. It needs AMD graphics that support Metal 3 and macOS 15 or later.

> **Released with Ferry 1.6.0.** In Ferry it's labelled beta: install it from **Settings ▸ Components** and pick it in a game's settings.

## Requirements

- macOS 14 or later
- An Intel Mac, or a Mac with Apple silicon (M1 or later) and Rosetta 2

## Download

Get it from the [releases](https://github.com/rhyvo/ferry-wine/releases). Each release is named for its Wine Staging base plus a Ferry revision, like `11.23-ferry1`.

| Download | What it is |
|---|---|
| `ferry-wine-<version>-macos-x64.tar.xz` | `Ferry Wine.app`: Wine with its libraries, Wine Mono and Wine Gecko. Self-contained, nothing else to install. |

## Use it

**With Ferry,** there's nothing to do: from Ferry 1.6.0 it's one of Ferry's engines, chosen in a game's settings, and Ferry downloads and updates it.

**On its own,** unpack it and run programs from **Terminal**:

```bash
tar -xf ferry-wine-<version>-macos-x64.tar.xz
xattr -dr com.apple.quarantine "Ferry Wine.app"
export WINE="$PWD/Ferry Wine.app/Contents/Resources/wine/bin/wine"
```

**1. Create a prefix**, a folder with its own Windows install:

```bash
WINEPREFIX=~/Games/my-prefix "$WINE" wineboot -i
```

**2. Run an installer or a program** in it:

```bash
WINEPREFIX=~/Games/my-prefix "$WINE" ~/Downloads/setup.exe
```

**To quit** everything running in the prefix:

```bash
WINEPREFIX=~/Games/my-prefix "${WINE%/wine}/wineserver" -k
```

## Switches

Set these on the command that starts the program.

| Switch | What it does |
|---|---|
| `WINEMSYNC=1` | Turns on MSync. wineserver logs `msync: up and running.`, or why it can't and uses the normal path. |
| `WINE_LARGE_ADDRESS_AWARE=1` | Lets 32-bit programs use up to 4 GB. |
| `WINENCPU=<n>` | Reports at most n processors, for old games that crash with many cores. |
| `WINE_HEAP_ZERO_MEMORY=1` | Zeroes every heap allocation, for games that read memory they never set. |
| `FERRY_STEAM_CEF=off` | Turns off the switches that make Steam's windows draw (`inprocess` tries another way). |
| `FERRY_MAC_NOTIFICATIONS=on` | Shows the program's tray notifications as Mac notifications from "Ferry Notifications" (macOS asks once); clicking one brings the program forward. Otherwise they show as Wine's balloons. |
| `FERRY_MAC_PANELS=on` | Shows the program's Open, Save and folder dialogs as the Mac's own panels. Programs with special dialogs keep the Windows one (Wine's log says why). |
| `FERRY_LAUNCHER_CEF=off` | Turns off the same kind of switches for other launchers (the EA app and Battle.net); Steam keeps `FERRY_STEAM_CEF`. |

In the registry, under `HKCU\Software\Wine\Mac Driver`: `WindowsMenusInMenuBar` = `n` keeps programs' menus out of the Mac menu bar, and `EditMenu` = `message` sends the Mac Edit menu's commands as messages instead of keys (any other value but `key` turns it off). Every patch and its switches are in [Ferry's patches](docs/patches.md).

## Reporting problems

| The problem | Where to report it |
|---|---|
| A game or program misbehaves on this engine | [this repository's issues](https://github.com/rhyvo/ferry-wine/issues) |
| Something in the Ferry app itself | [Ferry's issues](https://github.com/rhyvo/Ferry/issues/new/choose) |

It helps to include your Mac model, macOS version, the engine version, the program, and what you tried.

## Documentation

| Page | What's in it |
|---|---|
| [Ferry's patches](docs/patches.md) | Every patch, what it does and its switches |
| [MSync](docs/msync.md) | How MSync works, where it comes from, and its limits |
| [CodeWeavers' changes](docs/codeweavers-changes-catalog.md) | What CodeWeavers' open-source Wine adds over Wine, and which changes this engine takes |
| [Steam's window](docs/steam-window-findings.md) | Why Steam's windows stayed black, and the fix |
| [Mac Open and Save panels](docs/panels.md) | File dialogs as the Mac's own panels: what programs get, and when the Windows dialog shows instead |
| [Testing](docs/testing.md) | The engine's tests (`tests/notify.sh` needs notification permission for "Ferry Notifications", given by hand once per Mac: click Allow when macOS asks) |
| [Building](docs/building.md) | What's in this repository, releases, how CI builds it, and building on a Mac |
| [Licences](docs/licenses.md) | The engine's licence, and every bundled library's |

## Credits

- [Wine](https://www.winehq.org), the Windows compatibility layer this is built on.
- [Wine Staging](https://gitlab.winehq.org/wine/wine-staging), the patch set on top of Wine.
- [Gcenx](https://github.com/Gcenx), whose MacPorts recipes and macOS builds this build is based on.
- [marzent's wine-msync](https://github.com/marzent/wine-msync), the MSync design behind patch 0005, and CodeWeavers' open-source Wine, whose port of it to Wine 11 patch 0005 is taken from (LGPL-2.1-or-later; see [docs/msync.md](docs/msync.md)).
- CodeWeavers' open-source Wine (26.3, LGPL-2.1-or-later), the source of patches 0007 to 0022; what it adds over upstream Wine and how each change was chosen is in [docs/codeweavers-changes-catalog.md](docs/codeweavers-changes-catalog.md).
- [MetalSharp Wine](https://github.com/metalsharp/MetalSharp-Wine), whose Steam launcher rule (`dlls/kernelbase/launchers.c`, LGPL-2.1-or-later) is the approach behind patch 0002: Steam's browser process gets switches that keep CEF's drawing in one process. Patch 0002 is Ferry's own implementation of it, widened into a small table that also covers the EA app and Battle.net.

## Licence

This repository's scripts and patches, like Wine itself, are licensed under the [GNU LGPL, version 2.1 or later](COPYING.LIB). The engine archive bundles other libraries under their own licences, listed in [docs/licenses.md](docs/licenses.md).
