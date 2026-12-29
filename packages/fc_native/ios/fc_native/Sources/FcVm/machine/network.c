#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <netinet/tcp.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifndef __APPLE__
#include <sys/random.h>
#endif

#include "descriptors.h"
#include "links.h"

#define VIRTIO_NET_F_CSUM (1ull << 0)
#define VIRTIO_NET_F_GUEST_CSUM (1ull << 1)
#define VIRTIO_NET_F_MTU (1ull << 3)
#define VIRTIO_NET_F_MAC (1ull << 5)
#define VIRTIO_NET_F_MRG_RXBUF (1ull << 15)
#define NET_HEAD 12
#define ETHERNET_HEAD 14
#define IP_HEAD 20
#define CHECKED 2  // The driver need not add up the bytes again: they never left this process.

enum { QUEUE_TO_GUEST, QUEUE_FROM_GUEST, QUEUE_COUNT };

#define MESSAGES_QUIET_NS (90ull * 1000000000ull)
#define TCP_HALF_QUIET_NS (300ull * 1000000000ull)

static const uint8_t guest_place[6] = {0x02, 0x66, 0x63, 0x00, 0x00, 0x0f};
static const uint8_t own_place[6] = {0x02, 0x66, 0x63, 0x00, 0x00, 0x02};

// --- Links ---

Link *link_find(Network *network, int kind, uint32_t address, uint16_t port, uint16_t guest_port) {
  for (int i = 0; i < network->link_count; i++) {
    Link *const link = &network->links[i];
    if ((int)link->kind == kind && link->guest_port == guest_port && link->port == port && link->address == address) {
      return link;
    }
  }
  return NULL;
}

Link *link_new(Network *network, int kind, uint32_t address, uint16_t port, uint16_t guest_port) {
  Link *found = NULL, *quiet = NULL;
  for (int i = 0; i < MAX_LINKS && found == NULL; i++) {
    Link *const link = &network->links[i];
    if (link->kind == LINK_FREE) {
      found = link;
      if (i >= network->link_count) network->link_count = i + 1;
    } else if (link->kind != LINK_TCP && (quiet == NULL || link->used_at < quiet->used_at)) {
      quiet = link;
    }
  }
  if (found == NULL && quiet != NULL) {
    link_free(quiet);
    found = quiet;
  }
  if (found == NULL) return NULL;
  *found = (Link){.kind = kind, .socket = -1, .polled = -1, .address = address, .port = port,
                  .guest_port = guest_port, .used_at = clock_now()};
  return found;
}

void link_free(Link *link) {
  if (link->socket >= 0) close(link->socket);
  free(link->to_guest.bytes);
  free(link->to_outside.bytes);
  *link = (Link){.kind = LINK_FREE, .socket = -1, .polled = -1};
}

// Whether an address is the phone itself, or none that one can speak with. The gateway of the app listens on the
// phone, and commands must not get behind it from the inside.
static bool is_forbidden(const struct sockaddr *target) {
  if (target->sa_family == AF_INET) {
    const uint32_t address = ntohl(((const struct sockaddr_in *)target)->sin_addr.s_addr);
    if (address >> 24 == 0 || address >> 24 == 127 || address >> 28 >= 14 || address == GUEST_ADDRESS ||
        address == GATEWAY_ADDRESS || address == NAMES_ADDRESS) {
      return true;
    }
  } else {
    const struct in6_addr *const address = &((const struct sockaddr_in6 *)target)->sin6_addr;
    if (IN6_IS_ADDR_UNSPECIFIED(address) || IN6_IS_ADDR_LOOPBACK(address) || IN6_IS_ADDR_MULTICAST(address) ||
        IN6_IS_ADDR_LINKLOCAL(address) || IN6_IS_ADDR_V4MAPPED(address) || IN6_IS_ADDR_V4COMPAT(address)) {
      return true;
    }
  }
  struct ifaddrs *own;
  if (getifaddrs(&own) != 0) return true;
  bool is_own = false;
  for (const struct ifaddrs *each = own; each != NULL && !is_own; each = each->ifa_next) {
    if (each->ifa_addr == NULL || each->ifa_addr->sa_family != target->sa_family) continue;
    if (target->sa_family == AF_INET) {
      is_own = ((const struct sockaddr_in *)each->ifa_addr)->sin_addr.s_addr ==
               ((const struct sockaddr_in *)target)->sin_addr.s_addr;
    } else {
      is_own = memcmp(&((const struct sockaddr_in6 *)each->ifa_addr)->sin6_addr,
                      &((const struct sockaddr_in6 *)target)->sin6_addr, sizeof(struct in6_addr)) == 0;
    }
  }
  freeifaddrs(own);
  return is_own;
}

