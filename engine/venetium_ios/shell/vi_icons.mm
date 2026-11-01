// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).

#import "venetium_ios/shell/vi_icons.h"

#include <math.h>

#include <initializer_list>

#import "venetium_ios/shell/vi_store.h"

namespace {

UIColor* RGB(int rgb) {
  return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0
                         green:((rgb >> 8) & 0xff) / 255.0
                          blue:(rgb & 0xff) / 255.0
                         alpha:1];
}

UIBezierPath* Line(CGPoint a, CGPoint b) {
  UIBezierPath* path = [UIBezierPath bezierPath];
  [path moveToPoint:a];
  [path addLineToPoint:b];
  return path;
}

UIBezierPath* Polyline(const CGPoint* points, int count) {
  UIBezierPath* path = [UIBezierPath bezierPath];
  [path moveToPoint:points[0]];
  for (int i = 1; i < count; ++i) {
    [path addLineToPoint:points[i]];
  }
  return path;
}

UIBezierPath* Circle(CGFloat x, CGFloat y, CGFloat r) {
  return [UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - r, y - r,
                                                           2 * r, 2 * r)];
}

UIBezierPath* Star() {
  UIBezierPath* path = [UIBezierPath bezierPath];
  for (int i = 0; i < 10; ++i) {
    CGFloat r = i % 2 ? 3.8 : 8.6;
    CGFloat a = -M_PI / 2 + i * M_PI / 5;
    CGPoint p = CGPointMake(12 + r * cos(a), 12.8 + r * sin(a));
    if (i == 0) {
      [path moveToPoint:p];
    } else {
      [path addLineToPoint:p];
    }
  }
  [path closePath];
  return path;
}

