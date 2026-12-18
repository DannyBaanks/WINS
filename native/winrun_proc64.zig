//! Process spawning, async ReadFileEx/WriteFileEx APC I/O, and bcryptprimitives
//! ProcessPrng for winrun64 (x86-64, Win64 ABI).
//!
//! Enables Rust/MSVC console binaries (such as evo.exe) to spawn real Linux
//! child processes with redirected stdin/stdout/stderr pipes, wait on them via
//! WaitForSingleObject/WaitForMultipleObjects, query exit codes, and read/write
//! child pipes concurrently via ReadFileEx/WriteFileEx + alertable SleepEx.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const threads = @import("winrun_threads.zig");
const k32 = @import("winrun_kernel32.zig");

const W: std.builtin.CallingConvention = .{ .x86_64_win = .{} };

const c_environ = struct {
    extern "c" var environ: [*:null]?[*:0]u8;
};

pub var set_last_error: ?*const fn (u32) void = null;
fn lastError(code: u32) void {
    if (set_last_error) |f| f(code);
}

fn traceOn() bool {
    if (comptime !builtin.link_libc) return false;
    return std.c.getenv("WINS_TRACE") != null;
}

fn fdForHandle(h: usize) ?i32 {
    return switch (h) {
        0xFFFFFFF6 => 0,
        0xFFFFFFF5 => 1,
        0xFFFFFFF4 => 2,
        else => if (h >= 0x1000 and h < 0x5000) @intCast(h - 0x1000) else null,
    };
}

// --------------------------------------------------------- bcryptprimitives
pub fn ProcessPrng(pb_data: ?[*]u8, cb_data: usize) callconv(W) i32 {
    if (cb_data == 0) return 1;
    const dst = pb_data orelse {
        lastError(87);
        return 0;
    };
    var done: usize = 0;
    while (done < cb_data) {
        const rc = linux.getrandom(dst + done, cb_data - done, 0);
        const e = linux.errno(rc);
        if (e == .INTR) continue;
        if (e != .SUCCESS or rc == 0) {
            lastError(31);
            return 0;
        }
        done += rc;
    }
    return 1;
}

// --------------------------------------------------- ReadFileEx / WriteFileEx
pub const WinOverlapped = extern struct {
    Internal: usize,
    InternalHigh: usize,
    Offset: u32,
    OffsetHigh: u32,
    hEvent: usize,
};

const AsyncIoReq = struct {
    is_write: bool,
    fd: i32,
    buf: usize,
    len: u32,
    ov: *WinOverlapped,
    callback: ?*anyopaque,
    thread_handle: usize,
};

pub fn isPipeOrSocket(fd: i32) bool {
    var stx: linux.Statx = undefined;
    if (linux.errno(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true }, &stx)) != .SUCCESS) return false;
    const ftype = stx.mode & linux.S.IFMT;
    return ftype == linux.S.IFIFO or ftype == linux.S.IFSOCK;
}

const STATUS_PENDING: usize = 0x00000103;
const STATUS_END_OF_FILE: usize = 0xC0000011;
const STATUS_CANCELLED: usize = 0xC0000120;
const STATUS_PIPE_BROKEN: usize = 0xC000014B;

const PendingIo = struct {
    in_use: bool = false,
    fd: i32 = -1,
    ov: usize = 0,
    cancel_fd: i32 = -1,
};

var io_lock: std.atomic.Mutex = .unlocked;
var pending_ios: [64]PendingIo = [_]PendingIo{.{}} ** 64;

fn lockIos() void {
    while (!io_lock.tryLock()) std.atomic.spinLoopHint();
}

const OverlappedPipeReq = struct {
    slot: usize,
    fd: i32,
    cancel_fd: i32,
    buf: [*]u8,
    len: u32,
    ov: *WinOverlapped,
};

fn signalCancelFd(cfd: i32) void {
    if (cfd < 0) return;
    var val: u64 = 1;
    _ = linux.write(cfd, std.mem.asBytes(&val), @sizeOf(u64));
}

fn overlappedPipeWorker(req: *OverlappedPipeReq) void {
    defer std.heap.c_allocator.destroy(req);
    const slot = req.slot;
    const cancel_fd = req.cancel_fd;
    defer {
        lockIos();
        pending_ios[slot].in_use = false;
        pending_ios[slot].fd = -1;
        pending_ios[slot].ov = 0;
        pending_ios[slot].cancel_fd = -1;
        io_lock.unlock();
        if (cancel_fd >= 0) _ = linux.close(cancel_fd);
    }

    var cancelled = false;
    if (cancel_fd >= 0) {
        var pfds = [2]linux.pollfd{
            .{ .fd = req.fd, .events = linux.POLL.IN, .revents = 0 },
            .{ .fd = cancel_fd, .events = linux.POLL.IN, .revents = 0 },
        };
        while (true) {
            const prc = linux.poll(&pfds, 2, -1);
            const pe = linux.errno(prc);
            if (pe == .INTR) continue;
            break;
        }
        if (pfds[1].revents != 0) {
            cancelled = true;
        }
    }

    var status: usize = 0;
    var transferred: usize = 0;
    if (cancelled) {
        status = STATUS_CANCELLED;
    } else if (req.len > 0) {
        while (true) {
            const rc = linux.read(req.fd, req.buf, req.len);
            const e = linux.errno(rc);
            if (e == .INTR) continue;
            if (e != .SUCCESS) {
                status = if (e == .PIPE or e == .CONNRESET)
                    STATUS_PIPE_BROKEN
                else if (e == .BADF)
                    STATUS_CANCELLED
                else
                    0xC0000001;
                break;
            }
            if (rc == 0) {
                status = STATUS_PIPE_BROKEN;
            } else {
                transferred = rc;
                status = 0;
            }
            break;
        }
    }

    @atomicStore(usize, &req.ov.InternalHigh, transferred, .monotonic);
    @atomicStore(usize, &req.ov.Internal, status, .release);
    if (req.ov.hEvent != 0) _ = threads.setEvent(req.ov.hEvent);
}

