// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The application delegate, in place of content_shell's
// shell_application_ios.mm, which starts the engine from
// application:willFinishLaunchingWithOptions: (iOS 6) and shows its window
// through a UIScene (iOS 13). Here the engine starts from
// application:didFinishLaunchingWithOptions: (iOS 3), and the platform
// delegate shows the window itself (vi_platform_delegate.mm).

#include "content/shell/app/ios/shell_application_ios.h"

#import <UIKit/UIKit.h>

#include <unistd.h>

#include <memory>

#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/strings/sys_string_conversions.h"
#include "content/public/app/content_main.h"
#include "content/public/app/content_main_runner.h"
#include "content/public/browser/browser_task_traits.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/web_contents.h"
#include "content/shell/app/shell_main_delegate.h"
#include "content/shell/browser/shell.h"
#include "url/gurl.h"
#import "venetium_ios/shell/vi_browser.h"

static int g_argc = 0;
static const char** g_argv = nullptr;
// The engine's, never destroyed: when iOS closes the app (UIKit's exit()),
// a static unique_ptr's destructor tore the engine down under its running
// threads and crashed (ContentMainRunnerImpl's destructor), as Chrome
// leaves its own to the process's end.
static content::ContentMainRunner* g_main_runner = nullptr;
static content::ShellMainDelegate* g_main_delegate = nullptr;

@interface VenetiumAppDelegate : NSObject <UIApplicationDelegate>
@end

@implementation VenetiumAppDelegate

- (BOOL)application:(UIApplication*)application
    didFinishLaunchingWithOptions:(NSDictionary*)launchOptions {
  g_main_delegate = new content::ShellMainDelegate();
  content::ContentMainParams params(g_main_delegate);
  params.argc = g_argc;
  params.argv = g_argv;
  g_main_runner = content::ContentMainRunner::Create().release();
  content::RunContentProcess(std::move(params), g_main_runner);
  return YES;
}

// venetium://open?url=ADDRESS (percent-encoded): the address in the selected
// tab, from another app or a computer's test (uiopen over SSH).
- (BOOL)application:(UIApplication*)application
              openURL:(NSURL*)url
    sourceApplication:(NSString*)sourceApplication
           annotation:(id)annotation {
  NSString* prefix = @"venetium://open?url=";
  NSString* text = url.absoluteString;
  // venetium://ui?do=NAME: a command of the interface, for a computer's test
  // (VIBrowserController's performCommand:).
  NSString* command = @"venetium://ui?do=";
  if ([text hasPrefix:command]) {
    NSString* name = [text substringFromIndex:command.length];
    dispatch_async(dispatch_get_main_queue(), ^{
      [[VIBrowserController sharedController] performCommand:name];
    });
    return YES;
  }
  if (![text hasPrefix:prefix]) {
    return NO;
  }
  NSString* address = [[text substringFromIndex:prefix.length]
      stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
  GURL gurl(base::SysNSStringToUTF8(address ?: @""));
  if (!gurl.is_valid()) {
    return NO;
  }
  // (After the start's tasks: the window may not be there yet.)
  content::GetUIThreadTaskRunner({})->PostTask(
      FROM_HERE, base::BindOnce(
                     [](const GURL& gurl) {
                       [[VIBrowserController sharedController] openURL:gurl];
                     },
                     gurl));
  return YES;
}

// In the background the selected tab's page is hidden, as a tab behind
// another: it draws nothing, and its video-only media pauses. (Then the GPU
// thread parks, content/gpu/in_process_gpu_thread_ios.mm: iOS stops an app
// that gives OpenGL ES work in the background.) The tabs are saved.
//
// On a device of 256 MB (an iPad 1) the app then ends, as iOS would close it:
// there the system is short of memory with a page open, pages in the app's
// code again and again, and UIKit's suspension did not end within the 10 s
// SpringBoard allows (0x8badf00d); suspended, it was the first app iOS ended
// for memory anyway. The tabs open again at the next start.
- (void)applicationDidEnterBackground:(UIApplication*)application {
  LOG(WARNING) << "vi: the app goes to the background";
  [[VIBrowserController sharedController] didEnterBackground];
  if ([NSProcessInfo processInfo].physicalMemory <= 384ull * 1024 * 1024) {
    LOG(WARNING) << "vi: 256 MB: the app ends in the background";
    _exit(0);
  }
}

// iOS closes the app (UIKit's exit() comes after this): the tabs are saved,
// and the process ends at once. exit()'s static destructors tore down an
// engine whose threads still ran, and every close left a crash report.
- (void)applicationWillTerminate:(UIApplication*)application {
  LOG(WARNING) << "vi: iOS closes the app";
  [[VIBrowserController sharedController] didEnterBackground];
  _exit(0);
}

// (Once the GPU thread is back too, after
// UIApplicationWillEnterForegroundNotification.)
- (void)applicationDidBecomeActive:(UIApplication*)application {
  [[VIBrowserController sharedController] didBecomeActive];
}

@end

int RunShellApplication(int argc, const char** argv) {
  g_argc = argc;
  g_argv = argv;
  @autoreleasepool {
    return UIApplicationMain(argc, const_cast<char**>(argv), nil,
                             NSStringFromClass([VenetiumAppDelegate class]));
  }
}
