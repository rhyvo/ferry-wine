/* wow64switch.exe: a 32-bit console program for tests/rosetta.sh (patch 0008). Two threads make
 * system calls in a loop, so they keep switching between 32- and 64-bit code (WoW64), while the
 * main thread suspends each of them, reads its context and resumes it, 10,000 times in all: a
 * suspension is a SIGUSR1, which could land in the middle of a switch. Prints
 * SWITCH_OK suspends=10000 calls=<n> at the end, or nothing if the process crashed or hung.
 * With the argument "ldt" it instead sets a flat 32-bit, then a 16-bit LDT data segment with
 * NtSetLdtEntries (patch 0018), printing LDT32_STATUS / LDT16_STATUS=0x<status> (nothing if it
 * hung) and, when set, LDT32_READBACK / LDT16_READBACK=ok|bad from GetThreadSelectorEntry. */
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

/* sets a data segment at sel, flat 32-bit (base 0, 4 GB) or 16-bit (64 KB), and reads it back */
static void set_ldt_entry(const char *name, WORD sel, BOOL big)
{
    LONG (WINAPI *pNtSetLdtEntries)(ULONG, ULONG, ULONG, ULONG, ULONG, ULONG) =
        (void *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtSetLdtEntries");
    LDT_ENTRY entry = { 0 }, back;
    LONG status;

    entry.LimitLow = 0xffff;
    entry.HighWord.Bits.Type = 0x13;  /* data, read/write, accessed */
    entry.HighWord.Bits.Pres = 1;
    entry.HighWord.Bits.Dpl = 3;
    entry.HighWord.Bits.Default_Big = big;
    entry.HighWord.Bits.Granularity = big;
    entry.HighWord.Bits.LimitHi = big ? 0xf : 0;
    status = pNtSetLdtEntries(sel, ((DWORD *)&entry)[0], ((DWORD *)&entry)[1], 0, 0, 0);
    printf("%s_STATUS=0x%08lx\n", name, status);
    if (!status)
        printf("%s_READBACK=%s\n", name, GetThreadSelectorEntry(GetCurrentThread(), sel, &back) &&
               back.LimitLow == entry.LimitLow && back.HighWord.Bits.Pres &&
               back.HighWord.Bits.Default_Big == big && (back.HighWord.Bits.Type & 0x1e) == 0x12 ? "ok" : "bad");
}

/* high slots, away from the entries Wine allocates from the bottom */
static int set_ldt(void)
{
    set_ldt_entry("LDT32", (8000 << 3) | 7, TRUE);
    set_ldt_entry("LDT16", (8001 << 3) | 7, FALSE);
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
