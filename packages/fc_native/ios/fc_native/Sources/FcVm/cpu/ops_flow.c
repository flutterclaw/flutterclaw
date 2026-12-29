// Jumps, traps, and everything that belongs to the supervisor.
#include "ops.h"

#define X(name) {fcvm_op_##name##_2}, {fcvm_op_##name##_4},
static const OpEntry op_table[] = {OPS_ALL(X)};
#undef X

void cpu_run(Cpu *cpu, int64_t jumps) {
  cpu->wants_attention = false;
  fcvm_op_goto(cpu, NULL, jumps, op_table, cpu->tlb);
}

// Leaves the chain; cpu_run returns.
void fcvm_op_pause(OP_PARAMETERS) { cpu->pc = op_address(cpu, ip); }

static __attribute__((noinline)) void go_slowly(OP_PARAMETERS) {
  CodePage *page;
  const uint32_t cause = cpu_code_page(cpu, cpu->pc, &page);
  if (cause != 0) {
    // sepc is where the processor wanted to go.
    cpu_trap(cpu, cause, cpu->trap_value, false);
    tlb = cpu->tlb;
    if (--budget <= 0) return;
    TAIL fcvm_op_goto(cpu, ip, budget, table, tlb);
  }
  cpu->page_address = cpu->pc & ~PAGE_MASK_4K;
  cpu->page_ops = page->ops;
  ip = page->ops + ((cpu->pc & PAGE_MASK_4K) >> 1);
  DISPATCH();
}

void fcvm_op_goto(OP_PARAMETERS) {
  if (unlikely(budget <= 0)) return;
  const uint64_t pc = cpu->pc;
  const CodeTlbEntry *const entry = &tlb->code[(pc >> 12) % CODE_TLB_SIZE];
  if (unlikely(entry->tag != (pc & ~PAGE_MASK_4K))) RUN(go_slowly);
  cpu->page_address = entry->tag;
  cpu->page_ops = entry->page->ops;
  ip = entry->page->ops + ((pc & PAGE_MASK_4K) >> 1);
  DISPATCH();
}

#define GOTO(address)               \
  do {                              \
    cpu->pc = (address);            \
    budget--;                       \
    RUN(fcvm_op_goto);              \
  } while (0)

void fcvm_op_trap(OP_PARAMETERS) {
  cpu->pc = op_address(cpu, ip);
  cpu_trap(cpu, cpu->trap_cause, cpu->trap_value, false);
  tlb = cpu->tlb;
  budget--;
  RUN(fcvm_op_goto);
}

// A jump inside of the page. `ip` counts half words.
#define GOTO_NEAR(distance)                            \
  do {                                                 \
    ip += (distance);                                  \
    if (unlikely(--budget <= 0)) RUN(fcvm_op_pause);   \
    DISPATCH();                                        \
  } while (0)

#define FLOW(name, ...)                                                         \
  void fcvm_op_##name##_2(OP_PARAMETERS) { enum { LENGTH = 2 }; __VA_ARGS__; } \
  void fcvm_op_##name##_4(OP_PARAMETERS) { enum { LENGTH = 4 }; __VA_ARGS__; }

// A place that has not run yet. Both functions are the same, and the first is what a new page is full of.
static __attribute__((noinline)) void decode_here(OP_PARAMETERS) {
  const uint64_t address = op_address(cpu, ip);
  const uint32_t offset = (uint32_t)(address & PAGE_MASK_4K);
  const CodePage *const page = (const CodePage *)(const void *)cpu->page_ops;
  const uint8_t *const bytes = cpu->ram + ((uint64_t)page->ram_page << 12) + offset;
  uint16_t low;
  memcpy(&low, bytes, 2);
  uint32_t instruction = low;
  if ((low & 3) == 3) {
    if (offset == 4094) {
      ((Op *)(uintptr_t)ip)->code = OP_CODE(split, 2);
      DISPATCH();
    }
    memcpy(&instruction, bytes, 4);
  }
  *(Op *)(uintptr_t)ip = cpu_decode(instruction, offset, true);
  DISPATCH();
}
FLOW(decode, RUN(decode_here))

// The end of a page.
FLOW(lookup, GOTO(op_address(cpu, ip)))

// The second half lies on another page, which may change at any time, so this is decoded each time.
static __attribute__((noinline)) void run_split(OP_PARAMETERS) {
  const uint64_t address = op_address(cpu, ip);
  const CodePage *const page = (const CodePage *)(const void *)cpu->page_ops;
  uint16_t low, high;
  memcpy(&low, cpu->ram + ((uint64_t)page->ram_page << 12) + PAGE_SIZE_4K - 2, 2);
  const uint32_t cause = cpu_fetch_half(cpu, address + 2, &high);
  if (cause != 0) TRAP(cause, cpu->trap_value);
  cpu->split.ops[OPS_PER_PAGE - 1] = cpu_decode(low | (uint32_t)high << 16, PAGE_SIZE_4K - 2, false);
  cpu->split.ops[OPS_PER_PAGE + 1].code = OP_CODE_LOOKUP;
  cpu->page_ops = cpu->split.ops;
  ip = &cpu->split.ops[OPS_PER_PAGE - 1];
  DISPATCH();
}
FLOW(split, RUN(run_split))

static void fail_illegal(OP_PARAMETERS) { TRAP(CAUSE_ILLEGAL, 0); }
FLOW(illegal, RUN(fail_illegal))
OP(nop, )

