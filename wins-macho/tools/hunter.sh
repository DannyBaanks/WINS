#!/usr/bin/env bash
# WINS-MachO concurrency hunter: case table + profiles.
#
# Anti-regression armor for the fd-lifecycle concurrency class. The
# fixture-agnostic sweep core is wins_macho_hunter (zig-out/bin); this table
# lives OUTSIDE the binary on purpose: native-first — the binary is the
# artifact, the case data is data.
#
# Root cause this guards (closed in PR #22): a TOCTOU between the kqueue
# copy-out and udataFor emitted kevents with udata=0x0, which decode as
# pd=nil inside the go runtime netpoll and SIGSEGV the guest. The poison rule
# kevent-zero-udata exists so that class never comes back: ONE
# "[kevent] ... udata=0x0" line in loader stderr fails the case regardless
# of guest exit code. Zero poison-emissions is an invariant, not luck.
#
# Profiles (iters per roadmap spec: light ~200 runs in the per-PR gate,
# heavy nightly at the 600-run cadence validated at ab3b6ce; measured
# ~0.22 s/run on the dev machine):
#   pr     67 iters x 3 axis cells = 201 runs. Fast; strong enough to
#          catch a resurrected kqueue-tombstone regression.
#   night  200 iters x 3 axis cells = 600 runs. Same table, heavy.
#
# Usage: tools/hunter.sh [pr|night]        (default: pr)
# Exit:  0 all-green · 1 counterexample · 2 misuse/vacuous pass on night
#
# Case table (fd-lifecycle class):
#   go-netpoll  pipe+socket+file+kevent/netpoll — the PR #22 flake driver.
#   posix-shm   pending: fixture arrives with the multi-process WAL item
#               (two loader processes, flock + mmap — gate step 14 check).
#   evfilt-user pending: fixture arrives with the Mach API long-tail item.
# Pipe and socket are covered by the go-netpoll guest (goroutines + file +
# net/http + errno over one binary).
set -euo pipefail

cd "$(dirname "$0")/.."

HUNTER=./zig-out/bin/wins_macho_hunter
LOADER=./zig-out/bin/wins_macho
CORPUS="$(realpath "${CORPUS_DIR:-zig-out/real-corpus}" 2>/dev/null || echo "${CORPUS_DIR:-zig-out/real-corpus}")"
PROFILE="${1:-pr}"

case "$PROFILE" in
    pr|night) ;;
    *) echo "usage: tools/hunter.sh [pr|night]" >&2; exit 2 ;;
esac

[ -x "$HUNTER" ] || { echo "build first: zig build (wins_macho_hunter missing)" >&2; exit 2; }
[ -x "$LOADER" ] || { echo "build first: zig build (wins_macho missing)" >&2; exit 2; }
LIB="$CORPUS/lib"
[ -d "$LIB" ] || { echo "corpus missing (no lib dir: $LIB) — run tools/fetch_real_corpus.sh" >&2; exit 2; }

ran=0; pass=0; fail=0; skip=0

ok_case()   { echo "PASS  $*"; pass=$((pass + 1)); }
bad_case()  { echo "FAIL  $*" >&2; fail=$((fail + 1)); }
skip_case() { echo "SKIP  $*"; skip=$((skip + 1)); }

