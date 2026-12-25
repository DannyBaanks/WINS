#!/usr/bin/env bash
# Fetch the pinned macOS x86_64 (Sonoma, amd64) Homebrew bottles used as the
# WINS-MachO real-world corpus. Nothing proprietary is vendored in the repo:
# this script reconstructs the exact bytes (SHA-256 pinned) from public GHCR.
#
# Usage: tools/fetch_real_corpus.sh [prefix]
#   prefix defaults to zig-out/real-corpus (inside the build dir, gitignored).
#   Keeping it relative is deliberate: evidence then records portable paths.
#
# Layout produced:
#   <prefix>/<formula>/<version>/...        extracted bottles
#   <prefix>/lib/*.dylib                    symlink farm (one --lib-dir for the loader)
#
# Provenance: every layer digest below is the OCI layer of
# ghcr.io/homebrew/core/<formula> for the tag "<ref>.sonoma" (darwin/amd64).
set -euo pipefail

cd "$(dirname "$0")/.."
PREFIX="${1:-zig-out/real-corpus}"
mkdir -p "$PREFIX"

ghcr_token() {
    curl -fsS "https://ghcr.io/token?scope=repository:homebrew/core/$1:pull&service=ghcr.io" |
        python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])'
}

# formula|ref|layer-sha256|tarball name
BOTTLES=(
    "sqlite|3.46.0.sonoma|f5991da95d03429faaa777f0475959b8b2ae11a46e47b4d013e8e428443c1ea9|sqlite-3.46.0.sonoma.tar.gz"
    "tree|2.3.2.sonoma|0d8db41e5e26a0ffd2b7b0df8a8e0dd43a24f458ed34e2bf16352271066fcd74|tree-2.3.2.sonoma.tar.gz"
    "oniguruma|6.9.10.sonoma|174fa500f45c9421915e22c34f51abc2849cbce2c05b64f013e4949bf2edd7e0|oniguruma-6.9.10.sonoma.tar.gz"
    "jq|1.7.1.sonoma|b68d33a5e3c79a0f457d96de1ad1f200c05314f5fea9244d712847c92032b5f7|jq-1.7.1.sonoma.tar.gz"
    "ripgrep|14.1.0.sonoma|35ee71e72b612f0cc7748ff0e58b4cdfeec0693c83df6f553d9be1160cc7ba74|ripgrep-14.1.0.sonoma.tar.gz"
    "curl|8.8.0.sonoma|f658e4e63d62acf2d42b63393291ba780e693e994c54a26b1df5de61a2b874ca|curl-8.8.0.sonoma.tar.gz"
    "wget|1.24.5.sonoma|034528edb247df85f90997aca6a51ddb988a880af6bb571b8473de1702a887af|wget-1.24.5.sonoma.tar.gz"
    "less|661.sonoma|d02a9931e1d951074b1cd9c3ca54f974e67a0153c78764f913246712c188dd2a|less-661.sonoma.tar.gz"
    "gzip|1.13.sonoma|9ff2ea3868d2d3841cc503217762ead7418a2ba798afec54acb075af2e20945e|gzip-1.13.sonoma.tar.gz"
    "zstd|1.5.6.sonoma|09953f22fd56bc85e0d7ceac8de7e35ed622f3affe78dd782154e5e21623037b|zstd-1.5.6.sonoma.tar.gz"
    "nano|8.0.sonoma|b6742b64675f000c999755604e57af1e36eb316986df5595d50a2559612efc87|nano-8.0.sonoma.tar.gz"
    "gettext|0.22.5.sonoma|13492dddf82cad8dcb20d1c6375138a0712ce8e3c25b612256672446175c9727|gettext-0.22.5.sonoma.tar.gz"
    "ncurses|6.5.sonoma|eb22b3753261f99aa36f5d9e1511a0bca5ea70cd645f7068af2ac5514aafd6a7|ncurses-6.5.sonoma.tar.gz"
    "pcre2|10.44.sonoma|c39e89e49f9ab7a8b5ae5efcdd38b27df9003e62a045b336117041da939d3136|pcre2-10.44.sonoma.tar.gz"
    "libnghttp2|1.65.0.sonoma|523994aa28f56be6c23161889273d48ce9a964acfe3517768c41cf46359e27e8|libnghttp2-1.65.0.sonoma.tar.gz"
    "rtmpdump|2.6.sonoma.1|89c063d3d0b8bb6d8a63c5cc47a3ace403dee9c99bd3d10e3c1e8efd58ee3bb3|rtmpdump-2.6.sonoma.1.tar.gz"
    "brotli|1.1.0.monterey|cf6f8a635958840ef85cae1464250454cb37fc15a84e74d3d8e3d16e578c146f|brotli-1.1.0.monterey.tar.gz"
    "git|2.45.0.sonoma|4871314d2c6eff247f82c3d792487b69d66398f34e022cee96d8feca6031889b|git-2.45.0.sonoma.tar.gz"
    "openssl/3|3.5.4.sonoma|65fc3dcb782c5a053442ecb99c25f0a0b3ea27a6572bddb968d762fd876db516|openssl-3.5.4.sonoma.tar.gz"
    "gh|2.53.0.sonoma|e3c6a77e05d868feedbc328f13c6d22a10f1cdc457b6a1c37494b8140897e26b|gh-2.53.0.sonoma.tar.gz"
    "coreutils|9.11.sonoma|8b7880f72dbbcebbeb2205dcd89c1b080c37348f4b88c0bae97ba27d7cd8ff9f|coreutils-9.11.sonoma.tar.gz"
    "python/3.12|3.12.12.sonoma|e0c7ced51385e5775e1026da4a75d79496e6a7837b9f443ecd4849744dc871d3|python-3.12.12.sonoma.tar.gz"
    "mpdecimal|4.0.1.sonoma|bc8fdd21107bda1c93c82f90f4adad05b85d6b7d175df10d0d566a23a7fd5ab5|mpdecimal-4.0.1.sonoma.tar.gz"
    "lua|5.4.7.sonoma|e683482576a98b94e06c2049e874da06b2fe6a27fd6ad1076d280af7c8f9ad8d|lua-5.4.7.sonoma.tar.gz"
    "perl|5.40.1.sonoma|a9f24675258f611a4ef8be7168d9919e9830edd5754385ea15804713d4971458|perl-5.40.1.sonoma.tar.gz"
    "ruby|3.3.4.sonoma|7eed0e55b0e8bc34828fcd31b3d06d13322bfefd88a2f4bc3b00d8ad1f85e4dc|ruby-3.3.4.sonoma.tar.gz"
    "node|22.4.0.sonoma|4df40c3074ac6bbfb0f07b656eda5cc31d9e8b0a46500d84232b6497bfa5cbae|node-22.4.0.sonoma.tar.gz"
    # Node 22.4.0 target: its bottles are pinned, but it is not runnable yet
    # (the loader has no Apple libc++). See docs/GAP_2026-12-02.md.
    # Node 22.4.0 links c-ares as well.
    "c-ares|1.34.1.sonoma|e6ec6ba976280323c5201481ca2fcc9e8535203d0172726e3220e212a3e8e00e|c-ares-1.34.1.sonoma.tar.gz"
    "libuv|1.48.0.sonoma|06b2dfb049b8962aab284b4e79f6c930a511a6d91e70055e3ee2ac8c53a36109|libuv-1.48.0.sonoma.tar.gz"
    "icu4c|74.2.sonoma|ac4fb9cc76372d8ad8dff5c740ff2b5b6287a5303de625dd865e7afccbfd6b70|icu4c-74.2.sonoma.tar.gz"
    # C++ tooling bottles (2026-12-07): cmake, ninja, sevenzip. They link the
    # corpus libc++.1.dylib + libSystem and bring no dylibs of their own.
    # See docs/GAP_2026-12-02.md.
    "cmake|4.4.3.sonoma|f4176e173808ea4a59acb6182ec5bbb0be6fe3e452dbdfd0f8303a6377b13fee|cmake-4.4.3.sonoma.tar.gz"
    "ninja|1.13.2.sonoma|42222a304bd2a7d74e0af1479932821f4edb8855af4d0a89e2c0841e9a807b7c|ninja-1.13.2.sonoma.tar.gz"
    "sevenzip|26.02.sonoma|3dcc8bc8baae8201e908ccaf34a08bd406b7bcc29f6adf798f8c0c2a45c2cdb4|sevenzip-26.02.sonoma.tar.gz"
)

