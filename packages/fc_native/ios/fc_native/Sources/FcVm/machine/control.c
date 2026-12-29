#include "control.h"

#include <stdio.h>
#include <string.h>
#include <time.h>
#include <zlib.h>

#include "files.h"
#include "port.h"
#include "protocol.h"

#define MAX_COMMANDS 256u
#define MAX_RUNNING 64u
#define MAX_MOUNTS 32u
#define INPUT_LIMIT (1u << 20)
#define MAX_ARGUMENTS (1u << 20)
// The guest answers within a second or two; a phone that is hot and busy needs longer.
#define READY_WITHIN_NS (90ull * 1000000000ull)
#define SHUT_DOWN_WITHIN_NS (8ull * 1000000000ull)

typedef struct {
  uint32_t id;  // 0 is a free place.
  bool has_ended;
  bool closes_input;  // Once everything that waits was sent.
  uint32_t credit;
  Buffer input;
  gzFile archive;     // Where the input of an installation comes from.
} Command;

struct Control {
  Buffer to_guest;
  Command commands[MAX_COMMANDS];
  bool is_ready;
  uint64_t started_at;
  _Atomic uint64_t shut_down_at;  // 0 while nobody asked for it.
  char installed[64];

  // The message that is coming in. Only the thread of the machine uses these.
  uint8_t head_bytes[sizeof(MessageHead)];
  size_t head_count;
  MessageHead head;
  Buffer body;
  uint32_t body_left;
};

// Goes on from one machine to the next, so that no command is taken for another. Protected by the lock.
static uint32_t next_id = 1;

static void receive(Machine *machine, const uint8_t *bytes, size_t count);

bool control_init(Machine *machine) {
  Control *const control = calloc(1, sizeof(Control));
  if (control == NULL) return false;
  control->started_at = clock_now();
  machine->control = control;
  port_init(machine, receive);
  return true;
}

static void clear_input(Command *command) {
  buffer_free(&command->input);
  if (command->archive != NULL) gzclose(command->archive);
  command->archive = NULL;
}

void control_free(Machine *machine) {
  Control *const control = machine->control;
  if (control == NULL) return;
  for (uint32_t i = 0; i < MAX_COMMANDS; i++) clear_input(&control->commands[i]);
  buffer_free(&control->to_guest);
  buffer_free(&control->body);
  free(control);
  machine->control = NULL;
}

// --- To the guest. The caller holds the lock. ---

static bool send(Machine *machine, uint32_t kind, uint32_t command, const void *bytes, size_t size) {
  Buffer *const waiting = &machine->control->to_guest;
  const MessageHead head = {.size = (uint32_t)size, .kind = kind, .command = command};
  // Both or nothing.
  if (buffer_reserve(waiting, sizeof(head) + size) == NULL) return false;
  buffer_add(waiting, &head, sizeof(head));
  buffer_add(waiting, bytes, size);
  machine_kick(machine);
  return true;
}

static Command *find(Control *control, uint32_t id) {
  if (id == 0) return NULL;
  for (uint32_t i = 0; i < MAX_COMMANDS; i++) {
    if (control->commands[i].id == id) return &control->commands[i];
  }
  return NULL;
}

static fcvm_result add(Machine *machine, Command **added) {
  Control *const control = machine->control;
  uint32_t running = 0;
  Command *place = NULL;
  for (uint32_t i = 0; i < MAX_COMMANDS; i++) {
    Command *const command = &control->commands[i];
    if (command->id == 0) {
      if (place == NULL) place = command;
    } else if (!command->has_ended) {
      running++;
    }
  }
  if (place == NULL || running >= MAX_RUNNING) return FCVM_BUSY;
  *place = (Command){.id = next_id++, .credit = PROTOCOL_CREDIT};
  if (next_id == 0) next_id = 1;
  *added = place;
  return FCVM_OK;
}

static void remove_command(Machine *machine, Command *command) {
  files_unshare(machine, command->id);
  clear_input(command);
  command->id = 0;
}

