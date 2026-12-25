#!/usr/bin/env bash
# WINS-MachO real-corpus gate.
#
# Runs the Homebrew macOS x86_64 SQLite CLI and the tree CLI under wins_macho and
# compares the SQL workloads against a native Linux sqlite3 oracle. Fails on any
# divergence. The corpus is fetched (SHA-256 pinned) by tools/fetch_real_corpus.sh.
#
# Usage: tools/gate_real_corpus.sh [corpus_prefix]
# Requirements: zig build has produced zig-out/bin/wins_macho{,_diff}; a Linux
# sqlite3 for the oracle (the differential step is skipped if absent).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
CORPUS="$(realpath "${1:-zig-out/real-corpus}" 2>/dev/null || echo "${1:-zig-out/real-corpus}")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

[ -x zig-out/bin/wins_macho ] || { echo "build first: zig build" >&2; exit 2; }
[ -x "$CORPUS/sqlite/3.46.0/bin/sqlite3" ] || "$ROOT/tools/fetch_real_corpus.sh" "$CORPUS"
[ -x "$CORPUS/tree/2.3.2/bin/tree" ] || "$ROOT/tools/fetch_real_corpus.sh" "$CORPUS"
[ -x "$CORPUS/lua/5.4.7/bin/lua" ] || "$ROOT/tools/fetch_real_corpus.sh" "$CORPUS"

SQLITE3="$CORPUS/sqlite/3.46.0/bin/sqlite3"
TREE="$CORPUS/tree/2.3.2/bin/tree"
ORACLE="${SQLITE3_ORACLE:-$(command -v sqlite3 || true)}"
if [ -z "$ORACLE" ] && [ -x "$HOME/miniconda/bin/sqlite3" ]; then ORACLE="$HOME/miniconda/bin/sqlite3"; fi
fails=0

ok()  { echo "PASS  $*"; }
bad() { echo "FAIL  $*" >&2; fails=$((fails + 1)); }

# 1. Version banner must be the real 3.46.0 string.
ver="$(./zig-out/bin/wins_macho --quiet --no-evidence "$SQLITE3" --version)"
case "$ver" in
    3.46.0*) ok "sqlite3 --version: $ver" ;;
    *)       bad "sqlite3 --version returned: $ver" ;;
esac

# 2. Workloads: loader stdout must equal the Linux oracle byte-for-byte.
LOADER="$ROOT/zig-out/bin/wins_macho"
for script in docs/workload.sql docs/advanced.sql; do
    [ -f "$ROOT/$script" ] || continue
    rm -rf "$TMP/loader" "$TMP/oracle"
    mkdir -p "$TMP/loader" "$TMP/oracle"
    rm -f /tmp/wins-macho-adv-vac.db
    if [ -n "$ORACLE" ]; then
        ( cd "$TMP/loader" && "$LOADER" --quiet --no-evidence "$SQLITE3" db.sqlite < "$ROOT/$script" > out.txt 2>/dev/null )
        rm -f /tmp/wins-macho-adv-vac.db
        ( cd "$TMP/oracle" && "$ORACLE" db.sqlite < "$ROOT/$script" > out.txt 2>&1 )
        if cmp -s "$TMP/loader/out.txt" "$TMP/oracle/out.txt"; then
            ok "$(basename "$script"): loader == oracle ($(wc -l < "$TMP/loader/out.txt") lines)"
        else
            bad "$(basename "$script"): stdout diverges from oracle"
            diff -u "$TMP/oracle/out.txt" "$TMP/loader/out.txt" | head -40 >&2 || true
        fi
    else
        ( cd "$TMP/loader" && "$LOADER" --quiet --no-evidence "$SQLITE3" db.sqlite < "$ROOT/$script" >/dev/null 2>&1 ) &&
            ok "$(basename "$script"): exit 0 (no oracle installed)" ||
            bad "$(basename "$script"): non-zero exit"
    fi
done

# 3. Kernel boundary: a libc-driven CLI must not hit an unsupported Darwin syscall.
stats_line="$(cd "$TMP/loader" && "$LOADER" --stats --no-evidence "$SQLITE3" --version 2>&1 | grep 'shim_calls=' | tail -1 || true)"
case "$stats_line" in
    *unsupported=0*) ok "stats: $stats_line" ;;
    *)                bad "stats: $stats_line" ;;
esac

# 4. jq: real filter through oniguruma.
JQ="$CORPUS/jq/1.7.1/bin/jq"
if [ -x "$JQ" ]; then
    jqver="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$JQ" --version)"
    [ "$jqver" = "jq-1.7.1" ] && ok "jq --version: $jqver" || bad "jq --version: $jqver"
    printf '{"a":[1,2,3]}\n' > "$TMP/j.json"
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$JQ" -c '.a|add' "$TMP/j.json")"
    [ "$out" = "6" ] && ok "jq filter .a|add == 6" || bad "jq filter returned: $out"
else
    bad "jq missing from corpus"
fi

# 5. gzip: loader compresses, native gzip decompresses.
GZ="$CORPUS/gzip/1.13/bin/gzip"
if [ -x "$GZ" ] && command -v gzip >/dev/null; then
    head -c 200000 /dev/urandom | base64 > "$TMP/g.txt"
    "$LOADER" --quiet --no-evidence "$GZ" -9 -c "$TMP/g.txt" > "$TMP/g.gz" 2>/dev/null
    if gzip -d -c "$TMP/g.gz" | cmp -s - "$TMP/g.txt"; then
        ok "gzip: loader compress -> native decompress"
    else
        bad "gzip roundtrip"
    fi
fi

# 6. less: termios + setjmp path, reads a file without a tty.
LESS="$CORPUS/less/661/bin/less"
if [ -x "$LESS" ]; then
    printf 'alpha\nbeta\n' > "$TMP/l.txt"
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$LESS" "$TMP/l.txt")"
    [ "$out" = "alpha
beta" ] && ok "less reads a file" || bad "less output: $out"
else
    bad "less missing from corpus"
fi

# 7. nano: CoreFoundation locale path (libintl) + banner.
NANO="$CORPUS/nano/8.0/bin/nano"
if [ -x "$NANO" ]; then
    banner="$(LC_ALL=C LANG=C "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$NANO" -V < /dev/null)"
    case "$banner" in
        *"GNU nano, version 8.0"*|*"GNU nano 8.0"*) ok "nano -V: GNU nano 8.0" ;;
        *)                                          bad "nano -V: $banner" ;;
    esac
else
    bad "nano missing from corpus"
fi

