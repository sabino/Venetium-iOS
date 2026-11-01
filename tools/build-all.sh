#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# From nothing to the engine for one architecture (VI_ARCH, armv7 by default):
#   fetch-source -> setup-tree -> clang builtins -> apply-patches -> gn gen ->
#   ninja -> the ad blocker's lists
# Each step can be run on its own; each skips what is already done.
set -e
TOOLS="$(cd "$(dirname "$0")" && pwd)"
source "$TOOLS/env.sh"

echo "=== fetch the sources"
bash "$TOOLS/fetch-source.sh"

echo "=== what gclient's hooks would have fetched"
bash "$TOOLS/setup-tree.sh"

echo "=== libclang_rt.ios.a"
[ -f "$VI_CLANG/lib/clang/23/lib/darwin/libclang_rt.ios.a" ] ||
  bash "$TOOLS/build-clang-builtins.sh"

echo "=== apply the patch series"
bash "$TOOLS/apply-patches.sh"

echo "=== gn gen"
bash "$TOOLS/gen.sh"

echo "=== build"
bash "$TOOLS/ninja.sh" venetium_ios

echo "=== the ad blocker's lists"
[ -f "$VI_SRC/$VI_OUT/venetium_filters/filters.indexed" ] ||
  bash "$TOOLS/build-filters.sh"
