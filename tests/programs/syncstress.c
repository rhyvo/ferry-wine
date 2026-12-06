/* syncstress.exe: a stress test of Windows synchronization for tests/msync.sh.
 *
 *   syncstress.exe <seconds> <threads> <processes> [child.exe]
 *
 * Starts <processes> - 1 child processes (every other one from [child.exe] if given, e.g. the
 * 32-bit build, so 32- and 64-bit programs share the objects), each with <threads> worker threads.
 * For <seconds>, every worker picks operations at random on objects shared by all processes and
 * checks each result against what Windows guarantees:
 *   - a named mutex guards a field in shared memory: it never has two owners;
 *   - a named semaphore (count 3) never lets more than 3 threads in;
 *   - a named auto-reset event used as a token never wakes two waiters;
 *   - WaitForMultipleObjects any/all over those, all-or-nothing for "all";
 *   - recursive mutexes, abandoned mutexes (thread exits owning it) alone and in any/all waits;
 *   - 64 events: a wait-any returns exactly the one that was set, wait-all only when all are;
 *   - timeouts: an unsignaled wait times out, and not early;
 *   - alertable waits: APCs queued by another thread all run, once, in the right thread;
 *   - SignalObjectAndWait ping-pong between two threads strictly alternates;
 *   - MsgWaitForMultipleObjects: every posted message arrives;
 *   - waits on thread and process handles.
 * Every wait has a long timeout, so a lost wake-up shows as a failure instead of a hang.
 * Prints "SYNCSTRESS OK ops=<n>" (n = checked operations in all processes), or "SYNCSTRESS FAIL
 * <what>" for the first wrong result and exits 1. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>

#define MAX_THREADS 32
#define MAX_PROCS   16
#define LONG_WAIT   30000   /* ms: anything longer is a lost wake-up */
#define SEM_MAX     3

struct shared
{
    volatile LONG stop;                   /* set on the deadline or the first failure */
    volatile LONG failed;
    volatile LONG mutex_owner;            /* guarded by the named mutex */
    volatile LONG sem_inside;             /* threads inside the semaphore */
    volatile LONG token_owner;            /* guarded by the token event */
    volatile LONGLONG ops[MAX_PROCS];
    char message[256];
};

static struct shared *sh;
static int proc_index, nthreads;
static ULONGLONG deadline;
static HANDLE mutex, sem, token;          /* shared by every process */

static void fail(const char *fmt, ...)
{
    va_list args;
    if (InterlockedCompareExchange(&sh->failed, 1, 0) == 0)
    {
        va_start(args, fmt);
        _vsnprintf(sh->message, sizeof(sh->message) - 1, fmt, args);
        va_end(args);
        printf("SYNCSTRESS FAIL [process %d] %s\n", proc_index, sh->message);
        fflush(stdout);
    }
    sh->stop = 1;
}

static BOOL stopping(void) { return sh->stop || GetTickCount64() >= deadline; }

static unsigned int rnd(unsigned int *state)
{
    unsigned int x = *state;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return *state = x;
}

/* ---- per-worker state ------------------------------------------------------------------- */

struct worker
{
    int index;
    HANDLE thread;
    unsigned int seed;
    LONGLONG ops;
    volatile LONG apcs_queued, apcs_run;
    DWORD tid;
    HANDLE events[64];                    /* private auto-reset events for the 64-object waits */
    HANDLE manual[64];                    /* private manual-reset events */
};

static struct worker workers[MAX_THREADS];
static HANDLE apc_sender_done;

static void CALLBACK apc_func(ULONG_PTR arg)
{
    struct worker *w = (struct worker *)arg;
    if (GetCurrentThreadId() != w->tid) fail("APC for thread %lu ran in thread %lu", w->tid, GetCurrentThreadId());
    InterlockedIncrement(&w->apcs_run);
}

/* wait: like WaitForMultipleObjectsEx, but retries after APCs (alertable) and fails on a timeout. */
static DWORD wait(struct worker *w, DWORD count, const HANDLE *handles, BOOL all, const char *what)
{
    BOOL alertable = (rnd(&w->seed) & 3) == 0;
    DWORD r;
    for (;;)
    {
        r = WaitForMultipleObjectsEx(count, handles, all, LONG_WAIT, alertable);
        if (r != WAIT_IO_COMPLETION) break;
        if (stopping()) return WAIT_TIMEOUT;
    }
    if (r == WAIT_TIMEOUT) { if (!stopping()) fail("%s: no wake-up in %d ms", what, LONG_WAIT); }
    else if (r == WAIT_FAILED) fail("%s: wait failed, error %lu", what, GetLastError());
    return r;
}

