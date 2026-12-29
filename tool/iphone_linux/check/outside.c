// What the machine finds outside while it is checked. The engine is linked so that its connect(), getaddrinfo() and
// clock_gettime() come here first.
//
//   here.test   is this computer, which the engine itself refuses to connect to
//   HTTPS_PROXY names go through this proxy, for a computer that has no other way to the network
#include <arpa/inet.h>
#include <errno.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define HERE 0xc6336401u   // 198.51.100.1, from a range for documentation
#define NAMED 0xc6336402u  // This and the next ones stand for names that the proxy knows.
#define MAX_NAMES 200
#define MAX_WAITING 256

int __real_clock_gettime(clockid_t clock, struct timespec *now);
int __real_connect(int socket, const struct sockaddr *address, socklen_t size);
int __real_getaddrinfo(const char *name, const char *service, const struct addrinfo *hints, struct addrinfo **found);

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static char names[MAX_NAMES][256];
static int name_count;
static int listener = -1;
static struct {
  uint16_t from, to;
  int name;
} waiting[MAX_WAITING];

// Hours in which the system had stopped the app, as if they had passed.
_Atomic long outside_jumped;

int __wrap_clock_gettime(clockid_t clock, struct timespec *now) {
  const int result = __real_clock_gettime(clock, now);
  if (result == 0 && (clock == CLOCK_BOOTTIME || clock == CLOCK_REALTIME)) now->tv_sec += outside_jumped;
  return result;
}

static bool find_proxy(struct sockaddr_in *proxy) {
  const char *text = getenv("HTTPS_PROXY");
  if (text == NULL || strncmp(text, "http://", 7) != 0) return false;
  char host[64];
  int port;
  if (sscanf(text + 7, "%63[^:/]:%d", host, &port) != 2) return false;
  *proxy = (struct sockaddr_in){.sin_family = AF_INET, .sin_port = htons((uint16_t)port)};
  return inet_pton(AF_INET, host, &proxy->sin_addr) == 1;
}

// Carries bytes both ways until both sides are done.
static void carry(int a, int b) {
  int ends[2] = {a, b};
  bool is_open[2] = {true, true};
  static __thread char bytes[64 * 1024];
  while (is_open[0] || is_open[1]) {
    struct pollfd polled[2] = {{is_open[0] ? ends[0] : -1, POLLIN, 0}, {is_open[1] ? ends[1] : -1, POLLIN, 0}};
    if (poll(polled, 2, -1) < 0) return;
    for (int i = 0; i < 2; i++) {
      if (polled[i].revents == 0) continue;
      const ssize_t got = read(ends[i], bytes, sizeof(bytes));
      if (got < 0) return;
      if (got == 0) {
        is_open[i] = false;
        shutdown(ends[1 - i], SHUT_WR);
      }
      for (ssize_t done = 0; done < got;) {
        const ssize_t sent = send(ends[1 - i], bytes + done, (size_t)(got - done), MSG_NOSIGNAL);
        if (sent <= 0) return;
        done += sent;
      }
    }
  }
}

static void *relay(void *context) {
  const int inside = (int)(intptr_t)context;
  pthread_setname_np(pthread_self(), "outside");
  struct sockaddr_in peer, proxy;
  socklen_t size = sizeof(peer);
  char name[256] = "", request[600];
  uint16_t port = 0;
  getpeername(inside, (struct sockaddr *)&peer, &size);
  pthread_mutex_lock(&lock);
  for (int i = 0; i < MAX_WAITING; i++) {
    if (waiting[i].from != peer.sin_port) continue;
    snprintf(name, sizeof(name), "%s", names[waiting[i].name]);
    port = waiting[i].to;
    waiting[i].from = 0;
    break;
  }
  pthread_mutex_unlock(&lock);
  const int outside = socket(AF_INET, SOCK_STREAM, 0);
  if (name[0] != 0 && find_proxy(&proxy) && __real_connect(outside, (struct sockaddr *)&proxy, sizeof(proxy)) == 0) {
    const int length = snprintf(request, sizeof(request), "CONNECT %s:%u HTTP/1.1\r\nHost: %s:%u\r\n\r\n", name,
                                ntohs(port), name, ntohs(port));
    size_t got = 0;
    if (send(outside, request, (size_t)length, MSG_NOSIGNAL) == length) {
      // One byte at a time, because what follows the empty line belongs to the guest.
      while (got < sizeof(request) - 1 && read(outside, request + got, 1) == 1) {
        got++;
        request[got] = 0;
        if (got >= 4 && strcmp(request + got - 4, "\r\n\r\n") == 0) break;
      }
      if (strncmp(request, "HTTP/1.1 200", 12) == 0 || strncmp(request, "HTTP/1.0 200", 12) == 0) carry(inside, outside);
    }
  }
  close(outside);
  close(inside);
  return NULL;
}

