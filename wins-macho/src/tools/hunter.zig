//! WINS-MachO concurrency hunter (Zig 0.16).
//!
//! Regression armor for the fd-lifecycle concurrency class. Formalizes the
//! PR #22 hunt loop into a tool: sweeps a guest fixture under the real loader
//! with a threads x iters matrix, classifies every run with the tri-criterion
//! (ok / mismatch / crash, plus hang and stream-overflow) and greps the child
//! stderr for poison emissions — invariants that must never appear, e.g.
//! kevents delivering `udata=0x0` (the TOCTOU root cause behind the go
//! runtime netpoll flake). "Zero poison-emissions" is an invariant here,
//! not luck.
//!
//! The core is fixture-agnostic: the per-subsystem case table (fixture,
//! expected output, poison rules, thread axis) lives in tools/hunter.sh.
//! Cells run sequentially, one child at a time; the axis variable is applied
//! to the child environment by mutating Init.environ_map before each spawn and
//! passing it to std.process.run (libc setenv(3) is NOT enough here: the child
//! env is built from the Init snapshot map, so setenv would never reach the
//! child — falsified by the smoke matrix, 2026-12-11).
//!
//! Usage:
//!   wins_macho_hunter [--label NAME] [--ok-line LINE] [--poison RULE]
//!                     [--env-axis K=V1,V2,...] [--env K=V]...
//!                     [--iters N] [--timeout-ms MS] [--no-evidence]
//!                     -- <loader argv...>
//!
//! Verdicts per run: ok, mismatch, crash, hang (timeout), poison (invariant
//! violation), overflow (child streams exceeded the capture limit).
//! Exit codes: 0 all-ok, 1 counterexample found, 2 harness misuse.

const std = @import("std");

extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;

const version = "0.1.0";

const capture_limit: usize = 256 * 1024;

const PoisonRule = enum {
    none,
    /// Emitted kevents must never carry udata=0x0: a fd the guest registered
    /// must always deliver the last registered udata (darwin semantics;
    /// null decodes as pd=nil inside the guest's netpoll). Registration
    /// lines ([kq.apply]) may legitimately carry udata=0x0: darwin allows
    /// EV_ADD with a NULL udata.
    kevent_zero_udata,

    fn fromName(name: []const u8) ?PoisonRule {
        if (std.mem.eql(u8, name, "kevent-zero-udata")) return .kevent_zero_udata;
        if (std.mem.eql(u8, name, "none")) return .none;
        return null;
    }

    fn describe(self: PoisonRule) []const u8 {
        return switch (self) {
            .none => "none (declared)",
            .kevent_zero_udata => "kevent-zero-udata",
        };
    }
};

const Verdict = enum {
    ok,
    mismatch,
    crash,
    hang,
    poison,
    overflow,

    fn isError(self: Verdict) bool {
        return self != .ok;
    }

    fn name(self: Verdict) []const u8 {
        return switch (self) {
            .ok => "ok",
            .mismatch => "mismatch",
            .crash => "crash",
            .hang => "hang",
            .poison => "poison",
            .overflow => "overflow",
        };
    }
};

const Totals = struct {
    ok: usize = 0,
    mismatch: usize = 0,
    crash: usize = 0,
    hang: usize = 0,
    poison: usize = 0,
    overflow: usize = 0,

    fn count(self: *Totals, v: Verdict) void {
        switch (v) {
            .ok => self.ok += 1,
            .mismatch => self.mismatch += 1,
            .crash => self.crash += 1,
            .hang => self.hang += 1,
            .poison => self.poison += 1,
            .overflow => self.overflow += 1,
        }
    }

    fn runs(self: Totals) usize {
        return self.ok + self.mismatch + self.crash + self.hang + self.poison + self.overflow;
    }

    fn failures(self: Totals) usize {
        return self.runs() - self.ok;
    }
};

const Axis = struct {
    key: []const u8,
    values: []const []const u8,
};

const EnvKV = struct {
    key: []const u8,
    value: []const u8,
};

fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const out = std.fmt.bufPrint(&buf, fmt, args) catch return;
    _ = write(1, out.ptr, out.len);
}

fn sayErr(comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const out = std.fmt.bufPrint(&buf, fmt, args) catch return;
    _ = write(2, out.ptr, out.len);
}

fn usage() void {
    say(
        \\wins_macho_hunter — concurrency hunter: axis x iters sweep, tri-criterion
        \\  (ok/mismatch/crash) plus hang/poison/overflow, zero-poison invariant.
        \\
        \\usage: wins_macho_hunter [options] -- <loader argv...>
        \\
        \\options:
        \\  --label NAME       case label for reports and evidence dirs
        \\  --ok-line LINE     exact stdout that classifies a run as ok
        \\                     (omitted: rc==0 alone decides)
        \\  --poison RULE      poison grep over child stderr
        \\                     (kevent-zero-udata | none; default none)
        \\  --env-axis K=V1,V2,...  env axis: one cell per value (e.g.
        \\                     GOMAXPROCS=2,4,8); sequential, child env per cell
        \\  --env K=V          fixed child env override (repeatable)
        \\  --iters N          iterations per cell (default 1)
        \\  --timeout-ms MS    per-run timeout (default 30000)
        \\  --no-evidence      do not write evidence/hunter/<label>...
        \\  --help, -h         this help
        \\  --version, -V       print version
        \\
        \\exit codes: 0 all-ok · 1 counterexample · 2 harness misuse
        \\
    , .{});
}

fn usageDie(comptime why: []const u8, bad: []const u8) noreturn {
    sayErr("hunter: {s}: '{s}'\n\n", .{ why, bad });
    usage();
    std.process.exit(2);
}

/// Whole-token match against space-separated tokens.
fn hasToken(line: []const u8, needle: []const u8) bool {
    var it = std.mem.splitScalar(u8, line, ' ');
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, needle)) return true;
    }
    return false;
}

/// First stderr line violating the rule, or null. Only emitted-event lines
/// (`[kevent] ...`) are checked: `[kq.apply]`, `[kq]` and `[kq.user]` are
/// registration/creation paths where a null udata is legal on darwin.
fn firstPoisonLine(rule: PoisonRule, stderr: []const u8) ?[]const u8 {
    if (rule == .none) return null;
    var lines = std.mem.splitScalar(u8, stderr, '\n');
    while (lines.next()) |raw_line| {
        var line = raw_line;
        if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];
        switch (rule) {
            .none => unreachable,
            .kevent_zero_udata => {
                if (std.mem.startsWith(u8, line, "[kevent] ")) {
                    if (hasToken(line, "udata=0x0")) return line;
                }
            },
        }
    }
    return null;
}

/// Gate parity with a byte-parity twist: exactly one trailing newline is
/// tolerated, anything else must match the expected line byte for byte.
fn stdoutMatches(stdout: []const u8, ok_line: []const u8) bool {
    var s = stdout;
    if (s.len > 0 and s[s.len - 1] == '\n') s = s[0 .. s.len - 1];
    return std.mem.eql(u8, s, ok_line);
}

/// term == null means the run hit the timeout (hang).
fn classify(
    term: ?std.process.Child.Term,
    overflow: bool,
    stdout: []const u8,
    ok_line: ?[]const u8,
    poison_hit: bool,
) Verdict {
    if (poison_hit) return .poison;
    if (overflow) return .overflow;
    const t = term orelse return .hang;
    switch (t) {
        .exited => |code| {
            if (code == 0) {
                if (ok_line) |line| {
                    return if (stdoutMatches(stdout, line)) .ok else .mismatch;
                }
                return .ok;
            }
            return .crash;
        },
        .signal, .stopped, .unknown => return .crash,
    }
}

fn termText(term: std.process.Child.Term, buf: []u8) []const u8 {
    return switch (term) {
        .exited => |c| std.fmt.bufPrint(buf, "rc={d}", .{c}) catch "rc=?",
        .signal => |s| std.fmt.bufPrint(buf, "signal={d}", .{@intFromEnum(s)}) catch "signal=?",
        .stopped => |s| std.fmt.bufPrint(buf, "stopped={d}", .{@intFromEnum(s)}) catch "stopped=?",
        .unknown => |u| std.fmt.bufPrint(buf, "unknown={d}", .{u}) catch "unknown=?",
    };
}

