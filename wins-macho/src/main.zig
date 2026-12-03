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
        } else {
            target_path = arg;
            target_args_start = i + 1;
            break;
        }
    }

    const tp = target_path orelse {
        std.debug.print("Usage: wins_macho [--run-id <id>] [--lib-dir <dir>] [--env K=V] [--inspect-only] [--quiet] [--no-evidence] [--stats] <macho_path> [args...]\n", .{});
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
