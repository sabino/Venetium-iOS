#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# Fetches the Chromium tree the engine is built from, into $VI_SRC:
# Google's lite source tarball of Chromium 150.0.7871.222 (the same release
# venetium-w10m is built from), its sha256 checked against Google's .hashes.
#
# 1.6 GB downloaded, ~10 GB unpacked. Then tools/setup-tree.sh and
# tools/apply-patches.sh (tools/build-all.sh runs them all).
set -e
source "$(dirname "$0")/env.sh"
mkdir -p "$VI_DOWNLOADS"

if [ ! -f "$VI_SRC/chrome/VERSION" ]; then
  tarball="chromium-$VI_CHROMIUM_VERSION-lite.tar.xz"
  base="https://commondatastorage.googleapis.com/chromium-browser-official"
  if [ ! -f "$VI_DOWNLOADS/$tarball" ]; then
    curl -fL --retry 10 -C - -o "$VI_DOWNLOADS/$tarball" "$base/$tarball"
  fi
  want="$(curl -sfL "$base/$tarball.hashes" | awk '$1 == "sha256" {print $2}')"
  have="$(sha256sum "$VI_DOWNLOADS/$tarball" | cut -d' ' -f1)"
  [ "$want" = "$have" ] || { echo "$tarball: sha256 $have, expected $want" >&2; exit 1; }
  tmp="$VI_WORK/tmp-extract"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  tar -xf "$VI_DOWNLOADS/$tarball" -C "$tmp"
  mv "$tmp/chromium-$VI_CHROMIUM_VERSION" "$VI_SRC"
  rmdir "$tmp"
fi
echo "chromium   $(tr '\n' . < "$VI_SRC/chrome/VERSION" | sed 's/MAJOR=//;s/MINOR=//;s/BUILD=//;s/PATCH=//;s/\.$//')"
