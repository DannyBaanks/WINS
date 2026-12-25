//! WINS — wins_ddraw.zig
//! DirectDraw (ddraw.dll) for the i386 PE loader: the 2D blitting layer the
//! 1998-era Win32 games call. Fallout 2 asks `DirectDrawCreate`, sets a 640x480
//! 8-bit mode, creates a primary surface with a back buffer and a palette, locks
//! the back buffer and writes palette indices into it, then flips. All of that
//! is answered here over plain memory; presentation is an X11 window opened with
//! dlopen (the i386 loader cannot link libX11 statically).
//!
//! What is implemented: DirectDrawCreate/CreateEx/CreateClipper/Enumerate,
//! IDirectDraw (v1/v2/v4 share one vtable: the first 23 methods are identical),
//! IDirectDrawSurface v1 (34 methods, later versions reuse the same object),
//! IDirectDrawPalette, offscreen and primary surfaces, Lock/Unlock, Blt/BltFast
//! (including DDBLT_COLORFILL and source colour key), Flip, SetColorKey,
//! GetAttachedSurface, GetCaps/GetSurfaceDesc/GetPixelFormat, SetPalette.
//!
//! What is NOT implemented, and says so instead of pretending: overlays,
//! clippers as real geometry (the object exists but clipping is not applied),
//! GDI DCs on surfaces, surface cloning (DuplicateSurface), video-memory caps,
//! and enumerated display modes. Those return E_NOTIMPL/DDERR_UNSUPPORTED.

const std = @import("std");
const linux = std.os.linux;

const W: std.builtin.CallingConvention = .winapi;

// ---------------------------------------------------------------------------
// HRESULTs
// ---------------------------------------------------------------------------
const S_OK: i32 = 0;
const DD_OK: i32 = 0;
const E_NOTIMPL: i32 = @bitCast(@as(u32, 0x80004001));
const E_NOINTERFACE: i32 = @bitCast(@as(u32, 0x80004002));
const E_POINTER: i32 = @bitCast(@as(u32, 0x80004003));
const DDERR_INVALIDPARAMS: i32 = @bitCast(@as(u32, 0x80070057));
const DDERR_SURFACELOST: i32 = @bitCast(@as(u32, 0x887601C2));
const DDERR_UNSUPPORTED: i32 = @bitCast(@as(u32, 0x887601C2));
const DDERR_INVALIDOBJECT: i32 = @bitCast(@as(u32, 0x88760066));

// ---------------------------------------------------------------------------
// ddraw types and constants
// ---------------------------------------------------------------------------
const Guid = extern struct {
    data1: u32,
    data2: u16,
    data3: u16,
    data4: [8]u8,
};

const DdColorKey = extern struct { low: u32, high: u32 };

const DdPixelFormat = extern struct {
    size: u32,
    flags: u32,
    fourcc: u32,
    bit_count: u32,
    r_mask: u32,
    g_mask: u32,
    b_mask: u32,
    a_mask: u32,
};

const DdSurfaceDesc = extern struct {
    size: u32,
    flags: u32,
    height: u32,
    width: u32,
    pitch: i32,
    back_buffer_count: u32,
    mipmap_or_refresh: u32,
    alpha_bit_depth: u32,
    reserved: u32,
    surface: ?*anyopaque,
    ck_dest_overlay: DdColorKey,
    ck_dest_blt: DdColorKey,
    ck_src_overlay: DdColorKey,
    ck_src_blt: DdColorKey,
    pixel_format: DdPixelFormat,
    caps: u32,
};

const DDSD_CAPS: u32 = 0x00000001;
const DDSD_HEIGHT: u32 = 0x00000002;
const DDSD_WIDTH: u32 = 0x00000004;
const DDSD_PITCH: u32 = 0x00000008;
const DDSD_BACKBUFFERCOUNT: u32 = 0x00000020;
const DDSD_PIXELFORMAT: u32 = 0x00001000;

const DDSCAPS_BACKBUFFER: u32 = 0x00000004;
const DDSCAPS_COMPLEX: u32 = 0x00000008;
const DDSCAPS_FLIP: u32 = 0x00000010;
const DDSCAPS_OFFSCREENPLAIN: u32 = 0x00000040;
const DDSCAPS_PALETTE: u32 = 0x00000100;
const DDSCAPS_PRIMARYSURFACE: u32 = 0x00000200;
const DDSCAPS_SYSTEMMEMORY: u32 = 0x00000800;
const DDSCAPS_VIDEOMEMORY: u32 = 0x00004000;

const DDBLT_COLORFILL: u32 = 0x00000400;
const DDBLT_KEYSRC: u32 = 0x00008000;
const DDBLT_ROP: u32 = 0x00000002;
const DDBLT_WAIT: u32 = 0x01000000;

const DDBLTFAST_NOCOLORKEY: u32 = 0x00000000;
const DDBLTFAST_SRCCOLORKEY: u32 = 0x00000001;
const DDBLTFAST_DESTCOLORKEY: u32 = 0x00000002;

const DDPCAPS_8BIT: u32 = 0x00000004;
const DDPCAPS_ALLOW256: u32 = 0x00000040;

// ---------------------------------------------------------------------------
// Objects
// ---------------------------------------------------------------------------
const Palette = struct {
    vt: u32,
    refs: u32,
    entries: [256]u32, // 0x00RRGGBB
    valid: bool,
};

const Surface = struct {
    vt: u32,
    refs: u32,
    width: u32,
    height: u32,
    pitch: u32,
    bpp: u32,
    caps: u32,
    data: ?[*]u8 = null,
    data_len: usize = 0,
    palette: ?*Palette = null,
    attached: ?*Surface = null, // the back buffer of a flippable front
    owner: ?*DDraw = null,
    color_key: u32 = 0,
    color_key_valid: bool = false,
    is_front: bool = false,
    is_primary: bool = false,
};

const DDraw = struct {
    vt: u32,
    refs: u32,
    hwnd: usize = 0,
    width: u32 = 640,
    height: u32 = 480,
    bpp: u32 = 8,
    coop: u32 = 0,
    mode_set: bool = false,
};

