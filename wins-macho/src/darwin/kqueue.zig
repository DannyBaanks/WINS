//! kqueue/kevent over Linux epoll.
//!
//! Darwin's `kevent` carries (ident, filter, flags, fflags, data, udata); we map
//! EVFILT_READ/WRITE to EPOLLIN/EPOLLOUT, keep one epoll registration per fd and
//! translate ready events back into kevents. EVFILT_TIMER and other filters are
//! rejected with EV_ERROR so callers can see the gap instead of hanging.
//!
//! A process may hold **several** kqueues (libuv creates one per loop and Node
//! has more than one). Each instance owns its epoll set, its eventfd and its
//! fd table; sharing them made one loop consume another loop's events, which
//! libuv resolves against its own `watchers` array and crashes.
const std = @import("std");
const linux = std.os.linux;

pub const Kevent = extern struct {
    ident: usize,
    filter: i16,
    flags: u16,
    fflags: u32,
    data: isize,
    udata: ?*anyopaque,
};

comptime {
    std.debug.assert(@sizeOf(Kevent) == 32);
}

pub const EVFILT_READ: i16 = -1;
pub const EVFILT_WRITE: i16 = -2;
pub const EVFILT_USER: i16 = -10;
pub const NOTE_TRIGGER: u32 = 0x0100_0000;

pub const EV_ADD: u16 = 0x0001;
pub const EV_DELETE: u16 = 0x0002;
pub const EV_ENABLE: u16 = 0x0004;
pub const EV_DISABLE: u16 = 0x0008;
pub const EV_ONESHOT: u16 = 0x0010;
pub const EV_CLEAR: u16 = 0x0020;
pub const EV_RECEIPT: u16 = 0x0040;
pub const EV_ERROR: u16 = 0x4000;
pub const EV_EOF: u16 = 0x8000;

const EPOLLIN: u32 = 0x001;
const EPOLLOUT: u32 = 0x004;
const EPOLLERR: u32 = 0x008;
const EPOLLHUP: u32 = 0x010;
const EPOLLONESHOT: u32 = 1 << 29;

const EPOLL_CTL_ADD: u32 = 1;
const EPOLL_CTL_DEL: u32 = 2;
const EPOLL_CTL_MOD: u32 = 3;

const MAX_FDS = 256;
const MAX_KQ = 8;
const MARKER: u64 = 0xFFFF_FFFF_FFFF_FFFE;

const Registration = struct {
    fd: i32 = -1,
    events: u32 = 0,
    oneshot: bool = false,
    udata: ?*anyopaque = null,
    live: bool = false, // currently present in the kernel epoll set
};

const KqInstance = struct {
    fd: i32 = -1,
    user_eventfd: i32 = -1,
    user_ident: usize = 0,
    regs: [MAX_FDS]Registration = [_]Registration{.{}} ** MAX_FDS,
    // Last udata the guest registered per fd (tombstone). Real kqueue keeps the
    // udata with the queued event even if the fd is later closed and its
    // bookkeeping deregistered; Go's netpoll digests such stale events via the
    // pollDesc fdseq tag. We need the same guarantee because our epoll backend
    // copies the event (fd+mask) and looks up udata separately afterwards.
    tomb: [MAX_FDS]?*anyopaque = [_]?*anyopaque{null} ** MAX_FDS,
    mutex: [64]u8 align(8) = .{0} ** 64,
};

var kqs: [MAX_KQ]KqInstance = [_]KqInstance{.{}} ** MAX_KQ;

extern "c" fn __errno_location() *c_int;
extern "c" fn fcntl(fd: c_int, cmd: c_int, ...) c_int;
extern "c" fn pthread_mutex_lock(m: *anyopaque) c_int;
extern "c" fn pthread_mutex_unlock(m: *anyopaque) c_int;

fn findKq(fd: c_int) ?*KqInstance {
    if (fd < 0) return null;
    for (&kqs) |*k| if (k.fd == fd) return k;
    return null;
}

