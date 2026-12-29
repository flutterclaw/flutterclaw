// The disk: a file with holes. What the guest no longer uses becomes a hole again.
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

#include "machine.h"

enum { BLOCK_SEGMENTS = 126, SECTOR = 512 };
enum { REQUEST_IN = 0, REQUEST_OUT = 1, REQUEST_FLUSH = 4, REQUEST_ID = 8, REQUEST_DISCARD = 11, REQUEST_ZEROES = 13 };
enum { ANSWER_OK = 0, ANSWER_FAILED = 1, ANSWER_UNSUPPORTED = 2 };

#define VIRTIO_BLK_F_SEG_MAX (1ull << 2)
#define VIRTIO_BLK_F_BLK_SIZE (1ull << 6)
#define VIRTIO_BLK_F_FLUSH (1ull << 9)
#define VIRTIO_BLK_F_DISCARD (1ull << 13)
#define VIRTIO_BLK_F_WRITE_ZEROES (1ull << 14)

typedef struct __attribute__((packed)) {
  uint64_t capacity;
  uint32_t size_max, seg_max;
  uint8_t geometry[4];
  uint32_t block_size;
  uint8_t topology[8];
  uint8_t writeback, unused;
  uint16_t queues;
  uint32_t max_discard_sectors, max_discard_segments, discard_alignment;
  uint32_t max_zeroes_sectors, max_zeroes_segments;
  uint8_t zeroes_may_unmap, unused_too[3];
} DiskConfig;

static bool transfer(int file, bool is_write, struct iovec *pieces, int count, uint64_t offset) {
  while (count > 0) {
    const ssize_t done = is_write ? pwritev(file, pieces, count, (off_t)offset) : preadv(file, pieces, count, (off_t)offset);
    if (done < 0 && errno == EINTR) continue;
    if (done <= 0) {
      if (done == 0) errno = EIO;
      return false;
    }
    offset += (uint64_t)done;
    size_t left = (size_t)done;
    while (count > 0 && left >= pieces->iov_len) {
      left -= pieces->iov_len;
      pieces++;
      count--;
    }
    if (count > 0) {
      pieces->iov_base = (uint8_t *)pieces->iov_base + left;
      pieces->iov_len -= left;
    }
  }
  return true;
}

static bool make_hole(int file, uint64_t offset, uint64_t size) {
#ifdef __APPLE__
  // Only whole blocks of the file system can become holes; the rest is written.
  const uint64_t first = (offset + 4095) & ~4095ull, end = (offset + size) & ~4095ull;
  if (first < end) {
    const struct fpunchhole hole = {.fp_offset = (off_t)first, .fp_length = (off_t)(end - first)};
    if (fcntl(file, F_PUNCHHOLE, &hole) == 0 && first == offset && end == offset + size) return true;
  }
#else
  if (fallocate(file, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, (off_t)offset, (off_t)size) == 0) return true;
#endif
  static uint8_t zeros[64 * 1024];
  while (size > 0) {
    struct iovec piece = {.iov_base = zeros, .iov_len = size > sizeof(zeros) ? sizeof(zeros) : size};
    const size_t part = piece.iov_len;
    if (!transfer(file, true, &piece, 1, offset)) return false;
    offset += part;
    size -= part;
  }
  return true;
}

static uint8_t clear(Machine *machine, const Chain *chain) {
  struct {
    uint64_t sector;
    uint32_t count, flags;
  } range;
  for (size_t at = 16; pieces_read(chain->read, chain->read_count, at, &range, sizeof(range)) == sizeof(range);
       at += sizeof(range)) {
    const uint64_t offset = range.sector * SECTOR, size = (uint64_t)range.count * SECTOR;
    if (range.sector > machine->disk_size / SECTOR || size > machine->disk_size - offset) return ANSWER_FAILED;
    if (size > 0 && !make_hole(machine->disk, offset, size)) return ANSWER_FAILED;
  }
  return ANSWER_OK;
}

// What was written before this is on the disk before anything that is written later.
static bool flush(int file) {
#ifdef F_BARRIERFSYNC
  // fsync() of Apple leaves the order to the memory chip.
  if (fcntl(file, F_BARRIERFSYNC) != -1) return true;
#endif
  return fsync(file) == 0;
}

