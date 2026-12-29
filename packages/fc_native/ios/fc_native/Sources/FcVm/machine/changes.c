// Moving, deleting and the properties of files, and the table of all requests.
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <unistd.h>

#include "nine.h"

enum {
  ASK_STATFS = 8, ASK_OPEN = 12, ASK_CREATE = 14, ASK_SYMLINK = 16, ASK_MKNOD = 18, ASK_RENAME = 20,
  ASK_READLINK = 22, ASK_GETATTR = 24, ASK_SETATTR = 26, ASK_READDIR = 40, ASK_FSYNC = 50, ASK_LOCK = 52,
  ASK_GETLOCK = 54, ASK_LINK = 70, ASK_MKDIR = 72, ASK_RENAMEAT = 74, ASK_UNLINKAT = 76, ASK_VERSION = 100,
  ASK_ATTACH = 104, ASK_FLUSH = 108, ASK_WALK = 110, ASK_READ = 116, ASK_WRITE = 118, ASK_CLUNK = 120,
  ASK_REMOVE = 122,
};
enum { LINUX_REMOVE_DIRECTORY = 0x200, LINUX_UNLOCKED = 2 };
enum { SET_MODE = 1, SET_SIZE = 8, SET_ATIME = 16, SET_MTIME = 32, SET_ATIME_TO = 128, SET_MTIME_TO = 256 };

#define NINE_MAGIC 0x01021997u
#define BASIC 0x7ffull

#ifdef __APPLE__
#define ATIME st_atimespec
#define MTIME st_mtimespec
#define CTIME st_ctimespec
#else
#define ATIME st_atim
#define MTIME st_mtim
#define CTIME st_ctim
#endif

// An empty file. Pipes, sockets and devices have no place in the directories of the app.
static uint32_t ask_mknod(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  const uint32_t mode = take32(exchange);
  if ((mode & S_IFMT) != S_IFREG) return NINE_EPERM;
  Place place;
  uint32_t error = enter_child(exchange, fid, name, path, &place);
  if (error != 0) return error;
  const int file =
      openat(place.parent, place.name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode & 0777);
  struct stat status;
  if (file < 0 || fstat(file, &status) != 0) {
    error = last_error();
  } else {
    put_status_qid(exchange, &status);
  }
  if (file >= 0) close(file);
  place_leave(&place);
  return error;
}

// --- Moving and deleting ---

static uint32_t move(FileServer *server, const char *from, const char *to) {
  Place old, new;
  uint32_t error = place_enter_to_change(server, from, &old);
  if (error != 0) return error;
  error = place_enter_to_change(server, to, &new);
  if (error == 0) {
    if (old.share != new.share) {
      // What the app lends separately may lie on different volumes, and one may be gone sooner.
      error = NINE_EXDEV;
    } else if (renameat(old.parent, old.name, new.parent, new.name) != 0) {
      error = last_error();
    } else {
      fids_moved(server, from, to);
    }
    place_leave(&new);
  }
  place_leave(&old);
  return error;
}

static bool is_child(const Fid *fid) { return fid != NULL && strchr(fid->path, '/') != NULL; }

