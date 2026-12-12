#!/usr/bin/env bash
# hangprobe.sh — catch live go-netpoll LOST-DELIVERY hangs and freeze /proc
# forensics before killing. Direct parent of the child => yama ptrace_scope=1
# still lets us read task/*/syscall, fdinfo and maps.
set -u
# Repo root: override with WINS_MACHO_REPO; default resolves relative to this
# script so the archived copy stays runnable from the evidence dir.
cd "${WINS_MACHO_REPO:-$(cd "$(dirname "$0")/../../../.." && pwd)}"
BASE="${HANGPROBE_OUT:-/tmp/wins-hangprobe}"
export BASE
mkdir -p "$BASE"
LOADER=./zig-out/bin/wins_macho
LIB=zig-out/real-corpus/lib
GPROG=zig-out/hunter-fixtures/go-netpoll/gprog

hangs=0
i=0
while [ "$i" -lt 140 ]; do
  i=$((i+1))
  d="$BASE/try$i"
  mkdir -p "$d"
  GOMAXPROCS=4 WINS_MACHO_KEVENT_LOG=1 "$LOADER" --quiet --no-evidence \
      --lib-dir "$LIB" "$GPROG" >"$d/out" 2>"$d/err" &
  pid=$!
  alive=0
  for t in $(seq 1 45); do        # 45 x 100ms = 4.5s alive bar (timeout is 2s)
    if ! kill -0 "$pid" 2>/dev/null; then alive=0; break; fi
    alive=1
    sleep 0.1
  done
  if [ "$alive" -ne 1 ]; then
    wait "$pid" 2>/dev/null; rc=$?
    echo "try$i: exited rc=$rc" >> "$BASE/log.txt"
    rm -rf "$d"
    continue
  fi
  hangs=$((hangs+1))
  {
    echo "== HANG try$i pid=$pid $(date -Ins) =="
    echo "-- threads --"
    for t in /proc/$pid/task/*; do
      tid=${t#/proc/$pid/task/}
      printf 'tid=%s comm=%-16s ' "$tid" "$(cat "$t/comm" 2>/dev/null)"
      printf 'state=%-2s ' "$(cut -d' ' -f3 "$t/stat" 2>/dev/null)"
      printf 'wchan=%s\n' "$(cat "$t/wchan" 2>/dev/null)"
      printf '  syscall: '
      cat "$t/syscall" 2>/dev/null || echo '(hidden)'
    done
    echo "-- fds --"
    ls -l /proc/$pid/fd 2>/dev/null
    for n in 3 4 5 6 7 8; do
      tgt=$(readlink "/proc/$pid/fd/$n" 2>/dev/null)
      [ -n "$tgt" ] || continue
      echo "fd$n -> $tgt"
      cat "/proc/$pid/fdinfo/$n" 2>/dev/null | sed 's/^/  /'
    done
    echo "-- loader maps (wins_macho image) --"
    grep -E 'wins_macho' /proc/$pid/maps 2>/dev/null
    echo "-- full maps (for futex uaddr classification) --"
    cat /proc/$pid/maps 2>/dev/null
    echo "-- /proc/net/tcp --"
    cat /proc/net/tcp 2>/dev/null
    echo "-- stderr tail (err) --"
    tail -25 "$d/err"
  } > "$d/proc.txt" 2>&1
  cp "$d/err" "$BASE/err_hang$hangs" 2>/dev/null
  {
    cat "$d/proc.txt"
    echo "=== end hang $hangs (try$i) ==="
  } >> "$BASE/log.txt"
  kill -9 "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  [ "$hangs" -ge 2 ] && break
done
echo "DONE hangs=$hangs iters=$i $(date -Ins)" >> "$BASE/log.txt"
echo "hangs=$hangs iters=$i"
