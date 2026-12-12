/* quittest.exe <mode> <log file>: a Win32 GUI program for tests/quit.sh (patch 0027). Its window is
 * "Ferry quit test"; it appends WM_QUERYENDSESSION, WM_ENDSESSION <wParam>, WM_CLOSE, WM_DESTROY and
 * "key Q ctrl|alt" to the log file, one per line, "shown" once its window is up, "asking" and
 * "answer <button>" around a question, and "end" when it ends by itself. Unless the mode says so, it
 * agrees to WM_QUERYENDSESSION and closes on WM_CLOSE, as DefWindowProc does. The modes:
 *   plain     just that
 *   edit      asks "Save changes?" on WM_CLOSE only (Cancel stays open, any other answer closes)
 *   late      the same, but the question comes 2 seconds after WM_CLOSE
 *   box       the same as edit, in a message box without an owner
 *   panel     the same as edit, with a Save dialog (a Mac panel with FERRY_MAC_PANELS=on)
 *   open      has an owned question open before anything is asked
 *   openbox   has a message box without an owner open before anything is asked
 *   tray      hides its window on WM_CLOSE and goes on; takes 5 s to save on WM_ENDSESSION, then
 *             logs "saved"
 *   traybox   the same, but asks on WM_QUERYENDSESSION, in a message box without an owner
 *   traylate  hides its window on WM_CLOSE and asks 2 seconds later
 *   noclose   the same as edit, with a window without a working close button (CS_NOCLOSE)
 *   hidden    hides its window by itself a second after it shows
 *   owned     the same as edit, with a window owned by a hidden one
 *   owned0    the same, owned by a visible one of 0 x 0
 *   hidebox   hides its window on WM_CLOSE, then asks in a message box owned by it
 *   busy      a second after its window shows, saves for 5 s on another thread, with the window
 *             disabled, then logs "saved"
 *   twothread has a hidden window on a second thread that handles messages. On WM_CLOSE it hides its
 *             window, is busy for 4 s and asks in a message box without an owner
 *   stubborn  refuses WM_QUERYENDSESSION and ignores WM_CLOSE
 *   hang      stops handling messages a second after its window shows
 *   answer    no window of its own: presses the button of the open question whose id is the third
 *             argument (2: Cancel, 6: Yes)
 * Build: x86_64-w64-mingw32-gcc -O2 -mwindows -o quittest.exe tests/programs/quittest.c -lcomdlg32 */
#include <windows.h>
#include <commdlg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *mode, *log_path;

static void log_line(const char *text, int value)
{
    FILE *f = fopen(log_path, "a");
    if (!f) return;
    fprintf(f, value < 0 ? "%s\n" : "%s %d\n", text, value);
    fclose(f);
}

static BOOL is(const char *name) { return !strcmp(mode, name); }

static BOOL ask_save(HWND hwnd)
{
    int answer;

    log_line("asking", -1);
    answer = MessageBoxA(hwnd, "Save changes?", "Ferry quit question", MB_YESNOCANCEL);
    log_line("answer", answer);
    return answer != IDCANCEL;
}

static BOOL save_panel(HWND hwnd)
{
    char file[MAX_PATH] = "quit.txt";
    OPENFILENAMEA ofn = { .lStructSize = sizeof(ofn), .hwndOwner = hwnd, .lpstrFile = file, .nMaxFile = sizeof(file) };
    BOOL ret;

    log_line("asking", -1);
    ret = GetSaveFileNameA(&ofn);
    log_line("answer", ret);
    return ret;
}

