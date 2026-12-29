// The directories of the app that commands see, served to the guest over 9P.
#ifndef FCVM_FILES_H
#define FCVM_FILES_H

#include "machine.h"

bool files_init(Machine *machine);
void files_free(Machine *machine);

// Opens a directory for a command. From any thread, with the lock of the engine.
fcvm_result files_share(Machine *machine, uint32_t command, uint32_t number, const char *host_path, bool is_read_only);
// Nothing below these directories can be reached any more.
void files_unshare(Machine *machine, uint32_t command);

#endif
