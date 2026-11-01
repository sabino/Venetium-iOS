// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What the settings let pages do (Chrome's site settings), where the engine
// asks: JavaScript and images in a page's preferences
// (ShellContentBrowserClient::OverrideWebPreferences), and a pop-up a page
// opens without the user's tap, blocked as Chrome blocks it
// (ShellContentBrowserClient::CanCreateWindow). The browser's UI thread.

#ifndef VENETIUM_IOS_SHELL_VI_SITE_SETTINGS_H_
#define VENETIUM_IOS_SHELL_VI_SITE_SETTINGS_H_

namespace blink::web_pref {
struct WebPreferences;
}  // namespace blink::web_pref

namespace venetium {

void OverrideWebPreferences(blink::web_pref::WebPreferences* prefs);

// Whether a page may open a window (a tab, vi_browser.h); a blocked one is
// said in a notice.
bool CanCreateWindow(bool user_gesture);

}  // namespace venetium

#endif  // VENETIUM_IOS_SHELL_VI_SITE_SETTINGS_H_
