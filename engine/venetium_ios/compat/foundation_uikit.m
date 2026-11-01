// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Methods of Foundation and UIKit classes that iOS 5 lacks and the engine
// calls (tools/lint-ios5.py lists them). Compiled for iOS 9, the code calls
// them without asking, and on iOS 5 each is an "unrecognized selector". As
// with subscripting (objc_subscripting.m), each is added to its class where
// the class lacks it, done with what iOS 5 has, and nothing is touched where
// the system has its own.
//
// Built without ARC: the init methods here return a different object than
// the one they were sent to, which ARC does not let a plain function do.

#if __has_feature(objc_arc)
#error This file must be built without ARC.
#endif

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static void ViAdd(Class cls, SEL selector, IMP imp, const char* types) {
  if (cls == Nil || [cls instancesRespondToSelector:selector]) {
    return;
  }
  class_addMethod(cls, selector, imp, types);
}

// --- -[NSProcessInfo operatingSystemVersion] (iOS 8) ---------------------------
// base::SysInfo::OperatingSystemVersionNumbers: early, on every start.

static NSOperatingSystemVersion ViOperatingSystemVersion(id self, SEL _cmd) {
  static NSOperatingSystemVersion version;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // The system's own record of its version, readable on every iOS and
    // from any thread (UIDevice wants the main one).
    NSDictionary* plist = [NSDictionary
        dictionaryWithContentsOfFile:
            @"/System/Library/CoreServices/SystemVersion.plist"];
    NSArray* parts =
        [[plist objectForKey:@"ProductVersion"] componentsSeparatedByString:@"."];
    version.majorVersion = [parts count] > 0 ? [[parts objectAtIndex:0] intValue] : 5;
    version.minorVersion = [parts count] > 1 ? [[parts objectAtIndex:1] intValue] : 0;
    version.patchVersion = [parts count] > 2 ? [[parts objectAtIndex:2] intValue] : 0;
  });
  return version;
}

static BOOL ViIsOperatingSystemAtLeastVersion(id self,
                                              SEL _cmd,
                                              NSOperatingSystemVersion want) {
  NSOperatingSystemVersion have = ViOperatingSystemVersion(self, _cmd);
  if (have.majorVersion != want.majorVersion) {
    return have.majorVersion > want.majorVersion;
  }
  if (have.minorVersion != want.minorVersion) {
    return have.minorVersion > want.minorVersion;
  }
  return have.patchVersion >= want.patchVersion;
}

// --- -[UITouch force], -majorRadius... (iOS 8, 9) ---------------------------------
// Every touch on the page: no pressure, a finger of 20 points.

static CGFloat ViTouchForce(id self, SEL _cmd) {
  return 0;
}

static CGFloat ViTouchMaximumPossibleForce(id self, SEL _cmd) {
  return 0;
}

static CGFloat ViTouchMajorRadius(id self, SEL _cmd) {
  return 10;
}

static CGFloat ViTouchMajorRadiusTolerance(id self, SEL _cmd) {
  return 0;
}

// --- -[UIImage initWithData:scale:] (iOS 6) -------------------------------------
// ui::ResourceBundle's images.

static id ViImageInitWithDataScale(UIImage* self,
                                   SEL _cmd,
                                   NSData* data,
                                   CGFloat scale) {
  UIImage* image = [self initWithData:data];
  if (!image || scale == 1.0) {
    return image;
  }
  UIImage* scaled = [[UIImage alloc] initWithCGImage:image.CGImage
                                               scale:scale
                                         orientation:image.imageOrientation];
  [image release];
  return scaled;
}

static id ViImageWithDataScale(Class self,
                               SEL _cmd,
                               NSData* data,
                               CGFloat scale) {
  return [[[UIImage alloc] initWithData:data scale:scale] autorelease];
}

// --- -[UIDevice identifierForVendor] (iOS 6) ---------------------------------
// base/ios/device_util: no NSUUID before iOS 6, and no vendor identifier.

static id ViIdentifierForVendor(id self, SEL _cmd) {
  return nil;
}

// --- -[UIApplication beginBackgroundTaskWithName:expirationHandler:] (iOS 7) ----

static UIBackgroundTaskIdentifier ViBeginBackgroundTaskWithName(
    UIApplication* self,
    SEL _cmd,
    NSString* name,
    void (^handler)(void)) {
  return [self beginBackgroundTaskWithExpirationHandler:handler];
}

