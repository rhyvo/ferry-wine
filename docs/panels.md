# Mac Open and Save panels (patch 0024)

[← Back to the README](../README.md)

With `FERRY_MAC_PANELS=on` in a program's environment, its standard file dialogs show as the Mac's own Open or Save panel, with the Mac's sidebar, iCloud Drive, recent folders, tags, Quick Look and search. Anything else than `on`, or unset, is off: the Windows dialog, as before. Tested by `tests/panels.sh` ([Testing](testing.md)).

Covered, for 64- and 32-bit programs:

- `GetOpenFileNameA/W` and `GetSaveFileNameA/W` (comdlg32);
- `IFileOpenDialog` and `IFileSaveDialog` `Show`, including folder pickers (`FOS_PICKFOLDERS`) (comdlg32's item dialog);
- `SHBrowseForFolderA/W` (shell32).

Programs' own in-game file browsers aren't Windows dialogs and are untouched.

## What the program gets

- **Where it shows:** as a sheet on the program's window when the dialog's owner is one of the program's top-level windows; otherwise (no owner, a child window, another program's window) as a panel of its own, in front of the program's windows. While it is open the program keeps processing its messages (it keeps drawing), and the owner window is disabled, as with a Windows dialog. After it closes, the owner is enabled again and, if it was the active window, active again.
- **File types:** each of the program's filters is an entry in a "Show:" pop-up under the panel. The one the program chose is shown first; picking another limits what can be chosen to that filter's patterns (`*.txt;*.text`, `*.tx?`, `name*.dat`; `*.*` and `*` are everything), checked by the panel's delegate with Windows' wildcard rules (case ignored). The entry picked is reported back (`nFilterIndex`, `GetFileTypeIndex`), and a custom filter (`lpstrCustomFilter`) is the first entry, as in Windows.
- **Save:** the name suggested is the program's; a name typed without an extension gets one (the chosen filter's first `*.ext`, else the program's default extension: `lpstrDefExt`, `SetDefaultExtension`), before the panel's own "already exists. Do you want to replace it?" question, which replaces Wine's. With `FOS_STRICTFILETYPES` a different extension gets it added too.
- **Start folder:** the program's own (`lpstrInitialDir`, a folder in `lpstrFile`, `SetFolder`, `SetDefaultFolder`); otherwise the Mac's Downloads folder.
- **Title and labels:** the dialog's title shows as the panel's message; `SetOkButtonLabel` and `SetFileNameLabel` name the panel's button and name field.
- **Results** in each API's own format and buffer rules, as Windows paths (`Z:\…` for Mac folders, `C:\…` inside the Windows environment):
  - `GetOpenFileName`/`GetSaveFileName`: the path, or with several files the folder followed by each name, NUL-separated, ending with two NULs; `nFileOffset`, `nFileExtension`, `nFilterIndex`, `lpstrFileTitle`, the chosen filter in `lpstrCustomFilter`, `OFN_EXTENSIONDIFFERENT`. A buffer too small: `FALSE`, `CommDlgExtendedError()` = `FNERR_BUFFERTOOSMALL` and the size needed in its first two bytes. The A calls get names in the program's code page: a character it hasn't becomes `?`, as everywhere in Windows.
  - Without `OFN_HIDEREADONLY`, an Open panel has an "Open as read-only" check box, and `OFN_READONLY` says how it was left.
  - `IFileDialog`: `GetResult(s)`, `GetFolder` (the folder chosen in), `GetFileName`, `GetFileTypeIndex`.
  - `SHBrowseForFolder`: the folder's ID list and display name.
- **`IFileDialogCustomize`:** check buttons, combo boxes, radio button lists and text show in the panel under the "Show:" pop-up (disabled ones disabled, hidden ones not at all); their values are the program's afterwards (`GetCheckButtonState`, `GetSelectedControlItem`). At most 16.
- **`IFileDialogEvents`:** `OnFileOk` after the user picks (refusing it shows the panel again), `OnTypeChange` when the "Show:" pop-up changes. No other events are sent.

## When the Windows dialog shows instead

