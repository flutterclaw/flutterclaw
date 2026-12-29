// The directories of the app, and how a path of the guest leads into them.
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "nine.h"

enum { QID_DIRECTORY = 0x80, QID_LINK = 0x02 };

// --- Shares ---

void files_free(Machine *machine) {
  FileServer *const server = machine->files;
  if (server == NULL) return;
  for (uint32_t i = 0; i < server->fid_room; i++) fid_remove(&server->fids[i]);
  for (size_t i = 0; i < server->share_count; i++) close(server->shares[i].root);
  free(server->fids);
  free(server->shares);
  pthread_mutex_destroy(&server->lock);
  free(server);
  machine->files = NULL;
}

fcvm_result files_share(Machine *machine, uint32_t command, uint32_t number, const char *host_path,
                        bool is_read_only) {
  FileServer *const server = machine->files;
  // The app may name its directory through links; only what is below it may not lead away.
  const int root = open(host_path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (root < 0) return errno == ENOENT || errno == ENOTDIR ? FCVM_NOT_FOUND : FCVM_SYSTEM;
  pthread_mutex_lock(&server->lock);
  if (server->share_count == server->share_room) {
    const size_t room = server->share_room == 0 ? 16 : server->share_room * 2;
    Share *const shares = realloc(server->shares, room * sizeof(Share));
    if (shares == NULL) {
      pthread_mutex_unlock(&server->lock);
      close(root);
      return FCVM_SYSTEM;
    }
    server->shares = shares;
    server->share_room = room;
  }
  server->shares[server->share_count++] =
      (Share){.command = command, .number = number, .root = root, .is_read_only = is_read_only};
  pthread_mutex_unlock(&server->lock);
  return FCVM_OK;
}

void files_unshare(Machine *machine, uint32_t command) {
  FileServer *const server = machine->files;
  char name[16];
  const int size = snprintf(name, sizeof(name), "%u.", command);
  pthread_mutex_lock(&server->lock);
  bool had_any = false;
  for (size_t i = 0; i < server->share_count;) {
    if (server->shares[i].command != command) {
      i++;
      continue;
    }
    close(server->shares[i].root);
    server->shares[i] = server->shares[--server->share_count];
    had_any = true;
  }
  // The guest gives the names back later. What they stand for is closed now.
  for (uint32_t i = 0; had_any && i < server->fid_room; i++) {
    Fid *const fid = &server->fids[i];
    if (!fid->is_used || strncmp(fid->path, name, (size_t)size) != 0 || fid->file < 0) continue;
    close(fid->file);
    fid->file = -1;
  }
  pthread_mutex_unlock(&server->lock);
}

// --- Paths ---

static const Share *find_share(const FileServer *server, const char *path) {
  unsigned command, number;
  int size = 0;
  if (sscanf(path, "%u.%u%n", &command, &number, &size) != 2 || (path[size] != 0 && path[size] != '/')) return NULL;
  for (size_t i = 0; i < server->share_count; i++) {
    if (server->shares[i].command == command && server->shares[i].number == number) return &server->shares[i];
  }
  return NULL;
}

uint32_t place_enter(FileServer *server, const char *path, Place *place) {
  if (path[0] == 0) return NINE_EPERM;
  const Share *const share = find_share(server, path);
  if (share == NULL) return NINE_ENOENT;
  place->share = share;
  place->parent = share->root;
  strcpy(place->name, ".");
  const char *at = strchr(path, '/');
  while (at != NULL) {
    at++;
    const char *const next = strchr(at, '/');
    const size_t size = next == NULL ? strlen(at) : (size_t)(next - at);
    if (size >= NAME_ROOM) {
      place_leave(place);
      return NINE_ENAMETOOLONG;
    }
    memcpy(place->name, at, size);
    place->name[size] = 0;
    if (next == NULL) break;
    const int inner = openat(place->parent, place->name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    const uint32_t error = inner < 0 ? error_of(errno) : 0;
    place_leave(place);
    // A link that took the place of a directory is no way.
    if (inner < 0) return error == NINE_ELOOP ? NINE_ENOTDIR : error;
    place->parent = inner;
    at = next;
  }
  return 0;
}

uint32_t place_enter_to_change(FileServer *server, const char *path, Place *place) {
  const uint32_t error = place_enter(server, path, place);
  if (error != 0 || !place->share->is_read_only) return error;
  place_leave(place);
  return NINE_EROFS;
}

void place_leave(Place *place) {
  if (place->parent != place->share->root) close(place->parent);
  place->parent = place->share->root;
}

bool path_join(char *joined, const char *path, const char *name) {
  const int size = snprintf(joined, MAX_PATH, "%s%s%s", path, path[0] == 0 ? "" : "/", name);
  return size > 0 && size < MAX_PATH;
}

// --- Fids ---

Fid *fid_find(FileServer *server, uint32_t number) {
  return number < server->fid_room && server->fids[number].is_used ? &server->fids[number] : NULL;
}

Fid *fid_add(FileServer *server, uint32_t number, const char *path) {
  if (number >= MAX_FIDS || fid_find(server, number) != NULL) return NULL;
  if (number >= server->fid_room) {
    uint32_t room = server->fid_room == 0 ? 64 : server->fid_room;
    while (room <= number) room *= 2;
    Fid *const fids = realloc(server->fids, room * sizeof(Fid));
    if (fids == NULL) return NULL;
    memset(fids + server->fid_room, 0, (room - server->fid_room) * sizeof(Fid));
    server->fids = fids;
    server->fid_room = room;
  }
  char *const own = strdup(path);
  if (own == NULL) return NULL;
  server->fids[number] = (Fid){.is_used = true, .path = own, .file = -1};
  return &server->fids[number];
}

void fid_remove(Fid *fid) {
  if (!fid->is_used) return;
  if (fid->file >= 0) close(fid->file);
  for (uint32_t i = 0; i < fid->entry_count; i++) free(fid->entries[i].name);
  free(fid->entries);
  free(fid->path);
  *fid = (Fid){.file = -1};
}

void fids_moved(FileServer *server, const char *from, const char *to) {
  const size_t size = strlen(from);
  for (uint32_t i = 0; i < server->fid_room; i++) {
    Fid *const fid = &server->fids[i];
    if (!fid->is_used || strncmp(fid->path, from, size) != 0 || (fid->path[size] != 0 && fid->path[size] != '/')) {
      continue;
    }
    char moved[MAX_PATH];
    if (snprintf(moved, sizeof(moved), "%s%s", to, fid->path + size) >= (int)sizeof(moved)) continue;
    char *const path = strdup(moved);
    if (path == NULL) continue;
    free(fid->path);
    fid->path = path;
  }
}

uint32_t fid_stat(FileServer *server, const Fid *fid, struct stat *status) {
  if (fid->path[0] == 0) {
    *status = (struct stat){.st_mode = S_IFDIR | 0555, .st_nlink = 2, .st_blksize = 4096};
    return 0;
  }
  // An open file is known also after it was deleted.
  if (fid->file >= 0) return fstat(fid->file, status) == 0 ? 0 : error_of(errno);
  Place place;
  const uint32_t error = place_enter(server, fid->path, &place);
  if (error != 0) return error;
  const int result = fstatat(place.parent, place.name, status, AT_SYMLINK_NOFOLLOW);
  const uint32_t failed = result == 0 ? 0 : error_of(errno);
  place_leave(&place);
  return failed;
}

void put_status_qid(Exchange *exchange, const struct stat *status) {
  const uint8_t type = S_ISDIR(status->st_mode) ? QID_DIRECTORY : S_ISLNK(status->st_mode) ? QID_LINK : 0;
  // Directories of the app may lie on several volumes, each of which counts for itself.
  const uint64_t volume = (uint64_t)((uint32_t)status->st_dev * 2654435761u >> 20);
  put_qid(exchange, type, (uint32_t)status->st_mtime, (uint64_t)status->st_ino ^ volume << 48);
}