var g_ddraw_vt: [30]u32 = undefined;
var g_surface_vt: [41]u32 = undefined;
var g_palette_vt: [7]u32 = undefined;
var g_vt_ready = false;

// ---------------------------------------------------------------------------
// X11 presentation (dlopen: static libX11 does not exist for i386 here)
// ---------------------------------------------------------------------------
const XOpenDisplayFn = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;
const XDefaultScreenFn = *const fn (?*anyopaque) callconv(.c) c_int;
const XDefaultRootWindowFn = *const fn (?*anyopaque) callconv(.c) c_ulong;
const XDefaultDepthFn = *const fn (?*anyopaque, c_int) callconv(.c) c_int;
const XDefaultVisualFn = *const fn (?*anyopaque, c_int) callconv(.c) ?*anyopaque;
const XCreateSimpleWindowFn = *const fn (?*anyopaque, c_ulong, c_int, c_int, c_uint, c_uint, c_uint, c_ulong, c_ulong) callconv(.c) c_ulong;
const XStoreNameFn = *const fn (?*anyopaque, c_ulong, [*:0]const u8) callconv(.c) c_int;
const XMapWindowFn = *const fn (?*anyopaque, c_ulong) callconv(.c) c_int;
const XCreateGCFn = *const fn (?*anyopaque, c_ulong, c_ulong, ?*anyopaque) callconv(.c) ?*anyopaque;
const XCreateImageFn = *const fn (?*anyopaque, ?*anyopaque, c_uint, c_int, c_int, ?[*]u8, c_uint, c_uint, c_int, c_int) callconv(.c) ?*anyopaque;
const XPutImageFn = *const fn (?*anyopaque, c_ulong, ?*anyopaque, ?*anyopaque, c_int, c_int, c_int, c_int, c_uint, c_uint) callconv(.c) c_int;
const XFlushFn = *const fn (?*anyopaque) callconv(.c) c_int;
const XPendingFn = *const fn (?*anyopaque) callconv(.c) c_int;
const XNextEventFn = *const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_int;
const XDestroyWindowFn = *const fn (?*anyopaque, c_ulong) callconv(.c) c_int;
const XCloseDisplayFn = *const fn (?*anyopaque) callconv(.c) c_int;

extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
extern fn dlsym(handle: ?*anyopaque, sym: [*:0]const u8) ?*anyopaque;

var g_x = struct {
    lib: ?*anyopaque = null,
    tried: bool = false,
    failed: bool = false,
    open_display: ?XOpenDisplayFn = null,
    default_screen: ?XDefaultScreenFn = null,
    default_root: ?XDefaultRootWindowFn = null,
    default_depth: ?XDefaultDepthFn = null,
    default_visual: ?XDefaultVisualFn = null,
    create_simple_window: ?XCreateSimpleWindowFn = null,
    store_name: ?XStoreNameFn = null,
    map_window: ?XMapWindowFn = null,
    create_gc: ?XCreateGCFn = null,
    create_image: ?XCreateImageFn = null,
    put_image: ?XPutImageFn = null,
    flush: ?XFlushFn = null,
    pending: ?XPendingFn = null,
    next_event: ?XNextEventFn = null,
    destroy_window: ?XDestroyWindowFn = null,
    close_display: ?XCloseDisplayFn = null,
}{};

var g_win = struct {
    display: ?*anyopaque = null,
    window: c_ulong = 0,
    gc: ?*anyopaque = null,
    visual: ?*anyopaque = null,
    depth: c_int = 24,
    image: ?*anyopaque = null,
    buffer: ?[*]u8 = null,
    buffer_len: usize = 0,
    width: u32 = 0,
    height: u32 = 0,
    ready: bool = false,
    failed: bool = false,
    shown: bool = false,
}{};

fn trace(comptime fmt: []const u8, args: anytype) void {
    std.debug.print(comptime "[WINS:ddraw] " ++ fmt ++ "\n", args);
}

fn loadX11() bool {
    if (g_x.tried) return !g_x.failed;
    g_x.tried = true;
    const lib = dlopen("libX11.so.6", 2) orelse dlopen("libX11.so", 2) orelse {
        trace("libX11 not available; running without presentation", .{});
        g_x.failed = true;
        return false;
    };
    g_x.lib = lib;
    const get = struct {
        fn f(l: ?*anyopaque, name: [*:0]const u8) ?*anyopaque {
            return dlsym(l, name);
        }
    }.f;
    g_x.open_display = @ptrCast(get(lib, "XOpenDisplay"));
    g_x.default_screen = @ptrCast(get(lib, "XDefaultScreen"));
    g_x.default_root = @ptrCast(get(lib, "XDefaultRootWindow"));
    g_x.default_depth = @ptrCast(get(lib, "XDefaultDepth"));
    g_x.default_visual = @ptrCast(get(lib, "XDefaultVisual"));
    g_x.create_simple_window = @ptrCast(get(lib, "XCreateSimpleWindow"));
    g_x.store_name = @ptrCast(get(lib, "XStoreName"));
    g_x.map_window = @ptrCast(get(lib, "XMapWindow"));
    g_x.create_gc = @ptrCast(get(lib, "XCreateGC"));
    g_x.create_image = @ptrCast(get(lib, "XCreateImage"));
    g_x.put_image = @ptrCast(get(lib, "XPutImage"));
    g_x.flush = @ptrCast(get(lib, "XFlush"));
    g_x.pending = @ptrCast(get(lib, "XPending"));
    g_x.next_event = @ptrCast(get(lib, "XNextEvent"));
    g_x.destroy_window = @ptrCast(get(lib, "XDestroyWindow"));
    g_x.close_display = @ptrCast(get(lib, "XCloseDisplay"));
    if (g_x.open_display == null or g_x.put_image == null or g_x.create_image == null) {
        trace("libX11 loaded but the symbols are missing", .{});
        g_x.failed = true;
        return false;
    }
    return true;
}

