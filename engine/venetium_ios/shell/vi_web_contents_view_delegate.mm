// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The page's context menu (a long press on a link or a selection), in place
// of content_shell's shell_web_contents_view_delegate_ios.mm, whose menu is a
// UIContextMenuInteraction (iOS 13). Here it is a UIActionSheet, which every
// iOS has.

#include "content/shell/browser/shell_web_contents_view_delegate.h"

#import <UIKit/UIKit.h>

#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/shell/browser/shell_web_contents_view_delegate_creator.h"
#include "content/shell/common/shell_switches.h"

#import "venetium_ios/shell/vi_browser.h"
#import "venetium_ios/shell/vi_strings.h"

namespace {

// Kept until the sheet is dismissed: a UIActionSheet does not retain its
// delegate.
NSMutableSet* g_live_sheets = nil;

}  // namespace

@interface VenetiumContextMenu : NSObject <UIActionSheetDelegate> {
 @private
  base::WeakPtr<content::WebContents> _webContents;
  GURL _linkURL;
  std::u16string _selection;
  NSInteger _copyLink;
  NSInteger _openLink;
  NSInteger _openLinkInNewTab;
  NSInteger _copyText;
}
- (instancetype)initWithParams:(const content::ContextMenuParams&)params
                   webContents:(content::WebContents*)webContents;
- (void)showInView:(UIView*)view at:(CGPoint)point;
@end

@implementation VenetiumContextMenu

- (instancetype)initWithParams:(const content::ContextMenuParams&)params
                   webContents:(content::WebContents*)webContents {
  if ((self = [super init])) {
    _webContents = webContents->GetWeakPtr();
    _linkURL = params.link_url;
    _selection = params.selection_text;
    _copyLink = _openLink = _openLinkInNewTab = _copyText = -1;
  }
  return self;
}

- (void)showInView:(UIView*)view at:(CGPoint)point {
  NSString* title = nil;
  if (_linkURL.is_valid()) {
    title = base::SysUTF8ToNSString(_linkURL.spec());
  }
  UIActionSheet* sheet = [[UIActionSheet alloc] initWithTitle:title
                                                     delegate:self
                                            cancelButtonTitle:nil
                                       destructiveButtonTitle:nil
                                            otherButtonTitles:nil];
  if (_linkURL.is_valid()) {
    _openLinkInNewTab = [sheet addButtonWithTitle:L(@"Open in new tab")];
    _openLink = [sheet addButtonWithTitle:L(@"Open")];
    _copyLink = [sheet addButtonWithTitle:L(@"Copy link")];
  }
  if (!_selection.empty()) {
    _copyText = [sheet addButtonWithTitle:L(@"Copy")];
  }
  if (sheet.numberOfButtons == 0) {
    return;
  }
  sheet.cancelButtonIndex = [sheet addButtonWithTitle:L(@"Cancel")];
  if (!g_live_sheets) {
    g_live_sheets = [[NSMutableSet alloc] init];
  }
  [g_live_sheets addObject:self];
  [sheet showFromRect:CGRectMake(point.x, point.y, 1, 1)
               inView:view
             animated:YES];
}

- (void)actionSheet:(UIActionSheet*)sheet
    didDismissWithButtonIndex:(NSInteger)index {
  if (index == _openLink && _webContents) {
    _webContents->GetController().LoadURL(_linkURL, content::Referrer(),
                                          ui::PAGE_TRANSITION_LINK,
                                          std::string());
  } else if (index == _openLinkInNewTab) {
    [[VIBrowserController sharedController] openInNewTab:_linkURL];
  } else if (index == _copyLink) {
    [UIPasteboard generalPasteboard].string =
        base::SysUTF8ToNSString(_linkURL.spec());
  } else if (index == _copyText) {
    [UIPasteboard generalPasteboard].string =
        base::SysUTF16ToNSString(_selection);
  }
  [g_live_sheets removeObject:self];
}

@end

namespace content {

class ShellWebContentsUIButtonHolder {};

std::unique_ptr<WebContentsViewDelegate> CreateShellWebContentsViewDelegate(
    WebContents* web_contents) {
  return std::make_unique<ShellWebContentsViewDelegate>(web_contents);
}

ShellWebContentsViewDelegate::ShellWebContentsViewDelegate(
    WebContents* web_contents)
    : web_contents_(web_contents) {
  DCHECK(web_contents_);
}

ShellWebContentsViewDelegate::~ShellWebContentsViewDelegate() = default;

void ShellWebContentsViewDelegate::ShowContextMenu(
    RenderFrameHost& render_frame_host,
    const ContextMenuParams& params) {
  if (switches::IsRunWebTestsSwitchPresent()) {
    return;
  }
  RenderWidgetHostView* rwhv = web_contents_->GetRenderWidgetHostView();
  if (!rwhv) {
    return;
  }
  UIView* view = rwhv->GetNativeView().Get();
  VenetiumContextMenu* menu =
      [[VenetiumContextMenu alloc] initWithParams:params
                                      webContents:web_contents_];
  [menu showInView:view at:CGPointMake(params.x, params.y)];
}

}  // namespace content
