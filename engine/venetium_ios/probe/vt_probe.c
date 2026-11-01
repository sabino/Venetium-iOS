// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What this device's VideoToolbox does with H.264: which of its functions
// there are (before iOS 8 they are private), whether a decompression session
// takes a format description of an avcC atom (CoreMedia's
// CMVideoFormatDescriptionCreateFromH264ParameterSets is iOS 7's), what it
// hands its callback, and how long a frame takes it, the CPU's time and the
// clock's.
//
//     vt_probe STREAM.h264 WIDTH HEIGHT [FRAMES]
//
// STREAM is Annex B (start codes), as ffmpeg's -bsf:v h264_mp4toannexb -f
// h264 writes it, with its SPS and PPS before the first frame.

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

// CoreMedia and CoreVideo, declared here as iOS 5 has them (their headers
// are a newer SDK's): looked up at run time.
typedef int32_t OSStatus32;
typedef const void* FormatRef;
typedef const void* BlockRef;
typedef const void* SampleRef;
typedef const void* ImageRef;
typedef const void* SessionRef;

typedef struct {
  int64_t value;
  int32_t timescale;
  uint32_t flags;
  int64_t epoch;
} CMTime_;
typedef struct {
  CMTime_ duration;
  CMTime_ presentation;
  CMTime_ decode;
} CMSampleTimingInfo_;

// As iOS 8's public header has it; what iOS 6's passes is what this probes.
typedef void (*OutputCallback)(void* refcon, void* frame_refcon,
                               OSStatus32 status, uint32_t info_flags,
                               ImageRef image, CMTime_ pts,
                               CMTime_ duration);
typedef struct {
  OutputCallback callback;
  void* refcon;
} OutputCallbackRecord;

static OSStatus32 (*CMVideoFormatDescriptionCreate_)(
    CFAllocatorRef, uint32_t codec, int32_t width, int32_t height,
    CFDictionaryRef extensions, FormatRef* out);
static OSStatus32 (*CMBlockBufferCreateWithMemoryBlock_)(
    CFAllocatorRef, void* memory, size_t length, CFAllocatorRef block_allocator,
    const void* custom_source, size_t offset, size_t data_length,
    uint32_t flags, BlockRef* out);
static OSStatus32 (*CMSampleBufferCreate_)(
    CFAllocatorRef, BlockRef data, Boolean data_ready,
    const void* make_ready, void* make_ready_refcon,
    FormatRef format, long num_samples, long num_timing,
    const void* timing, long num_sizes, const size_t* sizes,
    SampleRef* out);
static OSStatus32 (*VTDecompressionSessionCreate_)(
    CFAllocatorRef, FormatRef format, CFDictionaryRef spec,
    CFDictionaryRef image_attributes, const OutputCallbackRecord* callback,
    SessionRef* out);
static OSStatus32 (*VTDecompressionSessionDecodeFrame_)(
    SessionRef, SampleRef sample, uint32_t flags, void* frame_refcon,
    uint32_t* info_flags_out);
static OSStatus32 (*VTDecompressionSessionWaitForAsynchronousFrames_)(
    SessionRef);
static void (*VTDecompressionSessionInvalidate_)(SessionRef);
static OSStatus32 (*VTSessionCopyProperty_)(SessionRef, CFStringRef key,
                                            CFAllocatorRef, void* value_out);
static CFTypeID (*CVPixelBufferGetTypeID_)(void);
static uint32_t (*CVPixelBufferGetPixelFormatType_)(ImageRef);
static size_t (*CVPixelBufferGetWidth_)(ImageRef);
static size_t (*CVPixelBufferGetHeight_)(ImageRef);
static size_t (*CVPixelBufferGetPlaneCount_)(ImageRef);
static const void* (*CVPixelBufferGetIOSurface_)(ImageRef);

static int g_frames = 0;
static int g_errors = 0;

static void* Look(void* lib, const char* name) {
  void* symbol = dlsym(lib, name);
  printf("  %-55s %s\n", name, symbol ? "yes" : "NO");
  return symbol;
}

static void* g_first_refcon = NULL;