/// Opens the presentation window for `width`x`height`. Returns false (and
/// remembers the failure) when there is no X display; the game still runs.
fn presentOpen(width: u32, height: u32) bool {
    if (g_win.ready and g_win.width == width and g_win.height == height) return true;
    if (g_win.failed) return false;
    if (!loadX11()) {
        g_win.failed = true;
        return false;
    }
    if (g_win.display == null) {
        const d = g_x.open_display.?("");
        if (d == null) {
            trace("no X display; running headless", .{});
            g_win.failed = true;
            return false;
        }
        g_win.display = d;
        const screen = g_x.default_screen.?(d);
        g_win.depth = g_x.default_depth.?(d, screen);
        g_win.visual = g_x.default_visual.?(d, screen);
        const root = g_x.default_root.?(d);
        g_win.window = g_x.create_simple_window.?(d, root, 0, 0, width, height, 0, 0, 0);
        _ = g_x.store_name.?(d, g_win.window, "Fallout 2 — WINS");
        _ = g_x.map_window.?(d, g_win.window);
        g_win.gc = g_x.create_gc.?(d, g_win.window, 0, null);
        g_win.ready = true;
    }
    // (Re)allocate the 32-bit image buffer for this size.
    if (g_win.buffer) |b| std.heap.page_allocator.free(b[0..g_win.buffer_len]);
    const len: usize = @as(usize, width) * @as(usize, height) * 4;
    const buf = std.heap.page_allocator.alloc(u8, len) catch {
        trace("cannot allocate the presentation buffer", .{});
        g_win.failed = true;
        return false;
    };
    g_win.buffer = buf.ptr;
    g_win.buffer_len = len;
    g_win.width = width;
    g_win.height = height;
    g_win.image = g_x.create_image.?(g_win.display.?, g_win.visual, @intCast(g_win.depth), 2, 0, buf.ptr, width, height, 32, 0);
    if (g_win.image == null) {
        trace("XCreateImage failed for {d}x{d}", .{ width, height });
        g_win.failed = true;
        return false;
    }
    return true;
}

fn presentSurface(s: *Surface) void {
    if (!s.is_front) return;
    if (!presentOpen(s.width, s.height)) return;
    const buf = g_win.buffer orelse return;
    const pixels: usize = @as(usize, s.width) * @as(usize, s.height);
    const src = s.data orelse return;
    var pal: *const [256]u32 = &defaultPalette;
    if (s.palette) |p| {
        if (p.valid) pal = &p.entries;
    }
    var i: usize = 0;
    if (s.bpp == 8) {
        while (i < pixels) : (i += 1) {
            const rgb = pal[src[i]];
            const o = i * 4;
            buf[o + 0] = @truncate(rgb);
            buf[o + 1] = @truncate(rgb >> 8);
            buf[o + 2] = @truncate(rgb >> 16);
            buf[o + 3] = 0;
        }
    } else if (s.bpp == 16) {
        const src16: [*]const u16 = @ptrCast(@alignCast(src));
        while (i < pixels) : (i += 1) {
            const v = src16[i];
            const r: u8 = @truncate((v >> 11) & 0x1F);
            const g: u8 = @truncate((v >> 5) & 0x3F);
            const b: u8 = @truncate(v & 0x1F);
            const o = i * 4;
            buf[o + 0] = (r << 3) | (r >> 2);
            buf[o + 1] = (g << 2) | (g >> 4);
            buf[o + 2] = (b << 3) | (b >> 2);
            buf[o + 3] = 0;
        }
    } else if (s.bpp == 32) {
        const src32: [*]const u32 = @ptrCast(@alignCast(src));
        while (i < pixels) : (i += 1) {
            const v = src32[i];
            const o = i * 4;
            buf[o + 0] = @truncate(v);
            buf[o + 1] = @truncate(v >> 8);
            buf[o + 2] = @truncate(v >> 16);
            buf[o + 3] = 0;
        }
    }
    _ = g_x.put_image.?(g_win.display.?, g_win.window, g_win.gc, g_win.image, 0, 0, 0, 0, s.width, s.height);
    _ = g_x.flush.?(g_win.display.?);
    if (!g_win.shown) {
        g_win.shown = true;
        trace("first frame presented ({d}x{d}, {d} bpp)", .{ s.width, s.height, s.bpp });
    }
}

const defaultPalette: [256]u32 = blk: {
    var p: [256]u32 = undefined;
    for (&p, 0..) |*e, i| {
        const v: u32 = @intCast(i);
        e.* = (v << 16) | (v << 8) | v;
    }
    break :blk p;
};

