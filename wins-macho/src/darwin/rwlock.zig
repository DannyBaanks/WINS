//! Darwin `pthread_rwlock_t` on top of glibc.
//!
//! Two incompatibilities force a shadow object: Darwin's lock is 200 bytes and
//! its static initializer carries a signature word, while glibc expects a
//! zeroed 56-byte `pthread_rwlock_t`. Passing the guest pointer through makes
//! glibc wait forever on the signature. Each guest pointer gets a glibc lock in
//! a small side table (created on init or lazily on first use).
const std = @import("std");

extern "c" fn pthread_rwlock_init(lock: *anyopaque, attr: ?*const anyopaque) c_int;
extern "c" fn pthread_rwlock_destroy(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_rdlock(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_wrlock(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_unlock(lock: *anyopaque) c_int;

const MAX_LOCKS = 512;
const LOCK_SPACE = 64;

const Slot = struct {
    guest: ?*anyopaque = null,
    space: [LOCK_SPACE]u8 align(8) = undefined,
    live: bool = false,
};

var slots: [MAX_LOCKS]Slot = [_]Slot{.{}} ** MAX_LOCKS;
var table_mutex: [64]u8 align(8) = .{0} ** 64;

extern "c" fn pthread_mutex_lock(m: *anyopaque) c_int;
extern "c" fn pthread_mutex_unlock(m: *anyopaque) c_int;

fn slotFor(guest: *anyopaque) ?*Slot {
    _ = pthread_mutex_lock(&table_mutex);
    defer _ = pthread_mutex_unlock(&table_mutex);

    for (&slots) |*s| {
        if (s.live and s.guest == guest) return s;
    }
    for (&slots) |*s| {
        if (!s.live) {
            s.guest = guest;
            s.live = true;
            if (pthread_rwlock_init(&s.space, null) != 0) {
                s.live = false;
                return null;
            }
            return s;
        }
    }
    return null;
}

fn slotExisting(guest: *anyopaque) ?*Slot {
    _ = pthread_mutex_lock(&table_mutex);
    defer _ = pthread_mutex_unlock(&table_mutex);
    for (&slots) |*s| {
        if (s.live and s.guest == guest) return s;
    }
    return null;
}

pub fn init(guest: *anyopaque, attr: ?*const anyopaque) c_int {
    _ = attr; // Darwin rwlock attributes are not translated
    _ = slotFor(guest) orelse return 12; // ENOMEM
    return 0;
}

pub fn destroy(guest: *anyopaque) c_int {
    const s = slotExisting(guest) orelse return 0;
    const rc = pthread_rwlock_destroy(&s.space);
    _ = pthread_mutex_lock(&table_mutex);
    s.live = false;
    s.guest = null;
    _ = pthread_mutex_unlock(&table_mutex);
    return rc;
}

pub fn rdlock(guest: *anyopaque) c_int {
    const s = slotFor(guest) orelse return 12;
    return pthread_rwlock_rdlock(&s.space);
}

pub fn wrlock(guest: *anyopaque) c_int {
    const s = slotFor(guest) orelse return 12;
    return pthread_rwlock_wrlock(&s.space);
}

pub fn unlock(guest: *anyopaque) c_int {
    const s = slotExisting(guest) orelse return 0;
    return pthread_rwlock_unlock(&s.space);
}
