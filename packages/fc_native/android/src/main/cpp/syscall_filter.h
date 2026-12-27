// The sandbox as a Linux without the newest system calls.
#pragma once

// Makes every system call that came with Linux 5.1 or later fail with ENOSYS, for this process
// and everything it starts.
//
// PRoot translates the paths in the system calls that it knows. One that it does not know, such
// as openat2, would reach the kernel as it is and open files of the app. New calls get the next
// free number, so those that do not exist yet are covered too. Programs manage without them,
// because the kernels of many phones are older.
//
// May be called between fork and exec. Returns false and sets errno if the kernel refuses.
bool hideNewSystemCalls();
