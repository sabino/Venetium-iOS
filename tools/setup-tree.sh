#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# The parts of a Chromium checkout that gclient's hooks would have fetched,
# for a tree unpacked from Google's source tarball (tools/fetch-source.sh).
# The tarball is made on Linux, so most of what a Linux host needs is in it;
# these are not. Idempotent: run it again any time.
#
#   third_party/llvm-build/Release+Asserts   Chromium's clang for Linux (tools/clang/scripts/update.py)
#   third_party/rust-toolchain               Chromium's Rust for Linux, with the std sources
#                                            the build compiles std from (tools/rust/update_rust.py)
#   buildtools/linux64/gn                    gn at DEPS' gn_version (CIPD)
#   third_party/node/linux                   Node for Blink's and DevTools' build scripts
#                                            (GCS, by the object DEPS names, sha256 checked)
#   build/linux/debian_bullseye_{amd64,i386}-sysroot
#                                            host tools are built against these; the i386 one
#                                            for V8's ARM snapshot, which an x86 build of V8 makes
#   compiler-rt sources                      the builtins Apple's libSystem on iOS 5 lacks
#                                            (engine/venetium_ios/compat), at the clang's revision
set -e
source "$(dirname "$0")/env.sh"
cd "$VI_SRC"

# --- clang -------------------------------------------------------------------
python3 tools/clang/scripts/update.py > /dev/null
echo "clang      $("$VI_CLANG/bin/clang" --version | head -1)"

# --- Rust --------------------------------------------------------------------
python3 tools/rust/update_rust.py > /dev/null
echo "rust       $(third_party/rust-toolchain/bin/rustc -V)"

# --- gn ----------------------------------------------------------------------
rev="$(sed -n "s/.*'gn_version': 'git_revision:\([0-9a-f]*\)'.*/\1/p" DEPS)"
if [ ! -x "$VI_GN" ] || [ "$(cat buildtools/linux64/.vi-gn-rev 2> /dev/null)" != "$rev" ]; then
  curl -sfL -o buildtools/linux64/gn.zip \
    "https://chrome-infra-packages.appspot.com/dl/gn/gn/linux-amd64/+/git_revision:$rev"
  python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" \
    buildtools/linux64/gn.zip buildtools/linux64
  chmod +x "$VI_GN"
  rm buildtools/linux64/gn.zip
  echo "$rev" > buildtools/linux64/.vi-gn-rev
fi
echo "gn         $("$VI_GN" --version)"

# --- node --------------------------------------------------------------------
read -r object sum < <(python3 - <<'PY'
import re
t = open("DEPS", encoding="utf-8").read()
body = re.search(r"'src/third_party/node/linux':\s*\{(.*?)\n  \},", t, re.S).group(1)
print(re.search(r"'object_name':\s*'([0-9a-f]+)'", body).group(1),
      re.search(r"'sha256sum':\s*'([0-9a-f]+)'", body).group(1))
PY
)
node="third_party/node/linux/node-linux-x64/bin/node"
if [ ! -x "$node" ] || [ "$(cat third_party/node/linux/.vi-object 2> /dev/null)" != "$object" ]; then
  mkdir -p third_party/node/linux
  curl -sfL -o third_party/node/linux/node.tar.gz \
    "https://storage.googleapis.com/chromium-nodejs/$object"
  [ "$(sha256sum third_party/node/linux/node.tar.gz | cut -d' ' -f1)" = "$sum" ] ||
    { echo "node: checksum mismatch" >&2; exit 1; }
  rm -rf third_party/node/linux/node-linux-x64
  tar -xzf third_party/node/linux/node.tar.gz -C third_party/node/linux
  rm third_party/node/linux/node.tar.gz
  echo "$object" > third_party/node/linux/.vi-object
fi
echo "node       $("$node" --version)"

# --- Debian sysroots for the host tools ----------------------------------------
for arch in amd64 i386; do
  python3 build/linux/sysroot_scripts/install-sysroot.py --arch="$arch" > /dev/null
done
echo "sysroots   $(ls -d build/linux/debian_*-sysroot | xargs -n1 basename | tr '\n' ' ')"

# --- compiler-rt ---------------------------------------------------------------
# The clang package's Linux build has no Darwin runtime, so
# tools/build-clang-builtins.sh makes libclang_rt.ios.a from compiler-rt's
# builtins at the clang's own LLVM revision: the files of
# compiler-rt/lib/builtins (not its per-architecture subdirectories), from
# GitHub, one listing and a download per file.
llvm_rev="$("$VI_CLANG/bin/clang" --version | sed -n 's/.*llvm-project \([0-9a-f]\{40\}\).*/\1/p')"
crt="$VI_WORK/compiler-rt/compiler-rt/lib/builtins"
if [ "$(cat "$crt/.vi-rev" 2> /dev/null)" != "$llvm_rev" ]; then
  rm -rf "$crt"
  mkdir -p "$crt"
  curl -sfL "https://api.github.com/repos/llvm/llvm-project/contents/compiler-rt/lib/builtins?ref=$llvm_rev" |
    python3 -c 'import json, sys; [print(e["name"]) for e in json.load(sys.stdin) if e["type"] == "file"]' |
    xargs -P 16 -I{} curl -sfL -o "$crt/{}" \
      "https://raw.githubusercontent.com/llvm/llvm-project/$llvm_rev/compiler-rt/lib/builtins/{}"
  echo "$llvm_rev" > "$crt/.vi-rev"
