// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// content_shell's platform delegate for iOS 5 and later, in place of
// shell_platform_delegate_ios.mm, which lays its window out with UIStackView
// (iOS 9) and constraint anchors (iOS 9), asks through UIAlertController
// (iOS 8) and shows the window through a UIScene (iOS 13). Here: frames and
// autoresizing masks, which every iOS has, and the window made key at once.
//
// Its windows are the tabs of Venetium's interface (vi_browser.h), which
// this hands them to. And the process's checks: its threads' stacks and its
// address space in the log, and memory pressure when the address space runs
// short.

#include "content/shell/browser/shell_platform_delegate.h"

#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>

#include <algorithm>
#include <atomic>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/memory_pressure_listener.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "base/system/sys_info.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "build/build_config.h"
#include "content/public/browser/browser_task_traits.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/web_contents.h"
#include "content/shell/browser/shell.h"
#include "content/shell/browser/shell_content_browser_client.h"
#include "content/shell/browser/shell_file_select_helper.h"
#include "partition_alloc/buildflags.h"
#if defined(ARCH_CPU_ARMEL) && PA_BUILDFLAG(USE_PARTITION_ALLOC)
#include "partition_alloc/memory_reclaimer.h"
#endif
#include "ui/display/screen.h"
#include "ui/gfx/native_ui_types.h"
#include "url/gurl.h"
#include "venetium_ios/shell/vi_ad_block.h"
#import "venetium_ios/shell/vi_browser.h"

// (libproc's: a mapped file's path, compat/libsystem.c's where iOS 5 has it
// not.)
extern "C" int proc_regionfilename(int pid, uint64_t address, void* buffer,
                                   uint32_t buffer_size);

