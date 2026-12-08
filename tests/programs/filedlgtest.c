/* filedlgtest.exe: a Win32 GUI program for tests/panels.sh, built 32- and 64-bit. It opens one file
 * dialog, chosen by its first argument, from its window "Ferry file dialog test", and appends what
 * the API returned to the log file named by its second argument (UTF-8, one key=value per line):
 *
 *   open-filters       GetOpenFileNameW, filters "Text (*.txt)" / "All (*.*)", nFilterIndex 1
 *   open-multi         GetOpenFileNameW, OFN_ALLOWMULTISELECT | OFN_EXPLORER
 *   save-defext        GetSaveFileNameW, lpstrDefExt "txt", initial name "notes"
 *   open-small-buffer  GetOpenFileNameW with nMaxFile 8
 *   item-open          IFileOpenDialog with an IFileDialogCustomize check button "Read only"
 *   item-folder        IFileOpenDialog with FOS_PICKFOLDERS
 *   browse-folder      SHBrowseForFolderW, no callback
 *   hook               GetOpenFileNameW with OFN_ENABLEHOOK (the Mac panel must not be used)
 *   customize-edit     IFileOpenDialog with an edit box (the Mac panel must not be used)
 *   fullscreen         its window covers the screen (captured with the Mac driver's
 *                      CaptureDisplaysForFullscreen), then GetOpenFileNameW (no Mac panel)
 *   ansi               GetOpenFileNameA; also logs the bytes and the code page
 *   owner-closed       GetOpenFileNameW; its window is destroyed 6 seconds later, while it's open
 *   open-no-owner      GetOpenFileNameW without an owner window
 *   fullscreen-no-owner  its window covers the screen (topmost), then GetOpenFileNameW without an owner
 *   createprompt       GetOpenFileNameW with OFN_CREATEPROMPT (the Mac panel must not be used)
 *   hidden-owner       GetOpenFileNameW whose owner is a window of its own that was never shown
 *   hide-owner         GetOpenFileNameW; its window is hidden 6 seconds later, while it's open
 *   item-createprompt  IFileOpenDialog with FOS_CREATEPROMPT (the Mac panel must not be used)
 *   second             GetOpenFileNameW, and 5 seconds later, while it's open, another one
 *   item-strict        item-open through comdlg32's __wine_mac_item_panel (patch 0026), as Ferry's
 *                      Explorer-style helper shows it
 *   item-strict-edit   customize-edit through __wine_mac_item_panel: it must return the fallback
 *                      HRESULT, 0x80070032, and show no dialog
 *   item-strict-second GetOpenFileNameW, and 5 seconds later, while it's open, item-strict (a late
 *                      fallback: another Mac panel is open)
 *   item-second        the same with item-open (IFileDialog::Show), e.g. through Ferry's helper
 *
 * Third argument (optional): the start folder (a Windows path).
 *
 * Log lines: "start", then while the dialog is open "open owner_enabled=<0|1>" (its thread keeps
 * processing messages), "WINDOWS_DIALOG <title>" when a Windows file dialog (a #32770 window of this
 * program) is on screen - which it then cancels 4 seconds later - and the results: ret= (BOOL, or hr=
 * for IFileDialog), err= (CommDlgExtendedError), file= (the buffer, NULs shown as |), offset=, ext=,
 * filter=, title=, size= (a too-small buffer's first WORD), check=, path=, name=; then "DONE".
 * Build: x86_64-w64-mingw32-gcc / i686-w64-mingw32-gcc -O2 -municode -mwindows -o filedlgtest.exe
 *        tests/programs/filedlgtest.c -lcomdlg32 -lole32 -lshell32 -luuid */
#define COBJMACROS
#include <windows.h>
#include <commdlg.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <stdio.h>
#include <string.h>

#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))

static const char *mode;
static const WCHAR *log_path;
static const WCHAR *start_folder;
static HWND main_hwnd;
static BOOL dialog_running, logged_open;
static HWND windows_dialog;
static int windows_dialog_ticks;