// Sends input as far as the command takes it.
static void feed(Machine *machine, Command *command) {
  if (command->archive != NULL) {
    static uint8_t part[PROTOCOL_CREDIT];
    while (command->credit > 0 && command->archive != NULL) {
      const int got = gzread(command->archive, part, command->credit);
      if (got > 0) {
        send(machine, TO_INPUT, command->id, part, (size_t)got);
        command->credit -= (uint32_t)got;
        continue;
      }
      // A damaged archive ends in the middle, which the guest notices.
      gzclose(command->archive);
      command->archive = NULL;
      send(machine, TO_CLOSE_INPUT, command->id, NULL, 0);
    }
    return;
  }
  while (command->credit > 0 && command->input.count > 0) {
    const size_t part = command->input.count < command->credit ? command->input.count : command->credit;
    if (!send(machine, TO_INPUT, command->id, buffer_front(&command->input), part)) return;
    buffer_drop(&command->input, part);
    command->credit -= (uint32_t)part;
  }
  if (command->closes_input && command->input.count == 0) {
    command->closes_input = false;
    send(machine, TO_CLOSE_INPUT, command->id, NULL, 0);
  }
}

static bool is_owner(const char *owner) {
  if (owner == NULL || owner[0] == 0) return false;
  const size_t length = strspn(owner, "abcdefghijklmnopqrstuvwxyz0123456789_-");
  return owner[length] == 0 && length <= 64;
}

static bool add_text(Buffer *buffer, const char *text) {
  return buffer->count + strlen(text) < MAX_ARGUMENTS && buffer_add(buffer, text, strlen(text) + 1);
}

static bool add_texts(Buffer *buffer, const char *const *texts, uint32_t *count) {
  *count = 0;
  for (; texts != NULL && *texts != NULL; texts++) {
    if (!add_text(buffer, *texts)) return false;
    (*count)++;
  }
  return true;
}

static bool is_environment(const char *const *environment) {
  for (; environment != NULL && *environment != NULL; environment++) {
    const char *const equals = strchr(*environment, '=');
    if (equals == NULL || equals == *environment) return false;
  }
  return true;
}

// The clock of the phone. The guest has none that knows the date, so it hears it with each command.
static uint64_t realtime(void) {
  struct timespec now;
  clock_gettime(CLOCK_REALTIME, &now);
  return (uint64_t)now.tv_sec * 1000000000ull + (uint64_t)now.tv_nsec;
}

fcvm_result control_run(Machine *machine, const fcvm_command *command, uint32_t *id) {
  Control *const control = machine->control;
  if (!control->is_ready || control->installed[0] == 0) return FCVM_NOT_READY;
  if (!is_owner(command->owner) || command->arguments == NULL || command->arguments[0] == NULL ||
      !is_environment(command->environment) || command->mount_count > MAX_MOUNTS ||
      (command->mount_count > 0 && command->mounts == NULL) ||
      (command->columns == 0) != (command->rows == 0)) {
    return FCVM_INVALID;
  }
  RunHead head = {.columns = command->columns, .rows = command->rows, .mounts = (uint32_t)command->mount_count};
  head.realtime_ns = realtime();
  Buffer body = {0};
  bool fits = buffer_add(&body, &head, sizeof(head)) && add_text(&body, command->owner) &&
              add_text(&body, command->working_directory == NULL ? "" : command->working_directory);
  for (size_t i = 0; fits && i < command->mount_count; i++) {
    const fcvm_mount *const mount = &command->mounts[i];
    if (mount->guest_path == NULL || mount->guest_path[0] != '/' || mount->host_path == NULL) {
      buffer_free(&body);
      return FCVM_INVALID;
    }
    fits = buffer_add(&body, mount->is_read_only ? "r" : "w", 1) && add_text(&body, mount->guest_path);
  }
  fits = fits && add_texts(&body, command->arguments, &head.arguments) &&
         add_texts(&body, command->environment, &head.environment);
  if (!fits) {
    buffer_free(&body);
    return FCVM_INVALID;
  }
  memcpy(body.bytes, &head, sizeof(head));
  Command *added;
  fcvm_result result = add(machine, &added);
  if (result == FCVM_OK) {
    for (size_t i = 0; i < command->mount_count && result == FCVM_OK; i++) {
      result = files_share(machine, added->id, (uint32_t)i, command->mounts[i].host_path,
                           command->mounts[i].is_read_only);
    }
    if (result == FCVM_OK && !send(machine, TO_RUN, added->id, body.bytes, body.count)) result = FCVM_SYSTEM;
    if (result == FCVM_OK) {
      *id = added->id;
    } else {
      remove_command(machine, added);
    }
  }
  buffer_free(&body);
  return result;
}

