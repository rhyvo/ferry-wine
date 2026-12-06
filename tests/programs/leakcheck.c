/* leakcheck.exe: short-lived processes for tests/msync-leak.sh, like a launcher's helpers.
 *
 *   leakcheck.exe hold <name>       creates <name>-ev/-mx/-sem/-stop and waits on <name>-stop
 *   leakcheck.exe round <name> <k>  one helper: uses the holder's objects and 40 objects of its own
 *                                   (events, mutexes, semaphores; single, any and all waits, an
 *                                   abandoned mutex, one mutex still owned at exit), then exits;
 *                                   odd k exit without closing anything, as many programs do
 *   leakcheck.exe stop <name>       sets <name>-stop
 * Prints "ROUND OK" / "HOLD OK", or "LEAKCHECK FAIL <what>" and exits 1. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static int failed;
static void fail(const char *what, DWORD r)
{
    printf("LEAKCHECK FAIL %s (%#lx, error %lu)\n", what, r, GetLastError());
    failed = 1;
}

static HANDLE named(const char *kind, const char *name, const char *suffix)
{
    char full[128];
    sprintf(full, "%s-%s", name, suffix);
    if (!strcmp(kind, "event")) return CreateEventA(NULL, TRUE, FALSE, full);
    if (!strcmp(kind, "mutex")) return CreateMutexA(NULL, FALSE, full);
    return CreateSemaphoreA(NULL, 1, 1, full);
}

static DWORD WINAPI owner_exits(void *mutex)
{
    WaitForSingleObject(mutex, INFINITE);
    return 0;   /* abandons it */
}

static int round_main(const char *name, int k)
{
    HANDLE ev[20], mx[10], sem[10], shared[3], t, kept;
    DWORD r;
    int i;

    shared[0] = named("event", name, "ev");
    shared[1] = named("mutex", name, "mx");
    shared[2] = named("semaphore", name, "sem");
    for (i = 0; i < 3; i++) if (!shared[i]) fail("open shared", 0);
    if ((r = WaitForSingleObject(shared[0], 0)) != WAIT_TIMEOUT) fail("shared event", r);
    if ((r = WaitForMultipleObjects(2, shared + 1, TRUE, 5000)) != WAIT_OBJECT_0) fail("shared wait-all", r);
    ReleaseMutex(shared[1]);
    ReleaseSemaphore(shared[2], 1, NULL);

    for (i = 0; i < 20; i++) ev[i] = CreateEventA(NULL, i & 1, FALSE, NULL);
    for (i = 0; i < 10; i++) mx[i] = CreateMutexA(NULL, FALSE, NULL);
    for (i = 0; i < 10; i++) sem[i] = CreateSemaphoreA(NULL, 0, 5, NULL);

    SetEvent(ev[k % 20]);
    if ((r = WaitForMultipleObjects(20, ev, FALSE, 5000)) != WAIT_OBJECT_0 + k % 20) fail("wait-any", r);
    for (i = 0; i < 10; i++) ReleaseSemaphore(sem[i], 1, NULL);
    if ((r = WaitForMultipleObjects(10, sem, TRUE, 5000)) != WAIT_OBJECT_0) fail("wait-all", r);
    for (i = 0; i < 10; i++)
    {
        if ((r = WaitForSingleObject(mx[i], 5000)) != WAIT_OBJECT_0) fail("mutex", r);
        ReleaseMutex(mx[i]);
    }
    if ((r = WaitForSingleObjectEx(sem[0], 1, TRUE)) != WAIT_TIMEOUT) fail("timeout", r);   /* taken by the wait-all */

    t = CreateThread(NULL, 0, owner_exits, mx[0], 0, NULL);
    WaitForSingleObject(t, 5000);
    if ((r = WaitForSingleObject(mx[0], 5000)) != WAIT_ABANDONED_0) fail("abandoned", r);
    kept = mx[1];
    if ((r = WaitForSingleObject(kept, 5000)) != WAIT_OBJECT_0) fail("kept", r);   /* still owned at exit */

    if (!(k & 1))
    {
        CloseHandle(t);
        for (i = 0; i < 20; i++) CloseHandle(ev[i]);
        for (i = 0; i < 10; i++) { CloseHandle(mx[i]); CloseHandle(sem[i]); }
        for (i = 0; i < 3; i++) CloseHandle(shared[i]);
    }
    if (failed) return 1;
    printf("ROUND OK\n");
    return 0;
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc == 3 && !strcmp(argv[1], "hold"))
    {
        HANDLE stop = named("event", argv[2], "stop");
        HANDLE ev = named("event", argv[2], "ev"), mx = named("mutex", argv[2], "mx"), sem = named("semaphore", argv[2], "sem");
        DWORD r;
        if (!stop || !ev || !mx || !sem) { fail("create", 0); return 1; }
        printf("HOLD OK\n");
        if ((r = WaitForSingleObject(stop, INFINITE)) != WAIT_OBJECT_0) { fail("hold", r); return 1; }
        return 0;
    }
    if (argc == 4 && !strcmp(argv[1], "round")) return round_main(argv[2], atoi(argv[3]));
    if (argc == 3 && !strcmp(argv[1], "stop"))
    {
        HANDLE stop = named("event", argv[2], "stop");
        return stop && SetEvent(stop) ? 0 : 1;
    }
    printf("Usage: leakcheck.exe hold|round|stop <name> [k]\n");
    return 2;
}
