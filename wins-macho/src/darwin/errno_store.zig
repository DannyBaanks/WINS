//! Guest-visible Darwin errno. Thread-local, like Darwin's.
//!
//! Darwin and Linux number errno differently (EAGAIN 35 vs 11, EINPROGRESS 36
//! vs 115, ...). Shims record the translated value here; `__error()` returns a
//! pointer to it. Callers that read `__error()` per failure (C guests, Go <=
//! 1.25) work through `__error`; Go 1.26 caches the pointer and reads it
//! directly after every libc call, so every shim also clears it on entry and
//! records the translated errno on failure.
const std = @import("std");

extern "c" fn __errno_location() *c_int;

pub threadlocal var store: c_int = 0;

pub fn begin() void {
    store = 0;
}

pub fn note(rc: isize) void {
    if (rc < 0) {
        const le = __errno_location().*;
        store = linuxErrnoToDarwin(le);
        if (std.c.getenv("WINS_MACHO_ERRNO_LOG") != null) {
            std.debug.print("[note] linux={d} darwin={d}\n", .{ le, store });
        }
    }
}

pub fn ptr() *c_int {
    return &store;
}

pub fn linuxErrnoToDarwin(le: c_int) c_int {
    return switch (le) {
        11 => 35, // EAGAIN/EWOULDBLOCK
        35 => 11, // EDEADLK
        36 => 63, // ENAMETOOLONG
        39 => 66, // ENOTEMPTY
        40 => 62, // ELOOP
        42 => 91, // ENOMSG
        43 => 90, // EIDRM
        47 => 47, // EAFNOSUPPORT (same)
        48 => 48, // EADDRINUSE (same)
        49 => 49, // EADDRNOTAVAIL (same)
        50 => 50, // ENETDOWN (same)
        51 => 51, // ENETUNREACH (same)
        53 => 53, // ECONNABORTED (same)
        54 => 54, // ECONNRESET (same)
        56 => 56, // EISCONN (same)
        57 => 57, // ENOTCONN (same)
        60 => 60, // ETIMEDOUT (same)
        61 => 61, // ECONNREFUSED (same)
        62 => 60, // ETIME (linux 62)
        63 => 61, // ENOSR? (rare)
        65 => 65, // EHOSTUNREACH (same)
        97 => 47, // EAFNOSUPPORT is 47 on Darwin
        98 => 48, // EADDRINUSE
        99 => 49, // EADDRNOTAVAIL
        101 => 51, // ENETUNREACH
        103 => 56, // EISCONN? linux ECONNABORTED=103
        104 => 54, // ECONNRESET
        107 => 57, // ENOTCONN
        110 => 60, // ETIMEDOUT
        88 => 38, // ENOTSOCK
        111 => 61, // ECONNREFUSED
        113 => 65, // EHOSTUNREACH
        114 => 37, // EALREADY
        115 => 36, // EINPROGRESS
        else => le,
    };
}