fn parseAxis(arena: std.mem.Allocator, spec: []const u8) !Axis {
    const eq = std.mem.indexOfScalar(u8, spec, '=') orelse return error.BadAxis;
    if (eq == 0) return error.BadAxis;
    var values = std.ArrayList([]const u8).empty;
    var it = std.mem.splitScalar(u8, spec[eq + 1 ..], ',');
    while (it.next()) |v| {
        if (v.len == 0) return error.BadAxis;
        try values.append(arena, v);
    }
    if (values.items.len == 0) return error.BadAxis;
    return .{ .key = spec[0..eq], .values = try values.toOwnedSlice(arena) };
}

fn splitKeyValue(spec: []const u8) !EnvKV {
    const eq = std.mem.indexOfScalar(u8, spec, '=') orelse return error.BadEnv;
    if (eq == 0 or eq + 1 >= spec.len) return error.BadEnv;
    return .{ .key = spec[0..eq], .value = spec[eq + 1 ..] };
}

fn trimTo(buf: []const u8, n: usize) []const u8 {
    if (buf.len <= n) return buf;
    return buf[0..n];
}

const Evidence = struct {
    dir: ?[]const u8, // null when --no-evidence
    io: std.Io,

    fn disabled() Evidence {
        return .{ .dir = null, .io = undefined };
    }

    fn write(self: *const Evidence, comptime name_fmt: []const u8, fmt_args: anytype, bytes: []const u8) void {
        const dir = self.dir orelse return;
        var nbuf: [256]u8 = undefined;
        var fbuf: [1024]u8 = undefined;
        const name = std.fmt.bufPrint(&nbuf, name_fmt, fmt_args) catch return;
        const full = std.fmt.bufPrint(&fbuf, "{s}/{s}", .{ dir, name }) catch return;
        const file = std.Io.Dir.cwd().createFile(self.io, full, .{ .truncate = true }) catch |err| {
            sayErr("hunter: evidence write failed ({s}): {s}\n", .{ @errorName(err), full });
            return;
        };
        defer file.close(self.io);
        file.writeStreamingAll(self.io, bytes) catch |err| {
            sayErr("hunter: evidence write failed ({s}): {s}\n", .{ @errorName(err), full });
        };
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var label: []const u8 = "case";
    var ok_line: ?[]const u8 = null;
    var poison: PoisonRule = .none;
    var axis: ?Axis = null;
    var extra_env = std.ArrayList(EnvKV).empty;
    var iters: usize = 1;
    var timeout_ms: i64 = 30_000;
    var no_evidence = false;
    var child_argv: []const []const u8 = &.{};

    var seen_dash = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--")) {
            // args elements are [:0]const u8: coerce element-wise into the
            // []const []const u8 that RunOptions.argv takes.
            const rest = args[i + 1 ..];
            const argv = try arena.alloc([]const u8, rest.len);
            for (rest, 0..) |v, vi| argv[vi] = v;
            child_argv = argv;
            seen_dash = true;
            break;
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            usage();
            return;
        } else if (std.mem.eql(u8, a, "--version") or std.mem.eql(u8, a, "-V")) {
            say("wins_macho_hunter {s}\n", .{version});
            return;
        } else if (std.mem.eql(u8, a, "--label")) {
            i += 1;
            if (i >= args.len) usageDie("--label needs a value", a);
            label = args[i];
        } else if (std.mem.eql(u8, a, "--ok-line")) {
            i += 1;
            if (i >= args.len) usageDie("--ok-line needs a value", a);
            ok_line = args[i];
        } else if (std.mem.eql(u8, a, "--poison")) {
            i += 1;
            if (i >= args.len) usageDie("--poison needs a rule", a);
            poison = PoisonRule.fromName(args[i]) orelse usageDie("unknown poison rule", args[i]);
        } else if (std.mem.eql(u8, a, "--env-axis")) {
            i += 1;
            if (i >= args.len) usageDie("--env-axis needs K=V1,V2,...", a);
            axis = parseAxis(arena, args[i]) catch usageDie("bad axis spec (want K=V1,V2,...)", args[i]);
        } else if (std.mem.eql(u8, a, "--env")) {
            i += 1;
            if (i >= args.len) usageDie("--env needs K=V", a);
            extra_env.append(arena, splitKeyValue(args[i]) catch
                usageDie("bad env spec (want K=V)", args[i])) catch @panic("oom");
        } else if (std.mem.eql(u8, a, "--iters")) {
            i += 1;
            if (i >= args.len) usageDie("--iters needs a number", a);
            iters = std.fmt.parseInt(usize, args[i], 10) catch
                usageDie("--iters must be a positive integer", args[i]);
            if (iters == 0) usageDie("--iters must be >= 1", args[i]);
        } else if (std.mem.eql(u8, a, "--timeout-ms")) {
            i += 1;
            if (i >= args.len) usageDie("--timeout-ms needs a number", a);
            timeout_ms = std.fmt.parseInt(i64, args[i], 10) catch
                usageDie("--timeout-ms must be an integer", args[i]);
            if (timeout_ms == 0) usageDie("--timeout-ms must be >= 1", a);
        } else if (std.mem.eql(u8, a, "--no-evidence")) {
            no_evidence = true;
        } else {
            usageDie("unknown option", a);
        }
    }
    if (!seen_dash or child_argv.len == 0) {
        usageDie("missing child argv", "--");
    }

    // Fixed child env, applied once to the environ map handed to every spawn.
    for (extra_env.items) |kv| {
        init.environ_map.put(kv.key, kv.value) catch usageDie("environ put failed for", kv.key);
    }

    // Evidence root: evidence/hunter/<label>-<utc_ms>. Zig 0.16 moved the wall
    // clock behind the Io interface (std.time keeps only the unit constants).
    var evidence: Evidence = Evidence.disabled();
    if (!no_evidence) {
        const now_ns = std.Io.Timestamp.now(init.io, .real).nanoseconds;
        const now_ms: u64 = @intCast(@divTrunc(now_ns, std.time.ns_per_ms));
        const dir = try std.fmt.allocPrint(arena, "evidence/hunter/{s}-{d}", .{ label, now_ms });
        if (std.Io.Dir.cwd().createDirPath(init.io, dir)) |_| {
            evidence = .{ .dir = dir, .io = init.io };
        } else |err| {
            sayErr("hunter: cannot create evidence dir ({s}); continuing without evidence\n", .{@errorName(err)});
        }
    }

    const cells: []const []const u8 = if (axis) |ax| ax.values else &.{"env"};
    var grand = Totals{};
    var failures_total: usize = 0;

    say("[hunter] case={s} poison={s} iters={d} timeout_ms={d} cells={d}\n", .{
        label, poison.describe(), iters, timeout_ms, cells.len,
    });

    for (cells, 0..) |cell_value, cell_idx| {
        if (axis) |ax| {
            // Overwrite the axis key for this cell; the child env is built
            // from this map, so previous cells never leak forward.
            init.environ_map.put(ax.key, cell_value) catch usageDie("environ put failed for", ax.key);
        }

        var cell = Totals{};
        var saved_failures: usize = 0;
        say("[hunter] cell {d}/{d} {s}={s} iters={d}\n", .{ cell_idx + 1, cells.len, if (axis) |ax| ax.key else "cell", cell_value, iters });

        var iter: usize = 0;
        while (iter < iters) : (iter += 1) {
            var iter_arena = std.heap.ArenaAllocator.init(init.gpa);
            defer iter_arena.deinit();
            const ia = iter_arena.allocator();

            var term: ?std.process.Child.Term = null;
            var stdout: []const u8 = "";
            var stderr: []const u8 = "";
            var overflowed = false;

            if (std.process.run(ia, init.io, .{
                .argv = child_argv,
                .environ_map = init.environ_map,
                .stdout_limit = .limited(capture_limit),
                .stderr_limit = .limited(capture_limit),
                .timeout = .{ .duration = .{ .raw = std.Io.Duration.fromMilliseconds(timeout_ms), .clock = .real } },
            })) |res| {
                term = res.term;
                stdout = res.stdout;
                stderr = res.stderr;
            } else |err| switch (err) {
                // Timeout: term stays null and classify() reports a hang.
                error.Timeout => {},
                // Capture limit hit before the streams closed; std.process.run
                // provides no partial capture on this path.
                error.StreamTooLong => {
                    overflowed = true;
                },
                // Harness-level failure (e.g. ENOENT on the loader argv): a
                // misuse of the hunter, never a verdict about the guest.
                else => {
                    sayErr("hunter: harness cannot run child ({s}); aborting case\n", .{@errorName(err)});
                    std.process.exit(2);
                },
            }

            const poison_line = firstPoisonLine(poison, stderr);
            const verdict = classify(term, overflowed, stdout, ok_line, poison_line != null);
            cell.count(verdict);
            grand.count(verdict);

            if (verdict.isError()) {
                failures_total += 1;
                if (saved_failures < 2) {
                    saved_failures += 1;
                    var tb: [64]u8 = undefined;
                    const ttext = if (term) |t| termText(t, &tb) else "rc=hang(timeout)";
                    say("      {s}[{d}] {s} {s} stdout=\"{s}\"\n", .{
                        verdict.name(), iter,
                        ttext,
                        if (poison_line) |pl| trimTo(pl, 200) else "",
                        trimTo(stdout, 160),
                    });
                    evidence.write("cell{d}_iter{d}_stdout.out", .{ cell_idx, iter }, trimTo(stdout, 8192));
                    evidence.write("cell{d}_iter{d}_stderr.out", .{ cell_idx, iter }, trimTo(stderr, 8192));
                }
            }
        }

        if (cell.failures() == 0) {
            say("PASS  hunter {s} {s}={s} iters={d} ok={d}/{d} mismatch=0 crash=0 hang=0 poison=0 overflow=0\n", .{
                label,             if (axis) |ax| ax.key else "cell", cell_value,
                iters,             cell.ok,                                  cell.runs(),
            });
        } else {
            say("FAIL  hunter {s} {s}={s} iters={d} ok={d} mismatch={d} crash={d} hang={d} poison={d} overflow={d}\n", .{
                label, if (axis) |ax| ax.key else "cell", cell_value,
                iters, cell.ok, cell.mismatch, cell.crash, cell.hang, cell.poison, cell.overflow,
            });
        }
    }

    const verdict_ok = failures_total == 0;
    say("hunter {s} case={s} cells={d} runs={d} ok={d} mismatch={d} crash={d} hang={d} poison={d} overflow={d} evidence={s}\n", .{
        if (verdict_ok) "PASS" else "FAIL",
        label,           cells.len, grand.runs(), grand.ok, grand.mismatch,
        grand.crash,     grand.hang, grand.poison, grand.overflow,
        evidence.dir orelse "off",
    });

    var sb: [1024]u8 = undefined;
    const summary = std.fmt.bufPrint(&sb, "case={s} cells={d} runs={d} ok={d} mismatch={d} crash={d} hang={d} poison={d} overflow={d} verdict={s}\n", .{
        label, cells.len, grand.runs(), grand.ok, grand.mismatch, grand.crash, grand.hang, grand.poison,
        grand.overflow,
        if (verdict_ok) "PASS" else "FAIL",
    }) catch "";
    evidence.write("summary.txt", .{}, summary);

    if (!verdict_ok) std.process.exit(1);
}

