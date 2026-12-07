# Ferry's Wine Engine

The Wine build that Ferry, a Mac app for Windows games, uses as its own engine: [Wine Staging](https://gitlab.winehq.org/wine/wine-staging) plus Ferry's patches (below), built for macOS x86_64. It runs directly on Intel Macs and through Rosetta on Apple silicon, with both 32- and 64-bit Windows programs (Wine's WoW64 mode).

## What's here

| Path | What it is |
|---|---|
| `VERSION` | The Wine Staging version the engine builds on. |
| `build/upstream-patches/` | The macOS fixes Gcenx's `wine-staging` recipe applies on top of Wine Staging. They are part of the base build, not Ferry's own fixes. |
| `patches/series` | Ferry's patches, one file name per line, applied in order after Wine Staging. Each patch lives in `patches/`. |
| `build/pins.env` | The MacPorts release and Gcenx's macports-wine commit the build uses. Bumped deliberately, in their own commit. |
| `build/common.sh` | The steps CI and the local build share: dependency list, fetching and patching Wine, the build environment and configure options. |
| `build/local.sh` | Builds the engine on a Mac, for trying patches (see "Building on a Mac"). |
| `build/macports.sh` | Installs MacPorts, Gcenx's overlay and the build's dependencies (CI). |
| `build/build.sh` | Fetches Wine and Wine Staging at `VERSION`, applies Staging and `patches/series`, then configures, builds and installs. |
| `build/package.sh` | Packages the build as `ferry-wine-<tag>-macos-x64.tar.xz`. |
| `tests/smoke.sh` | Smoke test for a built archive, including that Vulkan finds a device through the engine's own MoltenVK (`tests/programs/vkcheck.c`). `tests/lib.sh` holds the helpers every engine test uses. |
| `tests/laa.sh` | Tests `WINE_LARGE_ADDRESS_AWARE=1` (patch 0001), which lets a 32-bit program use up to 4 GB, with `tests/programs/laa.c`; also patch 0012's per-program `LargeAddressAware` key and `GlobalMemoryStatus`. |
| `tests/cw-fixes.sh` | Tests the fixes from CodeWeavers' open-source Wine that a program can show: XGETBV, MXCSR and debug registers (patch 0007, `tests/programs/cpucheck.c`), 10,000 suspensions of threads switching between 32- and 64-bit code, and flat 32-bit and 16-bit LDT entries (patches 0008 and 0018, `tests/programs/wow64switch.c`), a 32-bit program's GL buffer map (patch 0009, `tests/programs/glmap.c`), code changed by another process (patch 0014, `tests/programs/xprocwrite.c`), the security info the Epic Games Launcher gets (patch 0015, `tests/programs/aclcheck.c`), `WINENCPU` and `WINE_HEAP_ZERO_MEMORY` (patch 0019) and, given a baseline engine, more display modes on Apple silicon when the display has modes macOS doesn't mark safe (patch 0010, `tests/programs/modecount.c` and `tests/displaymodes.swift`). |
| `tests/steam-window.sh` | Manual test, needs a display: installs Steam in a throwaway prefix, starts it with Ferry's arguments and checks that the "Sign in to Steam" window shows content (patch 0002), measured by `tests/wincheck.swift`. `tests/programs/proclist.c` and `winlist.c` can record every process's full command line and the window list while it runs. |
| `tests/msync.sh` | Stress test of MSync (patch 0005): `tests/programs/syncstress.c` for 120 s in 32- and 64-bit processes with `WINEMSYNC=1`, every result checked against Windows' rules. |
| `tests/msync-leak.sh` | Leak check of MSync: helper processes (`tests/programs/leakcheck.c`) start, use objects and exit beside a long-running one; wineserver's object count and memory must not grow with their number. |
| `tests/msync-soak.sh` | Long MSync run, by hand or with the build workflow's "soak" option: kernel32's sync test 25 times per arch, then a 30-minute `tests/msync.sh` at 16 threads x 8 processes. |
| `tests/conformance.sh` | Wine's own sync and message-wait conformance tests, 64- and 32-bit, with `WINEMSYNC` unset and set: the results must match. `build/conformance-tests.sh` builds them from the same Wine tree. |
| `tests/menubar.sh` | Manual test, needs a display and Accessibility permission for the shell: runs `tests/programs/menutest.c` (32-bit) in a throwaway prefix and checks its menus in the Mac menu bar (patch 0004) through `tests/menubar.swift`, and that the Mac Edit menu (patch 0021) shows only while the program's menus don't. |
| `.github/workflows/build.yml` | Builds, tests and publishes each release. |
| `.github/workflows/follow-staging.yml` | Daily check for a new Wine Staging in Gcenx's recipe: bumps `VERSION` and the pin, checks the patches still apply and tags the new release (see "Releases"). |
| `docs/` | Notes behind the patches, such as `docs/steam-window-findings.md` (patch 0002). |

## Ferry's patches

| Patch | What it does |
|---|---|
| `0001-ntdll-WINE_LARGE_ADDRESS_AWARE.patch` | `WINE_LARGE_ADDRESS_AWARE=1` makes 32-bit programs large address aware, so they can use up to 4 GB. |
| `0002-kernelbase-steamwebhelper-cef-args.patch` | Steam's windows draw instead of staying black: Steam's CEF browser process (`steamwebhelper.exe` without `--type=`) gets `--disable-gpu --disable-gpu-compositing --single-process --no-sandbox`, so the drawing onto its windows happens in its own process. `FERRY_STEAM_CEF=inprocess` uses `--in-process-gpu` instead of `--single-process`; `FERRY_STEAM_CEF=off` turns it off. Each time it applies, it logs one WARN line (channel `process`). Wine logs only errors and fixmes by default, so the line shows only with `WINEDEBUG=warn+process` (not in Ferry's usual logs); `WINEDEBUG=trace+process` adds the full command line. Why: `docs/steam-window-findings.md`. |
| `0003-ntdll-vulkan-driver-files.patch` | Vulkan (MoltenVK) works from the archive on any Mac: unless `VK_DRIVER_FILES` or `VK_ICD_FILENAMES` is set, Wine points the Vulkan loader at the engine's own `share/vulkan/icd.d/MoltenVK_icd.json`, found from where Wine is installed. Without it the bundled loader only searched its build machine's MacPorts folders. |
| `0004-winemac-menu-bar.patch` | A Windows program's menus show in the Mac menu bar, after the application menu, while its window is key. Opening one sends `WM_INITMENUPOPUP` first, so checks and greyed items are current; choosing an item sends `WM_COMMAND`. `Ctrl+X` shortcuts show the Mac keys that give them in Wine: `⌃X` by default, `⌘X` with `LeftCommandIsCtrl`/`RightCommandIsCtrl` (display only). `HKCU\Software\Wine\Mac Driver\WindowsMenusInMenuBar` = `n` turns it off (default `y`). |
| `0005-msync.patch` | MSync: with `WINEMSYNC=1`, events, mutexes, semaphores and wineserver's internal objects live in shared memory, and programs wait on them and signal them without a round trip to wineserver (Mach messages and `__ulock_wait`), a second backend of Wine 11's in-process sync layer beside Linux's ntsync. wineserver decides: it logs `msync: up and running.`, or one line saying why it can't and uses the server path; unset, nothing changes. Ported from CodeWeavers' open-source Wine, with Ferry's fixes; source, licence and the changes: `docs/msync.md`. |
| `0006-kernel32-tests-condvars-wait-for-threads.patch` | Test only, the engine doesn't change: Wine's kernel32 `sync` test waits for its condition-variable threads before running the same test again on the same SRW lock. It waited only 100 ms, so on a slow machine the first run's threads were still using the lock when the second run reset it, and the test failed ("should return TRUE on good wake") or hung. |
| `0007-cw-rosetta-cpu.patch` | Under Rosetta 2: XGETBV is emulated (programs that check for AVX with it crashed on an invalid opcode), exceptions and direct system calls keep the program's MXCSR (floating-point rounding and denormal settings), and setting debug registers reports success instead of failing (anti-debug checks). From CodeWeavers' open-source Wine (CodeWeavers bugs 23427, 24256, 24265, 22131). |
| `0008-cw-wow64-switch.patch` | Under Rosetta 2, 32-bit programs switch to 64-bit code and back with lcall/lretq instead of ljmp, which raced with thread suspension (random crashes and hangs). From CodeWeavers' open-source Wine (CodeWeavers bug 20760). |
| `0009-cw-opengl-32bit-maps.patch` | A 32-bit program's GL buffer maps above 4 GB are mapped a second time below 4 GB (`mach_vm_remap`) instead of copied, so they are faster and persistent maps work. From CodeWeavers' open-source Wine (no bug number there). |
| `0010-cw-display-modes.patch` | On Apple silicon every valid display mode is listed, not only those macOS marks "safe", so games offer all resolutions. From CodeWeavers' open-source Wine (CodeWeavers bug 18576). |
| `0011-cw-winebus-ps-rumble.patch` | Rumble works for PS4 and PS5 controllers over Bluetooth. From CodeWeavers' open-source Wine (CodeWeavers bug 19629). |
| `0012-cw-laa-extras.patch` | `HKCU\Software\Wine\AppDefaults\<app.exe>\LargeAddressAware` = DWORD 1 makes that 32-bit program large address aware, like `WINE_LARGE_ADDRESS_AWARE=1` (unchanged), and `GlobalMemoryStatus` reports the memory such a program can use instead of capping it at 2 GB. From CodeWeavers' open-source Wine (CodeWeavers bug 17634). |
| `0013-cw-mf-nv12.patch` | Media Foundation's video decoders don't offer NV12 output on macOS, where it gave wrong colours or black video, so in-game videos play. From CodeWeavers' open-source Wine (CodeWeavers bug 26265). |
| `0014-cw-rosetta-retranslate.patch` | Under Rosetta 2, code another process changes with `WriteProcessMemory` (launchers, overlays, mod loaders, trainers) is translated again instead of running its old form. From CodeWeavers' open-source Wine (CodeWeavers bug 18947). |
| `0015-cw-launchers-acl.patch` | Battle.net's agent and the Epic Games Launcher get the file owners and ACLs they check for. From CodeWeavers' open-source Wine (CodeWeavers bugs 23881, 27245). |
| `0016-cw-gog-galaxy.patch` | GOG Galaxy: a socket bound to another loopback address (127.x.y.z) binds to 127.0.0.1, the only one macOS allows, and its notifications renderer gets no Dock icon. From CodeWeavers' open-source Wine (CodeWeavers bugs 24472, 24141). |
| `0017-cw-epic-startup.patch` | Epic Games Launcher: it starts on the default desktop (`winsta0\Default`), Chromium's tray window isn't sent session-end messages when the Mac app quits, and a hidden window's zero-size swapchain becomes 1 x 1. From CodeWeavers' open-source Wine (CodeWeavers bugs 24938, 26261, 23854). |
| `0018-cw-rosetta-service-ldt.patch` | services.exe waits 40 s instead of 10 s for a service to start (slow under Rosetta 2). Under Rosetta 2, LDT entries of a kind Rosetta doesn't support (16-bit, or not flat), which hung the program, are refused (STATUS_NOT_IMPLEMENTED); a one-time probe per kind decides, so flat 32-bit entries keep working. From CodeWeavers' open-source Wine (CodeWeavers bugs 20218, 26470, 26456). |
| `0019-cw-heap-cpu-knobs.patch` | Per-game knobs: `WINE_HEAP_ZERO_MEMORY=1` makes the process heap zero every allocation (games that read uninitialised memory), `WINENCPU=<n>` reports at most n processors (old games that crash with many cores). Unset, nothing changes. From CodeWeavers' open-source Wine (CodeWeavers bugs 23394, 23427, 24711). |
| `0020-cw-mic-permission.patch` | Before recording starts, Wine asks for macOS's microphone permission if it hasn't been given or refused yet, and says clearly when it was refused; a full-screen game keeps its displays and focus through the dialog. The app that starts Wine needs `NSMicrophoneUsageDescription` in its Info.plist. From CodeWeavers' open-source Wine. |
| `0021-cw-mac-edit-menu.patch` | A Mac Edit menu (Undo, Cut, Copy, Paste, Delete, Select All, with ⌘Z/X/C/V/A) whose commands reach the program as Ctrl+key (`EditMenu` = `key`, the default) or as `WM_COPY`, `WM_PASTE`… (`message`); any other value turns it off. It shows only while the front window has no menus of its own in the menu bar (patch 0004), so there is never a second Edit menu. From CodeWeavers' open-source Wine (CodeWeavers bug 10912). |
| `0022-cw-cmdq-helpers.patch` | Quitting Steam, the Rockstar Games Launcher or the Epic Games Launcher with ⌘Q or the Dock also quits their helper processes in the same prefix (by AppUserModelID, or `EpicWebHelper.exe`). From CodeWeavers' open-source Wine (CodeWeavers bugs 22310, 23655, 24199). |

## Releases

Each release is named for its Wine Staging base plus a Ferry revision, e.g. `11.23-ferry1`. Pushing a tag like that builds the engine, runs `tests/smoke.sh`, `tests/laa.sh`, `tests/cw-fixes.sh`, `tests/conformance.sh`, `tests/msync.sh` and `tests/msync-leak.sh`, and publishes `ferry-wine-<tag>-macos-x64.tar.xz` as a **pre-release**. Ferry ignores pre-releases; a build becomes a normal release only after it passes the engine checklist on a Mac.

New Wine Staging releases are picked up automatically. Once a day `follow-staging.yml` looks at Gcenx's macports-wine; when its `wine-staging` is newer than `VERSION` (release candidates are skipped), it bumps `VERSION` and `MACPORTS_WINE_COMMIT`, checks that Wine Staging, `build/upstream-patches/` and `patches/series` still apply, and pushes the tag `<version>-ferry1`, which builds a pre-release like any other. If a patch no longer applies, or Gcenx's recipe changed its configure options or patch files (which `build/common.sh` and `build/upstream-patches/` copy by hand), it opens an issue instead and nothing is tagged.

The archive has the same layout as Gcenx's `wine-staging-*-macos-x64.tar.xz`:

```
Ferry Wine.app/Contents/Resources/wine/bin/{wine,wineserver,…}
Ferry Wine.app/Contents/Resources/wine/lib/   Wine, plus the libraries it needs (FreeType, GnuTLS, SDL2, MoltenVK, GStreamer.framework, …)
Ferry Wine.app/Contents/Resources/wine/share/ Wine's data, Wine Gecko and Wine Mono, and licences (share/doc)
```

It's self-contained: Wine finds its libraries through rpaths, with no `DYLD_*` variables.

To test an archive yourself: `tests/smoke.sh ferry-wine-<tag>-macos-x64.tar.xz vkcheck.exe` (vkcheck.exe: `tests/programs/vkcheck.c` built with `x86_64-w64-mingw32-gcc -O2`). It uses a throwaway Wine prefix and downloads Microsoft's Visual C++ redistributables.

## How it's built

The build is Gcenx's `wine-staging` MacPorts recipe: [macports-wine](https://github.com/Gcenx/macports-wine) `emulators/wine-devel`, subport `wine-staging`, default variant `+gstreamer`, at the commit pinned in `build/pins.env`. `build/build.sh` passes the same configure options in the same order, with the same environment (`MACOSX_DEPLOYMENT_TARGET=14.0`, `-O2` for both sides, Wine's own `install-sh`, GStreamer and FFmpeg flags from GStreamer.framework's `pkg-config`, and the Portfile's `config.status` fix-up). It then installs with `make install-lib`, as the Portfile does. So it behaves like the Wine Staging that Ferry already runs. The dependencies come from MacPorts and Gcenx's overlay (llvm-mingw, libinotify, GStreamer.framework), installed by `build/macports.sh`.

Where the build differs from the Portfile, and why:

| Portfile | Here | Why |
|---|---|---|
| `--prefix=/opt/local` (MacPorts adds it) | `--prefix=<work>/install` | Wine is installed into a staging folder, then packaged into the archive; Wine finds its files relative to `bin/wine`. |
| Include and library folders passed by MacPorts' compiler setup; `-L/opt/local/lib` removed from LDFLAGS | `CPPFLAGS=-I/opt/local/include`, `LDFLAGS=-L/opt/local/lib -Wl,-headerpad_max_install_names` | Outside a port build nothing else passes them. Wine uses CPPFLAGS/LDFLAGS only for the Mac side, so they don't reach the mingw (Windows) side, which is what the Portfile's removal avoids. |
| `-Wl,-rpath,/opt/local/lib` | No rpath at build time; `build/package.sh` sets `@loader_path` rpaths | The archive must find its bundled libraries without MacPorts on the Mac. |
| Install into `/opt/local`, plus `post-destroot` rpath and signing fixes for winegstreamer/winedmo | `build/package.sh` bundles the libraries, rewrites every rpath and signs ad hoc | Same purpose, for a self-contained archive. |

On top of Wine Staging it applies the patches in `build/upstream-patches/`, the only patch file the pinned recipe carries: `0001-win32u-Enable-host-Vulkan-portability-enumeration.diff`, from [`emulators/wine-devel/files/`](https://github.com/Gcenx/macports-wine/tree/4e1af8b6a3e574175bdd1a84bb5b9d491c28f591/emulators/wine-devel/files) at macports-wine commit `4e1af8b6a3e574175bdd1a84bb5b9d491c28f591`. It lets Vulkan (and so DXVK) find MoltenVK. Like MacPorts, the build applies it with `patch -p1`. Ferry's own fixes go in `patches/series` after it.

Everything in the archive runs on **macOS 14.0** or later (Ferry's minimum). MacPorts' ready-made packages for macOS 15 need 15.0, so `build/macports.sh` rebuilds the libraries Wine uses from source for 14.0, and `tests/smoke.sh` fails if any binary in the archive needs a newer macOS.

It runs on GitHub's **Intel macOS runner** (`macos-15-intel`). That runner is a virtual machine without a Metal GPU MoltenVK can use (only Apple's paravirtualized one), and Wine hangs at startup there once MoltenVK loads. So `tests/smoke.sh` and `tests/laa.sh` turn Vulkan off on such machines, and the Vulkan check shows up as a SKIP in the job log and summary. Patch 0003's Vulkan check runs on a real Mac. An Intel runner builds x86_64 natively and runs the smoke test natively too, while MacPorts installs ready-made x86_64 packages for the build tools. On an Apple-silicon runner the same build would need MacPorts forced to x86_64 (`build_arch x86_64`) and everything run through Rosetta. If GitHub retires its Intel runners, that's the fallback.

MacPorts and its dependencies are cached between runs, keyed on `build/pins.env`, `build/macports.sh` and `build/common.sh`. After changing any of them, run the workflow on main first (about 80 minutes), so tag runs find the cache.

## Credits

- [Wine](https://www.winehq.org), the Windows compatibility layer this is built on.
- [Wine Staging](https://gitlab.winehq.org/wine/wine-staging), the patch set on top of Wine.
- [Gcenx](https://github.com/Gcenx), whose MacPorts recipes and macOS builds this build is based on.
- [marzent's wine-msync](https://github.com/marzent/wine-msync), the MSync design behind patch 0005, and CodeWeavers' open-source Wine, whose port of it to Wine 11 patch 0005 is taken from (LGPL-2.1-or-later; see `docs/msync.md`).
- CodeWeavers' open-source Wine (26.3, LGPL-2.1-or-later), the source of patches 0007 to 0022; what it adds over upstream Wine and how each change was chosen is in `docs/codeweavers-changes-catalog.md`.
- [MetalSharp Wine](https://github.com/metalsharp/MetalSharp-Wine), whose Steam launcher rule (`dlls/kernelbase/launchers.c`, LGPL-2.1-or-later) is the approach behind patch 0002: Steam's browser process gets switches that keep CEF's drawing in one process. Patch 0002 is Ferry's own implementation of it.

## Building on a Mac

`build/local.sh` builds the same engine on a Mac (Apple silicon or Intel), so patches can be tried in minutes instead of waiting on CI. It uses the same pins, configure options, Gcenx patches and `patches/series` as CI (shared in `build/common.sh`), and builds x86_64 for macOS 14.0. Everything goes in `~/ferry-wine-build` (or `$FERRY_WINE_BUILD`): a MacPorts of its own, built from source without root (no password, nothing in `/opt/local`), Wine's source, the build, and the output. Homebrew is kept out of the build. It uses at most 4 build jobs (`JOBS`), and every step stops if free disk space falls below 8 GB.

```
build/local.sh deps            # once, about 2½ hours: MacPorts and the dependencies, from source
build/local.sh build           # once: fetch and patch Wine, configure, build, install (about 20 minutes)
build/local.sh rebuild         # after changing patches/series or a patch: rebuilds only what changed (seconds to minutes)
build/local.sh package         # ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz, laid out like CI's (about 6 minutes)
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/vkcheck.exe tests/programs/vkcheck.c
tests/smoke.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/vkcheck.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -Wl,-Xlink=-largeaddressaware:no -o /tmp/laa.exe tests/programs/laa.c
tests/laa.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/laa.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -mwindows -o /tmp/menutest.exe tests/programs/menutest.c
tests/menubar.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/menutest.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/cpucheck.exe tests/programs/cpucheck.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o /tmp/wow64switch.exe tests/programs/wow64switch.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/modecount.exe tests/programs/modecount.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/xprocwrite.exe tests/programs/xprocwrite.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o /tmp/glmap.exe tests/programs/glmap.c -lopengl32 -lgdi32
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/aclcheck.exe tests/programs/aclcheck.c -ladvapi32
tests/cw-fixes.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/cpucheck.exe /tmp/wow64switch.exe /tmp/modecount.exe /tmp/xprocwrite.exe /tmp/glmap.exe /tmp/aclcheck.exe [previous release's archive]
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/syncstress.exe tests/programs/syncstress.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -o /tmp/syncstress32.exe tests/programs/syncstress.c
tests/msync.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/syncstress.exe /tmp/syncstress32.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/leakcheck.exe tests/programs/leakcheck.c
tests/msync-leak.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/leakcheck.exe
build/local.sh conformance     # Wine's ntdll, kernel32 and user32 tests into ~/ferry-wine-build/out/conformance (about a minute)
tests/conformance.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz ~/ferry-wine-build/out/conformance
```

Wine's source folder is a git repository whose tag `base` is Wine + Wine Staging + Gcenx's patches. `rebuild` builds base + `patches/series` in a scratch index and checks it out, so only files whose contents change are rewritten. If a patch touches `configure.ac` or `server/protocol.def`, it reruns autoreconf/configure or `tools/make_requests`, as Wine Staging does (CI's `build/build.sh` always runs `tools/make_requests`, as patches carry only `protocol.def`). Nothing from the local build is published.

On Apple silicon, MacPorts itself is built universal and run through Rosetta with `build_arch x86_64` (Gcenx's setup, and the mode MacPorts supports for x86_64 builds there). So every dependency is built as on an Intel Mac: configure scripts that pick assembly by CPU, such as nettle's and GMP's, would otherwise choose arm64 code. Wine is built natively with `clang -arch x86_64 … --build=x86_64-apple-darwin`, which is what MacPorts does for this port there. Two local-only adjustments, both in `build/local.sh`:

- If the Command Line Tools are older than the macOS release (e.g. version 26 on macOS 27), MacPorts would refuse to build at all. In this private MacPorts that check is turned into a warning, but updating the Command Line Tools is better.
- Gcenx's `libinotify` port stops it using `fdclosedir` (macOS 26.4+, newer than the 14.0 target) only on macOS 26. The local copy of the overlay applies the same fix on later releases too.

## Third-party software in the archive

Besides Wine and Wine Staging, the archive bundles the libraries below. Each one's licence files, taken from its source, are in the archive under `Contents/Resources/wine/share/doc/third-party/`; that folder's `README.txt` lists the exact versions in each release. MacPorts libraries come from the MacPorts ports tree of the build, with MacPorts and the overlay pinned in `build/pins.env`. Their sources are the ports' distfiles, from the projects' sites or distfiles.macports.org.

| Library | Licence | Source |
|---|---|---|
| FreeType | FreeType licence or GPL-2 | MacPorts `freetype` |
| GnuTLS, with nettle, GMP, libtasn1, libidn2, libunistring, p11-kit | LGPL-2.1+ (GnuTLS, nettle, libtasn1, libidn2), LGPL-3+ (GMP, libunistring), p11-kit's permissive licence | MacPorts `gnutls`, `nettle`, `gmp`, `libtasn1`, `libidn2`, `libunistring`, `p11-kit` |
| libintl, libiconv | LGPL | MacPorts `gettext-runtime`, `libiconv` |
| zlib, bzip2, libpng, Brotli, Zstandard, libffi | zlib, BSD, zlib, MIT, BSD, MIT | MacPorts `zlib`, `bzip2`, `libpng`, `brotli`, `zstd`, `libffi` |
| SDL2 | zlib | MacPorts `libsdl2` |
| Vulkan loader | Apache-2.0 | MacPorts `vulkan-loader` |
| MoltenVK | Apache-2.0 | MacPorts `MoltenVK-latest` (Khronos' release build) |
| libpcap | BSD | MacPorts `libpcap` |
| libinotify-kqueue | MIT | Gcenx's overlay `libinotify` |
| GStreamer.framework (GStreamer, GLib, FFmpeg's libav*, plugins) | LGPL-2.1+ for GStreamer; the bundled plugins and libraries keep their own licences (LGPL, MIT, BSD, GPL for some plugins) | [Sikarugir-App/gstreamer](https://github.com/Sikarugir-App/gstreamer) at the framework's version tag, via Gcenx's overlay `gstreamer.framework` |
| Wine Mono | Mixed by component (MIT, LGPL, GPL with exceptions, MS-PL, zlib) | [dl.winehq.org/wine/wine-mono](https://dl.winehq.org/wine/wine-mono/) |
| Wine Gecko | MPL-2.0 and others | [dl.winehq.org/wine/wine-gecko](https://dl.winehq.org/wine/wine-gecko/) |

## Licence

This repository's scripts and patches, like Wine itself, are licensed under the GNU Lesser General Public License, version 2.1 or later: see `COPYING.LIB`. The engine archive is Wine under that licence, plus the third-party software listed above under its own licences.
