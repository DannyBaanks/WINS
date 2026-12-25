#!/usr/bin/env bash
# Debug a guest crash under wins_macho with lldb.
#
# gdb cannot run the loader (it hangs before entry), but lldb can. This script
# captures the crash registers, a static's memory and the guest frame chain for
# ripgrep's flag-map crash. Offsets are rg 14.1.0 specific.
#
# Usage: tools/debug_guest_lldb.sh [corpus-prefix]
set -euo pipefail
cd "$(dirname "$0")/.."
CORPUS="$(realpath "${1:-zig-out/real-corpus}")"
RG="$CORPUS/ripgrep/14.1.0/bin/rg"
[ -x "$RG" ] || { echo "missing $RG (run tools/fetch_real_corpus.sh)" >&2; exit 2; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/lldb.cmd" <<'LLDB'
run
register read rax rbx rcx rdx rsi rdi r13
memory read -s8 -fx -c10 "($rip - 0xd275c + 0x4302f0)"
bt 10
quit
LLDB
exec lldb --batch -s "$TMP/lldb.cmd" -- ./zig-out/bin/wins_macho \
    --quiet --no-evidence --lib-dir "$CORPUS/lib" "$RG" --help