namespace {

// For the first seconds, the browser's UI and IO threads say in the log that
// they run their tasks: which of them does not, when the engine stalls on a
// device. With Venetium's debug file (vi_main.cc), as the snapshots at start.
std::atomic_int g_io_beats = 0;

// A word of this process's memory, or 0 where none can be read.
uintptr_t ReadWord(uintptr_t address) {
  uintptr_t value = 0;
  vm_size_t size = sizeof(value);
  if (vm_read_overwrite(mach_task_self(), address, sizeof(value),
                        reinterpret_cast<vm_address_t>(&value),
                        &size) != KERN_SUCCESS) {
    return 0;
  }
  return value;
}

// Every thread's name and stack (its pc, lr and the frame pointer chain), in
// the log: what a crash report would say, without one. Each thread is stopped
// only while its registers and frames are read: nothing that could take a
// lock (the log's, malloc's) happens before it runs again.
// The address space by the regions' tags and the files mapped: what a
// mapping that fails finds no room among.
void LogAddressSpace() {
  // The address space by the regions' tags (VM_MEMORY_*: malloc's, stacks,
  // IOKit's, the allocators' own), and its largest gap: what a mapping of
  // that size or less finds room in.
  std::map<unsigned, uint64_t> by_tag;
  // In RAM, and of that dirty (what iOS, with no swap, cannot take back but
  // by ending the process), in pages.
  std::map<unsigned, uint64_t> resident_by_tag;
  std::map<unsigned, uint64_t> dirty_by_tag;
  std::map<std::string, uint64_t> by_file;
  vm_address_t address = 0;
  vm_address_t end_of_last = 0;
  uint64_t largest_gap = 0;
  uint64_t file_backed = 0;
  // The address space's first GB by 2 MB: what holds each (its last region's
  // kind), "." where nothing does; and the gaps of 2 MB and more.
  constexpr vm_address_t kStep = 2 * 1024 * 1024;
  std::string map(512, '.');
  std::ostringstream gaps;
  for (;;) {
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    if (vm_region_recurse_64(mach_task_self(), &address, &size, &depth,
                             reinterpret_cast<vm_region_recurse_info_t>(&info),
                             &count) != KERN_SUCCESS) {
      break;
    }
    if (address > end_of_last && address - end_of_last > largest_gap) {
      largest_gap = address - end_of_last;
    }
    if (address > end_of_last && address - end_of_last >= kStep) {
      gaps << " " << (address - end_of_last) / (1024 * 1024) << "@0x"
           << std::hex << end_of_last << std::dec;
    }
    // P PartitionAlloc's, V V8's, G IOKit's (the GPU's), S stacks, M
    // malloc's, F a file's, A other anonymous memory, O the rest.
    char kind = info.user_tag == 253   ? 'P'
                : info.user_tag == 255 ? 'V'
                : info.user_tag == 21  ? 'G'
                : info.user_tag == 30  ? 'S'
                : (info.user_tag >= 1 && info.user_tag <= 11) ? 'M'
                : info.external_pager  ? 'F'
                : info.user_tag == 0   ? 'A'
                                       : 'O';
    for (vm_address_t step = address / kStep;
         step < map.size() && step * kStep < address + size; ++step) {
      map[step] = kind;
    }
    by_tag[info.user_tag] += size;
    if (!info.is_submap) {
      // (A file's pages under its own tag, F.)
      unsigned key = info.external_pager ? 1000 : info.user_tag;
      resident_by_tag[key] += info.pages_resident;
      dirty_by_tag[key] += info.pages_dirtied;
    }
    if (info.external_pager) {
      file_backed += size;
      char name[1024] = {};
      if (proc_regionfilename(getpid(), address, name, sizeof(name)) > 0) {
        by_file[name] += size;
      }
    }
    end_of_last = address + size;
    address += size;
  }
  std::ostringstream tags;
  for (const auto& [tag, size] : by_tag) {
    if (size >= 4 * 1024 * 1024) {
      tags << " " << tag << ":" << size / (1024 * 1024);
    }
  }
  LOG(ERROR) << "vi: address space, MB by tag:" << tags.str()
             << "; file-backed " << file_backed / (1024 * 1024)
             << "; largest gap " << largest_gap / (1024 * 1024) << " MB";
  std::ostringstream resident;
  for (const auto& [tag, pages] : resident_by_tag) {
    if (pages * vm_page_size >= 1024 * 1024) {
      resident << " " << (tag == 1000 ? std::string("F") : std::to_string(tag))
               << ":" << pages * vm_page_size / (1024 * 1024) << "("
               << dirty_by_tag[tag] * vm_page_size / (1024 * 1024) << ")";
    }
  }
  LOG(ERROR) << "vi: in RAM, MB by tag (dirty; F files):" << resident.str();
  LOG(ERROR) << "vi: address space by 2 MB: " << map;
  LOG(ERROR) << "vi: gaps of 2 MB and more, MB at:" << gaps.str();
  std::ostringstream files;
  for (const auto& [file, size] : by_file) {
    if (size >= 2 * 1024 * 1024) {
      files << " " << file << ":" << size / (1024 * 1024);
    }
  }
  LOG(ERROR) << "vi: mapped files of 2 MB and more, MB:" << files.str();
}

void LogThreads(const char* why) {
  LOG(ERROR) << "vi: threads, " << why << "; slide 0x" << std::hex
             << _dyld_get_image_vmaddr_slide(0);
  // The process's memory: what is in RAM, and its address space (a 32-bit
  // process's runs out before a device's RAM does).
  task_basic_info_data_t basic = {};
  mach_msg_type_number_t basic_count = TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), TASK_BASIC_INFO,
                reinterpret_cast<task_info_t>(&basic),
                &basic_count) == KERN_SUCCESS) {
    LOG(ERROR) << "vi: memory resident " << std::dec
               << basic.resident_size / (1024 * 1024) << " MB, virtual "
               << basic.virtual_size / (1024 * 1024) << " MB";
  }
  LogAddressSpace();
  thread_act_array_t threads = nullptr;
  mach_msg_type_number_t thread_count = 0;
  if (task_threads(mach_task_self(), &threads, &thread_count) !=
      KERN_SUCCESS) {
    return;
  }
  mach_port_t self = mach_thread_self();
  for (mach_msg_type_number_t i = 0; i < thread_count; ++i) {
    constexpr int kMaxFrames = 40;
    uintptr_t frames[kMaxFrames];
    int frame_count = 0;
#if defined(__arm__)
    if (threads[i] != self && thread_suspend(threads[i]) == KERN_SUCCESS) {
      arm_thread_state_t state;
      mach_msg_type_number_t state_count = ARM_THREAD_STATE_COUNT;
      if (thread_get_state(threads[i], ARM_THREAD_STATE,
                           reinterpret_cast<thread_state_t>(&state),
                           &state_count) == KERN_SUCCESS) {
        frames[frame_count++] = state.__pc;
        frames[frame_count++] = state.__lr;
        // r7: Apple's ARM frame pointer, {previous r7, return address}.
        uintptr_t fp = state.__r[7];
        while (frame_count < kMaxFrames && fp && !(fp & 3)) {
          uintptr_t next = ReadWord(fp);
          uintptr_t ret = ReadWord(fp + 4);
          if (!ret) {
            break;
          }
          frames[frame_count++] = ret;
          if (next <= fp) {
            break;
          }
          fp = next;
        }
      }
      thread_resume(threads[i]);
    }
#endif
    char name[64] = "";
    if (pthread_t thread = pthread_from_mach_thread_np(threads[i])) {
      pthread_getname_np(thread, name, sizeof(name));
    }
    // How busy: the scheduler's recent CPU use (of TH_USAGE_SCALE) and the
    // CPU time so far.
    thread_basic_info_data_t basic;
    mach_msg_type_number_t basic_count = THREAD_BASIC_INFO_COUNT;
    int cpu = -1;
    double cpu_seconds = 0;
    if (thread_info(threads[i], THREAD_BASIC_INFO,
                    reinterpret_cast<thread_info_t>(&basic),
                    &basic_count) == KERN_SUCCESS) {
      cpu = basic.cpu_usage * 100 / TH_USAGE_SCALE;
      cpu_seconds = basic.user_time.seconds +
                    basic.user_time.microseconds / 1e6 +
                    basic.system_time.seconds +
                    basic.system_time.microseconds / 1e6;
    }
    std::string stack;
    for (int f = 0; f < frame_count; ++f) {
      Dl_info info;
      uintptr_t pc = frames[f] & ~uintptr_t{1};  // (Thumb's bit.)
      char frame[160];
      if (dladdr(reinterpret_cast<void*>(pc), &info) && info.dli_fname &&
          info.dli_fbase != _dyld_get_image_header(0)) {
        const char* lib = strrchr(info.dli_fname, '/');
        snprintf(frame, sizeof(frame), " %s!%s+%lu", lib ? lib + 1 : "?",
                 info.dli_sname ? info.dli_sname : "?",
                 static_cast<unsigned long>(
                     pc - reinterpret_cast<uintptr_t>(info.dli_saddr)));
      } else {
        snprintf(frame, sizeof(frame), " 0x%lx",
                 static_cast<unsigned long>(frames[f]));
      }
      stack += frame;
    }
    LOG(ERROR) << "vi: thread " << i << " '" << name << "' cpu " << cpu
               << "% " << cpu_seconds << " s:" << stack;
    mach_port_deallocate(mach_task_self(), threads[i]);
  }
  mach_port_deallocate(mach_task_self(), self);
  vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(threads),
                thread_count * sizeof(thread_act_t));
}

