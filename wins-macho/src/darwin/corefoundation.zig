//! Minimal CoreFoundation object model for real Homebrew binaries.
//!
//! `libintl` (gettext) links CoreFoundation only for locale/preferences
//! introspection: CFLocaleCopyPreferredLanguages -> CFArray of CFString ->
//! CFStringGetCString. This implements exactly that surface, with honest type
//! IDs and reference counting, instead of pretending arbitrary CF objects work.
const std = @import("std");

pub const CFTypeID = enum(usize) {
    string = 1,
    array = 2,
    boolean = 3,
};

const CFBoolean = struct {
    obj: Object,
    value: bool,
};

const Object = struct {
    type_id: CFTypeID,
    refs: u32,
};

const CFString = struct {
    obj: Object,
    utf8: []u8,

    fn create(text: []const u8) ?*CFString {
        const s = std.heap.c_allocator.create(CFString) catch return null;
        const copy = std.heap.c_allocator.dupe(u8, text) catch {
            std.heap.c_allocator.destroy(s);
            return null;
        };
        s.* = .{ .obj = .{ .type_id = .string, .refs = 1 }, .utf8 = copy };
        return s;
    }
};

const CFArray = struct {
    obj: Object,
    items: std.ArrayListUnmanaged(*anyopaque) = .empty,

    fn create() ?*CFArray {
        const a = std.heap.c_allocator.create(CFArray) catch return null;
        a.* = .{ .obj = .{ .type_id = .array, .refs = 1 } };
        return a;
    }

    fn append(self: *CFArray, item: *anyopaque) void {
        self.items.append(std.heap.c_allocator, item) catch {};
    }
};

fn asObject(p: ?*anyopaque) ?*Object {
    const q = p orelse return null;
    return @ptrCast(@alignCast(q));
}

fn asString(p: ?*anyopaque) ?*CFString {
    const o = asObject(p) orelse return null;
    if (o.type_id != .string) return null;
    return @ptrCast(@alignCast(o));
}

fn asArray(p: ?*anyopaque) ?*CFArray {
    const o = asObject(p) orelse return null;
    if (o.type_id != .array) return null;
    return @ptrCast(@alignCast(o));
}

pub fn getTypeID(p: ?*anyopaque) usize {
    const o = asObject(p) orelse return 0;
    return @intFromEnum(o.type_id);
}

pub fn stringGetTypeID() usize {
    return @intFromEnum(CFTypeID.string);
}

pub fn arrayGetTypeID() usize {
    return @intFromEnum(CFTypeID.array);
}

pub fn arrayGetCount(p: ?*anyopaque) c_long {
    const a = asArray(p) orelse return 0;
    return @intCast(a.items.items.len);
}

pub fn arrayGetValueAtIndex(p: ?*anyopaque, idx: c_long) ?*anyopaque {
    const a = asArray(p) orelse return null;
    if (idx < 0 or @as(usize, @intCast(idx)) >= a.items.items.len) return null;
    return a.items.items[@intCast(idx)];
}

/// `Boolean CFStringGetCString(CFStringRef, char *, CFIndex, CFStringEncoding)`.
/// kCFStringEncodingUTF8 is 0x08000100; other encodings are not implemented.
pub fn stringGetCString(p: ?*anyopaque, buf: ?[*]u8, bufsize: c_long, encoding: u32) u8 {
    if (encoding != 0x08000100) return 0;
    const s = asString(p) orelse return 0;
    const out = buf orelse return 0;
    if (bufsize <= 0) return 0;
    const cap: usize = @intCast(bufsize);
    const n = @min(s.utf8.len, cap - 1);
    @memcpy(out[0..n], s.utf8[0..n]);
    out[n] = 0;
    return 1;
}

pub fn retain(p: ?*anyopaque) ?*anyopaque {
    if (asObject(p)) |o| o.refs += 1;
    return p;
}

pub fn release(p: ?*anyopaque) void {
    const o = asObject(p) orelse return;
    if (o.refs > 1) {
        o.refs -= 1;
        return;
    }
    switch (o.type_id) {
        .string => {
            const s: *CFString = @ptrCast(@alignCast(o));
            std.heap.c_allocator.free(s.utf8);
            std.heap.c_allocator.destroy(s);
        },
        .array => {
            const a: *CFArray = @ptrCast(@alignCast(o));
            for (a.items.items) |item| release(item);
            a.items.deinit(std.heap.c_allocator);
            std.heap.c_allocator.destroy(a);
        },
        .boolean => {},
    }
}

fn preferredLanguage() []const u8 {
    const env = std.c.getenv("LC_ALL") orelse std.c.getenv("LANG") orelse return "en";
    const raw = std.mem.span(env);
    if (raw.len == 0 or std.mem.eql(u8, raw, "C") or std.mem.eql(u8, raw, "POSIX")) return "en";
    const dot = std.mem.indexOfScalar(u8, raw, '.') orelse raw.len;
    var lang = raw[0..dot];
    if (std.mem.indexOfScalar(u8, lang, '_')) |u| lang = lang[0..u];
    if (lang.len == 0) return "en";
    // Static buffers are not needed: copy into a fixed table-owned buffer.
    const buf = &pref_lang_buf;
    const n = @min(lang.len, buf.len - 1);
    @memcpy(buf[0..n], lang[0..n]);
    return buf[0..n];
}

var pref_lang_buf: [32]u8 = undefined;

/// One-element array with the preferred language, as `libintl` consumes it.
pub fn localeCopyPreferredLanguages() ?*anyopaque {
    const a = CFArray.create() orelse return null;
    const s = CFString.create(preferredLanguage()) orelse {
        release(a);
        return null;
    };
    a.append(s);
    return a;
}

/// No preferences database here: callers must handle NULL, which is the
/// documented "no value" result.
pub fn preferencesCopyAppValue(_: ?*anyopaque, _: ?*anyopaque) ?*anyopaque {
    return null;
}

// Data symbol `kCFPreferencesCurrentApplication` points at this variable.
pub var kCFPreferencesCurrentApplicationValue: ?*anyopaque = null;
// CF APIs accept NULL for the default allocator.
pub var kCFAllocatorDefaultValue: ?*anyopaque = null;
pub var kCFBooleanTrueValue: ?*anyopaque = null;
pub var kCFBooleanFalseValue: ?*anyopaque = null;

fn createBoolean(value: bool) ?*anyopaque {
    const b = std.heap.c_allocator.create(CFBoolean) catch return null;
    b.* = .{ .obj = .{ .type_id = .boolean, .refs = 1 }, .value = value };
    return @ptrCast(b);
}

pub fn ensureInit() void {
    if (kCFPreferencesCurrentApplicationValue == null) {
        kCFPreferencesCurrentApplicationValue = CFString.create("kCFPreferencesCurrentApplication");
    }
    if (kCFBooleanTrueValue == null) kCFBooleanTrueValue = createBoolean(true);
    if (kCFBooleanFalseValue == null) kCFBooleanFalseValue = createBoolean(false);
}
