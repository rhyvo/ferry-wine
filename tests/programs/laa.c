/* laa.exe: a 32-bit console program for tests/laa.sh. It prints GlobalMemoryStatus's total
 * virtual memory, e.g. TOTAL_VIRTUAL=0x7ffe0000, then reserves 256 MB blocks until VirtualAlloc
 * fails and prints the highest address it got, e.g. MAX_ADDRESS=0x7ffeffff.
 * Above 0x80000000 means the process is large address aware (up to 4 GB under WoW64). */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    const SIZE_T block = 256 * 1024 * 1024;
    ULONG_PTR max = 0;
    MEMORYSTATUS status;
    char *p;

    status.dwLength = sizeof(status);
    GlobalMemoryStatus(&status);
    printf("TOTAL_VIRTUAL=0x%08lx\n", (unsigned long)status.dwTotalVirtual);

    while ((p = VirtualAlloc(NULL, block, MEM_RESERVE, PAGE_NOACCESS)))
        if ((ULONG_PTR)p + block - 1 > max) max = (ULONG_PTR)p + block - 1;
    printf("MAX_ADDRESS=0x%08lx\n", (unsigned long)max);
    return 0;
}