// The screen, in Venetium's documents (snapshot-N.png): what a test from a
// computer sees of the page. The page is an OpenGL ES layer, which
// renderInContext: does not draw: the screen's own image (UIKit's, iOS 7's
// or iOS 3 to 6's) where there is one.
UIImage* ScreenImage() {
  using CreateScreenUIImage = UIImage* (*)();
  if (auto create = reinterpret_cast<CreateScreenUIImage>(
          dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage"))) {
    return create();
  }
  using GetScreenImage = CGImageRef (*)();
  if (auto get = reinterpret_cast<GetScreenImage>(
          dlsym(RTLD_DEFAULT, "UIGetScreenImage"))) {
    if (CGImageRef screen = get()) {
      UIImage* image = [UIImage imageWithCGImage:screen];
      CGImageRelease(screen);
      return image;
    }
  }
  UIWindow* window = [UIApplication sharedApplication].keyWindow;
  if (!window) {
    return nil;
  }
  UIGraphicsBeginImageContextWithOptions(window.bounds.size, YES, 1.0);
  [window.layer renderInContext:UIGraphicsGetCurrentContext()];
  UIImage* image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}

// Venetium's documents, vi_main.cc's: the app's Documents, or
// Library/Venetium installed in /Applications.
NSString* DocumentsDirectory() {
  const char* vi_documents = getenv("VI_DOCUMENTS");
  return vi_documents ? [NSString stringWithUTF8String:vi_documents]
                      : [NSSearchPathForDirectoriesInDomains(
                            NSDocumentDirectory, NSUserDomainMask, YES)
                            objectAtIndex:0];
}

void WriteSnapshot(int n) {
  UIImage* image = ScreenImage();
  if (!image) {
    return;
  }
  NSString* path = [DocumentsDirectory()
      stringByAppendingPathComponent:[NSString stringWithFormat:
                                                   @"snapshot-%d.png", n]];
  [UIImagePNGRepresentation(image) writeToFile:path atomically:YES];
  LOG(WARNING) << "vi: snapshot " << base::SysNSStringToUTF8(path);
}

void Heartbeat(const char* thread, int count) {
  LOG(WARNING) << "vi: " << thread << " thread alive (" << count << ")";
  bool on_ui = strcmp(thread, "UI") == 0;
  if (!on_ui) {
    ++g_io_beats;
  }
  // An IO thread that has run no task is stuck in one: where, twice, to see
  // whether it moves.
  if (on_ui && (count == 3 || count == 5) && g_io_beats == 0) {
    LogThreads("the IO thread has run no task");
  }
  if (on_ui && (count == 4 || count == 10)) {
    WriteSnapshot(count);
  }
  if (count >= 10) {
    return;
  }
  scoped_refptr<base::SequencedTaskRunner> runner =
      base::SequencedTaskRunner::GetCurrentDefault();
  runner->PostDelayedTask(FROM_HERE,
                          base::BindOnce(&Heartbeat, thread, count + 1),
                          base::Seconds(2));
}

// SIGUSR1 (killall -USR1 Venetium over SSH): every thread's stack in the
// log, and the window's snapshot, whenever a test wants them, a stuck main
// thread or not (the stacks are taken on a queue of libdispatch's).
void HandleDumpSignal() {
  signal(SIGUSR1, SIG_IGN);
  static dispatch_source_t source = dispatch_source_create(
      DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0,
      dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0));
  dispatch_source_set_event_handler(source, ^{
    static int n = 0;
    int now = ++n;
    LogThreads("SIGUSR1");
    dispatch_async(dispatch_get_main_queue(), ^{
      WriteSnapshot(100 + now);
    });
  });
  dispatch_resume(source);
}

