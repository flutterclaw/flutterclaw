// Puts the kernel, its first files and the description of the machine into memory.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#ifdef __APPLE__
#else
#include <sys/random.h>
#endif

#include "machine.h"

// The kernel wants to lie at a multiple of 2 MiB, after the place where firmware usually is.
#define KERNEL_OFFSET 0x200000ull
#define TREE_SIZE 0x2000u

static const char arguments[] =
    "loglevel=4 earlycon=sbi keep_bootcon panic=-1 rdinit=/init page_reporting.page_reporting_order=4";

// Unpacks a file into `to`. Files that are not packed are taken as they are.
static int64_t unpack(const char *path, uint8_t *to, uint64_t room) {
  gzFile file = gzopen(path, "rb");
  if (file == NULL) return -1;
  gzbuffer(file, 256 * 1024);
  uint64_t size = 0;
  for (;;) {
    const uint64_t left = room - size;
    const int got = gzread(file, to + size, left > 1u << 20 ? 1u << 20 : (unsigned)left);
    if (got < 0) {
      gzclose(file);
      return -1;
    }
    size += (uint64_t)got;
    if (got == 0) break;
  }
  gzclose(file);
  return size == room ? -1 : (int64_t)size;
}

// --- The description, a "flattened device tree" ---

typedef struct {
  uint8_t *base;
  uint32_t used;
  char names[512];
  uint32_t names_used;
} Tree;

static uint32_t big(uint32_t value) { return __builtin_bswap32(value); }

static void put(Tree *tree, uint32_t value) {
  value = big(value);
  memcpy(tree->base + tree->used, &value, 4);
  tree->used += 4;
}

static void put_bytes(Tree *tree, const void *bytes, uint32_t size) {
  memcpy(tree->base + tree->used, bytes, size);
  tree->used += size;
  while (tree->used % 4 != 0) tree->base[tree->used++] = 0;
}

static void open_node(Tree *tree, const char *name) {
  put(tree, 1);
  put_bytes(tree, name, (uint32_t)strlen(name) + 1);
}

static void close_node(Tree *tree) { put(tree, 2); }

static void property(Tree *tree, const char *name, const void *value, uint32_t size) {
  uint32_t place = 0;
  while (place < tree->names_used && strcmp(tree->names + place, name) != 0) {
    place += (uint32_t)strlen(tree->names + place) + 1;
  }
  if (place == tree->names_used) {
    memcpy(tree->names + place, name, strlen(name) + 1);
    tree->names_used += (uint32_t)strlen(name) + 1;
  }
  put(tree, 3);
  put(tree, size);
  put(tree, place);
  put_bytes(tree, value, size);
}

static void text(Tree *tree, const char *name, const char *value) {
  property(tree, name, value, (uint32_t)strlen(value) + 1);
}

static void numbers(Tree *tree, const char *name, const uint32_t *values, int count) {
  uint32_t swapped[16];
  for (int i = 0; i < count; i++) swapped[i] = big(values[i]);
  property(tree, name, swapped, (uint32_t)count * 4);
}

#define NUMBERS(tree, name, ...)                                                  \
  do {                                                                            \
    const uint32_t list[] = {__VA_ARGS__};                                        \
    numbers(tree, name, list, (int)(sizeof(list) / sizeof(list[0])));             \
  } while (0)

static void put_range(Tree *tree, const char *name, uint64_t start, uint64_t size) {
  NUMBERS(tree, name, (uint32_t)(start >> 32), (uint32_t)start, (uint32_t)(size >> 32), (uint32_t)size);
}

static void describe_cpu(Tree *tree) {
  open_node(tree, "cpus");
  NUMBERS(tree, "#address-cells", 1);
  NUMBERS(tree, "#size-cells", 0);
  NUMBERS(tree, "timebase-frequency", 1000000000);
  open_node(tree, "cpu@0");
  text(tree, "device_type", "cpu");
  NUMBERS(tree, "reg", 0);
  text(tree, "status", "okay");
  text(tree, "compatible", "riscv");
  text(tree, "riscv,isa-base", "rv64i");
  static const char extensions[] =
      "i\0m\0a\0f\0d\0c\0zicntr\0zicsr\0zifencei\0zicboz\0zba\0zbb\0zbs\0sstc\0svadu";
  property(tree, "riscv,isa-extensions", extensions, sizeof(extensions));
  NUMBERS(tree, "riscv,cboz-block-size", CBO_BLOCK);
  text(tree, "mmu-type", "riscv,sv39");
  open_node(tree, "interrupt-controller");
  NUMBERS(tree, "#interrupt-cells", 1);
  property(tree, "interrupt-controller", "", 0);
  text(tree, "compatible", "riscv,cpu-intc");
  NUMBERS(tree, "phandle", 1);
  close_node(tree);
  close_node(tree);
  close_node(tree);
}

