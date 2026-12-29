// Commands: how they begin, what goes in and out, and how one knows that they are over.
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <unistd.h>

#include "commands.h"

#define MAX_COMMANDS 256
// One write to the port carries at most this much.
#define PART (32 * 1024)

static Command commands[MAX_COMMANDS];

void commands_init(void) {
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

Command *new_command(uint32_t id, const char *owner) {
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

void close_if_open(int *descriptor) {
  if (*descriptor >= 0) close(*descriptor);
  *descriptor = -1;
}

void group_path(char *path, size_t room, uint32_t id, const char *file) {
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
      // A terminal stays, since the command may open it again and typing still belongs to it. It is read at the end.
      if (command->is_terminal) {
        stop_watching(command->output);
      } else {
        close_if_open(&command->output);
      }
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

bool is_group_empty(Command *command) {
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
  const bool is_known = command->is_gone;
  command->id = 0;
  if (!is_known) send_message(FROM_GONE, id, NULL, 0);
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
  command->is_gone = is_group_empty(command);
  const EndBody body = {.code = code, .is_gone = command->is_gone};
  send_message(FROM_ENDED, command->id, &body, sizeof(body));
}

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

// Whether it was the process of a command.
static bool process_ended(pid_t process, int status) {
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
    return true;
  }
  Owner *const owner = owner_of_keeper(process);
  if (owner != NULL) owner_remove(owner);
  if (owner == NULL) cleaner_ended(process);
  return false;
}

bool reap(void) {
  int status;
  pid_t process;
  bool has_command = false;
  while ((process = waitpid(-1, &status, WNOHANG)) > 0) has_command |= process_ended(process, status);
  return has_command;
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
    case ROLE_INPUT:
      pass_input(command);
      // Nobody can read it any more, which would be reported for ever.
      if ((events & EPOLLERR) != 0) close_if_open(&command->input);
      break;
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
