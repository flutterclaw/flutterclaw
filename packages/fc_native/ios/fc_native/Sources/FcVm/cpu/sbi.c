// What the kernel asks the firmware for (the Supervisor Binary Interface). There is no firmware: the engine answers.
#include <string.h>

#include "cpu.h"

enum {
  SBI_BASE = 0x10,
  SBI_TIME = 0x54494d45,
  SBI_RESET = 0x53525354,
  SBI_CONSOLE = 0x4442434e,
};
enum { SBI_OK = 0, SBI_NOT_SUPPORTED = -2, SBI_INVALID = -3 };

typedef struct {
  int64_t error, value;
} Answer;

static Answer answer_base(uint64_t function, uint64_t extension) {
  switch (function) {
    case 0: return (Answer){SBI_OK, 2 << 24};  // Version 2.0 of the interface.
    case 1:                                    // Who made it, which version, and the numbers of the processor.
    case 2:
    case 4:
    case 5:
    case 6: return (Answer){SBI_OK, 0};
    case 3:
      return (Answer){SBI_OK, extension == SBI_BASE || extension == SBI_TIME || extension == SBI_RESET ||
                                  extension == SBI_CONSOLE};
    default: return (Answer){SBI_NOT_SUPPORTED, 0};
  }
}

static Answer answer_console(Cpu *cpu, uint64_t function, uint64_t first, uint64_t second) {
  if (function == 2) {
    const uint8_t byte = (uint8_t)first;
    cpu->bus.console(cpu->bus.context, &byte, 1);
    return (Answer){SBI_OK, 0};
  }
  // Nobody types.
  if (function == 1) return (Answer){SBI_OK, 0};
  if (function != 0) return (Answer){SBI_NOT_SUPPORTED, 0};
  const uint64_t offset = second - RAM_BASE;
  if (offset >= cpu->ram_size || first > cpu->ram_size - offset) return (Answer){SBI_INVALID, 0};
  cpu->bus.console(cpu->bus.context, cpu->ram + offset, first);
  return (Answer){SBI_OK, (int64_t)first};
}

void cpu_sbi(Cpu *cpu) {
  uint64_t *const a = &cpu->x[10];
  const uint64_t extension = a[7], function = a[6];
  Answer answer = {SBI_NOT_SUPPORTED, 0};
  switch (extension) {
    case SBI_BASE: answer = answer_base(function, a[0]); break;
    case SBI_TIME:
      if (function != 0) break;
      cpu->timer_at = a[0];
      cpu_update_timer(cpu);
      answer.error = SBI_OK;
      break;
    case SBI_CONSOLE: answer = answer_console(cpu, function, a[0], a[1]); break;
    case SBI_RESET:
      if (function != 0) break;
      cpu->bus.reset(cpu->bus.context, a[0] == 0);
      cpu->wants_attention = true;
      answer.error = SBI_OK;
      break;
    default: break;
  }
  a[0] = (uint64_t)answer.error;
  a[1] = (uint64_t)answer.value;
}
