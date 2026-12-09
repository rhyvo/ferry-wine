# CodeWeavers' open-source Wine: what it adds over upstream and Staging

Research notes, 2026-12-05. Goal: pick changes to port into Ferry's Wine engine (Wine Staging 11.23 + Ferry patches, x86_64, macOS). These are notes, not shipped text: in anything Ferry ships, credit the work only as "CodeWeavers' open-source Wine".

## Sources and method

- **Source of CodeWeavers' open-source Wine**: the 26.3.0 source archive from CodeWeavers' public source directory (`media.codeweavers.com/pub/crossover/source/`, 149 MB). 26.3.0 is the newest 26.x there (26.3.1, 26.4.0, 26.5.0 and 26.6.0 return 404; 26.0.0 to 26.2.0 exist). Its Wine tree (`sources/wine`) reports **Wine 11.0**; file dates run to 2026-07-15.
- **Upstream base**: `wine-11.0.tar.xz` from dl.winehq.org.
- **Ferry's base**: `~/ferry-wine-build/wine` (Wine 11.23 + Staging + Ferry patches 0001 to 0004), used for every "still there?" check.
- Nothing was built or run. Read only with `diff -ruN`, `grep` and `awk`. Both trees were deleted afterwards.

**Size of the difference.** `diff -ruN wine-11.0 sources/wine`: 221 files, 22,431 diff lines, 17 new files, none removed. About 6,000 of the added lines are 5 big blocks: MSync (2,083), the BC7 decoder header (1,337), the Xbox 360 USB driver (717), the D3DMetal glue (541) and tests.

**Already upstream.** A script checked, for every touched file, what share of the added lines (25+ characters, comments skipped) appears verbatim in 11.23. Some of the changes in CodeWeavers' open-source Wine are backports that 11.23 already has, so they are left out below:
- winhttp WPAD rewrite;
- `EnableMouseInPointer` and `WM_POINTER*` from mouse input;
- the `multiply_special` GLSL option;
- `NtUserSetWindowFNID` and private window data for the static control;
- `ctffunc.idl`;
- most of the msctf thread-manager rework (17 of its new symbols are in 11.23).

**Markers found** (added lines only): `CW Hack`/`CW HACK` (about 120), `CX HACK`/`CXHACK` (about 30), markers spelled with the product's name (about 40), and unmarked "hack" comments. There are no `CW_` macros. The `#ifdef __APPLE__` additions are listed under their areas.

**Licence.** All 188 touched `.c`/`.h`/`.m` files were checked for the LGPL header:
- 182 carry "GNU Lesser General Public License" (2.1 or later). That includes every new file in CodeWeavers' open-source Wine: `msync.c` (Zebediah Figura, Marc-Aurel Zent), `d3dmetal*.{c,m,h}`, `cocoa_icon_utils.m`, `authorization.m`, `bus_xbox360.c` and `cxmenu.c`.
- 5 have no header because they are build-generated: `ntsyscalls.h`, `win32syscalls.h`, `server_protocol.h`, `request_handlers.h` and `request_trace.h`. They are regenerated from LGPL sources, so nothing to carry.
- `opengl_bcdec.h` is third-party bcdec v0.96, dual MIT / Unlicense. That is compatible, but keep its notice.

So everything below is legally portable. Keep the copyright lines, rename `CX_*` environment variables and remove the product's name from comments and strings when porting.

Columns in the tables: **What**, **Where (marker/bug)**, **Helps**, **Lines** (added lines, approximate), **Portable to 11.23?** (with the spot-check result). The licence column is omitted because every row is LGPL 2.1+ unless noted.

---

## 1. Per-application hacks (by exe name)

