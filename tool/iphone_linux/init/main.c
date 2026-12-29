#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <net/route.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "init.h"

// So long after the last command began, what the kernel remembers of files is given back to the phone.
#define FORGET_FILES_AFTER_MS 60000
// iOS may end the app at any time, also right after it went into the background. So what a command wrote is saved when it has
// ended and no other follows at once.
#define SAVE_AFTER_MS 200

static int port = -1;
static int epoll = -1;
static int port_mark, signal_mark;  // Only their addresses are used.

void note(const char *format, ...) {
  char line[400];
  va_list arguments;
  va_start(arguments, format);
  const int size = vsnprintf(line, sizeof(line), format, arguments);
  va_end(arguments);
  if (port >= 0) {
    send_message(FROM_NOTE, 0, line, size < (int)sizeof(line) ? (size_t)size : sizeof(line) - 1);
    return;
  }
  // The kernel shows its log to the engine.
  const int log = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
  if (log >= 0) {
    dprintf(log, "<3>init: %s\n", line);
    close(log);
  }
}

void die(const char *what) {
  note("%s: %s", what, strerror(errno));
  sync();
  // The engine sees that nobody asked for this.
  reboot(RB_AUTOBOOT);
  _exit(1);
}

void send_bytes(const void *bytes, size_t size) {
  const uint8_t *at = bytes;
  while (size > 0) {
    const ssize_t written = write(port, at, size);
    if (written < 0 && errno == EINTR) continue;
    if (written <= 0) return;
    at += written;
    size -= (size_t)written;
  }
}

void send_message(uint32_t kind, uint32_t command, const void *bytes, size_t size) {
  uint8_t small[512];
  const MessageHead head = {.size = (uint32_t)size, .kind = kind, .command = command};
  if (size <= sizeof(small) - sizeof(head)) {
    memcpy(small, &head, sizeof(head));
    if (size > 0) memcpy(small + sizeof(head), bytes, size);
    send_bytes(small, sizeof(head) + size);
    return;
  }
  send_bytes(&head, sizeof(head));
  send_bytes(bytes, size);
}

void watch(int descriptor, uint32_t events, void *who) {
  struct epoll_event event = {.events = events, .data.ptr = who};
  if (epoll_ctl(epoll, EPOLL_CTL_ADD, descriptor, &event) != 0) note("epoll: %s", strerror(errno));
}

void change_watch(int descriptor, uint32_t events, void *who) {
  struct epoll_event event = {.events = events, .data.ptr = who};
  epoll_ctl(epoll, EPOLL_CTL_MOD, descriptor, &event);
}

void stop_watching(int descriptor) { epoll_ctl(epoll, EPOLL_CTL_DEL, descriptor, NULL); }

bool write_file(const char *path, const char *text) {
  const int file = open(path, O_WRONLY | O_CLOEXEC);
  if (file < 0) return false;
  const size_t size = strlen(text);
  const bool is_written = write(file, text, size) == (ssize_t)size;
  close(file);
  return is_written;
}

void set_clock(uint64_t realtime_ns) {
  struct timespec now;
  clock_gettime(CLOCK_REALTIME, &now);
  const int64_t difference = (int64_t)(realtime_ns - ((uint64_t)now.tv_sec * 1000000000ull + (uint64_t)now.tv_nsec));
  if (difference > -20000000 && difference < 20000000) return;
  now.tv_sec = (time_t)(realtime_ns / 1000000000ull);
  now.tv_nsec = (long)(realtime_ns % 1000000000ull);
  clock_settime(CLOCK_REALTIME, &now);
}

// --- The start ---

static void must_mount(const char *what, const char *where, const char *type, unsigned long flags, const char *data) {
  mkdir(where, 0755);
  if (mount(what, where, type, flags, data) != 0) die(where);
}

