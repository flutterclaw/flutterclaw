// TCP between the guest and this process. The guest believes that it speaks with the other side; here its connection
// ends and a socket of the app goes on. Nothing gets lost in between but by the guest itself, when it lacks memory.
#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "links.h"

enum { END = 1, BEGIN = 2, RESET = 4, PUSH = 8, CONFIRM = 16 };

#define TCP_HEAD 20
#define LARGEST_SEGMENT (PACKET_SIZE - 40)
#define WINDOW_SCALE 3
#define RESEND_NS (300ull * 1000000ull)
#define MOST_TRIES 8
// So much has to be free before the socket is read again, so that it is not read in crumbs.
#define READ_ROOM (32u * 1024)

typedef struct {
  uint32_t number, confirmed;
  uint8_t flags;
  uint32_t window;
  size_t head_size, size;
} Segment;

// --- Rings ---

static int ring_pieces(const Ring *ring, uint32_t skip, uint32_t size, struct iovec pieces[2]) {
  if (size == 0) return 0;
  const uint32_t start = (ring->start + skip) % RING_SIZE;
  const uint32_t first = size < RING_SIZE - start ? size : RING_SIZE - start;
  pieces[0] = (struct iovec){ring->bytes + start, first};
  pieces[1] = (struct iovec){ring->bytes, size - first};
  return first == size ? 1 : 2;
}

static bool ring_exists(Ring *ring) {
  if (ring->bytes == NULL) ring->bytes = malloc(RING_SIZE);
  return ring->bytes != NULL;
}

static int ring_room(const Ring *ring, struct iovec pieces[2]) {
  return ring_pieces(ring, ring->count, RING_SIZE - ring->count, pieces);
}

static void ring_drop(Ring *ring, uint32_t size) {
  ring->start = (ring->start + size) % RING_SIZE;
  ring->count -= size;
}

// --- Segments to the guest ---

static bool send_segment(Machine *machine, const Link *link, uint8_t flags, uint32_t number, uint32_t skip,
                         uint32_t size) {
  uint8_t head[TCP_HEAD + 8] = {0};
  const uint32_t values[2] = {htonl(number), htonl(link->expected)};
  const uint32_t room = RING_SIZE - link->to_outside.count;
  const uint32_t window = (flags & BEGIN) != 0 || link->scale == 0 ? room : room >> WINDOW_SCALE;
  const uint16_t limited = htons(window > 65535 ? 65535 : (uint16_t)window);
  size_t head_size = TCP_HEAD;
  memcpy(head, &link->port, 2);
  memcpy(head + 2, &link->guest_port, 2);
  memcpy(head + 4, values, sizeof(values));
  if ((flags & BEGIN) != 0) {
    const uint8_t options[8] = {2, 4, LARGEST_SEGMENT >> 8, LARGEST_SEGMENT & 255, 1, 3, 3, WINDOW_SCALE};
    memcpy(head + TCP_HEAD, options, sizeof(options));
    // Larger windows only if the guest speaks of them.
    head_size += link->scale == 0 ? 4 : 8;
  }
  head[12] = (uint8_t)(head_size / 4 << 4);
  head[13] = flags;
  memcpy(head + 14, &limited, 2);
  struct iovec pieces[2];
  const int count = ring_pieces(&link->to_guest, skip, size, pieces);
  return packet_send(machine, IPPROTO_TCP, link->address, head, head_size, pieces, count);
}

// Answers something that belongs to no connection.
static void send_reset(Machine *machine, const Packet *packet, const Segment *segment) {
  Link link = {.address = packet->address};
  memcpy(&link.guest_port, packet->head, 2);
  memcpy(&link.port, packet->head + 2, 2);
  link.expected = segment->number + (uint32_t)segment->size + ((segment->flags & (BEGIN | END)) != 0);
  const bool has_confirmed = (segment->flags & CONFIRM) != 0;
  send_segment(machine, &link, has_confirmed ? RESET : RESET | CONFIRM, has_confirmed ? segment->confirmed : 0, 0, 0);
}

