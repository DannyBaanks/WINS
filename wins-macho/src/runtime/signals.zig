const std = @import("std");
const trace = @import("trace.zig");
const stats = @import("stats.zig");
const guest_bp = @import("guest_bp.zig");
const c_uctx = @cImport({
    @cInclude("ucontext.h");
});
const c_dl = @cImport({
    @cDefine("_GNU_SOURCE", "1");
    @cInclude("dlfcn.h");
});
const c_exec = @cImport({
    @cInclude("execinfo.h");
});

pub var active_evidence_dir: ?[]const u8 = null;
pub var active_image_base: usize = 0;

pub const ImageRange = struct { start: usize, end: usize, name: []const u8 };
pub var image_ranges: [16]ImageRange = undefined;
pub var image_range_count: usize = 0;

pub fn registerImageRanges(ranges: []const ImageRange) void {
    image_range_count = @min(ranges.len, image_ranges.len);
    for (ranges[0..image_range_count], 0..) |r, i| image_ranges[i] = r;
}

pub fn imageOffsetFor(addr: usize) ?usize {
    for (image_ranges[0..image_range_count]) |r| {
        if (addr >= r.start and addr < r.end) return addr - r.start;
    }
    return null;
}

pub fn moduleFor(addr: usize) []const u8 {
    for (image_ranges[0..image_range_count]) |r| {
        if (addr >= r.start and addr < r.end) return r.name;
    }
    var dl_info2: c_dl.Dl_info = undefined;
    if (c_dl.dladdr(@ptrFromInt(addr), &dl_info2) != 0) {
        if (dl_info2.dli_fname) |name| {
            var end: usize = 0;
            while (name[end] != 0 and end < 200) : (end += 1) {}
            // Return the basename; the buffer is static in the loader image.
            var start: usize = end;
            while (start > 0 and name[start - 1] != '/') : (start -= 1) {}
            host_module_buf_end = end;
            host_module_buf_start = start;
            host_module_offset = addr - @as(usize, @intFromPtr(dl_info2.dli_fbase));
            return name[start..end];
        }
    }
    return "?";
}

var host_module_buf_start: usize = 0;
var host_module_buf_end: usize = 0;
pub var host_module_offset: usize = 0;
pub var active_target_path: ?[]const u8 = null;

pub const CrashInfo = struct {
    signal: i32,
    si_addr: usize,
    rip: usize,
    rsp: usize,
    rax: usize,
    rdi: usize,
    rsi: usize,
    rdx: usize,
};

