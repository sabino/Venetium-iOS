#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# libclang_rt.ios.a for the clang the tree uses: its Linux package carries no
# Darwin runtime, and every Apple target of the build links this archive.
#
# Made from compiler-rt's builtins at the clang's own revision (fetched by
# tools/setup-tree.sh), for each architecture Venetium for iOS ships, at the
# oldest iOS it runs on. Every generic builtin goes in; those a 32-bit or Apple
# target cannot build (128-bit integers, x87 and quad floats, x86's CPU model)
# fail to compile and are left out. Among what goes in are the two iOS 5's
# libSystem lacks: __emutls_get_address (thread_local, see ios_emulated_tls)
# and __isPlatformVersionAtLeast (@available).
set -e
source "$(dirname "$0")/env.sh"
crt="$VI_WORK/compiler-rt/compiler-rt/lib/builtins"
[ -d "$crt" ] || { echo "no compiler-rt in $crt: run tools/setup-tree.sh" >&2; exit 1; }
clang="$VI_CLANG/bin/clang"
ar="$VI_CLANG/bin/llvm-ar"
version="$("$clang" --version | sed -n 's/.*clang version \([0-9]*\).*/\1/p')"
out="$VI_CLANG/lib/clang/$version/lib/darwin/libclang_rt.ios.a"
work="$VI_WORK/builtins"
rm -rf "$work"
mkdir -p "$work" "$(dirname "$out")"

# emutls frees a thread's thread_locals from a pthread key's destructor, in
# the first round of a thread's end unless told to wait (Android's bionic
# waits one). The destructors of the thread_local objects run from another
# key (compat/tlv_atexit.c), usually one made after emutls's, which libpthread
# calls after it in each round: they ran on freed memory, and a worker
# thread's end crashed now and then. Here emutls waits three rounds of
# Darwin's four, so every destructor registered in the first three runs on
# live memory.
sed 's/^#define EMUTLS_SKIP_DESTRUCTOR_ROUNDS 0$/#define EMUTLS_SKIP_DESTRUCTOR_ROUNDS 3/' \
  "$crt/emutls.c" > "$work/emutls.c"
grep -q "^#define EMUTLS_SKIP_DESTRUCTOR_ROUNDS 3$" "$work/emutls.c" ||
  { echo "emutls.c: EMUTLS_SKIP_DESTRUCTOR_ROUNDS not found" >&2; exit 1; }

slices=()
for arch in armv7 arm64; do
  case "$arch" in
    armv7) target=armv7-apple-ios5.0; extra=-mthumb ;;
    arm64) target=arm64-apple-ios7.0; extra= ;;
  esac
  mkdir -p "$work/$arch"
  built=0
  skipped=()
  for src in "$crt"/*.c; do
    name="$(basename "$src" .c)"
    case "$name" in
      # Personality routines and the GCC-compatible unwinder hooks: the
      # system's libunwind is the one in use.
      gcc_personality_v0|enable_execute_stack|eprintf|cpu_model) continue ;;
      # (Its copy that waits, above.)
      emutls) src="$work/emutls.c" ;;
    esac
    if "$clang" -target "$target" $extra -isysroot "$VI_SDK" -O2 -fPIC \
        -fno-builtin -fvisibility=hidden -DVISIBILITY_HIDDEN \
        -I"$crt" -c "$src" -o "$work/$arch/$name.o" 2> /dev/null; then
      built=$((built + 1))
    else
      skipped+=("$name")
    fi
  done
  "$ar" rcs "$work/libclang_rt.ios-$arch.a" "$work/$arch"/*.o
  slices+=("$work/libclang_rt.ios-$arch.a")
  echo "$arch: $built builtins; left out: ${skipped[*]}"
done

# One archive with both slices, as Apple's toolchains ship it.
"$THEOS/toolchain/linux/iphone/bin/lipo" -create "${slices[@]}" -output "$out"
echo "$out"
