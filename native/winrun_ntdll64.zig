//! ntdll.dll entry points for winload64 (x86-64, Win64 ABI) that loader stubs and
//! DRM wrappers (SteamStub's in-memory SteamDRMP module, Arxan) resolve by name.
//!
//! Every answer describes this process as it really is: no debugger is attached
//! (WINS never attaches one), so the debug-port / debug-object / debug-flags
//! queries report exactly that. Classes WINS does not model fail with
//! STATUS_INVALID_INFO_CLASS rather than inventing data.
const std = @import("std");
const linux = std.os.linux;
const k32 = @import("winrun_kernel32.zig");
const W: std.builtin.CallingConvention = .{ .x86_64_win = .{} };

pub const STATUS_SUCCESS: i32 = 0;
pub const STATUS_PENDING: i32 = 0x00000103;
pub const STATUS_NOT_IMPLEMENTED: i32 = @bitCast(@as(u32, 0xC0000002));
pub const STATUS_INFO_LENGTH_MISMATCH: i32 = @bitCast(@as(u32, 0xC0000004));
pub const STATUS_INVALID_INFO_CLASS: i32 = @bitCast(@as(u32, 0xC0000003));
pub const STATUS_INVALID_PARAMETER: i32 = @bitCast(@as(u32, 0xC000000D));
pub const STATUS_END_OF_FILE: i32 = @bitCast(@as(u32, 0xC0000011));
pub const STATUS_ACCESS_DENIED: i32 = @bitCast(@as(u32, 0xC0000022));
pub const STATUS_OBJECT_NAME_INVALID: i32 = @bitCast(@as(u32, 0xC0000033));
pub const STATUS_OBJECT_NAME_NOT_FOUND: i32 = @bitCast(@as(u32, 0xC0000034));
pub const STATUS_OBJECT_NAME_COLLISION: i32 = @bitCast(@as(u32, 0xC0000035));
pub const STATUS_OBJECT_PATH_NOT_FOUND: i32 = @bitCast(@as(u32, 0xC000003A));
pub const STATUS_INSUFFICIENT_RESOURCES: i32 = @bitCast(@as(u32, 0xC000009A));
pub const STATUS_PIPE_BROKEN: i32 = @bitCast(@as(u32, 0xC000014B));
pub const STATUS_PORT_NOT_SET: i32 = @bitCast(@as(u32, 0xC0000353));
pub const STATUS_INVALID_HANDLE: i32 = @bitCast(@as(u32, 0xC0000008));

/// Sentinel handle for `\Device\NamedPipe\` directory opens used by Rust's
/// anon_pipe() as ObjectAttributes.RootDirectory.
pub const NAMED_PIPE_ROOT_HANDLE: usize = 0x7FFD_5049_5045_0001;

/// Hook to signal Win32 event handles when NtReadFile/NtWriteFile complete.
pub var set_event_hook: ?*const fn (usize) bool = null;

pub const UNICODE_STRING = extern struct {
    Length: u16,
    MaximumLength: u16,
    _pad: u32 = 0,
    Buffer: ?[*]const u16,
};

pub const OBJECT_ATTRIBUTES = extern struct {
    Length: u32,
    _pad0: u32 = 0,
    RootDirectory: usize,
    ObjectName: ?*const UNICODE_STRING,
    Attributes: u32,
    _pad1: u32 = 0,
    SecurityDescriptor: ?*anyopaque,
    SecurityQualityOfService: ?*anyopaque,
};

pub const IO_STATUS_BLOCK = extern struct {
    Status: usize,
    Information: usize,
};

const PendingPipe = struct {
    used: bool = false,
    server_handle: usize = 0,
    name_len: u16 = 0,
    name: [256]u8 = [_]u8{0} ** 256,
    client_fd: i32 = -1,
};

var pipe_lock: std.atomic.Mutex = .unlocked;
var pending_pipes: [64]PendingPipe = [_]PendingPipe{.{}} ** 64;

fn lockPipes() void {
    while (!pipe_lock.tryLock()) std.atomic.spinLoopHint();
}

fn unicodeStringToUtf8(us: ?*const UNICODE_STRING, out: []u8) ?[]const u8 {
    const s = us orelse return null;
    const raw = s.Buffer orelse return if (s.Length == 0) out[0..0] else null;
    const units: usize = s.Length / 2;
    const n = std.unicode.utf16LeToUtf8(out, raw[0..units]) catch return null;
    return out[0..n];
}

fn stripNamedPipePrefix(name: []const u8) ?[]const u8 {
    const prefixes = [_][]const u8{
        "\\Device\\NamedPipe\\",
        "\\??\\pipe\\",
        "\\\\.\\pipe\\",
        "\\\\?\\pipe\\",
    };
    for (prefixes) |p| {
        if (name.len >= p.len and std.ascii.eqlIgnoreCase(name[0..p.len], p)) {
            return name[p.len..];
        }
    }
    return null;
}