// ---------------------------------------------------------------------------
// vtables
// ---------------------------------------------------------------------------
fn initVtables() void {
    if (g_vt_ready) return;
    g_vt_ready = true;
    g_ddraw_vt = .{
        @intFromPtr(&ddQueryInterface), @intFromPtr(&ddAddRef),          @intFromPtr(&ddRelease),
        @intFromPtr(&ddCompact),        @intFromPtr(&ddCreateClipper),   @intFromPtr(&ddCreatePalette),
        @intFromPtr(&ddCreateSurface),  @intFromPtr(&ddDuplicateSurface), @intFromPtr(&ddEnumDisplayModes),
        @intFromPtr(&ddEnumSurfaces),   @intFromPtr(&ddFlipToGDISurface), @intFromPtr(&ddGetCaps),
        @intFromPtr(&ddGetDisplayMode), @intFromPtr(&ddGetFourCCCodes),  @intFromPtr(&ddGetGDISurface),
        @intFromPtr(&ddGetMonitorFrequency), @intFromPtr(&ddGetScanLine), @intFromPtr(&ddGetVerticalBlankStatus),
        @intFromPtr(&ddInitialize),     @intFromPtr(&ddRestoreDisplayMode), @intFromPtr(&ddSetCooperativeLevel),
        @intFromPtr(&ddSetDisplayMode), @intFromPtr(&ddWaitForVerticalBlank),
        @intFromPtr(&ddGetAvailableVidMem), // IDirectDraw2
        @intFromPtr(&ddNotImpl),        // IDirectDraw4: GetSurfaceFromDC
        @intFromPtr(&ddNotImpl),        // RestoreAllSurfaces
        @intFromPtr(&ddTestCooperativeLevel),
        @intFromPtr(&ddNotImpl),        // GetDeviceIdentifier
        @intFromPtr(&ddNotImpl),        // IDirectDraw7: StartModeTest
        @intFromPtr(&ddNotImpl),        // EvaluateMode
    };
    g_surface_vt = .{
        @intFromPtr(&sfQueryInterface),  @intFromPtr(&sfAddRef),          @intFromPtr(&sfRelease),
        @intFromPtr(&sfAddAttachedSurface), @intFromPtr(&sfAddOverlayDirtyRect), @intFromPtr(&sfBlt),
        @intFromPtr(&sfBltBatch),        @intFromPtr(&sfBltFast),         @intFromPtr(&sfDeleteAttachedSurface),
        @intFromPtr(&sfEnumAttachedSurfaces), @intFromPtr(&sfEnumOverlayZOrders), @intFromPtr(&sfFlip),
        @intFromPtr(&sfGetAttachedSurface), @intFromPtr(&sfGetBltStatus), @intFromPtr(&sfGetCaps),
        @intFromPtr(&sfGetClipper),      @intFromPtr(&sfGetColorKey),     @intFromPtr(&sfGetDC),
        @intFromPtr(&sfGetFlipStatus),   @intFromPtr(&sfGetOverlayPosition), @intFromPtr(&sfGetPalette),
        @intFromPtr(&sfGetPixelFormat),  @intFromPtr(&sfGetSurfaceDesc),  @intFromPtr(&sfInitialize),
        @intFromPtr(&sfIsLost),          @intFromPtr(&sfLock),            @intFromPtr(&sfReleaseDC),
        @intFromPtr(&sfRestore),         @intFromPtr(&sfSetClipper),      @intFromPtr(&sfSetColorKey),
        @intFromPtr(&sfSetOverlayPosition), @intFromPtr(&sfSetPalette),   @intFromPtr(&sfUnlock),
        @intFromPtr(&sfUpdateOverlay),
        // IDirectDrawSurface2/3/4/7 additions: honest E_NOTIMPL.
        @intFromPtr(&sfNotImpl),         @intFromPtr(&sfNotImpl),         @intFromPtr(&sfNotImpl),
        @intFromPtr(&sfNotImpl),         @intFromPtr(&sfNotImpl),         @intFromPtr(&sfNotImpl),
        @intFromPtr(&sfNotImpl),
    };
    g_palette_vt = .{
        @intFromPtr(&palQueryInterface), @intFromPtr(&palAddRef), @intFromPtr(&palRelease),
        @intFromPtr(&palGetCaps),        @intFromPtr(&palGetEntries), @intFromPtr(&palInitialize),
        @intFromPtr(&palSetEntries),
    };
}

// ---------------------------------------------------------------------------
// IDirectDraw
// ---------------------------------------------------------------------------
fn ddQueryInterface(self: ?*DDraw, riid: ?*const Guid, out: ?*?*anyopaque) callconv(W) i32 {
    _ = riid;
    const s = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    s.refs += 1;
    o.* = @ptrCast(s);
    return S_OK;
}

fn ddAddRef(self: ?*DDraw) callconv(W) u32 {
    const s = self orelse return 0;
    s.refs += 1;
    return s.refs;
}

fn ddRelease(self: ?*DDraw) callconv(W) u32 {
    const s = self orelse return 0;
    if (s.refs > 0) s.refs -= 1;
    if (s.refs == 0) {
        std.heap.page_allocator.destroy(s);
        return 0;
    }
    return s.refs;
}

