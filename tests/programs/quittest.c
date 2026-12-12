/* quittest.exe <mode> <log file>: a Win32 GUI program for tests/quit.sh (patch 0027). Its window is
 * "Ferry quit test"; it appends WM_QUERYENDSESSION, WM_ENDSESSION <wParam>, WM_CLOSE and WM_DESTROY
 * to the log file, one per line, "shown" once its window is up, "asking" and "answer <button>" around a
 * question, and "end" when it ends by itself. The modes:
 *   agree     agrees to WM_QUERYENDSESSION
 *   refuse    refuses it, closes on WM_CLOSE
 *   save      refuses it, asks "Save changes?" on WM_CLOSE (Cancel stays open, any other answer closes)
 *   ask       asks "Save changes?" on WM_QUERYENDSESSION itself (Cancel refuses)
 *   stubborn  refuses it and ignores WM_CLOSE
 *   silent    agrees, but a hidden window of another, hung thread never answers; closes on WM_CLOSE
 *   hang      stops handling messages a second after its window shows
 *   answer    no window of its own: presses the button of the open question whose id is the third
 *             argument (2: Cancel, 6: Yes)
 * Build: x86_64-w64-mingw32-gcc -O2 -mwindows -o quittest.exe tests/programs/quittest.c */
#include <windows.h>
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

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg)
    {
    case WM_QUERYENDSESSION:
        log_line("WM_QUERYENDSESSION", -1);
        if (is("refuse") || is("save") || is("stubborn")) return FALSE;
        if (is("ask")) return ask_save(hwnd);
        return TRUE;
    case WM_ENDSESSION:
        log_line("WM_ENDSESSION", wp);
        return 0;
    case WM_CLOSE:
        log_line("WM_CLOSE", -1);
        if (is("stubborn")) return 0;
        if (is("save") && !ask_save(hwnd)) return 0;
        break;
    case WM_TIMER:
        if (is("hang")) { log_line("hung", -1); Sleep(INFINITE); }
        break;
    case WM_DESTROY:
        log_line("WM_DESTROY", -1);
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

static DWORD WINAPI hung_thread(void *arg)
{
    CreateWindowA("static", "hung", WS_POPUP, 0, 0, 10, 10, 0, 0, 0, 0);
    SetEvent(arg);
    Sleep(INFINITE);
    return 0;
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmdline, int show)
{
    WNDCLASSA wc = { .lpfnWndProc = wndproc, .hInstance = inst, .lpszClassName = "ferry_quittest" };
    HWND hwnd;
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
    RegisterClassA(&wc);
    if (is("silent"))
    {
        HANDLE ready = CreateEventA(NULL, TRUE, FALSE, NULL);
        CloseHandle(CreateThread(NULL, 0, hung_thread, ready, 0, NULL));
        WaitForSingleObject(ready, INFINITE);
    }
    hwnd = CreateWindowA("ferry_quittest", "Ferry quit test", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                         200, 200, 400, 300, 0, 0, inst, 0);
    SetForegroundWindow(hwnd);
    log_line("shown", -1);
    if (is("hang")) SetTimer(hwnd, 1, 1000, NULL);
    while (GetMessageA(&msg, 0, 0, 0) > 0)
    {
        TranslateMessage(&msg);
        DispatchMessageA(&msg);
    }
    log_line("end", -1);
    return 0;
}