static void log_line(const char *format, ...)
{
    FILE *f = _wfopen(log_path, L"ab");
    va_list args;

    if (!f) return;
    va_start(args, format);
    vfprintf(f, format, args);
    va_end(args);
    fputc('\n', f);
    fclose(f);
}

/* UTF-8 of len WCHARs (-1: up to the NUL), with NULs shown as | */
static const char *utf8(const WCHAR *str, int len)
{
    static char buf[4][8192];
    static int next;
    char *ret = buf[next++ % 4];
    int i, n;

    if (!str) return "(null)";
    if (len < 0) len = lstrlenW(str);
    n = WideCharToMultiByte(CP_UTF8, 0, str, len, ret, sizeof(buf[0]) - 1, NULL, NULL);
    ret[n] = 0;
    for (i = 0; i < n; i++) if (!ret[i]) ret[i] = '|';
    return ret;
}

/* the length of a buffer of NUL-separated strings ending with two NULs (counting the first NUL) */
static int multi_len(const WCHAR *str)
{
    const WCHAR *p = str;
    while (*p) p += lstrlenW(p) + 1;
    return p - str;
}

static BOOL CALLBACK find_dialog(HWND hwnd, LPARAM lparam)
{
    WCHAR class[16];
    DWORD pid;

    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == GetCurrentProcessId() && IsWindowVisible(hwnd) &&
        GetClassNameW(hwnd, class, ARRAY_SIZE(class)) && !lstrcmpW(class, L"#32770"))
    {
        *(HWND *)lparam = hwnd;
        return FALSE;
    }
    return TRUE;
}

static void item_dialog(const char *what);

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
    switch (msg)
    {
    case WM_TIMER:
        if (wparam == 1 && dialog_running)
        {
            HWND dialog = NULL;
            WCHAR title[256];

            if (!logged_open)
            {
                log_line("open owner_enabled=%d", IsWindowEnabled(main_hwnd) ? 1 : 0);
                logged_open = TRUE;
            }
            EnumWindows(find_dialog, (LPARAM)&dialog);
            if (dialog && dialog != windows_dialog)
            {
                GetWindowTextW(dialog, title, ARRAY_SIZE(title));
                log_line("WINDOWS_DIALOG %s", utf8(title, -1));
                windows_dialog = dialog;
                windows_dialog_ticks = 0;
            }
            if (windows_dialog && ++windows_dialog_ticks == 16)  /* 4 seconds, for the test to look at it */
                PostMessageW(windows_dialog, WM_COMMAND, IDCANCEL, 0);
        }
        if (wparam == 3)  /* second */
        {
            WCHAR file[MAX_PATH] = L"";
            OPENFILENAMEW ofn = {0};
            BOOL ret;

            KillTimer(hwnd, 3);
            ofn.lStructSize = sizeof(ofn);
            ofn.hwndOwner = hwnd;
            ofn.lpstrFile = file;
            ofn.nMaxFile = MAX_PATH;
            ofn.Flags = OFN_EXPLORER | OFN_HIDEREADONLY;
            ret = GetOpenFileNameW(&ofn);
            log_line("second ret=%d", ret);
        }
        if (wparam == 5)  /* item-strict-second, item-second */
        {
            KillTimer(hwnd, 5);
            item_dialog(!strcmp(mode, "item-second") ? "item-open" : "item-strict");
        }
        if (wparam == 2)  /* owner-closed */
        {
            KillTimer(hwnd, 2);
            log_line("destroying the owner");
            DestroyWindow(hwnd);
        }
        if (wparam == 4)  /* hide-owner */
        {
            KillTimer(hwnd, 4);
            log_line("hiding the owner");
            ShowWindow(hwnd, SW_HIDE);
        }
        return 0;
    case WM_DESTROY:
        if (hwnd == main_hwnd) main_hwnd = NULL;
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

static void init_ofn(OPENFILENAMEW *ofn, WCHAR *file, DWORD max_file)
{
    memset(ofn, 0, sizeof(*ofn));
    ofn->lStructSize = sizeof(*ofn);
    ofn->hwndOwner = main_hwnd;
    ofn->lpstrFile = file;
    ofn->nMaxFile = max_file;
    ofn->lpstrInitialDir = start_folder;
    ofn->Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_HIDEREADONLY;
}

static void log_ofn(BOOL ret, const OPENFILENAMEW *ofn)
{
    log_line("ret=%d", ret);
    log_line("err=0x%04lx", CommDlgExtendedError());
    if (!ret) return;
    log_line("file=%s", utf8(ofn->lpstrFile, (ofn->Flags & OFN_ALLOWMULTISELECT) ? multi_len(ofn->lpstrFile) : -1));
    log_line("offset=%u", ofn->nFileOffset);
    log_line("ext=%u", ofn->nFileExtension);
    log_line("filter=%lu", ofn->nFilterIndex);
    if (ofn->lpstrFileTitle) log_line("title=%s", utf8(ofn->lpstrFileTitle, -1));
}

static UINT_PTR CALLBACK hook_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
    return 0;
}

