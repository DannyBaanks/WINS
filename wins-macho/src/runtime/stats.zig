//! Opt-in runtime counters for WINS-MachO (`--stats`).
//!
//! The point is to make the kernel boundary measurable: which Darwin syscalls and
//! Mach traps a real binary actually issues, how many shim calls it makes, and
//! which numbers remain unmet. Counters are plain integers updated from the
//! SIGSYS handler; a lost increment under a race is acceptable, and nothing here
//! allocates, so it is safe to touch from a signal handler.
const std = @import("std");

pub const MAX_TRACKED = 1024;

pub var enabled = false;
var printed = false;

pub var total_traps: u64 = 0;
pub var shim_calls: u64 = 0;
pub var unsupported: u64 = 0;
/// Darwin BSD syscalls (0x2000000 | num) by number.
pub var bsd_counts = [_]u32{0} ** MAX_TRACKED;
/// Mach traps (0x1000000 | num) by number.
pub var mach_counts = [_]u32{0} ** MAX_TRACKED;
/// Anything trapped that is neither, or whose number is out of range.
pub var other_counts: u64 = 0;

pub fn noteTrap(rax: u64) void {
    if (!enabled) return;
    total_traps += 1;
    const num: usize = @intCast(rax & 0xFFFFFF);
    switch (rax & 0xFF000000) {
        0x2000000 => {
            if (num < MAX_TRACKED) bsd_counts[num] +|= 1 else other_counts += 1;
        },
        0x1000000 => {
            if (num < MAX_TRACKED) mach_counts[num] +|= 1 else other_counts += 1;
        },
        else => other_counts += 1,
    }
}

pub fn noteShim() void {
    if (enabled) shim_calls += 1;
}

pub fn noteUnsupported() void {
    if (enabled) unsupported += 1;
}

const Entry = struct {
    num: usize,
    count: u32,
    mach: bool,
};

fn topEntries(buf: []Entry, counts: *const [MAX_TRACKED]u32, mach: bool) []Entry {
    var n: usize = 0;
    for (counts, 0..) |c, num| {
        if (c == 0) continue;
        if (n < buf.len) {
            buf[n] = .{ .num = num, .count = c, .mach = mach };
            n += 1;
            continue;
        }
        // Keep the buffer as the current top-N (selection sort of one element).
        var min_i: usize = 0;
        for (buf[0..n], 0..) |e, i| {
            if (e.count < buf[min_i].count) min_i = i;
        }
        if (c > buf[min_i].count) buf[min_i] = .{ .num = num, .count = c, .mach = mach };
    }
    std.mem.sort(Entry, buf[0..n], {}, struct {
        fn gt(_: void, a: Entry, b: Entry) bool {
            return if (a.count != b.count) a.count > b.count else a.num < b.num;
        }
    }.gt);
    return buf[0..n];
}

/// Print the counters once. Safe to call from both the normal-return path and
/// from the `exit`/`_exit` shims; only the first call prints.
pub fn finish() void {
    if (!enabled or printed) return;
    printed = true;

    var bsd_buf: [16]Entry = undefined;
    var mach_buf: [16]Entry = undefined;
    const bsd = topEntries(&bsd_buf, &bsd_counts, false);
    const mach = topEntries(&mach_buf, &mach_counts, true);

    std.debug.print(
        "\n=== WINS-MACHO STATS ===\nshim_calls={d} darwin_traps={d} unsupported={d} other_traps={d}\n",
        .{ shim_calls, total_traps, unsupported, other_counts },
    );
    if (bsd.len == 0) {
        std.debug.print("bsd_syscalls: (none)\n", .{});
    } else {
        std.debug.print("bsd_syscalls (num=count):", .{});
        for (bsd) |e| std.debug.print(" {d}={d}", .{ e.num, e.count });
        std.debug.print("\n", .{});
    }
    if (mach.len == 0) {
        std.debug.print("mach_traps: (none)\n", .{});
    } else {
        std.debug.print("mach_traps (num=count):", .{});
        for (mach) |e| std.debug.print(" {d}={d}", .{ e.num, e.count });
        std.debug.print("\n", .{});
    }
}

/// Test/diagnostic helper: reset every counter.
pub fn reset() void {
    total_traps = 0;
    shim_calls = 0;
    other_counts = 0;
    printed = false;
    bsd_counts = [_]u32{0} ** MAX_TRACKED;
    mach_counts = [_]u32{0} ** MAX_TRACKED;
}
