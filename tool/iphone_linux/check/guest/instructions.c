// Runs millions of instructions of RISC-V with random operands and prints a sum of what came out for each block of
// them. The same program ran in QEMU, whose sums are in instructions.expected.
//
// Usage: instructions <blocks> [block]. With a block it prints each instruction of it, to find what differs.
//
// It has no libc, so that any clang can compile it:
//   clang --target=riscv64-linux-gnu -march=rv64gc -O2 -static -nostdlib -ffreestanding -fuse-ld=lld instructions.c
#include <stddef.h>
#include <stdint.h>

#define PER_BLOCK 5000
#define DATA_SIZE 1024

typedef struct {
  uint64_t x[32];  // x31 points to this and is not tested. x30 says whether a branch was taken.
  uint64_t f[32];
  uint64_t fcsr;
  uint64_t kept[16];
  uint64_t is_illegal;
} State;

static State state;
static uint8_t signal_stack[16384] __attribute__((aligned(16)));
static uint8_t data[DATA_SIZE] __attribute__((aligned(64)));

// Loads everything, runs what lies at `slot`, and stores everything.
void run_slot(State *state);
extern uint32_t slot[3];
extern char slot_end[];

#define EACH(X)                                                                                              \
  X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15) X(16) X(17) X(18) X(19) \
  X(20) X(21) X(22) X(23) X(24) X(25) X(26) X(27) X(28) X(29) X(30) X(31)
#define EACH_X(X)                                                                                         \
  X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15) X(16) X(17) X(18) X(19) \
  X(20) X(21) X(22) X(23) X(24) X(25) X(26) X(27) X(28) X(29) X(30)
#define TEXT_(x) #x
#define LOAD_X(n) "ld x" TEXT_(n) ", " TEXT_(n) "*8(x31)\n"
#define STORE_X(n) "sd x" TEXT_(n) ", " TEXT_(n) "*8(x31)\n"
#define LOAD_F(n) "fld f" TEXT_(n) ", 256+" TEXT_(n) "*8(x31)\n"
#define STORE_F(n) "fsd f" TEXT_(n) ", 256+" TEXT_(n) "*8(x31)\n"
#define KEEP(X) X(ra, 0) X(sp, 1) X(gp, 2) X(tp, 3) X(s0, 4) X(s1, 5) X(s2, 6) X(s3, 7) X(s4, 8) X(s5, 9) X(s6, 10) \
  X(s7, 11) X(s8, 12) X(s9, 13) X(s10, 14) X(s11, 15)
#define STORE_KEPT(name, n) "sd " #name ", 520+" TEXT_(n) "*8(x31)\n"
#define LOAD_KEPT(name, n) "ld " #name ", 520+" TEXT_(n) "*8(x31)\n"

__asm__(
    ".section .text.slot,\"ax\"\n.globl run_slot\n.globl slot\n.globl slot_end\n.balign 4\n"
    ".option push\n.option norvc\n.option norelax\n"
    "run_slot:\n mv x31, a0\n" KEEP(STORE_KEPT) EACH(LOAD_F)
    "ld x1, 512(x31)\n fscsr x1\n" EACH_X(LOAD_X)
    "slot: nop\n nop\n nop\n"
    "slot_end:\n" EACH_X(STORE_X) "frcsr x1\n sd x1, 512(x31)\n" EACH(STORE_F) KEEP(LOAD_KEPT)
    "ret\n.option pop\n"
    ".globl _start\n_start:\n mv a0, sp\n andi sp, sp, -16\n tail begin\n");

// --- The system ---

static long call(long number, long a, long b, long c, long d) {
  register long a0 __asm__("a0") = a;
  register long a1 __asm__("a1") = b;
  register long a2 __asm__("a2") = c;
  register long a3 __asm__("a3") = d;
  register long a7 __asm__("a7") = number;
  __asm__ volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a3), "r"(a7) : "memory");
  return a0;
}

static void print(const char *text) {
  size_t size = 0;
  while (text[size] != 0) size++;
  call(64, 1, (long)text, (long)size, 0);
}

