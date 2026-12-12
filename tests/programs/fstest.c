/* fstest.exe <log file> <width> <height> <step…>: a Win32 GUI program for tests/fullscreen.sh (patch
 * 0028): a window that goes full screen at start in the ways programs do. The steps, in order:
 *   popup     creates the window, borderless (WS_POPUP), at 0,0 and <width>x<height>, hidden
 *   caption   creates it with a title bar and border, at 100,100, its client area <width>x<height>
 *   show      shows it and brings it forward
 *   mode      ChangeDisplaySettingsEx to <width>x<height> (CDS_FULLSCREEN)
 *   desktop   ChangeDisplaySettingsEx back to the desktop's mode
 *   pos       SetWindowPos to 0,0 <width>x<height>
 *   strip     takes the title bar and border off (SetWindowLong), without moving it
 *   wait      handles messages for half a second
 * Then it handles messages until it is closed. It logs the window after each step ("<step>: window
 * l,t,r,b client x,y,w,h screen w,h") and once a second, and each mouse button press with the
 * message's client position, ClientToScreen of it and GetCursorPos. It paints a grid with numbers.
 * Build: x86_64-w64-mingw32-gcc -O2 -mwindows -o fstest.exe tests/programs/fstest.c -lgdi32 */
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *log_path;
static HWND window;
static int width, height;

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

static void log_window(const char *when)
{
    RECT w, c;
    POINT p = {0, 0};

    GetWindowRect(window, &w);
    GetClientRect(window, &c);
    ClientToScreen(window, &p);
    log_line("%s: window %ld,%ld,%ld,%ld client %ld,%ld,%ld,%ld screen %d,%d", when, w.left, w.top, w.right,
             w.bottom, p.x, p.y, c.right, c.bottom, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg)
    {
    case WM_LBUTTONDOWN:
    {
        POINT p = { (short)LOWORD(lp), (short)HIWORD(lp) }, s = p, c;
        ClientToScreen(hwnd, &s);
        GetCursorPos(&c);
        log_line("click client %ld,%ld screen %ld,%ld cursor %ld,%ld", p.x, p.y, s.x, s.y, c.x, c.y);
        return 0;
    }
    case WM_TIMER:
        log_window("now");
        return 0;
    case WM_WINDOWPOSCHANGED:
    {
        WINDOWPOS *pos = (WINDOWPOS *)lp;
        log_line("poschanged %d,%d %dx%d flags %x", pos->x, pos->y, pos->cx, pos->cy, pos->flags);
        break;
    }
    case WM_DISPLAYCHANGE:
        log_line("displaychange %d,%d", LOWORD(lp), HIWORD(lp));
        break;
    case WM_PAINT:
    {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        RECT r;
        char text[16];
        int y;

        GetClientRect(hwnd, &r);
        FillRect(dc, &r, (HBRUSH)GetStockObject(WHITE_BRUSH));
        for (y = 0; y < r.bottom; y += 50)
        {
            MoveToEx(dc, 0, y, NULL);
            LineTo(dc, r.right, y);
            TextOutA(dc, 100, y + 2, text, sprintf(text, "%d", y));
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

static void pump(DWORD ms)
{
    DWORD end = GetTickCount() + ms;
    MSG msg;

    while ((int)(end - GetTickCount()) > 0)
    {
        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        MsgWaitForMultipleObjects(0, NULL, FALSE, 20, QS_ALLINPUT);
    }
}

static void create(BOOL caption)
{
    RECT r = { 0, 0, width, height };
    DWORD style = caption ? WS_OVERLAPPEDWINDOW : WS_POPUP;

    if (caption)
    {
        AdjustWindowRect(&r, style, FALSE);
        OffsetRect(&r, 100 - r.left, 100 - r.top);
    }
    window = CreateWindowA("ferry_fstest", "Ferry full screen test", style, r.left, r.top,
                           r.right - r.left, r.bottom - r.top, 0, 0, GetModuleHandleA(NULL), 0);
}

static void set_mode(BOOL on)
{
    DEVMODEA dm = { .dmSize = sizeof(dm), .dmFields = DM_PELSWIDTH | DM_PELSHEIGHT,
                    .dmPelsWidth = width, .dmPelsHeight = height };
    log_line("ChangeDisplaySettings %ld", ChangeDisplaySettingsExA(NULL, on ? &dm : NULL, 0, on ? CDS_FULLSCREEN : 0, NULL));
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmdline, int show)
{
    WNDCLASSA wc = { .lpfnWndProc = wndproc, .hInstance = inst, .lpszClassName = "ferry_fstest" };
    MSG msg;
    int i;

    if (__argc < 5) return 2;
    log_path = __argv[1];
    width = atoi(__argv[2]);
    height = atoi(__argv[3]);
    SetProcessDPIAware();
    wc.hCursor = LoadCursorA(0, (LPCSTR)IDC_ARROW);
    RegisterClassA(&wc);

    for (i = 4; i < __argc; i++)
    {
        const char *step = __argv[i];
        if (!strcmp(step, "popup")) create(FALSE);
        else if (!strcmp(step, "caption")) create(TRUE);
        else if (!strcmp(step, "show")) { ShowWindow(window, SW_SHOW); SetForegroundWindow(window); UpdateWindow(window); }
        else if (!strcmp(step, "mode")) set_mode(TRUE);
        else if (!strcmp(step, "desktop")) set_mode(FALSE);
        else if (!strcmp(step, "pos")) SetWindowPos(window, 0, 0, 0, width, height, SWP_NOZORDER | SWP_FRAMECHANGED);
        else if (!strcmp(step, "strip")) SetWindowLongA(window, GWL_STYLE, WS_POPUP | (GetWindowLongA(window, GWL_STYLE) & WS_VISIBLE));
        else if (!strcmp(step, "wait")) pump(500);
        else return 2;
        if (window) log_window(step);
    }
    SetTimer(window, 1, 1000, NULL);
    while (GetMessageA(&msg, 0, 0, 0) > 0)
    {
        TranslateMessage(&msg);
        DispatchMessageA(&msg);
    }
    return 0;
}
