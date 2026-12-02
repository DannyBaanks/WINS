//! Darwin x86_64 `struct termios` translation.
//!
//! Darwin and Linux disagree on the structure (72 B vs 60 B), on every flag
//! word, on the `c_cc` indices and on the speed encoding, so `tcgetattr` /
//! `tcsetattr` cannot be passed through. This module translates both ways and
//! keeps the unmapped delay bits out instead of silently corrupting them.
const std = @import("std");
const c = @cImport({
    @cInclude("termios.h");
});

pub const DarwinTermios = extern struct {
    c_iflag: u64,
    c_oflag: u64,
    c_cflag: u64,
    c_lflag: u64,
    c_cc: [20]u8,
    c_ispeed: u64,
    c_ospeed: u64,
};

comptime {
    std.debug.assert(@sizeOf(DarwinTermios) == 72);
    std.debug.assert(@sizeOf(c.struct_termios) == 60);
}

const BitPair = struct { darwin: u64, linux: u32 };

const IF = [_]BitPair{
    .{ .darwin = 0x1, .linux = 0x1 }, // IGNBRK
    .{ .darwin = 0x2, .linux = 0x2 }, // BRKINT
    .{ .darwin = 0x4, .linux = 0x4 }, // IGNPAR
    .{ .darwin = 0x8, .linux = 0x8 }, // PARMRK
    .{ .darwin = 0x10, .linux = 0x10 }, // INPCK
    .{ .darwin = 0x20, .linux = 0x20 }, // ISTRIP
    .{ .darwin = 0x40, .linux = 0x40 }, // INLCR
    .{ .darwin = 0x80, .linux = 0x80 }, // IGNCR
    .{ .darwin = 0x100, .linux = 0x100 }, // ICRNL
    .{ .darwin = 0x200, .linux = 0x200 }, // IXON
    .{ .darwin = 0x400, .linux = 0x400 }, // IXOFF
    .{ .darwin = 0x800, .linux = 0x800 }, // IXANY
    .{ .darwin = 0x2000, .linux = 0x2000 }, // IMAXBEL
    .{ .darwin = 0x4000, .linux = 0x4000 }, // IUTF8
};

const OF = [_]BitPair{
    .{ .darwin = 0x1, .linux = 0x1 }, // OPOST
    .{ .darwin = 0x2, .linux = 0x4 }, // ONLCR
    .{ .darwin = 0x10, .linux = 0x8 }, // OCRNL
    .{ .darwin = 0x20, .linux = 0x10 }, // ONOCR
    .{ .darwin = 0x40, .linux = 0x20 }, // ONLRET
    .{ .darwin = 0x80, .linux = 0x40 }, // OFILL
    .{ .darwin = 0x100, .linux = 0x80 }, // OFDEL
};

const CF = [_]BitPair{
    .{ .darwin = 0x100, .linux = 0x10 }, // CS6
    .{ .darwin = 0x200, .linux = 0x20 }, // CS7
    .{ .darwin = 0x300, .linux = 0x30 }, // CS8 (CSIZE)
    .{ .darwin = 0x400, .linux = 0x40 }, // CSTOPB
    .{ .darwin = 0x800, .linux = 0x80 }, // CREAD
    .{ .darwin = 0x1000, .linux = 0x100 }, // PARENB
    .{ .darwin = 0x2000, .linux = 0x200 }, // PARODD
    .{ .darwin = 0x4000, .linux = 0x400 }, // HUPCL
    .{ .darwin = 0x8000, .linux = 0x800 }, // CLOCAL
};

const LF = [_]BitPair{
    .{ .darwin = 0x1, .linux = 0x800 }, // ECHOKE
    .{ .darwin = 0x2, .linux = 0x10 }, // ECHOE
    .{ .darwin = 0x4, .linux = 0x20 }, // ECHOK
    .{ .darwin = 0x8, .linux = 0x8 }, // ECHO
    .{ .darwin = 0x10, .linux = 0x40 }, // ECHONL
    .{ .darwin = 0x20, .linux = 0x400 }, // ECHOPRT
    .{ .darwin = 0x40, .linux = 0x200 }, // ECHOCTL
    .{ .darwin = 0x80, .linux = 0x1 }, // ISIG
    .{ .darwin = 0x100, .linux = 0x2 }, // ICANON
    .{ .darwin = 0x400, .linux = 0x8000 }, // IEXTEN
    .{ .darwin = 0x800, .linux = 0x10000 }, // EXTPROC
    .{ .darwin = 0x40000000, .linux = 0x100 }, // TOSTOP
    .{ .darwin = 0x800000, .linux = 0x1000 }, // FLUSHO
    .{ .darwin = 0x20000000, .linux = 0x4000 }, // PENDIN
    .{ .darwin = 0x80000000, .linux = 0x80 }, // NOFLSH
};

fn translateBits(darwin: u64, table: []const BitPair) u32 {
    var out: u32 = 0;
    for (table) |p| {
        if ((darwin & p.darwin) != 0) out |= p.linux;
    }
    return out;
}

/// Darwin c_cc index -> Linux c_cc index, or null when Darwin has no analogue.
const cc_map = [20]?u8{
    4, // 0 VEOF
    11, // 1 VEOL
    16, // 2 VEOL2
    2, // 3 VERASE
    14, // 4 VWERASE
    3, // 5 VKILL
    12, // 6 VREPRINT
    null, // 7 unused
    0, // 8 VINTR
    1, // 9 VQUIT
    10, // 10 VSUSP
    null, // 11 VDSUSP
    8, // 12 VSTART
    9, // 13 VSTOP
    15, // 14 VLNEXT
    13, // 15 VDISCARD
    6, // 16 VMIN
    5, // 17 VTIME
    null, // 18 VSTATUS
    null, // 19 unused
};

