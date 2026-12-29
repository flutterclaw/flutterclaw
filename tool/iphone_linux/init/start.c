// How a command begins: its streams, its group, the place of its owner, and the program.
#include <errno.h>
#include <fcntl.h>
#include <linux/mount.h>
#include <linux/sched.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include "commands.h"

#define MOST_PROCESSES "1024"

static void complain(const char *format, const char *name) {
  dprintf(2, format, name, strerror(errno));
  dprintf(2, "\n");
}

static void enter_owner(uint32_t id, const Plan *plan, const Owner *owner) {
  int trees[64];
  char path[64];
  for (uint32_t i = 0; i < plan->mounts; i++) {
    snprintf(path, sizeof(path), "/host/%u.%u", id, i);
    trees[i] = (int)syscall(SYS_open_tree, AT_FDCWD, path, OPEN_TREE_CLONE | OPEN_TREE_CLOEXEC);
    struct mount_attr attributes = {.attr_set = MOUNT_ATTR_NOSUID | MOUNT_ATTR_NODEV |
                                                (plan->places[i][0] == 'r' ? MOUNT_ATTR_RDONLY : 0)};
    if (trees[i] < 0 || syscall(SYS_mount_setattr, trees[i], "", AT_EMPTY_PATH, &attributes, sizeof(attributes)) != 0) {
      complain("%s: %s", plan->places[i] + 1);
      _exit(126);
    }
  }
  if (setns(owner->descriptor, CLONE_NEWNS | CLONE_NEWIPC) != 0) {
    complain("%s: %s", "namespaces");
    _exit(126);
  }
  if (plan->mounts == 0) return;
  if (unshare(CLONE_NEWNS) != 0 || mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0) {
    complain("%s: %s", "namespaces");
    _exit(126);
  }
  for (uint32_t i = 0; i < plan->mounts; i++) {
    const char *const place = plan->places[i] + 1;
    if (!make_directories(place) ||
        syscall(SYS_move_mount, trees[i], "", AT_FDCWD, place, MOVE_MOUNT_F_EMPTY_PATH) != 0) {
      complain("%s: %s", place);
      _exit(126);
    }
    close(trees[i]);
  }
}

void set_defaults(void) {
  for (int number = 1; number < 65; number++) signal(number, SIG_DFL);
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);
  const struct rlimit no_dumps = {0, 0};
  setrlimit(RLIMIT_CORE, &no_dumps);
  const struct rlimit files = {4096, 65536};
  setrlimit(RLIMIT_NOFILE, &files);
}

static void run_program(uint32_t id, const Plan *plan, const Owner *owner, int input, int output, bool is_terminal) {
  // Before the rest, so that it can say what fails.
  setsid();
  dup2(output, 1);
  dup2(output, 2);
  dup2(input, 0);
  enter_owner(id, plan, owner);
  if (is_terminal) ioctl(0, TIOCSCTTY, 0);
  write_file("/proc/self/oom_score_adj", "0");
  set_defaults();
  drop_rights();
  if (chdir(plan->directory[0] == 0 ? "/root" : plan->directory) != 0) {
    complain("cd: %s: %s", plan->directory);
    _exit(126);
  }
  environ = plan->environment;
  execvp(plan->arguments[0], plan->arguments);
  const int code = errno == ENOENT ? 127 : 126;
  complain("%s: %s", plan->arguments[0]);
  _exit(code);
}

bool open_streams(Command *command, const Owner *owner, const RunHead *head, int inner[2]) {
  if (head->columns == 0) {
    int in[2] = {-1, -1}, out[2] = {-1, -1};
    if (pipe2(in, O_CLOEXEC) != 0 || pipe2(out, O_CLOEXEC) != 0) return false;
    fcntl(in[1], F_SETFL, O_NONBLOCK);
    fcntl(out[0], F_SETFL, O_NONBLOCK);
    fcntl(out[0], F_SETPIPE_SZ, 256 * 1024);
    command->input = in[1];
    command->output = out[0];
    inner[0] = in[0];
    inner[1] = out[1];
    return true;
  }
  char path[64];
  // The terminals of the owner, so that it finds its own under /dev/pts.
  snprintf(path, sizeof(path), "/proc/%d/root/dev/pts/ptmx", owner->keeper);
  const int outer = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
  const int unlocked = 0;
  if (outer < 0 || ioctl(outer, TIOCSPTLCK, &unlocked) != 0) return false;
  const int terminal = ioctl(outer, TIOCGPTPEER, O_RDWR | O_NOCTTY | O_CLOEXEC);
  if (terminal < 0) return false;
  command->is_terminal = true;
  command->output = command->input = outer;
  inner[0] = inner[1] = terminal;
  command_resize(command->id, head->columns, head->rows);
  return true;
}

bool make_group(Command *command) {
  char path[64];
  group_path(path, sizeof(path), command->id, "");
  if (mkdir(path, 0755) != 0) return false;
  group_path(path, sizeof(path), command->id, "pids.max");
  write_file(path, MOST_PROCESSES);
  group_path(path, sizeof(path), command->id, "cgroup.events");
  command->group = open(path, O_RDONLY | O_CLOEXEC);
  if (command->group < 0) return false;
  // It only tells about changes after it was read.
  is_group_empty(command);
  watch(command->group, EPOLLPRI, &command->watched[ROLE_GROUP]);
  return true;
}

