#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# Writes $VI_SRC/$VI_OUT/args.gn from args/ios-$VI_ARCH.gn and runs gn gen.
# Arguments go to gn: tools/gen.sh --root-target=//base
set -e
source "$(dirname "$0")/env.sh"
OUT="$VI_SRC/$VI_OUT"
mkdir -p "$OUT"

sed -e "s|@VI_SDK@|$VI_SDK|g" \
    -e "s|@VI_LINK_SDK@|$VI_LINK_SDK|g" \
    -e "s|@VI_THEOS_BIN@|$THEOS/toolchain/linux/iphone/bin|g" \
    -e "s|@VI_THEOS_TOOLCHAIN@|$THEOS/toolchain/linux/iphone|g" \
    -e "s|@VI_WORK@|$VI_WORK|g" \
    "$VI_ROOT/args/ios-$VI_ARCH.gn" > "$OUT/args.gn.new"
if ! cmp -s "$OUT/args.gn.new" "$OUT/args.gn"; then
  mv "$OUT/args.gn.new" "$OUT/args.gn"
else
  rm "$OUT/args.gn.new"
fi

cd "$VI_SRC"
# Only the engine and what it depends on: //BUILD.gn would pull in all of
# Chrome for iOS, its tests and their feature assertions.
if [ $# -eq 0 ]; then
  set -- --root-target=//venetium_ios --root-pattern=//venetium_ios:*
fi
"$VI_GN" gen "$VI_OUT" "$@"
