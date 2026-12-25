//! Darwin Security.framework certificate/trust surface backed by the host
//! OpenSSL. Go on darwin verifies TLS through SecTrust, not a PEM root store,
//! so these shims let guest Go programs do real HTTPS.
//!
//! Certificates, policies and trusts are represented as CFData objects (so the
//! existing CoreFoundation retain/release machinery accepts them):
//!   cert   = CFData with the DER bytes
//!   policy = CFData with the UTF-8 hostname (empty for none)
//!   trust  = CFData with an 8-byte pointer to TrustState
const std = @import("std");
const cf = @import("corefoundation.zig");

extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) ?*anyopaque;

const Fns = struct {
    X509_STORE_new: *const fn () callconv(.c) ?*anyopaque,
    X509_STORE_free: *const fn (?*anyopaque) callconv(.c) void,
    X509_STORE_load_locations: *const fn (?*anyopaque, ?[*:0]const u8, ?[*:0]const u8) callconv(.c) c_int,
    d2i_X509: *const fn (*?*anyopaque, *?[*]const u8, c_long) callconv(.c) ?*anyopaque,
    i2d_X509: *const fn (?*const anyopaque, *?[*]u8) callconv(.c) c_int,
    X509_free: *const fn (?*anyopaque) callconv(.c) void,
    @"OPENSSL_sk_new_null": *const fn () callconv(.c) ?*anyopaque,
    @"OPENSSL_sk_push": *const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_int,
    @"OPENSSL_sk_num": *const fn (?*const anyopaque) callconv(.c) c_int,
    @"OPENSSL_sk_value": *const fn (?*const anyopaque, c_int) callconv(.c) ?*anyopaque,
    @"OPENSSL_sk_free": *const fn (?*anyopaque) callconv(.c) void,
    X509_STORE_CTX_new: *const fn () callconv(.c) ?*anyopaque,
    X509_STORE_CTX_free: *const fn (?*anyopaque) callconv(.c) void,
    X509_STORE_CTX_init: *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) c_int,
    X509_STORE_CTX_get0_param: *const fn (?*anyopaque) callconv(.c) ?*anyopaque,
    X509_VERIFY_PARAM_set1_host: *const fn (?*anyopaque, [*:0]const u8, usize) callconv(.c) c_int,
    X509_verify_cert: *const fn (?*anyopaque) callconv(.c) c_int,
    X509_STORE_CTX_get1_chain: *const fn (?*anyopaque) callconv(.c) ?*anyopaque,
    ERR_clear_error: *const fn () callconv(.c) void,
};

var fns_opt: ?Fns = null;

fn fns() ?*Fns {
    if (fns_opt) |*f| return f;
    const h = dlopen("libcrypto.so.3", 2) orelse return null;
    var f: Fns = undefined;
    inline for (@typeInfo(Fns).@"struct".fields) |field| {
        var name_buf: [128]u8 = undefined;
        const nm = std.fmt.bufPrintZ(&name_buf, "{s}", .{field.name}) catch return null;
        const p = dlsym(h, nm.ptr) orelse return null;
        @field(f, field.name) = @ptrCast(@alignCast(p));
    }
    fns_opt = f;
    return &fns_opt.?;
}

const TrustState = struct {
    certs: std.ArrayListUnmanaged([]u8) = .empty,
    host: []u8 = &.{},
    chain: std.ArrayListUnmanaged([]u8) = .empty,
    chain_cf: std.ArrayListUnmanaged(?*anyopaque) = .empty,
};

var states: std.ArrayListUnmanaged(usize) = .empty;
var created: usize = 0;
var freed: usize = 0;
var reg_mutex: [64]u8 align(8) = .{0} ** 64;
extern "c" fn pthread_mutex_lock(m: *anyopaque) c_int;
extern "c" fn pthread_mutex_unlock(m: *anyopaque) c_int;

fn regAdd(p: usize) void {
    _ = pthread_mutex_lock(&reg_mutex);
    defer _ = pthread_mutex_unlock(&reg_mutex);
    states.append(std.heap.c_allocator, p) catch {};
}

fn regRemove(p: usize) bool {
    _ = pthread_mutex_lock(&reg_mutex);
    defer _ = pthread_mutex_unlock(&reg_mutex);
    for (states.items, 0..) |v, i| {
        if (v == p) {
            _ = states.orderedRemove(i);
            return true;
        }
    }
    return false;
}

fn onDataRelease(bytes: [*]u8, len: usize) callconv(.c) void {
    if (len != @sizeOf(usize)) return;
    const ptr = std.mem.readInt(usize, bytes[0..@sizeOf(usize)], .little);
    if (ptr == 0 or !regRemove(ptr)) return;
    const st: *TrustState = @ptrFromInt(ptr);
    freed += 1;
    if (std.c.getenv("WINS_MACHO_SECTRUST_LOG") != null) {
        std.debug.print("[sectrust] trust freed={d} created={d}\n", .{ freed, created });
    }
    for (st.chain_cf.items) |c| {
        if (c) |obj| cf.release(obj);
    }
    for (st.chain.items) |d| std.heap.c_allocator.free(d);
    for (st.certs.items) |d| std.heap.c_allocator.free(d);
    if (st.host.len > 0) std.heap.c_allocator.free(st.host);
    st.chain_cf.deinit(std.heap.c_allocator);
    st.chain.deinit(std.heap.c_allocator);
    st.certs.deinit(std.heap.c_allocator);
    std.heap.c_allocator.destroy(st);
}

