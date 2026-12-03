//! Minimal kqueue/kevent over Linux epoll, enough for Go's netpoll.
//!
//! Darwin's `kevent` carries (ident, filter, flags, fflags, data, udata); we map
//! EVFILT_READ/WRITE to EPOLLIN/EPOLLOUT, keep one epoll registration per fd and
//! translate ready events back into kevents. EVFILT_TIMER and other filters are
//! rejected with EV_ERROR so callers can see the gap instead of hanging.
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
const EPOLLET: u32 = 1 << 31;

const EPOLL_CTL_ADD: u32 = 1;
const EPOLL_CTL_DEL: u32 = 2;
const EPOLL_CTL_MOD: u32 = 3;

const MAX_FDS = 256;

const Registration = struct {
    fd: i32 = -1,
    events: u32 = 0,
    oneshot: bool = false,
    udata: ?*anyopaque = null,
    live: bool = false, // currently present in the kernel epoll set
};

const KqState = struct {
    regs: [MAX_FDS]Registration = [_]Registration{.{}} ** MAX_FDS,
};

// One kqueue per process is the common case (Go creates exactly one).
var state: KqState = .{};
var state_mutex: [64]u8 align(8) = .{0} ** 64;

extern "c" fn pthread_mutex_lock(m: *anyopaque) c_int;
extern "c" fn pthread_mutex_unlock(m: *anyopaque) c_int;

fn findReg(fd: i32) ?*Registration {
    for (&state.regs) |*r| if (r.fd == fd) return r;
    return null;
}

fn freeReg() ?*Registration {
    for (&state.regs) |*r| if (r.fd == -1) return r;
    return null;
}

fn epollErr(rc: usize) i32 {
    const sres: isize = @bitCast(rc);
    return if (sres < 0) @intCast(-sres) else 0;
}

fn apply(fd: i32, want: u32, add: bool, udata: ?*anyopaque) void {
    _ = pthread_mutex_lock(&state_mutex);
    defer _ = pthread_mutex_unlock(&state_mutex);
    var reg = findReg(fd);
    if (add) {
        if (reg == null) {
            reg = freeReg() orelse return;
            reg.?.fd = fd;
            reg.?.events = 0;
            reg.?.oneshot = false;
            reg.?.udata = null;
            reg.?.live = false;
        }
        if (udata != null) reg.?.udata = udata;
        if ((want & EPOLLONESHOT) != 0) reg.?.oneshot = true;
        const mask = want & ~@as(u32, EPOLLONESHOT);
        reg.?.events |= mask;
        var ev = linux.epoll_event{ .events = reg.?.events, .data = .{ .fd = fd } };
        // The fd may be new, previously registered, or reused after close; try
        // the operation the bookkeeping suggests and fall back on the errno.
        if (!reg.?.live) {
            const rc = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_ADD, fd, &ev);
            if (epollErr(rc) == 0) {
                reg.?.live = true;
            } else if (epollErr(rc) == 17) { // EEXIST
                const rc2 = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_MOD, fd, &ev);
                if (epollErr(rc2) == 0) reg.?.live = true;
            }
        } else {
            const rc = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_MOD, fd, &ev);
            if (epollErr(rc) == 0) {
                reg.?.live = true;
            } else if (epollErr(rc) == 2) { // ENOENT: stale bookkeeping
                const rc2 = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_ADD, fd, &ev);
                if (epollErr(rc2) == 0) reg.?.live = true;
            }
        }
    } else if (reg) |r| {
        r.events &= ~want;
        if (r.events == 0) {
            if (r.live) _ = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_DEL, fd, null);
            r.live = false;
            r.fd = -1;
        } else if (r.live) {
            var ev = linux.epoll_event{ .events = r.events, .data = .{ .fd = fd } };
            const rc = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_MOD, fd, &ev);
            if (epollErr(rc) != 0) {
                const rc2 = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_ADD, fd, &ev);
                if (epollErr(rc2) == 0) r.live = true;
            }
        }
    }
}

var kq_fd: i32 = -1;
var user_eventfd: i32 = -1;
var user_ident: usize = 0;
const MARKER: u64 = 0xFFFF_FFFF_FFFF_FFFE;

