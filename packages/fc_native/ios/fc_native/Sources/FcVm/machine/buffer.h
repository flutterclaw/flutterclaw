// Bytes that wait in order.
#ifndef FCVM_BUFFER_H
#define FCVM_BUFFER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  uint8_t *bytes;
  size_t start, count, room;
} Buffer;

static inline const uint8_t *buffer_front(const Buffer *buffer) { return buffer->bytes + buffer->start; }

static inline void buffer_drop(Buffer *buffer, size_t count) {
  buffer->start += count;
  buffer->count -= count;
  if (buffer->count == 0) {
    buffer->start = 0;
    // What one large piece needed is not kept.
    if (buffer->room > 64 * 1024) {
      free(buffer->bytes);
      buffer->bytes = NULL;
      buffer->room = 0;
    }
  }
}

// Room for `count` more bytes at the end, or NULL without memory. buffer_grew says how many were written.
static inline uint8_t *buffer_reserve(Buffer *buffer, size_t count) {
  if (buffer->start + buffer->count + count > buffer->room) {
    if (buffer->start > 0) {
      memmove(buffer->bytes, buffer->bytes + buffer->start, buffer->count);
      buffer->start = 0;
    }
    if (buffer->count + count > buffer->room) {
      size_t room = buffer->room == 0 ? 4096 : buffer->room;
      while (room < buffer->count + count) room *= 2;
      uint8_t *const bytes = realloc(buffer->bytes, room);
      if (bytes == NULL) return NULL;
      buffer->bytes = bytes;
      buffer->room = room;
    }
  }
  return buffer->bytes + buffer->start + buffer->count;
}

static inline void buffer_grew(Buffer *buffer, size_t count) { buffer->count += count; }

static inline bool buffer_add(Buffer *buffer, const void *bytes, size_t count) {
  if (count == 0) return true;
  uint8_t *const to = buffer_reserve(buffer, count);
  if (to == NULL) return false;
  memcpy(to, bytes, count);
  buffer->count += count;
  return true;
}

static inline void buffer_free(Buffer *buffer) {
  free(buffer->bytes);
  *buffer = (Buffer){0};
}

#endif