static void log_item(HRESULT hr, IFileDialog *dialog)
{
    IShellItem *item;
    WCHAR *path;
    UINT type;

    log_line("hr=0x%08lx", hr);
    if (FAILED(hr)) return;
    if (SUCCEEDED(IFileDialog_GetResult(dialog, &item)))
    {
        if (SUCCEEDED(IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path)))
        {
            log_line("path=%s", utf8(path, -1));
            CoTaskMemFree(path);
        }
        IShellItem_Release(item);
    }
    if (SUCCEEDED(IFileDialog_GetFileTypeIndex(dialog, &type))) log_line("filter=%u", type);
}

/* Ferry's helper's way to show the item dialog (patch 0026) */
static HRESULT strict_show(IFileDialog *dialog)
{
    HRESULT (CDECL *show)(IUnknown *, HWND) =
        (void *)GetProcAddress(GetModuleHandleW(L"comdlg32.dll"), "__wine_mac_item_panel");

    if (!show) { log_line("no __wine_mac_item_panel"); return E_NOTIMPL; }
    return show((IUnknown *)dialog, main_hwnd);
}

static void item_dialog(const char *what)
{
    BOOL strict = !strncmp(what, "item-strict", 11), was_running = dialog_running;
    static const COMDLG_FILTERSPEC filters[] = {{L"Text (*.txt)", L"*.txt"}, {L"All (*.*)", L"*.*"}};
    IFileDialogCustomize *customize;
    IFileDialog *dialog;
    IShellItem *folder;
    FILEOPENDIALOGOPTIONS options;
    HRESULT hr;
    BOOL checked = FALSE;

    hr = CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileDialog, (void **)&dialog);
    if (FAILED(hr)) { log_line("CoCreateInstance hr=0x%08lx", hr); return; }
    IFileDialog_GetOptions(dialog, &options);
    if (!strcmp(what, "item-folder"))
        IFileDialog_SetOptions(dialog, options | FOS_PICKFOLDERS);
    else if (!strcmp(what, "item-createprompt"))
        IFileDialog_SetOptions(dialog, options | FOS_CREATEPROMPT);
    else
        IFileDialog_SetFileTypes(dialog, ARRAY_SIZE(filters), filters);
    if (start_folder && SUCCEEDED(SHCreateItemFromParsingName(start_folder, NULL, &IID_IShellItem, (void **)&folder)))
    {
        IFileDialog_SetFolder(dialog, folder);
        IShellItem_Release(folder);
    }
    IFileDialog_SetTitle(dialog, L"Ferry item dialog");
    if (strcmp(what, "item-folder") &&
        SUCCEEDED(IFileDialog_QueryInterface(dialog, &IID_IFileDialogCustomize, (void **)&customize)))
    {
        if (!strcmp(what, "customize-edit") || !strcmp(what, "item-strict-edit"))
            IFileDialogCustomize_AddEditBox(customize, 100, L"Comment");
        else
            IFileDialogCustomize_AddCheckButton(customize, 100, L"Read only", FALSE);
        IFileDialogCustomize_Release(customize);
    }

    dialog_running = TRUE;
    hr = strict ? strict_show(dialog) : IFileDialog_Show(dialog, main_hwnd);
    dialog_running = was_running;
    log_item(hr, dialog);
    if (SUCCEEDED(hr) && strcmp(what, "item-folder") &&
        SUCCEEDED(IFileDialog_QueryInterface(dialog, &IID_IFileDialogCustomize, (void **)&customize)))
    {
        IFileDialogCustomize_GetCheckButtonState(customize, 100, &checked);
        log_line("check=%d", checked ? 1 : 0);
        IFileDialogCustomize_Release(customize);
    }
    IFileDialog_Release(dialog);
}