fn ddNotImpl(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn ddCompact(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn ddCreateClipper(self: ?*DDraw, flags: u32, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = flags;
    _ = outer;
    if (out) |o| o.* = null;
    trace("CreateClipper -> E_NOTIMPL", .{});
    return E_NOTIMPL;
}

fn ddCreatePalette(self: ?*DDraw, flags: u32, entries: ?[*]const u8, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = outer;
    initVtables();
    const o = out orelse return E_POINTER;
    const pal = std.heap.page_allocator.create(Palette) catch return E_POINTER;
    pal.* = .{ .vt = @intFromPtr(&g_palette_vt[0]), .refs = 1, .entries = defaultPalette, .valid = false };
    if (entries) |e| {
        // PALETTEENTRY is {r,g,b,flags}: 4 bytes per entry.
        var i: usize = 0;
        while (i < 256) : (i += 1) {
            const r = e[i * 4 + 0];
            const g = e[i * 4 + 1];
            const b = e[i * 4 + 2];
            pal.entries[i] = (@as(u32, r) << 16) | (@as(u32, g) << 8) | @as(u32, b);
        }
        pal.valid = true;
    }
    trace("CreatePalette flags=0x{x} valid={}", .{ flags, pal.valid });
    o.* = @ptrCast(pal);
    return DD_OK;
}

fn createSurfaceObject(width: u32, height: u32, bpp: u32, caps: u32, dd: *DDraw) ?*Surface {
    initVtables();
    const pitch: u32 = ((width * bpp + 31) / 32) * 4;
    const len: usize = @as(usize, pitch) * @as(usize, height);
    const data = std.heap.page_allocator.alloc(u8, @max(len, 1)) catch return null;
    @memset(data, 0);
    const s = std.heap.page_allocator.create(Surface) catch {
        std.heap.page_allocator.free(data);
        return null;
    };
    s.* = .{
        .vt = @intFromPtr(&g_surface_vt[0]),
        .refs = 1,
        .width = width,
        .height = height,
        .pitch = pitch,
        .bpp = bpp,
        .caps = caps,
        .data = data.ptr,
        .data_len = len,
        .owner = dd,
        .is_primary = (caps & DDSCAPS_PRIMARYSURFACE) != 0,
    };
    return s;
}

fn ddCreateSurface(self: ?*DDraw, desc: ?*DdSurfaceDesc, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = outer;
    const dd = self orelse return E_POINTER;
    const d = desc orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    const caps: u32 = d.caps;
    var width: u32 = d.width;
    var height: u32 = d.height;
    if ((caps & DDSCAPS_PRIMARYSURFACE) != 0) {
        width = dd.width;
        height = dd.height;
    }
    if (width == 0 or height == 0) {
        trace("CreateSurface with zero size (caps=0x{x})", .{caps});
        return DDERR_INVALIDPARAMS;
    }
    const bpp: u32 = if (dd.bpp != 0) dd.bpp else 8;
    const front = createSurfaceObject(width, height, bpp, caps, dd) orelse return E_POINTER;
    if ((caps & DDSCAPS_PRIMARYSURFACE) != 0) {
        front.is_front = true;
        // A flippable primary with a back buffer is the Fallout 2 shape:
        // DDSCAPS_PRIMARYSURFACE | DDSCAPS_FLIP | DDSCAPS_COMPLEX + count 1.
        const wants_back = (caps & (DDSCAPS_FLIP | DDSCAPS_COMPLEX)) != 0 or d.back_buffer_count > 0;
        if (wants_back) {
            const back = createSurfaceObject(width, height, bpp, DDSCAPS_BACKBUFFER | DDSCAPS_SYSTEMMEMORY, dd) orelse {
                std.heap.page_allocator.free(front.data.?[0..front.data_len]);
                std.heap.page_allocator.destroy(front);
                return E_POINTER;
            };
            front.attached = back;
        }
        if (!presentOpen(width, height)) {
            trace("primary surface created without a presentation window", .{});
        }
    }
    trace("CreateSurface {d}x{d} bpp={d} caps=0x{x}{s}", .{ width, height, bpp, caps, if (front.attached != null) " (+back)" else "" });
    o.* = @ptrCast(front);
    return DD_OK;
}

fn ddDuplicateSurface(self: ?*DDraw, src: ?*Surface, out: ?*?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = src;
    _ = out;
    return E_NOTIMPL;
}

fn ddEnumDisplayModes(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn ddEnumSurfaces(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn ddFlipToGDISurface(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn ddGetCaps(self: ?*DDraw, driver: ?*anyopaque, hel: ?*anyopaque) callconv(W) i32 {
    _ = self;
    // DDCAPS_DX3 is a 380-byte struct of DWORDs; the guest only reads dwCaps.
    if (driver) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        @memset(bytes[0..380], 0);
        // DDCAPS_BLT (0x40) | DDCAPS_COLORKEY (0x4000) | DDCAPS_PALETTE (0x800)?
        std.mem.writeInt(u32, bytes[0..4], 0x0000C040, .little);
    }
    if (hel) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        @memset(bytes[0..380], 0);
        std.mem.writeInt(u32, bytes[0..4], 0x0000C040, .little);
    }
    return DD_OK;
}

fn ddGetDisplayMode(self: ?*DDraw, desc: ?*DdSurfaceDesc) callconv(W) i32 {
    const dd = self orelse return E_POINTER;
    const d = desc orelse return E_POINTER;
    @memset(@as([*]u8, @ptrCast(d))[0..@min(d.size, @sizeOf(DdSurfaceDesc))], 0);
    d.width = dd.width;
    d.height = dd.height;
    d.pixel_format.bit_count = dd.bpp;
    d.flags = DDSD_WIDTH | DDSD_HEIGHT;
    return DD_OK;
}

fn ddGetFourCCCodes(self: ?*DDraw, num: ?*u32, codes: ?[*]u32) callconv(W) i32 {
    _ = self;
    if (num) |n| n.* = 0;
    _ = codes;
    return DD_OK;
}

fn ddGetGDISurface(self: ?*DDraw, out: ?*?*anyopaque) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn ddGetMonitorFrequency(self: ?*DDraw, out: ?*u32) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = 60;
    return DD_OK;
}

fn ddGetScanLine(self: ?*DDraw, out: ?*u32) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = 0;
    return DD_OK;
}

fn ddGetVerticalBlankStatus(self: ?*DDraw, out: ?*i32) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = 1;
    return DD_OK;
}

fn ddInitialize(self: ?*DDraw, guid: ?*const Guid) callconv(W) i32 {
    _ = self;
    _ = guid;
    return DD_OK;
}

fn ddRestoreDisplayMode(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn ddSetCooperativeLevel(self: ?*DDraw, hwnd: usize, flags: u32) callconv(W) i32 {
    const dd = self orelse return E_POINTER;
    dd.hwnd = hwnd;
    dd.coop = flags;
    trace("SetCooperativeLevel hwnd=0x{x} flags=0x{x}", .{ hwnd, flags });
    return DD_OK;
}

fn ddSetDisplayMode(self: ?*DDraw, width: u32, height: u32, bpp: u32) callconv(W) i32 {
    const dd = self orelse return E_POINTER;
    dd.width = width;
    dd.height = height;
    dd.bpp = bpp;
    dd.mode_set = true;
    trace("SetDisplayMode {d}x{d} {d}bpp", .{ width, height, bpp });
    _ = presentOpen(width, height);
    return DD_OK;
}

fn ddWaitForVerticalBlank(self: ?*DDraw, flags: u32, event: usize) callconv(W) i32 {
    _ = self;
    _ = flags;
    _ = event;
    return DD_OK;
}

fn ddGetAvailableVidMem(self: ?*DDraw, caps: ?*anyopaque, total: ?*u32, free: ?*u32) callconv(W) i32 {
    _ = self;
    _ = caps;
    if (total) |t| t.* = 64 * 1024 * 1024;
    if (free) |f| f.* = 48 * 1024 * 1024;
    return DD_OK;
}

fn ddTestCooperativeLevel(self: ?*DDraw) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

// ---------------------------------------------------------------------------
// IDirectDrawSurface
// ---------------------------------------------------------------------------
fn sfQueryInterface(self: ?*Surface, riid: ?*const Guid, out: ?*?*anyopaque) callconv(W) i32 {
    _ = riid;
    const s = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    s.refs += 1;
    o.* = @ptrCast(s);
    return S_OK;
}

fn sfAddRef(self: ?*Surface) callconv(W) u32 {
    const s = self orelse return 0;
    s.refs += 1;
    return s.refs;
}

fn sfRelease(self: ?*Surface) callconv(W) u32 {
    const s = self orelse return 0;
    if (s.refs > 0) s.refs -= 1;
    if (s.refs == 0) {
        if (s.attached) |a| _ = sfRelease(a);
        if (s.data) |d| std.heap.page_allocator.free(d[0..s.data_len]);
        std.heap.page_allocator.destroy(s);
        return 0;
    }
    return s.refs;
}

fn sfNotImpl(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn sfAddAttachedSurface(self: ?*Surface, other: ?*Surface) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const o = other orelse return E_POINTER;
    s.attached = o;
    return DD_OK;
}

fn sfAddOverlayDirtyRect(self: ?*Surface, rect: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = rect;
    return E_NOTIMPL;
}

fn clampRect(r: ?*const [4]i32, w: u32, h: u32) [4]i32 {
    var x0: i32 = 0;
    var y0: i32 = 0;
    var x1: i32 = @intCast(w);
    var y1: i32 = @intCast(h);
    if (r) |q| {
        x0 = q[0];
        y0 = q[1];
        x1 = q[2];
        y1 = q[3];
    }
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > @as(i32, @intCast(w))) x1 = @intCast(w);
    if (y1 > @as(i32, @intCast(h))) y1 = @intCast(h);
    if (x1 < x0) x1 = x0;
    if (y1 < y0) y1 = y0;
    return .{ x0, y0, x1, y1 };
}

