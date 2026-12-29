// Installing: the archive of Alpine to an empty disk, and then its packages by its own tools.
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/stat.h>
#include <unistd.h>

#include "commands.h"

// First everything goes that is there; then a process of its own fills the disk while others are not served.
void command_install(uint32_t id, const uint8_t *body, size_t size) {
  uint64_t realtime_ns;
  if (size < sizeof(realtime_ns)) die("protocol");
  memcpy(&realtime_ns, body, sizeof(realtime_ns));
  body += sizeof(realtime_ns);
  size -= sizeof(realtime_ns);
  set_clock(realtime_ns);
  end_owner(NULL);
  disk_unmount();
  Command *const command = new_command(id, INSTALLER);
  if (command == NULL) {
    errno = EAGAIN;
    refuse(id, "Too many commands");
    return;
  }
  command->step = STEP_UNPACK;
  command->texts = malloc(size + 1);
  if (command->texts == NULL) die("memory");
  memcpy(command->texts, body, size);
  command->texts[size] = 0;
  command->texts_size = size;
  const RunHead head = {0};
  int inner[2];
  if (!make_group(command) || !open_streams(command, NULL, &head, inner)) {
    give_up(command, "The installation cannot start");
    return;
  }
  const pid_t process = fork_into(command, NULL);
  if (process == 0) {
    dup2(inner[0], 0);
    dup2(inner[1], 1);
    // The other ends of its own streams, without which it never saw the end of the archive.
    close(command->input);
    close(command->output);
    set_defaults();
    dprintf(1, "Preparing the disk\n");
    if (!disk_format() || mkdir(SYSTEM, 0755) != 0) _exit(1);
    dprintf(1, "Unpacking Alpine Linux\n");
    _exit(unpack(0, SYSTEM) ? 0 : 1);
  }
  close(inner[0]);
  command->held = inner[1];
  if (process < 0) {
    give_up(command, "The installation cannot start");
    return;
  }
  command->process = process;
  watch(command->output, EPOLLIN, &command->watched[ROLE_OUTPUT]);
  watch(command->input, 0, &command->watched[ROLE_INPUT]);
}

bool begin_packages(Command *command) {
  const char *const end_ = command->texts + command->texts_size;
  uint32_t count = 0;
  for (const char *at = command->texts; at < end_; at += strlen(at) + 1) count++;
  static char *const start[] = {"apk", "add", "--no-cache", "--no-interactive", "--no-progress"};
  enum { START = sizeof(start) / sizeof(start[0]) };
  char **const arguments = calloc(START + count + 1, sizeof(char *));
  if (arguments == NULL) die("memory");
  memcpy(arguments, start, sizeof(start));
  uint32_t used = START;
  const char *at = command->texts;
  for (next_text(&at, end_); at < end_;) arguments[used++] = (char *)(uintptr_t)next_text(&at, end_);
  const RunHead head = {0};
  const char *nothing = "";
  char **const environment = make_environment(&nothing, nothing, &head);
  const Plan plan = {.owner = INSTALLER, .directory = "/", .arguments = arguments, .environment = environment};
  const bool has_begun = begin(command, &plan, &head);
  free(arguments);
  free(environment);
  return has_begun;
}
