// What the engine and /init of the guest (tool/iphone_linux/init) say to each other over their port.
//
// Both are little endian, and both come with the same version of the app. A message is its head and `size` bytes. Texts
// in it end with a zero.
#ifndef FCVM_PROTOCOL_H
#define FCVM_PROTOCOL_H

#include <stdint.h>

#define PROTOCOL_PORT "flutterclaw"
#define PROTOCOL_LARGEST (4u << 20)
// So much input may be on its way to one command before it has taken some.
#define PROTOCOL_CREDIT (64u << 10)

typedef struct {
  uint32_t size, kind, command;
} MessageHead;

enum {
  // From the engine.
  TO_RUN = 1,       // RunHead, then the texts: owner, directory, for each mount "r" or "w" and its place, arguments,
                    // environment. A mount is called `<command>.<number>` at the file server.
  TO_INPUT = 2,
  TO_CLOSE_INPUT = 3,
  TO_RESIZE = 4,    // Two uint16_t: columns and rows.
  TO_SIGNAL = 5,    // int32_t. For the command and everything it started.
  TO_FORGET = 6,    // The owner.
  TO_INSTALL = 7,   // uint64_t: the clock of the phone. Then the version and the packages. The unpacked archive
                    // follows as input.
  TO_SHUT_DOWN = 8,

  // From the guest.
  FROM_READY = 32,      // The version of the system on the disk, or nothing.
  FROM_OUTPUT = 33,
  FROM_ENDED = 34,      // EndBody. After all output.
  FROM_GONE = 35,       // Nothing of the command lives any more, when FROM_ENDED did not say so already.
  FROM_TAKEN = 36,      // uint32_t: so many bytes of the input were taken.
  FROM_INSTALLED = 37,  // As FROM_READY, whenever it changes.
  FROM_NOTE = 38,       // For the log.
};

typedef struct {
  uint64_t realtime_ns;  // The clock of the phone.
  uint16_t columns, rows;
  uint32_t mounts, arguments, environment;
} RunHead;

// Both in one message: whoever hears of the end asks at once whether the machine may rest.
typedef struct {
  int32_t code;
  uint32_t is_gone;  // Nothing of the command lives any more.
} EndBody;

#endif