// Strokes and fills of one icon, on the 24-point grid.
void Draw(VIIcon icon) {
  NSMutableArray* strokes = [NSMutableArray array];
  NSMutableArray* fills = [NSMutableArray array];
  switch (icon) {
    case VIIconBack: {
      [strokes addObject:Line(CGPointMake(19, 12), CGPointMake(5.5, 12))];
      CGPoint head[] = {{11.5, 6}, {5.5, 12}, {11.5, 18}};
      [strokes addObject:Polyline(head, 3)];
      break;
    }
    case VIIconForward: {
      [strokes addObject:Line(CGPointMake(5, 12), CGPointMake(18.5, 12))];
      CGPoint head[] = {{12.5, 6}, {18.5, 12}, {12.5, 18}};
      [strokes addObject:Polyline(head, 3)];
      break;
    }
    case VIIconReload: {
      UIBezierPath* arc = [UIBezierPath bezierPath];
      [arc addArcWithCenter:CGPointMake(12, 12.5)
                     radius:7
                 startAngle:-M_PI / 4
                   endAngle:1.5 * M_PI
                  clockwise:YES];
      [strokes addObject:arc];
      CGPoint head[] = {{15.8, 5.5}, {11, 1.8}, {11, 9.2}};
      UIBezierPath* tip = Polyline(head, 3);
      [tip closePath];
      [fills addObject:tip];
      break;
    }
    case VIIconClose:
      [strokes addObject:Line(CGPointMake(6, 6), CGPointMake(18, 18))];
      [strokes addObject:Line(CGPointMake(18, 6), CGPointMake(6, 18))];
      break;
    case VIIconHome: {
      CGPoint roof[] = {{3.5, 11.5}, {12, 4}, {20.5, 11.5}};
      [strokes addObject:Polyline(roof, 3)];
      CGPoint body[] = {{6, 9.5}, {6, 20}, {18, 20}, {18, 9.5}};
      [strokes addObject:Polyline(body, 4)];
      CGPoint door[] = {{10, 20}, {10, 14}, {14, 14}, {14, 20}};
      [strokes addObject:Polyline(door, 4)];
      break;
    }
    case VIIconPlus:
      [strokes addObject:Line(CGPointMake(12, 5), CGPointMake(12, 19))];
      [strokes addObject:Line(CGPointMake(5, 12), CGPointMake(19, 12))];
      break;
    case VIIconMenu:
      for (CGFloat y : {5.5, 12.0, 18.5}) {
        [fills addObject:Circle(12, y, 2)];
      }
      break;
    case VIIconLock: {
      [fills addObject:[UIBezierPath
                           bezierPathWithRoundedRect:CGRectMake(6, 11, 12, 9)
                                        cornerRadius:1.5]];
      UIBezierPath* shackle = [UIBezierPath bezierPath];
      [shackle moveToPoint:CGPointMake(8.5, 11)];
      [shackle addLineToPoint:CGPointMake(8.5, 8.5)];
      [shackle addArcWithCenter:CGPointMake(12, 8.5)
                         radius:3.5
                     startAngle:M_PI
                       endAngle:0
                      clockwise:YES];
      [shackle addLineToPoint:CGPointMake(15.5, 11)];
      [strokes addObject:shackle];
      break;
    }
    case VIIconInfo:
      [strokes addObject:Circle(12, 12, 8.5)];
      [fills addObject:Circle(12, 8, 1.3)];
      [strokes addObject:Line(CGPointMake(12, 11), CGPointMake(12, 16.5))];
      break;
    case VIIconSearch:
      [strokes addObject:Circle(10.5, 10.5, 5.5)];
      [strokes addObject:Line(CGPointMake(14.5, 14.5), CGPointMake(19.5, 19.5))];
      break;
    case VIIconStar:
      [strokes addObject:Star()];
      break;
    case VIIconStarFilled:
      [fills addObject:Star()];
      [strokes addObject:Star()];
      break;
    case VIIconShare: {
      CGPoint box[] = {{8.5, 10}, {6, 10}, {6, 20}, {18, 20}, {18, 10}, {15.5, 10}};
      [strokes addObject:Polyline(box, 6)];
      [strokes addObject:Line(CGPointMake(12, 3.5), CGPointMake(12, 14))];
      CGPoint head[] = {{8.5, 7}, {12, 3.5}, {15.5, 7}};
      [strokes addObject:Polyline(head, 3)];
      break;
    }
    case VIIconUp: {
      CGPoint chevron[] = {{6, 15}, {12, 9}, {18, 15}};
      [strokes addObject:Polyline(chevron, 3)];
      break;
    }
    case VIIconDown: {
      CGPoint chevron[] = {{6, 9}, {12, 15}, {18, 9}};
      [strokes addObject:Polyline(chevron, 3)];
      break;
    }
    case VIIconGlobe:
      [strokes addObject:Circle(12, 12, 8.5)];
      [strokes addObject:[UIBezierPath
                             bezierPathWithOvalInRect:CGRectMake(8, 3.5, 8, 17)]];
      [strokes addObject:Line(CGPointMake(3.5, 12), CGPointMake(20.5, 12))];
      break;
    case VIIconClock: {
      [strokes addObject:Circle(12, 12, 8.5)];
      CGPoint hands[] = {{12, 7}, {12, 12}, {15.5, 14}};
      [strokes addObject:Polyline(hands, 3)];
      break;
    }
    case VIIconDesktop:
      [strokes addObject:[UIBezierPath
                             bezierPathWithRoundedRect:CGRectMake(3.5, 4.5, 17, 11.5)
                                          cornerRadius:1.5]];
      [strokes addObject:Line(CGPointMake(12, 16), CGPointMake(12, 20))];
      [strokes addObject:Line(CGPointMake(8, 20), CGPointMake(16, 20))];
      break;
    case VIIconSettings:
      [strokes addObject:Circle(12, 12, 3)];
      [strokes addObject:Circle(12, 12, 6.5)];
      for (int i = 0; i < 8; ++i) {
        CGFloat a = i * M_PI / 4;
        UIBezierPath* tooth =
            Line(CGPointMake(12 + 6.5 * cos(a), 12 + 6.5 * sin(a)),
                 CGPointMake(12 + 9.3 * cos(a), 12 + 9.3 * sin(a)));
        tooth.lineWidth = 3;
        [strokes addObject:tooth];
      }
      break;
    case VIIconShield:
      break;  // (Drawn below.)
    case VIIconTrash: {
      [strokes addObject:Line(CGPointMake(4, 6.5), CGPointMake(20, 6.5))];
      CGPoint handle[] = {{9.5, 6.5}, {9.5, 4}, {14.5, 4}, {14.5, 6.5}};
      [strokes addObject:Polyline(handle, 4)];
      CGPoint can[] = {{6, 6.5}, {7.2, 20}, {16.8, 20}, {18, 6.5}};
      [strokes addObject:Polyline(can, 4)];
      [strokes addObject:Line(CGPointMake(10, 10), CGPointMake(10, 16.5))];
      [strokes addObject:Line(CGPointMake(14, 10), CGPointMake(14, 16.5))];
      break;
    }
    case VIIconTabs: {
      // (A window with a tab on its top, and the clock of "recent".)
      CGPoint window[] = {{3.5, 7.5}, {3.5, 4.5}, {11, 4.5}, {11, 7.5},
                          {20.5, 7.5}, {20.5, 11}};
      [strokes addObject:Polyline(window, 6)];
      CGPoint side[] = {{3.5, 7.5}, {3.5, 19.5}, {11, 19.5}};
      [strokes addObject:Polyline(side, 3)];
      [strokes addObject:Circle(17, 16.5, 4.5)];
      CGPoint hands[] = {{17, 14}, {17, 16.5}, {18.8, 17.6}};
      [strokes addObject:Polyline(hands, 3)];
      break;
    }
    case VIIconCopy:
      [strokes addObject:[UIBezierPath
                             bezierPathWithRoundedRect:CGRectMake(8.5, 8.5, 11, 12)
                                          cornerRadius:1.5]];
      {
        CGPoint back[] = {{5, 16}, {5, 4.5}, {15.5, 4.5}};
        [strokes addObject:Polyline(back, 3)];
      }
      break;
  }
  if (icon == VIIconShield) {
    UIBezierPath* shield = [UIBezierPath bezierPath];
    [shield moveToPoint:CGPointMake(12, 3)];
    [shield addLineToPoint:CGPointMake(19, 6)];
    [shield addLineToPoint:CGPointMake(19, 11)];
    [shield addCurveToPoint:CGPointMake(12, 21)
              controlPoint1:CGPointMake(19, 15.5)
              controlPoint2:CGPointMake(16, 19.5)];
    [shield addCurveToPoint:CGPointMake(5, 11)
              controlPoint1:CGPointMake(8, 19.5)
              controlPoint2:CGPointMake(5, 15.5)];
    [shield addLineToPoint:CGPointMake(5, 6)];
    [shield closePath];
    [strokes addObject:shield];
  }
  for (UIBezierPath* path in fills) {
    [path fill];
  }
  for (UIBezierPath* path in strokes) {
    if (path.lineWidth == 1) {  // (UIBezierPath's own default.)
      path.lineWidth = 2;
    }
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    [path stroke];
  }
}

}  // namespace

