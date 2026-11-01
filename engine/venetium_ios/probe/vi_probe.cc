// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// vi_probe: base on the device, before any of the browser. Run from a
// jailbroken device's shell; every line it prints is one thing that works.

#include <stdio.h>

#include <string>

#include "base/at_exit.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/logging.h"
#include "base/logging/logging_settings.h"
#include "base/run_loop.h"
#include "base/synchronization/waitable_event.h"
#include "base/system/sys_info.h"
#include "base/task/single_thread_task_executor.h"
#include "base/task/single_thread_task_runner.h"
#include "base/threading/platform_thread.h"
#include "base/threading/thread.h"
#include "base/time/time.h"

namespace {

thread_local int g_counter = 1;

struct Tracked {
  Tracked() { printf("  thread_local object made on %s\n", Where()); }
  ~Tracked() { printf("  thread_local object destroyed on %s\n", Where()); }
  static const char* Where() {
    return base::PlatformThread::GetName();
  }
  int value = 7;
};

thread_local Tracked g_tracked;

void OnWorker(base::WaitableEvent* done, int* seen) {
  // A fresh thread sees the initial value, not the main thread's.
  *seen = g_counter;
  g_counter = 100;
  *seen += g_tracked.value;
  done->Signal();
}

}  // namespace

int main(int argc, char** argv) {
  // (Each line as it is printed: a probe may stop halfway.)
  setvbuf(stdout, nullptr, _IONBF, 0);
  base::AtExitManager at_exit;
  base::CommandLine::Init(argc, argv);
  logging::LoggingSettings settings;
  settings.logging_dest = logging::LOG_TO_STDERR;
  logging::InitLogging(settings);

  printf("vi_probe: Venetium for iOS, base on the device\n");
  printf("  %s %s on %s, %d CPUs, %lld MB\n",
         base::SysInfo::OperatingSystemName().c_str(),
         base::SysInfo::OperatingSystemVersion().c_str(),
         base::SysInfo::HardwareModelName().c_str(),
         base::SysInfo::NumberOfProcessors(),
         static_cast<long long>(base::SysInfo::AmountOfPhysicalMemory()
                                    .InMiB()));

  g_counter = 5;
  printf("  thread_local on the main thread: %d (5)\n", g_counter);

  base::SingleThreadTaskExecutor executor;
  base::Thread worker("vi_probe worker");
  CHECK(worker.Start());
  base::WaitableEvent done;
  int seen = 0;
  worker.task_runner()->PostTask(FROM_HERE,
                                 base::BindOnce(&OnWorker, &done, &seen));
  done.Wait();
  printf("  thread_local on another thread: %d (8)\n", seen);
  worker.Stop();

  // An IO thread (base's kqueue message pump), woken by tasks posted from
  // this thread: right away, after it has gone idle, and after a delay.
  base::Thread io("vi_probe IO");
  CHECK(io.StartWithOptions(base::Thread::Options(base::MessagePumpType::IO,
                                                  0)));
  for (int i = 0; i < 3; ++i) {
    base::WaitableEvent ran;
    base::TimeTicks posted = base::TimeTicks::Now();
    io.task_runner()->PostTask(
        FROM_HERE, base::BindOnce(&base::WaitableEvent::Signal,
                                  base::Unretained(&ran)));
    bool on_time = ran.TimedWait(base::Seconds(2));
    printf("  an IO thread task %d: %s (%lld ms)\n", i,
           on_time ? "ran" : "DID NOT RUN in 2 s",
           static_cast<long long>(
               (base::TimeTicks::Now() - posted).InMilliseconds()));
    base::PlatformThread::Sleep(base::Milliseconds(200));
  }
  {
    base::WaitableEvent ran;
    base::TimeTicks posted = base::TimeTicks::Now();
    io.task_runner()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(&base::WaitableEvent::Signal, base::Unretained(&ran)),
        base::Milliseconds(100));
    bool on_time = ran.TimedWait(base::Seconds(2));
    printf("  an IO thread 100 ms task: %s (%lld ms)\n",
           on_time ? "ran" : "DID NOT RUN in 2 s",
           static_cast<long long>(
               (base::TimeTicks::Now() - posted).InMilliseconds()));
  }
  io.Stop();

  base::RunLoop run_loop;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, run_loop.QuitClosure(), base::Milliseconds(50));
  base::TimeTicks start = base::TimeTicks::Now();
  run_loop.Run();
  printf("  a 50 ms task ran after %lld ms\n",
         static_cast<long long>(
             (base::TimeTicks::Now() - start).InMilliseconds()));

  std::optional<base::Value> json =
      base::JSONReader::Read(R"({"engine": "Blink", "versions": [5, 6, 7]})",
                             base::JSON_PARSE_RFC);
  printf("  JSON (Rust): %s\n",
         json && json->is_dict() ? "parsed" : "FAILED");

  base::FilePath temp;
  if (base::CreateTemporaryFile(&temp)) {
    base::WriteFile(temp, "venetium");
    std::string read_back;
    base::ReadFileToString(temp, &read_back);
    printf("  a file written and read back: %s\n", read_back.c_str());
    base::DeleteFile(temp);
  }

  printf("vi_probe: done\n");
  return 0;
}