const Baud = struct { darwin: u64, linux: c.speed_t };
const bauds = [_]Baud{
    .{ .darwin = 0, .linux = c.B0 },
    .{ .darwin = 50, .linux = c.B50 },
    .{ .darwin = 75, .linux = c.B75 },
    .{ .darwin = 110, .linux = c.B110 },
    .{ .darwin = 134, .linux = c.B134 },
    .{ .darwin = 150, .linux = c.B150 },
    .{ .darwin = 200, .linux = c.B200 },
    .{ .darwin = 300, .linux = c.B300 },
    .{ .darwin = 600, .linux = c.B600 },
    .{ .darwin = 1200, .linux = c.B1200 },
    .{ .darwin = 1800, .linux = c.B1800 },
    .{ .darwin = 2400, .linux = c.B2400 },
    .{ .darwin = 4800, .linux = c.B4800 },
    .{ .darwin = 9600, .linux = c.B9600 },
    .{ .darwin = 19200, .linux = c.B19200 },
    .{ .darwin = 38400, .linux = c.B38400 },
    .{ .darwin = 57600, .linux = c.B57600 },
    .{ .darwin = 115200, .linux = c.B115200 },
    .{ .darwin = 230400, .linux = c.B230400 },
};

pub fn linuxSpeed(darwin_speed: u64) c.speed_t {
    for (bauds) |b| if (b.darwin == darwin_speed) return b.linux;
    return c.B9600;
}

pub fn darwinSpeed(linux_speed: c.speed_t) u64 {
    for (bauds) |b| if (b.linux == linux_speed) return b.darwin;
    return 9600;
}

pub fn toLinux(dt: *const DarwinTermios) c.struct_termios {
    var lt: c.struct_termios = std.mem.zeroes(c.struct_termios);
    lt.c_iflag = translateBits(dt.c_iflag, &IF);
    lt.c_oflag = translateBits(dt.c_oflag, &OF);
    lt.c_cflag = translateBits(dt.c_cflag, &CF);
    lt.c_lflag = translateBits(dt.c_lflag, &LF);
    if ((dt.c_cflag & (0x10000 | 0x20000)) != 0) lt.c_cflag |= c.CRTSCTS;
    for (cc_map, 0..) |dst, dsrc| {
        if (dst) |d| lt.c_cc[d] = dt.c_cc[dsrc];
    }
    lt.c_ispeed = linuxSpeed(dt.c_ispeed);
    lt.c_ospeed = linuxSpeed(dt.c_ospeed);
    return lt;
}

pub fn toDarwin(lt: *const c.struct_termios) DarwinTermios {
    var dt: DarwinTermios = std.mem.zeroes(DarwinTermios);
    for (IF) |p| if ((lt.c_iflag & p.linux) != 0) {
        dt.c_iflag |= p.darwin;
    };
    for (OF) |p| if ((lt.c_oflag & p.linux) != 0) {
        dt.c_oflag |= p.darwin;
    };
    for (CF) |p| if ((lt.c_cflag & p.linux) != 0) {
        dt.c_cflag |= p.darwin;
    };
    for (LF) |p| if ((lt.c_lflag & p.linux) != 0) {
        dt.c_lflag |= p.darwin;
    };
    if ((lt.c_cflag & c.CRTSCTS) != 0) dt.c_cflag |= 0x10000 | 0x20000;
    for (cc_map, 0..) |dst, dsrc| {
        if (dst) |d| dt.c_cc[dsrc] = lt.c_cc[d];
    }
    dt.c_ispeed = darwinSpeed(lt.c_ispeed);
    dt.c_ospeed = darwinSpeed(lt.c_ospeed);
    return dt;
}

pub fn getAttr(fd: c_int, out: *DarwinTermios) c_int {
    var lt: c.struct_termios = undefined;
    if (c.tcgetattr(fd, &lt) != 0) return -1;
    out.* = toDarwin(&lt);
    return 0;
}

pub fn setAttr(fd: c_int, action: c_int, dt: *const DarwinTermios) c_int {
    var lt = toLinux(dt);
    return c.tcsetattr(fd, action, &lt);
}

// Darwin TCOOFF=1 TCOON=2 TCIOFF=3 TCION=4; Linux TCOOFF=0 TCOON=1 TCIOFF=2 TCION=3.
pub fn flow(fd: c_int, darwin_action: c_int) c_int {
    if (darwin_action < 1 or darwin_action > 4) return -1;
    return c.tcflow(fd, darwin_action - 1);
}

pub fn drain(fd: c_int) c_int {
    return c.tcdrain(fd);
}

pub fn sendBreak(fd: c_int, duration: c_int) c_int {
    return c.tcsendbreak(fd, duration);
}

// Darwin TCIFLUSH=1 TCOFLUSH=2 TCIOFLUSH=3; Linux TCIFLUSH=0 TCOFLUSH=1 TCIOFLUSH=2.
pub fn flush(fd: c_int, darwin_queue: c_int) c_int {
    if (darwin_queue < 1 or darwin_queue > 3) return -1;
    return c.tcflush(fd, darwin_queue - 1);
}
