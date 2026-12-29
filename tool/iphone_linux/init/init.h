// The first process of the machine: it keeps the disk, the owners and their commands, and does what the engine asks over
// the port (protocol.h of FcVm). One thread waits for everything.
#ifndef INIT_H
#define INIT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#include "../../../packages/fc_native/ios/fc_native/Sources/FcVm/machine/protocol.h"

#define DISK "/disk"
#define SYSTEM DISK "/system"
#define OWNERS DISK "/owners"
#define TRASH DISK "/trash"
#define VERSION DISK "/version"
#define GROUPS "/sys/fs/cgroup"

// --- main.c ---
void die(const char *what) __attribute__((noreturn));
void note(const char *format, ...) __attribute__((format(printf, 1, 2)));
// Bytes that are messages already.
void send_bytes(const void *bytes, size_t size);
void send_message(uint32_t kind, uint32_t command, const void *bytes, size_t size);
void watch(int descriptor, uint32_t events, void *who);
void change_watch(int descriptor, uint32_t events, void *who);
void stop_watching(int descriptor);
bool write_file(const char *path, const char *text);
void set_clock(uint64_t realtime_ns);

// --- disk.c ---
bool disk_mount(void);
void disk_unmount(void);
// Writes what is only in memory, while commands go on.
void disk_save(void);
// Empties the disk, makes a file system on it and mounts it.
bool disk_format(void);
void read_version(char *version, size_t room);
bool write_version(const char *version);
// Moves something away at once and deletes it later.
void throw_away(const char *path);
void empty_trash(void);
// Whether this process was the one that deletes.
bool cleaner_ended(pid_t process);

// --- unpack.c ---
// Unpacks a tar archive from a descriptor below `root`. Prints what is wrong.
bool unpack(int from, const char *root);

// --- owners.c ---
typedef struct Owner {
  struct Owner *next;
  char name[80];
  pid_t keeper;    // The first process of its own space of processes.
  int descriptor;  // Of the keeper.
} Owner;

// Prepares what is the same for all owners.
void owners_init(void);
// The place where commands of an owner run, made when it is needed. NULL if that fails.
Owner *owner_get(const char *name);
Owner *owner_of_keeper(pid_t keeper);
void owner_remove(Owner *owner);
Owner *owners_first(void);
void drop_rights(void);
bool make_directories(const char *path);

// --- start.c ---
void command_run(uint32_t id, const uint8_t *body, size_t size);

// --- install.c ---
void command_install(uint32_t id, const uint8_t *body, size_t size);

// --- commands.c ---
void commands_init(void);
void command_input(uint32_t id, const uint8_t *bytes, size_t count);
void command_close_input(uint32_t id);
void command_resize(uint32_t id, uint16_t columns, uint16_t rows);
void command_signal(uint32_t id, int signal);
// Something happened to what was given to watch().
void command_event(void *who, uint32_t events);
// Collects processes that ended. Whether one of them was a command.
bool reap(void);
// Ends everything of an owner, or of all when `name` is NULL, and waits for it.
void end_owner(const char *name);
uint32_t commands_alive(void);

#endif
