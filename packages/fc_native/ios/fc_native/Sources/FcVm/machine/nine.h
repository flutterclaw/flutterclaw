// What the files of the file server share: messages of 9P2000.L, and the names that the guest holds on to (fids).
//
// A fid is a path below the root of the server and nothing else: the root lists the directories of the commands as
// `<command>.<number>`, and everything else lies below one of these. Each request walks its path again from the
// directory that the app gave, step by step and never through a link, so that no name, no link and nothing that was
// moved meanwhile leads out of it.
#ifndef FCVM_NINE_H
#define FCVM_NINE_H

#include <errno.h>
#include <pthread.h>
#include <sys/stat.h>

#include "files.h"

#define MESSAGE_SIZE (256u * 1024)
#define MAX_FIDS 65536u
#define MAX_PATH 4096

// Errors as Linux counts them. Those of the phone are translated.
enum {
  NINE_EPERM = 1, NINE_ENOENT = 2, NINE_EIO = 5, NINE_EBADF = 9, NINE_ENOMEM = 12, NINE_EACCES = 13,
  NINE_EBUSY = 16, NINE_EEXIST = 17, NINE_EXDEV = 18, NINE_ENOTDIR = 20, NINE_EISDIR = 21, NINE_EINVAL = 22,
  NINE_ENFILE = 23, NINE_EFBIG = 27, NINE_ENOSPC = 28, NINE_EROFS = 30, NINE_EMLINK = 31, NINE_ENAMETOOLONG = 36,
  NINE_ENOTEMPTY = 39, NINE_ELOOP = 40, NINE_ENOTSUP = 95, NINE_ESTALE = 116, NINE_EDQUOT = 122,
};

typedef struct {
  uint32_t command;
  char name[24];  // `<command>.<number>`
  int root;
  bool is_read_only;
} Share;

typedef struct {
  uint64_t inode;
  uint8_t kind;  // As in a dirent.
  char *name;
} Entry;

typedef struct {
  bool is_used;
  bool is_written;  // `file` may be written to.
  char *path;       // Without a slash at the beginning. "" is the root of the server.
  int file;         // When it was opened as a file, else -1.
  bool is_listed;
  Entry *entries;   // Of an open directory, as it was when reading began.
  uint32_t entry_count;
} Fid;

struct FileServer {
  // Held during each request and while the table of shares changes, which other threads do.
  pthread_mutex_t lock;
  Share *shares;
  size_t share_count, share_room;
  Fid *fids;
  uint32_t fid_room;
  uint8_t request[16 * 1024];
  uint8_t answer[MESSAGE_SIZE];
};

// One request while it is served.
typedef struct {
  FileServer *server;
  const Chain *chain;
  size_t size;    // Of the whole request.
  size_t at;      // What was read of `request`.
  size_t limit;   // What is there in `request`.
  size_t filled;  // Of `answer`.
  size_t outside; // Bytes that were written behind `answer` directly.
  bool is_short;  // The request said less than it should.
} Exchange;

// --- nine.c: messages ---
uint8_t take8(Exchange *exchange);
uint16_t take16(Exchange *exchange);
uint32_t take32(Exchange *exchange);
uint64_t take64(Exchange *exchange);
// A text of at most `room - 1` bytes, without zeros in it.
bool take_text(Exchange *exchange, char *text, size_t room);
// A name of one entry of a directory: no slash, not empty, not "." or "..".
bool take_name(Exchange *exchange, char *name, size_t room);
void put8(Exchange *exchange, uint8_t value);
void put16(Exchange *exchange, uint16_t value);
void put32(Exchange *exchange, uint32_t value);
void put64(Exchange *exchange, uint64_t value);
void put_text(Exchange *exchange, const char *text);
void put_qid(Exchange *exchange, uint8_t type, uint32_t version, uint64_t path);
uint32_t error_of(int error);

// --- tree.c: paths ---
#define NAME_ROOM 256
typedef struct {
  const Share *share;
  int parent;            // An open directory ...
  char name[NAME_ROOM];  // ... and the entry in it. "." is the directory of the app itself.
} Place;

// Finds the parent of a path. Returns 0 or an error. Give it back with place_leave.
uint32_t place_enter(FileServer *server, const char *path, Place *place);
void place_leave(Place *place);
// As place_enter, for something that is going to change.
uint32_t place_enter_to_change(FileServer *server, const char *path, Place *place);
bool path_join(char *joined, const char *path, const char *name);

Fid *fid_find(FileServer *server, uint32_t number);
// A new one, or NULL when the number is taken or senseless.
Fid *fid_add(FileServer *server, uint32_t number, const char *path);
void fid_remove(Fid *fid);
// After something was moved, whoever holds on to it, or to something in it, finds it at its new place.
void fids_moved(FileServer *server, const char *from, const char *to);
// The properties of what a fid means. For the root of the server they are made up.
uint32_t fid_stat(FileServer *server, const Fid *fid, struct stat *status);
void put_status_qid(Exchange *exchange, const struct stat *status);

// --- requests.c and changes.c: each fills the answer, and returns 0 or an error that is sent instead ---
uint32_t ask_version(Exchange *exchange);
uint32_t ask_attach(Exchange *exchange);
uint32_t ask_walk(Exchange *exchange);
uint32_t ask_clunk(Exchange *exchange);
uint32_t ask_open(Exchange *exchange);
uint32_t ask_create(Exchange *exchange);
uint32_t ask_read(Exchange *exchange);
uint32_t ask_write(Exchange *exchange);
uint32_t ask_fsync(Exchange *exchange);
uint32_t ask_readlink(Exchange *exchange);
uint32_t ask_readdir(Exchange *exchange);
uint32_t ask_mkdir(Exchange *exchange);
uint32_t ask_symlink(Exchange *exchange);
uint32_t serve(Exchange *exchange, uint8_t kind);

// The error of the last call of the system.
static inline uint32_t last_error(void) { return error_of(errno); }
// The entry `name` of the directory that a fid means, to change it. `path` has room for MAX_PATH.
uint32_t enter_child(Exchange *exchange, const Fid *fid, const char *name, char *path, Place *place);

#endif
