// The sandbox as a Linux without the newest system calls, and without a way to end the app.
#pragma once

#include <array>

#include <linux/filter.h>
#include <sys/types.h>

// What the kernel checks at every system call of a process and of everything it starts.
//
// Every call that came with Linux 5.1 or later fails with ENOSYS. PRoot translates the paths in
// the system calls that it knows. One that it does not know, such as openat2, would reach the
// kernel as it is and open files of the app. New calls get the next free number, so those that do
// not exist yet are covered too. Programs manage without them, because the kernels of many phones
// are older.
//
// A signal to the app, or to every process that may get one, fails with EPERM. Commands run as the
// user of the app, so `kill -9 -1` would end it together with everything it does.
class CallFilter {
 public:
  // `app` is the process to protect, and `group` its process group.
  CallFilter(pid_t app, pid_t group);

  // May be called between fork and exec. Returns false and sets errno if the kernel refuses.
  bool apply() const;

 private:
  std::array<sock_filter, 28> steps_;
};
