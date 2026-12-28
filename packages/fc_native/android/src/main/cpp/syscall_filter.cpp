#include "syscall_filter.h"

#include <cerrno>
#include <cstddef>
#include <cstdint>

#include <linux/audit.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>

namespace {

// pidfd_send_signal, the first call that has the same number on every architecture.
constexpr uint32_t kFirstNew = 424;

// From here on there are calls that only ARM has, such as cacheflush.
constexpr uint32_t kArmPrivate = 0x0f0000;

// Marks a call of an x32 program on x86-64, and x32 has the new calls as well.
constexpr uint32_t kX32 = 0x40000000;

// A tracer such as PRoot skips a call by making its number negative.
constexpr uint32_t kNegative = 0x80000000;

// kill, tkill, tgkill, rt_sigqueueinfo and rt_tgsigqueueinfo. The first argument of each says who
// gets the signal. A 64-bit phone may run programs of both kinds.
struct SignalCalls {
  uint32_t architecture;
  uint32_t numbers[5];
};

#if defined(__aarch64__) || defined(__arm__)
constexpr SignalCalls kLong = {AUDIT_ARCH_AARCH64, {129, 130, 131, 138, 240}};
constexpr SignalCalls kShort = {AUDIT_ARCH_ARM, {37, 238, 268, 178, 363}};
#else
constexpr SignalCalls kLong = {AUDIT_ARCH_X86_64, {62, 200, 234, 129, 297}};
constexpr SignalCalls kShort = {AUDIT_ARCH_I386, {37, 238, 270, 178, 335}};
#endif

// Places in the program. A jump can only go forward.
enum Step : uint32_t {
  kNumber = 0,
  kIsNew,
  kIsNegative,
  kIsX32,
  kIsArm,
  kHidden,
  kArchitecture,
  kIsLong,
  kIsShort,
  kNumberLong,
  kLongCalls,
  kNumberShort = kLongCalls + 5,
  kShortCalls,
  kReceiver = kShortCalls + 5,
  kIsEverybody,
  kIsApp,
  kIsAppGroup,
  kIsGroup,
  kAllowed,
  kRefused,
  kEnd,
};

constexpr sock_filter load(size_t offset) {
  return BPF_STMT(BPF_LD | BPF_W | BPF_ABS, static_cast<uint32_t>(offset));
}

constexpr sock_filter answer(uint32_t value) { return BPF_STMT(BPF_RET | BPF_K, value); }

// The step `at` compares and goes on with `yes` or with `no`.
constexpr sock_filter jump(uint16_t test, uint32_t value, uint32_t at, uint32_t yes, uint32_t no) {
  return BPF_JUMP(static_cast<uint16_t>(BPF_JMP | test | BPF_K), value,
                  static_cast<uint8_t>(yes - at - 1), static_cast<uint8_t>(no - at - 1));
}

}  // namespace

CallFilter::CallFilter(pid_t app, pid_t group) : steps_{} {
  static_assert(kEnd == sizeof(steps_) / sizeof(sock_filter), "Every step has a place");
  auto set = [this](uint32_t at, sock_filter step) { steps_[at] = step; };
  auto is = [&set](uint32_t at, uint32_t value, uint32_t yes, uint32_t no) {
    set(at, jump(BPF_JEQ, value, at, yes, no));
  };
  auto isFrom = [&set](uint32_t at, uint32_t value, uint32_t yes, uint32_t no) {
    set(at, jump(BPF_JGE, value, at, yes, no));
  };

  set(kNumber, load(offsetof(seccomp_data, nr)));
  isFrom(kIsNew, kFirstNew, kIsNegative, kArchitecture);
  isFrom(kIsNegative, kNegative, kAllowed, kIsX32);
  isFrom(kIsX32, kX32, kHidden, kIsArm);
  isFrom(kIsArm, kArmPrivate, kAllowed, kHidden);
  set(kHidden, answer(SECCOMP_RET_ERRNO | ENOSYS));

  set(kArchitecture, load(offsetof(seccomp_data, arch)));
  is(kIsLong, kLong.architecture, kNumberLong, kIsShort);
  is(kIsShort, kShort.architecture, kNumberShort, kAllowed);
  set(kNumberLong, load(offsetof(seccomp_data, nr)));
  set(kNumberShort, load(offsetof(seccomp_data, nr)));
  for (uint32_t i = 0; i < 5; ++i) {
    const bool isLast = i == 4;
    is(kLongCalls + i, kLong.numbers[i], kReceiver, isLast ? kAllowed : kLongCalls + i + 1);
    is(kShortCalls + i, kShort.numbers[i], kReceiver, isLast ? kAllowed : kShortCalls + i + 1);
  }

  // The kernel looks at the lower half of the argument only, and so does this.
  set(kReceiver, load(offsetof(seccomp_data, args)));
  is(kIsEverybody, static_cast<uint32_t>(-1), kRefused, kIsApp);
  is(kIsApp, static_cast<uint32_t>(app), kRefused, kIsAppGroup);
  is(kIsAppGroup, static_cast<uint32_t>(-app), kRefused, kIsGroup);
  is(kIsGroup, static_cast<uint32_t>(-group), kRefused, kAllowed);
  set(kAllowed, answer(SECCOMP_RET_ALLOW));
  set(kRefused, answer(SECCOMP_RET_ERRNO | EPERM));
}

bool CallFilter::apply() const {
  const sock_fprog program = {static_cast<unsigned short>(steps_.size()),
                              const_cast<sock_filter*>(steps_.data())};
  // Only a process that can gain no rights by starting a program may filter its calls.
  return prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == 0 &&
         prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &program) == 0;
}
