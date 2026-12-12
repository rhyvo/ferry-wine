# Building

[← Back to the README](../README.md)

## What's here

| Path | What it is |
|---|---|
| `VERSION` | The Wine Staging version the engine builds on. |
| `build/upstream-patches/` | The macOS fixes Gcenx's `wine-staging` recipe applies on top of Wine Staging. They are part of the base build, not Ferry's own fixes. |
| `patches/series` | Ferry's patches, one file name per line, applied in order after Wine Staging. Each patch lives in `patches/`. |
| `build/pins.env` | The MacPorts release and Gcenx's macports-wine commit the build uses. Bumped deliberately, in their own commit. |
| `build/common.sh` | The steps CI and the local build share: dependency list, fetching and patching Wine, the build environment and configure options. |
| `build/local.sh` | Builds the engine on a Mac, for trying patches (see [Building on a Mac](#building-on-a-mac)). |
| `build/macports.sh` | Installs MacPorts, Gcenx's overlay and the build's dependencies (CI). |
| `build/build.sh` | Fetches Wine and Wine Staging at `VERSION`, applies Staging and `patches/series`, then configures, builds and installs. |
| `build/package.sh` | Packages the build as `ferry-wine-<tag>-macos-x64.tar.xz`, with the notifier app built from `notifier/notifier.m` (Mac notifications, [notifications.md](notifications.md)). |
| `.github/workflows/build.yml` | Builds, tests and publishes each release. |
| `.github/workflows/follow-staging.yml` | Daily check for a new Wine Staging in Gcenx's recipe: bumps `VERSION` and the pin, checks the patches still apply and tags the new release (see [Releases](#releases)). |
| `docs/` | Notes behind the patches, such as [steam-window-findings.md](steam-window-findings.md) and [launcher-findings.md](launcher-findings.md) (patch 0002). |

The tests are in [Testing](testing.md); the patches in [Ferry's patches](patches.md).

## Releases

Each release is named for its Wine Staging base plus a Ferry revision, e.g. `11.23-ferry1`. Pushing a tag like that builds the engine, runs `tests/smoke.sh`, `tests/laa.sh`, `tests/cw-fixes.sh`, `tests/conformance.sh`, `tests/msync.sh` and `tests/msync-leak.sh`, and publishes `ferry-wine-<tag>-macos-x64.tar.xz` as a **pre-release**. Ferry ignores pre-releases; a build becomes a normal release only after it passes the engine checklist on a Mac.

New Wine Staging releases are picked up automatically. Once a day `follow-staging.yml` looks at Gcenx's macports-wine; when its `wine-staging` is newer than `VERSION` (release candidates are skipped), it bumps `VERSION` and `MACPORTS_WINE_COMMIT`, checks that Wine Staging, `build/upstream-patches/` and `patches/series` still apply, and pushes the tag `<version>-ferry1`, which builds a pre-release like any other. If a patch no longer applies, or Gcenx's recipe changed its configure options or patch files (which `build/common.sh` and `build/upstream-patches/` copy by hand), it opens an issue instead and nothing is tagged.

The archive has the same layout as Gcenx's `wine-staging-*-macos-x64.tar.xz`:

```
Ferry Wine.app/Contents/Resources/wine/bin/{wine,wineserver,…}
Ferry Wine.app/Contents/Resources/wine/lib/   Wine, plus the libraries it needs (FreeType, GnuTLS, SDL2, MoltenVK, GStreamer.framework, …)
Ferry Wine.app/Contents/Resources/wine/share/ Wine's data, Wine Gecko and Wine Mono, and licences (share/doc)
Ferry Wine.app/Contents/Helpers/Ferry Notifications.app  the notifier app, which posts Mac notifications for Wine (patch 0023)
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
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o /tmp/quittest.exe tests/programs/quittest.c -lcomdlg32
tests/quit.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/quittest.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o /tmp/fstest.exe tests/programs/fstest.c -lgdi32
tests/fullscreen.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/fstest.exe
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
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -o /tmp/proclist.exe tests/programs/proclist.c -lntdll
tests/launchers.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/proclist.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -mwindows -o /tmp/balloontest.exe tests/programs/balloontest.c
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -mwindows -o /tmp/balloontest32.exe tests/programs/balloontest.c
tests/notify.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/balloontest.exe /tmp/balloontest32.exe
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/x86_64-w64-mingw32-gcc -O2 -municode -mwindows -o /tmp/filedlgtest.exe tests/programs/filedlgtest.c -lcomdlg32 -lole32 -lshell32 -luuid
~/ferry-wine-build/macports/libexec/llvm-mingw/bin/i686-w64-mingw32-gcc -O2 -municode -mwindows -o /tmp/filedlgtest32.exe tests/programs/filedlgtest.c -lcomdlg32 -lole32 -lshell32 -luuid
tests/panels.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz /tmp/filedlgtest.exe /tmp/filedlgtest32.exe
build/local.sh conformance     # Wine's ntdll, kernel32 and user32 tests into ~/ferry-wine-build/out/conformance (about a minute)
tests/conformance.sh ~/ferry-wine-build/out/ferry-wine-local-macos-x64.tar.xz ~/ferry-wine-build/out/conformance
```

Wine's source folder is a git repository whose tag `base` is Wine + Wine Staging + Gcenx's patches. `rebuild` builds base + `patches/series` in a scratch index and checks it out, so only files whose contents change are rewritten. If a patch touches `configure.ac` or `server/protocol.def`, it reruns autoreconf/configure or `tools/make_requests`, as Wine Staging does (CI's `build/build.sh` always runs `tools/make_requests`, as patches carry only `protocol.def`). Nothing from the local build is published.

On Apple silicon, MacPorts itself is built universal and run through Rosetta with `build_arch x86_64` (Gcenx's setup, and the mode MacPorts supports for x86_64 builds there). So every dependency is built as on an Intel Mac: configure scripts that pick assembly by CPU, such as nettle's and GMP's, would otherwise choose arm64 code. Wine is built natively with `clang -arch x86_64 … --build=x86_64-apple-darwin`, which is what MacPorts does for this port there. Two local-only adjustments, both in `build/local.sh`:

- If the Command Line Tools are older than the macOS release (e.g. version 26 on macOS 27), MacPorts would refuse to build at all. In this private MacPorts that check is turned into a warning, but updating the Command Line Tools is better.
- Gcenx's `libinotify` port stops it using `fdclosedir` (macOS 26.4+, newer than the 14.0 target) only on macOS 26. The local copy of the overlay applies the same fix on later releases too.
