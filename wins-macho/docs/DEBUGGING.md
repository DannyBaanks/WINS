# Debugging guest code under WINS-MachO

The guest runs inside the loader process, so an "ordinary" debugger session is
possible once the tool can actually start the loader.

## gdb does not work; lldb does

`gdb --args wins_macho ...` hangs before entry on this machine (the loader
never reaches its first instruction under gdb's startup). `lldb` runs it
normally and stops on the guest SIGSEGV. Use lldb.

## Recipe

1. Start the loader under lldb with a command file (batch mode stops after
   `run`, so a `-s` script is more reliable than repeated `-o`):

   ```sh
   cat > /tmp/lldb.cmd <<'LLDB'
   run
   register read rax rcx rdx rsi rdi
   bt 10
   quit
   LLDB
   lldb --batch -s /tmp/lldb.cmd -- ./zig-out/bin/wins_macho \
       --quiet --no-evidence --lib-dir zig-out/real-corpus/lib \
       zig-out/real-corpus/ripgrep/14.1.0/bin/rg --help
   ```

2. Guest addresses in lldb are **unslid** only if ASLR is disabled; normally
   compute the guest base from a known offset:

   ```
   base = $rip - <the offset printed in the crash banner>
   ```

   The loader's own crash banner prints `module=… off=0x…`, so a breakpoint or
   a memory read is `base + vmaddr`.

3. `bt` unwinds through guest frames because the guests keep frame pointers;
   frames show raw guest addresses (`base + offset`), which map back to
   `llvm-objdump --start-address=0x100000000+offset`.

`tools/debug_guest_lldb.sh` captures the ripgrep flag-map crash (registers,
the OnceLock/`Parser` bytes and the frame chain) in one command.

## Runtime helpers

- `WINS_MACHO_PEEK=<vmaddr>` prints four qwords of a guest static **before
  entry** and again at the crash (`[peek]` / `[peek-crash]`).
- `WINS_MACHO_BACKTRACE=1` adds a guest frame-pointer walk to the crash banner.
- `WINS_MACHO_SHIM_LOG=1` logs every shim call (useful for the last-call
  before a fault).
- `WINS_MACHO_DEP_LOG=1` logs each dylib dependency and its resolved path.
- `WINS_MACHO_WATCH=<vmaddr>[:len]` snapshots a guest region after mapping and
  prints `[watch] region changed before shim <name>` with eight qwords the first
  time a shim call observes a change. This localises a write to the shim call
  interval that contains it.
- `llvm-objdump --macho --dyld-info <binary>` decodes chained binds and prints
  every GOT slot with its symbol name — use it to identify what a stub really
  resolves to.

## Resolved example: ripgrep's flag map

`rg` used to crash in `Parser::find_long`/`find_short`; it now works
(`rg -n`, `--files`, `-c`, `-i`, type filters, exit codes). The chain:

1. The loader patches Mach-O TLV descriptors to call `shims.shim_tlv_get_addr`
   directly.
2. LLVM's Darwin TLS sequence (`leaq desc; callq *(%rdi)`) keeps caller-saved
   registers live across the `__tlv_bootstrap` call — rustc kept the
   `FlagMap` sret pointer in `rcx`.
3. `shim_tlv_get_addr` is a normal Zig function and clobbers `rcx`, so the map
   was built at a heap address and the closure copied stale stack bytes into
   `Parser`. `WINS_MACHO_WATCH` plus a guest breakpoint
   (`WINS_MACHO_BP=0x100093708`, which prints xmm/registers) showed the stale
   table in the registers before the store.
4. Fix: TLV descriptors now point at `tlv_bootstrap_preserve`, a `naked` stub
   that saves rcx/rdx/rsi/rdi/r8-r11, calls the real shim and restores them
   (only `rax` changes, matching the Darwin helper).

This is a general fix for TLS users, not an rg special case.

## Breakpoint helper

`WINS_MACHO_BP=<vmaddr>` patches one guest instruction with `int3` (leaving the
page writable), dumps gprs/xmm/eflags at the hit and single-steps the original
instruction before re-arming. `WINS_MACHO_BP_MEM=<rbp-offset>:<len>` adds a
memory dump relative to rbp. It is a debug aid; it is never armed by default.