# 8. envsubst: libintl + CoreFoundation array/string path.
ENVSUBST="$CORPUS/gettext/0.22.5/bin/envsubst"
if [ -x "$ENVSUBST" ]; then
    out="$(printf 'v=$A\n' | A=hello "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$ENVSUBST")"
    [ "$out" = "v=hello" ] && ok "envsubst v=\$A -> v=hello" || bad "envsubst output: $out"
else
    bad "envsubst missing from corpus"
fi

# 9. curl: OpenSSL/CF/Security import graph (SecureTransport is stubbed).
CURL="$CORPUS/curl/8.8.0/bin/curl"
if [ -x "$CURL" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CURL" --version)"
    case "$out" in
        *"curl 8.8.0"*) ok "curl --version: curl 8.8.0" ;;
        *)              bad "curl --version: $out" ;;
    esac
else
    bad "curl missing from corpus"
fi

# 10. wget: OpenSSL mapped to the host libssl + full libc import graph.
WGET="$CORPUS/wget/1.24.5/bin/wget"
if [ -x "$WGET" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$WGET" --version)"
    case "$out" in
        *"GNU Wget 1.24.5"*) ok "wget --version: GNU Wget 1.24.5" ;;
        *)                   bad "wget --version: $out" ;;
    esac
else
    bad "wget missing from corpus"
fi

# 11. ripgrep: Rust runtime (TLS/dtors, thread naming) up to its banner.
RG="$CORPUS/ripgrep/14.1.0/bin/rg"
if [ -x "$RG" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RG" --version)"
    case "$out" in
        *"ripgrep 14.1.0"*) ok "rg --version: ripgrep 14.1.0" ;;
        *)                  bad "rg --version: $out" ;;
    esac
    RG_DIR="$TMP/rgdir"
    mkdir -p "$RG_DIR"
    printf 'alpha\nbeta\n' > "$RG_DIR/a.txt"
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RG" -n alpha "$RG_DIR")"
    case "$out" in
        *":1:alpha"*) ok "rg -n search: $(echo "$out" | head -1)" ;;
        *)            bad "rg -n search: $out" ;;
    esac
    if "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RG" zzz "$RG_DIR" >/dev/null 2>&1; then
        bad "rg no-match should exit 1"
    else
        [ $? -eq 1 ] && ok "rg no-match exits 1" || bad "rg no-match exit code"
    fi
else
    bad "rg missing from corpus"
fi

# 11. wget end-to-end: fetch a file from a local HTTP server (sockets +
# getaddrinfo + Darwin addrinfo layout).
if [ -x "$WGET" ] && command -v python3 >/dev/null; then
    PORT=$((18000 + ($$ % 1000)))
    mkdir -p "$TMP/www"
    printf 'wins-macho-http-ok\n' > "$TMP/www/probe.txt"
    python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$TMP/www" >/dev/null 2>&1 &
    SRV=$!
    for _ in $(seq 1 50); do (exec 3<>/dev/tcp/127.0.0.1/$PORT) 2>/dev/null && break; sleep 0.1; done
    body="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$WGET" -qO- "http://127.0.0.1:$PORT/probe.txt" 2>/dev/null)"
    cbody=""
    if [ -x "$CURL" ]; then
        cbody="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CURL" -s --max-time 8 "http://127.0.0.1:$PORT/probe.txt" 2>/dev/null)"
    fi
    kill "$SRV" 2>/dev/null || true
    wait "$SRV" 2>/dev/null || true
    [ "$body" = "wins-macho-http-ok" ] && ok "wget HTTP GET (local server)" || bad "wget HTTP GET: $body"
    [ "$cbody" = "wins-macho-http-ok" ] && ok "curl HTTP GET (local server)" || bad "curl HTTP GET: $cbody"
fi

# 12. tree: directory listing and --version both exit 0.
./zig-out/bin/wins_macho --quiet --no-evidence "$TREE" -L 1 "$CORPUS/tree" >/dev/null 2>&1 &&
    ok "tree -L 1" || bad "tree -L 1"
./zig-out/bin/wins_macho --quiet --no-evidence "$TREE" --version >/dev/null 2>&1 &&
    ok "tree --version" || bad "tree --version"

# 13. dlopen: runtime-load a freshly built Mach-O dylib and a real bottle dylib.
DL="$TMP/dl"
mkdir -p "$DL"
printf 'int probe_add(int a,int b){return a+b;}\n' > "$DL/libprobe.c"
cat > "$DL/host_int.c" <<'CEOF'
#include <stdio.h>
#include <dlfcn.h>
int main(int argc, char **argv) {
    if (argc < 3) return 1;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { printf("dlopen failed\n"); return 2; }
    int (*f)(int, int) = (int (*)(int, int))dlsym(h, argv[2]);
    if (!f) { printf("dlsym failed\n"); return 3; }
    printf("probe_add=%d\n", f(2, 3));
    return 0;
}
CEOF
cat > "$DL/host_str.c" <<'CEOF'
#include <stdio.h>
#include <dlfcn.h>
int main(int argc, char **argv) {
    if (argc < 3) return 1;
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { printf("dlopen failed\n"); return 2; }
    const char *(*f)(void) = (const char *(*)(void))dlsym(h, argv[2]);
    if (!f) { printf("dlsym failed\n"); return 3; }
    printf("%s\n", f());
    return 0;
}
CEOF
if command -v zig >/dev/null; then
    zig cc -target x86_64-macos-none -dynamiclib -o "$DL/libprobe.dylib" "$DL/libprobe.c" 2>/dev/null
    zig cc -target x86_64-macos-none -o "$DL/host_int" "$DL/host_int.c" 2>/dev/null
    zig cc -target x86_64-macos-none -o "$DL/host_str" "$DL/host_str.c" 2>/dev/null
    if [ -x "$DL/host_int" ] && [ -f "$DL/libprobe.dylib" ]; then
        out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$DL/host_int" "$DL/libprobe.dylib" probe_add)"
        [ "$out" = "probe_add=5" ] && ok "dlopen: fresh Mach-O dylib -> dlsym -> call" || bad "dlopen probe: $out"
        ONIG="$CORPUS/oniguruma/6.9.10/lib/libonig.5.dylib"
        if [ -f "$ONIG" ] && [ -x "$DL/host_str" ]; then
            out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$DL/host_str" "$ONIG" onig_version)"
            [ "$out" = "6.9.10" ] && ok "dlopen: bottle libonig onig_version=6.9.10" || bad "dlopen libonig: $out"
        fi
    else
        bad "dlopen: could not build Mach-O probes"
    fi
else
    echo "SKIP  dlopen (no zig cc)"
fi

