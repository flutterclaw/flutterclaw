// Names, files and directories: what the guest reads and writes.
#include <dirent.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "descriptors.h"
#include "nine.h"

// Flags of open() as Linux on RISC-V has them.
enum { LINUX_WRITE = 1, LINUX_READ_WRITE = 2, LINUX_EXCLUSIVE = 0200, LINUX_TRUNCATE = 01000 };

#define READ_HEAD 11
#define WRITE_HEAD 23
#define MAX_STEPS 16

// --- Names ---

uint32_t ask_version(Exchange *exchange) {
  char name[32];
  const uint32_t size = take32(exchange);
  if (!take_text(exchange, name, sizeof(name))) return NINE_EINVAL;
  for (uint32_t i = 0; i < exchange->server->fid_room; i++) fid_remove(&exchange->server->fids[i]);
  put32(exchange, size < MESSAGE_SIZE ? size : MESSAGE_SIZE);
  put_text(exchange, strcmp(name, "9P2000.L") == 0 ? name : "unknown");
  return 0;
}

uint32_t ask_attach(Exchange *exchange) {
  const Fid *const fid = fid_add(exchange->server, take32(exchange), "");
  if (fid == NULL) return NINE_EBADF;
  struct stat status;
  fid_stat(exchange->server, fid, &status);
  put_status_qid(exchange, &status);
  return 0;
}

uint32_t ask_walk(Exchange *exchange) {
  FileServer *const server = exchange->server;
  const uint32_t from = take32(exchange), to = take32(exchange);
  const uint16_t steps = take16(exchange);
  const Fid *const start = fid_find(server, from);
  if (start == NULL || steps > MAX_STEPS || exchange->is_short) return NINE_EBADF;
  char path[MAX_PATH], name[NAME_ROOM];
  strcpy(path, start->path);
  const size_t count_at = exchange->filled;
  put16(exchange, 0);
  uint16_t done = 0;
  uint32_t error = 0;
  for (; done < steps && error == 0; done++) {
    char next[MAX_PATH];
    struct stat status;
    if (!take_name(exchange, name, sizeof(name)) || !path_join(next, path, name)) {
      error = NINE_ENOENT;
      break;
    }
    const Fid found = {.path = next, .file = -1};
    error = fid_stat(server, &found, &status);
    if (error != 0) break;
    put_status_qid(exchange, &status);
    strcpy(path, next);
  }
  memcpy(server->answer + count_at, &done, sizeof(done));
  if (done == 0 && steps > 0) return error;
  // The guest sees from the number that the rest does not exist.
  if (done < steps) return 0;
  if (from == to) fid_remove(fid_find(server, from));
  return fid_add(server, to, path) == NULL ? NINE_EBADF : 0;
}

uint32_t ask_clunk(Exchange *exchange) {
  Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  fid_remove(fid);
  return 0;
}

// --- Opening ---

// Opens a file or a directory and nothing else: a pipe or a device could hold up the machine.
static uint32_t open_file(const Place *place, uint32_t wanted, int *file) {
  const bool writes = (wanted & (LINUX_WRITE | LINUX_READ_WRITE)) != 0;
  if (place->share->is_read_only && (writes || (wanted & LINUX_TRUNCATE) != 0)) return NINE_EROFS;
  const int mode = (wanted & LINUX_READ_WRITE) != 0 ? O_RDWR : writes ? O_WRONLY : O_RDONLY;
  const int opened = descriptor_for_guest(
      openat(place->parent, place->name, mode | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC));
  if (opened < 0) return last_error();
  struct stat status;
  if (fstat(opened, &status) != 0 || (!S_ISREG(status.st_mode) && !S_ISDIR(status.st_mode))) {
    close(opened);
    return NINE_EPERM;
  }
  if ((wanted & LINUX_TRUNCATE) != 0 && writes && ftruncate(opened, 0) != 0) {
    const uint32_t error = last_error();
    close(opened);
    return error;
  }
  *file = opened;
  return 0;
}

static uint32_t opened(Exchange *exchange, Fid *fid, int file, uint32_t wanted) {
  struct stat status;
  if (fid->file >= 0) close(fid->file);
  fid->file = file;
  fid->is_written = (wanted & (LINUX_WRITE | LINUX_READ_WRITE)) != 0;
  const uint32_t error = fid_stat(exchange->server, fid, &status);
  if (error != 0) return error;
  put_status_qid(exchange, &status);
  put32(exchange, 0);
  return 0;
}