fn isNamedPipeRoot(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "\\Device\\NamedPipe\\") or
        std.ascii.eqlIgnoreCase(name, "\\Device\\NamedPipe");
}

fn fdForHandle(h: usize) ?i32 {
    return switch (h) {
        0xFFFFFFF6 => 0,
        0xFFFFFFF5 => 1,
        0xFFFFFFF4 => 2,
        else => if (h >= 0x1000 and h < 0x5000) @intCast(h - 0x1000) else null,
    };
}

fn ntStatusFromErrno(e: linux.E) i32 {
    return switch (e) {
        .SUCCESS => STATUS_SUCCESS,
        .NOENT => STATUS_OBJECT_NAME_NOT_FOUND,
        .NOTDIR => STATUS_OBJECT_PATH_NOT_FOUND,
        .ACCES, .PERM => STATUS_ACCESS_DENIED,
        .EXIST => STATUS_OBJECT_NAME_COLLISION,
        .BADF => STATUS_INVALID_HANDLE,
        .PIPE, .CONNRESET => STATUS_PIPE_BROKEN,
        .INVAL => STATUS_INVALID_PARAMETER,
        else => STATUS_INSUFFICIENT_RESOURCES,
    };
}

pub fn RtlNtStatusToDosError(status: u32) callconv(W) u32 {
    return switch (status) {
        0x00000000 => 0, // STATUS_SUCCESS -> ERROR_SUCCESS
        0x00000103 => 997, // STATUS_PENDING -> ERROR_IO_PENDING
        0x80000005 => 234, // STATUS_BUFFER_OVERFLOW -> ERROR_MORE_DATA
        0xC0000002 => 1, // STATUS_NOT_IMPLEMENTED -> ERROR_INVALID_FUNCTION
        0xC0000005 => 998, // STATUS_ACCESS_VIOLATION -> ERROR_NOACCESS
        0xC0000008 => 6, // STATUS_INVALID_HANDLE -> ERROR_INVALID_HANDLE
        0xC000000D => 87, // STATUS_INVALID_PARAMETER -> ERROR_INVALID_PARAMETER
        0xC000000F, 0xC0000034 => 2, // STATUS_NO_SUCH_FILE / STATUS_OBJECT_NAME_NOT_FOUND -> ERROR_FILE_NOT_FOUND
        0xC0000011 => 38, // STATUS_END_OF_FILE -> ERROR_HANDLE_EOF
        0xC0000022, 0xC00000BA => 5, // STATUS_ACCESS_DENIED / STATUS_FILE_IS_A_DIRECTORY -> ERROR_ACCESS_DENIED
        0xC0000023 => 122, // STATUS_BUFFER_TOO_SMALL -> ERROR_INSUFFICIENT_BUFFER
        0xC0000033 => 123, // STATUS_OBJECT_NAME_INVALID -> ERROR_INVALID_NAME
        0xC0000035 => 183, // STATUS_OBJECT_NAME_COLLISION -> ERROR_ALREADY_EXISTS
        0xC000003A => 3, // STATUS_OBJECT_PATH_NOT_FOUND -> ERROR_PATH_NOT_FOUND
        0xC0000043 => 32, // STATUS_SHARING_VIOLATION -> ERROR_SHARING_VIOLATION
        0xC000009A => 1450, // STATUS_INSUFFICIENT_RESOURCES -> ERROR_NO_SYSTEM_RESOURCES
        0xC00000AC => 231, // STATUS_PIPE_NOT_AVAILABLE -> ERROR_PIPE_BUSY
        0xC00000AD => 230, // STATUS_INVALID_PIPE_STATE -> ERROR_BAD_PIPE
        0xC00000B0 => 233, // STATUS_PIPE_DISCONNECTED -> ERROR_PIPE_NOT_CONNECTED
        0xC00000B1 => 232, // STATUS_PIPE_CLOSING -> ERROR_NO_DATA
        0xC0000101 => 145, // STATUS_DIRECTORY_NOT_EMPTY -> ERROR_DIR_NOT_EMPTY
        0xC0000103 => 267, // STATUS_NOT_A_DIRECTORY -> ERROR_DIRECTORY
        0xC0000120 => 995, // STATUS_CANCELLED -> ERROR_OPERATION_ABORTED
        0xC000014B => 109, // STATUS_PIPE_BROKEN -> ERROR_BROKEN_PIPE
        else => if (status < 0x10000) status else 317, // ERROR_MR_MID_NOT_FOUND
    };
}

