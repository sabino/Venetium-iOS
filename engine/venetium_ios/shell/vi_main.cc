// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Venetium's main(): content_shell's ContentAppMain (content/shell/app/
// shell_main.cc), with the switches that make the engine one process.
//
// iOS 5 has no BrowserEngineKit, with which Chromium for iOS launches its
// renderer, GPU and network processes; they run in the browser process as
// threads (--single-process, --in-process-gpu). Nor has it Metal, on which
// ANGLE draws on iOS: ANGLE draws on the device's OpenGL ES instead (its EAGL
// back end), which composites the frames and rasterizes the pages' tiles.

#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

#include <string>
#include <vector>

extern "C" int ContentAppMain(int argc, const char** argv);

namespace {

// Venetium's own files: its log, the screen's snapshots and the files that
// change how it runs (nogpu, jitless, nolowend). An app installed as an .ipa
// has a directory of its own (HOME), sandboxed: its Documents. One installed
// as a .deb is in /Applications, unsandboxed (which VideoToolbox's hardware
// decoder needs before iOS 8), and its HOME is the user's: Library/Venetium
// there.
std::string DocumentsDirectory(const char* executable, const char* home) {
  if (strncmp(executable, "/Applications/", strlen("/Applications/")) == 0) {
    std::string library = std::string(home) + "/Library/Venetium";
    mkdir(library.c_str(), 0755);
    return library;
  }
  return std::string(home) + "/Documents";
}

bool HasDocument(const std::string& documents, const char* name) {
  return access((documents + "/" + name).c_str(), F_OK) == 0;
}

// A device of 256 MB (an iPad 1, an iPhone 3GS, an iPod touch 4).
bool HasLittleMemory() {
  uint64_t memory = 0;
  size_t size = sizeof(memory);
  return sysctlbyname("hw.memsize", &memory, &size, nullptr, 0) == 0 &&
         memory <= 384ull * 1024 * 1024;
}

// iOS stops an app suspended in the background with a lock on a file outside
// an app's container (0xdead10cc), and all of an app's files are outside one
// in /Applications: OpenGL ES's shader cache too (Library/Caches/BUNDLE/
// com.apple.opengl/shaders.maps), which its driver keeps locked. A file in
// the directory's place leaves the driver without a cache (shaders are
// compiled anew each start; Chromium's own caches stay).
void BlockDriverShaderCache(const char* executable, const char* home) {
  if (strncmp(executable, "/Applications/", strlen("/Applications/")) != 0) {
    return;
  }
  std::string caches = std::string(home) + "/Library/Caches/";
  CFStringRef bundle_id = CFBundleGetIdentifier(CFBundleGetMainBundle());
  char id[256] = {};
  if (!bundle_id ||
      !CFStringGetCString(bundle_id, id, sizeof(id), kCFStringEncodingUTF8)) {
    return;
  }
  std::string app_caches = caches + id;
  std::string cache = app_caches + "/com.apple.opengl";
  struct stat info;
  if (stat(cache.c_str(), &info) == 0 && S_ISREG(info.st_mode)) {
    return;
  }
  if (DIR* dir = opendir(cache.c_str())) {
    while (dirent* entry = readdir(dir)) {
      if (strcmp(entry->d_name, ".") && strcmp(entry->d_name, "..")) {
        unlink((cache + "/" + entry->d_name).c_str());
      }
    }
    closedir(dir);
    rmdir(cache.c_str());
  }
  mkdir(app_caches.c_str(), 0755);
  if (int fd = open(cache.c_str(), O_CREAT | O_WRONLY, 0644); fd >= 0) {
    close(fd);
  }
}

}  // namespace