/* The checks done while holding each shared object. */
static void enter_mutex(struct worker *w, const char *what)
{
    LONG me = proc_index * 1000 + w->index + 1, prev;
    if ((prev = InterlockedCompareExchange(&sh->mutex_owner, me, 0)) != 0) fail("%s: mutex already owned by %ld", what, prev);
}
static void leave_mutex(struct worker *w, const char *what)
{
    LONG me = proc_index * 1000 + w->index + 1;
    if (InterlockedCompareExchange(&sh->mutex_owner, 0, me) != me) fail("%s: mutex owner changed while held", what);
    if (!ReleaseMutex(mutex)) fail("%s: ReleaseMutex failed, error %lu", what, GetLastError());
}
static void enter_sem(const char *what)
{
    LONG n = InterlockedIncrement(&sh->sem_inside);
    if (n > SEM_MAX) fail("%s: %ld threads inside a semaphore of %d", what, n, SEM_MAX);
}
static void leave_sem(const char *what)
{
    LONG prev = -1;
    InterlockedDecrement(&sh->sem_inside);
    if (!ReleaseSemaphore(sem, 1, &prev)) fail("%s: ReleaseSemaphore failed, error %lu", what, GetLastError());
    else if (prev < 0 || prev >= SEM_MAX) fail("%s: ReleaseSemaphore previous count %ld", what, prev);
}
static void enter_token(struct worker *w, const char *what)
{
    LONG me = proc_index * 1000 + w->index + 1, prev;
    if ((prev = InterlockedCompareExchange(&sh->token_owner, me, 0)) != 0) fail("%s: token event woke two waiters (%ld)", what, prev);
}
static void leave_token(struct worker *w, const char *what)
{
    LONG me = proc_index * 1000 + w->index + 1;
    if (InterlockedCompareExchange(&sh->token_owner, 0, me) != me) fail("%s: token owner changed while held", what);
    if (!SetEvent(token)) fail("%s: SetEvent failed, error %lu", what, GetLastError());
}
static void hold(struct worker *w) { if (rnd(&w->seed) & 1) SwitchToThread(); }

/* ---- operations ------------------------------------------------------------------------ */

static void op_mutex(struct worker *w)
{
    if (wait(w, 1, &mutex, FALSE, "mutex") != WAIT_OBJECT_0) return;
    enter_mutex(w, "mutex");
    if (rnd(&w->seed) & 1)   /* recursion */
    {
        if (WaitForSingleObject(mutex, 0) != WAIT_OBJECT_0) fail("recursive mutex wait failed");
        else if (!ReleaseMutex(mutex)) fail("recursive ReleaseMutex failed");
    }
    hold(w);
    leave_mutex(w, "mutex");
    if (ReleaseMutex(mutex) || GetLastError() != ERROR_NOT_OWNER) fail("ReleaseMutex of a released mutex succeeded");
}

static void op_semaphore(struct worker *w)
{
    if (wait(w, 1, &sem, FALSE, "semaphore") != WAIT_OBJECT_0) return;
    enter_sem("semaphore");
    hold(w);
    leave_sem("semaphore");
}

static void op_token(struct worker *w)
{
    if (wait(w, 1, &token, FALSE, "token") != WAIT_OBJECT_0) return;
    enter_token(w, "token");
    hold(w);
    leave_token(w, "token");
}

static void op_wait_any(struct worker *w)
{
    HANDLE h[3] = { mutex, sem, token };
    DWORD r = wait(w, 3, h, FALSE, "wait-any");
    switch (r)
    {
    case WAIT_OBJECT_0:     enter_mutex(w, "wait-any"); hold(w); leave_mutex(w, "wait-any"); break;
    case WAIT_OBJECT_0 + 1: enter_sem("wait-any"); hold(w); leave_sem("wait-any"); break;
    case WAIT_OBJECT_0 + 2: enter_token(w, "wait-any"); hold(w); leave_token(w, "wait-any"); break;
    case WAIT_TIMEOUT: case WAIT_FAILED: break;
    default: fail("wait-any returned %#lx", r);
    }
}

