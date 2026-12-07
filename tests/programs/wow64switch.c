/* wow64switch.exe: a 32-bit console program for tests/rosetta.sh (patch 0008). Two threads make
 * system calls in a loop, so they keep switching between 32- and 64-bit code (WoW64), while the
 * main thread suspends each of them, reads its context and resumes it, 10,000 times in all: a
 * suspension is a SIGUSR1, which could land in the middle of a switch. Prints
 * SWITCH_OK suspends=10000 calls=<n> at the end, or nothing if the process crashed or hung.
 * With the argument "ldt" it instead sets a 16-bit LDT data segment with NtSetLdtEntries (patch
 * 0018) and prints LDT_STATUS=0x<status>; nothing if it hung. */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define SUSPENDS 10000

static volatile LONG stop;
static volatile LONG calls;

static DWORD WINAPI worker(void *arg)
{
    HANDLE ev = (HANDLE)arg;

    while (!stop)
    {
        WaitForSingleObject(ev, 0);  /* one system call: 32 -> 64 -> 32 */
        SwitchToThread();            /* another one */
        InterlockedAdd(&calls, 2);
    }
    return 0;
}

static int set_ldt(void)
{
    LONG (WINAPI *pNtSetLdtEntries)(ULONG, ULONG, ULONG, ULONG, ULONG, ULONG) =
        (void *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtSetLdtEntries");
    LDT_ENTRY entry = { 0 };
    LONG status;

    if (!pNtSetLdtEntries) { printf("no NtSetLdtEntries\n"); return 1; }
    entry.LimitLow = 0xffff;
    entry.HighWord.Bits.Type = 0x12;  /* data, read/write */
    entry.HighWord.Bits.Pres = 1;
    entry.HighWord.Bits.Dpl = 3;      /* 16-bit (Default_Big = 0) */
    status = pNtSetLdtEntries(0x0f, ((DWORD *)&entry)[0], ((DWORD *)&entry)[1], 0, 0, 0);
    printf("LDT_STATUS=0x%08lx\n", status);
    return 0;
}

int main(int argc, char **argv)
{
    HANDLE ev = CreateEventA(NULL, TRUE, FALSE, NULL);
    HANDLE th[2];
    CONTEXT ctx;
    int i;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc > 1 && !strcmp(argv[1], "ldt")) return set_ldt();
    for (i = 0; i < 2; i++) th[i] = CreateThread(NULL, 0, worker, ev, 0, NULL);
    for (i = 0; i < SUSPENDS; i++)
    {
        HANDLE t = th[i & 1];

        if (SuspendThread(t) == (DWORD)-1) { printf("SuspendThread failed %lu\n", GetLastError()); return 1; }
        ctx.ContextFlags = CONTEXT_FULL;
        if (!GetThreadContext(t, &ctx)) { printf("GetThreadContext failed %lu\n", GetLastError()); return 1; }
        ResumeThread(t);
        if (!(i % 1000)) printf("progress %d calls=%ld\n", i, calls);
    }
    stop = 1;
    WaitForMultipleObjects(2, th, TRUE, 30000);
    printf("SWITCH_OK suspends=%d calls=%ld\n", SUSPENDS, calls);
    return 0;
}
