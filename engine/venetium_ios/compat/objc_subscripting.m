// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Subscripting (dict[key], array[i]) on iOS 5.
//
// The compiler turns brackets into objectForKeyedSubscript:,
// setObject:forKeyedSubscript:, objectAtIndexedSubscript: and
// setObject:atIndexedSubscript:. Foundation has them since iOS 6; for iOS 5
// Xcode linked arclite, which added them. The engine is compiled for iOS 9
// (see ios_emulated_tls), so nothing adds them, and Chromium's Objective-C
// uses brackets everywhere: the first one on iOS 5 is an "unrecognized
// selector". As arclite did, each is added where the class lacks it, through
// the methods iOS 5 has, and nothing is touched on iOS 6 and later.
// (The same as Troubadour's YTSubscripting.m.)

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static id ViDictionaryGet(NSDictionary* me, SEL _cmd, id key) {
  return [me objectForKey:key];
}

static void ViDictionarySet(NSMutableDictionary* me,
                            SEL _cmd,
                            id object,
                            id key) {
  // Assigning nil through brackets removes the key, as on iOS 6.
  if (object == nil) {
    [me removeObjectForKey:key];
  } else {
    [me setObject:object forKey:key];
  }
}

static id ViArrayGet(NSArray* me, SEL _cmd, NSUInteger index) {
  return [me objectAtIndex:index];
}

static void ViArraySet(NSMutableArray* me,
                       SEL _cmd,
                       id object,
                       NSUInteger index) {
  // The index just past the end appends, as on iOS 6.
  if (index == [me count]) {
    [me addObject:object];
  } else {
    [me replaceObjectAtIndex:index withObject:object];
  }
}

static void ViAddIfMissing(Class cls, SEL selector, IMP imp, const char* types) {
  if (cls == Nil || [cls instancesRespondToSelector:selector]) {
    return;
  }
  class_addMethod(cls, selector, imp, types);
}

__attribute__((constructor)) static void ViInstallSubscripting(void) {
  @autoreleasepool {
    ViAddIfMissing([NSDictionary class], @selector(objectForKeyedSubscript:),
                   (IMP)ViDictionaryGet, "@@:@");
    ViAddIfMissing([NSMutableDictionary class],
                   @selector(setObject:forKeyedSubscript:),
                   (IMP)ViDictionarySet, "v@:@@");

    // NSUInteger is I on armv7 and Q on arm64; the compiler knows which.
    char get[16];
    char set[16];
    snprintf(get, sizeof(get), "@@:%s", @encode(NSUInteger));
    snprintf(set, sizeof(set), "v@:@%s", @encode(NSUInteger));
    ViAddIfMissing([NSArray class], @selector(objectAtIndexedSubscript:),
                   (IMP)ViArrayGet, get);
    ViAddIfMissing([NSMutableArray class],
                   @selector(setObject:atIndexedSubscript:), (IMP)ViArraySet,
                   set);
    ViAddIfMissing([NSOrderedSet class],
                   @selector(objectAtIndexedSubscript:), (IMP)ViArrayGet, get);
  }
}
