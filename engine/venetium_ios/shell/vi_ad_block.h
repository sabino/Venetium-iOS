// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The built-in ad and tracker blocker, as Venetium's (Venetium for Windows 10
// Mobile's): EasyList and EasyPrivacy, converted by Chromium's own
// ruleset_converter and indexed by its indexing tool when the app is built
// (tools/build-filters.sh), in the app's filters/ folder.
//
// Chrome blocks with its subresource filter (components/subresource_filter),
// whose browser side wants Chrome's profile: Safe Browsing's database, the
// content settings, prefs. content_shell has none of them, so this uses the
// filter's own parts without that glue:
// - In the renderer, each frame's new document gets a
//   WebDocumentSubresourceFilterImpl, which Blink asks about every
//   subresource. (The lists' element hiding is left out of them,
//   tools/build-filters.sh: Blink would parse thousands of selectors for
//   each document.)
// - In the browser, a navigation throttle blocks a frame whose own address the
//   lists match, and collapses its element, as Chrome's child frame throttle
//   does.
//
// On for every site unless turned off for one, or for all (the menu and the
// settings, vi_browser.mm).

#ifndef VENETIUM_IOS_SHELL_VI_AD_BLOCK_H_
#define VENETIUM_IOS_SHELL_VI_AD_BLOCK_H_

#include <set>
#include <string>

#include <stdint.h>

#include "base/containers/span.h"
#include "base/memory/scoped_refptr.h"
#include "base/no_destructor.h"
#include "base/synchronization/lock.h"
#include "base/thread_annotations.h"

class GURL;

namespace content {
class NavigationThrottleRegistry;
class RenderFrame;
}  // namespace content

namespace subresource_filter {
class MemoryMappedRuleset;
}  // namespace subresource_filter

namespace venetium {

class AdBlock {
 public:
  static AdBlock* Get();

  AdBlock(const AdBlock&) = delete;
  AdBlock& operator=(const AdBlock&) = delete;

  // At the browser's start (its UI thread): the lists in the app's
  // filters/ folder checked against their checksum, off the UI thread. Until
  // they are, nothing is blocked.
  void Load();

  // The settings' "Block ads", and the sites (hosts, without "www.") the
  // menu's "Block ads on this site" is off for. From any thread.
  void SetEnabled(bool enabled);
  void SetAllowedSites(std::set<std::string> sites);
  // Whether a page of |top_url|'s site has its ads blocked.
  bool BlocksOn(const GURL& top_url);

  // The lists, or null before they are loaded: for the renderer's thread
  // only, whose filters alone hold references to them (MemoryMappedRuleset's
  // count is not atomic).
  scoped_refptr<const subresource_filter::MemoryMappedRuleset>
  RulesetForRenderer();
  // Their bytes, for the browser's throttle, which holds no reference (the
  // lists are mapped once, 8 MB of a 32-bit address space, and for good).
  base::span<const uint8_t> RulesetData();

  // How many loads were blocked, since the start.
  int blocked_count();
  void CountBlocked();

 private:
  friend class base::NoDestructor<AdBlock>;

  AdBlock();
  ~AdBlock();

  void Loaded(scoped_refptr<subresource_filter::MemoryMappedRuleset> ruleset);

  base::Lock lock_;
  // (Its reference is never let go.)
  const subresource_filter::MemoryMappedRuleset* ruleset_ GUARDED_BY(lock_) =
      nullptr;
  bool enabled_ GUARDED_BY(lock_) = true;
  std::set<std::string> allowed_sites_ GUARDED_BY(lock_);
  int blocked_count_ GUARDED_BY(lock_) = 0;
};

// The renderer's side: the filter on each document of |render_frame|'s
// (shell_content_renderer_client.cc).
void CreateAdBlockAgent(content::RenderFrame* render_frame);

// The browser's: the frames the lists block
// (ShellContentBrowserClient's throttles).
void AddAdBlockThrottle(content::NavigationThrottleRegistry& registry);

}  // namespace venetium

#endif  // VENETIUM_IOS_SHELL_VI_AD_BLOCK_H_
