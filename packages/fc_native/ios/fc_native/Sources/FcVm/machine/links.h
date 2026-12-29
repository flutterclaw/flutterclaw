// What the files of the network share.
//
// A link is one conversation of the guest: a TCP connection, or the UDP or echo messages between two places. Each has a
// socket of the app. Addresses and ports are kept in network byte order.
#ifndef FCVM_LINKS_H
#define FCVM_LINKS_H

#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/uio.h>

#include "network.h"

#define GUEST_ADDRESS 0x0a00020fu    // 10.0.2.15
#define GATEWAY_ADDRESS 0x0a000202u  // 10.0.2.2, where only echoes are answered
#define NAMES_ADDRESS 0x0a000203u    // 10.0.2.3

#define MAX_LINKS 256
// The largest packet of IPv4 that is a multiple of 8, so that a packet carries much for its price.
#define PACKET_SIZE 65520
#define RING_SIZE (256u * 1024)

// A socket whose other side is gone must not end the app.
#ifdef SO_NOSIGPIPE
#define SEND_FLAGS 0
#else
#define SEND_FLAGS MSG_NOSIGNAL
#endif

typedef struct {
  uint8_t *bytes;  // Made when it is needed.
  uint32_t start, count;
} Ring;

typedef struct Link {
  enum { LINK_FREE, LINK_TCP, LINK_UDP, LINK_ECHO } kind;
  int socket;
  int polled;  // Its place among the descriptors of this round, or -1.
  uint32_t address;
  uint16_t port, guest_port;
  uint64_t used_at;

  // TCP, with the guest as the other side. Numbers of it as in RFC 9293.
  bool is_open;        // The connection to the outside stands.
  bool is_accepted;    // The guest knows that.
  bool tried_other;    // The other address of the same name was tried.
  bool guest_is_done, outside_is_done;  // No more data comes from there.
  bool is_shut;        // The outside knows that the guest is done.
  bool has_sent_end;
  bool owes_answer;
  uint8_t scale;
  uint32_t segment;
  uint32_t oldest, next, newest;  // Of what goes to the guest: not confirmed yet, sent next, sent ever.
  uint32_t window, expected;
  uint32_t repeated;   // Confirmations that say nothing new.
  uint32_t tries;
  uint64_t resend_at;  // 0 when nothing is under way.
  Ring to_guest, to_outside;
} Link;

typedef struct Names Names;

struct Network {
  Link links[MAX_LINKS];
  int link_count;  // All links are among the first so many.
  bool lacks_room; // A packet did not fit into the queue of the guest.
  uint32_t first_number;
  Names *names;
};

// --- network.c ---
Link *link_find(Network *network, int kind, uint32_t address, uint16_t port, uint16_t guest_port);
// A free place, if need be that of the messages that were quiet for the longest time.
Link *link_new(Network *network, int kind, uint32_t address, uint16_t port, uint16_t guest_port);
void link_free(Link *link);
// Connects a socket of the kind `type` to where the guest means. Returns it, or -1 with errno. EACCES means that the
// guest may not go there: to the phone itself, and to addresses that are no single place.
int link_connect(Network *network, uint32_t address, uint16_t port, int type, int protocol, bool other_address);
// Sends a packet to the guest. Returns false when it has no room; `lacks_room` is set then.
bool packet_send(Machine *machine, uint8_t protocol, uint32_t from, const void *head, size_t head_size,
                 const struct iovec *data, int count);
// Says why something cannot be reached, with the beginning of the packet that is concerned.
void packet_refuse(Machine *machine, uint8_t code, uint8_t protocol, uint32_t address, const uint8_t begin[8]);
uint32_t sum_add(uint32_t sum, const void *bytes, size_t size);
uint16_t sum_end(uint32_t sum);

typedef struct {
  uint8_t protocol;
  uint32_t address;       // Where it goes.
  uint8_t head[60];       // The beginning of what follows the IP header.
  size_t head_size;
  size_t size;            // All that follows the IP header.
  const struct iovec *pieces;  // The whole request of the driver ...
  int count;
  size_t skip;                 // ... and where in it that begins.
} Packet;

// --- tcp.c ---
void tcp_from_guest(Machine *machine, const Packet *packet);
void tcp_ready(Machine *machine, Link *link, short events);
short tcp_wanted(const Link *link);
// Sends whatever can and has to be sent.
void tcp_push(Machine *machine, Link *link);
void tcp_resend(Machine *machine, Link *link);

// --- messages.c ---
void udp_from_guest(Machine *machine, const Packet *packet);
void echo_from_guest(Machine *machine, const Packet *packet);
void message_ready(Machine *machine, Link *link, short events);
void udp_send(Machine *machine, uint32_t from, uint16_t from_port, uint16_t to_port, const void *bytes, size_t size);

// --- names.c ---
bool names_init(Machine *machine);
void names_free(Machine *machine);
void names_ask(Machine *machine, uint16_t guest_port, const uint8_t *query, size_t size);
void names_answer(Machine *machine);
// The IPv6 address behind an address that the guest was told. Returns false when there is none. `is_invented` says that
// the address itself does not exist.
bool names_other(Network *network, uint32_t address, struct in6_addr *other, bool *is_invented);

#endif