fn overlappedPipeWorkerRaw(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const req: *OverlappedPipeReq = @ptrCast(@alignCast(arg orelse return null));
    overlappedPipeWorker(req);
    return null;
}

/// Overlapped ReadFile on a pipe/socket (non-seekable; used by Rust's AsyncPipe / read2).
/// Completes synchronously if data or EOF is already ready; otherwise returns FALSE +
/// ERROR_IO_PENDING and completes asynchronously while signaling ov.hEvent.
pub fn readFileOverlappedPipe(fd: i32, buf: [*]u8, n: u32, read_out: ?*u32, ov: *WinOverlapped) i32 {
    if (n == 0) {
        @atomicStore(usize, &ov.InternalHigh, 0, .monotonic);
        @atomicStore(usize, &ov.Internal, 0, .release);
        if (ov.hEvent != 0) _ = threads.setEvent(ov.hEvent);
        if (read_out) |r| r.* = 0;
        return 1;
    }

    // Fast path: if bytes or EOF/HUP are already queued on the pipe, complete immediately.
    var pfd = [1]linux.pollfd{.{ .fd = fd, .events = linux.POLL.IN, .revents = 0 }};
    const prc = linux.poll(&pfd, 1, 0);
    if (linux.errno(prc) == .SUCCESS and prc > 0 and (pfd[0].revents & (linux.POLL.IN | linux.POLL.HUP | linux.POLL.ERR | linux.POLL.NVAL)) != 0) {
        while (true) {
            const rc = linux.read(fd, buf, n);
            const e = linux.errno(rc);
            if (e == .INTR) continue;
            if (e != .SUCCESS) {
                const err_code: u32 = if (e == .PIPE or e == .CONNRESET) 109 else k32.win32ErrorFromErrno(e);
                const status: usize = if (err_code == 109) STATUS_PIPE_BROKEN else 0xC0000001;
                @atomicStore(usize, &ov.InternalHigh, 0, .monotonic);
                @atomicStore(usize, &ov.Internal, status, .release);
                if (ov.hEvent != 0) _ = threads.setEvent(ov.hEvent);
                if (read_out) |r| r.* = 0;
                lastError(err_code);
                return 0;
            }
            if (rc == 0) {
                @atomicStore(usize, &ov.InternalHigh, 0, .monotonic);
                @atomicStore(usize, &ov.Internal, STATUS_PIPE_BROKEN, .release);
                if (ov.hEvent != 0) _ = threads.setEvent(ov.hEvent);
                if (read_out) |r| r.* = 0;
                lastError(109); // ERROR_BROKEN_PIPE
                return 0;
            }
            @atomicStore(usize, &ov.InternalHigh, rc, .monotonic);
            @atomicStore(usize, &ov.Internal, 0, .release);
            if (ov.hEvent != 0) _ = threads.setEvent(ov.hEvent);
            if (read_out) |r| r.* = @intCast(rc);
            return 1;
        }
    }

    // Async path: reset event, mark STATUS_PENDING, wait in detached worker.
    const efd_rc = linux.eventfd(0, linux.EFD.NONBLOCK | linux.EFD.CLOEXEC);
    const cancel_fd: i32 = if (linux.errno(efd_rc) == .SUCCESS) @intCast(efd_rc) else -1;

    lockIos();
    var slot_opt: ?usize = null;
    for (&pending_ios, 0..) |*slot, idx| {
        if (!slot.in_use) {
            slot.* = .{ .in_use = true, .fd = fd, .ov = @intFromPtr(ov), .cancel_fd = cancel_fd };
            slot_opt = idx;
            break;
        }
    }
    io_lock.unlock();
    const slot_idx = slot_opt orelse {
        if (cancel_fd >= 0) _ = linux.close(cancel_fd);
        lastError(8);
        return 0;
    };

    const req = std.heap.c_allocator.create(OverlappedPipeReq) catch {
        lockIos();
        pending_ios[slot_idx].in_use = false;
        io_lock.unlock();
        if (cancel_fd >= 0) _ = linux.close(cancel_fd);
        lastError(8);
        return 0;
    };
    req.* = .{
        .slot = slot_idx,
        .fd = fd,
        .cancel_fd = cancel_fd,
        .buf = buf,
        .len = n,
        .ov = ov,
    };

    if (ov.hEvent != 0) _ = threads.resetEvent(ov.hEvent);
    @atomicStore(usize, &ov.InternalHigh, 0, .monotonic);
    @atomicStore(usize, &ov.Internal, STATUS_PENDING, .release);
    if (read_out) |r| r.* = 0;

    if (!spawnDetached(&overlappedPipeWorkerRaw, req)) {
        std.heap.c_allocator.destroy(req);
        lockIos();
        pending_ios[slot_idx].in_use = false;
        io_lock.unlock();
        if (cancel_fd >= 0) _ = linux.close(cancel_fd);
        @atomicStore(usize, &ov.Internal, 0xC0000001, .release);
        lastError(8);
        return 0;
    }

    lastError(997); // ERROR_IO_PENDING
    return 0;
}