fn findReg(inst: *KqInstance, fd: i32) ?*Registration {
    for (&inst.regs) |*r| if (r.fd == fd) return r;
    return null;
}

fn freeReg(inst: *KqInstance) ?*Registration {
    for (&inst.regs) |*r| if (r.fd == -1) return r;
    return null;
}

fn resetInstance(inst: *KqInstance) void {
    inst.fd = -1;
    inst.user_eventfd = -1;
    inst.user_ident = 0;
    for (&inst.regs) |*r| r.* = .{};
    for (&inst.tomb) |*t| t.* = null;
}

/// Pick a slot: free, or one whose kqueue fd the guest has closed.
fn claimInstance() ?*KqInstance {
    for (&kqs) |*k| if (k.fd == -1) return k;
    for (&kqs) |*k| {
        if (k.fd >= 0 and fcntl(k.fd, 1) < 0) { // F_GETFD
            resetInstance(k);
            return k;
        }
    }
    return null;
}

fn epollErr(rc: usize) i32 {
    const sres: isize = @bitCast(rc);
    return if (sres < 0) @intCast(-sres) else 0;
}

pub fn noteClosed(fd: c_int) void {
    for (&kqs) |*k| {
        if (k.fd == fd) {
            if (k.user_eventfd >= 0) _ = fcntl(k.user_eventfd, 0); // keep the number
            resetInstance(k);
            continue;
        }
        if (k.user_eventfd == fd) k.user_eventfd = -1;
        if (k.fd >= 0) {
            if (findReg(k, fd)) |r| {
                r.fd = -1;
                r.events = 0;
                r.live = false;
            }
        }
    }
}

pub fn kqueueCreate() c_int {
    const inst = claimInstance() orelse {
        __errno_location().* = 24; // EMFILE
        return -1;
    };
    const rc = linux.epoll_create1(0);
    const s: isize = @bitCast(rc);
    if (s < 0) {
        __errno_location().* = @intCast(-s);
        return -1;
    }
    inst.fd = @intCast(s);
    // EFD_NONBLOCK is load-bearing: kevent()'s marker drain reads this fd
    // after epoll handed the same wake to a second concurrent netpoll call.
    // Level-triggered epoll broadcasts one NOTE_TRIGGER to EVERY waiting
    // kevent; the first drain consumes the counter, and a blocking eventfd
    // would park the second drain forever (LOST-DELIVERY hang: wchan
    // do_wait_intr_irq, eventfd-count 0, no thread left in ep_poll, hunter
    // go-netpoll 2026-12-11). A losing drain must fail fast with EAGAIN.
    const efd = linux.eventfd(0, linux.EFD.NONBLOCK);
    const es: isize = @bitCast(efd);
    if (es < 0) {
        _ = linux.close(inst.fd);
        inst.fd = -1;
        __errno_location().* = @intCast(-es);
        return -1;
    }
    inst.user_eventfd = @intCast(es);
    var ev = linux.epoll_event{ .events = EPOLLIN, .data = .{ .u64 = MARKER } };
    _ = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_ADD, inst.user_eventfd, &ev);
    if (std.c.getenv("WINS_MACHO_KEVENT_LOG") != null) {
        std.debug.print("[kq] create fd={d} eventfd={d}\n", .{ inst.fd, inst.user_eventfd });
    }
    return inst.fd;
}

fn udataFor(inst: *KqInstance, fd: i32) ?*anyopaque {
    _ = pthread_mutex_lock(&inst.mutex);
    defer _ = pthread_mutex_unlock(&inst.mutex);
    if (findReg(inst, fd)) |r| return r.udata;
    // Stale event: the fd's registration was wiped (noteClosed, from a
    // concurrent close on another thread) between epoll_wait's copy-out and
    // this emission. Deliver the guest's last registered udata so the guest
    // decodes its own tagged pointer and discards the event exactly as on
    // real darwin (stale-pollDesc fdseq check). Never emit null for an fd the
    // guest registered: null decodes as pd=nil inside the guest's netpoll.
    const idx: usize = @as(usize, @as(u32, @bitCast(fd))) & (MAX_FDS - 1);
    return inst.tomb[idx];
}