static void OnFrame(void* refcon, void* frame_refcon, OSStatus32 status,
                    uint32_t info_flags, ImageRef image, CMTime_ pts,
                    CMTime_ duration) {
  static int calls = 0;
  if (calls++ < 4) {
    printf("callback %d: refcon %p frame refcon %p (%s) status %d flags 0x%x "
           "pts %lld/%d (flags %u) duration %lld/%d main thread %d\n",
           calls, refcon, frame_refcon,
           frame_refcon && frame_refcon == g_first_refcon ? "the first sent"
                                                         : "other",
           (int)status, info_flags, pts.value, pts.timescale, pts.flags,
           duration.value, duration.timescale, pthread_main_np());
  }
  if (status != 0 || !image) {
    if (g_errors++ < 5) {
      printf("callback: status %d flags 0x%x image %p\n", (int)status,
             info_flags, image);
    }
    return;
  }
  if (g_frames++ == 0) {
    uint32_t format = CVPixelBufferGetPixelFormatType_(image);
    printf("callback: first frame: frame refcon %p, flags 0x%x, a "
           "CVPixelBuffer %s, '%c%c%c%c' %zux%zu, %zu planes, IOSurface %p\n",
           frame_refcon, info_flags,
           CFGetTypeID(image) == CVPixelBufferGetTypeID_() ? "yes" : "NO",
           (char)(format >> 24), (char)(format >> 16), (char)(format >> 8),
           (char)format, CVPixelBufferGetWidth_(image),
           CVPixelBufferGetHeight_(image), CVPixelBufferGetPlaneCount_(image),
           CVPixelBufferGetIOSurface_ ? CVPixelBufferGetIOSurface_(image)
                                      : NULL);
  }
}

typedef struct {
  const uint8_t* data;
  size_t size;
} Nal;

// The stream's NAL units, between start codes.
static int SplitNals(const uint8_t* data, size_t size, Nal* nals, int max) {
  int count = 0;
  size_t i = 0;
  while (i + 3 <= size) {
    if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1) {
      size_t start = i + 3;
      size_t j = start;
      while (j + 3 <= size &&
             !(data[j] == 0 && data[j + 1] == 0 &&
               (data[j + 2] == 1 || (data[j + 2] == 0 && j + 3 < size &&
                                     data[j + 3] == 1)))) {
        j++;
      }
      if (j + 3 > size) {
        j = size;
      }
      if (count < max) {
        nals[count].data = data + start;
        nals[count].size = j - start;
        count++;
      }
      i = j;
    } else {
      i++;
    }
  }
  return count;
}

