#include <string.h>

#include "virtio.h"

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