int link_connect(Network *network, uint32_t address, uint16_t port, int type, int protocol, bool other_address) {
  struct sockaddr_in four = {.sin_family = AF_INET, .sin_port = port, .sin_addr.s_addr = address};
  struct sockaddr_in6 six = {.sin6_family = AF_INET6, .sin6_port = port};
  bool is_invented = false;
  const bool has_other = names_other(network, address, &six.sin6_addr, &is_invented);
  if (other_address && !has_other) {
    errno = EHOSTUNREACH;
    return -1;
  }
  const bool is_six = has_other && (is_invented || other_address);
  const struct sockaddr *const target = is_six ? (const struct sockaddr *)&six : (const struct sockaddr *)&four;
  if (is_forbidden(target)) {
    errno = EACCES;
    return -1;
  }
  const int made = descriptor_for_guest(socket(is_six ? AF_INET6 : AF_INET, type, protocol));
  if (made < 0) return -1;
  fcntl(made, F_SETFL, O_NONBLOCK);
  fcntl(made, F_SETFD, FD_CLOEXEC);
  const int yes = 1;
#ifdef SO_NOSIGPIPE
  setsockopt(made, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
#endif
  // The guest has already collected small pieces, if its program wanted that.
  if (type == SOCK_STREAM) setsockopt(made, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
  if (connect(made, target, is_six ? sizeof(six) : sizeof(four)) != 0 && errno != EINPROGRESS) {
    const int error = errno;
    close(made);
    errno = error;
    return -1;
  }
  return made;
}

// --- Packets to the guest ---

uint32_t sum_add(uint32_t sum, const void *bytes, size_t size) {
  const uint8_t *const at = bytes;
  uint64_t total = sum;
  for (size_t i = 0; i + 1 < size; i += 2) total += (uint32_t)(at[i] << 8 | at[i + 1]);
  if (size % 2 != 0) total += (uint32_t)at[size - 1] << 8;
  while (total >> 16 != 0) total = (total & 0xffff) + (total >> 16);
  return (uint32_t)total;
}

uint16_t sum_end(uint32_t sum) { return htons((uint16_t)~sum); }

// Writes pieces one after the other into as many buffers of the driver as they need.
static bool deliver(Machine *machine, const struct iovec *pieces, int count, size_t size) {
  VirtioDevice *const device = &machine->devices[DEVICE_NETWORK];
  // Large, and only this thread is ever here.
  static Chain first, more;
  struct {
    uint16_t head;
    uint32_t size;
  } used[64];
  uint16_t chains = 0;
  size_t left = size, skip = 0;
  int piece = 0;
  while (left > 0) {
    Chain *const chain = chains == 0 ? &first : &more;
    if (chains == 64 || !virtio_take(device, QUEUE_TO_GUEST, chain)) {
      while (chains-- > 0) virtio_untake(device, QUEUE_TO_GUEST);
      machine->network->lacks_room = true;
      return false;
    }
    uint32_t filled = 0;
    while (left > 0 && filled < chain->write_size) {
      const size_t part = pieces_write(chain->write, chain->write_count, filled,
                                       (const uint8_t *)pieces[piece].iov_base + skip, pieces[piece].iov_len - skip);
      filled += (uint32_t)part;
      skip += part;
      left -= part;
      while (piece < count && skip == pieces[piece].iov_len) {
        piece++;
        skip = 0;
      }
    }
    used[chains].head = chain->head;
    used[chains++].size = filled;
  }
  pieces_write(first.write, first.write_count, 10, &chains, sizeof(chains));
  for (uint16_t i = 0; i < chains; i++) {
    const Chain given = {.head = used[i].head};
    virtio_give(device, QUEUE_TO_GUEST, &given, used[i].size);
  }
  virtio_interrupt(device, QUEUE_TO_GUEST);
  return true;
}

bool packet_send(Machine *machine, uint8_t protocol, uint32_t from, const void *head, size_t head_size,
                 const struct iovec *data, int count) {
  uint8_t begin[NET_HEAD + ETHERNET_HEAD + IP_HEAD] = {CHECKED};
  uint8_t *const ethernet = begin + NET_HEAD, *const ip = ethernet + ETHERNET_HEAD;
  struct iovec pieces[6] = {{begin, sizeof(begin)}, {(void *)(uintptr_t)head, head_size}};
  int used = 2;
  size_t size = IP_HEAD + head_size;
  for (int i = 0; i < count; i++) {
    if (data[i].iov_len == 0) continue;
    pieces[used++] = data[i];
    size += data[i].iov_len;
  }
  memcpy(ethernet, guest_place, 6);
  memcpy(ethernet + 6, own_place, 6);
  ethernet[12] = 0x08;
  ip[0] = 0x45;
  ip[2] = (uint8_t)(size >> 8);
  ip[3] = (uint8_t)size;
  ip[6] = 0x40;
  ip[8] = 64;
  ip[9] = protocol;
  const uint32_t to = htonl(GUEST_ADDRESS);
  memcpy(ip + 12, &from, 4);
  memcpy(ip + 16, &to, 4);
  const uint16_t sum = sum_end(sum_add(0, ip, IP_HEAD));
  memcpy(ip + 10, &sum, 2);
  return deliver(machine, pieces, used, NET_HEAD + ETHERNET_HEAD + size);
}

void packet_refuse(Machine *machine, uint8_t code, uint8_t protocol, uint32_t address, const uint8_t begin[8]) {
  uint8_t message[8 + IP_HEAD + 8] = {3, code};
  uint8_t *const ip = message + 8;
  const uint32_t guest = htonl(GUEST_ADDRESS);
  ip[0] = 0x45;
  ip[3] = IP_HEAD + 8;
  ip[8] = 64;
  ip[9] = protocol;
  memcpy(ip + 12, &guest, 4);
  memcpy(ip + 16, &address, 4);
  memcpy(ip + IP_HEAD, begin, 8);
  const uint16_t sum = sum_end(sum_add(0, message, sizeof(message)));
  memcpy(message + 2, &sum, 2);
  packet_send(machine, IPPROTO_ICMP, htonl(GATEWAY_ADDRESS), message, sizeof(message), NULL, 0);
}

// --- Packets from the guest ---

static void answer_arp(Machine *machine, const uint8_t *question) {
  // Every address but its own is reached through this place.
  const uint32_t guest = htonl(GUEST_ADDRESS);
  if (question[7] != 1 || memcmp(question + 24, &guest, 4) == 0) return;
  uint8_t answer[NET_HEAD + ETHERNET_HEAD + 28] = {0};
  uint8_t *const ethernet = answer + NET_HEAD, *const arp = ethernet + ETHERNET_HEAD;
  memcpy(ethernet, question + 8, 6);
  memcpy(ethernet + 6, own_place, 6);
  ethernet[12] = 0x08;
  ethernet[13] = 0x06;
  memcpy(arp, question, 6);
  arp[7] = 2;
  memcpy(arp + 8, own_place, 6);
  memcpy(arp + 14, question + 24, 4);
  memcpy(arp + 18, question + 8, 10);
  const struct iovec piece = {answer, sizeof(answer)};
  deliver(machine, &piece, 1, sizeof(answer));
}

static void from_guest(Machine *machine, const Chain *chain) {
  uint8_t begin[NET_HEAD + ETHERNET_HEAD + 60];
  const size_t got = pieces_read(chain->read, chain->read_count, 0, begin, sizeof(begin));
  if (got < NET_HEAD + ETHERNET_HEAD + IP_HEAD) return;
  const uint8_t *const ethernet = begin + NET_HEAD, *const ip = ethernet + ETHERNET_HEAD;
  if (ethernet[12] != 0x08) return;
  if (ethernet[13] == 0x06 && got >= NET_HEAD + ETHERNET_HEAD + 28) answer_arp(machine, ip);
  if (ethernet[13] != 0x00) return;
  const size_t ip_head = (size_t)(ip[0] & 15) * 4, ip_size = (size_t)(ip[2] << 8 | ip[3]);
  const uint32_t guest = htonl(GUEST_ADDRESS);
  // Pieces of larger packets are dropped: no protocol here needs them with this size of a packet.
  if (ip[0] >> 4 != 4 || ip_head < IP_HEAD || ip_size < ip_head || (ip[6] & 0x3f) != 0 || ip[7] != 0 ||
      memcmp(ip + 12, &guest, 4) != 0 || chain->read_size < NET_HEAD + ETHERNET_HEAD + ip_size) {
    return;
  }
  Packet packet = {.protocol = ip[9], .size = ip_size - ip_head, .pieces = chain->read, .count = chain->read_count,
                   .skip = NET_HEAD + ETHERNET_HEAD + ip_head};
  memcpy(&packet.address, ip + 16, 4);
  packet.head_size = pieces_read(chain->read, chain->read_count, packet.skip, packet.head,
                                 packet.size < sizeof(packet.head) ? packet.size : sizeof(packet.head));
  if (packet.protocol == IPPROTO_TCP) tcp_from_guest(machine, &packet);
  if (packet.protocol == IPPROTO_UDP) udp_from_guest(machine, &packet);
  if (packet.protocol == IPPROTO_ICMP) echo_from_guest(machine, &packet);
}

static void push_all(Machine *machine, bool only_owed) {
  Network *const network = machine->network;
  for (int i = 0; i < network->link_count; i++) {
    Link *const link = &network->links[i];
    if (link->kind == LINK_TCP && (!only_owed || link->owes_answer)) tcp_push(machine, link);
  }
}

static void notify(VirtioDevice *device, unsigned queue) {
  Machine *const machine = device->machine;
  if (queue == QUEUE_TO_GUEST) {
    if (!machine->network->lacks_room) return;
    machine->network->lacks_room = false;
    push_all(machine, false);
    return;
  }
  static Chain chain;
  bool has_any = false;
  while (virtio_take(device, queue, &chain)) {
    from_guest(machine, &chain);
    virtio_give(device, queue, &chain, 0);
    has_any = true;
  }
  if (!has_any) return;
  virtio_interrupt(device, queue);
  // One confirmation for all that came at once.
  push_all(machine, true);
}

// --- For the loop of the machine ---

bool network_init(Machine *machine) {
  static struct {
    uint8_t place[6];
    uint16_t status, pairs, size;
  } config = {.size = PACKET_SIZE};
  memcpy(config.place, guest_place, 6);
  Network *const network = calloc(1, sizeof(Network));
  if (network == NULL) return false;
  machine->network = network;
#ifdef __APPLE__
  arc4random_buf(&network->first_number, sizeof(network->first_number));
#else
  if (getrandom(&network->first_number, sizeof(network->first_number), 0) < 0) return false;
#endif
  VirtioDevice *const device = &machine->devices[DEVICE_NETWORK];
  device->kind = 1;
  device->queue_count = QUEUE_COUNT;
  device->queue_size = 256;
  device->features = VIRTIO_NET_F_CSUM | VIRTIO_NET_F_GUEST_CSUM | VIRTIO_NET_F_MTU | VIRTIO_NET_F_MAC |
                     VIRTIO_NET_F_MRG_RXBUF;
  device->config = &config;
  device->config_size = sizeof(config);
  device->notify = notify;
  return names_init(machine);
}

void network_free(Machine *machine) {
  Network *const network = machine->network;
  if (network == NULL) return;
  for (int i = 0; i < network->link_count; i++) {
    if (network->links[i].kind != LINK_FREE) link_free(&network->links[i]);
  }
  names_free(machine);
  free(network);
  machine->network = NULL;
}

int network_prepare(Machine *machine, struct pollfd *polled, int room) {
  Network *const network = machine->network;
  int count = 0;
  while (network->link_count > 0 && network->links[network->link_count - 1].kind == LINK_FREE) network->link_count--;
  for (int i = 0; i < network->link_count; i++) {
    Link *const link = &network->links[i];
    link->polled = -1;
    if (link->kind == LINK_FREE || count == room) continue;
    const short events = link->kind == LINK_TCP ? tcp_wanted(link) : network->lacks_room ? 0 : POLLIN;
    // A socket that is over would wake this thread again and again.
    if (events == 0) continue;
    link->polled = count;
    polled[count++] = (struct pollfd){.fd = link->socket, .events = events};
  }
  return count;
}

// When a link has to be looked at again, although nothing arrives.
static uint64_t due_at(const Link *link) {
  if (link->kind == LINK_FREE) return UINT64_MAX;
  if (link->kind != LINK_TCP) return link->used_at + MESSAGES_QUIET_NS;
  if (link->resend_at != 0) return link->resend_at;
  return link->guest_is_done ? link->used_at + TCP_HALF_QUIET_NS : UINT64_MAX;
}

uint64_t network_deadline(Machine *machine) {
  const Network *const network = machine->network;
  uint64_t deadline = UINT64_MAX;
  for (int i = 0; i < network->link_count; i++) {
    const uint64_t due = due_at(&network->links[i]);
    if (due < deadline) deadline = due;
  }
  return deadline;
}

void network_handle(Machine *machine, const struct pollfd *polled, int count) {
  Network *const network = machine->network;
  const uint64_t now = clock_now();
  names_answer(machine);
  for (int i = 0; i < network->link_count; i++) {
    Link *const link = &network->links[i];
    if (link->kind == LINK_FREE) continue;
    if (link->polled >= 0 && link->polled < count && polled[link->polled].revents != 0) {
      const short events = polled[link->polled].revents;
      link->polled = -1;
      if (link->kind == LINK_TCP) {
        tcp_ready(machine, link, events);
      } else {
        message_ready(machine, link, events);
      }
    }
    if (due_at(link) > now) continue;
    if (link->kind == LINK_TCP && link->resend_at != 0) {
      tcp_resend(machine, link);
    } else {
      link_free(link);
    }
  }
}