static void print_number(uint64_t value, const char *after) {
  char text[17];
  for (int i = 0; i < 16; i++) text[i] = "0123456789abcdef"[value >> (60 - 4 * i) & 15];
  text[16] = 0;
  print(text);
  print(after);
}

// An instruction that does not exist, or an address that makes no sense: goes on behind it.
static void on_signal(int number, void *info, void *context) {
  (void)info;
  // The registers lie behind the flags, the link, the stack and the mask of signals: struct ucontext of Linux.
  uint64_t *const registers = (uint64_t *)((uint8_t *)context + 176);
  state.is_illegal = (uint64_t)number;
  registers[0] = (uint64_t)(uintptr_t)slot_end;
}

// --- What to run ---

static uint64_t seed;

static uint64_t draw(void) {
  seed ^= seed << 13;
  seed ^= seed >> 7;
  seed ^= seed << 17;
  return seed * 0x9e3779b97f4a7c15ull;
}

static uint32_t pick(uint32_t count) { return (uint32_t)(draw() >> 33) % count; }

static uint64_t draw_whole(void) {
  static const uint64_t special[] = {0, 1, 2, ~0ull, 0x7fffffffffffffffull, 0x8000000000000000ull, 0x7fffffff, 0x80000000,
                                     0xffffffff, 0xffffffff80000000ull, 0xff, 0x80, 0xffff, 0x8000, 63, 64, 31, 32};
  switch (pick(5)) {
    case 0: return special[pick(sizeof(special) / 8)];
    case 1: return draw() >> pick(64);
    case 2: return (uint64_t)((int64_t)draw() >> pick(64));
    case 3: return special[pick(sizeof(special) / 8)] + pick(5) - 2;
    default: return draw();
  }
}

static uint64_t draw_double(void) {
  static const uint64_t special[] = {
      0, 1, 0x000fffffffffffffull, 0x0010000000000000ull, 0x3ff0000000000000ull, 0x3ff0000000000001ull,
      0x7fefffffffffffffull, 0x7ff0000000000000ull, 0x7ff8000000000000ull, 0x7ff0000000000001ull, 0x7ff8000000000123ull,
      0x43e0000000000000ull, 0x43f0000000000000ull, 0x41e0000000000000ull, 0x41f0000000000000ull, 0x3fe0000000000000ull,
      0x4330000000000000ull, 0x4340000000000000ull, 0x47efffffe0000000ull, 0x36a0000000000000ull, 0x3810000000000000ull,
      0x3ff8000000000000ull, 0x4004000000000000ull, 0x41dfffffffc00000ull};
  const uint64_t sign = (uint64_t)pick(2) << 63;
  switch (pick(6)) {
    case 0:
    case 1: return special[pick(sizeof(special) / 8)] | sign;
    case 2: return sign | (uint64_t)(1023 - 40 + pick(100)) << 52 | draw() >> 12;
    case 3: return sign | (uint64_t)(1023 - 3 + pick(6)) << 52 | (draw() >> 12 & ~0ull << pick(52));
    case 4: return special[pick(sizeof(special) / 8)] + pick(3) - 1;
    default: return draw();
  }
}

static uint64_t draw_single(void) {
  static const uint32_t special[] = {0, 1, 0x007fffff, 0x00800000, 0x3f800000, 0x3f800001, 0x7f7fffff, 0x7f800000,
                                     0x7fc00000, 0x7f800001, 0x7fc00123, 0x5f000000, 0x5f800000, 0x4f000000, 0x4f800000,
                                     0x3f000000, 0x4b000000, 0x4b800000, 0x3fc00000, 0x40200000, 0x4effffff};
  const uint32_t sign = pick(2) << 31;
  uint32_t value;
  switch (pick(6)) {
    case 0:
    case 1: value = special[pick(sizeof(special) / 4)] | sign; break;
    case 2: value = sign | (127 - 20 + pick(50)) << 23 | (uint32_t)(draw() >> 41); break;
    case 3: value = sign | (127 - 3 + pick(6)) << 23 | ((uint32_t)(draw() >> 41) & ~0u << pick(23)); break;
    case 4: value = special[pick(sizeof(special) / 4)] + pick(3) - 1; break;
    default: value = (uint32_t)(draw() >> 32);
  }
  // Now and then not as a single number has to be kept, which makes it a NaN.
  return pick(20) == 0 ? draw() << 32 | value : 0xffffffff00000000ull | value;
}

