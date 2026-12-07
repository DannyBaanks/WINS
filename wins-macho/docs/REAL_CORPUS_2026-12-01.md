# Real-world macOS corpus under WINS-MachO — 2026-12-01

Status of third-party, Homebrew-built macOS `x86_64` binaries executed natively on
Linux by `wins-macho`. Everything below is reproducible on this machine with the
commands in [Reproduce](#reproduce); raw run output lives under `evidence/`.

The fixtures (`fixtures/target_*`) are hand-written probes. This note covers the
next step: software that was compiled by a normal macOS toolchain, links real
system dylibs, uses Homebrew's prefix, and was never written to be emulated.

The corpus has since grown to 26 bottles; the measured
blockers and the next frontier are in [`GAP_2026-12-02.md`](GAP_2026-12-02.md).

## Corpus extras: libc++

No bottle ships `/usr/lib/libc++.1.dylib` — it comes with the macOS SDK — so
`tools/fetch_real_corpus.sh` cross-builds it from apple/llvm-project
`stable/20240123` into `<prefix>/lib/` on the first run (`-install_name
/usr/lib/libc++.1.dylib`). Node, the four nghttp2 tools and every other C++
guest resolve it from the farm like any other bottle dylib. The build is not
byte-reproducible (`LC_UUID` and `__LINKEDIT` ordering vary), but sections,
symbols and addresses are.

## Corpus

| Tool | Bottle | Binary SHA-256 | Size | Built with |
|---|---|---|---|---|
| SQLite CLI 3.46.0 | `homebrew/core/sqlite`, tag `3.46.0.sonoma` | `4fe9e9b3b69e4b5dad1a70777a21f426d64c3db00b96e5d678ddc656949b29cf` | 1,491,200 B | macOS 14.4, clang 15.3 (`x86_64`, penryn) |
| tree 2.3.2 | `homebrew/core/tree`, tag `2.3.2.sonoma` | `a09ca6fad069d53e93cb2aa81ec38bebfb81bbb0a2a29817ceb187368d69f374` | 73,472 B | macOS Sonoma, clang |
| Lua 5.4.7 | `homebrew/core/lua`, tag `5.4.7.sonoma` | `4bd147d4c557de3159716c1f78e54b5b11217d45844cd18576366db86e2f31d9` | 24,072 B | macOS 14.4, clang 15.3 |
| Perl 5.40.1 | `homebrew/core/perl`, tag `5.40.1.sonoma` | `a3cf78b449997ef014a98828635a35daf3f2cae4f597e7b1fc417589272efdd0` | 9,584 B | macOS 14.4, clang 15.3 |
| Ruby 3.3.4 | `homebrew/core/ruby`, tag `3.3.4.sonoma` | `3c46b7efa669ba0ee0cf01800db80d3a67b35a697d5d9c56c036a65a15668b6a` | 12,936 B | macOS 14.4, clang 15.3 |
| CMake 4.4.3 | `homebrew/core/cmake`, tag `4.4.3.sonoma` | `3102552023f4b9387e23c9951fd61c10029803d46db52ba65f78cee31c908d8b` | 15,209,984 B | macOS 14.x (SDK 14.5), clang (build 1115.7.3) |
| Ninja 1.13.2 | `homebrew/core/ninja`, tag `1.13.2.sonoma` | `6fbec0883683f3f0b65688ed59b2215421e2c831d6e84e3c11d8f660fe472b11` | 365,536 B | macOS 14.x (SDK 14.5), clang (build 1115.7.3) |
| 7-Zip 26.02 | `homebrew/core/sevenzip`, tag `26.02.sonoma` | `845a36d230b9fc94997b343ca1faff8b732d8a5abf64be61072bd58c8b7e5cd6` | 2,390,152 B | macOS 14.x (SDK 14.5), clang (build 1115.7.3) |

Bottles are **not vendored** (root `.gitignore` forbids tracking binaries).
`tools/fetch_real_corpus.sh` re-downloads the exact OCI layers from public GHCR,
pins the layer SHA-256 and verifies the extracted binaries:

```bash
cd wins-macho
./tools/fetch_real_corpus.sh                       # -> zig-out/real-corpus
./tools/fetch_real_corpus.sh /some/other/prefix    # or any prefix
```

The default prefix is **relative** (`zig-out/real-corpus`, gitignored) on
purpose: run artifacts then record portable target paths instead of a private
host path, and the corpus survives `/tmp` cleaners. Evidence committed before
2026-12-02 used a `/tmp` prefix; it is hash-pinned either way.

## SQLite 3.46.0 CLI

`sqlite3` is a good Darwin-ABI stress test: it uses `statfs$INODE64` to decide
whether the filesystem supports POSIX locks, recursive `pthread_mutex`, the
Darwin `malloc_zone_t` vtable, `fcntl` flock translation, WAL shared memory,
`readline`/`.dump` text output and an interactive prompt.

| Run | Command | Result | Evidence |
|---|---|---|---|
| Identify | `sqlite3 --version` | `3.46.0 2024-05-23 ... (64-bit)`, exit 0, 187 imports resolved, 4 dependencies | `evidence/real_sqlite3_3.46.0_version/` |
| Workload | WAL, window functions, recursive CTE, JSON, `PRAGMA integrity_check`, `.tables`, `.schema` | exit 0; stdout byte-identical to Linux `sqlite3` 3.53.2 on the same script (`oracle_diff.txt` empty) | `evidence/real_sqlite3_3.46.0_workload/` (script in `workload.sql`, loader/oracle stdout + diff) |
| Advanced | FTS5 virtual table + `MATCH`, `ATTACH`, `VACUUM INTO`, `SAVEPOINT`/`ROLLBACK TO`, `PRAGMA mmap_size`, `locking_mode=EXCLUSIVE`, `temp_store=FILE`, cross join | exit 0; stdout byte-identical to the Linux oracle | `evidence/real_sqlite3_3.46.0_adv/` (script in `workload.sql` = `docs/advanced.sql`) |
| Persistence | reopen the WAL database in a new process, `.dump` | exit 0; rows and dump text correct | `evidence/real_sqlite3_3.46.0_full/`, `..._reopen/`, `..._dump/` |
| Interaction | pty session (`script -qec ...`), prompt, `.tables`, `SELECT`, `.quit` | prompt and query results printed, exit 0 | transcript in this note (below) |
| Blob I/O | `zeroblob(1 MiB)`, `randomblob(512 KiB)`, duplicate row, `integrity_check` | `512000|blob`, `2|513000`, `ok` — identical to the oracle | this note |

Interactive transcript (pty, `readline` shim active because `isatty(0)`):

```text
$ script -qec "./zig-out/bin/wins_macho .../sqlite3 /tmp/i.db" /dev/null <<'EOF'
CREATE TABLE x(a);
INSERT INTO x VALUES(42);
.tables
SELECT a FROM x;
.quit
EOF
SQLite version 3.46.0 2024-05-23 13:25:27
Enter ".help" for usage hints.
sqlite> sqlite> sqlite> x
sqlite> 42
```

Note that the SQLite *bottle* is 3.46.0 while the Linux oracle is 3.53.2. The
differential runs compare behaviour on the generated SQL, not the version banner:
the banner is checked against the expected 3.46.0 string, and every other seeded
input is compared against the Linux binary's output.

## tree 2.3.2

After PR #7 the remaining defect was `tree --version` dying with `SIGSEGV`
(`rdi=0x0` after `_strlen`) while `tree -L 2` worked. With the current shim set
the same binary (same SHA-256) completes both:

```text
$ wins_macho .../tree/2.3.2/bin/tree -L 1 .../tree
.../tree
└── 2.3.2

2 directories, 0 files

$ wins_macho .../tree/2.3.2/bin/tree --version
tree v2.3.2 © 1996 - 2026 by Steve Baker, Thomas Moore, Francesc Rocher, Florian Sesser, Kyosuke Tokoro
```

Both exit 0 (`evidence/real_tree_2.3.2_version/`, `evidence/real_tree_2.3.2_dir/`).
This note does not claim which shim fixed the crash; it records that the defect is
no longer reproducible on this corpus.

## Differential execution against a native oracle

`wins_macho_diff` runs the same generated input through the loader and through a
native Linux binary and compares exit status, stdout and stderr byte-for-byte
(`src/tools/diff_fuzzer.zig`, `--mode sql`).

```text
$ wins_macho_diff --loader ./zig-out/bin/wins_macho \
    --macho .../sqlite/3.46.0/bin/sqlite3 \
    --oracle "$(command -v sqlite3)" \
    --mode sql --iterations 100 --seed 20261201 :memory:
MATCHED iterations=100 seed=0x1352951 mode=sql stdout_bytes=34620 elapsed_ms=1987
```

Raw log with hashes: `evidence/real_sqlite3_3.46.0_diff_sql100/run.txt`.

## Darwin ABI surface added for this corpus

42 new shim entry points in `src/darwin/shims.zig` plus `DarwinStatfs64` in
`src/darwin/filesystem.zig` (exact 2168-byte layout, `MNT_LOCAL` in `f_flags`):

- **Filesystem**: `statfs$INODE64`, `fstatfs$INODE64`, `getmntinfo`; `fcntl`
  with Darwin `struct flock` (24 B) ↔ Linux (32 B), `F_GETLK/F_SETLK/F_SETLKW`,
  `F_GETPATH`, `F_FULLFSYNC`/`F_BARRIERFSYNC`, `O_*` flag translation; `pread`,
  `pwrite`, `fsync`, `ftruncate`, `flock`, `rmdir`, `symlink`, `utimes`,
  `futimes`, `fsctl` (`ENOTSUP` on non-APFS).
- **Threads**: `pthread_mutexattr_init/destroy/settype` with Darwin
  `PTHREAD_MUTEX_RECURSIVE=2` → Linux `1` translation, `pthread_mutex_trylock`,
  Darwin-initialised mutex detection (`ensureMutexInit`).
- **Allocator**: `malloc_default_zone`/`malloc_create_zone` backed by a real
  `malloc_zone_t` vtable (`malloc`, `calloc`, `valloc`, `memalign`, `size`,
  `free`, `destroy`, `pressure_relief`), `malloc_size`, `malloc_zone_*`,
  `malloc_set_zone_name`.
- **Text/CLI**: minimal `readline`/`add_history`/`read_history`/`write_history`/
  `stifle_history`/`rl_completion_matches` + `rl_attempted_completion_*` data,
  `strlcpy_chk`, `strlcat_chk`, `memmove_chk`, `confstr`, `getrusage`,
  `ioctl` (`TIOCGWINSZ`, `FIONREAD`, …).
- **Runtime bits**: `dlclose`, `dlerror`, `gethostuuid`, `srandomdev`, `atof`,
  `strtoll`, `trunc`, `sqrt`, `strcspn`.

## Instrumentation (`--stats`)

`wins_macho --stats` counts shim calls and every trapped Darwin BSD syscall or
Mach trap by number, and prints one block on stderr at exit (also from the
`exit`/`_exit` shims and from the crash path):

```text
=== WINS-MACHO STATS ===
shim_calls=368 darwin_traps=0 unsupported=0 other_traps=0
bsd_syscalls: (none)
mach_traps: (none)
```

Control case (`fixtures/target_c_syscall_probe`, which issues raw syscalls):

```text
shim_calls=0 darwin_traps=2 unsupported=1 other_traps=0
bsd_syscalls (num=count): 4=1
mach_traps (num=count): 26=1
```

So a libc-driven binary needs **zero** kernel translation today, and the only
unmet boundary in the fixture is `mach_reply_port`. The gate asserts
`unsupported=0` for the sqlite3 run. Targets that call `exit()` from their own
code still get a `verdict.md` (marked `Terminated via: exit() shim`) instead of
leaving the evidence directory half-written.

## Limits (NOT_DEMONSTRATED)

- One machine, one Linux userland; behaviour is verified as far as the runs above.
- No AppKit/CoreGraphics/GUI program, no real `/System/Library/Frameworks`
  Foundation binary, no Apple `libswiftCore.dylib` — the Swift fixtures link
  against reimplemented Swift ABI shims, not Apple's runtime.
- `arm64` Mach-O is still inspect-only (`IncompatibleArchitecture`).
- The `readline` shim has no line editing or tab completion; interactive use is
  "read a line, echo the prompt".
- The `copyfile` shim covers the phases CMake's KWsys caller passes (CLONE
  expands to the implied bits, FICLONE attempt then byte-copy fallback, UNLINK,
  EXCL, mode restore) but does not copy xattrs/ACLs and returns ENOTSUP for
  RECURSIVE directories and CHECK/PACK/UNPACK; encrypted 7z archives are not
  covered (CCCryptor binds but returns `kCCUnimplemented`).
