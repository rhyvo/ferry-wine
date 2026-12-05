# Steam's black window: findings

Task 3 of the engine plan. This is the plan for Task 4, which ports the fix and tests Steam's sign-in window for real.

Sources read (nothing was built or run):

- **CodeWeavers' open-source Wine (CrossOver 26.3 source)**: `crossover-sources-26.3.0.tar.gz` from CodeWeavers' public source directory. Its Wine tree reports **Wine 11.0** (`VERSION`): Wine 11.0 plus CodeWeavers' changes. Below it is called "the 26.3 source".
- **Upstream Wine 11.0** (tag `wine-11.0`), used to separate CodeWeavers' own changes from upstream code.
- **Our base**: Wine 11.23 + Staging, `git show base:<path>` in `~/ferry-wine-build/wine`, checked against upstream `wine-11.23`.
- **Chromium** (`main`), to see how CEF puts pixels on a window. Steam's CEF is older than `main`, but the paths below have existed for years.

## Summary

1. **Why it's black.** Ferry starts Steam with `-cef-disable-gpu -cef-disable-gpu-compositing`, so CEF composites in software. Chromium's display compositor runs in a separate *GPU process* even then. Unless the window is marked translucent, that process draws each frame with `GetDC(hwnd)` + `BitBlt` onto a window owned by the *browser* process (Chromium `SoftwareOutputDeviceWinDirect::EndPaintDelegated`).
   - In Wine, `update_visible_region()` (`dlls/win32u/dce.c`) looks up the top-level window's surface. For a window of another process (`WND_OTHER_PROCESS`), it finds none and calls `user_driver->pGetDC`.
   - winex11 implements `pGetDC` and draws straight to the X window, which every process can reach. That's why the same flags work on Linux.
   - winemac has no `pGetDC`, so the frame goes nowhere and the window stays black.
   - This is the same in our 11.23 tree and in the 26.3 source.
2. **The 26.3 source has one cross-process display change: change 23950** (marked `CX HACK 23950`). It's a shared-memory window surface for a window **whose parent belongs to another process**. The child's process draws into a shared section, and the parent's process copies it into its own window. It covers cross-process *child windows*. It does **not** cover a process drawing with `GetDC` onto a window it doesn't own, which is the path above. **So 23950 alone very likely does not fix Steam with Ferry's flags.**
3. Nothing else in the window path of the 26.3 source applies:
   - no `steamwebhelper`/CEF command-line change anywhere in its Wine tree;
   - the D3DMetal client-surface glue needs a Cocoa window in the same process, and D3DMetal is Apple-silicon only;
   - the rest are app-specific hacks (Quicken, Marvel Rivals, Helldivers 2, Edit menu, and so on).

   How the commercial product gets Steam's content on screen on Intel isn't explained by its open-source Wine. It may be launch settings in the closed app, which we don't look at.
4. **Upstream 11.23 already has part of what the 26.3 source (Wine 11.0) lacks.** Since 2026-06-01, winemac lets another process's Metal/Vulkan rendering show in a *top-level* window through `CAContext`/`CALayerHost`. For a cross-process *child* window it stops at `FIXME("Cross-process child window Metal swapchains are not implemented")`. That matters only when CEF's GPU is on.

**Recommended order for Task 4:**

