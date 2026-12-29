// Gives memory back to the phone. The guest tells which of its pages are free, and says nothing before it uses them again.
#include <sys/mman.h>
#include <unistd.h>

#include "machine.h"

#define VIRTIO_BALLOON_F_REPORTING (1ull << 5)
enum { QUEUE_INFLATE, QUEUE_DEFLATE, QUEUE_REPORTING, QUEUE_COUNT };

static void release(Machine *machine, uint8_t *from, size_t size) {
  // Pages of the phone may be larger than those of the guest.
  const uintptr_t page = (uintptr_t)sysconf(_SC_PAGESIZE);
  const uintptr_t first = ((uintptr_t)from + page - 1) & ~(page - 1);
  const uintptr_t end = ((uintptr_t)from + size) & ~(page - 1);
  if (first >= end) return;
  // New empty pages in the same place; the old ones are gone at once on both systems, which no advice promises.
  if (mmap((void *)first, end - first, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE | MAP_FIXED, -1,
           0) == MAP_FAILED) {
    machine_fail(machine, "Memory cannot be given back");
  }
}

static void notify(VirtioDevice *device, unsigned queue) {
  Chain chain;
  bool is_answered = false;
  while (virtio_take(device, queue, &chain)) {
    if (queue == QUEUE_REPORTING) {
      for (int i = 0; i < chain.write_count; i++) {
        release(device->machine, chain.write[i].iov_base, chain.write[i].iov_len);
      }
    }
    virtio_give(device, queue, &chain, 0);
    is_answered = true;
  }
  if (is_answered) virtio_interrupt(device, queue);
}

void balloon_init(Machine *machine) {
  // The size that the phone would like the balloon to have: always nothing.
  static const uint32_t config[4] = {0};
  VirtioDevice *const device = &machine->devices[DEVICE_BALLOON];
  device->kind = 5;
  device->queue_count = QUEUE_COUNT;
  device->queue_size = 32;
  device->features = VIRTIO_BALLOON_F_REPORTING;
  device->config = config;
  device->config_size = sizeof(config);
  device->notify = notify;
}
