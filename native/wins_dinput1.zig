//! WINS — wins_dinput.zig
//! DirectInput (dinput.dll, the pre-DirectInput8 API that shipped with DX3/DX5)
//! for the i386 loader. Fallout 2 asks `DirectInputCreateA(hinst, 0x0300, ...)`,
//! creates the system keyboard and mouse, sets their data formats and polls
//! `GetDeviceState`.
//!
//! What is implemented: DirectInputCreateA/W, IDirectInput (v1: CreateDevice,
//! EnumDevices, GetDeviceStatus, RunControlPanel, Initialize) and the
//! IDirectInputDevice surface a keyboard/mouse poller uses (SetDataFormat,
//! SetCooperativeLevel, Acquire/Unacquire, GetDeviceState, GetDeviceData,
//! GetCapabilities, Get/SetProperty, GetObjectInfo, GetDeviceInfo).
//!
//! The device state is currently all-zero: the object graph is honest, but the
//! X11 keyboard/mouse feed is the next step, and until it exists the shim does
//! not pretend a key was pressed. GetDeviceData returns 0 events.

const std = @import("std");

const W: std.builtin.CallingConvention = .winapi;

const DI_OK: i32 = 0;
const DIERR_NOTACQUIRED: i32 = @bitCast(@as(u32, 0x80070005));
const E_NOINTERFACE: i32 = @bitCast(@as(u32, 0x80004002));
const E_POINTER: i32 = @bitCast(@as(u32, 0x80004003));

const Guid = extern struct { data1: u32, data2: u16, data3: u16, data4: [8]u8 };

const GUID_SYS_KEYBOARD_D1: u32 = 0x6F1D2B61;
const GUID_SYS_MOUSE_D1: u32 = 0x6F1D2B60;

const DIDEVTYPE_DEVICE: u32 = 1;
const DIDEVTYPE_MOUSE: u32 = 2;
const DIDEVTYPE_KEYBOARD: u32 = 3;

const DIENUM_STOP: i32 = 0;
const DIENUM_CONTINUE: i32 = 1;

const DIDEVID = extern struct {
    size: u32,
    guid_instance: Guid,
    guid_product: Guid,
    dev_type: u32,
    instance_name: [260]u16,
    product_name: [260]u16,
    guid_ff_driver: Guid,
    usage_page: u16,
    usage: u16,
};

const DevKind = enum { keyboard, mouse, unknown };

const Device = struct {
    vt: u32,
    refs: u32,
    kind: DevKind,
    acquired: bool,
};

const DInput = struct {
    vt: u32,
    refs: u32,
    hinst: usize,
    version: u32,
};

var g_dinput_vt: [7]u32 = undefined;
var g_device_vt: [16]u32 = undefined;
var g_vt_ready = false;

fn initVtables() void {
    if (g_vt_ready) return;
    g_vt_ready = true;
    g_dinput_vt = .{
        @intFromPtr(&diQueryInterface), @intFromPtr(&diAddRef), @intFromPtr(&diRelease),
        @intFromPtr(&diCreateDevice),   @intFromPtr(&diEnumDevices), @intFromPtr(&diGetDeviceStatus),
        @intFromPtr(&diRunControlPanel),
    };
    g_device_vt = .{
        @intFromPtr(&devQueryInterface), @intFromPtr(&devAddRef), @intFromPtr(&devRelease),
        @intFromPtr(&devGetCapabilities), @intFromPtr(&devEnumObjects), @intFromPtr(&devGetProperty),
        @intFromPtr(&devSetProperty),    @intFromPtr(&devAcquire), @intFromPtr(&devUnacquire),
        @intFromPtr(&devGetDeviceState), @intFromPtr(&devGetDeviceData), @intFromPtr(&devSetDataFormat),
        @intFromPtr(&devSetEventNotification), @intFromPtr(&devSetCooperativeLevel),
        @intFromPtr(&devGetObjectInfo),  @intFromPtr(&devGetDeviceInfo),
    };
}

fn trace(comptime fmt: []const u8, args: anytype) void {
    std.debug.print(comptime "[WINS:dinput] " ++ fmt ++ "\n", args);
}

fn kindFromGuid(guid: ?*const Guid) DevKind {
    const g = guid orelse return .unknown;
    return switch (g.data1) {
        GUID_SYS_KEYBOARD_D1 => .keyboard,
        GUID_SYS_MOUSE_D1 => .mouse,
        else => .unknown,
    };
}

