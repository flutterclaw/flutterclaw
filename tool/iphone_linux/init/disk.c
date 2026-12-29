// The disk: one ext4 file system without partitions.
//
//   system/          Alpine, which all owners share
//   owners/<name>/   home and tmp of an owner
//   trash/           what is being deleted
//   version          written last by an installation, so without it there is no system
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/vfs.h>
#include <sys/wait.h>
#include <unistd.h>

#include "init.h"

#define DEVICE "/dev/vda"
// An empty file system of 256 MiB, as pieces that are not zero. It grows to the size of the disk when it is mounted.
#define TEMPLATE "/ext4"
#define EXT4_IOC_RESIZE_FS _IOW('f', 16, uint64_t)

static pid_t cleaner;  // Deletes what is in the trash.
static bool has_more_trash;

static void grow(void) {
  const int disk = open(DEVICE, O_RDONLY | O_CLOEXEC);
  const int directory = open(DISK, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  uint64_t size = 0;
  struct statfs status;
  if (disk >= 0 && directory >= 0 && ioctl(disk, BLKGETSIZE64, &size) == 0 && fstatfs(directory, &status) == 0) {
    uint64_t blocks = size / 4096;
    // What the file system counts leaves out its own tables, so it is only asked when there is much to win.
    if (blocks > (uint64_t)status.f_blocks + (uint64_t)status.f_blocks / 10 &&
        ioctl(directory, EXT4_IOC_RESIZE_FS, &blocks) != 0) {
      note("The disk cannot grow: %s", strerror(errno));
    }
  }
  if (disk >= 0) close(disk);
  if (directory >= 0) close(directory);
}

bool disk_mount(void) {
  // An empty place reads as zeros, so its tables need not be written.
  if (mount(DEVICE, DISK, "ext4", MS_NOATIME, "discard,noinit_itable,commit=2") != 0) return false;
  grow();
  mkdir(OWNERS, 0700);
  mkdir(TRASH, 0700);
  return true;
}

void disk_unmount(void) {
  if (cleaner > 0) {
    kill(cleaner, SIGKILL);
    waitpid(cleaner, NULL, 0);
    cleaner = 0;
  }
  if (umount2(DISK, 0) == 0) return;
  // Something still holds it. Everything is written, which is what counts.
  mount(NULL, DISK, NULL, MS_REMOUNT | MS_RDONLY, NULL);
  umount2(DISK, MNT_DETACH);
}

void disk_save(void) {
  if (fork() != 0) return;
  sync();
  _exit(0);
}

static bool copy_piece(int from, int to, uint64_t offset, uint64_t size) {
  static uint8_t bytes[64 * 1024];
  while (size > 0) {
    const ssize_t got = read(from, bytes, size < sizeof(bytes) ? size : sizeof(bytes));
    if (got <= 0 || pwrite(to, bytes, (size_t)got, (off_t)offset) != got) return false;
    offset += (uint64_t)got;
    size -= (uint64_t)got;
  }
  return true;
}

bool disk_format(void) {
  const int from = open(TEMPLATE, O_RDONLY | O_CLOEXEC);
  const int to = open(DEVICE, O_RDWR | O_EXCL | O_CLOEXEC);
  bool is_made = from >= 0 && to >= 0;
  uint64_t range[2] = {0, 0};
  is_made = is_made && ioctl(to, BLKGETSIZE64, &range[1]) == 0 && ioctl(to, BLKZEROOUT, range) == 0;
  uint64_t piece[2];
  while (is_made && read(from, piece, sizeof(piece)) == sizeof(piece)) is_made = copy_piece(from, to, piece[0], piece[1]);
  is_made = is_made && fsync(to) == 0;
  if (!is_made) dprintf(1, "The disk cannot be prepared: %s\n", strerror(errno));
  if (from >= 0) close(from);
  if (to >= 0) close(to);
  if (is_made && !disk_mount()) {
    dprintf(1, "The new disk cannot be used: %s\n", strerror(errno));
    return false;
  }
  return is_made;
}

void read_version(char *version, size_t room) {
  const int file = open(VERSION, O_RDONLY | O_CLOEXEC);
  ssize_t size = 0;
  if (file >= 0) {
    size = read(file, version, room - 1);
    close(file);
  }
  version[size > 0 ? size : 0] = 0;
}

bool write_version(const char *version) {
  sync();
  const int file = open(VERSION ".new", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
  const size_t size = strlen(version);
  const bool is_written = file >= 0 && write(file, version, size) == (ssize_t)size && fsync(file) == 0;
  if (file >= 0) close(file);
  if (!is_written || rename(VERSION ".new", VERSION) != 0) return false;
  sync();
  return true;
}

// --- Deleting ---

void throw_away(const char *path) {
  static unsigned count;
  char name[64];
  do {
    snprintf(name, sizeof(name), TRASH "/%u", count++);
  } while (access(name, F_OK) == 0);
  if (rename(path, name) != 0 && errno != ENOENT) note("%s: %s", path, strerror(errno));
}

static void delete_below(int parent, const char *name) {
  if (unlinkat(parent, name, 0) == 0 || errno == ENOENT) return;
  const int directory = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (directory >= 0) {
    DIR *const entries = fdopendir(directory);
    const struct dirent *entry;
    while (entries != NULL && (entry = readdir(entries)) != NULL) {
      if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
        delete_below(dirfd(entries), entry->d_name);
      }
    }
    if (entries != NULL) closedir(entries);
  }
  unlinkat(parent, name, AT_REMOVEDIR);
}

bool cleaner_ended(pid_t process) {
  if (process != cleaner) return false;
  cleaner = 0;
  if (has_more_trash) empty_trash();
  return true;
}

void empty_trash(void) {
  if (access(TRASH, F_OK) != 0) return;
  // The one that runs may have passed the new things already.
  has_more_trash = cleaner > 0;
  if (cleaner > 0) return;
  cleaner = fork();
  if (cleaner != 0) return;
  setpriority(PRIO_PROCESS, 0, 19);
  const int disk = open(DISK, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  DIR *const entries = opendir(TRASH);
  const struct dirent *entry;
  while (entries != NULL && (entry = readdir(entries)) != NULL) {
    if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
      delete_below(dirfd(entries), entry->d_name);
    }
  }
  if (disk >= 0) syncfs(disk);
  _exit(0);
}
