// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// The libSystem functions iOS 5 lacks that the engine's code (base, libc++,
// BoringSSL, PartitionAlloc) calls.
//
// The engine is compiled for iOS 9 (see ios_emulated_tls). Of what came after
// iOS 5, the compiler makes a weak reference only to what came after 9
// (clock_gettime, os_unfair_lock, aligned_alloc), and the code calls those
// without asking; the rest is a plain reference, which dyld refuses to start
// the program over. Each is defined here instead, hidden, so the engine's
// references bind to it: it calls the system's own where the system has one
// (found by name at the first call; this one is not exported, so the name
// finds the system's) and does the same with what iOS 5 has otherwise.

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <dirent.h>
#include <libkern/OSAtomic.h>

#include "venetium_ios/compat/compat.h"

// --- time (iOS 10) -------------------------------------------------------------
// libc++'s clocks and base's.

VI_HIDDEN int clock_gettime(clockid_t clock, struct timespec* ts) {
  VI_SYSTEM(clock_gettime);
  if (real_) {
    return real_(clock, ts);
  }
  switch (clock) {
    case CLOCK_REALTIME: {
      struct timeval tv;
      gettimeofday(&tv, NULL);
      ts->tv_sec = tv.tv_sec;
      ts->tv_nsec = tv.tv_usec * 1000;
      return 0;
    }
    case CLOCK_MONOTONIC:
    case CLOCK_MONOTONIC_RAW:
    case CLOCK_MONOTONIC_RAW_APPROX:
    case CLOCK_UPTIME_RAW:
    case CLOCK_UPTIME_RAW_APPROX: {
      // mach_absolute_time stops while the device sleeps, as UPTIME does;
      // for MONOTONIC (which goes on) it is the closest iOS 5 has.
      static mach_timebase_info_data_t timebase;
      if (timebase.denom == 0) {
        mach_timebase_info(&timebase);
      }
      unsigned long long ns =
          mach_absolute_time() * timebase.numer / timebase.denom;
      ts->tv_sec = (time_t)(ns / 1000000000ull);
      ts->tv_nsec = (long)(ns % 1000000000ull);
      return 0;
    }
    case CLOCK_THREAD_CPUTIME_ID: {
      // (perfetto's thread time.)
      thread_basic_info_data_t info;
      mach_msg_type_number_t count = THREAD_BASIC_INFO_COUNT;
      if (thread_info(pthread_mach_thread_np(pthread_self()),
                      THREAD_BASIC_INFO, (thread_info_t)&info,
                      &count) != KERN_SUCCESS) {
        errno = EINVAL;
        return -1;
      }
      long long us =
          (long long)info.user_time.seconds * 1000000 +
          info.user_time.microseconds +
          (long long)info.system_time.seconds * 1000000 +
          info.system_time.microseconds;
      ts->tv_sec = (time_t)(us / 1000000);
      ts->tv_nsec = (long)(us % 1000000) * 1000;
      return 0;
    }
    case CLOCK_PROCESS_CPUTIME_ID: {
      struct rusage usage;
      if (getrusage(RUSAGE_SELF, &usage) != 0) {
        return -1;
      }
      long long us = (long long)usage.ru_utime.tv_sec * 1000000 +
                     usage.ru_utime.tv_usec +
                     (long long)usage.ru_stime.tv_sec * 1000000 +
                     usage.ru_stime.tv_usec;
      ts->tv_sec = (time_t)(us / 1000000);
      ts->tv_nsec = (long)(us % 1000000) * 1000;
      return 0;
    }
    default:
      errno = EINVAL;
      return -1;
  }
}

VI_HIDDEN unsigned long long clock_gettime_nsec_np(clockid_t clock) {
  struct timespec ts;
  if (clock_gettime(clock, &ts) != 0) {
    return 0;
  }
  return (unsigned long long)ts.tv_sec * 1000000000ull + ts.tv_nsec;
}

// --- memory (iOS 13) -----------------------------------------------------------

VI_HIDDEN void* aligned_alloc(size_t alignment, size_t size) {
  void* p = NULL;
  if (alignment < sizeof(void*)) {
    alignment = sizeof(void*);
  }
  if (posix_memalign(&p, alignment, size) != 0) {
    return NULL;
  }
  return p;
}

// --- os_unfair_lock (iOS 10) -----------------------------------------------------
// The same 32 bits as an OSSpinLock, which iOS 5 has: a lock that spins and
// yields instead of handing its priority to the owner. The system's own (iOS
// 10) are looked up by the image's initializer, while the process has one
// thread and holds no lock: not at a lock's first use, where dlsym's malloc
// came back to the same lock (PartitionAlloc's), and a lock taken one way
// could be released the other.