pub fn GetOverlappedResult(
    hFile: usize,
    lpOverlapped: ?*anyopaque,
    lpNumberOfBytesTransferred: ?*u32,
    bWait: i32,
) callconv(W) i32 {
    _ = hFile;
    const ov: *WinOverlapped = @ptrCast(@alignCast(lpOverlapped orelse {
        lastError(87);
        return 0;
    }));
    while (@atomicLoad(usize, &ov.Internal, .acquire) == STATUS_PENDING) {
        if (bWait == 0) {
            lastError(996); // ERROR_IO_INCOMPLETE
            return 0;
        }
        if (ov.hEvent != 0) {
            _ = threads.waitOne(ov.hEvent, 50);
        } else {
            var ts = linux.timespec{ .sec = 0, .nsec = 1_000_000 };
            _ = linux.nanosleep(&ts, null);
        }
    }
    const status = @atomicLoad(usize, &ov.Internal, .acquire);
    const xfer = @atomicLoad(usize, &ov.InternalHigh, .monotonic);
    if (lpNumberOfBytesTransferred) |p| p.* = @truncate(xfer);
    if (status == 0) return 1;
    const err_code: u32 = switch (status) {
        STATUS_END_OF_FILE => 38, // ERROR_HANDLE_EOF
        STATUS_PIPE_BROKEN => 109, // ERROR_BROKEN_PIPE
        STATUS_CANCELLED => 995, // ERROR_OPERATION_ABORTED
        else => 31, // ERROR_GEN_FAILURE
    };
    lastError(err_code);
    return 0;
}

pub fn CancelIoEx(hFile: usize, lpOverlapped: ?*anyopaque) callconv(W) i32 {
    const fd = fdForHandle(hFile) orelse {
        lastError(6);
        return 0;
    };
    const target_ov: usize = if (lpOverlapped) |p| @intFromPtr(p) else 0;
    var found = false;
    lockIos();
    for (&pending_ios) |*slot| {
        if (slot.in_use and slot.fd == fd and (target_ov == 0 or slot.ov == target_ov)) {
            signalCancelFd(slot.cancel_fd);
            found = true;
        }
    }
    io_lock.unlock();
    if (!found and target_ov != 0) {
        lastError(1168); // ERROR_NOT_FOUND
        return 0;
    }
    return 1;
}

pub fn CancelIo(hFile: usize) callconv(W) i32 {
    return CancelIoEx(hFile, null);
}

/// Cancel any pending async I/O on `fd` and wait for its worker to exit before closing `fd`.
pub fn cancelAndWaitFd(fd: i32) void {
    var any = false;
    lockIos();
    for (&pending_ios) |*slot| {
        if (slot.in_use and slot.fd == fd) {
            signalCancelFd(slot.cancel_fd);
            any = true;
        }
    }
    io_lock.unlock();
    if (!any) return;
    var tries: usize = 0;
    while (tries < 500) : (tries += 1) {
        var still_busy = false;
        lockIos();
        for (&pending_ios) |*slot| {
            if (slot.in_use and slot.fd == fd) {
                still_busy = true;
                break;
            }
        }
        io_lock.unlock();
        if (!still_busy) return;
        var ts = linux.timespec{ .sec = 0, .nsec = 1_000_000 };
        _ = linux.nanosleep(&ts, null);
    }
}

fn asyncIoWorker(req: *AsyncIoReq) void {
    defer std.heap.c_allocator.destroy(req);
    defer _ = threads.closeHandle(req.thread_handle);

    const pipe_like = isPipeOrSocket(req.fd);
    const off: i64 = @bitCast((@as(u64, req.ov.OffsetHigh) << 32) | req.ov.Offset);
    var err_code: u32 = 0;
    var transferred: u32 = 0;

    if (req.len > 0) {
        if (req.is_write) {
            const src: [*]const u8 = @ptrFromInt(req.buf);
            var done: usize = 0;
            while (done < req.len) {
                const rc = if (!pipe_like)
                    linux.pwrite(req.fd, src + done, req.len - done, off + @as(i64, @intCast(done)))
                else
                    linux.write(req.fd, src + done, req.len - done);
                const e = linux.errno(rc);
                if (e == .INTR) continue;
                if (e != .SUCCESS) {
                    if (done == 0) {
                        err_code = if (e == .PIPE or e == .CONNRESET) 109 else k32.win32ErrorFromErrno(e);
                    }
                    break;
                }
                if (rc == 0) break;
                done += rc;
            }
            transferred = @intCast(done);
        } else {
            const dst: [*]u8 = @ptrFromInt(req.buf);
            while (true) {
                const rc = if (!pipe_like)
                    linux.pread(req.fd, dst, req.len, off)
                else
                    linux.read(req.fd, dst, req.len);
                const e = linux.errno(rc);
                if (e == .INTR) continue;
                if (e != .SUCCESS) {
                    err_code = if (e == .PIPE or e == .CONNRESET) 109 else if (e == .BADF) 995 else k32.win32ErrorFromErrno(e);
                    break;
                }
                if (rc == 0) {
                    err_code = if (pipe_like) 109 else 38; // ERROR_BROKEN_PIPE / ERROR_HANDLE_EOF
                    break;
                }
                transferred = @intCast(rc);
                break;
            }
        }
    }

    req.ov.Internal = if (err_code == 0) 0 else if (err_code == 38) 0xC0000011 else if (err_code == 109) 0xC000014B else 0xC0000001;
    req.ov.InternalHigh = transferred;
    if (req.ov.hEvent != 0) _ = threads.setEvent(req.ov.hEvent);
    if (req.callback) |cb| {
        _ = threads.queueIoApc(cb, req.thread_handle, err_code, transferred, req.ov);
    }
}