# 14. Multi-process WAL: two loader processes writing BEGIN IMMEDIATE.
SQL3="$CORPUS/sqlite/3.46.0/bin/sqlite3"
if [ -x "$SQL3" ]; then
    CDB="$TMP/conc.db"
    printf 'PRAGMA journal_mode=WAL;\nCREATE TABLE t(id INTEGER PRIMARY KEY, who TEXT, v INTEGER);\n' \
        | "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$SQL3" "$CDB" >/dev/null
    for w in A B; do
        ( for i in $(seq 1 20); do
              printf "PRAGMA busy_timeout=5000;\nBEGIN IMMEDIATE;\nINSERT INTO t(who,v) VALUES('%s',%d);\nCOMMIT;\n" "$w" "$i"
          done | "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$SQL3" "$CDB" >/dev/null 2>&1 ) &
    done
    wait
    res="$(printf 'SELECT who,count(*),sum(v) FROM t GROUP BY who; PRAGMA integrity_check;\n' \
        | "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$SQL3" "$CDB")"
    expected=$(printf 'A|20|210\nB|20|210\nok')
    [ "$res" = "$expected" ] && ok "sqlite WAL: two processes, integrity ok" || bad "sqlite WAL concurrency: $res"
fi

# 15. Go runtime: goroutines, timers, file I/O and net/http over kqueue/epoll.
if command -v go >/dev/null; then
    GD="$TMP/go"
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
    echo "INFO  go toolchain: $(go version 2>/dev/null)"
    build_out="$( cd "$GD" && timeout 120 env GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 go build -o gprog main.go 2>&1 )"
    if [ $? -eq 0 ]; then
        set +e
        out="$(timeout 30 "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GD/gprog" 2>&1)"
        go_rc=$?
        set -e
        if [ "$go_rc" -eq 0 ] && [ "$out" = "go file=hola http=pong refused=true enoent=true" ]; then
            ok "go: goroutines+file+net/http+errno=$out"
        else
            bad "go runtime rc=$go_rc: $(echo "$out" | head -3 | tr '\n' ' ')"
            # One-shot diagnosis: every import the freshly built binary misses.
            ./zig-out/bin/wins_macho_corpus --lib-dir "$CORPUS/lib" --top 10 "$GD/gprog" 2>&1 |
                sed -n '/PARETO/,$p' | head -12 | sed 's/^/      /'
        fi
    else
        echo "SKIP  go (build failed): $(echo "$build_out" | tail -2 | tr '\n' ' ')"
    fi
else
    echo "SKIP  go (toolchain not installed)"
fi

# 16. two more corpus binaries: pcre2grep and ncurses tset.
PCRE2GREP="$CORPUS/pcre2/10.44/bin/pcre2grep"
if [ -x "$PCRE2GREP" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PCRE2GREP" --version)"
    case "$out" in
        *"pcre2grep version 10.44"*) ok "pcre2grep --version" ;;
        *)                           bad "pcre2grep: $out" ;;
    esac
fi
TSET="$CORPUS/ncurses/6.5/bin/tset"
if [ -x "$TSET" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$TSET" -V < /dev/null 2>/dev/null)"
    case "$out" in
        *"ncurses 6.5"*) ok "tset -V" ;;
        *)               bad "tset: $out" ;;
    esac
fi

# 17. gettext msginit: libtextstyle -> ncurses setupterm path.
MSGINIT="$CORPUS/gettext/0.22.5/bin/msginit"
if [ -x "$MSGINIT" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$MSGINIT" --version)"
    case "$out" in
        msginit*) ok "msginit --version: $(echo "$out" | head -1)" ;;
        *)        bad "msginit: $out" ;;
    esac
    # Homebrew Cellar relocation: the project-id helper is exec'd by path.
    MPOT="$TMP/x.pot"
    MPO="$TMP/x.po"
    cat > "$MPOT" <<'POT'
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"

msgid "Hello"
msgstr ""
POT
    "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$MSGINIT" -i "$MPOT" -o "$MPO" --no-translator >/dev/null 2>&1
    if grep -q 'Project-Id-Version' "$MPO" 2>/dev/null; then
        ok "msginit writes .po (Cellar helper relocated)"
    else
        bad "msginit did not produce a .po"
    fi
fi

# 18. nghttp2 tools: libc++ iostream (cout/cerr) + futures surface.
for NG in nghttp nghttpd nghttpx h2load; do
    NGB="$CORPUS/nghttp2/1.65.0/bin/$NG"
    [ -x "$NGB" ] || continue
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$NGB" --version)"
    case "$out" in
        *"nghttp2/1.65.0"*) ok "$NG --version: $out" ;;
        *)                  bad "$NG --version: $out" ;;
    esac
done

# 19. git 2.45.0: version and a real init/add/commit/log cycle.
GITB="$CORPUS/git/2.45.0/bin/git"
if [ -x "$GITB" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" --version)"
    case "$out" in
        "git version "*) ok "git --version: $out" ;;
        *)               bad "git --version: $out" ;;
    esac
    GR="$TMP/gitrepo"
    mkdir -p "$GR"
    if ( cd "$GR" &&
         "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" init -q . &&
         printf 'hello\n' > a.txt &&
         "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" add a.txt &&
         "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" -c user.name=t -c user.email=t@e commit -q -m one &&
         "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" fsck --no-progress &&
         "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITB" log --oneline ) > "$TMP/git.log" 2>/dev/null; then
        if grep -q " one$" "$TMP/git.log"; then
            ok "git init/add/commit/fsck/log (zlib+sha1+index+refs)"
        else
            bad "git log did not show the commit: $(cat "$TMP/git.log")"
        fi
    else
        bad "git init/add/commit cycle failed"
    fi
fi

# 20. openssl 3.5.4: the bottle's own libcrypto runs (guest crypto code).
OSSL="$CORPUS/openssl@3/3.5.4/bin/openssl"
if [ -x "$OSSL" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$OSSL" version)"
    case "$out" in
        "OpenSSL 3.5.4 "*) ok "openssl version: $(echo "$out" | head -1)" ;;
        *)                 bad "openssl version: $out" ;;
    esac
    printf 'wins openssl\n' > "$TMP/o.txt"
    got="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$OSSL" dgst -sha256 "$TMP/o.txt" | sed 's/.*= //')"
    want="$(sha256sum "$TMP/o.txt" | cut -d' ' -f1)"
    if [ "$got" = "$want" ]; then
        ok "openssl dgst -sha256 == host oracle"
    else
        bad "openssl dgst: $got != $want"
    fi
    "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$OSSL" enc -aes-256-cbc -pbkdf2 -salt -pass pass:g -in "$TMP/o.txt" -out "$TMP/o.enc" >/dev/null 2>&1
    "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$OSSL" enc -d -aes-256-cbc -pbkdf2 -pass pass:g -in "$TMP/o.enc" -out "$TMP/o.dec" >/dev/null 2>&1
    if cmp -s "$TMP/o.txt" "$TMP/o.dec"; then
        ok "openssl aes-256-cbc+pbkdf2 roundtrip"
    else
        bad "openssl aes roundtrip mismatch"
    fi