fn filterToEpoll(filter: i16) ?u32 {
    return switch (filter) {
        EVFILT_READ => EPOLLIN,
        EVFILT_WRITE => EPOLLOUT,
        else => null,
    };
}

fn apply(inst: *KqInstance, fd: i32, want: u32, add: bool, udata: ?*anyopaque) void {
    if (std.c.getenv("WINS_MACHO_KEVENT_LOG") != null) {
        const udp: usize = if (udata) |u| @intFromPtr(u) else 0;
        std.debug.print("[kq.apply] fd={d} add={} want=0x{x} udata=0x{x}\n", .{ fd, add, want, udp });
    }
    _ = pthread_mutex_lock(&inst.mutex);
    defer _ = pthread_mutex_unlock(&inst.mutex);
    var reg = findReg(inst, fd);
    if (add) {
        if (reg == null) {
            reg = freeReg(inst) orelse return;
            reg.?.fd = fd;
            reg.?.events = 0;
            reg.?.oneshot = false;
            reg.?.udata = null;
            reg.?.live = false;
        }
        if (udata) |u| {
            reg.?.udata = u;
            // Tombstone write (held under inst.mutex): last udata ever
            // registered for this fd, used by udataFor to survive races where
            // a concurrent close wipes the registration between epoll_wait's
            // copy-out and the emission of an already-queued event.
            const idx: usize = @as(usize, @as(u32, @bitCast(fd))) & (MAX_FDS - 1);
            inst.tomb[idx] = u;
        }
        if ((want & EPOLLONESHOT) != 0) reg.?.oneshot = true;
        const mask = want & ~@as(u32, EPOLLONESHOT);
        reg.?.events |= mask;
        var ev = linux.epoll_event{ .events = reg.?.events, .data = .{ .fd = fd } };
        // The fd may be new, previously registered, or reused after close; try
        // the operation the bookkeeping suggests and fall back on the errno.
        if (!reg.?.live) {
            const rc = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_ADD, fd, &ev);
            if (epollErr(rc) == 0) {
                reg.?.live = true;
            } else if (epollErr(rc) == 17) { // EEXIST
                const rc2 = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_MOD, fd, &ev);
                if (epollErr(rc2) == 0) reg.?.live = true;
            }
        } else {
            const rc = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_MOD, fd, &ev);
            if (epollErr(rc) == 0) {
                reg.?.live = true;
            } else if (epollErr(rc) == 2) { // ENOENT: stale bookkeeping
                const rc2 = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_ADD, fd, &ev);
                if (epollErr(rc2) == 0) reg.?.live = true;
            }
        }
    } else if (reg) |r| {
        r.events &= ~want;
        if (r.events == 0) {
            if (r.live) _ = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_DEL, fd, null);
            r.live = false;
            r.fd = -1;
        } else if (r.live) {
            var ev = linux.epoll_event{ .events = r.events, .data = .{ .fd = fd } };
            const rc = linux.epoll_ctl(@intCast(inst.fd), EPOLL_CTL_MOD, fd, &ev);
            if (epollErr(rc) == 0) r.live = true;
        }
    }
}

