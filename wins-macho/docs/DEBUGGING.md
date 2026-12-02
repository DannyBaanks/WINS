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

## Current example: ripgrep's flag map (open)

`rg --version` works; any flag lookup crashes in
`rg::flags::parse::Parser::find_long`/`find_short` (probe at `%vptr`).
`evidence/rg_flagmap/run.txt` (llvm) shows:

- `Parser::new` lives in `__common` as `OnceLock<Parser>`: state at `P+0`
  (3 = complete), data at `P+8`.
- `FlagMap::new` builds the map and `RawTable::with_capacity_in` stores
  `{ctrl, bucket_mask, growth_left, items}` (see the stores at
  `+0x10006f8e1` in rg).
- At the crash the 48 bytes of the map read
  `{0x16f, heap, heap, 0x16f, heap, 0x16f}`: `ctrl = 0x16f`,
  `bucket_mask = heap pointer`. `find_long` then indexes `ctrl + (hash & mask)`
  and faults outside any mapping.

So the bytes that reach the reader are not the bytes the table builder writes.
The remaining question is where they are rewritten (a stray write into `__common`
or a layout mismatch between the builder and the probe). Everything upstream was
ruled out earlier: argv is contiguous and correct, TLS is healthy, and the
allocator returns valid buffers.