fi

# 21. git keychain helper: CoreFoundation dicts + Security errSecItemNotFound.
GITC="$CORPUS/git/2.45.0/libexec/git-core/git-credential-osxkeychain"
if [ -x "$GITC" ]; then
    if printf 'protocol=https\nhost=example.com\n\n' |
       "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GITC" get >/dev/null 2>&1; then
        ok "git-credential-osxkeychain get: no keychain -> exit 0"
    else
        bad "git-credential-osxkeychain get failed"
    fi
fi

# 22. arm64 is inspect-only: parse/report, never execute.
if command -v zig >/dev/null 2>&1; then
    printf 'int main(void){return 0;}' > "$TMP/arm64.c"
    if zig cc -target aarch64-macos-none -o "$TMP/arm64" "$TMP/arm64.c" 2>/dev/null; then
        out="$("$LOADER" --inspect-only --no-evidence "$TMP/arm64" 2>&1)"
        case "$out" in
            *"inspect: arch=arm64"*) ok "arm64 inspect: $(echo "$out" | head -1)" ;;
            *)                       bad "arm64 inspect: $out" ;;
        esac
        if "$LOADER" --quiet --no-evidence "$TMP/arm64" >/dev/null 2>&1; then
            bad "arm64 execution should be refused"
        else
            ok "arm64 execution refused (inspect-only)"
        fi
    fi
fi

# 23. posix_spawn: guest spawns a Linux child, applies dup2 and reaps it.
if command -v zig >/dev/null 2>&1; then
    cat > "$TMP/spawn.c" <<'SEOF'
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>
extern char **environ;
int main(void) {
    pid_t p = 0;
    char *av[] = {"/bin/echo", "hello-from-spawn", 0};
    int r = posix_spawn(&p, "/bin/echo", 0, 0, av, environ);
    if (r == 0) { int st = 0; waitpid(p, &st, 0); printf("spawn=%d\n", WEXITSTATUS(st)); }
    else printf("spawn_err=%d\n", r);
    return 0;
}
SEOF
    if zig cc -target x86_64-macos-none -o "$TMP/spawn" "$TMP/spawn.c" 2>/dev/null; then
        out="$("$LOADER" --quiet --no-evidence "$TMP/spawn")"
        case "$out" in
            *hello-from-spawn*spawn=0*) ok "posix_spawn to /bin/echo + waitpid" ;;
            *)                          bad "posix_spawn: $out" ;;
        esac
    fi
fi

# 24. gh (Go + cgo): async preemption works through the signal bridge.
GH="$CORPUS/gh/2.53.0/bin/gh"
if [ -x "$GH" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GH" --version)"
    case "$out" in
        *"gh version 2.53.0"*) ok "gh --version: $(echo "$out" | head -1)" ;;
        *)                     bad "gh --version: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GH" --help)"
    case "$out" in
        *"Work seamlessly with GitHub"*) ok "gh --help renders" ;;
        *)                               bad "gh --help: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GH" completion -s bash | head -5)"
    case "$out" in
        *"__gh_debug"*) ok "gh completion -s bash" ;;
        *)              bad "gh completion: $out" ;;
    esac
fi

# 25. coreutils: ls -l (strmode + nl_langinfo), cat, sha256sum, sort.
CORE="$CORPUS/coreutils/9.11/bin"
if [ -x "$CORE/gls" ]; then
    out="$(LC_ALL=C "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gls" -l "$RG_DIR" 2>/dev/null)"
    case "$out" in
        *"-rw-r--r--"*|*"-rw-rw-r--"*) ok "coreutils gls -l: $(echo "$out" | sed -n '2p')" ;;
        *)                             bad "gls -l: $out" ;;
    esac
    printf 'hello coreutils\n' > "$TMP/core.txt"
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gcat" "$TMP/core.txt")"
    case "$out" in
        "hello coreutils") ok "coreutils gcat" ;;
        *)                 bad "gcat: $out" ;;
    esac
    got="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gsha256sum" "$TMP/core.txt" | cut -d' ' -f1)"
    want="$(sha256sum "$TMP/core.txt" | cut -d' ' -f1)"
    if [ "$got" = "$want" ]; then ok "coreutils sha256sum == host"; else bad "sha256sum: $got != $want"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" --env WINS_TEST=abc "$CORE/genv" 2>/dev/null | grep -c '^WINS_TEST=abc$')"
    if [ "$out" = "1" ]; then ok "coreutils env sees --env via _NSGetEnviron"; else bad "genv --env: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gdf" -h / 2>/dev/null | head -1)"
    case "$out" in
        "Filesystem"*) ok "coreutils df (getmntinfo): $(echo "$out" | head -1)" ;;
        *)              bad "gdf: $out" ;;
    esac
    if "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gstat" -f / 2>/dev/null | grep -q "Block size"; then
        ok "coreutils statfs (gstat -f)"
    else
        bad "gstat -f: no Block size line"
    fi
    out="$(printf 'b\na\nc\n' | "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CORE/gsort" | tr '\n' ',')"
    case "$out" in
        "a,b,c,") ok "coreutils sort" ;;
        *)        bad "sort: $out" ;;
    esac
fi

# 25. Optional network check: real GitHub API through gh.
#     Disabled by default so the gate stays hermetic; set WINS_MACHO_NET_TESTS=1.
if [ "${WINS_MACHO_NET_TESTS:-0}" = "1" ] && [ -x "$CORPUS/gh/2.53.0/bin/gh" ]; then
    GHB="$CORPUS/gh/2.53.0/bin/gh"
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GHB" api repos/cli/cli --jq .full_name)"
    case "$out" in
        "cli/cli") ok "gh api repos/cli/cli (network, REST)" ;;
        *)         bad "gh api repos/cli/cli: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$GHB" api graphql -f query='{viewer{login}}' --jq .data.viewer.login)"
    if [ -n "$out" ]; then ok "gh api graphql viewer=$out"; else bad "gh api graphql: empty"; fi
    PYNET="$CORPUS/python@3.12/3.12.12/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
    if [ -x "$PYNET" ]; then
        out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PYNET" -c 'import urllib.request; print(urllib.request.urlopen("http://example.com", timeout=20).status)' 2>/dev/null | tail -1)"
        if [ "$out" = "200" ]; then ok "python urllib http 200"; else bad "python urllib http: $out"; fi
        if [ -f /etc/ssl/certs/ca-certificates.crt ]; then
            out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PYNET" -c 'import urllib.request; print(urllib.request.urlopen("https://example.com", timeout=20).status)' 2>/dev/null | tail -1)"
            if [ "$out" = "200" ]; then ok "python urllib https 200 (guest OpenSSL, host CA fallback)"; else bad "python urllib https: $out"; fi
        else
            echo "SKIP  python urllib https (no host CA bundle)"
        fi
    fi
