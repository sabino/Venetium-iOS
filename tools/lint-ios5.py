#!/usr/bin/env python3
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
"""Lists what the engine's Objective-C calls that iOS 5 does not have.

The engine is compiled for iOS 9 (clang allows thread_local on 32-bit ARM
from 9 on), so the compiler takes everything iOS 6 to 9 brought for granted:
a method of iOS 7 called on a UIKit object is no warning, and on iOS 5 it is
an "unrecognized selector" crash. This compiles the Objective-C and
Objective-C++ files of the build again, for iOS 5, only to look
(-fsyntax-only), with thread_local defined away, and collects clang's
-Wunguarded-availability warnings: every use of an API newer than iOS 5
that no @available check guards.

    python3 tools/lint-ios5.py [--filter REGEX] [--jobs N] > lint.txt

The build directory must have been generated (tools/gen.sh); the files need
not be built.

APIs newer than iOS 9 the build itself warns of; with --log, this lists
those instead, from a log of the build (ninja's output), every file of it,
not only Objective-C:

    python3 tools/lint-ios5.py --log ~/vi/build-all.log [--filter REGEX]
"""

import argparse
import collections
import concurrent.futures
import json
import os
import re
import shlex
import subprocess
import sys

SRC = os.environ.get("VI_SRC", os.path.expanduser("~/vi/src"))

# What engine/venetium_ios/compat defines for iOS 5: not a problem.
COMPAT = {
    "os_unfair_lock", "os_unfair_lock_lock", "os_unfair_lock_unlock",
    "os_unfair_lock_trylock", "os_unfair_lock_lock_with_options",
    "os_unfair_lock_assert_owner", "os_unfair_lock_assert_not_owner",
    "OS_UNFAIR_LOCK_INIT", "clock_gettime", "clock_gettime_nsec_np",
    "aligned_alloc", "CCRandomGenerateBytes", "pthread_set_qos_class_self_np",
    "abort_report_np", "openat", "fstatat", "unlinkat", "mkdirat",
    "readlinkat", "fdopendir", "CFRunLoopTimerSetTolerance",
    "qos_class_self", "pthread_override_qos_class_start_np",
    "pthread_override_qos_class_end_np", "_CLOCK_THREAD_CPUTIME_ID",
    "_CLOCK_PROCESS_CPUTIME_ID",
    "objectAtIndexedSubscript:", "setObject:atIndexedSubscript:",
    "objectForKeyedSubscript:", "setObject:forKeyedSubscript:",
    # (compat/foundation_uikit.m: methods added where the class lacks them.)
    "operatingSystemVersion", "isOperatingSystemAtLeastVersion:", "force",
    "maximumPossibleForce", "majorRadius", "majorRadiusTolerance",
    "initWithData:scale:", "imageWithData:scale:", "identifierForVendor",
    "beginBackgroundTaskWithName:expirationHandler:", "sizeWithAttributes:",
    "boundingRectWithSize:options:attributes:context:",
    "drawInRect:withAttributes:",
}
OUT = os.path.join(SRC, os.environ.get("VI_OUT", "out/armv7"))
WARNING = re.compile(
    r"^(?P<file>[^:\s]+):(?P<line>\d+):\d+: warning: (?P<msg>.*?is only "
    r"available on iOS (?P<ios>[\d.]+) or newer.*)$")
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def from_log(path):
    """The warnings of a build log, as lint() finds them."""
    found = set()
    with open(path, errors="replace") as log:
        for line in log:
            m = WARNING.match(ANSI.sub("", line.rstrip("\n")))
            if m:
                found.add((os.path.normpath(os.path.join(OUT, m.group("file"))),
                           int(m.group("line")), m.group("ios"),
                           m.group("msg")))
    return found


def lint(entry):
    args = shlex.split(entry["command"])
    out = []
    skip = False
    for arg in args:
        if skip:
            skip = False
            continue
        if arg in ("-o", "-MF"):
            skip = True
            continue
        if arg in ("-c", "-MMD", "-MD", "-Werror"):
            continue
        out.append(re.sub(r"(-apple-ios)9\.0\b", r"\g<1>5.0", arg))
    out += ["-fsyntax-only", "-Wno-everything", "-Wunguarded-availability",
            "-Wunguarded-availability-new", "-Dthread_local=", "-D__thread=",
            "-ferror-limit=0", "-fno-color-diagnostics"]
    proc = subprocess.run(out, cwd=entry["directory"], capture_output=True,
                          text=True)
    found = []
    for line in proc.stderr.splitlines():
        m = WARNING.match(line)
        if m:
            found.append((os.path.normpath(os.path.join(entry["directory"],
                                                        m.group("file"))),
                          int(m.group("line")), m.group("ios"),
                          m.group("msg")))
    return entry["file"], found, proc.returncode


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--filter", default="",
                        help="only source files matching this regex")
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--max-ios", default=None,
                        help="report only APIs up to this iOS (default: 9.0, "
                        "the build already warns of newer ones; with --log, "
                        "all)")
    parser.add_argument("--log",
                        help="list the warnings of this build log instead")
    args = parser.parse_args()

    limit = tuple(int(x) for x in
                  (args.max_ios or ("99" if args.log else "9.0")).split("."))
    by_file = collections.defaultdict(set)

    def add(path, line, ios, msg):
        name = re.match(r"'([^']+)'", msg)
        if name and name.group(1) in COMPAT:
            return
        if tuple(int(x) for x in ios.split(".")) <= limit:
            by_file[os.path.relpath(path, SRC)].add((line, ios, msg))

    if args.log:
        for found in from_log(args.log):
            if re.search(args.filter, os.path.relpath(found[0], SRC)):
                add(*found)
    else:
        compdb = subprocess.run(
            ["ninja", "-C", OUT, "-t", "compdb", "objc", "objcxx"],
            check=True, capture_output=True, text=True).stdout
        entries = [e for e in json.loads(compdb)
                   if re.search(args.filter, e["file"])
                   and "/clang_x" not in e["command"]]
        print("# %d Objective-C files" % len(entries), file=sys.stderr)
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            for source, found, _ in pool.map(lint, entries):
                for path, line, ios, msg in found:
                    add(path, line, ios, msg)

    total = 0
    for path in sorted(by_file):
        if path.startswith("../") or "/sdks/" in path:
            continue
        print(path)
        for line, ios, msg in sorted(by_file[path]):
            print("  %5d  iOS %-5s %s" % (line, ios, msg))
            total += 1
    print("# %d uses of APIs newer than iOS 5" % total, file=sys.stderr)


if __name__ == "__main__":
    sys.exit(main())
