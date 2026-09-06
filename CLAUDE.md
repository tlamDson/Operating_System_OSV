# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

OSV ("the Ultimate Teaching Operating System") is a small Unix-like kernel for x86_64, built from
scratch as a university OS-course project (bootloader → kernel → user programs, in the style of
xv6/JOS/Pintos-derived teaching kernels). It boots in QEMU, not on real hardware or in a container by
itself. `README.md` currently holds the student's design docs for the fork/wait/exit and pipe
assignments (not a project overview) — treat it as design notes, not setup instructions.

## Build environment

Building requires Linux tools that are not natively available on Windows: `gcc`, `binutils` (`ld`,
`objdump`, `objcopy`), `qemu-system-x86_64`, and `python3`. On this Windows machine, use the provided
`Dockerfile` (Ubuntu 22.04 with all deps) or WSL — plain PowerShell/cmd cannot build or run this
project.

```
docker build -t osv .
docker run --rm -it osv          # runs `make` by default
```

Inside Linux/WSL/the container, `make` alone works directly.

## Common commands

All commands run from the repo root via the top-level `Makefile` (which includes
`arch/x86_64/Rules.mk`, `kernel/Rules.mk`, `lib/Rules.mk`, `user/Rules.mk`).

- `make` / `make osv` — build the bootloader, kernel ELF, and disk images (`build/osv.img`,
  `build/fs.img`). `make tools` builds just `build/tools/mkfs`.
- `make qemu` — build and boot OSV in QEMU (`-nographic`, serial console attached to the terminal).
- `make qemu-low-mem` — boot with 4MB of RAM instead of 512MB (for testing low-memory paths, e.g.
  COW/paging edge cases).
- `make qemu-graphic` — boot with a QEMU graphical window instead of `-nographic`.
- `make qemu-gdb` — boot paused (`-S`) with a GDB stub; then in another terminal run `make gdb` to
  attach (symlinks `arch/x86_64/gdbinit` to `.gdbinit` and launches `gdb`).
- `make clean` — remove `build/`, `.gdbinit`, generated vectors/entry_ap files.
- `CPUS=N make qemu` — boot with N virtual CPUs (default 2); exercises the SMP/scheduler code paths.

There is no separate "lint" step; `CFLAGS` includes `-Wall -Werror`, so any compiler warning fails the
build.

### Running a single test

User-space test programs live under `user/lab1` .. `user/lab5` (one `.c` file per test, e.g.
`user/lab2/fork-tree.c`). Each is built into `build/user/<lab>/<name>` and baked into `fs.img`. To run
one manually: `make qemu`, wait for the `$` shell prompt inside the emulated OS, then type the test's
binary name (without the lab prefix), e.g. `fork-tree`.

To run a whole lab's test suite non-interactively (used by the autograder), use `test.py`:

```
python3 test.py <lab_number>          # e.g. python3 test.py 3
```

This drives QEMU headlessly (`make qemu-test`) over a named pipe, feeds it each test name from
`user/lab<N>/`, and greps the serial output for `passed <test>` vs `ERROR`/`Assertion
failed`/`PANIC`. Per-test point weights are hardcoded in the `test_weights` dict in `test.py`; a lab
number's `N-REDO-M` weight means lab N's suite re-runs lab M's tests too. `--autograder` is
Gradescope-specific plumbing (expects `/autograder/submission/{arch,include,kernel}`) — irrelevant for
local development.

## Architecture

### Directory layout and the machine-dependent/independent split

- `arch/x86_64/` — everything x86_64-specific: bootloader (`boot/`), GDT/IDT/paging setup, the trap/
  interrupt entry stubs (`kernel/trapasm.S`, `vectors.S`/`vectors.py`-generated), context switch
  (`kernel/swtch.S`), APIC/PIC drivers, and machine-dependent halves of subsystems that also have a
  portable half in top-level `kernel/` (e.g. `arch/x86_64/kernel/thread.c` has the arch context-switch
  glue, `kernel/thread.c` has the portable scheduler-facing thread API; same split for `trap.c` and
  `mm/vm.c` vs `kernel/mm/vm.c`, `kernel/mm/pmem.c`, `kernel/mm/vpmap.c`). When changing thread/VM/trap
  behavior, check both halves — the portable file usually defines the policy, the arch file the
  mechanism (register/segment/page-table manipulation).
- `kernel/` — portable kernel: process/thread management (`proc.c`, `thread.c`, `sched.c`), syscall
  dispatch (`syscall.c`), VM policy (`mm/vm.c`, `mm/pmem.c`, `mm/pgcache.c`, `mm/kmalloc.c`, `mm/rmap.c`
  for reverse mapping / COW), the VFS layer and a simple filesystem (`fs/fs.c`, `fs/filems.c`,
  `fs/sfs/sfs.c`, `fs/jbd.c` for journaling), pipes (`pipe.c`, `bbq.c` — a bounded block queue used as
  the pipe buffer), block device layer (`bdev.c`, `bdevms.c`, `drivers/ide.c`), console/keyboard
  drivers, and generic data structures (`list.c`, `radix_tree.c`).
- `include/kernel/`, `include/lib/` — kernel-internal and shared (kernel+userspace) headers,
  respectively. `include/lib/syscall-num.h` defines the syscall numbers; `include/lib/usyscall.h` is
  the userspace syscall stub API.