static void describe_devices(Tree *tree) {
  open_node(tree, "soc");
  NUMBERS(tree, "#address-cells", 2);
  NUMBERS(tree, "#size-cells", 2);
  text(tree, "compatible", "simple-bus");
  property(tree, "ranges", "", 0);
  open_node(tree, "interrupt-controller@c000000");
  static const char plic[] = "sifive,plic-1.0.0\0riscv,plic0";
  property(tree, "compatible", plic, sizeof(plic));
  put_range(tree, "reg", PLIC_BASE, PLIC_SIZE);
  NUMBERS(tree, "#address-cells", 0);
  NUMBERS(tree, "#interrupt-cells", 1);
  property(tree, "interrupt-controller", "", 0);
  NUMBERS(tree, "interrupts-extended", 1, 9);
  NUMBERS(tree, "riscv,ndev", 31);
  NUMBERS(tree, "phandle", 2);
  close_node(tree);
  for (uint32_t i = 0; i < DEVICE_COUNT; i++) {
    const uint64_t address = VIRTIO_BASE + i * VIRTIO_STEP;
    char name[40];
    snprintf(name, sizeof(name), "virtio@%x", (unsigned)address);
    open_node(tree, name);
    text(tree, "compatible", "virtio,mmio");
    put_range(tree, "reg", address, VIRTIO_STEP);
    NUMBERS(tree, "interrupts-extended", 2, i + 1);
    close_node(tree);
  }
  close_node(tree);
}

static void describe(Machine *machine, uint64_t tree_offset, uint64_t initrd, uint64_t initrd_size) {
  Tree tree = {.base = machine->ram + tree_offset, .used = 56};
  open_node(&tree, "");
  NUMBERS(&tree, "#address-cells", 2);
  NUMBERS(&tree, "#size-cells", 2);
  text(&tree, "compatible", "flutterclaw,machine");
  text(&tree, "model", "FlutterClaw");
  open_node(&tree, "chosen");
  text(&tree, "bootargs", arguments);
  NUMBERS(&tree, "linux,initrd-start", (uint32_t)(initrd >> 32), (uint32_t)initrd);
  NUMBERS(&tree, "linux,initrd-end", (uint32_t)((initrd + initrd_size) >> 32), (uint32_t)(initrd + initrd_size));
  uint8_t seed[64];
#ifdef __APPLE__
  arc4random_buf(seed, sizeof(seed));
#else
  if (getentropy(seed, sizeof(seed)) != 0) memset(seed, 0, sizeof(seed));
#endif
  property(&tree, "rng-seed", seed, sizeof(seed));
  close_node(&tree);
  open_node(&tree, "memory@80000000");
  text(&tree, "device_type", "memory");
  put_range(&tree, "reg", RAM_BASE, machine->ram_size);
  close_node(&tree);
  describe_cpu(&tree);
  describe_devices(&tree);
  close_node(&tree);
  put(&tree, 9);
  const uint32_t names = tree.used;
  memcpy(tree.base + names, tree.names, tree.names_used);
  const uint32_t header[14] = {
      big(0xd00dfeed), big(names + tree.names_used), big(56), big(names), big(40), big(17), big(16), 0,
      big(tree.names_used), big(names - 56),
  };
  memcpy(tree.base, header, 40);
  // No memory is reserved: an empty list.
  memset(tree.base + 40, 0, 16);
}

fcvm_result boot_load(Machine *machine, const MachineFiles *files) {
  uint8_t *const kernel = machine->ram + KERNEL_OFFSET;
  // The upper half is for the first files and the description, so that the kernel has room to grow.
  const uint64_t middle = machine->ram_size / 2 & ~0xfffffull;
  const int64_t kernel_size = unpack(files->kernel, kernel, middle - KERNEL_OFFSET);
  if (kernel_size < 64 || memcmp(kernel + 0x38, "RSC\x05", 4) != 0) {
    machine_fail(machine, "The kernel cannot be read: %s", files->kernel);
    return FCVM_NOT_FOUND;
  }
  const int64_t initrd_size = unpack(files->initrd, machine->ram + middle, machine->ram_size - middle - TREE_SIZE);
  if (initrd_size <= 0) {
    machine_fail(machine, "The first files cannot be read: %s", files->initrd);
    return FCVM_NOT_FOUND;
  }
  const uint64_t tree = machine->ram_size - TREE_SIZE;
  describe(machine, tree, RAM_BASE + middle, (uint64_t)initrd_size);
  machine->cpu->pc = RAM_BASE + KERNEL_OFFSET;
  machine->cpu->x[10] = 0;  // The number of this processor.
  machine->cpu->x[11] = RAM_BASE + tree;
  return FCVM_OK;
}
