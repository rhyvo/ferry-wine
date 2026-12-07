/* xprocwrite.exe: a 64-bit console program for tests/rosetta.sh (patch 0014). It starts a copy of
 * itself, which makes a small function returning 1 in executable memory and runs it many times
 * (so Rosetta 2 has translated it). The parent then changes it to return 2 with
 * WriteProcessMemory, as launchers, overlays and mod loaders patch other processes, and the child
 * runs it again. Prints XPROC_WRITE=<what the child got after the write>: 2 is right, 1 means the
 * child still ran the old code. */
#include <windows.h>
#include <stdio.h>

struct shared
{
    BYTE *code;
    int before, after;
};

int main(int argc, char **argv)
{
    HANDLE map = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, 4096, "xprocwrite-map");
    HANDLE ready = CreateEventA(NULL, FALSE, FALSE, "xprocwrite-ready");
    HANDLE go = CreateEventA(NULL, FALSE, FALSE, "xprocwrite-go");
    HANDLE done = CreateEventA(NULL, FALSE, FALSE, "xprocwrite-done");
    struct shared *sh = MapViewOfFile(map, FILE_MAP_ALL_ACCESS, 0, 0, 0);
    int i;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc > 1 && !strcmp(argv[1], "child"))
    {
        BYTE *p = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        int (*func)(void) = (void *)p;
        DWORD old;
        volatile int r = 0;

        p[0] = 0xb8; *(int *)(p + 1) = 1; p[5] = 0xc3;  /* mov $1,%eax; ret */
        VirtualProtect(p, 4096, PAGE_EXECUTE_READ, &old);
        FlushInstructionCache(GetCurrentProcess(), p, 6);
        for (i = 0; i < 100000; i++) r += func();
        sh->code = p;
        sh->before = func();
        SetEvent(ready);
        WaitForSingleObject(go, 30000);
        sh->after = func();
        SetEvent(done);
        return 0;
    }
    else
    {
        STARTUPINFOA si = { sizeof(si) };
        PROCESS_INFORMATION pi;
        char cmd[MAX_PATH + 16], self[MAX_PATH];
        int two = 2;
        SIZE_T written = 0;

        GetModuleFileNameA(NULL, self, sizeof(self));
        snprintf(cmd, sizeof(cmd), "\"%s\" child", self);
        if (!CreateProcessA(self, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
        {
            printf("CreateProcess failed %lu\n", GetLastError());
            return 1;
        }
        if (WaitForSingleObject(ready, 60000)) { printf("child not ready\n"); return 1; }
        if (!WriteProcessMemory(pi.hProcess, sh->code + 1, &two, sizeof(two), &written) || written != sizeof(two))
            printf("WriteProcessMemory failed %lu\n", GetLastError());
        SetEvent(go);
        if (WaitForSingleObject(done, 60000)) { printf("child didn't finish\n"); return 1; }
        WaitForSingleObject(pi.hProcess, 10000);
        printf("BEFORE=%d\nXPROC_WRITE=%d\n", sh->before, sh->after);
        return 0;
    }
}