typedef struct {
  unsigned int opaque;
} vi_unfair_lock;

static void (*g_unfair_lock)(vi_unfair_lock*);
static void (*g_unfair_lock_with_options)(vi_unfair_lock*, unsigned int);
static int (*g_unfair_trylock)(vi_unfair_lock*);
static void (*g_unfair_unlock)(vi_unfair_lock*);

__attribute__((constructor)) static void FindUnfairLock(void) {
  __typeof__(g_unfair_lock) lock = (__typeof__(g_unfair_lock))dlsym(
      RTLD_DEFAULT, "os_unfair_lock_lock");
  __typeof__(g_unfair_lock_with_options) lock_with_options =
      (__typeof__(g_unfair_lock_with_options))dlsym(
          RTLD_DEFAULT, "os_unfair_lock_lock_with_options");
  __typeof__(g_unfair_trylock) trylock = (__typeof__(g_unfair_trylock))dlsym(
      RTLD_DEFAULT, "os_unfair_lock_trylock");
  __typeof__(g_unfair_unlock) unlock = (__typeof__(g_unfair_unlock))dlsym(
      RTLD_DEFAULT, "os_unfair_lock_unlock");
  // (All or none.)
  if (lock && lock_with_options && trylock && unlock) {
    g_unfair_lock = lock;
    g_unfair_lock_with_options = lock_with_options;
    g_unfair_trylock = trylock;
    g_unfair_unlock = unlock;
  }
}

VI_HIDDEN void os_unfair_lock_lock(vi_unfair_lock* lock) {
  if (g_unfair_lock) {
    g_unfair_lock(lock);
    return;
  }
  OSSpinLockLock((OSSpinLock*)lock);
}

VI_HIDDEN void os_unfair_lock_lock_with_options(vi_unfair_lock* lock,
                                                unsigned int options) {
  if (g_unfair_lock_with_options) {
    g_unfair_lock_with_options(lock, options);
    return;
  }
  OSSpinLockLock((OSSpinLock*)lock);
}

VI_HIDDEN int os_unfair_lock_trylock(vi_unfair_lock* lock) {
  if (g_unfair_trylock) {
    return g_unfair_trylock(lock);
  }
  return OSSpinLockTry((OSSpinLock*)lock);
}

VI_HIDDEN void os_unfair_lock_unlock(vi_unfair_lock* lock) {
  if (g_unfair_unlock) {
    g_unfair_unlock(lock);
    return;
  }
  OSSpinLockUnlock((OSSpinLock*)lock);
}

VI_HIDDEN void os_unfair_lock_assert_owner(const vi_unfair_lock* lock) {
  VI_SYSTEM(os_unfair_lock_assert_owner);
  if (real_) {
    real_(lock);
  }
}

VI_HIDDEN void os_unfair_lock_assert_not_owner(const vi_unfair_lock* lock) {
  VI_SYSTEM(os_unfair_lock_assert_not_owner);
  if (real_) {
    real_(lock);
  }
}

// --- randomness (iOS 8) ----------------------------------------------------------
// BoringSSL's and base's.

VI_HIDDEN int CCRandomGenerateBytes(void* bytes, size_t count) {
  VI_SYSTEM(CCRandomGenerateBytes);
  if (real_) {
    return real_(bytes, count);
  }
  arc4random_buf(bytes, count);
  return 0;  // kCCSuccess
}

// --- threads (iOS 8) ---------------------------------------------------------------

VI_HIDDEN int pthread_set_qos_class_self_np(unsigned int qos, int priority) {
  VI_SYSTEM(pthread_set_qos_class_self_np);
  if (real_) {
    return real_(qos, priority);
  }
  return 0;
}

// --- abort with a message (iOS 11) ---------------------------------------------------

VI_HIDDEN void abort_report_np(const char* format, ...) {
  char message[1024];
  va_list args;
  va_start(args, format);
  vsnprintf(message, sizeof(message), format, args);
  va_end(args);
  VI_SYSTEM(abort_report_np);
  if (real_) {
    real_("%s", message);
  }
  fprintf(stderr, "%s\n", message);
  abort();
}

// --- the *at() file functions (iOS 8) ----------------------------------------------
// base's and libc++'s directory walks. A directory descriptor's path is asked
// of the kernel (F_GETPATH, which iOS 5 has) and the call made on the joined
// path: the same result, without *at()'s guarantee against the directory
// being moved meanwhile.