// The address space's room: its gaps together, and the largest of them.
struct AddressSpaceRoom {
  uint64_t free = 0;
  uint64_t largest_gap = 0;
};

AddressSpaceRoom MeasureAddressSpace() {
  AddressSpaceRoom room;
  vm_address_t address = 0;
  vm_address_t end_of_last = 0;
  for (;;) {
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    if (vm_region_recurse_64(mach_task_self(), &address, &size, &depth,
                             reinterpret_cast<vm_region_recurse_info_t>(&info),
                             &count) != KERN_SUCCESS) {
      break;
    }
    if (address > end_of_last) {
      room.free += address - end_of_last;
      room.largest_gap = std::max<uint64_t>(room.largest_gap,
                                            address - end_of_last);
    }
    end_of_last = address + size;
    address += size;
  }
  return room;
}

// The process's memory in RAM.
uint64_t ResidentBytes() {
  task_basic_info_data_t basic = {};
  mach_msg_type_number_t basic_count = TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), TASK_BASIC_INFO,
                reinterpret_cast<task_info_t>(&basic),
                &basic_count) != KERN_SUCCESS) {
    return 0;
  }
  return basic.resident_size;
}

void NotifyEngineMemoryPressure(base::MemoryPressureLevel level) {
  base::MemoryPressureListener::NotifyMemoryPressure(level);
#if defined(ARCH_CPU_ARMEL) && PA_BUILDFLAG(USE_PARTITION_ALLOC)
  if (level != base::MEMORY_PRESSURE_LEVEL_CRITICAL ||
      !base::SysInfo::IsLowEndDevice()) {
    return;
  }

  // UIKit and the address-space watcher can report the same pressure event.
  // Give GC and tab discards time to release allocations before purging.
  static base::TimeTicks last_reclaim;
  static std::atomic_bool reclaim_pending = false;
  const auto now = base::TimeTicks::Now();
  if ((!last_reclaim.is_null() && now - last_reclaim < base::Seconds(5)) ||
      reclaim_pending.exchange(true, std::memory_order_relaxed)) {
    return;
  }
  last_reclaim = now;
  auto reclaim = base::BindOnce([] {
    partition_alloc::MemoryReclaimer::Instance()->ReclaimAll();
    reclaim_pending.store(false, std::memory_order_relaxed);
  });
  if (!base::ThreadPool::PostDelayedTask(
          FROM_HERE, {base::TaskPriority::BEST_EFFORT}, std::move(reclaim),
          base::Milliseconds(500))) {
    reclaim_pending.store(false, std::memory_order_relaxed);
  }
#endif
}

