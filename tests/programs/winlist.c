/* winlist.exe: a 64-bit console program for tests/steam-window.sh. Prints the Windows version
 * the prefix reports, then every top-level window and its children, one per line:
 * hwnd, owner pid, parent, WS_CHILD, WS_EX_LAYERED, the Chromium.WindowTranslucent property,
 * visibility, size, class and title.
 * Build: x86_64-w64-mingw32-gcc -O2 -o winlist.exe tests/programs/winlist.c -lntdll */
#include <windows.h>
#include <winternl.h>
#include <stdio.h>

NTSTATUS NTAPI RtlGetVersion(RTL_OSVERSIONINFOW *);

static BOOL CALLBACK print_window(HWND hwnd, LPARAM depth)
{
    WCHAR cls[128] = L"", title[128] = L"";
    DWORD pid = 0;
    RECT r = { 0 };
    LONG style = GetWindowLongW(hwnd, GWL_STYLE), exstyle = GetWindowLongW(hwnd, GWL_EXSTYLE);

    GetClassNameW(hwnd, cls, ARRAYSIZE(cls));
    GetWindowTextW(hwnd, title, ARRAYSIZE(title));
    GetWindowThreadProcessId(hwnd, &pid);
    GetWindowRect(hwnd, &r);
    printf("%*shwnd=%p pid=%lu parent=%p child=%d layered=%d translucent=%p visible=%d %ldx%ld class=%ls title=%ls\n",
           (int)depth * 2, "", hwnd, pid, GetAncestor(hwnd, GA_PARENT), !!(style & WS_CHILD),
           !!(exstyle & WS_EX_LAYERED), GetPropW(hwnd, L"Chromium.WindowTranslucent"),
           !!(style & WS_VISIBLE), r.right - r.left, r.bottom - r.top, cls, title);
    if (!depth) EnumChildWindows(hwnd, print_window, depth + 1);   /* every descendant, one level of indent */
    return TRUE;
}

int main(void)
{
    RTL_OSVERSIONINFOW v = { sizeof(v) };

    RtlGetVersion(&v);
    printf("windows=%lu.%lu.%lu\n", v.dwMajorVersion, v.dwMinorVersion, v.dwBuildNumber);
    EnumWindows(print_window, 0);
    return 0;
}
