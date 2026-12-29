// Commands: how they begin, what goes in and out, and how one knows that they are over.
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
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#include "init.h"

#define MAX_COMMANDS 256
#define MOST_PROCESSES "1024"
#define INSTALLER "+installer"
// One write to the port carries at most this much.
#define PART (32 * 1024)

enum { ROLE_OUTPUT, ROLE_INPUT, ROLE_GROUP, ROLE_COUNT };
enum { STEP_NONE, STEP_UNPACK, STEP_PACKAGES };

typedef struct Command Command;
typedef struct {
  Command *command;
  int role;
} Watched;

struct Command {
  uint32_t id;  // 0 is a free place.
  char owner[80];
  pid_t process;
  bool has_ended, is_terminal, closes_input, waits_for_room;
  int output, input;  // For a terminal both are its other end.
  int group;          // Its cgroup.events.
  uint8_t *waiting;   // Input that the command has not taken.
  size_t waiting_start, waiting_count, waiting_room;
  uint32_t taken;
  char last_input;
  // For an installation.
  int step;
  int held;  // The end of its output for the second step.
  char *texts;
  size_t texts_size;
  Watched watched[ROLE_COUNT];
};

static Command commands[MAX_COMMANDS];
static int own_processes = -1;  // The space of processes that this one is in.

void commands_init(void) {
  own_processes = open("/proc/self/ns/pid", O_RDONLY | O_CLOEXEC);
  if (own_processes < 0) die("namespaces");
  for (int i = 0; i < MAX_COMMANDS; i++) {
    for (int role = 0; role < ROLE_COUNT; role++) commands[i].watched[role] = (Watched){&commands[i], role};
  }
}

static Command *find(uint32_t id) {
  for (int i = 0; i < MAX_COMMANDS; i++) {
    if (id != 0 && commands[i].id == id) return &commands[i];
  }
  return NULL;
}

static void close_if_open(int *descriptor) {
  if (*descriptor >= 0) close(*descriptor);
  *descriptor = -1;
}

static void group_path(char *path, size_t room, uint32_t id, const char *file) {
  snprintf(path, room, GROUPS "/%u/%s", id, file);
}

// --- Output and ends ---

// Returns false when there was nothing.
static bool pass_output(Command *command) {
  static uint8_t bytes[sizeof(MessageHead) + PART];
  const ssize_t got = read(command->output, bytes + sizeof(MessageHead), PART - sizeof(MessageHead));
  if (got <= 0) {
    // Everybody has closed it.
    if (got == 0 || (errno != EAGAIN && errno != EINTR)) {
      if (!command->is_terminal) close_if_open(&command->output);
      if (command->is_terminal && command->output >= 0) change_watch(command->output, 0, &command->watched[ROLE_OUTPUT]);
    }
    return false;
  }
  // What a process says that outlived its command goes nowhere, but it does not break its pipe.
  if (!command->has_ended) {
    const MessageHead head = {.size = (uint32_t)got, .kind = FROM_OUTPUT, .command = command->id};
    memcpy(bytes, &head, sizeof(head));
    send_bytes(bytes, sizeof(head) + (size_t)got);
  }
  return true;
}

static bool is_group_empty(Command *command) {
  char text[128];
  const ssize_t size = pread(command->group, text, sizeof(text) - 1, 0);
  if (size <= 0) return true;
  text[size] = 0;
  return strstr(text, "populated 0") != NULL;
}

static void forget_command(Command *command) {
  char path[64];
  close_if_open(&command->output);
  if (!command->is_terminal) close_if_open(&command->input);
  close_if_open(&command->group);
  group_path(path, sizeof(path), command->id, "");
  if (rmdir(path) != 0) note("group %u: %s", command->id, strerror(errno));
  free(command->waiting);
  free(command->texts);
  const uint32_t id = command->id;
  command->id = 0;
  send_message(FROM_GONE, id, NULL, 0);
}

static void end(Command *command, int code) {
  close_if_open(&command->held);
  // All that was written before the end, but not what others go on writing.
  int left = 0;
  if (command->output >= 0 && !command->is_terminal) ioctl(command->output, FIONREAD, &left);
  if (command->is_terminal) left = 512 * 1024;
  while (left > 0 && command->output >= 0) {
    int before = left;
    if (!pass_output(command)) break;
    left = before - (PART - (int)sizeof(MessageHead));
  }
  command->has_ended = true;
  command->process = 0;
  const int32_t number = code;
  send_message(FROM_ENDED, command->id, &number, sizeof(number));
}

