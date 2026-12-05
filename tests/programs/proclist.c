/* proclist.exe: a 64-bit console program for tests/steam-window.sh. For every process in the
 * Wine prefix it prints "pid<TAB>exe<TAB>command line", the whole command line read from that
 * process's own memory (PEB -> RTL_USER_PROCESS_PARAMETERS). Wine 11.23 can't give another
 * process's command line any other way: wmic returns only its own, and
 * NtQueryInformationProcess(ProcessCommandLineInformation) isn't implemented.
 * Build: x86_64-w64-mingw32-gcc -O2 -o proclist.exe tests/programs/proclist.c -lntdll */
#include <windows.h>
#include <winternl.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdlib.h>

#define PROCESS_PARAMS_FLAG_NORMALIZED 0x1   /* Wine's winternl.h; mingw's lacks it */

static void print_cmdline(DWORD pid, const WCHAR *exe)
{
    PROCESS_BASIC_INFORMATION pbi;
    RTL_USER_PROCESS_PARAMETERS params;
    PEB peb;
    ULONG flags;
    USHORT len;
    WCHAR *buf;
    BYTE *addr;
    NTSTATUS status;
    HANDLE h = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid);

    if (!h) { printf("%lu\t%ls\t<OpenProcess error %lu>\n", pid, exe, GetLastError()); return; }
    if ((status = NtQueryInformationProcess(h, ProcessBasicInformation, &pbi, sizeof(pbi), NULL)))
        printf("%lu\t%ls\t<NtQueryInformationProcess status 0x%08lx>\n", pid, exe, status);
    else if (!ReadProcessMemory(h, pbi.PebBaseAddress, &peb, sizeof(peb), NULL))
        printf("%lu\t%ls\t<PEB read error %lu>\n", pid, exe, GetLastError());
    else if (!ReadProcessMemory(h, peb.ProcessParameters, &params, sizeof(params), NULL))
        printf("%lu\t%ls\t<parameters read error %lu>\n", pid, exe, GetLastError());
    else
    {
        flags = *(ULONG *)(params.Reserved1 + 8);   /* RTL_USER_PROCESS_PARAMETERS.Flags */
        addr = (BYTE *)params.CommandLine.Buffer;
        if (!(flags & PROCESS_PARAMS_FLAG_NORMALIZED)) addr += (ULONG_PTR)peb.ProcessParameters;
        len = params.CommandLine.Length;   /* a USHORT: at most 64 KB */
        buf = calloc(len / sizeof(WCHAR) + 1, sizeof(WCHAR));
        if (buf && ReadProcessMemory(h, addr, buf, len, NULL))
            printf("%lu\t%ls\t%ls\n", pid, exe, buf);
        else
            printf("%lu\t%ls\t<command line read error %lu>\n", pid, exe, GetLastError());
        free(buf);
    }
    CloseHandle(h);
}

int main(void)
{
    PROCESSENTRY32W pe = { sizeof(pe) };
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);

    if (snap == INVALID_HANDLE_VALUE) { printf("<CreateToolhelp32Snapshot error %lu>\n", GetLastError()); return 1; }
    if (Process32FirstW(snap, &pe))
        do print_cmdline(pe.th32ProcessID, pe.szExeFile); while (Process32NextW(snap, &pe));
    CloseHandle(snap);
    return 0;
}
