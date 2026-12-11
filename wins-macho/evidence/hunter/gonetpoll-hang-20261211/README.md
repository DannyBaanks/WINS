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