static bool begin_packages(Command *command);

static void step_on(Command *command, int code) {
  if (command->step == STEP_UNPACK && code == 0) {
    command->step = STEP_PACKAGES;
    if (command->texts_size > strlen(command->texts) + 1) {
      if (begin_packages(command)) return;
      code = 1;
    }
  }
  if (command->step == STEP_PACKAGES) {
    end_owner(INSTALLER);
    throw_away(OWNERS "/" INSTALLER);
    empty_trash();
    if (code == 0 && !write_version(command->texts)) code = 1;
    if (code == 0) send_message(FROM_INSTALLED, 0, command->texts, strlen(command->texts));
  }
  end(command, code);
}

static void process_ended(pid_t process, int status) {
  const int code = WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
  for (int i = 0; i < MAX_COMMANDS; i++) {
    Command *const command = &commands[i];
    if (command->id == 0 || command->process != process) continue;
    if (command->step != STEP_NONE) {
      step_on(command, code);
    } else {
      end(command, code);
    }
    if (command->has_ended && is_group_empty(command)) forget_command(command);
    return;
  }
  Owner *const owner = owner_of_keeper(process);
  if (owner != NULL) owner_remove(owner);
  if (owner == NULL) cleaner_ended(process);
}

void reap(void) {
  int status;
  pid_t process;
  while ((process = waitpid(-1, &status, WNOHANG)) > 0) process_ended(process, status);
}

uint32_t commands_alive(void) {
  uint32_t count = 0;
  for (int i = 0; i < MAX_COMMANDS; i++) count += commands[i].id != 0;
  return count;
}

// --- Input ---

static void tell_taken(Command *command, bool is_all) {
  if (command->taken == 0 || (command->taken < PROTOCOL_CREDIT / 4 && !is_all)) return;
  const uint32_t taken = command->taken;
  command->taken = 0;
  send_message(FROM_TAKEN, command->id, &taken, sizeof(taken));
}

static void pass_input(Command *command) {
  while (command->waiting_count > 0) {
    ssize_t written = (ssize_t)command->waiting_count;
    if (command->input >= 0) {
      written = write(command->input, command->waiting + command->waiting_start, command->waiting_count);
      if (written < 0 && errno == EINTR) continue;
      if (written < 0 && errno == EAGAIN) {
        if (!command->waits_for_room) {
          change_watch(command->input, EPOLLOUT | (command->is_terminal ? EPOLLIN : 0),
                       &command->watched[command->is_terminal ? ROLE_OUTPUT : ROLE_INPUT]);
        }
        command->waits_for_room = true;
        tell_taken(command, true);
        return;
      }
      // The command has closed its input. The rest is for nobody.
      if (written < 0) {
        if (!command->is_terminal) close_if_open(&command->input);
        written = (ssize_t)command->waiting_count;
      }
    }
    command->last_input = (char)command->waiting[command->waiting_start + (size_t)written - 1];
    command->waiting_start += (size_t)written;
    command->waiting_count -= (size_t)written;
    command->taken += (uint32_t)written;
  }
  command->waiting_start = 0;
  if (command->waits_for_room) {
    command->waits_for_room = false;
    change_watch(command->input, command->is_terminal ? EPOLLIN : 0,
                 &command->watched[command->is_terminal ? ROLE_OUTPUT : ROLE_INPUT]);
  }
  tell_taken(command, true);
  if (!command->closes_input) return;
  command->closes_input = false;
  if (!command->is_terminal) {
    close_if_open(&command->input);
  } else if (command->output >= 0) {
    // In a line that has begun, the first "end of file" only hands over the line.
    const bool is_in_line = command->last_input != 0 && command->last_input != '\n' && command->last_input != '\r';
    write(command->output, "\x04\x04", is_in_line ? 2 : 1);
  }
}