fi
echo "compiler-rt ${llvm_rev:0:12} ($(ls "$crt" | wc -l) files)"

# --- the iOS 26.2 SDK ------------------------------------------------------------
# The headers the engine is compiled against (VI_SDK): Chromium 150 is written
# for Xcode 26's SDK. From github.com/xybp888/iOS-SDKs, that directory alone.
sdks="$VI_WORK/sdks/iOS-SDKs"
if [ ! -f "$VI_SDK/SDKSettings.json" ]; then
  rm -rf "$sdks"
  mkdir -p "$(dirname "$sdks")"
  git clone -q --depth 1 --filter=blob:none --sparse \
    https://github.com/xybp888/iOS-SDKs.git "$sdks"
  git -C "$sdks" sparse-checkout set "$(basename "$VI_SDK")"
fi
echo "sdk        $VI_SDK"

# --- the SDK the engine links against ----------------------------------------
# theos' iPhoneOS16.5.sdk (Apple's own stubs, with the $ld$ directives that
# place symbols where iOS 5 has them), as links, and the frameworks only the
# 26.2 SDK has (BrowserEngineKit...), for the link to find what Chromium
# names; they are weak links (linker_driver.py), absent on a device.
link="$VI_LINK_SDK"
base="$THEOS/sdks/iPhoneOS16.5.sdk"
if [ ! -f "$link/.vi-made" ]; then
  rm -rf "$link"
  cp -as "$base" "$link"
  for fw in "$VI_SDK"/System/Library/Frameworks/*.framework; do
    name="$(basename "$fw")"
    [ -e "$link/System/Library/Frameworks/$name" ] ||
      ln -s "$fw" "$link/System/Library/Frameworks/$name"
  done
  touch "$link/.vi-made"
fi
echo "link sdk   $link ($(ls "$link/System/Library/Frameworks" | wc -l) frameworks)"

# --- crt1.3.1.o ----------------------------------------------------------------
# An executable for iOS before 6 starts from crt1.3.1.o (no LC_MAIN yet).
# iPhoneOS16.5.sdk no longer has it; 9.3's does (args: ios_crt_dir).
mkdir -p "$VI_WORK/ioslib"
cp -u "$THEOS/sdks/iPhoneOS9.3.sdk/usr/lib/crt1.3.1.o" "$VI_WORK/ioslib/"
echo "crt1.3.1.o $VI_WORK/ioslib"

# --- test data lists ------------------------------------------------------------
# The lite tarball has no test data, and with it go the .filelist files iOS
# test targets read (bundle_data_from_filelist) when gn parses their
# BUILD.gn, needed or not. Ones that list only themselves stand in (gn
# refuses a bundle_data with no files).
grep -rl --include=BUILD.gn 'bundle_data_from_filelist(' . 2> /dev/null | grep -v '^\./out/' |
  while read -r build; do
    grep -o '"[^"$/][^"$]*\.filelist"' "$build" | tr -d '"' | while read -r name; do
      list="$(dirname "$build")/$name"
      if [ ! -s "$list" ]; then
        mkdir -p "$(dirname "$list")"
        echo "$name" > "$list"
        echo "stand-in   $list"
      fi
    done
  done

# --- GCS dependencies the build reads ------------------------------------------------
# DEPS fetches these from Google Cloud Storage in a gclient checkout; the
# tarball lacks them. Each is an archive unpacked into its directory, its
# sha256 checked against DEPS. (third_party/test_fonts: content_shell's web
# test support copies them, though nothing of Venetium's uses them.)
gcs_dep() {
  local path="$1"
  read -r bucket object sum < <(python3 - "$path" <<'PY'
import re, sys
t = open("DEPS", encoding="utf-8").read()
body = re.search(r"'src/" + re.escape(sys.argv[1]) + r"':\s*\{(.*?)\n  \},", t, re.S).group(1)
print(re.search(r"'bucket':\s*'([^']+)'", body).group(1),
      re.search(r"'object_name':\s*'([0-9a-f]+)'", body).group(1),
      re.search(r"'sha256sum':\s*'([0-9a-f]+)'", body).group(1))
PY
)
  if [ "$(cat "$path/.vi-object" 2> /dev/null)" != "$object" ]; then
    mkdir -p "$path"
    curl -sfL -o "$path.vi.tar.gz" "https://storage.googleapis.com/$bucket/$object"
    [ "$(sha256sum "$path.vi.tar.gz" | cut -d' ' -f1)" = "$sum" ] ||
      { echo "$path: checksum mismatch" >&2; exit 1; }
    tar -xzf "$path.vi.tar.gz" -C "$path"
    rm "$path.vi.tar.gz"
    echo "$object" > "$path/.vi-object"
  fi
  echo "gcs        $path"
}
gcs_dep third_party/test_fonts/test_fonts
