// The functions of fcvm.h: one machine at a time, and the thread it runs on.
#include "include/fcvm.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif

#include "machine/control.h"
#include "machine/machine.h"

// Protects the state, the pointer to the machine and what fcvm.h may change in it.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
// Held while the listener is called, so that a machine that begins waits for the last word of the one before.
static pthread_mutex_t telling = PTHREAD_MUTEX_INITIALIZER;

static fcvm_state state = FCVM_OFF;
static Machine *current;
static bool is_stopping;
static int threads;

typedef struct {
  Machine machine;
  MachineFiles files;
  fcvm_listener listener;
} Session;

void engine_lock(void) { pthread_mutex_lock(&lock); }
void engine_unlock(void) { pthread_mutex_unlock(&lock); }

static void tell_state(Session *session, fcvm_state new_state, const char *why) {
  if (session->listener.state != NULL) session->listener.state(session->listener.context, new_state, why);
}

static void note(void *context, const char *line) {
  const fcvm_listener *const listener = &((Session *)context)->listener;
  if (listener->note != NULL) listener->note(listener->context, line);
}

void engine_ready(Machine *machine) {
  engine_lock();
  state = FCVM_READY;
  engine_unlock();
  tell_state((Session *)machine, FCVM_READY, "");
}

void engine_output(Machine *machine, uint32_t command, const uint8_t *bytes, size_t count) {
  const fcvm_listener *const listener = &((Session *)machine)->listener;
  if (listener->output != NULL) listener->output(listener->context, command, bytes, count);
}

void engine_ended(Machine *machine, uint32_t command, int exit_code) {
  const fcvm_listener *const listener = &((Session *)machine)->listener;
  if (listener->ended != NULL) listener->ended(listener->context, command, exit_code);
}

static void free_session(Session *session) {
  for (int i = 0; i < 2; i++) {
    if (session->machine.wake_pipe[i] >= 0) close(session->machine.wake_pipe[i]);
  }
  free(session->files.kernel);
  free(session->files.initrd);
  free(session->files.disk);
  free(session);
}

static void *run(void *argument) {
  Session *const session = argument;
  Machine *const machine = &session->machine;
#ifdef __APPLE__
  pthread_setname_np("ai.flutterclaw.linux");
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
#endif
  pthread_mutex_lock(&telling);
  tell_state(session, FCVM_STARTING, "");
  if (machine_init(machine, &session->files) == FCVM_OK) machine_run(machine);

  engine_lock();
  const bool has_failed = !is_stopping;
  state = has_failed ? FCVM_FAILED : FCVM_OFF;
  uint32_t id;
  // From here on no function reaches the machine: its commands are answered by their end.
  while (control_take_unfinished(machine, &id)) {
    engine_unlock();
    engine_ended(machine, id, 137);
    engine_lock();
  }
  machine_free(machine);
  current = NULL;
  is_stopping = false;
  engine_unlock();

  if (machine->why[0] == 0) snprintf(machine->why, sizeof(machine->why), "Linux switched itself off");
  tell_state(session, has_failed ? FCVM_FAILED : FCVM_OFF, has_failed ? machine->why : "");
  free_session(session);
  pthread_mutex_unlock(&telling);
  engine_lock();
  threads--;
  pthread_cond_broadcast(&changed);
  engine_unlock();
  return NULL;
}

static char *copy_text(const char *text) { return text == NULL ? NULL : strdup(text); }