| App / exe | What | Where (marker) | Lines | Portable? |
|---|---|---|---|---|
| **Battle.net** `Agent.exe` | Rewrites owner/DACL returned by `GetNamedSecurityInfoW` under `ProgramData\Battle.net*`, `Program Files (x86)\Battle.net` so the agent's permission checks pass | advapi32/security.c (CW 23881) | ~110 | Yes; `GetNamedSecurityInfoW` unchanged in 11.23 |
| **Epic Games Launcher** | Same ACL rewrite, everywhere | advapi32/security.c (CW 27245) | +20 | Yes |
| Epic Games Launcher | Starts `EpicGamesLauncher.exe` on `winsta0\Default` whatever the parent asked | kernelbase/process.c (CW 24938) | 26 | Yes; `CreateProcessInternalW` same shape |
| Epic Games Launcher | Launcher windows excluded from the Windows menu don't count as "presenting visible content" (`presentsVisibleContent`) | winemac cocoa_window.m (CW 24152) | 13 | Yes |
| Epic Games Launcher | Byte-patch in `libcef.dll` 90.6.7 so CEF honours command-line switches (`command_line_args_disabled` forced 0) | ntdll/loader.c (CW 23854) | ~30 | Mechanism yes; the pattern is tied to one CEF build |
| **Ubisoft Connect** `upc.exe`, `UplayWebCore.exe` | Writes a missing `vk_swiftshader_icd.json` when the app sets `VK_ICD_FILENAMES` | kernelbase/process.c (CW 19252) | 45 | Yes |
| Ubisoft Connect (32-bit CEF 111/135) | Same CEF command-line byte-patch | ntdll/loader.c (CW 19252, 25737) | ~40 | i386 only; matters only for 32-bit CEF |
| **Rockstar Launcher/Social Club**, **BeamNG**, **Wizard101**, **EA app** (Qt5WebEngine) | Byte-patches `gs:0x8` reads in CEF/Qt WebEngine | ntdll/loader.c (CW 18582, 22584, 19114, 16900, 21548) | ~300 | **Not needed**: needed only because CodeWeavers' open-source Wine reverts upstream's GSBASE swapping (see §10). 11.23 swaps GSBASE, so `gs:0x8` already works |
| Rockstar Launcher installer | Always adds a heap tail to every allocation | ntdll/heap.c (CW 18582) | 4 | Yes, but costs memory for every app; make it opt-in only. Update 2026-12-09: unused code in 26.3, and the installer still stops at "Preparing to Install" on Wine Staging 11.23 (`docs/launcher-findings.md`); not ported |
| Rockstar Launcher service | `services.exe` pipe timeout 10 s → 40 s (slow start under Rosetta) | programs/services (CW 20218) | 5 | Yes (line 44 unchanged) |
| **GOG Galaxy** | Rewrites `bind()` to `127.x.y.z` → `127.0.0.1` (macOS only allows 127.0.0.1) | server/sock.c (CW 24472) | 12 | Yes |
| GOG Galaxy | No Dock icon for `GOG Galaxy Notifications Renderer.exe` | winemac cocoa_app.m (CW 24141) | 22 | Yes |
| **Marvel Rivals** (`SteamGameId` 2767030) | Refuses to start `powershell`, makes the login child window a popup, pumps messages in ieframe navigation | kernelbase/process.c (24920/24557), win32u/window.c (24557), ieframe/navigate.c (24590) | ~75 | Yes (NetEase anti-cheat not judged) |
| **Halo MCC** `MCC-Win64-Shipping.exe` | `ConvertThreadToFiber` on a fiber returns the fiber instead of failing | kernelbase/thread.c (bug 20987) | 19 | Yes (`ERROR_ALREADY_FIBER` path at line 1160) |
| **Helldivers 2** | App icon set only once (icon churn) | winemac window.c (CW 26536) | 14 | Yes |
| **Cities: Skylines II** `cohtml_Unity3DPlugin.dll` | Fuzzy byte-patch flips a `jz` → `jnz` | ntdll/loader.c (CW 22901) | ~90 | Mechanism yes; root cause undocumented, port only with a test |
| **Fallout 4** | `Sleep(100)` before dsound device release (race) | dsound/dsound.c (CX 21897) | 24 | Yes |
| **GTA IV / GTA V** | wined3d reports AMD instead of NVIDIA (nvapi hang); GTA IV memory fields swapped | wined3d/directx.c (CW 19355, 19356) | 36 | Yes, only matters if wined3d is the renderer |
| **Counter-Strike 2** | Apple GL "8800 GTX" → RX 480 for D3D9 driver-version check | wined3d/adapter_gl.c (CW 23042) | 21 | Yes, D3DMetal-era hack |
| **Diablo IV** | GPU LUID from setupapi matched to D3DMetal's dxgi | setupapi/devinst.c (CW 23560) | 94 | **No** (D3DMetal) |
| **Tomb Raider I–III Remastered** | BC7 textures decoded on CPU for Apple GL | winemac opengl.c + opengl_bcdec.h (CX 23422) | 110 + 1,337 | Yes (MIT/Unlicense header) |
| **Star Trek: Away Team** | `SPI_GETMOUSE…` returns 0 | win32u/sysparams.c (CX 19134) | 30 | Yes |
| **Skyrim SE launcher** | Helper only (safe-area insets); no live use in this tree | winemac (Hack 20512) | 19 | Skip |
| **Half-Life 2** (fonts `HL2MP`, `csd`) | Clips two glyph boxes | win32u/freetype.c | 32 | Yes, very old |
| **Quicken** (`qw.exe`, `quickenPatch.exe`, `qwpatch`, `UpdateIcons.exe`) | 7 hacks: resizable frame, no Cocoa decorations, hide lightbox, block hooks, sync wininet read, EFAULT retry, silent crash | many (16933, 8982, 14423, 14664, 22795…) | ~200 | Yes, but low value for Ferry |
| **Microsoft Office** (Word, Excel, Outlook, PowerPoint… 21 exes) | Skip `SetFileSecurity` (exec bit), Outlook MAPIInitialize, Project combo, OneNote WMI class, MSI `ArpWrite` sleep, Office 365 SPP, Click-to-Run RPC `NtReadFile` | kernelbase/security.c (10834), combase (14243), comctl32 (9946), wbemprox (16057), msi (16064, 18329), rpcrt4/ntdll/wow64 (14391) | ~250 | Yes; see §8 |
| **Chrome tray** `Chrome_StatusTrayWindow` | Not sent session-end messages when the Mac app quits | winemac dllmain.c (CW 26261) | 14 | Yes |
| **DirectX "for Modern Games" `DXSETUP.exe`** | Wow64 info spoof, only for 32-bit bottles | wow64/process.c (CW 21111) | 25 | Not useful (32-bit bottles) |
| progeCAD virtual printers | `OpenPrinter` fails for them | winspool (bug 21116) | 9 | Low value |

