# Steam's black window: findings

Task 3 of the engine plan. This is the plan for Task 4, which ports the fix and tests Steam's sign-in window for real.

Sources read (nothing was built or run):

- **CodeWeavers' open-source Wine (CrossOver 26.3 source)**: `crossover-sources-26.3.0.tar.gz` from CodeWeavers' public source directory. Its Wine tree reports **Wine 11.0** (`VERSION`): Wine 11.0 plus CodeWeavers' changes. Below it is called "the 26.3 source".
- **Upstream Wine 11.0** (tag `wine-11.0`), used to separate CodeWeavers' own changes from upstream code.
- **Our base**: Wine 11.23 + Staging, `git show base:<path>` in `~/ferry-wine-build/wine`, checked against upstream `wine-11.23`.
- **MetalSharp Wine**:
  - the installed x86_64 bundle, `~/Library/Application Support/Ferry/Runtimes/x64/MetalSharp-Wine-x86_64.app` (read with `strings` only);
  - its published source, github.com/metalsharp/MetalSharp-Wine: the Wine tree on branch `source/wine-x86_64`, and the patch series `patches/wine-x86_64/` on branch `main`.
- **Earlier Steam tests on this Mac**: `~/Claude/ferry-steam-intel-test/results.txt` (2026-12-03/04).
- **Chromium** (`main`), to see how CEF puts pixels on a window. Steam's CEF is older than `main`, but the paths below have existed for years.

## Summary

1. **Why it's black (high confidence, from source).**
   - Ferry starts Steam with `-cef-disable-gpu -cef-disable-gpu-compositing`, so CEF composites in software.
   - Chromium's display compositor still runs in a separate *GPU process*. Unless the window is marked translucent, that process draws each frame with `GetDC(hwnd)` + `BitBlt` onto a window owned by the *browser* process (Chromium `SoftwareOutputDeviceWinDirect::EndPaintDelegated`).
   - In Wine, `update_visible_region()` (`dlls/win32u/dce.c` ~874–903 in 11.23) looks up the top-level window's surface. For a window of another process (`WND_OTHER_PROCESS`), it finds none and calls `user_driver->pGetDC`.
   - winemac has no `pGetDC`, so the frame goes nowhere.
   - winex11 has one (`X11DRV_GetDC`, which points the DC at the X window, an object any process can draw to). That would explain why this path can work on Linux. I didn't test Linux, so take that as a reading of the code, not a fact.
   - MetalSharp's authors reached the same conclusion independently: "the separate GPU process can't draw into the browser's windows here, which stay blank" (their commit 89e8f210ca).
