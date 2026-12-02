//! Darwin socket ABI translation (AF_INET / AF_INET6).
//!
//! Darwin's `sockaddr_in`/`sockaddr_in6` carry a leading length byte and put the
//! family in the second byte, while Linux uses a 16-bit family at offset 0.
//! `AF_INET6` is 30 on Darwin and 10 on Linux. The addresses are converted in
//! both directions for bind/connect/accept/get{sock,peer}name/sendto/recvfrom;
//! other families are passed through unchanged.
const std = @import("std");

pub const DarwinSockaddrIn = extern struct {
    sin_len: u8,
    sin_family: u8,
    sin_port: u16,
    sin_addr: u32,
    sin_zero: [8]u8,
};

pub const DarwinSockaddrIn6 = extern struct {
    sin6_len: u8,
    sin6_family: u8,
    sin6_port: u16,
    sin6_flowinfo: u32,
    sin6_addr: [16]u8,
    sin6_scope_id: u32,
};

const LinuxSockaddrIn = extern struct {
    sin_family: u16,
    sin_port: u16,
    sin_addr: u32,
    sin_zero: [8]u8,
};

const LinuxSockaddrIn6 = extern struct {
    sin6_family: u16,
    sin6_port: u16,
    sin6_flowinfo: u32,
    sin6_addr: [16]u8,
    sin6_scope_id: u32,
};

comptime {
    std.debug.assert(@sizeOf(DarwinSockaddrIn) == 16);
    std.debug.assert(@sizeOf(DarwinSockaddrIn6) == 28);
    std.debug.assert(@sizeOf(LinuxSockaddrIn) == 16);
    std.debug.assert(@sizeOf(LinuxSockaddrIn6) == 28);
}

pub fn linuxFamily(darwin_family: c_int) c_int {
    return switch (darwin_family) {
        30 => 10, // AF_INET6
        else => darwin_family,
    };
}

pub fn darwinFamily(linux_family: c_int) c_int {
    return switch (linux_family) {
        10 => 30,
        else => linux_family,
    };
}

/// Copy a Darwin sockaddr into a Linux buffer. Returns the byte length to hand
/// to the kernel.
pub fn toLinux(dst: []u8, src: [*]const u8, len: usize) usize {
    if (len >= @sizeOf(DarwinSockaddrIn) and src[1] == 2) { // AF_INET
        const d: *DarwinSockaddrIn = @ptrCast(@alignCast(@constCast(src)));
        var l: LinuxSockaddrIn = .{
            .sin_family = 2,
            .sin_port = d.sin_port,
            .sin_addr = d.sin_addr,
            .sin_zero = .{0} ** 8,
        };
        @memcpy(dst[0..16], std.mem.asBytes(&l));
        return 16;
    }
    if (len >= @sizeOf(DarwinSockaddrIn6) and src[1] == 30) { // AF_INET6
        const d: *DarwinSockaddrIn6 = @ptrCast(@alignCast(@constCast(src)));
        var l: LinuxSockaddrIn6 = .{
            .sin6_family = 10,
            .sin6_port = d.sin6_port,
            .sin6_flowinfo = d.sin6_flowinfo,
            .sin6_addr = d.sin6_addr,
            .sin6_scope_id = d.sin6_scope_id,
        };
        @memcpy(dst[0..28], std.mem.asBytes(&l));
        return 28;
    }
    const n = @min(len, dst.len);
    @memcpy(dst[0..n], src[0..n]);
    return n;
}

/// Copy a Linux sockaddr back into the guest buffer, restoring Darwin's layout.
pub fn toDarwin(dst: [*]u8, src: []const u8, len: usize) usize {
    if (len >= @sizeOf(LinuxSockaddrIn) and src[0] == 2 and src[1] == 0) {
        const l: *const LinuxSockaddrIn = @ptrCast(@alignCast(src.ptr));
        var d: DarwinSockaddrIn = .{
            .sin_len = 16,
            .sin_family = 2,
            .sin_port = l.sin_port,
            .sin_addr = l.sin_addr,
            .sin_zero = .{0} ** 8,
        };
        @memcpy(dst[0..16], std.mem.asBytes(&d));
        return 16;
    }
    if (len >= @sizeOf(LinuxSockaddrIn6) and src[0] == 10 and src[1] == 0) {
        const l: *const LinuxSockaddrIn6 = @ptrCast(@alignCast(src.ptr));
        var d: DarwinSockaddrIn6 = .{
            .sin6_len = 28,
            .sin6_family = 30,
            .sin6_port = l.sin6_port,
            .sin6_flowinfo = l.sin6_flowinfo,
            .sin6_addr = l.sin6_addr,
            .sin6_scope_id = l.sin6_scope_id,
        };
        @memcpy(dst[0..28], std.mem.asBytes(&d));
        return 28;
    }
    const n = @min(len, @as(usize, 256));
    @memcpy(dst[0..n], src[0..n]);
    return n;
}

pub const max_sockaddr = 128;