static void mount_basics(void) {
  // Namespaces of owners exchange their root, which is only possible when it is not the very first file system.
  mkdir("/mnt", 0755);
  if (mount("/", "/mnt", NULL, MS_BIND, NULL) != 0 || chdir("/mnt") != 0 ||
      mount(".", "/", NULL, MS_MOVE, NULL) != 0 || chroot(".") != 0) {
    die("root");
  }
  must_mount("dev", "/dev", "devtmpfs", 0, NULL);
  must_mount("proc", "/proc", "proc", 0, NULL);
  must_mount("sys", "/sys", "sysfs", 0, NULL);
  must_mount("groups", GROUPS, "cgroup2", 0, NULL);
  must_mount("run", "/run", "tmpfs", 0, "mode=755");
  mkdir(DISK, 0755);
  // The directories of the phone, each under the name of the command that it belongs to.
  must_mount("files", "/host", "9p", MS_NOSUID | MS_NODEV,
             "trans=virtio,version=9p2000.L,msize=262144,access=any,cache=mmap");
}

static void set_kernel(void) {
  // For those that go on: what they write should not stay in memory for long.
  write_file("/proc/sys/vm/dirty_writeback_centisecs", "50");
  write_file("/proc/sys/vm/dirty_expire_centisecs", "100");
  write_file("/proc/sys/kernel/printk", "4 4 1 4");
  write_file("/proc/sys/fs/inotify/max_user_watches", "65536");
  write_file(GROUPS "/cgroup.subtree_control", "+pids");
  // When memory ends, a command has to go and not the one that starts them.
  write_file("/proc/self/oom_score_adj", "-1000");
  sethostname("localhost", 9);
}

static void open_port(void) {
  for (int tries = 0; tries < 2500; tries++) {
    port = open("/dev/vport3p0", O_RDWR | O_CLOEXEC);
    if (port < 0) port = open("/dev/vport0p0", O_RDWR | O_CLOEXEC);
    if (port >= 0) return;
    // The driver adds it a moment after its start.
    usleep(2000);
  }
  die("port");
}

static void set_address(int socket_, struct ifreq *request, unsigned long what, const char *address) {
  struct sockaddr_in *const place = (struct sockaddr_in *)&request->ifr_addr;
  *place = (struct sockaddr_in){.sin_family = AF_INET, .sin_addr.s_addr = inet_addr(address)};
  if (ioctl(socket_, what, request) != 0) note("network: %s", strerror(errno));
}

static void bring_up(int socket_, const char *name) {
  struct ifreq request = {0};
  strcpy(request.ifr_name, name);
  if (ioctl(socket_, SIOCGIFFLAGS, &request) != 0) return;
  request.ifr_flags |= IFF_UP | IFF_RUNNING;
  ioctl(socket_, SIOCSIFFLAGS, &request);
}

static void start_network(void) {
  const int socket_ = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (socket_ < 0) die("socket");
  bring_up(socket_, "lo");
  struct ifreq request = {0};
  strcpy(request.ifr_name, "eth0");
  if (ioctl(socket_, SIOCGIFFLAGS, &request) == 0) {
    set_address(socket_, &request, SIOCSIFADDR, "10.0.2.15");
    set_address(socket_, &request, SIOCSIFNETMASK, "255.255.255.0");
    bring_up(socket_, "eth0");
    struct rtentry route = {.rt_flags = RTF_UP | RTF_GATEWAY};
    ((struct sockaddr_in *)&route.rt_gateway)->sin_family = AF_INET;
    ((struct sockaddr_in *)&route.rt_gateway)->sin_addr.s_addr = inet_addr("10.0.2.2");
    ((struct sockaddr_in *)&route.rt_dst)->sin_family = AF_INET;
    ((struct sockaddr_in *)&route.rt_genmask)->sin_family = AF_INET;
    if (ioctl(socket_, SIOCADDRT, &route) != 0) note("route: %s", strerror(errno));
  }
  close(socket_);
}

// --- The conversation ---

static void shut_down(void) {
  end_owner(NULL);
  sync();
  disk_unmount();
  reboot(RB_POWER_OFF);
}

