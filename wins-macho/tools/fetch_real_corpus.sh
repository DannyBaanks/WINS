#!/usr/bin/env bash
# Fetch the pinned macOS x86_64 (Sonoma, amd64) Homebrew bottles used as the
# WINS-MachO "real-world" corpus. Nothing proprietary is vendored in the repo:
# this script reconstructs the exact bytes (SHA-256 pinned) from public GHCR.
#
# Usage: tools/fetch_real_corpus.sh [prefix]
#   prefix defaults to zig-out/real-corpus (inside the build dir, gitignored).
#   Keeping it relative is deliberate: evidence then records portable paths.
#
# Provenance (all blobs are OCI layers of ghcr.io/homebrew/core/<formula>):
#   sqlite 3.46.0  bottle tag 3.46.0.sonoma  layer sha256:f5991da9...c1ea9
#   tree   2.3.2   bottle tag 2.3.2.sonoma   layer sha256:0d8db41e...fcd74
set -euo pipefail

cd "$(dirname "$0")/.."
PREFIX="${1:-zig-out/real-corpus}"
mkdir -p "$PREFIX"

ghcr_token() {
    curl -fsS "https://ghcr.io/token?scope=repository:homebrew/core/$1:pull&service=ghcr.io" |
        python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])'
}

fetch_layer() { # repo digest outfile expected_sha256
    local repo="$1" digest="$2" out="$3" want="$4"
    if [ -f "$out" ] && [ "$(sha256sum "$out" | cut -d' ' -f1)" = "$want" ]; then
        echo "already present: $out"
        return
    fi
    echo "fetching $repo layer ${digest:0:19}..."
    local token
    token="$(ghcr_token "$repo")"
    curl -fsSL -H "Authorization: Bearer $token" \
        "https://ghcr.io/v2/homebrew/core/$repo/blobs/$digest" -o "$out"
    local got
    got="$(sha256sum "$out" | cut -d' ' -f1)"
    [ "$got" = "$want" ] || { echo "sha256 mismatch for $out: $got != $want" >&2; exit 1; }
}

fetch_layer sqlite \
    sha256:f5991da95d03429faaa777f0475959b8b2ae11a46e47b4d013e8e428443c1ea9 \
    "$PREFIX/sqlite-3.46.0.sonoma.tar.gz" \
    f5991da95d03429faaa777f0475959b8b2ae11a46e47b4d013e8e428443c1ea9
fetch_layer tree \
    sha256:0d8db41e5e26a0ffd2b7b0df8a8e0dd43a24f458ed34e2bf16352271066fcd74 \
    "$PREFIX/tree-2.3.2.sonoma.tar.gz" \
    0d8db41e5e26a0ffd2b7b0df8a8e0dd43a24f458ed34e2bf16352271066fcd74

tar -xzf "$PREFIX/sqlite-3.46.0.sonoma.tar.gz" -C "$PREFIX"
tar -xzf "$PREFIX/tree-2.3.2.sonoma.tar.gz" -C "$PREFIX"

SQLITE3="$PREFIX/sqlite/3.46.0/bin/sqlite3"
TREE="$PREFIX/tree/2.3.2/bin/tree"

check() { # path expected
    local got
    got="$(sha256sum "$1" | cut -d' ' -f1)"
    if [ "$got" = "$2" ]; then echo "ok  $1  $got"; else echo "BAD $1  $got != $2" >&2; return 1; fi
}

check "$SQLITE3" 4fe9e9b3b69e4b5dad1a70777a21f426d64c3db00b96e5d678ddc656949b29cf
check "$TREE" a09ca6fad069d53e93cb2aa81ec38bebfb81bbb0a2a29817ceb187368d69f374

echo
echo "corpus ready under $PREFIX"
echo "  $SQLITE3   (SQLite 3.46.0 CLI, macOS 14.4 / clang 15.3)"
echo "  $TREE      (tree 2.3.2, macOS Sonoma)"
