// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Venetium's interface in the user's language: the system's (the first of
// its preferred languages Venetium has), unless the settings chose another.
// The strings are English; their translations are the app's
// <language>.lproj/Localizable.strings (app/l10n, compiled by
// tools/build-l10n.py), and a string with none stays English. Any thread:
// the error pages are the renderer's.

#ifndef VENETIUM_IOS_SHELL_VI_STRINGS_H_
#define VENETIUM_IOS_SHELL_VI_STRINGS_H_

#include <string>

// (Objective-C's part; the engine's C++ includes this for the namespace's.)
#if defined(__OBJC__)
#import <Foundation/Foundation.h>

// |text| in the interface's language.
NSString* VILocalized(NSString* text);
// (The interface's own short name for it; tools/build-l10n.py finds the
// strings to translate by it.)
inline NSString* L(NSString* text) {
  return VILocalized(text);
}

// The languages Venetium has, each {code, name} (its name in itself), and
// the one chosen ("" for the system's) and the one the interface is in.
NSArray* VILanguages();
NSString* VIChosenLanguage();
void VISetChosenLanguage(NSString* code);
NSString* VICurrentLanguage();
// The language the system's would give (the settings' "Automatic"), and a
// language's name in itself.
NSString* VISystemLanguage();
NSString* VILanguageName(NSString* code);
// The interface's language is written right to left (Arabic, Persian,
// Hebrew).
BOOL VILanguageIsRightToLeft();
#endif  // defined(__OBJC__)

namespace venetium {

// The error pages' (C++): |text| translated, in UTF-8.
std::string Localized(const char* text);

// What pages are told of the user's languages (Accept-Language,
// navigator.languages): the interface's, the system's, then English, as
// "ru-RU,ru,en-US,en".
std::string AcceptLanguages();

}  // namespace venetium

#endif  // VENETIUM_IOS_SHELL_VI_STRINGS_H_