fn asyncIoWorkerRaw(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const req: *AsyncIoReq = @ptrCast(@alignCast(arg orelse return null));
    asyncIoWorker(req);
    return null;
}

fn spawnDetached(start: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) bool {
    var tid: std.c.pthread_t = undefined;
    if (std.c.pthread_create(&tid, null, start, arg) != .SUCCESS) return false;
    _ = std.c.pthread_detach(tid);
    return true;
}

fn startAsyncIo(is_write: bool, h: usize, buf: usize, n: u32, ov_opt: ?*WinOverlapped, cb: ?*anyopaque) i32 {
    const fd = fdForHandle(h) orelse {
        lastError(6); // ERROR_INVALID_HANDLE
        return 0;
    };
    const ov = ov_opt orelse {
        lastError(87);
        return 0;
    };
    if (buf == 0 and n != 0) {
        lastError(87);
        return 0;
    }
    const th = threads.dupCurrentThread();
    if (th == 0) {
        lastError(8);
        return 0;
    }
    const req = std.heap.c_allocator.create(AsyncIoReq) catch {
        _ = threads.closeHandle(th);
        lastError(8);
        return 0;
    };
    req.* = .{
        .is_write = is_write,
        .fd = fd,
        .buf = buf,
        .len = n,
        .ov = ov,
        .callback = cb,
        .thread_handle = th,
    };
    ov.Internal = 0x00000103; // STATUS_PENDING
    ov.InternalHigh = 0;
    if (!spawnDetached(&asyncIoWorkerRaw, req)) {
        std.heap.c_allocator.destroy(req);
        _ = threads.closeHandle(th);
        lastError(8);
        return 0;
    }
    return 1;
}

pub fn ReadFileEx(h: usize, buf: ?[*]u8, n: u32, ov: ?*WinOverlapped, cb: ?*anyopaque) callconv(W) i32 {
    return startAsyncIo(false, h, if (buf) |p| @intFromPtr(p) else 0, n, ov, cb);
}

pub fn WriteFileEx(h: usize, buf: ?[*]const u8, n: u32, ov: ?*WinOverlapped, cb: ?*anyopaque) callconv(W) i32 {
    return startAsyncIo(true, h, if (buf) |p| @intFromPtr(p) else 0, n, ov, cb);
}

// ------------------------------------------------------------ CreateProcessW
const STARTF_USESTDHANDLES: u32 = 0x00000100;
const CREATE_UNICODE_ENVIRONMENT: u32 = 0x00000400;

const STARTUPINFOW = extern struct {
    cb: u32,
    _pad0: u32 = 0,
    lpReserved: ?[*:0]u16,
    lpDesktop: ?[*:0]u16,
    lpTitle: ?[*:0]u16,
    dwX: u32,
    dwY: u32,
    dwXSize: u32,
    dwYSize: u32,
    dwXCountChars: u32,
    dwYCountChars: u32,
    dwFillAttribute: u32,
    dwFlags: u32,
    wShowWindow: u16,
    cbReserved2: u16,
    _pad1: u32 = 0,
    lpReserved2: ?*u8,
    hStdInput: usize,
    hStdOutput: usize,
    hStdError: usize,
};

const PROCESS_INFORMATION = extern struct {
    hProcess: usize,
    hThread: usize,
    dwProcessId: u32,
    dwThreadId: u32,
};

comptime {
    std.debug.assert(@sizeOf(STARTUPINFOW) == 104);
    std.debug.assert(@offsetOf(STARTUPINFOW, "dwFlags") == 0x3c);
    std.debug.assert(@offsetOf(STARTUPINFOW, "hStdInput") == 0x50);
    std.debug.assert(@sizeOf(PROCESS_INFORMATION) == 24);
}

const ChildProc = struct {
    in_use: bool = false,
    handle: usize = 0,
    pid: linux.pid_t = 0,
    exited: bool = false,
    exit_code: u32 = threads.STILL_ACTIVE,
    handle_closed: bool = false,
};

var proc_lock: std.atomic.Mutex = .unlocked;
var child_procs: [128]ChildProc = [_]ChildProc{.{}} ** 128;

fn lockProcs() void {
    while (!proc_lock.tryLock()) std.atomic.spinLoopHint();
}

fn reaperThreadRaw(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    reaperThread(@intFromPtr(arg));
    return null;
}

fn reaperThread(slot_idx: usize) void {
    lockProcs();
    const pid = child_procs[slot_idx].pid;
    const h = child_procs[slot_idx].handle;
    proc_lock.unlock();

    var status: u32 = 0;
    while (true) {
        const rc = linux.waitpid(pid, &status, 0);
        const e = linux.errno(rc);
        if (e == .INTR) continue;
        break;
    }
    const code: u32 = if (linux.W.IFEXITED(status))
        linux.W.EXITSTATUS(status)
    else if (linux.W.IFSIGNALED(status))
        128 + @as(u32, @intFromEnum(linux.W.TERMSIG(status)))
    else
        1;

    lockProcs();
    child_procs[slot_idx].exit_code = code;
    child_procs[slot_idx].exited = true;
    const already_closed = child_procs[slot_idx].handle_closed;
    if (already_closed) {
        child_procs[slot_idx].in_use = false;
    }
    proc_lock.unlock();

    if (already_closed) {
        _ = threads.closeHandle(h);
    } else {
        _ = threads.setEvent(h);
    }
}

