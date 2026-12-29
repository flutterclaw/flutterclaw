// Loads, stores and atomic accesses. What the cache of translations does not know takes the slow way in mmu.c.
#include "ops.h"

// An access that ends on the next page has another tag there, so it takes the slow way too.
#define IS_KNOWN(entry, address, size) \
  likely((entry)->tag == (((address) + (size) - 1) & ~PAGE_MASK_4K))
#define HOST(entry, address) ((uint8_t *)(uintptr_t)((entry)->addend + (address)))
#define PLACE(address) (((address) >> 12) % TLB_SIZE)

#define LOAD(name, type, result)                                         \
  static __attribute__((noinline)) void name##_slowly(OP_PARAMETERS) {   \
    uint64_t loaded = 0;                                                 \
    const uint32_t cause = cpu_load(cpu, B + (uint64_t)IMM, sizeof(type), &loaded); \
    if (cause != 0) TRAP(cause, cpu->trap_value);                        \
    const type value = (type)loaded;                                     \
    if (cpu->wants_attention) budget = 0;                                \
    result;                                                              \
    ip += (ip->code & 1) + 1;                                            \
    DISPATCH();                                                          \
  }                                                                      \
  OP(name, {                                                             \
    const uint64_t address = B + (uint64_t)IMM;                          \
    const TlbEntry *const entry = &tlb->read[PLACE(address)];            \
    if (!IS_KNOWN(entry, address, sizeof(type))) RUN(name##_slowly);     \
    type value;                                                          \
    memcpy(&value, HOST(entry, address), sizeof(type));                  \
    result;                                                              \
  })

LOAD(lb, uint8_t, A = (uint64_t)(int64_t)(int8_t)value)
LOAD(lh, uint16_t, A = (uint64_t)(int64_t)(int16_t)value)
LOAD(lw, uint32_t, A = (uint64_t)(int64_t)(int32_t)value)
LOAD(ld, uint64_t, A = value)
LOAD(lbu, uint8_t, A = value)
LOAD(lhu, uint16_t, A = value)
LOAD(lwu, uint32_t, A = value)

// The registers for floating point may be switched off, so that the kernel saves only those that are used.
static __attribute__((noinline)) void use_float(OP_PARAMETERS) {
  if (cpu->fs == 0) TRAP(CAUSE_ILLEGAL, 0);
  cpu->fs = 3;
  DISPATCH();
}

#define NEEDS_FLOAT() \
  if (unlikely(cpu->fs != 3)) RUN(use_float)

#define STORE(name, type, check, source)                                             \
  static __attribute__((noinline)) void name##_slowly(OP_PARAMETERS) {               \
    const uint32_t cause = cpu_store(cpu, B + (uint64_t)IMM, sizeof(type), (type)(source)); \
    if (cause != 0) TRAP(cause, cpu->trap_value);                                    \
    if (cpu->wants_attention) budget = 0;                                            \
    ip += (ip->code & 1) + 1;                                                        \
    DISPATCH();                                                                      \
  }                                                                                  \
  OP(name, {                                                                         \
    check;                                                                           \
    const uint64_t address = B + (uint64_t)IMM;                                      \
    const TlbEntry *const entry = &tlb->write[PLACE(address)];                       \
    if (!IS_KNOWN(entry, address, sizeof(type))) RUN(name##_slowly);                 \
    const type value = (type)(source);                                               \
    memcpy(HOST(entry, address), &value, sizeof(type));                              \
  })

STORE(sb, uint8_t, , A)
STORE(sh, uint16_t, , A)
STORE(sw, uint32_t, , A)
STORE(sd, uint64_t, , A)
STORE(fsw, uint32_t, NEEDS_FLOAT(), cpu->f[ip->a])
STORE(fsd, uint64_t, NEEDS_FLOAT(), cpu->f[ip->a])

#define LOAD_FLOAT(name, type, result)                                   \
  static __attribute__((noinline)) void name##_slowly(OP_PARAMETERS) {   \
    uint64_t loaded = 0;                                                 \
    const uint32_t cause = cpu_load(cpu, B + (uint64_t)IMM, sizeof(type), &loaded); \
    if (cause != 0) TRAP(cause, cpu->trap_value);                        \
    const type value = (type)loaded;                                     \
    cpu->f[ip->a] = result;                                              \
    ip += (ip->code & 1) + 1;                                            \
    DISPATCH();                                                          \
  }                                                                      \
  OP(name, {                                                             \
    NEEDS_FLOAT();                                                       \
    const uint64_t address = B + (uint64_t)IMM;                          \
    const TlbEntry *const entry = &tlb->read[PLACE(address)];            \
    if (!IS_KNOWN(entry, address, sizeof(type))) RUN(name##_slowly);     \
    type value;                                                          \
    memcpy(&value, HOST(entry, address), sizeof(type));                  \
    cpu->f[ip->a] = result;                                              \
  })

LOAD_FLOAT(flw, uint32_t, value | 0xffffffff00000000ull)
LOAD_FLOAT(fld, uint64_t, value)

// --- Atomic accesses. There is one processor, so plain ones are enough. ---

#define ATOMIC_IS_WIDE ((ip->c >> 8 & 1) != 0)

static __attribute__((noinline)) void load_reserved(OP_PARAMETERS) {
  const uint64_t address = B;
  uint8_t *host;
  const uint32_t cause = cpu_atomic(cpu, address, ATOMIC_IS_WIDE ? 8 : 4, false, &host);
  if (cause != 0) TRAP(cause, cpu->trap_value);
  if (ATOMIC_IS_WIDE) {
    A = *(const uint64_t *)(const void *)host;
  } else {
    A = (uint64_t)(int64_t)*(const int32_t *)(const void *)host;
  }
  cpu->reservation = address;
  cpu->is_reserved = true;
  NEXT(4);
}

static __attribute__((noinline)) void store_conditional(OP_PARAMETERS) {
  const uint64_t address = B;
  uint8_t *host;
  const uint32_t cause = cpu_atomic(cpu, address, ATOMIC_IS_WIDE ? 8 : 4, true, &host);
  if (cause != 0) TRAP(cause, cpu->trap_value);
  const bool is_stored = cpu->is_reserved && cpu->reservation == address;
  cpu->is_reserved = false;
  if (is_stored) {
    if (ATOMIC_IS_WIDE) {
      *(uint64_t *)(void *)host = C2;
    } else {
      *(uint32_t *)(void *)host = (uint32_t)C2;
    }
  }
  A = !is_stored;
  NEXT(4);
}

#define COMBINE(type, sign, old, new)                              \
  switch (ip->c >> 16) {                                           \
    case 0x01: result = (new); break;                              \
    case 0x00: result = (old) + (new); break;                      \
    case 0x04: result = (old) ^ (new); break;                      \
    case 0x0c: result = (old) & (new); break;                      \
    case 0x08: result = (old) | (new); break;                      \
    case 0x10: result = (sign)(old) < (sign)(new) ? (old) : (new); break; \
    case 0x14: result = (sign)(old) > (sign)(new) ? (old) : (new); break; \
    case 0x18: result = (old) < (new) ? (old) : (new); break;      \
    default: result = (old) > (new) ? (old) : (new); break;        \
  }

static __attribute__((noinline)) void change(OP_PARAMETERS) {
  uint8_t *host;
  const uint32_t cause = cpu_atomic(cpu, B, ATOMIC_IS_WIDE ? 8 : 4, true, &host);
  if (cause != 0) TRAP(cause, cpu->trap_value);
  if (ATOMIC_IS_WIDE) {
    uint64_t *const place = (uint64_t *)(void *)host;
    const uint64_t old = *place, new = C2;
    uint64_t result;
    COMBINE(uint64_t, int64_t, old, new)
    *place = result;
    A = old;
  } else {
    uint32_t *const place = (uint32_t *)(void *)host;
    const uint32_t old = *place, new = (uint32_t)C2;
    uint32_t result;
    COMBINE(uint32_t, int32_t, old, new)
    *place = result;
    A = (uint64_t)(int64_t)(int32_t)old;
  }
  NEXT(4);
}

OP(lr, RUN(load_reserved))
OP(sc, RUN(store_conditional))
OP(amo, RUN(change))