// A 32-bit process's address space runs out before an iPad's memory does,
// and no memory warning of iOS's says so: YouTube's video segments are
// ArrayBuffers of a few MB, each mapped on its own, which stay mapped after
// the page lets go of them until V8 collects them, when the memory they take
// says to, not the room left. So the room, every 2 s: when it runs low, the
// memory pressure iOS's warning would be. Moderate, V8 starts to collect;
// critical, it collects at once and Blink's caches and the GPU's let go.
//
// And the RAM it takes, of a device's: iOS 5 to 7 tell Chromium of no
// memory pressure (their libdispatch has no source of it, UIKit's warning
// comes late, and then iOS kills the app): moderate from a third of the
// device's memory, critical from 45% (170 and 230 MB of 512). On 256 MB,
// where the GPU's wired memory takes a larger part, from 28% and 34% (69
// and 84 MB of an iPad 1's 247: iOS ended it at 90 to 113).
void WatchAddressSpace() {
  static dispatch_source_t timer = dispatch_source_create(
      DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
      dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
  dispatch_source_set_timer(timer,
                            dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                            2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
  dispatch_source_set_event_handler(timer, ^{
    constexpr uint64_t kMB = 1024 * 1024;
    static base::TimeTicks last_notified;
    static base::TimeTicks last_map_dump;
    AddressSpaceRoom room = MeasureAddressSpace();
    static const uint64_t physical = [NSProcessInfo processInfo].physicalMemory;
    static const bool little = physical <= 384 * kMB;
    static const uint64_t critical_resident =
        physical * (little ? 34 : 45) / 100;
    static const uint64_t moderate_resident =
        little ? physical * 28 / 100 : physical / 3;
    uint64_t resident = ResidentBytes();
    base::MemoryPressureLevel level;
    base::TimeDelta interval;
    if (room.largest_gap < 12 * kMB || room.free < 48 * kMB ||
        resident > critical_resident) {
      level = base::MEMORY_PRESSURE_LEVEL_CRITICAL;
      interval = base::Seconds(5);
    } else if (room.largest_gap < 24 * kMB || room.free < 96 * kMB ||
               resident > moderate_resident) {
      level = base::MEMORY_PRESSURE_LEVEL_MODERATE;
      interval = base::Seconds(10);
    } else {
      return;
    }
    base::TimeTicks now = base::TimeTicks::Now();
    if (!last_notified.is_null() && now - last_notified < interval) {
      return;
    }
    last_notified = now;
    LOG(WARNING) << "vi: memory low: " << resident / kMB
                 << " MB resident; address space " << room.free / kMB
                 << " MB free, largest gap " << room.largest_gap / kMB
                 << " MB: memory pressure "
                 << (level == base::MEMORY_PRESSURE_LEVEL_CRITICAL
                         ? "critical"
                         : "moderate");
    // Critical pressure also releases pages held by background tabs.
    const bool critical = level == base::MEMORY_PRESSURE_LEVEL_CRITICAL;
    if (critical) {
      dispatch_async(dispatch_get_main_queue(), ^{
        [[VIBrowserController sharedController] discardBackgroundTabs];
      });
    }
    // (On the UI thread: memory pressure's listeners are told from there.)
    content::GetUIThreadTaskRunner({})->PostTask(
        FROM_HERE,
        base::BindOnce(&NotifyEngineMemoryPressure, level));

    // Mapping and naming every region can take seconds during playback.
    // Queue reclamation first and keep detailed dumps off the recovery cadence.
    if (critical && (last_map_dump.is_null() ||
                     now - last_map_dump >= base::Seconds(60))) {
      last_map_dump = now;
      LogAddressSpace();
    }
  });
  dispatch_resume(timer);
  // UIKit's memory warning (the tabs behind close their pages, vi_browser.mm)
  // is critical memory pressure for the engine too: its caches let go.
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                  object:nil
                   queue:[NSOperationQueue mainQueue]
              usingBlock:^(NSNotification*) {
                LOG(WARNING) << "vi: iOS's memory warning, "
                             << ResidentBytes() / (1024 * 1024)
                             << " MB resident: memory pressure critical";
                content::GetUIThreadTaskRunner({})->PostTask(
                    FROM_HERE,
                    base::BindOnce(
                        &NotifyEngineMemoryPressure,
                        base::MEMORY_PRESSURE_LEVEL_CRITICAL));
              }];
}

// SIGUSR2 (killall -USR2 Venetium over SSH): the commands a computer's test
// wrote in Venetium's documents ("command"), one a line: "open ADDRESS", or
// a command of the interface (VIBrowserController's performCommand:), as
// venetium:// URLs give them where uiopen can (iOS 7's opens no app's URL:
// LaunchServices' error 9).
void HandleCommandSignal() {
  signal(SIGUSR2, SIG_IGN);
  static dispatch_source_t source = dispatch_source_create(
      DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, dispatch_get_main_queue());
  dispatch_source_set_event_handler(source, ^{
    NSString* path =
        [DocumentsDirectory() stringByAppendingPathComponent:@"command"];
    NSString* text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    VIBrowserController* browser = [VIBrowserController sharedController];
    for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
      NSString* command = [line
          stringByTrimmingCharactersInSet:[NSCharacterSet
                                              whitespaceAndNewlineCharacterSet]];
      if (!command.length) {
        continue;
      }
      LOG(WARNING) << "vi: command " << base::SysNSStringToUTF8(command);
      if ([command hasPrefix:@"open "]) {
        GURL url(base::SysNSStringToUTF8([command substringFromIndex:5]));
        if (url.is_valid()) {
          [browser openURL:url];
        }
      } else {
        [browser performCommand:command];
      }
    }
  });
  dispatch_resume(source);
}

