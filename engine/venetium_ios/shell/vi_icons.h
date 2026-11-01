// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The interface's icons, drawn (Material's shapes, as Chrome for Android has
// them, in lines on a 24-point grid): an iOS 5 app has no symbol font and
// tints no template image. And its colours: Chrome for Android's light
// theme, or the black one.

#ifndef VENETIUM_IOS_SHELL_VI_ICONS_H_
#define VENETIUM_IOS_SHELL_VI_ICONS_H_

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, VIIcon) {
  VIIconBack,
  VIIconForward,
  VIIconReload,
  VIIconClose,
  VIIconHome,
  VIIconPlus,
  VIIconMenu,
  VIIconLock,
  VIIconInfo,
  VIIconSearch,
  VIIconStar,
  VIIconStarFilled,
  VIIconShare,
  VIIconUp,
  VIIconDown,
  VIIconGlobe,
  VIIconClock,
  VIIconDesktop,
  VIIconSettings,
  VIIconCopy,
  VIIconShield,
  VIIconTrash,
  VIIconTabs,
};

// |icon| |size| points square in |color| (cached).
UIImage* VIIconImage(VIIcon icon, CGFloat size, UIColor* color);

@interface VIPalette : NSObject
// The theme the settings ask for (VIStore's darkTheme).
+ (VIPalette*)current;
@property(nonatomic, readonly) BOOL dark;
@property(nonatomic, readonly, strong) UIColor* toolbar;
@property(nonatomic, readonly, strong) UIColor* field;
@property(nonatomic, readonly, strong) UIColor* icon;
@property(nonatomic, readonly, strong) UIColor* disabledIcon;
@property(nonatomic, readonly, strong) UIColor* text;
@property(nonatomic, readonly, strong) UIColor* secondaryText;
@property(nonatomic, readonly, strong) UIColor* accent;
@property(nonatomic, readonly, strong) UIColor* divider;
// The tab switcher's and the new tab page's ground, and a card on it.
@property(nonatomic, readonly, strong) UIColor* ground;
@property(nonatomic, readonly, strong) UIColor* card;
@property(nonatomic, readonly, strong) UIColor* menu;
@property(nonatomic, readonly, strong) UIColor* highlight;
@end

#endif  // VENETIUM_IOS_SHELL_VI_ICONS_H_