pub fn getExitCode(h: usize, out_code: *u32) bool {
    lockProcs();
    defer proc_lock.unlock();
    for (&child_procs) |*c| {
        if (c.in_use and !c.handle_closed and c.handle == h) {
            out_code.* = if (c.exited) c.exit_code else threads.STILL_ACTIVE;
            return true;
        }
    }
    return false;
}

pub fn terminateProcess(h: usize, exit_code: u32) bool {
    _ = exit_code;
    lockProcs();
    var pid: linux.pid_t = 0;
    for (&child_procs) |*c| {
        if (c.in_use and !c.handle_closed and c.handle == h) {
            if (!c.exited) pid = c.pid;
            break;
        }
    }
    proc_lock.unlock();
    if (pid == 0) return false;
    _ = linux.kill(pid, linux.SIG.KILL);
    return true;
}

pub fn closeProcessHandle(h: usize) bool {
    lockProcs();
    for (&child_procs) |*c| {
        if (c.in_use and !c.handle_closed and c.handle == h) {
            c.handle_closed = true;
            const free_now = c.exited;
            if (free_now) c.in_use = false;
            proc_lock.unlock();
            if (free_now) _ = threads.closeHandle(h);
            return true;
        }
    }
    proc_lock.unlock();
    return false;
}

/// Parse a Windows command line (CommandLineToArgvW quoting rules) into UTF-8 args.
fn parseWinCommandLine(a: std.mem.Allocator, cmd_utf8: []const u8) !std.ArrayList([]u8) {
    var argv: std.ArrayList([]u8) = .empty;
    var i: usize = 0;
    while (i < cmd_utf8.len) {
        while (i < cmd_utf8.len and (cmd_utf8[i] == ' ' or cmd_utf8[i] == '\t')) : (i += 1) {}
        if (i >= cmd_utf8.len) break;
        var tok: std.ArrayList(u8) = .empty;
        var in_quotes = false;
        while (i < cmd_utf8.len) {
            if (!in_quotes and (cmd_utf8[i] == ' ' or cmd_utf8[i] == '\t')) break;
            if (cmd_utf8[i] == '\\') {
                var bs: usize = 0;
                while (i < cmd_utf8.len and cmd_utf8[i] == '\\') : (i += 1) bs += 1;
                if (i < cmd_utf8.len and cmd_utf8[i] == '"') {
                    for (0..(bs / 2)) |_| try tok.append(a, '\\');
                    if (bs % 2 == 1) {
                        try tok.append(a, '"');
                        i += 1;
                    } else {
                        if (in_quotes and i + 1 < cmd_utf8.len and cmd_utf8[i + 1] == '"') {
                            try tok.append(a, '"');
                            i += 2;
                        } else {
                            in_quotes = !in_quotes;
                            i += 1;
                        }
                    }
                } else {
                    for (0..bs) |_| try tok.append(a, '\\');
                }
            } else if (cmd_utf8[i] == '"') {
                if (in_quotes and i + 1 < cmd_utf8.len and cmd_utf8[i + 1] == '"') {
                    try tok.append(a, '"');
                    i += 2;
                } else {
                    in_quotes = !in_quotes;
                    i += 1;
                }
            } else {
                try tok.append(a, cmd_utf8[i]);
                i += 1;
            }
        }
        try argv.append(a, try tok.toOwnedSlice(a));
    }
    return argv;
}

fn isExecutableFile(path_z: [*:0]const u8) bool {
    var stx: linux.Statx = undefined;
    if (linux.errno(linux.statx(linux.AT.FDCWD, path_z, 0, .{ .TYPE = true, .MODE = true }, &stx)) != .SUCCESS) return false;
    if ((stx.mode & linux.S.IFMT) != linux.S.IFREG) return false;
    return linux.errno(linux.access(path_z, 1)) == .SUCCESS; // X_OK
}

fn pathExists(path_z: [*:0]const u8) bool {
    var stx: linux.Statx = undefined;
    return linux.errno(linux.statx(linux.AT.FDCWD, path_z, 0, .{}, &stx)) == .SUCCESS;
}

fn resolveProgram(a: std.mem.Allocator, raw_prog: []const u8) !?[:0]u8 {
    // 1. If it looks like a Windows path or contains a slash/backslash, translate directly.
    if (std.mem.indexOfAny(u8, raw_prog, "\\/:") != null) {
        var buf: [1024]u8 = undefined;
        if (k32.translateWinPath(raw_prog, &buf)) |t| {
            if (isExecutableFile(t.ptr)) return try a.dupeZ(u8, t);
            if (t.len > 4 and std.ascii.eqlIgnoreCase(t[t.len - 4 ..], ".exe")) {
                const stripped = try a.dupeZ(u8, t[0 .. t.len - 4]);
                if (isExecutableFile(stripped.ptr)) return stripped;
                a.free(stripped);
            }
        }
        return null;
    }

    // 2. Search Linux PATH for bare command name (handling optional .exe suffix & python -> python3).
    const path_env: []const u8 = if (comptime builtin.link_libc) blk: {
        const p = std.c.getenv("PATH") orelse break :blk "/usr/local/bin:/usr/bin:/bin";
        break :blk std.mem.span(p);
    } else "/usr/local/bin:/usr/bin:/bin";

    var candidates: [3][]const u8 = undefined;
    var n_cand: usize = 0;
    candidates[n_cand] = raw_prog;
    n_cand += 1;
    var base = raw_prog;
    if (raw_prog.len > 4 and std.ascii.eqlIgnoreCase(raw_prog[raw_prog.len - 4 ..], ".exe")) {
        base = raw_prog[0 .. raw_prog.len - 4];
        candidates[n_cand] = base;
        n_cand += 1;
    }
    if (std.ascii.eqlIgnoreCase(base, "python")) {
        candidates[n_cand] = "python3";
        n_cand += 1;
    }

    for (candidates[0..n_cand]) |cand| {
        var it = std.mem.splitScalar(u8, path_env, ':');
        while (it.next()) |dir| {
            if (dir.len == 0) continue;
            const full = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ dir, cand }, 0);
            if (isExecutableFile(full.ptr)) return full;
            a.free(full);
        }
    }
    return null;
}

