#!/usr/bin/env bash
# Build the Darwin ABI conformance suite with the cross compiler the gate
# already uses (zig cc). Nothing is committed: the gate builds it on demand.
#
# Each tests/abi/*.c is a self-contained program that asserts Darwin x86_64
# struct layouts, constants and loader semantics (errno, signals, jmp_buf,
# sockets/kqueue, sysctl/mounts, dlopen/dladdr). Exit 0 == all checks passed.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-zig-out/abi-suite}"
CC=(zig cc -target x86_64-macos-none -O1)
rm -rf "$OUT"
mkdir -p "$OUT"

for src in tests/abi/*.c; do
    name="$(basename "$src" .c)"
    "${CC[@]}" -o "$OUT/$name" "$src"
done

# Helper dylib for the dlopen/dladdr probe.
cat > "$OUT/libabi.c" <<'C'
int abi_add(int a, int b) { return a + b; }
const char *abi_name(void) { return "abi-dylib"; }
C
"${CC[@]}" -dynamiclib -install_name @rpath/libabi.dylib -o "$OUT/libabi.dylib" "$OUT/libabi.c"

# dyld resolution fixtures: @rpath precedence, two-level namespace vs a flat
# interposer, and a weak import (bound to 0 when absent, like dyld).
DY="$OUT/dyld"
mkdir -p "$DY/rp/rp1" "$DY/rp/rp2" "$DY/two"
"${CC[@]}" -dynamiclib -install_name @rpath/libpick.dylib -DABI_PICK_VALUE=10 -o "$DY/rp/rp1/libpick.dylib" tests/dyld/pick.c
"${CC[@]}" -dynamiclib -install_name @rpath/libpick.dylib -DABI_PICK_VALUE=20 -o "$DY/rp/rp2/libpick.dylib" tests/dyld/pick.c
"${CC[@]}" -o "$DY/rp/host" tests/dyld/use_pick.c -L "$DY/rp/rp1" -lpick \
    -Wl,-rpath,@executable_path/rp1 -Wl,-rpath,@executable_path/rp2
"${CC[@]}" -o "$DY/rp/host_rev" tests/dyld/use_pick.c -L "$DY/rp/rp2" -lpick \
    -Wl,-rpath,@executable_path/rp2 -Wl,-rpath,@executable_path/rp1

"${CC[@]}" -dynamiclib -install_name @rpath/libC.dylib -o "$DY/two/libC.dylib" tests/dyld/helper_c.c
"${CC[@]}" -dynamiclib -install_name @rpath/libB.dylib -o "$DY/two/libB.dylib" tests/dyld/helper_b.c
"${CC[@]}" -dynamiclib -install_name @rpath/libA.dylib -o "$DY/two/libA.dylib" tests/dyld/liba.c -L "$DY/two" -lB
"${CC[@]}" -o "$DY/two/host" tests/dyld/main_twolevel.c -L "$DY/two" -lC -lA -Wl,-rpath,@executable_path

"${CC[@]}" -o "$DY/weak" tests/dyld/weak.c -Wl,-undefined,dynamic_lookup

# DYLD_LIBRARY_PATH / DYLD_FALLBACK_LIBRARY_PATH: a leaf install name (no @rpath)
# that only the environment can locate. a=10, b=20, c=30.
mkdir -p "$DY/env/a" "$DY/env/b" "$DY/env/c"
for pair in a:10 b:20 c:30; do
    d="${pair%%:*}"; v="${pair##*:}"
    "${CC[@]}" -dynamiclib -install_name libpick.dylib -DABI_PICK_VALUE="$v" \
        -o "$DY/env/$d/libpick.dylib" tests/dyld/pick.c
done
"${CC[@]}" -o "$DY/env/host" tests/dyld/use_pick.c -L "$DY/env/a" -lpick

echo "abi suite under $OUT"