static void browse_folder(void)
{
    WCHAR name[MAX_PATH] = L"", path[MAX_PATH] = L"";
    BROWSEINFOW bi = {0};
    LPITEMIDLIST pidl;

    bi.hwndOwner = main_hwnd;
    bi.pszDisplayName = name;
    bi.lpszTitle = L"Pick a folder";
    bi.ulFlags = BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE;
    dialog_running = TRUE;
    pidl = SHBrowseForFolderW(&bi);
    dialog_running = FALSE;
    log_line("ret=%d", pidl != NULL);
    if (!pidl) return;
    SHGetPathFromIDListW(pidl, path);
    log_line("path=%s", utf8(path, -1));
    log_line("name=%s", utf8(name, -1));
    CoTaskMemFree(pidl);
}

static void ansi_dialog(void)
{
    char file[MAX_PATH] = "", hex[3 * MAX_PATH] = "";
    WCHAR wide[MAX_PATH];
    OPENFILENAMEA ofn = {0};
    char folder[MAX_PATH];
    BOOL ret;
    int i;

    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = main_hwnd;
    ofn.lpstrFile = file;
    ofn.nMaxFile = sizeof(file);
    ofn.lpstrFilter = "All (*.*)\0*.*\0";
    ofn.nFilterIndex = 1;
    if (start_folder)
    {
        WideCharToMultiByte(CP_ACP, 0, start_folder, -1, folder, sizeof(folder), NULL, NULL);
        ofn.lpstrInitialDir = folder;
    }
    ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_HIDEREADONLY;
    dialog_running = TRUE;
    ret = GetOpenFileNameA(&ofn);
    dialog_running = FALSE;
    log_line("ret=%d", ret);
    log_line("err=0x%04lx", CommDlgExtendedError());
    log_line("acp=%u", GetACP());
    if (!ret) return;
    for (i = 0; file[i]; i++) sprintf(hex + 2 * i, "%02x", (unsigned char)file[i]);
    log_line("bytes=%s", hex);
    MultiByteToWideChar(CP_ACP, 0, file, -1, wide, ARRAY_SIZE(wide));
    log_line("file=%s", utf8(wide, -1));
    log_line("offset=%u", ofn.nFileOffset);
    log_line("ext=%u", ofn.nFileExtension);
}

