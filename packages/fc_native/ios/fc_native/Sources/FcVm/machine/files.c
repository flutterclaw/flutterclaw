#include "files.h"
bool files_init(Machine *machine) { return true; }
void files_free(Machine *machine) {}
fcvm_result files_share(Machine *machine, uint32_t command, uint32_t number, const char *host_path, bool is_read_only) { return FCVM_INVALID; }
void files_unshare(Machine *machine, uint32_t command) {}
