// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// IOSurface, which is public from iOS 11 (/System/Library/Frameworks) and a
// private framework before (/System/Library/PrivateFrameworks, with the same
// functions): the engine links the public one weak, which iOS 5 to 10 have
// not, so each of its functions would be NULL there. Here each calls the
// system's, found by name in whichever of the two the process has loaded
// (CoreVideo loads the private one), and its keys are their values. A frame
// of VideoToolbox's (a CVPixelBuffer) is an IOSurface, which Chromium's
// shared images and ANGLE's IOSurface pbuffers take apart.

#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <stdint.h>

#include "venetium_ios/compat/compat.h"

typedef struct __IOSurface* IOSurfaceRef;
typedef uint32_t IOSurfaceID;
typedef uint32_t IOSurfaceLockOptions;
typedef int32_t IOReturn;

#define VI_IO_RETURN_UNSUPPORTED ((IOReturn)0xE00002C7)

// --- keys ---------------------------------------------------------------------------

VI_HIDDEN const CFStringRef kIOSurfaceAllocSize = CFSTR("IOSurfaceAllocSize");
VI_HIDDEN const CFStringRef kIOSurfaceWidth = CFSTR("IOSurfaceWidth");
VI_HIDDEN const CFStringRef kIOSurfaceHeight = CFSTR("IOSurfaceHeight");
VI_HIDDEN const CFStringRef kIOSurfaceBytesPerRow =
    CFSTR("IOSurfaceBytesPerRow");
VI_HIDDEN const CFStringRef kIOSurfaceBytesPerElement =
    CFSTR("IOSurfaceBytesPerElement");
VI_HIDDEN const CFStringRef kIOSurfacePixelFormat =
    CFSTR("IOSurfacePixelFormat");
VI_HIDDEN const CFStringRef kIOSurfacePlaneInfo = CFSTR("IOSurfacePlaneInfo");
VI_HIDDEN const CFStringRef kIOSurfacePlaneWidth = CFSTR("IOSurfacePlaneWidth");
VI_HIDDEN const CFStringRef kIOSurfacePlaneHeight =
    CFSTR("IOSurfacePlaneHeight");
VI_HIDDEN const CFStringRef kIOSurfacePlaneBytesPerRow =
    CFSTR("IOSurfacePlaneBytesPerRow");
VI_HIDDEN const CFStringRef kIOSurfacePlaneOffset =
    CFSTR("IOSurfacePlaneOffset");
VI_HIDDEN const CFStringRef kIOSurfacePlaneSize = CFSTR("IOSurfacePlaneSize");
VI_HIDDEN const CFStringRef kIOSurfacePlaneBytesPerElement =
    CFSTR("IOSurfacePlaneBytesPerElement");

// --- functions ----------------------------------------------------------------------
// (Declared here: IOSurface's headers declare them exported.)

#define VI_FORWARD(type, name, fallback, params, args) \
  VI_HIDDEN type name params;                          \
  VI_HIDDEN type name params {                         \
    VI_SYSTEM(name);                                   \
    return real_ ? real_ args : (fallback);            \
  }

#define VI_FORWARD_VOID(name, params, args) \
  VI_HIDDEN void name params;               \
  VI_HIDDEN void name params {              \
    VI_SYSTEM(name);                        \
    if (real_) {                            \
      real_ args;                           \
    }                                       \
  }

VI_FORWARD(IOSurfaceRef, IOSurfaceCreate, NULL, (CFDictionaryRef properties),
           (properties))
VI_FORWARD(IOSurfaceID, IOSurfaceGetID, 0, (IOSurfaceRef surface), (surface))
VI_FORWARD(mach_port_t, IOSurfaceCreateMachPort, MACH_PORT_NULL,
           (IOSurfaceRef surface), (surface))
VI_FORWARD(IOSurfaceRef, IOSurfaceLookupFromMachPort, NULL,
           (mach_port_t port), (port))
