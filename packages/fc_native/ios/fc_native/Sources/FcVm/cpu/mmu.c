// Memory as the processor sees it: pages, the cache of translations, devices, and pages with decoded instructions.
#include "cpu.h"
#include "ops.h"

#include <string.h>
#include <sys/mman.h>

enum {
  PTE_VALID = 1u << 0,
  PTE_READ = 1u << 1,
  PTE_WRITE = 1u << 2,
  PTE_EXECUTE = 1u << 3,
  PTE_USER = 1u << 4,
  PTE_ACCESSED = 1u << 6,
  PTE_DIRTY = 1u << 7,
};

// Room for the decoded instructions of so many pages, 16 KiB for each. Memory is only taken for those that ran.
#define CODE_PAGES 1024u
// So many writes make a page with instructions a page of data again.
#define WRITES_TO_DATA 48u

bool cpu_init(Cpu *cpu, uint8_t *ram, uint64_t ram_size, CpuBus bus) {
  memset(cpu, 0, sizeof(*cpu));
  cpu->ram = ram;
  cpu->ram_size = ram_size;
  cpu->bus = bus;
  cpu->is_supervisor = true;
  cpu->timer_at = UINT64_MAX;
  cpu->code_page_count = CODE_PAGES;
  void *pages = mmap(NULL, CODE_PAGES * sizeof(CodePage), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (pages == MAP_FAILED) return false;
  void *index =
      mmap(NULL, (ram_size >> 12) * sizeof(uint16_t), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (index == MAP_FAILED) {
    munmap(pages, CODE_PAGES * sizeof(CodePage));
    return false;
  }
  cpu->code_pages = pages;
  cpu->code_page_of = index;
  for (int view = 0; view < VIEW_COUNT; view++) {
    for (unsigned i = 0; i < TLB_SIZE; i++) {
      cpu->views[view].read[i].tag = TLB_EMPTY;
      cpu->views[view].write[i].tag = TLB_EMPTY;
    }
    for (unsigned i = 0; i < CODE_TLB_SIZE; i++) cpu->views[view].code[i].tag = TLB_EMPTY;
  }
  cpu_set_view(cpu);
  cpu_update_fp(cpu);
  return true;
}

void cpu_free(Cpu *cpu) {
  if (cpu->code_pages != NULL) munmap(cpu->code_pages, CODE_PAGES * sizeof(CodePage));
  if (cpu->code_page_of != NULL) munmap(cpu->code_page_of, (cpu->ram_size >> 12) * sizeof(uint16_t));
  cpu->code_pages = NULL;
  cpu->code_page_of = NULL;
}

void cpu_set_view(Cpu *cpu) {
  const int view = !cpu->is_supervisor ? VIEW_USER
                   : (cpu->status & STATUS_SUM) ? VIEW_SUPERVISOR_SUM
                                                : VIEW_SUPERVISOR;
  cpu->tlb = &cpu->views[view];
}

// --- The cache of translations ---

static void empty_kind(Tlb *tlb, int access) {
  const uint32_t count = tlb->used_count[access];
  tlb->used_count[access] = 0;
  if (access == ACCESS_CODE) {
    if (count <= TLB_USED) {
      for (uint32_t i = 0; i < count; i++) tlb->code[tlb->used[access][i]].tag = TLB_EMPTY;
    } else {
      for (uint32_t i = 0; i < CODE_TLB_SIZE; i++) tlb->code[i].tag = TLB_EMPTY;
    }
    return;
  }
  TlbEntry *const entries = access == ACCESS_READ ? tlb->read : tlb->write;
  if (count <= TLB_USED) {
    for (uint32_t i = 0; i < count; i++) entries[tlb->used[access][i]].tag = TLB_EMPTY;
  } else {
    for (uint32_t i = 0; i < TLB_SIZE; i++) entries[i].tag = TLB_EMPTY;
  }
}

static void empty_kind_everywhere(Cpu *cpu, int access) {
  for (int view = 0; view < VIEW_COUNT; view++) empty_kind(&cpu->views[view], access);
}

void cpu_flush_tlb(Cpu *cpu) {
  for (int access = ACCESS_READ; access <= ACCESS_CODE; access++) empty_kind_everywhere(cpu, access);
  cpu->has_large_user = false;
  cpu->has_large_kernel = false;
}

void cpu_flush_tlb_page(Cpu *cpu, uint64_t address) {
  // One address stands for its whole page, and of a large page there may be many entries.
  if ((address >> 63) != 0 ? cpu->has_large_kernel : cpu->has_large_user) {
    cpu_flush_tlb(cpu);
    return;
  }
  const uint64_t tag = address & ~PAGE_MASK_4K;
  const uint32_t place = (uint32_t)(address >> 12);
  for (int view = 0; view < VIEW_COUNT; view++) {
    Tlb *const tlb = &cpu->views[view];
    TlbEntry *const read = &tlb->read[place % TLB_SIZE];
    TlbEntry *const write = &tlb->write[place % TLB_SIZE];
    CodeTlbEntry *const code = &tlb->code[place % CODE_TLB_SIZE];
    // The lists of what is in use may name an empty entry.
    if (read->tag == tag) read->tag = TLB_EMPTY;
    if (write->tag == tag) write->tag = TLB_EMPTY;
    if (code->tag == tag) code->tag = TLB_EMPTY;
  }
}

static void note_used(Tlb *tlb, int access, uint32_t place) {
  const uint32_t count = tlb->used_count[access];
  if (count < TLB_USED) tlb->used[access][count] = (uint16_t)place;
  if (count <= TLB_USED) tlb->used_count[access] = count + 1;
}

static void remember(Cpu *cpu, uint64_t address, uint64_t ram_offset, int access) {
  Tlb *const tlb = cpu->tlb;
  const uint32_t place = (uint32_t)(address >> 12) % TLB_SIZE;
  TlbEntry *const entry = access == ACCESS_READ ? &tlb->read[place] : &tlb->write[place];
  if (entry->tag == TLB_EMPTY) note_used(tlb, access, place);
  entry->tag = address & ~PAGE_MASK_4K;
  entry->addend = (uint64_t)(uintptr_t)(cpu->ram + (ram_offset & ~PAGE_MASK_4K)) - (address & ~PAGE_MASK_4K);
}

// --- Pages with instructions ---

static void forget_code_page(Cpu *cpu, uint32_t ram_page) {
  cpu->code_page_of[ram_page] = 0;
  empty_kind_everywhere(cpu, ACCESS_CODE);
}

// The place may be taken by another page, but not before the processor has left this one.
static CodePage *new_code_page(Cpu *cpu, uint32_t ram_page) {
  const uint32_t place = cpu->code_page_next;
  if (place % 64 == 0) {
    // Makes room for the next ones at once, so that the translations are emptied seldom.
    for (uint32_t i = place; i < place + 64; i++) {
      const uint32_t old = cpu->code_pages[i].ram_page;
      if (cpu->code_page_of[old] == i + 1) cpu->code_page_of[old] = 0;
    }
    empty_kind_everywhere(cpu, ACCESS_CODE);
  }
  cpu->code_page_next = (place + 1) % cpu->code_page_count;
  CodePage *const page = &cpu->code_pages[place];
  memset(page, 0, sizeof(*page));
  page->ops[OPS_PER_PAGE].code = OP_CODE_LOOKUP;
  page->ram_page = ram_page;
  cpu->code_page_of[ram_page] = (uint16_t)(place + 1);
  // From now on every write to it has to be seen.
  empty_kind_everywhere(cpu, ACCESS_WRITE);
  return page;
}

// One write of the program itself, at most to the end of the page.
static void code_written(Cpu *cpu, uint32_t ram_page, uint32_t offset, unsigned size) {
  CodePage *const page = &cpu->code_pages[cpu->code_page_of[ram_page] - 1];
  if (++page->writes > WRITES_TO_DATA) {
    forget_code_page(cpu, ram_page);
    return;
  }
  // An instruction of four bytes may begin two bytes before.
  const uint32_t first = offset < 2 ? 0 : (offset - 2) / 2;
  const uint32_t last = (offset + size - 1) / 2;
  for (uint32_t i = first; i <= last; i++) page->ops[i] = (Op){0};
}

void cpu_ram_written(Cpu *cpu, uint64_t offset, uint64_t size) {
  if (size == 0) return;
  for (uint64_t page = offset >> 12; page <= (offset + size - 1) >> 12; page++) {
    if (cpu->code_page_of[page] != 0) forget_code_page(cpu, (uint32_t)page);
  }
}

// --- Translation ---

static uint64_t load_ram64(const Cpu *cpu, uint64_t offset) {
  uint64_t value;
  memcpy(&value, cpu->ram + offset, 8);
  return value;
}

// Returns false for a page fault.
static bool translate(Cpu *cpu, uint64_t address, int access, uint64_t *physical) {
  if (cpu->satp >> 60 == 0) {
    *physical = address;
    return true;
  }
  // Sv39: what lies above bit 38 repeats it.
  if ((uint64_t)((int64_t)(address << 25) >> 25) != address) return false;
  uint64_t table = (cpu->satp & ((1ull << 44) - 1)) << 12;
  for (int level = 2; level >= 0; level--) {
    const int shift = 12 + 9 * level;
    const uint64_t place = table + ((address >> shift) & 511) * 8 - RAM_BASE;
    if (place >= cpu->ram_size) return false;
    uint64_t entry = load_ram64(cpu, place);
    if ((entry & PTE_VALID) == 0) return false;
    const uint64_t target = ((entry >> 10) & ((1ull << 44) - 1)) << 12;
    if ((entry & (PTE_READ | PTE_WRITE | PTE_EXECUTE)) == 0) {
      table = target;
      continue;
    }
    if ((entry & (PTE_READ | PTE_WRITE)) == PTE_WRITE) return false;
    if (cpu->is_supervisor) {
      if ((entry & PTE_USER) != 0 && (access == ACCESS_CODE || (cpu->status & STATUS_SUM) == 0)) return false;
    } else if ((entry & PTE_USER) == 0) {
      return false;
    }
    const uint32_t needed = access == ACCESS_READ    ? PTE_READ
                            : access == ACCESS_WRITE ? PTE_WRITE
                                                     : PTE_EXECUTE;
    if ((entry & needed) == 0 &&
        !(access == ACCESS_READ && (cpu->status & STATUS_MXR) != 0 && (entry & PTE_EXECUTE) != 0)) {
      return false;
    }
    const uint64_t rest = (1ull << shift) - 1;
    if ((target & rest) != 0) return false;
    const uint64_t marked = entry | PTE_ACCESSED | (access == ACCESS_WRITE ? PTE_DIRTY : 0);
    if (marked != entry) memcpy(cpu->ram + place, &marked, 8);
    if (level > 0) {
      if ((address >> 63) != 0) {
        cpu->has_large_kernel = true;
      } else {
        cpu->has_large_user = true;
      }
    }
    *physical = target | (address & rest);
    return true;
  }
  return false;
}

static uint32_t fail(Cpu *cpu, uint32_t cause, uint64_t address) {
  cpu->trap_value = address;
  return cause;
}

static uint64_t get_bytes(const uint8_t *from, unsigned size) {
  uint64_t value = 0;
  memcpy(&value, from, size);
  return value;
}

uint32_t cpu_load(Cpu *cpu, uint64_t address, unsigned size, uint64_t *value) {
  const uint64_t in_page = address & PAGE_MASK_4K;
  if (in_page + size > PAGE_SIZE_4K) {
    uint64_t result = 0;
    for (unsigned i = 0; i < size; i++) {
      uint64_t byte;
      const uint32_t cause = cpu_load(cpu, address + i, 1, &byte);
      if (cause != 0) return cause;
      result |= byte << (8 * i);
    }
    *value = result;
    return 0;
  }
  uint64_t physical;
  if (!translate(cpu, address, ACCESS_READ, &physical)) return fail(cpu, CAUSE_LOAD_PAGE_FAULT, address);
  const uint64_t offset = physical - RAM_BASE;
  if (offset < cpu->ram_size) {
    remember(cpu, address, offset, ACCESS_READ);
    *value = get_bytes(cpu->ram + offset, size);
    return 0;
  }
  *value = cpu->bus.read(cpu->bus.context, physical, size);
  return 0;
}

uint32_t cpu_store(Cpu *cpu, uint64_t address, unsigned size, uint64_t value) {
  const uint64_t in_page = address & PAGE_MASK_4K;
  uint64_t physical;
  if (in_page + size > PAGE_SIZE_4K) {
    // Nothing is written unless both pages can be.
    const uint64_t next = (address | PAGE_MASK_4K) + 1;
    if (!translate(cpu, next, ACCESS_WRITE, &physical)) return fail(cpu, CAUSE_STORE_PAGE_FAULT, next);
    for (unsigned i = 0; i < size; i++) {
      const uint32_t cause = cpu_store(cpu, address + i, 1, (value >> (8 * i)) & 0xff);
      if (cause != 0) return cause;
    }
    return 0;
  }
  if (!translate(cpu, address, ACCESS_WRITE, &physical)) return fail(cpu, CAUSE_STORE_PAGE_FAULT, address);
  const uint64_t offset = physical - RAM_BASE;
  if (offset < cpu->ram_size) {
    const uint32_t ram_page = (uint32_t)(offset >> 12);
    if (cpu->code_page_of[ram_page] != 0) code_written(cpu, ram_page, (uint32_t)in_page, size);
    if (cpu->code_page_of[ram_page] == 0) remember(cpu, address, offset, ACCESS_WRITE);
    memcpy(cpu->ram + offset, &value, size);
    return 0;
  }
  cpu->bus.write(cpu->bus.context, physical, size, value);
  return 0;
}

uint32_t cpu_atomic(Cpu *cpu, uint64_t address, unsigned size, bool is_write, uint8_t **host) {
  if ((address & (size - 1)) != 0) {
    return fail(cpu, is_write ? CAUSE_STORE_MISALIGNED : CAUSE_LOAD_MISALIGNED, address);
  }
  const TlbEntry *const entry = &(is_write ? cpu->tlb->write : cpu->tlb->read)[(address >> 12) % TLB_SIZE];
  if (likely(entry->tag == (address & ~PAGE_MASK_4K))) {
    *host = (uint8_t *)(uintptr_t)(entry->addend + address);
    return 0;
  }
  uint64_t physical;
  if (!translate(cpu, address, is_write ? ACCESS_WRITE : ACCESS_READ, &physical)) {
    return fail(cpu, is_write ? CAUSE_STORE_PAGE_FAULT : CAUSE_LOAD_PAGE_FAULT, address);
  }
  const uint64_t offset = physical - RAM_BASE;
  if (offset >= cpu->ram_size) return fail(cpu, is_write ? CAUSE_STORE_FAULT : CAUSE_LOAD_FAULT, address);
  if (is_write) {
    const uint32_t ram_page = (uint32_t)(offset >> 12);
    if (cpu->code_page_of[ram_page] != 0) code_written(cpu, ram_page, (uint32_t)(address & PAGE_MASK_4K), size);
    if (cpu->code_page_of[ram_page] == 0) remember(cpu, address, offset, ACCESS_WRITE);
  } else {
    remember(cpu, address, offset, ACCESS_READ);
  }
  *host = cpu->ram + offset;
  return 0;
}

uint32_t cpu_zero_block(Cpu *cpu, uint64_t address) {
  const uint64_t block = address & ~(uint64_t)(CBO_BLOCK - 1);
  uint64_t physical;
  if (!translate(cpu, address, ACCESS_WRITE, &physical)) return fail(cpu, CAUSE_STORE_PAGE_FAULT, address);
  const uint64_t offset = (physical - RAM_BASE) & ~(uint64_t)(CBO_BLOCK - 1);
  if (offset >= cpu->ram_size) return fail(cpu, CAUSE_STORE_FAULT, address);
  cpu_ram_written(cpu, offset, CBO_BLOCK);
  remember(cpu, block, offset, ACCESS_WRITE);
  memset(cpu->ram + offset, 0, CBO_BLOCK);
  return 0;
}

uint32_t cpu_code_page(Cpu *cpu, uint64_t address, CodePage **page) {
  uint64_t physical;
  if (!translate(cpu, address, ACCESS_CODE, &physical)) return fail(cpu, CAUSE_FETCH_PAGE_FAULT, address);
  const uint64_t offset = physical - RAM_BASE;
  if (offset >= cpu->ram_size) return fail(cpu, CAUSE_FETCH_FAULT, address);
  const uint32_t ram_page = (uint32_t)(offset >> 12);
  const uint32_t known = cpu->code_page_of[ram_page];
  CodePage *const found = known != 0 ? &cpu->code_pages[known - 1] : new_code_page(cpu, ram_page);
  const uint32_t place = (uint32_t)(address >> 12) % CODE_TLB_SIZE;
  CodeTlbEntry *const entry = &cpu->tlb->code[place];
  if (entry->tag == TLB_EMPTY) note_used(cpu->tlb, ACCESS_CODE, place);
  entry->tag = address & ~PAGE_MASK_4K;
  entry->page = found;
  *page = found;
  return 0;
}

uint32_t cpu_fetch_half(Cpu *cpu, uint64_t address, uint16_t *half) {
  uint64_t physical;
  if (!translate(cpu, address, ACCESS_CODE, &physical)) return fail(cpu, CAUSE_FETCH_PAGE_FAULT, address);
  const uint64_t offset = physical - RAM_BASE;
  if (offset >= cpu->ram_size) return fail(cpu, CAUSE_FETCH_FAULT, address);
  *half = (uint16_t)get_bytes(cpu->ram + offset, 2);
  return 0;
}
