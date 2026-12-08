/* menutest.exe: a 32-bit Win32 GUI program for tests/menubar.sh. Its window, "Ferry menu test",
 * has the menus File (New Ctrl+N 101, separator, Exit 102), View (Status Bar 201, checked),
 * Help (About 301 greyed, an owner-drawn item without text, a bitmap item "Logo"), Edit (Copy
 * Ctrl+C 501, also an accelerator; Find Next F3 502, Find Previous Shift+F3 503, Delete Del 504,
 * Insert Mode Ins 505), Window (Cascade 601, Tile 602; the menu has MNS_NOTIFYBYPOS) and a command
 * item in the menu bar itself, Refresh F5 (701), with no menu (macOS doesn't show it). It appends to the log file named by
 * its first argument, one per line, the id of each WM_COMMAND and these messages:
 *   WM_MENUCOMMAND <pos> window|other     (other: lParam isn't the Window menu)
 *   WM_INITMENU bar|other                 (bar: wParam is the window's menu bar)
 *   WM_ENTERMENULOOP <wParam>, WM_EXITMENULOOP <wParam>, WM_INITMENUPOPUP <item position>
 *   WM_KEYDOWN <virtual key>              (a key reached the program; F5 is 116)
 *   - Opening View (WM_INITMENUPOPUP) flips the Status Bar check, so it shows unchecked.
 *   - New opens a modal message box: a window with no menu in front of this one.
 *   - Exit adds the menu Tools > Options (401) at runtime and calls DrawMenuBar.
 * Build: i686-w64-mingw32-gcc -O2 -mwindows -o menutest.exe tests/programs/menutest.c */
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>

static const char *log_path;
static HMENU view_menu, window_menu;

static void log_line(const char *format, ...)
{
    FILE *f = fopen(log_path, "a");
    va_list args;

    if (!f) return;
    va_start(args, format);
    vfprintf(f, format, args);
    va_end(args);
    fputc('\n', f);
    fclose(f);
}

static void add_tools_menu(HWND hwnd)
{
    static BOOL added;
    HMENU tools;

    if (added) return;
    added = TRUE;
    tools = CreatePopupMenu();
    AppendMenuW(tools, MF_STRING, 401, L"&Options");
    AppendMenuW(GetMenu(hwnd), MF_POPUP, (UINT_PTR)tools, L"&Tools");
    DrawMenuBar(hwnd);
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
    switch (msg)
    {
    case WM_INITMENU:
        log_line("WM_INITMENU %s", (HMENU)wparam == GetMenu(hwnd) ? "bar" : "other");
        return 0;
    case WM_ENTERMENULOOP:
        log_line("WM_ENTERMENULOOP %u", (unsigned int)wparam);
        return 0;
    case WM_EXITMENULOOP:
        log_line("WM_EXITMENULOOP %u", (unsigned int)wparam);
        return 0;
    case WM_MENUCOMMAND:
        log_line("WM_MENUCOMMAND %u %s", (unsigned int)wparam, (HMENU)lparam == window_menu ? "window" : "other");
        return 0;
    case WM_KEYDOWN:
        log_line("WM_KEYDOWN %u", (unsigned int)wparam);
        break;
    case WM_INITMENUPOPUP:
        log_line("WM_INITMENUPOPUP %u", LOWORD(lparam));
        if ((HMENU)wparam == view_menu)
            CheckMenuItem(view_menu, 201, (GetMenuState(view_menu, 201, MF_BYCOMMAND) & MF_CHECKED)
                          ? MF_UNCHECKED : MF_CHECKED);
        return 0;
    case WM_COMMAND:
        log_line("%u", LOWORD(wparam));
        if (LOWORD(wparam) == 101) MessageBoxW(hwnd, L"A modal dialog without a menu.", L"Ferry menu test dialog", MB_OK);
        if (LOWORD(wparam) == 102) add_tools_menu(hwnd);
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

static HMENU create_menus(void)
{
    HMENU bar = CreateMenu(), file = CreatePopupMenu(), help = CreatePopupMenu(), edit = CreatePopupMenu();
    MENUITEMINFOW logo = { sizeof(logo) };
    MENUINFO notify_by_pos = { sizeof(notify_by_pos), MIM_STYLE, MNS_NOTIFYBYPOS };

    AppendMenuW(file, MF_STRING, 101, L"&New\tCtrl+N");
    AppendMenuW(file, MF_SEPARATOR, 0, NULL);
    AppendMenuW(file, MF_STRING, 102, L"E&xit");

    view_menu = CreatePopupMenu();
    AppendMenuW(view_menu, MF_STRING | MF_CHECKED, 201, L"&Status Bar");

    AppendMenuW(help, MF_STRING | MF_GRAYED, 301, L"&About");
    AppendMenuW(help, MF_OWNERDRAW, 302, NULL);
    logo.fMask = MIIM_ID | MIIM_STRING | MIIM_BITMAP;
    logo.wID = 303;
    logo.dwTypeData = (WCHAR *)L"Logo";
    logo.hbmpItem = CreateBitmap(16, 16, 1, 32, NULL);
    InsertMenuItemW(help, 2, TRUE, &logo);

    AppendMenuW(edit, MF_STRING, 501, L"&Copy\tCtrl+C");
    AppendMenuW(edit, MF_STRING, 502, L"Find &Next\tF3");
    AppendMenuW(edit, MF_STRING, 503, L"Find &Previous\tShift+F3");
    AppendMenuW(edit, MF_STRING, 504, L"&Delete\tDel");
    AppendMenuW(edit, MF_STRING, 505, L"&Insert Mode\tIns");

    window_menu = CreatePopupMenu();
    AppendMenuW(window_menu, MF_STRING, 601, L"&Cascade");
    AppendMenuW(window_menu, MF_STRING, 602, L"&Tile");
    SetMenuInfo(window_menu, &notify_by_pos);

    AppendMenuW(bar, MF_POPUP, (UINT_PTR)file, L"&File");
    AppendMenuW(bar, MF_POPUP, (UINT_PTR)view_menu, L"&View");
    AppendMenuW(bar, MF_POPUP, (UINT_PTR)help, L"&Help");
    AppendMenuW(bar, MF_POPUP, (UINT_PTR)edit, L"&Edit");
    AppendMenuW(bar, MF_POPUP, (UINT_PTR)window_menu, L"&Window");
    AppendMenuW(bar, MF_STRING, 701, L"&Refresh\tF5");
    return bar;
}

int main(int argc, char **argv)
{
    WNDCLASSW wc = { 0 };
    ACCEL accel = { FVIRTKEY | FCONTROL, 'C', 501 };
    HACCEL haccel = CreateAcceleratorTableW(&accel, 1);
    HWND hwnd;
    MSG msg;

    if (argc < 2) return 2;
    log_path = argv[1];

    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = L"FerryMenuTest";
    RegisterClassW(&wc);

    hwnd = CreateWindowW(L"FerryMenuTest", L"Ferry menu test", WS_OVERLAPPEDWINDOW, 100, 100, 480, 320,
                         NULL, create_menus(), wc.hInstance, NULL);
    ShowWindow(hwnd, SW_SHOW);
    SetForegroundWindow(hwnd);

    while (GetMessageW(&msg, NULL, 0, 0) > 0)
    {
        if (TranslateAcceleratorW(hwnd, haccel, &msg)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}