fcvm_result control_write(Machine *machine, uint32_t id, const uint8_t *bytes, size_t count) {
  Command *const command = find(machine->control, id);
  if (command == NULL || command->has_ended) return FCVM_NOT_FOUND;
  if (command->closes_input || command->archive != NULL) return FCVM_INVALID;
  if (count > INPUT_LIMIT - command->input.count) return FCVM_BUSY;
  if (!buffer_add(&command->input, bytes, count)) return FCVM_SYSTEM;
  feed(machine, command);
  return FCVM_OK;
}

fcvm_result control_close_input(Machine *machine, uint32_t id) {
  Command *const command = find(machine->control, id);
  if (command == NULL || command->has_ended) return FCVM_NOT_FOUND;
  command->closes_input = true;
  feed(machine, command);
  return FCVM_OK;
}

fcvm_result control_resize(Machine *machine, uint32_t id, uint16_t columns, uint16_t rows) {
  Command *const command = find(machine->control, id);
  if (command == NULL || command->has_ended) return FCVM_NOT_FOUND;
  if (columns == 0 || rows == 0) return FCVM_INVALID;
  const uint16_t size[2] = {columns, rows};
  return send(machine, TO_RESIZE, id, size, sizeof(size)) ? FCVM_OK : FCVM_SYSTEM;
}

fcvm_result control_signal(Machine *machine, uint32_t id, int signal) {
  if (signal < 1 || signal > 64) return FCVM_INVALID;
  if (find(machine->control, id) == NULL) return FCVM_NOT_FOUND;
  const int32_t number = signal;
  return send(machine, TO_SIGNAL, id, &number, sizeof(number)) ? FCVM_OK : FCVM_SYSTEM;
}

fcvm_result control_forget(Machine *machine, const char *owner) {
  if (!machine->control->is_ready) return FCVM_NOT_READY;
  if (!is_owner(owner)) return FCVM_INVALID;
  return send(machine, TO_FORGET, 0, owner, strlen(owner) + 1) ? FCVM_OK : FCVM_SYSTEM;
}

fcvm_result control_install(Machine *machine, const char *archive, const char *version, const char *const *packages,
                            uint32_t *id) {
  Control *const control = machine->control;
  if (!control->is_ready) return FCVM_NOT_READY;
  if (archive == NULL || version == NULL || version[0] == 0 || strlen(version) >= sizeof(control->installed) ||
      strchr(version, '\n') != NULL) {
    return FCVM_INVALID;
  }
  for (const char *const *package = packages; package != NULL && *package != NULL; package++) {
    if ((*package)[0] == '-' || (*package)[0] == 0) return FCVM_INVALID;
  }
  gzFile file = gzopen(archive, "rbe");
  if (file == NULL) return FCVM_NOT_FOUND;
  gzbuffer(file, 256 * 1024);
  Buffer body = {0};
  uint32_t count;
  Command *added;
  const uint64_t now = realtime();
  fcvm_result result = buffer_add(&body, &now, sizeof(now)) && add_text(&body, version) && add_texts(&body, packages, &count) ? add(machine, &added)
                                                                                      : FCVM_INVALID;
  if (result != FCVM_OK) {
    gzclose(file);
  } else {
    added->archive = file;
    control->installed[0] = 0;
    if (send(machine, TO_INSTALL, added->id, body.bytes, body.count)) {
      *id = added->id;
      feed(machine, added);
    } else {
      remove_command(machine, added);
      result = FCVM_SYSTEM;
    }
  }
  buffer_free(&body);
  return result;
}

void control_shut_down(Machine *machine) {
  Control *const control = machine->control;
  control->shut_down_at = clock_now();
  send(machine, TO_SHUT_DOWN, 0, NULL, 0);
}

uint32_t control_processes(Machine *machine) {
  uint32_t count = 0;
  for (uint32_t i = 0; i < MAX_COMMANDS; i++) count += machine->control->commands[i].id != 0;
  return count;
}

const char *control_installed(Machine *machine) { return machine->control->installed; }

bool control_take_unfinished(Machine *machine, uint32_t *id) {
  for (uint32_t i = 0; machine->control != NULL && i < MAX_COMMANDS; i++) {
    Command *const command = &machine->control->commands[i];
    if (command->id == 0) continue;
    *id = command->id;
    const bool has_ended = command->has_ended;
    remove_command(machine, command);
    if (!has_ended) return true;
  }
  return false;
}