pub fn handleDarwinSyscallOrCrash(sig: std.os.linux.SIG, info: *const std.posix.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    const linux = std.os.linux;
    const sig_num: i32 = @intCast(@intFromEnum(sig));
    var rip: usize = 0;
    var rsp: usize = 0;
    var rbp: usize = 0;
    var rax: usize = 0;
    var rdi: usize = 0;
    var rsi: usize = 0;
    var rdx: usize = 0;
    const si_addr: usize = @intFromPtr(info.fields.sigfault.addr);

    if (uctx_raw) |raw| {
        const REG_RDI = 8;
        const REG_RSI = 9;
        const REG_RDX = 12;
        const REG_RAX = 13;
        const REG_RSP = 15;
        const REG_RIP = 16;
        const REG_EFL = 17;
        const uc: *c_uctx.ucontext_t = @ptrCast(@alignCast(raw));
        rip = @bitCast(uc.uc_mcontext.gregs[REG_RIP]);
        rsp = @bitCast(uc.uc_mcontext.gregs[REG_RSP]);
        rbp = @bitCast(uc.uc_mcontext.gregs[10]); // REG_RBP
        rax = @bitCast(uc.uc_mcontext.gregs[REG_RAX]);
        rdi = @bitCast(uc.uc_mcontext.gregs[REG_RDI]);
        rsi = @bitCast(uc.uc_mcontext.gregs[REG_RSI]);
        rdx = @bitCast(uc.uc_mcontext.gregs[REG_RDX]);

        if (sig == linux.SIG.TRAP and guest_bp.handle(raw)) return;

        if (sig == linux.SIG.SYS) {
            // Check Darwin BSD syscall (0x2000000 | num) or Mach trap (0x1000000 | num)
            stats.noteTrap(rax);
            if (rax == 0x2000004) {
                // Darwin BSD SYS_write(fd, buf, count): CF=1 + positive errno on error, CF=0 on success
                const res = linux.write(@intCast(rdi), @ptrFromInt(rsi), rdx);
                const sres: isize = @bitCast(res);
                if (sres < 0 and sres >= -4095) {
                    uc.uc_mcontext.gregs[REG_RAX] = @intCast(-sres);
                    uc.uc_mcontext.gregs[REG_EFL] |= 1; // Set CF
                } else {
                    uc.uc_mcontext.gregs[REG_RAX] = @bitCast(res);
                    uc.uc_mcontext.gregs[REG_EFL] &= ~@as(@TypeOf(uc.uc_mcontext.gregs[REG_EFL]), 1); // Clear CF
                }
                if (trace.active_tracer) |t| {
                    t.recordExternalCall("syscall:darwin_bsd_write(0x2000004)");
                }
                return;
            }
            if (trace.active_tracer) |t| {
                const kind_str: []const u8 = if ((rax & 0xFF000000) == 0x1000000)
                    "MACH_TRAP"
                else if ((rax & 0xFF000000) == 0x2000000)
                    "DARWIN_BSD_SYSCALL"
                else
                    "UNKNOWN_SYSCALL";
                t.record(.FIRST_UNSUPPORTED_KERNEL_BOUNDARY, "class={s} rax=0x{x} rip=0x{x}", .{ kind_str, rax, rip });
            }
            stats.noteUnsupported();
        }
    }

    if (trace.active_tracer) |t| {
        t.record(.SIGNAL, "sig={d} rip=0x{x} addr=0x{x} rax=0x{x}", .{ sig_num, rip, si_addr, rax });
    }

    std.debug.print(
        "\n=== WINS-MACHO CRASH / BOUNDARY ===\nsignal={d} rip=0x{x} module={s} module_off=0x{x} base=0x{x} off=0x{x} rsp=0x{x} addr=0x{x}\nrax=0x{x} rdi=0x{x} rsi=0x{x} rdx=0x{x}\n",
        .{ sig_num, rip, moduleFor(rip), host_module_offset, active_image_base, if (rip >= active_image_base) rip - active_image_base else 0, rsp, si_addr, rax, rdi, rsi, rdx },
    );
    if (trace.active_tracer) |t| {
        std.debug.print("last_event={s} last_shim={s}\n", .{
            if (t.last_event) |e| @tagName(e) else "none",
            t.last_shim orelse "none",
        });
    }

    if (active_evidence_dir) |dir| {
        var path_buf: [512]u8 = undefined;
        const crash_path = std.fmt.bufPrint(&path_buf, "{s}/crash.json\x00", .{dir}) catch null;
        if (crash_path) |cp| {
            const fd = std.c.open(@ptrCast(cp.ptr), .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, @as(std.c.mode_t, 0o644));
            if (fd >= 0) {
                var json_buf: [1024]u8 = undefined;
                const last_ev = if (trace.active_tracer) |t| (if (t.last_event) |e| @tagName(e) else "none") else "none";
                const last_sh = if (trace.active_tracer) |t| (t.last_shim orelse "none") else "none";
                const msg = std.fmt.bufPrint(
                    &json_buf,
                    "{{\n  \"signal\": {d},\n  \"si_addr\": \"0x{x}\",\n  \"rip\": \"0x{x}\",\n  \"rsp\": \"0x{x}\",\n  \"rax\": \"0x{x}\",\n  \"rdi\": \"0x{x}\",\n  \"rsi\": \"0x{x}\",\n  \"rdx\": \"0x{x}\",\n  \"last_event\": \"{s}\",\n  \"last_shim\": \"{s}\"\n}}\n",
                    .{ sig_num, si_addr, rip, rsp, rax, rdi, rsi, rdx, last_ev, last_sh },
                ) catch "";
                _ = linux.write(fd, msg.ptr, msg.len);
                _ = linux.close(fd);
            }
        }
    }

    if (std.c.getenv("WINS_MACHO_PEEK")) |peek| {
        const hex = std.mem.span(peek);
        const vmaddr = std.fmt.parseInt(u64, hex, 0) catch 0;
        if (vmaddr != 0 and active_image_base != 0) {
            const actual = active_image_base + @as(usize, @intCast(vmaddr - 0x100000000));
            const q: [*]const u64 = @ptrFromInt(actual);
            std.debug.print("[peek-crash] {x} {x} {x} {x}\n", .{ q[0], q[1], q[2], q[3] });
        }
    }
    if (std.c.getenv("WINS_MACHO_BACKTRACE") != null) {
        var bt: [32]?*anyopaque = undefined;
        const n = c_exec.backtrace(@ptrCast(&bt), bt.len);
        if (n > 0) c_exec.backtrace_symbols_fd(@ptrCast(&bt), @intCast(n), 2);
        std.debug.print("frames:", .{});
        var fp = rbp;
        var k: usize = 0;
        while (k < 10 and fp > 0x700000000000 and fp < 0x800000000000) : (k += 1) {
            const ret: *const usize = @ptrFromInt(fp + 8);
            const v = ret.*;
            if (imageOffsetFor(v)) |ioff| {
                std.debug.print(" [rg+0x{x}]", .{ioff});
            } else {
                std.debug.print(" [0x{x}:{s}]", .{ v, moduleFor(v) });
            }
            const next: *const usize = @ptrFromInt(fp);
            const nv = next.*;
            if (nv <= fp) break;
            fp = nv;
        }
        std.debug.print("\nstack:", .{});
        std.debug.print(" rbp=0x{x}", .{rbp});
        var i: usize = 0;
        while (i < 8) : (i += 1) {
            const slot: *const usize = @ptrFromInt(rsp + i * 8);
            const v = slot.*;
            var off: usize = 0;
            var dl_info2: c_dl.Dl_info = undefined;
            if (c_dl.dladdr(@ptrFromInt(v), &dl_info2) != 0) {
                off = v - @as(usize, @intFromPtr(dl_info2.dli_fbase));
            }
            if (imageOffsetFor(v)) |ioff| {
                std.debug.print(" [0x{x}:{s}+0x{x}]", .{ v, moduleFor(v), ioff });
            } else {
                std.debug.print(" [0x{x}:{s}+0x{x}]", .{ v, moduleFor(v), off });
            }
        }
        std.debug.print("\n", .{});
    }
    stats.finish();
    linux.exit_group(@intCast(128 + @as(u8, @truncate(@as(u32, @bitCast(sig_num))))));
}

