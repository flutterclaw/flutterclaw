#include "port.h"

#include "protocol.h"

#define VIRTIO_CONSOLE_F_MULTIPORT (1ull << 1)
enum { QUEUE_IN, QUEUE_OUT, QUEUE_CONTROL_IN, QUEUE_CONTROL_OUT, QUEUE_COUNT };
enum { EVENT_READY = 0, EVENT_ADD = 1, EVENT_PORT_READY = 3, EVENT_OPEN = 6, EVENT_NAME = 7 };

typedef struct {
  uint32_t port;
  uint16_t event, value;
} ControlMessage;

static PortReceiver receiver;

static void tell(VirtioDevice *device, uint16_t event, uint16_t value, const char *text) {
  Chain chain;
  if (!virtio_take(device, QUEUE_CONTROL_IN, &chain)) return;
  const ControlMessage message = {.port = 0, .event = event, .value = value};
  size_t size = pieces_write(chain.write, chain.write_count, 0, &message, sizeof(message));
  if (text != NULL) size += pieces_write(chain.write, chain.write_count, size, text, strlen(text));
  virtio_give(device, QUEUE_CONTROL_IN, &chain, (uint32_t)size);
  virtio_interrupt(device, QUEUE_CONTROL_IN);
}

static void notify(VirtioDevice *device, unsigned queue) {
  Chain chain;
  if (queue == QUEUE_IN) {
    // There is room again.
    machine_kick(device->machine);
    return;
  }
  if (queue == QUEUE_CONTROL_IN) return;
  while (virtio_take(device, queue, &chain)) {
    if (queue == QUEUE_OUT) {
      for (int i = 0; i < chain.read_count; i++) {
        receiver(device->machine, chain.read[i].iov_base, chain.read[i].iov_len);
      }
    } else {
      ControlMessage message;
      if (pieces_read(chain.read, chain.read_count, 0, &message, sizeof(message)) == sizeof(message)) {
        if (message.event == EVENT_READY) tell(device, EVENT_ADD, 0, NULL);
        if (message.event == EVENT_PORT_READY) {
          tell(device, EVENT_NAME, 1, PROTOCOL_PORT);
          tell(device, EVENT_OPEN, 1, NULL);
        }
      }
    }
    virtio_give(device, queue, &chain, 0);
  }
  // Nobody waits for these answers but the driver, when its queue was full.
  virtio_interrupt(device, queue);
}

void port_init(Machine *machine, PortReceiver receive) {
  static const uint32_t config[3] = {0, 1, 0};  // Columns and rows, the number of ports, and a place for emergencies.
  receiver = receive;
  VirtioDevice *const device = &machine->devices[DEVICE_PORT];
  device->kind = 3;
  device->queue_count = QUEUE_COUNT;
  device->queue_size = 32;
  device->features = VIRTIO_CONSOLE_F_MULTIPORT;
  device->config = config;
  device->config_size = sizeof(config);
  device->notify = notify;
}

void port_send(Machine *machine, Buffer *waiting) {
  VirtioDevice *const device = &machine->devices[DEVICE_PORT];
  Chain chain;
  bool is_sent = false;
  while (waiting->count > 0 && virtio_take(device, QUEUE_IN, &chain)) {
    const size_t size =
        pieces_write(chain.write, chain.write_count, 0, buffer_front(waiting), waiting->count);
    buffer_drop(waiting, size);
    virtio_give(device, QUEUE_IN, &chain, (uint32_t)size);
    is_sent = true;
  }
  if (is_sent) virtio_interrupt(device, QUEUE_IN);
}
