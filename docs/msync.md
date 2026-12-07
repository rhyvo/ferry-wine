# MSync (patch 0005)

MSync is in-process synchronization for macOS. Windows programs wait on events, mutexes and
semaphores all the time; in Wine each such wait is normally a round trip to wineserver. With MSync
the objects live in memory shared between wineserver and the programs, so a program signals and
waits on them itself, the way Linux's ntsync does it in the kernel.

## Turning it on

`WINEMSYNC=1` in the environment of **wineserver** turns it on for the whole prefix; Ferry sets it
for wineserver and the programs alike ("Fast synchronization (MSync)"). Unset (or `0`), nothing
changes: the engine works exactly as without the patch.

wineserver decides at start, and every program of the prefix follows it:

- It logs `msync: up and running.` when MSync is on.
- If MSync can't start (a Mach call or the shared memory fails, or the port name is taken), it logs
  `msync: can't start (<call> failed: <code>, <reason>), using the server path.` and the prefix
  runs without it.
- A program started with `WINEMSYNC=1` while its prefix's wineserver runs without MSync (it was
  started without it) uses the server path and logs one `err:sync` line saying so. Restarting
  wineserver (`wineserver -k`) with `WINEMSYNC=1` turns it on.
- A program that can't attach to a wineserver that does use MSync (its Mach service can't be found,
  or its shared memory can't be mapped) stops with one `err:sync` line: wineserver keeps those
  objects only in MSync's shared memory, so there is no server path to fall back to there.
- `WINEMSYNC_QLIMIT` sets the length of wineserver's Mach message queue (default 50).

## How it works

Wine 11 has an in-process sync layer (`server/inproc_sync.c`, `dlls/ntdll/unix/sync.c`) with one
backend, Linux's ntsync. MSync is a second backend of the same layer, so everything that layer
covers uses it: events, mutexes, semaphores, and the internal objects wineserver signals (processes,
threads, message queues, timers, files, completions...). Anything else stays on the server path.

- Each object is 16 bytes in shared memory pages that wineserver hands out with
  `mach_make_memory_entry_64`; the server's `get_inproc_sync_fd` reply carries the object's index
  (`shm_idx`) instead of a file descriptor.
- A wait on one object sleeps on the object's first word with `__ulock_wait`; signaling wakes it
  with `__ulock_wake`.
- A wait on several objects (or one, alertable) registers the thread with wineserver's message
  thread over a Mach port (`wine-<prefix inode>-msync`, published with `bootstrap_register2`). When
  one of the objects is signaled, the signaler sends that thread a message and it wakes the
  waiting thread through a per-thread word in a shared 64 MB thread-id map.
- Wait-all waits on each object in turn, then takes them all at once, and puts everything back and
  starts again if another thread was faster.
- Mutexes abandoned by a dying thread are marked by wineserver and wake their waiters.
- 32-bit programs run through WoW64, whose Unix side is 64-bit, so they use the same code.

## Where the code comes from

