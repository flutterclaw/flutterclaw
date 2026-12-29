// The processor of the machine: one hart, RV64GC with Zba, Zbb, Zbs, Zicboz and Sstc, in user and supervisor mode.
//
// It began as the interpreter of TinyEMU (MIT, tinyemu/LICENSE) and still has its floating point. Instructions are
// decoded once for each page of memory and then run as a chain of small functions that jump to each other, so nothing is
// compiled at run time. What firmware would do in machine mode is answered by sbi.c.
#ifndef FCVM_CPU_H
#define FCVM_CPU_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define likely(x) __builtin_expect(!!(x), 1)
#define unlikely(x) __builtin_expect(!!(x), 0)

#define RAM_BASE 0x80000000ull
#define PAGE_SIZE_4K 4096ull
#define PAGE_MASK_4K 4095ull

enum {
  CAUSE_ILLEGAL = 2,
  CAUSE_BREAKPOINT = 3,
  CAUSE_LOAD_MISALIGNED = 4,
  CAUSE_LOAD_FAULT = 5,
  CAUSE_STORE_MISALIGNED = 6,
  CAUSE_STORE_FAULT = 7,
  CAUSE_ECALL_U = 8,
  CAUSE_FETCH_FAULT = 1,
  CAUSE_FETCH_PAGE_FAULT = 12,
  CAUSE_LOAD_PAGE_FAULT = 13,
  CAUSE_STORE_PAGE_FAULT = 15,
};

// Bits of sip and sie.
enum { IRQ_SOFTWARE = 1u << 1, IRQ_TIMER = 1u << 5, IRQ_EXTERNAL = 1u << 9 };

enum {
  STATUS_SIE = 1u << 1,
  STATUS_SPIE = 1u << 5,
  STATUS_SPP = 1u << 8,
  STATUS_FS_SHIFT = 13,
  STATUS_SUM = 1u << 18,
  STATUS_MXR = 1u << 19,
};

// One decoded instruction. `a` is where the result goes, or the source of a store; `b` is the first source; `c` is the
// constant, or holds the other registers.
typedef struct {
  uint16_t code;
  uint8_t a, b;
  int32_t c;
} Op;

#define OPS_PER_PAGE 2048

// The decoded instructions of one page of RAM, one place for each half word. A place of zeros is not decoded yet.
typedef struct {
  // Two more: the end of the page, and the end after an instruction that lies on two pages.
  Op ops[OPS_PER_PAGE + 2];
  uint32_t ram_page;
  uint32_t writes;
} CodePage;

typedef struct {
  uint64_t tag;     // Address of the page, or TLB_EMPTY.
  uint64_t addend;  // Added to an address of the guest gives one of the host.
} TlbEntry;

typedef struct {
  uint64_t tag;
  CodePage *page;
} CodeTlbEntry;

#define TLB_BITS 9
#define TLB_SIZE (1u << TLB_BITS)
#define CODE_TLB_SIZE 256u
#define TLB_EMPTY 1ull
#define TLB_USED 96

enum { ACCESS_READ, ACCESS_WRITE, ACCESS_CODE };

// Translations of one kind of access rights. The entries in use are listed, so that emptying costs little.
typedef struct {
  TlbEntry read[TLB_SIZE];
  TlbEntry write[TLB_SIZE];
  CodeTlbEntry code[CODE_TLB_SIZE];
  uint16_t used[3][TLB_USED];
  uint32_t used_count[3];
} Tlb;

// User mode, supervisor mode, and supervisor mode while it may reach the memory of the user.
enum { VIEW_USER, VIEW_SUPERVISOR, VIEW_SUPERVISOR_SUM, VIEW_COUNT };

typedef struct Cpu Cpu;

// How the processor reaches the rest of the machine.
typedef struct {
  void *context;
  uint64_t (*read)(void *context, uint64_t address, unsigned size);
  void (*write)(void *context, uint64_t address, unsigned size, uint64_t value);
  void (*console)(void *context, const uint8_t *bytes, size_t count);
  void (*reset)(void *context, bool is_shutdown);
  uint64_t (*now)(void *context);  // Nanoseconds since the machine began; also the counter `time` of the guest.
} CpuBus;

