//! One-shot guest breakpoint: patch one guest instruction with int3, dump the
//! registers at the hit, single-step the original instruction and re-arm.
//! Armed only through WINS_MACHO_BP; never active by default.

const std = @import("std");
const linux = std.os.linux;
const c_uctx = @cImport({
    @cInclude("ucontext.h");
});

const REG_R12 = 4;
const REG_R13 = 5;
const REG_R14 = 6;
const REG_R15 = 7;
const REG_RDI = 8;
const REG_RSI = 9;
const REG_RBP = 10;
const REG_RBX = 11;
const REG_RDX = 12;
const REG_RAX = 13;
const REG_RCX = 14;
const REG_RSP = 15;
const REG_RIP = 16;
const REG_EFL = 17;

var armed = false;
var bp_addr: usize = 0;
var orig_byte: u8 = 0;
var stepped = false;
var mem_off: i64 = 0;
var mem_len: usize = 0;

pub fn setMemDump(off: i64, len: usize) void {
    mem_off = off;
    mem_len = @min(len, 128);
}

fn makeWritable() bool {
    const page: usize = bp_addr & ~@as(usize, 0xFFF);
    const rc = std.c.mprotect(@ptrFromInt(page), 0x1000, .{ .READ = true, .WRITE = true, .EXEC = true });
    return rc == 0;
}

pub fn arm(actual: usize) void {
    const page: usize = actual & ~@as(usize, 0xFFF);
    const p: *u8 = @ptrFromInt(actual);
    const rc = std.c.mprotect(@ptrFromInt(page), 0x1000, .{ .READ = true, .WRITE = true, .EXEC = true });
    std.debug.print("[bp] arm addr=0x{x} page=0x{x} mprotect={d}\n", .{ actual, page, rc });
    if (rc != 0) return;
    bp_addr = actual;
    orig_byte = p.*;
    p.* = 0xCC; // the page stays writable while the breakpoint is armed
    armed = true;
}

pub fn handle(raw: *anyopaque) bool {
    if (!armed) return false;
    const uc: *c_uctx.ucontext_t = @ptrCast(@alignCast(raw));
    const rip: usize = @bitCast(uc.uc_mcontext.gregs[REG_RIP]);
    if (!stepped and rip == bp_addr + 1) {
        const g = &uc.uc_mcontext.gregs;
        std.debug.print(
            "[bp] rip=0x{x} rax=0x{x} rbx=0x{x} rcx=0x{x} rdx=0x{x} rsi=0x{x} rdi=0x{x} rbp=0x{x} rsp=0x{x} r12=0x{x} r13=0x{x} r14=0x{x} r15=0x{x} eflags=0x{x}\n",
            .{
                bp_addr, @as(usize, @bitCast(g[REG_RAX])), @as(usize, @bitCast(g[REG_RBX])),
                @as(usize, @bitCast(g[REG_RCX])), @as(usize, @bitCast(g[REG_RDX])),
                @as(usize, @bitCast(g[REG_RSI])), @as(usize, @bitCast(g[REG_RDI])),
                @as(usize, @bitCast(g[REG_RBP])), @as(usize, @bitCast(g[REG_RSP])),
                @as(usize, @bitCast(g[REG_R12])), @as(usize, @bitCast(g[REG_R13])),
                @as(usize, @bitCast(g[REG_R14])), @as(usize, @bitCast(g[REG_R15])),
                @as(usize, @bitCast(g[REG_EFL])),
            },
        );
        if (mem_len > 0) {
            const addr_i: i64 = g[REG_RBP] + mem_off;
            const addr: usize = @intCast(addr_i);
            std.debug.print("[bp] mem rbp{d}=0x{x}:", .{ mem_off, addr });
            var j: usize = 0;
            while (j * 8 + 8 <= mem_len) : (j += 1) {
                const v = @as(*const u64, @ptrFromInt(addr + j * 8)).*;
                std.debug.print(" {x}", .{v});
            }
            std.debug.print("\n", .{});
        }
        if (uc.uc_mcontext.fpregs) |fp| {
            const bytes: [*]const u8 = @ptrCast(fp);
            const xmm_off = 160;
            var i: usize = 0;
            while (i < 4) : (i += 1) {
                const q: *const [2]u64 = @ptrCast(@alignCast(bytes + xmm_off + i * 16));
                std.debug.print("[bp] xmm{d}=0x{x}:0x{x}\n", .{ i, q[0], q[1] });
            }
        }
        if (!makeWritable()) std.debug.print("[bp] mprotect failed before restore\n", .{});
        @as(*u8, @ptrFromInt(bp_addr)).* = orig_byte;
        uc.uc_mcontext.gregs[REG_RIP] = @intCast(bp_addr);
        uc.uc_mcontext.gregs[REG_EFL] |= 0x100; // trap flag
        stepped = true;
        return true;
    }
    if (stepped) {
        if (!makeWritable()) std.debug.print("[bp] mprotect failed before re-arm\n", .{});
        @as(*u8, @ptrFromInt(bp_addr)).* = 0xCC;
        uc.uc_mcontext.gregs[REG_EFL] &= ~@as(@TypeOf(uc.uc_mcontext.gregs[REG_EFL]), 0x100);
        stepped = false;
        return true;
    }
    return false;
}
