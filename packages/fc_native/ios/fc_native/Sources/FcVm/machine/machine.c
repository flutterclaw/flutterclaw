#include "machine.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include "control.h"
#include "files.h"
#include "network.h"

// So many jumps lie between two looks at the clock, some tens of microseconds.
#define SLICE 4096
// While programs run, sockets are looked at this often.
#define POLL_INTERVAL_NS 300000ull
#define MAX_POLL 512

uint64_t clock_now(void) {
  struct timespec now;
#ifdef __APPLE__
  clock_gettime(CLOCK_MONOTONIC_RAW, &now);
#else
  clock_gettime(CLOCK_BOOTTIME, &now);
#endif
  return (uint64_t)now.tv_sec * 1000000000ull + (uint64_t)now.tv_nsec;
}

void thread_begin(const char *name) {
#ifdef __APPLE__
  pthread_setname_np(name);
  // Somebody waits for what commands say.
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#else
  pthread_setname_np(pthread_self(), name);
#endif
}

// --- Memory ---

uint8_t *machine_ram(Machine *machine, uint64_t address, uint64_t size) {
  const uint64_t offset = address - RAM_BASE;
  if (offset >= machine->ram_size || size > machine->ram_size - offset) return NULL;
  return machine->ram + offset;
}

void machine_ram_written(Machine *machine, const uint8_t *from, uint64_t size) {
  cpu_ram_written(machine->cpu, (uint64_t)(from - machine->ram), size);
}

// --- Interrupts ---

static void update_plic(Machine *machine) {
  const Plic *const plic = &machine->plic;
  cpu_set_interrupt(machine->cpu, IRQ_EXTERNAL, (plic->pending & plic->enabled & ~plic->claimed) != 0);
}

void machine_interrupt(Machine *machine, uint32_t number, bool is_on) {
  Plic *const plic = &machine->plic;
  if (is_on) {
    plic->levels |= 1u << number;
    plic->pending |= 1u << number;
  } else {
    plic->levels &= ~(1u << number);
    plic->pending &= ~(1u << number);
  }
  update_plic(machine);
}

static uint32_t read_plic(Machine *machine, uint64_t offset) {
  Plic *const plic = &machine->plic;
  if (offset < 32 * 4) return plic->priorities[offset / 4];
  switch (offset) {
    case 0x1000: return plic->pending;
    case 0x2000: return plic->enabled;
    case 0x200000: return plic->threshold;
    case 0x200004: {
      const uint32_t ready = plic->pending & plic->enabled & ~plic->claimed;
      if (ready == 0) return 0;
      const uint32_t number = (uint32_t)__builtin_ctz(ready);
      plic->claimed |= 1u << number;
      plic->pending &= ~(1u << number);
      update_plic(machine);
      return number;
    }
    default: return 0;
  }
}

static void write_plic(Machine *machine, uint64_t offset, uint32_t value) {
  Plic *const plic = &machine->plic;
  if (offset < 32 * 4) {
    plic->priorities[offset / 4] = value;
  } else if (offset == 0x2000) {
    plic->enabled = value & ~1u;
  } else if (offset == 0x200000) {
    plic->threshold = value;
  } else if (offset == 0x200004 && value < 32) {
    plic->claimed &= ~(1u << value);
    // A device that was not satisfied asks again.
    plic->pending |= plic->levels & (1u << value);
  }
  update_plic(machine);
}

// --- What the processor sees beside memory ---

static uint64_t bus_read(void *context, uint64_t address, unsigned size) {
  Machine *const machine = context;
  if (address - PLIC_BASE < PLIC_SIZE) return size == 4 ? read_plic(machine, address - PLIC_BASE) : 0;
  const uint64_t offset = address - VIRTIO_BASE;
  if (offset < DEVICE_COUNT * VIRTIO_STEP) {
    return virtio_read(&machine->devices[offset / VIRTIO_STEP], (uint32_t)(offset % VIRTIO_STEP), size);
  }
  return 0;
}

static void bus_write(void *context, uint64_t address, unsigned size, uint64_t value) {
  Machine *const machine = context;
  if (address - PLIC_BASE < PLIC_SIZE) {
    if (size == 4) write_plic(machine, address - PLIC_BASE, (uint32_t)value);
    return;
  }
  const uint64_t offset = address - VIRTIO_BASE;
  if (offset < DEVICE_COUNT * VIRTIO_STEP) {
    virtio_write(&machine->devices[offset / VIRTIO_STEP], (uint32_t)(offset % VIRTIO_STEP), (uint32_t)value);
  }
}

static uint64_t bus_now(void *context) { return clock_now() - ((Machine *)context)->started_at; }

static void bus_console(void *context, const uint8_t *bytes, size_t count) {
  Machine *const machine = context;
  for (size_t i = 0; i < count; i++) {
    if (bytes[i] == '\n') {
      machine->console_line[machine->console_length] = 0;
      if (machine->console_length > 0) {
        memcpy(machine->last_words, machine->console_line, sizeof(machine->last_words));
        machine->note(machine->context, machine->console_line);
      }
      machine->console_length = 0;
    } else if (bytes[i] >= ' ' && machine->console_length < sizeof(machine->console_line) - 1) {
      machine->console_line[machine->console_length++] = (char)bytes[i];
    }
  }
}