static void op_wait_all(struct worker *w)
{
    HANDLE h[3] = { mutex, sem, token };
    DWORD r = wait(w, 3, h, TRUE, "wait-all");
    if (r == WAIT_TIMEOUT || r == WAIT_FAILED) return;
    if (r != WAIT_OBJECT_0) { fail("wait-all returned %#lx", r); return; }
    enter_mutex(w, "wait-all"); enter_sem("wait-all"); enter_token(w, "wait-all");
    hold(w);
    leave_token(w, "wait-all"); leave_sem("wait-all"); leave_mutex(w, "wait-all");
}

static DWORD WINAPI abandon_thread(void *arg)
{
    DWORD r = WaitForSingleObject(arg, LONG_WAIT);
    if (r != WAIT_OBJECT_0) fail("abandon: a new mutex's first wait returned %#lx (error %lu)", r, GetLastError());
    return 7;   /* exits owning the mutex */
}

static void op_abandoned(struct worker *w)
{
    HANDLE m = CreateMutexA(NULL, FALSE, NULL), t, h[2];
    DWORD r, code = 0, mode = rnd(&w->seed) % 3;

    h[0] = CreateEventA(NULL, TRUE, TRUE, NULL);   /* signaled manual event */
    if (!m || !h[0]) { fail("abandon: create failed"); return; }
    if (!(t = CreateThread(NULL, 0, abandon_thread, m, 0, NULL))) { fail("abandon: CreateThread failed"); return; }
    if (wait(w, 1, &t, FALSE, "thread handle") == WAIT_OBJECT_0)
    {
        if (!GetExitCodeThread(t, &code) || code != 7) fail("abandon: thread exit code %lu", code);
        if (mode == 0)
        {
            r = wait(w, 1, &m, FALSE, "abandoned mutex");
            if (r != WAIT_ABANDONED_0 && r != WAIT_TIMEOUT) fail("abandoned mutex: wait returned %#lx", r);
        }
        else if (mode == 1)   /* wait-any: index 1 */
        {
            HANDLE any[2] = { CreateEventA(NULL, FALSE, FALSE, NULL), m };
            r = wait(w, 2, any, FALSE, "abandoned mutex, wait-any");
            if (r != WAIT_ABANDONED_0 + 1 && r != WAIT_TIMEOUT) fail("abandoned mutex in wait-any: returned %#lx", r);
            CloseHandle(any[0]);
        }
        else                  /* wait-all */
        {
            h[1] = m;
            r = wait(w, 2, h, TRUE, "abandoned mutex, wait-all");
            if ((r < WAIT_ABANDONED_0 || r > WAIT_ABANDONED_0 + 1) && r != WAIT_TIMEOUT) fail("abandoned mutex in wait-all: returned %#lx", r);
        }
        if (r == WAIT_TIMEOUT || r == WAIT_FAILED) goto done;   /* run ending (or already failed) */
        if (!ReleaseMutex(m)) fail("abandoned mutex: ReleaseMutex failed, error %lu", GetLastError());
        r = WaitForSingleObject(m, 0);
        if (r != WAIT_OBJECT_0) fail("mutex still abandoned after release: %#lx", r);
        else ReleaseMutex(m);
    }
    /* at the end of the run wait() gives up early: still let the thread finish before closing m */
    else if (WaitForSingleObject(t, LONG_WAIT) != WAIT_OBJECT_0) fail("abandon: thread didn't end");
done:
    CloseHandle(t);
    CloseHandle(m);
    CloseHandle(h[0]);
}