/// NtCreateNamedPipeFile: creates a real Linux pipe (or UNIX stream socketpair
/// for duplex access) and registers the client end under the pipe's NT name so
/// the matching NtOpenFile retrieves it. Used by Rust std's anon_pipe().
fn NtCreateNamedPipeFile(
    file_handle: ?*usize,
    desired_access: u32,
    object_attributes: ?*const OBJECT_ATTRIBUTES,
    io_status_block: ?*IO_STATUS_BLOCK,
    share_access: u32,
    create_disposition: u32,
    create_options: u32,
    named_pipe_type: u32,
    read_mode: u32,
    completion_mode: u32,
    max_instances: u32,
    inbound_quota: u32,
    outbound_quota: u32,
    default_timeout: ?*const i64,
) callconv(W) i32 {
    _ = share_access;
    _ = create_disposition;
    _ = create_options;
    _ = named_pipe_type;
    _ = read_mode;
    _ = completion_mode;
    _ = max_instances;
    _ = inbound_quota;
    _ = outbound_quota;
    _ = default_timeout;
    const out_h = file_handle orelse return STATUS_INVALID_PARAMETER;
    const oa = object_attributes orelse return STATUS_INVALID_PARAMETER;
    var name_buf: [512]u8 = undefined;
    const raw_name = unicodeStringToUtf8(oa.ObjectName, &name_buf) orelse return STATUS_OBJECT_NAME_INVALID;
    const pipe_key: []const u8 = if (oa.RootDirectory == NAMED_PIPE_ROOT_HANDLE)
        std.mem.trimStart(u8, raw_name, "\\")
    else
        stripNamedPipePrefix(raw_name) orelse raw_name;
    // Empty ObjectName relative to \Device\NamedPipe\ creates a true anonymous pipe
    // (Rust std's anon_pipe() does this, then calls NtOpenFile with RootDirectory=server_h, ObjectName="").
    const is_anon = (oa.RootDirectory == NAMED_PIPE_ROOT_HANDLE and pipe_key.len == 0);
    if (!is_anon and (pipe_key.len == 0 or pipe_key.len > 256)) return STATUS_OBJECT_NAME_INVALID;

    const want_read = (desired_access & (0x80000000 | 0x00000001)) != 0; // GENERIC_READ | FILE_READ_DATA
    const want_write = (desired_access & (0x40000000 | 0x00000002)) != 0; // GENERIC_WRITE | FILE_WRITE_DATA

    var fds: [2]i32 = .{ -1, -1 };
    var server_fd: i32 = -1;
    var client_fd: i32 = -1;
    if (want_read and want_write) {
        const rc = linux.socketpair(linux.AF.UNIX, linux.SOCK.STREAM, 0, &fds);
        if (linux.errno(rc) != .SUCCESS) return ntStatusFromErrno(linux.errno(rc));
        server_fd = fds[0];
        client_fd = fds[1];
    } else {
        const rc = linux.pipe2(&fds, .{});
        if (linux.errno(rc) != .SUCCESS) return ntStatusFromErrno(linux.errno(rc));
        if (want_write and !want_read) {
            server_fd = fds[1];
            client_fd = fds[0];
        } else {
            server_fd = fds[0];
            client_fd = fds[1];
        }
    }

    const server_h: usize = 0x1000 + @as(usize, @intCast(server_fd));
    lockPipes();
    defer pipe_lock.unlock();
    var slot_idx: ?usize = null;
    for (&pending_pipes, 0..) |*slot, idx| {
        if (!is_anon and slot.used and slot.name_len == pipe_key.len and std.ascii.eqlIgnoreCase(slot.name[0..slot.name_len], pipe_key)) {
            _ = linux.close(server_fd);
            _ = linux.close(client_fd);
            return STATUS_OBJECT_NAME_COLLISION;
        }
        if (!slot.used and slot_idx == null) slot_idx = idx;
    }
    const idx = slot_idx orelse {
        _ = linux.close(server_fd);
        _ = linux.close(client_fd);
        return STATUS_INSUFFICIENT_RESOURCES;
    };
    pending_pipes[idx].used = true;
    pending_pipes[idx].server_handle = server_h;
    pending_pipes[idx].name_len = @intCast(pipe_key.len);
    if (pipe_key.len > 0) @memcpy(pending_pipes[idx].name[0..pipe_key.len], pipe_key);
    pending_pipes[idx].client_fd = client_fd;

    out_h.* = server_h;
    if (io_status_block) |iosb| {
        iosb.Status = 0;
        iosb.Information = 2; // FILE_CREATED
    }
    if (traceOn()) std.debug.print("[WINS:ntdll] NtCreateNamedPipeFile(\"{s}\", anon={}, access=0x{x}) -> h=0x{x} (sfd={d}, cfd={d})\n", .{ pipe_key, is_anon, desired_access, out_h.*, server_fd, client_fd });
    return STATUS_SUCCESS;
}