void StartHeartbeats() {
  HandleDumpSignal();
  HandleCommandSignal();
  // (With Venetium's debug file only: vi_main.cc.)
  if (!getenv("VI_DEBUG")) {
    return;
  }
  content::GetUIThreadTaskRunner({})->PostTask(
      FROM_HERE, base::BindOnce(&Heartbeat, "UI", 0));
  content::GetIOThreadTaskRunner({})->PostTask(
      FROM_HERE, base::BindOnce(&Heartbeat, "IO", 0));
}

}  // namespace

namespace content {

struct ShellPlatformDelegate::ShellData {};

namespace {

// The windows whose page is fullscreen.
std::set<Shell*>& FullscreenShells() {
  static base::NoDestructor<std::set<Shell*>> shells;
  return *shells;
}

}  // namespace

struct ShellPlatformDelegate::PlatformData {};

ShellPlatformDelegate::ShellPlatformDelegate() = default;
ShellPlatformDelegate::~ShellPlatformDelegate() = default;

namespace {

// iOS's colour emoji, read once while the address space has room: iOS 7's
// CoreText takes 24 MB in one piece for them (AppleColorEmoji@2x.ttf) at the
// first emoji. A fragmented address space later had no 24 MB in one piece,
// and an emoji ended the process. Not on iOS 5 and 6, whose CoreText maps the
// font's file only when it draws an emoji: read early, it would stay mapped
// (32 MB of an emoji theme's on an iPhone 4S) through pages without any.
void ReadColorEmojiEarly() {
  if (kCFCoreFoundationVersionNumber < 847.20) {  // iOS 7.0
    return;
  }
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
      dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        CTFontRef font =
            CTFontCreateWithName(CFSTR("AppleColorEmoji"), 20, nullptr);
        if (!font) {
          return;
        }
        // U+1F600, a grinning face.
        UniChar characters[2] = {0xD83D, 0xDE00};
        CGGlyph glyphs[2] = {};
        if (CTFontGetGlyphsForCharacters(font, characters, glyphs, 2) &&
            glyphs[0]) {
          uint32_t pixels[32 * 32] = {};
          CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
          CGContextRef context = CGBitmapContextCreate(
              pixels, 32, 32, 8, 32 * 4, space,
              kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
          CGPoint origin = CGPointMake(4, 6);
          if (context) {
            CTFontDrawGlyphs(font, glyphs, &origin, 1, context);
            CGContextRelease(context);
          }
          CGColorSpaceRelease(space);
        }
        CFRelease(font);
        LOG(WARNING) << "vi: colour emoji read";
      });
}

}  // namespace