// ---------------------------------------------------------------------------
// Tests (pure, fast; spawn-based ones stay at ~50ms total).
// ---------------------------------------------------------------------------

const testing = std.testing;

test "hasToken is token-bounded, never substring" {
    try testing.expect(hasToken("a udata=0x0", "udata=0x0"));
    try testing.expect(!hasToken("a udata=0x0f3", "udata=0x0"));
    try testing.expect(!hasToken("udata=0x0f3", "udata=0x0"));
    try testing.expect(hasToken("[kevent] fd=4 epoll=0x11 udata=0x0", "udata=0x0"));
}

test "kevent-zero-udata poison: only [kevent] emissions count" {
    try testing.expectEqualStrings(
        "[kevent] fd=12 epoll=0x11 udata=0x0",
        firstPoisonLine(.kevent_zero_udata, "noise\n[kevent] fd=12 epoll=0x11 udata=0x0\n") orelse return error.NoPoison,
    );
    // Registration with NULL udata is legal on darwin.
    try testing.expect(firstPoisonLine(.kevent_zero_udata, "[kq.apply] fd=2 add=true want=0x11 udata=0x0\n") == null);
    // Nonzero udata is fine; 0x0f3 must not substring-match.
    try testing.expect(firstPoisonLine(.kevent_zero_udata, "[kevent] fd=7 epoll=0x11 udata=0x5566d1\n") == null);
    try testing.expect(firstPoisonLine(.kevent_zero_udata, "[kevent] fd=7 epoll=0x11 udata=0x0f3\n") == null);
    try testing.expect(firstPoisonLine(.none, "[kevent] fd=7 epoll=0x11 udata=0x0\n") == null);
}