fn NtOpenFile(
    file_handle: ?*usize,
    desired_access: u32,
    object_attributes: ?*const OBJECT_ATTRIBUTES,
    io_status_block: ?*IO_STATUS_BLOCK,
    share_access: u32,
    open_options: u32,
) callconv(W) i32 {
    _ = share_access;
    const out_h = file_handle orelse return STATUS_INVALID_PARAMETER;
    const oa = object_attributes orelse return STATUS_INVALID_PARAMETER;
    var name_buf: [1024]u8 = undefined;
    const raw_name = unicodeStringToUtf8(oa.ObjectName, &name_buf) orelse return STATUS_OBJECT_NAME_INVALID;

    if (oa.RootDirectory == 0 and isNamedPipeRoot(raw_name)) {
        out_h.* = NAMED_PIPE_ROOT_HANDLE;
        if (io_status_block) |iosb| {
            iosb.Status = 0;
            iosb.Information = 1; // FILE_OPENED
        }
        if (traceOn()) std.debug.print("[WINS:ntdll] NtOpenFile(\"{s}\") -> NAMED_PIPE_ROOT_HANDLE\n", .{raw_name});
        return STATUS_SUCCESS;
    }

    // Relative open with empty name against a server pipe handle (Rust anon_pipe client end).
    if (oa.RootDirectory != 0 and raw_name.len == 0) {
        lockPipes();
        defer pipe_lock.unlock();
        for (&pending_pipes) |*slot| {
            if (slot.used and slot.server_handle == oa.RootDirectory) {
                const cfd = slot.client_fd;
                slot.used = false;
                slot.server_handle = 0;
                slot.client_fd = -1;
                out_h.* = 0x1000 + @as(usize, @intCast(cfd));
                if (io_status_block) |iosb| {
                    iosb.Status = 0;
                    iosb.Information = 1; // FILE_OPENED
                }
                if (traceOn()) std.debug.print("[WINS:ntdll] NtOpenFile(anon client of 0x{x}) -> h=0x{x} (cfd={d})\n", .{ oa.RootDirectory, out_h.*, cfd });
                return STATUS_SUCCESS;
            }
        }
        return STATUS_OBJECT_NAME_NOT_FOUND;
    }

    const pipe_key_opt: ?[]const u8 = if (oa.RootDirectory == NAMED_PIPE_ROOT_HANDLE)
        std.mem.trimStart(u8, raw_name, "\\")
    else
        stripNamedPipePrefix(raw_name);

    if (pipe_key_opt) |pipe_key| {
        lockPipes();
        defer pipe_lock.unlock();
        for (&pending_pipes) |*slot| {
            if (slot.used and slot.name_len > 0 and slot.name_len == pipe_key.len and std.ascii.eqlIgnoreCase(slot.name[0..slot.name_len], pipe_key)) {
                const cfd = slot.client_fd;
                slot.used = false;
                slot.server_handle = 0;
                slot.client_fd = -1;
                out_h.* = 0x1000 + @as(usize, @intCast(cfd));
                if (io_status_block) |iosb| {
                    iosb.Status = 0;
                    iosb.Information = 1; // FILE_OPENED
                }
                if (traceOn()) std.debug.print("[WINS:ntdll] NtOpenFile(pipe \"{s}\") -> h=0x{x} (cfd={d})\n", .{ pipe_key, out_h.*, cfd });
                return STATUS_SUCCESS;
            }
        }
        return STATUS_OBJECT_NAME_NOT_FOUND;
    }

    // Regular NT path open (e.g. \??\Z:\... or \??\C:\...).
    var path_in = raw_name;
    if (std.mem.startsWith(u8, path_in, "\\??\\")) path_in = path_in[4..];
    var host_buf: [1024]u8 = undefined;
    const host_path = k32.translateWinPath(path_in, &host_buf) orelse return STATUS_OBJECT_NAME_INVALID;
    const want_read = (desired_access & (0x80000000 | 0x00000001 | 0x00120089)) != 0;
    const want_write = (desired_access & (0x40000000 | 0x00000002 | 0x00000004)) != 0;
    const accmode: std.posix.ACCMODE = if (want_read and want_write) .RDWR else if (want_write) .WRONLY else .RDONLY;
    const is_dir = (open_options & 0x00000001) != 0; // FILE_DIRECTORY_FILE
    const fd_rc = linux.open(host_path.ptr, .{ .ACCMODE = accmode, .DIRECTORY = is_dir }, 0);
    const e = linux.errno(fd_rc);
    if (e != .SUCCESS) return ntStatusFromErrno(e);
    out_h.* = 0x1000 + @as(usize, @intCast(fd_rc));
    if (io_status_block) |iosb| {
        iosb.Status = 0;
        iosb.Information = 1; // FILE_OPENED
    }
    return STATUS_SUCCESS;
}