static void bus_reset(void *context, bool is_shutdown) {
  Machine *const machine = context;
  machine->is_shut_down = is_shutdown;
  // The kernel restarts only when it cannot go on.
  if (!is_shutdown) machine_fail(machine, "Linux stopped: %s", machine->last_words);
  machine->is_over = true;
}

// --- Beginning and end ---

void machine_note(Machine *machine, const char *format, ...) {
  char line[512];
  va_list arguments;
  va_start(arguments, format);
  vsnprintf(line, sizeof(line), format, arguments);
  va_end(arguments);
  machine->note(machine->context, line);
}

void machine_fail(Machine *machine, const char *format, ...) {
  // The first reason is the one that explains the others.
  if (machine->why[0] == 0) {
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(machine->why, sizeof(machine->why), format, arguments);
    va_end(arguments);
  }
  machine->is_over = true;
}

fcvm_result machine_init(Machine *machine, const MachineFiles *files) {
  machine->disk = -1;
  machine->started_at = clock_now();
  machine->ram_size = files->ram_bytes;
  // Pages that the guest never touches never become memory of the phone.
  machine->ram = mmap(NULL, machine->ram_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
  if (machine->ram == MAP_FAILED) {
    machine->ram = NULL;
    machine_fail(machine, "No room for %u MiB of memory", (unsigned)(machine->ram_size >> 20));
    return FCVM_SYSTEM;
  }
  machine->cpu = calloc(1, sizeof(Cpu));
  const CpuBus bus = {.context = machine, .read = bus_read, .write = bus_write, .console = bus_console,
                      .reset = bus_reset, .now = bus_now};
  if (machine->cpu == NULL || !cpu_init(machine->cpu, machine->ram, machine->ram_size, bus)) {
    machine_fail(machine, "No memory for the processor");
    return FCVM_SYSTEM;
  }
  for (uint32_t i = 0; i < DEVICE_COUNT; i++) {
    machine->devices[i].machine = machine;
    machine->devices[i].interrupt = i + 1;
  }
  const fcvm_result disk = disk_init(machine, files);
  if (disk != FCVM_OK) return disk;
  balloon_init(machine);
  if (!control_init(machine) || !files_init(machine) || !network_init(machine)) {
    machine_fail(machine, "No memory for the devices");
    return FCVM_SYSTEM;
  }
  return boot_load(machine, files);
}

void machine_free(Machine *machine) {
  network_free(machine);
  files_free(machine);
  control_free(machine);
  disk_free(machine);
  if (machine->cpu != NULL) cpu_free(machine->cpu);
  free(machine->cpu);
  machine->cpu = NULL;
  if (machine->ram != NULL) munmap(machine->ram, machine->ram_size);
  machine->ram = NULL;
}

void machine_kick(Machine *machine) {
  if (atomic_exchange(&machine->is_kicked, true)) return;
  // Only wakes a thread that sleeps; a full pipe has done that already.
  const ssize_t written = write(machine->wake_pipe[1], "", 1);
  (void)written;
}

// Waits until something happens or `deadline` has come, and hands out what sockets have.
static void look_around(Machine *machine, uint64_t now, uint64_t deadline) {
  struct pollfd polled[MAX_POLL];
  polled[0] = (struct pollfd){.fd = machine->wake_pipe[0], .events = POLLIN};
  const int count = 1 + network_prepare(machine, polled + 1, MAX_POLL - 1);
  const uint64_t for_network = network_deadline(machine);
  if (for_network < deadline) deadline = for_network;
  const uint64_t left = deadline <= now ? 0 : deadline - now;
  const uint64_t milliseconds = left / 1000000;
  int ready = poll(polled, (nfds_t)count, milliseconds > 600000 ? 600000 : (int)milliseconds);
  if (ready == 0 && left % 1000000 != 0 && left / 1000000 < 600000) {
    // poll counts in milliseconds, and a guest that sleeps for less should not wait longer.
    const struct timespec rest = {.tv_nsec = (long)(left % 1000000)};
    if (!atomic_load(&machine->is_kicked)) nanosleep(&rest, NULL);
  }
  if (ready > 0 && (polled[0].revents & POLLIN) != 0) {
    char bytes[64];
    while (read(machine->wake_pipe[0], bytes, sizeof(bytes)) == (ssize_t)sizeof(bytes)) {
    }
  }
  network_handle(machine, polled + 1, ready > 0 ? count - 1 : 0);
}

void machine_run(Machine *machine) {
  Cpu *const cpu = machine->cpu;
  uint64_t polled_at = 0;
  while (!machine->is_over) {
    cpu_update_timer(cpu);
    cpu_take_interrupt(cpu);
    if (!cpu->is_waiting) cpu_run(cpu, SLICE);
    const uint64_t now = clock_now();
    if (atomic_exchange(&machine->is_kicked, false)) control_look(machine);
    const uint64_t deadline = control_deadline(machine);
    if (now >= deadline) control_late(machine);
    if (cpu->is_waiting && (cpu->interrupts_pending & cpu->interrupts_enabled) == 0) {
      uint64_t until = cpu->timer_at > UINT64_MAX - machine->started_at ? UINT64_MAX
                                                                        : cpu->timer_at + machine->started_at;
      if (deadline < until) until = deadline;
      look_around(machine, now, until);
      polled_at = now;
    } else if (now - polled_at > POLL_INTERVAL_NS) {
      look_around(machine, now, now);
      polled_at = now;
    }
  }
}