static void break_off(Machine *machine, Link *link) {
  send_segment(machine, link, RESET | CONFIRM, link->newest, 0, 0);
  // The other side hears the same, instead of an orderly end.
  const struct linger at_once = {.l_onoff = 1};
  setsockopt(link->socket, SOL_SOCKET, SO_LINGER, &at_once, sizeof(at_once));
  link_free(link);
}

void tcp_push(Machine *machine, Link *link) {
  if (!link->is_open) return;
  if (!link->is_accepted) {
    if (link->next == link->oldest && send_segment(machine, link, BEGIN | CONFIRM, link->oldest, 0, 0)) {
      link->next = link->oldest + 1;
      link->owes_answer = false;
    }
  }
  while (link->is_accepted && !link->has_sent_end) {
    const uint32_t under_way = link->next - link->oldest;
    const uint32_t left = link->to_guest.count - under_way;
    if (left == 0) {
      if (!link->outside_is_done || !send_segment(machine, link, END | CONFIRM, link->next, 0, 0)) break;
      link->has_sent_end = true;
      link->next++;
      link->owes_answer = false;
      break;
    }
    const uint32_t room = link->window > under_way ? link->window - under_way : 0;
    uint32_t part = left < link->segment ? left : link->segment;
    if (part > room) {
      // Better one large piece later than many small ones now.
      if (room < link->segment && under_way > 0) break;
      part = room;
    }
    if (part == 0 || !send_segment(machine, link, PUSH | CONFIRM, link->next, under_way, part)) break;
    link->next += part;
    link->owes_answer = false;
  }
  if ((int32_t)(link->next - link->newest) > 0) link->newest = link->next;
  if (link->next == link->oldest) {
    link->resend_at = 0;
  } else if (link->resend_at == 0) {
    link->resend_at = clock_now() + (RESEND_NS << link->tries);
  }
  if (link->owes_answer && send_segment(machine, link, CONFIRM, link->next, 0, 0)) link->owes_answer = false;
}

void tcp_resend(Machine *machine, Link *link) {
  if (link->tries == MOST_TRIES) {
    break_off(machine, link);
    return;
  }
  link->tries++;
  link->resend_at = 0;
  link->next = link->oldest;
  link->has_sent_end = false;
  tcp_push(machine, link);
}

// --- From the outside ---

static void read_outside(Machine *machine, Link *link) {
  if (!ring_exists(&link->to_guest)) {
    break_off(machine, link);
    return;
  }
  while (link->to_guest.count < RING_SIZE && !link->outside_is_done) {
    struct iovec pieces[2];
    struct msghdr message = {.msg_iov = pieces};
    message.msg_iovlen = ring_room(&link->to_guest, pieces);
    const ssize_t got = recvmsg(link->socket, &message, 0);
    if (got > 0) {
      link->to_guest.count += (uint32_t)got;
      link->used_at = clock_now();
    } else if (got == 0) {
      link->outside_is_done = true;
    } else if (errno != EINTR) {
      if (errno == EAGAIN || errno == EWOULDBLOCK) break;
      break_off(machine, link);
      return;
    }
  }
  tcp_push(machine, link);
}

// Gives what waits to the outside. Returns false when the connection broke and is gone.
static bool write_outside(Machine *machine, Link *link) {
  while (link->to_outside.count > 0) {
    struct iovec pieces[2];
    struct msghdr message = {.msg_iov = pieces};
    message.msg_iovlen = ring_pieces(&link->to_outside, 0, link->to_outside.count, pieces);
    const ssize_t sent = sendmsg(link->socket, &message, SEND_FLAGS);
    if (sent < 0 && errno == EINTR) continue;
    if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return true;
    if (sent < 0) {
      break_off(machine, link);
      return false;
    }
    // The guest waits when it was told that little fits.
    if (link->to_outside.count > RING_SIZE / 2) link->owes_answer = true;
    ring_drop(&link->to_outside, (uint32_t)sent);
  }
  if (link->guest_is_done && !link->is_shut) {
    link->is_shut = true;
    shutdown(link->socket, SHUT_WR);
  }
  return true;
}

