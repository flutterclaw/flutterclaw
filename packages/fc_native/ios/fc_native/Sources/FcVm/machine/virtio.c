#include "virtio.h"

#include <string.h>

#include "machine.h"

enum {
  REG_MAGIC = 0x000,
  REG_VERSION = 0x004,
  REG_DEVICE = 0x008,
  REG_VENDOR = 0x00c,
  REG_FEATURES = 0x010,
  REG_FEATURES_PAGE = 0x014,
  REG_DRIVER_FEATURES = 0x020,
  REG_DRIVER_PAGE = 0x024,
  REG_QUEUE_PAGE = 0x030,
  REG_QUEUE_MAX = 0x034,
  REG_QUEUE_SIZE = 0x038,
  REG_QUEUE_READY = 0x044,
  REG_NOTIFY = 0x050,
  REG_INTERRUPT = 0x060,
  REG_INTERRUPT_DONE = 0x064,
  REG_STATUS = 0x070,
  REG_DESCRIPTORS = 0x080,
  REG_AVAILABLE = 0x090,
  REG_USED = 0x0a0,
  REG_CONFIG = 0x100,
};

enum { DESCRIPTOR_NEXT = 1, DESCRIPTOR_WRITE = 2, DESCRIPTOR_INDIRECT = 4 };

typedef struct {
  uint64_t address;
  uint32_t size;
  uint16_t flags, next;
} Descriptor;

static void reset(VirtioDevice *device) {
  device->status = 0;
  device->interrupt_status = 0;
  device->driver_features = 0;
  device->is_broken = false;
  memset(device->queues, 0, sizeof(device->queues));
  machine_interrupt(device->machine, device->interrupt, false);
  if (device->reset != NULL) device->reset(device);
}

uint32_t virtio_read(VirtioDevice *device, uint32_t offset, unsigned size) {
  if (offset >= REG_CONFIG) {
    uint32_t value = 0;
    offset -= REG_CONFIG;
    if (offset < device->config_size && size <= device->config_size - offset && size <= 4) {
      memcpy(&value, (const uint8_t *)device->config + offset, size);
    }
    return value;
  }
  if (size != 4) return 0;
  const VirtQueue *const queue = &device->queues[device->queue_page % VIRTIO_QUEUES];
  switch (offset) {
    case REG_MAGIC: return 0x74726976;
    case REG_VERSION: return 2;
    case REG_DEVICE: return device->kind;
    case REG_VENDOR: return 0x46434c57;
    case REG_FEATURES: {
      const uint64_t features = device->features | VIRTIO_F_VERSION_1 | VIRTIO_F_INDIRECT;
      return device->features_page > 1 ? 0 : (uint32_t)(features >> (32 * device->features_page));
    }
    case REG_QUEUE_MAX: return device->queue_page < device->queue_count ? device->queue_size : 0;
    case REG_QUEUE_READY: return device->queue_page < device->queue_count && queue->is_ready;
    case REG_INTERRUPT: return device->interrupt_status;
    case REG_STATUS: return device->status;
    default: return 0;
  }
}

static void set_half(uint64_t *value, bool is_high, uint32_t half) {
  const int shift = is_high ? 32 : 0;
  *value = (*value & ~(0xffffffffull << shift)) | (uint64_t)half << shift;
}

void virtio_write(VirtioDevice *device, uint32_t offset, uint32_t value) {
  VirtQueue *const queue = &device->queues[device->queue_page % VIRTIO_QUEUES];
  const bool has_queue = device->queue_page < device->queue_count;
  switch (offset) {
    case REG_FEATURES_PAGE: device->features_page = value; break;
    case REG_DRIVER_PAGE: device->driver_page = value; break;
    case REG_DRIVER_FEATURES:
      if (device->driver_page < 2) set_half(&device->driver_features, device->driver_page == 1, value);
      break;
    case REG_QUEUE_PAGE: device->queue_page = value; break;
    case REG_QUEUE_SIZE:
      if (has_queue && value != 0 && value <= device->queue_size && (value & (value - 1)) == 0) queue->size = value;
      break;
    case REG_QUEUE_READY:
      if (has_queue) {
        queue->is_ready = value == 1 && queue->size != 0;
        queue->next = 0;
      }
      break;
    case REG_NOTIFY:
      if (value < device->queue_count && device->queues[value].is_ready && !device->is_broken) {
        device->notify(device, value);
      }
      break;
    case REG_INTERRUPT_DONE:
      device->interrupt_status &= ~value;
      if (device->interrupt_status == 0) machine_interrupt(device->machine, device->interrupt, false);
      break;
    case REG_STATUS:
      if (value == 0) {
        reset(device);
      } else {
        device->status = value;
      }
      break;
    case REG_DESCRIPTORS:
    case REG_DESCRIPTORS + 4:
      if (has_queue) set_half(&queue->descriptors, offset != REG_DESCRIPTORS, value);
      break;
    case REG_AVAILABLE:
    case REG_AVAILABLE + 4:
      if (has_queue) set_half(&queue->available, offset != REG_AVAILABLE, value);
      break;
    case REG_USED:
    case REG_USED + 4:
      if (has_queue) set_half(&queue->used, offset != REG_USED, value);
      break;
    default: break;
  }
}

static uint16_t load16(const uint8_t *from) {
  uint16_t value;
  memcpy(&value, from, 2);
  return value;
}