struct Cpu {
  uint64_t x[33];  // The last one takes what is written to x0.
  uint64_t f[32];
  uint64_t page_address;  // Of the page whose instructions run.
  const Op *page_ops;
  uint32_t fflags;
  uint8_t frm;
  uint8_t fs;             // As in sstatus: 0 is off, 3 is changed.
  bool is_fp_quick;       // The host may calculate: it rounds to nearest, and "inexact" is set already.
  bool is_supervisor;
  Tlb *tlb;               // The view of now.

  uint64_t pc;            // Only right between slices and in traps.
  uint64_t trap_value;    // stval of the trap that is about to be taken.
  uint32_t trap_cause;
  uint32_t status;        // sstatus without FS and constants.
  uint32_t interrupts_pending, interrupts_enabled;
  bool is_waiting;        // In wfi.
  bool wants_attention;   // The loop should look at interrupts or at a stop soon.
  bool is_reserved;
  uint64_t reservation;
  uint64_t stvec, sscratch, sepc, scause, stval, satp, senvcfg, timer_at;
  uint32_t scounteren;

  uint8_t *ram;
  uint64_t ram_size;
  CpuBus bus;

  CodePage *code_pages;      // A pool; only what is used takes memory.
  uint32_t code_page_count, code_page_next;
  uint16_t *code_page_of;    // For each page of RAM: its place in the pool plus one, or 0.
  CodePage split;            // For an instruction that lies on two pages.
  bool has_large_user, has_large_kernel;  // Translations of pages above 4 KiB are in the TLB.
  Tlb views[VIEW_COUNT];
};

// Returns false without memory.
bool cpu_init(Cpu *cpu, uint8_t *ram, uint64_t ram_size, CpuBus bus);
void cpu_free(Cpu *cpu);

// Runs until about `jumps` jumps were made, or until something wants attention.
void cpu_run(Cpu *cpu, int64_t jumps);
// Takes an interrupt that is pending and allowed.
void cpu_take_interrupt(Cpu *cpu);
void cpu_set_interrupt(Cpu *cpu, uint32_t bit, bool is_on);
void cpu_update_timer(Cpu *cpu);
// Has to be told when a device writes to RAM, which may hold decoded instructions.
void cpu_ram_written(Cpu *cpu, uint64_t offset, uint64_t size);

// --- For the parts of the processor. Functions that can fail return 0 or the cause of a trap, with trap_value set. ---

uint32_t cpu_load(Cpu *cpu, uint64_t address, unsigned size, uint64_t *value);
uint32_t cpu_store(Cpu *cpu, uint64_t address, unsigned size, uint64_t value);
// Memory for an atomic access.
uint32_t cpu_atomic(Cpu *cpu, uint64_t address, unsigned size, bool is_write, uint8_t **host);
uint32_t cpu_zero_block(Cpu *cpu, uint64_t address);
// The decoded page of an address.
uint32_t cpu_code_page(Cpu *cpu, uint64_t address, CodePage **page);
uint32_t cpu_fetch_half(Cpu *cpu, uint64_t address, uint16_t *half);
void cpu_flush_tlb(Cpu *cpu);
void cpu_flush_tlb_page(Cpu *cpu, uint64_t address);
void cpu_set_view(Cpu *cpu);

void cpu_trap(Cpu *cpu, uint32_t cause, uint64_t value, bool is_interrupt);
void cpu_return_from_trap(Cpu *cpu);
bool cpu_read_csr(Cpu *cpu, uint32_t number, bool will_write, uint64_t *value);
bool cpu_write_csr(Cpu *cpu, uint32_t number, uint64_t value);
void cpu_update_fp(Cpu *cpu);
void cpu_sbi(Cpu *cpu);

// Decodes the instruction at `offset` of its page. Jumps inside of the page are only made short when the page itself runs.
Op cpu_decode(uint32_t instruction, uint32_t offset, bool is_in_page);

#define CBO_BLOCK 4096u

#endif