fn translateArgIfWinPath(a: std.mem.Allocator, arg: []const u8) ![:0]u8 {
    // Unambiguous Windows absolute/verbatim paths: \\?\..., Z:\..., C:\...
    const has_drive = arg.len >= 3 and std.ascii.isAlphabetic(arg[0]) and arg[1] == ':' and (arg[2] == '\\' or arg[2] == '/');
    const has_verbatim = std.mem.startsWith(u8, arg, "\\\\?\\") or std.mem.startsWith(u8, arg, "\\\\.\\");
    if (has_drive or has_verbatim) {
        var buf: [1024]u8 = undefined;
        if (k32.translateWinPath(arg, &buf)) |t| return try a.dupeZ(u8, t);
    }
    // Relative path with backslashes (e.g. sub\dir\script.py):
    // convert only if it isn't a flag and the converted path exists on disk.
    if (arg.len > 0 and arg[0] != '-' and std.mem.indexOfScalar(u8, arg, '\\') != null) {
        var buf: [1024]u8 = undefined;
        if (k32.translateWinPath(arg, &buf)) |t| {
            if (pathExists(t.ptr)) return try a.dupeZ(u8, t);
        }
    }
    return try a.dupeZ(u8, arg);
}

fn translateEnvEntryForLinux(a: std.mem.Allocator, entry: []const u8) ![:0]u8 {
    // Convert Windows-style PATH=Z:\a;Z:\b back to Linux PATH=/a:/b for host children.
    if (entry.len > 5 and std.ascii.eqlIgnoreCase(entry[0..5], "PATH=")) {
        const val = entry[5..];
        if (std.mem.indexOfScalar(u8, val, ';') != null or std.mem.startsWith(u8, val, "Z:\\") or std.mem.startsWith(u8, val, "z:\\")) {
            var out: std.ArrayList(u8) = .empty;
            try out.appendSlice(a, "PATH=");
            var it = std.mem.splitScalar(u8, val, ';');
            var first = true;
            while (it.next()) |seg| {
                if (seg.len == 0) continue;
                var buf: [1024]u8 = undefined;
                const mapped: []const u8 = if (k32.translateWinPath(seg, &buf)) |t| t else seg;
                if (!first) try out.append(a, ':');
                first = false;
                try out.appendSlice(a, mapped);
            }
            try out.append(a, 0);
            const slice = try out.toOwnedSlice(a);
            return slice[0 .. slice.len - 1 :0];
        }
    }
    return try a.dupeZ(u8, entry);
}

fn buildEnvp(a: std.mem.Allocator, env_raw: ?*anyopaque, flags: u32) !?[*:null]?[*:0]u8 {
    const raw = env_raw orelse return null;
    var list: std.ArrayList(?[*:0]u8) = .empty;
    if (flags & CREATE_UNICODE_ENVIRONMENT != 0) {
        const w: [*]const u16 = @ptrCast(@alignCast(raw));
        var i: usize = 0;
        while (w[i] != 0) {
            const start = i;
            while (w[i] != 0) : (i += 1) {}
            const u8s = try std.unicode.utf16LeToUtf8Alloc(a, w[start..i]);
            const fixed = try translateEnvEntryForLinux(a, u8s);
            try list.append(a, fixed.ptr);
            i += 1;
        }
    } else {
        const s: [*]const u8 = @ptrCast(raw);
        var i: usize = 0;
        while (s[i] != 0) {
            const start = i;
            while (s[i] != 0) : (i += 1) {}
            const fixed = try translateEnvEntryForLinux(a, s[start..i]);
            try list.append(a, fixed.ptr);
            i += 1;
        }
    }
    try list.append(a, null);
    const slice = try list.toOwnedSlice(a);
    return @ptrCast(slice.ptr);
}

fn dupToSafeFd(fd: i32) i32 {
    const F_DUPFD: u32 = 0;
    const rc = linux.fcntl(fd, F_DUPFD, 10);
    if (linux.errno(rc) == .SUCCESS) return @intCast(rc);
    return -1;
}