static int vi_at_path(int dirfd, const char* path, char* out) {
  if (path[0] == '/' || dirfd == AT_FDCWD) {
    if (strlen(path) >= PATH_MAX) {
      errno = ENAMETOOLONG;
      return -1;
    }
    strcpy(out, path);
    return 0;
  }
  char dir[PATH_MAX];
  if (fcntl(dirfd, F_GETPATH, dir) == -1) {
    return -1;
  }
  if (snprintf(out, PATH_MAX, "%s/%s", dir, path) >= PATH_MAX) {
    errno = ENAMETOOLONG;
    return -1;
  }
  return 0;
}

VI_HIDDEN int openat(int dirfd, const char* path, int flags, ...) {
  int mode = 0;
  if (flags & O_CREAT) {
    va_list args;
    va_start(args, flags);
    mode = va_arg(args, int);
    va_end(args);
  }
  VI_SYSTEM(openat);
  if (real_) {
    return real_(dirfd, path, flags, mode);
  }
  char full[PATH_MAX];
  if (vi_at_path(dirfd, path, full) != 0) {
    return -1;
  }
  return open(full, flags, mode);
}

VI_HIDDEN int fstatat(int dirfd, const char* path, struct stat* st, int flags) {
  VI_SYSTEM(fstatat);
  if (real_) {
    return real_(dirfd, path, st, flags);
  }
  char full[PATH_MAX];
  if (vi_at_path(dirfd, path, full) != 0) {
    return -1;
  }
  return (flags & AT_SYMLINK_NOFOLLOW) ? lstat(full, st) : stat(full, st);
}

VI_HIDDEN int unlinkat(int dirfd, const char* path, int flags) {
  VI_SYSTEM(unlinkat);
  if (real_) {
    return real_(dirfd, path, flags);
  }
  char full[PATH_MAX];
  if (vi_at_path(dirfd, path, full) != 0) {
    return -1;
  }
  return (flags & AT_REMOVEDIR) ? rmdir(full) : unlink(full);
}

VI_HIDDEN int mkdirat(int dirfd, const char* path, mode_t mode) {
  VI_SYSTEM(mkdirat);
  if (real_) {
    return real_(dirfd, path, mode);
  }
  char full[PATH_MAX];
  if (vi_at_path(dirfd, path, full) != 0) {
    return -1;
  }
  return mkdir(full, mode);
}

VI_HIDDEN ssize_t readlinkat(int dirfd,
                             const char* path,
                             char* buf,
                             size_t size) {
  VI_SYSTEM(readlinkat);
  if (real_) {
    return real_(dirfd, path, buf, size);
  }
  char full[PATH_MAX];
  if (vi_at_path(dirfd, path, full) != 0) {
    return -1;
  }
  return readlink(full, buf, size);
}

VI_HIDDEN DIR* fdopendir(int fd) {
  VI_SYSTEM(fdopendir);
  if (real_) {
    return real_(fd);
  }
  char path[PATH_MAX];
  if (fcntl(fd, F_GETPATH, path) == -1) {
    return NULL;
  }
  DIR* dir = opendir(path);
  if (dir) {
    // The descriptor now belongs to the DIR, which has one of its own.
    close(fd);
  }
  return dir;
}

// --- quality-of-service classes (iOS 8) -------------------------------------------
// base's thread priorities; before iOS 8 there are none to give.

VI_HIDDEN qos_class_t qos_class_self(void) {
  VI_SYSTEM(qos_class_self);
  if (real_) {
    return real_();
  }
  return QOS_CLASS_UNSPECIFIED;
}

VI_HIDDEN pthread_override_t
pthread_override_qos_class_start_np(pthread_t thread,
                                    qos_class_t qos,
                                    int priority) {
  VI_SYSTEM(pthread_override_qos_class_start_np);
  if (real_) {
    return real_(thread, qos, priority);
  }
  return NULL;  // base takes NULL for "no override"
}

VI_HIDDEN int pthread_override_qos_class_end_np(pthread_override_t override) {
  VI_SYSTEM(pthread_override_qos_class_end_np);
  if (real_) {
    return real_(override);
  }
  return 0;
}

// --- a directory stream's descriptor ---------------------------------------------
// (A macro of the headers before it was a function.)

#undef dirfd
VI_HIDDEN int dirfd(DIR* dir) {
  VI_SYSTEM(dirfd);
  if (real_) {
    return real_(dir);
  }
  return dir->__dd_fd;
}

