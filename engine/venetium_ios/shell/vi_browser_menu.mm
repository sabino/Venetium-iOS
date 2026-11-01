// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).

#import <QuartzCore/QuartzCore.h>

#import "venetium_ios/shell/vi_browser.h"
#import "venetium_ios/shell/vi_browser_parts.h"
#import "venetium_ios/shell/vi_icons.h"
#import "venetium_ios/shell/vi_strings.h"

namespace {

constexpr CGFloat kWidth = 288;
constexpr CGFloat kIconRowHeight = 56;
constexpr CGFloat kItemHeight = 48;
// The card keeps off the screen's edges (and the status bar) by this.
constexpr CGFloat kMargin = 8;
constexpr CGFloat kTopMargin = 24;

UIImage* ColorImage(UIColor* color) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), YES, 1);
  [color setFill];
  UIRectFill(CGRectMake(0, 0, 1, 1));
  UIImage* image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}

UIImage* CheckImage(CGFloat size, UIColor* color) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  UIBezierPath* path = [UIBezierPath bezierPath];
  [path moveToPoint:CGPointMake(size * 0.22, size * 0.52)];
  [path addLineToPoint:CGPointMake(size * 0.42, size * 0.72)];
  [path addLineToPoint:CGPointMake(size * 0.8, size * 0.3)];
  path.lineWidth = 2;
  path.lineCapStyle = kCGLineCapRound;
  path.lineJoinStyle = kCGLineJoinRound;
  [color setStroke];
  [path stroke];
  UIImage* image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}

}  // namespace

@implementation VIMenu {
  __weak VIBrowserController* _browser;
  UIView* _card;
}

+ (void)showInView:(UIView*)view
            anchor:(CGRect)anchor
           browser:(VIBrowserController*)browser {
  VIMenu* menu = [[VIMenu alloc] initWithFrame:view.bounds
                                       browser:browser
                                        anchor:anchor];
  [view addSubview:menu];
  menu->_card.alpha = 0;
  menu->_card.transform = CGAffineTransformMakeScale(0.92, 0.92);
  [UIView animateWithDuration:0.15
                   animations:^{
                     menu->_card.alpha = 1;
                     menu->_card.transform = CGAffineTransformIdentity;
                   }];
}

- (instancetype)initWithFrame:(CGRect)frame
                      browser:(VIBrowserController*)browser
                       anchor:(CGRect)anchor {
  if ((self = [super initWithFrame:frame])) {
    _browser = browser;
    self.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.backgroundColor = [UIColor clearColor];
    [self buildCardAt:anchor];
  }
  return self;
}