- `lib/` — the kernel-side minimal libc (`string.c`, `stdio.c`, `malloc.c`, `bits.c`), reused by both
  kernel and user builds via `CFLAGS`.
- `user/` — userspace programs (`init.c`, `sh.c`, `cat.c`, `echo.c`, `ls.c`) plus the graded lab tests
  in `user/lab1`–`lab5`. Every `user/*.c` is linked standalone against `lib/` and the arch's user-mode
  syscall trampoline into its own flat binary (see the `$(BUILD)/user/%.o` rule in `Makefile`).
- `tools/mkfs.c` — host-built (not cross-compiled) tool that packs the compiled user binaries plus a
  few fixture files (`README`, `smallfile`, `largefile`, `testfile`) into `build/fs.img`, the disk image
  mounted as the root filesystem at boot.
- `test/assignment*.md`, `test/designdoc*.md` — the course's assignment specs and this student's design
  docs for those assignments; useful background on *intended* behavior for `proc.c`, `pipe.c`, VM/COW
  work, but not authoritative for current code state.

### Boot and init flow

`arch/x86_64/boot/bootasm.S` + `bootmain.c` (real-mode → protected/long mode, loads the kernel from
disk) → `arch/x86_64/kernel/kstart.S`/`entry.S` → `kernel/main.c:main()`. `main()` brings up VM, arch
init, threading, synchronization, the process subsystem, trap handling, and the console, then calls
`sched_start()` and spawns a kernel thread running `kernel_init()`. `kernel_init()` initializes the
block device and filesystem, starts the other CPUs (`mp_start_ap()` → APs enter at `main_ap()` in the
same file), and finally `proc_spawn`s `user/init.c` as PID 1 (`init_proc`), which is what puts you at
the `sh` prompt.

### Process / thread / scheduling model

A `struct proc` (`include/kernel/proc.h`) owns an address space (`struct addrspace`), a fixed-size
array of file descriptors, and currently exactly one `struct thread` (multi-threaded processes are not
implemented — `List threads` is a list of size ≤1 in practice). Process trees are tracked directly on
the struct (`parent`, `children` list) rather than through a separate lookup table structure; exit
status is stored on the (possibly zombie) `struct proc` itself and is read by the parent in
`proc_wait`/`sys_wait`. `struct thread` (`include/kernel/thread.h`) is the schedulable unit: it holds
the saved context (`sched_ctx`), the current `trapframe`, and a back-pointer to its `proc`. Scheduling
(`kernel/sched.c`) and context switching (`arch/x86_64/kernel/swtch.S` + `kernel/thread.c`) are
decoupled from process concerns — process-level logic (`kernel/proc.c`) is a client of the
thread/scheduler API, not intertwined with it.

### Syscalls

`kernel/syscall.c` holds a single dispatch table (`static sysret_t (*syscalls[])(void *)`) indexed by
the numbers in `include/lib/syscall-num.h`; each `sys_*` handler pulls its arguments via the
arch-provided `fetch_arg()` and must validate any user-supplied pointers/strings through
`validate_ptr`/`validate_str` (which walk the calling process's `struct addrspace` memregions) before
touching them — this is the kernel/user trust boundary. Adding a syscall means: number in
`syscall-num.h`, userspace stub in `lib`/`include/lib/usyscall.h`, handler + dispatch table entry in
`kernel/syscall.c`.

### Virtual memory

An address space (`struct addrspace`, `include/kernel/vm.h`) is a list of `struct memregion`s, each
with a permission (`memperm_t`), and optionally backed by a `struct memstore` (file-backed vs.
anonymous) at some offset, and a `shared` flag (used for copy-on-write vs. true sharing across fork).
`as_copy_as` is what `proc_fork` calls to duplicate a parent's address space into a child; the actual
page-level copy/COW behavior lives in `kernel/mm/rmap.c` (reverse mapping, needed to know which page
table entries reference a shared physical page) and `kernel/pgfault.c`/`arch/x86_64/kernel/pgfault.c`
(the page fault handler that resolves COW faults and demand-paged/file-backed pages via
`memstore`/`pgcache`). `vpmap` (`include/kernel/vpmap.h`, implemented per-arch in
`arch/x86_64/kernel/mm/vpmap.c`) is the abstract virtual→physical page table interface each
`addrspace` holds one of.

### Filesystem

A small VFS layer (`kernel/fs/fs.c`) defines `struct fs_type` (mountable filesystem drivers, each
supplying `get_sb`/`free_sb`/`write_sb`), `struct super_block` and `struct inode` with cached
lookups via a radix tree (`s_icache`), and generic `fs_open_file`/`fs_read_file`/`fs_link`/etc. on top
of per-filesystem `inode_operations`/`file_operations` vtables. The one concrete filesystem is `sfs`
(`kernel/fs/sfs/sfs.c`, "simple fs") with journaling support in `kernel/fs/jbd.c`. `struct file` has a
generic `void *info` field so non-inode-backed files — e.g. pipes (`kernel/pipe.c`, backed by the
`bbq.c` bounded queue) and console stdin/stdout (`kernel/console.c`) — can plug in their own
`file_operations` (see `stdin_ops` in `console.c` for the pattern) without a real inode.