pub fn installSignalHandlers() void {
    const linux = std.os.linux;
    var act: linux.Sigaction = .{
        .handler = .{ .sigaction = &handleDarwinSyscallOrCrash },
        .mask = linux.sigemptyset(),
        .flags = linux.SA.SIGINFO,
    };
    _ = linux.sigaction(linux.SIG.SEGV, &act, null);
    _ = linux.sigaction(linux.SIG.ILL, &act, null);
    _ = linux.sigaction(linux.SIG.BUS, &act, null);
    _ = linux.sigaction(linux.SIG.SYS, &act, null);
    _ = linux.sigaction(linux.SIG.ABRT, &act, null);
    _ = linux.sigaction(linux.SIG.STKFLT, &act, null); // stack faults (Go thread TLS)
    _ = linux.sigaction(linux.SIG.TRAP, &act, null);
}

// Install seccomp-bpf filter that traps syscalls with nr >= 0x1000000 (Darwin BSD / Mach traps)
// while allowing all normal Linux syscalls (< 0x1000000).
pub fn installDarwinSyscallTrap() bool {
    const linux = std.os.linux;
    const PR_SET_NO_NEW_PRIVS = 38;
    const PR_SET_SECCOMP = 22;
    const SECCOMP_MODE_FILTER = 2;

    if (linux.prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0) return false;

    const SockFilter = extern struct {
        code: u16,
        jt: u8,
        jf: u8,
        k: u32,
    };
    const SockFprog = extern struct {
        len: u16,
        filter: [*]const SockFilter,
    };

    // seccomp_data.nr is at offset 0 (u32)
    // BPF_LD|BPF_W|BPF_ABS = 0x20
    // BPF_JMP|BPF_JGE|BPF_K = 0x35
    // BPF_RET|BPF_K = 0x06
    // SECCOMP_RET_ALLOW = 0x7fff0000
    // SECCOMP_RET_TRAP = 0x00030000
    const filter = [_]SockFilter{
        .{ .code = 0x20, .jt = 0, .jf = 0, .k = 0 }, // ld [0] (nr)
        .{ .code = 0x35, .jt = 0, .jf = 1, .k = 0x01000000 }, // jge 0x1000000 -> next, else skip
        .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x00030000 }, // ret SECCOMP_RET_TRAP
        .{ .code = 0x06, .jt = 0, .jf = 0, .k = 0x7fff0000 }, // ret SECCOMP_RET_ALLOW
    };
    const prog = SockFprog{
        .len = filter.len,
        .filter = &filter,
    };
    return linux.prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, @intFromPtr(&prog), 0, 0) == 0;
}