# --- case: go-runtime netpoll (pipe+socket+file+kevent) -------------------
# Same guest program as the go step of gate_real_corpus.sh: goroutines,
# CreateTemp/ReadFile, localhost http client+server, errno ABI
# (ECONNREFUSED/ENOENT). Built once into zig-out/hunter-fixtures (rebuilds
# only when the fixture source changes; go build is cached).
case_go_netpoll() {
    local label=go-netpoll iters=67 axis="GOMAXPROCS=2,4,8"
    [ "$PROFILE" = night ] && iters=200

    if ! command -v go >/dev/null 2>&1; then
        skip_case "$label: no go toolchain (fixture builds on the dev machine)"
        return 0
    fi

    local GD=zig-out/hunter-fixtures/go-netpoll
    mkdir -p "$GD"
    cat > "$GD/main.go" <<'GEOF'
package main

import (
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sync"
	"syscall"
	"time"
)

func main() {
	var wg sync.WaitGroup
	for i := 0; i < 3; i++ {
		wg.Add(1)
		go func(i int) { defer wg.Done(); time.Sleep(5 * time.Millisecond) }(i)
	}
	wg.Wait()
	f, _ := os.CreateTemp("", "gt")
	f.WriteString("hola")
	f.Close()
	b, _ := os.ReadFile(f.Name())
	os.Remove(f.Name())
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "pong") })}
	go srv.Serve(ln)
	var resp *http.Response
	var err error
	for i := 0; i < 40; i++ {
		resp, err = http.Get("http://" + ln.Addr().String() + "/")
		if err == nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	body := ""
	if err == nil {
		bb, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		body = string(bb)
	}
	srv.Close()

	// errno ABI: Go 1.26 reads *__error() directly from m.errnoAddr. A
	// refused connect (SO_ERROR value) and a missing file must carry the
	// Darwin numbers through the shims.
	ln2, _ := net.Listen("tcp", "127.0.0.1:0")
	addr2 := ln2.Addr().String()
	ln2.Close()
	_, derr := net.DialTimeout("tcp", addr2, 2*time.Second)
	refused := errors.Is(derr, syscall.ECONNREFUSED)
	_, oerr := os.Open("/definitely-missing")
	enoent := errors.Is(oerr, syscall.ENOENT)

	fmt.Printf("go file=%s http=%s refused=%v enoent=%v\n", string(b), body, refused, enoent)
}
GEOF

    if [ ! -f "$GD/gprog" ] || ! cmp -s "$GD/main.go" "$GD/.built_from"; then
        if ! (cd "$GD" && env GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 go build -o gprog main.go); then
            skip_case "$label: go build failed (fixture unavailable)"
            return 0
        fi
        cp "$GD/main.go" "$GD/.built_from"
    fi

    # Falsification of the supervision itself: the poison grep is only
    # honest if [kevent] lines actually reach the captured loader stderr.
    # A pass with the knob silently unset would be an empty green — probe
    # once per invocation and fail the case if the surface is dark.
    local probe_err probe_rc=0
    probe_err="$(WINS_MACHO_KEVENT_LOG=1 "$LOADER" --quiet --no-evidence \
        --lib-dir "$LIB" "$GD/gprog" 2>&1 >/dev/null)" || probe_rc=$?
    if [ "$probe_rc" -ne 0 ]; then
        bad_case "$label supervision probe: loader rc=$probe_rc (${probe_err:-"no stderr captured"} | head -3 below)"
        printf '%s\n' "$probe_err" | head -3 >&2 || true
        return 0
    fi
    if ! printf '%s\n' "$probe_err" | grep -q '\[kevent\] '; then
        bad_case "$label supervision probe: no [kevent] lines in loader stderr — WINS_MACHO_KEVENT_LOG is not arriving; a green pass here would be vacuous"
        return 0
    fi

    ran=$((ran + 1))
    local rc=0
    set +e
    "$HUNTER" --label "$label" \
        --ok-line "go file=hola http=pong refused=true enoent=true" \
        --poison kevent-zero-udata \
        --env WINS_MACHO_KEVENT_LOG=1 \
        --env-axis "$axis" \
        --iters "$iters" \
        -- "$LOADER" --quiet --no-evidence --lib-dir "$LIB" "$GD/gprog"
    rc=$?
    set -e
    case $rc in
        0) ok_case "$label ($PROFILE: axis=$axis iters=$iters, supervised)" ;;
        1) bad_case "$label ($PROFILE): counterexample — see evidence/hunter/$label-*/" ;;
        2) echo "FAIL  $label: harness misuse (rc=2) — stopping the table" >&2
           exit 2 ;;
        *) bad_case "$label: unexpected hunter rc=$rc" ;;
    esac
}

# --- pending slots: the full class, declared --------------------------------
pending_slot() { # $1=slot-name $2=which item delivers the fixture
    if [ "$PROFILE" = night ]; then
        skip_case "$1 (declared fd-lifecycle slot; fixture arrives with $2)"
    fi
}

echo "== wins_macho hunter: profile=$PROFILE corpus=$CORPUS =="
case_go_netpoll
pending_slot posix-shm "the multi-process WAL item (flock+mmap, two loader processes)"
pending_slot evfilt-user "the Mach API long-tail item"

echo
echo "hunter.sh profile=$PROFILE: ran=$ran pass=$pass fail=$fail skip=$skip"
if [ "$fail" -gt 0 ]; then
    exit 1
fi
if [ "$ran" -eq 0 ]; then
    echo "hunter.sh: no executable case in this pass — shop without signal" >&2
    # night with zero runnable cases is a misconfiguration; pr may skip
    # honestly where the toolchain is absent (CI).
    [ "$PROFILE" = night ] && exit 2
fi
exit 0
