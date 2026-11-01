// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What the compatibility layer's files share: how a definition is hidden,
// and how it finds the system's own definition of the same name.

#ifndef VENETIUM_IOS_COMPAT_COMPAT_H_
#define VENETIUM_IOS_COMPAT_COMPAT_H_

#include <dlfcn.h>

// A definition the engine's references bind to (two-level namespace) instead
// of the system library's, and that dlsym does not see.
#define VI_HIDDEN __attribute__((visibility("hidden")))

// Declares real_: the system's function by this name (with the type of this
// file's function by the name), or NULL. Looked up once per caller; this
// file's definition is hidden, so the name finds the system's. Marked looked
// up before dlsym (volatile: not after it): iOS 5's dlsym calls malloc, which
// can call the same function again (a lock of PartitionAlloc's); that call
// takes the fallback, where it called dlsym again until the stack ran out.
#define VI_SYSTEM(name)                                         \
  static __typeof__(&name) real_;                               \
  static volatile int looked_;                                  \
  if (!looked_) {                                               \
    looked_ = 1;                                                \
    real_ = (__typeof__(&name))dlsym(RTLD_DEFAULT, #name);      \
  }

#endif  // VENETIUM_IOS_COMPAT_COMPAT_H_