fetch_layer() { # formula digest-hex outfile
    local repo="$1" digest="$2" out="$3"
    local want="${digest#sha256:}"
    if [ -f "$out" ] && [ "$(sha256sum "$out" | cut -d' ' -f1)" = "$want" ]; then
        echo "already present: $out"
        return
    fi
    echo "fetching $repo layer sha256:${want:0:12}..."
    local token
    token="$(ghcr_token "$repo")"
    curl -fsSL -H "Authorization: Bearer $token" \
        "https://ghcr.io/v2/homebrew/core/$repo/blobs/sha256:$want" -o "$out"
    local got
    got="$(sha256sum "$out" | cut -d' ' -f1)"
    [ "$got" = "$want" ] || { echo "sha256 mismatch for $out: $got != $want" >&2; exit 1; }
}

for entry in "${BOTTLES[@]}"; do
    IFS='|' read -r formula ref digest tarball <<<"$entry"
    fetch_layer "$formula" "sha256:$digest" "$PREFIX/$tarball"
    tar -xzf "$PREFIX/$tarball" -C "$PREFIX"
done

# Homebrew prefix layout: <prefix>/opt/<formula> -> <formula>/<version>.
# Bottles reference @@HOMEBREW_PREFIX@@/opt/<formula>/... (perl does for
# libperl.dylib); the loader rewrites the placeholder to this prefix, so the
# opt farm makes those install names resolve without a real Cellar.
rm -rf "$PREFIX/opt"
mkdir -p "$PREFIX/opt"
shopt -s nullglob
for d in "$PREFIX"/*/*/; do
    formula="$(basename "$(dirname "$d")")"
    ln -sfn "$(realpath "$d")" "$PREFIX/opt/$formula"
