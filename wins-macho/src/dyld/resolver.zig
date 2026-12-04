const std = @import("std");
const parser = @import("../macho/parser.zig");
const types = @import("../macho/types.zig");
const exports = @import("../macho/exports.zig");
const fixups = @import("../macho/fixups.zig");
const image = @import("../loader/image.zig");
const mapper = @import("../loader/mapper.zig");
const shims = @import("../darwin/shims.zig");
const objc = @import("../darwin/objc.zig");
const unwind = @import("../darwin/unwind.zig");
const rpath = @import("rpath.zig");

pub const DepKind = enum {
    LOCAL_MACHO,
    DARWIN_SHIM,
    LINUX_NATIVE_LIB,
    WEAK_MISSING,
    /// Already loaded by an enclosing context (a dlopen'd bundle links
    /// libruby, which the main process already mapped): share the image
    /// instead of mapping a second copy with its own globals.
    PARENT_IMAGE,
};

pub const LoadedDep = struct {
    requested_name: []const u8,
    resolved_path: []const u8,
    kind: DepKind,
    image_index: ?usize,
};

pub const ResolvedSymbolRecord = struct {
    symbol: []const u8,
    requested_by: []const u8,
    provider: []const u8,
    status: shims.ShimStatus,
    linux_equiv: []const u8,
    address: usize,
    site_addr: usize,
};

pub const UnresolvedReport = struct {
    image: []const u8,
    symbol: []const u8,
    requested_by: []const u8,
    resolution_path: []const u8,
};

pub var flat_lookup_hook: ?*const fn ([]const u8) ?usize = null;