fi

# 25. --env K=V: guest envp and getenv see the override.
ENVSUBST="$CORPUS/gettext/0.22.5/bin/envsubst"
if [ -x "$ENVSUBST" ]; then
    out="$(printf 'x=$FOO\n' | "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" --env FOO=bar "$ENVSUBST")"
    case "$out" in
        "x=bar") ok "--env FOO=bar reaches getenv" ;;
        *)       bad "--env: $out" ;;
    esac
fi

# 26. Differential fuzz: seeded SQL must match the oracle bit-for-bit.
if [ -n "$ORACLE" ]; then
    line="$(./zig-out/bin/wins_macho_diff --loader ./zig-out/bin/wins_macho --macho "$SQLITE3" \
        --oracle "$ORACLE" --mode sql --iterations 100 --seed 20261201 :memory: 2>&1 | tail -1)"
    case "$line" in
        MATCHED*) ok "diff-fuzz sql 100 iters: $line" ;;
        *)        bad "diff-fuzz sql: $line" ;;
    esac
else
    echo "SKIP  diff-fuzz (no Linux sqlite3 oracle)"
fi

# 27. CPython 3.12: framework stub re-exec (SETEXEC), flat-namespace extension
#     bundles, guest env store, stdlib breadth, guest OpenSSL from the bottle.
PY="$CORPUS/python@3.12/3.12.12/Frameworks/Python.framework/Versions/3.12/bin/python3.12"
if [ -x "$PY" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" --version 2>/dev/null | head -1)"
    case "$out" in
        "Python 3.12.12"*) ok "python --version: $out" ;;
        *)                 bad "python --version: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'print(6*7)' 2>/dev/null | tail -1)"
    if [ "$out" = "42" ]; then ok "python -c print(6*7)"; else bad "python arith: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import json,hashlib,sqlite3,decimal; print(json.dumps({"a":1}), hashlib.sha256(b"x").hexdigest()[:8], sqlite3.connect(":memory:").execute("select 1+1").fetchone()[0], decimal.Decimal("1.5")*2)' 2>/dev/null | tail -1)"
    if [ "$out" = '{"a": 1} 2d711642 2 3.0' ]; then ok "python stdlib: json/hashlib/sqlite3/decimal"; else bad "python stdlib: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import ssl; v=ssl.OPENSSL_VERSION.split(); print(v[0], v[1])' 2>/dev/null | tail -1)"
    if [ "$out" = "OpenSSL 3.5.4" ]; then ok "python ssl uses bottle OpenSSL $out"; else bad "python ssl: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import subprocess; print(subprocess.run(["echo","hi"],capture_output=True,text=True).stdout.strip())' 2>/dev/null | tail -1)"
    if [ "$out" = "hi" ]; then ok "python subprocess (fork+exec)"; else bad "python subprocess: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import socket; print(socket.gethostname())' 2>/dev/null | tail -1)"
    if [ -n "$out" ]; then ok "python socket gethostname=$out"; else bad "python socket: empty"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import uuid; print(uuid.uuid1().version, uuid.uuid4().version)' 2>/dev/null | tail -1)"
    if [ "$out" = "1 4" ]; then ok "python uuid1/uuid4 ($out)"; else bad "python uuid: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import selectors; print(type(selectors.DefaultSelector()).__name__)' 2>/dev/null | tail -1)"
    if [ "$out" = "KqueueSelector" ]; then ok "python selectors kqueue (stale-fd recovery)"; else bad "python selectors: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import asyncio; print(asyncio.run(asyncio.sleep(0.01, result="async ok")))' 2>/dev/null | tail -1)"
    if [ "$out" = "async ok" ]; then ok "python asyncio event loop"; else bad "python asyncio: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PY" -c 'import multiprocessing as mp
mp.set_start_method("fork")
def sq(x): return x*x
if __name__ == "__main__":
    with mp.Pool(2) as p: print(p.map(sq, [1,2,3]))' 2>/dev/null | tail -1)"
    if [ "$out" = "[1, 4, 9]" ]; then ok "python multiprocessing Pool (fork+sem+shm)"; else bad "python multiprocessing: $out"; fi
else
    echo "SKIP  python (not in corpus)"
fi

# 28. Lua 5.4: a plain C program whose error handling is setjmp/longjmp
#     (luaD_throw) and whose REPL links libedit. Exercises the Darwin jmp_buf
#     shim, the glibc->libedit mapping and libc's stdio/date surface.
LUA="$CORPUS/lua/5.4.7/bin/lua"
if [ -x "$LUA" ]; then
    run_lua() { # name expected_stdout lua_args...
        local name="$1" want_out="$2" out rc err
        shift 2
        set +e
        out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$LUA" "$@" 2>"$TMP/lua.err")"
        rc=$?
        set -e
        err="$(head -3 "$TMP/lua.err" | tr '\n' ' ')"
        if [ "$rc" -eq 0 ] && [ "$out" = "$want_out" ]; then
            ok "lua $name"
        else
            bad "lua $name: rc=$rc out=$out err=$err (want rc=0 out=$want_out)"
        fi
    }
    # The version banner includes a copyright suffix; assert its full first line.
    run_lua "-v" "Lua 5.4.7  Copyright (C) 1994-2024 Lua.org, PUC-Rio" -v
    run_lua "arithmetic" "2" -e 'print(1+1)'
    run_lua "pcall/error (longjmp)" "$(printf 'false\t(command line):1: boom')" -e 'print(pcall(function() error("boom") end))'
    run_lua "coroutine resume/yield" "$(printf 'true\t7')" -e 'local co=coroutine.create(function() coroutine.yield(7) end) print(coroutine.resume(co))'
    run_lua "io.tmpfile write/seek/read" "hi" -e 'local f=io.tmpfile(); f:write("hi"); f:seek("set"); print(f:read("a")); f:close()'
else
    bad "lua missing from corpus"
fi