static void handle(const MessageHead *head, const uint8_t *body) {
  switch (head->kind) {
    case TO_RUN: command_run(head->command, body, head->size); break;
    case TO_INSTALL: command_install(head->command, body, head->size); break;
    case TO_INPUT: command_input(head->command, body, head->size); break;
    case TO_CLOSE_INPUT: command_close_input(head->command); break;
    case TO_RESIZE: {
      uint16_t size[2];
      memcpy(size, body, sizeof(size));
      command_resize(head->command, size[0], size[1]);
      break;
    }
    case TO_SIGNAL: {
      int32_t signal;
      memcpy(&signal, body, sizeof(signal));
      command_signal(head->command, signal);
      break;
    }
    case TO_FORGET: {
      end_owner((const char *)body);
      char path[128];
      snprintf(path, sizeof(path), OWNERS "/%s", (const char *)body);
      throw_away(path);
      empty_trash();
      break;
    }
    case TO_SHUT_DOWN: shut_down(); break;
    default: break;
  }
}

static void read_port(void) {
  static uint8_t *bytes;
  static size_t count, room;
  if (room - count < 64 * 1024) {
    room = count + 128 * 1024;
    bytes = realloc(bytes, room);
    if (bytes == NULL) die("memory");
  }
  const ssize_t got = read(port, bytes + count, room - count);
  if (got <= 0) return;
  count += (size_t)got;
  size_t at = 0;
  while (count - at >= sizeof(MessageHead)) {
    MessageHead head;
    memcpy(&head, bytes + at, sizeof(head));
    if (head.size > PROTOCOL_LARGEST) die("protocol");
    if (count - at - sizeof(head) < head.size) break;
    handle(&head, bytes + at + sizeof(head));
    at += sizeof(head) + head.size;
  }
  memmove(bytes, bytes + at, count - at);
  count -= at;
}

int main(void) {
  clearenv();
  umask(022);
  mount_basics();
  set_kernel();
  start_network();
  epoll = epoll_create1(EPOLL_CLOEXEC);
  sigset_t signals;
  sigemptyset(&signals);
  sigaddset(&signals, SIGCHLD);
  sigaddset(&signals, SIGPIPE);
  sigprocmask(SIG_BLOCK, &signals, NULL);
  sigdelset(&signals, SIGPIPE);
  const int children = signalfd(-1, &signals, SFD_CLOEXEC | SFD_NONBLOCK);
  if (epoll < 0 || children < 0) die("epoll");
  commands_init();
  char version[64] = "";
  if (disk_mount()) read_version(version, sizeof(version));
  owners_init();
  open_port();
  watch(port, EPOLLIN, &port_mark);
  watch(children, EPOLLIN, &signal_mark);
  send_message(FROM_READY, 0, version, strlen(version));
  empty_trash();

  bool remembers_files = false, is_unsaved = false;
  for (;;) {
    struct epoll_event events[16];
    const int count = epoll_wait(epoll, events, 16,
                                 is_unsaved        ? SAVE_AFTER_MS
                                 : remembers_files ? FORGET_FILES_AFTER_MS
                                                   : -1);
    if (count == 0 && is_unsaved) {
      disk_save();
      is_unsaved = false;
    } else if (count == 0) {
      write_file("/proc/sys/vm/drop_caches", "1");
      remembers_files = false;
    }
    if (count > 0) remembers_files = true;
    // Output comes before ends, and ends before new orders that may name the same command.
    bool has_children = false, has_orders = false;
    for (int i = 0; i < count; i++) {
      if (events[i].data.ptr == &port_mark) {
        has_orders = true;
      } else if (events[i].data.ptr == &signal_mark) {
        has_children = true;
      } else {
        command_event(events[i].data.ptr, events[i].events);
      }
    }
    if (has_children) {
      struct signalfd_siginfo ignored;
      while (read(children, &ignored, sizeof(ignored)) > 0) {
      }
      if (reap()) is_unsaved = true;
    }
    if (has_orders) read_port();
  }
}
