/* cpucheck.exe: a 64-bit console program for tests/rosetta.sh (patch 0007). Each line is one check:
 *   ROSETTA=1|0           whether the CPU brand string is Rosetta 2's ("VirtualApple")
 *   CPUID_AVX=1|0         CPUID leaf 1: AVX and OSXSAVE both set
 *   XGETBV=0x...          XCR0 from the XGETBV instruction, or XGETBV=crash if it raised an exception
 *   MXCSR_EXCEPTION=0x... the MXCSR an exception handler sees, with 0xffc0 set beforehand
 *   MXCSR_AFTER_EXCEPTION=0x... the MXCSR after that exception returned
 *   MXCSR_SYSCALL=0x...   the MXCSR after a system call made with the syscall instruction (SIGSYS
 *                         path on macOS), with 0xffc0 set beforehand; "skip" if no syscall number
 *   SET_DEBUG_REGS=ok|fail SetThreadContext with CONTEXT_DEBUG_REGISTERS on another thread
 *   SET_DEBUG_REGS_SELF=ok|fail the same on the calling thread (wineserver sets them through Mach)
 * With the argument "knobs" it prints instead (patch 0019):
 *   NPROC=<n>             GetSystemInfo's processor count
 *   HEAP_ZEROED=1|0       whether reused process-heap blocks come back zeroed without HEAP_ZERO_MEMORY
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <cpuid.h>

#define TEST_MXCSR 0xffc0  /* round toward zero, flush-to-zero, denormals-are-zero, all masked */

static volatile LONG xgetbv_faulted;
static volatile DWORD seen_mxcsr;

