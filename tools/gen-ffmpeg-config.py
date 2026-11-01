#!/usr/bin/env python3
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
"""Makes FFmpeg's configuration for 32-bit ARM iOS, which Chromium has none
of (third_party/ffmpeg/chromium/config/<branding>/ios/arm-neon).

FFmpeg's own configure needs the target's toolchain run as on a Mac; this
puts two of Chromium's configurations together instead: iOS arm64's for what
is the system's (its libraries and headers are the same on 32-bit ARM) and
Linux arm-neon's for what is the architecture's (ARMv7 with NEON and VFPv3,
FFmpeg's ARM assembly in Thumb-2), less what is ELF's.

    python3 tools/gen-ffmpeg-config.py [SRC]
"""

import os
import re
import shutil
import sys

SRC = sys.argv[1] if len(sys.argv) > 1 else os.environ.get(
    "VI_SRC", os.path.expanduser("~/vi/src"))
CONFIG = os.path.join(SRC, "third_party/ffmpeg/chromium/config")

# The architecture's: what Linux arm-neon's configuration says of these is
# 32-bit ARM's (and of arm64's extensions, that there are none). That a
# section is ELF's (.data.rel.ro, symbol versions) is the system's, and stays
# iOS's.
ARCH = re.compile(
    r"^(ARCH_\w+|CONFIG_THUMB|HAVE_ARMV\w+|HAVE_NEON\w*|HAVE_VFP\w*|"
    r"HAVE_SETEND\w*|HAVE_DOTPROD\w*|HAVE_I8MM\w*|HAVE_EOR3\w*|"
    r"HAVE_PMULL\w*|HAVE_SME\w*|HAVE_SVE\w*|HAVE_ARM_CRC\w*|"
    r"HAVE_INTRINSICS_NEON|HAVE_FAST_64BIT|HAVE_ASM_MOD_Q|"
    r"HAVE_AS_(ARCHEXT|DN|FUNC)\w*)$")
FORCE = {
    # The Apple 32-bit ARM ABI aligns the stack to 4 bytes only.
    "HAVE_ALIGNED_STACK": "0",
    # Clang's assembler takes .arch, .fpu and .object_arch for ELF only; the
    # architecture is the target's (armv7: NEON and VFPv3).
    "HAVE_AS_ARCH_DIRECTIVE": "0",
    "HAVE_AS_FPU_DIRECTIVE": "0",
    "HAVE_AS_OBJECT_ARCH": "0",
}

DEFINE = re.compile(r"#define (\w+) (\S+)")


def values(path):
    out = {}
    for line in open(path):
        m = DEFINE.match(line)
        if m:
            out[m.group(1)] = m.group(2)
    return out


def convert(ios_dir, linux_dir, dst_dir):
    if os.path.exists(dst_dir):
        shutil.rmtree(dst_dir)
    shutil.copytree(ios_dir, dst_dir)
    arm = values(os.path.join(linux_dir, "config.h"))
    path = os.path.join(dst_dir, "config.h")
    out = []
    for line in open(path):
        m = DEFINE.match(line)
        if m and m.group(1) == "AS_ARCH_LEVEL":
            continue
        if m:
            name, value = m.group(1), m.group(2)
            if name in FORCE:
                value = FORCE[name]
            elif ARCH.match(name):
                if name not in arm:
                    sys.exit("%s: no %s" % (linux_dir, name))
                value = arm[name]
            if value != m.group(2):
                line = "#define %s %s\n" % (name, value)
        out.append(line)
    text = "".join(out).replace("--arch=arm64", "--arch=arm --cpu=cortex-a8")
    open(path, "w").write(text)
    print(dst_dir)


for branding in ("Chrome", "Chromium"):
    ios = os.path.join(CONFIG, branding, "ios", "arm64")
    linux = os.path.join(CONFIG, branding, "linux", "arm-neon")
    if os.path.isdir(ios) and os.path.isdir(linux):
        convert(ios, linux, os.path.join(CONFIG, branding, "ios", "arm-neon"))