pub const DyldContext = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    executable_path: []const u8,
    lib_dirs: []const []const u8 = &.{},
    /// Enclosing context for a dlopen'd bundle: its already-loaded images are
    /// reused by basename instead of being mapped a second time.
    parent: ?*DyldContext = null,
    // dyld environment, read from the guest environment (host env plus --env
    // overrides). Empty means unset. DYLD_LIBRARY_PATH is searched before the
    // image's rpaths and DYLD_FALLBACK_LIBRARY_PATH after the default
    // locations, as dyld documents.
    dyld_library_paths: []const []const u8 = &.{},
    dyld_fallback_library_paths: []const []const u8 = &.{},
    print_libraries: bool = false,
    images: std.ArrayList(image.MappedImage),
    owned_raw_buffers: std.ArrayList([]u8),
    owned_paths: std.ArrayList([]const u8),
    deps: std.ArrayList(LoadedDep),
    // Per image index -> slice of DepRef (matching parsed.dylibs ordinals 1..N)
    ordinal_maps: std.ArrayList([]DepRef),
    resolved_symbols: std.ArrayList(ResolvedSymbolRecord),
    unresolved: ?UnresolvedReport = null,

    pub const DepRef = struct {
        kind: DepKind,
        image_index: ?usize,
        name: []const u8,
    };

    pub fn init(allocator: std.mem.Allocator, io: std.Io, executable_path: []const u8) DyldContext {
        return .{
            .allocator = allocator,
            .io = io,
            .executable_path = executable_path,
            .images = .empty,
            .owned_raw_buffers = .empty,
            .owned_paths = .empty,
            .deps = .empty,
            .ordinal_maps = .empty,
            .resolved_symbols = .empty,
        };
    }

    pub fn deinit(self: *DyldContext) void {
        unwind.clearImages();
        for (self.images.items) |*img| img.deinit();
        self.images.deinit(self.allocator);
        for (self.owned_raw_buffers.items) |buf| self.allocator.free(buf);
        self.owned_raw_buffers.deinit(self.allocator);
        for (self.owned_paths.items) |p| self.allocator.free(p);
        self.owned_paths.deinit(self.allocator);
        self.deps.deinit(self.allocator);
        for (self.ordinal_maps.items) |m| self.allocator.free(m);
        self.ordinal_maps.deinit(self.allocator);
        self.resolved_symbols.deinit(self.allocator);
    }

    fn readFileAlloc(self: *DyldContext, path: []const u8) ![]u8 {
        const c_path = try self.allocator.dupeZ(u8, path);
        defer self.allocator.free(c_path);
        const fd = std.c.open(c_path.ptr, .{ .ACCMODE = .RDONLY }, @as(std.c.mode_t, 0));
        if (fd < 0) return error.FileNotFound;
        defer _ = std.c.close(fd);

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.allocator);
        var tmp: [8192]u8 = undefined;
        while (true) {
            const n = std.os.linux.read(fd, &tmp, tmp.len);
            const signed_n: isize = @bitCast(n);
            if (signed_n < 0) return error.ReadFailed;
            if (signed_n == 0) break;
            try buf.appendSlice(self.allocator, tmp[0..@intCast(signed_n)]);
        }
        return buf.toOwnedSlice(self.allocator);
    }

    pub fn loadGraph(self: *DyldContext, main_img: image.MappedImage) !void {
        try self.images.append(self.allocator, main_img);
        shims.registerGuestImage(main_img.path, main_img.actual_base, main_img.actual_base + main_img.total_vm_size);
        try self.ordinal_maps.append(self.allocator, &.{});

        var idx: usize = 0;
        while (idx < self.images.items.len) : (idx += 1) {
            const dylibs = self.images.items[idx].parsed.dylibs;
            const img_path = self.images.items[idx].path;
            const img_rpaths = self.images.items[idx].parsed.rpaths;

            var ord_map = try self.allocator.alloc(DepRef, dylibs.len);
            errdefer self.allocator.free(ord_map);

            for (dylibs, 0..) |d, di| {
                // A bottle that ships its own dylib (openssl, zlib, ...) wins
                // over a host substitute with the same basename.
                const dep_base = std.fs.path.basename(d.name);
                const is_leaf_name = d.name.len == dep_base.len;
                var local_cand: ?[]const u8 = null;
                // A dlopen'd bundle may name a library the process already
                // loaded (encdb.bundle links libruby). dyld reuses that image;
                // mapping a second copy would give the bundle uninitialised
                // globals (ruby_current_vm_ptr == NULL).
                if (self.parent) |parent| {
                    for (parent.images.items, 0..) |pimg, pidx| {
                        if (std.mem.eql(u8, std.fs.path.basename(pimg.path), dep_base)) {
                            ord_map[di] = .{ .kind = .PARENT_IMAGE, .image_index = pidx, .name = pimg.path };
                            try self.deps.append(self.allocator, .{
                                .requested_name = d.name,
                                .resolved_path = pimg.path,
                                .kind = .PARENT_IMAGE,
                                .image_index = pidx,
                            });
                            break;
                        }
                    }
                    if (ord_map[di].kind == .PARENT_IMAGE) continue;
                }
                // dyld searches DYLD_LIBRARY_PATH before rpaths for leaf
                // install names; the corpus --lib-dir farm comes after it.
                if (is_leaf_name) {
                    local_cand = try self.searchPathDirs(self.dyld_library_paths, dep_base);
                }
                for (self.lib_dirs) |ldir| {
                    if (local_cand != null) break;
                    const cand = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ ldir, dep_base });
                    const cz = try self.allocator.dupeZ(u8, cand);
                    const ok = std.c.access(cz.ptr, 0) == 0;
                    self.allocator.free(cz);
                    if (ok) {
                        local_cand = cand;
                        break;
                    }
                    self.allocator.free(cand);
                }

                if (local_cand == null) {
                    if (shims.nativeLinuxLibraryForDylib(d.name)) |so_name| {
                        ord_map[di] = .{ .kind = .LINUX_NATIVE_LIB, .image_index = null, .name = d.name };
                        try self.deps.append(self.allocator, .{
                            .requested_name = d.name,
                            .resolved_path = std.mem.span(so_name),
                            .kind = .LINUX_NATIVE_LIB,
                            .image_index = null,
                        });
                        continue;
                    }
                    if (shims.isDarwinSystemDylib(d.name)) {
                        ord_map[di] = .{ .kind = .DARWIN_SHIM, .image_index = null, .name = d.name };
                        try self.deps.append(self.allocator, .{
                            .requested_name = d.name,
                            .resolved_path = "darwin-shim://libSystem.B.dylib",
                            .kind = .DARWIN_SHIM,
                            .image_index = null,
                        });
                        continue;
                    }
                }

                // Homebrew bottles reference @@HOMEBREW_CELLAR@@ (and friends)
                // in install names; brew rewrites them at install time. Point
                // them at the extracted corpus root.
                var dep_name: []const u8 = d.name;
                if (self.lib_dirs.len > 0) {
                    if (std.fs.path.dirname(self.lib_dirs[0])) |root| {
                        inline for (.{ "@@HOMEBREW_CELLAR@@", "@@HOMEBREW_PREFIX@@", "@@HOMEBREW_REPOSITORY@@" }) |ph| {
                            if (std.mem.startsWith(u8, dep_name, ph)) {
                                dep_name = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ root, dep_name[ph.len..] });
                                break;
                            }
                        }
                    }
                }

                var resolved_opt: ?[]const u8 = local_cand;
                if (resolved_opt == null) {
                    // Combine image rpaths and executable rpaths
                    var all_rpaths: std.ArrayList([]const u8) = .empty;
                    defer all_rpaths.deinit(self.allocator);
                    try all_rpaths.appendSlice(self.allocator, img_rpaths);
                    if (idx != 0) {
                        try all_rpaths.appendSlice(self.allocator, self.images.items[0].parsed.rpaths);
                    }
                    resolved_opt = try rpath.expandLoadPath(
                        self.allocator,
                        dep_name,
                        self.executable_path,
                        img_path,
                        all_rpaths.items,
                    );
                }
                if (resolved_opt) |rp| {
                    const rz = try self.allocator.dupeZ(u8, rp);
                    defer self.allocator.free(rz);
                    if (std.c.access(rz.ptr, 0) != 0) {
                        self.allocator.free(rp);
                        resolved_opt = null;
                    }
                }
                if (resolved_opt == null) {
                    resolved_opt = try self.searchPathDirs(self.dyld_library_paths, std.fs.path.basename(dep_name));
                }
                if (resolved_opt == null and self.lib_dirs.len > 0) {
                    const base = std.fs.path.basename(dep_name);
                    for (self.lib_dirs) |ldir| {
                        const cand = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ ldir, base });
                        const c_cand = try self.allocator.dupeZ(u8, cand);
                        if (std.c.access(c_cand.ptr, 0) == 0) {
                            self.allocator.free(c_cand);
                            resolved_opt = cand;
                            break;
                        }
                        self.allocator.free(c_cand);
                        self.allocator.free(cand);
                    }
                }

                if (resolved_opt == null) {
                    resolved_opt = try self.searchPathDirs(self.dyld_fallback_library_paths, std.fs.path.basename(dep_name));
                }
                if (self.print_libraries) {
                    std.debug.print("[dyld] {s} -> {s}\n", .{ d.name, resolved_opt orelse "(not found)" });
                }
                if (std.c.getenv("WINS_MACHO_DEP_LOG") != null) {
                    std.debug.print("[dep] {s} => {?s}\n", .{ dep_name, resolved_opt });
                }
                if (resolved_opt) |resolved_path| {
                    try self.owned_paths.append(self.allocator, resolved_path);
                    // Check if already loaded
                    var existing_idx: ?usize = null;
                    for (self.images.items, 0..) |loaded, li| {
                        if (std.mem.eql(u8, loaded.path, resolved_path)) {
                            existing_idx = li;
                            break;
                        }
                    }
                    if (existing_idx) |ei| {
                        ord_map[di] = .{ .kind = .LOCAL_MACHO, .image_index = ei, .name = resolved_path };
                    } else {
                        const raw = try self.readFileAlloc(resolved_path);
                        try self.owned_raw_buffers.append(self.allocator, raw);
                        const parsed_dep = try parser.parse(self.allocator, raw);
                        const mapped_dep = try mapper.mapImage(self.allocator, resolved_path, parsed_dep);
                        const new_idx = self.images.items.len;
                        try self.images.append(self.allocator, mapped_dep);
                        shims.registerGuestImage(mapped_dep.path, mapped_dep.actual_base, mapped_dep.actual_base + mapped_dep.total_vm_size);
                        try self.ordinal_maps.append(self.allocator, &.{});
                        ord_map[di] = .{ .kind = .LOCAL_MACHO, .image_index = new_idx, .name = resolved_path };
                        try self.deps.append(self.allocator, .{
                            .requested_name = d.name,
                            .resolved_path = resolved_path,
                            .kind = .LOCAL_MACHO,
                            .image_index = new_idx,
                        });
                    }
                } else if (d.weak) {
                    ord_map[di] = .{ .kind = .WEAK_MISSING, .image_index = null, .name = d.name };
                    try self.deps.append(self.allocator, .{
                        .requested_name = d.name,
                        .resolved_path = "(weak missing)",
                        .kind = .WEAK_MISSING,
                        .image_index = null,
                    });
                } else {
                    std.debug.print("MISSING_DYLIB: {s} requested by {s}\n", .{ d.name, img_path });
                    return error.MissingDylib;
                }
            }

            self.ordinal_maps.items[idx] = ord_map;
        }
    }

    /// Runtime dlopen: load one Mach-O image in its own context (deps included)
    /// and bind it. The returned context is leaked on purpose: dlclose is not
    /// implemented yet, and unmapping images other code may still reference is
    /// worse than leaking.
    pub fn openRuntimeLibrary(
        allocator: std.mem.Allocator,
        io: std.Io,
        path: []const u8,
        lib_dirs: []const []const u8,
        dyld_library_paths: []const []const u8,
        dyld_fallback_library_paths: []const []const u8,
        parent: ?*DyldContext,
    ) !*DyldContext {
        const ctx = try allocator.create(DyldContext);
        errdefer allocator.destroy(ctx);
        ctx.* = DyldContext.init(allocator, io, path);
        ctx.lib_dirs = lib_dirs;
        ctx.dyld_library_paths = dyld_library_paths;
        ctx.dyld_fallback_library_paths = dyld_fallback_library_paths;
        ctx.parent = parent;
        const raw = try ctx.readFileAlloc(path);
        errdefer allocator.free(raw);
        const parsed = try parser.parse(allocator, raw);
        const mapped = try mapper.mapImage(allocator, path, parsed);
        if (std.c.getenv("WINS_MACHO_SHIM_LOG") != null) {
            std.debug.print("[rt_dlopen] {s} base=0x{x}\n", .{ path, mapped.actual_base });
        }
        try ctx.loadGraph(mapped);
        try ctx.applyFixupsAndBind();
        if (std.c.getenv("WINS_MACHO_SHIM_LOG") != null) {
            for (ctx.resolved_symbols.items) |r| {
                std.debug.print("[rt_bind] {s} -> 0x{x} ({s})\n", .{ r.symbol, r.address, r.provider });
            }
        }
        ctx.runInitializers(0, null, null, null);
        return ctx;
    }

    pub fn runtimeSymbol(ctx: *DyldContext, symbol: []const u8) ?usize {
        return ctx.lookupInImageExports(0, symbol, 0);
    }

    /// Search every image of this context (flat-namespace fallback for bundles).
    pub fn lookupAnyImage(self: *const DyldContext, symbol: []const u8) ?usize {
        for (self.images.items, 0..) |_, li| {
            if (self.lookupInImageExports(li, symbol, 0)) |addr| return addr;
        }
        return null;
    }

    fn lookupInImageExports(self: *const DyldContext, img_idx: usize, symbol: []const u8, depth: usize) ?usize {
        if (depth >= 16) return null;
        const img = &self.images.items[img_idx];
        const trie_slice: ?[]const u8 = if (img.parsed.exports_trie) |et|
            img.parsed.sliceRange(et.dataoff, et.datasize) catch null
        else if (img.parsed.dyld_info) |di|
            (if (di.export_size > 0) img.parsed.sliceRange(di.export_off, di.export_size) catch null else null)
        else
            null;

        if (trie_slice) |trie| {
            if (exports.lookupExport(trie, symbol)) |exp| {
                if ((exp.flags & exports.EXPORT_SYMBOL_FLAGS_REEXPORT) != 0) {
                    const ord = exp.other;
                    const ord_map = self.ordinal_maps.items[img_idx];
                    if (ord > 0 and ord - 1 < ord_map.len) {
                        const dep = ord_map[@intCast(ord - 1)];
                        const target_sym = exp.import_name orelse symbol;
                        switch (dep.kind) {
                            .LOCAL_MACHO => return self.lookupInImageExports(dep.image_index.?, target_sym, depth + 1),
                            .PARENT_IMAGE => if (self.parent) |parent| return parent.lookupInImageExports(dep.image_index.?, target_sym, depth + 1),
                            .DARWIN_SHIM => if (shims.lookup(target_sym)) |sh| return sh.address,
                            .LINUX_NATIVE_LIB => return shims.lookupNativeLibrarySymbol(dep.name, target_sym),
                            .WEAK_MISSING => return null,
                        }
                    }
                    return null;
                }
                if ((exp.flags & exports.EXPORT_SYMBOL_FLAGS_KIND_MASK) == exports.EXPORT_SYMBOL_FLAGS_KIND_ABSOLUTE) {
                    return @intCast(exp.address_offset);
                }
                return img.actual_base + @as(usize, @intCast(exp.address_offset));
            }
        }
        return null;
    }

    fn initializeMachoTlv(img: *const image.MappedImage) void {
        var init_data: ?[*]const u8 = null;
        var init_size: usize = 0;
        var bss_size: usize = 0;
        var vars_addr: usize = 0;
        var vars_size: usize = 0;

        for (img.parsed.segments) |seg| {
            for (seg.sections) |sec| {
                const sname = sec.name();
                if (std.mem.eql(u8, sname, "__thread_data")) {
                    init_data = @ptrFromInt(img.vmToActual(sec.addr));
                    init_size = @intCast(sec.size);
                } else if (std.mem.eql(u8, sname, "__thread_bss")) {
                    bss_size = @intCast(sec.size);
                } else if (std.mem.eql(u8, sname, "__thread_vars")) {
                    vars_addr = img.vmToActual(sec.addr);
                    vars_size = @intCast(sec.size);
                }
            }
        }
        if (vars_addr == 0 or vars_size < @sizeOf(shims.TlvDescriptor)) return;
        const tpl_key = shims.registerTlvImage(init_data, init_size, init_size + bss_size);
        const count = vars_size / @sizeOf(shims.TlvDescriptor);
        const descs: [*]shims.TlvDescriptor = @ptrFromInt(vars_addr);
        for (0..count) |i| {
            descs[i].thunk = shims.tlvBootstrapEntry;
            descs[i].key = tpl_key;
        }
    }

    fn registerMachoObjcClasses(img: *const image.MappedImage) void {
        for (img.parsed.segments) |seg| {
            for (seg.sections) |sec| {
                if (std.mem.eql(u8, sec.name(), "__objc_classlist") and sec.size >= @sizeOf(usize)) {
                    const base = img.vmToActual(sec.addr);
                    const count: usize = @intCast(sec.size / @sizeOf(usize));
                    const list: [*]const usize = @ptrFromInt(base);
                    for (0..count) |i| {
                        const cls_addr = list[i];
                        if (cls_addr != 0 and (cls_addr & 0x7) == 0) {
                            objc.registerClass(@ptrFromInt(cls_addr));
                        }
                    }
                }
            }
        }
    }

    pub fn runInitializers(
        self: *const DyldContext,
        argc: c_int,
        argv: [*c]const [*c]const u8,
        envp: [*c]const [*c]const u8,
        apple: [*c]const [*c]const u8,
    ) void {
        const InitFn = *const fn (c_int, [*c]const [*c]const u8, [*c]const [*c]const u8, [*c]const [*c]const u8, ?*const anyopaque) callconv(.c) void;
        // Run dylib initializers first, then main executable (reverse load order)
        var idx: usize = self.images.items.len;
        while (idx > 0) {
            idx -= 1;
            const img = &self.images.items[idx];
            for (img.parsed.segments) |seg| {
                for (seg.sections) |sec| {
                    const sname = sec.name();
                    if (std.mem.eql(u8, sname, "__mod_init_func") and sec.size >= @sizeOf(usize)) {
                        const base = img.vmToActual(sec.addr);
                        const count: usize = @intCast(sec.size / @sizeOf(usize));
                        const ptrs: [*]const usize = @ptrFromInt(base);
                        for (0..count) |i| {
                            if (ptrs[i] != 0) {
                                const f: InitFn = @ptrFromInt(ptrs[i]);
                                f(argc, argv, envp, apple, null);
                            }
                        }
                    } else if (std.mem.eql(u8, sname, "__init_offsets") and sec.size >= @sizeOf(u32)) {
                        const base = img.vmToActual(sec.addr);
                        const count: usize = @intCast(sec.size / @sizeOf(u32));
                        const offs: [*]const u32 = @ptrFromInt(base);
                        for (0..count) |i| {
                            if (offs[i] != 0) {
                                const f: InitFn = @ptrFromInt(img.actual_base + @as(usize, offs[i]));
                                f(argc, argv, envp, apple, null);
                            }
                        }
                    }
                }
            }
        }
    }

    pub fn applyFixupsAndBind(self: *DyldContext) !void {
        for (self.images.items, 0..) |*img, img_idx| {
            // 1. LC_DYLD_INFO_ONLY rebases & binds
            if (img.parsed.dyld_info) |di| {
                if (di.rebase_size > 0) {
                    const rb_blob = try img.parsed.sliceRange(di.rebase_off, di.rebase_size);
                    const sites = try fixups.parseRebaseOpcodes(self.allocator, rb_blob);
                    defer self.allocator.free(sites);
                    for (sites) |site| {
                        const addr = img.segOffsetToActual(site.seg_index, site.seg_offset) orelse return error.OutOfBounds;
                        if (site.rebase_type == types.REBASE_TYPE_POINTER) {
                            // Byte-wise access: a misaligned site must not panic
                            // the loader; the value is still a 64-bit pointer.
                            const bytes: [*]u8 = @ptrFromInt(addr);
                            const raw = std.mem.readInt(u64, bytes[0..8], .little);
                            const signed_val: i64 = @bitCast(raw);
                            std.mem.writeInt(u64, bytes[0..8], @bitCast(signed_val + img.slide), .little);
                        }
                    }
                }

                const bind_streams = [_]struct { off: u32, size: u32, weak: bool }{
                    .{ .off = di.bind_off, .size = di.bind_size, .weak = false },
                    .{ .off = di.lazy_bind_off, .size = di.lazy_bind_size, .weak = false },
                    .{ .off = di.weak_bind_off, .size = di.weak_bind_size, .weak = true },
                };

                for (bind_streams) |bs| {
                    if (bs.size == 0) continue;
                    const blob = try img.parsed.sliceRange(bs.off, bs.size);
                    const sites = try fixups.parseBindOpcodes(self.allocator, blob, bs.weak);
                    defer self.allocator.free(sites);
                    for (sites) |site| {
                        try self.bindOneSite(img_idx, img, site);
                    }
                }
            }

            // 2. LC_DYLD_CHAINED_FIXUPS (modern macOS 12+/13+ binaries)
            if (img.parsed.chained_fixups) |cf| {
                try self.applyChainedFixups(img_idx, img, cf);
            }

            // Diagnostic: look for 8-byte values that still look like preferred
            // base vmaddrs inside writable segments (missed rebases).
            if (std.c.getenv("WINS_MACHO_REBASE_SCAN") != null) {
                const pref = img.preferred_base_vmaddr;
                var printed: usize = 0;
                for (img.parsed.segments) |seg| {
                    if (std.mem.eql(u8, seg.name, "__TEXT") or std.mem.eql(u8, seg.name, "__LINKEDIT") or seg.cmd.vmsize == 0) continue;
                    const start = img.vmToActual(seg.cmd.vmaddr);
                    const len: usize = @intCast(seg.cmd.vmsize);
                    const lo = @intFromPtr(img.base_ptr);
                    const hi = lo + img.total_vm_size;
                    var off: usize = 0;
                    while (off + 8 <= len and printed < 8) : (off += 8) {
                        const addr = start + off;
                        if (addr < lo or addr + 8 > hi) continue;
                        const slot: *const u64 = @ptrFromInt(addr);
                        const v = slot.*;
                        if (v >= pref and v < pref + 0x4000_0000) {
                            std.debug.print("[rebase-scan] {s} +0x{x} = 0x{x}\n", .{ seg.name, off, v });
                            printed += 1;
                            if (std.c.getenv("WINS_MACHO_FIXUP_SWEEP") != null) {
                                const fixed: i64 = @as(i64, @bitCast(v)) + img.slide;
                                const slot_mut: *u64 = @ptrFromInt(addr);
                                slot_mut.* = @bitCast(fixed);
                            }
                        }
                    }
                }
            }
        }

        // Initialize Mach-O TLS (__thread_vars) while __DATA is writable, then
        // restore final segment protections (never leave segments globally RWX)
        // and register Objective-C classes + Mach-O compact unwind sections.
        for (self.images.items) |*img| {
            initializeMachoTlv(img);
            try mapper.finalizeProtections(img);
            registerMachoObjcClasses(img);
            registerMachoUnwind(img);
        }
    }

    fn registerMachoUnwind(img: *const image.MappedImage) void {
        var text_start: usize = 0;
        var text_end: usize = 0;
        var unwind_info_addr: usize = 0;
        var unwind_info_size: usize = 0;
        var eh_frame_addr: usize = 0;
        var eh_frame_size: usize = 0;

        for (img.parsed.segments) |seg| {
            if (std.mem.eql(u8, seg.cmd.name(), "__TEXT")) {
                text_start = img.vmToActual(seg.cmd.vmaddr);
                text_end = text_start + @as(usize, @intCast(seg.cmd.vmsize));
            }
            for (seg.sections) |sec| {
                const sname = sec.name();
                if (std.mem.eql(u8, sname, "__unwind_info") and sec.size > 0) {
                    unwind_info_addr = img.vmToActual(sec.addr);
                    unwind_info_size = @intCast(sec.size);
                } else if (std.mem.eql(u8, sname, "__eh_frame") and sec.size > 0) {
                    eh_frame_addr = img.vmToActual(sec.addr);
                    eh_frame_size = @intCast(sec.size);
                }
            }
        }

        if (text_start != 0 and (unwind_info_addr != 0 or eh_frame_addr != 0)) {
            unwind.registerImage(.{
                .dso_base = text_start,
                .text_start = text_start,
                .text_end = text_end,
                .unwind_info_addr = unwind_info_addr,
                .unwind_info_size = unwind_info_size,
                .eh_frame_addr = eh_frame_addr,
                .eh_frame_size = eh_frame_size,
            });
        }
    }

    fn applyChainedFixups(
        self: *DyldContext,
        img_idx: usize,
        img: *const image.MappedImage,
        cf: types.LinkeditDataCommand,
    ) !void {
        const blob = try img.parsed.sliceRange(cf.dataoff, cf.datasize);
        const imports = try fixups.parseChainedImports(self.allocator, blob);
        defer self.allocator.free(imports);
        const seg_infos = try fixups.parseChainedSegments(self.allocator, blob);
        defer {
            for (seg_infos) |si| self.allocator.free(si.page_starts);
            self.allocator.free(seg_infos);
        }

        for (seg_infos) |si| {
            if (si.pointer_format != types.DYLD_CHAINED_PTR_64 and si.pointer_format != types.DYLD_CHAINED_PTR_64_OFFSET) {
                return error.UnsupportedFixupFormat;
            }
            for (si.page_starts, 0..) |page_start_raw, page_idx| {
                if (page_start_raw == fixups.DYLD_CHAINED_PTR_START_NONE) continue;
                const page_base: usize = img.actual_base + @as(usize, @intCast(si.segment_offset)) +
                    page_idx * @as(usize, si.page_size);
                if ((page_start_raw & 0x8000) != 0) {
                    // Multi-start page: low bits index the chain_starts table;
                    // each entry starts an independent chain in this page.
                    var idx: usize = page_start_raw & 0x7FFF;
                    while (idx < si.chain_starts.len) : (idx += 1) {
                        const start = si.chain_starts[idx];
                        if (start == fixups.DYLD_CHAINED_PTR_START_NONE) break;
                        try self.walkChainedChain(img_idx, img, si, page_base, start, imports);
                    }
                } else {
                    try self.walkChainedChain(img_idx, img, si, page_base, page_start_raw, imports);
                }
            }
        }
    }

    fn walkChainedChain(
        self: *DyldContext,
        img_idx: usize,
        img: *const image.MappedImage,
        si: fixups.ChainedSegmentInfo,
        page_base: usize,
        start: u16,
        imports: []const fixups.ChainedImport,
    ) !void {
        var cursor_addr: usize = page_base + @as(usize, start);
        while (true) {
            const slot: *u64 = @ptrFromInt(cursor_addr);
            const raw = slot.*;
            const is_bind = ((raw >> 63) & 1) != 0;
            const next_stride: usize = @intCast((raw >> 51) & 0xFFF);

            if (is_bind) {
                const ord: usize = @intCast(raw & 0xFFFFFF);
                // The inline addend is a SIGNED 8-bit field; zero-extending it
                // turns -1 into 255 and shifts vtable/data pointers.
                const raw_add: u8 = @truncate((raw >> 24) & 0xFF);
                const inline_addend: i64 = @as(i8, @bitCast(raw_add));
                if (ord >= imports.len) return error.OutOfBounds;
                const imp = imports[ord];
                const res = try self.resolveSymbol(
                    img_idx,
                    img,
                    imp.dylib_ordinal,
                    imp.symbol,
                    imp.weak_import,
                );
                const final_val: usize = if (res.addr == 0) 0 else @intCast(@as(i64, @intCast(res.addr)) + imp.addend + inline_addend);
                slot.* = @intCast(final_val);
                try self.resolved_symbols.append(self.allocator, .{
                    .symbol = imp.symbol,
                    .requested_by = img.path,
                    .provider = res.provider,
                    .status = res.status,
                    .linux_equiv = res.linux_equiv,
                    .address = final_val,
                    .site_addr = cursor_addr,
                });
            } else {
                const target: u64 = raw & 0xFFFFFFFFF;
                const high8: u64 = ((raw >> 36) & 0xFF) << 56;
                if (si.pointer_format == types.DYLD_CHAINED_PTR_64_OFFSET) {
                    slot.* = (@as(u64, img.actual_base) + target) | high8;
                } else {
                    slot.* = @as(u64, @bitCast(@as(i64, @bitCast(target)) + img.slide)) | high8;
                }
            }

            if (next_stride == 0) break;
            cursor_addr += next_stride * 4;
        }
    }

    const Resolution = struct {
        addr: usize,
        provider: []const u8,
        status: shims.ShimStatus,
        linux_equiv: []const u8,
    };

    fn resolveSymbol(
        self: *DyldContext,
        img_idx: usize,
        img: *const image.MappedImage,
        dylib_ordinal: i32,
        symbol: []const u8,
        is_weak: bool,
    ) !Resolution {
        const ord_map = self.ordinal_maps.items[img_idx];
        var resolved_addr: ?usize = null;
        var provider_name: []const u8 = "unknown";
        var status: shims.ShimStatus = .UNKNOWN;
        var linux_equiv: []const u8 = "-";

        if (dylib_ordinal == types.BIND_SPECIAL_DYLIB_SELF) {
            resolved_addr = self.lookupInImageExports(img_idx, symbol, 0);
            provider_name = img.path;
            status = .NATIVE_MAPPING;
            linux_equiv = "macho:self";
        } else if (dylib_ordinal == types.BIND_SPECIAL_DYLIB_MAIN_EXECUTABLE) {
            resolved_addr = self.lookupInImageExports(0, symbol, 0);
            provider_name = self.images.items[0].path;
            status = .NATIVE_MAPPING;
            linux_equiv = "macho:main";
        } else if (dylib_ordinal == types.BIND_SPECIAL_DYLIB_FLAT_LOOKUP or dylib_ordinal == types.BIND_SPECIAL_DYLIB_WEAK_LOOKUP) {
            provider_name = "flat_namespace";
            if (shims.lookup(symbol)) |sh| {
                resolved_addr = sh.address;
                status = sh.status;
                linux_equiv = sh.linux_equiv;
            } else {
                for (self.images.items, 0..) |*loaded, li| {
                    if (self.lookupInImageExports(li, symbol, 0)) |addr| {
                        resolved_addr = addr;
                        provider_name = loaded.path;
                        status = .NATIVE_MAPPING;
                        linux_equiv = "macho:flat_lookup";
                        break;
                    }
                }
            }
            if (resolved_addr == null) {
                // A dlopen'ed bundle with a flat namespace resolves against the
                // whole process image list, not just its own context.
                if (flat_lookup_hook) |hook| {
                    if (hook(symbol)) |addr| {
                        resolved_addr = addr;
                        provider_name = "process_flat";
                        status = .NATIVE_MAPPING;
                        linux_equiv = "macho:process_flat";
                    }
                }
            }
        } else if (dylib_ordinal > 0 and @as(usize, @intCast(dylib_ordinal - 1)) < ord_map.len) {
            const dep = ord_map[@intCast(dylib_ordinal - 1)];
            provider_name = dep.name;
            switch (dep.kind) {
                .DARWIN_SHIM => {
                    if (shims.lookup(symbol)) |sh| {
                        resolved_addr = sh.address;
                        status = sh.status;
                        linux_equiv = sh.linux_equiv;
                    }
                },
                .LINUX_NATIVE_LIB => {
                    if (shims.lookupNativeLibrarySymbol(dep.name, symbol)) |addr| {
                        resolved_addr = addr;
                        status = .NATIVE_MAPPING;
                        linux_equiv = std.mem.span(shims.nativeLinuxLibraryForDylib(dep.name).?);
                    }
                },
                .LOCAL_MACHO => {
                    resolved_addr = self.lookupInImageExports(dep.image_index.?, symbol, 0);
                    status = .NATIVE_MAPPING;
                    linux_equiv = "macho:export_trie";
                },
                .PARENT_IMAGE => {
                    if (self.parent) |parent| {
                        resolved_addr = parent.lookupInImageExports(dep.image_index.?, symbol, 0);
                        status = .NATIVE_MAPPING;
                        linux_equiv = "macho:parent_export_trie";
                        provider_name = dep.name;
                    }
                },
                .WEAK_MISSING => {
                    if (is_weak) {
                        resolved_addr = 0;
                        status = .STUB_FOR_PROBE_ONLY;
                        linux_equiv = "weak:null";
                    }
                },
            }
        }

        if (resolved_addr == null and is_weak) {
            // A weak reference still binds to a definition when one exists in
            // any loaded image; only a genuinely absent symbol becomes 0.
            for (self.images.items, 0..) |loaded, li| {
                if (self.lookupInImageExports(li, symbol, 0)) |addr| {
                    resolved_addr = addr;
                    provider_name = loaded.path;
                    status = .NATIVE_MAPPING;
                    linux_equiv = "macho:weak_lookup";
                    break;
                }
            }
        }

        if (resolved_addr == null) {
            if (is_weak) {
                resolved_addr = 0;
            } else {
                self.unresolved = .{
                    .image = provider_name,
                    .symbol = symbol,
                    .requested_by = img.path,
                    .resolution_path = provider_name,
                };
                std.debug.print(
                    "UNRESOLVED_SYMBOL\nimage={s}\nsymbol={s}\nrequested_by={s}\nresolution_path={s}\n",
                    .{ provider_name, symbol, img.path, provider_name },
                );
                return error.UnresolvedSymbol;
            }
        }

        return .{
            .addr = resolved_addr.?,
            .provider = provider_name,
            .status = status,
            .linux_equiv = linux_equiv,
        };
    }

    /// First existing <dir>/<leaf> in `dirs`, or null. The caller owns the path.
    fn searchPathDirs(self: *DyldContext, dirs: []const []const u8, leaf: []const u8) !?[]const u8 {
        for (dirs) |dir| {
            const cand = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ dir, leaf });
            const cz = try self.allocator.dupeZ(u8, cand);
            const ok = std.c.access(cz.ptr, 0) == 0;
            self.allocator.free(cz);
            if (ok) return cand;
            self.allocator.free(cand);
        }
        return null;
    }

    fn bindOneSite(self: *DyldContext, img_idx: usize, img: *const image.MappedImage, site: fixups.BindSite) !void {
        const slot_addr = img.segOffsetToActual(site.seg_index, site.seg_offset) orelse return error.OutOfBounds;
        const res = try self.resolveSymbol(img_idx, img, site.dylib_ordinal, site.symbol, site.is_weak);
        const final_val: usize = if (res.addr == 0) 0 else @intCast(@as(i64, @intCast(res.addr)) + site.addend);
        const ptr: *u64 = @ptrFromInt(slot_addr);
        ptr.* = @intCast(final_val);

        try self.resolved_symbols.append(self.allocator, .{
            .symbol = site.symbol,
            .requested_by = img.path,
            .provider = res.provider,
            .status = res.status,
            .linux_equiv = res.linux_equiv,
            .address = final_val,
            .site_addr = slot_addr,
        });
    }
};