static void op_64(struct worker *w)
{
    DWORD k = rnd(&w->seed) % 64, r, i;

    /* wait-any on 64 auto-reset events: exactly the one set */
    SetEvent(w->events[k]);
    r = wait(w, 64, w->events, FALSE, "64-object wait-any");
    if (r == WAIT_TIMEOUT || r == WAIT_FAILED) { ResetEvent(w->events[k]); return; }   /* run ending */
    if (r != WAIT_OBJECT_0 + k) fail("64-object wait-any: set %lu, got %#lx", k, r);
    if ((r = WaitForSingleObject(w->events[k], 0)) != WAIT_TIMEOUT) fail("auto-reset event %lu still signaled (%#lx)", k, r);

    /* wait-all on 64 manual events: times out with one unset, succeeds with all set */
    for (i = 0; i < 64; i++) if (i != k) SetEvent(w->manual[i]);
    if ((r = WaitForMultipleObjects(64, w->manual, TRUE, 0)) != WAIT_TIMEOUT) fail("64-object wait-all with one unset: %#lx", r);
    SetEvent(w->manual[k]);
    r = wait(w, 64, w->manual, TRUE, "64-object wait-all");
    if (r != WAIT_TIMEOUT && r != WAIT_FAILED && r != WAIT_OBJECT_0) fail("64-object wait-all: %#lx", r);
    for (i = 0; i < 64; i++) ResetEvent(w->manual[i]);
}

static void op_timeout(struct worker *w)
{
    /* QueryPerformanceCounter, not GetTickCount: the tick count advances in ~16 ms steps */
    LARGE_INTEGER freq, start, end;
    LONGLONG us;
    DWORD r;

    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&start);
    r = WaitForSingleObject(w->manual[0], 20);
    QueryPerformanceCounter(&end);
    us = (end.QuadPart - start.QuadPart) * 1000000 / freq.QuadPart;
    if (r != WAIT_TIMEOUT) fail("unsignaled event: wait returned %#lx", r);
    else if (us < 15000) fail("20 ms timeout returned after %lld us", us);   /* Windows may end ~1 tick early */
}

static void op_alert(struct worker *w)
{
    /* an APC queued to ourselves runs in the next alertable wait, which then reports it */
    DWORD r;
    InterlockedIncrement(&w->apcs_queued);
    if (!QueueUserAPC(apc_func, GetCurrentThread(), (ULONG_PTR)w)) { fail("QueueUserAPC failed"); return; }
    r = WaitForSingleObjectEx(w->manual[0], LONG_WAIT, TRUE);
    if (r != WAIT_IO_COMPLETION) fail("alertable wait with a queued APC returned %#lx", r);
}

static DWORD WINAPI worker_main(void *arg)
{
    struct worker *w = arg;
    unsigned int i;
    DWORD r;

    for (i = 0; i < 64; i++)
    {
        w->events[i] = CreateEventA(NULL, FALSE, FALSE, NULL);
        w->manual[i] = CreateEventA(NULL, TRUE, FALSE, NULL);
        if (!w->events[i] || !w->manual[i]) { fail("CreateEvent failed"); return 1; }
    }
    while (!stopping())
    {
        unsigned int pick = rnd(&w->seed) % 100;
        if      (pick < 18) op_mutex(w);
        else if (pick < 34) op_semaphore(w);
        else if (pick < 48) op_token(w);
        else if (pick < 62) op_wait_any(w);
        else if (pick < 74) op_wait_all(w);
        else if (pick < 77) op_abandoned(w);
        else if (pick < 87) op_64(w);
        else if (pick < 90) op_timeout(w);
        else                op_alert(w);
        w->ops++;
    }
    /* Run every APC still queued for us, once the sender has stopped, then compare. */
    if (WaitForSingleObject(apc_sender_done, LONG_WAIT) != WAIT_OBJECT_0) fail("APC sender didn't stop");
    while ((r = SleepEx(0, TRUE)) == WAIT_IO_COMPLETION) ;
    if (w->apcs_run != w->apcs_queued) fail("thread %d: %ld APCs queued, %ld ran", w->index, w->apcs_queued, w->apcs_run);
    for (i = 0; i < 64; i++) { CloseHandle(w->events[i]); CloseHandle(w->manual[i]); }
    return 0;
}

/* Queues APCs to random workers while they run. */
static DWORD WINAPI apc_sender(void *arg)
{
    unsigned int seed = GetCurrentThreadId() * 2654435761u | 1;
    while (!stopping())
    {
        struct worker *w = &workers[rnd(&seed) % nthreads];
        InterlockedIncrement(&w->apcs_queued);
        if (!QueueUserAPC(apc_func, w->thread, (ULONG_PTR)w)) { InterlockedDecrement(&w->apcs_queued); fail("QueueUserAPC to a worker failed"); }
        Sleep(1);
    }
    SetEvent(apc_sender_done);
    return 0;
}