fn NtReadFile(
    file_handle: usize,
    event: usize,
    apc_routine: ?*anyopaque,
    apc_context: ?*anyopaque,
    io_status_block: ?*IO_STATUS_BLOCK,
    buffer: ?[*]u8,
    length: u32,
    byte_offset: ?*const i64,
    key: ?*const u32,
) callconv(W) i32 {
    _ = apc_routine;
    _ = apc_context;
    _ = key;
    const fd = fdForHandle(file_handle) orelse return STATUS_INVALID_HANDLE;
    if (buffer == null and length != 0) return STATUS_INVALID_PARAMETER;
    if (length == 0) {
        if (io_status_block) |iosb| {
            iosb.Status = 0;
            iosb.Information = 0;
        }
        if (event != 0) if (set_event_hook) |f| { _ = f(event); };
        return STATUS_SUCCESS;
    }
    const use_off = byte_offset != null and byte_offset.?.* >= 0;
    while (true) {
        const rc = if (use_off)
            linux.pread(fd, buffer.?, length, byte_offset.?.*)
        else
            linux.read(fd, buffer.?, length);
        const e = linux.errno(rc);
        if (e == .INTR) continue;
        if (e != .SUCCESS) {
            const st = ntStatusFromErrno(e);
            if (io_status_block) |iosb| {
                iosb.Status = @as(u32, @bitCast(st));
                iosb.Information = 0;
            }
            return st;
        }
        if (rc == 0) {
            if (io_status_block) |iosb| {
                iosb.Status = @as(u32, @bitCast(STATUS_END_OF_FILE));
                iosb.Information = 0;
            }
            return STATUS_END_OF_FILE;
        }
        if (io_status_block) |iosb| {
            iosb.Status = 0;
            iosb.Information = rc;
        }
        if (event != 0) if (set_event_hook) |f| { _ = f(event); };
        return STATUS_SUCCESS;
    }
}

fn NtWriteFile(
    file_handle: usize,
    event: usize,
    apc_routine: ?*anyopaque,
    apc_context: ?*anyopaque,
    io_status_block: ?*IO_STATUS_BLOCK,
    buffer: ?[*]const u8,
    length: u32,
    byte_offset: ?*const i64,
    key: ?*const u32,
) callconv(W) i32 {
    _ = apc_routine;
    _ = apc_context;
    _ = key;
    const fd = fdForHandle(file_handle) orelse return STATUS_INVALID_HANDLE;
    if (buffer == null and length != 0) return STATUS_INVALID_PARAMETER;
    if (length == 0) {
        if (io_status_block) |iosb| {
            iosb.Status = 0;
            iosb.Information = 0;
        }
        if (event != 0) if (set_event_hook) |f| { _ = f(event); };
        return STATUS_SUCCESS;
    }
    const use_off = byte_offset != null and byte_offset.?.* >= 0;
    var done: usize = 0;
    while (done < length) {
        const rc = if (use_off)
            linux.pwrite(fd, buffer.? + done, length - done, byte_offset.?.* + @as(i64, @intCast(done)))
        else
            linux.write(fd, buffer.? + done, length - done);
        const e = linux.errno(rc);
        if (e == .INTR) continue;
        if (e != .SUCCESS) {
            if (done > 0) break;
            const st = ntStatusFromErrno(e);
            if (io_status_block) |iosb| {
                iosb.Status = @as(u32, @bitCast(st));
                iosb.Information = 0;
            }
            return st;
        }
        if (rc == 0) break;
        done += rc;
    }
    if (io_status_block) |iosb| {
        iosb.Status = 0;
        iosb.Information = done;
    }
    if (event != 0) if (set_event_hook) |f| { _ = f(event); };
    return STATUS_SUCCESS;
}

/// Set by winrun64 once the PEB exists (ProcessBasicInformation needs it).
pub var peb_ptr: usize = 0;

const CURRENT_PROCESS: usize = @bitCast(@as(isize, -1));
const CURRENT_THREAD: usize = @bitCast(@as(isize, -2));

/// Threads that set ThreadHideFromDebugger. Windows keeps the flag per thread
/// (ETHREAD.HideFromDebugger) and NtQueryInformationThread reports it back;
/// protectors set it and then read it to detect a hooked ntdll, so the bit
/// must stick. Keyed by Linux tid for the current-thread pseudo handle, by
/// handle value otherwise.
var hidden_threads: [256]std.atomic.Value(usize) = [_]std.atomic.Value(usize){std.atomic.Value(usize).init(0)} ** 256;