static DWORD WINAPI save_thread(void *hwnd)
{
    Sleep(5000);
    log_line("saved", -1);
    EnableWindow(hwnd, TRUE);
    return 0;
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg)
    {
    case WM_QUERYENDSESSION:
        log_line("WM_QUERYENDSESSION", -1);
        if (is("stubborn")) return FALSE;
        if (is("traybox")) return ask_save(NULL);
        return TRUE;
    case WM_ENDSESSION:
        log_line("WM_ENDSESSION", wp);
        if (wp && is("tray")) { Sleep(5000); log_line("saved", -1); }
        return 0;
    case WM_CLOSE:
        log_line("WM_CLOSE", -1);
        if (is("stubborn")) return 0;
        if ((is("edit") || is("noclose") || is("owned") || is("owned0")) && !ask_save(hwnd)) return 0;
        if (is("hidebox")) { ShowWindow(hwnd, SW_HIDE); if (!ask_save(hwnd)) return 0; }
        if (is("twothread")) { ShowWindow(hwnd, SW_HIDE); Sleep(4000); if (!ask_save(NULL)) return 0; }
        if (is("box") && !ask_save(NULL)) return 0;
        if (is("panel") && !save_panel(hwnd)) return 0;
        if (is("late")) { SetTimer(hwnd, 2, 2000, NULL); return 0; }
        if (is("tray") || is("traybox")) { ShowWindow(hwnd, SW_HIDE); return 0; }
        if (is("traylate")) { ShowWindow(hwnd, SW_HIDE); SetTimer(hwnd, 2, 2000, NULL); return 0; }
        break;
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
        if (wp == 'Q') log_line(GetKeyState(VK_CONTROL) < 0 ? "key Q ctrl" : GetKeyState(VK_MENU) < 0 ? "key Q alt" : "key Q", -1);
        break;
    case WM_TIMER:
        KillTimer(hwnd, wp);
        if (is("hang")) { log_line("hung", -1); Sleep(INFINITE); }
        if (is("open")) ask_save(hwnd);
        if (is("hidden")) ShowWindow(hwnd, SW_HIDE);
        if (is("busy")) { EnableWindow(hwnd, FALSE); CloseHandle(CreateThread(NULL, 0, save_thread, hwnd, 0, NULL)); }
        if (is("openbox")) ask_save(NULL);
        if (is("late") && ask_save(hwnd)) DestroyWindow(hwnd);
        if (is("traylate") && ask_save(NULL)) DestroyWindow(hwnd);
        break;
    case WM_DESTROY:
        log_line("WM_DESTROY", -1);
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

static DWORD WINAPI second_thread(void *arg)
{
    MSG msg;

    CreateWindowA("static", "second", WS_POPUP, 0, 0, 10, 10, 0, 0, 0, 0);
    while (GetMessageA(&msg, 0, 0, 0) > 0) DispatchMessageA(&msg);
    return 0;
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmdline, int show)
{
    WNDCLASSA wc = { .lpfnWndProc = wndproc, .hInstance = inst, .lpszClassName = "ferry_quittest" };
    HWND hwnd, owner = 0;
    MSG msg;

    if (__argc < 3) return 2;
    mode = __argv[1];
    log_path = __argv[2];
    if (is("answer"))
    {
        hwnd = FindWindowA("#32770", "Ferry quit question");
        return __argc != 4 || !hwnd || !PostMessageA(hwnd, WM_COMMAND, atoi(__argv[3]), 0);
    }

    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.hCursor = LoadCursorA(0, (LPCSTR)IDC_ARROW);
    if (is("noclose")) wc.style = CS_NOCLOSE;
    RegisterClassA(&wc);
    if (is("twothread")) CloseHandle(CreateThread(NULL, 0, second_thread, NULL, 0, NULL));
    if (is("owned") || is("owned0"))
        owner = CreateWindowA("static", "owner", WS_POPUP | (is("owned0") ? WS_VISIBLE : 0), 0, 0, 0, 0, 0, 0, inst, 0);
    hwnd = CreateWindowA("ferry_quittest", "Ferry quit test", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                         200, 200, 400, 300, owner, 0, inst, 0);
    SetForegroundWindow(hwnd);
    log_line("shown", -1);
    if (is("hang") || is("open") || is("openbox") || is("hidden") || is("busy")) SetTimer(hwnd, 1, 1000, NULL);
    while (GetMessageA(&msg, 0, 0, 0) > 0)
    {
        TranslateMessage(&msg);
        DispatchMessageA(&msg);
    }
    log_line("end", -1);
    return 0;
}
