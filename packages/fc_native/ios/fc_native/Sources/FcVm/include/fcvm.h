// One Linux machine inside this process, emulated by an interpreter: no code is compiled at run time.
//
// The contract between the engine (C, tree /workspace/wt/engine) and the app of the iPhone (Swift, tree
// /workspace/wt/iphonelinux). Any function may be called from any thread. A path is UTF-8.
#ifndef FCVM_H
#define FCVM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
  FCVM_OFF = 0,       // Nothing runs, and no memory or processor is used.
  FCVM_STARTING = 1,  // From fcvm_start until the guest answers.
  FCVM_READY = 2,
  FCVM_FAILED = 3,    // It ended by itself. fcvm_start may be called again.
} fcvm_state;

typedef enum {
  FCVM_OK = 0,
  FCVM_NOT_READY = -1,
  FCVM_NOT_FOUND = -2,   // No such command, or a file of the configuration is missing.
  FCVM_BUSY = -3,        // It runs already, or too many commands at once.
  FCVM_INVALID = -4,     // An argument that makes no sense.
  FCVM_NO_SPACE = -5,
  FCVM_SYSTEM = -6,      // Anything else of the system below; the listener gets the reason.
} fcvm_result;

typedef struct {
  // Files that come with the app, made by tool/iphone_linux/.
  const char *kernel_path;
  const char *firmware_path;  // NULL if the engine needs none.
  const char *initrd_path;
  // The raw image of the disk. Made as a file with holes of disk_bytes when it is missing.
  const char *disk_path;
  uint64_t disk_bytes;
  uint32_t memory_mib;
} fcvm_config;

// Called on a thread of the machine, one call at a time and in order. Must return soon and may call any function
// below except fcvm_stop.
typedef struct {
  void *context;
  void (*state)(void *context, fcvm_state state, const char *why);
  // stdout and stderr together, in the order in which the command wrote them.
  void (*output)(void *context, uint32_t command, const uint8_t *bytes, size_t count);
  // The main process ended, even if it left others running. All its output was given before. A signal gives 128 + number.
  void (*ended)(void *context, uint32_t command, int exit_code);
  // For the log of the app. Never what commands wrote.
  void (*note)(void *context, const char *line);
} fcvm_listener;

// Returns at once. The state tells the rest.
fcvm_result fcvm_start(const fcvm_config *config, const fcvm_listener *listener);

// Writes everything to the disk, switches the machine off and waits for that. Commands that still run end with 137.
void fcvm_stop(void);

fcvm_state fcvm_current_state(void);

// Commands and background processes that still live. A command that left nothing behind does not count any more when the
// listener hears of its end.
uint32_t fcvm_processes(void);

// Whether an Alpine system is on the disk that this engine can use, and its version as given to fcvm_install.
// Only when the machine is ready. Writes an empty string when there is none.
fcvm_result fcvm_installed_version(char *version, size_t capacity);

// Empties the disk, unpacks the official root file system of Alpine and adds the packages with apk from Alpine's
// repository, whose signatures apk checks. It is a command: output and end come to the listener. An installation that
// was cut off leaves no usable system.
fcvm_result fcvm_install(
  const char *archive_path, const char *version, const char *const *packages /* ends with NULL */,
  uint32_t *command);

// A directory of the app that a command sees. Nothing beside it can be reached, also not through links or `..`.
typedef struct {
  const char *host_path;
  const char *guest_path;
  bool is_read_only;
} fcvm_mount;

typedef struct {
  const char *owner;                      // [a-z0-9_-]+. Has a home, a /tmp and a /dev/shm that no other owner sees.
  const char *const *arguments;           // Ends with NULL. The first is looked up in PATH.
  const char *const *environment;         // Ends with NULL. NAME=value, added to HOME, PATH, LANG, TERM, TZ.
  const char *working_directory;          // NULL is the home. Exit code 126 if it does not exist.
  const fcvm_mount *mounts;
  size_t mount_count;
  uint16_t columns, rows;                 // A terminal of this size, or 0 and 0 for pipes.
} fcvm_command;

fcvm_result fcvm_run(const fcvm_command *command, uint32_t *id);

// Never blocks: what the command does not take yet is kept, up to 1 MiB, then FCVM_BUSY.
fcvm_result fcvm_write(uint32_t id, const uint8_t *bytes, size_t count);
fcvm_result fcvm_close_input(uint32_t id);
fcvm_result fcvm_resize(uint32_t id, uint16_t columns, uint16_t rows);

// To the command and everything it started, also after it ended.
fcvm_result fcvm_signal(uint32_t id, int signal);

// Ends everything of the owner and deletes its home and temporary files.
fcvm_result fcvm_forget(const char *owner);

#ifdef __cplusplus
}
#endif

#endif
