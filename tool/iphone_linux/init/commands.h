// What commands.c, start.c and install.c share about commands.
#ifndef COMMANDS_H
#define COMMANDS_H

#include "init.h"

#define INSTALLER "+installer"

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
  bool has_ended;
  bool is_gone;  // The engine knows that nothing of it lives any more.
  bool is_terminal, closes_input, waits_for_room;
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

// --- commands.c ---
// A free place, or NULL.
Command *new_command(uint32_t id, const char *owner);
void close_if_open(int *descriptor);
// A file in the cgroup of a command.
void group_path(char *path, size_t room, uint32_t id, const char *file);
bool is_group_empty(Command *command);

// --- start.c ---
typedef struct {
  const char *owner, *directory;
  uint32_t mounts;
  const char **places;  // "r" or "w" and the path.
  char **arguments, **environment;
} Plan;

// Starts the process of a command, or that of the second step of an installation.
bool begin(Command *command, const Plan *plan, const RunHead *head);
bool make_group(Command *command);
// Opens the pipes or the terminal. The ends of the command come back in `inner`.
bool open_streams(Command *command, const Owner *owner, const RunHead *head, int inner[2]);
// Starts a process in the group of the command and the space of the owner. Returns as fork() does.
pid_t fork_into(const Command *command, const Owner *owner);
// Puts back what this process has set for itself.
void set_defaults(void);
// Takes the next of several texts that lie one after the other.
const char *next_text(const char **at, const char *end);
// What a program finds in its environment: usual things, and what was asked for.
char **make_environment(const char **at, const char *end, const RunHead *head);
// Tells the reason as if the command had said it.
void refuse(uint32_t id, const char *what);
// The same for a command that has its place already, which gets free.
void give_up(Command *command, const char *what);

// --- install.c ---
bool begin_packages(Command *command);

#endif