void command_input(uint32_t id, const uint8_t *bytes, size_t count) {
  Command *const command = find(id);
  if (command == NULL || command->has_ended || count == 0) return;
  const size_t end_ = command->waiting_start + command->waiting_count;
  if (end_ + count > command->waiting_room) {
    if (command->waiting_start > 0) {
      memmove(command->waiting, command->waiting + command->waiting_start, command->waiting_count);
      command->waiting_start = 0;
    }
    if (command->waiting_count + count > command->waiting_room) {
      command->waiting_room = command->waiting_count + count;
      command->waiting = realloc(command->waiting, command->waiting_room);
      if (command->waiting == NULL) die("memory");
    }
  }
  memcpy(command->waiting + command->waiting_start + command->waiting_count, bytes, count);
  command->waiting_count += count;
  if (!command->waits_for_room) pass_input(command);
}

void command_close_input(uint32_t id) {
  Command *const command = find(id);
  if (command == NULL || command->has_ended) return;
  command->closes_input = true;
  if (!command->waits_for_room) pass_input(command);
}

void command_event(void *who, uint32_t events) {
  Command *const command = ((Watched *)who)->command;
  if (command->id == 0) return;
  switch (((Watched *)who)->role) {
    case ROLE_OUTPUT:
      if ((events & EPOLLOUT) != 0) pass_input(command);
      if (command->output >= 0 && (events & (EPOLLIN | EPOLLHUP | EPOLLERR)) != 0) pass_output(command);
      break;
    case ROLE_INPUT: pass_input(command); break;
    default:
      if (is_group_empty(command) && command->has_ended) forget_command(command);
  }
}

void command_resize(uint32_t id, uint16_t columns, uint16_t rows) {
  Command *const command = find(id);
  if (command == NULL || !command->is_terminal || command->output < 0) return;
  const struct winsize size = {.ws_row = rows, .ws_col = columns};
  ioctl(command->output, TIOCSWINSZ, &size);
}

static void signal_group(uint32_t id, int number) {
  char path[64];
  if (number == SIGKILL) {
    // At once, so that none can have a child in between.
    group_path(path, sizeof(path), id, "cgroup.kill");
    write_file(path, "1");
    return;
  }
  group_path(path, sizeof(path), id, "cgroup.procs");
  FILE *const processes = fopen(path, "re");
  int process;
  while (processes != NULL && fscanf(processes, "%d", &process) == 1) {
    if (process > 0) kill(process, number);
  }
  if (processes != NULL) fclose(processes);
}

void command_signal(uint32_t id, int number) {
  if (find(id) != NULL) signal_group(id, number);
}

static bool is_of(const char *owner, const char *name) { return name == NULL || strcmp(owner, name) == 0; }

// Whether a process of an owner still has to be collected. Kills its keeper, and with that all in its space.
static bool has_processes(const char *name) {
  bool has_any = false;
  for (int i = 0; i < MAX_COMMANDS; i++) {
    has_any = has_any || (commands[i].id != 0 && commands[i].process != 0 && is_of(commands[i].owner, name));
  }
  for (Owner *owner = owners_first(); owner != NULL; owner = owner->next) {
    if (!is_of(owner->name, name)) continue;
    kill(owner->keeper, SIGKILL);
    has_any = true;
  }
  return has_any;
}

void end_owner(const char *name) {
  for (int i = 0; i < MAX_COMMANDS; i++) {
    if (commands[i].id != 0 && is_of(commands[i].owner, name)) signal_group(commands[i].id, SIGKILL);
  }
  while (has_processes(name)) {
    int status;
    const pid_t process = waitpid(-1, &status, 0);
    if (process > 0) process_ended(process, status);
    if (process < 0 && errno != EINTR) return;
  }
}

// --- The beginning ---

typedef struct {
  const char *owner, *directory;
  uint32_t mounts;
  const char **places;  // "r" or "w" and the path.
  char **arguments, **environment;
} Plan;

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

