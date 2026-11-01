// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).

#include "venetium_ios/shell/vi_site_settings.h"

#include "base/logging.h"
#include "third_party/blink/public/common/web_preferences/web_preferences.h"
#import "venetium_ios/shell/vi_browser.h"
#import "venetium_ios/shell/vi_store.h"
#import "venetium_ios/shell/vi_strings.h"

namespace venetium {

void OverrideWebPreferences(blink::web_pref::WebPreferences* prefs) {
  VIStore* store = [VIStore sharedStore];
  prefs->javascript_enabled = store.javascriptEnabled;
  prefs->images_enabled = store.imagesEnabled;
  prefs->loads_images_automatically = store.imagesEnabled;
}

bool CanCreateWindow(bool user_gesture) {
  if (user_gesture || ![VIStore sharedStore].blockPopups) {
    return true;
  }
  LOG(WARNING) << "vi: a pop-up without a tap blocked";
  [[VIBrowserController sharedController]
      showNotice:L(@"Pop-up blocked")];
  return false;
}

}  // namespace venetium
