// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The CoreFoundation functions iOS 5 lacks that the engine's code calls; see
// libsystem.c for why and how.

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>

#define VI_HIDDEN __attribute__((visibility("hidden")))

// iOS 7. base's run loop timers; without it a timer simply fires on time.
VI_HIDDEN void CFRunLoopTimerSetTolerance(CFRunLoopTimerRef timer,
                                          CFTimeInterval tolerance) {
  static void (*real)(CFRunLoopTimerRef, CFTimeInterval);
  static int looked;
  if (!looked) {
    real = (void (*)(CFRunLoopTimerRef, CFTimeInterval))dlsym(
        RTLD_DEFAULT, "CFRunLoopTimerSetTolerance");
    looked = 1;
  }
  if (real) {
    real(timer, tolerance);
  }
}
