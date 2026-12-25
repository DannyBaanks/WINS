const std = @import("std");

/// Fail fast: the stock panic handler initialises the threaded stderr writer,
/// which can deadlock or fault once guest TLS/threads are in play. Write the
/// message and the faulting return address with a raw write and exit.
extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;

pub const panic = std.debug.FullPanic(panicFn);

fn panicFn(msg: []const u8, first_trace_addr: ?usize) noreturn {
    var buf: [256]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "PANIC: {s} @0x{x}\n", .{ msg, first_trace_addr orelse 0 }) catch "PANIC\n";
    _ = write(2, line.ptr, line.len);
    std.os.linux.exit(134);
}

const wins_macho = @import("wins_macho");

const version = "0.1.0";

fn printStdout(text: []const u8) void {
    _ = write(1, text.ptr, text.len);
}

fn printUsage() void {
    printStdout(
        \\wins_macho — run x86_64 Mach-O (darwin) binaries on Linux
        \\
        \\usage: wins_macho [options] <macho_path> [args...]
        \\
        \\options:
        \\  --lib-dir <dir>    extra dylib search directory (repeatable)
        \\  --env K=V          guest environment variable (repeatable)
        \\  --run-id <id>      evidence directory name (default: latest)
        \\  --inspect-only     parse and report, do not execute
        \\  --stats            print shim/syscall statistics
        \\  --no-evidence      do not write evidence/
        \\  --quiet, -q        suppress the exit banner
        \\  --help, -h         this help
        \\  --version, -V      version
        \\
        \\The target's own arguments follow its path; use -- to pass a path that
        \\starts with a dash.
        \\
    );
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var run_id: []const u8 = "latest";
    var inspect_only = false;
    var quiet = false;
    var write_evidence = true;
    var want_stats = false;
    var envs: std.ArrayList([]const u8) = .empty;
    defer envs.deinit(allocator);
    var lib_dirs: std.ArrayList([]const u8) = .empty;
    defer lib_dirs.deinit(allocator);
    var target_path: ?[]const u8 = null;
    var target_args_start: usize = args.len;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--run-id") and i + 1 < args.len) {
            i += 1;
            run_id = args[i];
        } else if (std.mem.eql(u8, arg, "--lib-dir") and i + 1 < args.len) {
            i += 1;
            try lib_dirs.append(allocator, args[i]);
        } else if (std.mem.eql(u8, arg, "--inspect-only")) {
            inspect_only = true;
        } else if (std.mem.eql(u8, arg, "--quiet") or std.mem.eql(u8, arg, "-q")) {
            quiet = true;
        } else if (std.mem.eql(u8, arg, "--no-evidence")) {
            write_evidence = false;
        } else if (std.mem.eql(u8, arg, "--stats")) {
            want_stats = true;
        } else if (std.mem.eql(u8, arg, "--env") and i + 1 < args.len) {
            i += 1;
            try envs.append(allocator, args[i]);
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            printUsage();
            std.process.exit(0);
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-V")) {
            printStdout("wins_macho " ++ version ++ " (Mach-O x86_64 loader for Linux)\n");
            std.process.exit(0);
        } else if (std.mem.eql(u8, arg, "--")) {
            if (i + 1 < args.len) {
                target_path = args[i + 1];
                target_args_start = i + 2;
            }
            break;
        } else {
            target_path = arg;
            target_args_start = i + 1;
            break;
        }
    }

    const tp = target_path orelse {
        std.debug.print("wins_macho: no target. Try --help.\n", .{});
        std.process.exit(2);
    };

    const target_args = if (target_args_start <= args.len) args[target_args_start..] else &[_][]const u8{};
    const rc = wins_macho.runner.runTarget(allocator, init.io, .{
        .target_path = tp,
        .target_args = target_args,
        .run_id = run_id,
        .inspect_only = inspect_only,
        .quiet = quiet,
        .write_evidence = write_evidence,
        .lib_dirs = lib_dirs.items,
        .stats = want_stats,
        .envs = envs.items,
    }) catch |err| {
        if (err == error.Arm64InspectOnly) {
            std.debug.print("wins_macho: arm64 target: execution is not supported; use --inspect-only\n", .{});
            std.process.exit(1);
        }
        std.debug.print("wins_macho failed: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };

    if (!quiet and !inspect_only) {
        std.debug.print("wins_macho: target exited with code {d}\n", .{rc});
    }
    std.process.exit(@intCast(@as(u8, @truncate(@as(u32, @bitCast(rc))))));
}