The program gets the Windows dialog (the Explorer-style one when Ferry's helper is on, otherwise Wine's), and Wine's log one line, `macpanel: fallback: <reason>`, when:

| Reason in the log | When |
|---|---|
| `the program uses a hook (OFN_ENABLEHOOK)` | `GetOpenFileName`/`GetSaveFileName` with a hook procedure. Not logged for the hook of Ferry's Explorer-style helper (`ferry-filedlg.dll`): it shows its dialog only after asking for the Mac panel first (below), which logged the real reason. |
| `the program uses a dialog template (OFN_ENABLETEMPLATE)` | ...with a template of its own. |
| `the program lets the user type a new name (OFN_CREATEPROMPT)`, `... (FOS_CREATEPROMPT)` | An Open dialog where the user may type the name of a file that doesn't exist yet: an Open panel picks existing files only. |
| `multiple selection without OFN_EXPLORER` | The old Windows 3.1 dialog, whose multiple-selection result is a different format. |
| `unsupported customize control (<kind>)` | `IFileDialogCustomize` with an edit box, push button, menu, separator, visual group or open drop-down. |
| `too many customize controls` | More than 16 shown. |
| `custom item filter` | `IFileDialog::SetFilter` with an `IShellItemFilter`. |
| `not a file system location` | The item dialog's start folder isn't a folder on disk (a library, Control Panel...). |
| `folder picker with a callback`, `folder picker with a custom root`, `folder picker for computers, printers or files` | `SHBrowseForFolder` with `lpfn`, `pidlRoot`, or `BIF_BROWSEFORCOMPUTER`/`BIF_BROWSEFORPRINTER`/`BIF_BROWSEINCLUDEFILES`. |
| `the display is captured by a fullscreen program` | The program has captured the display (a fullscreen game that changed the display mode or uses `CaptureDisplaysForFullscreen`): a Mac panel would be hidden behind it, while Wine's dialog shows in front. |
| `another Mac panel is open` | The program asks for a second dialog while its Mac panel is open. |
| `not running on the Mac driver` | Not on Wine's Mac display driver. |
| `the panel couldn't be shown (<status>)` | Anything else. |

## Edge cases

- The owner window is closed or destroyed while the panel is open: the panel is cancelled, and the program gets "cancelled" (`FALSE` with `CommDlgExtendedError()` 0, `HRESULT_FROM_WIN32(ERROR_CANCELLED)`, `NULL`).
- `WM_QUIT` while the panel is open: the panel is cancelled and `WM_QUIT` is posted again for the program's own loop, as Windows' dialogs do.
- An Open panel picks existing files only, so `OFN_FILEMUSTEXIST`/`OFN_PATHMUSTEXIST` always hold (a program that asks for new names gets the Windows dialog, above).
- `GetOpenFileName` with multiple selection: its result is one folder and the names in it, while the panel can pick files in several folders (list view, Recents, search). Then the panel says "Choose files from one folder." and stays open. Aliases count by where they point: an alias picked beside a file, pointing into another folder, is refused too. The item dialog returns full paths, so it takes files from anywhere.
- A panel of its own stays above the program's windows while the program is active, also a topmost fullscreen window whose level Wine raises after the panel showed (it follows each change of the program's window levels). When the user switches to another app, it goes back to the normal window level and stays where it is, so it doesn't float over that app; back in the program, it is in front again. Without an owner the program's windows aren't disabled, so a window the program opens meanwhile (a message box) can open under the panel.
- The owner window is hidden while its sheet is open: the panel is cancelled (a sheet goes away with its window, and nobody could close it). An owner that wasn't shown to begin with gets a panel of its own, which stays.
- The Save panel always asks before replacing a file, even when the program didn't ask for that (`OFN_OVERWRITEPROMPT`/`FOS_OVERWRITEPROMPT` unset): `NSSavePanel` can't skip it.
- `SHBrowseForFolder`: a New Folder button only with `BIF_NEWDIALOGSTYLE` and without `BIF_NONEWFOLDERBUTTON`, as in Windows.
- An Open panel can't preselect a file by name, so a name in `lpstrFile`/`SetFileName` only sets the start folder there.
- Names come back in the composed Unicode form (NFC) that Windows programs expect, whatever form the Mac folder holds them in.