// Registers that the instruction may name: not x31, and x30 only for branches.
static uint32_t x(void) { return pick(30); }
static uint32_t f(void) { return pick(32); }
static uint32_t rounding(void) { return pick(12) == 0 ? 5 + pick(2) : pick(2) == 0 ? 7 : pick(5); }

static uint32_t shape(uint32_t opcode, uint32_t rd, uint32_t three, uint32_t rs1, uint32_t rs2, uint32_t seven) {
  return opcode | rd << 7 | three << 12 | rs1 << 15 | rs2 << 20 | seven << 25;
}


static uint32_t whole(uint32_t opcode) {
  static const uint8_t sevens[] = {0, 0, 0x20, 1, 4, 5, 0x10, 0x14, 0x24, 0x30};
  return shape(opcode, x(), pick(8), x(), x(), sevens[pick(sizeof(sevens))]);
}

static uint32_t with_constant(uint32_t opcode) {
  static const uint8_t shifts[] = {0, 0x10, 0x0a, 0x12, 0x18, 0x1a};
  const uint32_t three = pick(8);
  uint32_t constant = pick(4096);
  if (three % 4 == 1) constant = (uint32_t)shifts[pick(sizeof(shifts))] << 6 | pick(64);
  // Counting bits, extending signs, and turning bytes around.
  if (three % 4 == 1 && pick(4) == 0) constant = 0x600 | pick(6);
  if (three == 5 && pick(6) == 0) constant = pick(2) == 0 ? 0x287 : 0x6b8;
  return shape(opcode, x(), three, x(), constant & 31, constant >> 5);
}

static uint32_t of_float(uint32_t format) {
  static const uint8_t sevens[] = {0x00, 0x04, 0x08, 0x0c, 0x2c, 0x10, 0x14, 0x20, 0x50, 0x60, 0x68, 0x70, 0x78};
  const uint32_t seven = sevens[pick(sizeof(sevens))];
  uint32_t three = rounding(), second = f(), first = f(), target = f();
  if (seven == 0x2c && pick(20) != 0) second = 0;
  if (seven == 0x10 || seven == 0x14 || seven == 0x50) three = pick(4);
  if (seven == 0x20) second = 1 - format;
  if (seven >= 0x60) second = pick(20) == 0 ? pick(32) : pick(4);
  if (seven >= 0x70) {
    second = 0;
    three = pick(2);
  }
  if (seven == 0x50 || seven == 0x60 || seven == 0x70) target = x();
  if (seven == 0x68 || seven == 0x78) first = x();
  if (seven == 0x78) three = 0;
  return shape(0x53, target, three, first, second, seven | format);
}

// A register that points into `data`, so that an offset below 512 stays in it.
static uint32_t aim(uint32_t name, uint32_t size) {
  state.x[name] = (uint64_t)(uintptr_t)data + pick(4) * 128 + (pick(3) == 0 ? pick(128) : pick(128 / size) * size);
  return name;
}

static uint32_t memory(void) {
  const uint32_t three = pick(8), base = aim(1 + pick(29), 1u << three % 4), offset = pick(200);
  switch (pick(4)) {
    case 0: return shape(0x03, x(), three, base, offset & 31, offset >> 5);
    case 1: return shape(0x23, offset & 31, pick(5), base, x(), offset >> 5);
    case 2: return shape(0x07, f(), 2 + pick(2), base, offset & 31, offset >> 5);
    default: return shape(0x27, offset & 31, 2 + pick(2), base, f(), offset >> 5);
  }
}

