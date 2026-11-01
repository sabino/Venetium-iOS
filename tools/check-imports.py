#!/usr/bin/env python3
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
"""Checks a Mach-O binary of the engine against what iOS 5 can load.

What the linker gets wrong is silent until the device refuses the program,
and dyld on iOS 5 refuses it whole, before main, for one missing symbol. So:

  - the architecture and the oldest iOS (LC_VERSION_MIN_IPHONEOS 5.0);
  - the libraries it loads, and which of them it may do without (weak);
  - every imported symbol, by library: the engine is compiled for iOS 9,
    so what came in iOS 6 to 9 is a plain import the compiler did not
    flag; the list is what to look through (--list);
  - imports looked up at run time (-undefined dynamic_lookup, for APIs the
    link SDK lacks) must be weak: a strong one is a missing symbol that the
    link let through;
  - with --sdk, when each import came, as the SDK's headers have it: a strong
    import newer than iOS 5 stops dyld (a failure); a weak one is NULL there,
    so what uses it must check first (listed). The symbols are named in a
    file compiled for iOS 5 (-fsyntax-only) for clang's
    -Wunguarded-availability; what no header declares is listed apart.

    python3 tools/check-imports.py ~/vi/src/out/armv7/Venetium
    python3 tools/check-imports.py --list ~/vi/src/out/armv7/vi_probe
    python3 tools/check-imports.py --sdk "$VI_SDK" ~/vi/src/out/armv7/Venetium
    python3 tools/check-imports.py --device-list imports.txt BINARY
        (then probe/import_probe.c on the device: which it lacks)

Exits 1 if a check fails.
"""

import argparse
import collections
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CLANG_BIN = os.path.join(
    os.environ.get("VI_SRC", os.path.expanduser("~/vi/src")),
    "third_party/llvm-build/Release+Asserts/bin")
# (Chromium's clang package has no objdump; theos's toolchain does.)
OBJDUMP = os.path.join(
    os.environ.get("THEOS", os.path.expanduser("~/theos")),
    "toolchain/linux/iphone/bin/llvm-objdump")

# The headers of the system libraries (libSystem and those beside it) that
# declare what the engine imports from them, where the SDK has them.
SYSTEM_HEADERS = """
stdlib.h stdio.h string.h strings.h unistd.h stdarg.h errno.h fcntl.h dirent.h
signal.h sched.h semaphore.h time.h locale.h xlocale.h wchar.h wctype.h
ctype.h math.h fenv.h float.h setjmp.h stdatomic.h inttypes.h limits.h
pthread.h pthread/qos.h sys/qos.h dispatch/dispatch.h mach/mach.h
mach/mach_time.h mach/mach_vm.h mach/thread_act.h mach-o/dyld.h
mach-o/getsect.h mach-o/dyld_images.h dlfcn.h sys/stat.h sys/mman.h
sys/sysctl.h sys/socket.h sys/event.h sys/time.h sys/times.h sys/resource.h
sys/uio.h sys/ioctl.h sys/mount.h sys/param.h sys/xattr.h sys/un.h
sys/select.h sys/wait.h sys/utsname.h sys/file.h sys/statvfs.h sys/random.h
sys/attr.h sys/clonefile.h sys/fileport.h sys/kdebug_signpost.h
sys/proc_info.h netinet/in.h netinet/tcp.h arpa/inet.h netdb.h ifaddrs.h
net/if.h resolv.h dns_sd.h malloc/malloc.h libkern/OSAtomic.h
libkern/OSCacheControl.h copyfile.h removefile.h notify.h execinfo.h asl.h
os/log.h os/lock.h os/signpost.h os/trace.h os/activity.h os/object.h
os/workgroup.h os/proc.h xpc/xpc.h libproc.h CommonCrypto/CommonCrypto.h
CommonCrypto/CommonRandom.h CommonCrypto/CommonDigest.h sqlite3.h zlib.h
iconv.h glob.h fnmatch.h poll.h termios.h syslog.h pwd.h grp.h spawn.h
crt_externs.h libgen.h ftw.h objc/runtime.h objc/message.h objc/objc-exception.h
Block.h bsm/libbsm.h sandbox.h unwind.h cpuid.h getopt.h search.h utmpx.h
uuid/uuid.h libc.h err.h paths.h util.h nl_types.h AvailabilityMacros.h
""".split()