pub fn CreateProcessW(
    app: ?[*:0]const u16,
    cmd: ?[*:0]u16,
    pa: ?*anyopaque,
    ta: ?*anyopaque,
    inh: u32,
    flags: u32,
    env: ?*anyopaque,
    dir: ?[*:0]const u16,
    si_raw: ?*anyopaque,
    pi_raw: ?*anyopaque,
) callconv(W) u32 {
    _ = pa;
    _ = ta;
    _ = inh;
    if (pi_raw) |p| @memset(@as([*]u8, @ptrCast(p))[0..@sizeOf(PROCESS_INFORMATION)], 0);

    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var cmd_argv: std.ArrayList([]u8) = .empty;
    if (cmd) |cl| {
        const cl_u8 = std.unicode.utf16LeToUtf8Alloc(a, std.mem.span(cl)) catch {
            lastError(87);
            return 0;
        };
        cmd_argv = parseWinCommandLine(a, cl_u8) catch {
            lastError(8);
            return 0;
        };
    }

    const app_u8: ?[]u8 = if (app) |ap| (std.unicode.utf16LeToUtf8Alloc(a, std.mem.span(ap)) catch {
        lastError(87);
        return 0;
    }) else null;

    const prog_raw: []const u8 = app_u8 orelse (if (cmd_argv.items.len > 0) cmd_argv.items[0] else {
        lastError(87);
        return 0;
    });

    const prog_path = (resolveProgram(a, prog_raw) catch {
        lastError(8);
        return 0;
    }) orelse {
        if (traceOn()) std.debug.print("[WINS:proc64] CreateProcessW: program not found: \"{s}\"\n", .{prog_raw});
        lastError(2); // ERROR_FILE_NOT_FOUND
        return 0;
    };

    var exec_argv: std.ArrayList(?[*:0]u8) = .empty;
    exec_argv.append(a, prog_path.ptr) catch {
        lastError(8);
        return 0;
    };
    const arg_start: usize = if (cmd_argv.items.len > 0) 1 else 0;
    for (cmd_argv.items[arg_start..]) |arg| {
        const translated = translateArgIfWinPath(a, arg) catch {
            lastError(8);
            return 0;
        };
        exec_argv.append(a, translated.ptr) catch {
            lastError(8);
            return 0;
        };
    }
    exec_argv.append(a, null) catch {
        lastError(8);
        return 0;
    };

    var cwd_z: ?[:0]u8 = null;
    if (dir) |d| {
        const d_u8 = std.unicode.utf16LeToUtf8Alloc(a, std.mem.span(d)) catch {
            lastError(87);
            return 0;
        };
        var cbuf: [1024]u8 = undefined;
        if (k32.translateWinPath(d_u8, &cbuf)) |t| {
            cwd_z = a.dupeZ(u8, t) catch null;
        }
    }

    const envp: [*:null]?[*:0]u8 = (buildEnvp(a, env, flags) catch {
        lastError(8);
        return 0;
    }) orelse (if (comptime builtin.link_libc) c_environ.environ else blk: {
        var empty: [1:null]?[*:0]u8 = .{null};
        break :blk &empty;
    });

    var use_std = false;
    var std_in_fd: ?i32 = null;
    var std_out_fd: ?i32 = null;
    var std_err_fd: ?i32 = null;
    if (si_raw) |raw_si| {
        const si: *const STARTUPINFOW = @ptrCast(@alignCast(raw_si));
        if (si.cb >= @sizeOf(STARTUPINFOW) and (si.dwFlags & STARTF_USESTDHANDLES) != 0) {
            use_std = true;
            std_in_fd = fdForHandle(si.hStdInput);
            std_out_fd = fdForHandle(si.hStdOutput);
            std_err_fd = fdForHandle(si.hStdError);
        }
    }

    if (traceOn()) {
        std.debug.print("[WINS:proc64] CreateProcessW exec=\"{s}\" argc={d} use_std={}\n", .{ prog_path, exec_argv.items.len - 1, use_std });
    }

    const proc_ev = threads.createEvent(true, false, null);
    if (proc_ev == 0) {
        lastError(8);
        return 0;
    }

    lockProcs();
    var slot_opt: ?usize = null;
    for (&child_procs, 0..) |*slot, idx| {
        if (!slot.in_use) {
            slot_opt = idx;
            slot.* = .{ .in_use = true, .handle = proc_ev, .pid = 0, .exited = false, .exit_code = threads.STILL_ACTIVE, .handle_closed = false };
            break;
        }
    }
    proc_lock.unlock();
    const slot_idx = slot_opt orelse {
        _ = threads.closeHandle(proc_ev);
        lastError(8);
        return 0;
    };

    const pid_rc = linux.fork();
    const fork_err = linux.errno(pid_rc);
    if (fork_err != .SUCCESS) {
        lockProcs();
        child_procs[slot_idx].in_use = false;
        proc_lock.unlock();
        _ = threads.closeHandle(proc_ev);
        lastError(k32.win32ErrorFromErrno(fork_err));
        return 0;
    }

    if (pid_rc == 0) {
        // Child process: wire stdin/stdout/stderr, chdir, close inherited pipe ends, execve.
        if (use_std) {
            const devnull: i32 = blk: {
                const fd = linux.open("/dev/null", .{ .ACCMODE = .RDWR }, 0);
                break :blk if (linux.errno(fd) == .SUCCESS) @intCast(fd) else -1;
            };
            const s0 = dupToSafeFd(std_in_fd orelse devnull);
            const s1 = dupToSafeFd(std_out_fd orelse devnull);
            const s2 = dupToSafeFd(std_err_fd orelse devnull);
            if (s0 >= 0) _ = linux.dup2(s0, 0);
            if (s1 >= 0) _ = linux.dup2(s1, 1);
            if (s2 >= 0) _ = linux.dup2(s2, 2);
        }
        // Clear FD_CLOEXEC on 0, 1, 2 and close all higher fds so child doesn't hold parent pipe ends.
        const F_SETFD: u32 = 2;
        _ = linux.fcntl(0, F_SETFD, 0);
        _ = linux.fcntl(1, F_SETFD, 0);
        _ = linux.fcntl(2, F_SETFD, 0);
        var fd_i: i32 = 3;
        while (fd_i < 1024) : (fd_i += 1) _ = linux.close(fd_i);

        if (cwd_z) |cd| _ = linux.chdir(cd.ptr);
        const argv_ptr: [*:null]const ?[*:0]const u8 = @ptrCast(exec_argv.items.ptr);
        const envp_ptr: [*:null]const ?[*:0]const u8 = @ptrCast(envp);
        _ = linux.execve(prog_path.ptr, argv_ptr, envp_ptr);
        linux.exit_group(127);
    }

    const child_pid: linux.pid_t = @intCast(pid_rc);
    lockProcs();
    child_procs[slot_idx].pid = child_pid;
    proc_lock.unlock();

    if (!spawnDetached(&reaperThreadRaw, @ptrFromInt(slot_idx))) {
        _ = linux.kill(child_pid, linux.SIG.KILL);
        var st: u32 = 0;
        _ = linux.waitpid(child_pid, &st, 0);
        lockProcs();
        child_procs[slot_idx].in_use = false;
        proc_lock.unlock();
        _ = threads.closeHandle(proc_ev);
        lastError(8);
        return 0;
    }

    const dummy_thread = threads.createEvent(true, true, null);
    if (pi_raw) |raw_pi| {
        const pi: *PROCESS_INFORMATION = @ptrCast(@alignCast(raw_pi));
        pi.* = .{
            .hProcess = proc_ev,
            .hThread = dummy_thread,
            .dwProcessId = @intCast(child_pid),
            .dwThreadId = @intCast(child_pid),
        };
    }
    return 1;
}

