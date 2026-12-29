// The name server of the guest: it asks the system, so that names mean what they mean for every app of the phone, also in
// a VPN and with encrypted requests.
//
// The system blocks while it asks, so threads do that, only as long as there are questions. The guest has no IPv6; a name
// that only has such addresses gets an invented one of IPv4, which link_connect() knows.
#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <errno.h>
#include <netdb.h>
#include <pthread.h>
#include <resolv.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "links.h"

#define MAX_THREADS 8
#define MAX_WAITING 64
#define MAX_ADDRESSES 8
#define MAX_PAIRS 512
#define NAMES_HEAD 12
#define ANSWER_SIZE 16
// This range is for tests of network hardware, so no host has an address in it.
#define INVENTED 0xc6120000u  // 198.18.0.0/15
#define INVENTED_COUNT 0x1ffffu
#define SECONDS_KNOWN 60
// A stopped machine does not wait longer for a system that does not answer.
#define STOP_WITHIN_SECONDS 2

enum { TYPE_A = 1, TYPE_AAAA = 28, TYPE_OPT = 41 };
enum { RESULT_OK = 0, RESULT_MALFORMED = 1, RESULT_FAILED = 2, RESULT_UNKNOWN_NAME = 3 };

typedef struct Job {
  struct Job *next;
  uint16_t guest_port;
  uint8_t query[512];
  size_t size, question_size;
  uint16_t largest;       // What the guest takes as an answer.
  char name[NS_MAXDNAME];  // Empty when the question goes to the server as it is.

  int result;
  int four_count, six_count;
  uint32_t four[MAX_ADDRESSES];
  struct in6_addr six[MAX_ADDRESSES];
  uint8_t *answer;
  size_t answer_size;
} Job;

// What the threads share. It outlives the machine when the system still blocks one of them.
typedef struct {
  pthread_mutex_t lock;
  pthread_cond_t changed;
  Machine *machine;  // NULL when it is gone.
  Job *waiting, *done;
  int waiting_count, threads;
} Office;

typedef struct {
  uint32_t four;
  struct in6_addr six;
  bool is_invented;
} Pair;

struct Names {
  Office *office;
  Pair pairs[MAX_PAIRS];
  uint32_t next_pair, next_invented;
};

// --- On the threads ---

static void look_up(Job *job) {
  const struct addrinfo hints = {.ai_socktype = SOCK_STREAM};
  struct addrinfo *found = NULL;
  const int error = getaddrinfo(job->name, NULL, &hints, &found);
  for (const struct addrinfo *each = found; each != NULL; each = each->ai_next) {
    if (each->ai_family == AF_INET && job->four_count < MAX_ADDRESSES) {
      job->four[job->four_count++] = ((const struct sockaddr_in *)each->ai_addr)->sin_addr.s_addr;
    }
    if (each->ai_family == AF_INET6 && job->six_count < MAX_ADDRESSES) {
      job->six[job->six_count++] = ((const struct sockaddr_in6 *)each->ai_addr)->sin6_addr;
    }
  }
  if (found != NULL) freeaddrinfo(found);
  job->result = error == 0 ? RESULT_OK : error == EAI_NONAME ? RESULT_UNKNOWN_NAME : RESULT_FAILED;
#if defined(EAI_NODATA) && EAI_NODATA != EAI_NONAME
  if (error == EAI_NODATA) job->result = RESULT_OK;
#endif
}

// Everything but addresses: the server of the system gets the question as the guest wrote it.
static void pass_on(Job *job) {
  struct __res_state state;
  memset(&state, 0, sizeof(state));
  job->result = RESULT_FAILED;
  job->answer = malloc(NS_MAXMSG);
  if (job->answer == NULL || res_ninit(&state) != 0) return;
  const int size = res_nsend(&state, job->query, (int)job->size, job->answer, NS_MAXMSG);
  if (size >= NAMES_HEAD) {
    job->answer_size = (size_t)size;
    job->result = RESULT_OK;
  }
  res_nclose(&state);
}

static void free_jobs(Job *job) {
  while (job != NULL) {
    Job *const next = job->next;
    free(job->answer);
    free(job);
    job = next;
  }
}

static void free_office(Office *office) {
  free_jobs(office->waiting);
  free_jobs(office->done);
  pthread_mutex_destroy(&office->lock);
  pthread_cond_destroy(&office->changed);
  free(office);
}