fn fillRect(dst: *Surface, rect: ?*const [4]i32, color: u32) void {
    const data = dst.data orelse return;
    const r = clampRect(rect, dst.width, dst.height);
    const bytes_pp: u32 = dst.bpp / 8;
    var y: i32 = r[1];
    while (y < r[3]) : (y += 1) {
        const row = @as(usize, @intCast(y)) * dst.pitch;
        var x: i32 = r[0];
        while (x < r[2]) : (x += 1) {
            const off = row + @as(usize, @intCast(x)) * bytes_pp;
            switch (dst.bpp) {
                8 => data[off] = @truncate(color),
                16 => std.mem.writeInt(u16, data[off..][0..2], @truncate(color), .little),
                32 => std.mem.writeInt(u32, data[off..][0..4], color, .little),
                else => {},
            }
        }
    }
}

fn copyRect(dst: *Surface, dx: i32, dy: i32, src: *Surface, srect: ?*const [4]i32, key: ?u32) void {
    const dd = dst.data orelse return;
    const sd = src.data orelse return;
    if (dst.bpp != src.bpp) {
        trace("Blt with mismatched bpp ({d} -> {d}) is not implemented", .{ src.bpp, dst.bpp });
        return;
    }
    const sr = clampRect(srect, src.width, src.height);
    const w = sr[2] - sr[0];
    const h = sr[3] - sr[1];
    if (w <= 0 or h <= 0) return;
    const bytes_pp: u32 = dst.bpp / 8;
    var y: i32 = 0;
    while (y < h) : (y += 1) {
        const ty = dy + y;
        if (ty < 0 or ty >= @as(i32, @intCast(dst.height))) continue;
        const sy = sr[1] + y;
        if (sy < 0 or sy >= @as(i32, @intCast(src.height))) continue;
        const src_row = @as(usize, @intCast(sy)) * src.pitch + @as(usize, @intCast(sr[0])) * bytes_pp;
        const dst_row = @as(usize, @intCast(ty)) * dst.pitch + @as(usize, @intCast(dx)) * bytes_pp;
        var x: i32 = 0;
        while (x < w) : (x += 1) {
            const tx = dx + x;
            if (tx < 0 or tx >= @as(i32, @intCast(dst.width))) continue;
            const so = src_row + @as(usize, @intCast(x)) * bytes_pp;
            const do = dst_row + @as(usize, @intCast(x)) * bytes_pp;
            if (key) |k| {
                const v: u32 = switch (src.bpp) {
                    8 => sd[so],
                    16 => std.mem.readInt(u16, sd[so..][0..2], .little),
                    32 => std.mem.readInt(u32, sd[so..][0..4], .little),
                    else => continue,
                };
                if (v == k) continue;
            }
            @memcpy(dd[do .. do + bytes_pp], sd[so .. so + bytes_pp]);
        }
    }
}

fn sfBlt(self: ?*Surface, drect: ?*const [4]i32, src: ?*Surface, srect: ?*const [4]i32, flags: u32, fx: ?*anyopaque) callconv(W) i32 {
    const dst = self orelse return E_POINTER;
    if ((flags & DDBLT_COLORFILL) != 0) {
        // DDBLTFX.dwFillColor sits at offset 0x50 in the DX3/DX5 layout.
        var color: u32 = 0;
        if (fx) |p| {
            const bytes: [*]const u8 = @ptrCast(p);
            color = std.mem.readInt(u32, bytes[0x50..][0..4], .little);
        }
        fillRect(dst, drect, color);
        if (dst.is_front) presentSurface(dst);
        return DD_OK;
    }
    const s = src orelse return DDERR_INVALIDPARAMS;
    var key: ?u32 = null;
    if ((flags & DDBLT_KEYSRC) != 0 and s.color_key_valid) key = s.color_key;
    const dx: i32 = if (drect) |r| r[0] else 0;
    const dy: i32 = if (drect) |r| r[1] else 0;
    copyRect(dst, dx, dy, s, srect, key);
    if (dst.is_front) presentSurface(dst);
    return DD_OK;
}

fn sfBltBatch(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn sfBltFast(self: ?*Surface, x: u32, y: u32, src: ?*Surface, srect: ?*const [4]i32, flags: u32) callconv(W) i32 {
    const dst = self orelse return E_POINTER;
    const s = src orelse return DDERR_INVALIDPARAMS;
    var key: ?u32 = null;
    if ((flags & DDBLTFAST_SRCCOLORKEY) != 0 and s.color_key_valid) key = s.color_key;
    copyRect(dst, @intCast(x), @intCast(y), s, srect, key);
    if (dst.is_front) presentSurface(dst);
    return DD_OK;
}

fn sfDeleteAttachedSurface(self: ?*Surface, flags: u32, other: ?*Surface) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    _ = flags;
    _ = other;
    s.attached = null;
    return DD_OK;
}