static void run(void)
{
    static const WCHAR filters[] = L"Text (*.txt)\0*.txt\0All (*.*)\0*.*\0";
    WCHAR file[4096] = L"", title[MAX_PATH] = L"";
    OPENFILENAMEW ofn;
    BOOL ret;

    log_line("start %s", mode);
    if (!strcmp(mode, "item-open") || !strcmp(mode, "item-folder") || !strcmp(mode, "customize-edit") ||
        !strcmp(mode, "item-createprompt") || !strcmp(mode, "item-strict") || !strcmp(mode, "item-strict-edit"))
    {
        item_dialog(mode);
        return;
    }
    if (!strcmp(mode, "browse-folder")) { browse_folder(); return; }
    if (!strcmp(mode, "ansi")) { ansi_dialog(); return; }

    init_ofn(&ofn, file, MAX_PATH);
    ofn.lpstrFilter = filters;
    ofn.nFilterIndex = 1;
    if (!strcmp(mode, "open-filters"))
    {
        ofn.lpstrFileTitle = title;
        ofn.nMaxFileTitle = ARRAY_SIZE(title);
    }
    else if (!strcmp(mode, "open-multi"))
    {
        ofn.nMaxFile = ARRAY_SIZE(file);
        ofn.Flags |= OFN_ALLOWMULTISELECT;
    }
    else if (!strcmp(mode, "save-defext"))
    {
        ofn.lpstrFilter = NULL;
        ofn.nFilterIndex = 0;
        ofn.lpstrDefExt = L"txt";
        lstrcpyW(file, L"notes");
        ofn.Flags = OFN_EXPLORER | OFN_OVERWRITEPROMPT | OFN_HIDEREADONLY;
    }
    else if (!strcmp(mode, "open-small-buffer"))
        ofn.nMaxFile = 8;
    else if (!strcmp(mode, "hook"))
    {
        ofn.Flags |= OFN_ENABLEHOOK;
        ofn.lpfnHook = hook_proc;
    }
    else if (!strcmp(mode, "owner-closed"))
        SetTimer(main_hwnd, 2, 6000, NULL);
    else if (!strcmp(mode, "second"))
        SetTimer(main_hwnd, 3, 5000, NULL);
    else if (!strcmp(mode, "item-strict-second") || !strcmp(mode, "item-second"))
        SetTimer(main_hwnd, 5, 5000, NULL);
    else if (!strcmp(mode, "open-no-owner") || !strcmp(mode, "fullscreen-no-owner"))
        ofn.hwndOwner = NULL;
    else if (!strcmp(mode, "createprompt"))
        ofn.Flags |= OFN_CREATEPROMPT;
    else if (!strcmp(mode, "hidden-owner"))
        ofn.hwndOwner = CreateWindowExW(0, L"FerryFileDialogTest", L"Ferry hidden owner", WS_OVERLAPPEDWINDOW,
                                        100, 100, 300, 200, NULL, NULL, GetModuleHandleW(NULL), NULL);
    else if (!strcmp(mode, "hide-owner"))
        SetTimer(main_hwnd, 4, 6000, NULL);

    dialog_running = TRUE;
    ret = !strcmp(mode, "save-defext") ? GetSaveFileNameW(&ofn) : GetOpenFileNameW(&ofn);
    dialog_running = FALSE;
    if (!strcmp(mode, "open-small-buffer") && !ret && CommDlgExtendedError() == FNERR_BUFFERTOOSMALL)
        log_line("size=%u", *(WORD *)file);
    log_ofn(ret, &ofn);
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE prev, WCHAR *cmdline, int show)
{
    static char mode_buf[64];
    WNDCLASSW wc = {0};
    WCHAR **argv;
    int argc;
    BOOL fullscreen;
    MSG msg;

    argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argc < 3) return 2;
    WideCharToMultiByte(CP_UTF8, 0, argv[1], -1, mode_buf, sizeof(mode_buf), NULL, NULL);
    mode = mode_buf;
    log_path = argv[2];
    if (argc > 3) start_folder = argv[3];
    fullscreen = !strncmp(mode, "fullscreen", 10);

    CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    wc.lpfnWndProc = wndproc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = L"FerryFileDialogTest";
    RegisterClassW(&wc);
    if (fullscreen)
        main_hwnd = CreateWindowExW(WS_EX_TOPMOST, wc.lpszClassName, L"Ferry file dialog test", WS_POPUP | WS_VISIBLE,
                                    0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN),
                                    NULL, NULL, instance, NULL);
    else
        main_hwnd = CreateWindowExW(0, wc.lpszClassName, L"Ferry file dialog test", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                                    100, 100, 640, 480, NULL, NULL, instance, NULL);
    SetForegroundWindow(main_hwnd);
    SetTimer(main_hwnd, 1, 250, NULL);

    /* let the window come up (and, fullscreen, the display be captured) before the dialog */
    {
        DWORD end = GetTickCount() + (fullscreen ? 4000 : 1500);
        while ((int)(end - GetTickCount()) > 0)
        {
            MsgWaitForMultipleObjects(0, NULL, FALSE, 100, QS_ALLINPUT);
            while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE))
            {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    }
    run();

    if (main_hwnd) DestroyWindow(main_hwnd);
    log_line("DONE");
    CoUninitialize();
    return 0;
}
