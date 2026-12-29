// Owners do not see each other: each has its own processes, home, /tmp and shared memory in one system that all use.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/capability.h>
#include <linux/mount.h>
#include <linux/sched.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

#include "init.h"

#define NEW_ROOT "/mnt"
#define DEVICES "/run/dev"
#define RESOLVERS "/run/resolv.conf"

static Owner *owners;

Owner *owners_first(void) { return owners; }

// --- What all share ---

static void make_devices(void) {
  static const struct {
    const char *name;
    unsigned major, minor;
  } devices[] = {{"null", 1, 3}, {"zero", 1, 5}, {"full", 1, 7}, {"random", 1, 8}, {"urandom", 1, 9}, {"tty", 5, 0}};
  static const char *const links[][2] = {{"fd", "/proc/self/fd"},
                                         {"stdin", "/proc/self/fd/0"},
                                         {"stdout", "/proc/self/fd/1"},
                                         {"stderr", "/proc/self/fd/2"},
                                         {"ptmx", "pts/ptmx"}};
  mkdir(DEVICES, 0755);
  if (mount("dev", DEVICES, "tmpfs", MS_NOSUID | MS_NOEXEC, "mode=755,size=64k") != 0) die(DEVICES);
  char path[128];
  umask(0);
  for (size_t i = 0; i < sizeof(devices) / sizeof(devices[0]); i++) {
    snprintf(path, sizeof(path), DEVICES "/%s", devices[i].name);
    if (mknod(path, S_IFCHR | 0666, makedev(devices[i].major, devices[i].minor)) != 0) die(path);
  }
  umask(022);
  for (size_t i = 0; i < sizeof(links) / sizeof(links[0]); i++) {
    snprintf(path, sizeof(path), DEVICES "/%s", links[i][0]);
    if (symlink(links[i][1], path) != 0) die(path);
  }
  mkdir(DEVICES "/pts", 0755);
  mkdir(DEVICES "/shm", 01777);
}

