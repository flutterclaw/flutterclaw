// Runs the machine of the iPhone on this computer, for check.py. It takes one order in each line and tells what happens.
//
// The words of an order lie between the characters 31, and %XX is a byte in them. Output of commands follows its line as
// it is.
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "fcvm.h"

#define MAX_WORDS 4096

extern _Atomic long outside_jumped;  // outside.c

static pthread_mutex_t printing = PTHREAD_MUTEX_INITIALIZER;
static char *words[MAX_WORDS];
static int word_count, word_next;

static void on_state(void *context, fcvm_state state, const char *why) {
  (void)context;
  pthread_mutex_lock(&printing);
  printf("state %d %s\n", (int)state, why);
  fflush(stdout);
  pthread_mutex_unlock(&printing);
}

static void on_output(void *context, uint32_t command, const uint8_t *bytes, size_t count) {
  (void)context;
  pthread_mutex_lock(&printing);
  printf("output %u %zu\n", command, count);
  fwrite(bytes, 1, count, stdout);
  fflush(stdout);
  pthread_mutex_unlock(&printing);
}

static void on_ended(void *context, uint32_t command, int exit_code) {
  (void)context;
  // The app asks here too, to know whether the machine may rest.
  const uint32_t living = fcvm_processes();
  pthread_mutex_lock(&printing);
  printf("ended %u %d %u\n", command, exit_code, living);
  fflush(stdout);
  pthread_mutex_unlock(&printing);
}

static void on_note(void *context, const char *line) {
  (void)context;
  pthread_mutex_lock(&printing);
  printf("note %s\n", line);
  fflush(stdout);
  pthread_mutex_unlock(&printing);
}

static void split(char *line) {
  word_count = word_next = 0;
  char *to = line;
  words[word_count++] = to;
  for (const char *at = line; *at != 0 && *at != '\n'; at++) {
    if (*at == 31 && word_count < MAX_WORDS - 1) {
      *to++ = 0;
      words[word_count++] = to;
    } else if (*at == '%') {
      const char digits[3] = {at[1], at[2], 0};
      *to++ = (char)strtol(digits, NULL, 16);
      at += 2;
    } else {
      *to++ = *at;
    }
  }
  *to = 0;
}

static char *word(void) { return word_next < word_count ? words[word_next++] : ""; }
static long number(void) { return strtol(word(), NULL, 10); }

// A number of words and then these. The last place stays NULL.
static const char *const *list(const char **room, int size) {
  const long count = number();
  int used = 0;
  for (long i = 0; i < count && used < size - 1; i++) room[used++] = word();
  room[used] = NULL;
  return room;
}

static fcvm_result start(void) {
  const fcvm_listener listener = {.state = on_state, .output = on_output, .ended = on_ended, .note = on_note};
  fcvm_config config = {.kernel_path = word()};
  config.initrd_path = word();
  config.disk_path = word();
  config.disk_bytes = strtoull(word(), NULL, 10);
  config.memory_mib = (uint32_t)number();
  return fcvm_start(&config, &listener);
}

static fcvm_result run(uint32_t *id) {
  static const char *arguments[MAX_WORDS], *environment[MAX_WORDS];
  fcvm_mount mounts[32];
  fcvm_command command = {.owner = word()};
  command.working_directory = word();
  if (command.working_directory[0] == 0) command.working_directory = NULL;
  command.columns = (uint16_t)number();
  command.rows = (uint16_t)number();
  command.mount_count = (size_t)number();
  for (size_t i = 0; i < command.mount_count && i < 32; i++) {
    mounts[i].host_path = word();
    mounts[i].guest_path = word();
    mounts[i].is_read_only = number() != 0;
  }
  command.mounts = mounts;
  command.arguments = list(arguments, MAX_WORDS);
  command.environment = list(environment, MAX_WORDS);
  return fcvm_run(&command, id);
}

int main(void) {
  char *line = NULL;
  size_t room = 0;
  ssize_t size;
  while ((size = getline(&line, &room, stdin)) > 0) {
    split(line);
    const char *const order = word();
    uint32_t id = 0;
    char version[64] = "";
    int result = FCVM_INVALID;
    if (strcmp(order, "start") == 0) {
      result = start();
    } else if (strcmp(order, "stop") == 0) {
      fcvm_stop();
      result = FCVM_OK;
    } else if (strcmp(order, "run") == 0) {
      result = run(&id);
    } else if (strcmp(order, "write") == 0) {
      // Raw bytes follow the line.
      const uint32_t to = (uint32_t)number();
      const size_t count = (size_t)number();
      uint8_t *const bytes = malloc(count + 1);
      result = fread(bytes, 1, count, stdin) == count ? fcvm_write(to, bytes, count) : FCVM_INVALID;
      free(bytes);
    } else if (strcmp(order, "close") == 0) {
      result = fcvm_close_input((uint32_t)number());
    } else if (strcmp(order, "resize") == 0) {
      const uint32_t to = (uint32_t)number();
      const uint16_t columns = (uint16_t)number();
      result = fcvm_resize(to, columns, (uint16_t)number());
    } else if (strcmp(order, "signal") == 0) {
      const uint32_t to = (uint32_t)number();
      result = fcvm_signal(to, (int)number());
    } else if (strcmp(order, "forget") == 0) {
      result = fcvm_forget(word());
    } else if (strcmp(order, "version") == 0) {
      result = fcvm_installed_version(version, sizeof(version));
    } else if (strcmp(order, "processes") == 0) {
      id = fcvm_processes();
      result = FCVM_OK;
    } else if (strcmp(order, "jump") == 0) {
      outside_jumped += number();
      result = FCVM_OK;
    } else if (strcmp(order, "install") == 0) {
      static const char *packages[MAX_WORDS];
      const char *const archive = word();
      const char *const wanted = word();
      result = fcvm_install(archive, wanted, list(packages, MAX_WORDS), &id);
    }
    pthread_mutex_lock(&printing);
    printf("result %d %u %s\n", result, id, version);
    fflush(stdout);
    pthread_mutex_unlock(&printing);
  }
  free(line);
  fcvm_stop();
  return 0;
}