// --- From the guest ---

static void take_text(char *to, size_t room, const uint8_t *from, size_t count) {
  if (count > room - 1) count = room - 1;
  memcpy(to, from, count);
  to[count] = 0;
}

static void handle(Machine *machine, const MessageHead *head, const uint8_t *body) {
  Control *const control = machine->control;
  uint32_t taken = 0;
  EndBody end = {0};
  if (head->kind == FROM_TAKEN && head->size >= sizeof(taken)) memcpy(&taken, body, sizeof(taken));
  if (head->kind == FROM_ENDED && head->size >= sizeof(end)) memcpy(&end, body, sizeof(end));
  engine_lock();
  Command *const command = find(control, head->command);
  switch (head->kind) {
    case FROM_READY:
      control->is_ready = true;
      take_text(control->installed, sizeof(control->installed), body, head->size);
      engine_unlock();
      engine_ready(machine);
      return;
    case FROM_INSTALLED:
      take_text(control->installed, sizeof(control->installed), body, head->size);
      break;
    case FROM_TAKEN:
      if (command != NULL && !command->has_ended) {
        command->credit += taken;
        if (command->credit > PROTOCOL_CREDIT) command->credit = PROTOCOL_CREDIT;
        feed(machine, command);
      }
      break;
    case FROM_ENDED:
      if (command != NULL && !command->has_ended) {
        command->has_ended = true;
        clear_input(command);
        if (end.is_gone != 0) remove_command(machine, command);
        engine_unlock();
        engine_ended(machine, head->command, end.code);
        return;
      }
      break;
    case FROM_GONE:
      if (command != NULL && command->has_ended) remove_command(machine, command);
      break;
    case FROM_NOTE: {
      engine_unlock();
      char line[400];
      take_text(line, sizeof(line), body, head->size);
      machine_note(machine, "%s", line);
      return;
    }
    default: break;
  }
  engine_unlock();
}

static void receive(Machine *machine, const uint8_t *bytes, size_t count) {
  Control *const control = machine->control;
  while (count > 0) {
    if (control->head_count < sizeof(MessageHead)) {
      size_t part = sizeof(MessageHead) - control->head_count;
      if (part > count) part = count;
      memcpy(control->head_bytes + control->head_count, bytes, part);
      control->head_count += part;
      bytes += part;
      count -= part;
      if (control->head_count < sizeof(MessageHead)) return;
      memcpy(&control->head, control->head_bytes, sizeof(MessageHead));
      control->body_left = control->head.size;
      if (control->body_left > PROTOCOL_LARGEST) {
        machine_fail(machine, "The guest does not speak as agreed");
        return;
      }
    }
    const size_t part = count < control->body_left ? count : control->body_left;
    if (control->head.kind == FROM_OUTPUT) {
      if (part > 0) engine_output(machine, control->head.command, bytes, part);
    } else if (!buffer_add(&control->body, bytes, part)) {
      machine_fail(machine, "No memory for a message");
      return;
    }
    bytes += part;
    count -= part;
    control->body_left -= (uint32_t)part;
    if (control->body_left == 0) {
      control->head_count = 0;
      if (control->head.kind != FROM_OUTPUT) {
        // The listener may call the engine, so nothing of this message is needed afterwards.
        handle(machine, &control->head,
               control->body.count > 0 ? buffer_front(&control->body) : (const uint8_t *)"");
        buffer_drop(&control->body, control->body.count);
      }
    }
  }
}

// --- On the thread of the machine ---

void control_look(Machine *machine) {
  engine_lock();
  port_send(machine, &machine->control->to_guest);
  engine_unlock();
  if (machine->is_stopped) machine->is_over = true;
}

uint64_t control_deadline(Machine *machine) {
  const Control *const control = machine->control;
  if (control->shut_down_at != 0) return control->shut_down_at + SHUT_DOWN_WITHIN_NS;
  return control->is_ready ? UINT64_MAX : control->started_at + READY_WITHIN_NS;
}

void control_late(Machine *machine) {
  if (machine->control->shut_down_at == 0) {
    machine_fail(machine, "Linux did not start in time. %s", machine->last_words);
  } else {
    machine_note(machine, "Linux did not switch itself off in time");
    machine->is_over = true;
  }
}
