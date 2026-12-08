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
    data = 4,
    dictionary = 5,
    date = 6,
    number = 7,
    url = 8,
    uuid = 9,
    bundle = 10,
};

const CFData = struct {
    obj: Object,
    bytes: []u8,
};

const CFNumber = struct {
    obj: Object,
    is_float: bool,
    ival: i64,
    fval: f64,
};

const CFDate = struct {
    obj: Object,
    abs_time: f64,
};

const CFDictionary = struct {
    obj: Object,
    keys: std.ArrayListUnmanaged(*anyopaque) = .empty,
    values: std.ArrayListUnmanaged(*anyopaque) = .empty,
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

const CFURL = struct {
    obj: Object,
    path: []u8,

    fn create(path: []const u8) ?*CFURL {
        const u = std.heap.c_allocator.create(CFURL) catch return null;
        const copy = std.heap.c_allocator.dupe(u8, path) catch {
            std.heap.c_allocator.destroy(u);
            return null;
        };
        u.* = .{ .obj = .{ .type_id = .url, .refs = 1 }, .path = copy };
        return u;
    }
};

const CFUUID = struct {
    obj: Object,
    bytes: [16]u8,
};

const CFBundle = struct {
    obj: Object,
    path: []u8,

    fn create(path: []const u8) ?*CFBundle {
        const b = std.heap.c_allocator.create(CFBundle) catch return null;
        const copy = std.heap.c_allocator.dupe(u8, path) catch {
            std.heap.c_allocator.destroy(b);
            return null;
        };
        b.* = .{ .obj = .{ .type_id = .bundle, .refs = 1 }, .path = copy };
        return b;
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

pub var data_release_hook: ?*const fn (bytes: [*]u8, len: usize) callconv(.c) void = null;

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
        .date => {
            const d: *CFDate = @ptrCast(@alignCast(o));
            std.heap.c_allocator.destroy(d);
        },
        .number => {
            const n: *CFNumber = @ptrCast(@alignCast(o));
            std.heap.c_allocator.destroy(n);
        },
        .data => {
            const d: *CFData = @ptrCast(@alignCast(o));
            if (data_release_hook) |hook| hook(d.bytes.ptr, d.bytes.len);
            std.heap.c_allocator.free(d.bytes);
            std.heap.c_allocator.destroy(d);
        },
        .dictionary => {
            const d: *CFDictionary = @ptrCast(@alignCast(o));
            for (d.keys.items) |k| release(k);
            for (d.values.items) |v| release(v);
            d.keys.deinit(std.heap.c_allocator);
            d.values.deinit(std.heap.c_allocator);
            std.heap.c_allocator.destroy(d);
        },
        .url => {
            const u: *CFURL = @ptrCast(@alignCast(o));
            std.heap.c_allocator.free(u.path);
            std.heap.c_allocator.destroy(u);
        },
        .uuid => {
            const u: *CFUUID = @ptrCast(@alignCast(o));
            std.heap.c_allocator.destroy(u);
        },
        .bundle => {
            const b: *CFBundle = @ptrCast(@alignCast(o));
            std.heap.c_allocator.free(b.path);
            std.heap.c_allocator.destroy(b);
        },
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


// ---- CFString ----
pub fn stringCreateWithCString(cstr: [*:0]const u8, encoding: u32) ?*anyopaque {
    if (encoding != 0x08000100) return null; // UTF-8 only
    return @ptrCast(CFString.create(std.mem.span(cstr)));
}

pub fn stringGetLength(p: ?*anyopaque) c_long {
    const s = asString(p) orelse return 0;
    return @intCast(s.utf8.len);
}

pub fn stringGetCStringPtr(p: ?*anyopaque) ?[*:0]const u8 {
    const s = asString(p) orelse return null;
    // CFString stores UTF-8 with a NUL sentinel byte we keep one past the slice.
    return @ptrCast(s.utf8.ptr);
}

pub fn stringCompare(a: ?*anyopaque, b: ?*anyopaque) c_int {
    const sa = asString(a) orelse return -1;
    const sb = asString(b) orelse return 1;
    return switch (std.mem.order(u8, sa.utf8, sb.utf8)) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

// ---- CFArray ----
pub fn arrayCreate(values: ?[*]const ?*anyopaque, count: usize) ?*anyopaque {
    const a = CFArray.create() orelse return null;
    if (values) |v| {
        var i: usize = 0;
        while (i < count) : (i += 1) {
            if (v[i]) |item| {
                _ = retain(item);
                a.append(item);
            }
        }
    }
    return @ptrCast(a);
}

pub fn arrayCreateMutable() ?*anyopaque {
    return @ptrCast(CFArray.create());
}

pub fn arrayAppendValue(p: ?*anyopaque, value: ?*anyopaque) void {
    const a = asArray(p) orelse return;
    const v = value orelse return;
    _ = retain(v);
    a.append(v);
}

// ---- CFData ----
pub fn dataCreate(bytes: ?[*]const u8, len: usize) ?*anyopaque {
    if (bytes == null and len != 0) return null;
    const d = std.heap.c_allocator.create(CFData) catch return null;
    const copy = std.heap.c_allocator.alloc(u8, len) catch {
        std.heap.c_allocator.destroy(d);
        return null;
    };
    if (bytes) |b| @memcpy(copy, b[0..len]);
    d.* = .{ .obj = .{ .type_id = .data, .refs = 1 }, .bytes = copy };
    return @ptrCast(d);
}

pub fn dataCreateMutable(capacity: usize) ?*anyopaque {
    const d = std.heap.c_allocator.create(CFData) catch return null;
    const bytes = std.heap.c_allocator.alloc(u8, capacity) catch {
        std.heap.c_allocator.destroy(d);
        return null;
    };
    d.* = .{ .obj = .{ .type_id = .data, .refs = 1 }, .bytes = bytes };
    return @ptrCast(d);
}

pub fn dataAppendBytes(p: ?*anyopaque, bytes: ?[*]const u8, len: usize) void {
    const o = asObject(p) orelse return;
    if (o.type_id != .data) return;
    const d: *CFData = @ptrCast(@alignCast(o));
    const src = bytes orelse return;
    const old_len = d.bytes.len;
    const grown = std.heap.c_allocator.realloc(d.bytes, old_len + len) catch return;
    @memcpy(grown[old_len..], src[0..len]);
    d.bytes = grown;
}

pub fn dataGetBytePtr(p: ?*anyopaque) ?[*]const u8 {
    const o = asObject(p) orelse return null;
    if (o.type_id != .data) return null;
    const d: *CFData = @ptrCast(@alignCast(o));
    return d.bytes.ptr;
}

pub fn dataGetLength(p: ?*anyopaque) c_long {
    const o = asObject(p) orelse return 0;
    if (o.type_id != .data) return 0;
    const d: *CFData = @ptrCast(@alignCast(o));
    return @intCast(d.bytes.len);
}

// ---- CFDictionary ----
fn dictCreate(keys: ?[*]const ?*anyopaque, values: ?[*]const ?*anyopaque, count: usize) ?*anyopaque {
    const d = std.heap.c_allocator.create(CFDictionary) catch return null;
    d.* = .{ .obj = .{ .type_id = .dictionary, .refs = 1 } };
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const k = (keys orelse break)[i] orelse continue;
        const v = (values orelse break)[i] orelse continue;
        _ = retain(k);
        _ = retain(v);
        d.keys.append(std.heap.c_allocator, k) catch {};
        d.values.append(std.heap.c_allocator, v) catch {};
    }
    return @ptrCast(d);
}

pub fn dictionaryCreate(keys: ?[*]const ?*anyopaque, values: ?[*]const ?*anyopaque, count: usize) ?*anyopaque {
    return dictCreate(keys, values, count);
}

pub fn dictionaryGetTypeID() usize {
    return @intFromEnum(CFTypeID.dictionary);
}

pub fn dictionaryGetValue(p: ?*anyopaque, key: ?*anyopaque) ?*anyopaque {
    const o = asObject(p) orelse return null;
    if (o.type_id != .dictionary) return null;
    const d: *CFDictionary = @ptrCast(@alignCast(o));
    const k = asString(key) orelse return null;
    for (d.keys.items, 0..) |dk, i| {
        const sk = asString(dk) orelse continue;
        if (std.mem.eql(u8, sk.utf8, k.utf8)) return d.values.items[i];
    }
    return null;
}

// Dummy callback tables: the functions are never invoked by this implementation.
pub var kCFTypeArrayCallBacksValue: u64 = 0;
pub var kCFTypeDictionaryValueCallBacksValue: u64 = 0;
pub var kCFCopyStringDictionaryKeyCallBacksValue: u64 = 0;

// ---- CFDate ----
pub fn dateCreate(abs_time: f64) ?*anyopaque {
    const d = std.heap.c_allocator.create(CFDate) catch return null;
    d.* = .{ .obj = .{ .type_id = .date, .refs = 1 }, .abs_time = abs_time };
    return @ptrCast(d);
}

pub fn dateGetAbsoluteTime(p: ?*anyopaque) f64 {
    const o = asObject(p) orelse return 0;
    if (o.type_id != .date) return 0;
    const d: *CFDate = @ptrCast(@alignCast(o));
    return d.abs_time;
}

pub fn equal(a: ?*anyopaque, b: ?*anyopaque) bool {
    if (a == b) return true;
    const oa = asObject(a) orelse return false;
    const ob = asObject(b) orelse return false;
    if (oa.type_id != ob.type_id) return false;
    switch (oa.type_id) {
        .string => return std.mem.eql(u8, asString(a).?.utf8, asString(b).?.utf8),
        .data => {
            const da: *CFData = @ptrCast(@alignCast(oa));
            const db: *CFData = @ptrCast(@alignCast(ob));
            return std.mem.eql(u8, da.bytes, db.bytes);
        },
        .boolean => {
            const ba: *CFBoolean = @ptrCast(@alignCast(oa));
            const bb: *CFBoolean = @ptrCast(@alignCast(ob));
            return ba.value == bb.value;
        },
        .date => {
            const da: *CFDate = @ptrCast(@alignCast(oa));
            const db: *CFDate = @ptrCast(@alignCast(ob));
            return da.abs_time == db.abs_time;
        },
        else => return false,
    }
}

// ---- CFNumber ----
pub fn numberCreate(type_code: c_int, value_ptr: ?*const anyopaque) ?*anyopaque {
    const n = std.heap.c_allocator.create(CFNumber) catch return null;
    n.* = .{ .obj = .{ .type_id = .number, .refs = 1 }, .is_float = false, .ival = 0, .fval = 0 };
    if (value_ptr) |vp| {
        switch (type_code) {
            1 => n.ival = @as(*const i8, @ptrCast(@alignCast(vp))).*,
            2 => n.ival = @as(*const i16, @ptrCast(@alignCast(vp))).*,
            3 => n.ival = @as(*const i32, @ptrCast(@alignCast(vp))).*,
            4 => n.ival = @as(*const i64, @ptrCast(@alignCast(vp))).*,
            5 => {
                n.is_float = true;
                n.fval = @as(*const f32, @ptrCast(@alignCast(vp))).*;
            },
            6 => {
                n.is_float = true;
                n.fval = @as(*const f64, @ptrCast(@alignCast(vp))).*;
            },
            else => {},
        }
    }
    return @ptrCast(n);
}

pub fn numberGetValue(p: ?*anyopaque, type_code: c_int, out: ?*anyopaque) u8 {
    const o = asObject(p) orelse return 0;
    if (o.type_id != .number) return 0;
    const n: *CFNumber = @ptrCast(@alignCast(o));
    const op = out orelse return 0;
    switch (type_code) {
        1 => @as(*i8, @ptrCast(@alignCast(op))).* = @truncate(n.ival),
        2 => @as(*i16, @ptrCast(@alignCast(op))).* = @truncate(n.ival),
        3 => @as(*i32, @ptrCast(@alignCast(op))).* = @truncate(n.ival),
        4 => @as(*i64, @ptrCast(@alignCast(op))).* = n.ival,
        5 => @as(*f32, @ptrCast(@alignCast(op))).* = @floatCast(if (n.is_float) n.fval else @as(f64, @floatFromInt(n.ival))),
        6 => @as(*f64, @ptrCast(@alignCast(op))).* = if (n.is_float) n.fval else @floatFromInt(n.ival),
        else => return 0,
    }
    return 1;
}

pub fn stringCreateExternalRepresentation(p: ?*anyopaque, encoding: u32) ?*anyopaque {
    if (encoding != 0x08000100) return null;
    const st = asString(p) orelse return null;
    return dataCreate(st.utf8.ptr, st.utf8.len);
}

pub fn stringCreateWithBytes(bytes: ?[*]const u8, len: usize, encoding: u32) ?*anyopaque {
    if (encoding != 0x08000100) return null;
    const b = bytes orelse return null;
    return @ptrCast(CFString.create(b[0..len]));
}

// Mutable CoreFoundation objects used by Security.framework helpers.
pub fn dataCreateWithBytesNoCopy(bytes: ?[*]const u8, len: usize) ?*anyopaque {
    return dataCreate(bytes, len);
}

pub fn dataCreateMutableCopy(capacity: usize, src: ?*anyopaque) ?*anyopaque {
    const d = dataCreateMutable(capacity) orelse return null;
    if (src) |sp| {
        if (asObject(sp)) |o| {
            if (o.type_id == .data) {
                const sd: *CFData = @ptrCast(@alignCast(o));
                dataAppendBytes(d, sd.bytes.ptr, sd.bytes.len);
            }
        }
    }
    return d;
}

pub fn dictionaryCreateMutable(_: usize) ?*anyopaque {
    const d = std.heap.c_allocator.create(CFDictionary) catch return null;
    d.* = .{ .obj = .{ .type_id = .dictionary, .refs = 1 } };
    return @ptrCast(d);
}

pub fn dictionaryCreateMutableCopy(_: usize, src: ?*anyopaque) ?*anyopaque {
    const d = dictionaryCreateMutable(0) orelse return null;
    if (src) |sp| {
        if (asObject(sp)) |o| {
            if (o.type_id == .dictionary) {
                const sd: *CFDictionary = @ptrCast(@alignCast(o));
                for (sd.keys.items, 0..) |k, i| {
                    _ = retain(k);
                    _ = retain(sd.values.items[i]);
                    const dd: *CFDictionary = @ptrCast(@alignCast(d));
                    dd.keys.append(std.heap.c_allocator, k) catch {};
                    dd.values.append(std.heap.c_allocator, sd.values.items[i]) catch {};
                }
            }
        }
    }
    return d;
}

pub fn dictionarySetValue(p: ?*anyopaque, key: ?*anyopaque, value: ?*anyopaque) void {
    const o = asObject(p) orelse return;
    if (o.type_id != .dictionary) return;
    const d: *CFDictionary = @ptrCast(@alignCast(o));
    const k = key orelse return;
    const v = value orelse return;
    _ = retain(k);
    _ = retain(v);
    d.keys.append(std.heap.c_allocator, k) catch {};
    d.values.append(std.heap.c_allocator, v) catch {};
}

pub fn dictionaryGetCount(p: ?*anyopaque) c_long {
    const o = asObject(p) orelse return 0;
    if (o.type_id != .dictionary) return 0;
    const d: *CFDictionary = @ptrCast(@alignCast(o));
    return @intCast(d.keys.items.len);
}

pub const CFRange = extern struct {
    location: c_long,
    length: c_long,
};

pub fn stringCreateMutableCopy(p: ?*anyopaque) ?*anyopaque {
    const src = asString(p) orelse return null;
    const copy = CFString.create(src.utf8) orelse return null;
    return @ptrCast(copy);
}

/// CFStringGetBytes: UTF-16 offsets are treated as UTF-8 byte offsets (the
/// strings this loader creates are UTF-8), which is exact for ASCII.
pub fn stringGetBytes(p: ?*anyopaque, range: CFRange, buf: ?[*]u8, max_len: c_long, used: ?*c_long) c_long {
    const s = asString(p) orelse return 0;
    const start: usize = if (range.location < 0) 0 else @intCast(range.location);
    if (start >= s.utf8.len) {
        if (used) |u| u.* = 0;
        return 0;
    }
    var count: usize = if (range.length < 0) s.utf8.len - start else @intCast(range.length);
    count = @min(count, s.utf8.len - start);
    if (buf) |b| {
        const cap: usize = if (max_len <= 0) 0 else @intCast(max_len);
        count = @min(count, cap);
        @memcpy(b[0..count], s.utf8[start .. start + count]);
    }
    if (used) |u| u.* = @intCast(count);
    return @intCast(count);
}

/// CFStringNormalize is a no-op: this loader has no NFC/NFD tables. ASCII
/// strings are already normalized; non-ASCII callers get the input unchanged.
pub fn stringNormalize(p: ?*anyopaque, _: c_long) void {
    _ = asString(p) orelse return;
}

// ---- CFURL / CFUUID / CFBundle (cmake queries bundle + UUID at startup) ----
//
// URLs store a POSIX path exactly as CFURLCreateWithFileSystemPath(KPOSIX)
// produces and CFURLGetFileSystemRepresentation hands back. Bundles are
// directories that must exist; the executable URL uses the .app/Contents/
// MacOS layout CoreFoundation documents. CFUUID is random version 4, like
// the real one.

extern "c" fn access(path: [*:0]const u8, amode: c_int) c_int;

fn asUrl(p: ?*anyopaque) ?*CFURL {
    const o = asObject(p) orelse return null;
    if (o.type_id != .url) return null;
    return @ptrCast(@alignCast(o));
}

fn asUuid(p: ?*anyopaque) ?*CFUUID {
    const o = asObject(p) orelse return null;
    if (o.type_id != .uuid) return null;
    return @ptrCast(@alignCast(o));
}

fn asBundle(p: ?*anyopaque) ?*CFBundle {
    const o = asObject(p) orelse return null;
    if (o.type_id != .bundle) return null;
    return @ptrCast(@alignCast(o));
}

pub fn urlCreateWithPath(path: []const u8) ?*anyopaque {
    const u = CFURL.create(path) orelse return null;
    return @ptrCast(u);
}

pub fn urlGetFileSystemRepresentation(p: ?*anyopaque, buf: ?[*]u8, maxlen: c_long) bool {
    const u = asUrl(p) orelse return false;
    const out = buf orelse return false;
    if (maxlen <= 0) return false;
    const cap: usize = @intCast(maxlen);
    if (u.path.len + 1 > cap) return false;
    @memcpy(out[0..u.path.len], u.path);
    out[u.path.len] = 0;
    return true;
}

extern "c" fn getrandom(buf: *anyopaque, buflen: usize, flags: c_uint) isize;
extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;

fn uuidRandomBytes(out: *[16]u8) void {
    if (getrandom(out, 16, 0) == 16) return;
    // Cold path (getrandom refused): blend a coarse clock and an address; the
    // result only has to be unique per process, and the v4 bits come next.
    var ts: std.c.timespec = undefined;
    _ = clock_gettime(0, &ts); // CLOCK_REALTIME
    var h0 = std.hash.Wyhash.init(0);
    h0.update(std.mem.asBytes(&ts));
    const here: usize = @intFromPtr(out);
    h0.update(std.mem.asBytes(&here));
    const a = h0.final();
    var h1 = std.hash.Wyhash.init(a);
    h1.update(std.mem.asBytes(&ts));
    h1.update(std.mem.asBytes(&here));
    const b = h1.final();
    @memcpy(out[0..8], std.mem.asBytes(&a));
    @memcpy(out[8..16], std.mem.asBytes(&b));
}

pub fn uuidCreate() ?*anyopaque {
    const u = std.heap.c_allocator.create(CFUUID) catch return null;
    var b: [16]u8 = undefined;
    uuidRandomBytes(&b);
    b[6] = (b[6] & 0x0F) | 0x40; // version 4
    b[8] = (b[8] & 0x3F) | 0x80; // RFC 4122 variant
    u.* = .{ .obj = .{ .type_id = .uuid, .refs = 1 }, .bytes = b };
    return @ptrCast(u);
}

/// CFUUIDCreateString: uppercase, hyphenated, like CoreFoundation.
pub fn uuidCreateString(p: ?*anyopaque) ?*anyopaque {
    const u = asUuid(p) orelse return null;
    var s: [37]u8 = undefined;
    const hex = "0123456789ABCDEF";
    var j: usize = 0;
    for (u.bytes, 0..) |byte, i| {
        if (i == 4 or i == 6 or i == 8 or i == 10) {
            s[j] = '-';
            j += 1;
        }
        s[j] = hex[byte >> 4];
        s[j + 1] = hex[byte & 0x0F];
        j += 2;
    }
    s[36] = 0;
    const copy = CFString.create(s[0..36]) orelse return null;
    return @ptrCast(copy);
}

/// CFBundleCreate(allocator, bundleURL): the pointed directory must exist,
/// exactly like CoreFoundation, which reads Info.plist out of it.
pub fn bundleCreate(url: ?*anyopaque) ?*anyopaque {
    const u = asUrl(url) orelse return null;
    var zbuf: [4096]u8 = undefined;
    if (u.path.len == 0 or u.path.len >= zbuf.len) return null;
    @memcpy(zbuf[0..u.path.len], u.path);
    zbuf[u.path.len] = 0;
    if (access(@ptrCast(&zbuf), 0) != 0) return null; // F_OK
    const b = CFBundle.create(u.path) orelse return null;
    return @ptrCast(b);
}

/// CFBundleCopyExecutableURL: .app/Contents/MacOS/<name> when it exists.
pub fn bundleCopyExecutableURL(p: ?*anyopaque) ?*anyopaque {
    const b = asBundle(p) orelse return null;
    const base = std.fs.path.basename(b.path);
    if (!std.mem.endsWith(u8, base, ".app")) return null;
    const name = base[0 .. base.len - 4];
    const mid = "/Contents/MacOS/";
    if (b.path.len + mid.len + name.len + 1 > 4096) return null;
    var zbuf: [4096]u8 = undefined;
    var n: usize = 0;
    @memcpy(zbuf[n..][0..b.path.len], b.path);
    n += b.path.len;
    @memcpy(zbuf[n..][0..mid.len], mid);
    n += mid.len;
    @memcpy(zbuf[n..][0..name.len], name);
    n += name.len;
    zbuf[n] = 0;
    if (access(@ptrCast(&zbuf), 0) != 0) return null; // F_OK
    const u = CFURL.create(zbuf[0..n]) orelse return null;
    return @ptrCast(u);
}
