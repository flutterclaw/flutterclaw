// Traps, interrupts and the registers of the supervisor.
#include "cpu.h"

#include <string.h>

enum {
  STATUS_WRITABLE = STATUS_SIE | STATUS_SPIE | STATUS_SPP | STATUS_SUM | STATUS_MXR,
  INTERRUPTS_ALL = IRQ_SOFTWARE | IRQ_TIMER | IRQ_EXTERNAL,
};

void cpu_update_fp(Cpu *cpu) { cpu->is_fp_quick = cpu->frm == 0 && (cpu->fflags & 1) != 0; }

void cpu_trap(Cpu *cpu, uint32_t cause, uint64_t value, bool is_interrupt) {
  cpu->scause = cause | (is_interrupt ? 1ull << 63 : 0);
  cpu->sepc = cpu->pc;
  cpu->stval = value;
  uint32_t status = cpu->status & ~(uint32_t)(STATUS_SPIE | STATUS_SPP | STATUS_SIE);
  if ((cpu->status & STATUS_SIE) != 0) status |= STATUS_SPIE;
  if (cpu->is_supervisor) status |= STATUS_SPP;
  cpu->status = status;
  cpu->is_supervisor = true;
  cpu->is_reserved = false;
  cpu->pc = cpu->stvec;
  cpu_set_view(cpu);
}

void cpu_return_from_trap(Cpu *cpu) {
  uint32_t status = cpu->status & ~(uint32_t)(STATUS_SIE | STATUS_SPP);
  if ((cpu->status & STATUS_SPIE) != 0) status |= STATUS_SIE;
  cpu->is_supervisor = (cpu->status & STATUS_SPP) != 0;
  cpu->status = status | STATUS_SPIE;
  cpu->is_reserved = false;
  cpu->pc = cpu->sepc;
  cpu_set_view(cpu);
}

void cpu_take_interrupt(Cpu *cpu) {
  const uint32_t ready = cpu->interrupts_pending & cpu->interrupts_enabled;
  if (ready == 0) return;
  // An interrupt ends the waiting even when it may not be taken.
  cpu->is_waiting = false;
  if (cpu->is_supervisor && (cpu->status & STATUS_SIE) == 0) return;
  const uint32_t number = (ready & IRQ_EXTERNAL) != 0 ? 9 : (ready & IRQ_SOFTWARE) != 0 ? 1 : 5;
  cpu_trap(cpu, number, 0, true);
}

void cpu_set_interrupt(Cpu *cpu, uint32_t bit, bool is_on) {
  if (is_on) {
    cpu->interrupts_pending |= bit;
    if ((cpu->interrupts_enabled & bit) != 0) cpu->wants_attention = true;
  } else {
    cpu->interrupts_pending &= ~bit;
  }
}

void cpu_update_timer(Cpu *cpu) {
  cpu_set_interrupt(cpu, IRQ_TIMER, cpu->bus.now(cpu->bus.context) >= cpu->timer_at);
}

bool cpu_read_csr(Cpu *cpu, uint32_t number, bool will_write, uint64_t *value) {
  if ((number & 0xc00) == 0xc00 && will_write) return false;
  const uint32_t level = (number >> 8) & 3;
  if (level > 1 || (level == 1 && !cpu->is_supervisor)) return false;
  switch (number) {
    case 0x001:
    case 0x002:
    case 0x003:
      if (cpu->fs == 0) return false;
      *value = number == 1 ? cpu->fflags : number == 2 ? cpu->frm : cpu->fflags | (uint32_t)cpu->frm << 5;
      return true;
    case 0xc00:  // Cycles and instructions are not counted; the time grows as they do.
    case 0xc01:
    case 0xc02:
      if (!cpu->is_supervisor && ((cpu->scounteren >> (number & 3)) & 1) == 0) return false;
      *value = cpu->bus.now(cpu->bus.context);
      return true;
    case 0x100: {
      // User mode has 64 bits as well.
      uint64_t status = cpu->status | (uint64_t)cpu->fs << STATUS_FS_SHIFT | 2ull << 32;
      if (cpu->fs == 3) status |= 1ull << 63;
      *value = status;
      return true;
    }
    case 0x104: *value = cpu->interrupts_enabled; return true;
    case 0x105: *value = cpu->stvec; return true;
    case 0x106: *value = cpu->scounteren; return true;
    case 0x10a: *value = cpu->senvcfg; return true;
    case 0x140: *value = cpu->sscratch; return true;
    case 0x141: *value = cpu->sepc; return true;
    case 0x142: *value = cpu->scause; return true;
    case 0x143: *value = cpu->stval; return true;
    case 0x144: *value = cpu->interrupts_pending; return true;
    case 0x14d: *value = cpu->timer_at; return true;
    case 0x180: *value = cpu->satp; return true;
    default: return false;
  }
}

static void write_status(Cpu *cpu, uint64_t value) {
  const uint32_t status = (uint32_t)value & STATUS_WRITABLE;
  if (((status ^ cpu->status) & STATUS_MXR) != 0) cpu_flush_tlb(cpu);
  cpu->status = status;
  cpu->fs = (value >> STATUS_FS_SHIFT) & 3;
  cpu_set_view(cpu);
}

bool cpu_write_csr(Cpu *cpu, uint32_t number, uint64_t value) {
  switch (number) {
    case 0x001:
    case 0x002:
    case 0x003:
      if (number != 2) cpu->fflags = value & 31;
      if (number == 2) cpu->frm = value & 7;
      if (number == 3) cpu->frm = (value >> 5) & 7;
      cpu->fs = 3;
      cpu_update_fp(cpu);
      return true;
    case 0x100: write_status(cpu, value); return true;
    case 0x104: cpu->interrupts_enabled = value & INTERRUPTS_ALL; return true;
    case 0x105: cpu->stvec = value & ~3ull; return true;
    case 0x106: cpu->scounteren = value & 7; return true;
    case 0x10a: cpu->senvcfg = value & 0xf0; return true;
    case 0x140: cpu->sscratch = value; return true;
    case 0x141: cpu->sepc = value & ~1ull; return true;
    case 0x142: cpu->scause = value; return true;
    case 0x143: cpu->stval = value; return true;
    case 0x144:
      cpu->interrupts_pending =
          (cpu->interrupts_pending & ~(uint32_t)IRQ_SOFTWARE) | ((uint32_t)value & IRQ_SOFTWARE);
      return true;
    case 0x14d:
      cpu->timer_at = value;
      cpu_update_timer(cpu);
      return true;
    case 0x180:
      // Pages of three levels or none; anything else leaves the register as it is. There are no address space numbers.
      if (value >> 60 == 0 || value >> 60 == 8) {
        cpu->satp = value & (15ull << 60 | ((1ull << 44) - 1));
        cpu_flush_tlb(cpu);
      }
      return true;
    default: return false;
  }
}