2. **MetalSharp Wine draws Steam with the same Ferry flags** (run 11: dark 0%, 103 colours). Its x86_64 Wine has a Steam-specific rule in `kernelbase` `CreateProcessInternalW`. For `steamwebhelper.exe` under `\Steam\bin\cef\`, browser process only (no `--type=`), it appends **`--disable-gpu --disable-gpu-compositing --single-process --no-sandbox`**. The commit that added `--single-process` is titled "show Steam CEF login with single-process webhelper". With `--single-process`, browser, renderer and compositor are one process, so the cross-process GetDC problem above never arises.
3. **Ferry's own earlier tries of these flags (runs 20–23) stayed black, but very likely never ran.**
   - They put the flags in a replacement `steamwebhelper.exe` (a "shim") with `--in-process-gpu` or `--disable-gpu --single-process`.
   - After every run, `steamwebhelper.exe` was 7,515,288 bytes. That's the size class of the real helper; a launcher wrapper like MetalSharp's is 17,408 bytes. The likeliest reading is that Steam restored its own file before starting it.
   - Nobody recorded the helper's command line, so this is unproven. Step 0 below settles it.
   - An injection inside Wine's `CreateProcess` doesn't have this weakness. It changes whatever exe Steam starts, so Steam restoring the file can't undo it.
4. **CodeWeavers' 26.3 source doesn't contain the fix.** Its only cross-process display change, 23950, covers child windows whose parent is in another process, not the GetDC path. Nothing in its Wine tree mentions `steamwebhelper` or CEF.
   - MetalSharp ported 23950 (their patch 0021, 2026-11-01) and reverted it five days later (0035). They later replaced it with a Mac-native remote-layer path for cross-process children (0061).
5. **Upstream 11.23** shows another process's Metal/Vulkan rendering in *top-level* windows via `CALayerHost` (since Wine 11.11). It stops at `FIXME("Cross-process child window Metal swapchains are not implemented")` (`dlls/winemac.drv/window.c` ~1194). That path only matters with CEF's GPU on.

**Ranked plan for Task 4** (after Step 0):

| Rank | Change | Where from | Size | Likelihood it shows the sign-in window |
|---|---|---|---|---|
| 1 | Steam launcher rule in `kernelbase`: steamwebhelper's browser process gets `--disable-gpu --disable-gpu-compositing --single-process --no-sandbox` | Ported from MetalSharp Wine's `dlls/kernelbase/launchers.c` (LGPL-2.1-or-later) | ~100 lines, `kernelbase/process.c` (+ a small new `launchers.c` if kept separate) | **About 70%** |
| 2 | Same rule, `--in-process-gpu` variant (keeps `--disable-gpu --disable-gpu-compositing`), picked by an env switch for A/B | Same patch | +5 lines | **About 45%** on its own; MetalSharp uses it for Battle.net, EA, Rockstar and Ubisoft but chose `--single-process` for Steam |
| 3 | Cross-process child windows draw through a remote `CALayer` (win32u gives the child its own surface; winemac exports it with `CAContext`; the top-level's process hosts it with `CALayerHost`) | MetalSharp Wine patch 0061 (LGPL-2.1-or-later, Wine change) | ~350 lines, 7 files | **Low for Steam** (single-process Steam has no cross-process windows); needed only if Step 0 shows one |
| 4 | Our own cross-process GDI surface for `GetDC` on another process's window | Our own, reusing 23950's receiving half | ~250–350 lines, 6 files + server | Fallback only, if Steam must stay multi-process |
| 5 | 23950 as-is | CodeWeavers' open-source Wine (CrossOver 26.3 source), LGPL | ~260 lines, 6 files + server | **Very low**; MetalSharp ported and reverted it |
| 6 | Cross-process child Metal swapchains | Our own | ~150–250 lines, winemac | GPU path only; not with Ferry's flags |

**Confidence overall: moderate-to-good.**
- The Wine side is certain from source.
- MetalSharp is the strongest lead. It's the only Mac Wine seen drawing Steam on this Mac with Ferry's flags, its Steam-specific change is small and readable, and its own history says that change is what made the login show.
- What keeps Candidate 1 at about 70%:
  1. **The working build isn't on disk any more.** Run 11 used a build labelled "Wine 11.17". The installed bundle was replaced on 2026-12-04 17:10 with MetalSharp Wine 12.0 (Wine 11.22). Ferry installs MetalSharp's newest release, so on 2026-12-03 that was most likely v11.12 (2026-12-01). The Steam rule went in on 2026-11-12/13, so every release from v6.5/v7.0 (2026-11-13/15) on has it. Task 4 must still confirm the rule fires (Step 0a).
  2. **MetalSharp differs from our base in other ways too** (msync, Proton-style per-game rules, its own winemac patches). One of those might matter as well.
  3. **`--single-process` isn't a supported Chromium mode.** MetalSharp ships it for Steam, but it may hang or crash some Steam pages.

## Earlier runs (results.txt), in short

| Run | Engine | Extra | Result |
|---|---|---|---|
| 01–06 | Wine Staging | Ferry flags; also `-cef-disable-occlusion`, `-cef-force-opaque-backgrounds`, `-cef-disable-browser-underlays`, no flags | dark 100%, 1 colour |
| 11 | MetalSharp x86_64 ("Wine 11.17") | Ferry flags | **dark 0%, 103 colours** |
| 20, 23 | Staging + shim | `FERRY_WEBHELPER_FLAGS=--in-process-gpu` (23 adds `-noverifyfiles`) | dark 100%; helper 7,515,288 bytes after the run |
| 21, 22 | Staging + shim | `--disable-gpu --single-process` (22 adds `-noverifyfiles`) | dark 100%; helper 7,515,288 bytes after the run |
| 24 | Staging + padded shim | `--disable-gpu --single-process` | no sign-in window at all (inconclusive) |
| 25 | Staging, virtual desktop | Ferry flags | dark 100% |

In every run the "Sign in to Steam" window is a 700×440 on-screen Mac window, i.e. a top-level Wine window with its own Cocoa window. MetalSharp's layout is the same. Only the content differs.

## Task 4, Step 0: confirm before patching (no engine change)

The goal is to see the real `steamwebhelper` command lines and window layout under both engines.

**Full command lines.**
- Wine's `TRACE( "app %s cmdline %s" )` in `CreateProcessInternalW` (11.23 `dlls/kernelbase/process.c:544`) can't be used. `debugstr_w` cuts its output at ~290 characters (`include/wine/debug.h`, `char buffer[300]`), and Steam's browser-process command line is longer.
- These **don't work on Wine 11.23**, checked in `~/ferry-wine-build/wine`:
  - `wmic process get processid,commandline`: `get_cmdline()` (`dlls/wbemprox/builtin.c:3778–3782`) returns the command line only for the calling process. For any other it returns NULL (`/* FIXME handle different process case */`).
  - `NtQueryInformationProcess(ProcessCommandLineInformation)`: there's no case for that class in the switch (`dlls/ntdll/unix/process.c`, from line 1088). It falls to `default:` and fails with `STATUS_INVALID_INFO_CLASS`.
  - Candidate 1's own log needs the patch, so it can't serve Steps 0b/0c on the unpatched build. It's still useful after the patch.
- **Use a test program that reads each process's command line from that process's own memory: `tests/programs/proclist.c`** (~90 lines).
  - **Build:** 64-bit with Wine's mingw, the same way Task 2 builds `laa.c` (`x86_64-w64-mingw32-gcc -O2`, from `<prefix>/libexec/llvm-mingw/bin`). It has to be 64-bit to read the 64-bit `steamwebhelper.exe`: its PEB and `RTL_USER_PROCESS_PARAMETERS` use 64-bit pointers. Confirm the helper is 64-bit with `file` on the installed exe.
  - **For each process** from `CreateToolhelp32Snapshot( TH32CS_SNAPPROCESS, 0 )` / `Process32FirstW`/`Process32NextW`:
    1. `OpenProcess( PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid )`.
    2. `NtQueryInformationProcess( h, ProcessBasicInformation, &pbi, sizeof(pbi), NULL )` → `pbi.PebBaseAddress`. Implemented in 11.23 (`process.c:1116`; the address comes from the server's `get_process_info` reply).
    3. `ReadProcessMemory` (→ `NtReadVirtualMemory`, `dlls/ntdll/unix/virtual.c:6716`) of the `PEB` at that address → `peb.ProcessParameters`.
    4. `ReadProcessMemory` of the `RTL_USER_PROCESS_PARAMETERS` at that address → `params.CommandLine.Length` and `.Buffer`.
    5. If the parameters' `Flags` lack `PROCESS_PARAMS_FLAG_NORMALIZED`, `Buffer` is an offset: add the params address to it. mingw's `winternl.h` has neither: define the constant as `0x1` (Wine's value) and read `Flags` as `*(ULONG *)(params.Reserved1 + 8)` (after `MaximumLength` and `Length`). Wine normally stores them normalized (`dlls/ntdll/env.c:577`), so this is a safety check.
    6. `ReadProcessMemory` of `Length` bytes from `Buffer` (cap at 64 KB). Print `pid`, `szExeFile` and the whole command line on one line.
  - **Errors:** print what failed (`OpenProcess`/read error code) and go on. A 32-bit process may not read through the 64-bit layout; that's fine, since only steamwebhelper matters here.
  - Use the structures from `winternl.h` (`PEB`, `RTL_USER_PROCESS_PARAMETERS`, `PROCESS_BASIC_INFORMATION`), not hand-written offsets.
  - **How to run it:** with the same `WINEPREFIX` and engine while the black (or drawn) sign-in window is up, so it joins the same wineserver, and redirect its output to a file.
- The output must show the browser `steamwebhelper.exe` line (no `--type=`) in full. That's the check that settles runs 20–23.

**Window layout.** `tests/programs/winlist.c` (~60 lines) walks `EnumWindows` + `EnumChildWindows`. For each window it prints: `hwnd`, class, title, owner pid, parent, `WS_CHILD`, `WS_EX_LAYERED`, and `GetPropW(hwnd, L"Chromium.WindowTranslucent")`.

**Step 0a: MetalSharp (the working engine).**
- Use the copy already installed: `~/Library/Application Support/Ferry/Runtimes/x64/MetalSharp-Wine-x86_64.app` (MetalSharp Wine 12.0, which has the Steam rule).
  - Ruling R14: use it read-only, with a throwaway `WINEPREFIX`. Never modify anything under `~/Library/Application Support/Ferry`.
  - Reinstalling, or downloading an older MetalSharp (e.g. v11.12 to match run 11), needs the author's OK.
- Run the recipe with `WINEDEBUG=warn+process` and grep the log for `appending launcher CEF arguments`. MetalSharp logs its rule with `WARN` on channel `process`; the appended string is short, so truncation doesn't matter.
- Record the full steamwebhelper command lines (`proclist.exe` run with MetalSharp's `wine` and the same prefix), the window list, and whether the window draws.
- Expected: the rule fires, the browser command line ends with `--single-process --no-sandbox`, there's no `--type=gpu-process` child, and the window draws.
- If the rule *doesn't* fire and Steam still draws, the flags aren't MetalSharp's mechanism. Then Candidate 3 (remote-child layers) moves up, and the window list will show why.

**Step 0b: our Task 2 build.** Same captures. Expected: no `--single-process`/`--in-process-gpu` on the browser line, a `--type=gpu-process` child, and a black window.

**Step 0c: cheap A/B on our build, no patch.** Add `-cef-single-process` and, separately, `-cef-in-process-gpu` to Steam's arguments. Use the full command lines to see whether Steam passes them to CEF; I haven't verified that Steam knows these flags. If one passes through and draws, it confirms the mechanism before any engine change. The engine patch is still the fix, because it doesn't depend on how Steam is launched.

Also confirm the prefix reports Windows 10. On Windows 11 22H2+, Chromium's software output switches to a DXGI composition swap chain on a GPU-process child window (`SoftwareOutputDeviceWinSwapChain`, feature `RemoveRedirectionBitmap`). That needs DirectComposition, which Wine lacks.

## Candidate 1 (recommended): the Steam launcher rule

**From:** MetalSharp Wine, `dlls/kernelbase/launchers.c` on branch `source/wine-x86_64`.
- The file's header is LGPL-2.1-or-later, "for MetalSharp", from WineForge (whose launcher policy MetalSharp's x86_64 Wine carries). MetalSharp's `docs/LICENSES.md` states that its Wine changes are LGPL-2.1-or-later; only its own scripts and docs are AGPL-3.0.
- **Porting (ruling R13): write our own short implementation of the same flag rule; don't copy `launchers.c`.**
  - Credit MetalSharp for the approach in the patch's comment and header, and in the README, e.g. "approach from MetalSharp Wine's Steam launcher rule (LGPL-2.1-or-later)".
  - If any code is copied after all, the copied file keeps its LGPL copyright header unchanged.
- Don't copy `share/metalsharp/steam/steamwebhelper-wrapper.c`. It's an on-disk wrapper (the shim approach, which Steam undoes) and has no licence header.

**Relevant history** (`source/wine-x86_64`, `dlls/kernelbase/launchers.c`):
- **Steam's original entry** (`launcher-compat/steam-cef-swiftshader-v1`): already there when `89e8f210ca` landed, and still at head.
  - For a steamwebhelper command line *without* `--disable-gpu` (and not `--type=crashpad-handler`), it appends `--no-sandbox --in-process-gpu --disable-gpu --disable-d3d11 --enable-unsafe-swiftshader --use-gl=angle --use-angle=swiftshader`.
  - A command line *with* `--disable-gpu`, which is Ferry's case, got nothing.
- `89e8f210ca` (authored 2026-10-23, committed 2026-11-07): any other CEF/Chrome/Edge browser process gets `--in-process-gpu`. Launcher-specific rules take precedence, so Steam with Ferry's flags still got nothing.
- 2026-11-12 `4dea4fc8f6` "show Steam CEF login with single-process webhelper": if the browser command line has `--disable-gpu` and no `--type=` or `--single-process`, append `--single-process`. That's the change made specifically for the `--disable-gpu` (Ferry) case. MetalSharp's existing `--in-process-gpu` recipe was kept for the case without `--disable-gpu`, and `--single-process` was added for this one. This supports ranking `--single-process` first.
- 2026-11-13 `68850f5bda` "force software rendering for Steam CEF": always append `--disable-gpu --disable-gpu-compositing --single-process --no-sandbox` to the browser process. If `--single-process` is already there, append the rest unless all are present. Switches are matched as whole tokens (`command_line_has_switch_ci`, quote-aware).

**What to write (Ferry's version, our base 11.23):**
- **Where:** `dlls/kernelbase/process.c`, `CreateProcessInternalW()`. Hook in right after `app_name`/`tidy_cmdline` are worked out and before `create_process_params()`, as MetalSharp does (their `process.c` ~651).
- **Match**, all of these:
  - the image name is `steamwebhelper.exe`;
  - `app_name` *or* the command line contains `\Steam\bin\cef\` (or `/Steam/bin/cef/`), case-insensitive;
  - the command line has no `--type=`. That skips renderer, GPU, utility and `--type=crashpad-handler` children, which take their settings from the browser.
- **Append:** ` --disable-gpu --disable-gpu-compositing --single-process --no-sandbox`. Don't append a switch the line already has as a whole token: check `--single-process` first (no double-append), then each of the others. Use a quote-aware token match like MetalSharp's `command_line_has_switch_ci`, not a substring match.
- **A/B switch:** environment variable `FERRY_STEAM_CEF`, read in the process that calls `CreateProcess` (steam.exe inherits Ferry's environment):
  - unset or `single`: the default above;
  - `inprocess`: ` --disable-gpu --disable-gpu-compositing --in-process-gpu --no-sandbox` (Candidate 2);
  - `off`: no change.
- **Log:** `WARN` on channel `process` with the rule chosen. Then print the *whole* resulting command line in chunks (loop `debugstr_wn( p, 200 )` over the string), so the log alone proves what CEF received.
- **Allocation:** like MetalSharp's `append_process_args`, allocate the new command line and free the old one only if it wasn't the caller's `cmd_line`.
- Optional: MetalSharp also patches `ntdll/unix/env.c` `build_initial_params()` for a browser started *directly* (not through `CreateProcess`). Steam starts its helper with `CreateProcess`, so skip that unless Step 0 shows otherwise.

**Size and dependencies:** about 100 lines (token matcher ~30, rule ~40, append and log ~30), one or two files. No dependency on any other candidate.

**Why it should work on our base.** With `--single-process` there's no GPU process and no renderer process. All drawing to Steam's windows happens in the process that owns them. 11.23 already handles that: `update_visible_region()` finds the top-level's `win->surface`, and winemac shows it. MetalSharp (Wine 11.22-based) does the same with the same Ferry flags and draws.

**Risks.**
- `--single-process` is unsupported in Chromium: possible hangs or crashes on some Steam pages, and one crash takes the whole UI down. That's why Candidate 2 is wired in as an A/B switch.
- `--no-sandbox` is what Ferry already asks for (`-no-cef-sandbox`).

## Candidate 2: the `--in-process-gpu` variant

The same patch with `FERRY_STEAM_CEF=inprocess`. Only the compositor moves into the browser process; renderers stay separate, which is more stable than single-process. They send frames to the compositor through shared memory, not through windows, so they don't hit the GetDC problem.
- MetalSharp gives exactly this pair (`--in-process-gpu --disable-gpu-compositing`) to Battle.net, whose login and main windows "stayed black" without it, and `--in-process-gpu` to EA, Rockstar and Ubisoft.
- For Steam it chose `--single-process` for Ferry's case. Its history does show `--in-process-gpu` for Steam: the original `steam-cef-swiftshader-v1` entry appends it (with SwiftShader switches) to command lines *without* `--disable-gpu`. For command lines *with* `--disable-gpu`, which is Ferry's case, the history doesn't show `--in-process-gpu` being tried.

Try it in Task 4 as the second run. If both variants draw, prefer this one for stability.

## Candidate 3: MetalSharp's remote-child layers (patch 0061)

Use this only if Step 0 shows a window whose owner pid differs from its parent's pid, or if Step 0a shows MetalSharp draws without its Steam rule firing.

**From:** MetalSharp Wine, branch `main`, `patches/wine-x86_64/0061-win32u-winemac.drv-a-child-window-in-another-process.patch` (commit `8ffe13ea24`, 2026-11-14). It's a Wine change, LGPL-2.1-or-later. Written for Edge WebView2, whose browser draws into a child of its host's window from its own process.

**What it does:**
- win32u gives a child window whose parent belongs to another process its own window surface, as a top-level window gets.
- winemac flushes that surface into a `CALayer` exported through a remote `CAContext`, and tells the top-level window about every move, resize, show and hide (`WM_MACDRV_UPDATE_REMOTE_CHILD`).
- The top-level's process hosts it with a `CALayerHost` at the child's place (`-[WineContentView setRemoteChildHost:frame:visible:]`, `WineRemoteChild`). The cursor is forwarded too.

**Files:** `win32u/window.c` +20, `winemac.drv/cocoa_window.m` +123, `macdrv.h` +11, `macdrv_cocoa.h` +7, `mouse.c` +55, `surface.c` +49, `window.c` +85.

It builds on the same upstream `CAContext`/`CALayerHost` code our 11.23 base already has, so it should port with small changes. It's the Mac-native successor to 23950, and it doesn't need 23950's server change.

It covers GDI-painted cross-process *children*. It doesn't cover `GetDC` on another process's *top-level* window (Candidate 4), and it doesn't cover Metal swapchains on such children (the FIXME stays).

## Candidate 4: our own cross-process GDI surface

Only if Steam has to stay multi-process (both variants of Candidate 1 crash or misbehave).

When `update_visible_region()` finds `top_win` is `WND_OTHER_PROCESS` and the driver has no `pGetDC`:
- give the DC a shared-section "remote surface";
- on flush or `release_dc()`, send `WM_WINE_FLUSHSHMSURFACE` to the owner thread;
- the owner maps the section and blits into its own surface. That's 23950's `process_surface_message()`, plus its message plumbing and server change.

About 250–350 lines.

Risks:
- a 500 ms send timeout can stall the GPU process if the browser UI thread is busy;
- mapping a section per frame costs speed;
- clipping is ignored in 23950's code.

It's the most general fix (any multi-process Chromium app in software mode), but it's the most work, and nobody has shown it working on a Mac.

## Candidate 5: CodeWeavers' change 23950 as-is

**From:** CodeWeavers' open-source Wine (CrossOver 26.3 source), Wine 11.0 base. All touched files carry Wine's LGPL 2.1+ header. Marker `CX HACK 23950`; their bug number, no further description in the source.

**What it does.** When a window's parent belongs to another process, the child gets a shared-memory window surface instead of drawing nowhere:

| File (26.3 source) | Function / item | What it does | Size |
|---|---|---|---|
| `dlls/win32u/window.c` ~2251–2283 | `apply_window_pos()` | If `NtUserGetAncestor( hwnd, GA_PARENT )` is `OBJ_OTHER_PROCESS` and the window isn't being hidden, replace the new surface with `create_shm_surface( hwnd, parent, &new_rects->visible, old_surface )` | ~20 |
| `dlls/win32u/dce.c` 731–934 | `struct shm_window_surface`, `create_shm_surface()`, `shm_surface_flush()`, `shm_surface_destroy()`, `shm_surface_set_clip()` (FIXME) | 32-bit DIB in an `NtCreateSection` section, duplicated into the parent's process; flush = `send_message_timeout( parent, WM_WINE_FLUSHSHMSURFACE, … SMTO_ABORTIFHUNG \| SMTO_BLOCK, 500 )` | ~175 |
| `dlls/win32u/dce.c` 904–932 | `process_surface_message()` | In the parent's process: map the section, `NtUserGetDCEx( child, NULL, DCX_CLIPSIBLINGS )`, `NtGdiSetDIBitsToDeviceInternal` the dirty rect | ~30 |
| `dlls/win32u/message.c` ~920, ~1292, ~2274 | `unpack_message`/`pack_message`/`handle_internal_message` | Size, pack and dispatch `WM_WINE_FLUSHSHMSURFACE` | ~10 |
| `include/ntuser.h` ~636, ~662 | `struct flush_shm_surface_params`, `WM_WINE_FLUSHSHMSURFACE` | Message and payload | ~10 |
| `dlls/win32u/win32u_private.h` ~58 | prototypes | | 3 |
| `server/window.c` ~1255 | `get_top_clipping_window()` | Also walk past windows of other processes, so the receiving side draws into the parent's own top-level surface | 2 |

All 7 pieces go together. MetalSharp's port (0021) lists these fixes to the original:
- the creation reference wasn't released, so every surface leaked, and with it the section in the parent;
- a surface is reused only for the same parent;
- the section is shared read-only.

They reverted it after five days (0035). Prefer Candidate 3 for cross-process children on a Mac.

## Candidate 6: cross-process child Metal swapchains (GPU path only)

This matters only without `-cef-disable-gpu*`. Chromium then renders with D3D11 into `Intermediate D3D Window`, a `WS_CHILDWINDOW` with `WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOREDIRECTIONBITMAP` created in the GPU process under the browser's window (Chromium `ui/gl/child_window_win.cc`).

11.23's `macdrv_client_surface_acquire_metal_swapchain()` (`dlls/winemac.drv/window.c` ~1176):
- for a top-level window of another process, it exports a `CAMetalLayer` with `CAContext` (upstream commit 1a63b0d7, Wine 11.11);
- for a child window, it stops at the FIXME.

MetalSharp's installed 12.0 `winemac.so` still contains that FIXME text; its remote-child path (Candidate 3) carries window *surfaces*, not Metal swapchains.

Extending it means:
- post the context id and the child's rect to the top-level's owner;
- place the `CALayerHost` at that rect;
- follow the child's moves.

Not needed for Ferry's flags. It's listed for GPU-accelerated Steam later.

## Everything else in the 26.3 window path, and why it's out

The 26.3 source's changes against upstream 11.0 in `dlls/winemac.drv`, `dlls/win32u`, `dlls/user32`, `server`, `include`, `dlls/opengl32`, `dlls/wow64win` (`dlls/winevulkan` and `dlls/dwmapi` are unchanged):

- **22435** D3DMetal client surfaces (`d3dmetal.c`, `CLIENT_SURFACE_PRESENTED`, `WineMetalLayer`): glue for the closed, Apple-silicon-only D3DMetal; needs a same-process Cocoa window.
- **20969/23394/23427** (`dce.c` `send_ncpaint()`/`send_erase()`): `WM_NCPAINT` sent as a notify, `WM_ERASEBKGND` with a 1 s timeout. Hang avoidance, not a display fix. MetalSharp carries it as its patch 0022; worth porting later if Steam hangs on repaint.
- **19488** (`message.c` `peek_message`): `WM_PAINT` for `WS_EX_COMPOSITED` windows sent synchronously. App-specific.
- Mouse-in-pointer `WM_POINTER*` synthesis (`message.c` `process_mouse_message`): input only. Remember it if Steam's UI shows but ignores clicks.
- **22310** app user model IDs, **10912** Mac Edit menu, **13440** app icon, **16933/8982** Quicken, **24557** Marvel Rivals, **26536** Helldivers 2, **24834** forward-compatible GL, **23422** BC7 decoding, **25909** custom libvulkan, **24905** d3dkmt, **19134** mouse hack, **10879** defwnd: unrelated to cross-process content.
- No change in the 26.3 source mentions `steamwebhelper` or CEF (whole archive searched). Its `kernelbase/process.c` hacks don't touch command-line arguments:
  - **24938** moves the Epic Games Launcher to the default window station;
  - **24920/24557** refuse to start `powershell` for one game (`SteamGameId` 2767030).

Upstream Wine since 11.0 (in our base) also added cross-process **OpenGL** presentation (`WM_WINE_SWAPCHAIN_*`, `d3dkmt_swapchain_create_remote()`). On Mac it's inert: `macdrv_texture_export()`/`macdrv_texture_import()` are stubs in 11.23. Staging adds nothing to the window path.

## How I found it

1. Downloaded CodeWeavers' open-source Wine (CrossOver 26.3 source) from their public source directory. Gcenx's 26.3.0 recipe only downloads the closed app's zip, so the source tarball of the same version was used. Found its Wine tree is 11.0.
2. Sparse-cloned upstream `wine-11.0`, diffed to isolate the 26.3 source's own changes, read every winemac hunk and the window-related win32u/server/include hunks, and listed every hack marker.
3. Searched the 26.3 source's whole Wine tree inside the archive (read-only Python `tarfile` scan) for `steamwebhelper`, `in-process-gpu`, `cef`, `steam`.
4. Traced all parts of 23950.
5. Read 11.23's `update_visible_region()`, `get_window_surface()`, `apply_window_pos()`, `get_top_clipping_window()` and the winemac remote-layer code. Confirmed that a DC on another process's window gets no surface and that winemac has no `pGetDC`.
6. Read Chromium's software output device, layered-window check, `RemoveRedirectionBitmap` feature and `child_window_win.cc` to see which process draws to which window.
7. Checked upstream after 11.23: nothing new for winemac cross-process content.
8. **Fix round 1 (after review):**
   - read `~/Claude/ferry-steam-intel-test/results.txt` and the shim runs' logs (helper size after each run);
   - read the installed MetalSharp bundle with `strings` and a read-only wide-string scan of `kernelbase.dll` (launcher table, Steam argument strings) and `winemac.so` (`WineRemoteChild`, `setRemoteChildHost:frame:visible:`, the child-swapchain FIXME);
   - read `SOURCES.txt`/`Info.plist` (MetalSharp Wine 12.0, Wine 11.22, installed 2026-12-04, after run 11);
   - then read MetalSharp's published source: `launchers.c`/`process.c`, the history of `launchers.c`, patches 0021/0022/0035/0045/0060/0061/0077/0097, `docs/LICENSES.md`, and the release list with dates.
   - Confirmed `debugstr_w`'s 300-byte buffer in 11.23 `include/wine/debug.h`.
9. **Fix round 2:**
   - confirmed in our 11.23 tree that `wmic` (`wbemprox` `get_cmdline()`) and `ProcessCommandLineInformation` can't read another process's command line, and that `ProcessBasicInformation`, `NtReadVirtualMemory` and normalized process parameters are there;
   - Step 0 now uses a PEB-reading `proclist.c`;
   - checked `89e8f210ca`'s author and committer dates and Steam's original `launchers.c` entry at that commit.

What I could **not** check:
- which exact MetalSharp build run 11 used (it's no longer installed);
- the real steamwebhelper command lines in either engine;
- whether Steam passes `-cef-single-process`/`-cef-in-process-gpu` through.

Running Steam or Wine was out of scope. Step 0 covers all three.

## Task 4 results (2026-12-05, Apple silicon through Rosetta)

Measured with `tests/steam-window.sh` (Ferry's three Steam arguments, Windows 10 prefix):

| Run | Engine | Browser `steamwebhelper` command line ends with | Processes | Result |
|---|---|---|---|---|
| 0a | MetalSharp Wine 12.0 (installed) | Steam's own `… --disable-gpu --disable-gpu-compositing --no-sandbox …`, then the rule's ` --disable-gpu --disable-gpu-compositing --single-process --no-sandbox` (logged: `appending launcher CEF arguments`) | one `steamwebhelper` | dark 0%, 189 colours |
| 0b | ours, no patch | Steam's own switches only | browser + `--type=gpu-process` + 2 utility + renderer | dark 100%, 1 colour |
| 0c | ours, no patch, `-cef-single-process` / `-cef-in-process-gpu` added to Steam's arguments | unchanged: Steam doesn't pass either to CEF | as 0b | dark 100%, 1 colour (both) |
| Candidate 1 | ours + 0002, `FERRY_STEAM_CEF=single` | `… --single-process` | one `steamwebhelper` | dark 0%, 189 colours |
| Candidate 2 | ours + 0002, `FERRY_STEAM_CEF=inprocess` | `… --in-process-gpu` | browser + 2 utility + renderer, no GPU process | dark 0%, 189 colours |
| A/B | ours + 0002, `FERRY_STEAM_CEF=off` | Steam's own switches only | as 0b | dark 100%, 1 colour |
| Repeats | ours + 0002 | | | `inprocess`: sign-in form 10 of 11 runs; `single`: 8 of 8 (before the default changed) |

The one failed `inprocess` run hung at startup: the browser process stopped before starting any child (`loader_section` wait timed out, held by a thread that was creating a window), and Steam showed "Steamwebhelper is not responding". With the GPU in the browser process, a hang in its start-up takes the browser down with it, where a separate GPU process would likely have been restarted by Chromium; `--single-process` runs the same GPU start-up in the browser process, so it isn't immune either, though it didn't hang in 8 runs. That's why the default changed (below).

Steam already passes `--disable-gpu --disable-gpu-compositing --no-sandbox` for Ferry's arguments, so the rule only adds the missing switch. The black window comes from the separate GPU process alone, as above. Both variants draw. 0002 first defaulted to `--in-process-gpu` (Chromium's supported process model, as the ranking above preferred for stability). **After the 1-in-11 startup hang it defaults to `--single-process`** (ruling R15):
- `single` passed 8 of 8 with no hang;
- it's what MetalSharp ships to users who sign in to Steam;
- a hang at startup is worse than any known cost of single-process mode.

`FERRY_STEAM_CEF=inprocess` keeps the other variant available. The rule logs one WARN line per firing (mode only), since Ferry runs Steam with `WINEDEBUG=fixme-all` and WARNs land in the user's log; the full command line is a TRACE (`WINEDEBUG=trace+process`, ruling R16). Steam's pages after signing in are still to be checked by hand.

**Vulkan on the packaged engine (fix round 1).**
- Measured on a CI-built archive, Steam's window never appeared in either mode. The helper process spun with no window.
- The cause: the bundled Vulkan loader only searches its build machine's MacPorts folders. That's `/opt/local/...` in CI, and `~/ferry-wine-build/macports/...` locally. So a packaged engine found no Vulkan driver on a Mac without MacPorts, and the local tests had quietly used MacPorts' MoltenVK from outside the archive.
- Without a driver, CEF's in-process GPU thread spins at startup. With a separate GPU process (no patch 0002), the same spin stays out of sight behind the black window.
- Patch 0003 makes Wine point the loader at the engine's own `share/vulkan/icd.d/MoltenVK_icd.json` unless `VK_DRIVER_FILES`/`VK_ICD_FILENAMES` is set. `tests/smoke.sh` now checks that Vulkan finds a device through a driver inside the engine.
- This affects every Vulkan user of the engine (DXVK, for example), not just Steam.
- **CI (fix round 1, part 3).** Once MoltenVK loads, Wine hangs at startup on GitHub's runners: wineboot waits on explorer.exe, whose threads wait on win32u's display lock.
  - Diagnostic run 47574721935 on branch `ci-diag-vulkan`: the Intel runner has only "Apple Paravirtualized Graphics Device (Metal 2)", and the Apple-silicon runner shows no GPU at all. Both hang with Vulkan on and both finish within 60 s with Vulkan off.
  - On a real Mac (Apple A18 Pro, Metal 4) nothing hangs.
  - The tests now turn Vulkan off when there's no usable Metal GPU and report the Vulkan check as SKIP. The engine-side hang without a usable GPU isn't fixed (the lock holder wasn't identified); real Macs always have one.