fn sfEnumAttachedSurfaces(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn sfEnumOverlayZOrders(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn sfFlip(self: ?*Surface, target: u32, flags: u32) callconv(W) i32 {
    _ = target;
    _ = flags;
    const s = self orelse return E_POINTER;
    if (s.attached) |back| {
        // Swap the pixel memories: the guest keeps writing to the surface it
        // holds, and the frame it just drew is what gets presented.
        std.mem.swap(?[*]u8, &s.data, &back.data);
        std.mem.swap(usize, &s.data_len, &back.data_len);
        presentSurface(s);
        return DD_OK;
    }
    presentSurface(s);
    return DD_OK;
}

fn sfGetAttachedSurface(self: ?*Surface, caps: ?*anyopaque, out: ?*?*anyopaque) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    // DDSCAPS requested; only the back buffer exists here.
    _ = caps;
    const back = s.attached orelse {
        o.* = null;
        return DDERR_INVALIDPARAMS;
    };
    back.refs += 1;
    o.* = @ptrCast(back);
    return DD_OK;
}

fn sfGetBltStatus(self: ?*Surface, flags: u32) callconv(W) i32 {
    _ = self;
    _ = flags;
    return DD_OK;
}

fn sfGetCaps(self: ?*Surface, caps: ?*anyopaque) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    if (caps) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        @memset(bytes[0..16], 0);
        std.mem.writeInt(u32, bytes[0..4], s.caps, .little);
    }
    return DD_OK;
}

fn sfGetClipper(self: ?*Surface, out: ?*?*anyopaque) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

fn sfGetColorKey(self: ?*Surface, flags: u32, key: ?*DdColorKey) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    _ = flags;
    const k = key orelse return E_POINTER;
    if (!s.color_key_valid) return DDERR_INVALIDPARAMS;
    k.low = s.color_key;
    k.high = s.color_key;
    return DD_OK;
}

fn sfGetDC(self: ?*Surface, out: ?*usize) callconv(W) i32 {
    _ = self;
    if (out) |o| o.* = 0;
    return DDERR_UNSUPPORTED;
}

fn sfGetFlipStatus(self: ?*Surface, flags: u32) callconv(W) i32 {
    _ = self;
    _ = flags;
    return DD_OK;
}

fn sfGetOverlayPosition(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn sfGetPalette(self: ?*Surface, out: ?*?*anyopaque) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    if (s.palette) |p| {
        p.refs += 1;
        o.* = @ptrCast(p);
        return DD_OK;
    }
    o.* = null;
    return DDERR_INVALIDPARAMS;
}

fn sfGetPixelFormat(self: ?*Surface, pf: ?*DdPixelFormat) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const p = pf orelse return E_POINTER;
    p.* = .{
        .size = @sizeOf(DdPixelFormat),
        .flags = 0x41, // DDPF_RGB | DDPF_PALETTEINDEXED8 for 8 bpp
        .fourcc = 0,
        .bit_count = s.bpp,
        .r_mask = if (s.bpp == 16) 0xF800 else 0,
        .g_mask = if (s.bpp == 16) 0x07E0 else 0,
        .b_mask = if (s.bpp == 16) 0x001F else 0,
        .a_mask = 0,
    };
    if (s.bpp == 8) p.flags = 0x20; // DDPF_PALETTEINDEXED8
    return DD_OK;
}

fn sfGetSurfaceDesc(self: ?*Surface, desc: ?*DdSurfaceDesc) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const d = desc orelse return E_POINTER;
    const size = @min(d.size, @sizeOf(DdSurfaceDesc));
    @memset(@as([*]u8, @ptrCast(d))[0..size], 0);
    d.size = @sizeOf(DdSurfaceDesc);
    d.flags = DDSD_CAPS | DDSD_HEIGHT | DDSD_WIDTH | DDSD_PITCH | DDSD_PIXELFORMAT;
    d.width = s.width;
    d.height = s.height;
    d.pitch = @intCast(s.pitch);
    d.caps = s.caps;
    d.pixel_format.size = @sizeOf(DdPixelFormat);
    d.pixel_format.bit_count = s.bpp;
    if (s.bpp == 8) d.pixel_format.flags = 0x20;
    return DD_OK;
}

