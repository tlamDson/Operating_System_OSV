# Lab 3: Pipes — Design Document

**Author:** Lam Pham

## Overview

The goal of this assignment is to implement the Unix-based system call `pipe`. This opens two file descriptors and maintains a connection between them through a BBQ (Block-based Bounded Queue) to enable inter-process communication.

## Major parts

_System calls:_ The syscall interface provides a barrier for the kernel to validate user program input. This way, we can keep the I/O device state consistent. No user program can directly affect the state of the kernel's data structures. Furthermore, when we are already in the kernel code, we don't have to go through the syscall interface, which cuts down on superfluous error checking for trusted code.

_Pipes:_ A pipe is a sequential communication channel between two endpoints, supporting writes on one end and reads on the other. Reads and writes are asynchronous and buffered, up to some internally defined size.

Pipes are a simple way to support interprocess communication, especially between processes started by `fork`.

_OS kernel:_ The OS kernel allocates and manages the buffer:

- A user process calling `read` on the read end of a pipe will block until there are bytes to read (partial reads are allowed — returning fewer bytes than requested is valid).
- A user process calling `write` on the write end of a pipe will block if there is no more room in the internal buffer.

## In-depth analysis and implementation

### Design Interface (Needed Data Structures)

_Pipe Structure:_ A structure representing the pipe, including:

- A fixed-size buffer to store data: **BBQ** (Block-based Bounded Queue). A good size is `512` bytes.
- `read` and `write` pointers or indexes to manage the buffer.
- Synchronization primitives (condition variables) to ensure atomic read and write operations.
- Open/close status for both ends of the pipe.

_File Operations:_ `struct file_operations` contains four function pointers and is how the kernel controls the behavior of `read`, `write`, `readdir`, and `close` for a particular file struct:

```c
struct file_operations {
    ssize_t (*read)(struct file *file, void *buf, size_t count, offset_t *ofs);
    ssize_t (*write)(struct file *file, const void *buf, size_t count, offset_t *ofs);
    err_t (*readdir)(struct file *dir, struct dirent *dirent);
    void (*close)(struct file *file);
};
```

A pipe is a file struct. The generic `void *info` field in `struct file` points to the pipe-specific state. In `pipe_read`, `pipe_write`, and `pipe_close`, this is retrieved as:

```c
struct pipe *p = (struct pipe *)file->info;
```

### Implementation

#### `pipe_read`

Manages reading data from the pipe. Blocks if the pipe is empty until data is written.

#### `pipe_write`

Manages writing data to the pipe. Blocks if the pipe is full until data is read.

#### `pipe_close`

Closes a pipe end. If one end is closed, handles reads and writes according to whether the pipe is still open at the other end:
- A `write` to a pipe with no open read descriptors returns an error.
- A `read` from a pipe with no open write descriptors returns any remaining buffered data, then `0` (EOF) when the buffer is empty.

#### `sys_pipe`

Creates a pipe and two open file descriptors. The file descriptors are written to the array at `fds`, with `fds[0]` as the read end and `fds[1]` as the write end.

Returns:
- `ERR_OK` on success
- `ERR_FAULT` if the `fds` address is invalid
- `ERR_NOMEM` if 2 new file descriptors are not available

Files changed:
- `include/kernel/fs.h`
- `kernel/syscall.c`
- `include/kernel/pipe.h` (new)
- `kernel/pipe.c` (new)

## Risk analysis

- A reader-writer lock is probably a more complex solution than necessary; condition variables on a single mutex are sufficient.
- The implementation must be thread-safe when one process calls `pipe_read` while another calls `pipe_write`.

## Staging of work

1. `pipe.c` and `pipe.h` — 3 hours
2. `pipe_read`, `pipe_write`, and `pipe_close` — 3 hours
3. `sys_pipe` — 3 hours

Total: 9 hours