pid_t fork_into(const Command *command, const Owner *owner) {
  char path[64];
  group_path(path, sizeof(path), command->id, "");
  // The space of processes that this one is in.
  static int own_processes = -1;
  if (own_processes < 0) own_processes = open("/proc/self/ns/pid", O_RDONLY | O_CLOEXEC);
  if (own_processes < 0) die("namespaces");
  const int group = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (group < 0 || (owner != NULL && setns(owner->descriptor, CLONE_NEWPID) != 0)) {
    close(group);
    return -1;
  }
  struct clone_args arguments = {
      .flags = CLONE_INTO_CGROUP, .exit_signal = SIGCHLD, .cgroup = (uint64_t)group};
  const pid_t process = (pid_t)syscall(SYS_clone3, &arguments, sizeof(arguments));
  if (process == 0) return 0;
  const int error = errno;
  close(group);
  if (owner != NULL && setns(own_processes, CLONE_NEWPID) != 0) die("namespaces");
  errno = error;
  return process;
}

void refuse(uint32_t id, const char *what) {
  char line[200];
  const int size = snprintf(line, sizeof(line), "%s: %s\n", what, strerror(errno));
  const int32_t code = 126;
  send_message(FROM_OUTPUT, id, line, (size_t)size);
  send_message(FROM_ENDED, id, &code, sizeof(code));
  send_message(FROM_GONE, id, NULL, 0);
}

const char *next_text(const char **at, const char *end) {
  const char *const text = *at;
  if (text >= end) die("protocol");
  *at += strnlen(text, (size_t)(end - text)) + 1;
  return text;
}

// What a program finds in its environment. Later ones win, so what was asked for replaces these.
char **make_environment(const char **at, const char *end, const RunHead *head) {
  static char *const defaults[] = {
      "HOME=/root", "USER=root", "LOGNAME=root", "SHELL=/bin/bash",
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
      "LANG=C.UTF-8", "TMPDIR=/tmp", "TZ=UTC0", "TERM=dumb"};
  enum { DEFAULTS = sizeof(defaults) / sizeof(defaults[0]) };
  char **const all = calloc(DEFAULTS + head->environment + 1, sizeof(char *));
  if (all == NULL) die("memory");
  uint32_t count = 0;
  for (; count < DEFAULTS; count++) all[count] = defaults[count];
  if (head->columns != 0) all[DEFAULTS - 1] = "TERM=xterm-256color";
  for (uint32_t i = 0; i < head->environment; i++) {
    char *const text = (char *)(uintptr_t)next_text(at, end);
    const size_t name = strcspn(text, "=") + 1;
    uint32_t place = 0;
    while (place < count && strncmp(all[place], text, name) != 0) place++;
    all[place] = text;
    if (place == count) count++;
  }
  return all;
}

bool begin(Command *command, const Plan *plan, const RunHead *head) {
  Owner *const owner = owner_get(plan->owner);
  int inner[2] = {-1, -1};
  if (owner == NULL) return false;
  const bool is_new = command->group < 0;
  if (is_new && (!make_group(command) || !open_streams(command, owner, head, inner))) return false;
  if (!is_new) {
    // The second step of an installation says its words where the first did.
    inner[0] = open("/dev/null", O_RDONLY | O_CLOEXEC);
    inner[1] = command->held;
    command->held = -1;
  }
  const pid_t process = fork_into(command, owner);
  if (process == 0) run_program(command->id, plan, owner, inner[0], inner[1], command->is_terminal);
  const int error = errno;
  close(inner[0]);
  if (inner[1] != inner[0]) close(inner[1]);
  errno = error;
  if (process < 0) return false;
  command->process = process;
  if (is_new) {
    watch(command->output, EPOLLIN, &command->watched[ROLE_OUTPUT]);
    if (!command->is_terminal) watch(command->input, 0, &command->watched[ROLE_INPUT]);
  }
  return true;
}

void give_up(Command *command, const char *what) {
  const uint32_t id = command->id;
  const int error = errno;
  char path[64];
  close_if_open(&command->held);
  close_if_open(&command->output);
  if (!command->is_terminal) close_if_open(&command->input);
  close_if_open(&command->group);
  group_path(path, sizeof(path), id, "");
  rmdir(path);
  command->id = 0;
  errno = error;
  refuse(id, what);
}

void command_run(uint32_t id, const uint8_t *body, size_t size) {
  RunHead head;
  if (size < sizeof(head)) die("protocol");
  memcpy(&head, body, sizeof(head));
  set_clock(head.realtime_ns);
  const char *at = (const char *)body + sizeof(head), *const end_ = (const char *)body + size;
  Plan plan = {.mounts = head.mounts};
  plan.owner = next_text(&at, end_);
  plan.directory = next_text(&at, end_);
  const char *places[64];
  if (head.mounts > 64) die("protocol");
  for (uint32_t i = 0; i < head.mounts; i++) places[i] = next_text(&at, end_);
  plan.places = places;
  plan.arguments = calloc(head.arguments + 1, sizeof(char *));
  if (plan.arguments == NULL) die("memory");
  for (uint32_t i = 0; i < head.arguments; i++) plan.arguments[i] = (char *)(uintptr_t)next_text(&at, end_);
  plan.environment = make_environment(&at, end_, &head);
  Command *const command = new_command(id, plan.owner);
  if (command == NULL) {
    errno = EAGAIN;
    refuse(id, "Too many commands");
  } else if (!begin(command, &plan, &head)) {
    give_up(command, "The command cannot start");
  }
  free(plan.arguments);
  free(plan.environment);
}
