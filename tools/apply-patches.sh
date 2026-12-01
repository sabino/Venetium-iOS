#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# Applies patches/ios/*.patch, in order, to a Chromium 150.0.7871.222 tree
# unpacked from Google's tarball (tools/fetch-source.sh), and links the engine
# into it as //venetium_ios.
#
# The tree becomes a git repository that tracks only the files the patches
# touch (everything else is excluded): "pristine" is Chromium as unpacked,
# and each patch is one commit on top. tools/vt.sh records new patches the
# same way.
set -e
source "$(dirname "$0")/env.sh"
cd "$VI_SRC"
git_() { git -c user.name=vi -c user.email=vi@localhost -c commit.gpgSign=false "$@"; }

if [ ! -d .git ]; then
  git init -q
  git config core.autocrlf false
  git config advice.addIgnoredFile false
  echo '*' > .git/info/exclude
  echo '* -text' > .git/info/attributes

  # Every file a patch touches, as it is now.
  touched="$(mktemp)"
  cat "$VI_ROOT"/patches/ios/*.patch | grep -E '^diff --git a/' |
    sed -E 's#^diff --git a/([^ ]+) b/.*#\1#' | sort -u |
    while read -r f; do [ -f "$f" ] && echo "$f"; done > "$touched"
  if [ -s "$touched" ]; then
    git_ add -f --pathspec-from-file="$touched"
  fi
  git_ commit -q --allow-empty -m "pristine: Chromium $VI_CHROMIUM_VERSION"
  git_ tag --no-sign pristine
  rm -f "$touched"
fi

for p in "$VI_ROOT"/patches/ios/*.patch; do
  [ -f "$p" ] || continue
  name="$(basename "$p" .patch)"
  if git log --format=%s | grep -qx "$name"; then
    continue
  fi
  git_ apply --index --whitespace=nowarn "$p"
  git_ commit -q -m "$name"
  echo "  $name"
done

# Patches edited through a Windows path (\\wsl.localhost) lose their
# executable bit; the build's scripts need it.
chmod +x build/toolchain/apple/linker_driver.py

if [ ! -e venetium_ios ]; then
  ln -s "$VI_ROOT/engine/venetium_ios" venetium_ios
fi
echo "tree at $(git log --oneline -1)"