fn threadKey(thread: usize) usize {
    return if (thread == CURRENT_THREAD) @as(usize, @intCast(linux.gettid())) | (@as(usize, 1) << 63) else thread;
}

fn isHidden(thread: usize) bool {
    const k = threadKey(thread);
    for (&hidden_threads) |*slot| if (slot.load(.acquire) == k) return true;
    return false;
}

fn traceOn() bool {
    if (comptime !@import("builtin").link_libc) return false;
    return std.c.getenv("WINS_TRACE") != null;
}

/// ThreadHideFromDebugger (0x11) with no buffer is the only class a caller can
/// set meaningfully here: there is no debugger to hide from, so it only records
/// the flag (see `hidden_threads`) and succeeds, as on Windows. Other classes
/// are not modelled.
fn NtSetInformationThread(thread: usize, class: u32, info: ?*anyopaque, len: u32) callconv(W) i32 {
    if (traceOn()) std.debug.print("[WINS:ntdll] NtSetInformationThread(0x{x}, class=0x{x}, info={?*}, len={d})\n", .{ thread, class, info, len });
    if (class == 0x11) {
        if (info != null or len != 0) return STATUS_INFO_LENGTH_MISMATCH;
        if (!isHidden(thread)) {
            const k = threadKey(thread);
            for (&hidden_threads) |*slot| if (slot.cmpxchgStrong(0, k, .acq_rel, .acquire) == null) break;
        }
        return STATUS_SUCCESS;
    }
    return STATUS_INVALID_INFO_CLASS;
}

fn put(comptime T: type, info: ?*anyopaque, len: u32, ret_len: ?*u32, v: T) i32 {
    if (ret_len) |r| r.* = @sizeOf(T);
    if (len != @sizeOf(T)) return STATUS_INFO_LENGTH_MISMATCH;
    const p = info orelse return STATUS_INFO_LENGTH_MISMATCH;
    @as(*align(1) T, @ptrCast(p)).* = v;
    return STATUS_SUCCESS;
}

fn NtQueryInformationProcess(proc: usize, class: u32, info: ?*anyopaque, len: u32, ret_len: ?*u32) callconv(W) i32 {
    if (traceOn()) std.debug.print("[WINS:ntdll] NtQueryInformationProcess(0x{x}, class=0x{x}, len={d})\n", .{ proc, class, len });
    if (proc != CURRENT_PROCESS) return STATUS_INVALID_HANDLE;
    switch (class) {
        0 => { // ProcessBasicInformation
            const PBI = extern struct { exit_status: i32, peb: usize, affinity: usize, base_prio: i32, pid: usize, parent: usize };
            return put(PBI, info, len, ret_len, .{
                .exit_status = 0x103, // STILL_ACTIVE
                .peb = peb_ptr,
                .affinity = 1,
                .base_prio = 8,
                .pid = @intCast(linux.getpid()),
                .parent = @intCast(linux.getppid()),
            });
        },
        7 => return put(usize, info, len, ret_len, 0), // ProcessDebugPort: none
        0x1e => { // ProcessDebugObjectHandle: no debug object exists
            if (len != @sizeOf(usize)) return STATUS_INFO_LENGTH_MISMATCH;
            if (info) |p| @as(*align(1) usize, @ptrCast(p)).* = 0;
            if (ret_len) |r| r.* = @sizeOf(usize);
            return STATUS_PORT_NOT_SET;
        },
        0x1f => return put(u32, info, len, ret_len, 1), // ProcessDebugFlags: NoDebugInherit set = not debugged
        else => return STATUS_INVALID_INFO_CLASS,
    }
}

fn NtQueryInformationThread(thread: usize, class: u32, info: ?*anyopaque, len: u32, ret_len: ?*u32) callconv(W) i32 {
    if (traceOn()) std.debug.print("[WINS:ntdll] NtQueryInformationThread(0x{x}, class=0x{x}, len={d})\n", .{ thread, class, len });
    if (class == 0x11) return put(u8, info, len, ret_len, @intFromBool(isHidden(thread))); // ThreadHideFromDebugger
    return STATUS_INVALID_INFO_CLASS;
}

fn NtClose(h: usize) callconv(W) i32 {
    if (h == NAMED_PIPE_ROOT_HANDLE) return STATUS_SUCCESS;
    if (h >= 0x1003 and h < 0x5000) _ = linux.close(@intCast(h - 0x1000));
    return STATUS_SUCCESS;
}

