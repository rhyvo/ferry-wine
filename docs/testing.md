# Testing

[← Back to the README](../README.md)

Every release runs `tests/smoke.sh`, `tests/laa.sh`, `tests/cw-fixes.sh`, `tests/conformance.sh`, `tests/msync.sh` and `tests/msync-leak.sh` in CI. The manual tests need a Mac with a display. How to build each test program and run each test on a local build is in [Building on a Mac](building.md#building-on-a-mac).

| Path | What it is |
|---|---|
| `tests/smoke.sh` | Smoke test for a built archive, including that Vulkan finds a device through the engine's own MoltenVK (`tests/programs/vkcheck.c`). `tests/lib.sh` holds the helpers every engine test uses. |
| `tests/laa.sh` | Tests `WINE_LARGE_ADDRESS_AWARE=1` (patch 0001), which lets a 32-bit program use up to 4 GB, with `tests/programs/laa.c`; also patch 0012's per-program `LargeAddressAware` key and `GlobalMemoryStatus`. |
| `tests/cw-fixes.sh` | Tests the fixes from CodeWeavers' open-source Wine that a program can show: XGETBV, MXCSR and debug registers (patch 0007, `tests/programs/cpucheck.c`), 10,000 suspensions of threads switching between 32- and 64-bit code, and flat 32-bit and 16-bit LDT entries (patches 0008 and 0018, `tests/programs/wow64switch.c`), a 32-bit program's GL buffer map (patch 0009, `tests/programs/glmap.c`), code changed by another process (patch 0014, `tests/programs/xprocwrite.c`), the security info the Epic Games Launcher gets (patch 0015, `tests/programs/aclcheck.c`), `WINENCPU` and `WINE_HEAP_ZERO_MEMORY` (patch 0019) and, given a baseline engine, more display modes on Apple silicon when the display has modes macOS doesn't mark safe (patch 0010, `tests/programs/modecount.c` and `tests/displaymodes.swift`). |
| `tests/steam-window.sh` | Manual test, needs a display: installs Steam in a throwaway prefix, starts it with Ferry's arguments and checks that the "Sign in to Steam" window shows content (patch 0002), measured by `tests/wincheck.swift`. `tests/programs/proclist.c` and `winlist.c` can record every process's full command line and the window list while it runs. |
| `tests/msync.sh` | Stress test of MSync (patch 0005): `tests/programs/syncstress.c` for 120 s in 32- and 64-bit processes with `WINEMSYNC=1`, every result checked against Windows' rules. |
| `tests/msync-leak.sh` | Leak check of MSync: helper processes (`tests/programs/leakcheck.c`) start, use objects and exit beside a long-running one; wineserver's object count and memory must not grow with their number. |
| `tests/msync-soak.sh` | Long MSync run, by hand or with the build workflow's "soak" option: kernel32's sync test 25 times per arch, then a 30-minute `tests/msync.sh` at 16 threads x 8 processes. |
| `tests/conformance.sh` | Wine's own sync and message-wait conformance tests, 64- and 32-bit, with `WINEMSYNC` unset and set: the results must match. `build/conformance-tests.sh` builds them from the same Wine tree. |
| `tests/menubar.sh` | Manual test, needs a display and Accessibility permission for the shell: runs `tests/programs/menutest.c` (32-bit) in a throwaway prefix and checks its menus in the Mac menu bar (patch 0004) through `tests/menubar.swift`, and that the Mac Edit menu (patch 0021) shows only while the program's menus don't. |