FLOW(j, GOTO_NEAR(ip->c))
FLOW(j_far, GOTO(op_address(cpu, ip) + (uint64_t)IMM))
FLOW(jal, A = op_address(cpu, ip) + LENGTH; GOTO_NEAR(ip->c))
FLOW(jal_far, const uint64_t here = op_address(cpu, ip); A = here + LENGTH; GOTO(here + (uint64_t)IMM))
FLOW(jr, GOTO((B + (uint64_t)IMM) & ~1ull))
FLOW(jalr, const uint64_t to = (B + (uint64_t)IMM) & ~1ull; A = op_address(cpu, ip) + LENGTH; GOTO(to))

#define BRANCH(name, condition)                                                     \
  FLOW(name, if (condition) GOTO_NEAR(ip->c); NEXT(LENGTH))                         \
  FLOW(name##_far, if (condition) GOTO(op_address(cpu, ip) + (uint64_t)IMM); NEXT(LENGTH))
BRANCH(beq, B == A)
BRANCH(bne, B != A)
BRANCH(blt, (int64_t)B < (int64_t)A)
BRANCH(bge, (int64_t)B >= (int64_t)A)
BRANCH(bltu, B < A)
BRANCH(bgeu, B >= A)

// --- The supervisor ---

static __attribute__((noinline)) void call(OP_PARAMETERS) {
  if (!cpu->is_supervisor) TRAP(CAUSE_ECALL_U, 0);
  cpu_sbi(cpu);
  if (cpu->wants_attention) budget = 0;
  NEXT(4);
}
FLOW(ecall, RUN(call))
FLOW(ebreak, TRAP(CAUSE_BREAKPOINT, op_address(cpu, ip)))

// What was changed may allow an interrupt that waits.
#define LOOK_AT_INTERRUPTS()                                                                          \
  do {                                                                                                \
    if ((cpu->interrupts_pending & cpu->interrupts_enabled) != 0 || cpu->wants_attention) budget = 0; \
  } while (0)

static __attribute__((noinline)) void return_from_trap(OP_PARAMETERS) {
  if (!cpu->is_supervisor) TRAP(CAUSE_ILLEGAL, 0);
  cpu_return_from_trap(cpu);
  tlb = cpu->tlb;
  budget--;
  LOOK_AT_INTERRUPTS();
  RUN(fcvm_op_goto);
}
FLOW(sret, RUN(return_from_trap))

static __attribute__((noinline)) void wait(OP_PARAMETERS) {
  if (!cpu->is_supervisor) TRAP(CAUSE_ILLEGAL, 0);
  cpu->is_waiting = true;
  ip += 2;
  RUN(fcvm_op_pause);
}
FLOW(wfi, RUN(wait))

// Writes to a page with decoded instructions are seen at once. Only the page that runs may be an old one.
FLOW(fence_i, GOTO(op_address(cpu, ip) + LENGTH))

static __attribute__((noinline)) void flush_translations(OP_PARAMETERS) {
  if (!cpu->is_supervisor) TRAP(CAUSE_ILLEGAL, 0);
  if (ip->b == 0) {
    cpu_flush_tlb(cpu);
  } else {
    cpu_flush_tlb_page(cpu, B);
  }
  GOTO(op_address(cpu, ip) + 4);
}
FLOW(sfence, RUN(flush_translations))

static __attribute__((noinline)) void access_csr(OP_PARAMETERS) {
  const uint32_t number = (uint32_t)ip->c & 0xfff;
  const uint32_t kind = (uint32_t)ip->c >> 16;
  const uint64_t operand = (kind & 4) != 0 ? ip->b : B;
  const bool is_write = (kind & 3) == 1 || ip->b != 0;
  uint64_t old = 0;
  if (!cpu_read_csr(cpu, number, is_write, &old)) TRAP(CAUSE_ILLEGAL, 0);
  if (is_write) {
    const uint64_t value = (kind & 3) == 1 ? operand : (kind & 3) == 2 ? old | operand : old & ~operand;
    if (!cpu_write_csr(cpu, number, value)) TRAP(CAUSE_ILLEGAL, 0);
    tlb = cpu->tlb;
    LOOK_AT_INTERRUPTS();
  }
  A = old;
  // The translation of this very page may have changed.
  if (is_write && number == 0x180) GOTO(op_address(cpu, ip) + 4);
  if (unlikely(budget <= 0)) {
    ip += 2;
    RUN(fcvm_op_pause);
  }
  NEXT(4);
}
FLOW(csr, RUN(access_csr))

static __attribute__((noinline)) void read_time(OP_PARAMETERS) {
  if (!cpu->is_supervisor && (cpu->scounteren & 2) == 0) TRAP(CAUSE_ILLEGAL, 0);
  A = cpu->bus.now(cpu->bus.context);
  NEXT(4);
}
FLOW(time, RUN(read_time))

static __attribute__((noinline)) void zero_block(OP_PARAMETERS) {
  if (!cpu->is_supervisor && (cpu->senvcfg & 0x80) == 0) TRAP(CAUSE_ILLEGAL, 0);
  const uint32_t cause = cpu_zero_block(cpu, B);
  if (cause != 0) TRAP(cause, cpu->trap_value);
  NEXT(4);
}
FLOW(cbo_zero, RUN(zero_block))