/// RtlGetVersion: the same Windows 10 version the kernel32 shims report.
fn RtlGetVersion(vi: ?*anyopaque) callconv(W) i32 {
    const p: [*]u8 = @ptrCast(vi orelse return STATUS_INVALID_INFO_CLASS);
    const size = std.mem.readInt(u32, p[0..4], .little);
    if (size < 20) return STATUS_INFO_LENGTH_MISMATCH;
    std.mem.writeInt(u32, p[4..8], 10, .little); // major
    std.mem.writeInt(u32, p[8..12], 0, .little); // minor
    std.mem.writeInt(u32, p[12..16], 19045, .little); // build
    std.mem.writeInt(u32, p[16..20], 2, .little); // VER_PLATFORM_WIN32_NT
    if (size > 20) @memset(p[20..@min(size, 276)], 0);
    return STATUS_SUCCESS;
}

pub fn lookup(sym: []const u8) ?usize {
    const table = .{
        .{ "NtSetInformationThread", &NtSetInformationThread },
        .{ "ZwSetInformationThread", &NtSetInformationThread },
        .{ "NtQueryInformationProcess", &NtQueryInformationProcess },
        .{ "ZwQueryInformationProcess", &NtQueryInformationProcess },
        .{ "NtQueryInformationThread", &NtQueryInformationThread },
        .{ "ZwQueryInformationThread", &NtQueryInformationThread },
        .{ "NtClose", &NtClose },
        .{ "NtCreateNamedPipeFile", &NtCreateNamedPipeFile },
        .{ "NtOpenFile", &NtOpenFile },
        .{ "NtReadFile", &NtReadFile },
        .{ "NtWriteFile", &NtWriteFile },
        .{ "RtlNtStatusToDosError", &RtlNtStatusToDosError },
        .{ "RtlGetVersion", &RtlGetVersion },
    };
    inline for (table) |e| if (std.mem.eql(u8, sym, e[0])) return @intFromPtr(e[1]);
    return null;
}

test "debug queries describe an undebugged process" {
    var port: usize = 99;
    try std.testing.expectEqual(STATUS_SUCCESS, NtQueryInformationProcess(CURRENT_PROCESS, 7, &port, 8, null));
    try std.testing.expectEqual(@as(usize, 0), port);
    var obj: usize = 99;
    try std.testing.expectEqual(STATUS_PORT_NOT_SET, NtQueryInformationProcess(CURRENT_PROCESS, 0x1e, &obj, 8, null));
    try std.testing.expectEqual(@as(usize, 0), obj);
    var flags: u32 = 0;
    try std.testing.expectEqual(STATUS_SUCCESS, NtQueryInformationProcess(CURRENT_PROCESS, 0x1f, &flags, 4, null));
    try std.testing.expectEqual(@as(u32, 1), flags);
    // wrong length is refused, never written
    var small: u32 = 7;
    try std.testing.expectEqual(STATUS_INFO_LENGTH_MISMATCH, NtQueryInformationProcess(CURRENT_PROCESS, 7, &small, 4, null));
    try std.testing.expectEqual(@as(u32, 7), small);
    var hidden: u8 = 7;
    try std.testing.expectEqual(STATUS_SUCCESS, NtQueryInformationThread(CURRENT_THREAD, 0x11, &hidden, 1, null));
    try std.testing.expectEqual(@as(u8, 0), hidden);
    try std.testing.expectEqual(STATUS_SUCCESS, NtSetInformationThread(CURRENT_THREAD, 0x11, null, 0));
    try std.testing.expectEqual(STATUS_SUCCESS, NtQueryInformationThread(CURRENT_THREAD, 0x11, &hidden, 1, null));
    try std.testing.expectEqual(@as(u8, 1), hidden); // the flag sticks, as on Windows
    try std.testing.expectEqual(STATUS_INVALID_INFO_CLASS, NtSetInformationThread(CURRENT_THREAD, 0x99, null, 0));
}

