// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What clang calls by itself in code compiled for iOS 7 and later (the engine
// is compiled for iOS 9) that iOS 5's libSystem does not have: __exp10 for
// pow(10, x), __sincos_stret for the sine and cosine of one value, and the
// checked copies of _FORTIFY_SOURCE.

#undef _FORTIFY_SOURCE
#define _FORTIFY_SOURCE 0

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "venetium_ios/compat/compat.h"

// Called through pointers the optimizer does not look through: called
// directly, pow(10, x), and sin(x) with cos(x), would become the very calls
// defined here.
static double (*volatile vi_pow)(double, double) = pow;
static float (*volatile vi_powf)(float, float) = powf;
static double (*volatile vi_sin)(double) = sin;
static double (*volatile vi_cos)(double) = cos;
static float (*volatile vi_sinf)(float) = sinf;
static float (*volatile vi_cosf)(float) = cosf;

VI_HIDDEN double __exp10(double x) {
  return vi_pow(10.0, x);
}

VI_HIDDEN float __exp10f(float x) {
  return vi_powf(10.0f, x);
}

// (struct __double2 and __float2 are math.h's; on 32-bit ARM they are
// returned in memory, as clang's calls expect.)
VI_HIDDEN struct __double2 __sincos_stret(double x) {
  struct __double2 result = {vi_sin(x), vi_cos(x)};
  return result;
}

VI_HIDDEN struct __float2 __sincosf_stret(float x) {
  struct __float2 result = {vi_sinf(x), vi_cosf(x)};
  return result;
}

VI_HIDDEN void* __memcpy_chk(void* dst, const void* src, size_t size,
                             size_t dst_size) {
  if (size > dst_size) {
    abort();
  }
  return memcpy(dst, src, size);
}

VI_HIDDEN void* __memmove_chk(void* dst, const void* src, size_t size,
                              size_t dst_size) {
  if (size > dst_size) {
    abort();
  }
  return memmove(dst, src, size);
}

VI_HIDDEN void* __memset_chk(void* dst, int value, size_t size,
                             size_t dst_size) {
  if (size > dst_size) {
    abort();
  }
  return memset(dst, value, size);
}