# What the compiler's code calls that no public header declares, as old as
# iOS 5 (ARC's entry points came with it, the rest before).
IOS5_RUNTIME = {sym: "" for sym in """
___CFConstantStringClassReference ___stack_chk_fail ___stack_chk_guard
___cxa_atexit ___cxa_finalize __objc_empty_cache _objc_msgSendSuper2
_objc_retain _objc_release _objc_autorelease _objc_retainAutorelease
_objc_retainBlock _objc_autoreleaseReturnValue
_objc_retainAutoreleaseReturnValue _objc_retainAutoreleasedReturnValue
_objc_storeStrong _objc_initWeak _objc_destroyWeak _objc_loadWeak
_objc_loadWeakRetained _objc_storeWeak _objc_copyWeak _objc_moveWeak
_objc_autoreleasePoolPush _objc_autoreleasePoolPop
""".split()}


def run(*args):
    return subprocess.run(args, check=True, capture_output=True,
                          text=True).stdout


def availability(imports, libs, sdk, clang):
    """{symbol: "x.y" (introduced), or None (no header declares it)}.

    Each symbol is named on a line of its own in a file compiled for iOS 5;
    clang says which of them came later."""
    lines = ["#define OS_OBJECT_USE_OBJC 0", "#define thread_local"]
    for h in SYSTEM_HEADERS:
        lines += ["#if __has_include(<%s>)" % h, "#include <%s>" % h, "#endif"]
    for lib in libs:
        m = re.search(r"/([^/]+)\.framework/", lib)
        if m:
            h = "%s/%s.h" % (m.group(1), m.group(1))
            lines += ["#if __has_include(<%s>)" % h, "#import <%s>" % h,
                      "#endif"]

    at = {}  # line number (1-based) -> symbol
    for sym in sorted(imports):
        objc = re.match(r"_OBJC_(?:CLASS|METACLASS|EHTYPE)_\$_(\w+)$", sym)
        ivar = re.match(r"_OBJC_IVAR_\$_(\w+)\.", sym)
        if objc or ivar:
            name = (objc or ivar).group(1)
            code = "%s* vi_p;" % name
        elif sym.startswith("_") and not sym.startswith("__Z"):
            name = sym[1:].split("$")[0]
            code = "(void)&%s;" % name
        else:
            continue  # C++ (the system's libc++abi): looked through by hand
        lines.append("void vi_%d(void) { %s }" % (len(lines), code))
        at[len(lines)] = sym

    # (Objective-C, not C++: no overloads of ceil or strchr to choose from.)
    with tempfile.NamedTemporaryFile("w", suffix=".m", delete=False) as f:
        f.write("\n".join(lines) + "\n")
        probe = f.name
    try:
        proc = subprocess.run(
            [clang, "-x", "objective-c", "-target", "armv7-apple-ios5.0",
             "-isysroot", sdk, "-fsyntax-only", "-Wno-everything",
             "-Wunguarded-availability", "-Wunguarded-availability-new",
             "-fno-spell-checking", "-ferror-limit=0",
             "-fno-color-diagnostics", probe],
            capture_output=True, text=True)
    finally:
        os.unlink(probe)

    found = {sym: "" for sym in at.values()}  # "": as old as iOS 5
    for line in proc.stderr.splitlines():
        m = re.match(re.escape(probe) + r":(\d+):\d+: (warning|error): (.*)",
                     line)
        if not m or int(m.group(1)) not in at:
            continue
        sym = at[int(m.group(1))]
        newer = re.search(r"only available on iOS ([\d.]+) or newer",
                          m.group(3))
        if m.group(2) == "error":
            found[sym] = None
        elif newer and found[sym] is not None:
            found[sym] = newer.group(1)
    for sym, ios in IOS5_RUNTIME.items():
        if found.get(sym, "") is None:
            found[sym] = ios
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary")
    parser.add_argument("--list", action="store_true",
                        help="print every import, by library")
    parser.add_argument("--min", default="5.0",
                        help="the oldest iOS the binary must load on")
    parser.add_argument("--sdk",
                        help="check when each import came, by this SDK's "
                        "headers")
    parser.add_argument("--device-list", metavar="FILE",
                        help="write every import as LIBRARY_PATH SYMBOL, a "
                        "line, for probe/import_probe.c on a device")
    args = parser.parse_args()

    ok = True
    readobj = os.path.join(CLANG_BIN, "llvm-readobj")
    nm = os.path.join(CLANG_BIN, "llvm-nm")

    headers = run(readobj, "--file-headers", args.binary)
    cpu = re.search(r"CpuSubType: (\S+)", headers)
    print("cpu:      ", cpu.group(1) if cpu else "?")

    version = run(readobj, "--macho-version-min", args.binary)
    m = re.search(r"Cmd: LC_VERSION_MIN_IPHONEOS.*?Version: ([\d.]+)", version,
                  re.S)
    if not m:
        print("FAIL: no LC_VERSION_MIN_IPHONEOS (iOS 5 needs it, not "
              "LC_BUILD_VERSION)")
        ok = False
    else:
        print("min iOS:  ", m.group(1))
        if m.group(1) != args.min:
            print("FAIL: linked for iOS %s, not %s" % (m.group(1), args.min))
            ok = False

    loads = run(readobj, "--macho-dysymtab", "--needed-libs", args.binary)
    libs = re.findall(r"^\s+(/\S+)", loads, re.M)
    print("loads:    ", len(libs), "libraries")
    for lib in libs:
        print("           ", lib)

    imports = collections.defaultdict(list)
    dynamic_strong = []
    for line in run(nm, "-m", "-u", args.binary).splitlines():
        weak = " weak " in line
        line = line.replace(" (dynamically looked up)", "")
        sym = line.split()[-1] if "(from" not in line else \
            line.split("(from")[0].split()[-1]
        lib = re.search(r"\(from ([^)]+)\)", line)
        lib = lib.group(1) if lib else "looked up at run time"
        imports[lib].append((sym, weak))
        if not lib or lib == "looked up at run time":
            if not weak and sym != "dyld_stub_binder":
                dynamic_strong.append(sym)

    if args.device_list:
        # (nm names a library by its file's name without version or suffix:
        # libSystem for /usr/lib/libSystem.B.dylib.)
        path_of = {}
        for path in libs:
            name = re.sub(r"(\.[A-Z0-9]+)?\.dylib$", "", os.path.basename(path))
            path_of[name] = path
        with open(args.device_list, "w") as out:
            for lib in sorted(imports):
                if lib in path_of:
                    for sym, _ in sorted(imports[lib]):
                        out.write("%s %s\n" % (path_of[lib], sym))
        print("device list:", args.device_list)

    for lib in sorted(imports):
        weak = sum(1 for _, w in imports[lib] if w)
        print("imports:   %-34s %5d (%d weak)" % (lib, len(imports[lib]), weak))
        if args.list:
            for sym, w in sorted(imports[lib]):
                print("              %s%s" % (sym, "  (weak)" if w else ""))

    if dynamic_strong:
        # Bound at load (a pointer in data): dyld stops. Bound at the first
        # call (a lazy stub): only that call fails.
        at_load = set()
        for line in run(OBJDUMP, "--macho", "--bind", args.binary).splitlines():
            m = re.search(r"flat-namespace\s+(\S+)$", line)
            if m:
                at_load.add(m.group(1))
        stops = sorted(s for s in dynamic_strong if s in at_load)
        if stops:
            ok = False
            print("FAIL: looked up at run time, not weak, bound at load "
                  "(missing at link):")
            for sym in stops:
                print("    ", sym)
        print("looked up at run time, not weak, bound when first called "
              "(that call fails where missing):")
        for sym in sorted(s for s in dynamic_strong if s not in at_load):
            print("    ", sym)

    if args.sdk:
        weak_of = {}
        lib_of = {}
        for lib, syms in imports.items():
            for sym, weak in syms:
                weak_of[sym] = weak_of.get(sym, True) and weak
                lib_of[sym] = lib
        came = availability(weak_of, libs, args.sdk,
                            os.path.join(CLANG_BIN, "clang++"))
        limit = tuple(int(x) for x in args.min.split("."))
        strong_new, weak_new, unknown = [], [], []
        for sym, ios in sorted(came.items()):
            if ios is None:
                unknown.append(sym)
            elif ios and tuple(int(x) for x in ios.split(".")) > limit:
                (weak_new if weak_of[sym] else strong_new).append((sym, ios))
        print("by SDK:    %d checked, %d newer than iOS %s (%d strong), "
              "%d undeclared" % (len(came), len(strong_new) + len(weak_new),
                                 args.min, len(strong_new), len(unknown)))
        if strong_new:
            ok = False
            print("FAIL: strong imports newer than iOS %s (dyld stops):"
                  % args.min)
            for sym, ios in strong_new:
                print("     iOS %-5s %-50s %s" % (ios, sym, lib_of[sym]))
        if args.list:
            print("weak, newer than iOS %s (NULL there):" % args.min)
            for sym, ios in weak_new:
                print("     iOS %-5s %-50s %s" % (ios, sym, lib_of[sym]))
            print("undeclared in the SDK's headers (look through):")
            for sym in unknown:
                print("              %-50s %s%s" % (
                    sym, lib_of[sym], "" if weak_of[sym] else "  (strong)"))

    print("OK" if ok else "FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
