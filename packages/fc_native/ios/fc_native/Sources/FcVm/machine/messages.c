// Messages without a connection: UDP, and the echo that ping uses.
#include <arpa/inet.h>
#include <errno.h>
#include <string.h>

#include "links.h"

#define LARGEST_MESSAGE 65507
#define UDP_HEAD 8
#define NAMES_PORT 53

static uint8_t message[LARGEST_MESSAGE];

static ssize_t send_pieces(const Link *link, const Packet *packet, size_t skip) {
  struct iovec pieces[CHAIN_PIECES];
  struct msghdr header = {.msg_iov = pieces};
  const int count = pieces_part(packet->pieces, packet->count, packet->skip + skip, packet->size - skip, pieces);
  header.msg_iovlen = count;
  return sendmsg(link->socket, &header, SEND_FLAGS);
}

void udp_send(Machine *machine, uint32_t from, uint16_t from_port, uint16_t to_port, const void *bytes, size_t size) {
  uint8_t head[UDP_HEAD] = {0};
  const uint16_t total = htons((uint16_t)(UDP_HEAD + size));
  memcpy(head, &from_port, 2);
  memcpy(head + 2, &to_port, 2);
  memcpy(head + 4, &total, 2);
  // Without a sum, which is allowed: the bytes never left this process.
  const struct iovec piece = {(void *)(uintptr_t)bytes, size};
  packet_send(machine, IPPROTO_UDP, from, head, sizeof(head), &piece, 1);
}

static void refuse(Machine *machine, const Link *link, int error) {
  uint8_t begin[8] = {0};
  const uint16_t size = htons(UDP_HEAD);
  memcpy(begin, &link->guest_port, 2);
  memcpy(begin + 2, &link->port, 2);
  memcpy(begin + 4, &size, 2);
  packet_refuse(machine, error == ECONNREFUSED ? 3 : error == EACCES ? 13 : 1, IPPROTO_UDP, link->address, begin);
}

void udp_from_guest(Machine *machine, const Packet *packet) {
  if (packet->head_size < UDP_HEAD) return;
  const size_t size = (size_t)(packet->head[4] << 8 | packet->head[5]);
  if (size < UDP_HEAD || size > packet->size) return;
  uint16_t ports[2];
  memcpy(ports, packet->head, sizeof(ports));
  if (packet->address == htonl(NAMES_ADDRESS) && ports[1] == htons(NAMES_PORT)) {
    const size_t got = pieces_read(packet->pieces, packet->count, packet->skip + UDP_HEAD, message, size - UDP_HEAD);
    names_ask(machine, ports[0], message, got);
    return;
  }
  Network *const network = machine->network;
  Link *link = link_find(network, LINK_UDP, packet->address, ports[1], ports[0]);
  if (link == NULL) {
    link = link_new(network, LINK_UDP, packet->address, ports[1], ports[0]);
    if (link == NULL) return;
    link->socket = link_connect(network, link->address, link->port, SOCK_DGRAM, 0, false);
    if (link->socket < 0 && errno != EACCES) {
      link->socket = link_connect(network, link->address, link->port, SOCK_DGRAM, 0, true);
    }
    if (link->socket < 0) {
      refuse(machine, link, errno);
      link_free(link);
      return;
    }
  }
  link->used_at = clock_now();
  Packet content = *packet;
  content.size = size;
  if (send_pieces(link, &content, UDP_HEAD) < 0 && errno != EAGAIN && errno != EMSGSIZE) {
    refuse(machine, link, errno);
    link_free(link);
  }
}

void echo_from_guest(Machine *machine, const Packet *packet) {
  if (packet->head_size < 8 || packet->size > sizeof(message) || packet->head[0] != 8) return;
  if (packet->address == htonl(GATEWAY_ADDRESS)) {
    pieces_read(packet->pieces, packet->count, packet->skip, message, packet->size);
    memset(message, 0, 4);
    const uint16_t sum = sum_end(sum_add(0, message, packet->size));
    memcpy(message + 2, &sum, 2);
    packet_send(machine, IPPROTO_ICMP, packet->address, message, packet->size, NULL, 0);
    return;
  }
  uint16_t name;
  memcpy(&name, packet->head + 4, 2);
  Network *const network = machine->network;
  Link *link = link_find(network, LINK_ECHO, packet->address, 0, name);
  if (link == NULL) {
    link = link_new(network, LINK_ECHO, packet->address, 0, name);
    if (link == NULL) return;
    // Systems let every program send echoes this way.
    link->socket = link_connect(network, link->address, 0, SOCK_DGRAM, IPPROTO_ICMP, false);
    if (link->socket < 0) {
      packet_refuse(machine, errno == EACCES ? 13 : 1, IPPROTO_ICMP, packet->address, packet->head);
      link_free(link);
      return;
    }
  }
  link->used_at = clock_now();
  send_pieces(link, packet, 0);
}

static void give_echo(Machine *machine, const Link *link, size_t size) {
  uint8_t *echo = message;
  // iOS puts the IP header in front, Linux does not.
  if (size >= 20 && echo[0] >> 4 == 4) {
    const size_t head = (size_t)(echo[0] & 15) * 4;
    if (head > size) return;
    echo += head;
    size -= head;
  }
  if (size < 8 || echo[0] != 0) return;
  // The system may have used a name of its own for it.
  memcpy(echo + 4, &link->guest_port, 2);
  memset(echo + 2, 0, 2);
  const uint16_t sum = sum_end(sum_add(0, echo, size));
  memcpy(echo + 2, &sum, 2);
  packet_send(machine, IPPROTO_ICMP, link->address, echo, size, NULL, 0);
}

void message_ready(Machine *machine, Link *link, short events) {
  (void)events;
  // Some at a time, so that a fast sender does not hold up the guest.
  for (int i = 0; i < 16 && !machine->network->lacks_room; i++) {
    const ssize_t got = recv(link->socket, message, sizeof(message), 0);
    if (got < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return;
      if (link->kind == LINK_UDP) refuse(machine, link, errno);
      link_free(link);
      return;
    }
    link->used_at = clock_now();
    if (link->kind == LINK_UDP) {
      udp_send(machine, link->address, link->port, link->guest_port, message, (size_t)got);
    } else {
      give_echo(machine, link, (size_t)got);
    }
  }
}