test "stdoutMatches tolerates exactly one trailing newline" {
    try testing.expect(stdoutMatches("go file=hola\n", "go file=hola"));
    try testing.expect(stdoutMatches("go file=hola", "go file=hola"));
    try testing.expect(!stdoutMatches("go file=hola\n\n", "go file=hola"));
    try testing.expect(!stdoutMatches("go file=hola extra\n", "go file=hola"));
}

test "classify tri-criterion" {
    const okl: ?[]const u8 = "go file=hola";
    try testing.expectEqual(Verdict.ok, classify(.{ .exited = 0 }, false, "go file=hola\n", okl, false));
    try testing.expectEqual(Verdict.mismatch, classify(.{ .exited = 0 }, false, "go file=hole\n", okl, false));
    try testing.expectEqual(Verdict.crash, classify(.{ .exited = 139 }, false, "", okl, false));
    try testing.expectEqual(Verdict.crash, classify(.{ .unknown = 1 }, false, "", okl, false));
    try testing.expectEqual(Verdict.hang, classify(null, false, "", okl, false));
    try testing.expectEqual(Verdict.overflow, classify(.{ .exited = 0 }, true, "", okl, false));
    try testing.expectEqual(Verdict.poison, classify(.{ .exited = 0 }, false, "go file=hola\n", okl, true));
    // No ok-line declared: rc==0 alone decides.
    try testing.expectEqual(Verdict.ok, classify(.{ .exited = 0 }, false, "anything\n", null, false));
}

test "spawn smoke: capture, classify, and timeout path" {
    const alloc = testing.allocator;
    const io = std.testing.io;

    const res = try std.process.run(alloc, io, .{
        .argv = &.{ "sh", "-c", "echo boom >&2; exit 3" },
        .stdout_limit = .limited(4096),
        .stderr_limit = .limited(4096),
        .timeout = .{ .duration = .{ .raw = std.Io.Duration.fromMilliseconds(5000), .clock = .real } },
    });
    defer {
        alloc.free(res.stdout);
        alloc.free(res.stderr);
    }
    try testing.expectEqual(Verdict.crash, classify(res.term, false, res.stdout, "nope", false));
    try testing.expect(std.mem.indexOf(u8, res.stderr, "boom") != null);

    try testing.expectError(error.Timeout, std.process.run(alloc, io, .{
        .argv = &.{ "sh", "-c", "sleep 2" },
        .stdout_limit = .limited(4096),
        .stderr_limit = .limited(4096),
        .timeout = .{ .duration = .{ .raw = std.Io.Duration.fromMilliseconds(80), .clock = .real } },
    }));
    try testing.expectEqual(Verdict.hang, classify(null, false, "", null, false));
}