static void *work(void *context) {
  Office *const office = context;
  thread_begin("fcvm-names");
  pthread_mutex_lock(&office->lock);
  while (office->machine != NULL && office->waiting != NULL) {
    Job *const job = office->waiting;
    office->waiting = job->next;
    office->waiting_count--;
    pthread_mutex_unlock(&office->lock);
    if (job->name[0] != 0) {
      look_up(job);
    } else {
      pass_on(job);
    }
    pthread_mutex_lock(&office->lock);
    job->next = office->done;
    office->done = job;
    if (office->machine != NULL) machine_kick(office->machine);
  }
  office->threads--;
  pthread_cond_signal(&office->changed);
  const bool is_last = office->machine == NULL && office->threads == 0;
  pthread_mutex_unlock(&office->lock);
  if (is_last) free_office(office);
  return NULL;
}

// --- On the thread of the machine ---

bool names_init(Machine *machine) {
  Names *const names = calloc(1, sizeof(Names));
  Office *const office = calloc(1, sizeof(Office));
  if (names == NULL || office == NULL) {
    free(names);
    free(office);
    return false;
  }
  pthread_mutex_init(&office->lock, NULL);
  pthread_cond_init(&office->changed, NULL);
  office->machine = machine;
  names->office = office;
  machine->network->names = names;
  return true;
}

void names_free(Machine *machine) {
  Names *const names = machine->network->names;
  if (names == NULL) return;
  Office *const office = names->office;
  struct timespec until;
  clock_gettime(CLOCK_REALTIME, &until);
  until.tv_sec += STOP_WITHIN_SECONDS;
  pthread_mutex_lock(&office->lock);
  free_jobs(office->waiting);
  office->waiting = NULL;
  // While `machine` is set, no thread frees the office.
  while (office->threads > 0 && pthread_cond_timedwait(&office->changed, &office->lock, &until) == 0) {
  }
  office->machine = NULL;
  const bool is_last = office->threads == 0;
  pthread_mutex_unlock(&office->lock);
  if (is_last) free_office(office);
  free(names);
  machine->network->names = NULL;
}

bool names_other(Network *network, uint32_t address, struct in6_addr *other, bool *is_invented) {
  const Names *const names = network->names;
  for (int i = 0; i < MAX_PAIRS; i++) {
    const Pair *const pair = &names->pairs[i];
    if (pair->four != address || address == 0) continue;
    *other = pair->six;
    *is_invented = pair->is_invented;
    return true;
  }
  return false;
}

static void remember(Names *names, uint32_t four, const struct in6_addr *six, bool is_invented) {
  Pair *place = NULL;
  for (int i = 0; i < MAX_PAIRS && place == NULL; i++) {
    if (names->pairs[i].four == four) place = &names->pairs[i];
  }
  if (place == NULL) place = &names->pairs[names->next_pair++ % MAX_PAIRS];
  *place = (Pair){.four = four, .six = *six, .is_invented = is_invented};
}

static uint32_t invent(Names *names, const struct in6_addr *six) {
  for (int i = 0; i < MAX_PAIRS; i++) {
    const Pair *const pair = &names->pairs[i];
    if (pair->is_invented && memcmp(&pair->six, six, sizeof(*six)) == 0) return pair->four;
  }
  const uint32_t four = htonl(INVENTED + 1 + names->next_invented++ % (INVENTED_COUNT - 1));
  remember(names, four, six, true);
  return four;
}

// Reads the only question. Returns its type, or -1 when it makes no sense.
static int read_question(Job *job) {
  const uint8_t *const query = job->query;
  if (job->size < NAMES_HEAD || (query[2] & 0xf8) != 0 || query[4] != 0 || query[5] != 1) return -1;
  size_t at = NAMES_HEAD, length = 0;
  bool is_plain = true;
  while (at < job->size && query[at] != 0) {
    const size_t part = query[at++];
    if (part > 63 || at + part > job->size || length + part + 2 > sizeof(job->name)) return -1;
    if (length > 0) job->name[length++] = '.';
    for (size_t i = 0; i < part; i++) {
      const char letter = (char)query[at + i];
      if (letter == '.' || letter <= ' ' || letter == '%') is_plain = false;
      job->name[length++] = letter;
    }
    at += part;
  }
  if (at + 5 > job->size) return -1;
  job->name[is_plain ? length : 0] = 0;
  const int type = query[at + 1] << 8 | query[at + 2];
  job->question_size = at + 5 - NAMES_HEAD;
  // Behind the question may stand how large an answer may be.
  const size_t extra = at + 5;
  if (query[11] == 1 && extra + 5 <= job->size && query[extra] == 0 && query[extra + 2] == TYPE_OPT) {
    const uint16_t largest = (uint16_t)(query[extra + 3] << 8 | query[extra + 4]);
    if (largest > job->largest) job->largest = largest;
  }
  return type;
}