// --- waiting on an address (iOS 10) ----------------------------------------------
// libc++'s std::atomic wait and notify. Without it, a wait is a short sleep:
// libc++ checks the value again after every return, as after a spurious wake.

int __ulock_wait(uint32_t operation, void* addr, uint64_t value,
                 uint32_t timeout_us);
int __ulock_wake(uint32_t operation, void* addr, uint64_t wake_value);

VI_HIDDEN int __ulock_wait(uint32_t operation, void* addr, uint64_t value,
                           uint32_t timeout_us) {
  VI_SYSTEM(__ulock_wait);
  if (real_) {
    return real_(operation, addr, value, timeout_us);
  }
  usleep(timeout_us && timeout_us < 100 ? timeout_us : 100);
  return 0;
}

VI_HIDDEN int __ulock_wake(uint32_t operation, void* addr,
                           uint64_t wake_value) {
  VI_SYSTEM(__ulock_wake);
  if (real_) {
    return real_(operation, addr, wake_value);
  }
  return 0;
}

// --- guarded descriptors ------------------------------------------------------------
// net's UDP sockets guard theirs against a stray close; without the guards
// they are plain descriptors.

typedef uint64_t vi_guardid_t;
int change_fdguard_np(int fd, const vi_guardid_t* guard, unsigned guardflags,
                      const vi_guardid_t* nguard, unsigned nguardflags,
                      int* fdflagsp);
int guarded_close_np(int fd, const vi_guardid_t* guard);

VI_HIDDEN int change_fdguard_np(int fd, const vi_guardid_t* guard,
                                unsigned guardflags,
                                const vi_guardid_t* nguard,
                                unsigned nguardflags, int* fdflagsp) {
  VI_SYSTEM(change_fdguard_np);
  if (real_) {
    return real_(fd, guard, guardflags, nguard, nguardflags, fdflagsp);
  }
  return 0;
}

VI_HIDDEN int guarded_close_np(int fd, const vi_guardid_t* guard) {
  VI_SYSTEM(guarded_close_np);
  if (real_) {
    return real_(fd, guard);
  }
  return close(fd);
}

// --- memory: mapping and its page size -------------------------------------------
// V8 reserves its address space with mach_vm_map; a 32-bit process does the
// same with vm_map.

kern_return_t mach_vm_map(vm_map_t task, mach_vm_address_t* address,
                          mach_vm_size_t size, mach_vm_offset_t mask, int flags,
                          mem_entry_name_port_t object,
                          memory_object_offset_t offset, boolean_t copy,
                          vm_prot_t cur_protection, vm_prot_t max_protection,
                          vm_inherit_t inheritance);

VI_HIDDEN kern_return_t mach_vm_map(vm_map_t task, mach_vm_address_t* address,
                                    mach_vm_size_t size, mach_vm_offset_t mask,
                                    int flags, mem_entry_name_port_t object,
                                    memory_object_offset_t offset,
                                    boolean_t copy, vm_prot_t cur_protection,
                                    vm_prot_t max_protection,
                                    vm_inherit_t inheritance) {
  VI_SYSTEM(mach_vm_map);
  if (real_) {
    return real_(task, address, size, mask, flags, object, offset, copy,
                 cur_protection, max_protection, inheritance);
  }
  vm_address_t address32 = (vm_address_t)*address;
  kern_return_t result =
      vm_map(task, &address32, (vm_size_t)size, (vm_address_t)mask, flags,
             object, (vm_offset_t)offset, copy, cur_protection, max_protection,
             inheritance);
  *address = address32;
  return result;
}

// base's memory dumps (iOS 7): the kernel's page size, which a 32-bit process
// shares; set before main from the system's where it has one.
VI_HIDDEN vm_size_t vm_kernel_page_size = 4096;

__attribute__((constructor)) static void vi_kernel_page_size(void) {
  const vm_size_t* real = dlsym(RTLD_DEFAULT, "vm_kernel_page_size");
  vm_kernel_page_size = real ? *real : vm_page_size;
}

int proc_regionfilename(int pid, uint64_t address, void* buffer,
                        uint32_t buffer_size);

VI_HIDDEN int proc_regionfilename(int pid, uint64_t address, void* buffer,
                                  uint32_t buffer_size) {
  VI_SYSTEM(proc_regionfilename);
  if (real_) {
    return real_(pid, address, buffer, buffer_size);
  }
  return 0;
}