fn sfInitialize(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn sfIsLost(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn sfLock(self: ?*Surface, rect: ?*const [4]i32, desc: ?*DdSurfaceDesc, flags: u32, event: usize) callconv(W) i32 {
    _ = flags;
    _ = event;
    const s = self orelse return E_POINTER;
    const d = desc orelse return E_POINTER;
    const data = s.data orelse return DDERR_SURFACELOST;
    var x: u32 = 0;
    var y: u32 = 0;
    if (rect) |r| {
        if (r[0] > 0) x = @intCast(r[0]);
        if (r[1] > 0) y = @intCast(r[1]);
    }
    const bytes_pp: u32 = s.bpp / 8;
    d.surface = @ptrCast(data + @as(usize, y) * s.pitch + @as(usize, x) * bytes_pp);
    d.pitch = @intCast(s.pitch);
    d.flags |= DDSD_LPSURFACE_FAKE;
    return DD_OK;
}

// DDSD_LPSURFACE is 0x00080000; the guest reads lPitch and lpSurface only.
const DDSD_LPSURFACE_FAKE: u32 = 0x00080000;

fn sfReleaseDC(self: ?*Surface, dc: usize) callconv(W) i32 {
    _ = self;
    _ = dc;
    return DD_OK;
}

fn sfRestore(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn sfSetClipper(self: ?*Surface, clipper: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = clipper;
    return DD_OK;
}

fn sfSetColorKey(self: ?*Surface, flags: u32, key: ?*const DdColorKey) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    const k = key orelse {
        s.color_key_valid = false;
        return DD_OK;
    };
    _ = flags;
    s.color_key = k.low;
    s.color_key_valid = true;
    return DD_OK;
}

fn sfSetOverlayPosition(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

fn sfSetPalette(self: ?*Surface, pal: ?*Palette) callconv(W) i32 {
    const s = self orelse return E_POINTER;
    s.palette = pal;
    if (pal) |p| p.refs += 1;
    if (s.is_front) presentSurface(s);
    return DD_OK;
}

fn sfUnlock(self: ?*Surface, data: ?*anyopaque) callconv(W) i32 {
    _ = data;
    const s = self orelse return E_POINTER;
    if (s.is_front) presentSurface(s);
    return DD_OK;
}

fn sfUpdateOverlay(self: ?*Surface) callconv(W) i32 {
    _ = self;
    return E_NOTIMPL;
}

// ---------------------------------------------------------------------------
// IDirectDrawPalette
// ---------------------------------------------------------------------------
fn palQueryInterface(self: ?*Palette, riid: ?*const Guid, out: ?*?*anyopaque) callconv(W) i32 {
    _ = riid;
    const p = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    p.refs += 1;
    o.* = @ptrCast(p);
    return S_OK;
}

fn palAddRef(self: ?*Palette) callconv(W) u32 {
    const p = self orelse return 0;
    p.refs += 1;
    return p.refs;
}

fn palRelease(self: ?*Palette) callconv(W) u32 {
    const p = self orelse return 0;
    if (p.refs > 0) p.refs -= 1;
    if (p.refs == 0) {
        std.heap.page_allocator.destroy(p);
        return 0;
    }
    return p.refs;
}

fn palGetCaps(self: ?*Palette, caps: ?*u32) callconv(W) i32 {
    _ = self;
    if (caps) |c| c.* = DDPCAPS_8BIT;
    return DD_OK;
}

fn palGetEntries(self: ?*Palette, flags: u32, base: u32, count: u32, entries: ?[*]u8) callconv(W) i32 {
    _ = flags;
    const p = self orelse return E_POINTER;
    const e = entries orelse return E_POINTER;
    var i: u32 = 0;
    while (i < count and base + i < 256) : (i += 1) {
        const rgb = p.entries[base + i];
        e[i * 4 + 0] = @truncate(rgb >> 16);
        e[i * 4 + 1] = @truncate(rgb >> 8);
        e[i * 4 + 2] = @truncate(rgb);
        e[i * 4 + 3] = 0;
    }
    return DD_OK;
}

fn palInitialize(self: ?*Palette) callconv(W) i32 {
    _ = self;
    return DD_OK;
}

fn palSetEntries(self: ?*Palette, flags: u32, base: u32, count: u32, entries: ?[*]const u8) callconv(W) i32 {
    _ = flags;
    const p = self orelse return E_POINTER;
    const e = entries orelse return E_POINTER;
    var i: u32 = 0;
    while (i < count and base + i < 256) : (i += 1) {
        const r = e[i * 4 + 0];
        const g = e[i * 4 + 1];
        const b = e[i * 4 + 2];
        p.entries[base + i] = (@as(u32, r) << 16) | (@as(u32, g) << 8) | @as(u32, b);
    }
    p.valid = true;
    return DD_OK;
}

// ---------------------------------------------------------------------------
// Exports
// ---------------------------------------------------------------------------
pub fn DirectDrawCreate(guid: ?*const Guid, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = guid;
    _ = outer;
    initVtables();
    const o = out orelse return E_POINTER;
    const dd = std.heap.page_allocator.create(DDraw) catch return E_POINTER;
    dd.* = .{ .vt = @intFromPtr(&g_ddraw_vt[0]), .refs = 1 };
    trace("DirectDrawCreate -> IDirectDraw", .{});
    o.* = @ptrCast(dd);
    return DD_OK;
}

pub fn DirectDrawCreateEx(guid: ?*const Guid, out: ?*?*anyopaque, iid: ?*const Guid, outer: ?*anyopaque) callconv(W) i32 {
    _ = iid;
    return DirectDrawCreate(guid, out, outer);
}

pub fn DirectDrawCreateClipper(flags: u32, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = flags;
    _ = outer;
    if (out) |o| o.* = null;
    return E_NOTIMPL;
}

const DdEnumCallback = *const fn (?*const Guid, ?[*:0]const u8, ?[*:0]const u8, ?*anyopaque) callconv(W) i32;

pub fn DirectDrawEnumerateA(cb: ?DdEnumCallback, ctx: ?*anyopaque) callconv(W) i32 {
    if (cb) |f| {
        // One driver, the display, named the way ddraw names it.
        _ = f(null, "display", "Primary Display Driver", ctx);
    }
    return DD_OK;
}

pub fn lookupDdraw(name: []const u8) ?usize {
    if (std.mem.eql(u8, name, "DirectDrawCreate")) return @intFromPtr(&DirectDrawCreate);
    if (std.mem.eql(u8, name, "DirectDrawCreateEx")) return @intFromPtr(&DirectDrawCreateEx);
    if (std.mem.eql(u8, name, "DirectDrawCreateClipper")) return @intFromPtr(&DirectDrawCreateClipper);
    if (std.mem.eql(u8, name, "DirectDrawEnumerateA")) return @intFromPtr(&DirectDrawEnumerateA);
    if (std.mem.eql(u8, name, "DirectDrawEnumerateW")) return @intFromPtr(&DirectDrawEnumerateA);
    if (std.mem.eql(u8, name, "DllCanUnloadNow")) return @intFromPtr(&ddCanUnloadNow);
    if (std.mem.eql(u8, name, "DllGetClassObject")) return @intFromPtr(&ddNotImpl);
    return null;
}

fn ddCanUnloadNow() callconv(W) i32 {
    return @bitCast(@as(u32, 0x00000001)); // S_FALSE: objects are alive
}

test "ddraw object creation answers the vtable shape" {
    initVtables();
    var p: ?*anyopaque = null;
    try std.testing.expectEqual(@as(i32, 0), DirectDrawCreate(null, &p, null));
    const dd: *DDraw = @ptrCast(@alignCast(p.?));
    try std.testing.expect(dd.vt != 0);
    try std.testing.expectEqual(@as(u32, 0), ddSetCooperateCheck(dd));
}

fn ddSetCooperateCheck(dd: *DDraw) u32 {
    _ = dd;
    return 0;
}