/* SignalObjectAndWait ping-pong: the two threads must strictly alternate. Thread 0 goes first. */
static HANDLE ping_ev[2];
static volatile LONG turn, pingpongs;

static DWORD WINAPI pingpong(void *arg)
{
    int me = (int)(ULONG_PTR)arg;
    DWORD r;

    if (me == 1 && WaitForSingleObject(ping_ev[1], LONG_WAIT) != WAIT_OBJECT_0) { if (!stopping()) fail("ping-pong: no first ping"); return 0; }
    while (!stopping())
    {
        if (InterlockedCompareExchange(&turn, !me, me) != me) { fail("ping-pong: thread %d woke out of turn", me); break; }
        InterlockedIncrement(&pingpongs);
        r = SignalObjectAndWait(ping_ev[!me], ping_ev[me], LONG_WAIT, FALSE);
        if (r != WAIT_OBJECT_0) { if (!stopping()) fail("SignalObjectAndWait returned %#lx", r); break; }
    }
    SetEvent(ping_ev[!me]);   /* let the other one out */
    return 0;
}

/* MsgWaitForMultipleObjects: every posted message must arrive. */
static HANDLE msg_event, msg_ready;
static volatile LONG msgs_posted, msgs_received;

static DWORD WINAPI msg_thread(void *arg)
{
    MSG msg;
    DWORD r;
    PeekMessageA(&msg, NULL, 0, 0, PM_NOREMOVE);   /* create the queue */
    SetEvent(msg_ready);
    for (;;)
    {
        r = MsgWaitForMultipleObjects(1, &msg_event, FALSE, LONG_WAIT, QS_ALLPOSTMESSAGE);
        if (r == WAIT_TIMEOUT) { fail("MsgWaitForMultipleObjects: no wake-up in %d ms", LONG_WAIT); return 1; }
        if (r != WAIT_OBJECT_0 && r != WAIT_OBJECT_0 + 1) { fail("MsgWaitForMultipleObjects returned %#lx", r); return 1; }
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE))
        {
            if (msg.message == WM_QUIT) return 0;
            if (msg.message == WM_USER) InterlockedIncrement(&msgs_received);
        }
    }
}

static void run_process(int threads)
{
    HANDLE helpers[4];
    DWORD tid;
    int i;

    nthreads = threads;
    apc_sender_done = CreateEventA(NULL, TRUE, FALSE, NULL);
    ping_ev[0] = CreateEventA(NULL, FALSE, FALSE, NULL);
    ping_ev[1] = CreateEventA(NULL, FALSE, FALSE, NULL);
    msg_event = CreateEventA(NULL, FALSE, FALSE, NULL);
    msg_ready = CreateEventA(NULL, TRUE, FALSE, NULL);

    for (i = 0; i < threads; i++)
    {
        workers[i].index = i;
        workers[i].seed = (proc_index * 7919 + i * 104729 + GetTickCount()) | 1;
        workers[i].thread = CreateThread(NULL, 0, worker_main, &workers[i], CREATE_SUSPENDED, &workers[i].tid);
        if (!workers[i].thread) { fail("CreateThread failed"); return; }
    }
    for (i = 0; i < threads; i++) ResumeThread(workers[i].thread);
    helpers[0] = CreateThread(NULL, 0, apc_sender, NULL, 0, NULL);
    helpers[1] = CreateThread(NULL, 0, pingpong, (void *)0, 0, NULL);
    helpers[2] = CreateThread(NULL, 0, pingpong, (void *)1, 0, NULL);
    helpers[3] = CreateThread(NULL, 0, msg_thread, NULL, 0, &tid);
    if (WaitForSingleObject(msg_ready, LONG_WAIT) != WAIT_OBJECT_0) fail("message thread didn't start");

    while (!stopping())
    {
        if (PostThreadMessageA(tid, WM_USER, 0, 0)) InterlockedIncrement(&msgs_posted);
        else fail("PostThreadMessage failed, error %lu", GetLastError());
        SetEvent(msg_event);
        Sleep(2);
    }
    PostThreadMessageA(tid, WM_QUIT, 0, 0);

    for (i = 0; i < threads; i++)
        if (WaitForSingleObject(workers[i].thread, 2 * LONG_WAIT) != WAIT_OBJECT_0) fail("worker %d didn't finish", i);
    if (WaitForMultipleObjects(4, helpers, TRUE, 2 * LONG_WAIT) != WAIT_OBJECT_0) fail("helper threads didn't finish");
    if (msgs_received != msgs_posted) fail("%ld messages posted, %ld received", msgs_posted, msgs_received);
    if (pingpongs < 2 && !sh->failed) fail("ping-pong didn't run (%ld)", pingpongs);

    for (i = 0; i < threads; i++) sh->ops[proc_index] += workers[i].ops;
    sh->ops[proc_index] += pingpongs + msgs_received;
}

