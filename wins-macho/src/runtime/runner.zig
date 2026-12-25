const std = @import("std");
const parser = @import("../macho/parser.zig");
const types = @import("../macho/types.zig");
const mapper = @import("../loader/mapper.zig");
const entry = @import("../loader/entry.zig");
const resolver = @import("../dyld/resolver.zig");
const trace = @import("trace.zig");
const signals = @import("signals.zig");
const stats = @import("stats.zig");
const evidence = @import("evidence.zig");
const shims = @import("../darwin/shims.zig");
const guest_bp = @import("guest_bp.zig");

pub const RunOptions = struct {
    target_path: []const u8,
    target_args: []const []const u8,
    run_id: []const u8,
    inspect_only: bool = false,
    quiet: bool = false,
    write_evidence: bool = true,
    lib_dirs: []const []const u8 = &.{},
    envs: []const []const u8 = &.{},
    stats: bool = false,
};

// Darwin x86_64 keeps its thread pointer in %gs; Linux keeps TLS in %fs and
// leaves %gs at 0. Guest code (Go's runtime writes gs:0x30, extern TLS, ...)
// faults with GS=0, so give every guest a zeroed Darwin-style TLS block.
var guest_gs_block: [4096]u8 align(16) = [_]u8{0} ** 4096;

var rt_allocator: ?std.mem.Allocator = null;
var rt_io: ?std.Io = null;
var rt_lib_dirs: []const []const u8 = &.{};
var rt_dyld_library_paths: []const []const u8 = &.{};
var rt_dyld_fallback_paths: []const []const u8 = &.{};

/// Look a variable up in the guest environment: --env overrides first, then
/// the loader's own environment (which seeds the guest block).
fn envLookup(overrides: []const []const u8, name: []const u8) ?[]const u8 {
    for (overrides) |o| {
        const eq = std.mem.indexOfScalar(u8, o, '=') orelse continue;
        if (std.mem.eql(u8, o[0..eq], name)) return o[eq + 1 ..];
    }
    const env_struct = struct {
        extern "c" var environ: [*c]const [*c]const u8;
    };
    const environ: [*c]const [*c]const u8 = env_struct.environ;
    var i: usize = 0;
    while (environ[i] != null) : (i += 1) {
        const kv = std.mem.span(environ[i]);
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse continue;
        if (std.mem.eql(u8, kv[0..eq], name)) return kv[eq + 1 ..];
    }
    return null;
}

/// Split a colon-separated dyld search path. Empty components are ignored
/// (dyld treats them as "."); the slices point into the environment, so only
/// the outer array is allocated.
fn splitPathList(allocator: std.mem.Allocator, value: ?[]const u8) ![]const []const u8 {
    const v = value orelse return &.{};
    var list: std.ArrayList([]const u8) = .empty;
    defer list.deinit(allocator);
    var it = std.mem.splitScalar(u8, v, ':');
    while (it.next()) |part| {
        if (part.len == 0) continue;
        try list.append(allocator, part);
    }
    if (list.items.len == 0) return &.{};
    return try allocator.dupe([]const u8, list.items);
}

var main_dyld: ?*resolver.DyldContext = null;

fn processFlatLookup(symbol: []const u8) ?usize {
    const ctx = main_dyld orelse return null;
    return ctx.lookupAnyImage(symbol);
}

fn rtDlopen(path: [*:0]const u8) callconv(.c) ?*anyopaque {
    const a = rt_allocator orelse return null;
    const io = rt_io orelse return null;
    const ctx = resolver.DyldContext.openRuntimeLibrary(a, io, std.mem.span(path), rt_lib_dirs, rt_dyld_library_paths, rt_dyld_fallback_paths, main_dyld) catch return null;
    return @ptrCast(ctx);
}

fn rtDlsym(handle: ?*anyopaque, symbol: [*:0]const u8) callconv(.c) ?*anyopaque {
    const h = handle orelse return null;
    if (std.c.getenv("WINS_MACHO_SHIM_LOG") != null) {
        std.debug.print("[rt_dlsym] sym={s}\n", .{std.mem.span(symbol)});
    }
    const ctx: *resolver.DyldContext = @ptrCast(@alignCast(h));
    const name = std.mem.span(symbol);
    // dlsym takes the C name; Mach-O exports carry a leading underscore.
    var buf: [256]u8 = undefined;
    if (name.len + 1 < buf.len) {
        buf[0] = '_';
        @memcpy(buf[1 .. 1 + name.len], name);
        if (resolver.DyldContext.runtimeSymbol(ctx, buf[0 .. 1 + name.len])) |addr| return @ptrFromInt(addr);
    }
    const addr = resolver.DyldContext.runtimeSymbol(ctx, name) orelse return null;
    return @ptrFromInt(addr);
}

