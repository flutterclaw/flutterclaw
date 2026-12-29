// The transport between the devices of the machine and the kernel in it: virtio 1.x over memory.
//
// Everything a queue says comes from the guest and is not believed: each address is checked, each chain is limited, and a
// device that is told nonsense stops answering until it is reset.
#ifndef FCVM_VIRTIO_H
#define FCVM_VIRTIO_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/uio.h>

struct Machine;

#define VIRTIO_BASE 0x10001000ull
#define VIRTIO_STEP 0x1000ull
#define VIRTIO_QUEUES 6
#define CHAIN_PIECES 260

#define VIRTIO_F_INDIRECT (1ull << 28)
#define VIRTIO_F_VERSION_1 (1ull << 32)

typedef struct {
  bool is_ready;
  uint32_t size;
  uint16_t next;  // The next place of the available ring to look at.
  uint64_t descriptors, available, used;
} VirtQueue;

typedef struct VirtioDevice {
  struct Machine *machine;
  uint32_t kind;      // As in the specification: 1 network, 2 disk, 3 console, 5 balloon, 9 files.
  uint32_t interrupt; // Its number at the interrupt controller.
  uint32_t queue_count;
  uint32_t queue_size;  // The most that the guest may choose: 2 to the power of something.
  uint64_t features;
  const void *config;
  uint32_t config_size;
  // The guest has put something into a queue. Runs on the thread of the machine, as everything here.
  void (*notify)(struct VirtioDevice *device, unsigned queue);
  void (*reset)(struct VirtioDevice *device);

  uint32_t status, interrupt_status;
  uint32_t features_page, driver_page, queue_page;
  uint64_t driver_features;
  bool is_broken;
  VirtQueue queues[VIRTIO_QUEUES];
} VirtioDevice;

// What the guest gives with one request: pieces of its memory to read from and to write to.
typedef struct {
  uint16_t head;
  int read_count, write_count;
  uint32_t read_size, write_size;
  struct iovec read[CHAIN_PIECES];
  struct iovec write[CHAIN_PIECES];
} Chain;

uint32_t virtio_read(VirtioDevice *device, uint32_t offset, unsigned size);
void virtio_write(VirtioDevice *device, uint32_t offset, uint32_t value);

// The next request of a queue. Returns false when there is none.
bool virtio_take(VirtioDevice *device, unsigned queue, Chain *chain);
// Gives the last one back as if it had not been taken.
void virtio_untake(VirtioDevice *device, unsigned queue);
// Answers a request, after `written` bytes were put into its pieces.
void virtio_give(VirtioDevice *device, unsigned queue, const Chain *chain, uint32_t written);
// Tells the guest about answers.
void virtio_interrupt(VirtioDevice *device, unsigned queue);

// Copies between a flat buffer and pieces, beginning `skip` bytes into these. Returns how much was copied.
size_t pieces_read(const struct iovec *pieces, int count, size_t skip, void *to, size_t size);
size_t pieces_write(const struct iovec *pieces, int count, size_t skip, const void *from, size_t size);
// The part of the pieces from `skip` on, at most `size` bytes, as pieces again. Returns their number.
int pieces_part(const struct iovec *pieces, int count, size_t skip, size_t size, struct iovec *part);

#endif
