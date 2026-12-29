// Reads a tar archive: what the root file system of Alpine consists of, in the formats ustar, GNU and pax.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#include "init.h"

#define LONGEST 4096

typedef struct {
  char name[100], mode[8], uid[8], gid[8], size[12], time[12], sum[8], kind, link[100], magic[6], version[2];
  char user[32], group[32], major[8], minor[8], prefix[155], rest[12];
} Header;

static bool read_all(int from, void *to, size_t size) {
  uint8_t *at = to;
  while (size > 0) {
    const ssize_t got = read(from, at, size);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) return false;
    at += got;
    size -= (size_t)got;
  }
  return true;
}

static uint64_t number(const char *field, size_t size) {
  uint64_t value = 0;
  for (size_t i = 0; i < size && field[i] != 0; i++) {
    if (field[i] >= '0' && field[i] <= '7') value = value * 8 + (uint64_t)(field[i] - '0');
  }
  return value;
}

static bool has_right_sum(const Header *header) {
  const uint8_t *const bytes = (const uint8_t *)header;
  uint32_t sum = 0;
  for (size_t i = 0; i < sizeof(*header); i++) {
    const bool is_sum = i >= offsetof(Header, sum) && i < offsetof(Header, sum) + sizeof(header->sum);
    sum += is_sum ? ' ' : bytes[i];
  }
  return sum == number(header->sum, sizeof(header->sum));
}

static bool skip(int from, uint64_t size) {
  uint8_t bytes[4096];
  while (size > 0) {
    const size_t part = size < sizeof(bytes) ? size : sizeof(bytes);
    if (!read_all(from, bytes, part)) return false;
    size -= part;
  }
  return true;
}

static bool write_content(int from, int to, uint64_t size) {
  static uint8_t bytes[64 * 1024];
  while (size > 0) {
    const size_t part = size < sizeof(bytes) ? size : sizeof(bytes);
    if (!read_all(from, bytes, part)) return false;
    if (write(to, bytes, part) != (ssize_t)part) return false;
    size -= part;
  }
  return true;
}

// The names in a pax header: "length key=value\n" one after the other.
static void read_pax(const char *text, size_t size, char *path, char *link) {
  const char *const end = text + size;
  while (text < end) {
    char *rest;
    const unsigned long length = strtoul(text, &rest, 10);
    if (length == 0 || length > (size_t)(end - text) || *rest != ' ') return;
    const char *const key = rest + 1, *const equals = strchr(key, '=');
    if (equals == NULL || equals >= text + length) return;
    const size_t value_size = (size_t)(text + length - 1 - (equals + 1));
    char *const to = strncmp(key, "path=", 5) == 0 ? path : strncmp(key, "linkpath=", 9) == 0 ? link : NULL;
    if (to != NULL && value_size < LONGEST) {
      memcpy(to, equals + 1, value_size);
      to[value_size] = 0;
    }
    text += length;
  }
}

static bool is_inside(const char *path) {
  if (path[0] == '/') return false;
  for (const char *part = path; part != NULL; part = strchr(part, '/')) {
    if (*part == '/') part++;
    if (strncmp(part, "..", 2) == 0 && (part[2] == '/' || part[2] == 0)) return false;
  }
  return true;
}

static void make_parent(const char *path) {
  char parent[LONGEST];
  snprintf(parent, sizeof(parent), "%s", path);
  char *const slash = strrchr(parent, '/');
  if (slash == NULL) return;
  *slash = 0;
  if (access(parent, F_OK) == 0) return;
  make_parent(parent);
  mkdir(parent, 0755);
}

static bool make_entry(int from, const Header *header, const char *path, const char *target, uint64_t size) {
  const mode_t mode = (mode_t)number(header->mode, sizeof(header->mode)) & 07777;
  const uid_t uid = (uid_t)number(header->uid, sizeof(header->uid));
  const gid_t gid = (gid_t)number(header->gid, sizeof(header->gid));
  make_parent(path);
  switch (header->kind) {
    case '5':
      if (mkdir(path, mode) != 0 && errno != EEXIST) return false;
      break;
    case '2':
      unlink(path);
      return symlink(target, path) == 0 && lchown(path, uid, gid) == 0;
    case '1':
      unlink(path);
      return is_inside(target) && link(target, path) == 0;
    case '0':
    case 0: {
      unlink(path);
      const int file = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
      if (file < 0) return false;
      const bool is_written = write_content(from, file, size);
      close(file);
      if (!is_written) return false;
      break;
    }
    default: return skip(from, size);
  }
  const struct timespec times[2] = {{.tv_sec = (time_t)number(header->time, 12)}, {.tv_sec = (time_t)number(header->time, 12)}};
  return chown(path, uid, gid) == 0 && chmod(path, mode) == 0 && utimensat(AT_FDCWD, path, times, 0) == 0;
}

bool unpack(int from, const char *root) {
  if (chdir(root) != 0) {
    dprintf(1, "%s: %s\n", root, strerror(errno));
    return false;
  }
  char path[LONGEST] = "", target[LONGEST] = "";
  unsigned entries = 0;
  for (;;) {
    Header header;
    if (!read_all(from, &header, sizeof(header))) break;
    if (header.name[0] == 0 && header.kind == 0) {
      // Two empty blocks are the end. What follows only fills the last block.
      uint8_t rest[4096];
      while (read(from, rest, sizeof(rest)) > 0) {
      }
      if (entries > 0) return true;
      break;
    }
    if (!has_right_sum(&header)) break;
    const uint64_t size = number(header.size, sizeof(header.size));
    const uint64_t fill = (512 - size % 512) % 512;
    if (header.kind == 'x' || header.kind == 'L' || header.kind == 'K') {
      static char text[64 * 1024];
      if (size >= sizeof(text) || !read_all(from, text, size) || !skip(from, fill)) break;
      text[size] = 0;
      if (header.kind == 'x') read_pax(text, size, path, target);
      if (header.kind == 'L') snprintf(path, sizeof(path), "%s", text);
      if (header.kind == 'K') snprintf(target, sizeof(target), "%s", text);
      continue;
    }
    if (header.kind == 'g') {
      if (!skip(from, size + fill)) break;
      continue;
    }
    if (path[0] == 0) {
      const bool has_prefix = memcmp(header.magic, "ustar", 6) == 0 && header.prefix[0] != 0;
      snprintf(path, sizeof(path), "%.155s%s%.100s", has_prefix ? header.prefix : "", has_prefix ? "/" : "",
               header.name);
    }
    if (target[0] == 0) snprintf(target, sizeof(target), "%.100s", header.link);
    size_t length = strlen(path);
    while (length > 1 && path[length - 1] == '/') path[--length] = 0;
    const bool is_file = header.kind == '0' || header.kind == 0;
    if (!is_inside(path)) {
      dprintf(1, "%s: this name leads out of the system\n", path);
      return false;
    }
    if (strcmp(path, ".") != 0 && !make_entry(from, &header, path, target, size)) {
      dprintf(1, "%s: %s\n", path, strerror(errno));
      return false;
    }
    if (is_file && !skip(from, fill)) break;
    path[0] = target[0] = 0;
    entries++;
  }
  dprintf(1, "The archive is damaged\n");
  return false;
}