- Multi-process WAL is now exercised (`evidence/real_sqlite_concurrency/`):
  two independent loader processes, 50 `BEGIN IMMEDIATE` each with
  `busy_timeout=5000`, both commit and `integrity_check` is `ok`.
- The SQL differential compares 100 seeded scripts, not an exhaustive semantic
  equivalence proof between SQLite 3.46.0 and 3.53.2.

## Reproduce

```bash
cd wins-macho
zig build && zig build test
./tools/fetch_real_corpus.sh
./tools/gate_real_corpus.sh          # 7 checks; exits non-zero on any divergence
```

`gate_real_corpus.sh` runs the version banner, both SQL workloads against the
Linux oracle, a `--stats` kernel-boundary check (`unsupported=0`), both `tree`
invocations and the 100-iteration SQL differential. The same sequence runs in
GitHub Actions (`.github/workflows/wins-macho.yml`).
The explicit commands, if you want each artifact:

```bash
C=zig-out/real-corpus
./zig-out/bin/wins_macho --run-id repro_sqlite_ver   "$C/sqlite/3.46.0/bin/sqlite3" --version
./zig-out/bin/wins_macho --run-id repro_sqlite_work  "$C/sqlite/3.46.0/bin/sqlite3" /tmp/wl.db < docs/workload.sql
./zig-out/bin/wins_macho --run-id repro_tree_dir     "$C/tree/2.3.2/bin/tree" -L 1 "$C/tree"
./zig-out/bin/wins_macho --run-id repro_tree_ver     "$C/tree/2.3.2/bin/tree" --version
./zig-out/bin/wins_macho_diff --loader ./zig-out/bin/wins_macho \
    --macho "$C/sqlite/3.46.0/bin/sqlite3" \
    --oracle "$(command -v sqlite3)" --mode sql --iterations 100 --seed 20261201 :memory:
```
