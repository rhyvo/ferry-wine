# Ferry's Wine Engine

The Wine build that Ferry, a Mac app for Windows games, uses as its own engine: [Wine Staging](https://gitlab.winehq.org/wine/wine-staging) plus Ferry's patches, built for macOS x86_64. It runs directly on Intel Macs and through Rosetta on Apple silicon, with both 32- and 64-bit Windows programs (Wine's WoW64 mode).

## What's here

| Path | What it is |
|---|---|
| `VERSION` | The Wine Staging version the engine builds on. |
| `patches/series` | Ferry's patches, one file name per line, applied in order after Wine Staging. Each patch lives in `patches/`. |
| `build/build.sh` | Fetches Wine and Wine Staging at `VERSION`, applies Staging and `patches/series`, then configures, builds and installs. |
| `build/package.sh` | Packages the build as `ferry-wine-<tag>-macos-x64.tar.xz`. |
| `tests/smoke.sh` | Smoke test for a built archive. `tests/lib.sh` holds the helpers every engine test uses. |
| `.github/workflows/build.yml` | Builds, tests and publishes each release. |

## Releases

Each release is named for its Wine Staging base plus a Ferry revision, e.g. `11.23-ferry1`. Pushing a tag like that builds the engine, runs `tests/smoke.sh`, and publishes `ferry-wine-<tag>-macos-x64.tar.xz` as a **pre-release**. Ferry ignores pre-releases; a build becomes a normal release only after it passes the engine checklist on a Mac.

The archive has the same layout as Gcenx's `wine-staging-*-macos-x64.tar.xz`:

```
Ferry Wine.app/Contents/Resources/wine/bin/{wine,wineserver,…}
Ferry Wine.app/Contents/Resources/wine/lib/   Wine, plus the libraries it needs (FreeType, GnuTLS, SDL2, MoltenVK, GStreamer.framework, …)
Ferry Wine.app/Contents/Resources/wine/share/ Wine's data, Wine Gecko and Wine Mono
```

It's self-contained: Wine finds its libraries through rpaths, with no `DYLD_*` variables.

To test an archive yourself: `tests/smoke.sh ferry-wine-<tag>-macos-x64.tar.xz`. It uses a throwaway Wine prefix and downloads Microsoft's Visual C++ redistributables.

## How it's built

The build follows Gcenx's `wine-staging` MacPorts recipe ([macports-wine](https://github.com/Gcenx/macports-wine), `emulators/wine-devel`) with the configure options of his [macOS Wine builds](https://github.com/Gcenx/macOS_Wine_builds), so it behaves like the Wine Staging that Ferry already runs. The dependencies come from MacPorts and Gcenx's overlay (llvm-mingw, libinotify, GStreamer.framework).

It runs on GitHub's **Intel macOS runner** (`macos-15-intel`). An Intel runner builds x86_64 natively and runs the smoke test natively too, while MacPorts installs ready-made x86_64 packages. On an Apple-silicon runner the same build would need MacPorts forced to x86_64 (`build_arch x86_64`) and everything run through Rosetta. If GitHub retires its Intel runners, that's the fallback.

## Credits

- [Wine](https://www.winehq.org), the Windows compatibility layer this is built on.
- [Wine Staging](https://gitlab.winehq.org/wine/wine-staging), the patch set on top of Wine.
- [Gcenx](https://github.com/Gcenx), whose MacPorts recipes and macOS builds this build is based on.

## Licence

Wine is licensed under the GNU Lesser General Public License, version 2.1 or later. This repository and the engine keep that licence: see `COPYING.LIB`.
