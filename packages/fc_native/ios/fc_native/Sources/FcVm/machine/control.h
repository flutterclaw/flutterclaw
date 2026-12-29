// The conversation with /init of the guest, and the commands that run there.
#ifndef FCVM_CONTROL_H
#define FCVM_CONTROL_H

#include "machine.h"

bool control_init(Machine *machine);
void control_free(Machine *machine);

// On the thread of the machine.
void control_look(Machine *machine);
uint64_t control_deadline(Machine *machine);
void control_late(Machine *machine);

// From any thread, while the lock of the engine is held by the caller.
fcvm_result control_run(Machine *machine, const fcvm_command *command, uint32_t *id);
fcvm_result control_write(Machine *machine, uint32_t id, const uint8_t *bytes, size_t count);
fcvm_result control_close_input(Machine *machine, uint32_t id);
fcvm_result control_resize(Machine *machine, uint32_t id, uint16_t columns, uint16_t rows);
fcvm_result control_signal(Machine *machine, uint32_t id, int signal);
fcvm_result control_forget(Machine *machine, const char *owner);
fcvm_result control_install(Machine *machine, const char *archive, const char *version, const char *const *packages,
                            uint32_t *id);
void control_shut_down(Machine *machine);
uint32_t control_processes(Machine *machine);
const char *control_installed(Machine *machine);
// What the listener has not been told yet about commands that will never answer: `ended` for each.
bool control_take_unfinished(Machine *machine, uint32_t *id);

// Calls back into fcvm.c, on the thread of the machine and without the lock.
void engine_lock(void);
void engine_unlock(void);
void engine_ready(Machine *machine);
void engine_output(Machine *machine, uint32_t command, const uint8_t *bytes, size_t count);
void engine_ended(Machine *machine, uint32_t command, int exit_code);

#endif
