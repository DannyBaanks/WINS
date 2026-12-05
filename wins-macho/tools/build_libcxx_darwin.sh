#!/usr/bin/env bash
# Cross-build a Darwin libc++.1.dylib from Apple's LLVM libcxx/libcxxabi
# sources, using Zig's clang. This is what lets Homebrew C++ bottles (node,
# nghttp, ...) resolve /usr/lib/libc++.1.dylib, which ships with the macOS SDK
# and not with any bottle.
#
# The dylib is deliberately NOT part of the corpus: a few weak symbols stay
# local (std::bad_array_new_length) and break guests that need them exported.
# Pass it as an extra --lib-dir ahead of the corpus lib dir.
#
# Usage: tools/build_libcxx_darwin.sh [out-dir]   (default: zig-out/libcxx)
#   LIBCXX_BRANCH  apple/llvm-project branch (default stable/20240123)
#   LIBCXX_SRC     clone location (default zig-out/apple-llvm-project)
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="$(realpath -m "${1:-zig-out/libcxx}")"
BRANCH="${LIBCXX_BRANCH:-stable/20240123}"
SRC="${LIBCXX_SRC:-zig-out/apple-llvm-project}"
ZIG="${ZIG:-zig}"

if [ ! -d "$SRC/libcxx" ]; then
    rm -rf "$SRC"
    git clone --depth 1 --filter=blob:none --sparse -b "$BRANCH" \
        https://github.com/apple/llvm-project "$SRC"
    ( cd "$SRC" && git sparse-checkout set libcxx libcxxabi )
fi

cat > "$SRC/libcxx/include/__config_site" <<'C'
#ifndef _LIBCPP___CONFIG_SITE
#define _LIBCPP___CONFIG_SITE
#define _LIBCPP_ABI_VERSION 1
#define _LIBCPP_ABI_NAMESPACE __1
#define _LIBCPP_HAS_THREAD_API_PTHREAD
#define _LIBCPP_TYPEINFO_COMPARISON_IMPLEMENTATION 2
#define _LIBCPP_HAS_NO_STD_MODULES
#define _LIBCPP_HAS_NO_TIME_ZONE_DATABASE
#define _LIBCPP_PSTL_CPU_BACKEND_SERIAL
#define _LIBCPP_HARDENING_MODE_DEFAULT (1 << 1)
#endif
C
cp "$SRC/libcxx/vendor/llvm/default_assertion_handler.in" "$SRC/libcxx/include/__assertion_handler"

ZIG_LIB="$("$ZIG" env | sed -n 's/.*lib_dir *= *"\(.*\)".*/\1/p' | head -1)"
[ -n "$ZIG_LIB" ] || { echo "cannot read zig lib_dir from 'zig env'" >&2; exit 1; }
OBJ="$(mktemp -d)"
trap 'rm -rf "$OBJ"' EXIT

cd "$SRC"
: > "$OBJ/list.txt"
for f in $(find libcxx/src -name '*.cpp' | grep -v '/support/win32/'); do
    b="libcxx_$(echo "$f" | sed 's|libcxx/src/||; s|/|_|g; s|\.cpp$||')"
    echo "$f|$b|libcxx" >> "$OBJ/list.txt"
done
for f in $(find libcxxabi/src -name '*.cpp'); do
    b="abi_$(basename "$f" .cpp)"
    echo "$f|$b|abi" >> "$OBJ/list.txt"
done

cat > "$OBJ/build_one.sh" <<'C'
#!/usr/bin/env bash
set -e
ZIG_LIB="$1"; src="$2"; out="$3"; kind="$4"
DEFS="-D_LIBCPP_ABI_VERSION=1 -D_LIBCPP_ABI_NAMESPACE=__1"
STD="-std=c++20"
if [ "$kind" = "abi" ]; then
    DEFS="$DEFS -D_LIBCXXABI_BUILDING_LIBRARY -D_LIBCPP_ENABLE_CXX17_REMOVED_UNEXPECTED_FUNCTIONS"
else
    DEFS="$DEFS -D_LIBCPP_BUILDING_LIBRARY"
fi
exec zig c++ -target x86_64-macos -nostdinc -nostdinc++ $STD -O1 -fPIC \
    -fvisibility=default $DEFS \
    -I libcxx/include -I libcxxabi/include -I libcxx/src \
    -isystem "$ZIG_LIB/libc/include/any-darwin-any" -c "$src" -o "$out"
C
chmod +x "$OBJ/build_one.sh"
running=0
while IFS='|' read -r src base kind; do
    "$OBJ/build_one.sh" "$ZIG_LIB" "$src" "$OBJ/$base.o" "$kind" >/dev/null 2>&1 &
    running=$((running + 1))
    if [ "$running" -ge 8 ]; then wait; running=0; fi
done < "$OBJ/list.txt"
wait

# libc++abi expects libSystem's __tlv_atexit at run time.
cat > "$OBJ/thread_atexit.c" <<'C'
extern int __tlv_atexit(void (*dtor)(void *), void *obj);
int __cxa_thread_atexit_impl(void (*dtor)(void *), void *obj, void *dso) {
    (void)dso;
    return __tlv_atexit(dtor, obj);
}
C
zig cc -target x86_64-macos -c -o "$OBJ/thread_atexit.o" "$OBJ/thread_atexit.c"

# libc++/libc++abi both define these; keep libc++'s constructors and
# libc++abi's terminate/new_handler.
rm -f "$OBJ"/abi_stdlib_exception.o "$OBJ"/abi_stdlib_typeinfo.o \
      "$OBJ"/abi_stdlib_stdexcept.o "$OBJ"/abi_cxa_noexception.o \
      "$OBJ"/libcxx_exception.o "$OBJ"/libcxx_new_handler.o
find "$OBJ" -name '*.o' -size 0 -delete

mkdir -p "$OUT"
zig c++ -target x86_64-macos -dynamiclib \
    -Wl,-install_name,/usr/lib/libc++.1.dylib \
    -Wl,-undefined,dynamic_lookup \
    -o "$OUT/libc++.1.dylib" "$OBJ"/*.o
echo "libc++.1.dylib -> $OUT/libc++.1.dylib"
