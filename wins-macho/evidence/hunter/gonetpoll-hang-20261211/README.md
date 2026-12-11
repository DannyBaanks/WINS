# Counterexample: go-netpoll lost ECONNREFUSED delivery (hang class) — 2026-12-11

First catch of the hunter armor, at the roadmap pr spec (67 iters x 3 cells
= 201 runs). The PR-profile run fails on its own GOMAXPROCS=4 cell: 198/201
ok, 3 hangs.

## Verdict

- go-netpoll under the real loader + corpus, GOMAXPROCS=4: 3/67 hangs
  (hard 30 s timeout). Manual loop at GOMAXPROCS=4: 4/100 hangs. The
  GOMAXPROCS=2 and 8 cells of the same run: 0/134 (small sample, not
  evidence of immunity).
- NOT the PR #22 poison class: zero `[kevent] ... udata=0x0` tokens in every
  captured stream; the kqueue tombstone invariant holds everywhere.
- New species of the fd-lifecycle family: LOST-DELIVERY, not stale-udata —
  the failed dial's wake is never delivered at all, and the guest parks
  forever.

## Forensic signature (identical in every observed hang)

- Child stderr ends in `[kq.apply] fd=5 ... udata=...0003` registration
  lines; no `[kevent]` delivery ever follows.
- In healthy runs the SAME registration sequence is followed by two
  `[kevent] fd=5 epoll=0x1d` deliveries — the ECONNREFUSED wake of
  `net.DialTimeout` to the already-closed listener (the `ln2/addr2` dance
  of the gate-15 fixture).
- One hung process sampled live over 3 s: state=S, utime delta 0 ticks,
  wchan=futex_do_wait, 6 host threads. Parked — lost wakeup, not a spin,
  not a crash.

## Files

- `hang_err.N` / `hang_out.N` — host-side capture of hung runs (stderr has
  the kevent log; stdout is empty: the fixture prints only at the end).
- `p_err.12` / `p_out.12` — the sampled-live hung run (5th hang).
- `healthy_reference_stderr.log` — healthy run at the same axis point,
  for alignment.
- `divergence.txt` — the healthy-vs-hang alignment at the exact point of
  loss.
- The hunter's own evidence for the failing pr run is
  `../go-netpoll-1796974218584/` (empty streams on the Timeout path:
  `std.process.run` exposes no partial capture on `error.Timeout`).

## Repro

Any one of:

    GOMAXPROCS=4 WINS_MACHO_KEVENT_LOG=1 ./zig-out/bin/wins_macho --quiet \
      --no-evidence --lib-dir zig-out/real-corpus/lib \
      zig-out/hunter-fixtures/go-netpoll/gprog

  in a loop — ~4% of runs never exit. Or `tools/hunter.sh pr`: the
  GOMAXPROCS=4 cell fails with ~3 hangs per invocation at 67 iters.

## Next look