// Answers with addresses, or only with a result.
static void answer(Machine *machine, const Job *job, const uint32_t *addresses, int count) {
  uint8_t bytes[NAMES_HEAD + sizeof(job->query) + MAX_ADDRESSES * ANSWER_SIZE] = {0};
  const size_t start = NAMES_HEAD + job->question_size;
  memcpy(bytes, job->query, start);
  bytes[2] = (uint8_t)(0x80 | (job->query[2] & 1));
  bytes[3] = (uint8_t)(0x80 | job->result);
  memset(bytes + 4, 0, 8);
  bytes[5] = job->question_size > 0;
  bytes[7] = (uint8_t)count;
  for (int i = 0; i < count; i++) {
    const uint8_t head[ANSWER_SIZE - 4] = {0xc0, NAMES_HEAD, 0, TYPE_A, 0, 1, 0, 0, 0, SECONDS_KNOWN, 0, 4};
    memcpy(bytes + start + (size_t)i * ANSWER_SIZE, head, sizeof(head));
    memcpy(bytes + start + (size_t)i * ANSWER_SIZE + sizeof(head), &addresses[i], 4);
  }
  udp_send(machine, htonl(NAMES_ADDRESS), htons(NS_DEFAULTPORT), job->guest_port, bytes,
           start + (size_t)count * ANSWER_SIZE);
}

void names_ask(Machine *machine, uint16_t guest_port, const uint8_t *query, size_t size) {
  if (size < NAMES_HEAD || size > sizeof(((Job *)NULL)->query) || (query[2] & 0x80) != 0) return;
  Job *const job = calloc(1, sizeof(Job));
  if (job == NULL) return;
  memcpy(job->query, query, size);
  job->size = size;
  job->guest_port = guest_port;
  job->largest = 512;
  const int type = read_question(job);
  if (type < 0 || type == TYPE_AAAA || (type == TYPE_A && job->name[0] == 0)) {
    // No IPv6 here. Whether the name exists says the question for IPv4, which programs always ask, too.
    job->result = type == TYPE_AAAA ? RESULT_OK : type < 0 ? RESULT_MALFORMED : RESULT_UNKNOWN_NAME;
    answer(machine, job, NULL, 0);
    free(job);
    return;
  }
  if (type != TYPE_A) job->name[0] = 0;
  Office *const office = machine->network->names->office;
  pthread_mutex_lock(&office->lock);
  bool is_taken = office->waiting_count < MAX_WAITING;
  if (is_taken) {
    Job **last = &office->waiting;
    while (*last != NULL) last = &(*last)->next;
    *last = job;
    office->waiting_count++;
    pthread_t thread;
    if (office->threads < MAX_THREADS && pthread_create(&thread, NULL, work, office) == 0) {
      pthread_detach(thread);
      office->threads++;
    }
  }
  pthread_mutex_unlock(&office->lock);
  // The guest asks again.
  if (!is_taken) free(job);
}

static void answer_addresses(Machine *machine, const Job *job) {
  Names *const names = machine->network->names;
  uint32_t addresses[MAX_ADDRESSES];
  int count = 0;
  for (int i = 0; i < job->four_count; i++) {
    addresses[count++] = job->four[i];
    if (i < job->six_count) remember(names, job->four[i], &job->six[i], false);
  }
  for (int i = 0; job->four_count == 0 && i < job->six_count; i++) {
    if (!IN6_IS_ADDR_LINKLOCAL(&job->six[i])) addresses[count++] = invent(names, &job->six[i]);
  }
  answer(machine, job, addresses, count);
}

static void answer_passed_on(Machine *machine, const Job *job) {
  if (job->result != RESULT_OK) {
    answer(machine, job, NULL, 0);
    return;
  }
  size_t size = job->answer_size;
  memcpy(job->answer, job->query, 2);
  if (size > job->largest) {
    // Too long to be sent like this. The guest is told that something is missing.
    job->answer[2] |= 2;
    memset(job->answer + 6, 0, 6);
    size = NAMES_HEAD + job->question_size;
  }
  udp_send(machine, htonl(NAMES_ADDRESS), htons(NS_DEFAULTPORT), job->guest_port, job->answer, size);
}

void names_answer(Machine *machine) {
  Office *const office = machine->network->names->office;
  pthread_mutex_lock(&office->lock);
  Job *const done = office->done;
  office->done = NULL;
  pthread_mutex_unlock(&office->lock);
  for (Job *job = done; job != NULL; job = job->next) {
    if (job->name[0] != 0) {
      answer_addresses(machine, job);
    } else {
      answer_passed_on(machine, job);
    }
  }
  free_jobs(done);
}
