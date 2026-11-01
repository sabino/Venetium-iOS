// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// _tlv_atexit for iOS 5 to 8, whose dyld has no thread-local variables.
//
// The engine is compiled with emulated TLS (ios_emulated_tls): a
// thread_local is a slot behind __emutls_get_address, which compiler-rt
// keeps in a pthread key. But clang still registers the destructor of a
// thread_local object the way it does on Darwin, with dyld's _tlv_atexit,
// which iOS has only since 9. Defined here, every reference in the engine
// binds to this one, on every iOS: the destructors run when the thread
// ends, newest first, from a pthread key's destructor.
//
// The objects live in emutls's memory, which it frees from a key of its own,
// usually made before this one (libpthread calls the keys' destructors in
// their order, a round at a time): emutls is built to free it in the last
// round only (tools/build-clang-builtins.sh), else these ran on freed memory.

#include <pthread.h>
#include <stdlib.h>

struct vi_tlv_dtor {
  void (*func)(void*);
  void* object;
  struct vi_tlv_dtor* next;
};

static pthread_key_t g_key;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

static void vi_run_dtors(void* head) {
  // A destructor may register more (a thread_local touched for the first
  // time while another is destroyed); they are run in turn.
  struct vi_tlv_dtor* list = (struct vi_tlv_dtor*)head;
  while (list) {
    pthread_setspecific(g_key, NULL);
    while (list) {
      struct vi_tlv_dtor* next = list->next;
      list->func(list->object);
      free(list);
      list = next;
    }
    list = (struct vi_tlv_dtor*)pthread_getspecific(g_key);
  }
}

static void vi_make_key(void) {
  pthread_key_create(&g_key, vi_run_dtors);
}

__attribute__((visibility("hidden"))) void _tlv_atexit(void (*func)(void*),
                                                       void* object) {
  pthread_once(&g_once, vi_make_key);
  struct vi_tlv_dtor* entry = malloc(sizeof(*entry));
  if (!entry) {
    abort();
  }
  entry->func = func;
  entry->object = object;
  entry->next = (struct vi_tlv_dtor*)pthread_getspecific(g_key);
  pthread_setspecific(g_key, entry);
}