Roadmap item 3 network edges ("nonblocking connect races, RST/FIN
handling") is exactly this species; it moved to the front of the queue on
the armor's first deployment. The kevent apply/udataFor/resetInstance
block-wait integration in `src/darwin/kqueue.zig` (what parks the host
thread in `futex_do_wait` and what should wake it) is the entry point.

---

# Root cause CONFIRMED (same day, live probe) and FIXED

## Live probe (probe/ in this dir)

`probe/hangprobe.sh` — spinner that runs the repro child and, only while a
run is still alive past its normal wall time, snapshots
`/proc/<pid>/task/*/wchan` + `/proc/<pid>/fdinfo` + the child's captured
streams (yama-safe: it reads fd 1/2 of its own child). `probe/log.txt`:
140 tries, 1 hang caught (try90, pid 1687191).

The caught hang (`probe/try90/proc.txt`, `probe/try90/err`):

- Threads: 3x `futex_do_wait`, 1x `hrtimer_nanosleep` (deadline sleeper),
  1x `do_wait_intr_irq` — **zero threads in `ep_poll`**. The netpoller is
  not waiting in epoll_wait; it is parked INSIDE the marker-drain read.
  wchan reference map (empirical, this host): `ep_poll`=epoll_wait,
  `do_wait_intr_irq`=blocking fd read, `hrtimer_nanosleep`=nanosleep,
  `futex_do_wait`=futex wait.
- fdstate at the freeze: `eventfd-count: 0` — the wake trigger was
  already consumed — yet fd5 is still registered in the epoll set
  (`tfd:5 events: 1d data: 5`). The "apply lost / registration raced"
  hypothesis is RULED OUT: the registration is intact and no one is left
  in epoll_wait to receive the (level-triggered) readiness.
- Child stderr ends at `[kq.apply] fd=5 ... udata=...0003` with zero
  `[kevent]` deliveries after — the same terminal signature as the
  hunter-caught hangs above.

## Mechanism

`kqueueCreate` made the wake eventfd BLOCKING (`linux.eventfd(0, 0)`),
while the shim's kevent marker drain raw-reads it (kqueue.zig drain
site). Level-triggered epoll hands ONE NOTE_TRIGGER wake to EVERY
concurrent `epoll_wait` on the instance: two guest Ms inside kevent at
the same moment → both wake with the MARKER, both enter the drain.
Winner's read takes the counter to 0 and returns. Loser's read — count
now 0, blocking fd — parks forever in `do_wait_intr_irq`. With that M
gone there is no remaining netpoller/deadline sleeper to fire the 2 s
DialTimeout or probe SO_ERROR: the dialer, the 3 waiting Ms and sysmon
never wake → the hunter's 30 s hang verdict.

Go-side contract (GOROOT `runtime/netpoll_kqueue.go` +
`netpoll_kqueue_event.go`, source-checked): the wake is EVFILT_USER
NOTE_TRIGGER (ident 0xee1eb9f4); `netpollBreak()` is CAS-guarded, so at
most one woken waiter consumes the break; `drainWakeupEvent` is a
changelist EV_DISABLE, not a read — the shim is the eventfd's only
reader. A second concurrent drain must therefore be a benign no-op, and
a spurious second NOTE_TRIGGER is handled by the guest as an unconsumed
break → it re-enters the wait. Real kqueue delivers the trigger to one
caller; the shim must only make sure the loser never sleeps.

## Fix

`src/darwin/kqueue.zig` (kqueueCreate):

    const efd = linux.eventfd(0, linux.EFD.NONBLOCK);

The losing drain now fails fast: the read returns EAGAIN, its result was
already discarded at the drain site (it synthesizes its own
NOTE_TRIGGER; the guest CAS-flags it as spurious), and no error reaches
the guest (kevent returns `out + errs`, independent of the drain read).
Single read per MARKER event inside a finite loop: no spin risk.
udata/tombstone machinery untouched — the poison invariant is not
involved in this species and stays as-is.

## Verification (post-fix, all in this dir)

- `fix-pr-201runs.log` — pr profile 67x3: 201/201 ok, 0 hang, 0 mismatch,
  0 poison. Hunter summary: `../go-netpoll-1796976181921/`.
- `fix-night-600runs.log` — night profile 200x3: 600/600 ok, 0 hang.
  Hunter summary: `../go-netpoll-1796976230782/`.
- `fix-healthy-ref-gp4.{out,err}` — one manual run with
  WINS_MACHO_KEVENT_LOG=1 at GOMAXPROCS=4 (the failing cell): 114
  `[kevent]` deliveries, `go file=hola http=pong refused=true enoent=true`,
  34 ms wall, rc=0.
- `fix-gate-128checks.log` — full real-corpus gate re-run post-fix:
  128 PASS / 0 FAIL in 23 s (sqlite3/tree/lua/cmake/ninja/7zz/rg/abi/dyld,
  including `abi_socket kn=1 udata=1` — the kqueue surface beyond go).
  Two log lines sanitized (mktemp dir + abi-dylib path) for publication;
  content otherwise as captured.
- Combined 801 runs, 0 hangs, 0 poison-emissions. Hang rate pre-fix was
  ~4/100 manual at GOMAXPROCS=4: P(0 hangs in 267 runs of that cell with
  the bug still live) ≈ 0.96^267 ≈ 2e-5.