# 28b. Perl 5.40.1: XS modules through dlopen (@INC baked with the bottle's
#      /usr/local/opt prefix, rewritten into the corpus), eval through
#      setjmp/longjmp, SIGALRM, fork/waitpid, ithreads and Time::HiRes.
PERL="$CORPUS/perl/5.40.1/bin/perl"
if [ -x "$PERL" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -v 2>/dev/null | sed -n 2p)"
    case "$out" in
        "This is perl 5, version 40"*) ok "perl -v: $out" ;;
        *)                             bad "perl -v: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'print 1+1' 2>/dev/null | tail -1)"
    if [ "$out" = "2" ]; then ok "perl -e print 1+1"; else bad "perl arith: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'my $s="hello world"; $s =~ s/world/perl/; print $s' 2>/dev/null | tail -1)"
    if [ "$out" = "hello perl" ]; then ok "perl regex substitution"; else bad "perl regex: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'eval { die "boom" }; print "caught=$@"' 2>/dev/null | head -1)"
    case "$out" in
        "caught=boom at -e line 1."*) ok "perl eval/die (longjmp): $out" ;;
        *)                            bad "perl eval: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e '$SIG{ALRM}=sub{print "alarm"; alarm 0}; alarm 1; sleep 3' 2>/dev/null | tail -1)"
    if [ "$out" = "alarm" ]; then ok "perl SIGALRM handler"; else bad "perl SIGALRM: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'my $p=fork; if(!$p){exit 7} waitpid($p,0); print $?>>8' 2>/dev/null | tail -1)"
    if [ "$out" = "7" ]; then ok "perl fork+waitpid"; else bad "perl fork: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'use JSON::PP; print JSON::PP->new->encode({a=>1})' 2>/dev/null | tail -1)"
    if [ "$out" = '{"a":1}' ]; then ok "perl JSON::PP (XSLoader -> dlopen List::Util)"; else bad "perl JSON::PP: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'use Time::HiRes qw(time sleep); my $t=time; sleep 0.2; my $d=time-$t; print($d>=0.15 && $d<1 ? "slept" : "bad")' 2>/dev/null | tail -1)"
    if [ "$out" = "slept" ]; then ok "perl Time::HiRes sleep"; else bad "perl Time::HiRes: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'use threads; my $t=threads->create(sub{print "thr"}); $t->join' 2>/dev/null | tail -1)"
    if [ "$out" = "thr" ]; then ok "perl ithreads create+join"; else bad "perl threads: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$PERL" -e 'print $^O' 2>/dev/null | tail -1)"
    if [ "$out" = "darwin" ]; then ok "perl \$^O=darwin"; else bad "perl \$^O: $out"; fi
else
    bad "perl missing from corpus"
fi

# 28c. Ruby 3.3.4: cores from CoreFoundation, a dlopen'd bundle (encdb) that
#      must reuse the process's libruby instead of mapping a second copy,
#      fibers, threads, fork, and CommonCrypto streaming digests.
RUBY="$CORPUS/ruby/3.3.4/bin/ruby"
if [ -x "$RUBY" ]; then
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -v 2>/dev/null | head -1)"
    case "$out" in
        "ruby 3.3.4"*) ok "ruby -v: $out" ;;
        *)             bad "ruby -v: $out" ;;
    esac
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'puts 1+1' 2>/dev/null | tail -1)"
    if [ "$out" = "2" ]; then ok "ruby -e puts 1+1"; else bad "ruby arith: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 's="hello world"; puts s.sub("world","ruby")' 2>/dev/null | tail -1)"
    if [ "$out" = "hello ruby" ]; then ok "ruby regex"; else bad "ruby regex: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'begin; raise "boom"; rescue => e; puts "caught #{e.message}"; end' 2>/dev/null | tail -1)"
    if [ "$out" = "caught boom" ]; then ok "ruby begin/rescue"; else bad "ruby rescue: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'require "json"; puts JSON.generate({a:1})' 2>/dev/null | tail -1)"
    if [ "$out" = '{"a":1}' ]; then ok "ruby JSON extension"; else bad "ruby json: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'require "digest"; puts Digest::SHA256.hexdigest("x")[0,8]' 2>/dev/null | tail -1)"
    if [ "$out" = "2d711642" ]; then ok "ruby digest SHA256 (CommonCrypto)"; else bad "ruby digest: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'pid=fork{exit 7}; Process.wait(pid); puts $?.exitstatus' 2>/dev/null | tail -1)"
    if [ "$out" = "7" ]; then ok "ruby fork+wait"; else bad "ruby fork: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 't=Thread.new{print "thr"}; t.join' 2>/dev/null | tail -1)"
    if [ "$out" = "thr" ]; then ok "ruby Thread"; else bad "ruby thread: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'f=Fiber.new{ Fiber.yield 7 }; puts f.resume' 2>/dev/null | tail -1)"
    if [ "$out" = "7" ]; then ok "ruby Fiber"; else bad "ruby fiber: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'puts Time.at(0).utc.strftime("%Y-%m-%d")' 2>/dev/null | tail -1)"
    if [ "$out" = "1970-01-01" ]; then ok "ruby Time"; else bad "ruby time: $out"; fi
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RUBY" -e 'puts RUBY_PLATFORM' 2>/dev/null | tail -1)"
    if [ "$out" = "x86_64-darwin23" ]; then ok "ruby platform"; else bad "ruby platform: $out"; fi
else
    bad "ruby missing from corpus"
fi

