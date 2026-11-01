// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// What a kqueue of this device's kernel does for base's message pump
// (MessagePumpKqueue): whether a thread waiting in kevent64 is woken by a
// user event another thread triggers, and by a Mach message to a port in a
// port set the kqueue watches. Prints one line per case.
//
//     kq_probe

#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/event.h>
#include <sys/time.h>
#include <unistd.h>

static double Now(void) {
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return tv.tv_sec + tv.tv_usec / 1e6;
}

static int g_kq;
static volatile int g_woken;
static volatile double g_woken_at;

static void* Waiter(void* unused) {
  struct kevent64_s event;
  memset(&event, 0, sizeof(event));
  int rv = kevent64(g_kq, NULL, 0, &event, 1, 0, NULL);
  g_woken_at = Now();
  g_woken = rv;
  printf("  woken: rv=%d filter=%d ident=%llu flags=0x%x fflags=0x%x\n", rv,
         event.filter, event.ident, event.flags, event.fflags);
  return NULL;
}

static int Change(struct kevent64_s* event, const char* what) {
  int rv = kevent64(g_kq, event, 1, NULL, 0, 0, NULL);
  if (rv != 0) {
    printf("  %s: kevent64 %d errno %d (%s)\n", what, rv, errno,
           strerror(errno));
  }
  return rv;
}

// Waits in another thread, then |trigger|s from this one.
static void Case(const char* name, void (*trigger)(void)) {
  pthread_t thread;
  g_woken = -2;
  pthread_create(&thread, NULL, Waiter, NULL);
  usleep(300 * 1000);
  double at = Now();
  trigger();
  for (int i = 0; i < 20 && g_woken == -2; ++i) {
    usleep(50 * 1000);
  }
  if (g_woken == -2) {
    printf("%s: NOT WOKEN in 1 s\n", name);
    pthread_cancel(thread);
    // (A user event still pending is cleared by a waiter of the next case.)
  } else {
    printf("%s: woken after %.1f ms\n", name, (g_woken_at - at) * 1000);
    pthread_join(thread, NULL);
  }
}

static void TriggerUser(void) {
  struct kevent64_s event;
  memset(&event, 0, sizeof(event));
  event.ident = 1;
  event.filter = EVFILT_USER;
  event.fflags = NOTE_TRIGGER;
  Change(&event, "trigger");
}

static void TriggerUserEnable(void) {
  struct kevent64_s event;
  memset(&event, 0, sizeof(event));
  event.ident = 1;
  event.filter = EVFILT_USER;
  event.flags = EV_ENABLE;
  event.fflags = NOTE_TRIGGER;
  Change(&event, "trigger+enable");
}

static mach_port_t g_port;

static void SendMessage(void) {
  mach_msg_empty_send_t message;
  memset(&message, 0, sizeof(message));
  message.header.msgh_size = sizeof(message);
  message.header.msgh_bits = MACH_MSGH_BITS_REMOTE(MACH_MSG_TYPE_MAKE_SEND);
  message.header.msgh_remote_port = g_port;
  kern_return_t kr = mach_msg_send(&message.header);
  if (kr != KERN_SUCCESS) {
    printf("  mach_msg_send: 0x%x\n", kr);
  }
}

static void Drain(mach_port_t name) {
  mach_msg_empty_rcv_t buffer;
  while (mach_msg(&buffer.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0,
                  sizeof(buffer), name, 0, MACH_PORT_NULL) == KERN_SUCCESS) {
  }
}

int main(void) {
  struct kevent64_s event;

  // --- EVFILT_USER, EV_CLEAR (base's legacy wake-up) ---
  g_kq = kqueue();
  memset(&event, 0, sizeof(event));
  event.ident = 1;
  event.filter = EVFILT_USER;
  event.flags = EV_ADD | EV_CLEAR;
  Change(&event, "add user event");
  Case("user event, NOTE_TRIGGER", TriggerUser);
  Case("user event, NOTE_TRIGGER again", TriggerUser);
  Case("user event, EV_ENABLE|NOTE_TRIGGER", TriggerUserEnable);
  close(g_kq);

  // --- EVFILT_MACHPORT on a port (iOS 9 and later) ---
  g_kq = kqueue();
  mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &g_port);
  memset(&event, 0, sizeof(event));
  event.ident = g_port;
  event.filter = EVFILT_MACHPORT;
  event.flags = EV_ADD;
  printf("machport on a port: %s\n",
         Change(&event, "add machport (port)") ? "refused" : "taken");
  close(g_kq);

  // --- EVFILT_MACHPORT on a port set, no receive (libdispatch's) ---
  g_kq = kqueue();
  mach_port_t set;
  mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_PORT_SET, &set);
  mach_port_move_member(mach_task_self(), g_port, set);
  memset(&event, 0, sizeof(event));
  event.ident = set;
  event.filter = EVFILT_MACHPORT;
  event.flags = EV_ADD;
  if (Change(&event, "add machport (set)") == 0) {
    Case("port set, message", SendMessage);
    Drain(set);
    Case("port set, message again", SendMessage);
    Drain(set);
  }
  close(g_kq);
  return 0;
}