static void cannot_reach(Machine *machine, Link *link, int error) {
  if (!link->tried_other) {
    link->tried_other = true;
    Network *const network = machine->network;
    const int other = link_connect(network, link->address, link->port, SOCK_STREAM, 0, true);
    if (other >= 0) {
      if (link->socket >= 0) close(link->socket);
      link->socket = other;
      return;
    }
  }
  if (error == ECONNREFUSED || error == ECONNRESET) {
    send_segment(machine, link, RESET | CONFIRM, 0, 0, 0);
  } else {
    // Programs of the guest say "host is unreachable" then, and not that somebody refused.
    uint8_t begin[8];
    const uint32_t number = htonl(link->expected - 1);
    memcpy(begin, &link->guest_port, 2);
    memcpy(begin + 2, &link->port, 2);
    memcpy(begin + 4, &number, 4);
    packet_refuse(machine, error == EACCES ? 13 : 1, IPPROTO_TCP, link->address, begin);
  }
  link_free(link);
}

short tcp_wanted(const Link *link) {
  if (!link->is_open) return POLLOUT;
  short events = 0;
  if (!link->outside_is_done && RING_SIZE - link->to_guest.count >= READ_ROOM) events |= POLLIN;
  if (link->to_outside.count > 0) events |= POLLOUT;
  return events;
}

void tcp_ready(Machine *machine, Link *link, short events) {
  if (!link->is_open) {
    int error = 0;
    socklen_t size = sizeof(error);
    if (getsockopt(link->socket, SOL_SOCKET, SO_ERROR, &error, &size) != 0) error = errno;
    if (error != 0) {
      cannot_reach(machine, link, error);
      return;
    }
    link->is_open = true;
    tcp_push(machine, link);
    return;
  }
  if ((events & POLLOUT) != 0) {
    if (!write_outside(machine, link)) return;
    tcp_push(machine, link);
  }
  if ((events & (POLLIN | POLLHUP | POLLERR)) != 0) read_outside(machine, link);
}

// --- From the guest ---

static bool read_segment(const Packet *packet, Segment *segment) {
  if (packet->head_size < TCP_HEAD) return false;
  uint32_t values[2];
  memcpy(values, packet->head + 4, sizeof(values));
  segment->number = ntohl(values[0]);
  segment->confirmed = ntohl(values[1]);
  segment->head_size = (size_t)(packet->head[12] >> 4) * 4;
  segment->flags = packet->head[13];
  segment->window = (uint32_t)(packet->head[14] << 8 | packet->head[15]);
  if (segment->head_size < TCP_HEAD || segment->head_size > packet->size) return false;
  segment->size = packet->size - segment->head_size;
  return true;
}

static void read_options(Link *link, const Packet *packet, const Segment *segment) {
  size_t at = TCP_HEAD;
  const size_t end = segment->head_size < packet->head_size ? segment->head_size : packet->head_size;
  link->segment = 536;
  while (at < end && packet->head[at] != 0) {
    if (packet->head[at] == 1) {
      at++;
      continue;
    }
    if (at + 1 >= end || packet->head[at + 1] < 2 || at + packet->head[at + 1] > end) return;
    if (packet->head[at] == 2 && packet->head[at + 1] == 4) {
      link->segment = (uint32_t)(packet->head[at + 2] << 8 | packet->head[at + 3]);
    }
    // Kept plus one, so that 0 means that the guest did not speak of it.
    if (packet->head[at] == 3 && packet->head[at + 1] == 3 && packet->head[at + 2] < 15) {
      link->scale = (uint8_t)(packet->head[at + 2] + 1);
    }
    at += packet->head[at + 1];
  }
  if (link->segment > LARGEST_SEGMENT) link->segment = LARGEST_SEGMENT;
  if (link->segment < 64) link->segment = 64;
}

static void begin(Machine *machine, const Packet *packet, const Segment *segment) {
  Network *const network = machine->network;
  uint16_t ports[2];
  memcpy(ports, packet->head, sizeof(ports));
  Link *const link = link_new(network, LINK_TCP, packet->address, ports[1], ports[0]);
  if (link == NULL) return;  // The guest asks again after a second.
  read_options(link, packet, segment);
  link->expected = segment->number + 1;
  network->first_number += 0x10000u + (uint32_t)(clock_now() >> 6);
  link->oldest = link->next = link->newest = network->first_number;
  link->window = segment->window;
  link->socket = link_connect(network, link->address, link->port, SOCK_STREAM, 0, false);
  if (link->socket < 0) {
    if (errno == EACCES) link->tried_other = true;
    cannot_reach(machine, link, errno);
  }
}