static uint32_t atomic(uint32_t *second) {
  static const uint8_t kinds[] = {0x01, 0x00, 0x04, 0x0c, 0x08, 0x10, 0x14, 0x18, 0x1c, 0x02};
  const uint32_t three = 2 + pick(2), base = 1 + pick(29), kind = kinds[pick(sizeof(kinds))];
  state.x[base] = (uint64_t)(uintptr_t)data + pick(64) * 8;
  if (kind != 2) return shape(0x2f, x(), three, base, x(), kind << 2 | pick(4));
  // Reserving and storing belong together. The base has to stay for the second one.
  uint32_t loaded = x();
  if (loaded == base) loaded = 0;
  *second = shape(0x2f, x(), three, base, x(), 3 << 2 | pick(4));
  return shape(0x2f, loaded, three, base, 0, 2 << 2 | pick(4));
}

static uint32_t short_one(void) {
  for (;;) {
    const uint32_t word = pick(65536);
    const uint32_t kind = (word & 3) << 3 | word >> 13, target = word >> 7 & 31, near = 8 + (word >> 7 & 7);
    if ((word & 3) == 3 || kind == 0x0d) continue;  // Four bytes long; a jump.
    if (target >= 30 && (word & 3) != 0) continue;
    if (kind >= 0x0e && kind <= 0x0f) {
      // A branch over the instruction of four bytes that follows.
      return (word & 0xe383) | 3 << 3;
    }
    if (kind == 0x14 && (word >> 2 & 31) == 0) continue;  // jr, jalr, ebreak
    if ((kind & 0x18) == 0 && kind != 0 && kind != 4) aim(near, kind % 4 == 2 ? 4 : 8);
    if ((kind & 0x18) == 0x10 && kind != 0x10 && kind != 0x14) aim(2, kind % 4 == 2 ? 4 : 8);
    return word;
  }
}

enum { KIND_WHOLE, KIND_WORD, KIND_CONSTANT, KIND_WORD_CONSTANT, KIND_UPPER, KIND_DOUBLE, KIND_SINGLE, KIND_FUSED,
       KIND_MEMORY, KIND_ATOMIC, KIND_SHORT, KIND_BRANCH, KIND_SENSELESS, KIND_COUNT };

static uint32_t instruction(uint32_t kind, uint32_t *second) {
  static const uint8_t opcodes[] = {0x33, 0x3b, 0x13, 0x1b, 0x53, 0x43, 0x47, 0x4b, 0x4f};
  switch (kind) {
    case KIND_WHOLE: return whole(0x33);
    case KIND_WORD: return whole(0x3b);
    case KIND_CONSTANT: return with_constant(0x13);
    case KIND_WORD_CONSTANT: return with_constant(0x1b);
    case KIND_UPPER:
      if (pick(3) != 0) return (uint32_t)(draw() >> 32) << 12 | x() << 7 | (pick(2) == 0 ? 0x37 : 0x17);
      return shape(0x73, x(), pick(2) * 4 + 1 + pick(3), x(), 1 + pick(3), 0);
    case KIND_DOUBLE: return of_float(1);
    case KIND_SINGLE: return of_float(0);
    case KIND_FUSED: return shape(opcodes[5 + pick(4)], f(), rounding(), f(), f(), f() << 2 | pick(2));
    case KIND_MEMORY: return memory();
    case KIND_ATOMIC: return atomic(second);
    case KIND_SHORT: return short_one();
    case KIND_BRANCH: return shape(0x63, 8, pick(8), x(), x(), 0);
    default:
      for (;;) {
        const uint32_t word = ((uint32_t)(draw() >> 32) & ~0x7fu) | opcodes[pick(sizeof(opcodes))];
        if ((word >> 7 & 31) < 30) return word;
      }
  }
}

static uint64_t add_up(uint64_t sum, uint64_t value) {
  sum = (sum ^ value) * 0xff51afd7ed558ccdull;
  return sum ^ sum >> 32;
}