test "ProcessPrng fills buffer with non-all-zero bytes" {
    var buf: [32]u8 = [_]u8{0} ** 32;
    try std.testing.expectEqual(@as(i32, 1), ProcessPrng(&buf, buf.len));
    var any_nz = false;
    for (buf) |b| if (b != 0) {
        any_nz = true;
    };
    try std.testing.expect(any_nz);
}

test "parseWinCommandLine handles quotes and backslashes" {
    const a = std.testing.allocator;
    var args = try parseWinCommandLine(a, "python \"Z:\\a b\\script.py\" --flag \"val\\\"1\"");
    defer {
        for (args.items) |s| a.free(s);
        args.deinit(a);
    }
    try std.testing.expectEqual(@as(usize, 4), args.items.len);
    try std.testing.expectEqualStrings("python", args.items[0]);
    try std.testing.expectEqualStrings("Z:\\a b\\script.py", args.items[1]);
    try std.testing.expectEqualStrings("--flag", args.items[2]);
    try std.testing.expectEqualStrings("val\"1", args.items[3]);
}

var test_last_err: u32 = 0;
fn testSetLastErr(code: u32) void {
    test_last_err = code;
}

test "readFileOverlappedPipe handles async pending read, EOF, and CancelIo" {
    const prev_hook = set_last_error;
    set_last_error = &testSetLastErr;
    defer set_last_error = prev_hook;

    var fds: [2]i32 = undefined;
    try std.testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.pipe2(&fds, .{ .CLOEXEC = true })));
    defer _ = linux.close(fds[0]);
    var write_open = true;
    defer if (write_open) {
        _ = linux.close(fds[1]);
    };

    const ev = threads.createEvent(true, true, null);
    try std.testing.expect(ev != 0);
    defer _ = threads.closeHandle(ev);

    var buf: [32]u8 = undefined;
    var ov = WinOverlapped{ .Internal = 0, .InternalHigh = 0, .Offset = 0, .OffsetHigh = 0, .hEvent = ev };
    var got: u32 = 0;
    test_last_err = 0;

    // 1. Empty pipe -> async ERROR_IO_PENDING (997).
    try std.testing.expectEqual(@as(i32, 0), readFileOverlappedPipe(fds[0], &buf, buf.len, &got, &ov));
    try std.testing.expectEqual(@as(u32, 997), test_last_err);

    // 2. Write payload to pipe -> event wakes, GetOverlappedResult returns bytes.
    const msg = "hello evo";
    _ = linux.write(fds[1], msg.ptr, msg.len);
    try std.testing.expectEqual(@as(?u32, 0), threads.waitOne(ev, 2000));
    var xfer: u32 = 0;
    try std.testing.expectEqual(@as(i32, 1), GetOverlappedResult(0x1000 + @as(usize, @intCast(fds[0])), &ov, &xfer, 1));
    try std.testing.expectEqual(@as(u32, msg.len), xfer);
    try std.testing.expectEqualStrings(msg, buf[0..xfer]);

    // 3. Pending read cancelled via CancelIo -> ERROR_OPERATION_ABORTED (995).
    test_last_err = 0;
    try std.testing.expectEqual(@as(i32, 0), readFileOverlappedPipe(fds[0], &buf, buf.len, &got, &ov));
    try std.testing.expectEqual(@as(u32, 997), test_last_err);
    try std.testing.expectEqual(@as(i32, 1), CancelIo(0x1000 + @as(usize, @intCast(fds[0]))));
    try std.testing.expectEqual(@as(i32, 0), GetOverlappedResult(0x1000 + @as(usize, @intCast(fds[0])), &ov, &xfer, 1));
    try std.testing.expectEqual(@as(u32, 995), test_last_err);

    // 4. Close write end -> immediate ERROR_BROKEN_PIPE (109).
    _ = linux.close(fds[1]);
    write_open = false;
    test_last_err = 0;
    try std.testing.expectEqual(@as(i32, 0), readFileOverlappedPipe(fds[0], &buf, buf.len, &got, &ov));
    try std.testing.expectEqual(@as(u32, 109), test_last_err);
}