var hook_set = false;
fn ensureHook() void {
    if (hook_set) return;
    cf.data_release_hook = &onDataRelease;
    hook_set = true;
}

var ca_store: ?*anyopaque = null;
var ca_mutex: [64]u8 align(8) = .{0} ** 64;

fn caStore() ?*anyopaque {
    const f = fns() orelse return null;
    _ = pthread_mutex_lock(&ca_mutex);
    defer _ = pthread_mutex_unlock(&ca_mutex);
    if (ca_store) |s| return s;
    const store = f.X509_STORE_new() orelse return null;
    const ca_file: [*:0]const u8 = blk: {
        if (std.c.getenv("SSL_CERT_FILE")) |pth| {
            if (std.mem.len(pth) > 0) break :blk pth;
        }
        break :blk "/etc/ssl/certs/ca-certificates.crt";
    };
    _ = f.X509_STORE_load_locations(store, ca_file, "/etc/ssl/certs");
    if (std.c.getenv("WINS_MACHO_SECTRUST_LOG") != null) {
        std.debug.print("[sectrust] CA store built (cached from now on)\n", .{});
    }
    ca_store = store;
    return store;
}

fn dataBytes(p: ?*anyopaque) []const u8 {
    const b = cf.dataGetBytePtr(p) orelse return &.{};
    const n: usize = @intCast(cf.dataGetLength(p));
    return b[0..n];
}

fn stateOf(trust: ?*anyopaque) ?*TrustState {
    const bytes = dataBytes(trust);
    if (bytes.len < @sizeOf(usize)) return null;
    const ptr = std.mem.readInt(usize, bytes[0..@sizeOf(usize)], .little);
    if (ptr == 0) return null;
    return @ptrFromInt(ptr);
}

pub fn certCreate(data: ?*anyopaque) ?*anyopaque {
    const der = dataBytes(data);
    if (der.len == 0) return null;
    const f = fns() orelse return null;
    // Validate the DER before accepting it, like SecCertificateCreateWithData.
    var p: ?[*]const u8 = der.ptr;
    var out: ?*anyopaque = null;
    const x = f.d2i_X509(&out, &p, @intCast(der.len)) orelse return null;
    f.X509_free(x);
    // Go's ReleaseCFArray releases every element and then the array, and our
    // array release drops one reference per element: returning a single owned
    // reference balances (create + array-retain - element-release - array-release).
    return cf.dataCreate(der.ptr, der.len);
}

pub fn certCopyData(cert: ?*anyopaque) ?*anyopaque {
    const der = dataBytes(cert);
    if (der.len == 0) return null;
    return cf.dataCreate(der.ptr, der.len);
}

pub fn policyCreateSSL(_: c_int, host: ?*anyopaque) ?*anyopaque {
    var buf: [512]u8 = undefined;
    var n: usize = 0;
    if (host) |h| {
        if (cf.stringGetCString(h, &buf, buf.len, 0x08000100) != 0) {
            n = std.mem.indexOfScalar(u8, buf[0..], 0) orelse 0;
        }
    }
    return cf.dataCreate(if (n > 0) buf[0..n].ptr else null, n);
}

pub fn trustCreate(certs: ?*anyopaque, policies: ?*anyopaque, out: ?*?*anyopaque) c_int {
    if (out == null) return -50; // errSecParam
    out.?.* = null;
    ensureHook();
    const st = std.heap.c_allocator.create(TrustState) catch return -108;
    st.* = .{};
    const count = cf.arrayGetCount(certs);
    var i: c_long = 0;
    while (i < count) : (i += 1) {
        const der = dataBytes(cf.arrayGetValueAtIndex(certs, i));
        if (der.len > 0) {
            const copy = std.heap.c_allocator.dupe(u8, der) catch continue;
            st.certs.append(std.heap.c_allocator, copy) catch {};
        }
    }
    if (policies != null and cf.arrayGetCount(policies) > 0) {
        const host = dataBytes(cf.arrayGetValueAtIndex(policies, 0));
        if (host.len > 0) st.host = std.heap.c_allocator.dupe(u8, host) catch &.{};
    }
    created += 1;
    if (std.c.getenv("WINS_MACHO_SECTRUST_LOG") != null) {
        std.debug.print("[sectrust] trust created={d} freed={d} certs={d}\n", .{ created, freed, st.certs.items.len });
    }
    regAdd(@intFromPtr(st));
    const ptr_bytes = std.mem.asBytes(&@as(usize, @intFromPtr(st)));
    const obj = cf.dataCreate(ptr_bytes.ptr, ptr_bytes.len) orelse return -108;
    out.?.* = obj;
    return 0;
}