uint32_t ask_open(Exchange *exchange) {
  Fid *const fid = fid_find(exchange->server, take32(exchange));
  const uint32_t wanted = take32(exchange);
  if (fid == NULL) return NINE_EBADF;
  int file = -1;
  if (fid->path[0] != 0) {
    Place place;
    uint32_t error = place_enter(exchange->server, fid->path, &place);
    if (error != 0) return error;
    error = open_file(&place, wanted, &file);
    place_leave(&place);
    if (error != 0) return error;
  }
  return opened(exchange, fid, file, wanted);
}

uint32_t enter_child(Exchange *exchange, const Fid *fid, const char *name, char *path, Place *place) {
  if (fid == NULL) return NINE_EBADF;
  if (fid->path[0] == 0) return NINE_EPERM;
  if (!path_join(path, fid->path, name)) return NINE_ENAMETOOLONG;
  return place_enter_to_change(exchange->server, path, place);
}

uint32_t ask_create(Exchange *exchange) {
  Fid *const fid = fid_find(exchange->server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  const uint32_t wanted = take32(exchange), mode = take32(exchange);
  Place place;
  uint32_t error = enter_child(exchange, fid, name, path, &place);
  if (error != 0) return error;
  const int access = (wanted & LINUX_READ_WRITE) != 0 ? O_RDWR : (wanted & LINUX_WRITE) != 0 ? O_WRONLY : O_RDONLY;
  // Whether it was there: then it is opened as any other, with the same care.
  int file = openat(place.parent, place.name, access | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode & 0777);
  if (file >= 0) {
    file = descriptor_for_guest(file);
    if (file < 0) {
      error = last_error();
      unlinkat(place.parent, place.name, 0);
    }
  } else {
    error = last_error();
    if (error == NINE_EEXIST && (wanted & LINUX_EXCLUSIVE) == 0) error = open_file(&place, wanted, &file);
  }
  place_leave(&place);
  if (error != 0) return error;
  char *const own = strdup(path);
  if (own == NULL) {
    close(file);
    return NINE_ENOMEM;
  }
  free(fid->path);
  fid->path = own;
  return opened(exchange, fid, file, wanted);
}

// --- Content ---

uint32_t ask_read(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  const uint64_t offset = take64(exchange);
  uint32_t size = take32(exchange);
  if (fid == NULL || fid->file < 0) return NINE_EBADF;
  // Straight into the memory of the guest, behind the head of the answer.
  const Chain *const chain = exchange->chain;
  if (chain->write_size < READ_HEAD) return NINE_EINVAL;
  if (size > chain->write_size - READ_HEAD) size = chain->write_size - READ_HEAD;
  struct iovec pieces[CHAIN_PIECES];
  const int count = pieces_part(chain->write, chain->write_count, READ_HEAD, size, pieces);
  ssize_t got;
  do {
    got = preadv(fid->file, pieces, count, (off_t)offset);
  } while (got < 0 && errno == EINTR);
  if (got < 0) return last_error();
  put32(exchange, (uint32_t)got);
  exchange->outside = (size_t)got;
  return 0;
}

uint32_t ask_write(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  const uint64_t offset = take64(exchange);
  const uint32_t size = take32(exchange);
  if (fid == NULL || fid->file < 0 || !fid->is_written) return NINE_EBADF;
  if (size > exchange->size - WRITE_HEAD || exchange->is_short) return NINE_EINVAL;
  struct iovec pieces[CHAIN_PIECES];
  const int count = pieces_part(exchange->chain->read, exchange->chain->read_count, WRITE_HEAD, size, pieces);
  ssize_t written;
  do {
    written = pwritev(fid->file, pieces, count, (off_t)offset);
  } while (written < 0 && errno == EINTR);
  if (written < 0) return last_error();
  put32(exchange, (uint32_t)written);
  return 0;
}

uint32_t ask_fsync(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  return fid->file < 0 || fsync(fid->file) == 0 ? 0 : last_error();
}

uint32_t ask_readlink(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  Place place;
  const uint32_t error = place_enter(exchange->server, fid->path, &place);
  if (error != 0) return error;
  char target[MAX_PATH];
  const ssize_t size = readlinkat(place.parent, place.name, target, sizeof(target) - 1);
  const uint32_t failed = size < 0 ? last_error() : 0;
  place_leave(&place);
  if (failed != 0) return failed;
  // Only its words. The guest follows them itself, from its own root.
  target[size] = 0;
  put_text(exchange, target);
  return 0;
}

// --- Directories ---

static bool add_entry(Fid *fid, uint32_t *room, const char *name, uint64_t inode, uint8_t kind) {
  if (fid->entry_count == *room) {
    *room = *room == 0 ? 32 : *room * 2;
    Entry *const entries = realloc(fid->entries, *room * sizeof(Entry));
    if (entries == NULL) return false;
    fid->entries = entries;
  }
  char *const own = strdup(name);
  if (own == NULL) return false;
  fid->entries[fid->entry_count++] = (Entry){.inode = inode, .kind = kind, .name = own};
  return true;
}

// Remembers the whole directory, so that deleting while reading leaves nothing out.
static uint32_t list(FileServer *server, Fid *fid) {
  for (uint32_t i = 0; i < fid->entry_count; i++) free(fid->entries[i].name);
  fid->entry_count = 0;
  free(fid->entries);
  fid->entries = NULL;
  uint32_t room = 0;
  if (fid->path[0] == 0) {
    bool is_added = add_entry(fid, &room, ".", 0, DT_DIR) && add_entry(fid, &room, "..", 0, DT_DIR);
    for (size_t i = 0; is_added && i < server->share_count; i++) {
      is_added = add_entry(fid, &room, server->shares[i].name, i + 1, DT_DIR);
    }
    return is_added ? 0 : NINE_ENOMEM;
  }
  if (fid->file < 0) return NINE_EBADF;
  const int again = openat(fid->file, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  DIR *const directory = again < 0 ? NULL : fdopendir(again);
  if (directory == NULL) {
    const uint32_t error = last_error();
    if (again >= 0) close(again);
    return error;
  }
  const struct dirent *entry;
  bool is_added = true;
  while (is_added && (entry = readdir(directory)) != NULL) {
    is_added = add_entry(fid, &room, entry->d_name, entry->d_ino, entry->d_type);
  }
  closedir(directory);
  return is_added ? 0 : NINE_ENOMEM;
}

uint32_t ask_readdir(Exchange *exchange) {
  Fid *const fid = fid_find(exchange->server, take32(exchange));
  const uint64_t offset = take64(exchange);
  uint32_t size = take32(exchange);
  if (fid == NULL) return NINE_EBADF;
  if (offset == 0 || !fid->is_listed) {
    const uint32_t error = list(exchange->server, fid);
    if (error != 0) return error;
    fid->is_listed = true;
  }
  if (size > MESSAGE_SIZE - READ_HEAD) size = MESSAGE_SIZE - READ_HEAD;
  const size_t size_at = exchange->filled;
  put32(exchange, 0);
  const size_t start = exchange->filled;
  for (uint64_t i = offset; i < fid->entry_count; i++) {
    const Entry *const entry = &fid->entries[i];
    if (exchange->filled - start + 13 + 8 + 1 + 2 + strlen(entry->name) > size) break;
    put_qid(exchange, entry->kind == DT_DIR ? 0x80 : entry->kind == DT_LNK ? 0x02 : 0, 0, entry->inode);
    put64(exchange, i + 1);
    put8(exchange, entry->kind);
    put_text(exchange, entry->name);
  }
  const uint32_t filled = (uint32_t)(exchange->filled - start);
  memcpy(exchange->server->answer + size_at, &filled, sizeof(filled));
  return 0;
}

uint32_t ask_mkdir(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  const uint32_t mode = take32(exchange);
  Place place;
  uint32_t error = enter_child(exchange, fid, name, path, &place);
  if (error != 0) return error;
  struct stat status;
  if (mkdirat(place.parent, place.name, mode & 0777) != 0 ||
      fstatat(place.parent, place.name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
    error = last_error();
  } else {
    put_status_qid(exchange, &status);
  }
  place_leave(&place);
  return error;
}

uint32_t ask_symlink(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH], target[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name)) || !take_text(exchange, target, sizeof(target))) return NINE_EINVAL;
  Place place;
  uint32_t error = enter_child(exchange, fid, name, path, &place);
  if (error != 0) return error;
  struct stat status;
  if (symlinkat(target, place.parent, place.name) != 0 ||
      fstatat(place.parent, place.name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
    error = last_error();
  } else {
    put_status_qid(exchange, &status);
  }
  place_leave(&place);
  return error;
}