done
shopt -u nullglob

# Symlink farm: one --lib-dir for every bottle dylib. Absolute targets so the
# links keep working from any cwd.
rm -rf "$PREFIX/lib"
mkdir -p "$PREFIX/lib"
shopt -s nullglob
for f in "$PREFIX"/*/*/lib/*.dylib; do
    ln -sfn "$(realpath "$f")" "$PREFIX/lib/$(basename "$f")"
done
shopt -u nullglob

# /usr/lib/libc++.1.dylib ships with the macOS SDK, not with any bottle, so it
# is cross-built once from Apple's sources (Zig + a sparse clone) straight into
# the farm. Every C++ guest (node, the nghttp2 tools) resolves it there.
if [ ! -f "$PREFIX/lib/libc++.1.dylib" ]; then
    echo "building libc++.1.dylib (first run: sparse clone of apple/llvm-project)..."
    "$(dirname "$0")/build_libcxx_darwin.sh" "$PREFIX/lib"
fi

check() { # path expected-sha
    local got
    got="$(sha256sum "$1" | cut -d' ' -f1)"
    if [ "$got" = "$2" ]; then echo "ok  $1"; else echo "BAD $1 ($got != $2)" >&2; return 1; fi
}

check "$PREFIX/sqlite/3.46.0/bin/sqlite3"       4fe9e9b3b69e4b5dad1a70777a21f426d64c3db00b96e5d678ddc656949b29cf
check "$PREFIX/tree/2.3.2/bin/tree"             a09ca6fad069d53e93cb2aa81ec38bebfb81bbb0a2a29817ceb187368d69f374
check "$PREFIX/jq/1.7.1/bin/jq"                 4ee82f7c9f9c436781d15d1045f34ae79d63f45a624baeac71a9f42390ee4eda
check "$PREFIX/ripgrep/14.1.0/bin/rg"           eff27241c79a9dfaf0006969fc7f5cea9f20810f7bb43e8b07ff4baee94fe7cf
check "$PREFIX/curl/8.8.0/bin/curl"             6eea133a80bc63140f55af372c400bf3e8512b3a194903a0533e8f56a291d110
check "$PREFIX/wget/1.24.5/bin/wget"            a1857a78de69b58560bfa4092ebb22f48231539ebb7fc37ace09ea42fe61e352
check "$PREFIX/less/661/bin/less"               277dbbd3abe957cce30d86788576260e74d68ccafee6a53e37b8a93f91fe7560
check "$PREFIX/gzip/1.13/bin/gzip"              6298f937034ef73818cbfc4c334443856fd9b18b62adc05e2ec6e12588ef0bf4
check "$PREFIX/zstd/1.5.6/bin/zstd"             926d59bb471af9e303b2fa9f6c699cdf7f4b75fb4f411e028e7665db67546969
check "$PREFIX/nano/8.0/bin/nano"               6bc8ac84fd2214e471b35b2841a14b579cffc50de29dd845ef6192449515c635
check "$PREFIX/oniguruma/6.9.10/lib/libonig.5.dylib" e898e333cf018142538a787f543f52f2ff0436f2288fa4c977802ba9f34e4e68
check "$PREFIX/gettext/0.22.5/lib/libintl.8.dylib" dcaf63ff7ffb4124cb3f692e7f558264805d6a1b9c694b5a442d12132a503ac3
check "$PREFIX/ncurses/6.5/lib/libncursesw.6.dylib" 105305356e1dfcec28c8b959871c92be661f92f734c709f2ed5b0d6e0ae5eea5
check "$PREFIX/pcre2/10.44/lib/libpcre2-8.0.dylib" b9646bbfa32b5191320abbe50a5158a61a27ea5eed5b518192a834783f44334a
check "$PREFIX/libnghttp2/1.65.0/lib/libnghttp2.14.dylib" be1c2f4eed06fc34b0f9cfe98ea08b5938a8fadf36c6364bd30b4a5d955f3f25
check "$PREFIX/rtmpdump/2.6/lib/librtmp.1.dylib" 537259805d614e63570596ade17ca44a56cf6acd39ea1d5db66274d061e256af
check "$PREFIX/brotli/1.1.0/lib/libbrotlienc.1.dylib" 57c308302722064d2dbf80a5bb8be3f8bc1a683aa3818ba42b628bbb54323b9d
check "$PREFIX/git/2.45.0/bin/git"               9c55eb2c586cfcb2677f5427fdb23ab338dc53dff37a9342b16ab248140d42a7
check "$PREFIX/openssl@3/3.5.4/bin/openssl" 64710972880ef63da3e2e26e5a14e2ea989473eae651ef03129d15acb92ab4aa
check "$PREFIX/gh/2.53.0/bin/gh"        9ee8fe3ef73d541b9b00a054f8b019bd359594f3954da2f124d7a27387b7bcd1
check "$PREFIX/coreutils/9.11/bin/gls"        7e5135155ed9fcdeaa8a7b62f24337ee05fd7b936ef81308891530ac97023b5c
check "$PREFIX/coreutils/9.11/bin/gcat"       8ac53bc707a2002be802e5bdb2e9966604149648ace6271075ac97c5bfdc861e
check "$PREFIX/coreutils/9.11/bin/gsha256sum" 92ccbe44588d9a74411a8a9af33ec6a75beeb70549491db370084ac2de5487cd
check "$PREFIX/python@3.12/3.12.12/Frameworks/Python.framework/Versions/3.12/bin/python3.12" c98763a0a326c3f2bfaac430dcc15037bc893b7eb763c335e5f8ef121f21183e
check "$PREFIX/mpdecimal/4.0.1/lib/libmpdec.4.dylib" 8116b688dc447e8fe851d9b1a2a8f82d9d5974a17cc2d648e92bea1bc6ee5de3
check "$PREFIX/lua/5.4.7/bin/lua"              4bd147d4c557de3159716c1f78e54b5b11217d45844cd18576366db86e2f31d9
check "$PREFIX/lua/5.4.7/lib/liblua.5.4.7.dylib" ea18486c2f8ace923950c6e52cdc1d6fc47e3b22053f6f6c097fea07f80e2d69
check "$PREFIX/perl/5.40.1/bin/perl"            a3cf78b449997ef014a98828635a35daf3f2cae4f597e7b1fc417589272efdd0
check "$PREFIX/perl/5.40.1/lib/perl5/5.40/darwin-thread-multi-2level/CORE/libperl.dylib" f8e443295749641dbfcdb3c11e6357cbdead231a0a762fe01182510c04be4236
check "$PREFIX/ruby/3.3.4/bin/ruby"              3c46b7efa669ba0ee0cf01800db80d3a67b35a697d5d9c56c036a65a15668b6a
check "$PREFIX/ruby/3.3.4/lib/libruby.3.3.dylib" 5ca2a1cdc8abbdb6e1fe99aa2b2807bbcceceabc13aea0cb7610bf3323a98066
check "$PREFIX/c-ares/1.34.1/lib/libcares.2.19.1.dylib" e089762780e6485535d44b696542028183a69fb712a66e9e55191acdcc59f81f
check "$PREFIX/cmake/4.4.3/bin/cmake"      3102552023f4b9387e23c9951fd61c10029803d46db52ba65f78cee31c908d8b
check "$PREFIX/ninja/1.13.2/bin/ninja"     6fbec0883683f3f0b65688ed59b2215421e2c831d6e84e3c11d8f660fe472b11
check "$PREFIX/sevenzip/26.02/bin/7zz"     845a36d230b9fc94997b343ca1faff8b732d8a5abf64be61072bd58c8b7e5cd6

echo
echo "corpus ready under $PREFIX"
echo "  loader flag: --lib-dir $PREFIX/lib"