static bool add_piece(VirtioDevice *device, Chain *chain, const Descriptor *descriptor) {
  if (descriptor->size == 0) return true;
  uint8_t *const base = machine_ram(device->machine, descriptor->address, descriptor->size);
  if (base == NULL) return false;
  const bool is_write = (descriptor->flags & DESCRIPTOR_WRITE) != 0;
  int *const count = is_write ? &chain->write_count : &chain->read_count;
  uint32_t *const total = is_write ? &chain->write_size : &chain->read_size;
  if (*count == CHAIN_PIECES || descriptor->size > UINT32_MAX / 4 || *total > UINT32_MAX / 2) return false;
  (is_write ? chain->write : chain->read)[(*count)++] =
      (struct iovec){.iov_base = base, .iov_len = descriptor->size};
  *total += descriptor->size;
  // The answer may replace instructions that were decoded.
  if (is_write) machine_ram_written(device->machine, base, descriptor->size);
  return true;
}

static bool collect(VirtioDevice *device, const uint8_t *table, uint32_t size, uint32_t place, bool is_indirect,
                    Chain *chain) {
  // As many steps as there are places: a chain that is longer runs in a circle.
  for (uint32_t step = 0; step < size; step++) {
    if (place >= size) return false;
    Descriptor descriptor;
    memcpy(&descriptor, table + (size_t)place * sizeof(descriptor), sizeof(descriptor));
    if ((descriptor.flags & DESCRIPTOR_INDIRECT) != 0) {
      const uint32_t count = descriptor.size / sizeof(Descriptor);
      if (is_indirect || count == 0 || count > 1024) return false;
      const uint8_t *const inner = machine_ram(device->machine, descriptor.address, count * sizeof(Descriptor));
      return inner != NULL && collect(device, inner, count, 0, true, chain);
    }
    if (!add_piece(device, chain, &descriptor)) return false;
    if ((descriptor.flags & DESCRIPTOR_NEXT) == 0) return true;
    place = descriptor.next;
  }
  return false;
}

bool virtio_take(VirtioDevice *device, unsigned number, Chain *chain) {
  VirtQueue *const queue = &device->queues[number];
  if (!queue->is_ready || device->is_broken) return false;
  const uint8_t *const available = machine_ram(device->machine, queue->available, 4 + 2 * queue->size);
  const uint8_t *const table =
      machine_ram(device->machine, queue->descriptors, queue->size * sizeof(Descriptor));
  if (available == NULL || table == NULL) {
    device->is_broken = true;
    return false;
  }
  if (load16(available + 2) == queue->next) return false;
  chain->head = load16(available + 4 + 2 * (queue->next % queue->size));
  chain->read_count = chain->write_count = 0;
  chain->read_size = chain->write_size = 0;
  if (!collect(device, table, queue->size, chain->head, false, chain)) {
    device->is_broken = true;
    return false;
  }
  queue->next++;
  return true;
}

void virtio_untake(VirtioDevice *device, unsigned queue) { device->queues[queue].next--; }

void virtio_give(VirtioDevice *device, unsigned number, const Chain *chain, uint32_t written) {
  const VirtQueue *const queue = &device->queues[number];
  uint8_t *const used = machine_ram(device->machine, queue->used, 4 + 8 * queue->size);
  if (used == NULL) {
    device->is_broken = true;
    return;
  }
  const uint16_t place = load16(used + 2);
  const uint32_t entry[2] = {chain->head, written};
  memcpy(used + 4 + 8 * (place % queue->size), entry, sizeof(entry));
  const uint16_t next = (uint16_t)(place + 1);
  memcpy(used + 2, &next, 2);
}

void virtio_interrupt(VirtioDevice *device, unsigned number) {
  const uint8_t *const available = machine_ram(device->machine, device->queues[number].available, 2);
  // The driver looks by itself.
  if (available == NULL || (load16(available) & 1) != 0) return;
  device->interrupt_status |= 1;
  machine_interrupt(device->machine, device->interrupt, true);
}

size_t pieces_read(const struct iovec *pieces, int count, size_t skip, void *to, size_t size) {
  size_t done = 0;
  for (int i = 0; i < count && done < size; i++) {
    if (skip >= pieces[i].iov_len) {
      skip -= pieces[i].iov_len;
      continue;
    }
    size_t part = pieces[i].iov_len - skip;
    if (part > size - done) part = size - done;
    memcpy((uint8_t *)to + done, (const uint8_t *)pieces[i].iov_base + skip, part);
    done += part;
    skip = 0;
  }
  return done;
}

size_t pieces_write(const struct iovec *pieces, int count, size_t skip, const void *from, size_t size) {
  size_t done = 0;
  for (int i = 0; i < count && done < size; i++) {
    if (skip >= pieces[i].iov_len) {
      skip -= pieces[i].iov_len;
      continue;
    }
    size_t part = pieces[i].iov_len - skip;
    if (part > size - done) part = size - done;
    memcpy((uint8_t *)pieces[i].iov_base + skip, (const uint8_t *)from + done, part);
    done += part;
    skip = 0;
  }
  return done;
}

int pieces_part(const struct iovec *pieces, int count, size_t skip, size_t size, struct iovec *part) {
  int parts = 0;
  for (int i = 0; i < count && size > 0; i++) {
    if (skip >= pieces[i].iov_len) {
      skip -= pieces[i].iov_len;
      continue;
    }
    size_t length = pieces[i].iov_len - skip;
    if (length > size) length = size;
    part[parts++] = (struct iovec){.iov_base = (uint8_t *)pieces[i].iov_base + skip, .iov_len = length};
    size -= length;
    skip = 0;
  }
  return parts;
}