static void set_defaults(void) {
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

// Opens the pipes or the terminal. The ends of the command come back in `inner`.
static bool open_streams(Command *command, const Owner *owner, const RunHead *head, int inner[2]) {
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

static bool make_group(Command *command) {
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

// Starts a process in the group of the command and the space of the owner. Returns as fork() does.
static pid_t fork_into(const Command *command, const Owner *owner) {
  char path[64];
  group_path(path, sizeof(path), command->id, "");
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

static Command *new_command(uint32_t id, const char *owner) {
  for (int i = 0; i < MAX_COMMANDS; i++) {
    Command *const command = &commands[i];
    if (command->id != 0) continue;
    Watched watched[ROLE_COUNT];
    memcpy(watched, command->watched, sizeof(watched));
    *command = (Command){.id = id, .output = -1, .input = -1, .group = -1, .held = -1};
    memcpy(command->watched, watched, sizeof(watched));
    snprintf(command->owner, sizeof(command->owner), "%s", owner);
    return command;
  }
  return NULL;
}

// Tells the reason as if the command had said it.
static void refuse(uint32_t id, const char *what) {
  char line[200];
  const int size = snprintf(line, sizeof(line), "%s: %s\n", what, strerror(errno));
  const int32_t code = 126;
  send_message(FROM_OUTPUT, id, line, (size_t)size);
  send_message(FROM_ENDED, id, &code, sizeof(code));
  send_message(FROM_GONE, id, NULL, 0);
}

static const char *next_text(const char **at, const char *end) {
  const char *const text = *at;
  if (text >= end) die("protocol");
  *at += strnlen(text, (size_t)(end - text)) + 1;
  return text;
}

// What a program finds in its environment. Later ones win, so what was asked for replaces these.
static char **make_environment(const char **at, const char *end, const RunHead *head) {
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

static bool begin(Command *command, const Plan *plan, const RunHead *head) {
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

static void give_up(Command *command, const char *what) {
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

// --- Installing ---

// First everything goes that is there; then a process of its own fills the disk while others are not served.
void command_install(uint32_t id, const uint8_t *body, size_t size) {
  uint64_t realtime_ns;
  if (size < sizeof(realtime_ns)) die("protocol");
  memcpy(&realtime_ns, body, sizeof(realtime_ns));
  body += sizeof(realtime_ns);
  size -= sizeof(realtime_ns);
  set_clock(realtime_ns);
  end_owner(NULL);
  disk_unmount();
  Command *const command = new_command(id, INSTALLER);
  if (command == NULL) {
    errno = EAGAIN;
    refuse(id, "Too many commands");
    return;
  }
  command->step = STEP_UNPACK;
  command->texts = malloc(size + 1);
  if (command->texts == NULL) die("memory");
  memcpy(command->texts, body, size);
  command->texts[size] = 0;
  command->texts_size = size;
  const RunHead head = {0};
  int inner[2];
  if (!make_group(command) || !open_streams(command, NULL, &head, inner)) {
    give_up(command, "The installation cannot start");
    return;
  }
  const pid_t process = fork_into(command, NULL);
  if (process == 0) {
    dup2(inner[0], 0);
    dup2(inner[1], 1);
    // The other ends of its own streams, without which it never saw the end of the archive.
    close(command->input);
    close(command->output);
    set_defaults();
    dprintf(1, "Preparing the disk\n");
    if (!disk_format() || mkdir(SYSTEM, 0755) != 0) _exit(1);
    dprintf(1, "Unpacking Alpine Linux\n");
    _exit(unpack(0, SYSTEM) ? 0 : 1);
  }
  close(inner[0]);
  command->held = inner[1];
  if (process < 0) {
    give_up(command, "The installation cannot start");
    return;
  }
  command->process = process;
  watch(command->output, EPOLLIN, &command->watched[ROLE_OUTPUT]);
  watch(command->input, 0, &command->watched[ROLE_INPUT]);
}

static bool begin_packages(Command *command) {
  const char *const end_ = command->texts + command->texts_size;
  uint32_t count = 0;
  for (const char *at = command->texts; at < end_; at += strlen(at) + 1) count++;
  static char *const start[] = {"apk", "add", "--no-cache", "--no-interactive", "--no-progress"};
  enum { START = sizeof(start) / sizeof(start[0]) };
  char **const arguments = calloc(START + count + 1, sizeof(char *));
  if (arguments == NULL) die("memory");
  memcpy(arguments, start, sizeof(start));
  uint32_t used = START;
  const char *at = command->texts;
  for (next_text(&at, end_); at < end_;) arguments[used++] = (char *)(uintptr_t)next_text(&at, end_);
  const RunHead head = {0};
  const char *nothing = "";
  char **const environment = make_environment(&nothing, nothing, &head);
  const Plan plan = {.owner = INSTALLER, .directory = "/", .arguments = arguments, .environment = environment};
  const bool has_begun = begin(command, &plan, &head);
  free(arguments);
  free(environment);
  return has_begun;
}