# 28d. Node 22.4.0: the first C++ guest. /usr/lib/libc++.1.dylib ships with the
#      macOS SDK, so tools/fetch_real_corpus.sh cross-builds Apple's libc++
#      into the corpus farm and every C++ guest (node, nghttp2) resolves it
#      there like any other bottle dylib.
NODE="$CORPUS/node/22.4.0/bin/node"
if [ -x "$NODE" ]; then
    if [ -f "$CORPUS/lib/libc++.1.dylib" ]; then
        nrun() {
            local code="$1" out rc
            set +e
            out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$NODE" -e "$code" 2>/tmp/wins-node.err)"
            rc=$?
            set -e
            if [ "$rc" -ne 0 ]; then
                printf 'rc=%d %s\n' "$rc" "$(head -2 /tmp/wins-node.err | tr '\n' ' ')"
            else
                printf '%s\n' "$out"
            fi
        }
        out="$(nrun 'console.log(process.version)' | tail -1)"
        if [ "$out" = "v22.4.0" ]; then ok "node -v: $out"; else bad "node -v: $out"; fi
        out="$(nrun 'console.log(1+1)' | tail -1)"
        if [ "$out" = "2" ]; then ok "node console.log(1+1)"; else bad "node arith: $out"; fi
        out="$(nrun 'console.log(JSON.stringify({a:1}))' | tail -1)"
        if [ "$out" = '{"a":1}' ]; then ok "node JSON"; else bad "node JSON: $out"; fi
        out="$(nrun 'const fs=require("fs"); fs.writeFileSync("/tmp/wins-node.txt","hi"); console.log(fs.readFileSync("/tmp/wins-node.txt","utf8"))' | tail -1)"
        if [ "$out" = "hi" ]; then ok "node fs write/read"; else bad "node fs: $out"; fi
        out="$(nrun 'console.log(require("crypto").createHash("sha256").update("x").digest("hex").slice(0,8))' | tail -1)"
        if [ "$out" = "2d711642" ]; then ok "node crypto sha256 (bottle OpenSSL)"; else bad "node crypto: $out"; fi
        out="$(nrun 'console.log(require("os").cpus().length)' | tail -1)"
        case "$out" in
            ''|*[!0-9]*) bad "node os.cpus: $out" ;;
            *) [ "$out" -gt 0 ] && ok "node os.cpus: $out CPUs" || bad "node os.cpus: $out" ;;
        esac
        out="$(nrun 'const os=require("os"); console.log(os.totalmem()>0 && os.freemem()>0 && os.freemem()<os.totalmem())' | tail -1)"
        if [ "$out" = "true" ]; then ok "node os.totalmem/os.freemem"; else bad "node memory info: $out"; fi
        out="$(nrun 'console.log(process.memoryUsage().rss>0)' | tail -1)"
        if [ "$out" = "true" ]; then ok "node process.memoryUsage().rss"; else bad "node rss: $out"; fi
        out="$(nrun 'new Promise(r=>setTimeout(r,10)).then(()=>console.log("promise"))' | tail -1)"
        if [ "$out" = "promise" ]; then ok "node timers/promise"; else bad "node promise: $out"; fi
        out="$(nrun 'const http=require("http"); const s=http.createServer((q,r)=>r.end("pong")); s.listen(0,"127.0.0.1",()=>{const p=s.address().port; http.get("http://127.0.0.1:"+p,r=>{let b="";r.on("data",d=>b+=d);r.on("end",()=>{console.log(b);s.close()})})})' | tail -1)"
        if [ "$out" = "pong" ]; then ok "node http loopback (multi-kqueue)"; else bad "node http: $out"; fi
        if [ "${WINS_MACHO_NET_TESTS:-0}" = "1" ]; then
            out="$(nrun 'const https=require("https"); https.get("https://example.com",r=>{console.log(r.statusCode);r.resume();r.on("end",()=>process.exit(0))}).on("error",e=>console.log("err"))' | tail -1)"
            if [ "$out" = "200" ]; then ok "node https example.com"; else bad "node https: $out"; fi
        fi
    else
        bad "node: libc++.1.dylib missing from corpus (run tools/fetch_real_corpus.sh)"
    fi
else
    bad "node missing from corpus"
fi

echo
# 29. Self-contained fixtures: ObjC runtime, libdispatch, the Foundation
#     subset and statically linked Swift. No bottle needed; the loader ships
#     the framework side. Expected exit code and stdout are both asserted.
set +e
out="$(./zig-out/bin/wins_macho --help 2>/dev/null)"; rc=$?
set -e
case "$out" in
    *"usage: wins_macho"*) if [ "$rc" -eq 0 ]; then ok "--help (rc=$rc)"; else bad "--help: rc=$rc"; fi ;;
    *)                     bad "--help: $out" ;;
esac
set +e
out="$(./zig-out/bin/wins_macho --version 2>/dev/null)"
rc=$?
set -e
case "$out" in
    "wins_macho "*) if [ "$rc" -eq 0 ]; then ok "--version: $out"; else bad "--version: rc=$rc"; fi ;;
    *)              bad "--version: $out" ;;
esac

run_fixture() { # name want_rc want_stdout
    local name="$1" want_rc="$2" want_out="$3" out rc err
    set +e
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$ROOT/fixtures/$name" 2>"$TMP/fx.err")"
    rc=$?
    set -e
    err="$(head -3 "$TMP/fx.err" 2>/dev/null | tr '\n' ' ')"
    if [ "$rc" -eq "$want_rc" ] && [ "$out" = "$want_out" ]; then
        ok "fixture $name: rc=$rc out=${out:-<empty>}"
    else
        bad "fixture $name: rc=$rc out=$out err=$err (want rc=$want_rc out=${want_out:-<empty>})"
    fi
}
run_fixture target_f_objc 45 "objc class=15 instance_scaled=45"
run_fixture target_k_dispatch 0 "dispatch_ok fifo=123 once=1 group=42 apply=15 after=99"
run_fixture target_h_foundation 0 "foundation_ok joined=WINS-MachO csv=one,three dealloc=1"
run_fixture target_g_swift 42 ""
run_fixture target_i_swift_runtime 0 "swift_runtime_ok total=42 deinit=3"
run_fixture target_j_swift_stdlib 0 "swift_stdlib_ok wins-swift: 60 okVal=21"

# 30. cmake 4.4.3 (C++/libc++): --version, -E copy byte-faithful, -P script mode.
CMAKE="$CORPUS/cmake/4.4.3/bin/cmake"
if [ -x "$CMAKE" ]; then
    set +e
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CMAKE" --version)"
    rc=$?
    set -e
    case "$out" in
        *"cmake version 4.4.3"*) ok "cmake --version: 4.4.3" ;;
        *) bad "cmake --version: rc=$rc $out" ;;
    esac
    printf 'contenido-original\n' > "$TMP/cmake_src.txt"
    printf 'file(WRITE "smoke_w.txt" "hello wins\\n")\nfile(READ "smoke_w.txt" c)\nmessage(STATUS "content=[${c}]")\nfile(MD5 "smoke_w.txt" m)\nmessage(STATUS "md5=${m}")\n' > "$TMP/smoke.cmake"
    set +e
    (cd "$TMP" && "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CMAKE" -E copy cmake_src.txt cmake_dst.txt)
    copy_rc=$?
    out="$(cd "$TMP" && "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$CMAKE" -P smoke.cmake 2>&1)"
    script_rc=$?
    set -e
    if [ "$copy_rc" -eq 0 ] && cmp -s "$TMP/cmake_src.txt" "$TMP/cmake_dst.txt"; then
        ok "cmake -E copy: destination byte-identical (copyfile CLONE path)"
    else
        bad "cmake -E copy: rc=$copy_rc or bytes differ"
    fi
    case "$out" in
        *"content=[hello wins"*"md5=413b94cd10f5b16ff1744fe8d40f6d99"*)
            ok "cmake -P: WRITE/READ/MD5 run, md5 matches host" ;;
        *) bad "cmake -P: rc=$script_rc $out" ;;
    esac
else
    bad "cmake missing from corpus"
fi