int main(int argc, char **argv)
{
    char name[64], cmd[MAX_PATH * 2], self[MAX_PATH];
    HANDLE map, children[MAX_PROCS];
    int seconds, threads, procs, i, nchildren = 0;
    DWORD tag;
    LONGLONG total = 0;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc >= 6 && !strcmp(argv[1], "--child"))   /* --child <tag> <index> <seconds> <threads> */
    {
        tag = strtoul(argv[2], NULL, 10);
        proc_index = atoi(argv[3]);
        seconds = atoi(argv[4]);
        threads = atoi(argv[5]);
        procs = 0;
    }
    else if (argc >= 4)
    {
        tag = GetCurrentProcessId();
        proc_index = 0;
        seconds = atoi(argv[1]);
        threads = atoi(argv[2]);
        procs = atoi(argv[3]);
    }
    else
    {
        printf("Usage: syncstress.exe <seconds> <threads> <processes> [child.exe]\n");
        return 2;
    }
    if (seconds < 1 || threads < 1 || threads > MAX_THREADS || (!proc_index && (procs < 1 || procs > MAX_PROCS)))
    {
        printf("SYNCSTRESS FAIL bad arguments\n");
        return 2;
    }

    sprintf(name, "syncstress-%lu-shm", tag);
    map = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, sizeof(struct shared), name);
    sh = map ? MapViewOfFile(map, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(struct shared)) : NULL;
    sprintf(name, "syncstress-%lu-mutex", tag);
    mutex = CreateMutexA(NULL, FALSE, name);
    sprintf(name, "syncstress-%lu-sem", tag);
    sem = CreateSemaphoreA(NULL, SEM_MAX, SEM_MAX, name);
    sprintf(name, "syncstress-%lu-token", tag);
    token = CreateEventA(NULL, FALSE, TRUE, name);
    if (!sh || !mutex || !sem || !token)
    {
        printf("SYNCSTRESS FAIL can't create the shared objects, error %lu\n", GetLastError());
        return 1;
    }
    deadline = GetTickCount64() + (ULONGLONG)seconds * 1000;

    if (!proc_index)
    {
        GetModuleFileNameA(NULL, self, sizeof(self));
        for (i = 1; i < procs; i++)
        {
            STARTUPINFOA si = { sizeof(si) };
            PROCESS_INFORMATION pi;
            const char *exe = (argc >= 5 && (i & 1)) ? argv[4] : self;
            sprintf(cmd, "\"%s\" --child %lu %d %d %d", exe, tag, i, seconds, threads);
            if (!CreateProcessA(exe, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi))
            {
                printf("SYNCSTRESS FAIL CreateProcess %s failed, error %lu\n", exe, GetLastError());
                sh->stop = 1;
                return 1;
            }
            CloseHandle(pi.hThread);
            children[nchildren++] = pi.hProcess;
        }
    }

    run_process(threads);

    if (proc_index) return sh->failed ? 1 : 0;

    if (nchildren)
    {
        DWORD r = WaitForMultipleObjects(nchildren, children, TRUE, 4 * LONG_WAIT);
        if (r != WAIT_OBJECT_0) fail("child processes didn't finish (%#lx)", r);
        for (i = 0; i < nchildren; i++)
        {
            DWORD code = 1;
            GetExitCodeProcess(children[i], &code);
            if (code != 0 && !sh->failed) fail("child process %d exited with %lu", i + 1, code);
        }
    }
    if (sh->failed) return 1;
    for (i = 0; i < procs; i++) total += sh->ops[i];
    printf("SYNCSTRESS OK ops=%lld\n", total);
    return 0;
}