VI_FORWARD(size_t, IOSurfaceGetAllocSize, 0, (IOSurfaceRef surface),
           (surface))
VI_FORWARD(size_t, IOSurfaceGetWidth, 0, (IOSurfaceRef surface), (surface))
VI_FORWARD(size_t, IOSurfaceGetHeight, 0, (IOSurfaceRef surface), (surface))
VI_FORWARD(size_t, IOSurfaceGetBytesPerElement, 0, (IOSurfaceRef surface),
           (surface))
VI_FORWARD(OSType, IOSurfaceGetPixelFormat, 0, (IOSurfaceRef surface),
           (surface))
VI_FORWARD(void*, IOSurfaceGetBaseAddress, NULL, (IOSurfaceRef surface),
           (surface))
VI_FORWARD(size_t, IOSurfaceGetPlaneCount, 0, (IOSurfaceRef surface),
           (surface))
VI_FORWARD(size_t, IOSurfaceGetWidthOfPlane, 0,
           (IOSurfaceRef surface, size_t plane), (surface, plane))
VI_FORWARD(size_t, IOSurfaceGetHeightOfPlane, 0,
           (IOSurfaceRef surface, size_t plane), (surface, plane))
VI_FORWARD(size_t, IOSurfaceGetBytesPerElementOfPlane, 0,
           (IOSurfaceRef surface, size_t plane), (surface, plane))
VI_FORWARD(size_t, IOSurfaceGetBytesPerRowOfPlane, 0,
           (IOSurfaceRef surface, size_t plane), (surface, plane))
VI_FORWARD(void*, IOSurfaceGetBaseAddressOfPlane, NULL,
           (IOSurfaceRef surface, size_t plane), (surface, plane))
VI_FORWARD(IOReturn, IOSurfaceLock, VI_IO_RETURN_UNSUPPORTED,
           (IOSurfaceRef surface, IOSurfaceLockOptions options,
            uint32_t* seed),
           (surface, options, seed))
VI_FORWARD(IOReturn, IOSurfaceUnlock, VI_IO_RETURN_UNSUPPORTED,
           (IOSurfaceRef surface, IOSurfaceLockOptions options,
            uint32_t* seed),
           (surface, options, seed))
VI_FORWARD_VOID(IOSurfaceIncrementUseCount, (IOSurfaceRef surface), (surface))
VI_FORWARD_VOID(IOSurfaceDecrementUseCount, (IOSurfaceRef surface), (surface))
VI_FORWARD(Boolean, IOSurfaceIsInUse, false, (IOSurfaceRef surface),
           (surface))
VI_FORWARD_VOID(IOSurfaceSetValue,
                (IOSurfaceRef surface, CFStringRef key, CFTypeRef value),
                (surface, key, value))
// (iOS 10's: a surface the system may not take back.)
VI_FORWARD(kern_return_t, IOSurfaceSetPurgeable, VI_IO_RETURN_UNSUPPORTED,
           (IOSurfaceRef surface, uint32_t new_state, uint32_t* old_state),
           (surface, new_state, old_state))

// (iOS 11's: rounds a property up to the alignment the system wants of it,
// which IOSurfaceGetPropertyAlignment tells before.)
VI_HIDDEN size_t IOSurfaceAlignProperty(CFStringRef property, size_t value);
VI_HIDDEN size_t IOSurfaceAlignProperty(CFStringRef property, size_t value) {
  VI_SYSTEM(IOSurfaceAlignProperty);
  if (real_) {
    return real_(property, value);
  }
  size_t (*alignment_of)(CFStringRef) = (size_t(*)(CFStringRef))dlsym(
      RTLD_DEFAULT, "IOSurfaceGetPropertyAlignment");
  size_t alignment = alignment_of ? alignment_of(property) : 1;
  if (alignment <= 1) {
    return value;
  }
  return (value + alignment - 1) / alignment * alignment;
}