static double CpuSeconds(void) {
  struct rusage usage;
  getrusage(RUSAGE_SELF, &usage);
  return usage.ru_utime.tv_sec + usage.ru_stime.tv_sec +
         (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6;
}

static double WallSeconds(void) {
  static mach_timebase_info_data_t base;
  if (!base.denom) {
    mach_timebase_info(&base);
  }
  return (double)mach_absolute_time() * base.numer / base.denom / 1e9;
}

int main(int argc, char** argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  if (argc < 4) {
    fprintf(stderr, "vt_probe STREAM.h264 WIDTH HEIGHT [FRAMES]\n");
    return 2;
  }
  int width = atoi(argv[2]), height = atoi(argv[3]);
  int max_frames = argc > 4 ? atoi(argv[4]) : 300;

  void* vt = dlopen(
      "/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox",
      RTLD_NOW);
  void* cm = dlopen(
      "/System/Library/Frameworks/CoreMedia.framework/CoreMedia", RTLD_NOW);
  void* cv = dlopen(
      "/System/Library/Frameworks/CoreVideo.framework/CoreVideo", RTLD_NOW);
  printf("VideoToolbox %p, CoreMedia %p, CoreVideo %p\n", vt, cm, cv);
  // (An app's is: a copy in an app's bundle, run as mobile, should be too.)
  int (*sandbox_check)(pid_t, const char*, int) =
      dlsym(RTLD_DEFAULT, "sandbox_check");
  printf("sandboxed: %d\n", sandbox_check ? sandbox_check(getpid(), NULL, 0)
                                          : -1);
  if (!vt || !cm || !cv) {
    return 1;
  }
  printf("VideoToolbox:\n");
  VTDecompressionSessionCreate_ = Look(vt, "VTDecompressionSessionCreate");
  VTDecompressionSessionDecodeFrame_ =
      Look(vt, "VTDecompressionSessionDecodeFrame");
  VTDecompressionSessionWaitForAsynchronousFrames_ =
      Look(vt, "VTDecompressionSessionWaitForAsynchronousFrames");
  VTDecompressionSessionInvalidate_ =
      Look(vt, "VTDecompressionSessionInvalidate");
  Look(vt, "VTDecompressionSessionCanAcceptFormatDescription");
  Look(vt, "VTDecompressionSessionFinishDelayedFrames");
  Look(vt, "VTDecompressionSessionDecodeFrameWithOutputHandler");
  Look(vt, "VTSessionSetProperty");
  VTSessionCopyProperty_ = Look(vt, "VTSessionCopyProperty");
  Look(vt, "VTIsHardwareDecodeSupported");
  Look(vt, "VTPixelTransferSessionCreate");
  Look(vt, "kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder");
  Look(vt, "kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder");
  printf("CoreMedia:\n");
  CMVideoFormatDescriptionCreate_ = Look(cm, "CMVideoFormatDescriptionCreate");
  Look(cm, "CMVideoFormatDescriptionCreateFromH264ParameterSets");
  CMBlockBufferCreateWithMemoryBlock_ =
      Look(cm, "CMBlockBufferCreateWithMemoryBlock");
  CMSampleBufferCreate_ = Look(cm, "CMSampleBufferCreate");
  printf("CoreVideo:\n");
  CVPixelBufferGetTypeID_ = Look(cv, "CVPixelBufferGetTypeID");
  CVPixelBufferGetPixelFormatType_ = Look(cv, "CVPixelBufferGetPixelFormatType");
  CVPixelBufferGetWidth_ = Look(cv, "CVPixelBufferGetWidth");
  CVPixelBufferGetHeight_ = Look(cv, "CVPixelBufferGetHeight");
  CVPixelBufferGetPlaneCount_ = Look(cv, "CVPixelBufferGetPlaneCount");
  CVPixelBufferGetIOSurface_ = Look(cv, "CVPixelBufferGetIOSurface");
  Look(cv, "CVOpenGLESTextureCacheCreateTextureFromImage");
  // IOSurface is a private framework before iOS 11 (Chromium's frames are
  // IOSurfaces), and EAGL binds one to a texture privately.
  void* ios = dlopen(
      "/System/Library/PrivateFrameworks/IOSurface.framework/IOSurface",
      RTLD_NOW);
  void* ios_public = dlopen(
      "/System/Library/Frameworks/IOSurface.framework/IOSurface", RTLD_NOW);
  printf("IOSurface: private %p, public %p\n", ios, ios_public);
  if (ios) {
    static const char* const kIOSurface[] = {
        "IOSurfaceCreate", "IOSurfaceGetID", "IOSurfaceLookup",
        "IOSurfaceCreateMachPort", "IOSurfaceLookupFromMachPort",
        "IOSurfaceGetWidth", "IOSurfaceGetHeight", "IOSurfaceGetBytesPerRow",
        "IOSurfaceGetBytesPerElement", "IOSurfaceGetPixelFormat",
        "IOSurfaceGetBaseAddress", "IOSurfaceGetPlaneCount",
        "IOSurfaceGetWidthOfPlane", "IOSurfaceGetHeightOfPlane",
        "IOSurfaceGetBytesPerRowOfPlane", "IOSurfaceGetBytesPerElementOfPlane",
        "IOSurfaceGetBaseAddressOfPlane", "IOSurfaceGetAllocSize",
        "IOSurfaceLock", "IOSurfaceUnlock", "IOSurfaceIncrementUseCount",
        "IOSurfaceDecrementUseCount", "IOSurfaceGetUseCount", "IOSurfaceIsInUse",
        "IOSurfaceSetValue", "IOSurfaceCopyValue", "IOSurfaceRemoveValue",
        "IOSurfaceGetTypeID", "IOSurfaceGetPropertyMaximum",
        "IOSurfaceGetPropertyAlignment", "IOSurfaceSetPurgeable",
        "IOSurfaceGetBitDepthOfComponentOfPlane", "kIOSurfaceWidth",
        "kIOSurfaceHeight", "kIOSurfaceBytesPerRow", "kIOSurfaceBytesPerElement",
        "kIOSurfacePixelFormat", "kIOSurfacePlaneInfo", "kIOSurfaceAllocSize",
        "kIOSurfaceIsGlobal", "kIOSurfacePlaneWidth", "kIOSurfacePlaneHeight",
        "kIOSurfacePlaneBytesPerRow", "kIOSurfacePlaneOffset",
        "kIOSurfacePlaneSize", "kIOSurfacePlaneBytesPerElement",
        "kIOSurfaceColorSpace", "kIOSurfaceName"};
    for (size_t i = 0; i < sizeof(kIOSurface) / sizeof(kIOSurface[0]); i++) {
      Look(ios, kIOSurface[i]);
    }
  }
  void* objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW);
  void* (*get_class)(const char*) = dlsym(objc, "objc_getClass");
  void* (*register_selector)(const char*) = dlsym(objc, "sel_registerName");
  int (*responds)(void*, void*) = dlsym(objc, "class_respondsToSelector");
  dlopen("/System/Library/Frameworks/OpenGLES.framework/OpenGLES", RTLD_NOW);
  void* eagl = get_class("EAGLContext");
  static const char* const kSelectors[] = {
      "texImageIOSurface:target:internalFormat:width:height:format:type:"
      "plane:invert:",
      "texImageIOSurface:target:internalFormat:width:height:format:type:"
      "plane:",
      "renderbufferStorage:fromDrawable:"};
  for (size_t i = 0; i < sizeof(kSelectors) / sizeof(kSelectors[0]); i++) {
    printf("  EAGLContext %-63s %s\n", kSelectors[i],
           eagl && responds(eagl, register_selector(kSelectors[i])) ? "yes"
                                                                    : "NO");
  }
  if (!VTDecompressionSessionCreate_ || !VTDecompressionSessionDecodeFrame_ ||
      !CMVideoFormatDescriptionCreate_ || !CMSampleBufferCreate_ ||
      !CMBlockBufferCreateWithMemoryBlock_ || !CVPixelBufferGetTypeID_) {
    return 1;
  }

  FILE* file = fopen(argv[1], "rb");
  if (!file) {
    perror(argv[1]);
    return 1;
  }
  fseek(file, 0, SEEK_END);
  size_t size = (size_t)ftell(file);
  fseek(file, 0, SEEK_SET);
  uint8_t* stream = malloc(size);
  fread(stream, 1, size, file);
  fclose(file);
  static Nal nals[20000];
  int count = SplitNals(stream, size, nals, 20000);
  const Nal* sps = NULL;
  const Nal* pps = NULL;
  for (int i = 0; i < count && (!sps || !pps); i++) {
    int type = nals[i].data[0] & 0x1F;
    if (type == 7 && !sps) {
      sps = &nals[i];
    } else if (type == 8 && !pps) {
      pps = &nals[i];
    }
  }
  printf("stream: %zu bytes, %d NAL units, SPS %zu bytes, PPS %zu bytes\n",
         size, count, sps ? sps->size : 0, pps ? pps->size : 0);
  if (!sps || !pps) {
    return 1;
  }

  // The avcC atom (ISO/IEC 14496-15): one SPS, one PPS, 4-byte lengths.
  size_t avcc_size = 11 + sps->size + pps->size;
  uint8_t* avcc = malloc(avcc_size);
  uint8_t* p = avcc;
  *p++ = 1;
  *p++ = sps->data[1];
  *p++ = sps->data[2];
  *p++ = sps->data[3];
  *p++ = 0xFF;
  *p++ = 0xE1;
  *p++ = (uint8_t)(sps->size >> 8);
  *p++ = (uint8_t)sps->size;
  memcpy(p, sps->data, sps->size);
  p += sps->size;
  *p++ = 1;
  *p++ = (uint8_t)(pps->size >> 8);
  *p++ = (uint8_t)pps->size;
  memcpy(p, pps->data, pps->size);
  CFDataRef avcc_data = CFDataCreate(NULL, avcc, (CFIndex)avcc_size);
  const void* atom_keys[] = {CFSTR("avcC")};
  const void* atom_values[] = {avcc_data};
  CFDictionaryRef atoms = CFDictionaryCreate(
      NULL, atom_keys, atom_values, 1, &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks);
  const void* ext_keys[] = {CFSTR("SampleDescriptionExtensionAtoms")};
  const void* ext_values[] = {atoms};
  CFDictionaryRef extensions = CFDictionaryCreate(
      NULL, ext_keys, ext_values, 1, &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks);
  FormatRef format = NULL;
  OSStatus32 status = CMVideoFormatDescriptionCreate_(
      NULL, 'avc1', width, height, extensions, &format);
  printf("CMVideoFormatDescriptionCreate: %d\n", (int)status);
  if (status) {
    return 1;
  }

  // NV12 (video range), IOSurface-backed, for OpenGL ES.
  int32_t pixel_format = '420v';
  CFNumberRef pixel_format_number =
      CFNumberCreate(NULL, kCFNumberSInt32Type, &pixel_format);
  CFDictionaryRef iosurface = CFDictionaryCreate(
      NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks);
  const void* image_keys[] = {CFSTR("PixelFormatType"),
                              CFSTR("IOSurfaceProperties"),
                              CFSTR("OpenGLESCompatibility")};
  const void* image_values[] = {pixel_format_number, iosurface,
                                kCFBooleanTrue};
  CFDictionaryRef image_attributes = CFDictionaryCreate(
      NULL, image_keys, image_values, 3, &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks);
  OutputCallbackRecord callback = {OnFrame, (void*)0x1234};
  SessionRef session = NULL;
  status = VTDecompressionSessionCreate_(NULL, format, NULL, image_attributes,
                                         &callback, &session);
  printf("VTDecompressionSessionCreate: %d, session %p\n", (int)status,
         session);
  if (status || !session) {
    return 1;
  }
  if (VTSessionCopyProperty_) {
    CFTypeRef hardware = NULL;
    OSStatus32 got = VTSessionCopyProperty_(
        session, CFSTR("UsingHardwareAcceleratedVideoDecoder"), NULL,
        &hardware);
    printf("UsingHardwareAcceleratedVideoDecoder: %d, %s\n", (int)got,
           hardware == kCFBooleanTrue    ? "true"
           : hardware == kCFBooleanFalse ? "false"
                                         : "-");
  }

  int sent = 0;
  double cpu0 = CpuSeconds(), wall0 = WallSeconds();
  for (int i = 0; i < count && sent < max_frames; i++) {
    int type = nals[i].data[0] & 0x1F;
    if (type != 1 && type != 5) {
      continue;
    }
    // One slice a frame (x264's default): the NAL unit with a 4-byte length.
    size_t length = 4 + nals[i].size;
    uint8_t* sample = malloc(length);
    sample[0] = (uint8_t)(nals[i].size >> 24);
    sample[1] = (uint8_t)(nals[i].size >> 16);
    sample[2] = (uint8_t)(nals[i].size >> 8);
    sample[3] = (uint8_t)nals[i].size;
    memcpy(sample + 4, nals[i].data, nals[i].size);
    BlockRef block = NULL;
    status = CMBlockBufferCreateWithMemoryBlock_(
        NULL, sample, length, kCFAllocatorMalloc, NULL, 0, length, 0, &block);
    SampleRef buffer = NULL;
    CMSampleTimingInfo_ timing = {{1, 30, 1, 0}, {sent, 30, 1, 0},
                                  {sent, 30, 1, 0}};
    if (!status) {
      status = CMSampleBufferCreate_(NULL, block, true, NULL, NULL, format, 1,
                                     1, &timing, 1, &length, &buffer);
    }
    uint32_t info = 0;
    // A CF object as the frame's refcon: what an iOS before 8 retains, if it
    // takes it for a dictionary of the frame's (and asynchronously, flag 1).
    CFNumberRef frame_refcon = CFNumberCreate(NULL, kCFNumberIntType, &sent);
    if (sent == 0) {
      g_first_refcon = (void*)frame_refcon;
    }
    if (!status) {
      status = VTDecompressionSessionDecodeFrame_(session, buffer, 1,
                                                  (void*)frame_refcon, &info);
    }
    if (status && g_errors++ < 5) {
      printf("frame %d (NAL %d): %d\n", sent, type, (int)status);
    }
    if (buffer) {
      CFRelease(buffer);
    }
    if (block) {
      CFRelease(block);
    }
    sent++;
  }
  if (VTDecompressionSessionWaitForAsynchronousFrames_) {
    VTDecompressionSessionWaitForAsynchronousFrames_(session);
  }
  double cpu = CpuSeconds() - cpu0, wall = WallSeconds() - wall0;
  printf("decoded %d of %d frames, %d errors: %.2f ms CPU, %.2f ms clock a "
         "frame\n",
         g_frames, sent, g_errors, 1000 * cpu / (sent ? sent : 1),
         1000 * wall / (sent ? sent : 1));
  if (VTDecompressionSessionInvalidate_) {
    VTDecompressionSessionInvalidate_(session);
  }
  return 0;
}