void ShellPlatformDelegate::Initialize(const gfx::Size& default_window_size) {
  screen_ = std::make_unique<display::ScopedNativeScreen>();
  // The browser loads the filter lists when its settings enable blocking.
  ShellContentBrowserClient::Get()->set_create_throttles_for_navigation_callback(
      base::BindRepeating(&venetium::AddAdBlockThrottle));
  // (The browser's window, shown at once.)
  [VIBrowserController sharedController];
  StartHeartbeats();
  ReadColorEmojiEarly();
  WatchAddressSpace();
}

void ShellPlatformDelegate::CreatePlatformWindow(
    Shell* shell,
    const gfx::Size& initial_size) {
  DCHECK(!shell_data_map_.contains(shell));
  shell_data_map_[shell];
  [[VIBrowserController sharedController] addShell:shell];
}

gfx::NativeWindow ShellPlatformDelegate::GetNativeWindow(Shell* shell) {
  return gfx::NativeWindow([VIBrowserController sharedController].window);
}

void ShellPlatformDelegate::CleanUp(Shell* shell) {
  DCHECK(shell_data_map_.contains(shell));
  shell_data_map_.erase(shell);
  FullscreenShells().erase(shell);
  [[VIBrowserController sharedController] removeShell:shell];
}

void ShellPlatformDelegate::SetContents(Shell* shell) {
  [[VIBrowserController sharedController] attachContentsOfShell:shell];
}

void ShellPlatformDelegate::ResizeWebContent(Shell* shell,
                                             const gfx::Size& content_size) {}

void ShellPlatformDelegate::EnableUIControl(Shell* shell,
                                            UIControl control,
                                            bool is_enabled) {
  [[VIBrowserController sharedController] updateShell:shell];
}

void ShellPlatformDelegate::SetAddressBarURL(Shell* shell, const GURL& url) {
  [[VIBrowserController sharedController] updateShell:shell];
}

void ShellPlatformDelegate::SetIsLoading(Shell* shell, bool loading) {
  [[VIBrowserController sharedController] updateShell:shell];
}

void ShellPlatformDelegate::SetTitle(Shell* shell,
                                     const std::u16string& title) {
  [[VIBrowserController sharedController] updateShell:shell];
}

void ShellPlatformDelegate::MainFrameCreated(Shell* shell,
                                             RenderFrameHost* main_frame) {}

bool ShellPlatformDelegate::DestroyShell(Shell* shell) {
  return false;  // The shell destroys itself.
}

std::unique_ptr<ColorChooser> ShellPlatformDelegate::OpenColorChooser(
    WebContents* web_contents,
    SkColor color,
    const std::vector<blink::mojom::ColorSuggestionPtr>& suggestions) {
  // UIColorPickerViewController is iOS 14's; there is none before.
  return nullptr;
}

void ShellPlatformDelegate::RunFileChooser(
    RenderFrameHost* render_frame_host,
    scoped_refptr<FileSelectListener> listener,
    const blink::mojom::FileChooserParams& params) {
  ShellFileSelectHelper::RunFileChooser(render_frame_host, std::move(listener),
                                        params);
}

void ShellPlatformDelegate::ToggleFullscreenModeForTab(
    Shell* shell,
    WebContents* web_contents,
    bool enter_fullscreen) {
  FullscreenShells().erase(shell);
  if (enter_fullscreen) {
    FullscreenShells().insert(shell);
  }
  [[VIBrowserController sharedController] setFullscreen:enter_fullscreen
                                               forShell:shell];
}

bool ShellPlatformDelegate::IsFullscreenForTabOrPending(
    Shell* shell,
    const WebContents* web_contents) const {
  return FullscreenShells().contains(shell);
}

void ShellPlatformDelegate::FindReply(Shell* shell,
                                      int number_of_matches,
                                      int active_match_ordinal) {
  [[VIBrowserController sharedController] findReplyForShell:shell
                                                    matches:number_of_matches
                                                     active:active_match_ordinal];
}

}  // namespace content