extern "c" fn __errno_location() *c_int;
extern "c" fn fcntl(fd: c_int, cmd: c_int, ...) c_int;

pub fn noteClosed(fd: c_int) void {
    if (fd == kq_fd) kq_fd = -1;
    if (fd == user_eventfd) user_eventfd = -1;
}

pub fn kqueueCreate() c_int {
    if (kq_fd >= 0) {
        // The guest may close the descriptor it was handed (CPython's kqueue
        // object finalizer does). Never hand back a closed fd.
        if (fcntl(kq_fd, 1) >= 0) return kq_fd; // F_GETFD
        kq_fd = -1;
        user_eventfd = -1;
    }
    const rc = linux.epoll_create1(0);
    const s: isize = @bitCast(rc);
    if (s < 0) {
        __errno_location().* = @intCast(-s);
        return -1;
    }
    kq_fd = @intCast(s);
    const efd = linux.eventfd(0, 0);
    const es: isize = @bitCast(efd);
    if (es < 0) {
        __errno_location().* = @intCast(-es);
        return -1;
    }
    user_eventfd = @intCast(es);
    var ev = linux.epoll_event{ .events = EPOLLIN, .data = .{ .u64 = MARKER } };
    _ = linux.epoll_ctl(@intCast(kq_fd), EPOLL_CTL_ADD, user_eventfd, &ev);
    return kq_fd;
}

fn udataFor(fd: i32) ?*anyopaque {
    _ = pthread_mutex_lock(&state_mutex);
    defer _ = pthread_mutex_unlock(&state_mutex);
    if (findReg(fd)) |r| return r.udata;
    return null;
}

fn filterToEpoll(filter: i16) ?u32 {
    return switch (filter) {
        EVFILT_READ => EPOLLIN,
        EVFILT_WRITE => EPOLLOUT,
        else => null,
    };
}

pub fn kevent(
    kq: c_int,
    changelist: ?[*]const Kevent,
    nchanges: c_int,
    eventlist: ?[*]Kevent,
    nevents: c_int,
    timeout: ?*const std.c.timespec,
) c_int {
    if (kq != kq_fd or kq < 0) {
        // A second kqueue is rare; refuse rather than share state silently.
        if (kq_fd < 0) _ = kqueueCreate();
        if (kq != kq_fd) return -1;
    }
    var errs: c_int = 0;
    if (nchanges > 0) {
        const list = changelist orelse return -1;
        var i: usize = 0;
        while (i < @as(usize, @intCast(nchanges))) : (i += 1) {
            const ch = list[i];
            if (ch.filter == EVFILT_USER) {
                if ((ch.flags & EV_ADD) != 0) user_ident = ch.ident;
                if ((ch.fflags & NOTE_TRIGGER) != 0 and user_eventfd >= 0) {
                    const one: [8]u8 = .{1,0,0,0,0,0,0,0};
                    _ = linux.write(user_eventfd, &one, 8);
                }
                if ((ch.flags & EV_DELETE) != 0) user_ident = 0;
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
            apply(@intCast(ch.ident), ev, (ch.flags & EV_ADD) != 0, ch.udata);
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
            _ = linux.read(user_eventfd, &drain, 8);
            if (out < max) {
                eventlist.?[out] = .{ .ident = user_ident, .filter = EVFILT_USER, .flags = 0, .fflags = NOTE_TRIGGER, .data = 0, .udata = null };
                out += 1;
            }
            continue;
        }
        const fd: i32 = pe.data.fd;
        const flags: u16 = if ((pe.events & (EPOLLERR | EPOLLHUP)) != 0) EV_EOF else 0;
        if ((pe.events & EPOLLIN) != 0) {
            eventlist.?[out] = .{ .ident = @intCast(fd), .filter = EVFILT_READ, .flags = flags, .fflags = 0, .data = 0, .udata = udataFor(fd) };
            out += 1;
        }
        if (out < max and (pe.events & EPOLLOUT) != 0) {
            eventlist.?[out] = .{ .ident = @intCast(fd), .filter = EVFILT_WRITE, .flags = flags, .fflags = 0, .data = 0, .udata = udataFor(fd) };
            out += 1;
        }
    }
    return @intCast(out + @as(usize, @intCast(errs)));
}