static uint8_t answer(Machine *machine, const Chain *chain, uint32_t *written) {
  struct {
    uint32_t kind, unused;
    uint64_t sector;
  } request;
  if (pieces_read(chain->read, chain->read_count, 0, &request, sizeof(request)) != sizeof(request)) {
    return ANSWER_FAILED;
  }
  const uint32_t room = chain->write_size - 1;
  struct iovec pieces[CHAIN_PIECES];
  switch (request.kind) {
    case REQUEST_IN:
    case REQUEST_OUT: {
      const bool is_write = request.kind == REQUEST_OUT;
      const uint64_t size = is_write ? chain->read_size - sizeof(request) : room;
      if (request.sector > machine->disk_size / SECTOR ||
          size > machine->disk_size - request.sector * SECTOR) {
        return ANSWER_FAILED;
      }
      const int count = is_write ? pieces_part(chain->read, chain->read_count, sizeof(request), size, pieces)
                                 : pieces_part(chain->write, chain->write_count, 0, size, pieces);
      if (!transfer(machine->disk, is_write, pieces, count, request.sector * SECTOR)) {
        machine_note(machine, "The disk cannot be %s: %s", is_write ? "written" : "read", strerror(errno));
        return ANSWER_FAILED;
      }
      if (!is_write) *written += (uint32_t)size;
      return ANSWER_OK;
    }
    case REQUEST_FLUSH: return flush(machine->disk) ? ANSWER_OK : ANSWER_FAILED;
    case REQUEST_ID: {
      static const char name[20] = "flutterclaw";
      *written += (uint32_t)pieces_write(chain->write, chain->write_count, 0, name, room < 20 ? room : 20);
      return ANSWER_OK;
    }
    case REQUEST_DISCARD:
    case REQUEST_ZEROES: return clear(machine, chain);
    default: return ANSWER_UNSUPPORTED;
  }
}

static void notify(VirtioDevice *device, unsigned queue) {
  Chain chain;
  bool is_answered = false;
  while (virtio_take(device, queue, &chain)) {
    uint32_t written = 0;
    if (chain.write_size > 0) {
      const uint8_t status = answer(device->machine, &chain, &written);
      pieces_write(chain.write, chain.write_count, chain.write_size - 1, &status, 1);
      written++;
    }
    virtio_give(device, queue, &chain, written);
    is_answered = true;
  }
  if (is_answered) virtio_interrupt(device, queue);
}

fcvm_result disk_init(Machine *machine, const MachineFiles *files) {
  machine->disk = open(files->disk, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  struct stat status;
  if (machine->disk < 0 || fstat(machine->disk, &status) != 0) {
    const bool is_full = errno == ENOSPC;
    machine_fail(machine, "The disk cannot be opened: %s", strerror(errno));
    return is_full ? FCVM_NO_SPACE : FCVM_SYSTEM;
  }
  // It may grow with a newer version of the app, but never becomes smaller.
  uint64_t size = files->disk_bytes & ~4095ull;
  if ((uint64_t)status.st_size > size) size = (uint64_t)status.st_size & ~4095ull;
  if ((uint64_t)status.st_size < size && ftruncate(machine->disk, (off_t)size) != 0) {
    const bool is_full = errno == ENOSPC;
    machine_fail(machine, "The disk cannot be made: %s", strerror(errno));
    return is_full ? FCVM_NO_SPACE : FCVM_SYSTEM;
  }
  machine->disk_size = size;
  static DiskConfig config;
  config = (DiskConfig){
      .capacity = size / SECTOR,
      .seg_max = BLOCK_SEGMENTS,
      .block_size = SECTOR,
      .max_discard_sectors = 1u << 21,
      .max_discard_segments = 32,
      .discard_alignment = 8,
      .max_zeroes_sectors = 1u << 21,
      .max_zeroes_segments = 32,
      .zeroes_may_unmap = 1,
  };
  VirtioDevice *const device = &machine->devices[DEVICE_DISK];
  device->kind = 2;
  device->queue_count = 1;
  device->queue_size = 128;
  device->features = VIRTIO_BLK_F_SEG_MAX | VIRTIO_BLK_F_BLK_SIZE | VIRTIO_BLK_F_FLUSH | VIRTIO_BLK_F_DISCARD |
                     VIRTIO_BLK_F_WRITE_ZEROES;
  device->config = &config;
  device->config_size = sizeof(config);
  device->notify = notify;
  return FCVM_OK;
}

void disk_free(Machine *machine) {
  if (machine->disk >= 0) {
    flush(machine->disk);
    close(machine->disk);
  }
  machine->disk = -1;
}