| Rank | Change | Where from | Size | Likelihood it fixes the sign-in window |
|---|---|---|---|---|
| 1 | Append `--in-process-gpu` to `steamwebhelper.exe`'s browser-process command line, so the compositor draws from the process that owns the window | Our own (the same technique Proton uses for other CEF apps) | ~30 lines, 1 file | **Medium (about 60%)** |
| 2 | Cross-process GDI "remote surface": a DC on another process's window draws into shared memory; the owner blits it in | Our own, reusing the receiving half of 23950 | ~250–350 lines, 6 files + server | Medium-high *if* the diagnostic confirms the GetDC path; more work and more risk |
| 3 | Port 23950 as-is (cross-process child windows painted with GDI) | CodeWeavers' open-source Wine (CrossOver 26.3 source), LGPL | ~260 lines, 6 files + server | **Low** on its own; needed only if the diagnostic shows a cross-process child window |
| 4 | Cross-process *child* Metal swapchains in winemac (extend upstream's `CALayerHost` path) | Our own | ~150–250 lines, winemac (C + Objective-C) | Only for the GPU path; not needed with Ferry's flags |

**Confidence overall: moderate.** The Wine side is certain from the source: cross-process `GetDC` drawing is a no-op in winemac, and 23950 doesn't cover it. The Steam side is inferred, not observed. I couldn't run Steam, so I haven't confirmed which process owns the sign-in window, or that Steam's CEF uses windowed (not off-screen) rendering. Task 4 should run the 10-minute diagnostic in Step 0 before writing any patch.

## Task 4, Step 0: confirm the path before patching (no engine change)

Run the 2026-12-04 recipe on the Task 2 build, wait for the black "Sign in to Steam" window, and record:

1. **Process command lines.** Run with `WINEDEBUG=+process` and grep the log for `steamwebhelper`. `CreateProcessInternalW` traces `app … cmdline …`. Check:
   - Is there a `--type=gpu-process` child? (Expected yes. If not, CEF is already in-process and Candidate 1 can't help.)
   - Do Ferry's flags arrive as `--disable-gpu --disable-gpu-compositing`?
2. **Window list.** A tiny mingw test program, built like `tests/programs/laa.c` (`tests/programs/winlist.c`, ~60 lines), walks `EnumWindows` + `EnumChildWindows`. For every window it prints: `hwnd`, class, title, `GetWindowThreadProcessId` pid, parent, owner, `WS_CHILD`, `WS_EX_LAYERED`, and `GetPropW(hwnd, L"Chromium.WindowTranslucent")` (Chromium's `ui::kWindowTranslucent`; the switch to the layered proxy path). Match pids to the command lines from item 1. How to read it:
   - Sign-in window owned by the browser `steamwebhelper` process, no child from another pid, not translucent → **the GetDC path (Candidate 1, then 2).**
   - A visible child window whose pid differs from its parent's pid (e.g. class `Intermediate D3D Window`) → cross-process child (**Candidate 3**, or **4** if it's drawn with Vulkan).
   - Window translucent/layered → the browser process draws it itself with `UpdateLayeredWindow`. That should already work, and the black has another cause; stop and report.
3. **Cheap try without a patch:** add `-cef-in-process-gpu` to Steam's arguments. If Steam passes it through to CEF as `--in-process-gpu` (check with item 1), this tests Candidate 1 without a build. I haven't verified that Steam supports this flag.

Also check that the prefix reports Windows 10, not Windows 11 22H2+. On 22H2+, Chromium switches its software output to a DXGI composition swap chain on a GPU-process child window (`SoftwareOutputDeviceWinSwapChain`, feature `RemoveRedirectionBitmap`). That needs DirectComposition, which Wine lacks.

## Candidate 1 (recommended first): `--in-process-gpu` for steamwebhelper.exe

**What it does.** Chromium's `--in-process-gpu` runs the GPU/display-compositor thread inside the browser process. That's the process that owns Steam's windows. `GetDC` + `BitBlt` then targets a window of the *same* process, which 11.23 already handles: `update_visible_region()` finds the top-level's `win->surface`, and winemac shows it.

**Where.** `dlls/kernelbase/process.c`, `CreateProcessInternalW()`. Wine 11.23 has no per-exe argument list there, so it needs a small new block right after `app_name`/`tidy_cmdline` are worked out (before `create_process_params()`):

- if the image's file name is `steamwebhelper.exe` (case-insensitive, compare after the last `\`),
- and the command line has neither `--type=` (only the browser process needs it; children get their own switches) nor `--in-process-gpu` already,
- then build a new command line = old + ` --in-process-gpu` and use it.
- Log it with `FIXME`/`WARN` so it shows in Ferry's game log.

A switch (`WINE_STEAMWEBHELPER_ARGS` or a plain on/off env var) is optional. Keep it unconditional unless Task 4 finds a reason not to.

**Size and dependencies.** ~30 lines, one file. Nothing else depends on it.

**Licence/credit.** Our own code. Proton's Wine (LGPL) uses the same idea for other CEF apps in `kernelbase/process.c` (e.g. `{L"Warhammer2.exe", L" --in-process-gpu"}`). The 26.3 source has no such entry.

**Why it might not be enough.**
- If Steam's CEF uses off-screen rendering into its own SDL window, the black window is something else. Step 0 would show this.
- `--in-process-gpu` is a Chromium debug-ish switch. It's used in production by Proton for several apps, but Steam might crash or ignore it.
- Steam restores `steamwebhelper.exe` but doesn't control how Wine starts it, so the hack survives Steam updates. That's why the change goes in the engine and not in a Steam setting.

## Candidate 2: cross-process GDI drawing ("remote surface")

Use this if Candidate 1 fails or isn't acceptable, and Step 0 shows the GetDC path. This is what winex11 gets for free from X, rebuilt with shared memory. It reuses the receiving half of 23950.

**Changes (all on our base 11.23):**

1. `dlls/win32u/dce.c`, `update_visible_region()` (11.23 line ~821). When no surface is found because `get_win_ptr( top_win ) == WND_OTHER_PROCESS` and the driver has no `pGetDC` (winemac), create or reuse a **remote surface**. It's a 32-bit DIB in an `NtCreateSection` section, sized to the DC window's rect. Store it on the `struct dce` and pass it to `set_visible_region()` instead of `NULL`. Drop it when the DCE is released or the window is resized.
2. Its `flush` sends the dirty rect to the window's owner thread with `send_message_timeout( top_win, WM_WINE_FLUSHSHMSURFACE, … )`, the same way as 23950's `shm_surface_flush()`. Flush on `release_dc()` too: Chromium does GetDC → BitBlt → ReleaseDC per frame, and the surface isn't in the global flush list.
3. Receiving side, ported from 23950 unchanged in substance:
   - `struct flush_shm_surface_params` and `WM_WINE_FLUSHSHMSURFACE` in `include/ntuser.h`;
   - packing in `dlls/win32u/message.c` (`unpack_message`/`pack_message` cases);
   - the handler in `handle_internal_message()`, which calls `process_surface_message()`. That maps the section read-only, then `NtUserGetDCEx( hwnd, NULL, DCX_CLIPSIBLINGS )` + `NtGdiSetDIBitsToDeviceInternal`.
4. `server/window.c`, `get_top_clipping_window()`: the 23950 one-line change, so that in the owner's process a DC on another process's child window resolves to the owner's top-level surface (see Candidate 3).

**Size.** ~250–350 lines. Risks: the send timeout (500 ms in 23950) stalls the GPU process if the browser UI thread is busy; mapping a section per frame costs some speed (fine for a sign-in window); the clip region is ignored in 23950 (`shm_surface_set_clip` is a `FIXME`). This is the most general fix: every Chromium/CEF app with software compositing would show.

## Candidate 3: change 23950 as-is

**From:** CodeWeavers' open-source Wine (CrossOver 26.3 source), Wine 11.0 base. All touched files carry the standard Wine LGPL 2.1+ header. Marker `CX HACK 23950`; their bug number, no further description in the source.

**What it does.** When a window's parent belongs to another process (e.g. a child created by a GPU process inside the browser's window), the child gets a shared-memory window surface instead of drawing nowhere:

| File (26.3 source) | Function / item | What it does | Size |
|---|---|---|---|
| `dlls/win32u/window.c` ~2251–2283 | `apply_window_pos()` | If `NtUserGetAncestor( hwnd, GA_PARENT )` is `OBJ_OTHER_PROCESS` and the window isn't being hidden, replace the new surface with `create_shm_surface( hwnd, parent, &new_rects->visible, old_surface )` | ~20 |
| `dlls/win32u/dce.c` 731–934 | `struct shm_window_surface`, `create_shm_surface()`, `shm_surface_flush()`, `shm_surface_destroy()`, `shm_surface_set_clip()` (FIXME) | 32-bit DIB in an `NtCreateSection` section; the section handle is duplicated into the parent's process; flush = `send_message_timeout( parent, WM_WINE_FLUSHSHMSURFACE, … SMTO_ABORTIFHUNG \| SMTO_BLOCK, 500 )`; destroy closes the handle in the parent's process with `DUPLICATE_CLOSE_SOURCE` | ~175 |
| `dlls/win32u/dce.c` 904–932 | `process_surface_message()` | In the parent's process: map the section, `NtUserGetDCEx( child, NULL, DCX_CLIPSIBLINGS )`, `NtGdiSetDIBitsToDeviceInternal` the dirty rect, release, unmap | ~30 |
| `dlls/win32u/message.c` ~920, ~1292, ~2274 | `unpack_message`/`pack_message`/`handle_internal_message` | Size, pack and dispatch `WM_WINE_FLUSHSHMSURFACE` | ~10 |
| `include/ntuser.h` ~636, ~662 | `struct flush_shm_surface_params`, `WM_WINE_FLUSHSHMSURFACE` | Message and its payload (`BITMAPINFO`, `RECT bounds`, `ULONG section`, `ULONG hwnd`) | ~10 |
| `dlls/win32u/win32u_private.h` ~58 | prototypes | `create_shm_surface`, `process_surface_message` | 3 |
| `server/window.c` ~1255 | `get_top_clipping_window()` | Also walk past windows whose thread's process isn't the caller's. In the parent's process, a DC on the foreign child then clips to and draws into the parent's own top-level surface. Without it, `process_surface_message()` draws nowhere | 2 |

**Dependencies.** All 7 pieces go together. The server change is required for the receiving side, and the message plumbing for both. It doesn't depend on any other change in the 26.3 source. (The `NtUserSetWindowFNID`/private-data changes next to it in `window.c`/`server/window.c` are unrelated.)

**Porting notes for 11.23.**
- `struct window_surface_funcs` now has a `.size` member, and `window_surface_create()` lost its first `size` argument. Use `.size = sizeof(struct shm_window_surface)` with designated initialisers.
- 11.23's `apply_window_pos()` (line ~2339) has the same signature, so the hook goes in the same place.
- 11.23's `get_window_surface()` can return a real surface for a *layered* child (`WS_EX_LAYERED`, which Chromium's `Intermediate D3D Window` has). 23950 overwrites `new_surface` without releasing it. Release it first, or the port leaks a surface per move.
- Message enum: add `WM_WINE_FLUSHSHMSURFACE` after 11.23's `WM_WINE_SETPIXELFORMAT` (the swapchain messages sit before it now), and add it to `spy.c`'s name table.
- Fix while porting: 23950's `ERR` texts are swapped (`NtOpenProcess` failure prints "NtDuplicateObject"), and `shm_surface_set_clip()` ignores clipping.
- 11.23 surfaces may be scaled (`scaled_surface`, DPI). The shm surface is created unscaled; check on a Retina-mode prefix.