Ported from **CodeWeavers' open-source Wine**, version 26.3, whose Wine tree is Wine 11.0 with
MSync already rebuilt on the in-process sync layer. MSync itself is **marzent's wine-msync**
(https://github.com/marzent/wine-msync), from Zebediah Figura's esync.

- Source archive: https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz
- SHA-256: `ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872`
- Taken from its `sources/wine`: `dlls/ntdll/unix/msync.{c,h}`, `server/msync.{c,h}`, the MSync
  branches of `server/inproc_sync.c` and `dlls/ntdll/unix/sync.c`, and its hooks in
  `server/thread.c`, `server/main.c`, `server/protocol.def`, `dlls/ntdll/unix/loader.c` and the two
  `Makefile.in` files.
- Licence: GNU LGPL 2.1 or later, like Wine. The new files carry "Copyright (C) 2018 Zebediah
  Figura" and "Copyright (C) 2023 Marc-Aurel Zent", kept as they are.

Fitting it to Wine 11.23: `linux_wait_objs()` takes a `WAIT_TYPE` (mapped to MSync's "wait any"
for anything but `WaitAll`), 11.23's `object_ops` use designated initializers, and the reply field
`shm_idx` is added to `get_inproc_sync_fd` in `protocol.def`. The files generated from
`protocol.def` aren't in the patch; `build/build.sh` and `build/local.sh` run `tools/make_requests`.

## Ferry's changes to the ported code

Found while reading it and testing it with `tests/msync.sh` and `tests/conformance.sh`:

- **Start-up and fallback.** wineserver turns MSync on only once its Mach port, message thread and
  shared memory are set up, and otherwise logs one line and uses the server path (it used to carry
  on after a failed Mach call). Programs follow their wineserver instead of exiting when their own
  `WINEMSYNC` differs from its. The "bootstrapped" log line is gone, leaving one line.
- **Thread exit** no longer passes the thread's alert index to `close()` as if it were a file
  descriptor (it closed an unrelated descriptor of the process).
- **Wait-all:** an abandoned mutex in a wait-all no longer makes the thread spin forever; putting
  objects back after losing a race restores each as it was (a mutex the thread already owned stays
  owned, an abandoned one stays abandoned) and wakes threads that saw it taken; the same object twice
  returns `STATUS_INVALID_PARAMETER`, as with ntsync, instead of spinning.
- **Wait-any** returns a signaled object before a queued user APC, as Windows, the server path and
  ntsync do.
- A multi-object wait given up early (an object became free while registering) now tells
  wineserver, so no stale entry stays in its wait lists and later signals don't wake that thread
  for nothing.
- `NtReleaseMutant` returns the previous count as `1 - recursion count`, like the server path (it
  returned the recursion count); `NtReleaseSemaphore`'s limit check can't overflow.
- **Signals:** the Mach message buffers and the object address list of a wait were per-thread
  statics, which a signal handler running MSync code on the same thread (suspension, system APCs)
  could overwrite mid-use; they are on the stack now (the shared memory request keeps per-thread
  buffers: it only runs with signals blocked or at start-up). The page table lock is taken with signals
  blocked, like Wine's `fd_cache_mutex`, so a thread suspended or killed while holding it can't
  block the rest of the process.
- A thread waiting for wineserver to take its registration spins only briefly, then sleeps until
  wineserver wakes it (or 1 ms passes), so on a machine with few cores many waiting threads can't
  starve wineserver's message thread or a thread holding a lock (a 5 s loader-lock wait was seen
  in CI's 16x8 stress with the old spin-and-yield).
- The shared memory page tables (in wineserver and in each program) are allocated once instead of
  grown with `realloc`, which another thread could be reading without a lock; the reply port of
  each shared memory request is freed; an index past 28 bits (the message format's limit) fails
  object creation instead of corrupting messages.
- **Abandoned mutexes after their last handle is closed:** a thread can still be waiting on a mutex
  whose handles are all closed. wineserver now keeps such a mutex on its list until the programs
  have released it, so when the owner dies the waiter still gets it, abandoned (kernel32's sync
  test `test_mutex` caught this: the waiter hung). The entry is freed at the latest when its
  shared memory slot is used again, so the list doesn't grow with the session.
- **References of exited programs:** each program holds a reference on every object it has used
  (so its slot isn't reused under it). The source counted them only in shared memory, and programs
  that exit without closing their handles, as most do, kept those slots forever. wineserver now
  counts each process's references (programs release them with an `msync_release` request) and
  drops what a process still holds when it ends. `tests/msync-leak.sh` checks that objects in use,
  their peak, the highest index, the mutex list and wineserver's memory don't grow with the number
  of programs started; `WINEMSYNC_STATS=1` makes wineserver print those numbers when it exits.
- **Terminated threads:** `TerminateThread` on a thread that is waiting in MSync (not in a server
  wait) takes wineserver's "violent death" path, which waits until `kill(unix_tid, 0)` says the
  thread is gone before signaling its handle. On macOS `unix_tid` is a Mach port name, not a pid, so
  about one thread in a hundred matched some unrelated process and its handle wasn't signaled until
  that process exited (kernel32's sync test hung on CI; a 300-run repro failed 3 times). With MSync
  wineserver now signals at once; without it nothing changes.
- New objects take the lowest slot freed since the last allocation (the source remembered only the
  most recently freed one, so the highest index crept up as the session went on).
- wineserver's message thread unregisters a thread from every object before the signaled one
  (it skipped the first when the second object was the signaled one).

## Known limits

- `PulseEvent` sets and resets the event with a yield in between, so a waiter can miss it, as in
  esync. It is rarely used (Microsoft calls it unreliable).
- The reference count in shared memory is 16 bits and counts handles, not programs: each handle a
  program waits on or signals through MSync holds one reference, so one object with more than
  65,535 such handles open at once, across all programs, would overflow (references of exited
  programs are dropped).
- Relative timeouts are measured on the system clock, not a monotonic one.
- `GetTickCount` comes from wineserver, which updates it whenever it wakes, at least every 16 ms.
  With MSync it wakes far less often, so the tick count moves in ~16 ms steps, as on Windows, and
  can lag a little more when the Mac is very busy. Use `QueryPerformanceCounter` for short times.

## Tests

- `tests/msync.sh`: `tests/programs/syncstress.c` for 120 s, 8 threads in each of 4 processes (32-
  and 64-bit), every result checked; also that MSync was on, logged no errors, and that nothing of
  the prefix is left running.
- `tests/msync-leak.sh`: a launcher-like process stays up while 50, then 250, helper processes
  start, use shared and private objects and exit (half without closing anything); usage must not
  grow with the count.
- `tests/msync-soak.sh` (CI's build workflow run by hand with "soak"): kernel32's sync test 25 times
  per arch with MSync, then a 30-minute run of `tests/msync.sh` at 16 threads x 8 processes.
- `tests/conformance.sh`: Wine's `ntdll` and `kernel32` sync tests and `user32`'s message test, 64-
  and 32-bit, with `WINEMSYNC` unset and set: the failure counts must match.