static LONG CALLBACK handler(EXCEPTION_POINTERS *ep)
{
    DWORD code = ep->ExceptionRecord->ExceptionCode;
    BYTE *rip = (BYTE *)ep->ContextRecord->Rip;

    if (code == EXCEPTION_ILLEGAL_INSTRUCTION && rip[0] == 0x0f && rip[1] == 0x01 && rip[2] == 0xd0)
    {
        xgetbv_faulted = 1;
        ep->ContextRecord->Rip += 3;
        ep->ContextRecord->Rax = ep->ContextRecord->Rdx = 0;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code == EXCEPTION_BREAKPOINT)
    {
        seen_mxcsr = ep->ContextRecord->MxCsr;
        if (rip[0] == 0xcc) ep->ContextRecord->Rip += 1;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static unsigned int get_mxcsr(void)
{
    unsigned int v;
    __asm__ volatile("stmxcsr %0" : "=m"(v));
    return v;
}

static void set_mxcsr(unsigned int v)
{
    __asm__ volatile("ldmxcsr %0" :: "m"(v));
}

/* the syscall number of an ntdll function, from its stub's "mov $id,%eax" */
static int syscall_number(const char *name)
{
    BYTE *p = (BYTE *)GetProcAddress(GetModuleHandleA("ntdll.dll"), name);
    int i;

    if (!p) return -1;
    for (i = 0; i < 16; i++) if (p[i] == 0xb8) return *(int *)(p + i + 1);
    return -1;
}

static DWORD WINAPI idle_thread(void *arg)
{
    WaitForSingleObject((HANDLE)arg, INFINITE);
    return 0;
}

static int knobs(void)
{
    static char *blocks[1000];
    SYSTEM_INFO si;
    int i, j, zeroed = 1;

    GetSystemInfo(&si);
    printf("NPROC=%lu\n", si.dwNumberOfProcessors);
    for (i = 0; i < 1000; i++) memset(blocks[i] = HeapAlloc(GetProcessHeap(), 0, 256), 0xab, 256);
    for (i = 0; i < 1000; i++) HeapFree(GetProcessHeap(), 0, blocks[i]);
    for (i = 0; i < 1000; i++)
    {
        blocks[i] = HeapAlloc(GetProcessHeap(), 0, 256);
        for (j = 0; j < 256; j++) if (blocks[i][j]) zeroed = 0;
    }
    printf("HEAP_ZEROED=%d\n", zeroed);
    return 0;
}

int main(int argc, char **argv)
{
    unsigned int a, b, c, d, lo = 0, hi = 0, after;
    char brand[49] = "";
    int id, i;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc > 1 && !strcmp(argv[1], "knobs")) return knobs();
    AddVectoredExceptionHandler(1, handler);

    for (i = 0; i < 3; i++)
    {
        __cpuid(0x80000002 + i, a, b, c, d);
        memcpy(brand + 16 * i, &a, 4); memcpy(brand + 16 * i + 4, &b, 4);
        memcpy(brand + 16 * i + 8, &c, 4); memcpy(brand + 16 * i + 12, &d, 4);
    }
    printf("ROSETTA=%d\n", strstr(brand, "VirtualApple") != NULL);
    __cpuid(1, a, b, c, d);
    printf("CPUID_AVX=%d\n", (c & (1 << 28)) && (c & (1 << 27)));

    /* XGETBV with ecx = 0 */
    __asm__ volatile(".byte 0x0f, 0x01, 0xd0" : "=a"(lo), "=d"(hi) : "c"(0));
    if (xgetbv_faulted) printf("XGETBV=crash\n");
    else printf("XGETBV=0x%x\n", lo);

    /* MXCSR seen by an exception handler (int3) */
    set_mxcsr(TEST_MXCSR);
    __asm__ volatile("int3");
    after = get_mxcsr();
    set_mxcsr(0x1f80);
    printf("MXCSR_EXCEPTION=0x%lx\n", (unsigned long)seen_mxcsr);
    printf("MXCSR_AFTER_EXCEPTION=0x%x\n", after);

    /* MXCSR after a direct syscall (NtYieldExecution, no arguments) */
    if ((id = syscall_number("NtYieldExecution")) >= 0)
    {
        unsigned long long ret;
        set_mxcsr(TEST_MXCSR);
        __asm__ volatile("movq %%rcx,%%r10\n\tsyscall"
                         : "=a"(ret) : "a"((unsigned long long)id), "c"(0ULL)
                         : "rdx", "r8", "r9", "r10", "r11", "memory");
        after = get_mxcsr();
        set_mxcsr(0x1f80);
        printf("MXCSR_SYSCALL=0x%x\n", after);
    }
    else printf("MXCSR_SYSCALL=skip\n");

    /* debug registers on another thread */
    {
        HANDLE ev = CreateEventA(NULL, TRUE, FALSE, NULL);
        HANDLE th = CreateThread(NULL, 0, idle_thread, ev, 0, NULL);
        CONTEXT ctx;
        BOOL ok;

        Sleep(100);
        SuspendThread(th);
        memset(&ctx, 0, sizeof(ctx));
        ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
        ctx.Dr0 = (DWORD64)&seen_mxcsr;
        ctx.Dr7 = 0x1;  /* local enable, execute */
        ok = SetThreadContext(th, &ctx);
        printf("SET_DEBUG_REGS=%s\n", ok ? "ok" : "fail");
        if (!ok) printf("SET_DEBUG_REGS_ERROR=%lu\n", GetLastError());
        ctx.Dr0 = ctx.Dr7 = 0;
        SetThreadContext(th, &ctx);
        ResumeThread(th);
        SetEvent(ev);
        WaitForSingleObject(th, 5000);
    }
    /* debug registers on this thread */
    {
        CONTEXT ctx;
        BOOL ok;

        memset(&ctx, 0, sizeof(ctx));
        ctx.ContextFlags = CONTEXT_DEBUG_REGISTERS;
        ctx.Dr0 = (DWORD64)&seen_mxcsr;
        ctx.Dr7 = 0x1;  /* local enable, execute: never executed */
        ok = SetThreadContext(GetCurrentThread(), &ctx);
        printf("SET_DEBUG_REGS_SELF=%s\n", ok ? "ok" : "fail");
        if (!ok) printf("SET_DEBUG_REGS_SELF_ERROR=%lu\n", GetLastError());
        ctx.Dr0 = ctx.Dr7 = 0;
        SetThreadContext(GetCurrentThread(), &ctx);
    }
    printf("DONE\n");
    return 0;
}
