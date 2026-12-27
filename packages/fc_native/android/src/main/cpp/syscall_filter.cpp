#include "syscall_filter.h"

#include <cerrno>
#include <cstddef>

#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>

namespace {

// pidfd_send_signal, the first call that has the same number on every architecture.
constexpr unsigned kFirstNew = 424;

// From here on there are calls that only ARM has, such as cacheflush.
constexpr unsigned kArmPrivate = 0x0f0000;

// Marks a call of an x32 program on x86-64, and x32 has the new calls as well.
constexpr unsigned kX32 = 0x40000000;

// A tracer such as PRoot skips a call by making its number negative.
constexpr unsigned kNegative = 0x80000000;

// The numbers after the constants say how many instructions to skip if the call has that number
// or a higher one, and how many if not.
const sock_filter kFilter[] = {
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(seccomp_data, nr)),
    BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, kFirstNew, 0, 4),
    BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, kNegative, 3, 0),
    BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, kX32, 1, 0),
    BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, kArmPrivate, 1, 0),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | ENOSYS),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
};

}  // namespace

bool hideNewSystemCalls() {
  const sock_fprog program = {sizeof kFilter / sizeof kFilter[0],
                              const_cast<sock_filter*>(kFilter)};
  // Only a process that can gain no rights by starting a program may filter its calls.
  return prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == 0 &&
         prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program) == 0;
}