test "NtCreateNamedPipeFile + NtOpenFile + NtWriteFile + NtReadFile roundtrip" {
    try std.testing.expectEqual(@as(u32, 0), RtlNtStatusToDosError(0));
    try std.testing.expectEqual(@as(u32, 38), RtlNtStatusToDosError(0xC0000011));
    try std.testing.expectEqual(@as(u32, 109), RtlNtStatusToDosError(0xC000014B));
    try std.testing.expectEqual(@as(u32, 2), RtlNtStatusToDosError(0xC0000034));

    const root_w = std.unicode.utf8ToUtf16LeStringLiteral("\\Device\\NamedPipe\\");
    var root_us: UNICODE_STRING = .{ .Length = @intCast(root_w.len * 2), .MaximumLength = @intCast(root_w.len * 2), .Buffer = root_w.ptr };
    var root_oa: OBJECT_ATTRIBUTES = .{ .Length = @sizeOf(OBJECT_ATTRIBUTES), .RootDirectory = 0, .ObjectName = &root_us, .Attributes = 0, .SecurityDescriptor = null, .SecurityQualityOfService = null };
    var root_h: usize = 0;
    var iosb: IO_STATUS_BLOCK = .{ .Status = 0, .Information = 0 };
    try std.testing.expectEqual(STATUS_SUCCESS, NtOpenFile(&root_h, 0x80000000, &root_oa, &iosb, 3, 0));
    try std.testing.expectEqual(NAMED_PIPE_ROOT_HANDLE, root_h);

    const pipe_w = std.unicode.utf8ToUtf16LeStringLiteral("wins-test-pipe-1");
    var pipe_us: UNICODE_STRING = .{ .Length = @intCast(pipe_w.len * 2), .MaximumLength = @intCast(pipe_w.len * 2), .Buffer = pipe_w.ptr };
    var pipe_oa: OBJECT_ATTRIBUTES = .{ .Length = @sizeOf(OBJECT_ATTRIBUTES), .RootDirectory = root_h, .ObjectName = &pipe_us, .Attributes = 0, .SecurityDescriptor = null, .SecurityQualityOfService = null };
    var server_h: usize = 0;
    var client_h: usize = 0;
    try std.testing.expectEqual(STATUS_SUCCESS, NtCreateNamedPipeFile(&server_h, 0x80000000, &pipe_oa, &iosb, 3, 2, 0, 0, 0, 0, 1, 4096, 4096, null));
    try std.testing.expectEqual(STATUS_SUCCESS, NtOpenFile(&client_h, 0x40000000, &pipe_oa, &iosb, 3, 0));

    const msg = "hello evo";
    try std.testing.expectEqual(STATUS_SUCCESS, NtWriteFile(client_h, 0, null, null, &iosb, msg.ptr, msg.len, null, null));
    try std.testing.expectEqual(@as(usize, msg.len), iosb.Information);
    _ = NtClose(client_h);

    var buf: [32]u8 = undefined;
    try std.testing.expectEqual(STATUS_SUCCESS, NtReadFile(server_h, 0, null, null, &iosb, &buf, buf.len, null, null));
    try std.testing.expectEqualStrings(msg, buf[0..iosb.Information]);
    try std.testing.expectEqual(STATUS_END_OF_FILE, NtReadFile(server_h, 0, null, null, &iosb, &buf, buf.len, null, null));
    _ = NtClose(server_h);

    // Unnamed (anonymous) pipe pattern used by Rust std::sys::pal::windows::pipe::anon_pipe:
    // NtCreateNamedPipeFile(RootDirectory=\Device\NamedPipe\, ObjectName="") -> server_h
    // NtOpenFile(RootDirectory=server_h, ObjectName="") -> client_h
    var empty_us: UNICODE_STRING = .{ .Length = 0, .MaximumLength = 0, .Buffer = null };
    var anon_create_oa: OBJECT_ATTRIBUTES = .{ .Length = @sizeOf(OBJECT_ATTRIBUTES), .RootDirectory = root_h, .ObjectName = &empty_us, .Attributes = 0, .SecurityDescriptor = null, .SecurityQualityOfService = null };
    var anon_srv: usize = 0;
    var anon_cli: usize = 0;
    try std.testing.expectEqual(STATUS_SUCCESS, NtCreateNamedPipeFile(&anon_srv, 0x80000000, &anon_create_oa, &iosb, 3, 2, 0, 0, 0, 0, 1, 4096, 4096, null));
    var anon_open_oa: OBJECT_ATTRIBUTES = .{ .Length = @sizeOf(OBJECT_ATTRIBUTES), .RootDirectory = anon_srv, .ObjectName = &empty_us, .Attributes = 0, .SecurityDescriptor = null, .SecurityQualityOfService = null };
    try std.testing.expectEqual(STATUS_SUCCESS, NtOpenFile(&anon_cli, 0x40000000, &anon_open_oa, &iosb, 3, 0));
    const msg2 = "anon-pipe-ok";
    try std.testing.expectEqual(STATUS_SUCCESS, NtWriteFile(anon_cli, 0, null, null, &iosb, msg2.ptr, msg2.len, null, null));
    _ = NtClose(anon_cli);
    try std.testing.expectEqual(STATUS_SUCCESS, NtReadFile(anon_srv, 0, null, null, &iosb, &buf, buf.len, null, null));
    try std.testing.expectEqualStrings(msg2, buf[0..iosb.Information]);
    _ = NtClose(anon_srv);
    _ = NtClose(root_h);
}
