const std = @import("std");
const trace = @import("../runtime/trace.zig");
const stats = @import("../runtime/stats.zig");
const signals = @import("../runtime/signals.zig");
const evidence = @import("../runtime/evidence.zig");
const fs_shim = @import("filesystem.zig");
const objc_shim = @import("objc.zig");
const foundation = @import("foundation.zig");
const swift_shim = @import("swift.zig");
const dispatch_shim = @import("dispatch.zig");
const libcxx = @import("libcxx.zig");
const termios_shim = @import("termios.zig");
const cf = @import("corefoundation.zig");
const rwlock_shim = @import("rwlock.zig");
const sectrust = @import("sectrust.zig");
const errno = @import("errno_store.zig");
pub const linuxErrnoToDarwin = errno.linuxErrnoToDarwin;
const mounts_shim = @import("mounts.zig");
const sock = @import("socket.zig");
const kq = @import("kqueue.zig");
const unwind_shim = @import("unwind.zig");
const c_pwd = @cImport({
    @cInclude("pwd.h");
});

pub const ShimStatus = enum {
    NATIVE_MAPPING,
    THIN_SHIM,
    REIMPLEMENTED,
    STUB_FOR_PROBE_ONLY,
    APPLE_REQUIRED,
    UNKNOWN,
};

pub const ShimEntry = struct {
    darwin_symbol: []const u8,
    linux_equiv: []const u8,
    status: ShimStatus,
    address: usize,
};

// External Linux glibc symbols (System V AMD64 ABI)
extern "c" fn write(fd: c_int, buf: ?*const anyopaque, count: usize) isize;
extern "c" fn read(fd: c_int, buf: ?*anyopaque, count: usize) isize;
extern "c" fn close(fd: c_int) c_int;
extern "c" fn malloc(size: usize) ?*anyopaque;
extern "c" fn calloc(nmemb: usize, size: usize) ?*anyopaque;
extern "c" fn realloc(ptr: ?*anyopaque, size: usize) ?*anyopaque;
extern "c" fn free(ptr: ?*anyopaque) void;
extern "c" fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern "c" fn puts(s: [*:0]const u8) c_int;
extern "c" fn putchar(c: c_int) c_int;
extern "c" fn ceil(x: f64) f64;
extern "c" fn posix_memalign(memptr: *?*anyopaque, alignment: usize, size: usize) c_int;
extern "c" fn printf(fmt: [*:0]const u8, ...) c_int;
extern "c" fn fprintf(stream: *anyopaque, fmt: [*:0]const u8, ...) c_int;
extern "c" fn snprintf(str: [*]u8, size: usize, fmt: [*:0]const u8, ...) c_int;
extern "c" fn strlen(s: [*:0]const u8) usize;
extern "c" fn strcmp(s1: [*:0]const u8, s2: [*:0]const u8) c_int;
extern "c" fn memcpy(dst: *anyopaque, src: *const anyopaque, n: usize) *anyopaque;
extern "c" fn memmove(dst: *anyopaque, src: *const anyopaque, n: usize) *anyopaque;
extern "c" fn memcmp(s1: *const anyopaque, s2: *const anyopaque, n: usize) c_int;
extern "c" fn memset(s: *anyopaque, c: c_int, n: usize) *anyopaque;
extern "c" fn getpid() c_int;
extern "c" fn exit(status: c_int) noreturn;
extern "c" fn _exit(status: c_int) noreturn;
extern "c" fn abort() noreturn;
extern "c" fn __errno_location() *c_int;
extern "c" fn clock_gettime(clk_id: c_int, tp: *std.c.timespec) c_int;
extern "c" fn pthread_create(thread: *usize, attr: ?*const anyopaque, start_routine: *const anyopaque, arg: ?*anyopaque) c_int;
extern "c" fn pthread_join(thread: usize, retval: ?*?*anyopaque) c_int;
extern "c" fn pthread_self() usize;
extern "c" fn pthread_mutex_init(mutex: *anyopaque, attr: ?*const anyopaque) c_int;
extern "c" fn pthread_mutex_lock(mutex: *anyopaque) c_int;
extern "c" fn pthread_mutex_trylock(mutex: *anyopaque) c_int;
extern "c" fn pthread_mutex_unlock(mutex: *anyopaque) c_int;
extern "c" fn pthread_mutex_destroy(mutex: *anyopaque) c_int;
extern "c" fn pthread_mutexattr_init(attr: *anyopaque) c_int;
extern "c" fn pthread_mutexattr_destroy(attr: *anyopaque) c_int;
extern "c" fn pthread_mutexattr_settype(attr: *anyopaque, kind: c_int) c_int;
extern "c" fn malloc_usable_size(ptr: ?*anyopaque) usize;
extern "c" fn pread(fd: c_int, buf: *anyopaque, count: usize, offset: i64) isize;
extern "c" fn pwrite(fd: c_int, buf: *const anyopaque, count: usize, offset: i64) isize;
extern "c" fn fsync(fd: c_int) c_int;
extern "c" fn ftruncate(fd: c_int, length: i64) c_int;
extern "c" fn flock(fd: c_int, operation: c_int) c_int;
extern "c" fn rmdir(path: [*:0]const u8) c_int;
extern "c" fn symlink(target: [*:0]const u8, linkpath: [*:0]const u8) c_int;
extern "c" fn getuid() u32;
extern "c" fn geteuid() u32;
extern "c" fn nanosleep(req: *const std.c.timespec, rem: ?*std.c.timespec) c_int;
extern "c" fn utimes(filename: [*:0]const u8, times: ?*const [2]LinuxTimeval) c_int;
extern "c" fn futimes(fd: c_int, times: ?*const [2]LinuxTimeval) c_int;
extern "c" fn getrusage(who: c_int, usage: *LinuxRusage) c_int;
extern "c" fn ioctl(fd: c_int, request: c_ulong, ...) c_int;
extern "c" fn sqrt(x: f64) f64;
extern "c" fn trunc(x: f64) f64;
extern "c" fn strcspn(s: [*:0]const u8, reject: [*:0]const u8) usize;
extern "c" fn atof(nptr: [*:0]const u8) f64;
extern "c" fn strtoll(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) c_longlong;
extern "c" fn fdopen(fd: c_int, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn open(path: [*:0]const u8, oflag: c_int, ...) c_int;
extern "c" fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn fclose(stream: *anyopaque) c_int;
extern "c" fn fread(ptr: *anyopaque, size: usize, nmemb: usize, stream: *anyopaque) usize;
extern "c" fn fwrite(ptr: *const anyopaque, size: usize, nmemb: usize, stream: *anyopaque) usize;
extern "c" fn fflush(stream: ?*anyopaque) c_int;
extern "c" fn fseek(stream: *anyopaque, offset: c_long, whence: c_int) c_int;
extern "c" fn ftell(stream: *anyopaque) c_long;
extern "c" fn fgets(s: [*]u8, size: c_int, stream: *anyopaque) ?[*]u8;
extern "c" fn isatty(fd: c_int) c_int;
extern "c" fn access(path: [*:0]const u8, amode: c_int) c_int;
extern "c" fn getcwd(buf: [*]u8, size: usize) ?[*]u8;
extern "c" fn chdir(path: [*:0]const u8) c_int;
extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;
extern "c" fn usleep(usec: u32) c_int;
extern "c" fn sleep(seconds: c_uint) c_uint;
extern "c" fn sysconf(name: c_int) c_long;
extern "c" fn atoi(nptr: [*:0]const u8) c_int;
extern "c" fn strchr(s: [*:0]const u8, c: c_int) ?[*:0]const u8;
extern "c" fn strrchr(s: [*:0]const u8, c: c_int) ?[*:0]const u8;
extern "c" fn strstr(haystack: [*:0]const u8, needle: [*:0]const u8) ?[*:0]const u8;
extern "c" fn strtok(str: ?[*:0]u8, delim: [*:0]const u8) ?[*:0]u8;
extern "c" fn strtoul(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) c_ulong;
extern "c" fn strcasecmp(s1: [*:0]const u8, s2: [*:0]const u8) c_int;
extern "c" fn strcoll(s1: [*:0]const u8, s2: [*:0]const u8) c_int;
extern "c" fn strcpy(dst: [*]u8, src: [*:0]const u8) [*]u8;
extern "c" fn strncpy(dst: [*]u8, src: [*:0]const u8, n: usize) [*]u8;
extern "c" fn strncmp(s1: [*:0]const u8, s2: [*:0]const u8, n: usize) c_int;
extern "c" fn memchr(s: *const anyopaque, c: c_int, n: usize) ?*const anyopaque;
extern "c" fn qsort(base: *anyopaque, nmemb: usize, size: usize, compar: *const anyopaque) void;
extern "c" fn fputc(c: c_int, stream: *anyopaque) c_int;
extern "c" fn fputs(s: [*:0]const u8, stream: *anyopaque) c_int;
extern "c" fn mbstowcs(pwcs: ?[*]u32, s: [*:0]const u8, n: usize) usize;
extern "c" fn time(tloc: ?*i64) i64;
extern "c" fn localtime(timep: *const i64) ?*anyopaque;
extern "c" fn strftime(s: [*]u8, max: usize, format: [*:0]const u8, tm: *const anyopaque) usize;
extern "c" fn setlocale(category: c_int, locale: ?[*:0]const u8) ?[*:0]u8;
extern "c" fn gethostname(name: [*]u8, len: usize) c_int;
extern "c" fn readlink(path: [*:0]const u8, buf: [*]u8, bufsiz: usize) isize;
extern "c" fn realpath(path: [*:0]const u8, resolved_path: ?[*]u8) ?[*]u8;
extern "c" fn nl_langinfo(item: c_int) [*:0]u8;
extern "c" fn sprintf(str: [*]u8, fmt: [*:0]const u8, ...) c_int;
extern "c" fn vsprintf(str: [*]u8, fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn vsnprintf(str: [*]u8, size: usize, fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn vfprintf(stream: *anyopaque, fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn sscanf(str: [*:0]const u8, fmt: [*:0]const u8, ...) c_int;
extern "c" fn getgrgid(gid: u32) ?*anyopaque;
extern "c" fn fileno(stream: *anyopaque) c_int;
extern "c" fn dirfd(dirp: *anyopaque) c_int;
extern "c" fn fdatasync(fd: c_int) c_int;
extern "c" fn frexpl(x: c_longdouble, exp: *c_int) c_longdouble;
extern "c" fn ldexpl(x: c_longdouble, exp: c_int) c_longdouble;
extern "c" fn ftello(stream: *anyopaque) c_longlong;
extern "c" fn futimens(fd: c_int, times: ?*const [2]std.c.timespec) c_int;
extern "c" fn utimensat(dirfd: c_int, path: [*:0]const u8, times: ?*const [2]std.c.timespec, flags: c_int) c_int;
extern "c" fn unlinkat(dirfd: c_int, path: [*:0]const u8, flags: c_int) c_int;
extern "c" fn __fpurge(stream: *anyopaque) void;
extern "c" fn rand() c_int;
extern "c" fn __strncpy_chk(dst: [*]u8, src: [*:0]const u8, len: usize, dstlen: usize) [*]u8;
extern "c" fn __strncat_chk(dst: [*:0]u8, src: [*:0]const u8, len: usize, dstlen: usize) [*:0]u8;
extern "c" fn basename(path: [*:0]u8) [*:0]u8;
extern "c" fn endpwent() void;
extern "c" fn setpwent() void;
extern "c" fn getpwent() ?*anyopaque;
extern "c" fn execlp(file: [*:0]const u8, arg: ?[*:0]const u8, ...) c_int;
extern "c" fn faccessat(dirfd: c_int, path: [*:0]const u8, mode: c_int, flags: c_int) c_int;
extern "c" fn fpathconf(fd: c_int, name: c_int) c_long;
extern "c" fn creat(path: [*:0]const u8, mode: c_uint) c_int;
extern "c" fn poll(fds: ?*anyopaque, nfds: c_ulong, timeout: c_int) c_int;
extern "c" fn strsignal(sig: c_int) ?[*:0]u8;
extern "c" fn ttyname(fd: c_int) ?[*:0]u8;
extern "c" fn uname(buf: *anyopaque) c_int;
extern "c" fn getpgrp() c_int;
extern "c" fn tcgetpgrp(fd: c_int) c_int;
extern "c" fn tcsetpgrp(fd: c_int, pgrp: c_int) c_int;
extern "c" fn mblen(s: ?[*]const u8, n: usize) c_int;
extern "c" fn mbtowc(pwc: ?*c_int, s: ?[*]const u8, n: usize) c_int;
extern "c" fn wctomb(s: ?[*]u8, wc: c_int) c_int;
extern "c" fn wcstombs(dst: ?[*]u8, src: ?[*:0]const c_int, n: usize) usize;
extern "c" fn getline(lineptr: *?[*:0]u8, n: *usize, stream: *anyopaque) isize;
extern "c" fn __cxa_thread_atexit_impl(func: *const fn (?*anyopaque) callconv(.c) void, arg: ?*anyopaque, dso: ?*anyopaque) c_int;
extern "c" fn getlogin_r(name: [*]u8, len: usize) c_int;
extern "c" fn getentropy(buf: *anyopaque, len: usize) c_int;
extern "c" fn getpwnam_r(name: [*:0]const u8, pwd: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) c_int;
extern "c" fn getpwuid_r(uid: u32, pwd: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) c_int;
extern "c" fn mkstemps(template: [*:0]u8, suffixlen: c_int) c_int;
extern "c" fn mprotect(addr: *anyopaque, len: usize, prot: c_int) c_int;
extern "c" fn putenv(string: [*:0]u8) c_int;
extern "c" fn atol(nptr: [*:0]const u8) c_long;
extern "c" fn getaddrinfo(node: ?[*:0]const u8, service: ?[*:0]const u8, hints: ?*const LinuxAddrinfo, res: *?*LinuxAddrinfo) c_int;
extern "c" fn freeaddrinfo(res: ?*LinuxAddrinfo) void;
extern "c" fn rewinddir(dirp: *anyopaque) void;
extern "c" fn posix_spawn_file_actions_init(actions: *anyopaque) c_int;
extern "c" fn posix_spawn_file_actions_destroy(actions: *anyopaque) c_int;
extern "c" fn posix_spawn_file_actions_addopen(actions: *anyopaque, fd: c_int, path: [*:0]const u8, oflag: c_int, mode: c_uint) c_int;
extern "c" fn posix_spawn_file_actions_addclose(actions: *anyopaque, fd: c_int) c_int;
extern "c" fn posix_spawn_file_actions_adddup2(actions: *anyopaque, fd: c_int, newfd: c_int) c_int;
extern "c" fn strpbrk(s: [*:0]const u8, accept: [*:0]const u8) ?[*:0]u8;
extern "c" fn iconv_open(tocode: [*:0]const u8, fromcode: [*:0]const u8) ?*anyopaque;
extern "c" fn iconv(cd: ?*anyopaque, inbuf: ?*[*]u8, inbytesleft: ?*usize, outbuf: ?*[*]u8, outbytesleft: ?*usize) usize;
extern "c" fn iconv_close(cd: ?*anyopaque) c_int;
extern "c" fn srand(seed: c_uint) void;
extern "c" fn ferror(stream: *anyopaque) c_int;
extern "c" fn feof(stream: *anyopaque) c_int;
extern "c" fn clearerr(stream: *anyopaque) void;
extern "c" fn fgetc(stream: *anyopaque) c_int;
extern "c" fn ungetc(c: c_int, stream: *anyopaque) c_int;
extern "c" fn rewind(stream: *anyopaque) void;
extern "c" fn setbuf(stream: *anyopaque, buf: ?[*]u8) void;
extern "c" fn perror(s: ?[*:0]const u8) void;
extern "c" fn remove(path: [*:0]const u8) c_int;
extern "c" fn strdup(s: [*:0]const u8) ?[*:0]u8;
extern "c" fn strcat(dst: [*]u8, src: [*:0]const u8) [*]u8;
extern "c" fn strtol(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) c_long;
extern "c" fn strspn(s: [*:0]const u8, accept: [*:0]const u8) usize;
extern "c" fn strerror(errnum: c_int) [*:0]u8;
extern "c" fn memmem(haystack: *const anyopaque, haystacklen: usize, needle: *const anyopaque, needlelen: usize) ?*const anyopaque;
extern "c" fn dirname(path: ?[*:0]u8) [*:0]u8;
extern "c" fn atexit(func: *const fn () callconv(.c) void) c_int;
extern "c" fn fchmod(fd: c_int, mode: u32) c_int;
extern "c" fn fchown(fd: c_int, owner: u32, group: u32) c_int;
extern "c" fn utime(filename: [*:0]const u8, times: ?*const anyopaque) c_int;
extern "c" fn signal(signum: c_int, handler: ?*const anyopaque) ?*const anyopaque;
extern "c" fn raise(sig: c_int) c_int;
extern "c" fn fcntl(fd: c_int, cmd: c_int, ...) c_int;
extern "c" fn pathconf(path: [*:0]const u8, name: c_int) c_long;
extern "c" fn localtime_r(timep: *const i64, result: *anyopaque) ?*anyopaque;
extern "c" fn gmtime_r(timep: *const i64, result: *anyopaque) ?*anyopaque;
extern "c" fn gmtime(timep: *const i64) ?*anyopaque;
extern "c" fn mktime(tm: *anyopaque) i64;
extern "c" fn timegm(tm: *anyopaque) i64;
extern "c" fn strptime(s: [*:0]const u8, format: [*:0]const u8, tm: *anyopaque) ?[*:0]const u8;
extern "c" fn gettimeofday(tv: *LinuxTimeval, tz: ?*anyopaque) c_int;
extern "c" fn pthread_key_create(key: *u32, destructor: ?*const fn (?*anyopaque) callconv(.c) void) c_int;
extern "c" fn pthread_getspecific(key: u32) ?*anyopaque;
extern "c" fn pthread_setspecific(key: u32, value: ?*const anyopaque) c_int;
extern "c" fn sched_yield() c_int;
extern "c" fn pthread_sigmask(how: c_int, set: ?*const anyopaque, oset: ?*anyopaque) c_int;
extern "c" fn setpgid(pid: c_int, pgid: c_int) c_int;
extern "c" fn socket(domain: c_int, kind: c_int, proto: c_int) c_int;
extern "c" fn bind(fd: c_int, addr: ?*const anyopaque, len: u32) c_int;
extern "c" fn connect(fd: c_int, addr: ?*const anyopaque, len: u32) c_int;
extern "c" fn accept(fd: c_int, addr: ?*anyopaque, len: ?*u32) c_int;
extern "c" fn getsockname(fd: c_int, addr: ?*anyopaque, len: ?*u32) c_int;
extern "c" fn getpeername(fd: c_int, addr: ?*anyopaque, len: ?*u32) c_int;
extern "c" fn sendto(fd: c_int, buf: ?*const anyopaque, n: usize, flags: c_int, addr: ?*const anyopaque, len: u32) isize;
extern "c" fn recvfrom(fd: c_int, buf: ?*anyopaque, n: usize, flags: c_int, addr: ?*anyopaque, len: ?*u32) isize;
extern "c" fn setsockopt(fd: c_int, level: c_int, name: c_int, val: ?*const anyopaque, len: u32) c_int;
extern "c" fn getsockopt(fd: c_int, level: c_int, name: c_int, val: ?*anyopaque, len: ?*u32) c_int;
extern "c" fn listen(fd: c_int, backlog: c_int) c_int;
extern "c" fn shutdown(fd: c_int, how: c_int) c_int;
extern "c" fn fseeko(stream: *anyopaque, off: i64, whence: c_int) c_int;
extern "c" fn fsetxattr(fd: c_int, name: [*:0]const u8, value: ?*const anyopaque, size: usize, flags: c_int) c_int;
extern "c" fn getgroups(size: c_int, list: ?[*]u32) c_int;
extern "c" fn getgrouplist(name: [*:0]const u8, gid: u32, groups: ?[*]u32, ngroups: *c_int) c_int;
extern "c" fn inet_ntop(af: c_int, src: ?*const anyopaque, dst: [*]u8, size: u32) ?[*:0]const u8;
extern "c" fn inet_pton(af: c_int, src: [*:0]const u8, dst: ?*anyopaque) c_int;
extern "c" fn send(fd: c_int, buf: ?*const anyopaque, n: usize, flags: c_int) isize;
extern "c" fn recv(fd: c_int, buf: ?*anyopaque, n: usize, flags: c_int) isize;
extern "c" fn fnmatch(pattern: [*:0]const u8, string: [*:0]const u8, flags: c_int) c_int;
extern "c" fn getifaddrs(ifap: *?*anyopaque) c_int;
extern "c" fn gethostbyname(name: [*:0]const u8) ?*anyopaque;
extern "c" fn gethostbyname2(name: [*:0]const u8, af: c_int) ?*anyopaque;
extern "c" fn gethostbyaddr(addr: ?*const anyopaque, len: u32, af: c_int) ?*anyopaque;
extern "c" fn inet_addr(cp: [*:0]const u8) u32;
extern "c" fn times(buf: ?*anyopaque) c_long;
extern "c" fn getgrgid_r(gid: u32, grp: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) c_int;
extern "c" fn getlogin() ?[*:0]u8;
extern "c" fn inet_ntoa(addr: u32) ?[*:0]u8;
extern "c" fn getsid(pid: c_int) c_int;
extern "c" fn llround(x: f64) c_longlong;
extern "c" fn getnameinfo(addr: ?*const anyopaque, addrlen: u32, host: ?[*]u8, hostlen: u32, serv: ?[*]u8, servlen: u32, flags: c_int) c_int;
extern "c" fn wait4(pid: c_int, status: ?*c_int, options: c_int, usage: ?*anyopaque) c_int;
extern "c" fn pthread_attr_getstacksize(attr: *anyopaque, out: *usize) c_int;
extern "c" fn pthread_cond_timedwait(cond: *anyopaque, mutex: *anyopaque, abstime: *const anyopaque) c_int;
extern "c" fn pthread_kill(th: usize, sig: c_int) c_int;
extern "c" fn clock_getres(clk: c_int, ts: *anyopaque) c_int;
extern "c" fn pause() c_int;
extern "c" fn pthread_attr_setguardsize(attr: *anyopaque, size: usize) c_int;
extern "c" fn pthread_attr_getguardsize(attr: *anyopaque, out: *usize) c_int;
extern "c" fn getdents64(fd: c_int, dirp: ?*anyopaque, count: usize) isize;
extern "c" fn fchmodat(dirfd: c_int, path: [*:0]const u8, mode: c_uint, flags: c_int) c_int;
extern "c" fn linkat(olddirfd: c_int, oldpath: [*:0]const u8, newdirfd: c_int, newpath: [*:0]const u8, flags: c_int) c_int;
extern "c" fn mkdirat(dirfd: c_int, path: [*:0]const u8, mode: c_uint) c_int;
extern "c" fn symlinkat(target: [*:0]const u8, newdirfd: c_int, linkpath: [*:0]const u8) c_int;
extern "c" fn fchownat(dirfd: c_int, path: [*:0]const u8, owner: u32, group: u32, flags: c_int) c_int;
extern "c" fn preadv(fd: c_int, iov: ?*const anyopaque, iovcnt: c_int, offset: i64) isize;
extern "c" fn pwritev(fd: c_int, iov: ?*const anyopaque, iovcnt: c_int, offset: i64) isize;
extern "c" fn regcomp(preg: *anyopaque, pattern: [*:0]const u8, cflags: c_int) c_int;
extern "c" fn regexec(preg: *const anyopaque, string: [*:0]const u8, nmatch: usize, pmatch: ?*anyopaque, eflags: c_int) c_int;
extern "c" fn regfree(preg: *anyopaque) void;
extern "c" fn regerror(errcode: c_int, preg: *const anyopaque, errbuf: [*]u8, errbuf_size: usize) usize;
extern "c" fn setitimer(which: c_int, new: ?*const anyopaque, old: ?*anyopaque) c_int;
extern "c" fn getitimer(which: c_int, cur: ?*anyopaque) c_int;
extern "c" fn setsid() c_int;
extern "c" fn strndup(s: [*:0]const u8, n: usize) ?[*:0]u8;
extern "c" fn strxfrm(dst: [*]u8, src: [*:0]const u8, n: usize) usize;
extern "c" fn wcsxfrm(dst: [*]c_int, src: [*:0]const c_int, n: usize) usize;
extern "c" fn strsep(stringp: *?[*:0]u8, delim: [*:0]const u8) ?[*:0]u8;
extern "c" fn strtok_r(s: ?[*:0]u8, delim: [*:0]const u8, save: *?[*:0]u8) ?[*:0]u8;
extern "c" fn getdelim(lineptr: *?[*:0]u8, n: *usize, delim: c_int, stream: *anyopaque) isize;
extern "c" fn fmemopen(buf: ?*anyopaque, size: usize, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn open_memstream(ptr: *?[*:0]u8, sizeloc: *usize) ?*anyopaque;
extern "c" fn writev(fd: c_int, iov: ?*const anyopaque, iovcnt: c_int) isize;
extern "c" fn readv(fd: c_int, iov: ?*anyopaque, iovcnt: c_int) isize;
extern "c" fn dup(oldfd: c_int) c_int;
extern "c" fn dup2(oldfd: c_int, newfd: c_int) c_int;
extern "c" fn pipe(pipefd: *[2]c_int) c_int;
extern "c" fn fork() c_int;
extern "c" fn wait(wstatus: ?*c_int) c_int;
extern "c" fn waitpid(pid: c_int, wstatus: ?*c_int, options: c_int) c_int;
extern "c" fn execl(path: [*:0]const u8, arg0: ?[*:0]const u8, ...) c_int;
extern "c" fn execv(path: [*:0]const u8, argv: [*c]const [*c]u8) c_int;
extern "c" fn execvp(file: [*:0]const u8, argv: [*c]const [*c]u8) c_int;
extern "c" fn kill(pid: c_int, sig: c_int) c_int;
extern "c" fn system(command: ?[*:0]const u8) c_int;
extern "c" fn random() c_long;
extern "c" fn srandom(seed: c_uint) void;
extern "c" fn localeconv() ?*anyopaque;
extern "c" fn uselocale(newloc: ?*anyopaque) ?*anyopaque;
extern "c" fn __ctype_get_mb_cur_max() usize;
extern "c" fn flockfile(stream: *anyopaque) void;
extern "c" fn funlockfile(stream: *anyopaque) void;
extern "c" fn putc_unlocked(c: c_int, stream: *anyopaque) c_int;
extern "c" fn freopen(path: ?[*:0]const u8, mode: [*:0]const u8, stream: *anyopaque) ?*anyopaque;
extern "c" fn vprintf(fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn setvbuf(stream: *anyopaque, buf: ?[*]u8, mode: c_int, size: usize) c_int;
extern "c" fn popen(command: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern "c" fn pclose(stream: *anyopaque) c_int;
extern "c" fn lseek(fd: c_int, offset: i64, whence: c_int) i64;
extern "c" fn openat(dirfd: c_int, path: [*:0]const u8, flags: c_int, ...) c_int;
extern "c" fn mkstemp(template: [*]u8) c_int;
extern "c" fn mkostemp(template: [*]u8, flags: c_int) c_int;
extern "c" fn rename(oldpath: [*:0]const u8, newpath: [*:0]const u8) c_int;
extern "c" fn chmod(path: [*:0]const u8, mode: u32) c_int;
extern "c" fn umask(mask: u32) u32;
extern "c" fn stpcpy(dst: [*]u8, src: [*:0]const u8) [*]u8;
extern "c" fn strnlen(s: [*]const u8, maxlen: usize) usize;
extern "c" fn strtoimax(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) i64;
extern "c" fn tzset() void;
extern "c" fn timespec_get(ts: *std.c.timespec, base: c_int) c_int;
extern "c" fn clock() c_long;
extern "c" fn qsort_r(base: *anyopaque, nmemb: usize, size: usize, compar: *const fn (*const anyopaque, *const anyopaque, ?*anyopaque) callconv(.c) c_int, arg: ?*anyopaque) void;
extern "c" fn pthread_cond_init(cond: *anyopaque, attr: ?*const anyopaque) c_int;
extern "c" fn pthread_cond_destroy(cond: *anyopaque) c_int;
extern "c" fn pthread_cond_wait(cond: *anyopaque, mutex: *anyopaque) c_int;
extern "c" fn pthread_cond_signal(cond: *anyopaque) c_int;
extern "c" fn pthread_cond_broadcast(cond: *anyopaque) c_int;
extern "c" fn mbrtowc(pwc: ?*u32, s: ?[*]const u8, n: usize, ps: ?*anyopaque) usize;
extern "c" fn mbsinit(ps: ?*const anyopaque) c_int;
extern "c" fn wcrtomb(s: ?[*]u8, wc: u32, ps: ?*anyopaque) usize;
extern "c" fn mbsrtowcs(dst: ?[*]u32, src: *?[*]const u8, len: usize, ps: ?*anyopaque) usize;
extern "c" fn btowc(c: c_int) u32;
extern "c" fn wctob(c: u32) c_int;
extern "c" fn wcwidth(c: u32) c_int;
extern "c" fn wctype(name: [*:0]const u8) usize;
extern "c" fn wcslen(s: [*]const u32) usize;
extern "c" fn wcscat(dst: [*]u32, src: [*]const u32) [*]u32;
extern "c" fn wmemcpy(dst: [*]u32, src: [*]const u32, n: usize) [*]u32;
extern "c" fn wmemchr(s: [*]const u32, c: u32, n: usize) ?[*]const u32;
extern "c" fn isalnum(c: c_int) c_int;
extern "c" fn isalpha(c: c_int) c_int;
extern "c" fn isblank(c: c_int) c_int;
extern "c" fn iscntrl(c: c_int) c_int;
extern "c" fn isdigit(c: c_int) c_int;
extern "c" fn isgraph(c: c_int) c_int;
extern "c" fn islower(c: c_int) c_int;
extern "c" fn isprint(c: c_int) c_int;
extern "c" fn ispunct(c: c_int) c_int;
extern "c" fn isspace(c: c_int) c_int;
extern "c" fn isupper(c: c_int) c_int;
extern "c" fn isxdigit(c: c_int) c_int;
extern "c" fn chown(path: [*:0]const u8, owner: u32, group: u32) c_int;
extern "c" fn mkdir(path: [*:0]const u8, mode: u32) c_int;
extern "c" fn setpriority(which: c_int, who: u32, prio: c_int) c_int;
extern "c" fn mmap(addr: ?*anyopaque, len: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque;
extern "c" fn munmap(addr: ?*anyopaque, len: usize) c_int;
extern "c" fn backtrace(buffer: [*]?*anyopaque, size: c_int) c_int;
extern "c" fn backtrace_symbols(buffer: [*]const ?*anyopaque, size: c_int) ?[*][*:0]u8;
extern "c" fn getopt_long(argc: c_int, argv: [*c]const [*c]u8, optstring: [*:0]const u8, longopts: ?*const anyopaque, longindex: ?*c_int) c_int;
extern "c" fn getopt(argc: c_int, argv: [*c]const [*c]u8, optstring: [*:0]const u8) c_int;
extern "c" var optind: c_int;
extern "c" var optarg: ?[*:0]u8;
extern "c" var opterr: c_int;
extern "c" var optopt: c_int;
extern "c" fn dlopen(filename: ?[*:0]const u8, flags: c_int) ?*anyopaque;
extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
extern "c" fn select(nfds: c_int, r: ?*anyopaque, w: ?*anyopaque, e: ?*anyopaque, timeout: ?*anyopaque) c_int;
extern "c" fn strncat(dst: [*:0]u8, src: [*:0]const u8, n: usize) [*:0]u8;
extern "c" fn tsearch(key: ?*const anyopaque, rootp: *?*anyopaque, compar: *const fn (?*const anyopaque, ?*const anyopaque) callconv(.c) c_int) ?*anyopaque;
extern "c" fn tfind(key: ?*const anyopaque, rootp: *?*const anyopaque, compar: *const fn (?*const anyopaque, ?*const anyopaque) callconv(.c) c_int) ?*anyopaque;
extern "c" fn tdelete(key: ?*const anyopaque, rootp: *?*anyopaque, compar: *const fn (?*const anyopaque, ?*const anyopaque) callconv(.c) c_int) ?*anyopaque;
extern "c" fn twalk(root: ?*const anyopaque, action: *const fn (?*const anyopaque, c_uint, c_int) callconv(.c) void) void;
extern "c" fn vsscanf(s: [*:0]const u8, fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn wcsrtombs(dst: ?[*]u8, src: *?[*:0]const c_int, len: usize, ps: ?*anyopaque) usize;
extern "c" fn madvise(addr: ?*anyopaque, len: usize, advice: c_int) c_int;
extern "c" fn posix_madvise(addr: ?*anyopaque, len: usize, advice: c_int) c_int;
extern "c" fn strcasestr(hay: [*:0]const u8, needle: [*:0]const u8) ?[*:0]u8;
extern "c" fn strncasecmp(a: [*:0]const u8, b: [*:0]const u8, n: usize) c_int;
extern "c" fn stpncpy(dst: [*]u8, src: [*:0]const u8, n: usize) [*]u8;
extern "c" fn vasprintf(strp: *?[*:0]u8, fmt: [*:0]const u8, ap: *std.builtin.VaList) c_int;
extern "c" fn execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) c_int;
extern "c" fn fchdir(fd: c_int) c_int;
extern "c" fn mkdtemp(template: [*:0]u8) ?[*:0]u8;
extern "c" fn getrlimit(resource: c_int, rlim: *anyopaque) c_int;
extern "c" fn setrlimit(resource: c_int, rlim: *const anyopaque) c_int;
extern "c" fn bsearch(key: ?*const anyopaque, base: ?*const anyopaque, nmemb: usize, size: usize, compar: *const fn (?*const anyopaque, ?*const anyopaque) callconv(.c) c_int) ?*anyopaque;
extern "c" fn newlocale(mask: c_int, locale: [*:0]const u8, base: ?*anyopaque) ?*anyopaque;
extern "c" fn freelocale(loc: ?*anyopaque) void;
extern "c" fn mbrlen(s: ?[*]const u8, n: usize, ps: ?*anyopaque) usize;
extern "c" fn wmemset(dst: [*]c_int, wc: c_int, n: usize) [*]c_int;
extern "c" fn getgid() u32;
extern "c" fn getegid() u32;
extern "c" fn getservbyname(name: [*:0]const u8, proto: ?[*:0]const u8) ?*anyopaque;
extern "c" fn getservbyport(port: c_int, proto: ?[*:0]const u8) ?*anyopaque;
extern "c" fn getprotobyname(name: [*:0]const u8) ?*anyopaque;
extern "c" fn getprotobynumber(proto: c_int) ?*anyopaque;
extern "c" fn if_indextoname(index: c_uint, name: [*]u8) ?[*:0]u8;
extern "c" fn initgroups(user: [*:0]const u8, group: c_uint, basegid: c_int) c_int;
extern "c" fn socketpair(domain: c_int, sock_type: c_int, protocol: c_int, sv: *[2]c_int) c_int;
extern "c" fn openlog(ident: ?[*:0]const u8, option: c_int, facility: c_int) void;
extern "c" fn closelog() void;
extern "c" fn setlogmask(mask: c_int) c_int;
extern "c" fn vsyslog(priority: c_int, fmt: [*:0]const u8, ap: std.builtin.VaList) void;
extern "c" fn alarm(seconds: c_uint) c_uint;
extern "c" fn getpagesize() c_int;
extern "c" fn getpgid(pid: c_int) c_int;
extern "c" fn strtod(nptr: [*:0]const u8, endptr: ?*[*:0]u8) f64;
extern "c" fn renameat(olddirfd: c_int, oldpath: [*:0]const u8, newdirfd: c_int, newpath: [*:0]const u8) c_int;
extern "c" fn strtof(nptr: [*:0]const u8, endptr: ?*[*:0]u8) f32;
extern "c" fn gethostid() c_long;
extern "c" fn getpriority(which: c_int, who: u32) c_int;
extern "c" fn mknod(path: [*:0]const u8, mode: u32, dev: u64) c_int;
extern "c" fn sigsuspend(mask: *const std.os.linux.sigset_t) c_int;
extern "c" fn endgrent() void;
extern "c" fn setgrent() void;
extern "c" fn getgrent() ?*anyopaque;
extern "c" fn endutxent() void;
extern "c" fn setutxent() void;
extern "c" fn getutxent() ?*anyopaque;
extern "c" fn utmpxname(file: [*:0]const u8) c_int;
extern "c" fn mkfifo(path: [*:0]const u8, mode: u32) c_int;
extern "c" fn mkfifoat(dirfd: c_int, path: [*:0]const u8, mode: u32) c_int;
extern "c" fn mknodat(dirfd: c_int, path: [*:0]const u8, mode: u32, dev: u64) c_int;
extern "c" fn lchown(path: [*:0]const u8, uid: u32, gid: u32) c_int;
extern "c" fn sync() void;
extern "c" fn strtold(nptr: [*:0]const u8, endptr: ?*[*:0]u8) c_longdouble;
extern "c" fn getgrnam(name: [*:0]const u8) ?*anyopaque;
extern "c" fn getppid() c_int;
extern "c" fn link(oldpath: [*:0]const u8, newpath: [*:0]const u8) c_int;
extern "c" fn strtoumax(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) u64;
extern "c" fn pthread_exit(retval: ?*anyopaque) noreturn;
extern "c" fn pthread_key_delete(key: c_uint) c_int;
extern "c" fn pthread_setcancelstate(state: c_int, oldstate: ?*c_int) c_int;
extern "c" fn statvfs(path: [*:0]const u8, buf: *anyopaque) c_int;
extern "c" fn vfscanf(stream: ?*anyopaque, fmt: [*:0]const u8, ap: std.builtin.VaList) c_int;
extern "c" fn mlock(addr: ?*const anyopaque, len: usize) c_int;
extern "c" fn munlock(addr: ?*const anyopaque, len: usize) c_int;
extern "c" fn _Exit(status: c_int) noreturn;
extern "c" fn pthread_equal(t1: usize, t2: usize) c_int;
extern "c" fn pthread_rwlock_init(lock: *anyopaque, attr: ?*const anyopaque) c_int;
extern "c" fn pthread_rwlock_destroy(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_rdlock(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_wrlock(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_unlock(lock: *anyopaque) c_int;
extern "c" fn pthread_attr_init(attr: *anyopaque) c_int;
extern "c" fn pthread_attr_destroy(attr: *anyopaque) c_int;
extern "c" fn pthread_attr_setdetachstate(attr: *anyopaque, state: c_int) c_int;
extern "c" fn pthread_attr_getdetachstate(attr: *anyopaque, out: *c_int) c_int;
extern "c" fn pthread_attr_setstacksize(attr: *anyopaque, size: usize) c_int;
extern "c" fn pthread_detach(th: usize) c_int;
extern "c" fn pthread_setname_np(th: usize, name: [*:0]const u8) c_int;
extern "c" fn pthread_getname_np(th: usize, buf: [*]u8, len: usize) c_int;
extern "c" fn pthread_getattr_np(th: usize, attr: *anyopaque) c_int;
extern "c" fn pthread_attr_getstack(attr: *anyopaque, addr: *?*anyopaque, size: *usize) c_int;
extern "c" var environ: [*c][*c]u8;

// libm math functions (identical System V AMD64 ABI on Darwin & Linux)
extern "c" fn sin(x: f64) f64;
extern "c" fn cos(x: f64) f64;
extern "c" fn tan(x: f64) f64;
extern "c" fn asin(x: f64) f64;
extern "c" fn acos(x: f64) f64;
extern "c" fn atan(x: f64) f64;
extern "c" fn atan2(y: f64, x: f64) f64;
extern "c" fn sinh(x: f64) f64;
extern "c" fn cosh(x: f64) f64;
extern "c" fn tanh(x: f64) f64;
extern "c" fn asinh(x: f64) f64;
extern "c" fn acosh(x: f64) f64;
extern "c" fn atanh(x: f64) f64;
extern "c" fn exp(x: f64) f64;
extern "c" fn exp2(x: f64) f64;
extern "c" fn expm1(x: f64) f64;
extern "c" fn log(x: f64) f64;
extern "c" fn log2(x: f64) f64;
extern "c" fn log10(x: f64) f64;
extern "c" fn log1p(x: f64) f64;
extern "c" fn logb(x: f64) f64;
extern "c" fn pow(x: f64, y: f64) f64;
extern "c" fn cbrt(x: f64) f64;
extern "c" fn hypot(x: f64, y: f64) f64;
extern "c" fn fmod(x: f64, y: f64) f64;
extern "c" fn remainder(x: f64, y: f64) f64;
extern "c" fn fma(x: f64, y: f64, z: f64) f64;
extern "c" fn fdim(x: f64, y: f64) f64;
extern "c" fn frexp(x: f64, exp_out: *c_int) f64;
extern "c" fn ldexp(x: f64, exp_in: c_int) f64;
extern "c" fn erf(x: f64) f64;
extern "c" fn erfc(x: f64) f64;
extern "c" fn lgamma(x: f64) f64;
extern "c" fn lgamma_r(x: f64, signp: *c_int) f64;
extern "c" fn tgamma(x: f64) f64;
extern "c" fn j0(x: f64) f64;
extern "c" fn j1(x: f64) f64;
extern "c" fn jn(n: c_int, x: f64) f64;
extern "c" fn y0(x: f64) f64;
extern "c" fn y1(x: f64) f64;
extern "c" fn yn(n: c_int, x: f64) f64;
extern "c" fn nexttoward(x: f64, y: f80) f64;
extern "c" fn scalbln(x: f64, n: c_long) f64;
extern "c" fn scalb(x: f64, n: f64) f64;

const LinuxTimeval = extern struct {
    tv_sec: i64,
    tv_usec: i64,
};

const DarwinTimeval = extern struct {
    tv_sec: i64,
    tv_usec: i32,
    _pad: i32 = 0,
};

// Darwin x86_64 struct __sFILE wrapper around Linux glibc FILE*
// Keeps _p=null, _r=0, _w=0 so Darwin inline getc/putc macros always trap into
// ___srget / ___swbuf, and keeps _flags (__SEOF=0x20, __SERR=0x40) & _file synced
// so Darwin inline feof/ferror/fileno macros read exact real state.
const DARWIN_FILE_MAGIC: u32 = 0x4446_494C; // 'DFIL'

pub const DarwinFile = extern struct {
    _p: ?[*]u8 = null, // 0
    _r: c_int = 0, // 8
    _w: c_int = 0, // 12
    _flags: i16 = 0, // 16: __SEOF=0x20, __SERR=0x40
    _file: i16 = -1, // 18: fileno
    _pad0: u32 = 0, // 20
    _bf_base: ?[*]u8 = null, // 24
    _bf_size: c_int = 0, // 32
    _lbfsize: c_int = 0, // 36
    _cookie: ?*anyopaque = null, // 40
    _close: usize = 0, // 48
    _read: usize = 0, // 56
    _seek: usize = 0, // 64
    _write: usize = 0, // 72
    _ub_base: ?[*]u8 = null, // 80
    _ub_size: c_int = 0, // 88
    _pad1: c_int = 0, // 92
    _extra: ?*anyopaque = null, // 96
    _ur: c_int = 0, // 104
    _ubuf: [3]u8 = .{0} ** 3, // 108
    _nbuf: [1]u8 = .{0}, // 111
    _lb_base: ?[*]u8 = null, // 112
    _lb_size: c_int = 0, // 120
    _blksize: c_int = 0, // 124
    _offset: i64 = 0, // 128
    _pad_end: [16]u8 = .{0} ** 16, // 136..152
    wins_magic: u32 = DARWIN_FILE_MAGIC, // 152
    is_std: u32 = 0, // 156
    linux_fp: ?*anyopaque = null, // 160
};

comptime {
    std.debug.assert(@offsetOf(DarwinFile, "_p") == 0);
    std.debug.assert(@offsetOf(DarwinFile, "_r") == 8);
    std.debug.assert(@offsetOf(DarwinFile, "_w") == 12);
    std.debug.assert(@offsetOf(DarwinFile, "_flags") == 16);
    std.debug.assert(@offsetOf(DarwinFile, "_file") == 18);
}

var darwin_stdin_file: DarwinFile = .{ .is_std = 1 };
var darwin_stdout_file: DarwinFile = .{ .is_std = 1 };
var darwin_stderr_file: DarwinFile = .{ .is_std = 1 };

// Data globals for Darwin ABI
var darwin_stack_chk_guard: usize = 0x595a5f4d4143484f;
var darwin_stdoutp: ?*anyopaque = null;
var darwin_stderrp: ?*anyopaque = null;
var darwin_stdinp: ?*anyopaque = null;

fn syncDarwinFile(df: *DarwinFile) void {
    df._p = null;
    df._r = 0;
    df._w = 0;
    if (df.linux_fp) |lfp| {
        var fl: i16 = 0;
        if (feof(lfp) != 0) fl |= 0x0020; // __SEOF
        if (ferror(lfp) != 0) fl |= 0x0040; // __SERR
        df._flags = fl;
        df._file = @truncate(fileno(lfp));
    }
}

fn wrapLinuxFile(lx_opt: ?*anyopaque) ?*anyopaque {
    const lfp = lx_opt orelse return null;
    const raw = calloc(1, @sizeOf(DarwinFile)) orelse return null;
    const df: *DarwinFile = @ptrCast(@alignCast(raw));
    df.* = .{ .wins_magic = DARWIN_FILE_MAGIC, .is_std = 0, .linux_fp = lfp };
    syncDarwinFile(df);
    return raw;
}

fn asDarwinFile(stream: ?*anyopaque) ?*DarwinFile {
    const ptr = stream orelse return null;
    const df: *DarwinFile = @ptrCast(@alignCast(ptr));
    if (df.wins_magic == DARWIN_FILE_MAGIC) return df;
    return null;
}

fn unwrapFile(stream: *anyopaque) *anyopaque {
    if (asDarwinFile(stream)) |df| {
        if (df.linux_fp) |lfp| return lfp;
    }
    return stream;
}

fn syncMaybeDarwin(stream: ?*anyopaque) void {
    if (asDarwinFile(stream)) |df| syncDarwinFile(df);
}

pub var shim_log_enabled = false;

pub fn initGlobals() void {
    if (std.c.getenv("WINS_MACHO_SHIM_LOG")) |v| shim_log_enabled = v[0] != 0 and v[0] != '0';
    cf.ensureInit();
    if (darwin_stdoutp == null) {
        darwin_stdout_file.linux_fp = fdopen(1, "w");
        syncDarwinFile(&darwin_stdout_file);
        darwin_stdoutp = @ptrCast(&darwin_stdout_file);
    }
    if (darwin_stderrp == null) {
        darwin_stderr_file.linux_fp = fdopen(2, "w");
        syncDarwinFile(&darwin_stderr_file);
        darwin_stderrp = @ptrCast(&darwin_stderr_file);
    }
    if (darwin_stdinp == null) {
        darwin_stdin_file.linux_fp = fdopen(0, "r");
        syncDarwinFile(&darwin_stdin_file);
        darwin_stdinp = @ptrCast(&darwin_stdin_file);
    }
}

// Darwin FILE* shims (wrap/unwrap + sync _r/_w/_flags/_file)
fn shim_fopen(path: [*:0]const u8, mode: [*:0]const u8) callconv(.c) ?*anyopaque {
    return wrapLinuxFile(fopen(rewriteBrewPath(path), mode));
}

fn shim_fdopen(fd: c_int, mode: [*:0]const u8) callconv(.c) ?*anyopaque {
    return wrapLinuxFile(fdopen(fd, mode));
}

fn shim_popen(cmd: [*:0]const u8, mode: [*:0]const u8) callconv(.c) ?*anyopaque {
    return wrapLinuxFile(popen(cmd, mode));
}

fn shim_freopen(path: ?[*:0]const u8, mode: [*:0]const u8, stream: *anyopaque) callconv(.c) ?*anyopaque {
    const lfp = freopen(path, mode, unwrapFile(stream)) orelse return null;
    if (asDarwinFile(stream)) |df| {
        df.linux_fp = lfp;
        syncDarwinFile(df);
        return stream;
    }
    return wrapLinuxFile(lfp);
}

fn shim_fclose(stream: *anyopaque) callconv(.c) c_int {
    if (asDarwinFile(stream)) |df| {
        // Closing the Darwin std streams would leave glibc's own exit-time
        // flush pointing at a destroyed FILE (rg crashed only when stdout was
        // a pipe, i.e. buffered). Flush and keep the stream alive.
        if (df.is_std != 0) {
            if (df.linux_fp) |lfp| _ = fflush(lfp);
            return 0;
        }
        const rc = if (df.linux_fp) |lfp| fclose(lfp) else 0;
        df.linux_fp = null;
        free(stream);
        return rc;
    }
    return fclose(stream);
}

fn shim_pclose(stream: *anyopaque) callconv(.c) c_int {
    if (asDarwinFile(stream)) |df| {
        const rc = if (df.linux_fp) |lfp| pclose(lfp) else -1;
        df.linux_fp = null;
        if (df.is_std == 0) free(stream);
        return rc;
    }
    return pclose(stream);
}

fn shim_fread(ptr: *anyopaque, size: usize, nmemb: usize, stream: *anyopaque) callconv(.c) usize {
    const rc = fread(ptr, size, nmemb, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fwrite(ptr: *const anyopaque, size: usize, nmemb: usize, stream: *anyopaque) callconv(.c) usize {
    const rc = fwrite(ptr, size, nmemb, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fflush(stream: ?*anyopaque) callconv(.c) c_int {
    if (stream == null) {
        const rc = fflush(null);
        syncDarwinFile(&darwin_stdout_file);
        syncDarwinFile(&darwin_stderr_file);
        return rc;
    }
    const rc = fflush(unwrapFile(stream.?));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fseek(stream: *anyopaque, offset: c_long, whence: c_int) callconv(.c) c_int {
    const rc = fseek(unwrapFile(stream), offset, whence);
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_ftell(stream: *anyopaque) callconv(.c) c_long {
    return ftell(unwrapFile(stream));
}

fn shim_fgets(s: [*]u8, size: c_int, stream: *anyopaque) callconv(.c) ?[*]u8 {
    const rc = fgets(s, size, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fgetc(stream: *anyopaque) callconv(.c) c_int {
    const rc = fgetc(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_getchar() callconv(.c) c_int {
    initGlobals();
    return shim_fgetc(darwin_stdinp.?);
}

fn shim_ungetc(c: c_int, stream: *anyopaque) callconv(.c) c_int {
    const rc = ungetc(c, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fputc(c: c_int, stream: *anyopaque) callconv(.c) c_int {
    const rc = fputc(c, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_putc_unlocked(c: c_int, stream: *anyopaque) callconv(.c) c_int {
    const rc = putc_unlocked(c, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fputs(s: [*:0]const u8, stream: *anyopaque) callconv(.c) c_int {
    const rc = fputs(s, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn darwinStdout() *anyopaque {
    initGlobals();
    return darwin_stdout_file.linux_fp orelse @ptrFromInt(1);
}

fn shim_printf(fmt: [*:0]const u8, ...) callconv(.c) c_int {
    record("_printf");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vfprintf(darwinStdout(), fmt, &ap);
}

fn shim_puts(s: [*:0]const u8) callconv(.c) c_int {
    record("_puts");
    initGlobals();
    const fp = darwin_stdout_file.linux_fp orelse return -1;
    const rc = fputs(s, fp);
    if (rc < 0) return rc;
    if (fputc('\n', fp) < 0) return -1;
    return rc;
}

fn shim_putchar(c: c_int) callconv(.c) c_int {
    record("_putchar");
    initGlobals();
    const fp = darwin_stdout_file.linux_fp orelse return -1;
    return fputc(c, fp);
}

fn shim_fprintf(stream: *anyopaque, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    const rc = vfprintf(unwrapFile(stream), fmt, &ap);
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_vfprintf(stream: *anyopaque, fmt: [*:0]const u8, ap: *std.builtin.VaList) callconv(.c) c_int {
    const rc = vfprintf(unwrapFile(stream), fmt, ap);
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_fileno(stream: *anyopaque) callconv(.c) c_int {
    return fileno(unwrapFile(stream));
}

fn shim_dirfd(stream: *anyopaque) callconv(.c) c_int {
    record("_dirfd");
    return dirfd(unwrapFile(stream));
}

fn shim_fpurge(stream: *anyopaque) callconv(.c) c_int {
    record("_fpurge");
    __fpurge(unwrapFile(stream));
    return 0;
}

fn shim_rand() callconv(.c) c_int {
    record("_rand");
    return rand();
}

fn shim_srand(seed: c_uint) callconv(.c) void {
    record("_srand");
    srand(seed);
}

fn shim_random() callconv(.c) c_long {
    record("_random");
    return random();
}

fn shim_srandom(seed: c_uint) callconv(.c) void {
    record("_srandom");
    srandom(seed);
}

fn shim_strtoul(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) callconv(.c) c_ulong {
    record("_strtoul");
    const v = strtoul(nptr, endptr, base);
    if (shim_log_enabled) std.debug.print("[strtoul] '{s}' base={d} -> {d}\n", .{ nptr, base, v });
    return v;
}

fn shim_strtol(nptr: [*:0]const u8, endptr: ?*[*:0]u8, base: c_int) callconv(.c) c_long {
    record("_strtol");
    const v = strtol(nptr, endptr, base);
    if (shim_log_enabled) std.debug.print("[strtol] '{s}' base={d} -> {d}\n", .{ nptr, base, v });
    return v;
}

fn shim_strpbrk(s_in: [*:0]const u8, accept_set: [*:0]const u8) callconv(.c) ?[*:0]u8 {
    record("_strpbrk");
    return strpbrk(s_in, accept_set);
}

// Darwin's FD_ISSET routes through this when fd may exceed the inline set size.
// The Darwin fd_set holds 1024 bits; report whether the bit is addressable.
fn shim_darwin_check_fd_set_overflow(fd: c_int, set: ?*const anyopaque, which: c_int) callconv(.c) c_int {
    _ = set;
    _ = which;
    return if (fd >= 0 and fd < 1024) 1 else 0;
}

fn shim_iconv_open(tocode: [*:0]const u8, fromcode: [*:0]const u8) callconv(.c) ?*anyopaque {
    record("_iconv_open");
    return iconv_open(tocode, fromcode);
}

fn shim_iconv(cd: ?*anyopaque, inbuf: ?*[*]u8, inbytesleft: ?*usize, outbuf: ?*[*]u8, outbytesleft: ?*usize) callconv(.c) usize {
    record("_iconv");
    return iconv(cd, inbuf, inbytesleft, outbuf, outbytesleft);
}

fn shim_iconv_close(cd: ?*anyopaque) callconv(.c) c_int {
    record("_iconv_close");
    return iconv_close(cd);
}

fn shim_fdatasync(fd: c_int) callconv(.c) c_int {
    record("_fdatasync");
    return fdatasync(fd);
}

fn shim_ftello(stream: *anyopaque) callconv(.c) c_longlong {
    record("_ftello");
    return ftello(unwrapFile(stream));
}

fn shim_frexpl(x: c_longdouble, exp_out: *c_int) callconv(.c) c_longdouble {
    record("_frexpl");
    return frexpl(x, exp_out);
}

fn shim_ldexpl(x: c_longdouble, exponent: c_int) callconv(.c) c_longdouble {
    record("_ldexpl");
    return ldexpl(x, exponent);
}

fn shim_futimens(fd: c_int, tsp: ?*const [2]std.c.timespec) callconv(.c) c_int {
    record("_futimens");
    return futimens(fd, tsp);
}

// Darwin AT_* (0x20 NOFOLLOW, 0x80 REMOVEDIR) -> Linux (0x100, 0x200).
fn darwinAtFlagsToLinux(flags: c_int) c_int {
    var out = flags & ~@as(c_int, 0x20 | 0x80);
    if ((flags & 0x20) != 0) out |= 0x100;
    if ((flags & 0x80) != 0) out |= 0x200;
    return out;
}

fn shim_unlinkat(dirfd_in: c_int, path: [*:0]const u8, darwin_flags: c_int) callconv(.c) c_int {
    record("_unlinkat");
    const lx_dirfd: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return unlinkat(lx_dirfd, path, darwinAtFlagsToLinux(darwin_flags));
}

fn shim_utimensat(dirfd_in: c_int, path: [*:0]const u8, tsp: ?*const [2]std.c.timespec, darwin_flags: c_int) callconv(.c) c_int {
    record("_utimensat");
    const lx_dirfd: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return utimensat(lx_dirfd, path, tsp, darwinAtFlagsToLinux(darwin_flags));
}

fn shim_ferror(stream: *anyopaque) callconv(.c) c_int {
    const rc = ferror(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_feof(stream: *anyopaque) callconv(.c) c_int {
    const rc = feof(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_clearerr(stream: *anyopaque) callconv(.c) void {
    clearerr(unwrapFile(stream));
    syncMaybeDarwin(stream);
}

fn shim_rewind(stream: *anyopaque) callconv(.c) void {
    rewind(unwrapFile(stream));
    syncMaybeDarwin(stream);
}

fn shim_setbuf(stream: *anyopaque, buf: ?[*]u8) callconv(.c) void {
    setbuf(unwrapFile(stream), buf);
}

fn shim_setvbuf(stream: *anyopaque, buf: ?[*]u8, mode: c_int, size: usize) callconv(.c) c_int {
    return setvbuf(unwrapFile(stream), buf, mode, size);
}

fn shim_flockfile(stream: *anyopaque) callconv(.c) void {
    flockfile(unwrapFile(stream));
}

fn shim_funlockfile(stream: *anyopaque) callconv(.c) void {
    funlockfile(unwrapFile(stream));
}

fn shim_srget(stream: *anyopaque) callconv(.c) c_int {
    const rc = fgetc(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

fn shim_swbuf(c: c_int, stream: *anyopaque) callconv(.c) c_int {
    const rc = fputc(c, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

var watch_ptr: ?[*]u8 = null;
var watch_len: usize = 0;
var watch_snapshot: [128]u8 = undefined;

/// Report the first shim call after a watched guest region changes.
pub fn watchMemory(actual: usize, len: usize) void {
    if (len == 0 or len > watch_snapshot.len) return;
    const p: [*]u8 = @ptrFromInt(actual);
    watch_ptr = p;
    watch_len = len;
    @memcpy(watch_snapshot[0..len], p[0..len]);
}

fn noteWatch(sym: []const u8) void {
    const p = watch_ptr orelse return;
    if (std.mem.eql(u8, p[0..watch_len], watch_snapshot[0..watch_len])) return;
    std.debug.print("[watch] region changed before shim {s}\n", .{sym});
    const q: [*]const u64 = @ptrCast(@alignCast(p));
    const n = @min(watch_len / 8, 8);
    std.debug.print("[watch] qwords", .{});
    var i: usize = 0;
    while (i < n) : (i += 1) std.debug.print(" {x}", .{q[i]});
    std.debug.print("\n", .{});
    @memcpy(watch_snapshot[0..watch_len], p[0..watch_len]);
}

fn record(sym: []const u8) void {
    // Go 1.26 reads *__error() directly after every libc call; a fresh call
    // must look like success until its own failure is recorded.
    errno.begin();
    noteWatch(sym);
    stats.noteShim();
    if (shim_log_enabled) std.debug.print("[shim] {s}\n", .{sym});
    if (trace.active_tracer) |t| {
        t.recordExternalCall(sym);
    }
}

fn shim_write(fd: c_int, buf: ?*const anyopaque, count: usize) callconv(.c) isize {
    record("_write");
    const rc = write(fd, buf, count);
    errno.note(rc);
    return rc;
}

fn shim_read(fd: c_int, buf: ?*anyopaque, count: usize) callconv(.c) isize {
    record("_read");
    const rc = read(fd, buf, count);
    if (rc < 0 and std.c.getenv("WINS_MACHO_ERRNO_LOG") != null) std.debug.print("[read] fd={d} n={d} errno={d}\n", .{ fd, rc, __errno_location().* });
    errno.note(rc);
    return rc;
}

fn shim_dup(oldfd: c_int) callconv(.c) c_int {
    record("_dup");
    const rc = dup(oldfd);
    errno.note(rc);
    return rc;
}
fn shim_dup2(oldfd: c_int, newfd: c_int) callconv(.c) c_int {
    record("_dup2");
    const rc = dup2(oldfd, newfd);
    errno.note(rc);
    return rc;
}
fn shim_chmod(path: [*:0]const u8, mode: u32) callconv(.c) c_int {
    record("_chmod");
    const rc = chmod(path, mode);
    errno.note(rc);
    return rc;
}
fn shim_rmdir(path: [*:0]const u8) callconv(.c) c_int {
    record("_rmdir");
    const rc = rmdir(path);
    errno.note(rc);
    return rc;
}
fn shim_unlink(path: [*:0]const u8) callconv(.c) c_int {
    record("_unlink");
    const rc = unlink(path);
    errno.note(rc);
    return rc;
}
fn shim_lseek(fd: c_int, offset: i64, whence: c_int) callconv(.c) i64 {
    record("_lseek");
    const rc = lseek(fd, offset, whence);
    errno.note(rc);
    return rc;
}
fn shim_getcwd(buf: [*]u8, size: usize) callconv(.c) ?[*:0]u8 {
    record("_getcwd");
    const p = getcwd(buf, size);
    if (p == null) errno.note(-1);
    return @ptrCast(p);
}
fn shim_getrlimit(resource: c_int, rlim: *anyopaque) callconv(.c) c_int {
    record("_getrlimit");
    const rc = getrlimit(resource, rlim);
    errno.note(rc);
    return rc;
}
fn shim_setrlimit(resource: c_int, rlim: *const anyopaque) callconv(.c) c_int {
    record("_setrlimit");
    const rc = setrlimit(resource, rlim);
    errno.note(rc);
    return rc;
}
fn shim_listen(fd: c_int, backlog: c_int) callconv(.c) c_int {
    record("_listen");
    const rc = listen(fd, backlog);
    errno.note(rc);
    return rc;
}
fn shim_shutdown(fd: c_int, how: c_int) callconv(.c) c_int {
    record("_shutdown");
    const rc = shutdown(fd, how);
    errno.note(rc);
    return rc;
}
fn shim_usleep(usec: u32) callconv(.c) c_int {
    record("_usleep");
    const rc = usleep(usec);
    errno.note(rc);
    return rc;
}
fn shim_gai_strerror(code: c_int) callconv(.c) [*:0]const u8 {
    record("_gai_strerror");
    return gai_strerror(code);
}
fn shim_pthread_self() callconv(.c) usize {
    record("_pthread_self");
    return pthread_self();
}
fn shim_pthread_attr_init(attr: *anyopaque) callconv(.c) c_int {
    record("_pthread_attr_init");
    return pthread_attr_init(attr);
}
fn shim_pthread_attr_getstacksize(attr: *anyopaque, out: *usize) callconv(.c) c_int {
    record("_pthread_attr_getstacksize");
    return pthread_attr_getstacksize(attr, out);
}
fn shim_close(fd: c_int) callconv(.c) c_int {
    record("_close");
    const rc = close(fd);
    errno.note(rc);
    kq.noteClosed(fd);
    return rc;
}

fn shim_malloc(size: usize) callconv(.c) ?*anyopaque {
    record("_malloc");
    return malloc(size);
}

fn shim_calloc(nmemb: usize, size: usize) callconv(.c) ?*anyopaque {
    record("_calloc");
    return calloc(nmemb, size);
}

fn shim_realloc(ptr: ?*anyopaque, size: usize) callconv(.c) ?*anyopaque {
    record("_realloc");
    return realloc(ptr, size);
}

fn shim_free(ptr: ?*anyopaque) callconv(.c) void {
    record("_free");
    free(ptr);
}

pub var guest_env: ?[*:null]const ?[*:0]const u8 = null;

pub fn setGuestEnv(envp: [*c]const [*c]const u8) void {
    guest_env = @ptrCast(envp);
    guest_environ_var = @ptrCast(envp);
    ns_environ_storage = @ptrCast(envp);
}

fn shim_getenv(name: [*:0]const u8) callconv(.c) ?[*:0]u8 {
    record("_getenv");
    // The guest's own environment (argv/envp block) wins over the loader's.
    if (guest_env) |env| {
        const want = std.mem.span(name);
        var i: usize = 0;
        while (env[i]) |kv| : (i += 1) {
            const sp = std.mem.span(kv);
            if (sp.len > want.len and sp[want.len] == '=' and std.mem.eql(u8, sp[0..want.len], want)) {
                return @constCast(kv + want.len + 1);
            }
        }
    }
    return getenv(name);
}

// ---- mutable guest environment -------------------------------------------------
// Guest setenv/unsetenv/putenv must NOT touch the loader's own environ: Zig's
// start code caches a [:null] slice over the C environ array, and glibc reallocs
// that array on mutation. A later std scan (e.g. the first stderr write) then
// walks freed memory, hits a NULL hole and panics. Keep the guest's environment
// in our own store; getenv/_environ/spawn read it.
var env_entries: std.ArrayListUnmanaged([:0]u8) = .empty;
var env_initialized = false;
var env_mutex: std.atomic.Mutex = .unlocked;

fn envLock() void {
    while (!env_mutex.tryLock()) std.atomic.spinLoopHint();
}
fn envUnlock() void {
    env_mutex.unlock();
}

fn envRebuildLocked() void {
    const n = env_entries.items.len;
    const arr = std.heap.c_allocator.alloc(?[*:0]const u8, n + 1) catch return;
    for (env_entries.items, 0..) |ent, i| arr[i] = ent.ptr;
    arr[n] = null;
    guest_env = @ptrCast(arr.ptr);
    guest_environ_var = @ptrCast(arr.ptr);
    ns_environ_storage = @ptrCast(arr.ptr);
}

fn envEnsureInitLocked() void {
    if (env_initialized) return;
    env_initialized = true;
    if (guest_env) |env| {
        var i: usize = 0;
        while (env[i]) |kv| : (i += 1) {
            const str = std.mem.span(kv);
            const copy = std.heap.c_allocator.dupeZ(u8, str) catch continue;
            env_entries.append(std.heap.c_allocator, copy) catch continue;
        }
    }
    envRebuildLocked();
}

fn envIndexOfLocked(name: []const u8) ?usize {
    for (env_entries.items, 0..) |ent, i| {
        const str = std.mem.span(ent.ptr);
        if (str.len > name.len and str[name.len] == '=' and std.mem.eql(u8, str[0..name.len], name)) return i;
    }
    return null;
}

fn envSetLocked(name: []const u8, value: []const u8) bool {
    const joined = std.fmt.allocPrintSentinel(std.heap.c_allocator, "{s}={s}", .{ name, value }, 0) catch return false;
    if (envIndexOfLocked(name)) |idx| {
        // The old string is leaked on purpose: guests may still hold getenv results.
        env_entries.items[idx] = joined;
    } else {
        env_entries.append(std.heap.c_allocator, joined) catch return false;
    }
    envRebuildLocked();
    return true;
}

fn shim_setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) callconv(.c) c_int {
    record("_setenv");
    const n = std.mem.span(name);
    const v = std.mem.span(value);
    if (n.len == 0 or std.mem.indexOfScalar(u8, n, '=') != null) {
        __errno_location().* = 22; // EINVAL
        return -1;
    }
    envLock();
    defer envUnlock();
    envEnsureInitLocked();
    if (envIndexOfLocked(n) != null and overwrite == 0) return 0;
    if (!envSetLocked(n, v)) {
        __errno_location().* = 12; // ENOMEM
        return -1;
    }
    return 0;
}

fn shim_unsetenv(name: [*:0]const u8) callconv(.c) c_int {
    record("_unsetenv");
    const n = std.mem.span(name);
    if (n.len == 0 or std.mem.indexOfScalar(u8, n, '=') != null) {
        __errno_location().* = 22;
        errno.note(-1);
        return -1;
    }
    envLock();
    defer envUnlock();
    envEnsureInitLocked();
    if (envIndexOfLocked(n)) |idx| {
        _ = env_entries.orderedRemove(idx); // leaked like replaced entries
        envRebuildLocked();
    }
    return 0;
}

fn shim_strlen(s: [*:0]const u8) callconv(.c) usize {
    record("_strlen");
    return strlen(s);
}

fn shim_strcmp(s1: [*:0]const u8, s2: [*:0]const u8) callconv(.c) c_int {
    record("_strcmp");
    return strcmp(s1, s2);
}

fn shim_getpid() callconv(.c) c_int {
    record("_getpid");
    return getpid();
}

const MachoAtexitEntry = struct {
    fn_noarg: ?*const fn () callconv(.c) void = null,
    fn_cxa: ?*const fn (?*anyopaque) callconv(.c) void = null,
    arg: ?*anyopaque = null,
};

var macho_atexit_mutex: [64]u8 align(8) = .{0} ** 64;
var macho_atexit_fns: std.ArrayListUnmanaged(MachoAtexitEntry) = .empty;

fn shim_atexit(func: ?*const fn () callconv(.c) void) callconv(.c) c_int {
    record("_atexit");
    const f = func orelse return -1;
    _ = pthread_mutex_lock(&macho_atexit_mutex);
    defer _ = pthread_mutex_unlock(&macho_atexit_mutex);
    macho_atexit_fns.append(std.heap.c_allocator, .{ .fn_noarg = f }) catch return -1;
    return 0;
}

pub fn shim_cxa_atexit(func: ?*const fn (?*anyopaque) callconv(.c) void, arg: ?*anyopaque, dso_handle: ?*anyopaque) callconv(.c) c_int {
    _ = dso_handle;
    record("___cxa_atexit");
    const f = func orelse return -1;
    _ = pthread_mutex_lock(&macho_atexit_mutex);
    defer _ = pthread_mutex_unlock(&macho_atexit_mutex);
    macho_atexit_fns.append(std.heap.c_allocator, .{ .fn_cxa = f, .arg = arg }) catch return -1;
    return 0;
}

pub fn runMachoAtexitHandlers() void {
    while (true) {
        _ = pthread_mutex_lock(&macho_atexit_mutex);
        const e_opt = macho_atexit_fns.pop();
        _ = pthread_mutex_unlock(&macho_atexit_mutex);
        const e = e_opt orelse break;
        if (e.fn_noarg) |f| f();
        if (e.fn_cxa) |f| f(e.arg);
    }
}

fn shim_exit(status: c_int) callconv(.c) noreturn {
    record("_exit");
    runMachoAtexitHandlers();
    if (trace.active_tracer) |t| {
        t.record(.EXIT, "via=_exit status={d}", .{status});
    }
    if (signals.active_evidence_dir) |dir| {
        evidence.writeExitVerdict(dir, signals.active_target_path orelse "?", status);
    }
    stats.finish();
    exit(status);
}

fn shim__exit(status: c_int) callconv(.c) noreturn {
    record("__exit");
    if (trace.active_tracer) |t| {
        t.record(.EXIT, "via=__exit status={d}", .{status});
    }
    if (signals.active_evidence_dir) |dir| {
        evidence.writeExitVerdict(dir, signals.active_target_path orelse "?", status);
    }
    stats.finish();
    _exit(status);
}

fn shim_abort() callconv(.c) noreturn {
    record("_abort");
    stats.finish();
    abort();
}

fn shim_darwin_error() callconv(.c) *c_int {
    // record() clears the slot for the direct readers Go 1.26 introduced; a
    // C guest may read errno several times after one failure, so keep the last
    // translated value when glibc's errno was already consumed.
    const saved = errno.store;
    record("___error");
    // Darwin and Linux errno numbers differ (EINPROGRESS 36 vs 115, ...).
    // Copy-and-clear: the guest reads the translated value from our TLS slot and
    // glibc's errno resets, so a later successful libc call cannot resurface a
    // stale code (curl's "port is not a decimal number" came from exactly that).
    const glibc_errno = __errno_location();
    if (glibc_errno.* != 0) {
        errno.store = linuxErrnoToDarwin(glibc_errno.*);
        if (std.c.getenv("WINS_MACHO_ERRNO_LOG") != null) std.debug.print("[errno] linux={d} darwin={d}\n", .{ glibc_errno.*, errno.store });
        glibc_errno.* = 0;
    } else {
        errno.store = saved;
        if (std.c.getenv("WINS_MACHO_ERRNO_LOG") != null) {
            std.debug.print("[errno] read with glibc errno 0, keep {d}\n", .{saved});
        }
    }
    return errno.ptr();
}

fn shim_stack_chk_fail() callconv(.c) noreturn {
    record("___stack_chk_fail");
    abort();
}

// Darwin CLOCK_REALTIME = 0, CLOCK_MONOTONIC = 6 (Linux = 1)
const DivT = extern struct { quot: c_int, rem: c_int };
const LDivT = extern struct { quot: c_long, rem: c_long };

extern "c" fn tmpfile() ?*anyopaque;
extern "c" fn tmpnam(s: ?[*]u8) ?[*:0]u8;
extern "c" fn abs(i: c_int) c_int;
extern "c" fn labs(i: c_long) c_long;
extern "c" fn llabs(i: i64) i64;
extern "c" fn strtoull(nptr: [*:0]const u8, endptr: ?*?[*:0]u8, base: c_int) c_ulonglong;
extern "c" fn lrand48() c_long;
extern "c" fn div(a: c_int, b: c_int) DivT;
extern "c" fn ldiv(a: c_long, b: c_long) LDivT;

fn shim_tmpfile() callconv(.c) ?*anyopaque {
    record("_tmpfile");
    const f = tmpfile();
    if (f == null) errno.note(-1);
    return wrapLinuxFile(f);
}
fn shim_tmpnam(s: ?[*]u8) callconv(.c) ?[*:0]u8 {
    record("_tmpnam");
    const r = tmpnam(s);
    if (r == null) errno.note(-1);
    return r;
}
fn shim_abs(i: c_int) callconv(.c) c_int {
    record("_abs");
    return abs(i);
}
fn shim_labs(i: c_long) callconv(.c) c_long {
    record("_labs");
    return labs(i);
}
fn shim_llabs(i: i64) callconv(.c) i64 {
    record("_llabs");
    return llabs(i);
}
fn shim_strtoull(nptr: [*:0]const u8, endptr: ?*?[*:0]u8, base: c_int) callconv(.c) c_ulonglong {
    record("_strtoull");
    // ULLONG_MAX is also a valid result, so errno is the only failure signal.
    __errno_location().* = 0;
    const r = strtoull(nptr, endptr, base);
    if (__errno_location().* != 0) {
        errno.note(-1);
        __errno_location().* = 0;
    }
    return r;
}
fn shim_lrand48() callconv(.c) c_long {
    record("_lrand48");
    return lrand48();
}
fn shim_div(a: c_int, b: c_int) callconv(.c) DivT {
    record("_div");
    return div(a, b);
}
fn shim_ldiv(a: c_long, b: c_long) callconv(.c) LDivT {
    record("_ldiv");
    return ldiv(a, b);
}

extern "c" fn difftime(t1: i64, t0: i64) f64;

fn shim_difftime(t1: i64, t0: i64) callconv(.c) f64 {
    record("_difftime");
    return difftime(t1, t0);
}
fn shim_clock_gettime(darwin_clk_id: c_int, tp: *std.c.timespec) callconv(.c) c_int {
    record("_clock_gettime");
    const linux_clk: c_int = switch (darwin_clk_id) {
        0 => 0, // CLOCK_REALTIME
        6 => 1, // Darwin CLOCK_MONOTONIC -> Linux CLOCK_MONOTONIC
        4 => 4, // CLOCK_MONOTONIC_RAW
        else => darwin_clk_id,
    };
    const rc = clock_gettime(linux_clk, tp);
    errno.note(rc);
    return rc;
}

// Darwin PTHREAD_CREATE_JOINABLE=1 / DETACHED=2; Linux 0 / 1.
fn shim_pthread_attr_setdetachstate(attr: *anyopaque, dstate: c_int) callconv(.c) c_int {
    record("_pthread_attr_setdetachstate");
    const lx: c_int = switch (dstate) {
        1 => 0,
        2 => 1,
        else => dstate,
    };
    return pthread_attr_setdetachstate(attr, lx);
}

fn shim_pthread_attr_getdetachstate(attr: *anyopaque, out: *c_int) callconv(.c) c_int {
    record("_pthread_attr_getdetachstate");
    var lx: c_int = 0;
    const rc = pthread_attr_getdetachstate(attr, &lx);
    out.* = if (lx == 1) 2 else 1;
    return rc;
}

const GuestThreadCtx = struct {
    func: *const anyopaque,
    arg: ?*anyopaque,
    tls: [4096]u8 align(16) = [_]u8{0} ** 4096,
};

fn guestThreadTrampoline(raw: ?*anyopaque) callconv(.c) ?*anyopaque {
    const ctx: *GuestThreadCtx = @ptrCast(@alignCast(raw.?));
    // Each pthread needs its own Darwin %gs TLS base; Linux leaves GS at 0.
    @memset(ctx.tls[0..], 0);
    _ = std.os.linux.syscall2(.arch_prctl, 0x1001, @intFromPtr(&ctx.tls));
    if (std.c.getenv("WINS_MACHO_THREAD_LOG") != null) {
        var old: std.os.linux.sigset_t = undefined;
        _ = std.os.linux.sigprocmask(0, null, &old);
        const w0: u64 = @bitCast(old);
        std.debug.print("[thread] entry sigmask=0x{x} gs=0x{x}\n", .{ w0, @intFromPtr(&ctx.tls) });
    }
    const f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque = @ptrCast(ctx.func);
    const result = f(ctx.arg);
    std.heap.c_allocator.destroy(ctx);
    return result;
}

fn shim_pthread_create(thread: *usize, attr: ?*const anyopaque, start_routine: *const anyopaque, arg: ?*anyopaque) callconv(.c) c_int {
    record("_pthread_create");
    // Darwin pthread_attr_t differs in layout from glibc; ignore non-null custom attr for minimal probe
    _ = attr;
    const ctx = std.heap.c_allocator.create(GuestThreadCtx) catch return 12; // ENOMEM
    ctx.* = .{ .func = start_routine, .arg = arg };
    const rc = pthread_create(thread, null, &guestThreadTrampoline, ctx);
    if (rc != 0) std.heap.c_allocator.destroy(ctx);
    if (shim_log_enabled) std.debug.print("[pthread_create] rc={d} errno={d}\n", .{ rc, __errno_location().* });
    return rc;
}

fn shim_pthread_join(thread: usize, retval: ?*?*anyopaque) callconv(.c) c_int {
    record("_pthread_join");
    return pthread_join(thread, retval);
}

fn shim_pthread_mutex_init(mutex: *anyopaque, attr: ?*const anyopaque) callconv(.c) c_int {
    record("_pthread_mutex_init");
    return pthread_mutex_init(mutex, attr);
}

fn shim_pthread_mutexattr_init(attr: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutexattr_init");
    return pthread_mutexattr_init(attr);
}

fn shim_pthread_mutexattr_destroy(attr: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutexattr_destroy");
    return pthread_mutexattr_destroy(attr);
}

fn shim_pthread_mutexattr_settype(attr: *anyopaque, darwin_type: c_int) callconv(.c) c_int {
    record("_pthread_mutexattr_settype");
    // Darwin: NORMAL=0, ERRORCHECK=1, RECURSIVE=2
    // Linux:  NORMAL=0, RECURSIVE=1,  ERRORCHECK=2
    const lx_type: c_int = switch (darwin_type) {
        0 => 0,
        1 => 2,
        2 => 1,
        else => darwin_type,
    };
    return pthread_mutexattr_settype(attr, lx_type);
}

var darwin_static_mutex_init_lock: [64]u8 align(8) = .{0} ** 64;

fn ensureMutexInit(mutex: *anyopaque) void {
    // Handle Darwin static mutex signatures race-free. Darwin uses
    // 0x32AAABA7 for the initializer and 0x32AAABA2 in the unlocked state;
    // glibc would read either as a locked word and wait forever.
    const sig_ptr: *u32 = @ptrCast(@alignCast(mutex));
    const is_darwin_sig = struct {
        fn f(w: u32) bool {
            return (w & 0xFFFFFFF0) == 0x32AAABA0;
        }
    }.f;
    if (is_darwin_sig(@atomicLoad(u32, sig_ptr, .acquire))) {
        _ = pthread_mutex_lock(&darwin_static_mutex_init_lock);
        if (is_darwin_sig(@atomicLoad(u32, sig_ptr, .monotonic))) {
            // Apple libpthread static initializers encode the mutex type in the
            // low nibble of the signature (types_internal.h):
            //   ABA7 normal, ABA1 errorcheck, ABA2 recursive, ABA3 firstfit.
            const darwin_sig = @atomicLoad(u32, sig_ptr, .monotonic);
            const lx_type: c_int = switch (darwin_sig & 0xF) {
                0x1 => 2, // ERRORCHECK
                0x2 => 1, // RECURSIVE
                else => 0, // NORMAL (incl. first-fit policy)
            };
            var attr: [64]u8 align(8) = .{0} ** 64;
            _ = pthread_mutexattr_init(&attr);
            _ = pthread_mutexattr_settype(&attr, lx_type);
            var tmp: [64]u8 align(8) = .{0} ** 64;
            _ = pthread_mutex_init(&tmp, &attr);
            _ = pthread_mutexattr_destroy(&attr);
            const dst: *[64]u8 = @ptrCast(mutex);
            @memcpy(dst[4..64], tmp[4..64]);
            @atomicStore(u32, sig_ptr, std.mem.readInt(u32, tmp[0..4], .little), .release);
        }
        _ = pthread_mutex_unlock(&darwin_static_mutex_init_lock);
    }
}

pub fn shim_pthread_mutex_lock(mutex: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutex_lock");
    ensureMutexInit(mutex);
    return pthread_mutex_lock(mutex);
}

pub fn shim_pthread_mutex_trylock(mutex: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutex_trylock");
    ensureMutexInit(mutex);
    return pthread_mutex_trylock(mutex);
}

pub fn shim_pthread_mutex_unlock(mutex: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutex_unlock");
    return pthread_mutex_unlock(mutex);
}

pub fn shim_pthread_mutex_destroy(mutex: *anyopaque) callconv(.c) c_int {
    record("_pthread_mutex_destroy");
    return pthread_mutex_destroy(mutex);
}

fn shim_mach_absolute_time() callconv(.c) u64 {
    record("_mach_absolute_time");
    var ts: std.c.timespec = undefined;
    _ = clock_gettime(1, &ts); // Linux CLOCK_MONOTONIC
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

fn shim_mach_wait_until(deadline: u64) callconv(.c) c_int {
    record("_mach_wait_until");
    var ts: std.c.timespec = undefined;
    _ = clock_gettime(1, &ts); // Linux CLOCK_MONOTONIC, same base as mach_absolute_time
    const now: u64 = @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
    if (deadline > now) {
        const d = deadline - now;
        var req = std.c.timespec{ .sec = @intCast(d / 1_000_000_000), .nsec = @intCast(d % 1_000_000_000) };
        _ = nanosleep(&req, null);
    }
    return 0;
}

const MachTimebaseInfo = extern struct {
    numer: u32,
    denom: u32,
};

fn shim_mach_timebase_info(info: *MachTimebaseInfo) callconv(.c) c_int {
    record("_mach_timebase_info");
    info.numer = 1;
    info.denom = 1;
    return 0;
}

fn shim_arc4random_buf(buf: [*]u8, nbytes: usize) callconv(.c) void {
    record("_arc4random_buf");
    _ = std.os.linux.getrandom(buf, nbytes, 0);
}

fn shim_arc4random() callconv(.c) u32 {
    record("_arc4random");
    var val: u32 = 0;
    _ = std.os.linux.getrandom(@ptrCast(&val), @sizeOf(u32), 0);
    return val;
}

fn sysctlCopyString(oldp: ?*anyopaque, oldlenp: ?*usize, value: []const u8) c_int {
    const need = value.len + 1;
    if (oldlenp) |lp| {
        if (oldp) |op| {
            if (lp.* < need) {
                __errno_location().* = 12; // ENOMEM
                errno.note(-1);
                return -1;
            }
            const dst: [*]u8 = @ptrCast(op);
            @memcpy(dst[0..value.len], value);
            dst[value.len] = 0;
        }
        lp.* = need;
    }
    return 0;
}

fn shim_sysctlbyname(
    name: [*:0]const u8,
    oldp: ?*anyopaque,
    oldlenp: ?*usize,
    newp: ?*const anyopaque,
    newlen: usize,
) callconv(.c) c_int {
    _ = newp;
    _ = newlen;
    record("_sysctlbyname");
    const n = std.mem.span(name);
    var val64: u64 = 0;
    var is_32 = false;
    if (std.mem.eql(u8, n, "hw.ncpu") or std.mem.eql(u8, n, "hw.physicalcpu") or std.mem.eql(u8, n, "hw.logicalcpu")) {
        const cpus = sysconf(84); // _SC_NPROCESSORS_ONLN on Linux
        val64 = if (cpus > 0) @intCast(cpus) else 1;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.pagesize") or std.mem.eql(u8, n, "vm.pagesize")) {
        val64 = 4096;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.memsize")) {
        const pages = sysconf(85); // _SC_PHYS_PAGES on Linux
        const psize = sysconf(30); // _SC_PAGESIZE on Linux
        val64 = if (pages > 0 and psize > 0) @as(u64, @intCast(pages)) * @as(u64, @intCast(psize)) else 0;
    } else if (std.mem.eql(u8, n, "kern.ostype")) {
        return sysctlCopyString(oldp, oldlenp, "Darwin");
    } else if (std.mem.eql(u8, n, "kern.osrelease")) {
        // Synthetic Sonoma-class Darwin release: guests compare versions, and
        // the Linux kernel string ("6.8.0-45-generic") would fail those parses.
        return sysctlCopyString(oldp, oldlenp, "24.6.0");
    } else if (std.mem.eql(u8, n, "machdep.cpu.brand_string")) {
        return sysctlCopyString(oldp, oldlenp, "x86_64 Virtual CPU");
    } else if (std.mem.eql(u8, n, "hw.model")) {
        return sysctlCopyString(oldp, oldlenp, "x86_64");
    } else if (std.mem.eql(u8, n, "hw.cpufrequency")) {
        val64 = 2_600_000_000;
    } else if (std.mem.eql(u8, n, "hw.cachelinesize")) {
        val64 = 64;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.l1icachesize")) {
        val64 = 32768;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.l2cachesize")) {
        val64 = 262144;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.l3cachesize")) {
        val64 = 8_388_608;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "hw.packages") or std.mem.eql(u8, n, "machdep.cpu.core_count")) {
        val64 = 1;
        is_32 = true;
    } else if (std.mem.eql(u8, n, "kern.hostname")) {
        var hbuf: [256]u8 = undefined;
        const hn: []const u8 = if (gethostname(&hbuf, hbuf.len) == 0) std.mem.sliceTo(&hbuf, 0) else "localhost";
        return sysctlCopyString(oldp, oldlenp, hn);
    } else {
        __errno_location().* = 2; // ENOENT
        errno.note(-1);
        return -1;
    }

    const need: usize = if (is_32) 4 else 8;
    if (oldlenp) |lp| {
        if (oldp) |op| {
            if (lp.* < need) {
                __errno_location().* = 12; // ENOMEM
                errno.note(-1);
                return -1;
            }
            if (is_32) {
                @as(*u32, @ptrCast(@alignCast(op))).* = @truncate(val64);
            } else {
                @as(*u64, @ptrCast(@alignCast(op))).* = val64;
            }
        }
        lp.* = need;
    }
    return 0;
}

pub var active_executable_path: ?[]const u8 = null;

var ns_argc_storage: c_int = 0;
var ns_argv_storage: ?[*]const [*:0]const u8 = null;

pub fn setNsArgs(argc: c_int, argv: [*]const [*:0]const u8) void {
    ns_argc_storage = argc;
    ns_argv_storage = argv;
    if (shim_log_enabled) {
        std.debug.print("[argv] argc={d}\n", .{argc});
        var i: usize = 0;
        while (i < @as(usize, @intCast(argc))) : (i += 1) {
            std.debug.print("[argv] [{d}]={s}\n", .{ i, argv[i] });
        }
    }
}

fn shim_NSGetArgc() callconv(.c) *c_int {
    record("__NSGetArgc");
    return &ns_argc_storage;
}

fn shim_NSGetArgv() callconv(.c) *?[*]const [*:0]const u8 {
    record("__NSGetArgv");
    return &ns_argv_storage;
}

var ns_environ_storage: [*c]const [*c]const u8 = null;

fn shim_NSGetEnviron() callconv(.c) *[*c]const [*c]const u8 {
    record("__NSGetEnviron");
    return &ns_environ_storage;
}

fn shim_endpwent() callconv(.c) void {
    record("_endpwent");
    endpwent();
}

fn shim_setpwent() callconv(.c) void {
    record("_setpwent");
    setpwent();
}

fn shim_getpwent() callconv(.c) ?*anyopaque {
    record("_getpwent");
    return getpwent();
}

// Darwin unwind context accessors. No Darwin unwind tables are registered, so
// these only serve code paths that would run during a panic/unwind.
fn shim_unwind_get_uptr(_: ?*anyopaque) callconv(.c) usize {
    record("__Unwind_Get*");
    return 0;
}

fn shim_unwind_set_uptr(_: ?*anyopaque, _: usize) callconv(.c) void {
    record("__Unwind_Set*");
}

fn shim_unwind_get_gr(_: ?*anyopaque, _: c_int) callconv(.c) usize {
    record("__Unwind_GetGR");
    return 0;
}

fn shim_unwind_set_gr(_: ?*anyopaque, _: c_int, _: usize) callconv(.c) void {
    record("__Unwind_SetGR");
}

fn shim_unwind_get_ptr(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("__Unwind_GetPtr");
    return null;
}

fn shim_unwind_get_ip_info(_: ?*anyopaque, before: ?*c_int) callconv(.c) usize {
    record("__Unwind_GetIPInfo");
    if (before) |b| b.* = 0;
    return 0;
}

pub var main_image_base: usize = 0;
pub var main_image_slide: isize = 0;
var main_image_name_z: ?[*:0]const u8 = null;

pub fn setMainImage(allocator: std.mem.Allocator, base: usize, slide: isize, path: []const u8) void {
    main_image_base = base;
    main_image_slide = slide;
    if (main_image_name_z == null) {
        const z = allocator.dupeZ(u8, path) catch return;
        main_image_name_z = z.ptr;
    }
}

fn shim_dyld_image_count() callconv(.c) u32 {
    record("__dyld_image_count");
    return 1;
}

fn shim_dyld_get_image_header(idx: u32) callconv(.c) ?*anyopaque {
    record("__dyld_get_image_header");
    if (idx != 0 or main_image_base == 0) return null;
    return @ptrFromInt(main_image_base);
}

fn shim_dyld_get_image_name(idx: u32) callconv(.c) ?[*:0]const u8 {
    record("__dyld_get_image_name");
    if (idx != 0) return null;
    return main_image_name_z;
}

fn shim_dyld_header_containing_address(addr: ?*const anyopaque) callconv(.c) ?*anyopaque {
    record("__dyld_get_image_header_containing_address");
    const a = addr orelse return null;
    if (main_image_base != 0 and @intFromPtr(a) >= main_image_base) return @ptrFromInt(main_image_base);
    return null;
}

fn shim_dyld_image_path_containing_address(addr: ?*const anyopaque) callconv(.c) ?[*:0]const u8 {
    record("__dyld_image_path_containing_address");
    const a = addr orelse return null;
    if (main_image_base != 0 and @intFromPtr(a) >= main_image_base) return main_image_name_z;
    return null;
}

fn shim_dyld_get_image_vmaddr_slide(idx: u32) callconv(.c) isize {
    record("__dyld_get_image_vmaddr_slide");
    if (idx != 0) return 0;
    return main_image_slide;
}

fn shim_tlv_atexit(func: *const fn (?*anyopaque) callconv(.c) void, arg: ?*anyopaque) callconv(.c) c_int {
    record("__tlv_atexit");
    // glibc's __cxa_thread_atexit_impl keys destructors by a DSO handle and
    // crashed rg at exit when handed ours. The destructor is queued in the
    // same LIFO list as __cxa_atexit and run from runMachoAtexitHandlers.
    _ = pthread_mutex_lock(&macho_atexit_mutex);
    defer _ = pthread_mutex_unlock(&macho_atexit_mutex);
    macho_atexit_fns.append(std.heap.c_allocator, .{ .fn_cxa = func, .arg = arg }) catch {};
    return 0;
}

var darwin_passwd_out: DarwinPasswd = undefined;

fn shim_getentropy(buf: *anyopaque, len: usize) callconv(.c) c_int {
    record("_getentropy");
    return getentropy(buf, len);
}

fn shim_getpwnam(name: [*:0]const u8) callconv(.c) ?*DarwinPasswd {
    record("_getpwnam");
    var buf: [1024]u8 = undefined;
    var res: ?*anyopaque = null;
    if (getpwnam_r(name, &linux_passwd_tmp, &buf, buf.len, &res) != 0 or res == null) return null;
    var out: ?*anyopaque = null;
    fillDarwinPasswd(res, &out);
    return if (out) |p2| @ptrCast(@alignCast(p2)) else null;
}

fn shim_getlogin() callconv(.c) ?[*:0]u8 {
    record("_getlogin");
    return getlogin();
}

fn shim_inet_ntoa(addr: u32) callconv(.c) ?[*:0]u8 {
    record("_inet_ntoa");
    return inet_ntoa(addr);
}

fn shim_proc_pidinfo(_: c_int, _: c_int, _: u64, _: ?*anyopaque, _: c_int) callconv(.c) c_int {
    record("_proc_pidinfo");
    return 0; // no kernel process info; callers must handle 0 bytes
}

fn shim_getttynam(_: c_int) callconv(.c) ?*anyopaque {
    record("_getttynam");
    return null; // no /etc/ttys table on Linux; callers must handle NULL
}

fn fillDarwinPasswd(lx: ?*anyopaque, result: *?*anyopaque) void {
    if (lx == null) {
        result.* = null;
        return;
    }
    const lp: *LinuxPasswd = @ptrCast(@alignCast(lx.?));
    darwin_passwd_out = .{
        .pw_name = lp.pw_name,
        .pw_passwd = lp.pw_passwd,
        .pw_uid = lp.pw_uid,
        .pw_gid = lp.pw_gid,
        .pw_change = 0,
        .pw_class = null,
        .pw_gecos = lp.pw_gecos,
        .pw_dir = lp.pw_dir,
        .pw_shell = lp.pw_shell,
        .pw_expire = 0,
    };
    result.* = @ptrCast(&darwin_passwd_out);
}

fn shim_getpwuid_r(uid: u32, pwd: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) callconv(.c) c_int {
    record("_getpwuid_r");
    _ = pwd;
    var lx: ?*anyopaque = null;
    const rc = getpwuid_r(uid, &linux_passwd_tmp, buf, buflen, &lx);
    if (rc != 0) {
        result.* = null;
        return rc;
    }
    fillDarwinPasswd(lx, result);
    return 0;
}

const LinuxAddrinfo = extern struct {
    ai_flags: c_int,
    ai_family: c_int,
    ai_socktype: c_int,
    ai_protocol: c_int,
    ai_addrlen: u32,
    ai_addr: ?*anyopaque,
    ai_canonname: ?[*:0]u8,
    ai_next: ?*LinuxAddrinfo,
};

// Darwin puts ai_canonname BEFORE ai_addr; glibc does the opposite, so the
// chain returned by getaddrinfo must be rebuilt, not cast.
const DarwinAddrinfo = extern struct {
    ai_flags: c_int,
    ai_family: c_int,
    ai_socktype: c_int,
    ai_protocol: c_int,
    ai_addrlen: u32,
    ai_canonname: ?[*:0]u8,
    ai_addr: ?*anyopaque,
    ai_next: ?*DarwinAddrinfo,
};

const AddrMap = struct { guest: ?*anyopaque = null, linux: ?*LinuxAddrinfo = null };
var addr_maps: [16]AddrMap = [_]AddrMap{.{}} ** 16;
var addr_mutex: [64]u8 align(8) = .{0} ** 64;

fn darwinFamilyOf(linux_family: c_int) c_int {
    return switch (linux_family) {
        10 => 30,
        else => linux_family,
    };
}

fn buildDarwinChain(lx: *LinuxAddrinfo) ?*DarwinAddrinfo {
    var head: ?*DarwinAddrinfo = null;
    var tail: ?*DarwinAddrinfo = null;
    var node: ?*LinuxAddrinfo = lx;
    while (node) |n| {
        const d = std.heap.c_allocator.create(DarwinAddrinfo) catch return head;
        d.* = .{
            .ai_flags = n.ai_flags,
            .ai_family = darwinFamilyOf(n.ai_family),
            .ai_socktype = n.ai_socktype,
            .ai_protocol = n.ai_protocol,
            .ai_addrlen = n.ai_addrlen,
            .ai_canonname = if (n.ai_canonname) |c| std.heap.c_allocator.dupeZ(u8, std.mem.span(c)) catch null else null,
            .ai_addr = null,
            .ai_next = null,
        };
        if (n.ai_addr) |a| {
            const copy = std.heap.c_allocator.alloc(u8, n.ai_addrlen) catch null;
            if (copy) |buf| {
                const src: [*]const u8 = @ptrCast(a);
                const out = std.heap.c_allocator.alloc(u8, sock.max_sockaddr) catch null;
                if (out) |ob| {
                    const written = sock.toDarwin(ob.ptr, src[0..n.ai_addrlen], n.ai_addrlen);
                    d.ai_addrlen = @intCast(written);
                    @memcpy(buf[0..written], ob[0..written]);
                    d.ai_addr = @ptrCast(buf.ptr);
                    std.heap.c_allocator.free(ob);
                } else {
                    std.heap.c_allocator.free(buf);
                }
            }
        }
        if (tail) |t| t.ai_next = d else head = d;
        tail = d;
        node = n.ai_next;
    }
    return head;
}

fn freeDarwinChain(head: ?*DarwinAddrinfo) void {
    var node = head;
    while (node) |n| {
        const next = n.ai_next;
        if (n.ai_canonname) |c| std.heap.c_allocator.free(std.mem.span(c));
        if (n.ai_addr) |a| {
            const slice: [*]u8 = @ptrCast(a);
            std.heap.c_allocator.free(slice[0..n.ai_addrlen]);
        }
        std.heap.c_allocator.destroy(n);
        node = next;
    }
}

// Darwin EAI_* are small positive numbers; Linux glibc uses negative values.
pub fn darwinEaiFromLinux(rc: c_int) c_int {
    if (rc == 0) return 0;
    return switch (rc) {
        -1 => 3, // EAI_BADFLAGS
        -2 => 8, // EAI_NONAME
        -3 => 2, // EAI_AGAIN
        -4 => 4, // EAI_FAIL
        -5 => 7, // EAI_NODATA
        -6 => 5, // EAI_FAMILY
        -7 => 10, // EAI_SOCKTYPE
        -8 => 9, // EAI_SERVICE
        -10 => 6, // EAI_MEMORY
        -11 => 11, // EAI_SYSTEM
        -12 => 14, // EAI_OVERFLOW
        else => 4,
    };
}

// Darwin AI_NUMERICSERV is 0x1000; Linux uses 0x400. Other common flags match.
pub fn linuxAiFlagsFromDarwin(flags: c_int) c_int {
    var out = flags & ~@as(c_int, 0x1000);
    if ((flags & 0x1000) != 0) out |= 0x400;
    return out;
}

fn shim_getaddrinfo(node: ?[*:0]const u8, service: ?[*:0]const u8, hints: ?*const DarwinAddrinfo, res: *?*DarwinAddrinfo) callconv(.c) c_int {
    record("_getaddrinfo");
    var lx_hints: LinuxAddrinfo = std.mem.zeroes(LinuxAddrinfo);
    var lx_ptr: ?*const LinuxAddrinfo = null;
    if (hints) |h| {
        lx_hints.ai_flags = linuxAiFlagsFromDarwin(h.ai_flags);
        lx_hints.ai_family = sock.linuxFamily(h.ai_family);
        lx_hints.ai_socktype = h.ai_socktype;
        lx_hints.ai_protocol = h.ai_protocol;
        lx_ptr = &lx_hints;
    }
    var lx_res: ?*LinuxAddrinfo = null;
    const rc = getaddrinfo(node, service, lx_ptr, &lx_res);
    if (rc != 0) {
        res.* = null;
        return darwinEaiFromLinux(rc);
    }
    const head = buildDarwinChain(lx_res.?) orelse {
        freeaddrinfo(lx_res);
        res.* = null;
        return 6; // EAI_MEMORY
    };
    res.* = head;

    _ = pthread_mutex_lock(&addr_mutex);
    for (&addr_maps) |*m| if (m.guest == null) {
        m.guest = @ptrCast(head);
        m.linux = lx_res;
        break;
    };
    _ = pthread_mutex_unlock(&addr_mutex);
    return 0;
}

fn shim_freeaddrinfo(res: ?*DarwinAddrinfo) callconv(.c) void {
    record("_freeaddrinfo");
    const guest = res orelse return;
    var linux: ?*LinuxAddrinfo = null;
    _ = pthread_mutex_lock(&addr_mutex);
    for (&addr_maps) |*m| if (m.guest == @as(?*anyopaque, @ptrCast(guest))) {
        linux = m.linux;
        m.guest = null;
        m.linux = null;
        break;
    };
    _ = pthread_mutex_unlock(&addr_mutex);
    freeDarwinChain(guest);
    if (linux) |l| freeaddrinfo(l);
}

const LinuxUtsname = extern struct {
    sysname: [65]u8,
    nodename: [65]u8,
    release: [65]u8,
    version: [65]u8,
    machine: [65]u8,
    domainname: [65]u8,
};

fn shim_uname(buf: *anyopaque) callconv(.c) c_int {
    record("_uname");
    var lx: LinuxUtsname = undefined;
    if (uname(&lx) != 0) return -1;
    const out: [*]u8 = @ptrCast(buf);
    @memset(out[0..1280], 0); // Darwin: five 256-byte fields, no domainname
    const fields = [_][65]u8{ lx.sysname, lx.nodename, lx.release, lx.version, lx.machine };
    for (fields, 0..) |f, i| {
        var n: usize = 0;
        while (n < 64 and f[n] != 0) : (n += 1) {}
        @memcpy(out[i * 256 .. i * 256 + n], f[0..n]);
    }
    return 0;
}

fn shim_rwlock_init(l: *anyopaque, a: ?*const anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_init");
    return rwlock_shim.init(l, a);
}
fn shim_rwlock_destroy(l: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_destroy");
    return rwlock_shim.destroy(l);
}
fn shim_rwlock_rdlock(l: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_rdlock");
    return rwlock_shim.rdlock(l);
}
fn shim_rwlock_wrlock(l: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_wrlock");
    return rwlock_shim.wrlock(l);
}
fn shim_rwlock_unlock(l: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_unlock");
    return rwlock_shim.unlock(l);
}

fn shim_memset_s(dst: [*]u8, smax: usize, value: c_int, n: usize) callconv(.c) c_int {
    record("_memset_s");
    if (n > smax) return 22; // EINVAL
    @memset(dst[0..n], @truncate(@as(u32, @bitCast(value))));
    return 0;
}

fn shim_issetugid() callconv(.c) c_int {
    record("_issetugid");
    return 0; // not running setuid/setgid
}

fn shim_getdtablesize() callconv(.c) c_int {
    record("_getdtablesize");
    var lim: [2]u64 = .{ 0, 0 };
    // Linux RLIMIT_NOFILE is 7; the guest never passes the resource.
    if (getrlimit(7, &lim) == 0 and lim[0] > 0) {
        return if (lim[0] > std.math.maxInt(c_int)) std.math.maxInt(c_int) else @intCast(lim[0]);
    }
    return 256;
}

var stack_query_attr: [64]u8 align(16) = undefined;

fn shim_pthread_get_stackaddr_np(th: usize) callconv(.c) ?*anyopaque {
    record("_pthread_get_stackaddr_np");
    if (pthread_getattr_np(th, &stack_query_attr) != 0) return null;
    var addr: ?*anyopaque = null;
    var size: usize = 0;
    if (pthread_attr_getstack(&stack_query_attr, &addr, &size) != 0) return null;
    const base = @intFromPtr(addr.?) + size; // Darwin returns the high end
    return @ptrFromInt(base);
}

fn shim_pthread_get_stacksize_np(th: usize) callconv(.c) usize {
    record("_pthread_get_stacksize_np");
    if (pthread_getattr_np(th, &stack_query_attr) != 0) return 0;
    var addr: ?*anyopaque = null;
    var size: usize = 0;
    if (pthread_attr_getstack(&stack_query_attr, &addr, &size) != 0) return 0;
    return size;
}

// A loader must not change the host process credentials. Every privilege call
// is refused (EPERM) instead of being forwarded to the Linux kernel.
fn shim_deny_privilege_change(_: u32) callconv(.c) c_int {
    record("_set*id");
    __errno_location().* = 1; // EPERM
    errno.note(-1);
    return -1;
}
fn shim_deny_setgroups(_: c_int, _: ?*const u32) callconv(.c) c_int {
    record("_setgroups");
    __errno_location().* = 1;
    errno.note(-1);
    return -1;
}

var sockaddr_scratch: [sock.max_sockaddr]u8 = undefined;

fn shim_fsetxattr(fd: c_int, name: [*:0]const u8, value: ?*const anyopaque, size: usize, position: u32, options: c_int) callconv(.c) c_int {
    record("_fsetxattr");
    _ = position; // Darwin's position argument has no Linux equivalent
    return fsetxattr(fd, name, value, size, options);
}

// Darwin regex_t is smaller than glibc's; guest regexes get a shadow buffer.
const RegSlot = struct { guest: ?*anyopaque = null, space: [128]u8 align(16) = undefined, live: bool = false };
var reg_slots: [16]RegSlot = [_]RegSlot{.{}} ** 16;
var reg_mutex: [64]u8 align(8) = .{0} ** 64;

fn regSlotFor(guest: *anyopaque) ?*RegSlot {
    _ = pthread_mutex_lock(&reg_mutex);
    defer _ = pthread_mutex_unlock(&reg_mutex);
    for (&reg_slots) |*r| if (r.live and r.guest == guest) return r;
    for (&reg_slots) |*r| if (!r.live) {
        r.guest = guest;
        r.live = true;
        return r;
    };
    return null;
}

fn regSlotFind(guest: *anyopaque) ?*RegSlot {
    _ = pthread_mutex_lock(&reg_mutex);
    defer _ = pthread_mutex_unlock(&reg_mutex);
    for (&reg_slots) |*r| if (r.live and r.guest == guest) return r;
    return null;
}

fn shim_regcomp(preg: *anyopaque, pattern: [*:0]const u8, cflags: c_int) callconv(.c) c_int {
    record("_regcomp");
    const r = regSlotFor(preg) orelse return 12;
    return regcomp(&r.space, pattern, cflags);
}

fn shim_regexec(preg: *const anyopaque, string: [*:0]const u8, nmatch: usize, pmatch: ?*anyopaque, eflags: c_int) callconv(.c) c_int {
    record("_regexec");
    const r = regSlotFind(@constCast(preg)) orelse return 1;
    return regexec(&r.space, string, nmatch, pmatch, eflags);
}

fn shim_regfree(preg: *anyopaque) callconv(.c) void {
    record("_regfree");
    const r = regSlotFind(preg) orelse return;
    regfree(&r.space);
    _ = pthread_mutex_lock(&reg_mutex);
    r.live = false;
    r.guest = null;
    _ = pthread_mutex_unlock(&reg_mutex);
}

fn uuidHex(v: u8, upper: bool) u8 {
    const hex = if (upper) "0123456789ABCDEF" else "0123456789abcdef";
    return hex[v];
}

fn shim_uuid_unparse(u: *const [16]u8, out: [*]u8) callconv(.c) void {
    record("_uuid_unparse");
    var o: usize = 0;
    for (u, 0..) |b, i| {
        if (i == 4 or i == 6 or i == 8 or i == 10) {
            out[o] = '-';
            o += 1;
        }
        out[o] = uuidHex(b >> 4, false);
        out[o + 1] = uuidHex(b & 0xF, false);
        o += 2;
    }
    out[o] = 0;
}

fn shim_uuid_unparse_upper(u: *const [16]u8, out: [*]u8) callconv(.c) void {
    record("_uuid_unparse_upper");
    var o: usize = 0;
    for (u, 0..) |b, i| {
        if (i == 4 or i == 6 or i == 8 or i == 10) {
            out[o] = '-';
            o += 1;
        }
        out[o] = uuidHex(b >> 4, true);
        out[o + 1] = uuidHex(b & 0xF, true);
        o += 2;
    }
    out[o] = 0;
}

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn shim_uuid_parse(in: [*:0]const u8, out: *[16]u8) callconv(.c) c_int {
    record("_uuid_parse");
    var o: usize = 0;
    var i: usize = 0;
    while (in[i] != 0 and o < 16) : (i += 1) {
        if (in[i] == '-') continue;
        const hi = hexVal(in[i]) orelse return -1;
        i += 1;
        const lo = hexVal(in[i]) orelse return -1;
        out[o] = (hi << 4) | lo;
        o += 1;
    }
    return if (o == 16) 0 else -1;
}

fn shim_uuid_clear(u: *[16]u8) callconv(.c) void {
    record("_uuid_clear");
    @memset(u, 0);
}

fn shim_uuid_is_null(u: *const [16]u8) callconv(.c) c_int {
    record("_uuid_is_null");
    for (u) |b| if (b != 0) return 0;
    return 1;
}

fn shim_uuid_generate(out: *[16]u8) callconv(.c) void {
    record("_uuid_generate");
    const rc = std.os.linux.getrandom(out, 16, 0);
    if (@as(isize, @bitCast(rc)) < 0) @memset(out, 0);
    out[6] = (out[6] & 0x0F) | 0x40; // version 4
    out[8] = (out[8] & 0x3F) | 0x80; // variant RFC 4122
}

fn shim_uuid_generate_time(out: *[16]u8) callconv(.c) void {
    record("_uuid_generate_time");
    // RFC 4122 v1: 60-bit count of 100 ns intervals since 1582-10-15.
    var ts_now: std.c.timespec = undefined;
    const cg = clock_gettime(0, &ts_now); // CLOCK_REALTIME
    const ns: i128 = if (cg == 0) @as(i128, ts_now.sec) * 1_000_000_000 + @as(i128, ts_now.nsec) else 0;
    var t: i128 = @divTrunc(ns, 100) + 122192928000000000;
    if (t < 0) t = 0;
    const ts: u64 = @truncate(@as(u128, @intCast(t)));
    var rnd: [16]u8 = undefined;
    const rc = std.os.linux.getrandom(&rnd, rnd.len, 0);
    if (@as(isize, @bitCast(rc)) < 0) @memset(&rnd, 0);
    const time_low: u32 = @truncate(ts);
    const time_mid: u16 = @truncate(ts >> 32);
    const time_hi: u16 = @intCast(0x1000 | ((ts >> 48) & 0x0fff));
    out[0] = @truncate(time_low >> 24);
    out[1] = @truncate(time_low >> 16);
    out[2] = @truncate(time_low >> 8);
    out[3] = @truncate(time_low);
    out[4] = @truncate(time_mid >> 8);
    out[5] = @truncate(time_mid);
    out[6] = @truncate(time_hi >> 8);
    out[7] = @truncate(time_hi);
    const cs: u16 = (@as(u16, rnd[0]) << 8 | @as(u16, rnd[1])) & 0x3fff;
    out[8] = @intCast(0x80 | (cs >> 8));
    out[9] = @truncate(cs);
    out[10] = rnd[2] | 0x01; // random node, multicast bit set
    out[11] = rnd[3];
    out[12] = rnd[4];
    out[13] = rnd[5];
    out[14] = rnd[6];
    out[15] = rnd[7];
}

fn shim_strlcpy(dst: [*]u8, src: [*:0]const u8, size: usize) callconv(.c) usize {
    record("_strlcpy");
    const n = std.mem.len(src);
    if (size != 0) {
        const c = @min(n, size - 1);
        @memcpy(dst[0..c], src[0..c]);
        dst[c] = 0;
    }
    return n;
}

fn shim_strlcat(dst: [*]u8, src: [*:0]const u8, size: usize) callconv(.c) usize {
    record("_strlcat");
    var dl: usize = 0;
    while (dl < size and dst[dl] != 0) : (dl += 1) {}
    const sl = std.mem.len(src);
    if (dl == size) return size + sl;
    const c = @min(sl, size - dl - 1);
    @memcpy(dst[dl .. dl + c], src[0..c]);
    dst[dl + c] = 0;
    return dl + sl;
}

fn shim_regerror(errcode: c_int, preg: *const anyopaque, errbuf: [*]u8, size: usize) callconv(.c) usize {
    record("_regerror");
    const r = regSlotFind(@constCast(preg)) orelse return 0;
    return regerror(errcode, &r.space, errbuf, size);
}

fn shim_inet_ntop(af: c_int, src: ?*const anyopaque, dst: [*]u8, size: u32) callconv(.c) ?[*:0]const u8 {
    record("_inet_ntop");
    return inet_ntop(sock.linuxFamily(af), src, dst, size);
}

fn shim_inet_pton(af: c_int, src: [*:0]const u8, dst: ?*anyopaque) callconv(.c) c_int {
    record("_inet_pton");
    return inet_pton(sock.linuxFamily(af), src, dst);
}

fn shim_fseeko(stream: *anyopaque, off: i64, whence: c_int) callconv(.c) c_int {
    record("_fseeko");
    return fseeko(unwrapFile(stream), off, whence);
}

fn shim_socket(domain: c_int, kind: c_int, proto: c_int) callconv(.c) c_int {
    record("_socket");
    const rc = socket(sock.linuxFamily(domain), kind, proto);
    errno.note(rc);
    return rc;
}

fn shim_bind(fd: c_int, addr: ?*const anyopaque, len: u32) callconv(.c) c_int {
    record("_bind");
    const rc = blk: {
        if (addr == null) break :blk bind(fd, null, len);
        const src: [*]const u8 = @ptrCast(addr.?);
        const n = sock.toLinux(&sockaddr_scratch, src, len);
        break :blk bind(fd, &sockaddr_scratch, @intCast(n));
    };
    errno.note(rc);
    return rc;
}

fn shim_connect(fd: c_int, addr: ?*const anyopaque, len: u32) callconv(.c) c_int {
    record("_connect");
    const rc = blk: {
        if (addr == null) break :blk connect(fd, null, len);
        const src: [*]const u8 = @ptrCast(addr.?);
        const n = sock.toLinux(&sockaddr_scratch, src, len);
        break :blk connect(fd, &sockaddr_scratch, @intCast(n));
    };
    errno.note(rc);
    return rc;
}

fn shim_accept(fd: c_int, addr: ?*anyopaque, len: ?*u32) callconv(.c) c_int {
    record("_accept");
    if (addr == null) {
        const rc0 = accept(fd, null, len);
        errno.note(rc0);
        return rc0;
    }
    var lx_len: u32 = @sizeOf(sock.DarwinSockaddrIn6);
    const rc = accept(fd, &sockaddr_scratch, &lx_len);
    if (rc < 0) {
        errno.note(rc);
        return rc;
    }
    if (len) |lp| {
        const n = sock.toDarwin(@ptrCast(addr.?), sockaddr_scratch[0..lx_len], lx_len);
        lp.* = @intCast(n);
    }
    return rc;
}

fn shim_getsockname(fd: c_int, addr: ?*anyopaque, len: ?*u32) callconv(.c) c_int {
    record("_getsockname");
    if (addr == null) return getsockname(fd, null, len);
    var lx_len: u32 = @sizeOf(sock.DarwinSockaddrIn6);
    const rc = getsockname(fd, &sockaddr_scratch, &lx_len);
    if (rc < 0) {
        errno.note(rc);
        return rc;
    }
    if (len) |lp| {
        const n = sock.toDarwin(@ptrCast(addr.?), sockaddr_scratch[0..lx_len], lx_len);
        lp.* = @intCast(n);
    }
    return rc;
}

fn shim_getpeername(fd: c_int, addr: ?*anyopaque, len: ?*u32) callconv(.c) c_int {
    record("_getpeername");
    if (addr == null) return getpeername(fd, null, len);
    var lx_len: u32 = @sizeOf(sock.DarwinSockaddrIn6);
    const rc = getpeername(fd, &sockaddr_scratch, &lx_len);
    if (rc < 0) {
        errno.note(rc);
        return rc;
    }
    if (len) |lp| {
        const n = sock.toDarwin(@ptrCast(addr.?), sockaddr_scratch[0..lx_len], lx_len);
        lp.* = @intCast(n);
    }
    return rc;
}

fn shim_sendto(fd: c_int, buf: ?*const anyopaque, n: usize, flags: c_int, addr: ?*const anyopaque, len: u32) callconv(.c) isize {
    record("_sendto");
    if (addr == null) return sendto(fd, buf, n, flags, null, len);
    const src: [*]const u8 = @ptrCast(addr.?);
    const clen = sock.toLinux(&sockaddr_scratch, src, len);
    return sendto(fd, buf, n, flags, &sockaddr_scratch, @intCast(clen));
}

fn shim_recvfrom(fd: c_int, buf: ?*anyopaque, n: usize, flags: c_int, addr: ?*anyopaque, len: ?*u32) callconv(.c) isize {
    record("_recvfrom");
    if (addr == null) return recvfrom(fd, buf, n, flags, null, len);
    var lx_len: u32 = @sizeOf(sock.DarwinSockaddrIn6);
    const rc = recvfrom(fd, buf, n, flags, &sockaddr_scratch, &lx_len);
    if (rc < 0) return rc;
    if (len) |lp| {
        const clen = sock.toDarwin(@ptrCast(addr.?), sockaddr_scratch[0..lx_len], lx_len);
        lp.* = @intCast(clen);
    }
    return rc;
}

fn darwinSockOptToLinux(name: c_int) c_int {
    return switch (name) {
        0x0001 => 1, // SO_DEBUG
        0x0004 => 2, // SO_REUSEADDR
        0x0008 => 9, // SO_KEEPALIVE
        0x0010 => 5, // SO_DONTROUTE
        0x0020 => 6, // SO_BROADCAST
        0x0080 => 13, // SO_LINGER
        0x0100 => 10, // SO_OOBINLINE
        0x0200 => 15, // SO_REUSEPORT
        0x0400 => 29, // SO_TIMESTAMP
        0x1001 => 7, // SO_SNDBUF
        0x1002 => 8, // SO_RCVBUF
        0x1003 => 19, // SO_SNDLOWAT
        0x1004 => 18, // SO_RCVLOWAT
        0x1005 => 21, // SO_SNDTIMEO
        0x1006 => 20, // SO_RCVTIMEO
        0x1007 => 4, // SO_ERROR
        0x1008 => 3, // SO_TYPE
        else => name,
    };
}

fn darwinTcpOptToLinux(name: c_int) c_int {
    return switch (name) {
        0x01 => 1, // TCP_NODELAY
        0x02 => 2, // TCP_MAXSEG
        0x10 => 4, // TCP_KEEPALIVE -> TCP_KEEPIDLE
        0x101 => 5, // TCP_KEEPINTVL
        0x102 => 6, // TCP_KEEPCNT
        else => name,
    };
}

fn shim_setsockopt(fd: c_int, level: c_int, name: c_int, val: ?*const anyopaque, len: u32) callconv(.c) c_int {
    record("_setsockopt");
    // SO_NOSIGPIPE exists only on Darwin; ignoring it is the documented effect.
    if (level == 0xffff and name == 0x1022) return 0;
    const lx_level: c_int = if (level == 0xffff) 1 else level; // SOL_SOCKET 0xffff -> 1
    const lx_name: c_int = if (level == 0xffff)
        darwinSockOptToLinux(name)
    else if (level == 6)
        darwinTcpOptToLinux(name) // IPPROTO_TCP
    else
        name;
    const rc = setsockopt(fd, lx_level, lx_name, val, len);
    errno.note(rc);
    return rc;
}

fn shim_getsockopt(fd: c_int, level: c_int, name: c_int, val: ?*anyopaque, len: ?*u32) callconv(.c) c_int {
    record("_getsockopt");
    const lx_level: c_int = if (level == 0xffff) 1 else level;
    const lx_name: c_int = if (level == 0xffff) darwinSockOptToLinux(name) else name;
    const rc = getsockopt(fd, lx_level, lx_name, val, len);
    if (rc == 0 and lx_level == 1 and lx_name == 4 and val != null) { // SO_ERROR
        const p: *c_int = @ptrCast(@alignCast(val.?));
        p.* = linuxErrnoToDarwin(p.*);
    }
    errno.note(rc);
    return rc;
}

// Darwin's pthread_{set,get}name_np act on the CURRENT thread (they have no
// pthread_t argument); glibc's take one. Passing one through shifts the
// arguments and crashes. These wrappers insert pthread_self().
fn shim_pthread_setname_np(name: [*:0]const u8) callconv(.c) c_int {
    record("_pthread_setname_np");
    return pthread_setname_np(pthread_self(), name);
}

fn shim_pthread_getname_np(buf: [*]u8, len: usize) callconv(.c) c_int {
    record("_pthread_getname_np");
    return pthread_getname_np(pthread_self(), buf, len);
}

fn shim_fnmalch(pattern: [*:0]const u8, string: [*:0]const u8, darwin_flags: c_int) callconv(.c) c_int {
    record("_fnmatch");
    var lx: c_int = darwin_flags & ~@as(c_int, 0x3);
    if ((darwin_flags & 0x1) != 0) lx |= 0x2; // FNM_NOESCAPE
    if ((darwin_flags & 0x2) != 0) lx |= 0x1; // FNM_PATHNAME
    return fnmatch(pattern, string, lx);
}

fn shim_getifaddrs(ifap: *?*anyopaque) callconv(.c) c_int {
    record("_getifaddrs");
    return getifaddrs(ifap);
}

fn shim_freeifaddrs(ifa: ?*anyopaque) callconv(.c) void {
    record("_freeifaddrs");
    freeifaddrs(ifa);
}

fn shim_if_nametoindex(name: [*:0]const u8) callconv(.c) c_uint {
    record("_if_nametoindex");
    return if_nametoindex(name);
}

fn shim_sysctl(name: [*]c_int, namelen: c_uint, oldp: ?*anyopaque, oldlenp: ?*usize, _: ?*anyopaque, _: usize) callconv(.c) c_int {
    record("_sysctl");
    if (namelen >= 2 and name[0] == 6) { // CTL_HW
        const out = oldp orelse {
            __errno_location().* = 22;
            errno.note(-1);
            return -1;
        };
        switch (name[1]) {
            7 => { // HW_PAGESIZE
                @as(*c_int, @ptrCast(@alignCast(out))).* = 4096;
                if (oldlenp) |lp| lp.* = 4;
                return 0;
            },
            3 => { // HW_NCPU
                @as(*c_int, @ptrCast(@alignCast(out))).* = @intCast(sysconf(84)); // _SC_NPROCESSORS_ONLN
                if (oldlenp) |lp| lp.* = 4;
                return 0;
            },
            24 => { // HW_MEMSIZE
                @as(*u64, @ptrCast(@alignCast(out))).* = @intCast(sysconf(85) * 4096); // _SC_PHYS_PAGES * page
                if (oldlenp) |lp| lp.* = 8;
                return 0;
            },
            else => {},
        }
    }
    if (namelen >= 2 and name[0] == 1) { // CTL_KERN
        const value: ?[]const u8 = switch (name[1]) {
            1 => "Darwin", // KERN_OSTYPE
            2 => "24.6.0", // KERN_OSRELEASE
            else => null,
        };
        if (value) |v| {
            const need = v.len + 1;
            if (oldlenp) |lp| {
                if (oldp) |op| {
                    if (lp.* < need) {
                        __errno_location().* = 12; // ENOMEM
                        errno.note(-1);
                        return -1;
                    }
                    const dst: [*]u8 = @ptrCast(op);
                    @memcpy(dst[0..v.len], v);
                    dst[v.len] = 0;
                }
                lp.* = need;
                return 0;
            }
            __errno_location().* = 22;
            errno.note(-1);
            return -1;
        }
    }
    if (namelen >= 2 and name[0] == 1 and name[1] == 115) { // KERN_PROC? not supported
        __errno_location().* = 2;
        errno.note(-1);
        return -1;
    }
    // Darwin CTL_* MIB values do not match Linux; refuse instead of lying.
    __errno_location().* = 2; // ENOENT
    errno.note(-1);
    return -1;
}

fn shim_connectx(_: c_int, _: ?*const anyopaque, _: u32, _: ?*const anyopaque, _: u32, _: ?*anyopaque, _: ?*u32) callconv(.c) c_int {
    record("_connectx");
    __errno_location().* = 38; // ENOSYS
    return -1;
}

fn shim_CCRandomGenerateBytes(buf: ?*anyopaque, len: usize) callconv(.c) c_int {
    record("_CCRandomGenerateBytes");
    const b = buf orelse return -1;
    const bytes: [*]u8 = @ptrCast(b);
    const rc = std.os.linux.getrandom(bytes, len, 0);
    return if (@as(isize, @bitCast(rc)) < 0) -1 else 0;
}

fn shim_CC_SHA256(data: ?*const anyopaque, len: u32, md: ?[*]u8) callconv(.c) ?[*]u8 {
    record("_CC_SHA256");
    var out: [32]u8 = undefined;
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    if (data) |d| {
        const bytes: [*]const u8 = @ptrCast(d);
        hasher.update(bytes[0..len]);
    }
    hasher.final(&out);
    if (md) |m| @memcpy(m[0..32], &out);
    return md;
}

fn shim_SCDynamicStoreCopyProxies(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_SCDynamicStoreCopyProxies");
    return null; // no system proxy configuration
}

fn shim_getnameinfo(addr: ?*const anyopaque, addrlen: u32, host: ?[*]u8, hostlen: u32, serv: ?[*]u8, servlen: u32, darwin_flags: c_int) callconv(.c) c_int {
    record("_getnameinfo");
    var lx: c_int = 0;
    if ((darwin_flags & 0x1) != 0) lx |= 0x4; // NI_NOFQDN
    if ((darwin_flags & 0x2) != 0) lx |= 0x1; // NI_NUMERICHOST
    if ((darwin_flags & 0x4) != 0) lx |= 0x8; // NI_NAMEREQD
    if ((darwin_flags & 0x8) != 0) lx |= 0x2; // NI_NUMERICSERV
    if ((darwin_flags & 0x10) != 0) lx |= 0x10; // NI_DGRAM
    return darwinEaiFromLinux(getnameinfo(addr, addrlen, host, hostlen, serv, servlen, lx));
}

fn shim_pthread_cond_timedwait_relative(cond: *anyopaque, mutex: *anyopaque, rel: ?*const anyopaque) callconv(.c) c_int {
    record("_pthread_cond_timedwait_relative_np");
    ensureCondInit(cond);
    ensureMutexInit(mutex);
    var now: std.c.timespec = undefined;
    _ = clock_gettime(0, &now); // CLOCK_REALTIME
    var deadline = now;
    if (rel) |r| {
        const rt: *const std.c.timespec = @ptrCast(@alignCast(r));
        deadline.sec += rt.sec;
        deadline.nsec += rt.nsec;
        if (deadline.nsec >= 1_000_000_000) {
            deadline.sec += 1;
            deadline.nsec -= 1_000_000_000;
        }
    }
    const rc = pthread_cond_timedwait(cond, mutex, &deadline);
    if (rc != 0 and shim_log_enabled) {
        const cq: [*]const u32 = @ptrCast(@alignCast(cond));
        std.debug.print("[cond_timedwait_rel] rc={d} cond0=0x{x} cond1=0x{x}\n", .{ rc, cq[0], cq[1] });
    }
    return if (rc == 0) 0 else linuxErrnoToDarwin(rc);
}

fn shim_res_fail() callconv(.c) c_int {
    record("_res_9_*");
    __errno_location().* = 38;
    errno.note(-1);
    return -1;
}
fn shim_res_zero() callconv(.c) c_int {
    record("_res_9_*");
    return 0;
}
fn shim_mach_vm_region_fail() callconv(.c) c_int {
    record("_mach_vm_region");
    return 1; // KERN_INVALID_ADDRESS
}
fn shim_proc_regionfilename(_: c_int, _: u64, _: ?*anyopaque, size: ?*u32) callconv(.c) c_int {
    record("_proc_regionfilename");
    if (size) |sz| sz.* = 0;
    return 0;
}
fn shim_notify_is_valid_token(_: c_int) callconv(.c) c_int {
    record("_notify_is_valid_token");
    return 0;
}
fn shim_xpc_date_null() callconv(.c) ?*anyopaque {
    record("_xpc_date_create_from_current");
    return null;
}
fn shim_fcopyfile(_: c_int, _: c_int, _: ?*anyopaque, _: u32) callconv(.c) c_int {
    record("_fcopyfile");
    __errno_location().* = 38;
    errno.note(-1);
    return -1;
}

fn shim_ulock_wait2(_: u32, _: ?*anyopaque, _: u64, _: u64, _: u64) callconv(.c) c_int {
    record("___ulock_wait2");
    __errno_location().* = 38;
    errno.note(-1);
    return -1;
}
fn shim_ulock_wake(_: u32, _: ?*anyopaque, _: u64) callconv(.c) c_int {
    record("___ulock_wake");
    __errno_location().* = 38;
    errno.note(-1);
    return -1;
}

fn shim_mkdirat(dirfd_in: c_int, path: [*:0]const u8, mode: c_uint) callconv(.c) c_int {
    record("_mkdirat");
    const d: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return mkdirat(d, path, mode);
}
fn shim_renameat(od: c_int, op: [*:0]const u8, nd: c_int, np: [*:0]const u8) callconv(.c) c_int {
    record("_renameat");
    const lod: c_int = if (od == -2) -100 else od;
    const lnd: c_int = if (nd == -2) -100 else nd;
    return renameat(lod, op, lnd, np);
}
fn shim_symlinkat(target: [*:0]const u8, newdirfd: c_int, linkpath: [*:0]const u8) callconv(.c) c_int {
    record("_symlinkat");
    const d: c_int = if (newdirfd == -2) -100 else newdirfd;
    return symlinkat(target, d, linkpath);
}
fn shim_fchownat(dirfd_in: c_int, path: [*:0]const u8, owner: u32, group: u32, darwin_flags: c_int) callconv(.c) c_int {
    record("_fchownat");
    const d: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return fchownat(d, path, owner, group, darwinAtFlagsToLinux(darwin_flags));
}

fn shim_linkat(od: c_int, op: [*:0]const u8, nd: c_int, np: [*:0]const u8, darwin_flags: c_int) callconv(.c) c_int {
    record("_linkat");
    var lx: c_int = darwin_flags & ~@as(c_int, 0x40);
    if ((darwin_flags & 0x40) != 0) lx |= 0x400; // AT_SYMLINK_FOLLOW
    const lod: c_int = if (od == -2) -100 else od;
    const lnd: c_int = if (nd == -2) -100 else nd;
    return linkat(lod, op, lnd, np, lx);
}

fn shim_fchmodat(dirfd_in: c_int, path: [*:0]const u8, mode: c_uint, darwin_flags: c_int) callconv(.c) c_int {
    record("_fchmodat");
    const lx_dirfd: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return fchmodat(lx_dirfd, path, mode, darwinAtFlagsToLinux(darwin_flags));
}

fn shim_getdirentries64(fd: c_int, buf: ?*anyopaque, nbytes: usize, basep: ?*i64) callconv(.c) isize {
    record("__getdirentries64");
    _ = fd;
    _ = buf;
    _ = nbytes;
    if (basep) |b| b.* = 0;
    __errno_location().* = 38; // ENOSYS: Linux dirent layout differs
    return -1;
}

fn shim_kqueue() callconv(.c) c_int {
    record("_kqueue");
    const rc = kq.kqueueCreate();
    errno.note(rc);
    return rc;
}

fn shim_kevent(kqueue_fd: c_int, changelist: ?[*]const kq.Kevent, nchanges: c_int, eventlist: ?[*]kq.Kevent, nevents: c_int, timeout: ?*const std.c.timespec) callconv(.c) c_int {
    record("_kevent");
    const rc = kq.kevent(kqueue_fd, changelist, nchanges, eventlist, nevents, timeout);
    errno.note(rc);
    return rc;
}

fn rewriteBrewAlloc(arg: [*:0]const u8) ?[*:0]const u8 {
    const root = brew_prefix orelse return null;
    const marker = "/usr/local/Cellar/";
    const text = std.mem.span(arg);
    const idx = std.mem.indexOf(u8, text, marker) orelse return null;
    const out_len = text.len - marker.len + root.len + 1;
    const buf = std.heap.c_allocator.alloc(u8, out_len + 1) catch return null;
    @memcpy(buf[0..idx], text[0..idx]);
    @memcpy(buf[idx .. idx + root.len], root);
    buf[idx + root.len] = '/';
    @memcpy(buf[idx + root.len + 1 .. out_len], text[idx + marker.len ..]);
    buf[out_len] = 0;
    return @ptrCast(buf.ptr);
}

var loader_lib_dir_z: [8][*:0]const u8 = undefined;
var loader_lib_dir_n: usize = 0;

pub fn setLoaderLibDirs(dirs: []const []const u8) void {
    loader_lib_dir_n = 0;
    for (dirs) |d| {
        if (loader_lib_dir_n >= loader_lib_dir_z.len) break;
        loader_lib_dir_z[loader_lib_dir_n] = std.heap.c_allocator.dupeZ(u8, d) catch continue;
        loader_lib_dir_n += 1;
    }
}

fn isGuestMachO(path: [*:0]const u8) bool {
    const fd = open(path, 0, @as(c_uint, 0));
    if (fd < 0) return false;
    defer _ = close(fd);
    var magic: [4]u8 = undefined;
    const n = read(fd, &magic, 4);
    if (n != 4) return false;
    const m = std.mem.readInt(u32, &magic, .little);
    return m == 0xfeedfacf or m == 0xfeedface or m == 0xcefaedfe or m == 0xcffaedfe;
}

/// A guest `execve` of a Mach-O cannot be handed to the kernel: re-enter this
/// loader as a child process instead (the guest process is replaced).
fn reexecGuestMachO(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int {
    if (!isGuestMachO(path)) return -1;
    var args: [192]?[*:0]const u8 = undefined;
    var n: usize = 0;
    args[n] = "/proc/self/exe";
    n += 1;
    args[n] = "--quiet";
    n += 1;
    args[n] = "--no-evidence";
    n += 1;
    for (loader_lib_dir_z[0..loader_lib_dir_n]) |d| {
        args[n] = "--lib-dir";
        args[n + 1] = d;
        n += 2;
    }
    args[n] = path;
    n += 1;
    var i: usize = 1;
    while (argv[i]) |a| : (i += 1) {
        if (n + 1 >= args.len) break;
        args[n] = a;
        n += 1;
    }
    args[n] = null;
    return execv("/proc/self/exe", @ptrCast(&args));
}

fn execWithBrewPaths(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) c_int {
    const lx_path = rewriteBrewPath(path);
    if (reexecGuestMachO(lx_path, argv) != -1) return -1; // exec never returns on success
    var new_argv: [128]?[*:0]const u8 = undefined;
    var i: usize = 0;
    var count: usize = 0;
    while (argv[i]) |a| : (i += 1) {
        if (i + 1 >= new_argv.len) break;
        new_argv[i] = rewriteBrewAlloc(a) orelse a;
        count = i + 1;
    }
    new_argv[count] = null;
    const argv_c: [*c]const [*c]u8 = @ptrCast(&new_argv);
    if (envp) |e| return execve(lx_path, argv_c, @ptrCast(e));
    return execv(lx_path, argv_c);
}

fn shim_execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) callconv(.c) c_int {
    record("_execve");
    const rc = execWithBrewPaths(path, argv, envp);
    errno.note(rc);
    return rc;
}

fn shim_execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) callconv(.c) c_int {
    record("_execvp");
    const p = std.mem.span(file);
    if (std.mem.indexOfScalar(u8, p, '/') != null) {
        const lx = rewriteBrewPath(file);
        if (reexecGuestMachO(lx, argv) != -1) return -1;
        return execv(lx, @ptrCast(argv));
    }
    return execvp(file, @ptrCast(argv));
}

fn shim_execv(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) callconv(.c) c_int {
    record("_execv");
    return execWithBrewPaths(path, argv, null);
}

fn shim_deny_syscall_generic() callconv(.c) c_int {
    record("_deny_syscall");
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}

fn shim_availability_version_check() callconv(.c) c_int {
    record("__availability_version_check");
    return 1; // report "available" without pretending to know the OS version
}

fn shim_pthread_threadid_np(th: usize, out: *u64) callconv(.c) c_int {
    record("_pthread_threadid_np");
    if (th == 0 or th == pthread_self()) {
        out.* = @intCast(std.os.linux.gettid());
    } else {
        out.* = 0; // other threads: not exposed by glibc
    }
    return 0;
}

fn shim_pthread_kill(th: usize, darwin_sig: c_int) callconv(.c) c_int {
    record("_pthread_kill");
    return pthread_kill(th, translateDarwinSignal(darwin_sig));
}

fn shim_pthread_sigmask(how: c_int, dset: ?*const u32, doset: ?*u32) callconv(.c) c_int {
    record("_pthread_sigmask");
    var lx_set: std.os.linux.sigset_t = undefined;
    var lx_old: std.os.linux.sigset_t = undefined;
    const set_ptr: ?*const anyopaque = if (dset) |d| blk: {
        lx_set = darwinSigsetToLinux(d.*);
        break :blk &lx_set;
    } else null;
    // Map Darwin SIG_BLOCK/UNBLOCK/SETMASK (1/2/3) to Linux (0/1/2) and use the
    // raw rt_sigprocmask syscall; glibc's pthread_sigmask rejected the Darwin
    // numbering with EINVAL during Go's startup.
    const lx_how: u32 = switch (how) {
        1 => 0,
        2 => 1,
        3 => 2,
        else => {
            __errno_location().* = 22;
            return 22;
        },
    };
    const set_arg: ?*const [1]c_ulong = if (set_ptr) |sp| @ptrCast(@alignCast(sp)) else null;
    const old_arg: ?*[1]c_ulong = if (doset != null) @ptrCast(&lx_old) else null;
    const lrc = std.os.linux.sigprocmask(lx_how, set_arg, old_arg);
    const sres: isize = @bitCast(lrc);
    if (shim_log_enabled) std.debug.print("[sigmask] how={d} dset=0x{x} rc={d}\n", .{ how, if (dset) |d| d.* else 0, sres });
    if (doset) |d| d.* = linuxSigsetToDarwin(lx_old);
    return if (sres < 0) @intCast(-sres) else 0;
}

fn shim_readdir_r(dirp: ?*anyopaque, entry: ?*fs_shim.DarwinDirent64, result: ?*?*fs_shim.DarwinDirent64) callconv(.c) c_int {
    record("_readdir_r$INODE64");
    const d = fs_shim.shim_readdir(@ptrCast(dirp));
    if (d == null) {
        if (result) |r| r.* = null;
        return 0;
    }
    if (entry) |e| e.* = d.?.*;
    if (result) |r| r.* = entry;
    return 0;
}

const SpawnAttr = struct { flags: c_short = 0, pgroup: c_int = 0 };
const SpawnDup2 = struct { fd: c_int, newfd: c_int };
const SpawnActions = struct { ops: [16]SpawnDup2 = undefined, n: usize = 0 };

// Apple: posix_spawnattr_t / posix_spawn_file_actions_t are `*mut c_void`
// handles; the shims allocate their own objects behind the handle.
fn shim_psattr_init(a: *?*anyopaque) callconv(.c) c_int {
    record("_posix_spawnattr_init");
    const obj = std.heap.c_allocator.create(SpawnAttr) catch return 12;
    obj.* = .{};
    a.* = @as(?*anyopaque, @ptrCast(obj));
    return 0;
}
fn shim_psattr_destroy(a: *?*anyopaque) callconv(.c) c_int {
    record("_posix_spawnattr_destroy");
    if (a.*) |p| {
        std.heap.c_allocator.destroy(@as(*SpawnAttr, @ptrCast(@alignCast(p))));
        a.* = null;
    }
    return 0;
}
fn shim_psattr_setflags(a: *?*anyopaque, flags: c_short) callconv(.c) c_int {
    record("_posix_spawnattr_setflags");
    if (a.*) |p| {
        const obj: *SpawnAttr = @ptrCast(@alignCast(p));
        obj.flags = flags;
    }
    return 0;
}
fn shim_psattr_getflags(a: *?*anyopaque, out: *c_short) callconv(.c) c_int {
    record("_posix_spawnattr_getflags");
    out.* = if (a.*) |p| @as(*SpawnAttr, @ptrCast(@alignCast(p))).flags else 0;
    return 0;
}
fn shim_psattr_setpgroup(a: *?*anyopaque, pg: c_int) callconv(.c) c_int {
    record("_posix_spawnattr_setpgroup");
    if (a.*) |p| @as(*SpawnAttr, @ptrCast(@alignCast(p))).pgroup = pg;
    return 0;
}
fn shim_psattr_getpgroup(a: *?*anyopaque, out: *c_int) callconv(.c) c_int {
    record("_posix_spawnattr_getpgroup");
    out.* = if (a.*) |p| @as(*SpawnAttr, @ptrCast(@alignCast(p))).pgroup else 0;
    return 0;
}

fn shim_psa_init(a: *?*anyopaque) callconv(.c) c_int {
    record("_posix_spawn_file_actions_init");
    const obj = std.heap.c_allocator.create(SpawnActions) catch return 12;
    obj.n = 0;
    a.* = @as(?*anyopaque, @ptrCast(obj));
    return 0;
}
fn shim_psa_destroy(a: *?*anyopaque) callconv(.c) c_int {
    record("_posix_spawn_file_actions_destroy");
    if (a.*) |p| {
        std.heap.c_allocator.destroy(@as(*SpawnActions, @ptrCast(@alignCast(p))));
        a.* = null;
    }
    return 0;
}
fn shim_psa_addopen(_: *?*anyopaque, _: c_int, _: [*:0]const u8, _: c_int, _: c_uint) callconv(.c) c_int {
    record("_posix_spawn_file_actions_addopen");
    return 0; // only dup2 actions are applied
}
fn shim_psa_addclose(_: *?*anyopaque, _: c_int) callconv(.c) c_int {
    record("_posix_spawn_file_actions_addclose");
    return 0;
}
fn shim_psa_adddup2(a: *?*anyopaque, fd: c_int, newfd: c_int) callconv(.c) c_int {
    record("_posix_spawn_file_actions_adddup2");
    if (a.*) |p| {
        const obj: *SpawnActions = @ptrCast(@alignCast(p));
        if (obj.n < obj.ops.len) {
            obj.ops[obj.n] = .{ .fd = fd, .newfd = newfd };
            obj.n += 1;
        }
    }
    return 0;
}

fn shim_psattr_setsig(_: *anyopaque, _: ?*const anyopaque, _: c_int) callconv(.c) c_int {
    record("_posix_spawnattr_setsig");
    return 0;
}

fn buildSpawnLoaderArgv(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) ?[*:null]const ?[*:0]const u8 {
    var list: std.ArrayListUnmanaged(?[*:0]const u8) = .empty;
    const a = std.heap.c_allocator;
    list.append(a, "/proc/self/exe") catch return null;
    list.append(a, "--quiet") catch return null;
    list.append(a, "--no-evidence") catch return null;
    for (loader_lib_dir_z[0..loader_lib_dir_n]) |d| {
        list.append(a, "--lib-dir") catch return null;
        list.append(a, d) catch return null;
    }
    // --env pairs are loader options: they must precede the target path,
    // otherwise the guest (e.g. `python --version`) parses them.
    if (envp) |ep| {
        var e: usize = 0;
        while (ep[e]) |kv| : (e += 1) {
            list.append(a, "--env") catch return null;
            list.append(a, kv) catch return null;
        }
    }
    list.append(a, path) catch return null;
    var i: usize = 1;
    while (argv[i]) |arg| : (i += 1) list.append(a, arg) catch return null;
    list.append(a, null) catch return null;
    return @ptrCast(list.items.ptr);
}

fn applyFileActions(fa: ?*const anyopaque) void {
    if (fa) |fp| {
        const hp: *const ?*anyopaque = @ptrCast(@alignCast(fp));
        if (hp.*) |objp| {
            const obj: *const SpawnActions = @ptrCast(@alignCast(objp));
            var i: usize = 0;
            while (i < obj.n) : (i += 1) _ = dup2(obj.ops[i].fd, obj.ops[i].newfd);
        }
    }
}

/// POSIX_SPAWN_SETEXEC: replace this process (pythonw's framework wrapper).
fn execInPlace(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8, fa: ?*const anyopaque) noreturn {
    applyFileActions(fa);
    const lx = rewriteBrewPath(path);
    if (isGuestMachO(lx)) {
        if (buildSpawnLoaderArgv(lx, argv, envp)) |args| {
            _ = execv("/proc/self/exe", @ptrCast(args));
        }
    } else {
        _ = execve(lx, @ptrCast(argv), @ptrCast(envp));
    }
    std.os.linux.exit(127);
}

fn spawnAttrFlags(attr: ?*const anyopaque) c_short {
    if (attr) |ap| {
        const hp: *const ?*anyopaque = @ptrCast(@alignCast(ap));
        if (hp.*) |objp| {
            const a: *const SpawnAttr = @ptrCast(@alignCast(objp));
            return a.flags;
        }
    }
    return 0;
}

fn spawnExec(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8, pid: ?*c_int, fa: ?*const anyopaque) c_int {
    const lx = rewriteBrewPath(path);
    const macho_args = if (isGuestMachO(lx)) buildSpawnLoaderArgv(lx, argv, envp) else null;
    const child = fork();
    if (child < 0) return 11; // EAGAIN
    if (child == 0) {
        applyFileActions(fa);
        if (macho_args) |args| {
            _ = execv("/proc/self/exe", @ptrCast(args));
        } else {
            _ = execve(lx, @ptrCast(argv), @ptrCast(envp));
        }
        std.os.linux.exit(127);
    }
    if (pid) |p| p.* = child;
    return 0;
}

fn shim_posix_spawnp(pid: *c_int, file: [*:0]const u8, fa: ?*const anyopaque, attr: ?*const anyopaque, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) callconv(.c) c_int {
    record("_posix_spawnp");
    if ((spawnAttrFlags(attr) & 0x0040) != 0) execInPlace(file, argv, envp, fa);
    const f = std.mem.span(file);
    if (std.mem.indexOfScalar(u8, f, '/') != null) return spawnExec(file, argv, envp, pid, fa);
    var path_env: ?[]const u8 = null;
    var e: usize = 0;
    while (envp[e]) |kv| : (e += 1) {
        const sp = std.mem.span(kv);
        if (std.mem.startsWith(u8, sp, "PATH=")) path_env = sp[5..];
    }
    const paths = path_env orelse "/usr/local/bin:/usr/bin:/bin";
    var it = std.mem.splitScalar(u8, paths, ':');
    while (it.next()) |dir| {
        var buf: [1024]u8 = undefined;
        const cand = std.fmt.bufPrintZ(&buf, "{s}/{s}", .{ dir, f }) catch continue;
        if (access(cand.ptr, 0) == 0) return spawnExec(cand.ptr, argv, envp, pid, fa);
    }
    return 2; // ENOENT
}

fn shim_posix_spawn(pid: *c_int, path: [*:0]const u8, fa: ?*const anyopaque, attr: ?*const anyopaque, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) callconv(.c) c_int {
    record("_posix_spawn");
    if (shim_log_enabled) std.debug.print("[spawn] pid=0x{x} path=0x{x} attr=0x{x} flags=0x{x}\n", .{ @intFromPtr(pid), @intFromPtr(path), if (attr) |a| @intFromPtr(a) else 0, spawnAttrFlags(attr) });
    if ((spawnAttrFlags(attr) & 0x0040) != 0) execInPlace(path, argv, envp, fa);
    return spawnExec(path, argv, envp, pid, fa);
}

// Security.framework / SecureTransport: not implemented. The symbols must
// resolve for libcurl to load; every call reports failure instead of pretending.
var sec_dummy_policy_apple_ssl: u64 = 0;
var sec_dummy_policy_oid: u64 = 0;

fn shim_security_null() callconv(.c) ?*anyopaque {
    record("_Sec*");
    return null;
}
fn shim_SecCertificateCreateWithData(_: ?*anyopaque, data: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_SecCertificateCreateWithData");
    return sectrust.certCreate(data);
}
fn shim_SecCertificateCopyData(cert: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_SecCertificateCopyData");
    return sectrust.certCopyData(cert);
}
fn shim_SecPolicyCreateSSL(server: c_int, host: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_SecPolicyCreateSSL");
    return sectrust.policyCreateSSL(server, host);
}
fn shim_SecTrustCreateWithCertificates(certs: ?*anyopaque, policies: ?*anyopaque, out: ?*?*anyopaque) callconv(.c) c_int {
    record("_SecTrustCreateWithCertificates");
    return sectrust.trustCreate(certs, policies, out);
}
fn shim_SecTrustSetVerifyDate(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
    record("_SecTrustSetVerifyDate");
    return 0;
}
fn shim_SecTrustEvaluateWithError(t: ?*anyopaque, e: ?*?*anyopaque) callconv(.c) c_int {
    record("_SecTrustEvaluateWithError");
    return sectrust.trustEvaluate(t, e);
}
fn shim_SecTrustGetCertificateCount(t: ?*anyopaque) callconv(.c) c_long {
    record("_SecTrustGetCertificateCount");
    return sectrust.trustCertCount(t);
}
fn shim_SecTrustGetCertificateAtIndex(t: ?*anyopaque, i: c_long) callconv(.c) ?*anyopaque {
    record("_SecTrustGetCertificateAtIndex");
    return sectrust.trustCertAt(t, i);
}
fn shim_SecTrustCopyCertificateChain(t: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_SecTrustCopyCertificateChain");
    return sectrust.trustCopyCertificateChain(t);
}
fn shim_SecCertificateGetTypeID() callconv(.c) usize {
    record("_SecCertificateGetTypeID");
    return sectrust.certGetTypeID();
}

fn shim_security_notfound() callconv(.c) c_int {
    record("_SecItem*");
    return -25300; // errSecItemNotFound: Linux has no keychain
}
fn shim_security_fail() callconv(.c) c_int {
    record("_Sec*");
    return -1;
}
fn shim_ssl_null() callconv(.c) ?*anyopaque {
    record("_SSL*");
    return null;
}
fn shim_ssl_fail() callconv(.c) c_int {
    record("_SSL*");
    return -1;
}
fn shim_ssl_read(_: ?*anyopaque, _: ?*anyopaque, _: usize, _: *usize) callconv(.c) c_int {
    record("_SSLRead");
    return -1;
}
fn shim_ssl_group_name(_: ?*anyopaque) callconv(.c) ?[*:0]const u8 {
    record("_SSL_get0_group_name");
    return null; // OpenSSL 3.0 on the host has no such export
}

fn shim_ssl_write(_: ?*anyopaque, _: ?*const anyopaque, _: usize, _: *usize) callconv(.c) c_int {
    record("_SSLWrite");
    return -1;
}

fn shim_CFURLCreateFromFileSystemRepresentation(_: ?*anyopaque, _: ?[*]const u8, _: c_long, _: u8) callconv(.c) ?*anyopaque {
    record("_CFURLCreateFromFileSystemRepresentation");
    return null;
}
fn shim_CFURLCreateDataAndProperties(_: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) u8 {
    record("_CFURLCreateDataAndPropertiesFromResource");
    return 0;
}

var sec_dummy_attr_label: u64 = 0;
var sec_dummy_attr_account: u64 = 0;
var sec_dummy_attr_auth_type: u64 = 0;
var sec_dummy_attr_auth_type_default: u64 = 0;
var sec_dummy_attr_path: u64 = 0;
var sec_dummy_attr_port: u64 = 0;
var sec_dummy_attr_protocol: u64 = 0;
var sec_dummy_proto_ftp: u64 = 0;
var sec_dummy_proto_ftps: u64 = 0;
var sec_dummy_proto_http: u64 = 0;
var sec_dummy_proto_https: u64 = 0;
var sec_dummy_proto_imap: u64 = 0;
var sec_dummy_proto_imaps: u64 = 0;
var sec_dummy_proto_smtp: u64 = 0;
var sec_dummy_attr_server: u64 = 0;
var sec_dummy_class_internet: u64 = 0;
var sec_dummy_match_item_list: u64 = 0;
var sec_dummy_match_limit_one: u64 = 0;
var sec_dummy_return_attributes: u64 = 0;
var sec_dummy_return_data: u64 = 0;
var sec_dummy_value_data: u64 = 0;
var cf_allocator_null_value: u64 = 0;
var cf_dict_key_callbacks_value: [64]u8 align(8) = .{0} ** 64;
var sec_dummy_class: u64 = 0;
var sec_dummy_class_identity: u64 = 0;
var sec_dummy_import_identity: u64 = 0;
var sec_dummy_match_limit: u64 = 0;
var sec_dummy_match_limit_all: u64 = 0;
var sec_dummy_match_policy: u64 = 0;
var sec_dummy_return_ref: u64 = 0;

fn shim_CFStringCreateWithCString(_: ?*anyopaque, cstr: [*:0]const u8, enc: u32) callconv(.c) ?*anyopaque {
    record("_CFStringCreateWithCString");
    return cf.stringCreateWithCString(cstr, enc);
}
fn shim_CFStringGetLength(s: ?*anyopaque) callconv(.c) c_long {
    record("_CFStringGetLength");
    return cf.stringGetLength(s);
}
fn shim_CFStringGetCStringPtr(s: ?*anyopaque, _: u32) callconv(.c) ?[*:0]const u8 {
    record("_CFStringGetCStringPtr");
    return cf.stringGetCStringPtr(s);
}
fn shim_CFStringCompare(a: ?*anyopaque, b: ?*anyopaque, _: c_ulong) callconv(.c) c_int {
    record("_CFStringCompare");
    return cf.stringCompare(a, b);
}
fn shim_CFArrayCreate(_: ?*anyopaque, values: ?[*]const ?*anyopaque, count: usize, _: ?*const anyopaque) callconv(.c) ?*anyopaque {
    record("_CFArrayCreate");
    return cf.arrayCreate(values, count);
}
fn shim_CFArrayCreateMutable(_: ?*anyopaque, _: usize, _: ?*const anyopaque) callconv(.c) ?*anyopaque {
    record("_CFArrayCreateMutable");
    return cf.arrayCreateMutable();
}
fn shim_CFArrayAppendValue(a: ?*anyopaque, v: ?*anyopaque) callconv(.c) void {
    record("_CFArrayAppendValue");
    cf.arrayAppendValue(a, v);
}
fn shim_CFDateCreate(_: ?*anyopaque, abs_time: f64) callconv(.c) ?*anyopaque {
    record("_CFDateCreate");
    return cf.dateCreate(abs_time);
}
fn shim_CFDateGetAbsoluteTime(d: ?*anyopaque) callconv(.c) f64 {
    record("_CFDateGetAbsoluteTime");
    return cf.dateGetAbsoluteTime(d);
}

fn shim_CFDataCreateMutable(_: ?*anyopaque, cap: usize) callconv(.c) ?*anyopaque {
    record("_CFDataCreateMutable");
    return cf.dataCreateMutable(cap);
}
fn shim_CFDataAppendBytes(d: ?*anyopaque, bytes: ?[*]const u8, len: usize) callconv(.c) void {
    record("_CFDataAppendBytes");
    cf.dataAppendBytes(d, bytes, len);
}

fn shim_CFDataCreate(_: ?*anyopaque, bytes: ?[*]const u8, len: usize) callconv(.c) ?*anyopaque {
    record("_CFDataCreate");
    return cf.dataCreate(bytes, len);
}
fn shim_CFDataGetBytePtr(d: ?*anyopaque) callconv(.c) ?[*]const u8 {
    record("_CFDataGetBytePtr");
    return cf.dataGetBytePtr(d);
}
fn shim_CFDataGetLength(d: ?*anyopaque) callconv(.c) c_long {
    record("_CFDataGetLength");
    return cf.dataGetLength(d);
}
fn shim_CFDictionaryCreateMutable(_: ?*anyopaque, _: usize, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDictionaryCreateMutable");
    return cf.dictionaryCreateMutable(0);
}
fn shim_CFDictionaryCreateMutableCopy(_: ?*anyopaque, capacity: usize, src: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDictionaryCreateMutableCopy");
    return cf.dictionaryCreateMutableCopy(capacity, src);
}
fn shim_CFDictionarySetValue(dict: ?*anyopaque, k: ?*anyopaque, v: ?*anyopaque) callconv(.c) void {
    record("_CFDictionarySetValue");
    cf.dictionarySetValue(dict, k, v);
}
fn shim_CFDictionaryGetCount(dict: ?*anyopaque) callconv(.c) c_long {
    record("_CFDictionaryGetCount");
    return cf.dictionaryGetCount(dict);
}
fn shim_CFDataCreateMutableCopy(_: ?*anyopaque, capacity: usize, src: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDataCreateMutableCopy");
    return cf.dataCreateMutableCopy(capacity, src);
}
fn shim_CFDataCreateWithBytesNoCopy(_: ?*anyopaque, bytes: ?[*]const u8, len: usize, _: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDataCreateWithBytesNoCopy");
    return cf.dataCreateWithBytesNoCopy(bytes, len);
}

fn shim_CFDictionaryCreate(_: ?*anyopaque, keys: ?[*]const ?*anyopaque, values: ?[*]const ?*anyopaque, count: usize, _: ?*const anyopaque, _: ?*const anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDictionaryCreate");
    return cf.dictionaryCreate(keys, values, count);
}
fn shim_CFDictionaryGetTypeID() callconv(.c) usize {
    record("_CFDictionaryGetTypeID");
    return cf.dictionaryGetTypeID();
}
fn shim_CFStringGetMaximumSizeForEncoding(len: c_long, _: u32) callconv(.c) c_long {
    record("_CFStringGetMaximumSizeForEncoding");
    return len * 4; // UTF-8 worst case per UTF-16 unit
}

fn shim_CFStringCreateWithBytes(_: ?*anyopaque, bytes: ?[*]const u8, len: usize, encoding: u32, _: u8) callconv(.c) ?*anyopaque {
    record("_CFStringCreateWithBytes");
    if (len < 0) return null;
    return cf.stringCreateWithBytes(bytes, @as(usize, @intCast(len)), encoding);
}

fn shim_CFStringCreateExternalRepresentation(_: ?*anyopaque, s: ?*anyopaque, encoding: u32, _: u8) callconv(.c) ?*anyopaque {
    record("_CFStringCreateExternalRepresentation");
    return cf.stringCreateExternalRepresentation(s, encoding);
}

fn shim_CFNumberCreate(_: ?*anyopaque, type_code: c_int, value_ptr: ?*const anyopaque) callconv(.c) ?*anyopaque {
    record("_CFNumberCreate");
    return cf.numberCreate(type_code, value_ptr);
}
fn shim_CFNumberGetValue(n: ?*anyopaque, type_code: c_int, out: ?*anyopaque) callconv(.c) u8 {
    record("_CFNumberGetValue");
    return cf.numberGetValue(n, type_code, out);
}

fn shim_CFErrorGetCode(_: ?*anyopaque) callconv(.c) c_long {
    record("_CFErrorGetCode");
    return -67843; // errSecNotTrusted
}
fn shim_CFErrorGetDomain(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFErrorGetDomain");
    return null;
}
fn shim_CFErrorCopyDescription2(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFErrorCopyDescription");
    return null;
}

fn shim_CFErrorCopyDescription(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFErrorCopyDescription");
    return cf.stringCreateWithCString("certificate verify failed", 0x08000100);
}

fn shim_CFEqual(a: ?*anyopaque, b: ?*anyopaque) callconv(.c) u8 {
    record("_CFEqual");
    return if (cf.equal(a, b)) 1 else 0;
}

fn shim_CFDictionaryGetValueIfPresent(d: ?*anyopaque, k: ?*anyopaque, out: *?*anyopaque) callconv(.c) u8 {
    record("_CFDictionaryGetValueIfPresent");
    const v = cf.dictionaryGetValue(d, k);
    out.* = v;
    return if (v != null) 1 else 0;
}

fn shim_CFDictionaryContainsKey(d: ?*anyopaque, k: ?*anyopaque) callconv(.c) u8 {
    record("_CFDictionaryContainsKey");
    return if (cf.dictionaryGetValue(d, k) != null) 1 else 0;
}

fn shim_CFDictionaryGetValue(d: ?*anyopaque, k: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFDictionaryGetValue");
    return cf.dictionaryGetValue(d, k);
}

fn shim_CFArrayGetCount(a: ?*anyopaque) callconv(.c) c_long {
    record("_CFArrayGetCount");
    return cf.arrayGetCount(a);
}
fn shim_CFArrayGetValueAtIndex(a: ?*anyopaque, idx: c_long) callconv(.c) ?*anyopaque {
    record("_CFArrayGetValueAtIndex");
    return cf.arrayGetValueAtIndex(a, idx);
}
fn shim_CFGetTypeID(o: ?*anyopaque) callconv(.c) usize {
    record("_CFGetTypeID");
    return cf.getTypeID(o);
}
fn shim_CFStringGetTypeID() callconv(.c) usize {
    record("_CFStringGetTypeID");
    return cf.stringGetTypeID();
}
fn shim_CFStringCreateMutableCopy(_: ?*anyopaque, _: c_long, s: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFStringCreateMutableCopy");
    return cf.stringCreateMutableCopy(s);
}

fn shim_CFStringCreateWithBytesNoCopy(
    _: ?*anyopaque,
    bytes: ?[*]const u8,
    len: c_long,
    encoding: u32,
    _: u8,
    _: ?*anyopaque,
) callconv(.c) ?*anyopaque {
    record("_CFStringCreateWithBytesNoCopy");
    if (len < 0) return null;
    return cf.stringCreateWithBytes(bytes, @as(usize, @intCast(len)), encoding);
}

fn shim_CFStringGetBytes(
    s: ?*anyopaque,
    range: cf.CFRange,
    encoding: u32,
    _: u8,
    _: u8,
    buf: ?[*]u8,
    max_len: c_long,
    used: ?*c_long,
) callconv(.c) c_long {
    record("_CFStringGetBytes");
    if (encoding != 0x08000100) return 0;
    return cf.stringGetBytes(s, range, buf, max_len, used);
}

fn shim_CFStringNormalize(s: ?*anyopaque, form: c_long) callconv(.c) void {
    record("_CFStringNormalize");
    cf.stringNormalize(s, form);
}

fn shim_CFStringGetCString(o: ?*anyopaque, buf: ?[*]u8, size: c_long, enc: u32) callconv(.c) u8 {
    record("_CFStringGetCString");
    return cf.stringGetCString(o, buf, size, enc);
}
fn shim_CFRelease(o: ?*anyopaque) callconv(.c) void {
    record("_CFRelease");
    cf.release(o);
}
fn shim_CFRetain(o: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFRetain");
    return cf.retain(o);
}
fn shim_CFLocaleCopyPreferredLanguages() callconv(.c) ?*anyopaque {
    record("_CFLocaleCopyPreferredLanguages");
    return cf.localeCopyPreferredLanguages();
}
fn shim_CFPreferencesCopyAppValue(k: ?*anyopaque, app: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFPreferencesCopyAppValue");
    return cf.preferencesCopyAppValue(k, app);
}
fn shim_querylocale(mask: c_int, loc: ?*anyopaque) callconv(.c) [*:0]const u8 {
    record("_querylocale");
    _ = mask;
    _ = loc;
    const env = std.c.getenv("LC_ALL") orelse std.c.getenv("LANG") orelse return "C";
    return @ptrCast(env);
}
fn shim_libiconv_set_relocation_prefix(orig: ?[*:0]const u8, curr: ?[*:0]const u8) callconv(.c) void {
    record("_libiconv_set_relocation_prefix");
    _ = orig;
    _ = curr;
}

fn shim_tcgetattr(fd: c_int, out: *termios_shim.DarwinTermios) callconv(.c) c_int {
    record("_tcgetattr");
    return termios_shim.getAttr(fd, out);
}

fn shim_tcsetattr(fd: c_int, action: c_int, t: *const termios_shim.DarwinTermios) callconv(.c) c_int {
    record("_tcsetattr");
    return termios_shim.setAttr(fd, action, t);
}

fn shim_cfgetispeed(t: *const termios_shim.DarwinTermios) callconv(.c) u64 {
    record("_cfgetispeed");
    return t.c_ispeed;
}

fn shim_cfgetospeed(t: *const termios_shim.DarwinTermios) callconv(.c) u64 {
    record("_cfgetospeed");
    return t.c_ospeed;
}

fn shim_cfsetispeed(t: *termios_shim.DarwinTermios, speed: u64) callconv(.c) c_int {
    record("_cfsetispeed");
    t.c_ispeed = speed;
    return 0;
}

fn shim_cfsetospeed(t: *termios_shim.DarwinTermios, speed: u64) callconv(.c) c_int {
    record("_cfsetospeed");
    t.c_ospeed = speed;
    return 0;
}

fn shim_tcflow(fd: c_int, action: c_int) callconv(.c) c_int {
    record("_tcflow");
    return termios_shim.flow(fd, action);
}

fn shim_tcflush(fd: c_int, queue: c_int) callconv(.c) c_int {
    record("_tcflush");
    return termios_shim.flush(fd, queue);
}

fn shim_tcdrain(fd: c_int) callconv(.c) c_int {
    record("_tcdrain");
    return termios_shim.drain(fd);
}

fn shim_tcsendbreak(fd: c_int, duration: c_int) callconv(.c) c_int {
    record("_tcsendbreak");
    return termios_shim.sendBreak(fd, duration);
}

fn shim_madvise(addr: ?*anyopaque, len: usize, darwin_advice: c_int) callconv(.c) c_int {
    record("_madvise");
    // Darwin MADV_FREE is 5; Linux uses 8. MADV_DONTNEED (4) matches.
    const lx: c_int = switch (darwin_advice) {
        5 => 8,
        else => darwin_advice,
    };
    const rc = madvise(addr, len, lx);
    errno.note(rc);
    return rc;
}

fn shim_mprotect(addr: *anyopaque, len: usize, prot: c_int) callconv(.c) c_int {
    record("_mprotect");
    return mprotect(addr, len, prot);
}

fn shim_rewinddir(dirp: *anyopaque) callconv(.c) void {
    record("_rewinddir$INODE64");
    rewinddir(dirp);
}

fn shim_putenv(string: [*:0]u8) callconv(.c) c_int {
    record("_putenv");
    const str = std.mem.span(string);
    envLock();
    defer envUnlock();
    envEnsureInitLocked();
    if (std.mem.indexOfScalar(u8, str, '=')) |eq| {
        if (!envSetLocked(str[0..eq], str[eq + 1 ..])) {
            __errno_location().* = 12;
            errno.note(-1);
            return -1;
        }
        return 0;
    }
    if (envIndexOfLocked(str)) |idx| {
        _ = env_entries.orderedRemove(idx);
        envRebuildLocked();
    }
    return 0;
}

fn shim_atol(nptr: [*:0]const u8) callconv(.c) c_long {
    record("_atol");
    return atol(nptr);
}

fn shim_mkstemps(template: [*:0]u8, suffixlen: c_int) callconv(.c) c_int {
    record("_mkstemps");
    return mkstemps(template, suffixlen);
}

fn shim_getpwnam_r(name: [*:0]const u8, pwd: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) callconv(.c) c_int {
    record("_getpwnam_r");
    _ = pwd;
    var lx: ?*anyopaque = null;
    const rc = getpwnam_r(name, &linux_passwd_tmp, buf, buflen, &lx);
    if (rc != 0) {
        result.* = null;
        return rc;
    }
    fillDarwinPasswd(lx, result);
    return 0;
}

const LinuxPasswd = extern struct {
    pw_name: ?[*:0]u8,
    pw_passwd: ?[*:0]u8,
    pw_uid: u32,
    pw_gid: u32,
    pw_gecos: ?[*:0]u8,
    pw_dir: ?[*:0]u8,
    pw_shell: ?[*:0]u8,
};

var linux_passwd_tmp: LinuxPasswd = undefined;

fn shim_getlogin_r(name: [*]u8, len: usize) callconv(.c) c_int {
    record("_getlogin_r");
    return getlogin_r(name, len);
}

fn shim_getdelim(lineptr: *?[*:0]u8, n: *usize, delim: c_int, stream: *anyopaque) callconv(.c) isize {
    record("_getdelim");
    return getdelim(lineptr, n, delim, unwrapFile(stream));
}

fn shim_getline(lineptr: *?[*:0]u8, n: *usize, stream: *anyopaque) callconv(.c) isize {
    record("_getline");
    return getline(lineptr, n, unwrapFile(stream));
}

fn shim_fpathconf(fd: c_int, name: c_int) callconv(.c) c_long {
    record("_fpathconf");
    return fpathconf(fd, name);
}

fn shim_faccessat(dirfd_in: c_int, path: [*:0]const u8, mode: c_int, darwin_flags: c_int) callconv(.c) c_int {
    record("_faccessat");
    const lx_dirfd: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    return faccessat(lx_dirfd, path, mode, darwinAtFlagsToLinux(darwin_flags));
}

// Rust/LLVM unwinder entry point. There is no Darwin unwind context here, so
// report end-of-stack instead of fabricating frames.
fn shim_unwind_backtrace(_: *const anyopaque, _: ?*anyopaque) callconv(.c) c_int {
    record("__Unwind_Backtrace");
    return 5; // _URC_END_OF_STACK
}

fn shim_basename(path: [*:0]u8) callconv(.c) [*:0]u8 {
    record("_basename");
    return basename(path);
}

fn shim_strncpy_chk(dst: [*]u8, src: [*:0]const u8, len: usize, dstlen: usize) callconv(.c) [*]u8 {
    record("___strncpy_chk");
    return __strncpy_chk(dst, src, len, dstlen);
}

fn shim_strncat_chk(dst: [*:0]u8, src: [*:0]const u8, len: usize, dstlen: usize) callconv(.c) [*:0]u8 {
    record("___strncat_chk");
    return __strncat_chk(dst, src, len, dstlen);
}

fn shim_NSGetExecutablePath(buf: [*]u8, bufsize: *u32) callconv(.c) c_int {
    record("__NSGetExecutablePath");
    const path = active_executable_path orelse "/wins-macho-target";
    const need: u32 = @intCast(path.len + 1);
    if (bufsize.* < need) {
        bufsize.* = need;
        return -1;
    }
    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;
    return 0;
}

fn shim_bzero(s: [*]u8, n: usize) callconv(.c) void {
    record("_bzero");
    _ = memset(s, 0, n);
}

fn shim_memcpy_chk(dst: *anyopaque, src: *const anyopaque, len: usize, dstlen: usize) callconv(.c) *anyopaque {
    record("___memcpy_chk");
    if (len > dstlen) abort();
    return memcpy(dst, src, len);
}

fn shim_memset_chk(dst: *anyopaque, c: c_int, len: usize, dstlen: usize) callconv(.c) *anyopaque {
    record("___memset_chk");
    if (len > dstlen) abort();
    return memset(dst, c, len);
}

pub var rt_dlopen_hook: ?*const fn ([*:0]const u8) callconv(.c) ?*anyopaque = null;
pub var rt_dlsym_hook: ?*const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque = null;

fn shim_dlopen(path: ?[*:0]const u8, mode: c_int) callconv(.c) ?*anyopaque {
    _ = mode;
    record("_dlopen");
    if (path == null) return @ptrFromInt(0xDEAD0001);
    // Perl resolves its XS bundles through @INC, which is baked with the
    // bottle's /usr/local/opt/<formula> prefix; map it into the corpus first.
    const rewritten = rewriteBrewPath(path.?);
    const p = std.mem.span(rewritten);
    if (isDarwinSystemDylib(p)) return @ptrFromInt(0xDEAD0002);
    if (rt_dlopen_hook) |h| return h(rewritten);
    return null;
}

// Darwin _RuneLocale minimal ASCII table for __DefaultRuneLocale
// Layout on x86_64:
//   magic[8] + encoding[32] + sgetrune(8) + sputrune(8) + invalid_rune(4) = 60 bytes
//   __runetype[256] (u32 each) at offset 60
//   __maplower[256] (i32 each) at offset 1084
//   __mapupper[256] (i32 each) at offset 2108
const DarwinRuneLocale = extern struct {
    magic: [8]u8,
    encoding: [32]u8,
    sgetrune: usize,
    sputrune: usize,
    invalid_rune: i32,
    runetype: [256]u32,
    maplower: [256]i32,
    mapupper: [256]i32,
};

var darwin_default_rune_locale: DarwinRuneLocale = blk: {
    @setEvalBranchQuota(10000);
    var rl: DarwinRuneLocale = std.mem.zeroes(DarwinRuneLocale);
    const CT_A: u32 = 0x00000100; // alpha
    const CT_C: u32 = 0x00000200; // cntrl
    const CT_D: u32 = 0x00000400; // digit
    const CT_G: u32 = 0x00000800; // graph
    const CT_L: u32 = 0x00001000; // lower
    const CT_P: u32 = 0x00002000; // punct
    const CT_S: u32 = 0x00004000; // space
    const CT_U: u32 = 0x00008000; // upper
    const CT_X: u32 = 0x00010000; // xdigit
    const CT_B: u32 = 0x00020000; // blank
    const CT_R: u32 = 0x00040000; // print
    for (0..256) |ch| {
        rl.maplower[ch] = @intCast(ch);
        rl.mapupper[ch] = @intCast(ch);
        var rt: u32 = 0;
        if (ch < 0x20 or ch == 0x7f) rt |= CT_C;
        if (ch == ' ' or ch == '\t') rt |= CT_B | CT_S;
        if (ch >= 0x09 and ch <= 0x0d) rt |= CT_S;
        if (ch >= 0x20 and ch <= 0x7e) rt |= CT_R;
        if (ch >= 0x21 and ch <= 0x7e) rt |= CT_G;
        if (ch >= '0' and ch <= '9') rt |= CT_D | CT_X;
        if (ch >= 'A' and ch <= 'Z') {
            rt |= CT_A | CT_U;
            rl.maplower[ch] = @intCast(ch + 32);
        }
        if (ch >= 'a' and ch <= 'z') {
            rt |= CT_A | CT_L;
            rl.mapupper[ch] = @intCast(ch - 32);
        }
        if ((ch >= 'A' and ch <= 'F') or (ch >= 'a' and ch <= 'f')) rt |= CT_X;
        if (ch >= 0x21 and ch <= 0x7e and (rt & (CT_A | CT_D)) == 0) rt |= CT_P;
        rl.runetype[ch] = rt;
    }
    break :blk rl;
};

fn shim_maskrune(c: c_int, f: c_ulong) callconv(.c) c_int {
    record("___maskrune");
    if (c < 0 or c >= 256) return 0;
    return if ((darwin_default_rune_locale.runetype[@intCast(c)] & @as(u32, @truncate(f))) != 0) 1 else 0;
}

fn shim_maskrune_l(c: c_int, f: c_ulong, _: ?*anyopaque) callconv(.c) c_int {
    record("___maskrune_l");
    return shim_maskrune(c, f);
}

fn shim_mb_cur_max() callconv(.c) c_int {
    record("____mb_cur_max");
    return @intCast(__ctype_get_mb_cur_max());
}

fn shim_mb_cur_max_l(loc: ?*anyopaque) callconv(.c) c_int {
    _ = loc;
    record("____mb_cur_max_l");
    return @intCast(__ctype_get_mb_cur_max());
}

fn shim_tolower(c: c_int) callconv(.c) c_int {
    record("___tolower");
    if (c < 0 or c >= 256) return c;
    return darwin_default_rune_locale.maplower[@intCast(c)];
}

fn shim_toupper(c: c_int) callconv(.c) c_int {
    record("___toupper");
    if (c < 0 or c >= 256) return c;
    return darwin_default_rune_locale.mapupper[@intCast(c)];
}

fn shim_strcat_chk(dst: [*]u8, src: [*:0]const u8, dstlen: usize) callconv(.c) [*]u8 {
    record("___strcat_chk");
    const dlen = strlen(@ptrCast(dst));
    const slen = strlen(src);
    if (dlen + slen >= dstlen) abort();
    return strcat(dst, src);
}

fn shim_assert_rtn(func: ?[*:0]const u8, file: ?[*:0]const u8, line: c_int, expr: ?[*:0]const u8) callconv(.c) noreturn {
    record("___assert_rtn");
    const f_s = if (func) |p| std.mem.span(p) else "?";
    const fi_s = if (file) |p| std.mem.span(p) else "?";
    const e_s = if (expr) |p| std.mem.span(p) else "?";
    std.debug.print("Assertion failed: ({s}), function {s}, file {s}, line {d}.\n", .{ e_s, f_s, fi_s, line });
    abort();
}

pub fn translateDarwinSignal(darwin_sig: c_int) c_int {
    return switch (darwin_sig) {
        10 => 7, // SIGBUS
        12 => 31, // SIGSYS
        16 => 23, // SIGURG
        17 => 19, // SIGSTOP
        18 => 20, // SIGTSTP
        19 => 18, // SIGCONT
        20 => 17, // SIGCHLD
        23 => 29, // SIGIO
        24 => 24, // SIGXCPU
        25 => 25, // SIGXFSZ
        26 => 26, // SIGVTALRM
        27 => 27, // SIGPROF
        28 => 28, // SIGWINCH
        30 => 10, // SIGUSR1
        31 => 12, // SIGUSR2
        else => darwin_sig,
    };
}

fn shim_signal(darwin_sig: c_int, handler: ?*const anyopaque) callconv(.c) ?*const anyopaque {
    record("_signal");
    return signal(translateDarwinSignal(darwin_sig), handler);
}

fn shim_raise(darwin_sig: c_int) callconv(.c) c_int {
    record("_raise");
    return raise(translateDarwinSignal(darwin_sig));
}

fn shim_memset_pattern16(b: ?*anyopaque, pattern16: ?*const anyopaque, len: usize) callconv(.c) void {
    record("_memset_pattern16");
    const dst_raw = b orelse return;
    const pat_raw = pattern16 orelse return;
    const dst: [*]u8 = @ptrCast(dst_raw);
    const pat: [*]const u8 = @ptrCast(pat_raw);
    var i: usize = 0;
    while (i + 16 <= len) : (i += 16) {
        @memcpy(dst[i .. i + 16], pat[0..16]);
    }
    if (i < len) {
        @memcpy(dst[i..len], pat[0 .. len - i]);
    }
}

fn shim_exp10(x: f64) callconv(.c) f64 {
    record("___exp10");
    return pow(10.0, x);
}

fn shim_gettimeofday(tv: ?*DarwinTimeval, tz: ?*anyopaque) callconv(.c) c_int {
    record("_gettimeofday");
    var lx: LinuxTimeval = undefined;
    const rc = gettimeofday(&lx, tz);
    if (rc == 0) {
        if (tv) |out| {
            out.tv_sec = lx.tv_sec;
            out.tv_usec = @intCast(lx.tv_usec);
            out._pad = 0;
        }
    }
    return rc;
}

fn shim_pthread_once(once_control: *i64, init_routine: *const fn () callconv(.c) void) callconv(.c) c_int {
    record("_pthread_once");
    const cur = @atomicLoad(i64, once_control, .acquire);
    if (cur == -1) return 0;
    // Darwin PTHREAD_ONCE_INIT has __sig = 0x30B1BCBA (or 0 if zero-init)
    if (cur == 0x30B1BCBA or cur == 0) {
        if (@cmpxchgStrong(i64, once_control, cur, 1, .acq_rel, .acquire) == null) {
            init_routine();
            @atomicStore(i64, once_control, -1, .release);
            return 0;
        }
    }
    while (@atomicLoad(i64, once_control, .acquire) != -1) {
        _ = sched_yield();
    }
    return 0;
}

fn shim_pthread_key_create(key_out: *usize, destructor: ?*const fn (?*anyopaque) callconv(.c) void) callconv(.c) c_int {
    record("_pthread_key_create");
    var lx_key: u32 = 0;
    const rc = pthread_key_create(&lx_key, destructor);
    if (rc == 0) key_out.* = @intCast(lx_key);
    return rc;
}

fn shim_pthread_getspecific(key: usize) callconv(.c) ?*anyopaque {
    return pthread_getspecific(@truncate(key));
}

fn shim_pthread_setspecific(key: usize, value: ?*const anyopaque) callconv(.c) c_int {
    return pthread_setspecific(@truncate(key), value);
}

fn shim_pthread_mach_thread_np(tid: usize) callconv(.c) u32 {
    record("_pthread_mach_thread_np");
    const h: u32 = @truncate(tid ^ (tid >> 32));
    return if (h == 0) 1 else h;
}

fn shim_aligned_alloc(alignment: usize, size: usize) callconv(.c) ?*anyopaque {
    record("_aligned_alloc");
    if (alignment == 0 or (alignment & (alignment - 1)) != 0) {
        __errno_location().* = 22; // EINVAL
        return null;
    }
    const eff_align = @max(alignment, @sizeOf(usize));
    var ptr: ?*anyopaque = null;
    const rc = posix_memalign(&ptr, eff_align, @max(size, 1));
    if (rc != 0) {
        __errno_location().* = rc;
        return null;
    }
    return ptr;
}

fn shim_pathconf(path: [*:0]const u8, darwin_name: c_int) callconv(.c) c_long {
    record("_pathconf");
    const lx_name: c_int = switch (darwin_name) {
        4 => 3, // _PC_NAME_MAX
        5 => 4, // _PC_PATH_MAX
        6 => 5, // _PC_PIPE_BUF
        else => darwin_name,
    };
    return pathconf(path, lx_name);
}

fn translateLinuxOpenFlagsToDarwin(lx_flags: c_int) c_int {
    const f: u32 = @bitCast(lx_flags);
    var out: u32 = f & 0x0003;
    if ((f & 0x0800) != 0) out |= 0x0004; // O_NONBLOCK
    if ((f & 0x0400) != 0) out |= 0x0008; // O_APPEND
    if ((f & 0x2000) != 0) out |= 0x0040; // O_ASYNC
    if ((f & 0x0040) != 0) out |= 0x0200; // O_CREAT
    if ((f & 0x0200) != 0) out |= 0x0400; // O_TRUNC
    if ((f & 0x0080) != 0) out |= 0x0800; // O_EXCL
    if ((f & 0x80000) != 0) out |= 0x1000000; // O_CLOEXEC
    return @bitCast(out);
}

// Exact Darwin x86_64 struct flock (24 bytes) vs Linux x86_64 struct flock (32 bytes)
const DarwinFlock = extern struct {
    l_start: i64,
    l_len: i64,
    l_pid: i32,
    l_type: i16,
    l_whence: i16,
};

const LinuxFlock = extern struct {
    l_type: i16,
    l_whence: i16,
    _pad0: i32 = 0,
    l_start: i64,
    l_len: i64,
    l_pid: i32,
    _pad1: i32 = 0,
};

comptime {
    std.debug.assert(@sizeOf(DarwinFlock) == 24);
    std.debug.assert(@sizeOf(LinuxFlock) == 32);
}

fn darwinLockTypeToLinux(t: i16) i16 {
    return switch (t) {
        1 => 0, // F_RDLCK
        2 => 2, // F_UNLCK
        3 => 1, // F_WRLCK
        else => t,
    };
}

fn linuxLockTypeToDarwin(t: i16) i16 {
    return switch (t) {
        0 => 1, // F_RDLCK
        1 => 3, // F_WRLCK
        2 => 2, // F_UNLCK
        else => t,
    };
}

fn shim_fcntl(fd: c_int, darwin_cmd: c_int, a1: usize, a2: usize) callconv(.c) c_int {
    _ = a2;
    record("_fcntl");
    const rc: c_int = switch (darwin_cmd) {
        1 => fcntl(fd, 1), // F_GETFD
        3 => blk: { // F_GETFL
            const r = fcntl(fd, 3);
            if (r < 0) break :blk r;
            break :blk translateLinuxOpenFlagsToDarwin(r);
        },
        0, 2 => fcntl(fd, darwin_cmd, a1), // F_DUPFD, F_SETFD
        4 => fcntl(fd, 4, translateDarwinOpenFlags(@intCast(a1))), // F_SETFL
        7, 8, 9 => blk: { // Darwin F_GETLK=7, F_SETLK=8, F_SETLKW=9 -> Linux 5,6,7
            const dfl: *DarwinFlock = @ptrFromInt(a1);
            var lfl = LinuxFlock{
                .l_type = darwinLockTypeToLinux(dfl.l_type),
                .l_whence = dfl.l_whence,
                .l_start = dfl.l_start,
                .l_len = dfl.l_len,
                .l_pid = dfl.l_pid,
            };
            const r = fcntl(fd, darwin_cmd - 2, &lfl);
            if (r == 0 and darwin_cmd == 7) {
                dfl.l_type = linuxLockTypeToDarwin(lfl.l_type);
                dfl.l_whence = lfl.l_whence;
                dfl.l_start = lfl.l_start;
                dfl.l_len = lfl.l_len;
                dfl.l_pid = lfl.l_pid;
            }
            break :blk r;
        },
        50 => blk: { // Darwin F_GETPATH -> readlink("/proc/self/fd/<fd>")
            const out_buf: [*]u8 = @ptrFromInt(a1);
            var proc_path_buf: [64]u8 = undefined;
            const proc_path = std.fmt.bufPrintZ(&proc_path_buf, "/proc/self/fd/{d}", .{fd}) catch break :blk -1;
            const n = readlink(proc_path.ptr, out_buf, 1023);
            if (n < 0) break :blk -1;
            out_buf[@intCast(n)] = 0;
            break :blk 0;
        },
        51, 85 => fsync(fd), // F_FULLFSYNC, F_BARRIERFSYNC
        67 => fcntl(fd, 1030, a1), // F_DUPFD_CLOEXEC (Darwin 67 -> Linux 1030)
        else => blk: {
            __errno_location().* = 22; // EINVAL
            break :blk -1;
        },
    };
    errno.note(rc);
    return rc;
}

fn shim_memmove_chk(dst: *anyopaque, src: *const anyopaque, len: usize, dstlen: usize) callconv(.c) *anyopaque {
    record("___memmove_chk");
    if (len > dstlen) abort();
    return memmove(dst, src, len);
}

fn shim_strlcpy_chk(dst: [*]u8, src: [*:0]const u8, size: usize, dstlen: usize) callconv(.c) usize {
    record("___strlcpy_chk");
    if (size > dstlen) abort();
    const slen = strlen(src);
    if (size > 0) {
        const copy_len = @min(slen, size - 1);
        if (copy_len > 0) _ = memcpy(@ptrCast(dst), src, copy_len);
        dst[copy_len] = 0;
    }
    return slen;
}

fn shim_strlcat_chk(dst: [*]u8, src: [*:0]const u8, size: usize, dstlen: usize) callconv(.c) usize {
    record("___strlcat_chk");
    if (size > dstlen) abort();
    const slen = strlen(src);
    var dlen: usize = 0;
    while (dlen < size and dst[dlen] != 0) : (dlen += 1) {}
    if (dlen == size) return size + slen;
    const avail = size - dlen - 1;
    const copy_len = @min(slen, avail);
    if (copy_len > 0) _ = memcpy(@ptrCast(dst + dlen), src, copy_len);
    dst[dlen + copy_len] = 0;
    return dlen + slen;
}

fn shim_dlclose(handle: ?*anyopaque) callconv(.c) c_int {
    _ = handle;
    record("_dlclose");
    return 0;
}

fn shim_dlerror() callconv(.c) ?[*:0]const u8 {
    record("_dlerror");
    return null;
}

fn shim_confstr(name: c_int, buf: ?[*]u8, len: usize) callconv(.c) usize {
    record("_confstr");
    const val: []const u8 = switch (name) {
        1 => "/usr/bin:/bin", // _CS_PATH
        65537, 65538 => "/tmp/", // _CS_DARWIN_USER_TEMP_DIR / _CS_DARWIN_USER_CACHE_DIR
        else => {
            __errno_location().* = 22; // EINVAL
            return 0;
        },
    };
    const need = val.len + 1;
    if (buf) |b| {
        if (len > 0) {
            const copy_len = @min(val.len, len - 1);
            if (copy_len > 0) @memcpy(b[0..copy_len], val[0..copy_len]);
            b[copy_len] = 0;
        }
    }
    return need;
}

fn shim_gethostuuid(id: *[16]u8, wait_ts: ?*const anyopaque) callconv(.c) c_int {
    _ = wait_ts;
    record("_gethostuuid");
    // Deterministic host UUID derived from /etc/machine-id when available
    var raw: [32]u8 = .{0} ** 32;
    const fd = open("/etc/machine-id", 0, @as(c_uint, 0));
    if (fd >= 0) {
        const n = read(fd, &raw, 32);
        _ = close(fd);
        if (n >= 32) {
            for (0..16) |i| {
                const hi = std.fmt.charToDigit(raw[i * 2], 16) catch 0;
                const lo = std.fmt.charToDigit(raw[i * 2 + 1], 16) catch 0;
                id[i] = (hi << 4) | lo;
            }
            return 0;
        }
    }
    id.* = .{ 0x57, 0x49, 0x4E, 0x53, 0x4D, 0x41, 0x43, 0x48, 0x4F, 0x55, 0x55, 0x49, 0x44, 0x00, 0x00, 0x01 };
    return 0;
}

fn shim_srandomdev() callconv(.c) void {
    record("_srandomdev");
    var seed: c_uint = 0x57494e53;
    shim_arc4random_buf(@ptrCast(&seed), @sizeOf(c_uint));
    srandom(seed);
}

fn shim_fsctl(path: [*:0]const u8, req: c_ulong, data: ?*anyopaque, options: c_uint) callconv(.c) c_int {
    _ = path;
    _ = req;
    _ = data;
    _ = options;
    record("_fsctl");
    __errno_location().* = 95; // ENOTSUP (standard non-APFS fallback)
    return -1;
}

// Exact Apple <malloc/malloc.h> struct _malloc_zone_t vtable backed by Linux glibc heap
const DarwinMallocZone = extern struct {
    reserved1: ?*anyopaque = null,
    reserved2: ?*anyopaque = null,
    size_fn: ?*const fn (?*anyopaque, ?*const anyopaque) callconv(.c) usize = null,
    malloc_fn: ?*const fn (?*anyopaque, usize) callconv(.c) ?*anyopaque = null,
    calloc_fn: ?*const fn (?*anyopaque, usize, usize) callconv(.c) ?*anyopaque = null,
    valloc_fn: ?*const fn (?*anyopaque, usize) callconv(.c) ?*anyopaque = null,
    free_fn: ?*const fn (?*anyopaque, ?*anyopaque) callconv(.c) void = null,
    realloc_fn: ?*const fn (?*anyopaque, ?*anyopaque, usize) callconv(.c) ?*anyopaque = null,
    destroy_fn: ?*const fn (?*anyopaque) callconv(.c) void = null,
    zone_name: ?[*:0]const u8 = null,
    batch_malloc_fn: ?*anyopaque = null,
    batch_free_fn: ?*anyopaque = null,
    introspect: ?*anyopaque = null,
    version: c_uint = 10,
    _pad: c_uint = 0,
    memalign_fn: ?*const fn (?*anyopaque, usize, usize) callconv(.c) ?*anyopaque = null,
    free_definite_size_fn: ?*const fn (?*anyopaque, ?*anyopaque, usize) callconv(.c) void = null,
    pressure_relief_fn: ?*const fn (?*anyopaque, usize) callconv(.c) usize = null,
};

var darwin_default_malloc_zone: DarwinMallocZone = .{};
var darwin_malloc_zone_inited: bool = false;

fn zoneSizeFn(_: ?*anyopaque, ptr: ?*const anyopaque) callconv(.c) usize {
    if (ptr == null) return 0;
    return malloc_usable_size(@constCast(ptr));
}
fn zoneCallocFn(_: ?*anyopaque, n: usize, sz: usize) callconv(.c) ?*anyopaque {
    return calloc(n, sz);
}
fn zoneVallocFn(_: ?*anyopaque, sz: usize) callconv(.c) ?*anyopaque {
    var ptr: ?*anyopaque = null;
    if (posix_memalign(&ptr, 4096, @max(sz, 1)) != 0) return null;
    return ptr;
}
fn zoneDestroyFn(_: ?*anyopaque) callconv(.c) void {}
fn zoneMemalignFn(_: ?*anyopaque, alignment: usize, sz: usize) callconv(.c) ?*anyopaque {
    var ptr: ?*anyopaque = null;
    if (posix_memalign(&ptr, @max(alignment, @sizeOf(usize)), @max(sz, 1)) != 0) return null;
    return ptr;
}
fn zoneFreeDefiniteSizeFn(_: ?*anyopaque, ptr: ?*anyopaque, _: usize) callconv(.c) void {
    free(ptr);
}
fn zonePressureReliefFn(_: ?*anyopaque, _: usize) callconv(.c) usize {
    return 0;
}

fn ensureMallocZoneInit() *DarwinMallocZone {
    if (!darwin_malloc_zone_inited) {
        darwin_default_malloc_zone = .{
            .size_fn = &zoneSizeFn,
            .malloc_fn = &shim_malloc_zone_malloc,
            .calloc_fn = &zoneCallocFn,
            .valloc_fn = &zoneVallocFn,
            .free_fn = &shim_malloc_zone_free,
            .realloc_fn = &shim_malloc_zone_realloc,
            .destroy_fn = &zoneDestroyFn,
            .zone_name = "WINSDefaultMallocZone",
            .version = 10,
            .memalign_fn = &zoneMemalignFn,
            .free_definite_size_fn = &zoneFreeDefiniteSizeFn,
            .pressure_relief_fn = &zonePressureReliefFn,
        };
        darwin_malloc_zone_inited = true;
    }
    return &darwin_default_malloc_zone;
}

fn shim_malloc_default_zone() callconv(.c) *anyopaque {
    record("_malloc_default_zone");
    return @ptrCast(ensureMallocZoneInit());
}

fn shim_malloc_create_zone(start_size: usize, flags: c_uint) callconv(.c) *anyopaque {
    _ = start_size;
    _ = flags;
    record("_malloc_create_zone");
    return @ptrCast(ensureMallocZoneInit());
}

fn shim_malloc_set_zone_name(zone: ?*anyopaque, name: ?[*:0]const u8) callconv(.c) void {
    _ = zone;
    _ = name;
}

fn shim_malloc_size(ptr: ?*anyopaque) callconv(.c) usize {
    if (ptr == null) return 0;
    return malloc_usable_size(ptr);
}

fn shim_malloc_zone_malloc(zone: ?*anyopaque, size: usize) callconv(.c) ?*anyopaque {
    _ = zone;
    return malloc(size);
}

fn shim_malloc_zone_realloc(zone: ?*anyopaque, ptr: ?*anyopaque, size: usize) callconv(.c) ?*anyopaque {
    _ = zone;
    return realloc(ptr, size);
}

fn shim_malloc_zone_free(zone: ?*anyopaque, ptr: ?*anyopaque) callconv(.c) void {
    _ = zone;
    free(ptr);
}

fn shim_utimes(path: [*:0]const u8, dtimes: ?*const [2]DarwinTimeval) callconv(.c) c_int {
    record("_utimes");
    if (dtimes) |dt| {
        const lt = [2]LinuxTimeval{
            .{ .tv_sec = dt[0].tv_sec, .tv_usec = dt[0].tv_usec },
            .{ .tv_sec = dt[1].tv_sec, .tv_usec = dt[1].tv_usec },
        };
        return utimes(path, &lt);
    }
    return utimes(path, null);
}

fn shim_futimes(fd: c_int, dtimes: ?*const [2]DarwinTimeval) callconv(.c) c_int {
    record("_futimes");
    if (dtimes) |dt| {
        const lt = [2]LinuxTimeval{
            .{ .tv_sec = dt[0].tv_sec, .tv_usec = dt[0].tv_usec },
            .{ .tv_sec = dt[1].tv_sec, .tv_usec = dt[1].tv_usec },
        };
        return futimes(fd, &lt);
    }
    return futimes(fd, null);
}

const LinuxRusage = extern struct {
    ru_utime: LinuxTimeval,
    ru_stime: LinuxTimeval,
    ru_counters: [14]c_long,
};

const DarwinRusage = extern struct {
    ru_utime: DarwinTimeval,
    ru_stime: DarwinTimeval,
    ru_counters: [14]c_long,
};

comptime {
    std.debug.assert(@sizeOf(LinuxRusage) == 144);
    std.debug.assert(@sizeOf(DarwinRusage) == 144);
}

fn shim_getrusage(who: c_int, out: *DarwinRusage) callconv(.c) c_int {
    record("_getrusage");
    var lx: LinuxRusage = undefined;
    const rc = getrusage(who, &lx);
    if (rc != 0) return rc;
    out.ru_utime = .{ .tv_sec = lx.ru_utime.tv_sec, .tv_usec = @truncate(lx.ru_utime.tv_usec), ._pad = 0 };
    out.ru_stime = .{ .tv_sec = lx.ru_stime.tv_sec, .tv_usec = @truncate(lx.ru_stime.tv_usec), ._pad = 0 };
    out.ru_counters = lx.ru_counters;
    // Linux reports ru_maxrss in KiB, Darwin in bytes (all other counters match).
    out.ru_counters[0] *= 1024;
    return 0;
}

fn shim_ioctl(fd: c_int, darwin_req: c_ulong, ...) callconv(.c) c_int {
    record("_ioctl");
    if (shim_log_enabled) std.debug.print("[ioctl] fd={d} req=0x{x}\n", .{ fd, darwin_req });
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    const arg = @cVaArg(&ap, ?*anyopaque);
    const lx_req: c_ulong = switch (darwin_req) {
        0x40087468 => 0x5413, // Darwin TIOCGWINSZ -> Linux TIOCGWINSZ
        0x80087467 => 0x5414, // Darwin TIOCSWINSZ -> Linux TIOCSWINSZ
        0x4004667F => 0x541B, // Darwin FIONREAD -> Linux FIONREAD
        0x8004667E => 0x5421, // Darwin FIONBIO -> Linux FIONBIO
        0x20006601 => 0x5451, // Darwin FIOCLEX -> Linux FIOCLEX
        0x20006602 => 0x5450, // Darwin FIONCLEX -> Linux FIONCLEX
        else => darwin_req,
    };
    return ioctl(fd, lx_req, arg);
}

// Minimal POSIX readline/history shim (used by sqlite3 CLI in pipe & interactive modes)
pub var rl_attempted_completion_function: ?*const anyopaque = null;
pub var rl_attempted_completion_over: c_int = 0;

fn shim_readline(prompt: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    record("_readline");
    if (prompt) |p| {
        if (isatty(0) != 0) {
            const l = strlen(p);
            if (l > 0) _ = write(1, p, l);
        }
    }
    var cap: usize = 256;
    var len: usize = 0;
    var buf_raw = malloc(cap) orelse return null;
    var buf: [*]u8 = @ptrCast(buf_raw);
    const in_fp = darwin_stdinp orelse {
        free(buf_raw);
        return null;
    };
    while (true) {
        const ch = shim_fgetc(in_fp);
        if (ch == -1) {
            if (len == 0) {
                free(buf_raw);
                return null;
            }
            break;
        }
        if (ch == '\n') break;
        if (len + 1 >= cap) {
            cap *= 2;
            const nb = realloc(buf_raw, cap) orelse {
                free(buf_raw);
                return null;
            };
            buf_raw = nb;
            buf = @ptrCast(nb);
        }
        buf[len] = @truncate(@as(u32, @bitCast(ch)));
        len += 1;
    }
    if (len > 0 and buf[len - 1] == '\r') len -= 1;
    buf[len] = 0;
    return @ptrCast(buf);
}

fn shim_add_history(line: ?[*:0]const u8) callconv(.c) void {
    _ = line;
    record("_add_history");
}

fn shim_clear_history() callconv(.c) void {
    record("_clear_history");
}

fn shim_using_history() callconv(.c) void {
    record("_using_history");
}

fn shim_read_history(filename: ?[*:0]const u8) callconv(.c) c_int {
    _ = filename;
    record("_read_history");
    return 0;
}

fn shim_write_history(filename: ?[*:0]const u8) callconv(.c) c_int {
    _ = filename;
    record("_write_history");
    return 0;
}

fn shim_stifle_history(max: c_int) callconv(.c) void {
    _ = max;
    record("_stifle_history");
}

fn shim_rl_completion_matches(text: ?[*:0]const u8, entry_func: ?*const anyopaque) callconv(.c) ?*anyopaque {
    _ = text;
    _ = entry_func;
    record("_rl_completion_matches");
    return null;
}

// Real Darwin Mach-O Thread-Local Variables (__thread_vars / __thread_data / __thread_bss)
pub const TlvDescriptor = extern struct {
    thunk: *const fn (*TlvDescriptor) callconv(.c) ?*anyopaque,
    key: usize,
    offset: usize,
};

const TlvImageTemplate = struct {
    pthread_key: u32,
    init_data: ?[*]const u8,
    init_size: usize,
    total_size: usize,
};

var tlv_mutex: [64]u8 align(8) = .{0} ** 64;
var tlv_templates: std.ArrayListUnmanaged(TlvImageTemplate) = .empty;

pub fn registerTlvImage(init_data: ?[*]const u8, init_size: usize, total_size: usize) usize {
    _ = pthread_mutex_lock(&tlv_mutex);
    defer _ = pthread_mutex_unlock(&tlv_mutex);
    var key: u32 = 0;
    const krc = pthread_key_create(&key, &free);
    if (shim_log_enabled) std.debug.print("[tlv] key_create rc={d} key={d}\n", .{ krc, key });
    const idx = tlv_templates.items.len;
    tlv_templates.append(std.heap.c_allocator, .{
        .pthread_key = key,
        .init_data = init_data,
        .init_size = init_size,
        .total_size = @max(total_size, 64),
    }) catch return 0;
    return idx + 1;
}

/// Darwin's __tlv_bootstrap is a tiny assembly helper: LLVM's TLS sequence
/// keeps caller-saved registers (notably rcx) live across the call, so the
/// shim must preserve every register except rax.
export fn tlv_bootstrap_impl(desc: *TlvDescriptor) callconv(.c) ?*anyopaque {
    return shim_tlv_get_addr(desc);
}

export fn tlv_bootstrap_preserve() callconv(.naked) void {
    asm volatile (
        \\ pushq %%rcx
        \\ pushq %%rdx
        \\ pushq %%rsi
        \\ pushq %%rdi
        \\ pushq %%r8
        \\ pushq %%r9
        \\ pushq %%r10
        \\ pushq %%r11
        \\ subq $8, %%rsp
        \\ callq *%[impl]
        \\ addq $8, %%rsp
        \\ popq %%r11
        \\ popq %%r10
        \\ popq %%r9
        \\ popq %%r8
        \\ popq %%rdi
        \\ popq %%rsi
        \\ popq %%rdx
        \\ popq %%rcx
        \\ retq
        :
        : [impl] "r" (@intFromPtr(&tlv_bootstrap_impl)),
    );
}

pub const tlvBootstrapEntry: *const fn (*TlvDescriptor) callconv(.c) ?*anyopaque = @ptrCast(&tlv_bootstrap_preserve);

pub fn shim_tlv_get_addr(desc: *TlvDescriptor) callconv(.c) ?*anyopaque {
    if (shim_log_enabled) {
        std.debug.print("[tlv] get key={d} off=0x{x} desc=0x{x}\n", .{ desc.key, desc.offset, @intFromPtr(desc) });
    }
    if (desc.key > 0) {
        _ = pthread_mutex_lock(&tlv_mutex);
        const tpl_opt: ?TlvImageTemplate = if (desc.key - 1 < tlv_templates.items.len)
            tlv_templates.items[desc.key - 1]
        else
            null;
        _ = pthread_mutex_unlock(&tlv_mutex);

        if (tpl_opt) |tpl| {
            if (pthread_getspecific(tpl.pthread_key)) |base| {
                return @ptrFromInt(@intFromPtr(base) + desc.offset);
            }
            const sz = @max(tpl.total_size, desc.offset + 64);
            const buf = calloc(1, sz) orelse return null;
            if (tpl.init_data) |src| {
                if (tpl.init_size > 0) _ = memcpy(buf, src, tpl.init_size);
            }
            const src_rc = pthread_setspecific(tpl.pthread_key, buf);
            if (shim_log_enabled) std.debug.print("[tlv] setspecific key={d} rc={d}\n", .{ tpl.pthread_key, src_rc });
            if (shim_log_enabled) {
                const q: [*]const usize = @ptrCast(@alignCast(buf));
                std.debug.print("[tlv] key={d} off=0x{x} buf=0x{x} w0=0x{x} w1=0x{x} w2=0x{x} w3=0x{x}\n", .{ desc.key, desc.offset, @intFromPtr(buf), q[0], q[1], q[2], q[3] });
            }
            return @ptrFromInt(@intFromPtr(buf) + desc.offset);
        }
    }
    // Fallback if descriptor was not registered via __thread_vars scan
    const sz = desc.offset + 64;
    var key: u32 = 0;
    _ = pthread_key_create(&key, &free);
    const buf = calloc(1, sz) orelse return null;
    _ = pthread_setspecific(key, buf);
    return @ptrFromInt(@intFromPtr(buf) + desc.offset);
}

// Native x86_64 setjmp/longjmp fitting inside Darwin's 148-byte jmp_buf (uses 64 bytes)
pub fn shim_setjmp() callconv(.naked) void {
    asm volatile (
        \\movq %%rbx, 0(%%rdi)
        \\movq %%rbp, 8(%%rdi)
        \\movq %%r12, 16(%%rdi)
        \\movq %%r13, 24(%%rdi)
        \\movq %%r14, 32(%%rdi)
        \\movq %%r15, 40(%%rdi)
        \\leaq 8(%%rsp), %%rax
        \\movq %%rax, 48(%%rdi)
        \\movq (%%rsp), %%rax
        \\movq %%rax, 56(%%rdi)
        \\xorl %%eax, %%eax
        \\retq
    );
}

// Darwin sigjmp_buf is jmp_buf (148 B) plus one int holding the saved signal
// mask, at offset 148. A zero slot means "savemask was 0": siglongjmp then
// leaves the mask alone, which is what Apple's libc does.
//
// The slot holds the *kernel* (Linux) mask. It is written and read only by
// these two shims -- the guest's sigjmp_buf is opaque -- so no Darwin<->Linux
// bit translation is needed here, and the syscall avoids calling out of a
// naked trampoline (LLVM inline asm cannot resolve external call targets).
pub fn shim_sigsetjmp() callconv(.naked) void {
    asm volatile (
        \\movq %%rbx, 0(%%rdi)
        \\movq %%rbp, 8(%%rdi)
        \\movq %%r12, 16(%%rdi)
        \\movq %%r13, 24(%%rdi)
        \\movq %%r14, 32(%%rdi)
        \\movq %%r15, 40(%%rdi)
        \\leaq 8(%%rsp), %%rax
        \\movq %%rax, 48(%%rdi)
        \\movq (%%rsp), %%rax
        \\movq %%rax, 56(%%rdi)
        \\testl %%esi, %%esi
        \\jz 2f
        \\pushq %%rdi
        \\subq $16, %%rsp
        \\movl $14, %%eax        // SYS_rt_sigprocmask
        \\xorl %%edi, %%edi      // how is ignored when set is NULL
        \\xorl %%esi, %%esi
        \\movq %%rsp, %%rdx
        \\movl $8, %%r10d        // sizeof(kernel_sigset_t)
        \\syscall
        \\movl (%%rsp), %%eax
        \\addq $16, %%rsp
        \\popq %%rdi
        \\movl %%eax, 148(%%rdi)
        \\jmp 3f
        \\2:
        \\movl $0, 148(%%rdi)
        \\3:
        \\xorl %%eax, %%eax
        \\retq
    );
}

pub fn shim_siglongjmp() callconv(.naked) void {
    asm volatile (
        \\movl 148(%%rdi), %%eax
        \\testl %%eax, %%eax
        \\jz 2f
        \\pushq %%rdi
        \\pushq %%rsi
        \\subq $16, %%rsp
        \\movl %%eax, (%%rsp)
        \\movl $14, %%eax        // SYS_rt_sigprocmask
        \\movl $2, %%edi         // SIG_SETMASK
        \\movq %%rsp, %%rsi
        \\xorl %%edx, %%edx
        \\movl $8, %%r10d
        \\syscall
        \\addq $16, %%rsp
        \\popq %%rsi
        \\popq %%rdi
        \\2:
        \\movl %%esi, %%eax
        \\testl %%eax, %%eax
        \\jnz 1f
        \\movl $1, %%eax
        \\1:
        \\movq 0(%%rdi), %%rbx
        \\movq 8(%%rdi), %%rbp
        \\movq 16(%%rdi), %%r12
        \\movq 24(%%rdi), %%r13
        \\movq 32(%%rdi), %%r14
        \\movq 40(%%rdi), %%r15
        \\movq 48(%%rdi), %%rsp
        \\jmpq *56(%%rdi)
    );
}

pub fn shim_longjmp() callconv(.naked) void {
    asm volatile (
        \\movl %%esi, %%eax
        \\testl %%eax, %%eax
        \\jnz 1f
        \\movl $1, %%eax
        \\1:
        \\movq 0(%%rdi), %%rbx
        \\movq 8(%%rdi), %%rbp
        \\movq 16(%%rdi), %%r12
        \\movq 24(%%rdi), %%r13
        \\movq 32(%%rdi), %%r14
        \\movq 40(%%rdi), %%r15
        \\movq 48(%%rdi), %%rsp
        \\jmpq *56(%%rdi)
    );
}

// Darwin BSD qsort_r(base, nel, width, thunk, compar(thunk, a, b))
// -> Linux glibc qsort_r(base, nel, width, compar(a, b, thunk), thunk)
const QsortRAdapter = struct {
    thunk: ?*anyopaque,
    darwin_cmp: *const fn (?*anyopaque, *const anyopaque, *const anyopaque) callconv(.c) c_int,
};

fn qsortRTrampoline(a: *const anyopaque, b: *const anyopaque, raw_ctx: ?*anyopaque) callconv(.c) c_int {
    const ctx: *const QsortRAdapter = @ptrCast(@alignCast(raw_ctx.?));
    return ctx.darwin_cmp(ctx.thunk, a, b);
}

pub fn shim_qsort_r(
    base: *anyopaque,
    nel: usize,
    width: usize,
    thunk: ?*anyopaque,
    compar: *const fn (?*anyopaque, *const anyopaque, *const anyopaque) callconv(.c) c_int,
) callconv(.c) void {
    record("_qsort_r");
    var ctx = QsortRAdapter{ .thunk = thunk, .darwin_cmp = compar };
    qsort_r(base, nel, width, &qsortRTrampoline, @ptrCast(&ctx));
}

// XSI POSIX strerror_r (Darwin always uses int-returning XSI form, unlike glibc default char*)
pub fn shim_strerror_r(errnum: c_int, buf: [*]u8, buflen: usize) callconv(.c) c_int {
    record("_strerror_r");
    if (buflen == 0) return 34; // ERANGE
    const msg = std.mem.span(strerror(errnum));
    const n = @min(msg.len, buflen - 1);
    if (n > 0) @memcpy(buf[0..n], msg[0..n]);
    buf[n] = 0;
    return if (msg.len >= buflen) 34 else 0;
}

// Darwin signal set / sigaction / sigprocmask / sigaltstack / kill translators
pub fn shim_sigemptyset(set: *u32) callconv(.c) c_int {
    set.* = 0;
    return 0;
}

pub fn shim_sigfillset(set: *u32) callconv(.c) c_int {
    // Darwin sigset_t is a 32-bit word (signals 1..31 addressable).
    set.* = 0xFFFF_FFFF;
    return 0;
}

pub fn shim_sigaddset(set: *u32, darwin_sig: c_int) callconv(.c) c_int {
    if (darwin_sig <= 0 or darwin_sig > 32) {
        __errno_location().* = 22; // EINVAL
        return -1;
    }
    set.* |= @as(u32, 1) << @intCast(darwin_sig - 1);
    return 0;
}

pub fn shim_sigismember(set: *const u32, darwin_sig: c_int) callconv(.c) c_int {
    if (darwin_sig <= 0 or darwin_sig > 32) {
        __errno_location().* = 22;
        errno.note(-1);
        return -1;
    }
    return if ((set.* & (@as(u32, 1) << @intCast(darwin_sig - 1))) != 0) 1 else 0;
}

fn darwinSigsetToLinux(dset: u32) std.os.linux.sigset_t {
    var lset = std.os.linux.sigemptyset();
    var s: c_int = 1;
    while (s <= 31) : (s += 1) {
        if ((dset & (@as(u32, 1) << @intCast(s - 1))) != 0) {
            const lx_sig = translateDarwinSignal(s);
            if (lx_sig >= 1 and lx_sig <= 64) {
                std.os.linux.sigaddset(&lset, @enumFromInt(@as(u8, @intCast(lx_sig))));
            }
        }
    }
    return lset;
}

fn linuxSigsetToDarwin(lset: std.os.linux.sigset_t) u32 {
    var dset: u32 = 0;
    var s: c_int = 1;
    while (s <= 31) : (s += 1) {
        const lx_sig = translateDarwinSignal(s);
        if (lx_sig >= 1 and lx_sig <= 64) {
            if (std.os.linux.sigismember(&lset, @enumFromInt(@as(u8, @intCast(lx_sig))))) {
                dset |= @as(u32, 1) << @intCast(s - 1);
            }
        }
    }
    return dset;
}

const DarwinSigaction = extern struct {
    handler: usize,
    sa_mask: u32,
    sa_flags: c_int,
};

const c_uctx = @cImport({
    @cInclude("ucontext.h");
});

pub const DarwinRegs64 = extern struct {
    rax: u64,
    rbx: u64,
    rcx: u64,
    rdx: u64,
    rdi: u64,
    rsi: u64,
    rbp: u64,
    rsp: u64,
    r8: u64,
    r9: u64,
    r10: u64,
    r11: u64,
    r12: u64,
    r13: u64,
    r14: u64,
    r15: u64,
    rip: u64,
    rflags: u64,
    cs: u64,
    fs: u64,
    gs: u64,
};
pub const DarwinExceptionState64 = extern struct { trapno: u16, cpu: u16, err: u32, faultvaddr: u64 };
pub const DarwinUContext = extern struct {
    uc_onstack: i32,
    uc_sigmask: u32,
    uc_stack: DarwinStackT,
    uc_link: ?*DarwinUContext,
    uc_mcsize: u64,
    uc_mcontext: ?*anyopaque,
};
pub const DarwinSiginfo = extern struct {
    si_signo: i32,
    si_errno: i32,
    si_code: i32,
    si_pid: i32,
    si_uid: u32,
    si_status: i32,
    si_addr: u64,
    si_value: [8]u8,
    si_band: i64,
    pad: [7]u64,
};

const GuestSigAction = struct { darwin_sig: c_int, handler: usize, flags: c_int, siginfo: bool };
var guest_sig_actions: [65]?GuestSigAction = .{null} ** 65;

fn linuxToDarwinSignal(lx: c_int) c_int {
    return switch (lx) {
        7 => 10,
        31 => 12,
        23 => 16,
        19 => 17,
        20 => 18,
        18 => 19,
        17 => 20,
        29 => 23,
        24 => 24,
        25 => 25,
        26 => 26,
        27 => 27,
        28 => 28,
        10 => 30,
        12 => 31,
        else => lx,
    };
}

/// Kernel entry point for every guest handler: translate siginfo/ucontext to the
/// Darwin layouts the guest compiled against, call it, copy the registers back.
fn guestSigTrampoline(lsig: c_int, info: ?*const anyopaque, uctx: ?*anyopaque) callconv(.c) void {
    const idx: usize = @intCast(lsig);
    const act = guest_sig_actions[idx] orelse return;
    const d_sig = act.darwin_sig;

    var si: DarwinSiginfo = std.mem.zeroes(DarwinSiginfo);
    si.si_signo = d_sig;
    var fault_addr: u64 = 0;
    if (info) |ip| {
        const raw: [*]const u8 = @ptrCast(ip);
        const code = std.mem.readInt(i32, raw[8..12], .little);
        si.si_code = code;
        if (code <= 0) {
            si.si_pid = std.mem.readInt(i32, raw[16..20], .little);
            si.si_uid = std.mem.readInt(u32, raw[20..24], .little);
        } else {
            const addr = std.mem.readInt(u64, raw[16..24], .little);
            si.si_addr = addr;
            fault_addr = addr;
        }
    }

    var mc: [768]u8 align(16) = .{0} ** 768;
    const es: *DarwinExceptionState64 = @ptrCast(&mc[0]);
    es.faultvaddr = fault_addr;
    const regs: *DarwinRegs64 = @ptrCast(@alignCast(&mc[16]));
    var uc: DarwinUContext = std.mem.zeroes(DarwinUContext);

    if (uctx) |up| {
        const uc_lx: *c_uctx.ucontext_t = @ptrCast(@alignCast(up));
        const g = &uc_lx.uc_mcontext.gregs;
        regs.rax = @bitCast(g[13]);
        regs.rbx = @bitCast(g[11]);
        regs.rcx = @bitCast(g[14]);
        regs.rdx = @bitCast(g[12]);
        regs.rdi = @bitCast(g[8]);
        regs.rsi = @bitCast(g[9]);
        regs.rbp = @bitCast(g[10]);
        regs.rsp = @bitCast(g[15]);
        regs.r8 = @bitCast(g[0]);
        regs.r9 = @bitCast(g[1]);
        regs.r10 = @bitCast(g[2]);
        regs.r11 = @bitCast(g[3]);
        regs.r12 = @bitCast(g[4]);
        regs.r13 = @bitCast(g[5]);
        regs.r14 = @bitCast(g[6]);
        regs.r15 = @bitCast(g[7]);
        regs.rip = @bitCast(g[16]);
        regs.rflags = @bitCast(g[17]);
        uc.uc_sigmask = 0;
    }
    uc.uc_mcsize = mc.len;
    uc.uc_mcontext = &mc;

    if (act.siginfo) {
        const f: *const fn (c_int, *DarwinSiginfo, *DarwinUContext) callconv(.c) void = @ptrFromInt(act.handler);
        f(d_sig, &si, &uc);
    } else {
        const f: *const fn (c_int) callconv(.c) void = @ptrFromInt(act.handler);
        f(d_sig);
    }

    if (uctx) |up| {
        const uc_lx: *c_uctx.ucontext_t = @ptrCast(@alignCast(up));
        const g = &uc_lx.uc_mcontext.gregs;
        g[13] = @bitCast(regs.rax);
        g[11] = @bitCast(regs.rbx);
        g[14] = @bitCast(regs.rcx);
        g[12] = @bitCast(regs.rdx);
        g[8] = @bitCast(regs.rdi);
        g[9] = @bitCast(regs.rsi);
        g[10] = @bitCast(regs.rbp);
        g[15] = @bitCast(regs.rsp);
        g[0] = @bitCast(regs.r8);
        g[1] = @bitCast(regs.r9);
        g[2] = @bitCast(regs.r10);
        g[3] = @bitCast(regs.r11);
        g[4] = @bitCast(regs.r12);
        g[5] = @bitCast(regs.r13);
        g[6] = @bitCast(regs.r14);
        g[7] = @bitCast(regs.r15);
        g[16] = @bitCast(regs.rip);
        g[17] = @bitCast(regs.rflags);
    }
}

/// True register/SIGINFO state decoded from a guest-forwarded Darwin context.
const GuestForwardState = struct {
    si_code: i32,
    si_addr: u64,
    rip: u64,
    rsp: u64,
    rbp: u64,
    rax: u64,
    rdi: u64,
    rsi: u64,
    rdx: u64,
    r8: u64,
    r9: u64,
    rcx: u64,
    rbx: u64,
    r14: u64,
    cs: u64,
    fs: u64,
    gs: u64,
};

pub fn decodeDarwinForward(info: ?*const anyopaque, uctx: ?*const anyopaque) GuestForwardState {
    var st: GuestForwardState = std.mem.zeroes(GuestForwardState);
    if (info) |ip| {
        const si: *const DarwinSiginfo = @ptrCast(@alignCast(ip));
        st.si_code = si.si_code;
        st.si_addr = si.si_addr;
    }
    if (uctx) |up| {
        const uc: *const DarwinUContext = @ptrCast(@alignCast(up));
        if (uc.uc_mcontext) |mcp| {
            const mc_bytes: [*]const u8 = @ptrCast(mcp);
            const regs: *const DarwinRegs64 = @ptrCast(@alignCast(mc_bytes + 16));
            st.rip = regs.rip;
            st.rsp = regs.rsp;
            st.rbp = regs.rbp;
            st.rax = regs.rax;
            st.rdi = regs.rdi;
            st.rsi = regs.rsi;
            st.rdx = regs.rdx;
            st.r8 = regs.r8;
            st.r9 = regs.r9;
            st.rcx = regs.rcx;
            st.rbx = regs.rbx;
            st.r14 = regs.r14;
            st.cs = regs.cs;
            st.fs = regs.fs;
            st.gs = regs.gs;
        }
    }
    return st;
}

/// Forward target for signals the guest's Go runtime declines on threads with
/// no g and re-dispatches to the "previous handler" it discovered via our
/// sigaction oact. runtime.sigfwd calls here with the DARWIN-layout siginfo
/// and ucontext built by guestSigTrampoline; the boot handler
/// (handleDarwinSyscallOrCrash) speaks only kernel LINUX layouts and would
/// misdecode these — fabricating rip=rsp=&sigtramp, addr=0x0 and killing
/// healthy runs with a garbage report (the flaky CI rc=139). Decode our own
/// layout and report the TRUE faulting state. Fault-class signals end the run
/// (resuming would sigreturn straight into the fault again, forever); benign
/// forwards are dropped so the interrupted context resumes cleanly.
fn guestForwardHandler(darwin_sig: c_int, info: ?*const anyopaque, uctx: ?*const anyopaque) callconv(.c) void {
    const lx_sig = translateDarwinSignal(darwin_sig);
    const fault_class = switch (darwin_sig) {
        4, 5, 6, 8, 10, 11 => true, // ILL TRAP ABRT FPE BUS SEGV (darwin numbering)
        else => false,
    };
    const st = decodeDarwinForward(info, uctx);

    if (!fault_class) {
        // Bookkeeping signal (SIGURG preemption, SIGPIPE, ...): nobody owns it
        // after the guest's forward, so drop it and resume the interrupted
        // context instead of crashing the run.
        if (trace.active_tracer) |t| {
            t.record(.SIGNAL, "guest_forward sig={d} dropped rip=0x{x}", .{ darwin_sig, st.rip });
        }
        if (shim_log_enabled) {
            std.debug.print("[guestForward] dropped non-fault sig={d} rip=0x{x}\n", .{ darwin_sig, st.rip });
        }
        return;
    }

    if (trace.active_tracer) |t| {
        t.record(.SIGNAL, "guest_forward fault sig={d} rip=0x{x} addr=0x{x} rax=0x{x}", .{ darwin_sig, st.rip, st.si_addr, st.rax });
    }

    const rip_mod = signals.moduleFor(st.rip);
    const rip_host_off = signals.host_module_offset;
    const rip_off: usize = if (st.rip >= signals.active_image_base) st.rip - signals.active_image_base else 0;
    std.debug.print(
        "\n=== WINS-MACHO CRASH (guest-forwarded; Go runtime declined fault: no g or curg) ===\nsignal={d} (darwin) linux_sig={d} si_code={d} rip=0x{x} module={s} module_off=0x{x} base=0x{x} off=0x{x} rsp=0x{x} addr=0x{x}\nrax=0x{x} rdi=0x{x} rsi=0x{x} rdx=0x{x} rbp=0x{x}\nr8=0x{x} r9=0x{x} rcx=0x{x} rbx=0x{x} r14=0x{x} cs=0x{x} fs=0x{x} gs=0x{x}\n",
        .{ darwin_sig, lx_sig, st.si_code, st.rip, rip_mod, rip_host_off, signals.active_image_base, rip_off, st.rsp, st.si_addr, st.rax, st.rdi, st.rsi, st.rdx, st.rbp, st.r8, st.r9, st.rcx, st.rbx, st.r14, st.cs, st.fs, st.gs },
    );
    if (trace.active_tracer) |t| {
        std.debug.print("last_event={s} last_shim={s}\n", .{
            if (t.last_event) |e| @tagName(e) else "none",
            t.last_shim orelse "none",
        });
    }

    if (std.c.getenv("WINS_MACHO_BACKTRACE") != null and st.rsp != 0) {
        std.debug.print("stack:", .{});
        var i: usize = 0;
        while (i < 8) : (i += 1) {
            const slot: *const usize = @ptrFromInt(st.rsp + i * 8);
            const v = slot.*;
            if (signals.imageOffsetFor(v)) |ioff| {
                std.debug.print(" [0x{x}:{s}+0x{x}]", .{ v, signals.moduleFor(v), ioff });
            } else {
                std.debug.print(" [0x{x}:{s}+0x0]", .{ v, signals.moduleFor(v) });
            }
        }
        std.debug.print("\n", .{});
    }

    stats.finish();
    std.os.linux.exit_group(@intCast(128 + @as(u8, @truncate(@as(u32, @bitCast(lx_sig))))));
}

fn shim_sigaction(darwin_sig: c_int, act: ?*const DarwinSigaction, oact: ?*DarwinSigaction) callconv(.c) c_int {
    record("_sigaction");
    // Diagnostic: keep the loader's crash report instead of the guest's handler
    // (guest handlers expect Darwin siginfo/ucontext layouts we do not translate).
    var eff_act = act;
    if (std.c.getenv("WINS_MACHO_KEEP_CRASH_HANDLER") != null and
        (darwin_sig == 11 or darwin_sig == 4 or darwin_sig == 10 or darwin_sig == 6))
    {
        // Keep the loader's crash handler installed for kernel deliveries, but
        // a caller that asked for the previous action still deserves a real
        // answer instead of its uninitialized stack memory.
        eff_act = null;
        if (oact == null) return 0;
    }
    if (shim_log_enabled) {
        if (act) |a| {
            std.debug.print("[sigaction] sig={d} handler=0x{x} flags=0x{x} mask=0x{x}\n", .{ darwin_sig, a.handler, a.sa_flags, a.sa_mask });
        } else {
            std.debug.print("[sigaction] sig={d} act=null\n", .{darwin_sig});
        }
    }
    const lx_sig = translateDarwinSignal(darwin_sig);
    if (lx_sig <= 0 or lx_sig > 64) {
        __errno_location().* = 22;
        errno.note(-1);
        return -1;
    }
    if (shim_log_enabled and darwin_sig == 16 and act != null) {
        std.debug.print("[sigaction] URG darwin_flags=0x{x}\n", .{act.?.sa_flags});
    }
    // sigaction(2) rejects KILL/STOP (EINVAL) and signal 0; Zig's wrapper asserts
    // instead of returning an error, so refuse before reaching it.
    if (lx_sig == 9 or lx_sig == 19) {
        if (shim_log_enabled) std.debug.print("[sigaction] refuse darwin={d} lx={d}\n", .{ darwin_sig, lx_sig });
        __errno_location().* = 22; // EINVAL
        return -1;
    }
    var lx_act: std.os.linux.Sigaction = undefined;
    var lx_oact: std.os.linux.Sigaction = undefined;
    const lx_act_ptr: ?*const std.os.linux.Sigaction = if (eff_act) |a| blk: {
        var flags: u32 = 0;
        if ((a.sa_flags & 0x0001) != 0) flags |= 0x08000000; // SA_ONSTACK
        if ((a.sa_flags & 0x0002) != 0) flags |= 0x10000000; // SA_RESTART
        if ((a.sa_flags & 0x0004) != 0) flags |= 0x80000000; // SA_RESETHAND
        if ((a.sa_flags & 0x0010) != 0) flags |= 0x40000000; // SA_NODEFER
        if ((a.sa_flags & 0x0040) != 0) flags |= 0x00000004; // SA_SIGINFO
        var handler: usize = a.handler;
        if (a.handler > 1) {
            // Guest handler: route through the translation trampoline.
            guest_sig_actions[@intCast(lx_sig)] = .{
                .darwin_sig = darwin_sig,
                .handler = a.handler,
                .flags = a.sa_flags,
                .siginfo = (a.sa_flags & 0x0040) != 0,
            };
            handler = @intFromPtr(&guestSigTrampoline);
            flags |= 0x00000004; // the trampoline needs the ucontext
            flags |= 0x08000000; // and runs on the altstack when present
        } else {
            guest_sig_actions[@intCast(lx_sig)] = null;
        }
        lx_act = .{
            .handler = .{ .handler = @ptrFromInt(handler) },
            .mask = darwinSigsetToLinux(a.sa_mask),
            .flags = flags,
        };
        break :blk &lx_act;
    } else null;

    const rc = std.os.linux.sigaction(@enumFromInt(@as(u8, @intCast(lx_sig))), lx_act_ptr, if (oact != null) &lx_oact else null);
    const sres: isize = @bitCast(rc);
    if (sres < 0) {
        __errno_location().* = @intCast(-sres);
        errno.note(-1);
        return -1;
    }
    if (oact) |oa| {
        if (guest_sig_actions[@intCast(lx_sig)]) |ga| {
            oa.* = .{ .handler = ga.handler, .sa_mask = 0, .sa_flags = ga.flags };
            return 0;
        }
        var dflags: c_int = 0;
        if ((lx_oact.flags & 0x08000000) != 0) dflags |= 0x0001;
        if ((lx_oact.flags & 0x10000000) != 0) dflags |= 0x0002;
        if ((lx_oact.flags & 0x80000000) != 0) dflags |= 0x0004;
        if ((lx_oact.flags & 0x40000000) != 0) dflags |= 0x0010;
        if ((lx_oact.flags & 0x00000004) != 0) dflags |= 0x0040;
        var prev_handler: usize = @intFromPtr(lx_oact.handler.handler);
        if (prev_handler == @intFromPtr(&signals.handleDarwinSyscallOrCrash) or
            prev_handler == @intFromPtr(&guestSigTrampoline))
        {
            // The only caller of this "previous handler" is the guest's
            // runtime.sigfwd, which passes the DARWIN layouts built by
            // guestSigTrampoline above. The boot handler would misdecode
            // them as LINUX gregs (fabricated rip=rsp=&sigtramp, addr=0x0)
            // and kill healthy runs with a garbage rc=139 report. Report
            // the darwin-aware forward stub instead.
            prev_handler = @intFromPtr(&guestForwardHandler);
        }
        oa.* = .{
            .handler = prev_handler,
            .sa_mask = linuxSigsetToDarwin(lx_oact.mask),
            .sa_flags = dflags,
        };
    }
    return 0;
}

fn shim_sigprocmask(darwin_how: c_int, set: ?*const u32, oset: ?*u32) callconv(.c) c_int {
    record("_sigprocmask");
    const lx_how: u32 = switch (darwin_how) {
        1 => 0, // SIG_BLOCK
        2 => 1, // SIG_UNBLOCK
        3 => 2, // SIG_SETMASK
        else => {
            __errno_location().* = 22;
            errno.note(-1);
            return -1;
        },
    };
    var lx_set: std.os.linux.sigset_t = undefined;
    var lx_oset: std.os.linux.sigset_t = undefined;
    const lx_set_ptr: ?*const std.os.linux.sigset_t = if (set) |s| blk: {
        lx_set = darwinSigsetToLinux(s.*);
        break :blk &lx_set;
    } else null;
    const rc = std.os.linux.sigprocmask(lx_how, lx_set_ptr, if (oset != null) &lx_oset else null);
    const sres: isize = @bitCast(rc);
    if (sres < 0) {
        __errno_location().* = @intCast(-sres);
        errno.note(-1);
        return -1;
    }
    if (oset) |o| o.* = linuxSigsetToDarwin(lx_oset);
    return 0;
}

const DarwinStackT = extern struct {
    ss_sp: ?*anyopaque,
    ss_size: usize,
    ss_flags: c_int,
};

const LinuxStackT = extern struct {
    ss_sp: ?*anyopaque,
    ss_flags: c_int,
    _pad: c_int = 0,
    ss_size: usize,
};

extern "c" fn sigaltstack(ss: ?*const LinuxStackT, oss: ?*LinuxStackT) c_int;

fn shim_sigaltstack(ss: ?*const DarwinStackT, oss: ?*DarwinStackT) callconv(.c) c_int {
    record("_sigaltstack");
    var lx_ss: LinuxStackT = undefined;
    var lx_oss: LinuxStackT = undefined;
    const lx_ss_ptr: ?*const LinuxStackT = if (ss) |s| blk: {
        // Darwin: SS_ONSTACK=1, SS_DISABLE=4; Linux: 1 and 2.
        var dflags: c_int = 0;
        if ((s.ss_flags & 1) != 0) dflags |= 1;
        if ((s.ss_flags & 4) != 0) dflags |= 2;
        lx_ss = .{
            .ss_sp = s.ss_sp,
            .ss_flags = dflags,
            .ss_size = s.ss_size,
        };
        break :blk &lx_ss;
    } else null;
    const rc = sigaltstack(lx_ss_ptr, if (oss != null) &lx_oss else null);
    if (shim_log_enabled) {
        std.debug.print("[sigaltstack] ss_sp=0x{x} size=0x{x} flags={d} rc={d}\n", .{ if (ss) |s2| @intFromPtr(s2.ss_sp) else 0, if (ss) |s2| s2.ss_size else 0, if (ss) |s2| s2.ss_flags else 0, rc });
    }
    if (rc != 0) return -1;
    if (oss) |o| {
        var dflags: c_int = 0;
        if ((lx_oss.ss_flags & 1) != 0) dflags |= 1;
        if ((lx_oss.ss_flags & 2) != 0) dflags |= 4;
        o.* = .{
            .ss_sp = lx_oss.ss_sp,
            .ss_size = lx_oss.ss_size,
            .ss_flags = dflags,
        };
    }
    return 0;
}

fn shim_kill(pid: c_int, darwin_sig: c_int) callconv(.c) c_int {
    record("_kill");
    const rc = kill(pid, translateDarwinSignal(darwin_sig));
    errno.note(rc);
    return rc;
}

fn shim_openat(dirfd_in: c_int, path: [*:0]const u8, darwin_oflag: c_int, ...) callconv(.c) c_int {
    record("_openat");
    const lx_dirfd: c_int = if (dirfd_in == -2) -100 else dirfd_in;
    const lx_flags = translateDarwinOpenFlags(darwin_oflag);
    if ((@as(u32, @bitCast(darwin_oflag)) & 0x0200) != 0) {
        var ap = @cVaStart();
        defer @cVaEnd(&ap);
        const mode = @cVaArg(&ap, c_uint);
        return openat(lx_dirfd, path, lx_flags, mode);
    }
    return openat(lx_dirfd, path, lx_flags, @as(c_uint, 0));
}

fn shim_mkostemp(template: [*]u8, darwin_flags: c_int) callconv(.c) c_int {
    record("_mkostemp");
    return mkostemp(template, translateDarwinOpenFlags(darwin_flags));
}

fn shim_sysconf(darwin_name: c_int) callconv(.c) c_long {
    record("_sysconf");
    const lx_name: c_int = switch (darwin_name) {
        1 => 0, // _SC_ARG_MAX
        3 => 2, // _SC_CLK_TCK
        5 => 4, // _SC_OPEN_MAX
        15 => 43, // _SC_LINE_MAX
        29 => 30, // _SC_PAGESIZE
        57, 58 => 84, // _SC_NPROCESSORS_CONF / _SC_NPROCESSORS_ONLN
        else => darwin_name,
    };
    return sysconf(lx_name);
}

var progname_buf: [256]u8 = .{0} ** 256;

fn shim_getprogname() callconv(.c) [*:0]const u8 {
    record("_getprogname");
    const path = active_executable_path orelse "wins_macho";
    const base = std.fs.path.basename(path);
    const n = @min(base.len, progname_buf.len - 1);
    @memcpy(progname_buf[0..n], base[0..n]);
    progname_buf[n] = 0;
    return @ptrCast(&progname_buf);
}

var darwin_static_cond_init_lock: [64]u8 align(8) = .{0} ** 64;

fn ensureCondInit(cond: *anyopaque) void {
    const sig_ptr: *u32 = @ptrCast(@alignCast(cond));
    if (@atomicLoad(u32, sig_ptr, .acquire) == 0x3CB0B1BB) {
        _ = pthread_mutex_lock(&darwin_static_cond_init_lock);
        if (@atomicLoad(u32, sig_ptr, .monotonic) == 0x3CB0B1BB) {
            // Both Darwin pthread_cond_t and Linux glibc pthread_cond_t are 48 bytes.
            var tmp: [48]u8 align(8) = .{0} ** 48;
            _ = pthread_cond_init(&tmp, null);
            const dst: *[48]u8 = @ptrCast(cond);
            @memcpy(dst[4..48], tmp[4..48]);
            @atomicStore(u32, sig_ptr, std.mem.readInt(u32, tmp[0..4], .little), .release);
        }
        _ = pthread_mutex_unlock(&darwin_static_cond_init_lock);
    }
}

pub fn shim_pthread_cond_init(cond: *anyopaque, attr: ?*const anyopaque) callconv(.c) c_int {
    _ = attr;
    record("_pthread_cond_init");
    return pthread_cond_init(cond, null);
}

pub fn shim_pthread_cond_destroy(cond: *anyopaque) callconv(.c) c_int {
    record("_pthread_cond_destroy");
    // A statically-initialised Darwin cond still carries its signature and was
    // never waited on, so glibc would reject it with EINVAL. Normalise first.
    ensureCondInit(cond);
    const rc = pthread_cond_destroy(cond);
    if (rc != 0 and shim_log_enabled) {
        const q: [*]const u32 = @ptrCast(@alignCast(cond));
        std.debug.print("[cond_destroy] rc={d} w0=0x{x} w1=0x{x}\n", .{ rc, q[0], q[1] });
    }
    return rc;
}

pub fn shim_pthread_cond_timedwait(cond: *anyopaque, mutex: *anyopaque, abstime: *const anyopaque) callconv(.c) c_int {
    record("_pthread_cond_timedwait");
    ensureCondInit(cond);
    ensureMutexInit(mutex);
    const rc = pthread_cond_timedwait(cond, mutex, abstime);
    return if (rc == 0) 0 else linuxErrnoToDarwin(rc);
}

pub fn shim_pthread_cond_wait(cond: *anyopaque, mutex: *anyopaque) callconv(.c) c_int {
    record("_pthread_cond_wait");
    ensureCondInit(cond);
    ensureMutexInit(mutex);
    const rc = pthread_cond_wait(cond, mutex);
    return if (rc == 0) 0 else linuxErrnoToDarwin(rc);
}

pub fn shim_pthread_cond_signal(cond: *anyopaque) callconv(.c) c_int {
    record("_pthread_cond_signal");
    ensureCondInit(cond);
    return pthread_cond_signal(cond);
}

pub fn shim_pthread_cond_broadcast(cond: *anyopaque) callconv(.c) c_int {
    record("_pthread_cond_broadcast");
    ensureCondInit(cond);
    return pthread_cond_broadcast(cond);
}

// Mach VM / POSIX.1e ACL graceful fallbacks (explicitly marked STUB_FOR_PROBE_ONLY)
var darwin_mach_task_self: u32 = 1;

fn shim_mach_port_deallocate(task: u32, name: u32) callconv(.c) c_int {
    _ = task;
    _ = name;
    record("_mach_port_deallocate");
    return 0;
}

fn shim_vm_region_64(task: u32, addr: ?*usize, size: ?*usize, flavor: c_int, info: ?*anyopaque, info_cnt: ?*u32, obj_name: ?*u32) callconv(.c) c_int {
    _ = task;
    _ = addr;
    _ = size;
    _ = flavor;
    _ = info;
    _ = info_cnt;
    _ = obj_name;
    record("_vm_region_64");
    return 1; // KERN_INVALID_ADDRESS
}

fn shim_acl_unsupported_ptr() callconv(.c) ?*anyopaque {
    __errno_location().* = 95; // ENOTSUP
    return null;
}

fn shim_acl_unsupported_int() callconv(.c) c_int {
    __errno_location().* = 95; // ENOTSUP
    return -1;
}

fn shim_acl_free(obj: ?*anyopaque) callconv(.c) c_int {
    _ = obj;
    return 0;
}

// Darwin mmap MAP_* flags -> Linux MAP_* flags
fn shim_mmap(addr: ?*anyopaque, len: usize, prot: c_int, darwin_flags: c_int, fd: c_int, offset: i64) callconv(.c) ?*anyopaque {
    record("_mmap");
    const df: u32 = @bitCast(darwin_flags);
    var lf: u32 = df & 0x0003; // MAP_SHARED (1) | MAP_PRIVATE (2)
    if ((df & 0x0010) != 0) lf |= 0x0010; // MAP_FIXED
    if ((df & 0x1000) != 0) lf |= 0x0020; // Darwin MAP_ANON (0x1000) -> Linux MAP_ANONYMOUS (0x20)
    const ptr = mmap(addr, len, prot, @bitCast(lf), fd, offset);
    if (@intFromPtr(ptr) == std.math.maxInt(usize)) errno.note(-1); // MAP_FAILED
    return ptr;
}

fn shim_munmap(addr: ?*anyopaque, len: usize) callconv(.c) c_int {
    record("_munmap");
    const rc = munmap(addr, len);
    errno.note(rc);
    return rc;
}

// libedit (BSD EditLine) clean implementation over DarwinFile
const DarwinEditLine = struct {
    fin: ?*anyopaque,
    fout: ?*anyopaque,
    ferr: ?*anyopaque,
    line_buf: [*]u8,
    line_cap: usize,
};

fn shim_el_init(prog: ?[*:0]const u8, fin: ?*anyopaque, fout: ?*anyopaque, ferr: ?*anyopaque) callconv(.c) ?*anyopaque {
    _ = prog;
    record("_el_init");
    const raw = calloc(1, @sizeOf(DarwinEditLine)) orelse return null;
    const el: *DarwinEditLine = @ptrCast(@alignCast(raw));
    const cap: usize = 4096;
    const buf_raw = malloc(cap) orelse {
        free(raw);
        return null;
    };
    el.* = .{
        .fin = fin,
        .fout = fout,
        .ferr = ferr,
        .line_buf = @ptrCast(buf_raw),
        .line_cap = cap,
    };
    return raw;
}

fn shim_el_end(raw: ?*anyopaque) callconv(.c) void {
    record("_el_end");
    const ptr = raw orelse return;
    const el: *DarwinEditLine = @ptrCast(@alignCast(ptr));
    free(@ptrCast(el.line_buf));
    free(ptr);
}

fn shim_el_set(raw: ?*anyopaque, op: c_int, ...) callconv(.c) c_int {
    _ = raw;
    _ = op;
    record("_el_set");
    return 0;
}

fn shim_el_source(raw: ?*anyopaque, fname: ?[*:0]const u8) callconv(.c) c_int {
    _ = raw;
    _ = fname;
    record("_el_source");
    return 0;
}

fn shim_el_gets(raw: ?*anyopaque, count_out: ?*c_int) callconv(.c) ?[*:0]const u8 {
    record("_el_gets");
    const ptr = raw orelse {
        if (count_out) |c| c.* = 0;
        return null;
    };
    const el: *DarwinEditLine = @ptrCast(@alignCast(ptr));
    const fin = el.fin orelse {
        if (count_out) |c| c.* = 0;
        return null;
    };
    var len: usize = 0;
    while (true) {
        const ch = shim_fgetc(fin);
        if (ch == -1) break;
        if (len + 2 >= el.line_cap) {
            const new_cap = el.line_cap * 2;
            const nb = realloc(@ptrCast(el.line_buf), new_cap) orelse break;
            el.line_buf = @ptrCast(nb);
            el.line_cap = new_cap;
        }
        el.line_buf[len] = @truncate(@as(u32, @bitCast(ch)));
        len += 1;
        if (ch == '\n') break;
    }
    if (len == 0) {
        if (count_out) |c| c.* = 0;
        return null;
    }
    el.line_buf[len] = 0;
    if (count_out) |c| c.* = @intCast(len);
    return @ptrCast(el.line_buf);
}

fn shim_history_init() callconv(.c) ?*anyopaque {
    record("_history_init");
    return calloc(1, 32);
}

fn shim_history_end(h: ?*anyopaque) callconv(.c) void {
    record("_history_end");
    free(h);
}

fn shim_history(h: ?*anyopaque, ev: ?*anyopaque, op: c_int, ...) callconv(.c) c_int {
    _ = h;
    _ = ev;
    _ = op;
    record("_history");
    return 0;
}

// Native Linux bridge for pure-C ABI-identical compression libraries (zlib, liblzma, liblz4)
const NativeLibMapping = struct {
    macho_base: []const u8,
    linux_so: [*:0]const u8,
};

const native_lib_mappings = [_]NativeLibMapping{
    .{ .macho_base = "libz.1.dylib", .linux_so = "libz.so.1" },
    .{ .macho_base = "liblzma.5.dylib", .linux_so = "liblzma.so.5" },
    .{ .macho_base = "liblz4.1.dylib", .linux_so = "liblz4.so.1" },
    .{ .macho_base = "libbz2.1.0.dylib", .linux_so = "libbz2.so.1.0" },
    .{ .macho_base = "libxml2.2.dylib", .linux_so = "libxml2.so.2" },
    .{ .macho_base = "libncurses.5.4.dylib", .linux_so = "libncurses.so.6" },
    .{ .macho_base = "libexpat.1.dylib", .linux_so = "libexpat.so.1" },
    .{ .macho_base = "libgmp.10.dylib", .linux_so = "libgmp.so.10" },
    // OpenSSL 3 is cross-platform at the symbol level; both sides use 3.x.
    .{ .macho_base = "libssl.3.dylib", .linux_so = "libssl.so.3" },
    .{ .macho_base = "libcrypto.3.dylib", .linux_so = "libcrypto.so.3" },
    .{ .macho_base = "libssh2.1.dylib", .linux_so = "libssh2.so.1" },
    .{ .macho_base = "libidn2.0.dylib", .linux_so = "libidn2.so.0" },
    .{ .macho_base = "libunistring.5.dylib", .linux_so = "libunistring.so.5" },
    .{ .macho_base = "libldap.2.dylib", .linux_so = "libldap.so.2" },
    .{ .macho_base = "liblber.2.dylib", .linux_so = "liblber.so.2" },
    .{ .macho_base = "libsasl2.3.dylib", .linux_so = "libsasl2.so.2" },
    .{ .macho_base = "libpsl.5.dylib", .linux_so = "libpsl.so.5" },
    .{ .macho_base = "Kerberos", .linux_so = "libgssapi_krb5.so.2" },
    .{ .macho_base = "libgssapi_krb5.2.dylib", .linux_so = "libgssapi_krb5.so.2" },
    // Lua links libedit for its REPL; host libedit exports the readline API.
    .{ .macho_base = "libedit.3.dylib", .linux_so = "libedit.so.2" },
};

var native_lib_handles: [native_lib_mappings.len]?*anyopaque = [_]?*anyopaque{null} ** native_lib_mappings.len;

pub fn nativeLinuxLibraryForDylib(dylib_path: []const u8) ?[*:0]const u8 {
    const base = std.fs.path.basename(dylib_path);
    for (native_lib_mappings) |m| {
        if (std.mem.eql(u8, base, m.macho_base)) return m.linux_so;
    }
    return null;
}

pub fn lookupNativeLibrarySymbol(dylib_path: []const u8, darwin_symbol: []const u8) ?usize {
    const base = std.fs.path.basename(dylib_path);
    const RTLD_LAZY: c_int = 1;
    for (native_lib_mappings, 0..) |m, idx| {
        if (!std.mem.eql(u8, base, m.macho_base)) continue;
        if (native_lib_handles[idx] == null) {
            native_lib_handles[idx] = dlopen(m.linux_so, RTLD_LAZY);
        }
        const h = native_lib_handles[idx] orelse {
            if (lookup(darwin_symbol)) |sh| return sh.address;
            return null;
        };
        // Strip single leading '_' from Mach-O C symbol name
        const cname = if (darwin_symbol.len > 0 and darwin_symbol[0] == '_') darwin_symbol[1..] else darwin_symbol;
        var zbuf: [256]u8 = undefined;
        if (cname.len >= zbuf.len) return null;
        @memcpy(zbuf[0..cname.len], cname);
        zbuf[cname.len] = 0;
        if (dlsym(h, @ptrCast(&zbuf))) |addr| {
            return @intFromPtr(addr);
        }
        // Host OpenSSL 3.0 may lack symbols the 3.2+ bottle expects; fall back
        // to the shim table (e.g. _SSL_get0_group_name -> NULL).
        if (lookup(darwin_symbol)) |sh| return sh.address;
        return null;
    }
    return null;
}

extern "c" fn pthread_atfork(
    prepare: ?*const fn () callconv(.c) void,
    parent: ?*const fn () callconv(.c) void,
    child: ?*const fn () callconv(.c) void,
) c_int;

fn shim_pthread_atfork(
    prepare: ?*const fn () callconv(.c) void,
    parent: ?*const fn () callconv(.c) void,
    child: ?*const fn () callconv(.c) void,
) callconv(.c) c_int {
    record("_pthread_atfork");
    return pthread_atfork(prepare, parent, child);
}

// Darwin fpclassify: FP_NAN=0, FP_INFINITE=1, FP_ZERO=2, FP_SUBNORMAL=3,
// FP_NORMAL=4 (same numbering as glibc, but the symbol is Darwin-specific).
fn shim_fpclassifyd(x: f64) callconv(.c) c_int {
    record("___fpclassifyd");
    if (std.math.isNan(x)) return 0;
    if (std.math.isInf(x)) return 1;
    if (x == 0) return 2;
    if (@abs(x) < std.math.floatMin(f64)) return 3;
    return 4;
}

fn shim_fpclassifyf(x: f32) callconv(.c) c_int {
    record("___fpclassifyf");
    if (std.math.isNan(x)) return 0;
    if (std.math.isInf(x)) return 1;
    if (x == 0) return 2;
    if (@abs(x) < std.math.floatMin(f32)) return 3;
    return 4;
}

// ---- libperl's remaining libc surface: SysV IPC, hostent/group, crypt ----

extern "c" fn gethostent() ?*anyopaque;
extern "c" fn sethostent(stayopen: c_int) c_int;
extern "c" fn endhostent() void;
extern "c" fn getgrnam_r(name: [*:0]const u8, grp: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) c_int;
extern "c" fn seekdir(dirp: *anyopaque, loc: c_long) void;
extern "c" fn telldir(dirp: *anyopaque) c_long;
extern "c" fn msgget(key: c_int, msgflg: c_int) c_int;
extern "c" fn msgsnd(msqid: c_int, msgp: ?*const anyopaque, msgsz: usize, msgflg: c_int) c_int;
extern "c" fn msgrcv(msqid: c_int, msgp: ?*anyopaque, msgsz: usize, msgtyp: c_long, msgflg: c_int) isize;
extern "c" fn msgctl(msqid: c_int, cmd: c_int, buf: ?*anyopaque) c_int;
extern "c" fn semget(key: c_int, nsems: c_int, semflg: c_int) c_int;
extern "c" fn semop(semid: c_int, sops: ?*anyopaque, nsops: usize) c_int;
extern "c" fn semctl(semid: c_int, semnum: c_int, cmd: c_int, ...) c_int;
extern "c" fn shmget(key: c_int, size: usize, shmflg: c_int) c_int;
extern "c" fn shmat(shmid: c_int, shmaddr: ?*const anyopaque, shmflg: c_int) ?*anyopaque;
extern "c" fn shmdt(shmaddr: ?*const anyopaque) c_int;
extern "c" fn shmctl(shmid: c_int, cmd: c_int, buf: ?*anyopaque) c_int;
extern "c" fn setlinebuf(stream: ?*anyopaque) c_int;

fn shim_gethostent() callconv(.c) ?*anyopaque {
    record("_gethostent");
    const rc = gethostent();
    if (rc == null) errno.note(-1);
    return rc;
}
fn shim_sethostent(stayopen: c_int) callconv(.c) c_int {
    record("_sethostent");
    const rc = sethostent(stayopen);
    errno.note(rc);
    return rc;
}
fn shim_endhostent() callconv(.c) void {
    record("_endhostent");
    endhostent();
}
fn shim_getgrnam_r(name: [*:0]const u8, grp: *anyopaque, buf: [*]u8, buflen: usize, result: *?*anyopaque) callconv(.c) c_int {
    record("_getgrnam_r");
    const rc = getgrnam_r(name, grp, buf, buflen, result);
    errno.note(rc);
    return rc;
}
// Darwin's malloc_zone helper; the guest only uses it as an upper bound.
fn shim_malloc_good_size(size: usize) callconv(.c) usize {
    record("_malloc_good_size");
    return size;
}
fn shim_seekdir(dirp: *anyopaque, loc: c_long) callconv(.c) void {
    record("_seekdir");
    seekdir(dirp, loc);
}
fn shim_telldir(dirp: *anyopaque) callconv(.c) c_long {
    record("_telldir");
    return telldir(dirp);
}
fn shim_msgget(key: c_int, msgflg: c_int) callconv(.c) c_int {
    record("_msgget");
    const rc = msgget(key, msgflg);
    errno.note(rc);
    return rc;
}
fn shim_msgsnd(msqid: c_int, msgp: ?*const anyopaque, msgsz: usize, msgflg: c_int) callconv(.c) c_int {
    record("_msgsnd");
    const rc = msgsnd(msqid, msgp, msgsz, msgflg);
    errno.note(rc);
    return rc;
}
fn shim_msgrcv(msqid: c_int, msgp: ?*anyopaque, msgsz: usize, msgtyp: c_long, msgflg: c_int) callconv(.c) isize {
    record("_msgrcv");
    const rc = msgrcv(msqid, msgp, msgsz, msgtyp, msgflg);
    errno.note(rc);
    return rc;
}
fn shim_msgctl(msqid: c_int, cmd: c_int, buf: ?*anyopaque) callconv(.c) c_int {
    _ = buf;
    record("_msgctl");
    // IPC_RMID carries no struct; msqid_ds layouts differ, so anything else is
    // refused instead of corrupting the guest's buffer.
    if (cmd == 0) {
        const rc = msgctl(msqid, 0, null);
        errno.note(rc);
        return rc;
    }
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}
fn shim_semget(key: c_int, nsems: c_int, semflg: c_int) callconv(.c) c_int {
    record("_semget");
    const rc = semget(key, nsems, semflg);
    errno.note(rc);
    return rc;
}
fn shim_semop(semid: c_int, sops: ?*anyopaque, nsops: usize) callconv(.c) c_int {
    record("_semop");
    const rc = semop(semid, sops, nsops);
    errno.note(rc);
    return rc;
}
fn shim_semctl(semid: c_int, semnum: c_int, cmd: c_int, ...) callconv(.c) c_int {
    record("_semctl");
    // GETVAL=12 / SETVAL=16 carry an int; IPC_RMID=0 carries nothing. The
    // semid_ds layout differs, so IPC_STAT/SETALL are refused.
    if (cmd == 0 or cmd == 12 or cmd == 16) {
        var ap = @cVaStart();
        defer @cVaEnd(&ap);
        const arg = if (cmd == 0) @as(c_int, 0) else @cVaArg(&ap, c_int);
        const rc = semctl(semid, semnum, cmd, arg);
        errno.note(rc);
        return rc;
    }
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}
fn shim_shmget(key: c_int, size: usize, shmflg: c_int) callconv(.c) c_int {
    record("_shmget");
    const rc = shmget(key, size, shmflg);
    errno.note(rc);
    return rc;
}
fn shim_shmat(shmid: c_int, shmaddr: ?*const anyopaque, shmflg: c_int) callconv(.c) ?*anyopaque {
    record("_shmat");
    const rc = shmat(shmid, shmaddr, shmflg);
    if (rc == null or @intFromPtr(rc.?) == std.math.maxInt(usize)) errno.note(-1);
    return rc;
}
fn shim_shmdt(shmaddr: ?*const anyopaque) callconv(.c) c_int {
    record("_shmdt");
    const rc = shmdt(shmaddr);
    errno.note(rc);
    return rc;
}
fn shim_shmctl(shmid: c_int, cmd: c_int, buf: ?*anyopaque) callconv(.c) c_int {
    _ = buf;
    record("_shmctl");
    if (cmd == 0) { // IPC_RMID
        const rc = shmctl(shmid, 0, null);
        errno.note(rc);
        return rc;
    }
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}
fn shim_setlinebuf(stream: *anyopaque) callconv(.c) c_int {
    record("_setlinebuf");
    const rc = setlinebuf(unwrapFile(stream));
    errno.note(rc);
    return rc;
}
fn shim_crypt(key: [*:0]const u8, salt: [*:0]const u8) callconv(.c) ?[*:0]const u8 {
    record("_crypt");
    const S = struct {
        var fp: ?*const fn ([*:0]const u8, [*:0]const u8) callconv(.c) ?[*:0]const u8 = null;
        var tried: bool = false;
    };
    if (!S.tried) {
        S.tried = true;
        // glibc keeps crypt in libcrypt, not libc.
        if (dlopen("libcrypt.so.1", 1)) |h| {
            if (dlsym(h, "crypt")) |sym| S.fp = @ptrCast(@alignCast(sym));
        }
    }
    if (S.fp) |f| return f(key, salt);
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return null;
}

// ---- Ruby/libunwind/Mach surface ----

extern "c" fn grantpt(fd: c_int) c_int;
extern "c" fn mincore(addr: ?*anyopaque, length: usize, vec: [*]u8) c_int;
extern "c" fn pthread_attr_setinheritsched(attr: *anyopaque, inherit: c_int) c_int;

fn shim_grantpt(fd: c_int) callconv(.c) c_int {
    record("_grantpt");
    const rc = grantpt(fd);
    errno.note(rc);
    return rc;
}
fn shim_mincore(addr: ?*anyopaque, length: usize, vec: [*]u8) callconv(.c) c_int {
    record("_mincore");
    const rc = mincore(addr, length, vec);
    errno.note(rc);
    return rc;
}
fn shim_pthread_attr_setinheritsched(attr: *anyopaque, inherit: c_int) callconv(.c) c_int {
    record("_pthread_attr_setinheritsched");
    return pthread_attr_setinheritsched(attr, inherit);
}
fn shim_execle(path: [*:0]const u8, arg0: [*:0]const u8, ...) callconv(.c) c_int {
    record("_execle");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    var argv: [64]?[*:0]const u8 = undefined;
    argv[0] = arg0;
    var n: usize = 1;
    while (n < argv.len) : (n += 1) {
        const a = @cVaArg(&ap, ?[*:0]const u8);
        argv[n] = a;
        if (a == null) break;
    }
    if (n >= argv.len) {
        __errno_location().* = 7; // E2BIG
        errno.note(-1);
        return -1;
    }
    const envp = @cVaArg(&ap, ?[*]const ?[*:0]const u8);
    const rc = execve(path, @ptrCast(&argv), @ptrCast(envp));
    errno.note(rc);
    return rc;
}

// Darwin's copyfile(3) state object; Ruby uses it only when copying metadata.
fn shim_copyfile_state_alloc() callconv(.c) ?*anyopaque {
    record("_copyfile_state_alloc");
    return calloc(1, 128);
}
fn shim_copyfile_state_free(state: ?*anyopaque) callconv(.c) void {
    record("_copyfile_state_free");
    if (state) |st| free(st);
}
fn shim_copyfile_state_get(state: ?*anyopaque, _: u32, out: ?*anyopaque) callconv(.c) c_int {
    _ = state;
    _ = out;
    record("_copyfile_state_get");
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}

// getattrlist(2) exposes HFS/APFS metadata the Linux kernel does not have.
fn shim_getattrlist(path: [*:0]const u8, _: ?*anyopaque, _: usize, _: u32) callconv(.c) c_int {
    _ = path;
    record("_getattrlist");
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}
fn shim_fgetattrlist(fd: c_int, _: ?*anyopaque, _: usize, _: u32) callconv(.c) c_int {
    _ = fd;
    record("_fgetattrlist");
    __errno_location().* = 38; // ENOSYS
    errno.note(-1);
    return -1;
}

// compiler-rt __modti3 (128-bit signed remainder).
fn shim_modti3(a: i128, b: i128) callconv(.c) i128 {
    record("___modti3");
    if (b == 0) return 0;
    return @mod(a, b);
}

const SincosPi = extern struct { sin: f64, cos: f64 };

fn shim_sincospi_stret(out: *SincosPi, x: f64) callconv(.c) void {
    record("___sincospi_stret");
    out.sin = @sin(std.math.pi * x);
    out.cos = @cos(std.math.pi * x);
}

// The Mach header of the main image (Ruby asks for it when building config).
fn shim_NSGetMachExecuteHeader() callconv(.c) ?*anyopaque {
    record("__NSGetMachExecuteHeader");
    if (guest_mach_header == 0) return null;
    return @ptrFromInt(guest_mach_header);
}

fn shim_proc_pidpath(pid: c_int, buf: ?[*]u8, size: u32) callconv(.c) c_int {
    _ = pid;
    record("_proc_pidpath");
    const b = buf orelse return 0;
    const n = readlink("/proc/self/exe", b, size - 1);
    if (n <= 0) {
        errno.note(-1);
        return 0;
    }
    b[@intCast(n)] = 0;
    return @intCast(n);
}

// Mach exception ports and VM introspection are not available here. Returning
// KERN_FAILURE makes callers fall back instead of dereferencing garbage.
fn shim_task_exception_ports() callconv(.c) c_int {
    record("_task_set_exception_ports");
    return 5; // KERN_FAILURE
}
fn shim_vm_region_recurse_64() callconv(.c) c_int {
    record("_vm_region_recurse_64");
    return 5; // KERN_FAILURE
}

// Darwin's libunwind entry points. The loader has its own compact-unwind
// stepper; these bind so Ruby's optional backtrace paths do not fail the load.
fn shim_unw_getcontext(_: ?*anyopaque) callconv(.c) c_int {
    record("_unw_getcontext");
    return -1;
}
fn shim_unw_init_local(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
    record("_unw_init_local");
    return -1;
}
fn shim_unw_step(_: ?*anyopaque) callconv(.c) c_int {
    record("_unw_step");
    return -1;
}
fn shim_unw_get_reg(_: ?*anyopaque, _: c_int, _: ?*usize) callconv(.c) c_int {
    record("_unw_get_reg");
    return -1;
}
fn shim_unw_set_reg(_: ?*anyopaque, _: c_int, _: usize) callconv(.c) c_int {
    record("_unw_set_reg");
    return -1;
}
fn shim_unw_get_proc_name(_: ?*anyopaque, buf: ?[*]u8, len: usize, _: ?*usize) callconv(.c) c_int {
    record("_unw_get_proc_name");
    if (buf != null and len > 0) buf.?[0] = 0;
    return -1;
}

// ---- CommonCrypto streaming digests (Ruby's digest/*.bundle) ----
//
// The guest contexts are opaque C structs, so the shims park a pointer to a
// Zig hash state in the first eight bytes and free it in *_Final. Sizes:
// MD5 16, SHA1 20, SHA256 32, SHA384 48, SHA512 64.

fn ccInit(comptime H: type, ctx: *anyopaque) c_int {
    const st = std.heap.c_allocator.create(H) catch return 0;
    st.* = H.init(.{});
    const slot: *?*anyopaque = @ptrCast(@alignCast(ctx));
    slot.* = st;
    return 1;
}

fn ccUpdate(comptime H: type, ctx: *anyopaque, data: ?*const anyopaque, len: u32) c_int {
    const slot: *?*anyopaque = @ptrCast(@alignCast(ctx));
    const raw = slot.* orelse return 0;
    const st: *H = @ptrCast(@alignCast(raw));
    if (len > 0 and data != null) {
        const bytes: [*]const u8 = @ptrCast(data.?);
        st.update(bytes[0..len]);
    }
    return 1;
}

fn ccFinal(comptime H: type, md: [*]u8, ctx: *anyopaque) c_int {
    const slot: *?*anyopaque = @ptrCast(@alignCast(ctx));
    const raw = slot.* orelse return 0;
    const st: *H = @ptrCast(@alignCast(raw));
    st.final(md[0..H.digest_length]);
    std.heap.c_allocator.destroy(st);
    slot.* = null;
    return 1;
}

fn shim_CC_MD5_Init(c: *anyopaque) callconv(.c) c_int {
    record("_CC_MD5_Init");
    return ccInit(std.crypto.hash.Md5, c);
}
fn shim_CC_MD5_Update(c: *anyopaque, d: ?*const anyopaque, n: u32) callconv(.c) c_int {
    record("_CC_MD5_Update");
    return ccUpdate(std.crypto.hash.Md5, c, d, n);
}
fn shim_CC_MD5_Final(md: [*]u8, c: *anyopaque) callconv(.c) c_int {
    record("_CC_MD5_Final");
    return ccFinal(std.crypto.hash.Md5, md, c);
}

fn shim_CC_SHA1_Init(c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA1_Init");
    return ccInit(std.crypto.hash.Sha1, c);
}
fn shim_CC_SHA1_Update(c: *anyopaque, d: ?*const anyopaque, n: u32) callconv(.c) c_int {
    record("_CC_SHA1_Update");
    return ccUpdate(std.crypto.hash.Sha1, c, d, n);
}
fn shim_CC_SHA1_Final(md: [*]u8, c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA1_Final");
    return ccFinal(std.crypto.hash.Sha1, md, c);
}

fn shim_CC_SHA256_Init(c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA256_Init");
    return ccInit(std.crypto.hash.sha2.Sha256, c);
}
fn shim_CC_SHA256_Update(c: *anyopaque, d: ?*const anyopaque, n: u32) callconv(.c) c_int {
    record("_CC_SHA256_Update");
    return ccUpdate(std.crypto.hash.sha2.Sha256, c, d, n);
}
fn shim_CC_SHA256_Final(md: [*]u8, c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA256_Final");
    return ccFinal(std.crypto.hash.sha2.Sha256, md, c);
}

fn shim_CC_SHA384_Init(c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA384_Init");
    return ccInit(std.crypto.hash.sha2.Sha384, c);
}
fn shim_CC_SHA384_Update(c: *anyopaque, d: ?*const anyopaque, n: u32) callconv(.c) c_int {
    record("_CC_SHA384_Update");
    return ccUpdate(std.crypto.hash.sha2.Sha384, c, d, n);
}
fn shim_CC_SHA384_Final(md: [*]u8, c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA384_Final");
    return ccFinal(std.crypto.hash.sha2.Sha384, md, c);
}

fn shim_CC_SHA512_Init(c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA512_Init");
    return ccInit(std.crypto.hash.sha2.Sha512, c);
}
fn shim_CC_SHA512_Update(c: *anyopaque, d: ?*const anyopaque, n: u32) callconv(.c) c_int {
    record("_CC_SHA512_Update");
    return ccUpdate(std.crypto.hash.sha2.Sha512, c, d, n);
}
fn shim_CC_SHA512_Final(md: [*]u8, c: *anyopaque) callconv(.c) c_int {
    record("_CC_SHA512_Final");
    return ccFinal(std.crypto.hash.sha2.Sha512, md, c);
}

// ---- ninja / sevenzip / cmake breadth: CommonCrypto MAC, PBKDF2, CCCryptor ----
//
// CCHmacContext is opaque, so like the digest shims the Zig state is parked in
// the first eight bytes of the guest context and freed in CCHmacFinal.
// kCCHmacAlgSHA1=0, MD5=1, SHA256=2, SHA384=3, SHA512=4 (Darwin numbering).
// CCCryptor (symmetric ciphers) has no implementation yet: it binds so loads
// succeed, returns kCCUnimplemented if called, and leaves a trace under
// WINS_MACHO_SHIM_LOG so any real use imposes itself.

const HmacAny = union(enum) {
    md5: std.crypto.auth.hmac.HmacMd5,
    sha1: std.crypto.auth.hmac.HmacSha1,
    sha256: std.crypto.auth.hmac.sha2.HmacSha256,
    sha384: std.crypto.auth.hmac.sha2.HmacSha384,
    sha512: std.crypto.auth.hmac.sha2.HmacSha512,
};

fn hmacGuestSlot(ctx: ?*anyopaque) ?*?*anyopaque {
    const c = ctx orelse return null;
    return @ptrCast(@alignCast(c));
}

fn hmacBytes(data: ?*const anyopaque, len: usize) []const u8 {
    if (len == 0 or data == null) return &.{};
    const bytes: [*]const u8 = @ptrCast(data.?);
    return bytes[0..len];
}

fn shim_CCHmacInit(ctx: ?*anyopaque, algorithm: u32, key: ?*const anyopaque, key_length: usize) callconv(.c) void {
    record("_CCHmacInit");
    const k = hmacBytes(key, key_length);
    const st = std.heap.c_allocator.create(HmacAny) catch return;
    st.* = switch (algorithm) {
        0 => .{ .sha1 = std.crypto.auth.hmac.HmacSha1.init(k) },
        1 => .{ .md5 = std.crypto.auth.hmac.HmacMd5.init(k) },
        2 => .{ .sha256 = std.crypto.auth.hmac.sha2.HmacSha256.init(k) },
        3 => .{ .sha384 = std.crypto.auth.hmac.sha2.HmacSha384.init(k) },
        4 => .{ .sha512 = std.crypto.auth.hmac.sha2.HmacSha512.init(k) },
        else => {
            std.heap.c_allocator.destroy(st);
            return;
        },
    };
    const slot = hmacGuestSlot(ctx) orelse {
        std.heap.c_allocator.destroy(st);
        return;
    };
    slot.* = st;
}

fn shim_CCHmacUpdate(ctx: ?*anyopaque, data: ?*const anyopaque, len: usize) callconv(.c) void {
    record("_CCHmacUpdate");
    const slot = hmacGuestSlot(ctx) orelse return;
    const st: *HmacAny = @ptrCast(@alignCast(slot.* orelse return));
    const bytes = hmacBytes(data, len);
    switch (st.*) {
        .md5 => |*h| h.update(bytes),
        .sha1 => |*h| h.update(bytes),
        .sha256 => |*h| h.update(bytes),
        .sha384 => |*h| h.update(bytes),
        .sha512 => |*h| h.update(bytes),
    }
}

fn shim_CCHmacFinal(ctx: ?*anyopaque, mac_out: ?[*]u8) callconv(.c) void {
    record("_CCHmacFinal");
    const slot = hmacGuestSlot(ctx) orelse return;
    const st: *HmacAny = @ptrCast(@alignCast(slot.* orelse return));
    const out = mac_out orelse {
        std.heap.c_allocator.destroy(st);
        slot.* = null;
        return;
    };
    switch (st.*) {
        .md5 => |*h| h.final(out[0..16]),
        .sha1 => |*h| h.final(out[0..20]),
        .sha256 => |*h| h.final(out[0..32]),
        .sha384 => |*h| h.final(out[0..48]),
        .sha512 => |*h| h.final(out[0..64]),
    }
    std.heap.c_allocator.destroy(st);
    slot.* = null;
}

// CCKeyDerivationPBKDF: kCCPBKDF2 (2) with kCCPRFHmacAlgSHA1=1/SHA256=2/SHA512=3.
fn shim_CCKeyDerivationPBKDF(algorithm: u32, password: ?[*]const u8, password_len: usize, salt: ?[*]const u8, salt_len: usize, prf: u32, rounds: u32, derived_key: ?[*]u8, derived_len: usize) callconv(.c) c_int {
    record("_CCKeyDerivationPBKDF");
    if (algorithm != 2 or rounds == 0 or derived_len == 0) return -4300; // kCCParamError
    const pw = password orelse return -4300;
    const na = salt orelse return -4300;
    const dk = derived_key orelse return -4300;
    const P = pw[0..password_len];
    const S = na[0..salt_len];
    const D = dk[0..derived_len];
    switch (prf) {
        1 => std.crypto.pwhash.pbkdf2(D, P, S, rounds, std.crypto.auth.hmac.HmacSha1) catch return -4300,
        2 => std.crypto.pwhash.pbkdf2(D, P, S, rounds, std.crypto.auth.hmac.sha2.HmacSha256) catch return -4300,
        3 => std.crypto.pwhash.pbkdf2(D, P, S, rounds, std.crypto.auth.hmac.sha2.HmacSha512) catch return -4300,
        else => return -4300,
    }
    return 0; // kCCSuccess
}

fn shim_CCCryptorCreateWithMode(_: u32, _: u32, _: u32, _: u32, _: ?*const anyopaque, _: ?*const anyopaque, _: usize, _: ?*const anyopaque, _: usize, _: c_int, _: u32, cryptor_ref: ?*?*anyopaque) callconv(.c) c_int {
    record("_CCCryptorCreateWithMode");
    if (shim_log_enabled) std.debug.print("[cccryptor] CreateWithMode called: symmetric ciphers not implemented\n", .{});
    if (cryptor_ref) |ref| ref.* = null;
    return -4305; // kCCUnimplemented
}

fn shim_CCCryptorUpdate(_: ?*anyopaque, _: ?*const anyopaque, data_in_length: usize, _: ?*anyopaque, _: usize, data_out_moved: ?*usize) callconv(.c) c_int {
    record("_CCCryptorUpdate");
    if (shim_log_enabled) std.debug.print("[cccryptor] Update length={d} called: symmetric ciphers not implemented\n", .{data_in_length});
    if (data_out_moved) |m| m.* = 0;
    return -4305; // kCCUnimplemented
}

fn shim_CCCryptorReset(_: ?*anyopaque, _: ?*const anyopaque) callconv(.c) c_int {
    record("_CCCryptorReset");
    return -4305; // kCCUnimplemented
}

// ---- ninja / sevenzip / cmake breadth: libc surface ----
//
// pselect$1050 is libSystem's inode64 spelling of pselect. Darwin's sigset
// (u32) is materialized into a glibc sigset on the stack; it also can only
// name signals 1..31, which is what the bottles use anyway. The x86_64
// timespec layouts match, so the timeout pointer goes through untouched.

extern "c" fn pselect(nfds: c_int, readfds: ?*anyopaque, writefds: ?*anyopaque, exceptfds: ?*anyopaque, timeout: ?*const anyopaque, sigmask: ?*const anyopaque) c_int;
extern "c" fn recvmsg(fd: c_int, msg: *anyopaque, flags: c_int) isize;
extern "c" fn sendmsg(fd: c_int, msg: *const anyopaque, flags: c_int) isize;
extern "c" fn wmemmove(dest: [*]u32, src: [*]const u32, n: usize) [*]u32;
extern "c" fn lround(x: f64) c_long;
extern "c" fn ctime_r(t: *const i64, buf: [*]u8) ?[*:0]u8;
extern "c" fn fgetxattr(fd: c_int, name: [*:0]const u8, value: ?*anyopaque, size: usize) isize;
extern "c" fn flistxattr(fd: c_int, list: ?[*]u8, size: usize) isize;
extern "c" fn fremovexattr(fd: c_int, name: [*:0]const u8) c_int;
extern "c" fn fstat(fd: c_int, buf: *anyopaque) c_int;

fn shim_pselect_1050(nfds: c_int, readfds: ?*anyopaque, writefds: ?*anyopaque, exceptfds: ?*anyopaque, timeout: ?*const anyopaque, sigmask: ?*const u32) callconv(.c) c_int {
    record("_pselect$1050");
    var gset: [128]u8 = [_]u8{0} ** 128; // glibc sigset_t
    const set_ptr: ?*const anyopaque = if (sigmask) |m| blk: {
        const lset = darwinSigsetToLinux(m.*);
        const bytes = std.mem.asBytes(&lset);
        @memcpy(gset[0..bytes.len], bytes);
        break :blk &gset;
    } else null;
    errno.begin();
    const rc = pselect(nfds, readfds, writefds, exceptfds, timeout, set_ptr);
    errno.note(rc);
    return @intCast(rc);
}

// wchar_t is 4 bytes on Darwin exactly like on Linux.
fn shim_wcsstr(haystack: [*:0]const u32, needle: [*:0]const u32) callconv(.c) ?[*:0]const u32 {
    record("_wcsstr");
    const h = std.mem.span(haystack);
    const n = std.mem.span(needle);
    if (n.len == 0) return haystack;
    const idx = std.mem.indexOf(u32, h, n) orelse return null;
    return haystack + idx;
}

const DarwinLldivT = extern struct {
    quot: c_longlong,
    rem: c_longlong,
};

fn shim_lldiv(numer: c_longlong, denom: c_longlong) callconv(.c) DarwinLldivT {
    record("_lldiv");
    return .{ .quot = @divTrunc(numer, denom), .rem = @rem(numer, denom) };
}

fn shim_ctime_r(t: *const i64, buf: [*]u8) callconv(.c) ?[*:0]u8 {
    record("_ctime_r");
    errno.begin();
    const rc = ctime_r(t, buf);
    errno.note(if (rc == null) @as(isize, -1) else 0);
    return rc;
}

// mach_continuous_time reads like mach_absolute_time but includes host sleep.
fn shim_mach_continuous_time() callconv(.c) u64 {
    record("_mach_continuous_time");
    var ts: std.c.timespec = undefined;
    _ = clock_gettime(7, &ts); // Linux CLOCK_BOOTTIME
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

fn shim_macho_arch_name_for_cpu_type(cputype: u32, cpusubtype: u32) callconv(.c) ?[*:0]const u8 {
    record("_macho_arch_name_for_cpu_type");
    _ = cpusubtype; // sub-type strings (arm64e & friends) not requested yet
    return switch (cputype) {
        0x01000007 => "x86_64", // CPU_TYPE_X86_64
        7 => "i386", // CPU_TYPE_I386
        0x0100000C => "arm64", // CPU_TYPE_ARM64
        12 => "arm", // CPU_TYPE_ARM
        else => null,
    };
}

// fchflags sets BSD file flags (uchg, hidden, ...); ext4 has none of them.
// Only the flags == 0 clear can honestly succeed.
fn shim_fchflags(_: c_int, flags: u32) callconv(.c) c_int {
    record("_fchflags");
    errno.begin();
    if (flags == 0) return 0;
    __errno_location().* = 95; // Linux ENOTSUP
    errno.store = 45; // Darwin ENOTSUP
    return -1;
}

// Darwin's f*xattr carry position/options; ext4 has no per-value position, so
// those arguments drop out on the way to the Linux calls.

fn shim_fgetxattr(fd: c_int, name: [*:0]const u8, value: ?*anyopaque, size: usize, _: u32, _: c_int) callconv(.c) isize {
    record("_fgetxattr");
    errno.begin();
    const rc = fgetxattr(fd, name, value, size);
    errno.note(rc);
    return rc;
}

fn shim_flistxattr(fd: c_int, list: ?[*]u8, size: usize, _: c_int) callconv(.c) isize {
    record("_flistxattr");
    errno.begin();
    const rc = flistxattr(fd, list, size);
    errno.note(rc);
    return rc;
}

fn shim_fremovexattr(fd: c_int, name: [*:0]const u8, _: c_int) callconv(.c) c_int {
    record("_fremovexattr");
    errno.begin();
    const rc = fremovexattr(fd, name);
    errno.note(rc);
    return @intCast(rc);
}

// copyfile(3): byte copy for COPYFILE_DATA, mode for COPYFILE_STAT, and a
// Darwin errno value (not -1) on failure like the original.

// Darwin <copyfile.h> flag values, verified against the macOS SDK copyfile.h
// shipped with Zig 0.16 (lib/libc/include/any-darwin-any/copyfile.h).
const COPYFILE_ACL: u32 = 1 << 0;
const COPYFILE_STAT: u32 = 1 << 1;
const COPYFILE_XATTR: u32 = 1 << 2;
const COPYFILE_DATA: u32 = 1 << 3;
const COPYFILE_RECURSIVE: u32 = 1 << 15;
const COPYFILE_CHECK: u32 = 1 << 16;
const COPYFILE_EXCL: u32 = 1 << 17;
const COPYFILE_NOFOLLOW_SRC: u32 = 1 << 18;
const COPYFILE_NOFOLLOW_DST: u32 = 1 << 19;
const COPYFILE_MOVE: u32 = 1 << 20;
const COPYFILE_UNLINK: u32 = 1 << 21;
const COPYFILE_PACK: u32 = 1 << 22;
const COPYFILE_UNPACK: u32 = 1 << 23;
const COPYFILE_CLONE: u32 = 1 << 24;
const COPYFILE_CLONE_FORCE: u32 = 1 << 25;

// Linux FICLONE ioctl, _IOW(0x94, 9, int) on x86_64: clone the src fd into the
// open dst fd on reflink-capable filesystems (btrfs/xfs). This is the closest
// Linux analog of an APFS clone, and the same syscall KWsys' CloneFileContent
// uses for its own Linux path.
const FICLONE_IOCTL: c_ulong = 0x40049409;

fn shim_copyfile(from: [*:0]const u8, to: [*:0]const u8, state: ?*anyopaque, raw_flags: u32) callconv(.c) c_int {
    record("_copyfile");
    _ = state;
    if (shim_log_enabled) std.debug.print("[copyfile] {s} -> {s} flags=0x{x}\n", .{ from, to, raw_flags });
    errno.begin();

    // man copyfile(3): COPYFILE_CLONE (and CLONE_FORCE) are equivalent to
    // EXCL|STAT|XATTR|DATA|NOFOLLOW_SRC with a best-effort clone that falls
    // back to a regular copy. KWsys' CloneFileContent relies on this: it
    // passes METADATA|UNLINK|CLONE without DATA (explicit DATA disables the
    // clone path), so the call must still carry the file contents.
    var flags = raw_flags;
    const cloning = (flags & (COPYFILE_CLONE | COPYFILE_CLONE_FORCE)) != 0;
    if (cloning) flags |= (COPYFILE_EXCL | COPYFILE_STAT | COPYFILE_XATTR | COPYFILE_DATA | COPYFILE_NOFOLLOW_SRC);

    // RECURSIVE/CHECK/PACK/UNPACK are not emulated (no corpus hits); fail
    // loudly with ENOTSUP so callers can take their own fallback path.
    if ((flags & (COPYFILE_RECURSIVE | COPYFILE_CHECK | COPYFILE_PACK | COPYFILE_UNPACK)) != 0) {
        __errno_location().* = 95; // Linux ENOTSUP
        errno.note(-1);
        return -1;
    }

    if ((flags & COPYFILE_UNLINK) != 0) _ = unlink(to);
    if ((flags & COPYFILE_EXCL) != 0 and access(to, 0) == 0) { // F_OK
        __errno_location().* = 17; // EEXIST
        errno.note(-1);
        return -1;
    }

    // Linux O_NOFOLLOW (0x20000) for COPYFILE_NOFOLLOW_SRC: symlink targets
    // are not cloned/created here, so a symlink source fails with ELOOP.
    const sfd = open(from, if ((flags & COPYFILE_NOFOLLOW_SRC) != 0) 0x20000 else 0);
    if (sfd < 0) {
        errno.note(-1);
        return -1;
    }
    defer _ = close(sfd);

    if ((flags & COPYFILE_DATA) != 0) {
        const wfd = open(to, 577, @as(c_uint, 0o644)); // O_WRONLY|O_CREAT|O_TRUNC
        if (wfd < 0) {
            errno.note(-1);
            return -1;
        }
        defer _ = close(wfd);
        var cloned = false;
        if (cloning) {
            if (ioctl(wfd, FICLONE_IOCTL, @as(c_int, sfd)) == 0) {
                cloned = true;
                if (shim_log_enabled) std.debug.print("  [copyfile] ficlone ok\n", .{});
            } else if (shim_log_enabled) {
                std.debug.print("  [copyfile] ficlone failed -> byte copy fallback\n", .{});
            }
        }
        if (!cloned) {
            const chunk: usize = 1 << 16;
            const mem = malloc(chunk) orelse {
                __errno_location().* = 12; // ENOMEM
                errno.note(-1);
                return -1;
            };
            defer free(mem);
            const b: [*]u8 = @ptrCast(mem);
            while (true) {
                const n = read(sfd, b, chunk);
                if (n < 0) {
                    errno.note(-1);
                    return -1;
                }
                if (n == 0) break;
                const total: usize = @intCast(n);
                var off: usize = 0;
                while (off < total) {
                    const wrote = write(wfd, b + off, total - off);
                    if (wrote < 0) {
                        errno.note(-1);
                        return -1;
                    }
                    off += @intCast(wrote);
                }
            }
        }
        return copyfileMetaPhase(flags, sfd, wfd, cloned, from);
    }

    // Metadata-only copyfile (no DATA) still creates the destination and
    // applies the source mode, like real copyfile's STAT phase.
    if ((flags & (COPYFILE_STAT | COPYFILE_ACL | COPYFILE_XATTR)) != 0) {
        const wfd = open(to, 65, @as(c_uint, 0o666)); // O_WRONLY|O_CREAT, no truncate
        if (wfd < 0) {
            errno.note(-1);
            return -1;
        }
        defer _ = close(wfd);
        return copyfileMetaPhase(flags, sfd, wfd, false, from);
    }

    return 0;
}

fn copyfileMetaPhase(flags: u32, sfd: c_int, wfd: c_int, cloned: bool, from: [*:0]const u8) c_int {
    // ACLs and xattrs are not carried over (documented in GAP_2026-12-02);
    // real copyfile would copy them. The STAT phase maps to fstat+fchmod.
    if ((flags & COPYFILE_STAT) != 0) {
        var stbuf: [256]u8 = [_]u8{0} ** 256; // glibc struct stat (144 bytes) fits
        if (fstat(sfd, &stbuf) == 0) {
            const mode = std.mem.readInt(u32, stbuf[24..28], .little); // st_mode @24 on x86_64
            // A successful clone does not copy setuid/setgid bits (man page).
            const mask: u32 = if (cloned) 0o1777 else 0o7777;
            _ = fchmod(wfd, @intCast(mode & mask));
        }
    }
    if ((flags & COPYFILE_MOVE) != 0) _ = unlink(from);
    return 0;
}

// ---- Darwin msghdr_x (cmake's bundled libcurl) over per-message recvmsg/sendmsg ----
//
// struct msghdr_x mirrors msghdr field order on x86_64 but keeps iovlen/
// controllen int/socklen_t and appends msg_datalen. Each guest message is
// unpacked into a Linux msghdr on the stack, and the in/out fields are copied
// back afterwards.

const GuestIovec = extern struct {
    iov_base: ?*anyopaque,
    iov_len: usize,
};

const GuestMsghdrX = extern struct {
    msg_name: ?*anyopaque,
    msg_namelen: u32,
    _pad0: u32 = 0,
    msg_iov: ?[*]GuestIovec,
    msg_iovlen: c_int,
    _pad1: u32 = 0,
    msg_control: ?*anyopaque,
    msg_controllen: u32,
    msg_flags: c_int,
    msg_datalen: usize,
};

const LinuxMsghdr = extern struct {
    msg_name: ?*anyopaque,
    msg_namelen: u32,
    _pad0: u32 = 0,
    msg_iov: ?[*]GuestIovec,
    msg_iovlen: usize,
    msg_control: ?*anyopaque,
    msg_controllen: usize,
    msg_flags: c_int,
};

fn shim_recvmsg_x(sockfd: c_int, msg: ?[*]GuestMsghdrX, count: c_uint, flags: c_int) callconv(.c) isize {
    record("_recvmsg_x");
    errno.begin();
    const arr = msg orelse return 0;
    var ret: isize = 0;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const x: *GuestMsghdrX = &arr[i];
        var h = LinuxMsghdr{
            .msg_name = x.msg_name,
            .msg_namelen = x.msg_namelen,
            .msg_iov = x.msg_iov,
            .msg_iovlen = if (x.msg_iovlen > 0) @intCast(x.msg_iovlen) else 0,
            .msg_control = x.msg_control,
            .msg_controllen = x.msg_controllen,
            .msg_flags = 0,
        };
        const rc = recvmsg(sockfd, &h, flags);
        if (rc < 0) {
            if (ret > 0) return ret; // earlier messages made it out; error stays pending
            errno.note(rc);
            return rc;
        }
        x.msg_namelen = h.msg_namelen;
        x.msg_controllen = @truncate(h.msg_controllen);
        x.msg_flags = h.msg_flags;
        x.msg_datalen = @intCast(rc);
        ret += rc;
        if (rc == 0) break;
    }
    return ret;
}

fn shim_sendmsg_x(sockfd: c_int, msg: ?[*]const GuestMsghdrX, count: c_uint, flags: c_int) callconv(.c) isize {
    record("_sendmsg_x");
    errno.begin();
    const arr = msg orelse return 0;
    var ret: isize = 0;
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const x: *const GuestMsghdrX = &arr[i];
        const guest_iov = x.msg_iov orelse {
            if (shim_log_enabled) std.debug.print("[sendmsg_x] message {d} without iov\n", .{i});
            __errno_location().* = 22; // EINVAL
            errno.store = 22;
            if (ret > 0) return ret;
            return -1;
        };
        var budget: usize = if (x.msg_datalen == 0) std.math.maxInt(usize) else x.msg_datalen;
        const niov_max = if (x.msg_iovlen > 0) @as(usize, @intCast(x.msg_iovlen)) else 0;
        var iov_buf: [64]GuestIovec = undefined;
        var used: usize = 0;
        while (used < niov_max) {
            const want = guest_iov[used].iov_len;
            const take = @min(want, budget);
            iov_buf[used] = .{ .iov_base = guest_iov[used].iov_base, .iov_len = take };
            budget -= take;
            used += 1;
            if (used >= iov_buf.len or budget == 0) break;
        }
        var h = LinuxMsghdr{
            .msg_name = x.msg_name,
            .msg_namelen = x.msg_namelen,
            .msg_iov = &iov_buf,
            .msg_iovlen = used,
            .msg_control = x.msg_control,
            .msg_controllen = x.msg_controllen,
            .msg_flags = 0,
        };
        const rc = sendmsg(sockfd, &h, flags);
        if (rc < 0) {
            if (ret > 0) return ret;
            errno.note(rc);
            return rc;
        }
        ret += rc;
        if (rc == 0) break;
    }
    return ret;
}

// ---- CoreFoundation URL/UUID/Bundle and LaunchServices (cmake) ----

fn shim_CFURLCreateWithFileSystemPath(_: ?*anyopaque, path: ?*anyopaque, style: c_long, _: u8) callconv(.c) ?*anyopaque {
    record("_CFURLCreateWithFileSystemPath");
    if (style != 0) return null; // only kCFURLPOSIXPathStyle is implemented
    var buf: [4096]u8 = undefined;
    if (cf.stringGetCString(path, &buf, buf.len, 0x08000100) == 0) return null;
    return cf.urlCreateWithPath(std.mem.sliceTo(&buf, 0));
}

fn shim_CFURLGetFileSystemRepresentation(url: ?*anyopaque, _: u8, buf: ?[*]u8, maxlen: c_long) callconv(.c) u8 {
    record("_CFURLGetFileSystemRepresentation");
    return if (cf.urlGetFileSystemRepresentation(url, buf, maxlen)) 1 else 0;
}

fn shim_CFUUIDCreate(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFUUIDCreate");
    return cf.uuidCreate();
}

fn shim_CFUUIDCreateString(_: ?*anyopaque, uuid: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFUUIDCreateString");
    return cf.uuidCreateString(uuid);
}

fn shim_CFBundleCreate(_: ?*anyopaque, url: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFBundleCreate");
    return cf.bundleCreate(url);
}

fn shim_CFBundleCopyExecutableURL(bundle: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_CFBundleCopyExecutableURL");
    return cf.bundleCopyExecutableURL(bundle);
}

fn shim_LSOpenCFURLRef(url: ?*anyopaque, out_app_url: ?*?*anyopaque) callconv(.c) c_int {
    record("_LSOpenCFURLRef");
    _ = url;
    if (out_app_url) |o| o.* = null;
    return -10810; // kLSUnknownErr: no launch services behind a Linux loader
}

// Darwin's locale-aware ctype entry points used by libc++; the locale object
// is ignored and the loader's default table is used.
fn shim_tolower_l(c: c_int, _: ?*anyopaque) callconv(.c) c_int {
    record("____tolower_l");
    if (c < 0 or c >= 256) return c;
    return darwin_default_rune_locale.maplower[@intCast(c)];
}
fn shim_toupper_l(c: c_int, _: ?*anyopaque) callconv(.c) c_int {
    record("____toupper_l");
    if (c < 0 or c >= 256) return c;
    return darwin_default_rune_locale.mapupper[@intCast(c)];
}

// os_signpost/os_log are Apple tracing SPIs: no-ops here.
fn shim_os_signpost_emit_with_name_impl(
    _: ?*anyopaque,
    _: u32,
    _: u32,
    _: u32,
    _: ?[*:0]const u8,
    _: ?[*:0]const u8,
    _: ?*const anyopaque,
    _: u32,
) callconv(.c) void {
    record("__os_signpost_emit_with_name_impl");
}

extern "c" fn atoll(nptr: [*:0]const u8) c_longlong;
fn shim_atoll(nptr: [*:0]const u8) callconv(.c) c_longlong {
    record("_atoll");
    return atoll(nptr);
}

// ---- getsectdata: look a section up in the main image's own load commands ----

const MachHeader64 = extern struct {
    magic: u32,
    cputype: u32,
    cpusubtype: u32,
    filetype: u32,
    ncmds: u32,
    sizeofcmds: u32,
    flags: u32,
    reserved: u32,
};

const MachLoadCommand = extern struct {
    cmd: u32,
    cmdsize: u32,
};

const MachSegment64 = extern struct {
    cmd: u32,
    cmdsize: u32,
    segname: [16]u8,
    vmaddr: u64,
    vmsize: u64,
    fileoff: u64,
    filesize: u64,
    maxprot: i32,
    initprot: i32,
    nsects: u32,
    flags: u32,
};

const MachSection64 = extern struct {
    sectname: [16]u8,
    segname: [16]u8,
    addr: u64,
    size: u64,
    offset: u32,
    align_: u32,
    reloff: u32,
    nreloc: u32,
    flags: u32,
    reserved1: u32,
    reserved2: u32,
    reserved3: u32,
};

fn machNameEq(buf: *const [16]u8, name: [*:0]const u8) bool {
    const want = std.mem.span(name);
    if (want.len > 16) return false;
    return std.mem.eql(u8, buf[0..want.len], want) and (want.len == 16 or buf[want.len] == 0);
}

fn findSectionInHeader(hdr_addr: usize, segname: [*:0]const u8, sectname: [*:0]const u8, size: *usize) ?usize {
    size.* = 0;
    if (hdr_addr == 0) return null;
    const hdr: *const MachHeader64 = @ptrFromInt(hdr_addr);
    if (hdr.magic != 0xfeedfacf) return null;
    var p: [*]const u8 = @ptrFromInt(hdr_addr + @sizeOf(MachHeader64));
    var i: usize = 0;
    while (i < hdr.ncmds) : (i += 1) {
        const cmd: *const MachLoadCommand = @ptrCast(@alignCast(p));
        if (cmd.cmd == 0x19) { // LC_SEGMENT_64
            const seg: *const MachSegment64 = @ptrCast(@alignCast(p));
            if (machNameEq(&seg.segname, segname)) {
                var sp: [*]const u8 = @ptrFromInt(@intFromPtr(p) + @sizeOf(MachSegment64));
                var s: u32 = 0;
                while (s < seg.nsects) : (s += 1) {
                    const sect: *const MachSection64 = @ptrCast(@alignCast(sp));
                    if (machNameEq(&sect.sectname, sectname)) {
                        size.* = @intCast(sect.size);
                        return hdr_addr + @as(usize, @intCast(sect.addr - 0x100000000));
                    }
                    sp += @sizeOf(MachSection64);
                }
            }
        }
        p += cmd.cmdsize;
    }
    return null;
}

fn shim_getsectdata(segname: [*:0]const u8, sectname: [*:0]const u8, size: *usize) callconv(.c) ?*anyopaque {
    record("_getsectdata");
    const addr = findSectionInHeader(guest_mach_header, segname, sectname, size) orelse return null;
    return @ptrFromInt(addr);
}

fn shim_getsectiondata(mhp: ?*anyopaque, segname: [*:0]const u8, sectname: [*:0]const u8, size: *usize) callconv(.c) ?*anyopaque {
    record("_getsectiondata");
    const base = if (mhp) |h| @intFromPtr(h) else guest_mach_header;
    const addr = findSectionInHeader(base, segname, sectname, size) orelse return null;
    return @ptrFromInt(addr);
}

// Mach VM surface Node imports. The task port is the conventional 0x203; the
// calls that would need real Mach memory objects fail honestly (KERN_FAILURE).
pub var mach_task_self_port: u32 = 0x203;

fn shim_mach_make_memory_entry_64() callconv(.c) c_int {
    record("_mach_make_memory_entry_64");
    return 5; // KERN_FAILURE
}
fn shim_mach_vm_map() callconv(.c) c_int {
    record("_mach_vm_map");
    return 5;
}
fn shim_mach_vm_remap() callconv(.c) c_int {
    record("_mach_vm_remap");
    return 5;
}
fn shim_thread_info() callconv(.c) c_int {
    record("_thread_info");
    return 5;
}

extern "c" fn modff(x: f32, iptr: *f32) f32;
extern "c" fn modf(x: f64, iptr: *f64) f64;
extern "c" fn modfl(x: c_longdouble, iptr: *c_longdouble) c_longdouble;

fn shim_modff(x: f32, iptr: *f32) callconv(.c) f32 {
    record("_modff");
    return modff(x, iptr);
}
fn shim_modf(x: f64, iptr: *f64) callconv(.c) f64 {
    record("_modf");
    return modf(x, iptr);
}
fn shim_modfl(x: c_longdouble, iptr: *c_longdouble) callconv(.c) c_longdouble {
    record("_modfl");
    return modfl(x, iptr);
}

extern "c" fn nextafter(x: f64, y: f64) f64;
extern "c" fn nextafterf(x: f32, y: f32) f32;
extern "c" fn nextafterl(x: c_longdouble, y: c_longdouble) c_longdouble;
extern "c" fn powf(x: f32, y: f32) f32;

fn shim_nextafter(x: f64, y: f64) callconv(.c) f64 {
    record("_nextafter");
    return nextafter(x, y);
}
fn shim_nextafterf(x: f32, y: f32) callconv(.c) f32 {
    record("_nextafterf");
    return nextafterf(x, y);
}
fn shim_nextafterl(x: c_longdouble, y: c_longdouble) callconv(.c) c_longdouble {
    record("_nextafterl");
    return nextafterl(x, y);
}
fn shim_powf(x: f32, y: f32) callconv(.c) f32 {
    record("_powf");
    return powf(x, y);
}

// QoS classes are a Darwin scheduling hint; Linux has no equivalent.
fn shim_pthread_set_qos_class_self_np() callconv(.c) c_int {
    record("_pthread_set_qos_class_self_np");
    return 0;
}

// os_log/os_signpost are tracing SPIs. Hand out a non-null handle and report
// the log as disabled so callers take the fast path.
var os_log_dummy: u64 = 0;
fn shim_os_log_create() callconv(.c) ?*anyopaque {
    record("_os_log_create");
    return @ptrCast(&os_log_dummy);
}
fn shim_os_log_type_enabled() callconv(.c) u8 {
    record("_os_log_type_enabled");
    return 0;
}
fn shim_os_signpost_enabled() callconv(.c) u8 {
    record("_os_signpost_enabled");
    return 0;
}

// ---- libuv surface: termios, sched, Mach semaphores, basic mach stubs ----

extern "c" fn cfmakeraw(t: *anyopaque) void;
extern "c" fn lutimes(path: [*:0]const u8, tv: *const [2]std.c.timeval) c_int;
extern "c" fn pthread_getschedparam(th: usize, policy: *c_int, param: *anyopaque) c_int;
extern "c" fn pthread_setschedparam(th: usize, policy: c_int, param: *const anyopaque) c_int;
extern "c" fn pthread_rwlock_tryrdlock(lock: *anyopaque) c_int;
extern "c" fn pthread_rwlock_trywrlock(lock: *anyopaque) c_int;
extern "c" fn sem_init(sem: *anyopaque, pshared: c_int, value: c_uint) c_int;
extern "c" fn sem_destroy(sem: *anyopaque) c_int;
extern "c" fn sem_timedwait(sem: *anyopaque, abs_timeout: *const std.c.timespec) c_int;

fn shim_cfmakeraw(t: *anyopaque) callconv(.c) void {
    record("_cfmakeraw");
    cfmakeraw(t);
}
fn shim_lutimes(path: [*:0]const u8, tv: *const [2]std.c.timeval) callconv(.c) c_int {
    record("_lutimes");
    const rc = lutimes(path, tv);
    errno.note(rc);
    return rc;
}
fn shim_pthread_getschedparam(th: usize, policy: *c_int, param: *anyopaque) callconv(.c) c_int {
    record("_pthread_getschedparam");
    return pthread_getschedparam(th, policy, param);
}
fn shim_pthread_setschedparam(th: usize, policy: c_int, param: *const anyopaque) callconv(.c) c_int {
    record("_pthread_setschedparam");
    return pthread_setschedparam(th, policy, param);
}
fn shim_pthread_rwlock_tryrdlock(lock: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_tryrdlock");
    return pthread_rwlock_tryrdlock(lock);
}
fn shim_pthread_rwlock_trywrlock(lock: *anyopaque) callconv(.c) c_int {
    record("_pthread_rwlock_trywrlock");
    return pthread_rwlock_trywrlock(lock);
}
pub var darwin_in6addr_any: [16]u8 = [_]u8{0} ** 16;

fn shim_mach_host_self() callconv(.c) u32 {
    record("_mach_host_self");
    return 0x303;
}
fn shim_posix_spawn_file_actions_addinherit_np(_: ?*anyopaque, _: c_int) callconv(.c) c_int {
    record("_posix_spawn_file_actions_addinherit_np");
    return 0;
}
fn shim_vm_deallocate() callconv(.c) c_int {
    // vm_deallocate(task, address, size): the loader only allocates with mmap.
    record("_vm_deallocate");
    return 0; // KERN_SUCCESS
}
// Linux sysinfo (x86_64), enough for host_statistics(HOST_VM_INFO).
const LinuxSysinfo = extern struct {
    uptime: c_long,
    loads: [3]c_ulong,
    totalram: c_ulong,
    freeram: c_ulong,
    sharedram: c_ulong,
    bufferram: c_ulong,
    totalswap: c_ulong,
    freeswap: c_ulong,
    procs: c_ushort,
    pad: c_ushort,
    totalhigh: c_ulong,
    freehigh: c_ulong,
    mem_unit: c_uint,
    _f: [20 - 2 * @sizeOf(c_long) - @sizeOf(c_int)]u8,
};
extern "c" fn sysinfo(info: *LinuxSysinfo) c_int;

fn shim_host_statistics(host: u32, flavor: c_int, info: ?*anyopaque, count: ?*u32) callconv(.c) c_int {
    record("_host_statistics");
    _ = host;
    if (flavor != 2) return 4; // KERN_INVALID_ARGUMENT (HOST_VM_INFO only)
    const out = info orelse return 4;
    var si: LinuxSysinfo = undefined;
    if (sysinfo(&si) != 0) return 5;
    const unit: u64 = if (si.mem_unit == 0) 1 else @intCast(si.mem_unit);
    const psize: u64 = blk: {
        const ps = sysconf(30); // _SC_PAGESIZE
        break :blk if (ps > 0) @intCast(ps) else 4096;
    };
    const total_bytes = @as(u64, @intCast(si.totalram)) * unit;
    const free_bytes = @as(u64, @intCast(si.freeram)) * unit;
    const total_pages = total_bytes / psize;
    const free_pages = free_bytes / psize;
    // vm_statistics_data_t: 15 natural_t fields.
    const f: [*]u32 = @ptrCast(@alignCast(out));
    f[0] = @truncate(free_pages); // free_count
    f[1] = @truncate(total_pages - free_pages); // active_count (rough)
    var i: usize = 2;
    while (i < 15) : (i += 1) f[i] = 0;
    if (count) |c| c.* = 15;
    return 0; // KERN_SUCCESS
}
// task_info(TASK_BASIC_INFO) from /proc/self/statm, for process.memoryUsage().
// The Darwin SDK packs task_basic_info_64 to 4 bytes: suspend_count at 0,
// then the two 64-bit sizes at 4 and 12 (unaligned), times at 20/28, policy
// at 36; sizeof == 40 and TASK_BASIC_INFO_64_COUNT == 10.
fn readStatm() struct { size: u64, resident: u64 } {
    var buf: [128]u8 = undefined;
    const fd = open("/proc/self/statm", 0);
    if (fd < 0) return .{ .size = 0, .resident = 0 };
    const n = read(fd, &buf, buf.len - 1);
    _ = close(fd);
    if (n <= 0) return .{ .size = 0, .resident = 0 };
    var it = std.mem.tokenizeScalar(u8, buf[0..@intCast(n)], ' ');
    const size = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    const res = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    return .{ .size = size, .resident = res };
}

fn shim_task_info(task: u32, flavor: c_int, info: ?*anyopaque, count: ?*u32) callconv(.c) c_int {
    record("_task_info");
    _ = task;
    if (flavor != 5) return 4; // KERN_INVALID_ARGUMENT (TASK_BASIC_INFO_64)
    const out = info orelse return 4;
    const st = readStatm();
    if (shim_log_enabled) std.debug.print("[task_info] statm size={d} resident={d}\n", .{ st.size, st.resident });
    const ps: u64 = blk: {
        const v = sysconf(30);
        break :blk if (v > 0) @intCast(v) else 4096;
    };
    const b: [*]u8 = @ptrCast(out);
    std.mem.writeInt(i32, b[0..4], 0, .little); // suspend_count
    std.mem.writeInt(u64, b[4..12], st.size * ps, .little); // virtual_size
    std.mem.writeInt(u64, b[12..20], st.resident * ps, .little); // resident_size
    std.mem.writeInt(i32, b[20..24], 0, .little); // user_time.seconds
    std.mem.writeInt(i32, b[24..28], 0, .little); // user_time.microseconds
    std.mem.writeInt(i32, b[28..32], 0, .little); // system_time.seconds
    std.mem.writeInt(i32, b[32..36], 0, .little); // system_time.microseconds
    std.mem.writeInt(i32, b[36..40], 0, .little); // policy
    if (count) |c| c.* = 10; // TASK_BASIC_INFO_64_COUNT
    return 0; // KERN_SUCCESS
}

fn shim_sscanf_l(str: [*:0]const u8, _: ?*anyopaque, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    record("_sscanf_l");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vsscanf(str, fmt, &ap);
}

// Mach semaphores over POSIX ones. Handles are 0x1001.. and index this table.
const SemSlot = struct {
    buf: [64]u8 align(8) = undefined,
    used: bool = false,
};
var sem_slots: [64]SemSlot = [_]SemSlot{.{}} ** 64;

fn semFromHandle(h: u32) ?*anyopaque {
    if (h < 0x1001) return null;
    const i: usize = h - 0x1001;
    if (i >= sem_slots.len or !sem_slots[i].used) return null;
    return @ptrCast(&sem_slots[i].buf);
}

fn shim_semaphore_create(_: u32, out: ?*u32, _: c_int, value: c_int) callconv(.c) c_int {
    record("_semaphore_create");
    const o = out orelse return 5;
    for (&sem_slots, 0..) |*slot, i| {
        if (slot.used) continue;
        if (sem_init(@ptrCast(&slot.buf), 0, @intCast(value)) != 0) return 5;
        slot.used = true;
        o.* = @intCast(0x1001 + i);
        return 0;
    }
    return 5; // KERN_FAILURE
}

fn shim_semaphore_destroy(_: u32, h: u32) callconv(.c) c_int {
    record("_semaphore_destroy");
    const i: usize = if (h >= 0x1001 and h - 0x1001 < sem_slots.len) h - 0x1001 else return 5;
    if (!sem_slots[i].used) return 5;
    _ = sem_destroy(@ptrCast(&sem_slots[i].buf));
    sem_slots[i].used = false;
    return 0;
}

fn shim_semaphore_signal(h: u32) callconv(.c) c_int {
    record("_semaphore_signal");
    const s = semFromHandle(h) orelse return 5;
    if (sem_post(s) != 0) return 5;
    return 0;
}

fn shim_semaphore_wait(h: u32) callconv(.c) c_int {
    record("_semaphore_wait");
    const s = semFromHandle(h) orelse return 5;
    while (sem_wait(s) != 0) {
        if (__errno_location().* != 4) return 5; // EINTR
    }
    return 0;
}

const MachTimespec = extern struct { sec: u32, nsec: u32 };

fn shim_semaphore_timedwait(h: u32, deadline: MachTimespec) callconv(.c) c_int {
    record("_semaphore_timedwait");
    const s = semFromHandle(h) orelse return 5;
    var ts = std.c.timespec{ .sec = @intCast(deadline.sec), .nsec = @intCast(deadline.nsec) };
    if (sem_timedwait(s, &ts) == 0) return 0;
    const e = __errno_location().*;
    if (e == 110) return 49; // ETIMEDOUT -> KERN_OPERATION_TIMED_OUT
    if (e == 4) return 0; // EINTR
    return 5;
}

// scandir that fills Darwin dirents (glibc's owns a different layout).
fn shim_scandir(
    dir: [*:0]const u8,
    namelist: *?[*]?*fs_shim.DarwinDirent64,
    filter: ?*const fn (*const fs_shim.DarwinDirent64) callconv(.c) c_int,
    compar: ?*const fn (*const ?*fs_shim.DarwinDirent64, *const ?*fs_shim.DarwinDirent64) callconv(.c) c_int,
) callconv(.c) c_int {
    record("_scandir");
    const d = fs_shim.shim_opendir(rewriteBrewPath(dir)) orelse {
        errno.note(-1);
        return -1;
    };
    defer _ = fs_shim.shim_closedir(d);

    var items: std.ArrayList(*fs_shim.DarwinDirent64) = .empty;
    defer items.deinit(std.heap.c_allocator);
    while (fs_shim.shim_readdir(d)) |e| {
        if (filter) |f| {
            if (f(e) == 0) continue;
        }
        const copy = std.heap.c_allocator.create(fs_shim.DarwinDirent64) catch {
            errno.note(-1);
            return -1;
        };
        copy.* = e.*;
        items.append(std.heap.c_allocator, copy) catch {
            errno.note(-1);
            return -1;
        };
    }
    if (compar) |cmp| {
        const Ctx = struct {
            cmp: *const fn (*const ?*fs_shim.DarwinDirent64, *const ?*fs_shim.DarwinDirent64) callconv(.c) c_int,
            fn lt(self: @This(), a: *fs_shim.DarwinDirent64, b: *fs_shim.DarwinDirent64) bool {
                const pa: ?*fs_shim.DarwinDirent64 = a;
                const pb: ?*fs_shim.DarwinDirent64 = b;
                return self.cmp(&pa, &pb) < 0;
            }
        };
        std.mem.sort(*fs_shim.DarwinDirent64, items.items, Ctx{ .cmp = cmp }, Ctx.lt);
    }
    const out = std.heap.c_allocator.alloc(?*fs_shim.DarwinDirent64, items.items.len) catch {
        errno.note(-1);
        return -1;
    };
    for (items.items, 0..) |p, i| out[i] = p;
    namelist.* = @ptrCast(out.ptr);
    return @intCast(items.items.len);
}

// float libm entry points ICU and V8 use
extern "c" fn expf(x: f32) f32;
extern "c" fn exp2f(x: f32) f32;
extern "c" fn logf(x: f32) f32;
extern "c" fn log2f(x: f32) f32;
extern "c" fn log10f(x: f32) f32;
extern "c" fn log1pf(x: f32) f32;
extern "c" fn expm1f(x: f32) f32;
extern "c" fn sinf(x: f32) f32;
extern "c" fn cosf(x: f32) f32;
extern "c" fn tanf(x: f32) f32;
extern "c" fn asinf(x: f32) f32;
extern "c" fn acosf(x: f32) f32;
extern "c" fn atanf(x: f32) f32;
extern "c" fn atan2f(y: f32, x: f32) f32;
extern "c" fn sinhf(x: f32) f32;
extern "c" fn coshf(x: f32) f32;
extern "c" fn tanhf(x: f32) f32;
extern "c" fn cbrtf(x: f32) f32;
extern "c" fn hypotf(x: f32, y: f32) f32;
extern "c" fn sqrtf(x: f32) f32;
extern "c" fn ceilf(x: f32) f32;
extern "c" fn floorf(x: f32) f32;
extern "c" fn fabsf(x: f32) f32;
extern "c" fn fmodf(x: f32, y: f32) f32;
extern "c" fn ldexpf(x: f32, e: c_int) f32;
extern "c" fn frexpf(x: f32, e: *c_int) f32;
extern "c" fn rintf(x: f32) f32;
extern "c" fn roundf(x: f32) f32;
extern "c" fn truncf(x: f32) f32;
extern "c" var timezone: c_long;
extern "c" var tzname: [2]?[*:0]u8;

fn shim_expf(x: f32) callconv(.c) f32 {
    record("_expf");
    return expf(x);
}
fn shim_exp2f(x: f32) callconv(.c) f32 {
    record("_exp2f");
    return exp2f(x);
}
fn shim_logf(x: f32) callconv(.c) f32 {
    record("_logf");
    return logf(x);
}
fn shim_log2f(x: f32) callconv(.c) f32 {
    record("_log2f");
    return log2f(x);
}
fn shim_log10f(x: f32) callconv(.c) f32 {
    record("_log10f");
    return log10f(x);
}
fn shim_log1pf(x: f32) callconv(.c) f32 {
    record("_log1pf");
    return log1pf(x);
}
fn shim_expm1f(x: f32) callconv(.c) f32 {
    record("_expm1f");
    return expm1f(x);
}
fn shim_sinf(x: f32) callconv(.c) f32 {
    record("_sinf");
    return sinf(x);
}
fn shim_cosf(x: f32) callconv(.c) f32 {
    record("_cosf");
    return cosf(x);
}
fn shim_tanf(x: f32) callconv(.c) f32 {
    record("_tanf");
    return tanf(x);
}
fn shim_asinf(x: f32) callconv(.c) f32 {
    record("_asinf");
    return asinf(x);
}
fn shim_acosf(x: f32) callconv(.c) f32 {
    record("_acosf");
    return acosf(x);
}
fn shim_atanf(x: f32) callconv(.c) f32 {
    record("_atanf");
    return atanf(x);
}
fn shim_atan2f(y: f32, x: f32) callconv(.c) f32 {
    record("_atan2f");
    return atan2f(y, x);
}
fn shim_sinhf(x: f32) callconv(.c) f32 {
    record("_sinhf");
    return sinhf(x);
}
fn shim_coshf(x: f32) callconv(.c) f32 {
    record("_coshf");
    return coshf(x);
}
fn shim_tanhf(x: f32) callconv(.c) f32 {
    record("_tanhf");
    return tanhf(x);
}
fn shim_cbrtf(x: f32) callconv(.c) f32 {
    record("_cbrtf");
    return cbrtf(x);
}
fn shim_hypotf(x: f32, y: f32) callconv(.c) f32 {
    record("_hypotf");
    return hypotf(x, y);
}
fn shim_sqrtf(x: f32) callconv(.c) f32 {
    record("_sqrtf");
    return sqrtf(x);
}
fn shim_ceilf(x: f32) callconv(.c) f32 {
    record("_ceilf");
    return ceilf(x);
}
fn shim_floorf(x: f32) callconv(.c) f32 {
    record("_floorf");
    return floorf(x);
}
fn shim_fabsf(x: f32) callconv(.c) f32 {
    record("_fabsf");
    return fabsf(x);
}
fn shim_fmodf(x: f32, y: f32) callconv(.c) f32 {
    record("_fmodf");
    return fmodf(x, y);
}
fn shim_ldexpf(x: f32, e: c_int) callconv(.c) f32 {
    record("_ldexpf");
    return ldexpf(x, e);
}
fn shim_frexpf(x: f32, e: *c_int) callconv(.c) f32 {
    record("_frexpf");
    return frexpf(x, e);
}
fn shim_rintf(x: f32) callconv(.c) f32 {
    record("_rintf");
    return rintf(x);
}
fn shim_roundf(x: f32) callconv(.c) f32 {
    record("_roundf");
    return roundf(x);
}
fn shim_truncf(x: f32) callconv(.c) f32 {
    record("_truncf");
    return truncf(x);
}
fn shim_realpath(path: [*:0]const u8, resolved: ?[*]u8) callconv(.c) ?[*]u8 {
    record("_realpath");
    const rc = realpath(rewriteBrewPath(path), resolved);
    if (rc == null) errno.note(-1);
    return rc;
}

fn shim_divti3(a: i128, b: i128) callconv(.c) i128 {
    record("___divti3");
    if (b == 0) return 0;
    return @divTrunc(a, b);
}

fn shim_asprintf_l(strp: *?[*:0]u8, _: ?*anyopaque, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    record("_asprintf_l");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    const rc = vasprintf(strp, fmt, &ap);
    errno.note(rc);
    return rc;
}

// Darwin's _l ctype/string variants: the locale argument is ignored and the
// loader's default C locale is used.
fn shim_btowc_l(c: c_int, _: ?*anyopaque) callconv(.c) u32 {
    record("_btowc_l");
    return btowc(c);
}
fn shim_wctob_l(wc: u32, _: ?*anyopaque) callconv(.c) c_int {
    record("_wctob_l");
    return wctob(wc);
}
fn shim_mbrtowc_l(pwc: ?*u32, s: ?[*]const u8, n: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_mbrtowc_l");
    return mbrtowc(pwc, s, n, ps);
}
fn shim_wcrtomb_l(s: ?[*]u8, wc: u32, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_wcrtomb_l");
    return wcrtomb(s, wc, ps);
}
fn shim_mbrlen_l(s: ?[*]const u8, n: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_mbrlen_l");
    return mbrlen(s, n, ps);
}
fn shim_strcoll_l(a: [*:0]const u8, b: [*:0]const u8, _: ?*anyopaque) callconv(.c) c_int {
    record("_strcoll_l");
    return strcoll(a, b);
}
fn shim_strxfrm_l(dst: [*]u8, src: [*:0]const u8, n: usize, _: ?*anyopaque) callconv(.c) usize {
    record("_strxfrm_l");
    return strxfrm(dst, src, n);
}
fn shim_strftime_l(s: [*]u8, max: usize, fmt: [*:0]const u8, tm: *const anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_strftime_l");
    return strftime(s, max, fmt, tm);
}

extern "c" fn catopen(name: [*:0]const u8, flag: c_int) ?*anyopaque;
extern "c" fn catgets(catd: ?*anyopaque, set: c_int, msg: c_int, s: [*:0]const u8) [*:0]const u8;
extern "c" fn catclose(catd: ?*anyopaque) c_int;

fn shim_catopen(name: [*:0]const u8, flag: c_int) callconv(.c) ?*anyopaque {
    record("_catopen");
    return catopen(name, flag);
}
fn shim_catgets(catd: ?*anyopaque, set: c_int, msg: c_int, s: [*:0]const u8) callconv(.c) [*:0]const u8 {
    record("_catgets");
    return catgets(catd, set, msg, s);
}
fn shim_catclose(catd: ?*anyopaque) callconv(.c) c_int {
    record("_catclose");
    return catclose(catd);
}

extern "c" fn fputwc(wc: c_int, stream: ?*anyopaque) u32;
extern "c" fn fgetwc(stream: ?*anyopaque) u32;
extern "c" fn ungetwc(wc: u32, stream: ?*anyopaque) u32;
extern "c" fn fputws(ws: [*:0]const c_int, stream: ?*anyopaque) c_int;
extern "c" fn fgetws(ws: [*]c_int, n: c_int, stream: ?*anyopaque) ?[*]c_int;

fn shim_fputwc(wc: c_int, stream: *anyopaque) callconv(.c) u32 {
    record("_fputwc");
    const rc = fputwc(wc, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_fgetwc(stream: *anyopaque) callconv(.c) u32 {
    record("_fgetwc");
    const rc = fgetwc(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_ungetwc(wc: u32, stream: *anyopaque) callconv(.c) u32 {
    record("_ungetwc");
    const rc = ungetwc(wc, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_fputws(ws: [*:0]const c_int, stream: *anyopaque) callconv(.c) c_int {
    record("_fputws");
    const rc = fputws(ws, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_fgetws(ws: [*]c_int, n: c_int, stream: *anyopaque) callconv(.c) ?[*]c_int {
    record("_fgetws");
    const rc = fgetws(ws, n, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}

extern "c" fn getwc(stream: ?*anyopaque) u32;
extern "c" fn putwc(wc: c_int, stream: ?*anyopaque) u32;
extern "c" fn getwchar() u32;
extern "c" fn putwchar(wc: c_int) u32;

fn shim_getwc(stream: *anyopaque) callconv(.c) u32 {
    record("_getwc");
    const rc = getwc(unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_putwc(wc: c_int, stream: *anyopaque) callconv(.c) u32 {
    record("_putwc");
    const rc = putwc(wc, unwrapFile(stream));
    syncMaybeDarwin(stream);
    return rc;
}
fn shim_getwchar() callconv(.c) u32 {
    record("_getwchar");
    return getwchar();
}
fn shim_putwchar(wc: c_int) callconv(.c) u32 {
    record("_putwchar");
    return putwchar(wc);
}

// _l numeric and locale entry points: the locale argument is ignored.
fn shim_localeconv_l(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_localeconv_l");
    return localeconv();
}
fn shim_strtof_l(s: [*:0]const u8, e: ?*[*:0]u8, _: ?*anyopaque) callconv(.c) f32 {
    record("_strtof_l");
    return strtof(s, e);
}
fn shim_strtol_l(s: [*:0]const u8, e: ?*[*:0]u8, b: c_int, _: ?*anyopaque) callconv(.c) c_long {
    record("_strtol_l");
    return strtol(s, e, b);
}
fn shim_strtoul_l(s: [*:0]const u8, e: ?*[*:0]u8, b: c_int, _: ?*anyopaque) callconv(.c) c_ulong {
    record("_strtoul_l");
    return strtoul(s, e, b);
}
fn shim_strtoll_l(s: [*:0]const u8, e: ?*[*:0]u8, b: c_int, _: ?*anyopaque) callconv(.c) c_longlong {
    record("_strtoll_l");
    return strtoll(s, e, b);
}
fn shim_strtoull_l(s: [*:0]const u8, e: ?*?[*:0]u8, b: c_int, _: ?*anyopaque) callconv(.c) c_ulonglong {
    record("_strtoull_l");
    return strtoull(s, e, b);
}
fn shim_snprintf_l(str: [*]u8, size: usize, _: ?*anyopaque, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    record("_snprintf_l");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vsnprintf(str, size, fmt, &ap);
}

extern "c" fn mbsnrtowcs(dst: ?[*]u32, src: ?*?[*]const u8, nmc: usize, len: usize, ps: ?*anyopaque) usize;
extern "c" fn wcsnrtombs(dst: ?[*]u8, src: ?*?[*]const u32, nwc: usize, len: usize, ps: ?*anyopaque) usize;

fn shim_mbsnrtowcs_l(dst: ?[*]u32, src: ?*?[*]const u8, nmc: usize, len: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_mbsnrtowcs_l");
    return mbsnrtowcs(dst, src, nmc, len, ps);
}
fn shim_wcsnrtombs_l(dst: ?[*]u8, src: ?*?[*]const u32, nwc: usize, len: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_wcsnrtombs_l");
    return wcsnrtombs(dst, src, nwc, len, ps);
}

fn shim_mbsrtowcs_l(dst: ?[*]u32, src: *?[*]const u8, len: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_mbsrtowcs_l");
    return mbsrtowcs(dst, src, len, ps);
}
fn shim_wcsrtombs_l(dst: ?[*]u8, src: *?[*:0]const c_int, len: usize, ps: ?*anyopaque, _: ?*anyopaque) callconv(.c) usize {
    record("_wcsrtombs_l");
    return wcsrtombs(dst, src, len, ps);
}

fn shim_mbtowc_l(pwc: ?*c_int, str: ?[*]const u8, n: usize, _: ?*anyopaque) callconv(.c) c_int {
    record("_mbtowc_l");
    return mbtowc(pwc, str, n);
}
fn shim_wctomb_l(str: ?[*]u8, wc: c_int, _: ?*anyopaque) callconv(.c) c_int {
    record("_wctomb_l");
    return wctomb(str, wc);
}

extern "c" fn vswprintf(str: [*]c_int, size: usize, fmt: [*:0]const c_int, ap: *std.builtin.VaList) c_int;

fn shim_swprintf(str: [*]c_int, size: usize, fmt: [*:0]const c_int, ...) callconv(.c) c_int {
    record("_swprintf");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vswprintf(str, size, fmt, &ap);
}

fn shim_wcscoll_l(a: [*:0]const u32, b: [*:0]const u32, _: ?*anyopaque) callconv(.c) c_int {
    record("_wcscoll_l");
    return wcscoll(a, b);
}
fn shim_wcsxfrm_l(dst: [*]c_int, src: [*:0]const c_int, n: usize, _: ?*anyopaque) callconv(.c) usize {
    record("_wcsxfrm_l");
    return wcsxfrm(dst, src, n);
}

// wide numeric conversions used by libc++'s locale facets
extern "c" fn wcstod(str: [*:0]const c_int, endptr: ?*?[*]c_int) f64;
extern "c" fn wcstof(str: [*:0]const c_int, endptr: ?*?[*]c_int) f32;
extern "c" fn wcstold(str: [*:0]const c_int, endptr: ?*?[*]c_int) c_longdouble;
extern "c" fn wcstoll(str: [*:0]const c_int, endptr: ?*?[*]c_int, base: c_int) c_longlong;
extern "c" fn wcstoul(str: [*:0]const c_int, endptr: ?*?[*]c_int, base: c_int) c_ulong;
extern "c" fn wcstoull(str: [*:0]const c_int, endptr: ?*?[*]c_int, base: c_int) c_ulonglong;

fn shim_wcstod(str: [*:0]const c_int, e: ?*?[*]c_int) callconv(.c) f64 {
    record("_wcstod");
    return wcstod(str, e);
}
fn shim_wcstof(str: [*:0]const c_int, e: ?*?[*]c_int) callconv(.c) f32 {
    record("_wcstof");
    return wcstof(str, e);
}
fn shim_wcstold(str: [*:0]const c_int, e: ?*?[*]c_int) callconv(.c) c_longdouble {
    record("_wcstold");
    return wcstold(str, e);
}
fn shim_wcstoll(str: [*:0]const c_int, e: ?*?[*]c_int, b: c_int) callconv(.c) c_longlong {
    record("_wcstoll");
    return wcstoll(str, e, b);
}
fn shim_wcstoul(str: [*:0]const c_int, e: ?*?[*]c_int, b: c_int) callconv(.c) c_ulong {
    record("_wcstoul");
    return wcstoul(str, e, b);
}
fn shim_wcstoull(str: [*:0]const c_int, e: ?*?[*]c_int, b: c_int) callconv(.c) c_ulonglong {
    record("_wcstoull");
    return wcstoull(str, e, b);
}

// Darwin's ulock is a futex: FUTEX_WAIT/FUTEX_WAKE map directly.
fn shim_ulock_wait(op: u32, addr: ?*anyopaque, value: u64, timeout_us: u32) callconv(.c) c_int {
    record("___ulock_wait");
    _ = op;
    const p = addr orelse return 22;
    var ts = std.c.timespec{ .sec = @intCast(timeout_us / 1_000_000), .nsec = @intCast((timeout_us % 1_000_000) * 1000) };
    const ts_ptr: usize = if (timeout_us == 0) 0 else @intFromPtr(&ts);
    const r = std.os.linux.syscall6(std.os.linux.SYS.futex, @intFromPtr(p), 0, @intCast(value), ts_ptr, 0, 0);
    const sr: isize = @bitCast(@as(usize, r));
    if (sr == 0) return 0;
    return @intCast(-sr);
}

// host_processor_info(PROCESSOR_INFO_ARRAY): ncpu * 4 load counters
// (user, system, idle, nice). The array is malloc'd; vm_deallocate is a stub.
fn shim_host_processor_info(
    host: u32,
    flavor: u32,
    out_count: ?*u32,
    out_info: ?*?[*]u32,
    out_info_cnt: ?*u32,
) callconv(.c) c_int {
    record("_host_processor_info");
    _ = host;
    if (flavor != 2) return 4; // KERN_INVALID_ARGUMENT
    const cpus = sysconf(84); // _SC_NPROCESSORS_ONLN
    const ncpu: u32 = if (cpus > 0) @intCast(cpus) else 1;
    const n = ncpu * 4;
    const mem = malloc(@as(usize, n) * @sizeOf(u32)) orelse return 3; // KERN_NO_SPACE
    const arr: [*]u32 = @ptrCast(@alignCast(mem));
    for (0..ncpu) |i| {
        arr[i * 4 + 0] = 0; // CPU_STATE_USER
        arr[i * 4 + 1] = 0; // CPU_STATE_SYSTEM
        arr[i * 4 + 2] = 0; // CPU_STATE_IDLE
        arr[i * 4 + 3] = 0; // CPU_STATE_NICE
    }
    if (out_count) |c| c.* = ncpu;
    if (out_info) |p| p.* = arr;
    if (out_info_cnt) |c| c.* = n;
    return 0; // KERN_SUCCESS
}

fn shim_chkstk_darwin() callconv(.naked) void {
    // On Linux userland with 8MB stack, return preserving rax/all registers
    asm volatile ("retq");
}

fn shim_strcpy_chk(dst: [*]u8, src: [*:0]const u8, dstlen: usize) callconv(.c) [*]u8 {
    record("___strcpy_chk");
    const len = strlen(src);
    if (len >= dstlen) abort();
    return strcpy(dst, src);
}

pub fn shim_sprintf_chk(str: [*]u8, flag: c_int, dstlen: usize, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    _ = flag;
    record("___sprintf_chk");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    if (dstlen != std.math.maxInt(usize)) {
        const res = vsnprintf(str, dstlen, fmt, &ap);
        if (res >= 0 and @as(usize, @intCast(res)) >= dstlen) abort();
        return res;
    }
    return vsprintf(str, fmt, &ap);
}

pub fn shim_snprintf_chk(str: [*]u8, maxlen: usize, flag: c_int, dstlen: usize, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    _ = flag;
    record("___snprintf_chk");
    if (maxlen > dstlen) abort();
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vsnprintf(str, maxlen, fmt, &ap);
}

pub fn translateDarwinOpenFlags(darwin_flags: c_int) c_int {
    const f: u32 = @bitCast(darwin_flags);
    var out: u32 = f & 0x0003; // O_RDONLY / O_WRONLY / O_RDWR
    if ((f & 0x0004) != 0) out |= 0x0800; // O_NONBLOCK
    if ((f & 0x0008) != 0) out |= 0x0400; // O_APPEND
    if ((f & 0x0040) != 0) out |= 0x2000; // O_ASYNC
    if ((f & 0x0080) != 0) out |= 0x101000; // O_SYNC
    if ((f & 0x0100) != 0) out |= 0x20000; // O_NOFOLLOW
    if ((f & 0x0200) != 0) out |= 0x0040; // O_CREAT
    if ((f & 0x0400) != 0) out |= 0x0200; // O_TRUNC
    if ((f & 0x0800) != 0) out |= 0x0080; // O_EXCL
    if ((f & 0x20000) != 0) out |= 0x0100; // O_NOCTTY
    if ((f & 0x100000) != 0) out |= 0x10000; // O_DIRECTORY
    if ((f & 0x1000000) != 0) out |= 0x80000; // O_CLOEXEC
    return @bitCast(out);
}

pub var brew_prefix: ?[]const u8 = null;

const DirEnt = extern struct {
    d_ino: u64,
    d_off: i64,
    d_reclen: u16,
    d_type: u8,
    d_name: [256]u8,
};
extern "c" fn opendir(path: [*:0]const u8) ?*anyopaque;
extern "c" fn readdir(dirp: *anyopaque) ?*const DirEnt;
extern "c" fn closedir(dirp: *anyopaque) c_int;

const OptEntry = struct { formula: []const u8, version: []const u8 };
var opt_entries: [32]OptEntry = undefined;
var opt_n: usize = 0;

fn nameFromEnt(e: *const DirEnt) []const u8 {
    const raw = &e.d_name;
    var n: usize = 0;
    while (n < raw.len and raw[n] != 0) : (n += 1) {}
    return raw[0..n];
}

fn indexBottleDirs(root: []const u8) void {
    opt_n = 0;
    var root_buf: [1024]u8 = undefined;
    if (root.len + 1 >= root_buf.len) return;
    @memcpy(root_buf[0..root.len], root);
    root_buf[root.len] = 0;
    const dr = opendir(@ptrCast(&root_buf)) orelse return;
    defer _ = closedir(dr);
    while (readdir(dr)) |ent| {
        const name = nameFromEnt(ent);
        if (name.len == 0 or name[0] == '.' or std.mem.eql(u8, name, "lib")) continue;
        var path_buf: [1024]u8 = undefined;
        const path = std.fmt.bufPrintZ(&path_buf, "{s}/{s}", .{ root, name }) catch continue;
        const sub = opendir(path.ptr) orelse continue;
        defer _ = closedir(sub);
        while (readdir(sub)) |se| {
            const vname = nameFromEnt(se);
            if (vname.len == 0 or vname[0] < '0' or vname[0] > '9') continue;
            const fcopy = std.heap.c_allocator.dupe(u8, name) catch break;
            const vcopy = std.heap.c_allocator.dupe(u8, vname) catch break;
            if (opt_n < opt_entries.len) {
                opt_entries[opt_n] = .{ .formula = fcopy, .version = vcopy };
                opt_n += 1;
            }
            break;
        }
    }
}

pub fn initStdStreams() void {
    libcxx.initStdStreams();
}

pub fn setBrewPrefix(root: []const u8) void {
    const copy = std.heap.c_allocator.dupe(u8, root) catch return;
    brew_prefix = copy;
    indexBottleDirs(root);
}

threadlocal var brew_path_buf: [1024]u8 = undefined;

/// Bottles bake `/usr/local/Cellar/<formula>/<version>/...` into binaries and
/// helper scripts; redirect those paths into the extracted corpus root.
fn rewriteBrewPath(pathz: [*:0]const u8) [*:0]const u8 {
    const p = std.mem.span(pathz);
    // Darwin/Homebrew OpenSSL trust store -> the host Linux CA bundle. The
    // bottle's OPENSSLDIR (/usr/local/etc/openssl@3) is not installed here;
    // SecTrust already uses the host store, so the OpenSSL path must match it.
    if (std.mem.endsWith(u8, p, "/etc/openssl@3/cert.pem") or std.mem.eql(u8, p, "/etc/ssl/cert.pem")) {
        const host_ca = "/etc/ssl/certs/ca-certificates.crt";
        if (access(pathz, 0) != 0 and access(host_ca, 0) == 0) return host_ca;
    }
    const root = brew_prefix orelse return pathz;
    if (std.mem.startsWith(u8, p, "/usr/local/etc/")) {
        const rest = p["/usr/local/etc/".len..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
        const formula = rest[0..slash];
        for (opt_entries[0..opt_n]) |e| {
            if (!std.mem.eql(u8, e.formula, formula)) continue;
            const mid = "/.bottle/etc/";
            const total = root.len + 1 + e.formula.len + 1 + e.version.len + mid.len + rest.len;
            if (total >= brew_path_buf.len) return pathz;
            var off: usize = 0;
            @memcpy(brew_path_buf[off .. off + root.len], root);
            off += root.len;
            brew_path_buf[off] = '/';
            off += 1;
            @memcpy(brew_path_buf[off .. off + e.formula.len], e.formula);
            off += e.formula.len;
            brew_path_buf[off] = '/';
            off += 1;
            @memcpy(brew_path_buf[off .. off + e.version.len], e.version);
            off += e.version.len;
            @memcpy(brew_path_buf[off .. off + mid.len], mid);
            off += mid.len;
            @memcpy(brew_path_buf[off .. off + rest.len], rest);
            off += rest.len;
            brew_path_buf[off] = 0;
            if (access(@ptrCast(&brew_path_buf), 0) == 0) return @ptrCast(&brew_path_buf);
        }
        return pathz;
    }
    if (std.mem.startsWith(u8, p, "/usr/local/opt/")) {
        const rest = p["/usr/local/opt/".len..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
        const formula = rest[0..slash];
        const tail = rest[slash..];
        for (opt_entries[0..opt_n]) |e| {
            if (!std.mem.eql(u8, e.formula, formula)) continue;
            const total = root.len + 1 + e.formula.len + 1 + e.version.len + tail.len;
            if (total >= brew_path_buf.len) return pathz;
            var off: usize = 0;
            @memcpy(brew_path_buf[off .. off + root.len], root);
            off += root.len;
            brew_path_buf[off] = '/';
            off += 1;
            @memcpy(brew_path_buf[off .. off + e.formula.len], e.formula);
            off += e.formula.len;
            brew_path_buf[off] = '/';
            off += 1;
            @memcpy(brew_path_buf[off .. off + e.version.len], e.version);
            off += e.version.len;
            @memcpy(brew_path_buf[off .. off + tail.len], tail);
            off += tail.len;
            brew_path_buf[off] = 0;
            return @ptrCast(&brew_path_buf);
        }
        return pathz;
    }
    // Ruby's realpath_rec walks one component at a time, so the prefix
    // directories themselves must stat as real directories. Synthesize them
    // over the corpus root; deeper paths are rewritten by the rules above.
    if (std.mem.eql(u8, p, "/usr/local") or std.mem.eql(u8, p, "/usr/local/Cellar") or std.mem.eql(u8, p, "/usr/local/opt")) {
        const suffix: []const u8 = if (std.mem.eql(u8, p, "/usr/local/opt")) "/opt" else "";
        const total = root.len + suffix.len;
        if (total < brew_path_buf.len) {
            @memcpy(brew_path_buf[0..root.len], root);
            @memcpy(brew_path_buf[root.len..total], suffix);
            brew_path_buf[total] = 0;
            return @ptrCast(&brew_path_buf);
        }
        return pathz;
    }

    const marker = "/usr/local/Cellar/";
    if (!std.mem.startsWith(u8, p, marker)) return pathz;
    const rest = p[marker.len..];
    const total = root.len + 1 + rest.len;
    if (total >= brew_path_buf.len) return pathz;
    @memcpy(brew_path_buf[0..root.len], root);
    brew_path_buf[root.len] = '/';
    @memcpy(brew_path_buf[root.len + 1 .. total], rest);
    brew_path_buf[total] = 0;
    return @ptrCast(&brew_path_buf);
}

fn rewriteBrewInline(text: *const [1024]u8) ?[*:0]const u8 {
    const root = brew_prefix orelse return null;
    const span = std.mem.sliceTo(text, 0);
    const marker = "/usr/local/Cellar/";
    const idx = std.mem.indexOf(u8, span, marker) orelse return null;
    const prefix_len = idx + marker.len;
    const total = idx + root.len + 1 + (span.len - prefix_len);
    if (total >= brew_path_buf.len) return null;
    @memcpy(brew_path_buf[0..idx], span[0..idx]);
    @memcpy(brew_path_buf[idx .. idx + root.len], root);
    brew_path_buf[idx + root.len] = '/';
    @memcpy(brew_path_buf[idx + root.len + 1 .. total], span[prefix_len..]);
    brew_path_buf[total] = 0;
    return @ptrCast(&brew_path_buf);
}

fn shim_stat_brew(path: [*:0]const u8, buf: *anyopaque) callconv(.c) c_int {
    record("_stat");
    return fs_shim.shim_stat(rewriteBrewPath(path), @ptrCast(@alignCast(buf)));
}

fn shim_lstat_brew(path: [*:0]const u8, buf: *anyopaque) callconv(.c) c_int {
    record("_lstat");
    return fs_shim.shim_lstat(rewriteBrewPath(path), @ptrCast(@alignCast(buf)));
}

fn shim_opendir_brew(path: [*:0]const u8) callconv(.c) ?*anyopaque {
    record("_opendir");
    return fs_shim.shim_opendir(rewriteBrewPath(path));
}

fn shim_access_brew(path: [*:0]const u8, mode: c_int) callconv(.c) c_int {
    record("_access");
    return access(rewriteBrewPath(path), mode);
}

fn shim_open(path: [*:0]const u8, darwin_oflag: c_int, ...) callconv(.c) c_int {
    record("_open");
    const lx_path = rewriteBrewPath(path);
    const linux_flags = translateDarwinOpenFlags(darwin_oflag);
    if ((@as(u32, @bitCast(darwin_oflag)) & 0x0200) != 0) {
        var ap = @cVaStart();
        defer @cVaEnd(&ap);
        const mode = @cVaArg(&ap, c_uint);
        const rc = open(lx_path, linux_flags, mode);
        errno.note(rc);
        return rc;
    }
    const rc = open(lx_path, linux_flags, @as(c_uint, 0));
    errno.note(rc);
    return rc;
}

pub fn translateDarwinLocaleCategory(darwin_cat: c_int) c_int {
    return switch (darwin_cat) {
        0 => 6, // LC_ALL
        1 => 3, // LC_COLLATE
        2 => 0, // LC_CTYPE
        3 => 4, // LC_MONETARY
        4 => 1, // LC_NUMERIC
        5 => 2, // LC_TIME
        6 => 5, // LC_MESSAGES
        else => darwin_cat,
    };
}

fn shim_setlocale(darwin_cat: c_int, locale: ?[*:0]const u8) callconv(.c) ?[*:0]u8 {
    record("_setlocale");
    return setlocale(translateDarwinLocaleCategory(darwin_cat), locale);
}

pub const DarwinPasswd = extern struct {
    pw_name: ?[*:0]u8,
    pw_passwd: ?[*:0]u8,
    pw_uid: u32,
    pw_gid: u32,
    pw_change: i64,
    pw_class: ?[*:0]const u8,
    pw_gecos: ?[*:0]u8,
    pw_dir: ?[*:0]u8,
    pw_shell: ?[*:0]u8,
    pw_expire: i64,
};

comptime {
    std.debug.assert(@sizeOf(DarwinPasswd) == 72);
}

threadlocal var tls_darwin_passwd: DarwinPasswd = undefined;

pub fn shim_getpwuid(uid: u32) callconv(.c) ?*DarwinPasswd {
    record("_getpwuid");
    const lx = c_pwd.getpwuid(uid) orelse return null;
    tls_darwin_passwd = .{
        .pw_name = lx.*.pw_name,
        .pw_passwd = lx.*.pw_passwd,
        .pw_uid = lx.*.pw_uid,
        .pw_gid = lx.*.pw_gid,
        .pw_change = 0,
        .pw_class = "",
        .pw_gecos = lx.*.pw_gecos,
        .pw_dir = lx.*.pw_dir,
        .pw_shell = lx.*.pw_shell,
        .pw_expire = 0,
    };
    return &tls_darwin_passwd;
}

fn shim_nl_langinfo(item: c_int) callconv(.c) [*:0]u8 {
    record("_nl_langinfo");
    // Darwin and glibc use different numeric indices for the same names.
    // Darwin: CODESET 0, D_T_FMT 1, ... DAY_1..7 7..13, ABDAY_1..7 14..20,
    // MON_1..12 21..32, ABMON_1..12 33..44, ERA 45.., RADIXCHAR 50,
    // THOUSEP 51, YESEXPR 52, NOEXPR 53, CRNCYSTR 56 (glibc values measured).
    const linux_item: c_int = switch (item) {
        0 => 14, // CODESET
        1 => 131112, // D_T_FMT
        2 => 131113, // D_FMT
        3 => 131114, // T_FMT
        4 => 131115, // T_FMT_AMPM
        5 => 131110, // AM_STR
        6 => 131111, // PM_STR
        7...13 => 131079 + (item - 7), // DAY_1..7
        14...20 => 131072 + (item - 14), // ABDAY_1..7
        21...32 => 131098 + (item - 21), // MON_1..12
        33...44 => 131086 + (item - 33), // ABMON_1..12
        45 => 131116, // ERA
        46 => 131118, // ERA_D_FMT
        47 => 131120, // ERA_D_T_FMT
        48 => 131121, // ERA_T_FMT
        49 => 131119, // ALT_DIGITS
        50 => 65536, // RADIXCHAR
        51 => 65537, // THOUSEP
        52 => 327680, // YESEXPR
        53 => 327681, // NOEXPR
        56 => 262159, // CRNCYSTR
        else => item,
    };
    return nl_langinfo(linux_item);
}

fn shim_dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) callconv(.c) ?*anyopaque {
    record("_dlsym");
    if (shim_log_enabled) std.debug.print("[dlsym] handle=0x{x} sym={s}\n", .{ if (handle) |h| @intFromPtr(h) else 0, std.mem.span(symbol) });
    // A real Mach-O handle from our runtime loader (not a system sentinel and
    // not RTLD_DEFAULT=-2 / RTLD_NEXT=-1).
    if (handle) |h| {
        const raw = @intFromPtr(h);
        if (raw != 0xDEAD0001 and raw != 0xDEAD0002 and raw != @as(usize, @bitCast(@as(isize, -1))) and raw != @as(usize, @bitCast(@as(isize, -2)))) {
            if (rt_dlsym_hook) |hook| {
                if (hook(handle, symbol)) |addr| return addr;
                return null;
            }
        }
    }
    const s = std.mem.span(symbol);
    // dlsym takes symbol without leading '_', whereas Mach-O shims have leading '_'
    var buf: [256]u8 = undefined;
    if (s.len + 1 < buf.len) {
        buf[0] = '_';
        @memcpy(buf[1 .. 1 + s.len], s);
        if (lookup(buf[0 .. 1 + s.len])) |sh| {
            return @ptrFromInt(sh.address);
        }
    }
    if (lookup(s)) |sh| return @ptrFromInt(sh.address);
    return null;
}

fn shim_dyld_stub_binder() callconv(.c) noreturn {
    if (trace.active_tracer) |t| {
        t.recordUnsupportedCall("dyld_stub_binder");
    }
    std.debug.print("WINS-MACHO: unexpected call to dyld_stub_binder (lazy bind was not pre-resolved)\n", .{});
    abort();
}

pub fn lookup(symbol: []const u8) ?ShimEntry {
    initGlobals();
    foundation.ensureInitialized();
    libcxx.ensureInitialized();
    const table = [_]ShimEntry{
        .{ .darwin_symbol = "_write", .linux_equiv = "libc:write", .status = .THIN_SHIM, .address = @intFromPtr(&shim_write) },
        .{ .darwin_symbol = "_read", .linux_equiv = "libc:read", .status = .THIN_SHIM, .address = @intFromPtr(&shim_read) },
        .{ .darwin_symbol = "_close", .linux_equiv = "libc:close", .status = .THIN_SHIM, .address = @intFromPtr(&shim_close) },
        .{ .darwin_symbol = "_malloc", .linux_equiv = "libc:malloc", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc) },
        .{ .darwin_symbol = "_calloc", .linux_equiv = "libc:calloc", .status = .THIN_SHIM, .address = @intFromPtr(&shim_calloc) },
        .{ .darwin_symbol = "_realloc", .linux_equiv = "libc:realloc", .status = .THIN_SHIM, .address = @intFromPtr(&shim_realloc) },
        .{ .darwin_symbol = "_free", .linux_equiv = "libc:free", .status = .THIN_SHIM, .address = @intFromPtr(&shim_free) },
        .{ .darwin_symbol = "_getenv", .linux_equiv = "libc:getenv", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getenv) },
        .{ .darwin_symbol = "_puts", .linux_equiv = "libc:fputs(Darwin stdout)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_puts) },
        .{ .darwin_symbol = "_printf", .linux_equiv = "libc:vfprintf(Darwin stdout)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_printf) },
        .{ .darwin_symbol = "_fprintf", .linux_equiv = "libc:fprintf(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fprintf) },
        .{ .darwin_symbol = "_snprintf", .linux_equiv = "libc:snprintf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&snprintf) },
        .{ .darwin_symbol = "_sprintf", .linux_equiv = "libc:sprintf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sprintf) },
        .{ .darwin_symbol = "_strlen", .linux_equiv = "libc:strlen", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strlen) },
        .{ .darwin_symbol = "_strcmp", .linux_equiv = "libc:strcmp", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strcmp) },
        .{ .darwin_symbol = "_memcpy", .linux_equiv = "libc:memcpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memcpy) },
        .{ .darwin_symbol = "_memmove", .linux_equiv = "libc:memmove", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memmove) },
        .{ .darwin_symbol = "_memset", .linux_equiv = "libc:memset", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memset) },
        .{ .darwin_symbol = "_getpid", .linux_equiv = "libc:getpid", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpid) },
        .{ .darwin_symbol = "_exit", .linux_equiv = "libc:exit", .status = .THIN_SHIM, .address = @intFromPtr(&shim_exit) },
        .{ .darwin_symbol = "__exit", .linux_equiv = "libc:_exit", .status = .THIN_SHIM, .address = @intFromPtr(&shim__exit) },
        .{ .darwin_symbol = "_abort", .linux_equiv = "libc:abort", .status = .THIN_SHIM, .address = @intFromPtr(&shim_abort) },
        .{ .darwin_symbol = "___error", .linux_equiv = "libc:__errno_location", .status = .THIN_SHIM, .address = @intFromPtr(&shim_darwin_error) },
        .{ .darwin_symbol = "___stack_chk_guard", .linux_equiv = "data:stack_chk_guard", .status = .REIMPLEMENTED, .address = @intFromPtr(&darwin_stack_chk_guard) },
        .{ .darwin_symbol = "___stack_chk_fail", .linux_equiv = "libc:abort", .status = .THIN_SHIM, .address = @intFromPtr(&shim_stack_chk_fail) },
        .{ .darwin_symbol = "___stdoutp", .linux_equiv = "data:fdopen(1)", .status = .THIN_SHIM, .address = @intFromPtr(&darwin_stdoutp) },
        .{ .darwin_symbol = "___stderrp", .linux_equiv = "data:fdopen(2)", .status = .THIN_SHIM, .address = @intFromPtr(&darwin_stderrp) },
        .{ .darwin_symbol = "___stdinp", .linux_equiv = "data:fdopen(0)", .status = .THIN_SHIM, .address = @intFromPtr(&darwin_stdinp) },
        .{ .darwin_symbol = "_clock_gettime", .linux_equiv = "libc:clock_gettime(mapped_clk_id)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_clock_gettime) },
        .{ .darwin_symbol = "_clock_getres", .linux_equiv = "libc:clock_getres", .status = .NATIVE_MAPPING, .address = @intFromPtr(&clock_getres) },
        .{ .darwin_symbol = "_pause", .linux_equiv = "libc:pause", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pause) },
        .{ .darwin_symbol = "_pthread_create", .linux_equiv = "libpthread:pthread_create", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_create) },
        .{ .darwin_symbol = "_pthread_join", .linux_equiv = "libpthread:pthread_join", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_join) },
        .{ .darwin_symbol = "_pthread_self", .linux_equiv = "libpthread:pthread_self", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_self) },
        .{ .darwin_symbol = "_pthread_mutex_init", .linux_equiv = "libpthread:pthread_mutex_init", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutex_init) },
        .{ .darwin_symbol = "_pthread_mutex_lock", .linux_equiv = "libpthread:pthread_mutex_lock", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutex_lock) },
        .{ .darwin_symbol = "_pthread_mutex_unlock", .linux_equiv = "libpthread:pthread_mutex_unlock", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutex_unlock) },
        .{ .darwin_symbol = "_pthread_mutex_destroy", .linux_equiv = "libpthread:pthread_mutex_destroy", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutex_destroy) },
        .{ .darwin_symbol = "_mach_absolute_time", .linux_equiv = "libc:clock_gettime(CLOCK_MONOTONIC)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_mach_absolute_time) },
        .{ .darwin_symbol = "_mach_timebase_info", .linux_equiv = "reimplemented:1/1_ns", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_mach_timebase_info) },
        .{ .darwin_symbol = "_mach_wait_until", .linux_equiv = "reimplemented:clock_nanosleep(MONOTONIC)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_mach_wait_until) },
        .{ .darwin_symbol = "_stat", .linux_equiv = "linux:stat->DarwinStat64(brew paths)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_stat_brew) },
        .{ .darwin_symbol = "_stat$INODE64", .linux_equiv = "linux:stat->DarwinStat64(brew paths)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_stat_brew) },
        .{ .darwin_symbol = "_lstat", .linux_equiv = "linux:lstat->DarwinStat64(brew paths)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_lstat_brew) },
        .{ .darwin_symbol = "_lstat$INODE64", .linux_equiv = "linux:lstat->DarwinStat64(brew paths)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_lstat_brew) },
        .{ .darwin_symbol = "_fstat", .linux_equiv = "linux:fstat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstat) },
        .{ .darwin_symbol = "_fstat$INODE64", .linux_equiv = "linux:fstat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstat) },
        .{ .darwin_symbol = "_open", .linux_equiv = "libc:open(mapped_O_flags)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_open) },
        .{ .darwin_symbol = "_open$NOCANCEL", .linux_equiv = "libc:open(mapped_O_flags)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_open) },
        .{ .darwin_symbol = "_fopen", .linux_equiv = "libc:fopen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fopen) },
        .{ .darwin_symbol = "_fopen$DARWIN_EXTSN", .linux_equiv = "libc:fopen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fopen) },
        .{ .darwin_symbol = "_fdopen", .linux_equiv = "libc:fdopen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fdopen) },
        .{ .darwin_symbol = "_fdopen$DARWIN_EXTSN", .linux_equiv = "libc:fdopen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fdopen) },
        .{ .darwin_symbol = "_fileno", .linux_equiv = "libc:fileno(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fileno) },
        .{ .darwin_symbol = "_dirfd", .linux_equiv = "libc:fileno(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dirfd) },
        .{ .darwin_symbol = "_fpurge", .linux_equiv = "libc:__fpurge", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fpurge) },
        .{ .darwin_symbol = "_rand", .linux_equiv = "libc:rand", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rand) },
        .{ .darwin_symbol = "_strpbrk", .linux_equiv = "libc:strpbrk", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_strpbrk) },
        .{ .darwin_symbol = "___darwin_check_fd_set_overflow", .linux_equiv = "inline:fd_set<1024", .status = .THIN_SHIM, .address = @intFromPtr(&shim_darwin_check_fd_set_overflow) },
        .{ .darwin_symbol = "_iconv_open", .linux_equiv = "libc:iconv_open", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_iconv_open) },
        .{ .darwin_symbol = "_iconv", .linux_equiv = "libc:iconv", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_iconv) },
        .{ .darwin_symbol = "_iconv_close", .linux_equiv = "libc:iconv_close", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_iconv_close) },
        .{ .darwin_symbol = "_srand", .linux_equiv = "libc:srand", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_srand) },
        .{ .darwin_symbol = "_random", .linux_equiv = "libc:random", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_random) },
        .{ .darwin_symbol = "_srandom", .linux_equiv = "libc:srandom", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_srandom) },
        .{ .darwin_symbol = "_fdatasync", .linux_equiv = "libc:fdatasync", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_fdatasync) },
        .{ .darwin_symbol = "_ftello", .linux_equiv = "libc:ftello(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ftello) },
        .{ .darwin_symbol = "_frexpl", .linux_equiv = "libc:frexpl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_frexpl) },
        .{ .darwin_symbol = "_ldexpl", .linux_equiv = "libc:ldexpl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_ldexpl) },
        .{ .darwin_symbol = "_futimens", .linux_equiv = "libc:futimens", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_futimens) },
        .{ .darwin_symbol = "_unlinkat", .linux_equiv = "libc:unlinkat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unlinkat) },
        .{ .darwin_symbol = "_utimensat", .linux_equiv = "libc:utimensat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_utimensat) },
        .{ .darwin_symbol = "_ferror", .linux_equiv = "libc:ferror(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ferror) },
        .{ .darwin_symbol = "_feof", .linux_equiv = "libc:feof(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_feof) },
        .{ .darwin_symbol = "_clearerr", .linux_equiv = "libc:clearerr(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_clearerr) },
        .{ .darwin_symbol = "_fgetc", .linux_equiv = "libc:fgetc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgetc) },
        .{ .darwin_symbol = "_getc", .linux_equiv = "libc:fgetc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgetc) },
        .{ .darwin_symbol = "_getchar", .linux_equiv = "libc:fgetc(stdin)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getchar) },
        .{ .darwin_symbol = "_getopt", .linux_equiv = "libc:getopt", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getopt) },
        .{ .darwin_symbol = "_optarg", .linux_equiv = "data:glibc-optarg", .status = .NATIVE_MAPPING, .address = @intFromPtr(&optarg) },
        .{ .darwin_symbol = "_optind", .linux_equiv = "data:glibc-optind", .status = .NATIVE_MAPPING, .address = @intFromPtr(&optind) },
        .{ .darwin_symbol = "_opterr", .linux_equiv = "data:glibc-opterr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&opterr) },
        .{ .darwin_symbol = "_optopt", .linux_equiv = "data:glibc-optopt", .status = .NATIVE_MAPPING, .address = @intFromPtr(&optopt) },
        .{ .darwin_symbol = "_getopt_long", .linux_equiv = "libc:getopt_long", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getopt_long) },
        .{ .darwin_symbol = "_optind", .linux_equiv = "data:optind", .status = .NATIVE_MAPPING, .address = @intFromPtr(&optind) },
        .{ .darwin_symbol = "_optarg", .linux_equiv = "data:optarg", .status = .NATIVE_MAPPING, .address = @intFromPtr(&optarg) },
        .{ .darwin_symbol = "_chown", .linux_equiv = "libc:chown", .status = .NATIVE_MAPPING, .address = @intFromPtr(&chown) },
        .{ .darwin_symbol = "_mkdir", .linux_equiv = "libc:mkdir", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mkdir) },
        .{ .darwin_symbol = "_setpriority", .linux_equiv = "libc:setpriority", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setpriority) },
        .{ .darwin_symbol = "_mmap", .linux_equiv = "libc:mmap(mapped_MAP)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mmap) },
        .{ .darwin_symbol = "_munmap", .linux_equiv = "libc:munmap", .status = .THIN_SHIM, .address = @intFromPtr(&shim_munmap) },
        .{ .darwin_symbol = "_backtrace", .linux_equiv = "libc:backtrace", .status = .NATIVE_MAPPING, .address = @intFromPtr(&backtrace) },
        .{ .darwin_symbol = "_backtrace_symbols", .linux_equiv = "libc:backtrace_symbols", .status = .NATIVE_MAPPING, .address = @intFromPtr(&backtrace_symbols) },
        .{ .darwin_symbol = "_el_init", .linux_equiv = "reimplemented:libedit_el_init", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_el_init) },
        .{ .darwin_symbol = "_el_end", .linux_equiv = "reimplemented:libedit_el_end", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_el_end) },
        .{ .darwin_symbol = "_el_set", .linux_equiv = "reimplemented:libedit_el_set", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_el_set) },
        .{ .darwin_symbol = "_el_source", .linux_equiv = "reimplemented:libedit_el_source", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_el_source) },
        .{ .darwin_symbol = "_el_gets", .linux_equiv = "reimplemented:libedit_el_gets", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_el_gets) },
        .{ .darwin_symbol = "_history_init", .linux_equiv = "reimplemented:libedit_history_init", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_history_init) },
        .{ .darwin_symbol = "_history_end", .linux_equiv = "reimplemented:libedit_history_end", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_history_end) },
        .{ .darwin_symbol = "_history", .linux_equiv = "reimplemented:libedit_history", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_history) },
        .{ .darwin_symbol = "_ungetc", .linux_equiv = "libc:ungetc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ungetc) },
        .{ .darwin_symbol = "_rewind", .linux_equiv = "libc:rewind(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_rewind) },
        .{ .darwin_symbol = "_setbuf", .linux_equiv = "libc:setbuf(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setbuf) },
        .{ .darwin_symbol = "_perror", .linux_equiv = "libc:perror", .status = .NATIVE_MAPPING, .address = @intFromPtr(&perror) },
        .{ .darwin_symbol = "_vfprintf", .linux_equiv = "libc:vfprintf(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_vfprintf) },
        .{ .darwin_symbol = "_vsnprintf", .linux_equiv = "libc:vsnprintf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&vsnprintf) },
        .{ .darwin_symbol = "_sscanf", .linux_equiv = "libc:sscanf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sscanf) },
        .{ .darwin_symbol = "_remove", .linux_equiv = "libc:remove", .status = .NATIVE_MAPPING, .address = @intFromPtr(&remove) },
        .{ .darwin_symbol = "_strdup", .linux_equiv = "libc:strdup", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strdup) },
        .{ .darwin_symbol = "_strcat", .linux_equiv = "libc:strcat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcat) },
        .{ .darwin_symbol = "___strcat_chk", .linux_equiv = "libc:strcat+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strcat_chk) },
        .{ .darwin_symbol = "_strtol", .linux_equiv = "libc:strtol", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtol) },
        .{ .darwin_symbol = "_strtod", .linux_equiv = "libc:strtod", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtod) },
        .{ .darwin_symbol = "_strspn", .linux_equiv = "libc:strspn", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strspn) },
        .{ .darwin_symbol = "_strerror", .linux_equiv = "libc:strerror", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strerror) },
        .{ .darwin_symbol = "_memmem", .linux_equiv = "libc:memmem", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memmem) },
        .{ .darwin_symbol = "_dirname", .linux_equiv = "libc:dirname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&dirname) },
        .{ .darwin_symbol = "_atexit", .linux_equiv = "runtime:macho_atexit", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_atexit) },
        .{ .darwin_symbol = "___cxa_atexit", .linux_equiv = "runtime:macho_cxa_atexit", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_cxa_atexit) },
        .{ .darwin_symbol = "__Znwm", .linux_equiv = "libcxx:operator_new", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_new) },
        .{ .darwin_symbol = "__Znam", .linux_equiv = "libcxx:operator_new_array", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_new_array) },
        .{ .darwin_symbol = "__ZdlPv", .linux_equiv = "libcxx:operator_delete", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_delete) },
        .{ .darwin_symbol = "__ZdlPvm", .linux_equiv = "libcxx:operator_delete_sized", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_delete_sized) },
        .{ .darwin_symbol = "__ZdaPv", .linux_equiv = "libcxx:operator_delete_array", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_delete_array) },
        .{ .darwin_symbol = "__ZdaPvm", .linux_equiv = "libcxx:operator_delete_array_sized", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_operator_delete_array_sized) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEED1Ev", .linux_equiv = "libcxx:string_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_dtor) },
        .{ .darwin_symbol = "__ZNSt3__14cerrE", .linux_equiv = "libcxx:cerr(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.cerr_storage) },
        .{ .darwin_symbol = "__ZNSt3__14coutE", .linux_equiv = "libcxx:cout(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.cout_storage) },
        .{ .darwin_symbol = "__ZNSt3__15ctypeIcE2idE", .linux_equiv = "libcxx:ctype-id", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ctype_id_storage) },
        .{ .darwin_symbol = "__ZNKSt3__16locale9use_facetERNS0_2idE", .linux_equiv = "libcxx:use_facet(dummy)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_use_facet) },
        .{ .darwin_symbol = "__ZNKSt3__18ios_base6getlocEv", .linux_equiv = "libcxx:getloc(null)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ios_getloc) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE3putEc", .linux_equiv = "libcxx:ostream_put(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_put) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE5flushEv", .linux_equiv = "libcxx:ostream_flush(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_flush) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryC1ERS3_", .linux_equiv = "libcxx:sentry_ctor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_sentry_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryC2ERS3_", .linux_equiv = "libcxx:sentry_ctor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_sentry_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryD1Ev", .linux_equiv = "libcxx:sentry_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_sentry_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE6sentryD2Ev", .linux_equiv = "libcxx:sentry_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_sentry_dtor) },
        .{ .darwin_symbol = "__ZNSt3__16localeD1Ev", .linux_equiv = "libcxx:locale_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNKSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE4findEcm", .linux_equiv = "libcxx:string_find", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_find) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE21__grow_by_and_replaceEmmmmmmPKc", .linux_equiv = "libcxx:string_grow_replace", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_grow_replace) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE5eraseEmm", .linux_equiv = "libcxx:string_erase", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_erase) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6appendEPKcm", .linux_equiv = "libcxx:string_append", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_append) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6appendEPKc", .linux_equiv = "libcxx:string_append_cstr", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_append_cstr) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6appendEm", .linux_equiv = "libcxx:string_append_char", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_append_char) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6assignEPKcm", .linux_equiv = "libcxx:string_assign_bytes", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_assign_bytes) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE9push_backEc", .linux_equiv = "libcxx:string_push_back", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_push_back) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6insertEmPKcm", .linux_equiv = "libcxx:string_insert", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_insert) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6resizeEmc", .linux_equiv = "libcxx:string_resize", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_resize) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEaSERKS5_", .linux_equiv = "libcxx:string_copy_assign", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_copy_assign) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6appendERKS5_", .linux_equiv = "libcxx:string_append_string", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_append_string) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEE4openEPKcj", .linux_equiv = "libcxx:filebuf_open(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_open) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEE5closeEv", .linux_equiv = "libcxx:filebuf_close(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_close) },
        .{ .darwin_symbol = "__ZNKSt3__113basic_filebufIcNS_11char_traitsIcEEE7is_openEv", .linux_equiv = "libcxx:filebuf_is_open(0)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_is_open) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEEC1Ev", .linux_equiv = "libcxx:filebuf_ctor(zeroed)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEEC2Ev", .linux_equiv = "libcxx:filebuf_ctor(zeroed)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEED1Ev", .linux_equiv = "libcxx:filebuf_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_filebufIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:filebuf_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_filebuf_dtor) },
        .{ .darwin_symbol = "__ZNSt3__114basic_iostreamIcNS_11char_traitsIcEEED1Ev", .linux_equiv = "libcxx:basic_iostream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__114basic_iostreamIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:basic_iostream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__19basic_iosIcNS_11char_traitsIcEEED1Ev", .linux_equiv = "libcxx:basic_ios_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__19basic_iosIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:basic_ios_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__18ios_base4initEPv", .linux_equiv = "libcxx:ios_base_init(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__18ios_base5clearEj", .linux_equiv = "libcxx:ios_base_clear(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__18ios_base33__set_badbit_and_consider_rethrowEv", .linux_equiv = "libcxx:set_badbit(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__115basic_streambufIcNS_11char_traitsIcEEEC2Ev", .linux_equiv = "libcxx:streambuf_ctor(zeroed)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_streambuf_ctor) },
        .{ .darwin_symbol = "__ZNSt3__115basic_streambufIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:streambuf_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__114basic_ofstreamIcNS_11char_traitsIcEEE4openEPKcj", .linux_equiv = "libcxx:ofstream_open(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__1plIcNS_11char_traitsIcEENS_9allocatorIcEEEENS_12basic_stringIT_T0_T1_EEPKS6_RKS9_", .linux_equiv = "libcxx:string_plus_cstr(real)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_stringstream_plus_cstr) },
        .{ .darwin_symbol = "__ZTVNSt3__114basic_ifstreamIcNS_11char_traitsIcEEEE", .linux_equiv = "libcxx:ifstream_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtable) },
        .{ .darwin_symbol = "__ZTVNSt3__114basic_ofstreamIcNS_11char_traitsIcEEEE", .linux_equiv = "libcxx:ofstream_vtable", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ofstream_vtable) },
        .{ .darwin_symbol = "__ZTVNSt3__115basic_stringbufIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:stringbuf_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtable) },
        .{ .darwin_symbol = "__ZTVNSt3__118basic_stringstreamIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:stringstream_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtable) },
        .{ .darwin_symbol = "__ZTTNSt3__114basic_ifstreamIcNS_11char_traitsIcEEEE", .linux_equiv = "libcxx:ifstream_vtt(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtt) },
        .{ .darwin_symbol = "__ZTTNSt3__114basic_ofstreamIcNS_11char_traitsIcEEEE", .linux_equiv = "libcxx:ofstream_vtt", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ofstream_vtt) },
        .{ .darwin_symbol = "__ZTTNSt3__118basic_stringstreamIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:stringstream_vtt(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtt) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv120__function_type_infoE", .linux_equiv = "libcxxabi:function_type_info_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.cxxabi_rtti_vtable) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv129__pointer_to_member_type_infoE", .linux_equiv = "libcxxabi:pointer_to_member_typeinfo_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.cxxabi_rtti_vtable) },
        .{ .darwin_symbol = "__ZSt15set_new_handlerPFvvE", .linux_equiv = "libcxx:set_new_handler", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_set_new_handler) },
        .{ .darwin_symbol = "__ZSt15get_new_handlerv", .linux_equiv = "libcxx:get_new_handler", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_get_new_handler) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEx", .linux_equiv = "libcxx:ostream<<(long long, inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEd", .linux_equiv = "libcxx:ostream<<(double, inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE9__grow_byEmmmmmm", .linux_equiv = "libcxx:string_grow_by", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_grow_by) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6insertENS_11__wrap_iterIPKcEEc", .linux_equiv = "libcxx:string_insert_iter", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_insert_iter) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEE4readEPcl", .linux_equiv = "libcxx:istream_read(badbit)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_istream_read) },
        .{ .darwin_symbol = "__ZNSt3__112__next_primeEm", .linux_equiv = "libcxx:__next_prime", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_next_prime) },
        .{ .darwin_symbol = "__ZNSt13exception_ptrD1Ev", .linux_equiv = "libcxx:exception_ptr_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_ptr_dtor) },
        .{ .darwin_symbol = "__ZNSt13exception_ptrD2Ev", .linux_equiv = "libcxx:exception_ptr_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_ptr_dtor) },
        .{ .darwin_symbol = "__ZNSt3__16thread6detachEv", .linux_equiv = "libcxx:thread_detach", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_detach) },
        .{ .darwin_symbol = "__ZNSt3__114__shared_countD1Ev", .linux_equiv = "libcxx:shared_count_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_shared_count_dtor) },
        .{ .darwin_symbol = "__ZNSt3__114__shared_countD2Ev", .linux_equiv = "libcxx:shared_count_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_shared_count_dtor) },
        .{ .darwin_symbol = "__Exit", .linux_equiv = "libc:_Exit", .status = .NATIVE_MAPPING, .address = @intFromPtr(&_Exit) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state13set_exceptionESt13exception_ptr", .linux_equiv = "libcxx:future_set_exception(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state16__on_zero_sharedEv", .linux_equiv = "libcxx:future_on_zero_shared(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state4waitEv", .linux_equiv = "libcxx:future_wait(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state9set_valueEv", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state24set_value_at_thread_exitEv", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state28set_exception_at_thread_exitESt13exception_ptr", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state12__set_futureEi", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state10__sub_waitERNS_11unique_lockINS_5mutexEEE", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__117__assoc_sub_state10get_futureEv", .linux_equiv = "libcxx:future(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__16futureIvE3getEv", .linux_equiv = "libcxx:future_get(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__16futureIvEC1EPNS_17__assoc_sub_stateE", .linux_equiv = "libcxx:future_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_future_ctor) },
        .{ .darwin_symbol = "__ZNSt3__16futureIvEC2EPNS_17__assoc_sub_stateE", .linux_equiv = "libcxx:future_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_future_ctor) },
        .{ .darwin_symbol = "__ZNSt3__16futureIvED1Ev", .linux_equiv = "libcxx:future_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__16futureIvED2Ev", .linux_equiv = "libcxx:future_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZSt17current_exceptionv", .linux_equiv = "libcxx:current_exception(null)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_current_exception) },
        .{ .darwin_symbol = "__ZSt17rethrow_exceptionSt13exception_ptr", .linux_equiv = "libcxx:rethrow(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_rethrow_exception) },
        .{ .darwin_symbol = "__ZTVNSt3__117__assoc_sub_stateE", .linux_equiv = "libcxx:future_state_vtable(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_vtable) },
        .{ .darwin_symbol = "__ZTINSt3__117__assoc_sub_stateE", .linux_equiv = "libcxx:future_state_typeinfo(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.inert_typeinfo) },
        .{ .darwin_symbol = "_initgroups", .linux_equiv = "libc:initgroups", .status = .NATIVE_MAPPING, .address = @intFromPtr(&initgroups) },
        .{ .darwin_symbol = "_openlog", .linux_equiv = "libc:openlog", .status = .NATIVE_MAPPING, .address = @intFromPtr(&openlog) },
        .{ .darwin_symbol = "_closelog", .linux_equiv = "libc:closelog", .status = .NATIVE_MAPPING, .address = @intFromPtr(&closelog) },
        .{ .darwin_symbol = "_setlogmask", .linux_equiv = "libc:setlogmask", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setlogmask) },
        .{ .darwin_symbol = "_syslog", .linux_equiv = "libc:vsyslog", .status = .THIN_SHIM, .address = @intFromPtr(&shim_syslog) },
        .{ .darwin_symbol = "_socketpair", .linux_equiv = "libc:socketpair", .status = .NATIVE_MAPPING, .address = @intFromPtr(&socketpair) },
        .{ .darwin_symbol = "_syslog$DARWIN_EXTSN", .linux_equiv = "libc:vsyslog", .status = .THIN_SHIM, .address = @intFromPtr(&shim_syslog) },
        .{ .darwin_symbol = "___cxa_pure_virtual", .linux_equiv = "libcxxabi:pure_virtual(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZNSt3__13cinE", .linux_equiv = "libcxx:cin(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.cin_storage) },
        .{ .darwin_symbol = "__ZSt17__throw_bad_allocv", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt17__throw_bad_array_new_lengthv", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt19__throw_logic_errorPKc", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt20__throw_length_errorPKc", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt20__throw_out_of_rangePKc", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt24__throw_out_of_range_fmtPKcz", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt21__throw_bad_function_callv", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt25__throw_bad_variant_accessv", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "__ZSt18__throw_bad_exceptionv", .linux_equiv = "libcxx:throw(abort)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_throw_abort) },
        .{ .darwin_symbol = "___cxa_guard_acquire", .linux_equiv = "libcxxabi:guard_acquire", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_guard_acquire) },
        .{ .darwin_symbol = "___cxa_guard_release", .linux_equiv = "libcxxabi:guard_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_guard_release) },
        .{ .darwin_symbol = "___cxa_guard_abort", .linux_equiv = "libcxxabi:guard_abort", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_guard_abort) },
        .{ .darwin_symbol = "_clock_gettime_nsec_np", .linux_equiv = "libc:clock_gettime_nsec_np", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_clock_gettime_nsec_np) },
        .{ .darwin_symbol = "_malloc_get_all_zones", .linux_equiv = "stub:KERN_FAILURE", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_get_all_zones) },
        .{ .darwin_symbol = "_malloc_zone_register", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_zone_register) },
        .{ .darwin_symbol = "_malloc_zone_unregister", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_zone_unregister) },
        .{ .darwin_symbol = "_os_unfair_lock_lock", .linux_equiv = "reimplemented:glibc mutex shadow", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_os_unfair_lock_lock) },
        .{ .darwin_symbol = "_os_unfair_lock_unlock", .linux_equiv = "reimplemented:glibc mutex shadow", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_os_unfair_lock_unlock) },
        .{ .darwin_symbol = "_os_unfair_lock_trylock", .linux_equiv = "reimplemented:glibc mutex shadow", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_os_unfair_lock_trylock) },
        .{ .darwin_symbol = "_pthread_equal", .linux_equiv = "libc:pthread_equal", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_equal) },
        .{ .darwin_symbol = "_alarm", .linux_equiv = "libc:alarm", .status = .NATIVE_MAPPING, .address = @intFromPtr(&alarm) },
        .{ .darwin_symbol = "_getpagesize", .linux_equiv = "libc:getpagesize", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getpagesize) },
        .{ .darwin_symbol = "_getpgid", .linux_equiv = "libc:getpgid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getpgid) },
        .{ .darwin_symbol = "_getppid", .linux_equiv = "libc:getppid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getppid) },
        .{ .darwin_symbol = "_getgrnam", .linux_equiv = "libc:getgrnam", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgrnam) },
        .{ .darwin_symbol = "_getmntinfo", .linux_equiv = "reimplemented:proc mounts+statvfs", .status = .REIMPLEMENTED, .address = @intFromPtr(&mounts_shim.getmntinfo) },
        .{ .darwin_symbol = "_getmntinfo$INODE64", .linux_equiv = "reimplemented:proc mounts+statvfs", .status = .REIMPLEMENTED, .address = @intFromPtr(&mounts_shim.getmntinfo) },
        .{ .darwin_symbol = "_strmode", .linux_equiv = "reimplemented:BSD strmode", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strmode) },
        .{ .darwin_symbol = "_strtold", .linux_equiv = "libc:strtold", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtold) },
        .{ .darwin_symbol = "_strtof", .linux_equiv = "libc:strtof", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtof) },
        .{ .darwin_symbol = "_gethostid", .linux_equiv = "libc:gethostid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gethostid) },
        .{ .darwin_symbol = "_getpriority", .linux_equiv = "libc:getpriority", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getpriority) },
        .{ .darwin_symbol = "___extendhfsf2", .linux_equiv = "reimplemented:f16->f32", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_extendhfsf2) },
        .{ .darwin_symbol = "_clock_settime", .linux_equiv = "stub:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_clock_settime) },
        .{ .darwin_symbol = "_settimeofday", .linux_equiv = "stub:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_settimeofday) },
        .{ .darwin_symbol = "_err", .linux_equiv = "reimplemented:BSD err(3)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_err) },
        .{ .darwin_symbol = "___sincos_stret", .linux_equiv = "reimplemented:sincos struct", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sincos_stret) },
        .{ .darwin_symbol = "_chflags", .linux_equiv = "stub:ENOTSUP", .status = .THIN_SHIM, .address = @intFromPtr(&shim_chflags) },
        .{ .darwin_symbol = "_lchflags", .linux_equiv = "stub:ENOTSUP", .status = .THIN_SHIM, .address = @intFromPtr(&shim_lchflags) },
        .{ .darwin_symbol = "_ctermid_r", .linux_equiv = "reimplemented:/dev/tty", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ctermid_r) },
        .{ .darwin_symbol = "_forkpty", .linux_equiv = "libc:forkpty", .status = .THIN_SHIM, .address = @intFromPtr(&forkpty) },
        .{ .darwin_symbol = "_openpty", .linux_equiv = "libc:openpty", .status = .THIN_SHIM, .address = @intFromPtr(&openpty) },
        .{ .darwin_symbol = "_login_tty", .linux_equiv = "libc:login_tty", .status = .THIN_SHIM, .address = @intFromPtr(&login_tty) },
        .{ .darwin_symbol = "_fstatvfs", .linux_equiv = "libc:fstatvfs", .status = .THIN_SHIM, .address = @intFromPtr(&fstatvfs) },
        .{ .darwin_symbol = "_getgroups$DARWIN_EXTSN", .linux_equiv = "libc:getgroups", .status = .THIN_SHIM, .address = @intFromPtr(&getgroups) },
        .{ .darwin_symbol = "_getloadavg", .linux_equiv = "libc:getloadavg", .status = .THIN_SHIM, .address = @intFromPtr(&getloadavg) },
        .{ .darwin_symbol = "_killpg", .linux_equiv = "libc:killpg", .status = .THIN_SHIM, .address = @intFromPtr(&killpg) },
        .{ .darwin_symbol = "_lockf", .linux_equiv = "libc:lockf", .status = .THIN_SHIM, .address = @intFromPtr(&lockf) },
        .{ .darwin_symbol = "_nice", .linux_equiv = "libc:nice", .status = .THIN_SHIM, .address = @intFromPtr(&nice) },
        .{ .darwin_symbol = "_pthread_attr_setscope", .linux_equiv = "libc:pthread_attr_setscope", .status = .THIN_SHIM, .address = @intFromPtr(&pthread_attr_setscope) },
        .{ .darwin_symbol = "_sched_get_priority_max", .linux_equiv = "libc:sched_get_priority_max", .status = .THIN_SHIM, .address = @intFromPtr(&sched_get_priority_max) },
        .{ .darwin_symbol = "_sched_get_priority_min", .linux_equiv = "libc:sched_get_priority_min", .status = .THIN_SHIM, .address = @intFromPtr(&sched_get_priority_min) },
        .{ .darwin_symbol = "_setpgrp", .linux_equiv = "libc:setpgrp", .status = .THIN_SHIM, .address = @intFromPtr(&setpgrp) },
        .{ .darwin_symbol = "_sigpending", .linux_equiv = "reimplemented:Darwin u32 sigset", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sigpending) },
        .{ .darwin_symbol = "_sigwait", .linux_equiv = "reimplemented:Darwin u32 sigset", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sigwait) },
        .{ .darwin_symbol = "_task_for_pid", .linux_equiv = "stub:KERN_FAILURE", .status = .THIN_SHIM, .address = @intFromPtr(&shim_task_fail) },
        .{ .darwin_symbol = "_task_threads", .linux_equiv = "stub:KERN_FAILURE", .status = .THIN_SHIM, .address = @intFromPtr(&shim_task_threads) },
        .{ .darwin_symbol = "_truncate", .linux_equiv = "libc:truncate", .status = .THIN_SHIM, .address = @intFromPtr(&truncate) },
        .{ .darwin_symbol = "_ttyname_r", .linux_equiv = "libc:ttyname_r", .status = .THIN_SHIM, .address = @intFromPtr(&ttyname_r) },
        .{ .darwin_symbol = "_wait3", .linux_equiv = "libc:wait3", .status = .THIN_SHIM, .address = @intFromPtr(&wait3) },
        .{ .darwin_symbol = "_wcschr", .linux_equiv = "libc:wcschr", .status = .THIN_SHIM, .address = @intFromPtr(&wcschr) },
        .{ .darwin_symbol = "_wcscmp", .linux_equiv = "libc:wcscmp", .status = .THIN_SHIM, .address = @intFromPtr(&wcscmp) },
        .{ .darwin_symbol = "_wcscoll", .linux_equiv = "libc:wcscoll", .status = .THIN_SHIM, .address = @intFromPtr(&wcscoll) },
        .{ .darwin_symbol = "_wcscpy", .linux_equiv = "libc:wcscpy", .status = .THIN_SHIM, .address = @intFromPtr(&wcscpy) },
        .{ .darwin_symbol = "_wcsftime", .linux_equiv = "libc:wcsftime", .status = .THIN_SHIM, .address = @intFromPtr(&wcsftime) },
        .{ .darwin_symbol = "_wcsncmp", .linux_equiv = "libc:wcsncmp", .status = .THIN_SHIM, .address = @intFromPtr(&wcsncmp) },
        .{ .darwin_symbol = "_wcsncpy", .linux_equiv = "libc:wcsncpy", .status = .THIN_SHIM, .address = @intFromPtr(&wcsncpy) },
        .{ .darwin_symbol = "_wcsrchr", .linux_equiv = "libc:wcsrchr", .status = .THIN_SHIM, .address = @intFromPtr(&wcsrchr) },
        .{ .darwin_symbol = "_wcstok", .linux_equiv = "libc:wcstok", .status = .THIN_SHIM, .address = @intFromPtr(&wcstok) },
        .{ .darwin_symbol = "_wcstol", .linux_equiv = "libc:wcstol", .status = .THIN_SHIM, .address = @intFromPtr(&wcstol) },
        .{ .darwin_symbol = "_wmemcmp", .linux_equiv = "libc:wmemcmp", .status = .THIN_SHIM, .address = @intFromPtr(&wmemcmp) },
        .{ .darwin_symbol = "_NSLookupAndBindSymbol", .linux_equiv = "stub:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_NSLookupAndBindSymbol) },
        .{ .darwin_symbol = "_NSModuleForSymbol", .linux_equiv = "stub:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_NSModuleForSymbol) },
        .{ .darwin_symbol = "_NSLibraryNameForModule", .linux_equiv = "stub:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_NSLibraryNameForModule) },
        .{ .darwin_symbol = "_SCDynamicStoreCopyProxies", .linux_equiv = "stub:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&shim_SCDynamicStoreCopyProxies) },
        .{ .darwin_symbol = "_kSCPropNetProxiesExceptionsList", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesExcludeSimpleHostnames", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesFTPEnable", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesFTPPort", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesFTPProxy", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesGopherEnable", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesGopherPort", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesGopherProxy", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPEnable", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPPort", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPProxy", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPSEnable", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPSPort", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesHTTPSProxy", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesSOCKSEnable", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesSOCKSPort", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_kSCPropNetProxiesSOCKSProxy", .linux_equiv = "data:no-proxy-store", .status = .THIN_SHIM, .address = @intFromPtr(&ksc_proxy_key_slot) },
        .{ .darwin_symbol = "_copysign", .linux_equiv = "libc:copysign", .status = .NATIVE_MAPPING, .address = @intFromPtr(&copysign) },
        .{ .darwin_symbol = "___udivti3", .linux_equiv = "reimplemented:u128 udiv", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_udivti3) },
        .{ .darwin_symbol = "___umodti3", .linux_equiv = "reimplemented:u128 umod", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_umodti3) },
        .{ .darwin_symbol = "___multi3", .linux_equiv = "reimplemented:u128 mul", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_multi3) },
        .{ .darwin_symbol = "_fabs", .linux_equiv = "libc:fabs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fabs) },
        .{ .darwin_symbol = "_floor", .linux_equiv = "libc:floor", .status = .NATIVE_MAPPING, .address = @intFromPtr(&floor) },
        .{ .darwin_symbol = "_round", .linux_equiv = "libc:round", .status = .NATIVE_MAPPING, .address = @intFromPtr(&round) },
        .{ .darwin_symbol = "_fmin", .linux_equiv = "libc:fmin", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fmin) },
        .{ .darwin_symbol = "_fmax", .linux_equiv = "libc:fmax", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fmax) },
        .{ .darwin_symbol = "_nan", .linux_equiv = "libc:nan", .status = .NATIVE_MAPPING, .address = @intFromPtr(&nan) },
        .{ .darwin_symbol = "_ilogb", .linux_equiv = "libc:ilogb", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ilogb) },
        .{ .darwin_symbol = "_scalbn", .linux_equiv = "libc:scalbn", .status = .NATIVE_MAPPING, .address = @intFromPtr(&scalbn) },
        .{ .darwin_symbol = "_inet_aton", .linux_equiv = "libc:inet_aton", .status = .NATIVE_MAPPING, .address = @intFromPtr(&inet_aton) },
        .{ .darwin_symbol = "_hstrerror", .linux_equiv = "libc:hstrerror", .status = .NATIVE_MAPPING, .address = @intFromPtr(&hstrerror) },
        .{ .darwin_symbol = "_htonl", .linux_equiv = "libc:htonl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&htonl) },
        .{ .darwin_symbol = "_if_nameindex", .linux_equiv = "libc:if_nameindex", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_nameindex) },
        .{ .darwin_symbol = "_sethostname", .linux_equiv = "libc:sethostname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sethostname) },
        .{ .darwin_symbol = "_sem_open", .linux_equiv = "libc:sem_open(SEM_FAILED=-1)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sem_open) },
        .{ .darwin_symbol = "_msync", .linux_equiv = "libc:msync", .status = .NATIVE_MAPPING, .address = @intFromPtr(&msync) },
        .{ .darwin_symbol = "_shm_open", .linux_equiv = "libc:shm_open(+slash)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_shm_open) },
        .{ .darwin_symbol = "_shm_unlink", .linux_equiv = "libc:shm_unlink(+slash)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_shm_unlink) },
        .{ .darwin_symbol = "_sem_close", .linux_equiv = "libc:sem_close", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sem_close) },
        .{ .darwin_symbol = "_sem_unlink", .linux_equiv = "libc:sem_unlink", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sem_unlink) },
        .{ .darwin_symbol = "_sem_wait", .linux_equiv = "libc:sem_wait", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sem_wait) },
        .{ .darwin_symbol = "_sem_trywait", .linux_equiv = "libc:sem_trywait", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sem_trywait) },
        .{ .darwin_symbol = "_sem_post", .linux_equiv = "libc:sem_post", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sem_post) },
        .{ .darwin_symbol = "_getnetbyname", .linux_equiv = "libc:getnetbyname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getnetbyname) },
        .{ .darwin_symbol = "_getnetbyaddr", .linux_equiv = "libc:getnetbyaddr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getnetbyaddr) },
        .{ .darwin_symbol = "_endservent", .linux_equiv = "libc:endservent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&endservent) },
        .{ .darwin_symbol = "_setservent", .linux_equiv = "libc:setservent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setservent) },
        .{ .darwin_symbol = "_endprotoent", .linux_equiv = "libc:endprotoent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&endprotoent) },
        .{ .darwin_symbol = "_setprotoent", .linux_equiv = "libc:setprotoent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setprotoent) },
        .{ .darwin_symbol = "_endnetent", .linux_equiv = "libc:endnetent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&endnetent) },
        .{ .darwin_symbol = "_setnetent", .linux_equiv = "libc:setnetent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setnetent) },
        .{ .darwin_symbol = "_getservent", .linux_equiv = "libc:getservent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getservent) },
        .{ .darwin_symbol = "_getprotoent", .linux_equiv = "libc:getprotoent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getprotoent) },
        .{ .darwin_symbol = "_getnetent", .linux_equiv = "libc:getnetent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getnetent) },
        .{ .darwin_symbol = "_herror", .linux_equiv = "libc:herror", .status = .NATIVE_MAPPING, .address = @intFromPtr(&herror) },
        .{ .darwin_symbol = "_if_freenameindex", .linux_equiv = "libc:if_freenameindex", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_freenameindex) },
        .{ .darwin_symbol = "_if_nametoindex", .linux_equiv = "libc:if_nametoindex", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_nametoindex) },
        .{ .darwin_symbol = "_if_indextoname", .linux_equiv = "libc:if_indextoname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_indextoname) },
        .{ .darwin_symbol = "_getifaddrs", .linux_equiv = "libc:getifaddrs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getifaddrs) },
        .{ .darwin_symbol = "_freeifaddrs", .linux_equiv = "libc:freeifaddrs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&freeifaddrs) },
        .{ .darwin_symbol = "_gai_strerror", .linux_equiv = "libc:gai_strerror", .status = .THIN_SHIM, .address = @intFromPtr(&shim_gai_strerror) },
        .{ .darwin_symbol = "_htons", .linux_equiv = "libc:htons", .status = .NATIVE_MAPPING, .address = @intFromPtr(&htons) },
        .{ .darwin_symbol = "_ntohl", .linux_equiv = "libc:ntohl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ntohl) },
        .{ .darwin_symbol = "_ntohs", .linux_equiv = "libc:ntohs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ntohs) },
        .{ .darwin_symbol = "_h_errno", .linux_equiv = "data:darwin_h_errno", .status = .REIMPLEMENTED, .address = @intFromPtr(&darwin_h_errno) },
        .{ .darwin_symbol = "_posix_spawnattr_setbinpref_np", .linux_equiv = "stub:ok(x86_64 only)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_setbinpref) },
        .{ .darwin_symbol = "_endgrent", .linux_equiv = "libc:endgrent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&endgrent) },
        .{ .darwin_symbol = "_setgrent", .linux_equiv = "libc:setgrent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setgrent) },
        .{ .darwin_symbol = "_getgrent", .linux_equiv = "libc:getgrent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgrent) },
        .{ .darwin_symbol = "_endutxent", .linux_equiv = "libc:endutxent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&endutxent) },
        .{ .darwin_symbol = "_setutxent", .linux_equiv = "libc:setutxent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setutxent) },
        .{ .darwin_symbol = "_getutxent", .linux_equiv = "libc:getutxent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getutxent) },
        .{ .darwin_symbol = "_utmpxname", .linux_equiv = "libc:utmpxname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&utmpxname) },
        .{ .darwin_symbol = "_mkfifo", .linux_equiv = "libc:mkfifo", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mkfifo) },
        .{ .darwin_symbol = "_mkfifoat", .linux_equiv = "libc:mkfifoat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mkfifoat) },
        .{ .darwin_symbol = "_mknodat", .linux_equiv = "libc:mknodat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mknodat) },
        .{ .darwin_symbol = "_mknod", .linux_equiv = "libc:mknod", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mknod) },
        .{ .darwin_symbol = "_sigdelset", .linux_equiv = "reimplemented:Darwin u32 sigset", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigdelset) },
        .{ .darwin_symbol = "_sigsuspend", .linux_equiv = "libc:sigsuspend(Darwin sigset)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sigsuspend) },
        .{ .darwin_symbol = "_lchown", .linux_equiv = "libc:lchown", .status = .NATIVE_MAPPING, .address = @intFromPtr(&lchown) },
        .{ .darwin_symbol = "_sync", .linux_equiv = "libc:sync", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sync) },
        .{ .darwin_symbol = "_strtod_l", .linux_equiv = "reimplemented:strtod(ignore locale)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strtod_l) },
        .{ .darwin_symbol = "_strtold_l", .linux_equiv = "reimplemented:strtold(ignore locale)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strtold_l) },
        .{ .darwin_symbol = "_lchmod", .linux_equiv = "stub:ENOTSUP", .status = .THIN_SHIM, .address = @intFromPtr(&shim_lchmod) },
        .{ .darwin_symbol = "_renameatx_np", .linux_equiv = "reimplemented:renameat", .status = .THIN_SHIM, .address = @intFromPtr(&shim_renameatx_np) },
        .{ .darwin_symbol = "_fclonefileat", .linux_equiv = "stub:ENOTSUP", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fclonefileat) },
        .{ .darwin_symbol = "_acl_get_fd_np", .linux_equiv = "stub:null (no POSIX ACLs)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_acl_get_null) },
        .{ .darwin_symbol = "_acl_get_link_np", .linux_equiv = "stub:null (no POSIX ACLs)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_acl_get_null) },
        .{ .darwin_symbol = "_dladdr", .linux_equiv = "custom:guests have no host module info", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dladdr) },
        .{ .darwin_symbol = "_getcontext", .linux_equiv = "stub:-1 (no ucontext)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getcontext) },
        .{ .darwin_symbol = "_setcontext", .linux_equiv = "stub:-1 (no ucontext)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setcontext) },
        .{ .darwin_symbol = "_makecontext", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_makecontext) },
        .{ .darwin_symbol = "_mlock", .linux_equiv = "libc:mlock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mlock) },
        .{ .darwin_symbol = "_munlock", .linux_equiv = "libc:munlock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&munlock) },
        .{ .darwin_symbol = "_link", .linux_equiv = "libc:link", .status = .NATIVE_MAPPING, .address = @intFromPtr(&link) },
        .{ .darwin_symbol = "_strtoumax", .linux_equiv = "libc:strtoumax", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtoumax) },
        .{ .darwin_symbol = "_pthread_exit", .linux_equiv = "libc:pthread_exit", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_exit) },
        .{ .darwin_symbol = "_pthread_key_delete", .linux_equiv = "libc:pthread_key_delete", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_key_delete) },
        .{ .darwin_symbol = "_pthread_setcancelstate", .linux_equiv = "libc:pthread_setcancelstate", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_setcancelstate) },
        .{ .darwin_symbol = "_statvfs", .linux_equiv = "libc:statvfs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&statvfs) },
        .{ .darwin_symbol = "_fscanf", .linux_equiv = "libc:vfscanf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fscanf) },
        .{ .darwin_symbol = "_FSEventStreamCreate", .linux_equiv = "stub:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_create) },
        .{ .darwin_symbol = "_FSEventStreamInvalidate", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_noop_ptr) },
        .{ .darwin_symbol = "_FSEventStreamRelease", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_noop_ptr) },
        .{ .darwin_symbol = "_FSEventStreamSetDispatchQueue", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_set_queue) },
        .{ .darwin_symbol = "_FSEventStreamStart", .linux_equiv = "stub:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_start) },
        .{ .darwin_symbol = "_FSEventStreamStop", .linux_equiv = "stub:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsevent_stop) },
        .{ .darwin_symbol = "_getservbyname", .linux_equiv = "libc:getservbyname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getservbyname) },
        .{ .darwin_symbol = "_getservbyport", .linux_equiv = "libc:getservbyport", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getservbyport) },
        .{ .darwin_symbol = "_getprotobyname", .linux_equiv = "libc:getprotobyname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getprotobyname) },
        .{ .darwin_symbol = "_getprotobynumber", .linux_equiv = "libc:getprotobynumber", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getprotobynumber) },
        .{ .darwin_symbol = "_if_indextoname", .linux_equiv = "libc:if_indextoname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_indextoname) },
        .{ .darwin_symbol = "_if_nametoindex", .linux_equiv = "libc:if_nametoindex", .status = .NATIVE_MAPPING, .address = @intFromPtr(&if_nametoindex) },
        .{ .darwin_symbol = "_notify_register_dispatch", .linux_equiv = "stub:ok(no events)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_register_dispatch) },
        .{ .darwin_symbol = "_notify_register_check", .linux_equiv = "stub:ok(no events)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_register_check) },
        .{ .darwin_symbol = "_notify_cancel", .linux_equiv = "stub:ok", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_cancel) },
        .{ .darwin_symbol = "_notify_get_state", .linux_equiv = "stub:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_get_state) },
        .{ .darwin_symbol = "_notify_set_state", .linux_equiv = "stub:ok", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_set_state) },
        .{ .darwin_symbol = "_notify_register_file_descriptor", .linux_equiv = "stub:pipe(no events)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_notify_register_file_descriptor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEE6sentryC1ERS3_b", .linux_equiv = "libcxx:istream_sentry(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_istream_sentry_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEE6sentryC2ERS3_b", .linux_equiv = "libcxx:istream_sentry(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_istream_sentry_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEE6sentryD1Ev", .linux_equiv = "libcxx:istream_sentry(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_istream_sentry_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEE6sentryD2Ev", .linux_equiv = "libcxx:istream_sentry(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_istream_sentry_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEED1Ev", .linux_equiv = "libcxx:istream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__113basic_istreamIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:istream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEED1Ev", .linux_equiv = "libcxx:ostream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEED2Ev", .linux_equiv = "libcxx:ostream_dtor(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.noop) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEE5writeEPKcl", .linux_equiv = "libcxx:ostream_write(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_put) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEi", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEj", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEl", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEm", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEc", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEb", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEPKc", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEPKvm", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsERKNS_12basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsESt9nullptr_t", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEt", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__113basic_ostreamIcNS_11char_traitsIcEEElsEs", .linux_equiv = "libcxx:ostream<<(inert)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_ostream_self) },
        .{ .darwin_symbol = "__ZNSt3__16chrono12steady_clock3nowEv", .linux_equiv = "libcxx:steady_clock_now(monotonic ns)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_steady_clock_now) },
        .{ .darwin_symbol = "__ZNSt3__113random_deviceC1ERKNS_12basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:random_device_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_random_device_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113random_deviceC2ERKNS_12basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEE", .linux_equiv = "libcxx:random_device_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_random_device_ctor) },
        .{ .darwin_symbol = "__ZNSt3__113random_deviceD1Ev", .linux_equiv = "libcxx:random_device_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_random_device_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113random_deviceD2Ev", .linux_equiv = "libcxx:random_device_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_random_device_dtor) },
        .{ .darwin_symbol = "__ZNSt3__113random_deviceclEv", .linux_equiv = "libcxx:random_device(getrandom)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_random_device_call) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEE6assignEPKc", .linux_equiv = "libcxx:string_assign", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_assign_cstr) },
        .{ .darwin_symbol = "__ZNSt3__112basic_stringIcNS_11char_traitsIcEENS_9allocatorIcEEEC2ERKS5_mmRKS4_", .linux_equiv = "libcxx:string_substr_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_string_ctor_substr) },
        .{ .darwin_symbol = "__ZNSt3__15mutex4lockEv", .linux_equiv = "libcxx:mutex_lock", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_mutex_lock) },
        .{ .darwin_symbol = "__ZNSt3__15mutex6unlockEv", .linux_equiv = "libcxx:mutex_unlock", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_mutex_unlock) },
        .{ .darwin_symbol = "__ZNSt3__15mutexD1Ev", .linux_equiv = "libcxx:mutex_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_mutex_dtor) },
        .{ .darwin_symbol = "__ZNSt3__118condition_variable4waitERNS_11unique_lockINS_5mutexEEE", .linux_equiv = "libcxx:cv_wait", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cv_wait) },
        .{ .darwin_symbol = "__ZNSt3__118condition_variable10notify_oneEv", .linux_equiv = "libcxx:cv_notify_one", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cv_notify_one) },
        .{ .darwin_symbol = "__ZNSt3__118condition_variable10notify_allEv", .linux_equiv = "libcxx:cv_notify_all", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cv_notify_all) },
        .{ .darwin_symbol = "__ZNSt3__118condition_variableD1Ev", .linux_equiv = "libcxx:cv_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cv_dtor) },
        .{ .darwin_symbol = "__ZNSt3__16thread4joinEv", .linux_equiv = "libcxx:thread_join", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_join) },
        .{ .darwin_symbol = "__ZNSt3__16threadD1Ev", .linux_equiv = "libcxx:thread_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_dtor) },
        .{ .darwin_symbol = "__ZNSt3__16thread20hardware_concurrencyEv", .linux_equiv = "libcxx:thread_hw_concurrency", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_hardware_concurrency) },
        .{ .darwin_symbol = "__ZNSt3__115__thread_structC1Ev", .linux_equiv = "libcxx:thread_struct_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_struct_ctor) },
        .{ .darwin_symbol = "__ZNSt3__115__thread_structD1Ev", .linux_equiv = "libcxx:thread_struct_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_struct_dtor) },
        .{ .darwin_symbol = "__ZNSt3__119__thread_local_dataEv", .linux_equiv = "libcxx:thread_local_data", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_thread_local_data) },
        .{ .darwin_symbol = "__ZNSt3__119__shared_weak_count14__release_weakEv", .linux_equiv = "libcxx:shared_weak_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_shared_weak_count_release_weak) },
        .{ .darwin_symbol = "__ZNSt3__119__shared_weak_countD2Ev", .linux_equiv = "libcxx:shared_weak_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_shared_weak_count_dtor) },
        .{ .darwin_symbol = "__ZNKSt3__119__shared_weak_count13__get_deleterERKSt9type_info", .linux_equiv = "libcxx:shared_weak_get_deleter", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_shared_weak_count_get_deleter) },
        .{ .darwin_symbol = "__ZNSt3__16chrono12system_clock3nowEv", .linux_equiv = "libcxx:system_clock_now", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_system_clock_now) },
        .{ .darwin_symbol = "__ZNSt3__115system_categoryEv", .linux_equiv = "libcxx:system_category", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_system_category) },
        .{ .darwin_symbol = "__ZNSt3__116generic_categoryEv", .linux_equiv = "libcxx:generic_category", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_generic_category) },
        .{ .darwin_symbol = "__ZNSt3__120__throw_system_errorEiPKc", .linux_equiv = "libcxx:throw_system_error", .status = .THIN_SHIM, .address = @intFromPtr(&libcxx.shim_throw_system_error) },
        .{ .darwin_symbol = "__ZSt9terminatev", .linux_equiv = "libcxx:terminate", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_terminate) },
        .{ .darwin_symbol = "__ZNSt9exceptionD2Ev", .linux_equiv = "libcxx:exception_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNKSt9exception4whatEv", .linux_equiv = "libcxx:exception_what", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_what) },
        .{ .darwin_symbol = "__ZNSt11logic_errorC1EPKc", .linux_equiv = "libcxx:logic_error_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_logic_error_ctor) },
        .{ .darwin_symbol = "__ZNSt11logic_errorC2EPKc", .linux_equiv = "libcxx:logic_error_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_logic_error_ctor) },
        .{ .darwin_symbol = "__ZNSt11logic_errorC1ERKNSt3__112basic_stringIcNS0_11char_traitsIcEENS0_9allocatorIcEEEE", .linux_equiv = "libcxx:logic_error_ctor_str", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_logic_error_ctor_str) },
        .{ .darwin_symbol = "__ZNSt11logic_errorC2ERKNSt3__112basic_stringIcNS0_11char_traitsIcEENS0_9allocatorIcEEEE", .linux_equiv = "libcxx:logic_error_ctor_str", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_logic_error_ctor_str) },
        .{ .darwin_symbol = "__ZNSt11logic_errorD1Ev", .linux_equiv = "libcxx:logic_error_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt11logic_errorD2Ev", .linux_equiv = "libcxx:logic_error_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorC1EPKc", .linux_equiv = "libcxx:runtime_error_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_runtime_error_ctor) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorC2EPKc", .linux_equiv = "libcxx:runtime_error_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_runtime_error_ctor) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorC1ERKNSt3__112basic_stringIcNS0_11char_traitsIcEENS0_9allocatorIcEEEE", .linux_equiv = "libcxx:runtime_error_ctor_str", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_runtime_error_ctor_str) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorC2ERKNSt3__112basic_stringIcNS0_11char_traitsIcEENS0_9allocatorIcEEEE", .linux_equiv = "libcxx:runtime_error_ctor_str", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_runtime_error_ctor_str) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorD1Ev", .linux_equiv = "libcxx:runtime_error_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt13runtime_errorD2Ev", .linux_equiv = "libcxx:runtime_error_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt12out_of_rangeD1Ev", .linux_equiv = "libcxx:out_of_range_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt12length_errorD1Ev", .linux_equiv = "libcxx:length_error_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt16invalid_argumentD1Ev", .linux_equiv = "libcxx:invalid_argument_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt9bad_allocC1Ev", .linux_equiv = "libcxx:bad_alloc_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_bad_alloc_ctor) },
        .{ .darwin_symbol = "__ZNSt9bad_allocD1Ev", .linux_equiv = "libcxx:bad_alloc_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZNSt20bad_array_new_lengthC1Ev", .linux_equiv = "libcxx:bad_array_new_length_ctor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_bad_array_new_length_ctor) },
        .{ .darwin_symbol = "__ZNSt20bad_array_new_lengthD1Ev", .linux_equiv = "libcxx:bad_array_new_length_dtor", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_exception_dtor) },
        .{ .darwin_symbol = "__ZTVSt13runtime_error", .linux_equiv = "libcxx:vtable_runtime_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_runtime_error) },
        .{ .darwin_symbol = "__ZTVSt11logic_error", .linux_equiv = "libcxx:vtable_logic_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_logic_error) },
        .{ .darwin_symbol = "__ZTVSt12out_of_range", .linux_equiv = "libcxx:vtable_out_of_range", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_out_of_range) },
        .{ .darwin_symbol = "__ZTVSt12length_error", .linux_equiv = "libcxx:vtable_length_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_length_error) },
        .{ .darwin_symbol = "__ZTVSt16invalid_argument", .linux_equiv = "libcxx:vtable_invalid_argument", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_invalid_argument) },
        .{ .darwin_symbol = "__ZTVSt9bad_alloc", .linux_equiv = "libcxx:vtable_bad_alloc", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_bad_alloc) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv117__class_type_infoE", .linux_equiv = "libcxx:vtable_class_ti", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_class_type_info) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv120__si_class_type_infoE", .linux_equiv = "libcxx:vtable_si_class_ti", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_si_class_type_info) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv121__vmi_class_type_infoE", .linux_equiv = "libcxx:vtable_vmi_class_ti", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_vmi_class_type_info) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv123__fundamental_type_infoE", .linux_equiv = "libcxx:vtable_fundamental_ti", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_fundamental_type_info) },
        .{ .darwin_symbol = "__ZTVN10__cxxabiv119__pointer_type_infoE", .linux_equiv = "libcxx:vtable_pointer_ti", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.vtable_pointer_type_info) },
        .{ .darwin_symbol = "__ZTISt9exception", .linux_equiv = "libcxx:ti_exception", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_exception) },
        .{ .darwin_symbol = "__ZTISt11logic_error", .linux_equiv = "libcxx:ti_logic_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_logic_error) },
        .{ .darwin_symbol = "__ZTISt13runtime_error", .linux_equiv = "libcxx:ti_runtime_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_runtime_error) },
        .{ .darwin_symbol = "__ZTINSt3__119__shared_weak_countE", .linux_equiv = "libcxx:ti_shared_weak_count", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_shared_weak_count) },
        .{ .darwin_symbol = "__ZTISt12out_of_range", .linux_equiv = "libcxx:ti_out_of_range", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_out_of_range) },
        .{ .darwin_symbol = "__ZTISt12length_error", .linux_equiv = "libcxx:ti_length_error", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_length_error) },
        .{ .darwin_symbol = "__ZTISt16invalid_argument", .linux_equiv = "libcxx:ti_invalid_argument", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_invalid_argument) },
        .{ .darwin_symbol = "__ZTISt9bad_alloc", .linux_equiv = "libcxx:ti_bad_alloc", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_bad_alloc) },
        .{ .darwin_symbol = "__ZTISt20bad_array_new_length", .linux_equiv = "libcxx:ti_bad_array_new_length", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_bad_array_new_length) },
        .{ .darwin_symbol = "__ZTIi", .linux_equiv = "libcxx:ti_int", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_int) },
        .{ .darwin_symbol = "__ZTIc", .linux_equiv = "libcxx:ti_char", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_char) },
        .{ .darwin_symbol = "__ZTIl", .linux_equiv = "libcxx:ti_long", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_long) },
        .{ .darwin_symbol = "__ZTId", .linux_equiv = "libcxx:ti_double", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_double) },
        .{ .darwin_symbol = "__ZTIPKc", .linux_equiv = "libcxx:ti_cstr", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.ti_cstr) },
        .{ .darwin_symbol = "__ZSt18uncaught_exceptionv", .linux_equiv = "libcxx:uncaught_exception", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_uncaught_exception) },
        .{ .darwin_symbol = "__ZSt19uncaught_exceptionsv", .linux_equiv = "libcxx:uncaught_exceptions", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_uncaught_exceptions) },
        .{ .darwin_symbol = "___cxa_get_globals", .linux_equiv = "libcxxabi:cxa_get_globals", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_get_globals) },
        .{ .darwin_symbol = "___cxa_get_globals_fast", .linux_equiv = "libcxxabi:cxa_get_globals_fast", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_get_globals_fast) },
        .{ .darwin_symbol = "___cxa_current_exception_type", .linux_equiv = "libcxxabi:cxa_current_exc_type", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_current_exception_type) },
        .{ .darwin_symbol = "___cxa_call_terminate", .linux_equiv = "libcxxabi:cxa_call_terminate", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_call_terminate) },
        .{ .darwin_symbol = "___cxa_allocate_exception", .linux_equiv = "libcxxabi:cxa_alloc_exc", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_allocate_exception) },
        .{ .darwin_symbol = "___cxa_free_exception", .linux_equiv = "libcxxabi:cxa_free_exc", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_free_exception) },
        .{ .darwin_symbol = "___cxa_throw", .linux_equiv = "libcxxabi:cxa_throw(compact_unwind)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_throw) },
        .{ .darwin_symbol = "___cxa_begin_catch", .linux_equiv = "libcxxabi:cxa_begin_catch", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_begin_catch) },
        .{ .darwin_symbol = "___cxa_end_catch", .linux_equiv = "libcxxabi:cxa_end_catch", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_end_catch) },
        .{ .darwin_symbol = "___cxa_rethrow", .linux_equiv = "libcxxabi:cxa_rethrow(compact_unwind)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_cxa_rethrow) },
        .{ .darwin_symbol = "___gxx_personality_v0", .linux_equiv = "libcxxabi:personality_v0(lsda)", .status = .REIMPLEMENTED, .address = @intFromPtr(&libcxx.shim_gxx_personality_v0) },
        .{ .darwin_symbol = "__Unwind_Resume", .linux_equiv = "libunwind:resume(compact_unwind)", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_resume) },
        .{ .darwin_symbol = "__Unwind_RaiseException", .linux_equiv = "libunwind:raise(compact_unwind)", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_raise_exception) },
        .{ .darwin_symbol = "__Unwind_DeleteException", .linux_equiv = "libunwind:delete_exception", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_delete_exception) },
        .{ .darwin_symbol = "__Unwind_GetIP", .linux_equiv = "libunwind:get_ip", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_ip) },
        .{ .darwin_symbol = "__Unwind_SetIP", .linux_equiv = "libunwind:set_ip", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_set_ip) },
        .{ .darwin_symbol = "__Unwind_GetGR", .linux_equiv = "libunwind:get_gr", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_gr) },
        .{ .darwin_symbol = "__Unwind_SetGR", .linux_equiv = "libunwind:set_gr", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_set_gr) },
        .{ .darwin_symbol = "__Unwind_GetLanguageSpecificData", .linux_equiv = "libunwind:get_lsda", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_lsda) },
        .{ .darwin_symbol = "__Unwind_GetRegionStart", .linux_equiv = "libunwind:get_region_start", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_region_start) },
        .{ .darwin_symbol = "__Unwind_GetDataRelBase", .linux_equiv = "libunwind:get_data_rel_base", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_data_rel_base) },
        .{ .darwin_symbol = "__Unwind_GetTextRelBase", .linux_equiv = "libunwind:get_text_rel_base", .status = .REIMPLEMENTED, .address = @intFromPtr(&unwind_shim.shim_unwind_get_text_rel_base) },
        .{ .darwin_symbol = "_aligned_alloc", .linux_equiv = "libc:posix_memalign", .status = .THIN_SHIM, .address = @intFromPtr(&shim_aligned_alloc) },
        .{ .darwin_symbol = "_pthread_mach_thread_np", .linux_equiv = "reimplemented:mach_thread_id", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_pthread_mach_thread_np) },
        .{ .darwin_symbol = "_fchmod", .linux_equiv = "libc:fchmod", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fchmod) },
        .{ .darwin_symbol = "_fchown", .linux_equiv = "libc:fchown", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fchown) },
        .{ .darwin_symbol = "_utime", .linux_equiv = "libc:utime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&utime) },
        .{ .darwin_symbol = "_signal", .linux_equiv = "libc:signal(mapped_sig)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_signal) },
        .{ .darwin_symbol = "_raise", .linux_equiv = "libc:raise(mapped_sig)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_raise) },
        .{ .darwin_symbol = "_fcntl", .linux_equiv = "libc:fcntl(mapped_cmd)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fcntl) },
        .{ .darwin_symbol = "_pathconf", .linux_equiv = "libc:pathconf(mapped_pc)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pathconf) },
        .{ .darwin_symbol = "___assert_rtn", .linux_equiv = "reimplemented:assert_rtn", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_assert_rtn) },
        .{ .darwin_symbol = "___toupper", .linux_equiv = "reimplemented:toupper", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_toupper) },
        .{ .darwin_symbol = "_memset_pattern16", .linux_equiv = "reimplemented:memset_pattern16", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_memset_pattern16) },
        .{ .darwin_symbol = "_gettimeofday", .linux_equiv = "libc:gettimeofday->DarwinTimeval", .status = .THIN_SHIM, .address = @intFromPtr(&shim_gettimeofday) },
        .{ .darwin_symbol = "_localtime_r", .linux_equiv = "libc:localtime_r", .status = .NATIVE_MAPPING, .address = @intFromPtr(&localtime_r) },
        .{ .darwin_symbol = "_gmtime_r", .linux_equiv = "libc:gmtime_r", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gmtime_r) },
        .{ .darwin_symbol = "_gmtime", .linux_equiv = "libc:gmtime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gmtime) },
        .{ .darwin_symbol = "_mktime", .linux_equiv = "libc:mktime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mktime) },
        .{ .darwin_symbol = "_timegm", .linux_equiv = "libc:timegm", .status = .NATIVE_MAPPING, .address = @intFromPtr(&timegm) },
        .{ .darwin_symbol = "_strptime", .linux_equiv = "libc:strptime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strptime) },
        .{ .darwin_symbol = "_pthread_once", .linux_equiv = "reimplemented:pthread_once_darwin", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_pthread_once) },
        .{ .darwin_symbol = "_pthread_key_create", .linux_equiv = "libpthread:pthread_key_create(64b)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_key_create) },
        .{ .darwin_symbol = "_pthread_getspecific", .linux_equiv = "libpthread:pthread_getspecific", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_getspecific) },
        .{ .darwin_symbol = "_pthread_setspecific", .linux_equiv = "libpthread:pthread_setspecific", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_setspecific) },
        .{ .darwin_symbol = "__tlv_bootstrap", .linux_equiv = "reimplemented:macho_tlv (preserves caller regs)", .status = .REIMPLEMENTED, .address = @intFromPtr(&tlv_bootstrap_preserve) },
        .{ .darwin_symbol = "_environ", .linux_equiv = "data:guest envp block", .status = .REIMPLEMENTED, .address = @intFromPtr(&guest_environ_var) },
        .{ .darwin_symbol = "_dup", .linux_equiv = "libc:dup", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dup) },
        .{ .darwin_symbol = "_pipe", .linux_equiv = "libc:pipe", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pipe) },
        .{ .darwin_symbol = "_fork", .linux_equiv = "libc:fork", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fork) },
        .{ .darwin_symbol = "_wait", .linux_equiv = "libc:wait", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wait) },
        .{ .darwin_symbol = "_system", .linux_equiv = "libc:system", .status = .NATIVE_MAPPING, .address = @intFromPtr(&system) },
        .{ .darwin_symbol = "_random", .linux_equiv = "libc:random", .status = .NATIVE_MAPPING, .address = @intFromPtr(&random) },
        .{ .darwin_symbol = "_srandom", .linux_equiv = "libc:srandom", .status = .NATIVE_MAPPING, .address = @intFromPtr(&srandom) },
        .{ .darwin_symbol = "_sin", .linux_equiv = "libm:sin", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sin) },
        .{ .darwin_symbol = "_cos", .linux_equiv = "libm:cos", .status = .NATIVE_MAPPING, .address = @intFromPtr(&cos) },
        .{ .darwin_symbol = "_tan", .linux_equiv = "libm:tan", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tan) },
        .{ .darwin_symbol = "_asin", .linux_equiv = "libm:asin", .status = .NATIVE_MAPPING, .address = @intFromPtr(&asin) },
        .{ .darwin_symbol = "_acos", .linux_equiv = "libm:acos", .status = .NATIVE_MAPPING, .address = @intFromPtr(&acos) },
        .{ .darwin_symbol = "_atan", .linux_equiv = "libm:atan", .status = .NATIVE_MAPPING, .address = @intFromPtr(&atan) },
        .{ .darwin_symbol = "_atan2", .linux_equiv = "libm:atan2", .status = .NATIVE_MAPPING, .address = @intFromPtr(&atan2) },
        .{ .darwin_symbol = "_sinh", .linux_equiv = "libm:sinh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sinh) },
        .{ .darwin_symbol = "_cosh", .linux_equiv = "libm:cosh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&cosh) },
        .{ .darwin_symbol = "_tanh", .linux_equiv = "libm:tanh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tanh) },
        .{ .darwin_symbol = "_asinh", .linux_equiv = "libm:asinh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&asinh) },
        .{ .darwin_symbol = "_acosh", .linux_equiv = "libm:acosh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&acosh) },
        .{ .darwin_symbol = "_atanh", .linux_equiv = "libm:atanh", .status = .NATIVE_MAPPING, .address = @intFromPtr(&atanh) },
        .{ .darwin_symbol = "_exp", .linux_equiv = "libm:exp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&exp) },
        .{ .darwin_symbol = "_exp2", .linux_equiv = "libm:exp2", .status = .NATIVE_MAPPING, .address = @intFromPtr(&exp2) },
        .{ .darwin_symbol = "_expm1", .linux_equiv = "libm:expm1", .status = .NATIVE_MAPPING, .address = @intFromPtr(&expm1) },
        .{ .darwin_symbol = "___exp10", .linux_equiv = "libm:pow(10,x)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_exp10) },
        .{ .darwin_symbol = "_log", .linux_equiv = "libm:log", .status = .NATIVE_MAPPING, .address = @intFromPtr(&log) },
        .{ .darwin_symbol = "_log2", .linux_equiv = "libm:log2", .status = .NATIVE_MAPPING, .address = @intFromPtr(&log2) },
        .{ .darwin_symbol = "_log10", .linux_equiv = "libm:log10", .status = .NATIVE_MAPPING, .address = @intFromPtr(&log10) },
        .{ .darwin_symbol = "_log1p", .linux_equiv = "libm:log1p", .status = .NATIVE_MAPPING, .address = @intFromPtr(&log1p) },
        .{ .darwin_symbol = "_logb", .linux_equiv = "libm:logb", .status = .NATIVE_MAPPING, .address = @intFromPtr(&logb) },
        .{ .darwin_symbol = "_pow", .linux_equiv = "libm:pow", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pow) },
        .{ .darwin_symbol = "_cbrt", .linux_equiv = "libm:cbrt", .status = .NATIVE_MAPPING, .address = @intFromPtr(&cbrt) },
        .{ .darwin_symbol = "_hypot", .linux_equiv = "libm:hypot", .status = .NATIVE_MAPPING, .address = @intFromPtr(&hypot) },
        .{ .darwin_symbol = "_fmod", .linux_equiv = "libm:fmod", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fmod) },
        .{ .darwin_symbol = "_remainder", .linux_equiv = "libm:remainder", .status = .NATIVE_MAPPING, .address = @intFromPtr(&remainder) },
        .{ .darwin_symbol = "_fma", .linux_equiv = "libm:fma", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fma) },
        .{ .darwin_symbol = "_fdim", .linux_equiv = "libm:fdim", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fdim) },
        .{ .darwin_symbol = "_frexp", .linux_equiv = "libm:frexp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&frexp) },
        .{ .darwin_symbol = "_ldexp", .linux_equiv = "libm:ldexp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ldexp) },
        .{ .darwin_symbol = "_modf", .linux_equiv = "libm:modf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&modf) },
        .{ .darwin_symbol = "_erf", .linux_equiv = "libm:erf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&erf) },
        .{ .darwin_symbol = "_erfc", .linux_equiv = "libm:erfc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&erfc) },
        .{ .darwin_symbol = "_lgamma", .linux_equiv = "libm:lgamma", .status = .NATIVE_MAPPING, .address = @intFromPtr(&lgamma) },
        .{ .darwin_symbol = "_lgamma_r", .linux_equiv = "libm:lgamma_r", .status = .NATIVE_MAPPING, .address = @intFromPtr(&lgamma_r) },
        .{ .darwin_symbol = "_tgamma", .linux_equiv = "libm:tgamma", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tgamma) },
        .{ .darwin_symbol = "_j0", .linux_equiv = "libm:j0", .status = .NATIVE_MAPPING, .address = @intFromPtr(&j0) },
        .{ .darwin_symbol = "_j1", .linux_equiv = "libm:j1", .status = .NATIVE_MAPPING, .address = @intFromPtr(&j1) },
        .{ .darwin_symbol = "_jn", .linux_equiv = "libm:jn", .status = .NATIVE_MAPPING, .address = @intFromPtr(&jn) },
        .{ .darwin_symbol = "_y0", .linux_equiv = "libm:y0", .status = .NATIVE_MAPPING, .address = @intFromPtr(&y0) },
        .{ .darwin_symbol = "_y1", .linux_equiv = "libm:y1", .status = .NATIVE_MAPPING, .address = @intFromPtr(&y1) },
        .{ .darwin_symbol = "_yn", .linux_equiv = "libm:yn", .status = .NATIVE_MAPPING, .address = @intFromPtr(&yn) },
        .{ .darwin_symbol = "_nextafter", .linux_equiv = "libm:nextafter", .status = .NATIVE_MAPPING, .address = @intFromPtr(&nextafter) },
        .{ .darwin_symbol = "_nexttoward", .linux_equiv = "libm:nexttoward", .status = .NATIVE_MAPPING, .address = @intFromPtr(&nexttoward) },
        .{ .darwin_symbol = "_scalbln", .linux_equiv = "libm:scalbln", .status = .NATIVE_MAPPING, .address = @intFromPtr(&scalbln) },
        .{ .darwin_symbol = "_scalb", .linux_equiv = "libm:scalb", .status = .NATIVE_MAPPING, .address = @intFromPtr(&scalb) },
        .{ .darwin_symbol = "_fclose", .linux_equiv = "libc:fclose(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fclose) },
        .{ .darwin_symbol = "_fread", .linux_equiv = "libc:fread(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fread) },
        .{ .darwin_symbol = "_fwrite", .linux_equiv = "libc:fwrite(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fwrite) },
        .{ .darwin_symbol = "_fflush", .linux_equiv = "libc:fflush(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fflush) },
        .{ .darwin_symbol = "_fseek", .linux_equiv = "libc:fseek(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fseek) },
        .{ .darwin_symbol = "_ftell", .linux_equiv = "libc:ftell(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ftell) },
        .{ .darwin_symbol = "_fgets", .linux_equiv = "libc:fgets(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgets) },
        .{ .darwin_symbol = "_isatty", .linux_equiv = "libc:isatty", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isatty) },
        .{ .darwin_symbol = "_access", .linux_equiv = "libc:access(brew paths)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_access_brew) },
        .{ .darwin_symbol = "_getcwd", .linux_equiv = "libc:getcwd", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getcwd) },
        .{ .darwin_symbol = "_chdir", .linux_equiv = "libc:chdir", .status = .NATIVE_MAPPING, .address = @intFromPtr(&chdir) },
        .{ .darwin_symbol = "_unlink", .linux_equiv = "libc:unlink", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unlink) },
        .{ .darwin_symbol = "_setenv", .linux_equiv = "reimplemented:guest env store", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_setenv) },
        .{ .darwin_symbol = "_unsetenv", .linux_equiv = "reimplemented:guest env store", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_unsetenv) },
        .{ .darwin_symbol = "_usleep", .linux_equiv = "libc:usleep", .status = .THIN_SHIM, .address = @intFromPtr(&shim_usleep) },
        .{ .darwin_symbol = "_sleep", .linux_equiv = "libc:sleep", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sleep) },
        .{ .darwin_symbol = "_arc4random", .linux_equiv = "linux:getrandom", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_arc4random) },
        .{ .darwin_symbol = "_arc4random_buf", .linux_equiv = "linux:getrandom", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_arc4random_buf) },
        .{ .darwin_symbol = "_sysctlbyname", .linux_equiv = "reimplemented:hw.ncpu/pagesize/memsize", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sysctlbyname) },
        .{ .darwin_symbol = "__NSGetArgc", .linux_equiv = "runtime:argc", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_NSGetArgc) },
        .{ .darwin_symbol = "__NSGetArgv", .linux_equiv = "runtime:argv", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_NSGetArgv) },
        .{ .darwin_symbol = "___strncpy_chk", .linux_equiv = "libc:__strncpy_chk", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strncpy_chk) },
        .{ .darwin_symbol = "___strncat_chk", .linux_equiv = "libc:__strncat_chk", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strncat_chk) },
        .{ .darwin_symbol = "__NSGetEnviron", .linux_equiv = "runtime:environ", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_NSGetEnviron) },
        .{ .darwin_symbol = "_basename", .linux_equiv = "libc:basename", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_basename) },
        .{ .darwin_symbol = "_endpwent", .linux_equiv = "libc:endpwent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_endpwent) },
        .{ .darwin_symbol = "_setpwent", .linux_equiv = "libc:setpwent", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_setpwent) },
        .{ .darwin_symbol = "_getpwent", .linux_equiv = "libc:getpwent(mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpwent) },
        .{ .darwin_symbol = "__Unwind_Backtrace", .linux_equiv = "reimplemented:no-frames", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_backtrace) },
        .{ .darwin_symbol = "__Unwind_GetCFA", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_uptr) },
        .{ .darwin_symbol = "__Unwind_GetIP", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_uptr) },
        .{ .darwin_symbol = "__Unwind_GetRegionStart", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_uptr) },
        .{ .darwin_symbol = "__Unwind_GetDataRelBase", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_uptr) },
        .{ .darwin_symbol = "__Unwind_GetTextRelBase", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_uptr) },
        .{ .darwin_symbol = "__Unwind_SetIP", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_set_uptr) },
        .{ .darwin_symbol = "__Unwind_GetGR", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_gr) },
        .{ .darwin_symbol = "__Unwind_SetGR", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_set_gr) },
        .{ .darwin_symbol = "__Unwind_GetLanguageSpecificData", .linux_equiv = "reimplemented:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_ptr) },
        .{ .darwin_symbol = "__Unwind_FindEnclosingFunction", .linux_equiv = "reimplemented:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_ptr) },
        .{ .darwin_symbol = "_execlp", .linux_equiv = "libc:execlp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&execlp) },
        .{ .darwin_symbol = "__Unwind_GetIPInfo", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_unwind_get_ip_info) },
        .{ .darwin_symbol = "_faccessat", .linux_equiv = "libc:faccessat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_faccessat) },
        .{ .darwin_symbol = "_fchmodat", .linux_equiv = "libc:fchmodat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fchmodat) },
        .{ .darwin_symbol = "_linkat", .linux_equiv = "libc:linkat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_linkat) },
        .{ .darwin_symbol = "_mkdirat", .linux_equiv = "libc:mkdirat", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mkdirat) },
        .{ .darwin_symbol = "_renameat", .linux_equiv = "libc:renameat", .status = .THIN_SHIM, .address = @intFromPtr(&shim_renameat) },
        .{ .darwin_symbol = "_symlinkat", .linux_equiv = "libc:symlinkat", .status = .THIN_SHIM, .address = @intFromPtr(&shim_symlinkat) },
        .{ .darwin_symbol = "_fchownat", .linux_equiv = "libc:fchownat(AT_* translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fchownat) },
        .{ .darwin_symbol = "_fpathconf", .linux_equiv = "libc:fpathconf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_fpathconf) },
        .{ .darwin_symbol = "_creat", .linux_equiv = "libc:creat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&creat) },
        .{ .darwin_symbol = "_poll", .linux_equiv = "libc:poll(pollfd 8B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&poll) },
        .{ .darwin_symbol = "_strsignal", .linux_equiv = "libc:strsignal", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strsignal) },
        .{ .darwin_symbol = "_ttyname", .linux_equiv = "libc:ttyname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ttyname) },
        .{ .darwin_symbol = "_uname", .linux_equiv = "libc:uname(DarwinUtsname 5x256)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_uname) },
        .{ .darwin_symbol = "_getpgrp", .linux_equiv = "libc:getpgrp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getpgrp) },
        .{ .darwin_symbol = "_tcgetpgrp", .linux_equiv = "libc:tcgetpgrp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tcgetpgrp) },
        .{ .darwin_symbol = "_tcsetpgrp", .linux_equiv = "libc:tcsetpgrp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tcsetpgrp) },
        .{ .darwin_symbol = "_mblen", .linux_equiv = "libc:mblen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mblen) },
        .{ .darwin_symbol = "_mbtowc", .linux_equiv = "libc:mbtowc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbtowc) },
        .{ .darwin_symbol = "_wctomb", .linux_equiv = "libc:wctomb", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wctomb) },
        .{ .darwin_symbol = "_mbstowcs", .linux_equiv = "libc:mbstowcs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbstowcs) },
        .{ .darwin_symbol = "_wcstombs", .linux_equiv = "libc:wcstombs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcstombs) },
        .{ .darwin_symbol = "_btowc", .linux_equiv = "libc:btowc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&btowc) },
        .{ .darwin_symbol = "_select$DARWIN_EXTSN", .linux_equiv = "libc:select(fd_set 128B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&select) },
        .{ .darwin_symbol = "_select$1050", .linux_equiv = "libc:select(fd_set 128B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&select) },
        .{ .darwin_symbol = "_strncat", .linux_equiv = "libc:strncat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strncat) },
        .{ .darwin_symbol = "_tsearch", .linux_equiv = "libc:tsearch", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tsearch) },
        .{ .darwin_symbol = "_tfind", .linux_equiv = "libc:tfind", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tfind) },
        .{ .darwin_symbol = "_tdelete", .linux_equiv = "libc:tdelete", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tdelete) },
        .{ .darwin_symbol = "_twalk", .linux_equiv = "libc:twalk", .status = .NATIVE_MAPPING, .address = @intFromPtr(&twalk) },
        .{ .darwin_symbol = "_vsscanf", .linux_equiv = "libc:vsscanf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&vsscanf) },
        .{ .darwin_symbol = "_wcsrtombs", .linux_equiv = "libc:wcsrtombs(mbstate 8B < Darwin 128B)", .status = .THIN_SHIM, .address = @intFromPtr(&wcsrtombs) },
        .{ .darwin_symbol = "_wctob", .linux_equiv = "libc:wctob", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wctob) },
        .{ .darwin_symbol = "__tlv_atexit", .linux_equiv = "libc:__cxa_thread_atexit_impl", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tlv_atexit) },
        .{ .darwin_symbol = "___tlv_atexit", .linux_equiv = "reimplemented:atexit queue", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_tlv_atexit) },
        .{ .darwin_symbol = "_getline", .linux_equiv = "libc:getline(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getline) },
        .{ .darwin_symbol = "_getlogin_r", .linux_equiv = "libc:getlogin_r", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_getlogin_r) },
        .{ .darwin_symbol = "_getentropy", .linux_equiv = "libc:getentropy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_getentropy) },
        .{ .darwin_symbol = "_getpwnam_r", .linux_equiv = "libc:getpwnam_r(DarwinPasswd)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpwnam_r) },
        .{ .darwin_symbol = "_getpwnam", .linux_equiv = "libc:getpwnam(DarwinPasswd)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpwnam) },
        .{ .darwin_symbol = "_getlogin", .linux_equiv = "libc:getlogin", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_getlogin) },
        .{ .darwin_symbol = "_getsid", .linux_equiv = "libc:getsid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getsid) },
        .{ .darwin_symbol = "_llround", .linux_equiv = "libc:llround", .status = .NATIVE_MAPPING, .address = @intFromPtr(&llround) },
        .{ .darwin_symbol = "_inet_ntoa", .linux_equiv = "libc:inet_ntoa", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_inet_ntoa) },
        .{ .darwin_symbol = "_getttynam", .linux_equiv = "stub:null", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getttynam) },
        .{ .darwin_symbol = "_proc_pidinfo", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_proc_pidinfo) },
        .{ .darwin_symbol = "_getpwuid_r", .linux_equiv = "libc:getpwuid_r(DarwinPasswd)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpwuid_r) },
        .{ .darwin_symbol = "_mkstemps", .linux_equiv = "libc:mkstemps", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_mkstemps) },
        .{ .darwin_symbol = "_mprotect", .linux_equiv = "libc:mprotect", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_mprotect) },
        .{ .darwin_symbol = "_madvise", .linux_equiv = "libc:madvise(MADV_FREE mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_madvise) },
        .{ .darwin_symbol = "_posix_madvise", .linux_equiv = "libc:posix_madvise", .status = .NATIVE_MAPPING, .address = @intFromPtr(&posix_madvise) },
        .{ .darwin_symbol = "_strcasestr", .linux_equiv = "libc:strcasestr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcasestr) },
        .{ .darwin_symbol = "_strncasecmp", .linux_equiv = "libc:strncasecmp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strncasecmp) },
        .{ .darwin_symbol = "_stpncpy", .linux_equiv = "libc:stpncpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&stpncpy) },
        .{ .darwin_symbol = "_vasprintf", .linux_equiv = "libc:vasprintf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&vasprintf) },
        .{ .darwin_symbol = "_execve", .linux_equiv = "libc:execve(brew paths)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_execve) },
        .{ .darwin_symbol = "_fchdir", .linux_equiv = "libc:fchdir", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fchdir) },
        .{ .darwin_symbol = "_mkdtemp", .linux_equiv = "libc:mkdtemp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mkdtemp) },
        .{ .darwin_symbol = "_getrlimit", .linux_equiv = "libc:getrlimit(rlimit 2x64)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getrlimit) },
        .{ .darwin_symbol = "_getdtablesize", .linux_equiv = "libc:getrlimit(RLIMIT_NOFILE)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getdtablesize) },
        .{ .darwin_symbol = "_issetugid", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_issetugid) },
        .{ .darwin_symbol = "_memset_s", .linux_equiv = "reimplemented:annex-k", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_memset_s) },
        .{ .darwin_symbol = "_setrlimit", .linux_equiv = "libc:setrlimit(rlimit 2x64)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setrlimit) },
        .{ .darwin_symbol = "_bsearch", .linux_equiv = "libc:bsearch", .status = .NATIVE_MAPPING, .address = @intFromPtr(&bsearch) },
        .{ .darwin_symbol = "_newlocale", .linux_equiv = "libc:newlocale", .status = .NATIVE_MAPPING, .address = @intFromPtr(&newlocale) },
        .{ .darwin_symbol = "_freelocale", .linux_equiv = "libc:freelocale", .status = .NATIVE_MAPPING, .address = @intFromPtr(&freelocale) },
        .{ .darwin_symbol = "_querylocale", .linux_equiv = "reimplemented:env-locale", .status = .THIN_SHIM, .address = @intFromPtr(&shim_querylocale) },
        .{ .darwin_symbol = "_mbrlen", .linux_equiv = "libc:mbrlen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbrlen) },
        .{ .darwin_symbol = "_wmemset", .linux_equiv = "libc:wmemset", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wmemset) },
        .{ .darwin_symbol = "_getgid", .linux_equiv = "libc:getgid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgid) },
        .{ .darwin_symbol = "_getegid", .linux_equiv = "libc:getegid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getegid) },
        .{ .darwin_symbol = "_pthread_rwlock_init", .linux_equiv = "libc:pthread_rwlock_init", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rwlock_init) },
        .{ .darwin_symbol = "_pthread_rwlock_destroy", .linux_equiv = "libc:pthread_rwlock_destroy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rwlock_destroy) },
        .{ .darwin_symbol = "_pthread_rwlock_rdlock", .linux_equiv = "libc:pthread_rwlock_rdlock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rwlock_rdlock) },
        .{ .darwin_symbol = "_pthread_rwlock_wrlock", .linux_equiv = "libc:pthread_rwlock_wrlock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rwlock_wrlock) },
        .{ .darwin_symbol = "_pthread_rwlock_unlock", .linux_equiv = "libc:pthread_rwlock_unlock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rwlock_unlock) },
        .{ .darwin_symbol = "_libiconv_set_relocation_prefix", .linux_equiv = "noop:table-based", .status = .THIN_SHIM, .address = @intFromPtr(&shim_libiconv_set_relocation_prefix) },
        .{ .darwin_symbol = "_CFArrayGetCount", .linux_equiv = "corefoundation:array", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFArrayGetCount) },
        .{ .darwin_symbol = "_CFArrayGetValueAtIndex", .linux_equiv = "corefoundation:array", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFArrayGetValueAtIndex) },
        .{ .darwin_symbol = "_CFGetTypeID", .linux_equiv = "corefoundation:typeid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFGetTypeID) },
        .{ .darwin_symbol = "_CFStringGetTypeID", .linux_equiv = "corefoundation:typeid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetTypeID) },
        .{ .darwin_symbol = "_CFStringGetCString", .linux_equiv = "corefoundation:utf8", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetCString) },
        .{ .darwin_symbol = "_CFRelease", .linux_equiv = "corefoundation:refcount", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFRelease) },
        .{ .darwin_symbol = "_CFRetain", .linux_equiv = "corefoundation:refcount", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFRetain) },
        .{ .darwin_symbol = "_CFLocaleCopyPreferredLanguages", .linux_equiv = "corefoundation:env-lang", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFLocaleCopyPreferredLanguages) },
        .{ .darwin_symbol = "_CFPreferencesCopyAppValue", .linux_equiv = "corefoundation:no-prefs(null)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFPreferencesCopyAppValue) },
        .{ .darwin_symbol = "_kCFPreferencesCurrentApplication", .linux_equiv = "data:cf-string", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf.kCFPreferencesCurrentApplicationValue) },
        .{ .darwin_symbol = "_kCFAllocatorDefault", .linux_equiv = "data:cf-null-allocator", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf.kCFAllocatorDefaultValue) },
        .{ .darwin_symbol = "_kCFBooleanTrue", .linux_equiv = "data:cf-boolean", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf.kCFBooleanTrueValue) },
        .{ .darwin_symbol = "_kCFBooleanFalse", .linux_equiv = "data:cf-boolean", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf.kCFBooleanFalseValue) },
        .{ .darwin_symbol = "_kCFTypeArrayCallBacks", .linux_equiv = "data:cf-callbacks(dummy)", .status = .THIN_SHIM, .address = @intFromPtr(&cf.kCFTypeArrayCallBacksValue) },
        .{ .darwin_symbol = "_kCFTypeDictionaryValueCallBacks", .linux_equiv = "data:cf-callbacks(dummy)", .status = .THIN_SHIM, .address = @intFromPtr(&cf.kCFTypeDictionaryValueCallBacksValue) },
        .{ .darwin_symbol = "_kCFCopyStringDictionaryKeyCallBacks", .linux_equiv = "data:cf-callbacks(dummy)", .status = .THIN_SHIM, .address = @intFromPtr(&cf.kCFCopyStringDictionaryKeyCallBacksValue) },
        .{ .darwin_symbol = "_CFStringCreateWithCString", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCreateWithCString) },
        .{ .darwin_symbol = "_CFStringGetLength", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetLength) },
        .{ .darwin_symbol = "_CFStringGetCStringPtr", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetCStringPtr) },
        .{ .darwin_symbol = "_CFStringCompare", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCompare) },
        .{ .darwin_symbol = "_CFArrayCreate", .linux_equiv = "corefoundation:array", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFArrayCreate) },
        .{ .darwin_symbol = "_CFArrayCreateMutable", .linux_equiv = "corefoundation:array", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFArrayCreateMutable) },
        .{ .darwin_symbol = "_CFArrayAppendValue", .linux_equiv = "corefoundation:array", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFArrayAppendValue) },
        .{ .darwin_symbol = "_CFDataCreate", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataCreate) },
        .{ .darwin_symbol = "_CFDataCreateMutable", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataCreateMutable) },
        .{ .darwin_symbol = "_CFDataAppendBytes", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataAppendBytes) },
        .{ .darwin_symbol = "_CFDateCreate", .linux_equiv = "corefoundation:date", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDateCreate) },
        .{ .darwin_symbol = "_CFDateGetAbsoluteTime", .linux_equiv = "corefoundation:date", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDateGetAbsoluteTime) },
        .{ .darwin_symbol = "_CFDataGetBytePtr", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataGetBytePtr) },
        .{ .darwin_symbol = "_CFDataGetLength", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataGetLength) },
        .{ .darwin_symbol = "_CFDictionaryCreate", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryCreate) },
        .{ .darwin_symbol = "_CFDictionaryGetTypeID", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryGetTypeID) },
        .{ .darwin_symbol = "_CFDictionaryGetValue", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryGetValue) },
        .{ .darwin_symbol = "_CFDictionaryContainsKey", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryContainsKey) },
        .{ .darwin_symbol = "_CFDictionaryGetValueIfPresent", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryGetValueIfPresent) },
        .{ .darwin_symbol = "_CFDictionaryCreateMutable", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryCreateMutable) },
        .{ .darwin_symbol = "_CFDictionaryCreateMutableCopy", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryCreateMutableCopy) },
        .{ .darwin_symbol = "_CFDictionarySetValue", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionarySetValue) },
        .{ .darwin_symbol = "_CFDictionaryGetCount", .linux_equiv = "corefoundation:dict", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDictionaryGetCount) },
        .{ .darwin_symbol = "_CFDataCreateMutableCopy", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataCreateMutableCopy) },
        .{ .darwin_symbol = "_CFDataCreateWithBytesNoCopy", .linux_equiv = "corefoundation:data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFDataCreateWithBytesNoCopy) },
        .{ .darwin_symbol = "_kCFAllocatorNull", .linux_equiv = "data:cf-dummy", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf_allocator_null_value) },
        .{ .darwin_symbol = "_kCFTypeDictionaryKeyCallBacks", .linux_equiv = "data:cf-dummy", .status = .REIMPLEMENTED, .address = @intFromPtr(&cf_dict_key_callbacks_value) },
        .{ .darwin_symbol = "_CFEqual", .linux_equiv = "corefoundation:equal", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFEqual) },
        .{ .darwin_symbol = "_CFErrorCopyDescription", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CFErrorCopyDescription) },
        .{ .darwin_symbol = "_CFNumberCreate", .linux_equiv = "corefoundation:number", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFNumberCreate) },
        .{ .darwin_symbol = "_CFNumberGetValue", .linux_equiv = "corefoundation:number", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFNumberGetValue) },
        .{ .darwin_symbol = "_CFStringCreateExternalRepresentation", .linux_equiv = "corefoundation:string->data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCreateExternalRepresentation) },
        .{ .darwin_symbol = "_CFStringCreateWithBytes", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCreateWithBytes) },
        .{ .darwin_symbol = "_CFStringGetMaximumSizeForEncoding", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetMaximumSizeForEncoding) },
        .{ .darwin_symbol = "_CFErrorGetCode", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CFErrorGetCode) },
        .{ .darwin_symbol = "_CFErrorGetDomain", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CFErrorGetDomain) },
        .{ .darwin_symbol = "_CFURLCreateFromFileSystemRepresentation", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CFURLCreateFromFileSystemRepresentation) },
        .{ .darwin_symbol = "_CFURLCreateDataAndPropertiesFromResource", .linux_equiv = "stub:false", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CFURLCreateDataAndProperties) },
        .{ .darwin_symbol = "_kSecAttrLabel", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_label) },
        .{ .darwin_symbol = "_kSecAttrAccount", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_account) },
        .{ .darwin_symbol = "_kSecAttrAuthenticationType", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_auth_type) },
        .{ .darwin_symbol = "_kSecAttrAuthenticationTypeDefault", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_auth_type_default) },
        .{ .darwin_symbol = "_kSecAttrPath", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_path) },
        .{ .darwin_symbol = "_kSecAttrPort", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_port) },
        .{ .darwin_symbol = "_kSecAttrProtocol", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_protocol) },
        .{ .darwin_symbol = "_kSecAttrProtocolFTP", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_ftp) },
        .{ .darwin_symbol = "_kSecAttrProtocolFTPS", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_ftps) },
        .{ .darwin_symbol = "_kSecAttrProtocolHTTP", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_http) },
        .{ .darwin_symbol = "_kSecAttrProtocolHTTPS", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_https) },
        .{ .darwin_symbol = "_kSecAttrProtocolIMAP", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_imap) },
        .{ .darwin_symbol = "_kSecAttrProtocolIMAPS", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_imaps) },
        .{ .darwin_symbol = "_kSecAttrProtocolSMTP", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_proto_smtp) },
        .{ .darwin_symbol = "_kSecAttrServer", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_attr_server) },
        .{ .darwin_symbol = "_kSecClassInternetPassword", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_class_internet) },
        .{ .darwin_symbol = "_kSecMatchItemList", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_match_item_list) },
        .{ .darwin_symbol = "_kSecMatchLimitOne", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_match_limit_one) },
        .{ .darwin_symbol = "_kSecReturnAttributes", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_return_attributes) },
        .{ .darwin_symbol = "_kSecReturnData", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_return_data) },
        .{ .darwin_symbol = "_kSecValueData", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_value_data) },
        .{ .darwin_symbol = "_kSecClass", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_class) },
        .{ .darwin_symbol = "_kSecClassIdentity", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_class_identity) },
        .{ .darwin_symbol = "_kSecImportItemIdentity", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_import_identity) },
        .{ .darwin_symbol = "_kSecMatchLimit", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_match_limit) },
        .{ .darwin_symbol = "_kSecMatchLimitAll", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_match_limit_all) },
        .{ .darwin_symbol = "_kSecMatchPolicy", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_match_policy) },
        .{ .darwin_symbol = "_kSecReturnRef", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_return_ref) },
        .{ .darwin_symbol = "_SecCertificateCopyCommonName", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecCertificateCopyData", .linux_equiv = "security:cert_copy_data", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecCertificateCopyData) },
        .{ .darwin_symbol = "_SecCertificateCopyLongDescription", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecCertificateCreateWithData", .linux_equiv = "security:cert_create(openssl)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecCertificateCreateWithData) },
        .{ .darwin_symbol = "_SecCertificateGetTypeID", .linux_equiv = "security:cert_typeid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecCertificateGetTypeID) },
        .{ .darwin_symbol = "_SecIdentityCopyCertificate", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecIdentityCreateWithCertificate", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecItemCopyMatching", .linux_equiv = "stub:errSecItemNotFound", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_notfound) },
        .{ .darwin_symbol = "_SecItemImport", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecItemAdd", .linux_equiv = "stub:errSecItemNotFound", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_notfound) },
        .{ .darwin_symbol = "_SecItemUpdate", .linux_equiv = "stub:errSecItemNotFound", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_notfound) },
        .{ .darwin_symbol = "_SecItemDelete", .linux_equiv = "stub:errSecItemNotFound", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_notfound) },
        .{ .darwin_symbol = "_SecKeyCopyExternalRepresentation", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecPolicyCreateSSL", .linux_equiv = "security:policy_ssl", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecPolicyCreateSSL) },
        .{ .darwin_symbol = "_SecTrustCopyPublicKey", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecTrustEvaluate", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecTrustGetCertificateAtIndex", .linux_equiv = "security:trust_cert_at", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustGetCertificateAtIndex) },
        .{ .darwin_symbol = "_SecTrustGetCertificateCount", .linux_equiv = "security:trust_cert_count", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustGetCertificateCount) },
        .{ .darwin_symbol = "_SecTrustCopyCertificateChain", .linux_equiv = "security:trust_cert_chain", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustCopyCertificateChain) },
        .{ .darwin_symbol = "_SecTrustSetAnchorCertificates", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecTrustSetAnchorCertificatesOnly", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecCertificateCopyNormalizedIssuerContent", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecCertificateCopyNormalizedSubjectContent", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecCertificateCopyShortDescription", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecItemExport", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_fail) },
        .{ .darwin_symbol = "_SecPolicyCopyProperties", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecTrustCreateWithCertificates", .linux_equiv = "security:trust_create", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustCreateWithCertificates) },
        .{ .darwin_symbol = "_SecTrustEvaluateWithError", .linux_equiv = "security:trust_evaluate(openssl)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustEvaluateWithError) },
        .{ .darwin_symbol = "_SecTrustSetVerifyDate", .linux_equiv = "security:trust_verify_date", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_SecTrustSetVerifyDate) },
        .{ .darwin_symbol = "_SecTrustSettingsCopyCertificates", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_SecTrustSettingsCopyTrustSettings", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_security_null) },
        .{ .darwin_symbol = "_kSecPolicyAppleSSL", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_policy_apple_ssl) },
        .{ .darwin_symbol = "_kSecPolicyOid", .linux_equiv = "data:sec-dummy", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&sec_dummy_policy_oid) },
        .{ .darwin_symbol = "_SSLCreateContext", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_null) },
        .{ .darwin_symbol = "_SSLClose", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLCopyALPNProtocols", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLCopyPeerTrust", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLGetBufferedReadSize", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLGetNegotiatedCipher", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLGetNegotiatedProtocolVersion", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLGetNumberSupportedCiphers", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLGetSupportedCiphers", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLHandshake", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLRead", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_read) },
        .{ .darwin_symbol = "_SSLSetALPNProtocols", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetCertificate", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetConnection", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetEnabledCiphers", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetIOFuncs", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetPeerDomainName", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetPeerID", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetProtocolVersionMax", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetProtocolVersionMin", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLSetSessionOption", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_fail) },
        .{ .darwin_symbol = "_SSLWrite", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_write) },
        .{ .darwin_symbol = "_SSL_get0_group_name", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ssl_group_name) },
        .{ .darwin_symbol = "_CC_SHA256", .linux_equiv = "reimplemented:sha256", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA256) },
        .{ .darwin_symbol = "_CCRandomGenerateBytes", .linux_equiv = "linux:getrandom", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CCRandomGenerateBytes) },
        .{ .darwin_symbol = "_SCDynamicStoreCopyProxies", .linux_equiv = "reimplemented:no-proxies", .status = .THIN_SHIM, .address = @intFromPtr(&shim_SCDynamicStoreCopyProxies) },
        .{ .darwin_symbol = "_fnmatch", .linux_equiv = "libc:fnmatch(flags swapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fnmalch) },
        .{ .darwin_symbol = "_getifaddrs", .linux_equiv = "libc:getifaddrs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_getifaddrs) },
        .{ .darwin_symbol = "_freeifaddrs", .linux_equiv = "libc:freeifaddrs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_freeifaddrs) },
        .{ .darwin_symbol = "_if_nametoindex", .linux_equiv = "libc:if_nametoindex", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_if_nametoindex) },
        .{ .darwin_symbol = "_gethostbyname", .linux_equiv = "libc:gethostbyname(hostent same)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gethostbyname) },
        .{ .darwin_symbol = "_gethostbyname2", .linux_equiv = "libc:gethostbyname2", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gethostbyname2) },
        .{ .darwin_symbol = "_gethostbyaddr", .linux_equiv = "libc:gethostbyaddr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gethostbyaddr) },
        .{ .darwin_symbol = "_inet_addr", .linux_equiv = "libc:inet_addr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&inet_addr) },
        .{ .darwin_symbol = "_times", .linux_equiv = "libc:times(tms 32B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&times) },
        .{ .darwin_symbol = "_stat64", .linux_equiv = "linux:stat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_stat) },
        .{ .darwin_symbol = "_lstat64", .linux_equiv = "linux:lstat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_lstat) },
        .{ .darwin_symbol = "_fstat64", .linux_equiv = "linux:fstat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstat) },
        .{ .darwin_symbol = "_select", .linux_equiv = "libc:select(Darwin timeval)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_select) },
        .{ .darwin_symbol = "_getgrgid_r", .linux_equiv = "libc:getgrgid_r(group same)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgrgid_r) },
        .{ .darwin_symbol = "_getnameinfo", .linux_equiv = "libc:getnameinfo(NI/EAI mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getnameinfo) },
        .{ .darwin_symbol = "_wait4", .linux_equiv = "libc:wait4", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wait4) },
        .{ .darwin_symbol = "_pthread_attr_getstacksize", .linux_equiv = "libc:pthread_attr_getstacksize", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_attr_getstacksize) },
        .{ .darwin_symbol = "_pthread_cond_timedwait_relative_np", .linux_equiv = "libc:cond_timedwait(rel->abs)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_timedwait_relative) },
        .{ .darwin_symbol = "_pthread_kill", .linux_equiv = "libc:pthread_kill(sig mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_kill) },
        .{ .darwin_symbol = "_pthread_threadid_np", .linux_equiv = "linux:gettid", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_threadid_np) },
        .{ .darwin_symbol = "__availability_version_check", .linux_equiv = "stub:available", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_availability_version_check) },
        .{ .darwin_symbol = "_ptrace", .linux_equiv = "deny:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_deny_syscall_generic) },
        .{ .darwin_symbol = "_res_9_ninit", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_res_fail) },
        .{ .darwin_symbol = "_res_9_nclose", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_res_zero) },
        .{ .darwin_symbol = "_res_9_nsearch", .linux_equiv = "stub:fail", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_res_fail) },
        .{ .darwin_symbol = "_mach_vm_region", .linux_equiv = "stub:invalid", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_vm_region_fail) },
        .{ .darwin_symbol = "_proc_regionfilename", .linux_equiv = "stub:empty", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_proc_regionfilename) },
        .{ .darwin_symbol = "_notify_is_valid_token", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_notify_is_valid_token) },
        .{ .darwin_symbol = "_xpc_date_create_from_current", .linux_equiv = "stub:null", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_xpc_date_null) },
        .{ .darwin_symbol = "_sendfile", .linux_equiv = "deny:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_deny_syscall_generic) },
        .{ .darwin_symbol = "_sendmsg", .linux_equiv = "deny:ENOSYS(msghdr differs)", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_deny_syscall_generic) },
        .{ .darwin_symbol = "_recvmsg", .linux_equiv = "deny:ENOSYS(msghdr differs)", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_deny_syscall_generic) },
        .{ .darwin_symbol = "_kqueue", .linux_equiv = "linux:epoll_create1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_kqueue) },
        .{ .darwin_symbol = "_kevent", .linux_equiv = "linux:epoll(kevent translated)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_kevent) },
        .{ .darwin_symbol = "_chroot", .linux_equiv = "deny:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_deny_syscall_generic) },
        .{ .darwin_symbol = "_fcopyfile", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_fcopyfile) },
        .{ .darwin_symbol = "__getdirentries64", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_getdirentries64) },
        .{ .darwin_symbol = "_getdirentries64", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_getdirentries64) },
        .{ .darwin_symbol = "___getdirentries64", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_getdirentries64) },
        .{ .darwin_symbol = "___ulock_wait2", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ulock_wait2) },
        .{ .darwin_symbol = "___ulock_wake", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_ulock_wake) },
        .{ .darwin_symbol = "_sysctl", .linux_equiv = "libc:sysctl(darwin MIBs differ)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sysctl) },
        .{ .darwin_symbol = "_connectx", .linux_equiv = "deny:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_connectx) },
        .{ .darwin_symbol = "_tcgetattr", .linux_equiv = "libc:tcgetattr(DarwinTermios)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tcgetattr) },
        .{ .darwin_symbol = "_tcsetattr", .linux_equiv = "libc:tcsetattr(DarwinTermios)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tcsetattr) },
        .{ .darwin_symbol = "_cfgetispeed", .linux_equiv = "reimplemented:baud", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cfgetispeed) },
        .{ .darwin_symbol = "_cfgetospeed", .linux_equiv = "reimplemented:baud", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cfgetospeed) },
        .{ .darwin_symbol = "_cfsetispeed", .linux_equiv = "reimplemented:baud", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cfsetispeed) },
        .{ .darwin_symbol = "_cfsetospeed", .linux_equiv = "reimplemented:baud", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cfsetospeed) },
        .{ .darwin_symbol = "_tcflow", .linux_equiv = "libc:tcflow(action-1)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tcflow) },
        .{ .darwin_symbol = "_tcflush", .linux_equiv = "libc:tcflush(queue-1)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tcflush) },
        .{ .darwin_symbol = "_tcdrain", .linux_equiv = "libc:tcdrain", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_tcdrain) },
        .{ .darwin_symbol = "_tcsendbreak", .linux_equiv = "libc:tcsendbreak", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_tcsendbreak) },
        .{ .darwin_symbol = "_putenv", .linux_equiv = "libc:putenv", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_putenv) },
        .{ .darwin_symbol = "_atol", .linux_equiv = "libc:atol", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_atol) },
        .{ .darwin_symbol = "_getaddrinfo", .linux_equiv = "libc:getaddrinfo(EAI/AI mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getaddrinfo) },
        .{ .darwin_symbol = "_gai_strerror", .linux_equiv = "libc:gai_strerror(linux codes)", .status = .THIN_SHIM, .address = @intFromPtr(&gai_strerror) },
        .{ .darwin_symbol = "_getgroups", .linux_equiv = "libc:getgroups", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgroups) },
        .{ .darwin_symbol = "_getgrouplist", .linux_equiv = "libc:getgrouplist", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgrouplist) },
        .{ .darwin_symbol = "_inet_ntop", .linux_equiv = "libc:inet_ntop(AF mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_inet_ntop) },
        .{ .darwin_symbol = "_inet_pton", .linux_equiv = "libc:inet_pton(AF mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_inet_pton) },
        .{ .darwin_symbol = "_send", .linux_equiv = "libc:send", .status = .NATIVE_MAPPING, .address = @intFromPtr(&send) },
        .{ .darwin_symbol = "_recv", .linux_equiv = "libc:recv", .status = .NATIVE_MAPPING, .address = @intFromPtr(&recv) },
        .{ .darwin_symbol = "_regcomp", .linux_equiv = "libc:regcomp(shadow)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_regcomp) },
        .{ .darwin_symbol = "_regexec", .linux_equiv = "libc:regexec(shadow)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_regexec) },
        .{ .darwin_symbol = "_regfree", .linux_equiv = "libc:regfree(shadow)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_regfree) },
        .{ .darwin_symbol = "_regerror", .linux_equiv = "libc:regerror(shadow)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_regerror) },
        .{ .darwin_symbol = "_setitimer", .linux_equiv = "libc:setitimer(Darwin timeval)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setitimer) },
        .{ .darwin_symbol = "_getitimer", .linux_equiv = "libc:getitimer(itimerval 32B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getitimer) },
        .{ .darwin_symbol = "_strlcpy", .linux_equiv = "reimplemented:bsd", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strlcpy) },
        .{ .darwin_symbol = "_strlcat", .linux_equiv = "reimplemented:bsd", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strlcat) },
        .{ .darwin_symbol = "_uuid_generate", .linux_equiv = "reimplemented:uuid4", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_generate) },
        .{ .darwin_symbol = "_uuid_generate_time", .linux_equiv = "reimplemented:uuid1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_generate_time) },
        .{ .darwin_symbol = "_vfork", .linux_equiv = "deny:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_vfork_denied) },
        .{ .darwin_symbol = "_uuid_unparse", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_unparse) },
        .{ .darwin_symbol = "_uuid_unparse_lower", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_unparse) },
        .{ .darwin_symbol = "_uuid_unparse_upper", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_unparse_upper) },
        .{ .darwin_symbol = "_uuid_parse", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_parse) },
        .{ .darwin_symbol = "_uuid_clear", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_clear) },
        .{ .darwin_symbol = "_uuid_is_null", .linux_equiv = "reimplemented:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_uuid_is_null) },
        .{ .darwin_symbol = "_setsid", .linux_equiv = "libc:setsid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setsid) },
        .{ .darwin_symbol = "_strndup", .linux_equiv = "libc:strndup", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strndup) },
        .{ .darwin_symbol = "_strxfrm", .linux_equiv = "libc:strxfrm", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strxfrm) },
        .{ .darwin_symbol = "_wcsxfrm", .linux_equiv = "libc:wcsxfrm", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcsxfrm) },
        .{ .darwin_symbol = "_strnlen", .linux_equiv = "libc:strnlen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strnlen) },
        .{ .darwin_symbol = "_strsep", .linux_equiv = "libc:strsep", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strsep) },
        .{ .darwin_symbol = "_strtok_r", .linux_equiv = "libc:strtok_r", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtok_r) },
        .{ .darwin_symbol = "_getdelim", .linux_equiv = "libc:getdelim(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getdelim) },
        .{ .darwin_symbol = "_fmemopen", .linux_equiv = "libc:fmemopen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fmemopen) },
        .{ .darwin_symbol = "_open_memstream", .linux_equiv = "libc:open_memstream", .status = .NATIVE_MAPPING, .address = @intFromPtr(&open_memstream) },
        .{ .darwin_symbol = "_stpcpy", .linux_equiv = "libc:stpcpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&stpcpy) },
        .{ .darwin_symbol = "_memmem", .linux_equiv = "libc:memmem", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memmem) },
        .{ .darwin_symbol = "_freeaddrinfo", .linux_equiv = "libc:freeaddrinfo", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_freeaddrinfo) },
        .{ .darwin_symbol = "_rewinddir$INODE64", .linux_equiv = "libc:rewinddir", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_rewinddir) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_init", .linux_equiv = "libc:posix_spawn_file_actions_init", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_psa_init) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_destroy", .linux_equiv = "libc:posix_spawn_file_actions_destroy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_psa_destroy) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_addopen", .linux_equiv = "libc:posix_spawn_file_actions_addopen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_psa_addopen) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_addclose", .linux_equiv = "libc:posix_spawn_file_actions_addclose", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_psa_addclose) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_adddup2", .linux_equiv = "libc:posix_spawn_file_actions_adddup2", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_psa_adddup2) },
        .{ .darwin_symbol = "_posix_spawnattr_init", .linux_equiv = "reimplemented:zeroed", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_init) },
        .{ .darwin_symbol = "_posix_spawnattr_destroy", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_destroy) },
        .{ .darwin_symbol = "_posix_spawnattr_setflags", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_setflags) },
        .{ .darwin_symbol = "_posix_spawnattr_getflags", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_getflags) },
        .{ .darwin_symbol = "_posix_spawnattr_setsigdefault", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_setsig) },
        .{ .darwin_symbol = "_posix_spawnattr_setsigmask", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_setsig) },
        .{ .darwin_symbol = "_posix_spawn", .linux_equiv = "reimplemented:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_posix_spawn) },
        .{ .darwin_symbol = "_posix_spawnp", .linux_equiv = "reimplemented:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_posix_spawnp) },
        .{ .darwin_symbol = "_posix_spawnattr_setpgroup", .linux_equiv = "reimplemented:noop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_setpgroup) },
        .{ .darwin_symbol = "_posix_spawnattr_getpgroup", .linux_equiv = "reimplemented:0", .status = .THIN_SHIM, .address = @intFromPtr(&shim_psattr_getpgroup) },
        .{ .darwin_symbol = "_pthread_attr_init", .linux_equiv = "libc:pthread_attr_init(64B guest > 56B glibc)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_attr_init) },
        .{ .darwin_symbol = "_pthread_atfork", .linux_equiv = "libc:pthread_atfork", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_atfork) },
        .{ .darwin_symbol = "___fpclassifyd", .linux_equiv = "reimplemented:FP_NAN..FP_NORMAL", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_fpclassifyd) },
        .{ .darwin_symbol = "___fpclassifyf", .linux_equiv = "reimplemented:FP_NAN..FP_NORMAL", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_fpclassifyf) },
        .{ .darwin_symbol = "_pthread_attr_destroy", .linux_equiv = "libc:pthread_attr_destroy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_attr_destroy) },
        .{ .darwin_symbol = "_pthread_attr_setdetachstate", .linux_equiv = "libc:pthread_attr_setdetachstate(2->1)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_attr_setdetachstate) },
        .{ .darwin_symbol = "_pthread_attr_getdetachstate", .linux_equiv = "libc:pthread_attr_getdetachstate(1->2)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_attr_getdetachstate) },
        .{ .darwin_symbol = "_pthread_attr_setstacksize", .linux_equiv = "libc:pthread_attr_setstacksize", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_attr_setstacksize) },
        .{ .darwin_symbol = "_pthread_attr_setguardsize", .linux_equiv = "libc:pthread_attr_setguardsize", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_attr_setguardsize) },
        .{ .darwin_symbol = "_pthread_attr_getguardsize", .linux_equiv = "libc:pthread_attr_getguardsize", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_attr_getguardsize) },
        .{ .darwin_symbol = "_pthread_detach", .linux_equiv = "libc:pthread_detach", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pthread_detach) },
        .{ .darwin_symbol = "_pthread_setname_np", .linux_equiv = "libc:pthread_setname_np(pthread_self)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_setname_np) },
        .{ .darwin_symbol = "_pthread_getname_np", .linux_equiv = "libc:pthread_getname_np(pthread_self)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_getname_np) },
        .{ .darwin_symbol = "_pthread_get_stackaddr_np", .linux_equiv = "libc:pthread_getattr_np(stack base)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_get_stackaddr_np) },
        .{ .darwin_symbol = "_pthread_get_stacksize_np", .linux_equiv = "libc:pthread_getattr_np(stack size)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_get_stacksize_np) },
        .{ .darwin_symbol = "_close$NOCANCEL", .linux_equiv = "libc:close", .status = .NATIVE_MAPPING, .address = @intFromPtr(&shim_close) },
        .{ .darwin_symbol = "__dyld_image_count", .linux_equiv = "runtime:1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_image_count) },
        .{ .darwin_symbol = "__dyld_get_image_header", .linux_equiv = "runtime:main_image", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_get_image_header) },
        .{ .darwin_symbol = "__dyld_get_image_name", .linux_equiv = "runtime:target_path", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_get_image_name) },
        .{ .darwin_symbol = "__dyld_get_image_vmaddr_slide", .linux_equiv = "runtime:slide", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_get_image_vmaddr_slide) },
        .{ .darwin_symbol = "__dyld_image_path_containing_address", .linux_equiv = "runtime:main_image_path", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_image_path_containing_address) },
        .{ .darwin_symbol = "_dyld_image_path_containing_address", .linux_equiv = "runtime:main_image_path", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_image_path_containing_address) },
        .{ .darwin_symbol = "__dyld_get_image_header_containing_address", .linux_equiv = "runtime:main_image_header", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_dyld_header_containing_address) },
        .{ .darwin_symbol = "__NSGetExecutablePath", .linux_equiv = "runtime:target_path", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_NSGetExecutablePath) },
        .{ .darwin_symbol = "_bzero", .linux_equiv = "libc:memset(0)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_bzero) },
        .{ .darwin_symbol = "___bzero", .linux_equiv = "libc:memset(0)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_bzero) },
        .{ .darwin_symbol = "___memcpy_chk", .linux_equiv = "libc:memcpy+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_memcpy_chk) },
        .{ .darwin_symbol = "___memset_chk", .linux_equiv = "libc:memset+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_memset_chk) },
        .{ .darwin_symbol = "___strcpy_chk", .linux_equiv = "libc:strcpy", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strcpy_chk) },
        .{ .darwin_symbol = "___sprintf_chk", .linux_equiv = "libc:vsnprintf+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sprintf_chk) },
        .{ .darwin_symbol = "___snprintf_chk", .linux_equiv = "libc:vsnprintf+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_snprintf_chk) },
        .{ .darwin_symbol = "__DefaultRuneLocale", .linux_equiv = "reimplemented:DarwinRuneLocale", .status = .REIMPLEMENTED, .address = @intFromPtr(&darwin_default_rune_locale) },
        .{ .darwin_symbol = "___maskrune", .linux_equiv = "reimplemented:maskrune", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_maskrune) },
        .{ .darwin_symbol = "___maskrune_l", .linux_equiv = "reimplemented:maskrune (locale ignored)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_maskrune_l) },
        .{ .darwin_symbol = "_asprintf_l", .linux_equiv = "libc:vasprintf (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_asprintf_l) },
        .{ .darwin_symbol = "_btowc_l", .linux_equiv = "libc:btowc (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_btowc_l) },
        .{ .darwin_symbol = "_wctob_l", .linux_equiv = "libc:wctob (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wctob_l) },
        .{ .darwin_symbol = "_mbrtowc_l", .linux_equiv = "libc:mbrtowc (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mbrtowc_l) },
        .{ .darwin_symbol = "_wcrtomb_l", .linux_equiv = "libc:wcrtomb (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcrtomb_l) },
        .{ .darwin_symbol = "_mbrlen_l", .linux_equiv = "libc:mbrlen (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mbrlen_l) },
        .{ .darwin_symbol = "_strcoll_l", .linux_equiv = "libc:strcoll (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strcoll_l) },
        .{ .darwin_symbol = "_strxfrm_l", .linux_equiv = "libc:strxfrm (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strxfrm_l) },
        .{ .darwin_symbol = "_strftime_l", .linux_equiv = "libc:strftime (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strftime_l) },
        .{ .darwin_symbol = "_catopen", .linux_equiv = "libc:catopen", .status = .THIN_SHIM, .address = @intFromPtr(&shim_catopen) },
        .{ .darwin_symbol = "_catgets", .linux_equiv = "libc:catgets", .status = .THIN_SHIM, .address = @intFromPtr(&shim_catgets) },
        .{ .darwin_symbol = "_catclose", .linux_equiv = "libc:catclose", .status = .THIN_SHIM, .address = @intFromPtr(&shim_catclose) },
        .{ .darwin_symbol = "_fputwc", .linux_equiv = "libc:fputwc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fputwc) },
        .{ .darwin_symbol = "_fgetwc", .linux_equiv = "libc:fgetwc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgetwc) },
        .{ .darwin_symbol = "_ungetwc", .linux_equiv = "libc:ungetwc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ungetwc) },
        .{ .darwin_symbol = "_fputws", .linux_equiv = "libc:fputws(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fputws) },
        .{ .darwin_symbol = "_fgetws", .linux_equiv = "libc:fgetws(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgetws) },
        .{ .darwin_symbol = "_getwc", .linux_equiv = "libc:getwc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getwc) },
        .{ .darwin_symbol = "_putwc", .linux_equiv = "libc:putwc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_putwc) },
        .{ .darwin_symbol = "_getwchar", .linux_equiv = "libc:getwchar", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getwchar) },
        .{ .darwin_symbol = "_putwchar", .linux_equiv = "libc:putwchar", .status = .THIN_SHIM, .address = @intFromPtr(&shim_putwchar) },
        .{ .darwin_symbol = "_localeconv_l", .linux_equiv = "libc:localeconv (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_localeconv_l) },
        .{ .darwin_symbol = "_strtof_l", .linux_equiv = "libc:strtof (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtof_l) },
        .{ .darwin_symbol = "_strtol_l", .linux_equiv = "libc:strtol (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtol_l) },
        .{ .darwin_symbol = "_strtoul_l", .linux_equiv = "libc:strtoul (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtoul_l) },
        .{ .darwin_symbol = "_strtoll_l", .linux_equiv = "libc:strtoll (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtoll_l) },
        .{ .darwin_symbol = "_strtoull_l", .linux_equiv = "libc:strtoull (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtoull_l) },
        .{ .darwin_symbol = "_snprintf_l", .linux_equiv = "libc:vsnprintf (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_snprintf_l) },
        .{ .darwin_symbol = "_mbsnrtowcs_l", .linux_equiv = "libc:mbsnrtowcs (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mbsnrtowcs_l) },
        .{ .darwin_symbol = "_wcsnrtombs_l", .linux_equiv = "libc:wcsnrtombs (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcsnrtombs_l) },
        .{ .darwin_symbol = "_mbsrtowcs_l", .linux_equiv = "libc:mbsrtowcs (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mbsrtowcs_l) },
        .{ .darwin_symbol = "_wcsrtombs_l", .linux_equiv = "libc:wcsrtombs (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcsrtombs_l) },
        .{ .darwin_symbol = "_mbtowc_l", .linux_equiv = "libc:mbtowc (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mbtowc_l) },
        .{ .darwin_symbol = "_wctomb_l", .linux_equiv = "libc:wctomb (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wctomb_l) },
        .{ .darwin_symbol = "_swprintf", .linux_equiv = "libc:vswprintf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_swprintf) },
        .{ .darwin_symbol = "_wcscoll_l", .linux_equiv = "libc:wcscoll (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcscoll_l) },
        .{ .darwin_symbol = "_wcsxfrm_l", .linux_equiv = "libc:wcsxfrm (locale ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcsxfrm_l) },
        .{ .darwin_symbol = "_wcstod", .linux_equiv = "libc:wcstod", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstod) },
        .{ .darwin_symbol = "_wcstof", .linux_equiv = "libc:wcstof", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstof) },
        .{ .darwin_symbol = "_wcstold", .linux_equiv = "libc:wcstold", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstold) },
        .{ .darwin_symbol = "_wcstoll", .linux_equiv = "libc:wcstoll", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstoll) },
        .{ .darwin_symbol = "_wcstoul", .linux_equiv = "libc:wcstoul", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstoul) },
        .{ .darwin_symbol = "_wcstoull", .linux_equiv = "libc:wcstoull", .status = .THIN_SHIM, .address = @intFromPtr(&shim_wcstoull) },
        .{ .darwin_symbol = "___ulock_wait", .linux_equiv = "reimplemented:futex", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_ulock_wait) },
        .{ .darwin_symbol = "___mb_cur_max", .linux_equiv = "libc:__ctype_get_mb_cur_max", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mb_cur_max) },
        .{ .darwin_symbol = "____mb_cur_max", .linux_equiv = "libc:__ctype_get_mb_cur_max", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mb_cur_max) },
        .{ .darwin_symbol = "____mb_cur_max_l", .linux_equiv = "libc:__ctype_get_mb_cur_max", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mb_cur_max_l) },
        .{ .darwin_symbol = "___srget", .linux_equiv = "libc:fgetc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_srget) },
        .{ .darwin_symbol = "___swbuf", .linux_equiv = "libc:fputc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_swbuf) },
        .{ .darwin_symbol = "_getprogname", .linux_equiv = "runtime:basename(target_path)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_getprogname) },
        .{ .darwin_symbol = "_setjmp", .linux_equiv = "reimplemented:darwin_setjmp_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_setjmp) },
        .{ .darwin_symbol = "__setjmp", .linux_equiv = "reimplemented:darwin_setjmp_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_setjmp) },
        .{ .darwin_symbol = "_longjmp", .linux_equiv = "reimplemented:darwin_longjmp_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_longjmp) },
        .{ .darwin_symbol = "__longjmp", .linux_equiv = "reimplemented:darwin_longjmp_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_longjmp) },
        .{ .darwin_symbol = "_sigsetjmp", .linux_equiv = "reimplemented:darwin_sigsetjmp_x86_64 (mask at env[37])", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigsetjmp) },
        .{ .darwin_symbol = "_siglongjmp", .linux_equiv = "reimplemented:darwin_siglongjmp_x86_64 (restores env[37])", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_siglongjmp) },
        .{ .darwin_symbol = "_qsort_r", .linux_equiv = "libc:qsort_r(bsd_to_gnu)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_qsort_r) },
        .{ .darwin_symbol = "_strerror_r", .linux_equiv = "reimplemented:xsi_strerror_r", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strerror_r) },
        .{ .darwin_symbol = "_sigemptyset", .linux_equiv = "reimplemented:darwin_sigset32", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigemptyset) },
        .{ .darwin_symbol = "_sigfillset", .linux_equiv = "reimplemented:darwin_sigset32", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigfillset) },
        .{ .darwin_symbol = "_sigaddset", .linux_equiv = "reimplemented:darwin_sigset32", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigaddset) },
        .{ .darwin_symbol = "_sigismember", .linux_equiv = "reimplemented:darwin_sigset32", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigismember) },
        .{ .darwin_symbol = "_sigaction", .linux_equiv = "linux:sigaction(mapped)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigaction) },
        .{ .darwin_symbol = "_sigprocmask", .linux_equiv = "linux:sigprocmask(mapped)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigprocmask) },
        .{ .darwin_symbol = "_pthread_sigmask", .linux_equiv = "linux:pthread_sigmask(mapped)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_pthread_sigmask) },
        .{ .darwin_symbol = "_crypt", .linux_equiv = "libcrypt:crypt (dlopen)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_crypt) },
        .{ .darwin_symbol = "_gethostent", .linux_equiv = "libc:gethostent", .status = .THIN_SHIM, .address = @intFromPtr(&shim_gethostent) },
        .{ .darwin_symbol = "_sethostent", .linux_equiv = "libc:sethostent", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sethostent) },
        .{ .darwin_symbol = "_endhostent", .linux_equiv = "libc:endhostent", .status = .THIN_SHIM, .address = @intFromPtr(&shim_endhostent) },
        .{ .darwin_symbol = "_getgrnam_r", .linux_equiv = "libc:getgrnam_r", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getgrnam_r) },
        .{ .darwin_symbol = "_malloc_good_size", .linux_equiv = "reimplemented:identity", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_malloc_good_size) },
        .{ .darwin_symbol = "_seekdir$INODE64", .linux_equiv = "libc:seekdir", .status = .THIN_SHIM, .address = @intFromPtr(&shim_seekdir) },
        .{ .darwin_symbol = "_telldir$INODE64", .linux_equiv = "libc:telldir", .status = .THIN_SHIM, .address = @intFromPtr(&shim_telldir) },
        .{ .darwin_symbol = "_msgget", .linux_equiv = "libc:msgget", .status = .THIN_SHIM, .address = @intFromPtr(&shim_msgget) },
        .{ .darwin_symbol = "_msgsnd", .linux_equiv = "libc:msgsnd", .status = .THIN_SHIM, .address = @intFromPtr(&shim_msgsnd) },
        .{ .darwin_symbol = "_msgrcv", .linux_equiv = "libc:msgrcv", .status = .THIN_SHIM, .address = @intFromPtr(&shim_msgrcv) },
        .{ .darwin_symbol = "_msgctl", .linux_equiv = "libc:msgctl(IPC_RMID only; msqid_ds differs)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_msgctl) },
        .{ .darwin_symbol = "_semget", .linux_equiv = "libc:semget", .status = .THIN_SHIM, .address = @intFromPtr(&shim_semget) },
        .{ .darwin_symbol = "_semop", .linux_equiv = "libc:semop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_semop) },
        .{ .darwin_symbol = "_semctl", .linux_equiv = "libc:semctl(RMID/GETVAL/SETVAL)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_semctl) },
        .{ .darwin_symbol = "_shmget", .linux_equiv = "libc:shmget", .status = .THIN_SHIM, .address = @intFromPtr(&shim_shmget) },
        .{ .darwin_symbol = "_shmat", .linux_equiv = "libc:shmat", .status = .THIN_SHIM, .address = @intFromPtr(&shim_shmat) },
        .{ .darwin_symbol = "_shmdt", .linux_equiv = "libc:shmdt", .status = .THIN_SHIM, .address = @intFromPtr(&shim_shmdt) },
        .{ .darwin_symbol = "_shmctl", .linux_equiv = "libc:shmctl(IPC_RMID only; shmid_ds differs)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_shmctl) },
        .{ .darwin_symbol = "_setlinebuf", .linux_equiv = "libc:setlinebuf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setlinebuf) },
        .{ .darwin_symbol = "_setruid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setrgid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_CFStringCreateMutableCopy", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCreateMutableCopy) },
        .{ .darwin_symbol = "_CFStringCreateWithBytesNoCopy", .linux_equiv = "corefoundation:string", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringCreateWithBytesNoCopy) },
        .{ .darwin_symbol = "_CFStringGetBytes", .linux_equiv = "corefoundation:utf8", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringGetBytes) },
        .{ .darwin_symbol = "_CFStringNormalize", .linux_equiv = "corefoundation:noop(no NFC/NFD tables)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFStringNormalize) },
        .{ .darwin_symbol = "_grantpt", .linux_equiv = "libc:grantpt", .status = .THIN_SHIM, .address = @intFromPtr(&shim_grantpt) },
        .{ .darwin_symbol = "_mincore", .linux_equiv = "libc:mincore", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mincore) },
        .{ .darwin_symbol = "_pthread_attr_setinheritsched", .linux_equiv = "libc:pthread_attr_setinheritsched", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_attr_setinheritsched) },
        .{ .darwin_symbol = "_execle", .linux_equiv = "libc:execve(argv+envp)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_execle) },
        .{ .darwin_symbol = "_copyfile_state_alloc", .linux_equiv = "stub:calloc", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_copyfile_state_alloc) },
        .{ .darwin_symbol = "_copyfile_state_free", .linux_equiv = "stub:free", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_copyfile_state_free) },
        .{ .darwin_symbol = "_copyfile_state_get", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_copyfile_state_get) },
        .{ .darwin_symbol = "_getattrlist", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_getattrlist) },
        .{ .darwin_symbol = "_fgetattrlist", .linux_equiv = "stub:ENOSYS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_fgetattrlist) },
        .{ .darwin_symbol = "___modti3", .linux_equiv = "reimplemented", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_modti3) },
        .{ .darwin_symbol = "___divti3", .linux_equiv = "reimplemented", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_divti3) },
        .{ .darwin_symbol = "___sincospi_stret", .linux_equiv = "reimplemented:sin/cos(pi*x)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sincospi_stret) },
        .{ .darwin_symbol = "__NSGetMachExecuteHeader", .linux_equiv = "reimplemented:image base", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_NSGetMachExecuteHeader) },
        .{ .darwin_symbol = "_proc_pidpath", .linux_equiv = "reimplemented:/proc/self/exe", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_proc_pidpath) },
        .{ .darwin_symbol = "_task_set_exception_ports", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_task_exception_ports) },
        .{ .darwin_symbol = "_task_swap_exception_ports", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_task_exception_ports) },
        .{ .darwin_symbol = "_vm_region_recurse_64", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_vm_region_recurse_64) },
        .{ .darwin_symbol = "_unw_getcontext", .linux_equiv = "stub:-1 (loader has its own unwind)", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_getcontext) },
        .{ .darwin_symbol = "_unw_init_local", .linux_equiv = "stub:-1", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_init_local) },
        .{ .darwin_symbol = "_unw_step", .linux_equiv = "stub:-1", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_step) },
        .{ .darwin_symbol = "_unw_get_reg", .linux_equiv = "stub:-1", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_get_reg) },
        .{ .darwin_symbol = "_unw_set_reg", .linux_equiv = "stub:-1", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_set_reg) },
        .{ .darwin_symbol = "_unw_get_proc_name", .linux_equiv = "stub:-1", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_unw_get_proc_name) },
        .{ .darwin_symbol = "_CC_MD5_Init", .linux_equiv = "reimplemented:zig MD5", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_MD5_Init) },
        .{ .darwin_symbol = "_CC_MD5_Update", .linux_equiv = "reimplemented:zig MD5", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_MD5_Update) },
        .{ .darwin_symbol = "_CC_MD5_Final", .linux_equiv = "reimplemented:zig MD5", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_MD5_Final) },
        .{ .darwin_symbol = "_CC_SHA1_Init", .linux_equiv = "reimplemented:zig SHA1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA1_Init) },
        .{ .darwin_symbol = "_CC_SHA1_Update", .linux_equiv = "reimplemented:zig SHA1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA1_Update) },
        .{ .darwin_symbol = "_CC_SHA1_Final", .linux_equiv = "reimplemented:zig SHA1", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA1_Final) },
        .{ .darwin_symbol = "_CC_SHA256_Init", .linux_equiv = "reimplemented:zig SHA256", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA256_Init) },
        .{ .darwin_symbol = "_CC_SHA256_Update", .linux_equiv = "reimplemented:zig SHA256", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA256_Update) },
        .{ .darwin_symbol = "_CC_SHA256_Final", .linux_equiv = "reimplemented:zig SHA256", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA256_Final) },
        .{ .darwin_symbol = "_CC_SHA384_Init", .linux_equiv = "reimplemented:zig SHA384", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA384_Init) },
        .{ .darwin_symbol = "_CC_SHA384_Update", .linux_equiv = "reimplemented:zig SHA384", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA384_Update) },
        .{ .darwin_symbol = "_CC_SHA384_Final", .linux_equiv = "reimplemented:zig SHA384", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA384_Final) },
        .{ .darwin_symbol = "_CC_SHA512_Init", .linux_equiv = "reimplemented:zig SHA512", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA512_Init) },
        .{ .darwin_symbol = "_CC_SHA512_Update", .linux_equiv = "reimplemented:zig SHA512", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA512_Update) },
        .{ .darwin_symbol = "_CC_SHA512_Final", .linux_equiv = "reimplemented:zig SHA512", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CC_SHA512_Final) },
        .{ .darwin_symbol = "____tolower_l", .linux_equiv = "reimplemented:default table", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_tolower_l) },
        .{ .darwin_symbol = "____toupper_l", .linux_equiv = "reimplemented:default table", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_toupper_l) },
        .{ .darwin_symbol = "__os_signpost_emit_with_name_impl", .linux_equiv = "stub:noop", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_os_signpost_emit_with_name_impl) },
        .{ .darwin_symbol = "_atoll", .linux_equiv = "libc:atoll", .status = .THIN_SHIM, .address = @intFromPtr(&shim_atoll) },
        .{ .darwin_symbol = "_getsectdata", .linux_equiv = "reimplemented:load commands", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_getsectdata) },
        .{ .darwin_symbol = "_getsectiondata", .linux_equiv = "reimplemented:load commands", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_getsectiondata) },
        .{ .darwin_symbol = "_mach_task_self_", .linux_equiv = "data:0x203", .status = .REIMPLEMENTED, .address = @intFromPtr(&mach_task_self_port) },
        .{ .darwin_symbol = "_mach_port_deallocate", .linux_equiv = "stub:KERN_SUCCESS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_port_deallocate) },
        .{ .darwin_symbol = "_mach_make_memory_entry_64", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_make_memory_entry_64) },
        .{ .darwin_symbol = "_mach_vm_map", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_vm_map) },
        .{ .darwin_symbol = "_mach_vm_remap", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_vm_remap) },
        .{ .darwin_symbol = "_thread_info", .linux_equiv = "stub:KERN_FAILURE", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_thread_info) },
        .{ .darwin_symbol = "_modff", .linux_equiv = "libm:modff", .status = .THIN_SHIM, .address = @intFromPtr(&shim_modff) },
        .{ .darwin_symbol = "_modf", .linux_equiv = "libm:modf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_modf) },
        .{ .darwin_symbol = "_modfl", .linux_equiv = "libm:modfl", .status = .THIN_SHIM, .address = @intFromPtr(&shim_modfl) },
        .{ .darwin_symbol = "_nextafter", .linux_equiv = "libm:nextafter", .status = .THIN_SHIM, .address = @intFromPtr(&shim_nextafter) },
        .{ .darwin_symbol = "_nextafterf", .linux_equiv = "libm:nextafterf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_nextafterf) },
        .{ .darwin_symbol = "_nextafterl", .linux_equiv = "libm:nextafterl", .status = .THIN_SHIM, .address = @intFromPtr(&shim_nextafterl) },
        .{ .darwin_symbol = "_powf", .linux_equiv = "libm:powf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_powf) },
        .{ .darwin_symbol = "_pthread_set_qos_class_self_np", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_pthread_set_qos_class_self_np) },
        .{ .darwin_symbol = "_os_log_create", .linux_equiv = "stub:dummy handle", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_os_log_create) },
        .{ .darwin_symbol = "_os_log_type_enabled", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_os_log_type_enabled) },
        .{ .darwin_symbol = "_os_signpost_enabled", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_os_signpost_enabled) },
        .{ .darwin_symbol = "_cfmakeraw", .linux_equiv = "libc:cfmakeraw", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cfmakeraw) },
        .{ .darwin_symbol = "_lutimes", .linux_equiv = "libc:lutimes", .status = .THIN_SHIM, .address = @intFromPtr(&shim_lutimes) },
        .{ .darwin_symbol = "_pthread_getschedparam", .linux_equiv = "libc:pthread_getschedparam", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_getschedparam) },
        .{ .darwin_symbol = "_pthread_setschedparam", .linux_equiv = "libc:pthread_setschedparam", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_setschedparam) },
        .{ .darwin_symbol = "_pthread_rwlock_tryrdlock", .linux_equiv = "libc:pthread_rwlock_tryrdlock", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_rwlock_tryrdlock) },
        .{ .darwin_symbol = "_pthread_rwlock_trywrlock", .linux_equiv = "libc:pthread_rwlock_trywrlock", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_rwlock_trywrlock) },
        .{ .darwin_symbol = "_in6addr_any", .linux_equiv = "data:zeroes", .status = .REIMPLEMENTED, .address = @intFromPtr(&darwin_in6addr_any) },
        .{ .darwin_symbol = "_mach_host_self", .linux_equiv = "stub:0x303", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_host_self) },
        .{ .darwin_symbol = "_posix_spawn_file_actions_addinherit_np", .linux_equiv = "stub:0", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_posix_spawn_file_actions_addinherit_np) },
        .{ .darwin_symbol = "_vm_deallocate", .linux_equiv = "stub:KERN_SUCCESS", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_vm_deallocate) },
        .{ .darwin_symbol = "_host_processor_info", .linux_equiv = "reimplemented:sysconf ncpu", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_host_processor_info) },
        .{ .darwin_symbol = "_host_statistics", .linux_equiv = "reimplemented:sysinfo", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_host_statistics) },
        .{ .darwin_symbol = "_task_info", .linux_equiv = "reimplemented:/proc/self/statm", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_task_info) },
        .{ .darwin_symbol = "_sscanf_l", .linux_equiv = "libc:vsscanf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sscanf_l) },
        .{ .darwin_symbol = "_semaphore_create", .linux_equiv = "reimplemented:posix sem", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_semaphore_create) },
        .{ .darwin_symbol = "_semaphore_destroy", .linux_equiv = "reimplemented:posix sem", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_semaphore_destroy) },
        .{ .darwin_symbol = "_semaphore_signal", .linux_equiv = "reimplemented:posix sem", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_semaphore_signal) },
        .{ .darwin_symbol = "_semaphore_wait", .linux_equiv = "reimplemented:posix sem", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_semaphore_wait) },
        .{ .darwin_symbol = "_semaphore_timedwait", .linux_equiv = "reimplemented:posix sem", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_semaphore_timedwait) },
        .{ .darwin_symbol = "_scandir", .linux_equiv = "reimplemented:darwin dirents", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_scandir) },
        .{ .darwin_symbol = "_scandir$INODE64", .linux_equiv = "reimplemented:darwin dirents", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_scandir) },
        .{ .darwin_symbol = "_expf", .linux_equiv = "libm:expf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_expf) },
        .{ .darwin_symbol = "_exp2f", .linux_equiv = "libm:exp2f", .status = .THIN_SHIM, .address = @intFromPtr(&shim_exp2f) },
        .{ .darwin_symbol = "_logf", .linux_equiv = "libm:logf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_logf) },
        .{ .darwin_symbol = "_log2f", .linux_equiv = "libm:log2f", .status = .THIN_SHIM, .address = @intFromPtr(&shim_log2f) },
        .{ .darwin_symbol = "_log10f", .linux_equiv = "libm:log10f", .status = .THIN_SHIM, .address = @intFromPtr(&shim_log10f) },
        .{ .darwin_symbol = "_log1pf", .linux_equiv = "libm:log1pf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_log1pf) },
        .{ .darwin_symbol = "_expm1f", .linux_equiv = "libm:expm1f", .status = .THIN_SHIM, .address = @intFromPtr(&shim_expm1f) },
        .{ .darwin_symbol = "_sinf", .linux_equiv = "libm:sinf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sinf) },
        .{ .darwin_symbol = "_cosf", .linux_equiv = "libm:cosf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cosf) },
        .{ .darwin_symbol = "_tanf", .linux_equiv = "libm:tanf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tanf) },
        .{ .darwin_symbol = "_asinf", .linux_equiv = "libm:asinf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_asinf) },
        .{ .darwin_symbol = "_acosf", .linux_equiv = "libm:acosf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_acosf) },
        .{ .darwin_symbol = "_atanf", .linux_equiv = "libm:atanf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_atanf) },
        .{ .darwin_symbol = "_atan2f", .linux_equiv = "libm:atan2f", .status = .THIN_SHIM, .address = @intFromPtr(&shim_atan2f) },
        .{ .darwin_symbol = "_sinhf", .linux_equiv = "libm:sinhf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sinhf) },
        .{ .darwin_symbol = "_coshf", .linux_equiv = "libm:coshf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_coshf) },
        .{ .darwin_symbol = "_tanhf", .linux_equiv = "libm:tanhf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tanhf) },
        .{ .darwin_symbol = "_cbrtf", .linux_equiv = "libm:cbrtf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_cbrtf) },
        .{ .darwin_symbol = "_hypotf", .linux_equiv = "libm:hypotf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_hypotf) },
        .{ .darwin_symbol = "_sqrtf", .linux_equiv = "libm:sqrtf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sqrtf) },
        .{ .darwin_symbol = "_ceilf", .linux_equiv = "libm:ceilf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ceilf) },
        .{ .darwin_symbol = "_floorf", .linux_equiv = "libm:floorf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_floorf) },
        .{ .darwin_symbol = "_fabsf", .linux_equiv = "libm:fabsf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fabsf) },
        .{ .darwin_symbol = "_fmodf", .linux_equiv = "libm:fmodf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fmodf) },
        .{ .darwin_symbol = "_ldexpf", .linux_equiv = "libm:ldexpf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ldexpf) },
        .{ .darwin_symbol = "_frexpf", .linux_equiv = "libm:frexpf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_frexpf) },
        .{ .darwin_symbol = "_rintf", .linux_equiv = "libm:rintf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_rintf) },
        .{ .darwin_symbol = "_roundf", .linux_equiv = "libm:roundf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_roundf) },
        .{ .darwin_symbol = "_truncf", .linux_equiv = "libm:truncf", .status = .THIN_SHIM, .address = @intFromPtr(&shim_truncf) },
        .{ .darwin_symbol = "_realpath", .linux_equiv = "libm:realpath", .status = .THIN_SHIM, .address = @intFromPtr(&shim_realpath) },
        .{ .darwin_symbol = "_timezone", .linux_equiv = "data:libc timezone", .status = .REIMPLEMENTED, .address = @intFromPtr(&timezone) },
        .{ .darwin_symbol = "_tzname", .linux_equiv = "data:libc tzname", .status = .REIMPLEMENTED, .address = @intFromPtr(&tzname) },
        .{ .darwin_symbol = "_setuid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setgid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_seteuid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setegid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setreuid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setregid", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_privilege_change) },
        .{ .darwin_symbol = "_setgroups", .linux_equiv = "deny:EPERM", .status = .THIN_SHIM, .address = @intFromPtr(&shim_deny_setgroups) },
        .{ .darwin_symbol = "_sched_yield", .linux_equiv = "libc:sched_yield", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sched_yield) },
        .{ .darwin_symbol = "_setpgid", .linux_equiv = "libc:setpgid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&setpgid) },
        .{ .darwin_symbol = "_socket", .linux_equiv = "libc:socket(AF mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_socket) },
        .{ .darwin_symbol = "_bind", .linux_equiv = "libc:bind(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_bind) },
        .{ .darwin_symbol = "_connect", .linux_equiv = "libc:connect(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_connect) },
        .{ .darwin_symbol = "_accept", .linux_equiv = "libc:accept(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_accept) },
        .{ .darwin_symbol = "_getsockname", .linux_equiv = "libc:getsockname(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getsockname) },
        .{ .darwin_symbol = "_getpeername", .linux_equiv = "libc:getpeername(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getpeername) },
        .{ .darwin_symbol = "_sendto", .linux_equiv = "libc:sendto(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sendto) },
        .{ .darwin_symbol = "_recvfrom", .linux_equiv = "libc:recvfrom(sockaddr translated)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_recvfrom) },
        .{ .darwin_symbol = "_setsockopt", .linux_equiv = "libc:setsockopt(SO_NOSIGPIPE ignored)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setsockopt) },
        .{ .darwin_symbol = "_getsockopt", .linux_equiv = "libc:getsockopt(SO_* mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getsockopt) },
        .{ .darwin_symbol = "_listen", .linux_equiv = "libc:listen", .status = .THIN_SHIM, .address = @intFromPtr(&shim_listen) },
        .{ .darwin_symbol = "_shutdown", .linux_equiv = "libc:shutdown", .status = .THIN_SHIM, .address = @intFromPtr(&shim_shutdown) },
        .{ .darwin_symbol = "_fseeko", .linux_equiv = "libc:fseeko(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fseeko) },
        .{ .darwin_symbol = "_fsetxattr", .linux_equiv = "libc:fsetxattr(no position)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fsetxattr) },
        .{ .darwin_symbol = "_writev", .linux_equiv = "libc:writev(iovec 16B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&writev) },
        .{ .darwin_symbol = "_preadv", .linux_equiv = "libc:preadv(iovec 16B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&preadv) },
        .{ .darwin_symbol = "_pwritev", .linux_equiv = "libc:pwritev(iovec 16B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pwritev) },
        .{ .darwin_symbol = "_readv", .linux_equiv = "libc:readv(iovec 16B)", .status = .NATIVE_MAPPING, .address = @intFromPtr(&readv) },
        .{ .darwin_symbol = "_sigaltstack", .linux_equiv = "linux:sigaltstack(mapped)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sigaltstack) },
        .{ .darwin_symbol = "_kill", .linux_equiv = "libc:kill(mapped_sig)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_kill) },
        .{ .darwin_symbol = "_localeconv", .linux_equiv = "libc:localeconv", .status = .NATIVE_MAPPING, .address = @intFromPtr(&localeconv) },
        .{ .darwin_symbol = "_uselocale", .linux_equiv = "libc:uselocale", .status = .NATIVE_MAPPING, .address = @intFromPtr(&uselocale) },
        .{ .darwin_symbol = "_flockfile", .linux_equiv = "libc:flockfile(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_flockfile) },
        .{ .darwin_symbol = "_funlockfile", .linux_equiv = "libc:funlockfile(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_funlockfile) },
        .{ .darwin_symbol = "_putc_unlocked", .linux_equiv = "libc:putc_unlocked(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_putc_unlocked) },
        .{ .darwin_symbol = "_freopen", .linux_equiv = "libc:freopen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_freopen) },
        .{ .darwin_symbol = "_vprintf", .linux_equiv = "libc:vprintf", .status = .NATIVE_MAPPING, .address = @intFromPtr(&vprintf) },
        .{ .darwin_symbol = "_setvbuf", .linux_equiv = "libc:setvbuf(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setvbuf) },
        .{ .darwin_symbol = "_popen$DARWIN_EXTSN", .linux_equiv = "libc:popen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_popen) },
        .{ .darwin_symbol = "_pclose", .linux_equiv = "libc:pclose(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pclose) },
        .{ .darwin_symbol = "_lseek", .linux_equiv = "libc:lseek", .status = .THIN_SHIM, .address = @intFromPtr(&shim_lseek) },
        .{ .darwin_symbol = "_dup2", .linux_equiv = "libc:dup2", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dup2) },
        .{ .darwin_symbol = "_waitpid", .linux_equiv = "libc:waitpid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&waitpid) },
        .{ .darwin_symbol = "_execl", .linux_equiv = "libc:execl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&execl) },
        .{ .darwin_symbol = "_execv", .linux_equiv = "libc:execv(brew paths)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_execv) },
        .{ .darwin_symbol = "_execvp", .linux_equiv = "libc:execvp(guest Mach-O re-exec)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_execvp) },
        .{ .darwin_symbol = "_openat", .linux_equiv = "libc:openat(mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_openat) },
        .{ .darwin_symbol = "_fstatat$INODE64", .linux_equiv = "linux:fstatat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstatat) },
        .{ .darwin_symbol = "_fstatat64", .linux_equiv = "linux:fstatat->DarwinStat64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstatat) },
        .{ .darwin_symbol = "_fdopendir$INODE64", .linux_equiv = "libc:fdopendir", .status = .THIN_SHIM, .address = @intFromPtr(&fs_shim.shim_fdopendir) },
        .{ .darwin_symbol = "_readlinkat", .linux_equiv = "libc:readlinkat(mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&fs_shim.shim_readlinkat) },
        .{ .darwin_symbol = "_mkstemp", .linux_equiv = "libc:mkstemp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mkstemp) },
        .{ .darwin_symbol = "_mkostemp", .linux_equiv = "libc:mkostemp(mapped_O)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_mkostemp) },
        .{ .darwin_symbol = "_rename", .linux_equiv = "libc:rename", .status = .NATIVE_MAPPING, .address = @intFromPtr(&rename) },
        .{ .darwin_symbol = "_chmod", .linux_equiv = "libc:chmod", .status = .THIN_SHIM, .address = @intFromPtr(&shim_chmod) },
        .{ .darwin_symbol = "_umask", .linux_equiv = "libc:umask", .status = .NATIVE_MAPPING, .address = @intFromPtr(&umask) },
        .{ .darwin_symbol = "_stpcpy", .linux_equiv = "libc:stpcpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&stpcpy) },
        .{ .darwin_symbol = "_strnlen", .linux_equiv = "libc:strnlen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strnlen) },
        .{ .darwin_symbol = "_strtoimax", .linux_equiv = "libc:strtoimax", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtoimax) },
        .{ .darwin_symbol = "_tzset", .linux_equiv = "libc:tzset", .status = .NATIVE_MAPPING, .address = @intFromPtr(&tzset) },
        .{ .darwin_symbol = "_timespec_get", .linux_equiv = "libc:timespec_get", .status = .NATIVE_MAPPING, .address = @intFromPtr(&timespec_get) },
        .{ .darwin_symbol = "_clock", .linux_equiv = "libc:clock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&clock) },
        .{ .darwin_symbol = "_sysconf", .linux_equiv = "libc:sysconf(mapped_SC)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_sysconf) },
        .{ .darwin_symbol = "_pthread_cond_init", .linux_equiv = "libpthread:pthread_cond_init", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_init) },
        .{ .darwin_symbol = "_pthread_cond_destroy", .linux_equiv = "libpthread:pthread_cond_destroy", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_destroy) },
        .{ .darwin_symbol = "_pthread_cond_wait", .linux_equiv = "libpthread:pthread_cond_wait", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_wait) },
        .{ .darwin_symbol = "_pthread_cond_timedwait", .linux_equiv = "libpthread:pthread_cond_timedwait", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_timedwait) },
        .{ .darwin_symbol = "_pthread_cond_signal", .linux_equiv = "libpthread:pthread_cond_signal", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_signal) },
        .{ .darwin_symbol = "_pthread_cond_broadcast", .linux_equiv = "libpthread:pthread_cond_broadcast", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_cond_broadcast) },
        .{ .darwin_symbol = "_mbrtowc", .linux_equiv = "libc:mbrtowc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbrtowc) },
        .{ .darwin_symbol = "_mbsinit", .linux_equiv = "libc:mbsinit", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbsinit) },
        .{ .darwin_symbol = "_wcrtomb", .linux_equiv = "libc:wcrtomb", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcrtomb) },
        .{ .darwin_symbol = "_mbsrtowcs", .linux_equiv = "libc:mbsrtowcs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbsrtowcs) },
        .{ .darwin_symbol = "_btowc", .linux_equiv = "libc:btowc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&btowc) },
        .{ .darwin_symbol = "_wctob", .linux_equiv = "libc:wctob", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wctob) },
        .{ .darwin_symbol = "_wcwidth", .linux_equiv = "libc:wcwidth", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcwidth) },
        .{ .darwin_symbol = "_wctype", .linux_equiv = "libc:wctype", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wctype) },
        .{ .darwin_symbol = "_wcslen", .linux_equiv = "libc:wcslen", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcslen) },
        .{ .darwin_symbol = "_wcscat", .linux_equiv = "libc:wcscat", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wcscat) },
        .{ .darwin_symbol = "_wmemcpy", .linux_equiv = "libc:wmemcpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wmemcpy) },
        .{ .darwin_symbol = "_wmemchr", .linux_equiv = "libc:wmemchr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wmemchr) },
        .{ .darwin_symbol = "_isalnum", .linux_equiv = "libc:isalnum", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isalnum) },
        .{ .darwin_symbol = "_isalpha", .linux_equiv = "libc:isalpha", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isalpha) },
        .{ .darwin_symbol = "_isblank", .linux_equiv = "libc:isblank", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isblank) },
        .{ .darwin_symbol = "_iscntrl", .linux_equiv = "libc:iscntrl", .status = .NATIVE_MAPPING, .address = @intFromPtr(&iscntrl) },
        .{ .darwin_symbol = "_isdigit", .linux_equiv = "libc:isdigit", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isdigit) },
        .{ .darwin_symbol = "_isgraph", .linux_equiv = "libc:isgraph", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isgraph) },
        .{ .darwin_symbol = "_islower", .linux_equiv = "libc:islower", .status = .NATIVE_MAPPING, .address = @intFromPtr(&islower) },
        .{ .darwin_symbol = "_isprint", .linux_equiv = "libc:isprint", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isprint) },
        .{ .darwin_symbol = "_ispunct", .linux_equiv = "libc:ispunct", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ispunct) },
        .{ .darwin_symbol = "_isspace", .linux_equiv = "libc:isspace", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isspace) },
        .{ .darwin_symbol = "_isupper", .linux_equiv = "libc:isupper", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isupper) },
        .{ .darwin_symbol = "_isxdigit", .linux_equiv = "libc:isxdigit", .status = .NATIVE_MAPPING, .address = @intFromPtr(&isxdigit) },
        .{ .darwin_symbol = "_mach_task_self_", .linux_equiv = "stub:mach_task_self", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&darwin_mach_task_self) },
        .{ .darwin_symbol = "_mach_port_deallocate", .linux_equiv = "stub:mach_port_deallocate", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_mach_port_deallocate) },
        .{ .darwin_symbol = "_vm_region_64", .linux_equiv = "stub:vm_region_64(KERN_INVALID_ADDRESS)", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_vm_region_64) },
        .{ .darwin_symbol = "_acl_init", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_ptr) },
        .{ .darwin_symbol = "_acl_get_fd", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_ptr) },
        .{ .darwin_symbol = "_acl_get_file", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_ptr) },
        .{ .darwin_symbol = "_acl_set_fd", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_int) },
        .{ .darwin_symbol = "_acl_set_file", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_int) },
        .{ .darwin_symbol = "_acl_get_entry", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_int) },
        .{ .darwin_symbol = "_acl_free", .linux_equiv = "stub:acl_free_nop", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_free) },
        .{ .darwin_symbol = "___tolower", .linux_equiv = "reimplemented:tolower", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_tolower) },
        .{ .darwin_symbol = "____chkstk_darwin", .linux_equiv = "reimplemented:chkstk_nop", .status = .THIN_SHIM, .address = @intFromPtr(&shim_chkstk_darwin) },
        .{ .darwin_symbol = "_opendir$INODE64", .linux_equiv = "libc:opendir(brew paths)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_opendir_brew) },
        .{ .darwin_symbol = "_readdir$INODE64", .linux_equiv = "libc:readdir->DarwinDirent64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_readdir) },
        .{ .darwin_symbol = "_readdir_r$INODE64", .linux_equiv = "libc:readdir_r(DarwinDirent64)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_readdir_r) },
        .{ .darwin_symbol = "_closedir", .linux_equiv = "libc:closedir", .status = .THIN_SHIM, .address = @intFromPtr(&fs_shim.shim_closedir) },
        .{ .darwin_symbol = "_nl_langinfo", .linux_equiv = "libc:nl_langinfo(CODESET 0->14)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_nl_langinfo) },
        .{ .darwin_symbol = "_atoi", .linux_equiv = "libc:atoi", .status = .NATIVE_MAPPING, .address = @intFromPtr(&atoi) },
        .{ .darwin_symbol = "_strchr", .linux_equiv = "libc:strchr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strchr) },
        .{ .darwin_symbol = "_strrchr", .linux_equiv = "libc:strrchr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strrchr) },
        .{ .darwin_symbol = "_strstr", .linux_equiv = "libc:strstr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strstr) },
        .{ .darwin_symbol = "_strtok", .linux_equiv = "libc:strtok", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtok) },
        .{ .darwin_symbol = "_strtoul", .linux_equiv = "libc:strtoul", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtoul) },
        .{ .darwin_symbol = "_strcasecmp", .linux_equiv = "libc:strcasecmp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcasecmp) },
        .{ .darwin_symbol = "_strcoll", .linux_equiv = "libc:strcoll", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcoll) },
        .{ .darwin_symbol = "_strcpy", .linux_equiv = "libc:strcpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcpy) },
        .{ .darwin_symbol = "_strncpy", .linux_equiv = "libc:strncpy", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strncpy) },
        .{ .darwin_symbol = "_strncmp", .linux_equiv = "libc:strncmp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strncmp) },
        .{ .darwin_symbol = "_memchr", .linux_equiv = "libc:memchr", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memchr) },
        .{ .darwin_symbol = "_memcmp", .linux_equiv = "libc:memcmp", .status = .NATIVE_MAPPING, .address = @intFromPtr(&memcmp) },
        .{ .darwin_symbol = "_qsort", .linux_equiv = "libc:qsort", .status = .NATIVE_MAPPING, .address = @intFromPtr(&qsort) },
        .{ .darwin_symbol = "_fputc", .linux_equiv = "libc:fputc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fputc) },
        .{ .darwin_symbol = "_putchar", .linux_equiv = "libc:fputc(Darwin stdout)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_putchar) },
        .{ .darwin_symbol = "_ceil", .linux_equiv = "libm:ceil", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ceil) },
        .{ .darwin_symbol = "_posix_memalign", .linux_equiv = "libc:posix_memalign", .status = .NATIVE_MAPPING, .address = @intFromPtr(&posix_memalign) },
        .{ .darwin_symbol = "_fputs", .linux_equiv = "libc:fputs(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fputs) },
        .{ .darwin_symbol = "_putc", .linux_equiv = "libc:fputc(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fputc) },
        .{ .darwin_symbol = "_mbstowcs", .linux_equiv = "libc:mbstowcs", .status = .NATIVE_MAPPING, .address = @intFromPtr(&mbstowcs) },
        .{ .darwin_symbol = "_time", .linux_equiv = "libc:time", .status = .NATIVE_MAPPING, .address = @intFromPtr(&time) },
        .{ .darwin_symbol = "_difftime", .linux_equiv = "libc:difftime", .status = .THIN_SHIM, .address = @intFromPtr(&shim_difftime) },
        .{ .darwin_symbol = "_tmpfile", .linux_equiv = "libc:tmpfile", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tmpfile) },
        .{ .darwin_symbol = "_tmpnam", .linux_equiv = "libc:tmpnam", .status = .THIN_SHIM, .address = @intFromPtr(&shim_tmpnam) },
        .{ .darwin_symbol = "_abs", .linux_equiv = "libc:abs", .status = .THIN_SHIM, .address = @intFromPtr(&shim_abs) },
        .{ .darwin_symbol = "_labs", .linux_equiv = "libc:labs", .status = .THIN_SHIM, .address = @intFromPtr(&shim_labs) },
        .{ .darwin_symbol = "_llabs", .linux_equiv = "libc:llabs", .status = .THIN_SHIM, .address = @intFromPtr(&shim_llabs) },
        .{ .darwin_symbol = "_strtoull", .linux_equiv = "libc:strtoull", .status = .THIN_SHIM, .address = @intFromPtr(&shim_strtoull) },
        .{ .darwin_symbol = "_lrand48", .linux_equiv = "libc:lrand48", .status = .THIN_SHIM, .address = @intFromPtr(&shim_lrand48) },
        .{ .darwin_symbol = "_div", .linux_equiv = "libc:div", .status = .THIN_SHIM, .address = @intFromPtr(&shim_div) },
        .{ .darwin_symbol = "_ldiv", .linux_equiv = "libc:ldiv", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ldiv) },
        .{ .darwin_symbol = "_localtime", .linux_equiv = "libc:localtime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&localtime) },
        .{ .darwin_symbol = "_strftime", .linux_equiv = "libc:strftime", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strftime) },
        .{ .darwin_symbol = "_setlocale", .linux_equiv = "libc:setlocale(mapped_LC)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_setlocale) },
        .{ .darwin_symbol = "_gethostname", .linux_equiv = "libc:gethostname", .status = .NATIVE_MAPPING, .address = @intFromPtr(&gethostname) },
        .{ .darwin_symbol = "_readlink", .linux_equiv = "libc:readlink", .status = .NATIVE_MAPPING, .address = @intFromPtr(&readlink) },
        .{ .darwin_symbol = "_realpath$DARWIN_EXTSN", .linux_equiv = "libc:realpath", .status = .NATIVE_MAPPING, .address = @intFromPtr(&realpath) },
        .{ .darwin_symbol = "_getpwuid", .linux_equiv = "linux:getpwuid->DarwinPasswd", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_getpwuid) },
        .{ .darwin_symbol = "_getgrgid", .linux_equiv = "libc:getgrgid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getgrgid) },
        .{ .darwin_symbol = "_dlopen", .linux_equiv = "dyld:shim_dlopen", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dlopen) },
        .{ .darwin_symbol = "_dlsym", .linux_equiv = "dyld:shim_dlsym", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dlsym) },
        .{ .darwin_symbol = "_objc_msgSend", .linux_equiv = "reimplemented:libobjc_msgSend_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_msgSend) },
        .{ .darwin_symbol = "_objc_msgSendSuper", .linux_equiv = "reimplemented:libobjc_msgSendSuper_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_msgSendSuper) },
        .{ .darwin_symbol = "_objc_msgSendSuper2", .linux_equiv = "reimplemented:libobjc_msgSendSuper2_x86_64", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_msgSendSuper2) },
        .{ .darwin_symbol = "__objc_empty_cache", .linux_equiv = "data:objc_empty_cache", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.objc_empty_cache) },
        .{ .darwin_symbol = "_objc_alloc", .linux_equiv = "reimplemented:objc_alloc", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_alloc) },
        .{ .darwin_symbol = "_objc_alloc_init", .linux_equiv = "reimplemented:objc_alloc_init", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_alloc_init) },
        .{ .darwin_symbol = "_objc_retain", .linux_equiv = "reimplemented:objc_retain", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_retain) },
        .{ .darwin_symbol = "_objc_release", .linux_equiv = "reimplemented:objc_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_release) },
        .{ .darwin_symbol = "_objc_autorelease", .linux_equiv = "reimplemented:objc_autorelease", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_autorelease) },
        .{ .darwin_symbol = "_objc_retainAutorelease", .linux_equiv = "reimplemented:objc_retainAutorelease", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_retainAutorelease) },
        .{ .darwin_symbol = "_objc_retainAutoreleasedReturnValue", .linux_equiv = "reimplemented:objc_retainAutoreleasedReturnValue", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_retainAutoreleasedReturnValue) },
        .{ .darwin_symbol = "_objc_autoreleaseReturnValue", .linux_equiv = "reimplemented:objc_autoreleaseReturnValue", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_autoreleaseReturnValue) },
        .{ .darwin_symbol = "_objc_autoreleasePoolPush", .linux_equiv = "reimplemented:objc_autoreleasePoolPush", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_autoreleasePoolPush) },
        .{ .darwin_symbol = "_objc_autoreleasePoolPop", .linux_equiv = "reimplemented:objc_autoreleasePoolPop", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_autoreleasePoolPop) },
        .{ .darwin_symbol = "_objc_opt_class", .linux_equiv = "reimplemented:objc_opt_class", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_opt_class) },
        .{ .darwin_symbol = "_objc_opt_isKindOfClass", .linux_equiv = "reimplemented:objc_opt_isKindOfClass", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_opt_isKindOfClass) },
        .{ .darwin_symbol = "_objc_opt_respondsToSelector", .linux_equiv = "reimplemented:objc_opt_respondsToSelector", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_opt_respondsToSelector) },
        .{ .darwin_symbol = "_objc_storeStrong", .linux_equiv = "reimplemented:objc_storeStrong", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_storeStrong) },
        .{ .darwin_symbol = "_objc_getClass", .linux_equiv = "reimplemented:objc_getClass", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_getClass) },
        .{ .darwin_symbol = "_sel_registerName", .linux_equiv = "reimplemented:sel_registerName", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_sel_registerName) },
        .{ .darwin_symbol = "_class_createInstance", .linux_equiv = "reimplemented:class_createInstance", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_class_createInstance) },
        .{ .darwin_symbol = "_object_getClass", .linux_equiv = "reimplemented:object_getClass", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_object_getClass) },
        .{ .darwin_symbol = "_objc_enumerationMutation", .linux_equiv = "reimplemented:objc_enumerationMutation", .status = .REIMPLEMENTED, .address = @intFromPtr(&objc_shim.shim_objc_enumerationMutation) },
        .{ .darwin_symbol = "___CFConstantStringClassReference", .linux_equiv = "foundation:CFConstantStringClass", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSConstantString) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSObject", .linux_equiv = "foundation:NSObject", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSObject) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSObject", .linux_equiv = "foundation:NSObject_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSObject) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSString", .linux_equiv = "foundation:NSString", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSString) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSString", .linux_equiv = "foundation:NSString_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSString) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSData", .linux_equiv = "foundation:NSData", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSData) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSData", .linux_equiv = "foundation:NSData_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSData) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSArray", .linux_equiv = "foundation:NSArray", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSArray) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSArray", .linux_equiv = "foundation:NSArray_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSArray) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSMutableArray", .linux_equiv = "foundation:NSMutableArray", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSMutableArray) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSMutableArray", .linux_equiv = "foundation:NSMutableArray_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSMutableArray) },
        .{ .darwin_symbol = "_OBJC_CLASS_$_NSAutoreleasePool", .linux_equiv = "foundation:NSAutoreleasePool", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_CLASS_NSAutoreleasePool) },
        .{ .darwin_symbol = "_OBJC_METACLASS_$_NSAutoreleasePool", .linux_equiv = "foundation:NSAutoreleasePool_meta", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.OBJC_METACLASS_NSAutoreleasePool) },
        .{ .darwin_symbol = "_NSLog", .linux_equiv = "foundation:NSLog", .status = .REIMPLEMENTED, .address = @intFromPtr(&foundation.shim_NSLog) },
        .{ .darwin_symbol = "_swift_allocObject", .linux_equiv = "swift:swift_allocObject", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_allocObject) },
        .{ .darwin_symbol = "_swift_retain", .linux_equiv = "swift:swift_retain", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_retain) },
        .{ .darwin_symbol = "_swift_release", .linux_equiv = "swift:swift_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_release) },
        .{ .darwin_symbol = "_swift_retainCount", .linux_equiv = "swift:swift_retainCount", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_retainCount) },
        .{ .darwin_symbol = "_swift_deallocObject", .linux_equiv = "swift:swift_deallocObject", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_deallocObject) },
        .{ .darwin_symbol = "_swift_deallocClassInstance", .linux_equiv = "swift:swift_deallocClassInstance", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_deallocClassInstance) },
        .{ .darwin_symbol = "_swift_once", .linux_equiv = "swift:swift_once", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_once) },
        .{ .darwin_symbol = "_swift_beginAccess", .linux_equiv = "swift:swift_beginAccess", .status = .THIN_SHIM, .address = @intFromPtr(&swift_shim.shim_swift_beginAccess) },
        .{ .darwin_symbol = "_swift_endAccess", .linux_equiv = "swift:swift_endAccess", .status = .THIN_SHIM, .address = @intFromPtr(&swift_shim.shim_swift_endAccess) },
        .{ .darwin_symbol = "_swift_bridgeObjectRetain", .linux_equiv = "swift:swift_bridgeObjectRetain", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_bridgeObjectRetain) },
        .{ .darwin_symbol = "_swift_bridgeObjectRelease", .linux_equiv = "swift:swift_bridgeObjectRelease", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_bridgeObjectRelease) },
        .{ .darwin_symbol = "_swift_unknownObjectRetain", .linux_equiv = "swift:swift_unknownObjectRetain", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_unknownObjectRetain) },
        .{ .darwin_symbol = "_swift_unknownObjectRelease", .linux_equiv = "swift:swift_unknownObjectRelease", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_unknownObjectRelease) },
        .{ .darwin_symbol = "_swift_getObjectType", .linux_equiv = "swift:swift_getObjectType", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_getObjectType) },
        .{ .darwin_symbol = "_swift_deletedMethodError", .linux_equiv = "swift:swift_deletedMethodError", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_deletedMethodError) },
        .{ .darwin_symbol = "_swift_retain_n", .linux_equiv = "swift:swift_retain_n", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_retain_n) },
        .{ .darwin_symbol = "_swift_release_n", .linux_equiv = "swift:swift_release_n", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_release_n) },
        .{ .darwin_symbol = "_swift_allocBox", .linux_equiv = "swift:swift_allocBox", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_allocBox) },
        .{ .darwin_symbol = "_swift_projectBox", .linux_equiv = "swift:swift_projectBox", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_projectBox) },
        .{ .darwin_symbol = "_swift_errorRetain", .linux_equiv = "swift:swift_errorRetain", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_errorRetain) },
        .{ .darwin_symbol = "_swift_errorRelease", .linux_equiv = "swift:swift_errorRelease", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_errorRelease) },
        .{ .darwin_symbol = "_swift_willThrow", .linux_equiv = "swift:swift_willThrow", .status = .THIN_SHIM, .address = @intFromPtr(&swift_shim.shim_swift_willThrow) },
        .{ .darwin_symbol = "_swift_unexpectedError", .linux_equiv = "swift:swift_unexpectedError", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_unexpectedError) },
        .{ .darwin_symbol = "_$sSiN", .linux_equiv = "swift:Int_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_int) },
        .{ .darwin_symbol = "_$sSuN", .linux_equiv = "swift:UInt_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_uint) },
        .{ .darwin_symbol = "_$sSbN", .linux_equiv = "swift:Bool_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_bool) },
        .{ .darwin_symbol = "_$sSSN", .linux_equiv = "swift:String_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_string) },
        .{ .darwin_symbol = "_$sytN", .linux_equiv = "swift:Void_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_void) },
        .{ .darwin_symbol = "_$sypN", .linux_equiv = "swift:Any_metadata", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_meta_any) },
        .{ .darwin_symbol = "_$sSiWV", .linux_equiv = "swift:Int_vwt", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_vwt_int) },
        .{ .darwin_symbol = "_$sSbWV", .linux_equiv = "swift:Bool_vwt", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_vwt_bool) },
        .{ .darwin_symbol = "_$sSSWV", .linux_equiv = "swift:String_vwt", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.swift_vwt_string) },
        .{ .darwin_symbol = "_$sSS21_builtinStringLiteral17utf8CodeUnitCount7isASCIISSBp_BwBi1_tcfC", .linux_equiv = "swift:String.init_literal", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_stringInitBuiltin) },
        .{ .darwin_symbol = "_$sSS5countSivg", .linux_equiv = "swift:String.count", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_stringCount) },
        .{ .darwin_symbol = "_$sSS2eeoiySbSS_SStFZ", .linux_equiv = "swift:String.==", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_stringEquals) },
        .{ .darwin_symbol = "_$ss27_allocateUninitializedArrayySayxG_BptBwlF", .linux_equiv = "swift:_allocateUninitializedArray", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_allocateUninitializedArray) },
        .{ .darwin_symbol = "_$ss27_finalizeUninitializedArrayySayxGABnlF", .linux_equiv = "swift:_finalizeUninitializedArray", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_finalizeUninitializedArray) },
        .{ .darwin_symbol = "_$ss5print_9separator10terminatoryypd_S2StF", .linux_equiv = "swift:print", .status = .REIMPLEMENTED, .address = @intFromPtr(&swift_shim.shim_swift_print) },
        .{ .darwin_symbol = "__swift_stdlib_nfd_decompositions", .linux_equiv = "swift:unicode_nfd_table_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.swift_stdlib_nfd_decompositions) },
        .{ .darwin_symbol = "__swift_stdlib_getNormData", .linux_equiv = "swift:unicode_norm_data_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_getNormData) },
        .{ .darwin_symbol = "__swift_stdlib_getGraphemeBreakProperty", .linux_equiv = "swift:unicode_grapheme_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_getGraphemeBreakProperty) },
        .{ .darwin_symbol = "__swift_stdlib_isExtendedPictographic", .linux_equiv = "swift:unicode_pictographic_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_isExtendedPictographic) },
        .{ .darwin_symbol = "__swift_stdlib_isInCB_Consonant", .linux_equiv = "swift:unicode_incb_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_isInCB_Consonant) },
        .{ .darwin_symbol = "__swift_stdlib_getComposition", .linux_equiv = "swift:unicode_composition_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_getComposition) },
        .{ .darwin_symbol = "__swift_stdlib_getDecompositionEntry", .linux_equiv = "swift:unicode_decomposition_stub", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&swift_shim.shim_swift_stdlib_getDecompositionEntry) },
        .{ .darwin_symbol = "__NSConcreteStackBlock", .linux_equiv = "blocks:NSConcreteStackBlock", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.NSConcreteStackBlock) },
        .{ .darwin_symbol = "__NSConcreteGlobalBlock", .linux_equiv = "blocks:NSConcreteGlobalBlock", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.NSConcreteGlobalBlock) },
        .{ .darwin_symbol = "__NSConcreteMallocBlock", .linux_equiv = "blocks:NSConcreteMallocBlock", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.NSConcreteMallocBlock) },
        .{ .darwin_symbol = "__Block_copy", .linux_equiv = "blocks:_Block_copy", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_Block_copy) },
        .{ .darwin_symbol = "__Block_release", .linux_equiv = "blocks:_Block_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_Block_release) },
        .{ .darwin_symbol = "__Block_object_assign", .linux_equiv = "blocks:_Block_object_assign", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_Block_object_assign) },
        .{ .darwin_symbol = "__Block_object_dispose", .linux_equiv = "blocks:_Block_object_dispose", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_Block_object_dispose) },
        .{ .darwin_symbol = "__dispatch_main_q", .linux_equiv = "gcd:dispatch_main_q", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.dispatch_main_q) },
        .{ .darwin_symbol = "__dispatch_queue_attr_concurrent", .linux_equiv = "gcd:dispatch_queue_attr_concurrent", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.dispatch_queue_attr_concurrent) },
        .{ .darwin_symbol = "_dispatch_get_global_queue", .linux_equiv = "gcd:dispatch_get_global_queue", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_get_global_queue) },
        .{ .darwin_symbol = "_dispatch_queue_create", .linux_equiv = "gcd:dispatch_queue_create", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_queue_create) },
        .{ .darwin_symbol = "_dispatch_queue_get_label", .linux_equiv = "gcd:dispatch_queue_get_label", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_queue_get_label) },
        .{ .darwin_symbol = "_dispatch_async_f", .linux_equiv = "gcd:dispatch_async_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_async_f) },
        .{ .darwin_symbol = "_dispatch_sync_f", .linux_equiv = "gcd:dispatch_sync_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_sync_f) },
        .{ .darwin_symbol = "_dispatch_async", .linux_equiv = "gcd:dispatch_async", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_async) },
        .{ .darwin_symbol = "_dispatch_sync", .linux_equiv = "gcd:dispatch_sync", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_sync) },
        .{ .darwin_symbol = "_dispatch_apply_f", .linux_equiv = "gcd:dispatch_apply_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_apply_f) },
        .{ .darwin_symbol = "_dispatch_once_f", .linux_equiv = "gcd:dispatch_once_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_once_f) },
        .{ .darwin_symbol = "_dispatch_once", .linux_equiv = "gcd:dispatch_once", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_once) },
        .{ .darwin_symbol = "_dispatch_group_create", .linux_equiv = "gcd:dispatch_group_create", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_create) },
        .{ .darwin_symbol = "_dispatch_group_enter", .linux_equiv = "gcd:dispatch_group_enter", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_enter) },
        .{ .darwin_symbol = "_dispatch_group_leave", .linux_equiv = "gcd:dispatch_group_leave", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_leave) },
        .{ .darwin_symbol = "_dispatch_group_wait", .linux_equiv = "gcd:dispatch_group_wait", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_wait) },
        .{ .darwin_symbol = "_dispatch_group_async_f", .linux_equiv = "gcd:dispatch_group_async_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_async_f) },
        .{ .darwin_symbol = "_dispatch_group_async", .linux_equiv = "gcd:dispatch_group_async", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_async) },
        .{ .darwin_symbol = "_dispatch_group_notify_f", .linux_equiv = "gcd:dispatch_group_notify_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_notify_f) },
        .{ .darwin_symbol = "_dispatch_group_notify", .linux_equiv = "gcd:dispatch_group_notify", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_group_notify) },
        .{ .darwin_symbol = "_dispatch_semaphore_create", .linux_equiv = "gcd:dispatch_semaphore_create", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_semaphore_create) },
        .{ .darwin_symbol = "_dispatch_semaphore_wait", .linux_equiv = "gcd:dispatch_semaphore_wait", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_semaphore_wait) },
        .{ .darwin_symbol = "_dispatch_semaphore_signal", .linux_equiv = "gcd:dispatch_semaphore_signal", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_semaphore_signal) },
        .{ .darwin_symbol = "_dispatch_retain", .linux_equiv = "gcd:dispatch_retain", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_retain) },
        .{ .darwin_symbol = "_dispatch_release", .linux_equiv = "gcd:dispatch_release", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_release) },
        .{ .darwin_symbol = "_dispatch_time", .linux_equiv = "gcd:dispatch_time", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_time) },
        .{ .darwin_symbol = "_dispatch_after_f", .linux_equiv = "gcd:dispatch_after_f", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_after_f) },
        .{ .darwin_symbol = "_dispatch_after", .linux_equiv = "gcd:dispatch_after", .status = .REIMPLEMENTED, .address = @intFromPtr(&dispatch_shim.shim_dispatch_after) },
        .{ .darwin_symbol = "___memmove_chk", .linux_equiv = "libc:memmove+bounds", .status = .THIN_SHIM, .address = @intFromPtr(&shim_memmove_chk) },
        .{ .darwin_symbol = "___strlcpy_chk", .linux_equiv = "reimplemented:strlcpy+bounds", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strlcpy_chk) },
        .{ .darwin_symbol = "___strlcat_chk", .linux_equiv = "reimplemented:strlcat+bounds", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_strlcat_chk) },
        .{ .darwin_symbol = "_confstr", .linux_equiv = "reimplemented:confstr", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_confstr) },
        .{ .darwin_symbol = "_dlclose", .linux_equiv = "reimplemented:dlclose", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dlclose) },
        .{ .darwin_symbol = "_dlerror", .linux_equiv = "reimplemented:dlerror", .status = .THIN_SHIM, .address = @intFromPtr(&shim_dlerror) },
        .{ .darwin_symbol = "_flock", .linux_equiv = "libc:flock", .status = .NATIVE_MAPPING, .address = @intFromPtr(&flock) },
        .{ .darwin_symbol = "_fsctl", .linux_equiv = "reimplemented:fsctl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_fsctl) },
        .{ .darwin_symbol = "_statfs$INODE64", .linux_equiv = "linux:statfs->DarwinStatfs64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_statfs) },
        .{ .darwin_symbol = "_statfs", .linux_equiv = "linux:statfs->DarwinStatfs64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_statfs) },
        .{ .darwin_symbol = "_fstatfs$INODE64", .linux_equiv = "linux:fstatfs->DarwinStatfs64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstatfs) },
        .{ .darwin_symbol = "_fstatfs", .linux_equiv = "linux:fstatfs->DarwinStatfs64", .status = .REIMPLEMENTED, .address = @intFromPtr(&fs_shim.shim_fstatfs) },
        .{ .darwin_symbol = "_fsync", .linux_equiv = "libc:fsync", .status = .NATIVE_MAPPING, .address = @intFromPtr(&fsync) },
        .{ .darwin_symbol = "_ftruncate", .linux_equiv = "libc:ftruncate", .status = .NATIVE_MAPPING, .address = @intFromPtr(&ftruncate) },
        .{ .darwin_symbol = "_utimes", .linux_equiv = "libc:utimes(DarwinTimeval)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_utimes) },
        .{ .darwin_symbol = "_futimes", .linux_equiv = "libc:futimes(DarwinTimeval)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_futimes) },
        .{ .darwin_symbol = "_getuid", .linux_equiv = "libc:getuid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&getuid) },
        .{ .darwin_symbol = "_geteuid", .linux_equiv = "libc:geteuid", .status = .NATIVE_MAPPING, .address = @intFromPtr(&geteuid) },
        .{ .darwin_symbol = "_gethostuuid", .linux_equiv = "reimplemented:machine-id", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_gethostuuid) },
        .{ .darwin_symbol = "_malloc_default_zone", .linux_equiv = "reimplemented:malloc_zone", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_malloc_default_zone) },
        .{ .darwin_symbol = "_malloc_create_zone", .linux_equiv = "reimplemented:malloc_zone", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_malloc_create_zone) },
        .{ .darwin_symbol = "_malloc_set_zone_name", .linux_equiv = "reimplemented:malloc_zone", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_malloc_set_zone_name) },
        .{ .darwin_symbol = "_malloc_size", .linux_equiv = "libc:malloc_usable_size", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_size) },
        .{ .darwin_symbol = "_malloc_zone_malloc", .linux_equiv = "libc:malloc", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_zone_malloc) },
        .{ .darwin_symbol = "_malloc_zone_realloc", .linux_equiv = "libc:realloc", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_zone_realloc) },
        .{ .darwin_symbol = "_malloc_zone_free", .linux_equiv = "libc:free", .status = .THIN_SHIM, .address = @intFromPtr(&shim_malloc_zone_free) },
        .{ .darwin_symbol = "_nanosleep", .linux_equiv = "libc:nanosleep", .status = .NATIVE_MAPPING, .address = @intFromPtr(&nanosleep) },
        .{ .darwin_symbol = "_pread", .linux_equiv = "libc:pread", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pread) },
        .{ .darwin_symbol = "_pwrite", .linux_equiv = "libc:pwrite", .status = .NATIVE_MAPPING, .address = @intFromPtr(&pwrite) },
        .{ .darwin_symbol = "_pthread_mutex_trylock", .linux_equiv = "libpthread:pthread_mutex_trylock", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutex_trylock) },
        .{ .darwin_symbol = "_pthread_mutexattr_init", .linux_equiv = "libpthread:pthread_mutexattr_init", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutexattr_init) },
        .{ .darwin_symbol = "_pthread_mutexattr_destroy", .linux_equiv = "libpthread:pthread_mutexattr_destroy", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutexattr_destroy) },
        .{ .darwin_symbol = "_pthread_mutexattr_settype", .linux_equiv = "libpthread:pthread_mutexattr_settype(mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pthread_mutexattr_settype) },
        .{ .darwin_symbol = "_rmdir", .linux_equiv = "libc:rmdir", .status = .THIN_SHIM, .address = @intFromPtr(&shim_rmdir) },
        .{ .darwin_symbol = "_symlink", .linux_equiv = "libc:symlink", .status = .NATIVE_MAPPING, .address = @intFromPtr(&symlink) },
        .{ .darwin_symbol = "_sqrt", .linux_equiv = "libm:sqrt", .status = .NATIVE_MAPPING, .address = @intFromPtr(&sqrt) },
        .{ .darwin_symbol = "_trunc", .linux_equiv = "libm:trunc", .status = .NATIVE_MAPPING, .address = @intFromPtr(&trunc) },
        .{ .darwin_symbol = "_srandomdev", .linux_equiv = "reimplemented:srandomdev", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_srandomdev) },
        .{ .darwin_symbol = "_strcspn", .linux_equiv = "libc:strcspn", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strcspn) },
        .{ .darwin_symbol = "_atof", .linux_equiv = "libc:atof", .status = .NATIVE_MAPPING, .address = @intFromPtr(&atof) },
        .{ .darwin_symbol = "_strtoll", .linux_equiv = "libc:strtoll", .status = .NATIVE_MAPPING, .address = @intFromPtr(&strtoll) },
        .{ .darwin_symbol = "_getrusage", .linux_equiv = "libc:getrusage->DarwinRusage", .status = .THIN_SHIM, .address = @intFromPtr(&shim_getrusage) },
        .{ .darwin_symbol = "_ioctl", .linux_equiv = "libc:ioctl(mapped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ioctl) },
        .{ .darwin_symbol = "_popen", .linux_equiv = "libc:popen(DarwinFile)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_popen) },
        .{ .darwin_symbol = "_readline", .linux_equiv = "reimplemented:readline", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_readline) },
        .{ .darwin_symbol = "_add_history", .linux_equiv = "reimplemented:readline_history", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_add_history) },
        .{ .darwin_symbol = "_clear_history", .linux_equiv = "reimplemented:readline_history(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_clear_history) },
        .{ .darwin_symbol = "_using_history", .linux_equiv = "reimplemented:readline_history(noop)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_using_history) },
        .{ .darwin_symbol = "_read_history", .linux_equiv = "reimplemented:readline_history", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_read_history) },
        .{ .darwin_symbol = "_write_history", .linux_equiv = "reimplemented:readline_history", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_write_history) },
        .{ .darwin_symbol = "_stifle_history", .linux_equiv = "reimplemented:readline_history", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_stifle_history) },
        .{ .darwin_symbol = "_rl_attempted_completion_function", .linux_equiv = "data:readline", .status = .REIMPLEMENTED, .address = @intFromPtr(&rl_attempted_completion_function) },
        .{ .darwin_symbol = "_rl_attempted_completion_over", .linux_equiv = "data:readline", .status = .REIMPLEMENTED, .address = @intFromPtr(&rl_attempted_completion_over) },
        .{ .darwin_symbol = "_rl_completion_matches", .linux_equiv = "reimplemented:readline_completion", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_rl_completion_matches) },
        .{ .darwin_symbol = "_pselect$1050", .linux_equiv = "libc:pselect(sigset widened)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_pselect_1050) },
        .{ .darwin_symbol = "_wcsstr", .linux_equiv = "reimplemented:wcsstr(u32)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_wcsstr) },
        .{ .darwin_symbol = "_wmemmove", .linux_equiv = "libc:wmemmove", .status = .NATIVE_MAPPING, .address = @intFromPtr(&wmemmove) },
        .{ .darwin_symbol = "_lldiv", .linux_equiv = "reimplemented:div", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_lldiv) },
        .{ .darwin_symbol = "_lround", .linux_equiv = "libm:lround", .status = .NATIVE_MAPPING, .address = @intFromPtr(&lround) },
        .{ .darwin_symbol = "_ctime_r", .linux_equiv = "libc:ctime_r", .status = .THIN_SHIM, .address = @intFromPtr(&shim_ctime_r) },
        .{ .darwin_symbol = "_mach_continuous_time", .linux_equiv = "clock_gettime:CLOCK_BOOTTIME", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_mach_continuous_time) },
        .{ .darwin_symbol = "_macho_arch_name_for_cpu_type", .linux_equiv = "reimplemented:arch-name-table", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_macho_arch_name_for_cpu_type) },
        .{ .darwin_symbol = "_fchflags", .linux_equiv = "stub:enotsup(clear-only)", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_fchflags) },
        .{ .darwin_symbol = "_fgetxattr", .linux_equiv = "libc:fgetxattr(position dropped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fgetxattr) },
        .{ .darwin_symbol = "_flistxattr", .linux_equiv = "libc:flistxattr(options dropped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_flistxattr) },
        .{ .darwin_symbol = "_fremovexattr", .linux_equiv = "libc:fremovexattr(options dropped)", .status = .THIN_SHIM, .address = @intFromPtr(&shim_fremovexattr) },
        .{ .darwin_symbol = "_acl_dup", .linux_equiv = "stub:acl_enotsup", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_acl_unsupported_ptr) },
        .{ .darwin_symbol = "_copyfile", .linux_equiv = "reimplemented:unlink/access+ficlone|read/write+fstat/fchmod", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_copyfile) },
        .{ .darwin_symbol = "_recvmsg_x", .linux_equiv = "libc:recvmsg(per-msghdr_x)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_recvmsg_x) },
        .{ .darwin_symbol = "_sendmsg_x", .linux_equiv = "libc:sendmsg(per-msghdr_x)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_sendmsg_x) },
        .{ .darwin_symbol = "_CCHmacInit", .linux_equiv = "std.crypto:hmac", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CCHmacInit) },
        .{ .darwin_symbol = "_CCHmacUpdate", .linux_equiv = "std.crypto:hmac", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CCHmacUpdate) },
        .{ .darwin_symbol = "_CCHmacFinal", .linux_equiv = "std.crypto:hmac", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CCHmacFinal) },
        .{ .darwin_symbol = "_CCKeyDerivationPBKDF", .linux_equiv = "std.crypto:pbkdf2", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CCKeyDerivationPBKDF) },
        .{ .darwin_symbol = "_CCCryptorCreateWithMode", .linux_equiv = "stub:kCCUnimplemented", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CCCryptorCreateWithMode) },
        .{ .darwin_symbol = "_CCCryptorUpdate", .linux_equiv = "stub:kCCUnimplemented", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CCCryptorUpdate) },
        .{ .darwin_symbol = "_CCCryptorReset", .linux_equiv = "stub:kCCUnimplemented", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_CCCryptorReset) },
        .{ .darwin_symbol = "_CFURLCreateWithFileSystemPath", .linux_equiv = "corefoundation:url(posix-path)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFURLCreateWithFileSystemPath) },
        .{ .darwin_symbol = "_CFURLGetFileSystemRepresentation", .linux_equiv = "corefoundation:url(posix-path)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFURLGetFileSystemRepresentation) },
        .{ .darwin_symbol = "_CFUUIDCreate", .linux_equiv = "corefoundation:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFUUIDCreate) },
        .{ .darwin_symbol = "_CFUUIDCreateString", .linux_equiv = "corefoundation:uuid", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFUUIDCreateString) },
        .{ .darwin_symbol = "_CFBundleCreate", .linux_equiv = "corefoundation:bundle(dir-exists)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFBundleCreate) },
        .{ .darwin_symbol = "_CFBundleCopyExecutableURL", .linux_equiv = "corefoundation:bundle(app-layout)", .status = .REIMPLEMENTED, .address = @intFromPtr(&shim_CFBundleCopyExecutableURL) },
        .{ .darwin_symbol = "_LSOpenCFURLRef", .linux_equiv = "stub:kLSUnknownErr", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_LSOpenCFURLRef) },
        .{ .darwin_symbol = "dyld_stub_binder", .linux_equiv = "runtime:trap", .status = .STUB_FOR_PROBE_ONLY, .address = @intFromPtr(&shim_dyld_stub_binder) },
    };

    for (table) |entry| {
        if (std.mem.eql(u8, entry.darwin_symbol, symbol)) return entry;
    }
    return null;
}

pub fn isDarwinSystemDylib(path: []const u8) bool {
    return std.mem.startsWith(u8, path, "/usr/lib/libSystem") or
        std.mem.startsWith(u8, path, "/usr/lib/system/") or
        std.mem.startsWith(u8, path, "/usr/lib/libobjc") or
        std.mem.startsWith(u8, path, "/usr/lib/swift/") or
        std.mem.startsWith(u8, path, "/usr/lib/libc++") or
        std.mem.startsWith(u8, path, "/usr/lib/libedit") or
        std.mem.startsWith(u8, path, "/usr/lib/libncurses") or
        std.mem.startsWith(u8, path, "/usr/lib/libz.") or
        std.mem.startsWith(u8, path, "/usr/lib/libiconv") or
        std.mem.startsWith(u8, path, "/usr/lib/libresolv") or
        std.mem.startsWith(u8, path, "/usr/lib/libcups") or
        std.mem.startsWith(u8, path, "/usr/lib/libcharset") or
        std.mem.indexOf(u8, path, "libreadline.") != null or
        std.mem.startsWith(u8, path, "/System/Library/");
}

fn shim_clock_gettime_nsec_np(darwin_clock: u32) callconv(.c) u64 {
    record("_clock_gettime_nsec_np");
    // Darwin: REALTIME=0, MONOTONIC=6, UPTIME_RAW=8, PROCESS_CPUTIME=12, THREAD_CPUTIME=16.
    const lx: c_int = switch (darwin_clock) {
        0 => 0, // CLOCK_REALTIME
        6 => 1, // CLOCK_MONOTONIC
        8 => 4, // CLOCK_MONOTONIC_RAW
        12 => 2, // CLOCK_PROCESS_CPUTIME_ID
        16 => 3, // CLOCK_THREAD_CPUTIME_ID
        else => @intCast(darwin_clock),
    };
    var ts: std.c.timespec = undefined;
    if (clock_gettime(lx, &ts) != 0) return 0;
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

fn shim_malloc_get_all_zones(_: u32, _: ?*anyopaque, addresses: ?*?[*]usize, count: ?*c_uint) callconv(.c) c_int {
    record("_malloc_get_all_zones");
    if (addresses) |a| a.* = null;
    if (count) |c| c.* = 0;
    return 5; // KERN_FAILURE: no enumerable malloc zones on Linux
}

fn shim_malloc_zone_register(_: ?*anyopaque) callconv(.c) void {
    record("_malloc_zone_register");
}
fn shim_malloc_zone_unregister(_: ?*anyopaque) callconv(.c) void {
    record("_malloc_zone_unregister");
}

// ---- os_unfair_lock: 4-byte Darwin atomic lock on a glibc mutex shadow ----
const UnfairSlot = struct {
    guest: ?*anyopaque = null,
    space: [64]u8 align(8) = undefined,
    live: bool = false,
};
var unfair_slots: [64]UnfairSlot = [_]UnfairSlot{.{}} ** 64;
var unfair_table_mutex: [64]u8 align(8) = .{0} ** 64;

fn unfairSlotFor(guest: *anyopaque) ?*UnfairSlot {
    _ = pthread_mutex_lock(&unfair_table_mutex);
    defer _ = pthread_mutex_unlock(&unfair_table_mutex);
    for (&unfair_slots) |*s| {
        if (s.live and s.guest == guest) return s;
    }
    for (&unfair_slots) |*s| {
        if (!s.live) {
            s.guest = guest;
            s.live = true;
            if (pthread_mutex_init(&s.space, null) != 0) {
                s.live = false;
                return null;
            }
            return s;
        }
    }
    return null;
}

fn shim_os_unfair_lock_lock(l: *anyopaque) callconv(.c) void {
    record("_os_unfair_lock_lock");
    const s = unfairSlotFor(l) orelse return;
    _ = pthread_mutex_lock(&s.space);
}

fn shim_os_unfair_lock_unlock(l: *anyopaque) callconv(.c) void {
    record("_os_unfair_lock_unlock");
    _ = pthread_mutex_lock(&unfair_table_mutex);
    defer _ = pthread_mutex_unlock(&unfair_table_mutex);
    for (&unfair_slots) |*s| {
        if (s.live and s.guest == l) {
            _ = pthread_mutex_unlock(&s.space);
            return;
        }
    }
}

fn shim_os_unfair_lock_trylock(l: *anyopaque) callconv(.c) bool {
    record("_os_unfair_lock_trylock");
    const s = unfairSlotFor(l) orelse return false;
    return pthread_mutex_trylock(&s.space) == 0;
}

// ---- Darwin notify(3) stubs: registration succeeds, no events are delivered.
fn shim_notify_register_dispatch(_: [*:0]const u8, token: ?*c_int, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) u32 {
    record("_notify_register_dispatch");
    if (token) |t| t.* = 1;
    return 0;
}
fn shim_notify_register_check(_: [*:0]const u8, token: ?*c_int) callconv(.c) u32 {
    record("_notify_register_check");
    if (token) |t| t.* = 1;
    return 0;
}
fn shim_notify_cancel(_: c_int) callconv(.c) u32 {
    record("_notify_cancel");
    return 0;
}
fn shim_notify_get_state(_: c_int, state: ?*u64) callconv(.c) u32 {
    record("_notify_get_state");
    if (state) |s| s.* = 0;
    return 0;
}
fn shim_notify_set_state(_: c_int, _: u64) callconv(.c) u32 {
    record("_notify_set_state");
    return 0;
}

fn shim_notify_register_file_descriptor(_: [*:0]const u8, notify_fd: ?*c_int, _: c_int, out_token: ?*c_int) callconv(.c) u32 {
    record("_notify_register_file_descriptor");
    var fds: [2]c_int = undefined;
    if (pipe(&fds) != 0) return 1; // NOTIFY_STATUS_FAILED
    if (notify_fd) |p| p.* = fds[0];
    if (out_token) |p| p.* = 1;
    return 0; // write end stays open: the pipe never becomes readable
}

fn shim_syslog(priority: c_int, fmt: [*:0]const u8, ...) callconv(.c) void {
    record("_syslog");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    vsyslog(priority, fmt, ap);
}

// ---- git 2.45.0 breadth: libc calls + CoreServices FSEvents stubs ----
fn shim_fscanf(stream: *anyopaque, fmt: [*:0]const u8, ...) callconv(.c) c_int {
    record("_fscanf");
    var ap = @cVaStart();
    defer @cVaEnd(&ap);
    return vfscanf(unwrapFile(stream), fmt, ap);
}

fn shim_fsevent_create(_: ?*anyopaque, _: f64, _: u64, _: u64, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_FSEventStreamCreate");
    return null; // no FSEvents on Linux; callers must handle a null stream
}
fn shim_fsevent_noop_ptr(_: ?*anyopaque) callconv(.c) void {
    record("_FSEventStream");
}
fn shim_fsevent_set_queue(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {}
fn shim_fsevent_start(_: ?*anyopaque) callconv(.c) u8 {
    return 0;
}
fn shim_fsevent_stop(_: ?*anyopaque) callconv(.c) void {}

extern "c" fn dladdr(addr: ?*const anyopaque, info: *anyopaque) c_int;

const GuestImage = struct { path: [:0]const u8, base: usize, end: usize };
var guest_images: [128]GuestImage = undefined;
var guest_images_n: usize = 0;

pub fn registerGuestImage(path: []const u8, base: usize, end: usize) void {
    if (guest_images_n >= guest_images.len) return;
    const copy = std.heap.c_allocator.dupeZ(u8, path) catch return;
    guest_images[guest_images_n] = .{ .path = copy, .base = base, .end = end };
    guest_images_n += 1;
}

const DlInfo = extern struct {
    fname: ?[*:0]const u8,
    fbase: ?*anyopaque,
    sname: ?[*:0]const u8,
    saddr: ?*anyopaque,
};

fn shim_dladdr(addr: ?*const anyopaque, info: ?*anyopaque) callconv(.c) c_int {
    record("_dladdr");
    const out = info orelse return 0;
    const p = @intFromPtr(addr orelse {
        const bytes: [*]u8 = @ptrCast(out);
        @memset(bytes[0..32], 0);
        return 0;
    });
    const di: *DlInfo = @ptrCast(@alignCast(out));
    var i: usize = 0;
    while (i < guest_images_n) : (i += 1) {
        const img = guest_images[i];
        if (p >= img.base and p < img.end) {
            di.* = .{ .fname = img.path.ptr, .fbase = @ptrFromInt(img.base), .sname = null, .saddr = null };
            return 1;
        }
    }
    if (dladdr(addr, out) != 0) return 1;
    const bytes: [*]u8 = @ptrCast(out);
    @memset(bytes[0..32], 0);
    return 0;
}

fn shim_getcontext(_: ?*anyopaque) callconv(.c) c_int {
    record("_getcontext");
    return -1; // ucontext is not translated; callers must handle failure
}
fn shim_setcontext(_: ?*const anyopaque) callconv(.c) c_int {
    record("_setcontext");
    return -1;
}
fn shim_makecontext(_: ?*anyopaque, _: ?*const fn () callconv(.c) void, _: c_int, ...) callconv(.c) void {
    record("_makecontext");
}

// ---- BSD strmode(3): 10 mode chars, a trailing space and NUL ----
fn shim_strmode(mode: u32, buf: [*]u8) callconv(.c) void {
    record("_strmode");
    const m = mode;
    buf[0] = switch (m & 0xF000) {
        0x8000 => '-',
        0x4000 => 'd',
        0xA000 => 'l',
        0x2000 => 'c',
        0x6000 => 'b',
        0x1000 => 'p',
        0xC000 => 's',
        0xE000 => 'w',
        else => '?',
    };
    buf[1] = if ((m & 0x0100) != 0) 'r' else '-';
    buf[2] = if ((m & 0x0080) != 0) 'w' else '-';
    buf[3] = if ((m & 0x0040) != 0) (if ((m & 0x0800) != 0) 's' else 'x') else (if ((m & 0x0800) != 0) 'S' else '-');
    buf[4] = if ((m & 0x0020) != 0) 'r' else '-';
    buf[5] = if ((m & 0x0010) != 0) 'w' else '-';
    buf[6] = if ((m & 0x0008) != 0) (if ((m & 0x0400) != 0) 's' else 'x') else (if ((m & 0x0400) != 0) 'S' else '-');
    buf[7] = if ((m & 0x0004) != 0) 'r' else '-';
    buf[8] = if ((m & 0x0002) != 0) 'w' else '-';
    buf[9] = if ((m & 0x0001) != 0) (if ((m & 0x0200) != 0) 't' else 'x') else (if ((m & 0x0200) != 0) 'T' else '-');
    buf[10] = ' ';
    buf[11] = 0;
}

fn shim_acl_get_null(_: ?*anyopaque, _: c_int) callconv(.c) ?*anyopaque {
    record("_acl_get_*");
    __errno_location().* = 2; // ENOENT: "this file has no extended ACL"
    return null;
}

// ---- coreutils breadth: group/utmp iteration, node creation, *_l parsing ----
fn shim_strtod_l(nptr: [*:0]const u8, endptr: ?*[*:0]u8, _: ?*anyopaque) callconv(.c) f64 {
    record("_strtod_l");
    return strtod(nptr, endptr);
}
fn shim_strtold_l(nptr: [*:0]const u8, endptr: ?*[*:0]u8, _: ?*anyopaque) callconv(.c) c_longdouble {
    record("_strtold_l");
    return strtold(nptr, endptr);
}
fn shim_lchmod(_: [*:0]const u8, _: u32) callconv(.c) c_int {
    record("_lchmod");
    __errno_location().* = 95; // ENOTSUP: Linux cannot chmod a symlink
    return -1;
}
fn shim_renameatx_np(olddirfd: c_int, old: [*:0]const u8, newdirfd: c_int, new: [*:0]const u8, flags: c_uint) callconv(.c) c_int {
    record("_renameatx_np");
    if (flags != 0) {
        __errno_location().* = 22; // EINVAL: RENAME_SWAP/EXCL not supported
        return -1;
    }
    return renameat(olddirfd, old, newdirfd, new);
}
fn shim_fclonefileat(_: c_int, _: [*:0]const u8, _: c_int, _: [*:0]const u8, _: c_int) callconv(.c) c_int {
    record("_fclonefileat");
    __errno_location().* = 95; // ENOTSUP
    return -1;
}

fn shim_sigdelset(set: *u32, sig: c_int) callconv(.c) c_int {
    record("_sigdelset");
    if (sig < 1 or sig > 32) {
        __errno_location().* = 22;
        errno.note(-1);
        return -1;
    }
    set.* &= ~(@as(u32, 1) << @intCast(sig - 1));
    return 0;
}

fn shim_sigsuspend(darwin_mask: ?*const u32) callconv(.c) c_int {
    record("_sigsuspend");
    var lx = std.os.linux.sigemptyset();
    if (darwin_mask) |d| lx = darwinSigsetToLinux(d.*);
    return sigsuspend(&lx);
}

// ---- select(2) and setitimer(2) with Darwin's 32-bit timeval.tv_usec ----
fn shim_select(nfds: c_int, r: ?*anyopaque, w: ?*anyopaque, e: ?*anyopaque, darwin_timeout: ?*const DarwinTimeval) callconv(.c) c_int {
    record("_select");
    var lx: LinuxTimeval = undefined;
    const tp: ?*const LinuxTimeval = if (darwin_timeout) |t| blk: {
        lx = .{ .tv_sec = t.tv_sec, .tv_usec = t.tv_usec };
        break :blk &lx;
    } else null;
    const tp_mut: ?*anyopaque = if (tp) |p| @ptrCast(@constCast(p)) else null;
    return select(nfds, r, w, e, tp_mut);
}

const DarwinItimerval = extern struct {
    it_interval: DarwinTimeval,
    it_value: DarwinTimeval,
};
const LinuxItimerval = extern struct {
    it_interval: LinuxTimeval,
    it_value: LinuxTimeval,
};

fn shim_setitimer(which: c_int, darwin_new: ?*const DarwinItimerval, darwin_old: ?*DarwinItimerval) callconv(.c) c_int {
    record("_setitimer");
    var lx_new: LinuxItimerval = undefined;
    var lx_old: LinuxItimerval = undefined;
    const np: ?*const LinuxItimerval = if (darwin_new) |n| blk: {
        lx_new = .{
            .it_interval = .{ .tv_sec = n.it_interval.tv_sec, .tv_usec = n.it_interval.tv_usec },
            .it_value = .{ .tv_sec = n.it_value.tv_sec, .tv_usec = n.it_value.tv_usec },
        };
        break :blk &lx_new;
    } else null;
    const rc = setitimer(which, np, if (darwin_old != null) &lx_old else null);
    if (rc == 0) {
        if (darwin_old) |o| {
            o.it_interval = .{ .tv_sec = lx_old.it_interval.tv_sec, .tv_usec = @intCast(lx_old.it_interval.tv_usec), ._pad = 0 };
            o.it_value = .{ .tv_sec = lx_old.it_value.tv_sec, .tv_usec = @intCast(lx_old.it_value.tv_usec), ._pad = 0 };
        }
    }
    return rc;
}

// ---- guest environ: point direct readers at the constructed envp block ----
pub var guest_environ_var: ?[*:null]const ?[*:0]const u8 = null;
pub var guest_mach_header: usize = 0;

fn shim_extendhfsf2(bits: u16) callconv(.c) f32 {
    record("___extendhfsf2");
    const h: f16 = @bitCast(bits);
    return @floatCast(h);
}
fn shim_clock_settime(_: c_int, _: ?*const anyopaque) callconv(.c) c_int {
    record("_clock_settime");
    __errno_location().* = 1; // EPERM: a guest must not change host time
    return -1;
}
fn posixShmName(name: [*:0]const u8, buf: *[256]u8) ?[*:0]const u8 {
    const n = std.mem.span(name);
    if (n.len > 0 and n[0] == '/') return name;
    // Darwin's shm_open accepts a bare name; POSIX (and glibc) want a leading '/'.
    if (n.len + 1 >= buf.len) {
        __errno_location().* = 36; // ENAMETOOLONG
        return null;
    }
    buf[0] = '/';
    @memcpy(buf[1 .. 1 + n.len], n);
    buf[1 + n.len] = 0;
    return @ptrCast(buf);
}

fn shim_shm_open(name: [*:0]const u8, darwin_oflag: c_int, mode: c_uint) callconv(.c) c_int {
    record("_shm_open");
    var buf: [256]u8 = undefined;
    const lx_name = posixShmName(name, &buf) orelse return -1;
    return shm_open(lx_name, translateDarwinOpenFlags(darwin_oflag), mode);
}

fn shim_shm_unlink(name: [*:0]const u8) callconv(.c) c_int {
    record("_shm_unlink");
    var buf: [256]u8 = undefined;
    const lx_name = posixShmName(name, &buf) orelse return -1;
    return shm_unlink(lx_name);
}

fn shim_sem_open(name: [*:0]const u8, oflag: c_int, mode: c_uint, value: c_uint) callconv(.c) ?*anyopaque {
    record("_sem_open");
    const p = sem_open(name, translateDarwinOpenFlags(oflag), mode, value);
    // glibc spells SEM_FAILED as NULL; Darwin spells it as (sem_t *)-1.
    if (p == null) return @ptrFromInt(std.math.maxInt(usize));
    return p;
}

fn shim_vfork_denied() callconv(.c) c_int {
    record("_vfork");
    __errno_location().* = 38; // ENOSYS: vfork semantics (shared address space) are not emulated
    return -1;
}

fn shim_settimeofday(_: ?*const anyopaque, _: ?*const anyopaque) callconv(.c) c_int {
    record("_settimeofday");
    __errno_location().* = 1;
    errno.note(-1);
    return -1;
}

// ---- BSD err(3) and posix_spawnattr_setbinpref_np (CPython startup) ----
extern "c" fn vdprintf(fd: c_int, fmt: [*:0]const u8, ap: std.builtin.VaList) c_int;

fn shim_err(eval_code: c_int, fmt: ?[*:0]const u8, ...) callconv(.c) noreturn {
    record("_err");
    var ap = @cVaStart();
    if (fmt) |f| _ = vdprintf(2, f, ap);
    @cVaEnd(&ap);
    _ = write(2, "\n", 1);
    std.os.linux.exit(eval_code);
}

fn shim_psattr_setbinpref(_: ?*anyopaque, count: usize, _: ?*const anyopaque, ocount: ?*usize) callconv(.c) c_int {
    record("_posix_spawnattr_setbinpref_np");
    // x86_64 only: every requested preference is accepted as-is.
    if (ocount) |o| o.* = count;
    return 0;
}

// Darwin exports h_errno as a plain int; glibc has only __h_errno_location.
// The slot is a faithful address for binding; netdb error values are not yet
// mirrored from the host's thread-local h_errno (documented approximation).
var darwin_h_errno: c_int = 0;

// compiler-rt helpers Darwin's libSystem exports. Zig lowers u128 division to
// __udivti3, so the shim must not itself use u128 '/' (that would recurse):
// implement shift-subtract directly.
const U128Div = extern struct { q: u128, r: u128 };

fn udivmodti(a: u128, b: u128) U128Div {
    if (b == 0) return .{ .q = 0, .r = a };
    if (a < b) return .{ .q = 0, .r = a };
    var q: u128 = 0;
    var r: u128 = 0;
    var i: u7 = 127;
    while (true) {
        r = (r << 1) | @as(u128, @intCast((a >> i) & 1));
        if (r >= b) {
            r -= b;
            q |= @as(u128, 1) << i;
        }
        if (i == 0) break;
        i -= 1;
    }
    return .{ .q = q, .r = r };
}

fn shim_udivti3(a: u128, b: u128) callconv(.c) u128 {
    record("___udivti3");
    return udivmodti(a, b).q;
}

fn shim_umodti3(a: u128, b: u128) callconv(.c) u128 {
    record("___umodti3");
    return udivmodti(a, b).r;
}

fn shim_multi3(a: u128, b: u128) callconv(.c) u128 {
    record("___multi3");
    const a_lo: u64 = @truncate(a);
    const a_hi: u64 = @truncate(a >> 64);
    const b_lo: u64 = @truncate(b);
    const b_hi: u64 = @truncate(b >> 64);
    const p0: u128 = @as(u128, a_lo) * @as(u128, b_lo);
    const mid: u128 = @as(u128, a_lo) * @as(u128, b_hi) +% @as(u128, a_hi) * @as(u128, b_lo);
    return p0 +% (mid << 64);
}

fn shim_NSLibraryNameForModule(_: ?*anyopaque) callconv(.c) ?[*:0]const u8 {
    record("_NSLibraryNameForModule");
    var i: usize = 0;
    while (i < guest_images_n) : (i += 1) {
        const p = guest_images[i].path;
        if (std.mem.indexOf(u8, p, "Python.framework/Versions/") != null and std.mem.endsWith(u8, p, "/Python")) {
            return p.ptr;
        }
    }
    return null;
}

// ---- CPython breadth: pty, wchar, file flags, Mach task stubs, sincos ----
extern "c" fn copysign(x: f64, y: f64) f64;
extern "c" fn fabs(x: f64) f64;
extern "c" fn floor(x: f64) f64;
extern "c" fn round(x: f64) f64;
extern "c" fn fmin(x: f64, y: f64) f64;
extern "c" fn fmax(x: f64, y: f64) f64;
extern "c" fn nan(tag: ?[*:0]const u8) f64;
extern "c" fn ilogb(x: f64) c_int;
extern "c" fn scalbn(x: f64, n: c_int) f64;
extern "c" fn inet_aton(cp: [*:0]const u8, inp: *anyopaque) c_int;
extern "c" fn hstrerror(errnum: c_int) [*:0]const u8;
extern "c" fn msync(addr: ?*anyopaque, len: usize, flags: c_int) c_int;
extern "c" fn shm_open(name: [*:0]const u8, oflag: c_int, mode: c_uint) c_int;
extern "c" fn shm_unlink(name: [*:0]const u8) c_int;
extern "c" fn sem_open(name: [*:0]const u8, oflag: c_int, mode: c_uint, value: c_uint) ?*anyopaque;
extern "c" fn sem_close(sem: ?*anyopaque) c_int;
extern "c" fn sem_unlink(name: [*:0]const u8) c_int;
extern "c" fn sem_wait(sem: ?*anyopaque) c_int;
extern "c" fn sem_trywait(sem: ?*anyopaque) c_int;
extern "c" fn sem_post(sem: ?*anyopaque) c_int;
extern "c" fn sethostname(name: [*:0]const u8, len: usize) c_int;
extern "c" fn getnetbyname(name: [*:0]const u8) ?*anyopaque;
extern "c" fn getnetbyaddr(net: u32, ntype: c_int) ?*anyopaque;
extern "c" fn endservent() void;
extern "c" fn setservent(stayopen: c_int) void;
extern "c" fn endprotoent() void;
extern "c" fn setprotoent(stayopen: c_int) void;
extern "c" fn endnetent() void;
extern "c" fn setnetent(stayopen: c_int) void;
extern "c" fn getservent() ?*anyopaque;
extern "c" fn getprotoent() ?*anyopaque;
extern "c" fn getnetent() ?*anyopaque;
extern "c" fn herror(s: [*:0]const u8) void;
extern "c" fn if_nameindex() ?*anyopaque;
extern "c" fn if_freenameindex(ptr: ?*anyopaque) void;
extern "c" fn if_nametoindex(name: [*:0]const u8) c_uint;
extern "c" fn freeifaddrs(ifa: ?*anyopaque) void;
extern "c" fn gai_strerror(code: c_int) [*:0]const u8;
extern "c" fn htonl(x: u32) u32;
extern "c" fn htons(x: u16) u16;
extern "c" fn ntohl(x: u32) u32;
extern "c" fn ntohs(x: u16) u16;
extern "c" fn nice(inc: c_int) c_int;
extern "c" fn killpg(pgrp: c_int, sig: c_int) c_int;
extern "c" fn lockf(fd: c_int, cmd: c_int, len: i64) c_int;
extern "c" fn truncate(path: [*:0]const u8, len: i64) c_int;
extern "c" fn ttyname_r(fd: c_int, buf: [*]u8, len: usize) c_int;
extern "c" fn wait3(status: ?*c_int, options: c_int, rusage: ?*anyopaque) c_int;
extern "c" fn getloadavg(loadavg: [*]f64, nelem: c_int) c_int;
extern "c" fn setpgrp() c_int;
extern "c" fn sched_get_priority_max(policy: c_int) c_int;
extern "c" fn sched_get_priority_min(policy: c_int) c_int;
extern "c" fn pthread_attr_setscope(attr: *anyopaque, scope: c_int) c_int;
extern "c" fn forkpty(amaster: *c_int, name: ?[*]u8, termp: ?*const anyopaque, winp: ?*const anyopaque) c_int;
extern "c" fn openpty(amaster: *c_int, aslave: *c_int, name: ?[*]u8, termp: ?*const anyopaque, winp: ?*const anyopaque) c_int;
extern "c" fn login_tty(fd: c_int) c_int;
extern "c" fn fstatvfs(fd: c_int, buf: *anyopaque) c_int;
extern "c" fn wcschr(s: [*:0]const u32, c: u32) ?[*:0]u32;
extern "c" fn wcscmp(a: [*:0]const u32, b: [*:0]const u32) c_int;
extern "c" fn wcscoll(a: [*:0]const u32, b: [*:0]const u32) c_int;
extern "c" fn wcscpy(dst: [*]u32, src: [*:0]const u32) [*]u32;
extern "c" fn wcsftime(buf: [*]u32, max: usize, fmt: [*:0]const u32, tm: ?*const anyopaque) usize;
extern "c" fn wcsncmp(a: [*:0]const u32, b: [*:0]const u32, n: usize) c_int;
extern "c" fn wcsncpy(dst: [*]u32, src: [*:0]const u32, n: usize) [*]u32;
extern "c" fn wcsrchr(s: [*:0]const u32, c: u32) ?[*:0]u32;
extern "c" fn wcstok(s: ?[*:0]u32, delim: [*:0]const u32, save: ?*?[*:0]u32) ?[*:0]u32;
extern "c" fn wcstol(s: [*:0]const u32, end: ?*?[*:0]u32, base: c_int) c_long;
extern "c" fn wmemcmp(a: [*]const u32, b: [*]const u32, n: usize) c_int;
extern "c" fn sigpending(set: *anyopaque) c_int;
extern "c" fn sigwait(set: *const anyopaque, sig: *c_int) c_int;

const Sincos = extern struct { s: f64, c: f64 };

fn shim_sincos_stret(x: f64) callconv(.c) Sincos {
    record("___sincos_stret");
    return .{ .s = @sin(x), .c = @cos(x) };
}

fn shim_ctermid_r(buf: ?[*]u8) callconv(.c) ?[*:0]u8 {
    record("_ctermid_r");
    const t = "/dev/tty";
    if (buf) |b| {
        @memcpy(b[0..t.len], t);
        b[t.len] = 0;
        return @ptrCast(b);
    }
    return null;
}

fn shim_chflags(_: [*:0]const u8, _: u32) callconv(.c) c_int {
    record("_chflags");
    __errno_location().* = 95; // ENOTSUP
    return -1;
}
fn shim_lchflags(_: [*:0]const u8, _: u32) callconv(.c) c_int {
    record("_lchflags");
    __errno_location().* = 95;
    errno.note(-1);
    return -1;
}

var ksc_proxy_key_slot: ?*anyopaque = null;

fn shim_NSLookupAndBindSymbol(name: [*:0]const u8) callconv(.c) ?*anyopaque {
    record("_NSLookupAndBindSymbol");
    _ = std.mem.span(name);
    // CPython's library_to_dict only checks for non-NULL and then asks for the
    // module's library name; a sentinel symbol/module is enough.
    return @ptrFromInt(1);
}
fn shim_NSModuleForSymbol(symbol: ?*anyopaque) callconv(.c) ?*anyopaque {
    record("_NSModuleForSymbol");
    return if (symbol != null) @ptrFromInt(2) else null;
}
fn shim_task_fail(_: c_int, _: ?*anyopaque) callconv(.c) c_int {
    record("_task_*");
    return 5; // KERN_FAILURE
}
fn shim_task_threads(_: c_int, _: ?*?*anyopaque, _: ?*c_uint) callconv(.c) c_int {
    record("_task_threads");
    return 5;
}

fn shim_sigpending(darwin_set: ?*u32) callconv(.c) c_int {
    record("_sigpending");
    var lx: [128]u8 align(8) = .{0} ** 128;
    const rc = sigpending(@ptrCast(&lx));
    if (rc == 0) {
        if (darwin_set) |d| {
            const s8: *const std.os.linux.sigset_t = @ptrCast(@alignCast(&lx));
            d.* = linuxSigsetToDarwin(s8.*);
        }
    }
    return rc;
}

fn shim_sigwait(darwin_set: ?*const u32, sig: ?*c_int) callconv(.c) c_int {
    record("_sigwait");
    var lx: [128]u8 align(8) = .{0} ** 128;
    if (darwin_set) |d| {
        const s8 = darwinSigsetToLinux(d.*);
        const dst: *std.os.linux.sigset_t = @ptrCast(@alignCast(&lx));
        dst.* = s8;
    }
    var out: c_int = 0;
    const rc = sigwait(@ptrCast(&lx), &out);
    if (rc == 0) {
        if (sig) |sp| sp.* = linuxToDarwinSignal(out);
    }
    return rc;
}