## 2. macOS integration in winemac (beyond upstream)

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| **Mac Edit menu**: Undo/Cut/Copy/Paste/Delete/Select All with ⌘ shortcuts, sent either as Ctrl+key (`EditMenu=key`, default) or as `WM_COPY`/`WM_PASTE`… (`EditMenu=message`); ⌘ key equivalents removed while a Wine window is key if disabled | cocoa_app.m, cocoa_window.m, keyboard.c, event.c, macdrv_main.c, macdrv_cocoa.h (Hack 10912) | Every desktop app (text editors, Office, launchers' login fields) | ~390 | Yes; touches the same files as Ferry's 0004 menu-bar patch, so build it on top of 0004 |
| **Cmd-Q quits the whole family**: process AUMID passed to winemac; on a Cocoa quit, posts a distributed notification so processes in the same prefix with the same AUMID (`Valve.Steam.Client`, `RockstarGames.SocialClub.UI.Final`) or exe (`EpicWebHelper.exe` when Epic quits) also quit | cocoa_app.m, win32u driver/sysparams, shcore, wow64win (CW 22310, 23655, 24199) | Steam, Rockstar, Epic: no orphaned web helpers after quitting from the Dock | ~330 | Yes, and simpler on 11.23: upstream now stores the AUMID in the PEB (`STARTF_TITLEISAPPID`, shcore main.c:254), so winemac can read it there and the new win32u driver entry points can be skipped (~180 lines) |
| **Dock and app-menu name per program**: preloader exec'd through a hard link named after the exe in `$TMPDIR/winetemp-…/`; the loader rewrites `CFBundleName` in its embedded `__info_plist` | ntdll/unix/loader.c (CW 22144), loader/main.c (Hack 13438) | Dock shows "Steam", "Battle.net"… instead of the loader's name | ~270 | Yes; 11.23's `wine_info.plist.in` has `CFBundleName` "Wine" (4 chars) and no padding, so add padding. May overlap 1.6.0 "menu-bar polish" |
| **Rounded-rect app icons**: Windows icons masked to the macOS squircle when the edge is mostly opaque | cocoa_icon_utils.m/.h (CW 25964) | Dock looks native on macOS 26 | ~240 | Yes |
| App icon fallback from a bundle `.icns` | window.c (Hack 13440) | Programs without an icon | ~45 | Yes, point at Ferry's bundle |
| **Permission dialogs**: on `WineWillShowPermissionDialogNotification`, temporarily releases captured displays and ignores resign-active so full-screen games don't minimise when the mic prompt appears | cocoa_app.m, cocoa_window.m | Full-screen games with voice chat | ~70 | Yes (pairs with the mic item in §4) |
| All display modes on Apple Silicon (drop the `kDisplayModeSafeFlag` requirement when `sysctl.proc_translated` = 1) | display.c (Hack 18576) | Games listing too few resolutions on Apple Silicon | ~25 | Yes; same check at display.c:90 in 11.23 |
| `NSUseActiveDisplayForMainScreen` default registered to avoid `NSVersionOfRunTimeLibrary()` crash at start-up | cocoa_main.m (hack 12205) | Rare start-up crash | 5 | Yes |
| Don't discard `WINDOW_GOT_FOCUS`; don't early-return on `causing_becomeKeyWindow` | cocoa_window.m (Hack 18896) | Focus lost after window switches | ~6 | Code moved in 11.23 (line 2275 now returns YES); re-derive before porting |
| Registry callbacks (`RegOpenKeyExA`…) and `d3dmetal_client_surface` plumbing | dllmain.c, macdrv_main.c, d3dmetal*.{c,m} (CW 22435) | D3DMetal only | ~620 | **No** (D3DMetal) |
| The product's own "…-Hosted Application" bundle id/name | loader/wine_info.plist.in (Hack 10913) | n/a | 3 | Don't port; use Ferry's own |

Not in this source (all planned for 1.6.0): Mac Open/Save panels, tray-balloon notifications, Windows menus in the Mac menu bar.

## 3. Graphics: wined3d, OpenGL, Metal/D3DMetal glue

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| **32-bit GL buffer maps without copying**: when `glMapBuffer*` returns a pointer above 4 GB in a WoW64 process, `mach_vm_remap` it into a low allocation. Upstream instead copies (and refuses `GL_MAP_PERSISTENT_BIT`) | opengl32/unix_wgl.c (`#ifdef __APPLE__`, no bug no.) | 32-bit D3D8/9 games on wined3d-GL, 32-bit GL games: speed, and no more failures on persistent maps | 43 | Yes; 11.23 `wow64_map_buffer()` (unix_wgl.c:1594) still has the copy path and the persistent FIXME at the same place |
| **wined3d picks Vulkan for D3D10/11 on MoltenVK** (OpenGL for D3D≤9 and non-MoltenVK) | wined3d/directx.c, adapter_vk.c (CW 18311) | D3D10/11 games when wined3d (not DXVK) is used | ~40 | Yes; `wined3d_adapter_create()` still GL-only (directx.c:3512) |
| MoltenVK swapchains use 3 images | wined3d/swapchain.c (bug 18838) | Full-screen frame pacing on wined3d-Vulkan | 7 | Yes (line 973) |
| Render area trimmed to viewport when no attachments (TBDR memory) | wined3d/context_vk.c (CX 20098) | Memory spikes on Apple GPUs | ~30 | Yes |
| Multiple viewports disabled on MoltenVK | wined3d/adapter_vk.c (bug 22877) | Glitches in several games | 3 | Yes (line 2388) |
| `VkPhysicalDeviceDriverProperties` queried (needed by the above) | adapter_vk.c, wined3d_vk.h | n/a | ~15 | Yes |
| Zero-size swapchain → 1×1 | wined3d/swapchain.c (CX 23854) | Launchers with hidden windows (Epic) | 11 | Yes |
| `csmt=disabled` registry option, `SafeVsConsts`, nouveau serialisation quirk | wined3d_main.c, adapter_gl.c, cs.c | Debug knobs; nouveau is Linux-only | ~50 | Yes, low value on Mac |
| GL framebuffer check workaround on Big Sur Apple Silicon | wined3d/utils.c (Hack 18775) | Big Sur only | 14 | Obsolete |
| `CX_FWD_COMPAT_GL_CTX=1` forces forward-compatible GL contexts | winemac/opengl.c (CW 24834) | GL games that need a core profile on Apple GL | 8 | Yes (rename the variable) |
| BC7 decode for `glCompressedTex*Image3D` arrays | winemac/opengl.c (CX 23422) | Apple GL lacks BPTC (Tomb Raider I–III R) | ~1,450 | Yes |
| `CX_LIBVULKAN` (choose libvulkan when the backend is wined3d) | win32u/vulkan.c (CW 25909) | — | 21 | Same idea as Ferry 0003 (planned) |
| WDDM 2.7 caps (HwSch on) when backend is d3dmetal | win32u/d3dkmt.c (CW 24905) | D3DMetal | 19 | **No** (keyed on D3DMetal) |
| D3DMetal window glue, `WineMetalLayer`, `CLIENT_SURFACE_PRESENTED` event | winemac d3dmetal.c/_objc.m, cocoa_window.m (CW 22435) | D3DMetal | ~620 | **No** (closed D3DMetal) |
| ms_abi wrappers so `libd3dshared.dylib` can call `NtCreateEvent`… | ntdll/unix sync.c, server.c, thread.c, unix_private.h (CW 23015) | D3DMetal | ~200 | **No** (closed) |
| Mark PE images as "non-native code regions" for `libd3dshared` | ntdll/loader.c, unix/loader.c (CW 22434) | D3DMetal / GPTK on Sonoma+ | ~90 | **No** (closed) |
| Fake `atidxx64.dll`, `nvapi64.dll`, `nvngx.dll` | loader/wine.inf.in (CW 22435) | D3DMetal | 4 | Only with D3DMetal |
| Cross-process child-window shm surfaces | win32u/dce.c, window.c, message.c, server/window.c (CX 23950) | CEF/Chromium GPU-process drawing (Steam) | ~330 | Covered in `steam-window-findings.md` |
| `dwrite` outline AA disabled (d2d bug) | dwrite/font.c (14558, 14721) | Old d2d issue | 1 | Probably obsolete |

## 4. Audio, input and controllers

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| **Microphone permission**: before a capture stream starts, check `AVCaptureDevice` authorisation and request it if undetermined; log a clear message if denied; posts the permission-dialog notifications from §2 | winecoreaudio.drv authorization.m, coreaudio_cocoa.h, coreaudio.c, configure.ac (AVFoundation) | Voice chat in games, Discord-style apps, Teams/Zoom | ~170 (+70 winemac) | Yes; capture setup unchanged in 11.23 (coreaudio.c:582). Ferry.app needs `NSMicrophoneUsageDescription` |
| **PS4/PS5 rumble over Bluetooth** (`SDL_HINT_JOYSTICK_HIDAPI_PS4/PS5_RUMBLE=1`) | winebus.sys/bus_sdl.c (CW 19629) | DualShock 4 / DualSense players | 8 | Yes; `pSDL_SetHint` already loaded in 11.23 (bus_sdl.c:1154) |
| **Wired Xbox 360 controllers** via a user-space IOKit USB driver (macOS has none) | winebus.sys/bus_xbox360.c + main.c, unixlib.c (2019, Aric Stewart) | Owners of wired 360 pads | ~890 | Yes, but big and niche; needs `IOKit/usb/IOUSBLib.h` (deprecated) |
| WoW64 thunks for winebus | winebus.sys/unixlib.c | Only 32-bit bottles | 141 | Not needed |
| joy.cpl null checks | joy.cpl | Crash on closing the panel | 3 | Yes, trivial |
| `EnableMouseInPointer` / `WM_POINTER*` | win32u | — | — | Already in 11.23 |

## 5. Networking, TLS and crypto

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| Loopback `bind()` rewrite (see §1, GOG) | server/sock.c (CW 24472) | Apps binding 127.0.0.2+ | 12 | Yes |
| `INetworkListManager::get_IsConnected` always TRUE | netprofm/list.c (bug 14719) | Apps that refuse to start "offline" | 3 | Yes; check what 11.23 reports first |
| gnutls soname fallbacks (`.so.30/.28/.26`) | bcrypt, crypt32, secur32 (bug 10151) | Linux distros | ~40 | Not needed on Mac (Ferry ships its own gnutls) |
| nsiproxy WoW64 thunks | nsiproxy.sys | 32-bit bottles | ~190 | Not needed |
| RPC uses `__wine_rpc_NtReadFile` so Office Click-to-Run's `NtReadFile` hook doesn't deadlock | rpcrt4, ntdll, wow64 (CXHACK 14391) | Office 365 C2R | ~60 | Yes |
| rpcrt4 server-thread handle fix | rpc_server.c | Handle leak/race | ~10 | Check against 11.23 |
| winhttp WPAD rewrite | winhttp | — | — | Already in 11.23 |

## 6. File system and paths

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| Strip `\??\GlobalRoot` prefix in NT path parsing | ntdll/unix/file.c (unmarked) | Apps opening `\\?\GlobalRoot\…` paths | ~25 | Yes |
| Hide `~$` lock files from directory listings | ntdll/unix/file.c (bug 15207) | Office lock files appearing | 2 | Yes |
| `CX_HACK_FILESYSTEM_TYPE` reports `UNIXFS`, `CX_HACK_REMOTE_DRIVES` reports listed drives as remote | kernelbase/volume.c (hack 5870) | Apps that misbehave on "NTFS" or need network drives | 33 | Yes (rename) |
| "My Mac Desktop" link inside the Windows Desktop instead of linking Desktop directly; `wine_update_symbolic_links` export | shell32/shellpath.c (12791, 13237) | Keeps the Mac Desktop clean of Windows shortcuts | ~95 | Yes; a UX choice |
| A fixed user name (the product's) for `GetUserName` and the profile folder unless `CX_REPORT_REAL_USERNAME` | advapi32/advapi.c, shell32/shellpath.c (Hack 12735) | Privacy (macOS account name hidden from games and logs); fewer path bugs with non-ASCII or spaced names | ~40 | Yes; use a neutral name. Changes the profile folder for existing prefixes |
| Keep shared-mapping temp files named until destroyed | server/mapping.c (unmarked) | Unclear | 37 | Unclear purpose; skip |
| `FindNextFileNameW` stub | kernelbase/file.c, kernel32.spec | — | 13 | Already in 11.23 |
| mountmgr: device ops via a pthread queue instead of APCs + WoW64 thunks | mountmgr.sys | 32-bit bottles | ~400 | Not needed |

## 7. Installers and MSI

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| Skip `InstallPDFDriver` (Quicken), sleep 5 s before `ArpWrite` (Office 2010), skip `SetUSE_SPP_OVER_OSPP` (Office 365) | msi/action.c (12413, 16064, 18329) | Those installers | 28 | Yes |
| wineboot initialises the prefix on a "root" desktop; explorer treats `root` as default | wineboot.c (bug 7736), explorer/desktop.c (CW 24270) | Fewer stray windows during prefix setup | ~20 | Yes |
| wineboot hides the "updating prefix" window; sets IE-related DLL overrides while running rundll32 | wineboot.c (9411, 8979) | Quieter first start | ~50 | Yes, UX choice |
| `res->ai_canonname` null check | wineboot.c | Crash when the host name has no canonical name | 1 | Yes, trivial |
| Don't kill `winewrapper` on shutdown | wineboot/shutdown.c | The product's own install tracking | 6 | No (product-specific) |
| Uninstall entry for the HTML engine | iexplore.inf | — | 2 | No |
| `arp` prints a newline | programs/arp | Cosmetic | 18 | Yes, trivial |

## 8. .NET/Mono, WPF, WebView2/Edge, Office

No .NET, Mono, WPF or WebView2 changes in this Wine tree. Office and MSHTML items:

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| MSHTML: optional dedicated Gecko main thread (`HKCU\Software\Wine\MSHTML\MainThreadHack`); documents made on other threads are marshalled to it | mshtml/oleobj.c, task.c (CXHACK 15579) | Apps creating HTML documents on worker threads (Office, old launchers) | ~140 | Yes |
| New IE windows open in the system browser (`UseExternalBrowserForNewWindow`) | ieframe/shellbrowser.c (CXHACK 12399) | Embedded-browser apps popping links | ~75 | Yes; winebrowser → macOS `open` |
| Image types open with winebrowser instead of iexplore | mshtml.inf (bug 7778) | Double-clicking images | 14 | Yes |
| OLE: `LockServer` proxies, `ResizeBorder` proxy, default handler fallback, `CO_E_OBJNOTCONNECTED` | ole32 (unmarked, look like pending upstream patches) | OLE embedding (Office) | ~30 | Yes |
| slc built from sppc sources (no forwarding) | dlls/slc (bug 19782) | Office licensing | ~6 | Check against 11.23 |
| Office-specific items listed in §1 | | | | |

## 9. Performance: sync, memory, 32-on-64

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| **MSync** (see §11) | ntdll/unix/msync.{c,h}, server/msync.{c,h}, server/inproc_sync.c, ntdll/unix/sync.c, server/thread.c, main.c, protocol.def | Everything multithreaded (planned) | ~2,350 | Yes; planned for 1.6.0 |
| LAA override: `WINE_LARGE_ADDRESS_AWARE` or `HKCU\Software\Wine\AppDefaults\<exe>\LargeAddressAware`; **plus** `GlobalMemoryStatus` in kernel32 consistent with it | ntdll/unix/virtual.c, kernel32/heap.c (bug 17634) | 32-bit games running out of memory (planned) | ~80 | Yes. Ferry 0001 covers ntdll only; add the per-exe registry key and the kernel32 part |
| `WINE_HEAP_ZERO_MEMORY=1`: process heap always zeroes allocations | ntdll/loader.c (CW 23394, 23427) | Games relying on zeroed memory (uninitialised-variable crashes) | ~15 | Yes |
| `WINENCPU=n`: cap reported processors; packages/cores never above logical CPUs; cache sharing kept divisible | ntdll/unix/system.c (CW 24711) | Old games that crash with many cores | ~30 | Yes |
| `WINE_SIMULATE_WRITECOPY`: `VirtualProtect` on copied write-copy pages reports `PAGE_READWRITE` | ntdll/unix/virtual.c (CW 22996) | DRM/anti-tamper checking page protections | ~30 | Yes, but 11.23 renamed `page_size` → `host_page_size` (adapt) |
| ASLR only when Windows version ≥ Vista | ntdll/unix/virtual.c (CW 22939) | XP-era apps that assume fixed bases | 2 | Yes |
| Retry write fault on a W+X page; retry exec fault on an executable page (re-mprotect) | ntdll/unix/virtual.c (CW 24945, 25719) | JITs under Rosetta | ~20 | Needs checking: 11.23 already handles a Rosetta misreported-write case in `virtual_handle_fault` |
| `WM_ERASEBKGND` sent with a 1 s timeout; `WM_NCPAINT` sent as notify | win32u/dce.c (CW 20969, 23394, 23427) | Hangs when painting windows of a busy thread | ~10 | Yes; same lines at dce.c:1618/1655 |
| `WM_PAINT` for `WS_EX_COMPOSITED` dispatched immediately | win32u/message.c (CXHACK 19488) | Composited windows not repainting | 9 | Yes |
| Old-style 32-bit bottles under WoW64 (`WINEWOW6432BPREFIXMODE`) | ntdll, kernelbase, wow64, server, nsiproxy, mountmgr, winebus (CX 20810) | Migrating old 32-bit-only bottles | ~900 | Not useful for Ferry |
| Usage logging to `CX_WINE_USAGE_LOGFILE` | server/process.c | Product telemetry | ~155 | Don't port |

## 10. Anything else notable

**Rosetta 2 fixes** (Ferry is x86_64, so it runs under Rosetta on every Apple Silicon Mac):

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| **XGETBV emulation**: catch `0f 01 d0` (ecx=0) on SIGILL and return XCR0 (0x07, or 0xe7 on macOS 15+ where Rosetta can do AVX) | ntdll/unix/signal_x86_64.c (CW 23427) | Games, engines and DRM that probe AVX with `xgetbv` and crash under Rosetta | ~35 | Yes; `TRAP_x86_PRIVINFLT` case at line 2294, no emulation in 11.23 |
| **MXCSR fixes**: read MXCSR from the live register (Rosetta's sigcontext value is wrong); in the SIGSYS syscall path, restore it via a thunk (M3 resets it) | signal_x86_64.c (CW 24256, 24265) | Floating-point rounding and denormal bugs, physics glitches, crashes in FP-exception-sensitive code | ~60 | Yes; `sigsys_handler` at 2619 |
| `NtSetContextThread` with debug registers: fake success under Rosetta instead of failing | signal_x86_64.c (CW 22131) | Anti-debug and anti-cheat checks, some DRM | 12 | Yes; 11.23 still only WARNs (line 1006) |
| CET `RDSSP` treated as NOP | signal_x86_64.c (CW 20186) | Big Sur Rosetta only | ~60 | Obsolete (Monterey+) |
| **WoW64 32→64 transition uses `lretq` instead of `ljmp` under Rosetta** (avoids a SIGUSR1 race) | wow64cpu/cpu.c (CW 20760) | Every 32-bit program (new WoW64) on Apple Silicon: random hangs/crashes | ~145 | Yes; both `ljmp *(%r14)` sites still at cpu.c:213/273 |
| **Cross-process code writes re-translated**: after `NtWriteVirtualMemory`, toggle exec on the pages so Rosetta drops stale translations | ntdll/unix/virtual.c (CW 18947) | Launchers, overlays, mod loaders (SKSE-style), trainers, anti-cheat that patch another process | ~50 | Yes; write path is `write_process_memory` (virtual.c:6772) |
| Don't set 16-bit LDT entries under Rosetta (hangs) | wow64/virtual.c (CW 26470, 26456) | Old 32-bit apps/installers touching the LDT | 12 | Yes (`wow64_NtSetLdtEntries` at line 805) |

**The macOS TEB/%gs model.** Upstream 11.0 (and 11.23) swap GSBASE to the TEB with `_thread_set_tsd_base` on every Unix↔PE transition. CodeWeavers' open-source Wine reverts this:
- `%gs` stays on pthread TSD, with only `Self` (0x30), `ThreadLocalStoragePointer` (0x58) and `Peb` (0x60) poked into it.
- The cost is the gs-patching hacks above, a hooked `localtime()` and preallocated TLS expansion slots.
- The likely reason is the two extra syscalls per Wine syscall, a speed concern, and compatibility with closed components.
- Not recommended for Ferry now: it is large (~400 lines plus binary patches per CEF build) and breaks every app that reads `gs:0x8`. Worth measuring syscall overhead before ever reconsidering.

**Other:**

| What | Where (marker) | Helps | Lines | Portable? |
|---|---|---|---|---|
| Media Foundation H.264 decoder skips NV12 output on macOS | winegstreamer/video_decoder.c (CW 26265) | Games and apps with in-game video (wrong colours/black video) | 22 | Yes (`transform_GetOutputAvailableType` at line 584) |
| CJK font replacement: SimSun/NSimSun/宋体/新宋体 (+ vertical) → Hiragino Sans GB W3 → STSong → Noto/Source Han | win32u/font.c (bugs 13095, 13610) | Chinese text in apps and games | ~70 | Yes (`add_family_replacement` at font.c:902) |
| Skip Apple's non-Windows "Symbol" font; skip fonts that crash gdiplus | win32u/freetype.c (bug 4862) | Symbol-font mojibake, gdiplus crashes | 25 | Yes |
| Registry locale overrides (`HKCU\Software\Wine\LC_ALL/LC_CTYPE/LC_MESSAGES`) | ntdll/locale.c (bug 15091) | Per-prefix language without changing macOS | ~110 | Yes; a natural per-game "Language" setting |
| `CX_WINDOWS_VERSION` env var overrides the reported Windows version | ntdll/version.c | Per-launch version without touching the registry | ~35 | Yes (rename) |
| `CX_HIDE_BUILTIN_VERSION_RESOURCES=1`: builtin DLLs report no version info | kernelbase/version.c (CW 25427) | Apps refusing "wrong" system DLL versions | 21 | Yes (rename) |
| `__CX_UNIX_*` PE variables promoted to the Unix environment of child processes | ntdll/unix/process.c (CW 24717) | Setting Unix env (e.g. `MTL_HUD_ENABLED`) from inside Windows | ~40 | Yes; handy for Ferry tooling |
| ShellExecute falls back to native associations (a fallback ProgID); per-app `DenyShellExecute` | shell32/shlexec.c (Hack 2412) | Opening PDFs/images from Windows apps in macOS apps | ~140 | Yes, if Ferry registers a fallback handler |
| "Create link" context-menu verb writes to Start Menu | shell32/shlview_cmenu.c (CX 14911) | File dialogs' "Create shortcut" | ~55 | Yes |
| `cxmenu` mode in winemenubuilder hands menu entries to the product's own tool | winemenubuilder (cxmenu.c) | The product's launcher | ~350 | Concept only: Ferry could import installed programs this way |
| Alternative loader: hands each new process to the closed product app over a Unix socket (`CX_ALT_LOADER_SOCKET`) | ntdll/unix/process.c (Hack 10523) | The product's per-app Dock identity | ~440 | **No** (talks to the closed app) |
| `cxcompatdb.so` dlopen'd at start-up; exports `prepend_dll_path`, `add_load_order_override` | ntdll/unix/loader.c, loadorder.c (CW 24067) | A closed compatibility database | ~60 | **No** (closed); the exported hooks show it sets DLL paths/overrides per app |
| Debugger dialog links to codeweavers.com | winedbg.rc | — | 4 | Don't port |
| Android/ChromeOS bits (`__ANDROID__`) | winspool, winebrowser, dwrite | — | — | Not relevant |
| Linux X11 hacks (Mabinogi, Office 2010 menus, OLE clipboard across servers) | winex11.drv | — | ~190 | Not relevant |
| Printing on macOS 14+: CUPS has no PostScript input any more, so convert PS → PDF with `ps2pdf` before `cupsPrintFile` | localspl/cups.c (CW 22800) | Printing from any app on Sonoma+ | ~220 | Yes, but needs a bundled Ghostscript (AGPL); consider a PDF path instead |

## 11. MSync in this source

**Yes, it carries MSync**, already rebuilt on Wine 11's in-process sync layer:

| Part | File | Lines |
|---|---|---|
| Client | `dlls/ntdll/unix/msync.c` (1,162 lines; Zebediah Figura 2018, Marc-Aurel Zent 2023, LGPL 2.1+) + `msync.h` | 1,211 |
| Server | `server/msync.c` (821) + `msync.h` (51) | 872 |
| Server glue | `server/inproc_sync.c` | +193 |
| Client glue | `dlls/ntdll/unix/sync.c` (excluding the D3DMetal ABI wrappers) | ~70 |
| Hooks | `server/thread.c` (+7), `server/main.c` (+3), `protocol.def` (+1), `ntdll/unix/loader.c` (`msync_init()`), Makefiles | ~15 |
| **Total** | | **~2,360** |

**How it works.**
- Despite the "mach semaphore-based" file header, there are no `semaphore_*` calls. Each object is an int in shared memory:
  - waits on one object use `__ulock_wait`/`__ulock_wake` (`UL_COMPARE_AND_WAIT_SHARED`), the private Darwin futex;
  - waits on several objects register with wineserver over a Mach port (`wine-<prefix inode>-msync`, published with `bootstrap_register2`; uses `mach_msg2` when present). A server thread (`mach_message_pump`) wakes the waiting thread through a per-thread word in a 64 MB tid map.
- Shared memory pages are handed out with `mach_make_memory_entry_64`.
- It is enabled only when `WINEMSYNC=1` (cached). If the server runs with MSync and a client doesn't, the client exits with an error, and the reverse is checked too. `WINEMSYNC_QLIMIT` tunes the Mach queue.

**How it fits Wine 11's in-process sync.** Upstream 11.x has one in-process sync interface with a Linux ntsync back end; MSync is a second back end:
- `server/inproc_sync.c` gets an `#elif defined(__APPLE__)` branch with the same functions as the ntsync branch:
  - `create_inproc_{internal,event,mutex,semaphore}_sync`, `signal`/`reset_inproc_sync`, `abandon_inproc_mutexes`, `get_obj_inproc_sync`;
  - each `struct inproc_sync` wraps a `struct msync` instead of an ntsync fd;
  - `get_inproc_device_fd()` returns an `/dev/null` fd as a dummy device.
- `dlls/ntdll/unix/sync.c` gets an `#elif defined(__APPLE__)` set of the `linux_*_obj` and `linux_wait_objs` functions that forward to `msync_*`.
- No file descriptors are sent: the server returns the shm index in a new `shm_idx` field of the `get_inproc_sync_fd` reply, and `get_inproc_alert_fd` returns the alert object's index as its "handle".
- `close()` on a cached sync becomes `msync_close()`.

**Fit with 11.23** (checked):
- The same hook points exist: `#ifdef NTSYNC_IOC_EVENT_READ … #else` in both `server/inproc_sync.c` (lines 40/226) and `ntdll/unix/sync.c` (312/453); `wine_server_receive_fd` at sync.c:679 and :888; `close( fd )` at :638; `send_client_fd` in `get_inproc_alert_fd` at server/thread.c:2429.
- One API change: in 11.23 `linux_wait_objs()` takes `WAIT_TYPE type` instead of `BOOLEAN wait_any`. Map `WaitAny`/`WaitAll` onto msync's `wait_any`.
- Add `shm_idx` to the 11.23 `get_inproc_sync_fd` reply in `protocol.def` and regenerate.
- **Verdict**: this is the best base for the 1.6.0 port, a near-mechanical transplant of ~2,400 lines. Ferry's launcher must set `WINEMSYNC=1` for both wineserver and clients, and restart wineserver when it changes.

## 12. Planned 1.6.0 items: does this source have them?

| Planned item | In CodeWeavers' open-source Wine 26.3? |
|---|---|
| MSync | **Yes**, see §11 |
| Mac Open/Save panels | No |
| Mac notifications for tray balloons | No |
| Chromium launcher command-line rules | No general rule. It does have byte-patches forcing CEF to honour command-line switches for Epic (CEF 90.6.7) and 32-bit Ubisoft Connect (CEF 111/135). Without such a patch, command-line rules can't reach launchers that set `command_line_args_disabled` |
| Menu-bar polish | Partly: per-program app-menu name (13438) and Dock name (22144); Edit menu (10912) |
| Menus in the Mac menu bar | No (only the fixed Edit menu) |
| 4 GB large-address-aware switch | **Yes** (17634): env var, per-exe `AppDefaults\<exe>\LargeAddressAware` and kernel32 `GlobalMemoryStatus` consistency |
| Steam webhelper `--single-process` | No (nothing mentions steamwebhelper) |
| Engine's own Vulkan driver path | Similar `CX_LIBVULKAN` (25909), only for the wined3d backend |

## 13. Top 15 to port (benefit to users ÷ porting effort, macOS x86_64)

Not counting the planned 1.6.0 items. "Small" means under 60 lines and self-contained.

| # | Change | Helps | Effort | Notes |
|---|---|---|---|---|
| 1 | **Rosetta CPU fixes**: XGETBV emulation (23427), live MXCSR + SIGSYS restore thunk (24256/24265), fake-success debug registers (22131) | Every game on Apple Silicon that probes AVX, relies on FP control, or has anti-debug checks | ~110 lines, one file | Highest value per line. Test on M1 and M3 (the thunk exists for M3) |
| 2 | **WoW64 `lretq` transition under Rosetta** (20760) | All 32-bit games and installers on Apple Silicon (new WoW64) | ~145 lines, wow64cpu only | Fixes a race-driven crash class; gated on "VirtualApple" CPU brand |
| 3 | **32-bit GL buffer maps via `mach_vm_remap`** (opengl32) | 32-bit D3D8/9 games on wined3d-GL and 32-bit GL games: speed and persistent maps | 43 lines | Drop-in before the copy path in `wow64_map_buffer()` |
| 4 | **All display modes on Apple Silicon** (18576) | Games showing too few resolutions | ~25 lines | Trivial |
| 5 | **PS4/PS5 Bluetooth rumble** (19629) | Controller players | 8 lines | Trivial |
| 6 | **Media Foundation: skip NV12 on macOS** (26265) | In-game videos and cutscenes | 22 lines | Trivial; verify with one MF video game |
| 7 | **Rosetta re-translation after cross-process writes** (18947) | Launchers, overlays, mod loaders, trainers | ~50 lines | Gate on `sysctl.proc_translated` |
| 8 | **Battle.net + Epic ACL fix** (23881, 27245) | Battle.net (all Blizzard games), Epic Games Launcher | ~190 lines | Self-contained in advapi32 |
| 9 | **Rosetta timing fixes**: services pipe timeout 40 s (20218), skip 16-bit LDT under Rosetta (26470/26456) | Launcher services (Rockstar and others) and old 32-bit apps that hang | ~17 lines | Trivial |
| 10 | **Per-game knobs**: `WINE_HEAP_ZERO_MEMORY` (23394), `WINENCPU` (24711), optionally simulate-writecopy (22996) | Games crashing on uninitialised memory or many cores | ~45 lines (+30) | Expose as per-game settings in Ferry |
| 11 | **GOG Galaxy pair**: loopback bind rewrite (24472), no Dock icon for the notifications renderer (24141) | GOG Galaxy users | ~34 lines | Trivial |
| 12 | **Epic launcher start-up**: default window station (24938) + Chrome tray window ignores session-end (26261) + zero-size swapchain guard (23854) | Epic Games Launcher, Chromium-based tray apps | ~50 lines | Small |
| 13 | **Microphone permission + permission-dialog handling** (authorization.m + winemac) | Voice chat, conferencing apps | ~240 lines + `NSMicrophoneUsageDescription` in Ferry.app | Medium |
| 14 | **Mac Edit menu with ⌘C/⌘V/⌘X/⌘A/⌘Z** (10912) | Every desktop app | ~390 lines | Layer on Ferry 0004; keep the `EditMenu` per-app registry switch |
| 15 | **⌘Q quits the whole launcher family** (22310/24199/23655) | Steam, Rockstar, Epic: no orphaned helpers | ~180 lines if winemac reads the AUMID from the PEB (11.23 upstream) | Medium |

**Also worth considering next:**
- Dock/app-menu name per program (22144/13438, ~270 lines; check overlap with menu-bar polish).
- Squircle icon masking (25964, ~240).
- CJK font replacements (~70).
- Registry locale override (~110, pairs with a per-game Language setting).
- MoltenVK tuning for wined3d (18311/18838/20098/22877, ~95), if Ferry ever uses wined3d-Vulkan.
- Neutral fixed user name (12735) for privacy.
- `GlobalRoot` prefix strip.
- Marvel Rivals trio.
- The BC7 decoder for Tomb Raider I–III Remastered.

**Don't port:**
- anything D3DMetal / `libd3dshared` / `cxcompatdb` / alt-loader (closed components);
- the gs-model revert and its CEF/Qt byte patches;
- 32-bit-bottle WoW64 mode (20810);
- usage logging and product branding;
- Linux and Android hacks.