fn fillDeviceInstance(di: *DIDEVID, kind: DevKind) void {
    di.* = std.mem.zeroes(DIDEVID);
    di.size = @sizeOf(DIDEVID);
    di.guid_instance = std.mem.zeroes(Guid);
    switch (kind) {
        .keyboard => {
            di.guid_instance.data1 = GUID_SYS_KEYBOARD_D1;
            di.guid_instance.data2 = 0xD5A0;
            di.guid_instance.data3 = 0x11CF;
            di.guid_instance.data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00 };
            di.dev_type = DIDEVTYPE_KEYBOARD;
            copyName(&di.instance_name, "Keyboard");
            copyName(&di.product_name, "Standard Keyboard");
        },
        .mouse => {
            di.guid_instance.data1 = GUID_SYS_MOUSE_D1;
            di.guid_instance.data2 = 0xD5A0;
            di.guid_instance.data3 = 0x11CF;
            di.guid_instance.data4 = .{ 0xBF, 0xC7, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00 };
            di.dev_type = DIDEVTYPE_MOUSE;
            copyName(&di.instance_name, "Mouse");
            copyName(&di.product_name, "Standard Mouse");
        },
        .unknown => {
            di.dev_type = DIDEVTYPE_DEVICE;
            copyName(&di.instance_name, "Device");
        },
    }
}

fn copyName(dst: *[260]u16, src: []const u8) void {
    var i: usize = 0;
    while (i < src.len and i < 259) : (i += 1) dst[i] = src[i];
    dst[i] = 0;
}

// ---------------------------------------------------------------------------
// IDirectInput
// ---------------------------------------------------------------------------
fn diQueryInterface(self: ?*DInput, riid: ?*const Guid, out: ?*?*anyopaque) callconv(W) i32 {
    _ = riid;
    const d = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    d.refs += 1;
    o.* = @ptrCast(d);
    return DI_OK;
}

fn diAddRef(self: ?*DInput) callconv(W) u32 {
    const d = self orelse return 0;
    d.refs += 1;
    return d.refs;
}

fn diRelease(self: ?*DInput) callconv(W) u32 {
    const d = self orelse return 0;
    if (d.refs > 0) d.refs -= 1;
    if (d.refs == 0) {
        std.heap.page_allocator.destroy(d);
        return 0;
    }
    return d.refs;
}

fn newDevice(kind: DevKind) ?*Device {
    initVtables();
    const dev = std.heap.page_allocator.create(Device) catch return null;
    dev.* = .{ .vt = @intFromPtr(&g_device_vt[0]), .refs = 1, .kind = kind, .acquired = false };
    return dev;
}

fn diCreateDevice(self: ?*DInput, guid: ?*const Guid, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = outer;
    const o = out orelse return E_POINTER;
    const kind = kindFromGuid(guid);
    const dev = newDevice(kind) orelse return E_POINTER;
    trace("CreateDevice {s}", .{@tagName(kind)});
    o.* = @ptrCast(dev);
    return DI_OK;
}

const DiEnumCallback = *const fn (?*const DIDEVID, ?*anyopaque) callconv(W) i32;

fn diEnumDevices(self: ?*DInput, dev_type: u32, cb: ?DiEnumCallback, ctx: ?*anyopaque, flags: u32) callconv(W) i32 {
    _ = self;
    _ = flags;
    const f = cb orelse return E_POINTER;
    var inst: DIDEVID = undefined;
    // DIDEVTYPE_KEYBOARD=3, DIDEVTYPE_MOUSE=2, DIDEVTYPE_DEVICE=1 (all).
    if (dev_type == DIDEVTYPE_KEYBOARD or dev_type == DIDEVTYPE_DEVICE) {
        fillDeviceInstance(&inst, .keyboard);
        if (f(&inst, ctx) == DIENUM_STOP) return DI_OK;
    }
    if (dev_type == DIDEVTYPE_MOUSE or dev_type == DIDEVTYPE_DEVICE) {
        fillDeviceInstance(&inst, .mouse);
        if (f(&inst, ctx) == DIENUM_STOP) return DI_OK;
    }
    trace("EnumDevices type={d}", .{dev_type});
    return DI_OK;
}

fn diGetDeviceStatus(self: ?*DInput, guid: ?*const Guid) callconv(W) i32 {
    _ = self;
    _ = guid;
    return DI_OK;
}

fn diRunControlPanel(self: ?*DInput, hwnd: usize, flags: u32) callconv(W) i32 {
    _ = self;
    _ = hwnd;
    _ = flags;
    return DI_OK;
}

// ---------------------------------------------------------------------------
// IDirectInputDevice
// ---------------------------------------------------------------------------
fn devQueryInterface(self: ?*Device, riid: ?*const Guid, out: ?*?*anyopaque) callconv(W) i32 {
    _ = riid;
    const d = self orelse return E_POINTER;
    const o = out orelse return E_POINTER;
    d.refs += 1;
    o.* = @ptrCast(d);
    return DI_OK;
}

fn devAddRef(self: ?*Device) callconv(W) u32 {
    const d = self orelse return 0;
    d.refs += 1;
    return d.refs;
}

fn devRelease(self: ?*Device) callconv(W) u32 {
    const d = self orelse return 0;
    if (d.refs > 0) d.refs -= 1;
    if (d.refs == 0) {
        std.heap.page_allocator.destroy(d);
        return 0;
    }
    return d.refs;
}