static uint32_t ask_rename(Exchange *exchange) {
  FileServer *const server = exchange->server;
  const Fid *const fid = fid_find(server, take32(exchange)), *const directory = fid_find(server, take32(exchange));
  char name[NAME_ROOM], from[MAX_PATH], to[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  if (!is_child(fid) || directory == NULL || directory->path[0] == 0) return NINE_EPERM;
  strcpy(from, fid->path);
  return path_join(to, directory->path, name) ? move(server, from, to) : NINE_ENAMETOOLONG;
}

static uint32_t ask_renameat(Exchange *exchange) {
  FileServer *const server = exchange->server;
  char name[NAME_ROOM], from[MAX_PATH], to[MAX_PATH];
  const Fid *const old = fid_find(server, take32(exchange));
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  if (old == NULL || old->path[0] == 0) return NINE_EPERM;
  if (!path_join(from, old->path, name)) return NINE_ENAMETOOLONG;
  const Fid *const new = fid_find(server, take32(exchange));
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  if (new == NULL || new->path[0] == 0) return NINE_EPERM;
  return path_join(to, new->path, name) ? move(server, from, to) : NINE_ENAMETOOLONG;
}

static uint32_t delete_path(FileServer *server, const char *path, bool is_directory) {
  Place place;
  uint32_t error = place_enter_to_change(server, path, &place);
  if (error != 0) return error;
  if (unlinkat(place.parent, place.name, is_directory ? AT_REMOVEDIR : 0) != 0) {
    error = last_error();
    // Linux has its own words for deleting a directory like a file.
    struct stat status;
    if (!is_directory && error == NINE_EPERM &&
        fstatat(place.parent, place.name, &status, AT_SYMLINK_NOFOLLOW) == 0 && S_ISDIR(status.st_mode)) {
      error = NINE_EISDIR;
    }
  }
  place_leave(&place);
  return error;
}

static uint32_t ask_unlinkat(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  const uint32_t flags = take32(exchange);
  if (fid == NULL || fid->path[0] == 0) return NINE_EPERM;
  if (!path_join(path, fid->path, name)) return NINE_ENAMETOOLONG;
  return delete_path(exchange->server, path, (flags & LINUX_REMOVE_DIRECTORY) != 0);
}

static uint32_t ask_remove(Exchange *exchange) {
  Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  struct stat status;
  uint32_t error = is_child(fid) ? fid_stat(exchange->server, fid, &status) : NINE_EPERM;
  if (error == 0) error = delete_path(exchange->server, fid->path, S_ISDIR(status.st_mode));
  // The request gives the name back in any case.
  fid_remove(fid);
  return error;
}

static uint32_t ask_link(Exchange *exchange) {
  FileServer *const server = exchange->server;
  const Fid *const directory = fid_find(server, take32(exchange)), *const fid = fid_find(server, take32(exchange));
  char name[NAME_ROOM], path[MAX_PATH];
  if (!take_name(exchange, name, sizeof(name))) return NINE_EINVAL;
  if (!is_child(fid)) return NINE_EPERM;
  Place new, old;
  uint32_t error = enter_child(exchange, directory, name, path, &new);
  if (error != 0) return error;
  error = place_enter_to_change(server, fid->path, &old);
  if (error == 0) {
    if (old.share != new.share) {
      error = NINE_EXDEV;
    } else if (linkat(old.parent, old.name, new.parent, new.name, 0) != 0) {
      error = last_error();
    }
    place_leave(&old);
  }
  place_leave(&new);
  return error;
}

// --- Properties ---

static void put_time(Exchange *exchange, const struct timespec *time) {
  put64(exchange, (uint64_t)time->tv_sec);
  put64(exchange, (uint64_t)time->tv_nsec);
}

static uint32_t ask_getattr(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  struct stat status;
  const uint32_t error = fid_stat(exchange->server, fid, &status);
  if (error != 0) return error;
  put64(exchange, BASIC);
  put_status_qid(exchange, &status);
  put32(exchange, status.st_mode);
  // The app has one user, who is root in the guest.
  put32(exchange, 0);
  put32(exchange, 0);
  put64(exchange, status.st_nlink);
  put64(exchange, 0);
  put64(exchange, (uint64_t)status.st_size);
  put64(exchange, (uint64_t)status.st_blksize);
  put64(exchange, (uint64_t)status.st_blocks);
  put_time(exchange, &status.ATIME);
  put_time(exchange, &status.MTIME);
  put_time(exchange, &status.CTIME);
  for (int i = 0; i < 4; i++) put64(exchange, 0);
  return 0;
}

static uint32_t set_size(const Fid *fid, const Place *place, uint64_t size) {
  if (fid->file >= 0 && fid->is_written) return ftruncate(fid->file, (off_t)size) == 0 ? 0 : last_error();
  const int file = openat(place->parent, place->name, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
  if (file < 0) return last_error();
  const uint32_t error = ftruncate(file, (off_t)size) == 0 ? 0 : last_error();
  close(file);
  return error;
}

static struct timespec wanted_time(uint32_t wanted, uint32_t is_set, uint32_t is_given, const uint64_t value[2]) {
  if ((wanted & is_set) == 0) return (struct timespec){.tv_nsec = UTIME_OMIT};
  if ((wanted & is_given) == 0) return (struct timespec){.tv_nsec = UTIME_NOW};
  return (struct timespec){.tv_sec = (time_t)value[0], .tv_nsec = (long)value[1]};
}

static uint32_t ask_setattr(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  const uint32_t wanted = take32(exchange), mode = take32(exchange);
  // An owner is accepted and not kept, because the app cannot give files away. Everything belongs to root.
  take64(exchange);
  const uint64_t size = take64(exchange);
  uint64_t times[4];
  for (int i = 0; i < 4; i++) times[i] = take64(exchange);
  if (exchange->is_short) return NINE_EINVAL;
  if (fid == NULL) return NINE_EBADF;
  Place place;
  uint32_t error = place_enter_to_change(exchange->server, fid->path, &place);
  if (error != 0) return error;
  if ((wanted & SET_MODE) != 0 && fchmodat(place.parent, place.name, mode & 0777, AT_SYMLINK_NOFOLLOW) != 0) {
    error = last_error();
  }
  if (error == 0 && (wanted & SET_SIZE) != 0) error = set_size(fid, &place, size);
  if (error == 0 && (wanted & (SET_ATIME | SET_MTIME)) != 0) {
    const struct timespec both[2] = {wanted_time(wanted, SET_ATIME, SET_ATIME_TO, times),
                                     wanted_time(wanted, SET_MTIME, SET_MTIME_TO, times + 2)};
    if (utimensat(place.parent, place.name, both, AT_SYMLINK_NOFOLLOW) != 0) error = last_error();
  }
  place_leave(&place);
  return error;
}

static uint32_t ask_statfs(Exchange *exchange) {
  const Fid *const fid = fid_find(exchange->server, take32(exchange));
  if (fid == NULL) return NINE_EBADF;
  struct statvfs status = {.f_bsize = 4096, .f_frsize = 4096, .f_namemax = NAME_ROOM - 1};
  if (fid->path[0] != 0) {
    Place place;
    const uint32_t error = place_enter(exchange->server, fid->path, &place);
    if (error != 0) return error;
    const uint32_t failed = fstatvfs(place.parent, &status) == 0 ? 0 : last_error();
    place_leave(&place);
    if (failed != 0) return failed;
  }
  put32(exchange, NINE_MAGIC);
  // Sizes count in f_frsize, and the guest only has one unit for both.
  put32(exchange, (uint32_t)status.f_frsize);
  put64(exchange, status.f_blocks);
  put64(exchange, status.f_bfree);
  put64(exchange, status.f_bavail);
  put64(exchange, status.f_files);
  put64(exchange, status.f_ffree);
  put64(exchange, 0);
  put32(exchange, (uint32_t)status.f_namemax);
  return 0;
}

// --- Locks ---

// The kernel of the guest keeps the locks between its processes. There are no others that take part.
static uint32_t ask_lock(Exchange *exchange) {
  put8(exchange, 0);
  return 0;
}

static uint32_t ask_getlock(Exchange *exchange) {
  take32(exchange);
  take8(exchange);
  const uint64_t start = take64(exchange), length = take64(exchange);
  const uint32_t process = take32(exchange);
  char client[NAME_ROOM];
  if (!take_text(exchange, client, sizeof(client))) return NINE_EINVAL;
  put8(exchange, LINUX_UNLOCKED);
  put64(exchange, start);
  put64(exchange, length);
  put32(exchange, process);
  put_text(exchange, client);
  return 0;
}

static uint32_t nothing_to_do(Exchange *exchange) {
  (void)exchange;
  return 0;
}

uint32_t serve(Exchange *exchange, uint8_t kind) {
  static uint32_t (*const table[128])(Exchange *) = {
      [ASK_STATFS] = ask_statfs,   [ASK_OPEN] = ask_open,         [ASK_CREATE] = ask_create,
      [ASK_SYMLINK] = ask_symlink, [ASK_MKNOD] = ask_mknod,       [ASK_RENAME] = ask_rename,
      [ASK_READLINK] = ask_readlink, [ASK_GETATTR] = ask_getattr, [ASK_SETATTR] = ask_setattr,
      [ASK_READDIR] = ask_readdir, [ASK_FSYNC] = ask_fsync,       [ASK_LOCK] = ask_lock,
      [ASK_GETLOCK] = ask_getlock, [ASK_LINK] = ask_link,         [ASK_MKDIR] = ask_mkdir,
      [ASK_RENAMEAT] = ask_renameat, [ASK_UNLINKAT] = ask_unlinkat, [ASK_VERSION] = ask_version,
      [ASK_ATTACH] = ask_attach,   [ASK_FLUSH] = nothing_to_do,   [ASK_WALK] = ask_walk,
      [ASK_READ] = ask_read,       [ASK_WRITE] = ask_write,       [ASK_CLUNK] = ask_clunk,
      [ASK_REMOVE] = ask_remove,
  };
  // Also what is asked for extended attributes, which these files do not have in the guest.
  if (kind >= 128 || table[kind] == NULL) return NINE_ENOTSUP;
  return table[kind](exchange);
}