fn readWholeFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const c_path = try allocator.dupeZ(u8, path);
    defer allocator.free(c_path);
    const fd = std.c.open(c_path.ptr, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
    if (fd < 0) return error.FileNotFound;
    defer _ = std.c.close(fd);

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    var tmp: [16384]u8 = undefined;
    while (true) {
        const n = std.os.linux.read(fd, &tmp, tmp.len);
        const sn: isize = @bitCast(n);
        if (sn < 0) return error.ReadFailed;
        if (sn == 0) break;
        try buf.appendSlice(allocator, tmp[0..@intCast(sn)]);
    }
    return buf.toOwnedSlice(allocator);
}

pub fn runTarget(allocator: std.mem.Allocator, io: std.Io, opts: RunOptions) !c_int {
    stats.enabled = opts.stats;
    var tracer = trace.Tracer.init(allocator);
    defer tracer.deinit();
    trace.active_tracer = &tracer;
    defer trace.active_tracer = null;

    const evidence_dir = try std.fmt.allocPrint(allocator, "evidence/{s}", .{opts.run_id});
    defer allocator.free(evidence_dir);
    if (opts.write_evidence) {
        evidence.ensureDir("evidence");
        evidence.ensureDir(evidence_dir);
        signals.active_evidence_dir = evidence_dir;
    } else {
        signals.active_evidence_dir = null;
    }
    signals.active_target_path = opts.target_path;
    shims.active_executable_path = opts.target_path;
    defer {
        signals.active_evidence_dir = null;
        signals.active_target_path = null;
        shims.active_executable_path = null;
    }

    tracer.record(.START, "target={s} run_id={s}", .{ opts.target_path, opts.run_id });

    const raw = try readWholeFile(allocator, opts.target_path);
    defer allocator.free(raw);

    const parsed = if (opts.inspect_only)
        try parser.parseInspect(allocator, raw)
    else
        try parser.parse(allocator, raw);
    const mapped = try mapper.mapImage(allocator, opts.target_path, parsed);
    tracer.record(.IMAGE_MAPPED, "arch={s} base=0x{x} slide={d} segs={d}", .{ types.archName(parsed.header.cputype, @bitCast(parsed.header.cpusubtype)), mapped.actual_base, mapped.slide, mapped.mappings.len });

    const entry_addr = mapped.entry_address orelse return error.MissingEntryPoint;
    const entryoff = if (mapped.parsed.main_entry) |me| me.entryoff else 0;
    tracer.record(.ENTRYPOINT_RESOLVED, "entryoff=0x{x} entry_address=0x{x}", .{ entryoff, entry_addr });

    if (std.c.getenv("WINS_MACHO_BP")) |bps| {
        const spec = std.mem.span(bps);
        const vmaddr = std.fmt.parseInt(u64, spec, 0) catch 0;
        if (vmaddr >= mapped.preferred_base_vmaddr) {
            const actual = mapped.actual_base + @as(usize, @intCast(vmaddr - mapped.preferred_base_vmaddr));
            guest_bp.arm(actual);
        }
        if (std.c.getenv("WINS_MACHO_BP_MEM")) |ms| {
            const m = std.mem.span(ms);
            const colon = std.mem.indexOfScalar(u8, m, ':');
            if (colon) |c| {
                const off_s = m[0..c];
                const len_s = m[c + 1 ..];
                var neg = false;
                var body = off_s;
                if (body.len > 0 and body[0] == '-') {
                    neg = true;
                    body = body[1..];
                }
                const mag = std.fmt.parseInt(i64, body, 0) catch 0;
                const off = if (neg) -mag else mag;
                const len = std.fmt.parseInt(usize, len_s, 0) catch 0;
                guest_bp.setMemDump(off, len);
            }
        }
    }

    if (std.c.getenv("WINS_MACHO_WATCH")) |watch| {
        const spec = std.mem.span(watch);
        const colon = std.mem.indexOfScalar(u8, spec, ':');
        const vs = if (colon) |c| spec[0..c] else spec;
        const ls = if (colon) |c| spec[c + 1 ..] else "0x40";
        const vmaddr = std.fmt.parseInt(u64, vs, 0) catch 0;
        const len = std.fmt.parseInt(usize, ls, 0) catch 0x40;
        if (vmaddr >= mapped.preferred_base_vmaddr) {
            const actual = mapped.actual_base + @as(usize, @intCast(vmaddr - mapped.preferred_base_vmaddr));
            shims.watchMemory(actual, len);
        }
    }

    var dyld = resolver.DyldContext.init(allocator, io, opts.target_path);
    main_dyld = &dyld;
    resolver.flat_lookup_hook = &processFlatLookup;
    dyld.lib_dirs = opts.lib_dirs;
    // dyld's environment is read from the guest environment (host + --env), the
    // same variables every macOS binary sees. The slices die with the process.
    dyld.dyld_library_paths = try splitPathList(allocator, envLookup(opts.envs, "DYLD_LIBRARY_PATH"));
    dyld.dyld_fallback_library_paths = try splitPathList(allocator, envLookup(opts.envs, "DYLD_FALLBACK_LIBRARY_PATH"));
    dyld.print_libraries = envLookup(opts.envs, "DYLD_PRINT_LIBRARIES") != null;
    rt_dyld_library_paths = dyld.dyld_library_paths;
    rt_dyld_fallback_paths = dyld.dyld_fallback_library_paths;
    defer dyld.deinit();

    try dyld.loadGraph(mapped);
    if (std.c.getenv("WINS_MACHO_WATCH_ACTUAL")) |watch_abs| {
        const a = std.fmt.parseInt(usize, std.mem.span(watch_abs), 0) catch 0;
        if (a != 0) shims.watchMemory(a, 8);
    }
    if (std.c.getenv("WINS_MACHO_WATCH_SYM")) |spec| {
        const sp = std.mem.span(spec);
        if (std.mem.indexOfScalar(u8, sp, ':')) |colon| {
            const img_name = sp[0..colon];
            const vm = std.fmt.parseInt(usize, sp[colon + 1 ..], 0) catch 0;
            for (dyld.images.items) |img| {
                if (std.mem.indexOf(u8, img.path, img_name) != null) {
                    shims.watchMemory(img.actual_base + vm, 8);
                    break;
                }
            }
        }
    }
    if (std.c.getenv("WINS_MACHO_SHIM_LOG") != null) {
        for (dyld.images.items) |img| {
            std.debug.print("[image] {s} base=0x{x} slide=0x{x}\n", .{ img.path, img.actual_base, img.slide });
        }
    }
    tracer.record(.DYLIB_GRAPH_READY, "images={d} deps={d}", .{ dyld.images.items.len, dyld.deps.items.len });
    {
        var ranges: [16]signals.ImageRange = undefined;
        var n: usize = 0;
        for (dyld.images.items) |img| {
            if (n >= ranges.len) break;
            var lo: usize = std.math.maxInt(usize);
            var hi: usize = 0;
            for (img.mappings) |m| {
                if (m.skipped_pagezero or m.vmsize == 0) continue;
                lo = @min(lo, m.actual_address);
                hi = @max(hi, m.actual_address + @as(usize, @intCast(m.vmsize)));
            }
            if (hi <= lo) continue;
            ranges[n] = .{ .start = lo, .end = hi, .name = std.fs.path.basename(img.path) };
            n += 1;
        }
        signals.registerImageRanges(ranges[0..n]);
    }

    if (opts.inspect_only) {
        const entry_addr_for_report = mapped.entry_address orelse 0;
        if (!opts.quiet) {
            std.debug.print("inspect: arch={s} cputype=0x{x} segments={d} dylibs={d} entry=0x{x}\n", .{
                types.archName(parsed.header.cputype, @bitCast(parsed.header.cpusubtype)),
                parsed.header.cputype,
                parsed.segments.len,
                parsed.dylibs.len,
                entry_addr_for_report,
            });
        }
        if (parsed.header.cputype != types.CPU_TYPE_X86_64) {
            // Another ABI: report the graph but do not write pointers.
            if (opts.write_evidence) {
                evidence.writeRunEvidence(allocator, evidence_dir, opts.target_path, raw, &dyld, &tracer, 0, false);
            }
            return 0;
        }
    }

    dyld.applyFixupsAndBind() catch |err| {
        if (opts.write_evidence) {
            evidence.writeRunEvidence(allocator, evidence_dir, opts.target_path, raw, &dyld, &tracer, null, false);
        }
        return err;
    };
    tracer.record(.FIXUPS_APPLIED, "images={d}", .{dyld.images.items.len});
    tracer.record(.IMPORTS_RESOLVED, "symbols={d}", .{dyld.resolved_symbols.items.len});
    if (std.c.getenv("WINS_MACHO_SYM_FIND")) |needle| {
        const nd = std.mem.span(needle);
        for (dyld.resolved_symbols.items) |r| {
            if (std.mem.indexOf(u8, r.symbol, nd) != null) {
                std.debug.print("[bind] {s} -> 0x{x} provider={s} status={s}\n", .{ r.symbol, r.address, r.provider, @tagName(r.status) });
            }
        }
    }

    if (opts.inspect_only) {
        if (opts.write_evidence) {
            evidence.writeRunEvidence(allocator, evidence_dir, opts.target_path, raw, &dyld, &tracer, 0, false);
        }
        return 0;
    }

    signals.installSignalHandlers();
    const seccomp_ok = signals.installDarwinSyscallTrap();

    // argv, envp and the apple vector must be CONTIGUOUS in memory: Go's
    // sysargs walks past argv's NULL into envp and then into the apple strings
    // (the first one being "executable_path=..."). Separate arrays made it read
    // heap garbage as strings.
    const total_argc = 1 + opts.target_args.len;
    const c_prog = try allocator.dupeZ(u8, opts.target_path);
    defer allocator.free(c_prog);
    var owned_c_args = try allocator.alloc([:0]u8, opts.target_args.len);
    defer {
        for (owned_c_args) |a| allocator.free(a);
        allocator.free(owned_c_args);
    }
    for (opts.target_args, 0..) |arg, i| owned_c_args[i] = try allocator.dupeZ(u8, arg);

    const env_struct = struct {
        extern "c" var environ: [*c]const [*c]const u8;
    };
    const host_env: [*c]const [*c]const u8 = env_struct.environ;
    var env_count: usize = 0;
    while (host_env[env_count] != null) : (env_count += 1) {}

    // --env K=V overrides: keep host entries unless their name is overridden,
    // then append the overrides (NUL-terminated copies).
    var owned_envs = try allocator.alloc([:0]u8, opts.envs.len);
    defer {
        for (owned_envs) |e| allocator.free(e);
        allocator.free(owned_envs);
    }
    for (opts.envs, 0..) |e, i| owned_envs[i] = try allocator.dupeZ(u8, e);
    var kept_env: usize = 0;
    var e: usize = 0;
    while (e < env_count) : (e += 1) {
        const kv = std.mem.span(host_env[e]);
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse kv.len;
        var overridden = false;
        for (opts.envs) |o| {
            const oe = std.mem.indexOfScalar(u8, o, '=') orelse o.len;
            if (eq == oe and std.mem.eql(u8, kv[0..eq], o[0..oe])) {
                overridden = true;
                break;
            }
        }
        if (!overridden) kept_env += 1;
    }

    const block_len = total_argc + 1 + kept_env + opts.envs.len + 1 + 2;
    const block = try allocator.alloc([*c]const u8, block_len);
    defer allocator.free(block);
    block[0] = c_prog.ptr;
    for (owned_c_args, 0..) |a, i| block[1 + i] = a.ptr;
    block[total_argc] = null;
    var k: usize = total_argc + 1;
    e = 0;
    while (e < env_count) : (e += 1) {
        const kv = std.mem.span(host_env[e]);
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse kv.len;
        var overridden = false;
        for (opts.envs) |o| {
            const oe = std.mem.indexOfScalar(u8, o, '=') orelse o.len;
            if (eq == oe and std.mem.eql(u8, kv[0..eq], o[0..oe])) {
                overridden = true;
                break;
            }
        }
        if (!overridden) {
            block[k] = host_env[e];
            k += 1;
        }
    }
    for (owned_envs) |oe| {
        block[k] = oe.ptr;
        k += 1;
    }
    block[k] = null;
    const env_block: [*c]const [*c]const u8 = @ptrCast(block.ptr + total_argc + 1);
    shims.setGuestEnv(env_block);
    k += 1;
    const apple_index = k;
    block[k] = c_prog.ptr;
    k += 1;
    block[k] = null;

    const c_argv: [*c]const [*c]const u8 = @ptrCast(block.ptr);
    const apple_arr: [*c]const [*c]const u8 = @ptrCast(block.ptr + apple_index);

    const ctx = entry.EntryContext{
        .image_base = dyld.images.items[0].actual_base,
        .slide = dyld.images.items[0].slide,
        .entryoff = entryoff,
        .entry_address = entry_addr,
        .argc = @intCast(total_argc),
        .argv = c_argv,
        .envp = env_block,
        .apple = apple_arr,
    };

    signals.active_image_base = ctx.image_base;
    if (std.c.getenv("WINS_MACHO_PEEK")) |peek| {
        const hex = std.mem.span(peek);
        const vmaddr = std.fmt.parseInt(u64, hex, 0) catch 0;
        if (vmaddr != 0 and dyld.images.items.len > 0) {
            const actual = dyld.images.items[0].vmToActual(vmaddr);
            const q: [*]const u64 = @ptrFromInt(actual);
            std.debug.print("[peek] vmaddr=0x{x} actual=0x{x}: {x} {x} {x} {x}\n", .{ vmaddr, actual, q[0], q[1], q[2], q[3] });
        }
    }
    tracer.record(.TRANSFER_CONTROL, "rip=0x{x} seccomp_trap={}", .{ entry_addr, seccomp_ok });
    // Darwin keeps the thread pointer in %gs; Linux leaves %gs at 0. Every
    // guest gets a Darwin-style TLS block, whichever entry convention it uses.
    _ = std.os.linux.syscall2(.arch_prctl, 0x1001, @intFromPtr(&guest_gs_block));
    if (mapped.parsed.main_entry == null and mapped.parsed.unixthread_entry != null) {
        // LC_UNIXTHREAD: the entry reads argc from the stack, not from registers.
        var stack_buf: [512 * 1024]u8 align(16) = undefined;
        var slot_index: usize = stack_buf.len / @sizeOf(usize) - block_len;
        if ((slot_index * @sizeOf(usize)) % 16 != 0) slot_index -= 1;
        const slots: [*]usize = @ptrCast(@alignCast(&stack_buf));
        slots[0] = @intCast(total_argc);
        for (block, 0..) |ptr, i| slots[1 + i] = @intFromPtr(ptr);
        entry.enterUnixThread(entry_addr, @intFromPtr(&slots[0]));
    }
    rt_allocator = allocator;
    rt_io = io;
    rt_lib_dirs = opts.lib_dirs;
    shims.guest_mach_header = mapped.actual_base;
    shims.setLoaderLibDirs(opts.lib_dirs);
    shims.rt_dlopen_hook = &rtDlopen;
    shims.rt_dlsym_hook = &rtDlsym;
    // If the target lives in a Homebrew-style <root>/<formula>/<version>/bin/
    // layout, remember the root so /usr/local/Cellar paths can be redirected.
    if (std.c.getenv("WINS_MACHO_NO_BREW_RELOC") == null) {
        const bin_dir = std.fs.path.dirname(opts.target_path) orelse "";
        if (std.mem.eql(u8, std.fs.path.basename(bin_dir), "bin")) {
            const ver_dir = std.fs.path.dirname(bin_dir) orelse "";
            const name_dir = std.fs.path.dirname(ver_dir) orelse "";
            const root = std.fs.path.dirname(name_dir) orelse "";
            if (root.len > 0) shims.setBrewPrefix(root);
        }
    }
    shims.initStdStreams();
    shims.setNsArgs(@intCast(total_argc), @ptrCast(c_argv));
    shims.setMainImage(allocator, ctx.image_base, ctx.slide, opts.target_path);
    dyld.runInitializers(ctx.argc, ctx.argv, ctx.envp, ctx.apple);
    const rc = entry.transferControl(ctx);
    shims.runMachoAtexitHandlers();
    tracer.record(.EXIT, "return_code={d}", .{rc});
    stats.finish();

    if (opts.write_evidence) {
        evidence.writeRunEvidence(allocator, evidence_dir, opts.target_path, raw, &dyld, &tracer, rc, seccomp_ok);
    }
    return rc;
}
