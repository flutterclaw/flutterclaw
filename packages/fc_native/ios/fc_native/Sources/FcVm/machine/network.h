// The network of the guest: its packets become connections of the app.
#ifndef FCVM_NETWORK_H
#define FCVM_NETWORK_H

#include <poll.h>

#include "machine.h"

bool network_init(Machine *machine);
void network_free(Machine *machine);

// Which sockets to wait for, and until when at most. Returns their number.
int network_prepare(Machine *machine, struct pollfd *polled, int room);
uint64_t network_deadline(Machine *machine);
void network_handle(Machine *machine, const struct pollfd *polled, int count);

#endif