void owners_init(void) {
  make_devices();
  const int file = open(RESOLVERS, O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
  if (file < 0) die(RESOLVERS);
  dprintf(file, "nameserver 10.0.2.3\n");
  close(file);
  // Temporary files do not outlive the machine.
  DIR *const entries = opendir(OWNERS);
  const struct dirent *entry;
  while (entries != NULL && (entry = readdir(entries)) != NULL) {
    if (entry->d_name[0] == '.') continue;
    char path[300];
    snprintf(path, sizeof(path), OWNERS "/%s/tmp", entry->d_name);
    throw_away(path);
  }
  if (entries != NULL) closedir(entries);
}

// --- One owner ---

bool make_directories(const char *path) {
  char part[4096];
  snprintf(part, sizeof(part), "%s", path);
  for (char *at = part + 1; *at != 0; at++) {
    if (*at != '/') continue;
    *at = 0;
    if (mkdir(part, 0755) != 0 && errno != EEXIST) return false;
    *at = '/';
  }
  return mkdir(part, 0755) == 0 || errno == EEXIST;
}

static bool bind(const char *from, const char *to, unsigned long flags) {
  return mount(from, to, NULL, MS_BIND | MS_REC, NULL) == 0 &&
         (flags == 0 || mount(NULL, to, NULL, MS_REMOUNT | MS_BIND | flags, NULL) == 0);
}

static bool fail(const char *what) {
  note("%s: %s", what, strerror(errno));
  return false;
}

// Builds what the commands of an owner see. Runs in the keeper.
static bool build(const char *name) {
  char path[256];
  if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0) return fail("private");
  if (!bind(SYSTEM, NEW_ROOT, MS_NODEV)) return fail("system");
  static const char *const places[] = {"proc", "sys", "dev", "root", "tmp", "etc"};
  for (size_t i = 0; i < sizeof(places) / sizeof(places[0]); i++) {
    snprintf(path, sizeof(path), NEW_ROOT "/%s", places[i]);
    mkdir(path, 0755);
  }
  const unsigned long closed = MS_NOSUID | MS_NODEV | MS_NOEXEC;
  if (mount("proc", NEW_ROOT "/proc", "proc", closed, NULL) != 0) return fail("proc");
  // The settings of the kernel are those of all owners.
  static const char *const read_only[] = {NEW_ROOT "/proc/sys", NEW_ROOT "/proc/fs", NEW_ROOT "/proc/irq",
                                          NEW_ROOT "/proc/bus", NEW_ROOT "/proc/tty"};
  for (size_t i = 0; i < sizeof(read_only) / sizeof(read_only[0]); i++) {
    if (access(read_only[i], F_OK) == 0 && !bind(read_only[i], read_only[i], MS_RDONLY | closed)) return fail(read_only[i]);
  }
  if (mount("sys", NEW_ROOT "/sys", "sysfs", MS_RDONLY | closed, NULL) != 0) return fail("sys");
  if (!bind(DEVICES, NEW_ROOT "/dev", MS_RDONLY | MS_NOSUID | MS_NOEXEC)) return fail("dev");
  if (mount("pts", NEW_ROOT "/dev/pts", "devpts", MS_NOSUID | MS_NOEXEC, "newinstance,ptmxmode=0666,mode=620,gid=5") != 0) {
    return fail("pts");
  }
  if (mount("shm", NEW_ROOT "/dev/shm", "tmpfs", MS_NOSUID | MS_NODEV, "mode=1777,size=50%") != 0) return fail("shm");
  snprintf(path, sizeof(path), OWNERS "/%s/home", name);
  if (!bind(path, NEW_ROOT "/root", MS_NODEV)) return fail("home");
  snprintf(path, sizeof(path), OWNERS "/%s/tmp", name);
  if (!bind(path, NEW_ROOT "/tmp", MS_NODEV)) return fail("tmp");
  const int resolvers = open(NEW_ROOT "/etc/resolv.conf", O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
  if (resolvers >= 0) {
    close(resolvers);
    if (!bind(RESOLVERS, NEW_ROOT "/etc/resolv.conf", MS_RDONLY)) return fail("resolv.conf");
  }
  if (chdir(NEW_ROOT) != 0 || syscall(SYS_pivot_root, ".", ".") != 0 || umount2(".", MNT_DETACH) != 0 ||
      chdir("/") != 0) {
    return fail("root");
  }
  return true;
}

// Without these nothing in the system can mount, load modules, make device files, reach the disk or files by their
// number, watch other processes or switch the machine off.
void drop_rights(void) {
  static const unsigned kept[] = {CAP_CHOWN,  CAP_DAC_OVERRIDE, CAP_FOWNER,           CAP_FSETID,     CAP_KILL,
                                  CAP_SETGID, CAP_SETUID,       CAP_SETPCAP,          CAP_SETFCAP,    CAP_NET_RAW,
                                  CAP_NET_BIND_SERVICE,         CAP_SYS_CHROOT,       CAP_SYS_NICE,   CAP_IPC_OWNER,
                                  CAP_LEASE,  CAP_IPC_LOCK,     CAP_LINUX_IMMUTABLE};
  uint64_t rights = 0;
  for (size_t i = 0; i < sizeof(kept) / sizeof(kept[0]); i++) rights |= 1ull << kept[i];
  for (unsigned right = 0; right <= CAP_LAST_CAP; right++) {
    if ((rights >> right & 1) == 0) prctl(PR_CAPBSET_DROP, right, 0, 0, 0);
  }
  struct __user_cap_header_struct header = {.version = _LINUX_CAPABILITY_VERSION_3};
  struct __user_cap_data_struct data[2] = {0};
  for (int half = 0; half < 2; half++) {
    data[half].permitted = data[half].effective = (uint32_t)(rights >> (32 * half));
  }
  if (syscall(SYS_capset, &header, data) != 0) _exit(126);
}

// The first process of the space of an owner. It takes over processes whose parents ended.
static void keep(const char *name, int ready) {
  signal(SIGPIPE, SIG_IGN);
  const bool is_built = build(name);
  write(ready, is_built ? "y" : "n", 1);
  if (!is_built) _exit(1);
  drop_rights();
  for (int i = 0; i < 1024; i++) close(i);
  sigset_t signals;
  sigemptyset(&signals);
  sigaddset(&signals, SIGCHLD);
  sigprocmask(SIG_BLOCK, &signals, NULL);
  for (;;) {
    while (waitpid(-1, NULL, WNOHANG) > 0) {
    }
    sigwaitinfo(&signals, NULL);
  }
}

static bool prepare_places(const char *name) {
  char path[128];
  snprintf(path, sizeof(path), OWNERS "/%s/home", name);
  if (!make_directories(path)) return fail(path);
  snprintf(path, sizeof(path), OWNERS "/%s/tmp", name);
  if ((mkdir(path, 0) != 0 && errno != EEXIST) || chmod(path, 01777) != 0) return fail(path);
  return true;
}

Owner *owner_get(const char *name) {
  for (Owner *owner = owners; owner != NULL; owner = owner->next) {
    if (strcmp(owner->name, name) == 0) return owner;
  }
  int ready[2];
  if (!prepare_places(name) || pipe2(ready, O_CLOEXEC) != 0) return NULL;
  int descriptor = -1;
  struct clone_args arguments = {
      .flags = CLONE_NEWPID | CLONE_NEWNS | CLONE_NEWIPC | CLONE_PIDFD,
      .pidfd = (uint64_t)(uintptr_t)&descriptor,
      .exit_signal = SIGCHLD,
  };
  const pid_t keeper = (pid_t)syscall(SYS_clone3, &arguments, sizeof(arguments));
  if (keeper == 0) keep(name, ready[1]);
  close(ready[1]);
  char answer = 'n';
  if (keeper > 0) read(ready[0], &answer, 1);
  close(ready[0]);
  if (answer != 'y') {
    if (keeper < 0) note("owner: %s", strerror(errno));
    if (descriptor >= 0) close(descriptor);
    return NULL;
  }
  Owner *const owner = calloc(1, sizeof(Owner));
  if (owner == NULL) die("memory");
  snprintf(owner->name, sizeof(owner->name), "%s", name);
  owner->keeper = keeper;
  owner->descriptor = descriptor;
  owner->next = owners;
  owners = owner;
  return owner;
}

Owner *owner_of_keeper(pid_t keeper) {
  Owner *owner = owners;
  while (owner != NULL && owner->keeper != keeper) owner = owner->next;
  return owner;
}

void owner_remove(Owner *owner) {
  for (Owner **place = &owners; *place != NULL; place = &(*place)->next) {
    if (*place != owner) continue;
    *place = owner->next;
    close(owner->descriptor);
    free(owner);
    return;
  }
}