static void *listen_inside(void *context) {
  (void)context;
  pthread_setname_np(pthread_self(), "outside");
  for (;;) {
    const int inside = accept(listener, NULL, NULL);
    if (inside < 0) return NULL;
    pthread_t thread;
    pthread_create(&thread, NULL, relay, (void *)(intptr_t)inside);
    pthread_detach(thread);
  }
}

static bool start_listener(struct sockaddr_in *place) {
  static struct sockaddr_in own;
  if (listener < 0) {
    listener = socket(AF_INET, SOCK_STREAM, 0);
    own = (struct sockaddr_in){.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t size = sizeof(own);
    pthread_t thread;
    if (bind(listener, (struct sockaddr *)&own, sizeof(own)) != 0 || listen(listener, 64) != 0 ||
        getsockname(listener, (struct sockaddr *)&own, &size) != 0 ||
        pthread_create(&thread, NULL, listen_inside, NULL) != 0) {
      return false;
    }
    pthread_detach(thread);
  }
  *place = own;
  return true;
}

int __wrap_connect(int socket, const struct sockaddr *address, socklen_t size) {
  struct sockaddr_in place = {0};
  if (address->sa_family == AF_INET) memcpy(&place, address, sizeof(place));
  const uint32_t number = ntohl(place.sin_addr.s_addr);
  if (number == HERE) {
    place.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return __real_connect(socket, (struct sockaddr *)&place, sizeof(place));
  }
  if (number < NAMED || number >= NAMED + MAX_NAMES) return __real_connect(socket, address, size);
  // One after the other, so that the thread finds what is written here only when it is complete.
  pthread_mutex_lock(&lock);
  const uint16_t port = place.sin_port;
  int result = -1, error = ECONNREFUSED;
  if (start_listener(&place)) {
    result = __real_connect(socket, (struct sockaddr *)&place, sizeof(place));
    error = errno;
    struct sockaddr_in own;
    socklen_t own_size = sizeof(own);
    getsockname(socket, (struct sockaddr *)&own, &own_size);
    for (int i = 0; i < MAX_WAITING; i++) {
      if (waiting[i].from != 0) continue;
      waiting[i].from = own.sin_port;
      waiting[i].to = port;
      waiting[i].name = (int)(number - NAMED);
      break;
    }
  }
  pthread_mutex_unlock(&lock);
  errno = error;
  return result;
}

int __wrap_getaddrinfo(const char *name, const char *service, const struct addrinfo *hints, struct addrinfo **found) {
  struct sockaddr_in proxy;
  struct in_addr ignored;
  char text[32];
  uint32_t number = HERE;
  if (strcmp(name, "here.test") != 0) {
    const char *const ending = strrchr(name, '.');
    if (ending != NULL && strcmp(ending, ".invalid") == 0) return EAI_NONAME;
    if (!find_proxy(&proxy) || inet_pton(AF_INET, name, &ignored) == 1) {
      return __real_getaddrinfo(name, service, hints, found);
    }
    pthread_mutex_lock(&lock);
    int place = 0;
    while (place < name_count && strcmp(names[place], name) != 0) place++;
    if (place == name_count && name_count < MAX_NAMES) snprintf(names[name_count++], sizeof(names[0]), "%s", name);
    pthread_mutex_unlock(&lock);
    if (place == MAX_NAMES) return EAI_FAIL;
    number = NAMED + (uint32_t)place;
  }
  const struct in_addr address = {htonl(number)};
  inet_ntop(AF_INET, &address, text, sizeof(text));
  return __real_getaddrinfo(text, service, hints, found);
}
