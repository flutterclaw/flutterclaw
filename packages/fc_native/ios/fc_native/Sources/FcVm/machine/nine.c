// The messages of 9P, and the device that carries them.
#include "nine.h"

#include <stdlib.h>
#include <string.h>

#define HEAD_SIZE 7
#define VIRTIO_9P_MOUNT_TAG 1
#define TAG "files"
enum { KIND_ERROR = 7 };

// --- Reading ---

static bool take(Exchange *exchange, void *to, size_t size) {
  if (exchange->limit - exchange->at < size) {
    exchange->is_short = true;
    memset(to, 0, size);
    return false;
  }
  memcpy(to, exchange->server->request + exchange->at, size);
  exchange->at += size;
  return true;
}

uint8_t take8(Exchange *exchange) {
  uint8_t value;
  take(exchange, &value, sizeof(value));
  return value;
}

uint16_t take16(Exchange *exchange) {
  uint16_t value;
  take(exchange, &value, sizeof(value));
  return value;
}

uint32_t take32(Exchange *exchange) {
  uint32_t value;
  take(exchange, &value, sizeof(value));
  return value;
}

uint64_t take64(Exchange *exchange) {
  uint64_t value;
  take(exchange, &value, sizeof(value));
  return value;
}

bool take_text(Exchange *exchange, char *text, size_t room) {
  const size_t size = take16(exchange);
  text[0] = 0;
  if (size >= room || !take(exchange, text, size)) {
    exchange->is_short = true;
    return false;
  }
  text[size] = 0;
  if (strlen(text) == size) return true;
  exchange->is_short = true;
  return false;
}

bool take_name(Exchange *exchange, char *name, size_t room) {
  if (!take_text(exchange, name, room)) return false;
  return name[0] != 0 && strchr(name, '/') == NULL && strcmp(name, ".") != 0 && strcmp(name, "..") != 0;
}

// --- Writing ---

static void put(Exchange *exchange, const void *from, size_t size) {
  if (sizeof(exchange->server->answer) - exchange->filled < size) return;
  memcpy(exchange->server->answer + exchange->filled, from, size);
  exchange->filled += size;
}

void put8(Exchange *exchange, uint8_t value) { put(exchange, &value, sizeof(value)); }
void put16(Exchange *exchange, uint16_t value) { put(exchange, &value, sizeof(value)); }
void put32(Exchange *exchange, uint32_t value) { put(exchange, &value, sizeof(value)); }
void put64(Exchange *exchange, uint64_t value) { put(exchange, &value, sizeof(value)); }

void put_text(Exchange *exchange, const char *text) {
  const size_t size = strlen(text);
  put16(exchange, (uint16_t)size);
  put(exchange, text, size);
}

void put_qid(Exchange *exchange, uint8_t type, uint32_t version, uint64_t path) {
  put8(exchange, type);
  put32(exchange, version);
  put64(exchange, path);
}

uint32_t error_of(int error) {
  switch (error) {
    case EPERM: return NINE_EPERM;
    case ENOENT: return NINE_ENOENT;
    case EBADF: return NINE_EBADF;
    case ENOMEM: return NINE_ENOMEM;
    case EACCES: return NINE_EACCES;
    case EBUSY: return NINE_EBUSY;
    case EEXIST: return NINE_EEXIST;
    case EXDEV: return NINE_EXDEV;
    case ENOTDIR: return NINE_ENOTDIR;
    case EISDIR: return NINE_EISDIR;
    case EINVAL: return NINE_EINVAL;
    case EMFILE:
    case ENFILE: return NINE_ENFILE;
    case EFBIG: return NINE_EFBIG;
    case ENOSPC: return NINE_ENOSPC;
    case EROFS: return NINE_EROFS;
    case EMLINK: return NINE_EMLINK;
    case ENAMETOOLONG: return NINE_ENAMETOOLONG;
    case ENOTEMPTY: return NINE_ENOTEMPTY;
    case ELOOP: return NINE_ELOOP;
    case ENOTSUP: return NINE_ENOTSUP;
    case ESTALE: return NINE_ESTALE;
    case EDQUOT: return NINE_EDQUOT;
    default: return NINE_EIO;
  }
}

// --- The device ---

static uint32_t answer(FileServer *server, const Chain *chain) {
  Exchange exchange = {.server = server, .chain = chain, .filled = HEAD_SIZE};
  exchange.limit = pieces_read(chain->read, chain->read_count, 0, server->request, sizeof(server->request));
  exchange.size = take32(&exchange);
  const uint8_t kind = take8(&exchange);
  const uint16_t tag = take16(&exchange);
  if (exchange.size > chain->read_size || exchange.size < HEAD_SIZE) return 0;
  if (exchange.limit > exchange.size) exchange.limit = exchange.size;
  uint32_t error = serve(&exchange, kind);
  if (error == 0 && exchange.is_short) error = NINE_EINVAL;
  if (error == 0 && exchange.filled + exchange.outside > chain->write_size) error = NINE_EIO;
  if (error != 0) {
    exchange.filled = HEAD_SIZE;
    exchange.outside = 0;
    put32(&exchange, error);
  }
  const uint32_t size = (uint32_t)(exchange.filled + exchange.outside);
  memcpy(server->answer, &size, 4);
  server->answer[4] = error != 0 ? KIND_ERROR : (uint8_t)(kind + 1);
  memcpy(server->answer + 5, &tag, 2);
  pieces_write(chain->write, chain->write_count, 0, server->answer, exchange.filled);
  return size;
}

static void notify(VirtioDevice *device, unsigned queue) {
  static Chain chain;
  FileServer *const server = device->machine->files;
  bool has_any = false;
  while (virtio_take(device, queue, &chain)) {
    pthread_mutex_lock(&server->lock);
    const uint32_t size = answer(server, &chain);
    pthread_mutex_unlock(&server->lock);
    virtio_give(device, queue, &chain, size);
    has_any = true;
  }
  if (has_any) virtio_interrupt(device, queue);
}

bool files_init(Machine *machine) {
  static const struct {
    uint16_t size;
    char tag[sizeof(TAG)];
  } config = {sizeof(TAG) - 1, TAG};
  FileServer *const server = calloc(1, sizeof(FileServer));
  if (server == NULL) return false;
  pthread_mutex_init(&server->lock, NULL);
  machine->files = server;
  VirtioDevice *const device = &machine->devices[DEVICE_FILES];
  device->kind = 9;
  device->queue_count = 1;
  device->queue_size = 128;
  device->features = VIRTIO_9P_MOUNT_TAG;
  device->config = &config;
  device->config_size = 2 + sizeof(TAG) - 1;
  device->notify = notify;
  return true;
}
