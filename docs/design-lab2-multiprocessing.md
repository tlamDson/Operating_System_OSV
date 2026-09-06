# Lab 2: Multiprocessing — Design Document

**Author:** Lam Pham

## Overview

The goal of this design is to implement the system call functions `fork`, `wait`, and `exit` in a Unix-like system.

## Major parts

_System calls:_ The syscall interface provides a barrier for the kernel to validate user program input. This way, we can keep the I/O device state consistent. No user program can directly affect the state of the kernel's data structures. Furthermore, when we are already in the kernel code, we don't have to go through the syscall interface, which cuts down on superfluous error checking for trusted code.

### Design Interface (Needed Data Structures)

- **Process Table:** There is a process table (`ptable`) which tracks all processes, and a lock (`ptable_lock`) to protect this process table. Both are defined in `kernel/proc.c`.

  If a process needs to find child processes, it can loop through the process table. The function `ptable_dump` (in `proc.c`) can be used for debugging; it iterates over the process table and prints every process's name and pid.

- **Exit Status Table:** A table where each row is a process with a column for exit status (initially `STATUS_ALIVE`). Because the exit status provided to `exit` needs to be saved somewhere (even though the resources for the exiting process are being released), as its parent may ask for it in `wait`, it is stored in the Exit Status Table.

  Note that `STATUS_ALIVE` (`kernel/proc.h`) is a reserved exit status value that will not be used by any process, so it can safely be used as an initial value.

  This can be merged into the Process Table.

- **Child to Parent Table/Dictionary:** A table to keep track of the parent of each process, enabling O(1) parent lookup. If a child doesn't have a parent, its value will be `NULL`.

- **Parent to Child Dictionary:** A table to keep track of each process's children. Each process has a list of its children. If a process has no children, the list is empty.

### `sys_fork`

Already implemented — calls `proc_fork` in `kernel/proc.c`.

### `proc_fork`

- A new process is created via `kernel/proc.c:proc_init`.
- The parent copies its memory to the child via `kernel/mm/vm.c:as_copy_as`.
- All opened files must be duplicated in the new process (`fs_reopen_file`). For example, calling `read` in the parent should advance the offset in both the parent and the child.
- A new thread is created to run the process and added to the process table (see `proc_spawn` for the pattern).
- The current thread's (parent's) trapframe is duplicated in the new thread (child process).
- `fork()` returns two different values: trapframe is set up to return 0 in the child via `kernel/trap.c:tf_set_return`, while returning the child's pid in the parent.
- The child process has its own address space: changes in the child's memory after fork are not visible to the parent and vice versa.

### `sys_exit`

- Terminates the calling process (halts it and reclaims its resources).
- The process exits with the given status.
- Calls `proc_exit`.
- Should never return.

### `proc_exit`

- Exit status is saved so the parent can access it later.
- Checks if the parent has already exited. If not, notifies the parent and frees the child process struct only after the parent has seen the exit code (or has itself exited).
- Updates the exit status in the Exit Status Table.
- The kernel handles cleaning up the process's address space and thread (`thread_exit`, `thread_cleanup`); `proc_exit` handles the remaining bookkeeping and communicates the exit status to the parent.

### `sys_wait`

- Corresponds to `int wait(int pid, int *wstatus)`.
- Suspends execution until a child process changes state (terminates).
- If `pid` is not -1, checks whether it is a child pid of the calling process; returns `ERR_CHILD` if not.
- If `pid` is -1, waits for any child process.
- Validates `wstatus`; returns `ERR_FAULT` if the address is invalid.
- If `wstatus` is not `NULL`, stores the exit status of the child in `wstatus`.
- A parent can only wait for the same child once.
- Calls `proc_wait`.
- Returns: on success, the PID of the child that changed state. On failure: `ERR_FAULT` (invalid `wstatus` address) or `ERR_CHILD` (no child with the specified pid).

### `proc_wait`

- Waits for a process to change state.
- If pid is `ANY_CHILD`, waits for any child process.
- If `wstatus` is not NULL, stores the child's exit status in `wstatus`.
- Returns: on success, the pid of the child. On failure, `ERR_CHILD`.

## Risk analysis

- Accessing memory after deallocation can result in reading garbage values or causing a kernel panic. In particular, be careful about accessing fields of a `struct proc` after `proc_free` may have been called on it.