// --- os_log (iOS 10) and os objects ------------------------------------------------
// ANGLE's and TensorFlow Lite's logs, which only go to the system's log: a log
// object of this file's own, which nothing is written to. (A message's
// arguments cannot be passed on to the system's _os_log_internal, so newer
// systems do without these messages too.)

VI_HIDDEN struct { int unused; } _os_log_default;

void* _os_log_create(const char* subsystem, const char* category);
void _os_log_internal(void* dso, void* log, uint8_t type, const char* message,
                      ...);
void os_release(void* object);

VI_HIDDEN void* _os_log_create(const char* subsystem, const char* category) {
  return &_os_log_default;
}

VI_HIDDEN void _os_log_internal(void* dso, void* log, uint8_t type,
                                const char* message, ...) {}

VI_HIDDEN void os_release(void* object) {
  if (object == &_os_log_default) {
    return;
  }
  VI_SYSTEM(os_release);
  if (real_) {
    real_(object);
  }
}

// --- mach ports (iOS 7) ---------------------------------------------------------
// base's ports (a WaitableEvent's, a mojo channel's: each service the engine
// starts in its one process): a receive right of mach_port_allocate's, with
// the queue limit and send right asked for. (MPO_CONTEXT_AS_GUARD's guard iOS
// 6 has not: the port is left unguarded.)

VI_HIDDEN kern_return_t mach_port_construct(ipc_space_t task,
                                            mach_port_options_ptr_t options,
                                            mach_port_context_t context,
                                            mach_port_name_t* name) {
  VI_SYSTEM(mach_port_construct);
  if (real_) {
    return real_(task, options, context, name);
  }
  kern_return_t kr = mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, name);
  if (kr != KERN_SUCCESS) {
    return kr;
  }
  if (options->flags & MPO_QLIMIT) {
    mach_port_limits_t limits = {options->mpl.mpl_qlimit};
    kr = mach_port_set_attributes(task, *name, MACH_PORT_LIMITS_INFO,
                                  (mach_port_info_t)&limits,
                                  MACH_PORT_LIMITS_INFO_COUNT);
  }
  if (kr == KERN_SUCCESS && (options->flags & MPO_INSERT_SEND_RIGHT)) {
    kr = mach_port_insert_right(task, *name, *name, MACH_MSG_TYPE_MAKE_SEND);
  }
  if (kr != KERN_SUCCESS) {
    mach_port_mod_refs(task, *name, MACH_PORT_RIGHT_RECEIVE, -1);
    *name = MACH_PORT_NULL;
  }
  return kr;
}

// --- a dispatch queue made with its target (iOS 10) ------------------------------
// (Declared here: dispatch.h names it by its symbol, _V2's.)

void* dispatch_queue_create(const char* label, void* attr);
void dispatch_set_target_queue(void* object, void* queue);
VI_HIDDEN void* vi_dispatch_queue_create_with_target(const char* label,
                                                     void* attr,
                                                     void* target)
    __asm__("_dispatch_queue_create_with_target$V2");

VI_HIDDEN void* vi_dispatch_queue_create_with_target(const char* label,
                                                     void* attr,
                                                     void* target) {
  static void* (*real)(const char*, void*, void*);
  static int looked;
  if (!looked) {
    real = (void* (*)(const char*, void*, void*))dlsym(
        RTLD_DEFAULT, "dispatch_queue_create_with_target$V2");
    looked = 1;
  }
  if (real) {
    return real(label, attr, target);
  }
  void* queue = dispatch_queue_create(label, attr);
  if (queue && target) {
    dispatch_set_target_queue(queue, target);
  }
  return queue;
}

// --- signposts (iOS 12) -----------------------------------------------------------
// Of the log objects above (this file's own, which the system's functions do
// not take, newer systems' too): none enabled, and nothing emitted.

typedef uint64_t vi_signpost_id_t;
bool os_signpost_enabled(void* log);
vi_signpost_id_t os_signpost_id_generate(void* log);
void _os_signpost_emit_with_name_impl(void* dso, void* log, uint8_t type,
                                      vi_signpost_id_t id, const char* name,
                                      const char* format, uint8_t* buffer,
                                      uint32_t size);

VI_HIDDEN bool os_signpost_enabled(void* log) {
  return false;
}

VI_HIDDEN vi_signpost_id_t os_signpost_id_generate(void* log) {
  return 0;
}

VI_HIDDEN void _os_signpost_emit_with_name_impl(void* dso, void* log,
                                                uint8_t type,
                                                vi_signpost_id_t id,
                                                const char* name,
                                                const char* format,
                                                uint8_t* buffer,
                                                uint32_t size) {}