pub fn trustSetVerifyDate(_: ?*anyopaque, _: ?*anyopaque) c_int {
    return 0;
}

pub fn trustEvaluate(trust: ?*anyopaque, err_out: ?*?*anyopaque) c_int {
    if (err_out) |e| e.* = null;
    const st = stateOf(trust) orelse return 0;
    if (st.certs.items.len == 0) return 0;
    const f = fns() orelse return 0;

    const leaf_in: [*]const u8 = st.certs.items[0].ptr;
    var leaf_p: ?[*]const u8 = leaf_in;
    var leaf_tmp: ?*anyopaque = null;
    const leaf = f.d2i_X509(&leaf_tmp, &leaf_p, @intCast(st.certs.items[0].len)) orelse return 0;

    const sk = f.@"OPENSSL_sk_new_null"();
    if (sk == null) {
        f.X509_free(leaf);
        return 0;
    }
    var idx: usize = 1;
    while (idx < st.certs.items.len) : (idx += 1) {
        var p: ?[*]const u8 = st.certs.items[idx].ptr;
        var tmp: ?*anyopaque = null;
        const x = f.d2i_X509(&tmp, &p, @intCast(st.certs.items[idx].len)) orelse continue;
        _ = f.@"OPENSSL_sk_push"(sk, x);
    }

    const store = caStore() orelse {
        f.@"OPENSSL_sk_free"(sk);
        f.X509_free(leaf);
        return 0;
    };
    const ctx = f.X509_STORE_CTX_new();
    var ok = false;
    if (ctx != null and f.X509_STORE_CTX_init(ctx, store, leaf, sk) == 1) {
        if (st.host.len > 0) {
            if (f.X509_STORE_CTX_get0_param(ctx)) |param| {
                const hz = std.heap.c_allocator.dupeZ(u8, st.host) catch null;
                if (hz) |h| {
                    _ = f.X509_VERIFY_PARAM_set1_host(param, h.ptr, 0);
                    std.heap.c_allocator.free(h);
                }
            }
        }
        ok = f.X509_verify_cert(ctx) == 1;
        if (ok) {
            if (f.X509_STORE_CTX_get1_chain(ctx)) |chain| {
                const n = f.@"OPENSSL_sk_num"(chain);
                var j: c_int = 0;
                while (j < n) : (j += 1) {
                    const x = f.@"OPENSSL_sk_value"(chain, j) orelse continue;
                    var len_out: ?[*]u8 = null;
                    const der_len = f.i2d_X509(x, &len_out);
                    if (der_len <= 0) continue;
                    const buf = std.heap.c_allocator.alloc(u8, @intCast(der_len)) catch continue;
                    var p: ?[*]u8 = buf.ptr;
                    if (f.i2d_X509(x, &p) == der_len) {
                        st.chain.append(std.heap.c_allocator, buf) catch std.heap.c_allocator.free(buf);
                    } else std.heap.c_allocator.free(buf);
                    f.X509_free(x);
                }
                f.@"OPENSSL_sk_free"(chain);
            }
        }
    }
    if (ctx != null) f.X509_STORE_CTX_free(ctx);
    f.ERR_clear_error();
    f.@"OPENSSL_sk_free"(sk);
    f.X509_free(leaf);
    return if (ok) 1 else 0;
}

pub fn trustCertCount(trust: ?*anyopaque) c_long {
    const st = stateOf(trust) orelse return 0;
    if (st.chain.items.len > 0) return @intCast(st.chain.items.len);
    return @intCast(st.certs.items.len);
}

pub fn trustCertAt(trust: ?*anyopaque, idx: c_long) ?*anyopaque {
    const st = stateOf(trust) orelse return null;
    const i: usize = @intCast(idx);
    const use_chain = st.chain.items.len > 0;
    const count = if (use_chain) st.chain.items.len else st.certs.items.len;
    if (i >= count) return null;
    while (st.chain_cf.items.len <= i) st.chain_cf.append(std.heap.c_allocator, null) catch return null;
    if (st.chain_cf.items[i]) |cached| return cached;
    const der = if (use_chain) st.chain.items[i] else st.certs.items[i];
    const obj = cf.dataCreate(der.ptr, der.len) orelse return null;
    st.chain_cf.items[i] = obj;
    return obj;
}

pub fn trustCopyCertificateChain(trust: ?*anyopaque) ?*anyopaque {
    const st = stateOf(trust) orelse return null;
    const n = if (st.chain.items.len > 0) st.chain.items.len else st.certs.items.len;
    if (n == 0) return null;
    const objs = std.heap.c_allocator.alloc(?*anyopaque, n) catch return null;
    defer std.heap.c_allocator.free(objs);
    var count: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        if (trustCertAt(trust, @intCast(i))) |c| {
            objs[count] = c;
            count += 1;
        }
    }
    if (count == 0) return null;
    return cf.arrayCreate(objs.ptr, count);
}

pub fn certGetTypeID() usize {
    return 4; // CFData type id; certs are CFData-backed
}