static void take_confirmation(Link *link, const Segment *segment) {
  const uint32_t confirmed = segment->confirmed - link->oldest;
  if (confirmed > link->newest - link->oldest) return;
  const uint32_t window = segment->window << (link->scale > 0 ? link->scale - 1 : 0);
  if (confirmed == 0) {
    // Three times the same says that something is missing behind it.
    if (segment->size == 0 && window == link->window && link->next != link->oldest && ++link->repeated == 3) {
      link->next = link->oldest;
      link->has_sent_end = false;
    }
    link->window = window;
    return;
  }
  link->window = window;
  link->repeated = 0;
  link->tries = 0;
  link->resend_at = 0;
  uint32_t data = confirmed;
  if (!link->is_accepted) {
    link->is_accepted = true;
    data--;
  }
  if (data > link->to_guest.count) data = link->to_guest.count;
  if (data > 0) ring_drop(&link->to_guest, data);
  link->oldest = segment->confirmed;
  if ((int32_t)(link->next - link->oldest) < 0) link->next = link->oldest;
}

// Takes data as far as there is room. Returns false when the connection broke and is gone.
static bool take_data(Machine *machine, Link *link, const Packet *packet, const Segment *segment) {
  // What was already taken may come again in front of what is new.
  const uint32_t known = link->expected - segment->number;
  const bool has_end = (segment->flags & END) != 0;
  if (segment->size == 0 && !has_end) return true;
  link->owes_answer = true;
  if (known > segment->size || link->guest_is_done) return true;
  size_t size = segment->size - known;
  const uint32_t room = RING_SIZE - link->to_outside.count;
  const bool is_complete = size <= room;
  if (!is_complete) size = room;
  if (size > 0) {
    struct iovec from[CHAIN_PIECES], to[2];
    const int count = pieces_part(packet->pieces, packet->count, packet->skip + segment->head_size + known, size, from);
    if (!ring_exists(&link->to_outside)) return true;
    const int places = ring_room(&link->to_outside, to);
    size_t done = 0;
    for (int i = 0; i < count; i++) done += pieces_write(to, places, done, from[i].iov_base, from[i].iov_len);
    link->to_outside.count += (uint32_t)done;
    link->expected += (uint32_t)done;
    link->used_at = clock_now();
  }
  if (has_end && is_complete) {
    link->guest_is_done = true;
    link->expected++;
    link->used_at = clock_now();
  }
  return write_outside(machine, link);
}

void tcp_from_guest(Machine *machine, const Packet *packet) {
  Segment segment;
  uint16_t ports[2];
  if (!read_segment(packet, &segment)) return;
  memcpy(ports, packet->head, sizeof(ports));
  Link *const link = link_find(machine->network, LINK_TCP, packet->address, ports[1], ports[0]);
  const bool is_begin = (segment.flags & (BEGIN | CONFIRM)) == BEGIN;
  if (link == NULL) {
    if ((segment.flags & RESET) != 0) return;
    if (is_begin) {
      begin(machine, packet, &segment);
    } else {
      send_reset(machine, packet, &segment);
    }
    return;
  }
  if ((segment.flags & RESET) != 0) {
    if (segment.number == link->expected) break_off(machine, link);
    return;
  }
  if (is_begin) {
    // The same question again, or a new connection between the same ports after the guest forgot the old one.
    if (segment.number + 1 != link->expected) {
      break_off(machine, link);
      begin(machine, packet, &segment);
    }
    return;
  }
  if (!link->is_open || (segment.flags & CONFIRM) == 0) return;
  take_confirmation(link, &segment);
  if (!link->is_accepted || !take_data(machine, link, packet, &segment)) return;
  if (link->guest_is_done && link->has_sent_end && link->oldest == link->newest && link->to_outside.count == 0) {
    // Both sides are done and know it.
    if (link->owes_answer) send_segment(machine, link, CONFIRM, link->next, 0, 0);
    link_free(link);
    return;
  }
  tcp_push(machine, link);
}
