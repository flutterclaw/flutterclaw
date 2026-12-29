// The one port of the console device, over which the engine and /init of the guest speak.
#ifndef FCVM_PORT_H
#define FCVM_PORT_H

#include "buffer.h"
#include "machine.h"

// Bytes from the guest, in order.
typedef void (*PortReceiver)(Machine *machine, const uint8_t *bytes, size_t count);

void port_init(Machine *machine, PortReceiver receive);
// Moves what waits to the guest, as far as it has room.
void port_send(Machine *machine, Buffer *waiting);

#endif
