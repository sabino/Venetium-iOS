// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What this device's kernel lets a process do with memory a JIT writes code
// into (V8's, for one): map it writable and executable at once (with
// MAP_JIT or without), or write it and then make it executable (and back).
// Each way runs in a child process of its own, which the kernel's code
// signing may kill. Prints one line per way.
//
//     jit_probe          (signed as the app is: dynamic-codesigning)

#include <libkern/OSCacheControl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef MAP_JIT
#define MAP_JIT 0x800
#endif

static const size_t kSize = 16384;

// ARM (not Thumb): mov r0, #value; bx lr.
static void Emit(uint32_t* code, int value) {
  code[0] = 0xE3A00000u | (uint32_t)(value & 0xFF);
  code[1] = 0xE12FFF1Eu;
  sys_icache_invalidate(code, 8);
}

static int Call(void* code) {
  return ((int (*)(void))code)();
}

static int Rwx(int flags) {
  void* p = mmap(NULL, kSize, PROT_READ | PROT_WRITE | PROT_EXEC,
                 MAP_PRIVATE | MAP_ANON | flags, -1, 0);
  if (p == MAP_FAILED) {
    return 100;
  }
  Emit(p, 42);
  return Call(p) == 42 ? 0 : 101;
}

static int RwxPlain(void) { return Rwx(0); }
static int RwxJit(void) { return Rwx(MAP_JIT); }

static int WriteThenExecute(void) {
  void* p = mmap(NULL, kSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON,
                 -1, 0);
  if (p == MAP_FAILED) {
    return 100;
  }
  Emit(p, 42);
  if (mprotect(p, kSize, PROT_READ | PROT_EXEC) != 0) {
    return 102;
  }
  if (Call(p) != 42) {
    return 101;
  }
  // And again, as a JIT patches code it made.
  if (mprotect(p, kSize, PROT_READ | PROT_WRITE) != 0) {
    return 103;
  }
  Emit(p, 43);
  if (mprotect(p, kSize, PROT_READ | PROT_EXEC) != 0) {
    return 104;
  }
  return Call(p) == 43 ? 0 : 105;
}

static int WriteThenRwx(void) {
  void* p = mmap(NULL, kSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON,
                 -1, 0);
  if (p == MAP_FAILED) {
    return 100;
  }
  if (mprotect(p, kSize, PROT_READ | PROT_WRITE | PROT_EXEC) != 0) {
    return 102;
  }
  Emit(p, 42);
  if (Call(p) != 42) {
    return 101;
  }
  Emit(p, 44);  // (Written while executable.)
  return Call(p) == 44 ? 0 : 105;
}

static void Run(const char* name, int (*test)(void)) {
  fflush(stdout);
  pid_t pid = fork();
  if (pid == 0) {
    _exit(test());
  }
  int status = 0;
  waitpid(pid, &status, 0);
  if (WIFEXITED(status)) {
    int code = WEXITSTATUS(status);
    printf("%-26s %s (%d)\n", name, code == 0 ? "works" : "fails", code);
  } else if (WIFSIGNALED(status)) {
    printf("%-26s killed by signal %d\n", name, WTERMSIG(status));
  }
}

int main(void) {
  setvbuf(stdout, NULL, _IONBF, 0);
  Run("RWX", RwxPlain);
  Run("RWX, MAP_JIT", RwxJit);
  Run("RW, then RX (and back)", WriteThenExecute);
  Run("RW, then RWX", WriteThenRwx);
  return 0;
}