- (void)buildCardAt:(CGRect)anchor {
  VIPalette* palette = [VIPalette current];
  VITab* tab = _browser.selectedTab;
  BOOL page = tab && !tab.ntp && tab.shell;

  _card = [[UIView alloc] init];
  _card.backgroundColor = palette.menu;
  _card.layer.cornerRadius = 8;
  _card.layer.shadowColor = [UIColor blackColor].CGColor;
  _card.layer.shadowOpacity = palette.dark ? 0.6 : 0.3;
  _card.layer.shadowRadius = 8;
  _card.layer.shadowOffset = CGSizeMake(0, 2);
  [self addSubview:_card];

  // The first row: Forward, the bookmark star, Share, Reload.
  struct Icon {
    VIIcon icon;
    SEL action;
    BOOL enabled;
  };
  BOOL forward = tab.ntp ? tab.shell != nullptr : tab.canGoForward;
  const Icon icons[] = {
      {VIIconForward, @selector(forward), forward},
      {[_browser isBookmarked] ? VIIconStarFilled : VIIconStar,
       @selector(bookmark), page},
      {VIIconShare, @selector(share), page},
      {tab.loading && page ? VIIconClose : VIIconReload, @selector(reload),
       page},
  };
  const int count = sizeof(icons) / sizeof(icons[0]);
  CGFloat column = kWidth / count;
  for (int i = 0; i < count; ++i) {
    UIButton* button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(i * column, 4, column, kIconRowHeight - 8);
    UIColor* color = icons[i].icon == VIIconStarFilled ? palette.accent
                                                       : palette.icon;
    [button setImage:VIIconImage(icons[i].icon, 24, color)
            forState:UIControlStateNormal];
    [button setImage:VIIconImage(icons[i].icon, 24, palette.disabledIcon)
            forState:UIControlStateDisabled];
    button.showsTouchWhenHighlighted = YES;
    button.enabled = icons[i].enabled;
    [button addTarget:self
                  action:icons[i].action
        forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:button];
  }
  UIView* divider = [[UIView alloc]
      initWithFrame:CGRectMake(0, kIconRowHeight, kWidth,
                               1 / [UIScreen mainScreen].scale)];
  divider.backgroundColor = palette.divider;
  [_card addSubview:divider];

  // The commands, in Chrome for Android's order (as Venetium for Windows 10
  // Mobile's menu has them), under the icons; they scroll when the screen
  // is short (a phone on its side).
  struct Item {
    VIIcon icon;
    NSString* title;
    SEL action;
    BOOL enabled;
    int check;  // -1: none
  };
  const Item items[] = {
      {VIIconPlus, L(@"New tab"), @selector(newTab), YES, -1},
      {VIIconClock, L(@"History"), @selector(history), YES, -1},
      {VIIconTrash, L(@"Clear browsing data"), @selector(clearData), YES, -1},
      {VIIconStar, L(@"Bookmarks"), @selector(bookmarks), YES, -1},
      {VIIconTabs, L(@"Recent tabs"), @selector(recentTabs), YES, -1},
      {VIIconSearch, L(@"Find in page"), @selector(find), page, -1},
      {VIIconDesktop, L(@"Desktop site"), @selector(desktop), page,
       [_browser isDesktopSite] ? 1 : 0},
      {VIIconShield, L(@"Block ads"), @selector(adBlock), page,
       [_browser isAdBlockOn] ? 1 : 0},
      {VIIconSettings, L(@"Settings"), @selector(settings), YES, -1},
      {VIIconInfo, L(@"About Venetium"), @selector(about), YES, -1},
  };
  UIScrollView* list = [[UIScrollView alloc] init];
  list.backgroundColor = [UIColor clearColor];
  [_card addSubview:list];
  CGFloat y = 4;
  for (const Item& item : items) {
    UIButton* row = [UIButton buttonWithType:UIButtonTypeCustom];
    row.frame = CGRectMake(0, y, kWidth, kItemHeight);
    [row setBackgroundImage:ColorImage(palette.highlight)
                   forState:UIControlStateHighlighted];
    [row addTarget:self
                  action:item.action
        forControlEvents:UIControlEventTouchUpInside];
    row.enabled = item.enabled;
    UIImageView* icon = [[UIImageView alloc]
        initWithImage:VIIconImage(item.icon, 22, palette.icon)];
    icon.frame = CGRectMake(16, 13, 22, 22);
    [row addSubview:icon];
    UILabel* title = [[UILabel alloc]
        initWithFrame:CGRectMake(56, 0,
                                 kWidth - 56 - (item.check >= 0 ? 48 : 12),
                                 kItemHeight)];
    title.text = item.title;
    title.font = [UIFont systemFontOfSize:16];
    // (One size for every command; a long one on two lines.)
    title.numberOfLines = 2;
    title.textColor = palette.text;
    title.backgroundColor = [UIColor clearColor];
    [row addSubview:title];
    if (item.check >= 0) {
      UIView* box =
          [[UIView alloc] initWithFrame:CGRectMake(kWidth - 38, 15, 18, 18)];
      box.layer.cornerRadius = 2;
      box.layer.borderWidth = 2;
      box.userInteractionEnabled = NO;
      if (item.check) {
        box.backgroundColor = palette.accent;
        box.layer.borderColor = palette.accent.CGColor;
        UIImageView* mark = [[UIImageView alloc]
            initWithImage:CheckImage(18, palette.menu)];
        mark.frame = CGRectMake(-2, -2, 18, 18);
        [box addSubview:mark];
      } else {
        box.layer.borderColor = palette.icon.CGColor;
      }
      [row addSubview:box];
    }
    if (!item.enabled) {
      for (UIView* view in row.subviews) {
        view.alpha = 0.4;
      }
    }
    [list addSubview:row];
    y += kItemHeight;
  }
  CGFloat listHeight = y + 4;
  list.contentSize = CGSizeMake(kWidth, listHeight);

  // Down from the menu button, or up from it when the toolbar is at the
  // bottom; as tall as the screen lets it be.
  CGFloat screenHeight = self.bounds.size.height;
  BOOL up = CGRectGetMidY(anchor) > screenHeight / 2;
  CGFloat room = up ? CGRectGetMaxY(anchor) - 4 - kTopMargin
                    : screenHeight - kMargin - (CGRectGetMinY(anchor) + 4);
  listHeight = MAX(kItemHeight, MIN(listHeight, room - kIconRowHeight));
  list.frame = CGRectMake(0, kIconRowHeight, kWidth, listHeight);
  if (list.contentSize.height > listHeight) {
    [list flashScrollIndicators];
  }
  CGFloat height = kIconRowHeight + listHeight;
  CGFloat right = MIN(CGRectGetMaxX(anchor), self.bounds.size.width - 6);
  CGFloat top = up ? CGRectGetMaxY(anchor) - 4 - height
                   : CGRectGetMinY(anchor) + 4;
  _card.frame = CGRectMake(right - kWidth, top, kWidth, height);
  _card.layer.shadowPath =
      [UIBezierPath bezierPathWithRoundedRect:_card.bounds cornerRadius:8]
          .CGPath;
  // (Scaled from its corner by the menu button.)
  _card.layer.anchorPoint = CGPointMake(1, up ? 1 : 0);
  _card.frame = CGRectMake(right - kWidth, top, kWidth, height);
}

- (void)touchesEnded:(NSSet*)touches withEvent:(UIEvent*)event {
  [self dismissThen:nil];
}

- (void)dismissThen:(void (^)(void))then {
  [UIView animateWithDuration:0.1
      animations:^{
        self.alpha = 0;
      }
      completion:^(BOOL) {
        [self removeFromSuperview];
      }];
  if (then) {
    then();
  }
}

- (void)forward {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser goForward];
  }];
}

- (void)bookmark {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser toggleBookmark];
  }];
}

- (void)share {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser share:nil];
  }];
}

- (void)reload {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser reloadOrStop];
  }];
}

- (void)newTab {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser newTab];
  }];
}

- (void)history {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showHistory];
  }];
}

- (void)bookmarks {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showBookmarks];
  }];
}

- (void)find {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showFindBar];
  }];
}

- (void)desktop {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser toggleDesktopSite];
  }];
}

- (void)adBlock {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser toggleAdBlockForSite];
  }];
}

- (void)settings {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showSettings];
  }];
}

- (void)clearData {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showClearBrowsingData];
  }];
}

- (void)recentTabs {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showRecentTabs];
  }];
}

- (void)about {
  VIBrowserController* browser = _browser;
  [self dismissThen:^{
    [browser showAbout];
  }];
}

@end
