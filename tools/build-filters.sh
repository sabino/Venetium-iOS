#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# The built-in ad blocker's lists (engine/venetium_ios/shell/vi_ad_block.h):
# EasyList and EasyPrivacy (https://easylist.to/, GPLv3 / CC BY-SA 3.0),
# converted by Chromium's ruleset_converter into an unindexed
# subresource_filter ruleset, then indexed by its indexing tool, as the
# browser reads them. The result is in $VI_OUT/venetium_filters:
# - filters.indexed;
# - version.txt: the lists' versions, then the index's checksum, which the
#   browser checks;
# - LICENSE.txt.
# app/'s Makefile puts the folder in Venetium.app/filters; without it nothing
# is blocked.
#
#   tools/build-filters.sh                        downloads the lists, then indexes
#   VI_FILTERS_OFFLINE=1 tools/build-filters.sh   the lists downloaded before
set -e
source "$(dirname "$0")/env.sh"
OUT="$VI_SRC/$VI_OUT"
LISTS="$VI_DOWNLOADS/filters"
DEST="$OUT/venetium_filters"
CONVERTER="$OUT/clang_x64/ruleset_converter"
INDEXER="$OUT/clang_x64/subresource_indexing_tool"

if [ ! -x "$CONVERTER" ] || [ ! -x "$INDEXER" ]; then
  echo "=== build the converter and the indexer (for this machine)"
  "$VI_ROOT/tools/ninja.sh" clang_x64/ruleset_converter \
    clang_x64/subresource_indexing_tool
fi

mkdir -p "$LISTS" "$DEST"
if [ -z "$VI_FILTERS_OFFLINE" ]; then
  for list in easylist easyprivacy; do
    echo "=== download $list.txt"
    curl -fsSL --retry 3 -o "$LISTS/$list.txt.new" \
      "https://easylist.to/easylist/$list.txt"
    mv -f "$LISTS/$list.txt.new" "$LISTS/$list.txt"
  done
fi

version_of() {
  sed -n 's/^! Version: *//p' "$LISTS/$1.txt" | head -1 | tr -d '\r'
}
VERSION="easylist-$(version_of easylist).easyprivacy-$(version_of easyprivacy)"

echo "=== convert and index ($VERSION)"
# (Their network rules only: their element hiding has Blink parse thousands
# of selectors for each document, some 30 MB more of a 32-bit address space
# on YouTube.)
"$CONVERTER" --input_format=filter-list --output_format=unindexed-ruleset \
  --input_files="$LISTS/easylist.txt,$LISTS/easyprivacy.txt" \
  --output_file_url="$DEST/filters.unindexed"
"$INDEXER" "$DEST/filters.unindexed" "$DEST/filters.indexed" \
  --version_output="$DEST/version.json" --content_version="$VERSION"
CHECKSUM="$(sed -n 's/.*"checksum": *\(-\{0,1\}[0-9]*\).*/\1/p' "$DEST/version.json")"
[ -n "$CHECKSUM" ] || { echo "no checksum in $DEST/version.json" >&2; exit 1; }
printf '%s\n%s\n' "$VERSION" "$CHECKSUM" > "$DEST/version.txt"
cp "$VI_ROOT/app/filters/LICENSE.txt" "$DEST/LICENSE.txt"
rm -f "$DEST/filters.unindexed" "$DEST/version.json"
echo "    $DEST: filters.indexed $(( $(stat -c%s "$DEST/filters.indexed") / 1024 )) KB, checksum $CHECKSUM"