**Why it alone very likely doesn't fix Steam.** Chromium's software path (Ferry's flags) has the GPU process draw with `GetDC` on a browser-process window. It doesn't create a child window of its own there. 23950 only acts on windows the drawing process created. It helps only if Step 0 shows a cross-process child that's painted with GDI.

## Candidate 4: cross-process child Metal swapchains (GPU path only)

This only matters if Steam is started *without* the `-cef-disable-gpu*` flags. Then Chromium renders with D3D11 (DXVK/MoltenVK on Intel) into `Intermediate D3D Window`. Chromium's `ui/gl/child_window_win.cc` creates that as `WS_CHILDWINDOW` with `WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOREDIRECTIONBITMAP`, in the GPU process, under the browser's window.

11.23's winemac, `macdrv_client_surface_acquire_metal_swapchain()` (`dlls/winemac.drv/window.c` ~1176):
- for a window of another process that's top-level, it already exports a `CAMetalLayer` with `CAContext` and has the owner host it (`CAContextSwapChain`, `WM_MACDRV_CREATE_REMOTE_LAYER` → `addCALayerHostViewWithContextId:`, upstream commit 1a63b0d7, in Wine since 11.11);
- for a child window, it stops at the FIXME.

A fix would:
- post the context id to the **top-level** owner with the child's rect;
- have `addCALayerHostViewWithContextId:` place the `CALayerHost` at that rect instead of filling the view;
- move or resize it on `WM_WINDOWPOSCHANGED` of the child.

Neither the 26.3 source nor upstream has it. It's not needed for Ferry's current Steam flags. It's listed so GPU-accelerated Steam can be done later.

## Everything else in the window path, and why it's out

The 26.3 source's changes against upstream 11.0 in `dlls/winemac.drv`, `dlls/win32u`, `dlls/user32`, `server`, `include`, `dlls/opengl32`, `dlls/wow64win` (`dlls/winevulkan` and `dlls/dwmapi` are unchanged):

- **22435** D3DMetal client surfaces (`d3dmetal.c`, `CLIENT_SURFACE_PRESENTED`, `WineMetalLayer`): glue for the closed, Apple-silicon-only D3DMetal; needs a same-process Cocoa window.
- **20969/23394/23427** (`dce.c` `send_ncpaint()`/`send_erase()`): `WM_NCPAINT` sent as a notify, `WM_ERASEBKGND` sent with a 1 s timeout. Hang avoidance when painting cross-thread/process windows. Could matter after a fix if Steam hangs on repaint; not a display fix.
- **19488** (`message.c` `peek_message`): `WM_PAINT` for `WS_EX_COMPOSITED` windows sent synchronously. App-specific.
- Mouse-in-pointer `WM_POINTER*` synthesis (`message.c` `process_mouse_message`): input only. Worth remembering if Steam's UI shows but ignores clicks.
- **22310** app user model IDs / dock grouping, **10912** Mac Edit menu, **13440** app icon, **16933/8982** Quicken, **24557** Marvel Rivals, **26536** Helldivers 2, **24834** forward-compatible GL, **23422** BC7 decoding, **25909** custom libvulkan, **24905** d3dkmt, **19134** mouse hack, **10879** defwnd: unrelated to cross-process content.
- No change in the 26.3 source mentions `steamwebhelper` or CEF anywhere in its Wine tree (whole archive searched). `kernelbase/process.c` has argument hacks only for EpicGamesLauncher and one game.

Upstream Wine since 11.0 (in our base) also added cross-process **OpenGL** presentation: `WM_WINE_SWAPCHAIN_*`, `d3dkmt_swapchain_create_remote()`, `create_opengl_swapchain()`. On Mac it's inert: `macdrv_texture_export()`/`macdrv_texture_import()` are stubs that return 0/FALSE in 11.23. Staging adds nothing to the window path (its only differences there are two `WS_CHILD` checks in `win32u/window.c` and a GL backing-store option).

## How I found it

1. Downloaded CodeWeavers' open-source Wine (CrossOver 26.3 source) from their public source directory. Gcenx's 26.3.0 recipe only downloads the closed app's zip, so the source tarball of the same version was used. Found its Wine tree is **11.0**, not 11.2x. So a straight diff against 11.23 is mostly upstream churn.
2. Sparse-cloned upstream `wine-11.0` for the same directories. Diffed the 26.3 source against upstream 11.0 to isolate its own changes: winemac 1039 changed lines, win32u 717, server 391, user32 317, include 120. Read every hunk in winemac and the window-related win32u/server/include ones. Listed every hack marker.
3. Searched the 26.3 source's whole Wine tree inside the archive (a read-only Python `tarfile` scan, no extraction) for `steamwebhelper`, `in-process-gpu`, `cef`, `steam`. Nothing in the window path except a dock bundle-id list.
4. Found 23950 as the only cross-process display change. Traced all its pieces by grepping for `23950`, `FLUSHSHMSURFACE` and `shm_surface` across the extracted directories and the whole archive.
5. Read 11.23's `update_visible_region()`, `get_window_surface()`/`get_default_window_surface()`, `apply_window_pos()`, `get_top_clipping_window()`. Confirmed:
   - a DC on another process's window gets no surface;
   - winemac has no `pGetDC` (only winex11 does);
   - that branch is identical in the 26.3 source apart from 23950.
6. Read Chromium's `software_output_device_win.cc`, `output_surface_provider_impl.cc`, `use_layered_window.cc`, `features.cc` (`ShouldRemoveRedirectionBitmap`) and `ui/gl/child_window_win.cc`. They show which process draws to which window in software and GPU mode. Software mode with a non-translucent window = GPU process `GetDC` on the browser's window.
7. Checked upstream for later work. 11.23's `CAContext`/`CALayerHost` cross-process path is upstream (2026-06-01, so 11.21 had it too) and stops at child windows. Nothing newer on master for winemac cross-process children or GDI. The Staging-only lines in these files were checked too.
8. Looked at Proton's Wine (`proton_11.0`, `kernelbase/process.c`) for how others make CEF work under Wine. It has a per-exe argument list with `--in-process-gpu`. It's not used for steamwebhelper there, since Proton doesn't run the Steam client.

What I could **not** check: Steam's real window/process layout and whether its CEF honours `--in-process-gpu`. No Steam install on this Mac, and running Steam or Wine was out of scope. That's what Task 4's Step 0 is for.