int main(int argc, char** argv) {
  static const char* const kSwitches[] = {
      "--single-process",
      "--in-process-gpu",
      // The engine's log (and a failed CHECK's message) in Venetium's
      // documents, which iOS before 10 has no system log of an app's for:
      // its warnings and errors (all of it, the pages' consoles too, with
      // debug).
      "--enable-logging",
      // A page's media plays with its sound before the page is touched (as
      // Chrome lets a site the user watches media on: content_shell keeps no
      // such record, and YouTube's player, unmuting, was paused instead).
      "--autoplay-policy=no-user-gesture-required",
      // A 32-bit process's address space, which runs out before an iPad's
      // memory does (vi_platform_delegate.mm): a page's media buffered ahead
      // up to Android Go's limits, 30 MB of video and 4 of sound, not a
      // desktop's 150 and 12.
      "--mse-video-buffer-size-limit-mb=30",
      "--mse-audio-buffer-size-limit-mb=4",
      // No LCD text (iOS draws none), so Blink composites a page's scrolling
      // boxes on a screen of scale 1 (an iPad 2's) too: else, to keep LCD
      // text, it scrolls them on the page's main thread, which a page's
      // JavaScript keeps busy for seconds on such a device, and a swipe went
      // unanswered (a phone's scale of 2 composites them anyway).
      "--disable-lcd-text",
  };
  // Less memory (but with nolowend in Venetium's documents, for comparing):
  static const char* const kLowMemorySwitches[] = {
      // Chromium's low-end mode, as on Android Go (which iOS never detects:
      // Android and ChromeOS do): an iPad 2's and an iPhone 4's 512 MB, and
      // a 32-bit address space. V8 optimizes for size, Skia's caches shrink
      // (24 MB of resources on a 512 MB device, 2 MB of glyphs), the raster's
      // staging buffers are a quarter, trivial 3D transforms make no layers.
      "--enable-low-end-device-mode",
      // Let V8 reclaim cold Sparkplug code along with cold bytecode. Active
      // functions still have the normal JavaScript and Wasm tiers available.
      "--js-flags=--flush-baseline-code",
      // (Not its 16-bit tiles for 512 MB: the tiles' memory is capped below
      // anyway, and they band gradients.)
      "--disable-rgba-4444-textures",
      // No back-forward cache: a page left would stay alive for Back (up to
      // six of them a tab), tens of MB each. Back loads it again, from the
      // HTTP cache.
      "--disable-back-forward-cache",
  };
  static const char* const kGpuSwitches[] = {
      "--use-gl=angle",
      "--use-angle=gles",
      // Skia's Ganesh on OpenGL ES (its Graphite needs Metal or Dawn).
      "--disable-skia-graphite",
      "--enable-gpu-rasterization",
      // Chromium's lists know no PowerVR SGX of an iPad's or iPhone's.
      "--ignore-gpu-blocklist",
      // Avoid allocating generic compositor and upload IOSurfaces. The
      // VideoToolbox decoder supplies its own NV12 SharedImages.
      "--disable-gpu-memory-buffer-compositor-resources",
      "--disable-gpu-memory-buffer-video-frames",
      // The tiles' memory and the GPU's cache of decoded images, which the
      // driver maps into the process: 48 MB (16 screens of an iPad's) and 24,
      // not a desktop's 512 and 192.
      "--force-gpu-mem-available-mb=48",
      "--force-gpu-mem-discardable-limit-mb=24",
      // (FallbackToSWIfGLES3NotSupported: OpenGL ES 2.0 is all an SGX 5
      // has, which Chromium would otherwise draw in software for.)
      "--disable-features=CanvasResourceIsWebGPUCompatible,"
      "FallbackToSWIfGLES3NotSupported",
  };
  static const char* const kSoftwareSwitches[] = {
      "--disable-gpu",
      "--disable-gpu-compositing",
  };
  std::vector<const char*> args(argv, argv + argc);
  for (const char* sw : kSwitches) {
    args.push_back(sw);
  }
  static std::string documents;
  static std::string log_file;
  if (const char* home = getenv("HOME")) {
    BlockDriverShaderCache(argv[0], home);
    documents = DocumentsDirectory(argv[0], home);
    // (For the platform delegate's snapshots.)
    setenv("VI_DOCUMENTS", documents.c_str(), 1);
    // (The last three runs' logs are kept: after a crash, what led to it is
    // there though the app was opened again since, where the next start
    // would have written over it.)
    rename((documents + "/venetium.previous-2.log").c_str(),
           (documents + "/venetium.previous-3.log").c_str());
    rename((documents + "/venetium.previous.log").c_str(),
           (documents + "/venetium.previous-2.log").c_str());
    rename((documents + "/venetium.log").c_str(),
           (documents + "/venetium.previous.log").c_str());
    log_file = "--log-file=" + documents + "/venetium.log";
    args.push_back(log_file.c_str());
  }
  // debug: the whole log, and the platform delegate's checks of the threads
  // and snapshots of the screen at start (vi_platform_delegate.mm), which cost
  // a playing video frames. (SIGUSR1's stacks and snapshot are there always.)
  if (!documents.empty() && HasDocument(documents, "debug")) {
    setenv("VI_DEBUG", "1", 1);
    args.push_back("--log-level=0");
  } else {
    args.push_back("--log-level=1");
  }
  // On 256 MB: the GPU's memory is the device's, wired (iOS takes none of it
  // back), and the wired memory, the kernel's with it, was 68 MB when iOS
  // ended the app at 113 MB of its own (an iPad 1 on bing.com, then
  // YouTube). The tiles get a third as much and 16 bits a pixel (low-end
  // mode's own choice), the decoded images' cache a third.
  const bool little_memory = HasLittleMemory();
  if (documents.empty() || !HasDocument(documents, "nolowend")) {
    for (const char* sw : kLowMemorySwitches) {
      if (little_memory &&
          strcmp(sw, "--disable-rgba-4444-textures") == 0) {
        continue;
      }
      args.push_back(sw);
    }
  }
  // nogpu draws in software, as before ANGLE had OpenGL ES.
  if (!documents.empty() && HasDocument(documents, "nogpu")) {
    for (const char* sw : kSoftwareSwitches) {
      args.push_back(sw);
    }
  } else {
    for (const char* sw : kGpuSwitches) {
      args.push_back(sw);
    }
    // (The last of a switch wins.)
    if (little_memory) {
      args.push_back("--force-gpu-mem-available-mb=16");
      args.push_back("--force-gpu-mem-discardable-limit-mb=8");
    }
  }
  // V8 compiles JavaScript to ARM code (a jailbroken device lets a process map
  // memory writable and then executable: probe/jit_probe.c); jitless, where it
  // does not, has it interpret instead.
  if (!documents.empty() && HasDocument(documents, "jitless")) {
    args.push_back("--js-flags=--jitless");
  }
  // flags: more switches, one a line (as chrome://flags' would be), after
  // these (the last of a switch wins), for trying them on a device.
  static std::vector<std::string> extra_switches;
  if (!documents.empty()) {
    if (FILE* file = fopen((documents + "/flags").c_str(), "r")) {
      char line[1024];
      while (fgets(line, sizeof(line), file)) {
        std::string sw(line);
        while (!sw.empty() && (sw.back() == '\n' || sw.back() == '\r' ||
                               sw.back() == ' ')) {
          sw.pop_back();
        }
        if (sw.rfind("--", 0) == 0) {
          extra_switches.push_back(sw);
        }
      }
      fclose(file);
    }
  }
  for (const std::string& sw : extra_switches) {
    args.push_back(sw.c_str());
  }
  // content_shell's first window, blank (not google.com): the browser keeps
  // it hidden, and the tabs open windows of their own (vi_browser.h).
  args.push_back("about:blank");
  args.push_back(nullptr);
  return ContentAppMain(static_cast<int>(args.size()) - 1, args.data());
}
