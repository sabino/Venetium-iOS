// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What the engine uses of iOS 5.1 to 15's frameworks on the paths iOS 5 takes.
//
// The frameworks are linked weak (build/config/ios/BUILD.gn): what a system
// lacks is NULL there. Here a constant is defined with the system's own value
// (a key, compared by value: the system's code takes this one as its own),
// and a function calls the system's where it has one and otherwise does the
// same with what iOS 5 has. Hidden, as libsystem.c's.
//
// The frameworks' headers declare these names exported, which a hidden
// definition may not follow: this file declares what it needs itself.

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGGeometry.h>

#include "venetium_ios/compat/compat.h"

// --- keys ---------------------------------------------------------------------------
// (CFStrings: an NSString is the same object.)

// UIKit's (iOS 6): ui/gfx's text measuring.
VI_HIDDEN const CFStringRef NSFontAttributeName = CFSTR("NSFont");

// Foundation's (iOS 5.1): base's backup exclusion, which iOS 5.0 refuses.
VI_HIDDEN const CFStringRef NSURLIsExcludedFromBackupKey =
    CFSTR("NSURLIsExcludedFromBackupKey");

// CoreGraphics' (iOS 9): Skia's color spaces. Before iOS 9 no color space has
// this name (Skia falls back to the device's RGB).
VI_HIDDEN const CFStringRef kCGColorSpaceSRGB = CFSTR("kCGColorSpaceSRGB");

// --- CoreText (iOS 7): web fonts and fallback fonts ---------------------------------

typedef const struct __CTFont* CTFontRef;
typedef const struct __CTFontDescriptor* CTFontDescriptorRef;
typedef struct CGFont* CGFontRef;
typedef struct CGDataProvider* CGDataProviderRef;

CGDataProviderRef CGDataProviderCreateWithCFData(CFDataRef data);
void CGDataProviderRelease(CGDataProviderRef provider);
CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef provider);
void CGFontRelease(CGFontRef font);
bool CTFontManagerRegisterGraphicsFont(CGFontRef font, CFErrorRef* error);
CTFontRef CTFontCreateWithGraphicsFont(CGFontRef font, CGFloat size,
                                       const void* matrix,
                                       CTFontDescriptorRef attributes);
CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef font);
CTFontRef CTFontCreateForString(CTFontRef current_font, CFStringRef string,
                                CFRange range);

VI_HIDDEN CTFontDescriptorRef
CTFontManagerCreateFontDescriptorFromData(CFDataRef data) {
  VI_SYSTEM(CTFontManagerCreateFontDescriptorFromData);
  // iOS 7's (its CoreFoundation is 847) makes a descriptor whose traits
  // crash CoreGraphics when they are read, as Skia reads them of the first
  // font it makes from data (its scale of weights) at a page's first text:
  // iOS 7 makes it as iOS 5 and 6 do. (iOS 8's CoreFoundation is 1140.1.)
  if (real_ && kCFCoreFoundationVersionNumber >= 1140.1) {
    return real_(data);
  }
  // The font made from the data, registered so that a font made from its
  // descriptor (which names it) finds it.
  CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
  if (!provider) {
    return NULL;
  }
  CGFontRef graphics_font = CGFontCreateWithDataProvider(provider);
  CGDataProviderRelease(provider);
  if (!graphics_font) {
    return NULL;
  }
  // (Fails for a font registered before: no matter.)
  CTFontManagerRegisterGraphicsFont(graphics_font, NULL);
  CTFontRef font = CTFontCreateWithGraphicsFont(graphics_font, 0, NULL, NULL);
  CGFontRelease(graphics_font);
  if (!font) {
    return NULL;
  }
  CTFontDescriptorRef descriptor = CTFontCopyFontDescriptor(font);
  CFRelease(font);
  return descriptor;
}

VI_HIDDEN CTFontRef CTFontCreateForStringWithLanguage(CTFontRef current_font,
                                                      CFStringRef string,
                                                      CFRange range,
                                                      CFStringRef language) {
  VI_SYSTEM(CTFontCreateForStringWithLanguage);
  if (real_) {
    return real_(current_font, string, range, language);
  }
  return CTFontCreateForString(current_font, string, range);
}

// --- Security: certificate verification (iOS 7 and 15) ----------------------------

typedef struct __SecTrust* SecTrustRef;
typedef struct __SecCertificate* SecCertificateRef;
typedef uint32_t SecTrustResultType;

CFIndex SecTrustGetCertificateCount(SecTrustRef trust);
SecCertificateRef SecTrustGetCertificateAtIndex(SecTrustRef trust, CFIndex i);
OSStatus SecTrustEvaluate(SecTrustRef trust, SecTrustResultType* result);

VI_HIDDEN CFArrayRef SecTrustCopyCertificateChain(SecTrustRef trust) {
  VI_SYSTEM(SecTrustCopyCertificateChain);
  if (real_) {
    return real_(trust);
  }
  CFIndex count = SecTrustGetCertificateCount(trust);
  CFMutableArrayRef chain =
      CFArrayCreateMutable(kCFAllocatorDefault, count, &kCFTypeArrayCallBacks);
  for (CFIndex i = 0; i < count; ++i) {
    CFArrayAppendValue(chain, SecTrustGetCertificateAtIndex(trust, i));
  }
  return chain;
}

VI_HIDDEN OSStatus SecTrustGetTrustResult(SecTrustRef trust,
                                          SecTrustResultType* result) {
  VI_SYSTEM(SecTrustGetTrustResult);
  if (real_) {
    return real_(trust, result);
  }
  // Evaluated again: the result of the evaluation before.
  return SecTrustEvaluate(trust, result);
}

VI_HIDDEN OSStatus SecTrustSetOCSPResponse(SecTrustRef trust,
                                           CFTypeRef response) {
  VI_SYSTEM(SecTrustSetOCSPResponse);
  if (real_) {
    return real_(trust, response);
  }
  return 0;  // errSecSuccess (a stapled response goes unused)
}

// --- UIKit (iOS 7): accessibility ----------------------------------------------------

@protocol VIView
- (id)window;
- (CGRect)convertRect:(CGRect)rect toView:(id)view;
- (CGRect)convertRect:(CGRect)rect toWindow:(id)window;
@end

VI_HIDDEN CGRect UIAccessibilityConvertFrameToScreenCoordinates(CGRect rect,
                                                                id view) {
  VI_SYSTEM(UIAccessibilityConvertFrameToScreenCoordinates);
  if (real_) {
    return real_(rect, view);
  }
  id<VIView> window = [(id<VIView>)view window];
  return [window convertRect:[(id<VIView>)view convertRect:rect toView:nil]
                    toWindow:nil];
}