UIImage* VIIconImage(VIIcon icon, CGFloat size, UIColor* color) {
  static NSCache* cache = [[NSCache alloc] init];
  CGFloat r, g, b, a;
  if (![color getRed:&r green:&g blue:&b alpha:&a]) {
    r = g = b = 0;
    a = 1;
  }
  NSString* key =
      [NSString stringWithFormat:@"%d %.1f %.3f %.3f %.3f %.3f", (int)icon,
                                 size, r, g, b, a];
  if (UIImage* image = [cache objectForKey:key]) {
    return image;
  }
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  CGContextRef context = UIGraphicsGetCurrentContext();
  CGContextScaleCTM(context, size / 24, size / 24);
  [color setStroke];
  [color setFill];
  Draw(icon);
  UIImage* image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  [cache setObject:image forKey:key];
  return image;
}

@interface VIPalette ()
@property(nonatomic, readwrite) BOOL dark;
@property(nonatomic, readwrite, strong) UIColor* toolbar;
@property(nonatomic, readwrite, strong) UIColor* field;
@property(nonatomic, readwrite, strong) UIColor* icon;
@property(nonatomic, readwrite, strong) UIColor* disabledIcon;
@property(nonatomic, readwrite, strong) UIColor* text;
@property(nonatomic, readwrite, strong) UIColor* secondaryText;
@property(nonatomic, readwrite, strong) UIColor* accent;
@property(nonatomic, readwrite, strong) UIColor* divider;
@property(nonatomic, readwrite, strong) UIColor* ground;
@property(nonatomic, readwrite, strong) UIColor* card;
@property(nonatomic, readwrite, strong) UIColor* menu;
@property(nonatomic, readwrite, strong) UIColor* highlight;
@end

@implementation VIPalette

@synthesize dark = _dark;
@synthesize toolbar = _toolbar;
@synthesize field = _field;
@synthesize icon = _icon;
@synthesize disabledIcon = _disabledIcon;
@synthesize text = _text;
@synthesize secondaryText = _secondaryText;
@synthesize accent = _accent;
@synthesize divider = _divider;
@synthesize ground = _ground;
@synthesize card = _card;
@synthesize menu = _menu;
@synthesize highlight = _highlight;

+ (VIPalette*)current {
  static VIPalette* light = [VIPalette paletteDark:NO];
  static VIPalette* dark = [VIPalette paletteDark:YES];
  return [VIStore sharedStore].darkTheme ? dark : light;
}

+ (VIPalette*)paletteDark:(BOOL)dark {
  VIPalette* p = [[VIPalette alloc] init];
  p.dark = dark;
  if (dark) {
    p.toolbar = RGB(0x000000);
    p.field = RGB(0x232427);
    p.icon = RGB(0xe8eaed);
    p.disabledIcon = RGB(0x5f6368);
    p.text = RGB(0xe8eaed);
    p.secondaryText = RGB(0x9aa0a6);
    p.accent = RGB(0x8ab4f8);
    p.divider = RGB(0x3c4043);
    p.ground = RGB(0x000000);
    p.card = RGB(0x232427);
    p.menu = RGB(0x202124);
    p.highlight = RGB(0x303134);
  } else {
    p.toolbar = RGB(0xffffff);
    p.field = RGB(0xf1f3f4);
    p.icon = RGB(0x5f6368);
    p.disabledIcon = RGB(0xc4c7c5);
    p.text = RGB(0x202124);
    p.secondaryText = RGB(0x5f6368);
    p.accent = RGB(0x1a73e8);
    p.divider = RGB(0xdadce0);
    p.ground = RGB(0xe8eaed);
    p.card = RGB(0xffffff);
    p.menu = RGB(0xffffff);
    p.highlight = RGB(0xe8eaed);
  }
  return p;
}

@end
