// One machine: its memory, processor and devices, and the thread that runs it.
//
// Everything belongs to that thread. The functions of fcvm.h only touch what `lock` protects: the queue of what goes to
// the guest and the table of commands.
#ifndef FCVM_MACHINE_H
#define FCVM_MACHINE_H

#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "../cpu/cpu.h"
#include "../include/fcvm.h"
#include "virtio.h"

#define PLIC_BASE 0x0c000000ull
#define PLIC_SIZE 0x4000000ull

enum { DEVICE_PORT, DEVICE_DISK, DEVICE_NETWORK, DEVICE_FILES, DEVICE_BALLOON, DEVICE_COUNT };

typedef struct Machine Machine;
typedef struct Network Network;
typedef struct FileServer FileServer;
typedef struct Control Control;

// The interrupt controller, with the one context of the supervisor.
typedef struct {
  uint32_t levels, pending, claimed, enabled;
  uint32_t threshold;
  uint32_t priorities[32];
} Plic;

typedef struct {
  char *kernel, *initrd, *disk;
  uint64_t disk_bytes;
  uint64_t ram_bytes;
} MachineFiles;

struct Machine {
  Cpu *cpu;
  uint8_t *ram;
  uint64_t ram_size;
  Plic plic;
  VirtioDevice devices[DEVICE_COUNT];

  uint64_t started_at;  // Of the clock of the host, in nanoseconds.
  int wake_pipe[2];
  atomic_bool is_kicked;  // Another thread left something to do.

  bool is_over, is_shut_down;
  atomic_bool is_stopped;  // Another thread wants it to end at once.
  char why[256];
  char console_line[256];
  size_t console_length;
  char last_words[256];  // The newest line of the kernel, which tells why it gave up.

  int disk;
  uint64_t disk_size;
  Network *network;
  FileServer *files;
  Control *control;
  void (*note)(void *context, const char *line);
  void *context;
};

// Loads the files and starts nothing yet. On failure `why` says what is wrong.
fcvm_result machine_init(Machine *machine, const MachineFiles *files);
void machine_free(Machine *machine);
// Until it is switched off, breaks, or `is_over` is set.
void machine_run(Machine *machine);
// From any thread.
void machine_kick(Machine *machine);
void machine_note(Machine *machine, const char *format, ...) __attribute__((format(printf, 2, 3)));
void machine_fail(Machine *machine, const char *format, ...) __attribute__((format(printf, 2, 3)));

// Memory of the guest, or NULL when a part of it does not exist.
uint8_t *machine_ram(Machine *machine, uint64_t address, uint64_t size);
void machine_ram_written(Machine *machine, const uint8_t *from, uint64_t size);
void machine_interrupt(Machine *machine, uint32_t number, bool is_on);

// Nanoseconds of the host that also pass while the system sleeps or has stopped the app.
uint64_t clock_now(void);

// What a new thread of the engine says about itself to the system.
void thread_begin(const char *name);

// --- boot.c ---
fcvm_result boot_load(Machine *machine, const MachineFiles *files);

// --- The devices ---
fcvm_result disk_init(Machine *machine, const MachineFiles *files);
void disk_free(Machine *machine);
void balloon_init(Machine *machine);

#endif