# 31. ninja 1.13.2 (C++/libc++): --version + one real rule job (spawn/dup2 child).
NINJA="$CORPUS/ninja/1.13.2/bin/ninja"
if [ -x "$NINJA" ]; then
    set +e
    out="$("$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$NINJA" --version)"
    rc=$?
    set -e
    [ "$out" = "1.13.2" ] && ok "ninja --version: $out" || bad "ninja --version: rc=$rc $out"
    printf 'rule say\n  command = echo built-$out > $out\nbuild out1: say\ndefault out1\n' > "$TMP/build.ninja"
    set +e
    out="$(cd "$TMP" && "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$NINJA" -f build.ninja 2>&1)"
    rc=$?
    built="$(cat "$TMP/out1" 2>/dev/null)"
    set -e
    if [ "$rc" -eq 0 ] && [ "$built" = "built-out1" ]; then
        ok "ninja rule executed: out1=built-out1 (posix_spawn child, pselect loop)"
    else
        bad "ninja build: rc=$rc out=$built log=$out"
    fi
else
    bad "ninja missing from corpus"
fi

# 32. 7-Zip 26.02 (C++/libc++): archive roundtrip create + verify (LZMA2).
SEVENZIP="$CORPUS/sevenzip/26.02/bin/7zz"
if [ -x "$SEVENZIP" ]; then
    printf 'contenido-original\n' > "$TMP/7z_src.txt"
    set +e
    a_out="$(cd "$TMP" && "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$SEVENZIP" a -bd roundtrip.7z 7z_src.txt 2>&1)"
    a_rc=$?
    t_out="$(cd "$TMP" && "$LOADER" --quiet --no-evidence --lib-dir "$CORPUS/lib" "$SEVENZIP" t -bd roundtrip.7z 2>&1)"
    t_rc=$?
    set -e
    case "$a_out" in
        *"Everything is Ok"*) ok "7zz a: archive created (LZMA2)" ;;
        *) bad "7zz a: rc=$a_rc $a_out" ;;
    esac
    case "$t_out" in
        *"Everything is Ok"*) ok "7zz t: archive verified" ;;
        *) bad "7zz t: rc=$t_rc $t_out" ;;
    esac
else
    bad "7zz missing from corpus"
fi

# 33. Darwin ABI conformance suite: each tests/abi program asserts struct
#     layouts, constants and loader semantics (errno, signals+siginfo, jmp_buf,
#     sockets/kqueue, sysctl/mounts/rusage, dlopen+dladdr). Built on demand with
#     zig cc; no bottle corpus needed. Then the dyld resolution fixtures.
ABI="$ROOT/zig-out/abi-suite"
if [ ! -x "$ABI/abi_stat" ]; then
    "$ROOT/tools/build_abi_suite.sh" >/dev/null 2>&1 || true
fi
if [ -x "$ABI/abi_stat" ]; then
    for prog in abi_stat abi_errno abi_signal abi_jmp abi_socket abi_sysctl; do
        set +e
        out="$("$LOADER" --quiet --no-evidence "$ABI/$prog" 2>&1)"
        rc=$?
        set -e
        if [ "$rc" -eq 0 ]; then
            ok "abi $prog: ${out##*$'\n'}"
        else
            bad "abi $prog: rc=$rc $out"
        fi
    done
    set +e
    out="$("$LOADER" --quiet --no-evidence "$ABI/abi_dlopen" "$ABI/libabi.dylib" 2>&1)"
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then ok "abi abi_dlopen: ${out##*$'\n'}"; else bad "abi abi_dlopen: rc=$rc $out"; fi

    check_dyld() { # label expected binary
        local label="$1" want="$2" file="$3" out rc
        set +e
        out="$("$LOADER" --quiet --no-evidence "$file" 2>&1)"
        rc=$?
        set -e
        if [ "$rc" -eq 0 ] && [ "$out" = "$want" ]; then
            ok "dyld $label: $out"
        else
            bad "dyld $label: rc=$rc out=$out (want $want)"
        fi
    }
    check_dyld "rpath precedence" "pick=10" "$ABI/dyld/rp/host"
    check_dyld "rpath order matters" "pick=20" "$ABI/dyld/rp/host_rev"
    check_dyld "two-level namespace beats a flat interposer" "a=1" "$ABI/dyld/two/host"
    check_dyld "weak import binds 0 when absent" "weak=-1" "$ABI/dyld/weak"

    # DYLD_LIBRARY_PATH / DYLD_FALLBACK_LIBRARY_PATH: a leaf install name that
    # only the guest environment can locate.
    run_env() { # label want env...
        local label="$1" want="$2" out rc
        shift 2
        local args=()
        local kv
        for kv in "$@"; do args+=(--env "$kv"); done
        set +e
        out="$("$LOADER" --quiet --no-evidence "${args[@]}" "$ABI/dyld/env/host" 2>/dev/null)"
        rc=$?
        set -e
        if [ "$rc" -eq 0 ] && [ "$out" = "$want" ]; then
            ok "dyld $label: $out"
        else
            bad "dyld $label: rc=$rc out=$out (want $want)"
        fi
    }
    run_env "DYLD_LIBRARY_PATH" "pick=20" "DYLD_LIBRARY_PATH=$ABI/dyld/env/b"
    run_env "DYLD_FALLBACK_LIBRARY_PATH" "pick=30" "DYLD_FALLBACK_LIBRARY_PATH=$ABI/dyld/env/c"

    set +e
    err="$("$LOADER" --quiet --no-evidence "$ABI/dyld/env/host" 2>&1 >/dev/null)"
    rc=$?
    set -e
    case "$err" in
        *MISSING_DYLIB*) [ "$rc" -ne 0 ] && ok "dyld without DYLD_LIBRARY_PATH: unresolved (rc=$rc)" || bad "dyld negative control: rc=$rc" ;;
        *)               bad "dyld without DYLD_LIBRARY_PATH: rc=$rc err=$err" ;;
    esac

    set +e
    out="$("$LOADER" --quiet --no-evidence --env "DYLD_LIBRARY_PATH=$ABI/dyld/env/a" --env DYLD_PRINT_LIBRARIES=1 "$ABI/dyld/env/host" 2>&1)"
    rc=$?
    set -e
    case "$out" in
        *"[dyld] libpick.dylib ->"*"pick=10"*) ok "dyld DYLD_PRINT_LIBRARIES" ;;
        *) bad "dyld DYLD_PRINT_LIBRARIES: rc=$rc $out" ;;
    esac
else
    bad "abi suite: build failed (zig cc -target x86_64-macos-none)"
fi

echo
if [ "$fails" -ne 0 ]; then echo "GATE FAILED ($fails)"; exit 1; fi
echo "GATE PASSED"