static uint64_t run_one(uint32_t kind, uint32_t *shown) {
  for (int i = 1; i < 30; i++) state.x[i] = pick(6) == 0 && i > 1 ? state.x[i - 1] : draw_whole();
  // The kernel would believe that a signal is handled already.
  if (state.x[2] - (uint64_t)(uintptr_t)signal_stack <= sizeof(signal_stack)) state.x[2] = 0;
  for (int i = 0; i < 32; i++) {
    const uint32_t wanted = kind == KIND_SINGLE ? 0 : kind == KIND_DOUBLE ? 1 : pick(2);
    state.f[i] = pick(8) == 0 && i > 0 ? state.f[i - 1] : wanted == 0 ? draw_single() : draw_double();
  }
  state.x[30] = 0;
  state.fcsr = pick(5) << 5 | (pick(2) == 0 ? 1 : pick(32));
  if (pick(30) == 0) state.fcsr = pick(256);
  state.is_illegal = 0;
  if (kind == KIND_MEMORY || kind == KIND_ATOMIC || kind == KIND_SHORT) {
    for (int i = 0; i < DATA_SIZE / 8; i++) ((uint64_t *)(void *)data)[i] = draw_whole();
  }
  uint32_t second = kind == KIND_BRANCH || kind == KIND_SHORT ? 0x00100f13 : 0x13;  // li x30, 1, or nothing.
  const uint32_t word = instruction(kind, &second);
  *shown = word;
  if (kind == KIND_SHORT) {
    slot[0] = word | second << 16;
    slot[1] = second >> 16 | 0x00010000;
  } else {
    slot[0] = word;
    slot[1] = second;
  }
  __asm__ volatile("fence.i" ::: "memory");
  run_slot(&state);
  uint64_t sum = state.is_illegal << 32 | state.fcsr;
  for (int i = 1; i < 31; i++) sum = add_up(sum, state.x[i]);
  for (int i = 0; i < 32; i++) sum = add_up(sum, state.f[i]);
  for (int i = 0; i < DATA_SIZE / 8; i++) sum = add_up(sum, ((uint64_t *)(void *)data)[i]);
  return sum;
}

static uint64_t run_block(uint32_t block, int is_shown) {
  uint64_t sum = 0;
  seed = 0x123456789abcdefull + block * 0x1000193ull;
  for (int i = 0; i < DATA_SIZE; i++) data[i] = 0;
  for (int i = 0; i < PER_BLOCK; i++) {
    uint32_t word;
    const uint64_t one = run_one(block % KIND_COUNT, &word);
    sum = add_up(sum, one);
    if (!is_shown) continue;
    print_number(word, " ");
    print_number(one, state.is_illegal != 0 ? " illegal" : "");
    for (int j = 1; j < 31; j++) print_number(state.x[j], j == 1 ? " x " : " ");
    for (int j = 0; j < 32; j++) print_number(state.f[j], j == 0 ? " f " : " ");
    print_number(state.fcsr, "\n");
  }
  return sum;
}

static uint32_t read_number(const char *text) {
  uint32_t value = 0;
  while (*text >= '0' && *text <= '9') value = value * 10 + (uint32_t)(*text++ - '0');
  return value;
}

__attribute__((used, noreturn)) void begin(uint64_t *stack) {
  const struct {
    void (*handler)(int, void *, void *);
    unsigned long flags, mask;
  } action = {on_signal, 0x08000004, 0};  // SA_SIGINFO | SA_ONSTACK: sp is one of the random registers.
  const struct {
    void *start;
    int flags;
    size_t size;
  } signals = {signal_stack, 0, sizeof(signal_stack)};
  call(132, (long)&signals, 0, 0, 0);
  static const int numbers[] = {4, 5, 7, 11};
  for (int i = 0; i < 4; i++) call(134, numbers[i], (long)&action, 0, 8);
  const long page = (long)slot & ~4095;
  call(226, page, ((long)slot_end - page + 4095) & ~4095, 7, 0);
  const char *const *const arguments = (const char *const *)(stack + 1);
  if (stack[0] == 3) {
    print_number(run_block(read_number(arguments[2]), 1), "\n");
  } else {
    const uint32_t blocks = stack[0] == 2 ? read_number(arguments[1]) : KIND_COUNT;
    for (uint32_t i = 0; i < blocks; i++) print_number(run_block(i, 0), "\n");
  }
  call(93, 0, 0, 0, 0);
  __builtin_unreachable();
}
