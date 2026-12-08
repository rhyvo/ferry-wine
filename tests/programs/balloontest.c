/* balloontest.exe: a Win32 GUI program for tests/notify.sh, built 32- and 64-bit. Its window,
 * "Ferry balloon test", adds a tray icon (NOTIFYICON_VERSION_4) and, a second later, shows a balloon
 * titled "Ferry test" with the text "Hello". It appends to the log file named by its first argument,
 * one line each:
 *   - the balloon messages it gets: NIN_BALLOONSHOW, NIN_BALLOONHIDE, NIN_BALLOONTIMEOUT,
 *     NIN_BALLOONUSERCLICK;
 *   - WINE_BALLOON once Wine's own balloon window (a visible balloon tooltip of another process)
 *     is on screen;
 *   - DONE when it ends, after the seconds given as second argument (default 60).
 * It never brings itself forward: when a click on the balloon does, the engine did it.
 * Build: x86_64-w64-mingw32-gcc / i686-w64-mingw32-gcc -O2 -mwindows -o balloontest.exe
 *        tests/programs/balloontest.c */
#include <windows.h>
#include <commctrl.h>
#include <shellapi.h>
#include <stdio.h>
#include <stdlib.h>

#define WM_TRAY (WM_APP + 1)

static const char *log_path;
static NOTIFYICONDATAW nid;

static void log_line(const char *line)
{
    FILE *f = fopen(log_path, "a");
    if (!f) return;
    fprintf(f, "%s\n", line);
    fclose(f);
}

static BOOL CALLBACK find_wine_balloon(HWND hwnd, LPARAM found)
{
    WCHAR class[64];
    DWORD pid;

    GetWindowThreadProcessId(hwnd, &pid);
    if (pid != GetCurrentProcessId() && IsWindowVisible(hwnd) &&
        GetClassNameW(hwnd, class, sizeof(class) / sizeof(class[0])) && !lstrcmpiW(class, TOOLTIPS_CLASSW) &&
        (GetWindowLongW(hwnd, GWL_STYLE) & TTS_BALLOON))
    {
        *(BOOL *)found = TRUE;
        return FALSE;
    }
    return TRUE;
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam)
{
    static BOOL wine_balloon;

    switch (msg)
    {
    case WM_TIMER:
        if (wparam == 1)  /* show the balloon */
        {
            KillTimer(hwnd, 1);
            nid.uFlags = NIF_INFO;
            lstrcpyW(nid.szInfoTitle, L"Ferry test");
            lstrcpyW(nid.szInfo, L"Hello");
            nid.dwInfoFlags = NIIF_INFO;
            nid.uTimeout = 30000;
            if (!Shell_NotifyIconW(NIM_MODIFY, &nid)) log_line("NIM_MODIFY failed");
        }
        else if (wparam == 2 && !wine_balloon)  /* look for Wine's balloon */
        {
            EnumWindows(find_wine_balloon, (LPARAM)&wine_balloon);
            if (wine_balloon) log_line("WINE_BALLOON");
        }
        else if (wparam == 3) DestroyWindow(hwnd);
        return 0;
    case WM_TRAY:
        switch (LOWORD(lparam))  /* the message, with NOTIFYICON_VERSION_4 as before it */
        {
        case NIN_BALLOONSHOW: log_line("NIN_BALLOONSHOW"); break;
        case NIN_BALLOONHIDE: log_line("NIN_BALLOONHIDE"); break;
        case NIN_BALLOONTIMEOUT: log_line("NIN_BALLOONTIMEOUT"); break;
        case NIN_BALLOONUSERCLICK: log_line("NIN_BALLOONUSERCLICK"); break;
        }
        return 0;
    case WM_DESTROY:
        Shell_NotifyIconW(NIM_DELETE, &nid);
        log_line("DONE");
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE prev, LPSTR cmdline, int show)
{
    WNDCLASSW wc = {0};
    HWND hwnd;
    MSG msg;
    int seconds = __argc > 2 ? atoi(__argv[2]) : 60;

    if (__argc < 2) return 2;
    log_path = __argv[1];

    wc.lpfnWndProc = wndproc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = L"FerryBalloonTest";
    RegisterClassW(&wc);
    hwnd = CreateWindowW(L"FerryBalloonTest", L"Ferry balloon test", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                         100, 100, 400, 200, NULL, NULL, instance, NULL);

    nid.cbSize = sizeof(nid);
    nid.hWnd = hwnd;
    nid.uID = 1;
    nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    nid.uCallbackMessage = WM_TRAY;
    nid.hIcon = LoadIconW(NULL, (LPCWSTR)IDI_APPLICATION);
    lstrcpyW(nid.szTip, L"Ferry balloon test");
    if (!Shell_NotifyIconW(NIM_ADD, &nid)) log_line("NIM_ADD failed");
    nid.uVersion = NOTIFYICON_VERSION_4;
    if (!Shell_NotifyIconW(NIM_SETVERSION, &nid)) log_line("NIM_SETVERSION failed");

    SetTimer(hwnd, 1, 1000, NULL);
    SetTimer(hwnd, 2, 250, NULL);
    SetTimer(hwnd, 3, seconds * 1000, NULL);
    while (GetMessageW(&msg, NULL, 0, 0) > 0)
    {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}