## Ferry's Explorer-style helper (patch 0026)

Ferry registers a helper (`ferry-filedlg.dll`) as `IFileOpenDialog`/`IFileSaveDialog` in a program's Windows environment. It wraps comdlg32's item dialog and shows Wine's Explorer-style dialog instead of Wine's simpler item dialog. With Mac panels on, the order it wants is the Mac panel, then its Explorer-style dialog, then Wine's own. `Show` alone can't give that, since a fallback in `Show` opens Wine's dialog. So comdlg32 has a private export for it:

```c
HRESULT CDECL __wine_mac_item_panel(IUnknown *dialog, HWND owner);   /* GetProcAddress(GetModuleHandleW(L"comdlg32.dll"), ...) */
```

- `dialog` is comdlg32's own item dialog (`CLSID_FileOpenDialog`/`CLSID_FileSaveDialog` from its class factory); anything else gives `E_INVALIDARG`, and `E_UNEXPECTED` while its Wine dialog is open.
- It does what `Show` does with `FERRY_MAC_PANELS=on`, and returns what `Show` would. When the Mac panel falls back, for any reason in the table above, including those found only once the panel tries to open (a captured display, another Mac panel open, not on the Mac driver, the panel not shown), it logs the line as usual and returns **`HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED)` (0x80070032)** without showing any dialog. With `FERRY_MAC_PANELS` not `on`, it returns that at once and logs nothing.
- It is a call, not a variable, so no other thread's dialog is affected. `Show` is unchanged.

## How it works

```
program (comdlg32 / shell32)  --__wine_macdrv_request(MACDRV_REQUEST_PANEL)-->  winemac.so  --main thread-->  NSOpenPanel / NSSavePanel
        |  keeps processing its messages, owner disabled                                                                  |
        <--------------- MACDRV_EVENT_PANEL_DONE (REQUEST_EVENT on the program thread's queue) ------------------------------+
        --MACDRV_REQUEST_PANEL_STATE-->  the choice (Unix paths, filter, control values)  -->  Windows paths into the API's result
```

- **comdlg32** (`dlls/comdlg32/macpanel.c`): reads `FERRY_MAC_PANELS`, checks the fallback list, builds the request (title, start folder as a Unix path, filters, controls) and calls the Mac driver's request call ([notifications.md](notifications.md#the-request-interface-for-tasks-3-and-4), patch 0023). Then it runs a message loop like a Windows dialog's until the panel's event comes back, and writes the result. `GetFileDialog95` (`filedlg.c`) and the item dialog's `Show` (`itemdlg.c`) try it before their own dialog; shell32's `SHBrowseForFolder` reaches it through comdlg32's private `__wine_mac_folder_panel`.
- **winemac** (`dlls/winemac.drv/cocoa_panel.m`): `MACDRV_REQUEST_PANEL` shows the panel on the main thread with `beginSheetModalForWindow:completionHandler:` or `beginWithCompletionHandler:` and returns at once, so neither the main thread nor the program's thread waits on it (a `runModal` would block the main thread and stop the program's windows drawing). The completion handler records the choice and queues `MACDRV_EVENT_PANEL_DONE` for the program's thread (`macdrv_post_request_event`); `MACDRV_REQUEST_PANEL_STATE` hands it over and ends the panel; `MACDRV_REQUEST_PANEL_CANCEL` cancels it. When a Wine window closes, a panel shown as a sheet on it is cancelled first.
- **32-bit programs** use the same request structs (no pointers), through the same request call.

## Limits

- Changes the program makes from inside `OnTypeChange` (`SetFileName`, `SetFileTypeIndex`) don't reach the open panel.
- A pattern in `lpstrFile` (`*.txt`, an old way to set the filter) isn't used as a filter; only the program's filters are.
- Wine's own Windows dialogs are still used for everything in the fallback list.
- The "Show:" pop-up's label is English.
- A panel of its own in front of a program that isn't the active app makes it active (as a Windows dialog does).