fcvm_result fcvm_start(const fcvm_config *config, const fcvm_listener *listener) {
  if (config == NULL || listener == NULL || config->kernel_path == NULL || config->initrd_path == NULL ||
      config->disk_path == NULL || config->disk_bytes < 64ull << 20 || config->memory_mib < 64 ||
      config->memory_mib > 16384) {
    return FCVM_INVALID;
  }
  if (access(config->kernel_path, R_OK) != 0 || access(config->initrd_path, R_OK) != 0) return FCVM_NOT_FOUND;
  Session *const session = calloc(1, sizeof(Session));
  if (session == NULL) return FCVM_SYSTEM;
  Machine *const machine = &session->machine;
  session->files = (MachineFiles){
      .kernel = copy_text(config->kernel_path),
      .initrd = copy_text(config->initrd_path),
      .disk = copy_text(config->disk_path),
      .disk_bytes = config->disk_bytes,
      .ram_bytes = (uint64_t)(config->memory_mib & ~1u) << 20,
  };
  session->listener = *listener;
  machine->note = note;
  machine->context = session;
  machine->disk = -1;
  machine->wake_pipe[0] = machine->wake_pipe[1] = -1;
  bool is_made = session->files.kernel != NULL && session->files.initrd != NULL && session->files.disk != NULL &&
                 pipe(machine->wake_pipe) == 0;
  for (int i = 0; is_made && i < 2; i++) {
    is_made = fcntl(machine->wake_pipe[i], F_SETFL, O_NONBLOCK) == 0 &&
              fcntl(machine->wake_pipe[i], F_SETFD, FD_CLOEXEC) == 0;
  }
  if (!is_made) {
    free_session(session);
    return FCVM_SYSTEM;
  }
  engine_lock();
  if (current != NULL) {
    engine_unlock();
    free_session(session);
    return FCVM_BUSY;
  }
  pthread_t thread;
  if (pthread_create(&thread, NULL, run, session) != 0) {
    engine_unlock();
    free_session(session);
    return FCVM_SYSTEM;
  }
  pthread_detach(thread);
  threads++;
  current = machine;
  state = FCVM_STARTING;
  is_stopping = false;
  engine_unlock();
  return FCVM_OK;
}

void fcvm_stop(void) {
  engine_lock();
  while (threads > 0) {
    if (current != NULL && !is_stopping) {
      is_stopping = true;
      if (state == FCVM_READY) {
        control_shut_down(current);
      } else {
        // Nothing was written yet that could be lost.
        atomic_store(&current->is_stopped, true);
        machine_kick(current);
      }
    }
    pthread_cond_wait(&changed, &lock);
  }
  state = FCVM_OFF;
  engine_unlock();
}

fcvm_state fcvm_current_state(void) {
  engine_lock();
  const fcvm_state now = state;
  engine_unlock();
  return now;
}

// Calls one of control.h while the guest listens.
#define WHILE_READY(call)                                                                \
  do {                                                                                   \
    engine_lock();                                                                       \
    const fcvm_result result = state == FCVM_READY && !is_stopping ? (call) : FCVM_NOT_READY; \
    engine_unlock();                                                                     \
    return result;                                                                       \
  } while (0)

uint32_t fcvm_processes(void) {
  engine_lock();
  const uint32_t count = state == FCVM_READY ? control_processes(current) : 0;
  engine_unlock();
  return count;
}

static fcvm_result copy_version(char *version, size_t capacity) {
  const char *const installed = control_installed(current);
  if (strlen(installed) >= capacity) return FCVM_INVALID;
  memcpy(version, installed, strlen(installed) + 1);
  return FCVM_OK;
}

fcvm_result fcvm_installed_version(char *version, size_t capacity) {
  if (version == NULL || capacity == 0) return FCVM_INVALID;
  version[0] = 0;
  WHILE_READY(copy_version(version, capacity));
}

fcvm_result fcvm_install(const char *archive_path, const char *version, const char *const *packages,
                         uint32_t *command) {
  if (command == NULL) return FCVM_INVALID;
  WHILE_READY(control_install(current, archive_path, version, packages, command));
}

fcvm_result fcvm_run(const fcvm_command *command, uint32_t *id) {
  if (command == NULL || id == NULL) return FCVM_INVALID;
  WHILE_READY(control_run(current, command, id));
}

fcvm_result fcvm_write(uint32_t id, const uint8_t *bytes, size_t count) {
  if (bytes == NULL && count > 0) return FCVM_INVALID;
  WHILE_READY(control_write(current, id, bytes, count));
}

fcvm_result fcvm_close_input(uint32_t id) { WHILE_READY(control_close_input(current, id)); }

fcvm_result fcvm_resize(uint32_t id, uint16_t columns, uint16_t rows) {
  WHILE_READY(control_resize(current, id, columns, rows));
}

fcvm_result fcvm_signal(uint32_t id, int signal) { WHILE_READY(control_signal(current, id, signal)); }

fcvm_result fcvm_forget(const char *owner) { WHILE_READY(control_forget(current, owner)); }