pub fn kevent(
    kq: c_int,
    changelist: ?[*]const Kevent,
    nchanges: c_int,
    eventlist: ?[*]Kevent,
    nevents: c_int,
    timeout: ?*const std.c.timespec,
) c_int {
    const inst = findKq(kq) orelse {
        __errno_location().* = 9; // EBADF
        return -1;
    };
    var errs: c_int = 0;
    if (nchanges > 0) {
        const list = changelist orelse return -1;
        var i: usize = 0;
        while (i < @as(usize, @intCast(nchanges))) : (i += 1) {
            const ch = list[i];
            if (ch.filter == EVFILT_USER) {
                if (std.c.getenv("WINS_MACHO_KEVENT_LOG") != null) {
                    std.debug.print("[kq.user] ident=0x{x} flags=0x{x} fflags=0x{x} eventfd={d} user_ident=0x{x}\n", .{ ch.ident, ch.flags, ch.fflags, inst.user_eventfd, inst.user_ident });
                }
                if ((ch.flags & EV_ADD) != 0) inst.user_ident = ch.ident;
                if ((ch.fflags & NOTE_TRIGGER) != 0 and inst.user_eventfd >= 0) {
                    const one: [8]u8 = .{ 1, 0, 0, 0, 0, 0, 0, 0 };
                    _ = linux.write(inst.user_eventfd, &one, 8);
                }
                if ((ch.flags & EV_DELETE) != 0) inst.user_ident = 0;
                continue;
            }
            const want = filterToEpoll(ch.filter);
            if (want == null) {
                errs += 1;
                if (eventlist) |el| {
                    if (i < @as(usize, @intCast(nevents))) {
                        el[i] = ch;
                        el[i].flags |= EV_ERROR;
                        el[i].data = 22; // EINVAL
                    }
                }
                continue;
            }
            var ev = want.?;
            if ((ch.flags & EV_ONESHOT) != 0) ev |= EPOLLONESHOT;
            // Level-triggered on purpose: kqueue is level-triggered, and EPOLLET
            // loses readiness that happens between connect() and EPOLL_CTL_ADD
            // (Go re-dials then waits forever on a writable socket).
            apply(inst, @intCast(ch.ident), ev, (ch.flags & EV_ADD) != 0, ch.udata);
        }
    }
    if (errs > 0 and (changelist == null or (changelist.?[0].flags & EV_RECEIPT) != 0)) {
        return errs;
    }
    if (nevents <= 0 or eventlist == null) return errs;

    var ms: c_int = -1;
    if (timeout) |ts| {
        const total = ts.sec * 1000 + @divTrunc(ts.nsec, 1_000_000);
        ms = if (total > std.math.maxInt(c_int)) std.math.maxInt(c_int) else @intCast(total);
        if (ts.sec == 0 and ts.nsec == 0) ms = 0;
    }
    var ep_events: [64]linux.epoll_event = undefined;
    const max = @min(@as(usize, @intCast(nevents)), ep_events.len);
    const nrc = linux.epoll_wait(kq, &ep_events, @intCast(max), ms);
    const ns: isize = @bitCast(nrc);
    if (ns < 0) return -1;

    var out: usize = 0;
    for (ep_events[0..@intCast(ns)]) |pe| {
        if (pe.data.u64 == MARKER) {
            var drain: [8]u8 = undefined;
            _ = linux.read(inst.user_eventfd, &drain, 8);
            if (out < max) {
                eventlist.?[out] = .{ .ident = inst.user_ident, .filter = EVFILT_USER, .flags = 0, .fflags = NOTE_TRIGGER, .data = 0, .udata = null };
                out += 1;
            }
            continue;
        }
        const fd: i32 = pe.data.fd;
        const flags: u16 = if ((pe.events & (EPOLLERR | EPOLLHUP)) != 0) EV_EOF else 0;
        const ud = udataFor(inst, fd);
        if (std.c.getenv("WINS_MACHO_KEVENT_LOG") != null) {
            const udp: usize = if (ud) |u| @intFromPtr(u) else 0;
            std.debug.print("[kevent] fd={d} epoll=0x{x} udata=0x{x}\n", .{ fd, pe.events, udp });
        }
        if ((pe.events & EPOLLIN) != 0) {
            eventlist.?[out] = .{ .ident = @intCast(fd), .filter = EVFILT_READ, .flags = flags, .fflags = 0, .data = 0, .udata = ud };
            out += 1;
        }
        if (out < max and (pe.events & EPOLLOUT) != 0) {
            eventlist.?[out] = .{ .ident = @intCast(fd), .filter = EVFILT_WRITE, .flags = flags, .fflags = 0, .data = 0, .udata = ud };
            out += 1;
        }
    }
    return @intCast(out + @as(usize, @intCast(errs)));
}
