#include "network.h"
bool network_init(Machine *machine) { return true; }
void network_free(Machine *machine) {}
int network_prepare(Machine *machine, struct pollfd *polled, int room) { return 0; }
uint64_t network_deadline(Machine *machine) { return UINT64_MAX; }
void network_handle(Machine *machine, const struct pollfd *polled, int count) {}