// --- NSString measuring with attributes (iOS 7) ---------------------------------
// ui/gfx's text measuring; the font is all the attributes say there.

static UIFont* ViFontOf(NSDictionary* attributes) {
  id font = [attributes objectForKey:@"NSFont"];
  return [font isKindOfClass:[UIFont class]] ? font
                                             : [UIFont systemFontOfSize:17];
}

static CGSize ViSizeWithAttributes(NSString* self,
                                   SEL _cmd,
                                   NSDictionary* attributes) {
  return [self sizeWithFont:ViFontOf(attributes)];
}

static CGRect ViBoundingRect(NSString* self,
                             SEL _cmd,
                             CGSize size,
                             NSStringDrawingOptions options,
                             NSDictionary* attributes,
                             id context) {
  CGSize fit = [self sizeWithFont:ViFontOf(attributes)
                constrainedToSize:size
                    lineBreakMode:NSLineBreakByWordWrapping];
  return CGRectMake(0, 0, fit.width, fit.height);
}

static void ViDrawInRectWithAttributes(NSString* self,
                                       SEL _cmd,
                                       CGRect rect,
                                       NSDictionary* attributes) {
  [self drawInRect:rect withFont:ViFontOf(attributes)];
}

__attribute__((constructor)) static void ViInstallFoundationUIKit(void) {
  NSAutoreleasePool* pool = [[NSAutoreleasePool alloc] init];

  ViAdd([NSProcessInfo class], @selector(operatingSystemVersion),
        (IMP)ViOperatingSystemVersion,
        [[NSString stringWithFormat:@"%s@:", @encode(NSOperatingSystemVersion)]
            UTF8String]);
  ViAdd([NSProcessInfo class], @selector(isOperatingSystemAtLeastVersion:),
        (IMP)ViIsOperatingSystemAtLeastVersion,
        [[NSString stringWithFormat:@"%s@:%s", @encode(BOOL),
                                    @encode(NSOperatingSystemVersion)]
            UTF8String]);

  NSString* cgfloat_getter =
      [NSString stringWithFormat:@"%s@:", @encode(CGFloat)];
  ViAdd([UITouch class], @selector(force), (IMP)ViTouchForce,
        [cgfloat_getter UTF8String]);
  ViAdd([UITouch class], @selector(maximumPossibleForce),
        (IMP)ViTouchMaximumPossibleForce, [cgfloat_getter UTF8String]);
  ViAdd([UITouch class], @selector(majorRadius), (IMP)ViTouchMajorRadius,
        [cgfloat_getter UTF8String]);
  ViAdd([UITouch class], @selector(majorRadiusTolerance),
        (IMP)ViTouchMajorRadiusTolerance, [cgfloat_getter UTF8String]);

  ViAdd([UIImage class], @selector(initWithData:scale:),
        (IMP)ViImageInitWithDataScale,
        [[NSString stringWithFormat:@"@@:@%s", @encode(CGFloat)] UTF8String]);
  ViAdd(object_getClass([UIImage class]), @selector(imageWithData:scale:),
        (IMP)ViImageWithDataScale,
        [[NSString stringWithFormat:@"@@:@%s", @encode(CGFloat)] UTF8String]);

  ViAdd([UIDevice class], @selector(identifierForVendor),
        (IMP)ViIdentifierForVendor, "@@:");

  ViAdd([UIApplication class],
        @selector(beginBackgroundTaskWithName:expirationHandler:),
        (IMP)ViBeginBackgroundTaskWithName,
        [[NSString stringWithFormat:@"%s@:@@?",
                                    @encode(UIBackgroundTaskIdentifier)]
            UTF8String]);

  ViAdd([NSString class], @selector(sizeWithAttributes:),
        (IMP)ViSizeWithAttributes,
        [[NSString stringWithFormat:@"%s@:@", @encode(CGSize)] UTF8String]);
  ViAdd([NSString class],
        @selector(boundingRectWithSize:options:attributes:context:),
        (IMP)ViBoundingRect,
        [[NSString stringWithFormat:@"%s@:%s%s@@", @encode(CGRect),
                                    @encode(CGSize),
                                    @encode(NSStringDrawingOptions)]
            UTF8String]);
  ViAdd([NSString class], @selector(drawInRect:withAttributes:),
        (IMP)ViDrawInRectWithAttributes,
        [[NSString stringWithFormat:@"v@:%s@", @encode(CGRect)] UTF8String]);

  [pool drain];
}