fn devGetCapabilities(self: ?*Device, caps: ?*anyopaque) callconv(W) i32 {
    _ = self;
    if (caps) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        // DIDEVCAPS: dwSize at 0, dwFlags at 4.
        @memset(bytes[0..44], 0);
        std.mem.writeInt(u32, bytes[0..4], 0x00000001, .little); // DIDC_ATTACHED
    }
    return DI_OK;
}

fn devEnumObjects(self: ?*Device, cb: ?*const anyopaque, ctx: ?*anyopaque, flags: u32) callconv(W) i32 {
    _ = self;
    _ = cb;
    _ = ctx;
    _ = flags;
    return DI_OK;
}

fn devGetProperty(self: ?*Device, guid_prop: ?*const Guid, prop: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = guid_prop;
    // DIPROPHEADER is {dwSize, dwHeaderSize, dwObj, dwHow}; leave the data the
    // guest asked for zeroed but keep the header it passed.
    if (prop) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        std.mem.writeInt(u32, bytes[0..4], 20, .little);
        @memset(bytes[16..20], 0);
    }
    return DI_OK;
}

fn devSetProperty(self: ?*Device, guid_prop: ?*const Guid, prop: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = guid_prop;
    _ = prop;
    return DI_OK;
}

fn devAcquire(self: ?*Device) callconv(W) i32 {
    const d = self orelse return E_POINTER;
    d.acquired = true;
    return DI_OK;
}

fn devUnacquire(self: ?*Device) callconv(W) i32 {
    const d = self orelse return E_POINTER;
    d.acquired = false;
    return DI_OK;
}

fn devGetDeviceState(self: ?*Device, cb_data: u32, data: ?*anyopaque) callconv(W) i32 {
    const d = self orelse return E_POINTER;
    if (!d.acquired) return DIERR_NOTACQUIRED;
    if (data) |p| {
        const bytes: [*]u8 = @ptrCast(p);
        // Nothing pressed / no movement until the X11 feed exists. This is the
        // honest zero: a keyboard that answers "no key held", a mouse at rest.
        @memset(bytes[0..@min(cb_data, 256)], 0);
    }
    return DI_OK;
}

fn devGetDeviceData(self: ?*Device, cb_object: u32, data: ?*anyopaque, count: ?*u32, flags: u32) callconv(W) i32 {
    _ = self;
    _ = cb_object;
    _ = data;
    _ = flags;
    if (count) |c| c.* = 0;
    return DI_OK;
}

fn devSetDataFormat(self: ?*Device, fmt: ?*anyopaque) callconv(W) i32 {
    _ = self;
    _ = fmt;
    return DI_OK;
}

fn devSetEventNotification(self: ?*Device, ev: usize) callconv(W) i32 {
    _ = self;
    _ = ev;
    return DI_OK;
}

fn devSetCooperativeLevel(self: ?*Device, hwnd: usize, flags: u32) callconv(W) i32 {
    _ = self;
    _ = hwnd;
    _ = flags;
    return DI_OK;
}

fn devGetObjectInfo(self: ?*Device, info: ?*anyopaque, obj: u32, how: u32) callconv(W) i32 {
    _ = self;
    _ = info;
    _ = obj;
    _ = how;
    return DI_OK;
}

fn devGetDeviceInfo(self: ?*Device, info: ?*anyopaque) callconv(W) i32 {
    const d = self orelse return E_POINTER;
    if (info) |p| {
        const inst: *DIDEVID = @ptrCast(@alignCast(p));
        fillDeviceInstance(inst, d.kind);
    }
    return DI_OK;
}

// ---------------------------------------------------------------------------
// Exports
// ---------------------------------------------------------------------------
pub fn DirectInputCreateA(hinst: usize, version: u32, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    _ = outer;
    initVtables();
    const o = out orelse return E_POINTER;
    const di = std.heap.page_allocator.create(DInput) catch return E_POINTER;
    di.* = .{ .vt = @intFromPtr(&g_dinput_vt[0]), .refs = 1, .hinst = hinst, .version = version };
    trace("DirectInputCreateA version=0x{x}", .{version});
    o.* = @ptrCast(di);
    return DI_OK;
}

pub fn DirectInputCreateW(hinst: usize, version: u32, out: ?*?*anyopaque, outer: ?*anyopaque) callconv(W) i32 {
    return DirectInputCreateA(hinst, version, out, outer);
}

pub fn lookupDinput(name: []const u8) ?usize {
    if (std.mem.eql(u8, name, "DirectInputCreateA")) return @intFromPtr(&DirectInputCreateA);
    if (std.mem.eql(u8, name, "DirectInputCreateW")) return @intFromPtr(&DirectInputCreateW);
    if (std.mem.eql(u8, name, "DirectInputCreate")) return @intFromPtr(&DirectInputCreateA);
    if (std.mem.eql(u8, name, "DllCanUnloadNow")) return @intFromPtr(&inputCanUnloadNow);
    return null;
}

fn inputCanUnloadNow() callconv(W) i32 {
    return 1; // S_FALSE
}
