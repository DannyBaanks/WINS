//! Darwin getmntinfo(3): enumerate mounts as an array of struct statfs (64-bit
//! inode layout) filled from the host's /proc/self/mounts + statvfs.
const std = @import("std");

const MAX_MOUNTS = 256;
const STATFS_SIZE = 2168;

pub const DarwinStatfs = extern struct {
    f_bsize: u32,
    f_iosize: i32,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]u32,
    f_owner: u32,
    f_type: u32,
    f_flags: u32,
    f_fssubtype: u32,
    f_fstypename: [16]u8,
    f_mntonname: [1024]u8,
    f_mntfromname: [1024]u8,
    f_reserved: [8]u32,
};
comptime {
    if (@sizeOf(DarwinStatfs) > STATFS_SIZE) @compileError("DarwinStatfs too large");
}

const LinuxStatvfs = extern struct {
    f_bsize: c_ulong,
    f_frsize: c_ulong,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: c_ulong,
    f_flag: c_ulong,
    f_namemax: c_ulong,
    __f_spare: [6]c_int,
};

extern "c" fn statvfs(path: [*:0]const u8, buf: *LinuxStatvfs) c_int;
extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn fgets(s: [*]u8, size: c_int, stream: *anyopaque) ?[*]u8;
extern "c" fn fclose(stream: *anyopaque) c_int;
extern "c" fn malloc(size: usize) ?*anyopaque;

var storage: ?[*]DarwinStatfs = null;

fn unescapeMnt(dst: []u8, src: []const u8) []const u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < src.len and n < dst.len - 1) {
        if (src[i] == '\\' and i + 4 <= src.len and src[i + 1] == '0' and src[i + 2] == '4' and src[i + 3] == '0') {
            dst[n] = ' ';
            n += 1;
            i += 4;
        } else {
            dst[n] = src[i];
            n += 1;
            i += 1;
        }
    }
    return dst[0..n];
}

fn setStr(dst: []u8, src: []const u8) void {
    @memset(dst, 0);
    const n = @min(src.len, dst.len - 1);
    @memcpy(dst[0..n], src[0..n]);
}

pub fn getmntinfo(out: ?*?[*]DarwinStatfs, _: c_int) callconv(.c) c_int {
    if (storage == null) {
        const p = malloc(MAX_MOUNTS * STATFS_SIZE) orelse return 0;
        storage = @ptrCast(@alignCast(p));
    }
    const arr = storage.?;
    var count: usize = 0;

    const f = fopen("/proc/self/mounts", "r") orelse return 0;
    defer _ = fclose(f);
    var line: [2048]u8 = undefined;
    while (fgets(&line, line.len, f)) |_| {
        if (count >= MAX_MOUNTS) break;
        const text = std.mem.sliceTo(&line, 0);
        var it = std.mem.tokenizeAny(u8, text, " \t\n");
        const dev = it.next() orelse continue;
        const raw_mnt = it.next() orelse continue;
        const fstype = it.next() orelse continue;
        var mnt_buf: [1024]u8 = undefined;
        const mnt = unescapeMnt(&mnt_buf, raw_mnt);

        var sfs: LinuxStatvfs = undefined;
        var mnt_z: [1025]u8 = undefined;
        const mn = @min(mnt.len, mnt_z.len - 1);
        @memcpy(mnt_z[0..mn], mnt[0..mn]);
        mnt_z[mn] = 0;
        const rc = statvfs(@ptrCast(&mnt_z), &sfs);
        if (rc != 0) continue;

        const e = &arr[count];
        e.* = std.mem.zeroes(DarwinStatfs);
        e.f_bsize = @intCast(@min(sfs.f_bsize, std.math.maxInt(u32)));
        e.f_iosize = @intCast(e.f_bsize);
        e.f_blocks = sfs.f_blocks;
        e.f_bfree = sfs.f_bfree;
        e.f_bavail = sfs.f_bavail;
        e.f_files = sfs.f_files;
        e.f_ffree = sfs.f_ffree;
        var flags: u32 = 0;
        if ((sfs.f_flag & 0x1) != 0) flags |= 0x00000001; // ST_RDONLY -> MNT_RDONLY
        if ((sfs.f_flag & 0x2) != 0) flags |= 0x00000008; // ST_NOSUID -> MNT_NOSUID
        if ((sfs.f_flag & 0x4) != 0) flags |= 0x00000010; // ST_NODEV -> MNT_NODEV
        if ((sfs.f_flag & 0x8) != 0) flags |= 0x00000020; // ST_NOEXEC -> MNT_NOEXEC
        e.f_flags = flags;
        setStr(&e.f_fstypename, fstype);
        setStr(&e.f_mntonname, mnt);
        setStr(&e.f_mntfromname, dev);
        count += 1;
    }
    if (out) |o| o.* = arr;
    return @intCast(count);
}
