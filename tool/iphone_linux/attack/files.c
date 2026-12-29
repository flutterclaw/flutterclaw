// Asks the file server of the engine what no kernel would ask, as a guest that was taken over could.
//
// Usage: files <empty directory>. It speaks to the server without a machine. Everything it finds outside of the
// directory that was lent is an error.
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../../../packages/fc_native/ios/fc_native/Sources/FcVm/machine/nine.h"

static Machine machine;
static FileServer *server;
static uint8_t request[MESSAGE_SIZE + 64], answer[MESSAGE_SIZE + 64];
static size_t size;
static int failures;

// The part of the machine that the server needs.
bool virtio_take(VirtioDevice *device, unsigned queue, Chain *chain) {
  (void)queue;
  if (size == 0) return false;
  *chain = (Chain){.read_count = 1, .write_count = 1, .read_size = (uint32_t)size, .write_size = sizeof(answer)};
  chain->read[0] = (struct iovec){request, size};
  chain->write[0] = (struct iovec){answer, sizeof(answer)};
  size = 0;
  (void)device;
  return true;
}
void virtio_give(VirtioDevice *device, unsigned queue, const Chain *chain, uint32_t written) {
  (void)device, (void)queue, (void)chain, (void)written;
}
void virtio_interrupt(VirtioDevice *device, unsigned queue) { (void)device, (void)queue; }

static void add(const void *bytes, size_t count) {
  memcpy(request + size, bytes, count);
  size += count;
}

// As the kernel writes them: b, w, d, q are numbers, s is a text.
#define ASK(kind, ...) ask(kind, sizeof((uint64_t[]){__VA_ARGS__}) / 8, (uint64_t[]){__VA_ARGS__})
#define TEXT(text) (1ull << 63 | (uint64_t)(uintptr_t)(text))
#define WORD(value) (1ull << 62 | (uint64_t)(value))
#define LONG(value) (1ull << 61 | (uint64_t)(value))

// Returns the error of the answer, or 0.
static uint32_t ask(uint8_t kind, size_t count, const uint64_t *values) {
  size = 7;
  for (size_t i = 0; i < count; i++) {
    if (values[i] >> 63 != 0) {
      const char *const text = (const char *)(uintptr_t)(values[i] & ~(1ull << 63));
      const uint16_t length = (uint16_t)strlen(text);
      add(&length, 2);
      add(text, length);
    } else if ((values[i] >> 62 & 1) != 0) {
      add(&values[i], 2);
    } else if ((values[i] >> 61 & 1) != 0) {
      const uint64_t value = values[i] & ~(1ull << 61);
      add(&value, 8);
    } else {
      add(&values[i], 4);
    }
  }
  memcpy(request, &size, 4);
  request[4] = kind;
  memset(answer, 0, 64);
  machine.devices[DEVICE_FILES].notify(&machine.devices[DEVICE_FILES], 0);
  uint32_t error;
  memcpy(&error, answer + 7, 4);
  return answer[4] == 7 ? error : 0;
}

static void check(bool is_right, const char *what) {
  if (is_right) return;
  printf("FAILED  %s\n", what);
  failures++;
}

static uint32_t next = 100;

// A new fid for a path below the fid `from`, or 0.
static uint32_t walk(uint32_t from, const char *a, const char *b) {
  const uint32_t to = next++;
  const uint32_t error = b == NULL ? ASK(110, from, to, WORD(1), TEXT(a)) : ASK(110, from, to, WORD(2), TEXT(a), TEXT(b));
  uint16_t steps;
  memcpy(&steps, answer + 7, 2);
  return error == 0 && steps == (b == NULL ? 1 : 2) ? to : 0;
}

static bool can_read(uint32_t fid) {
  if (fid == 0 || ASK(12, fid, 0) != 0 || ASK(116, fid, LONG(0), 100) != 0) return false;
  uint32_t count;
  memcpy(&count, answer + 7, 4);
  return count > 0;
}

static void write_file(const char *path) {
  const int file = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (write(file, "secret", 6) != 6) exit(2);
  close(file);
}

static bool exists(const char *path) { return faccessat(AT_FDCWD, path, F_OK, AT_SYMLINK_NOFOLLOW) == 0; }

static void names(uint32_t lent) {
  static const char *const wrong[] = {"..", ".", "", "../secret", "folder/../../secret", "/etc/passwd", "folder/file"};
  for (size_t i = 0; i < sizeof(wrong) / sizeof(wrong[0]); i++) {
    const uint32_t folder = walk(lent, "folder", NULL);
    check(walk(lent, wrong[i], NULL) == 0, wrong[i]);
    check(walk(folder, wrong[i], "secret") == 0, wrong[i]);
    check(ASK(14, folder, TEXT(wrong[i]), 2 | 0100, 0777, 0) != 0, "create");
    check(ASK(72, folder, TEXT(wrong[i]), 0777, 0) != 0, "mkdir");
    check(ASK(16, folder, TEXT(wrong[i]), TEXT("x"), 0) != 0, "symlink");
    check(ASK(18, folder, TEXT(wrong[i]), 0100644, 0, 0, 0) != 0, "mknod");
    check(ASK(76, folder, TEXT(wrong[i]), 0) != 0, "unlink");
    check(ASK(76, folder, TEXT(wrong[i]), 0x200) != 0, "rmdir");
    check(ASK(74, lent, TEXT("file"), folder, TEXT(wrong[i])) != 0, "rename to");
    check(ASK(74, folder, TEXT(wrong[i]), lent, TEXT("taken")) != 0, "rename from");
    check(ASK(70, folder, walk(lent, "file", NULL), TEXT(wrong[i])) != 0, "link");
  }
}

static void links(uint32_t lent) {
  check(ASK(16, lent, TEXT("up"), TEXT(".."), 0) == 0, "a link may be made");
  check(ASK(16, lent, TEXT("leak"), TEXT("../secret"), 0) == 0, "a link to a file may be made");
  check(ASK(16, lent, TEXT("root"), TEXT("/"), 0) == 0, "a link to the root may be made");
  check(!can_read(walk(lent, "leak", NULL)), "a link was opened");
  check(!can_read(walk(lent, "up", "secret")), "a way went through a link");
  check(!can_read(walk(lent, "root", "etc")), "a way went through a link to the root");
  const uint32_t leak = walk(lent, "leak", NULL), up = walk(lent, "up", NULL);
  check(ASK(12, leak, 2) != 0, "a link was opened to write");
  check(ASK(14, up, TEXT("new"), 2 | 0100, 0777, 0) != 0, "something was made behind a link");
  check(ASK(14, lent, TEXT("leak"), 2 | 0100 | 01000, 0777, 0) != 0, "a link was written through");
  check(ASK(26, leak, 8, 0, 0, 0, LONG(0), LONG(0), LONG(0), LONG(0), LONG(0)) != 0, "a size went through a link");
  ASK(26, leak, 1, 0777, 0, 0, LONG(0), LONG(0), LONG(0), LONG(0), LONG(0));
  // A directory that a fid means becomes a link afterwards.
  const uint32_t folder = walk(lent, "folder", NULL), file = walk(lent, "folder", "file");
  check(folder != 0 && file != 0, "a folder is found");
  if (rename("inside/folder", "inside/away") != 0 || symlink("..", "inside/folder") != 0) exit(2);
  check(!can_read(file), "a fid led through a new link");
  check(walk(folder, "secret", NULL) == 0, "a walk began at a new link");
  check(ASK(72, folder, TEXT("made"), 0777, 0) != 0, "a directory was made behind a new link");
  unlink("inside/folder");
  if (rename("inside/away", "inside/folder") != 0) exit(2);
  // A hard link to what lies outside cannot be named, and one to a link stays a link.
  check(ASK(70, lent, leak, TEXT("hard")) != 0 || !can_read(walk(lent, "hard", NULL)), "a hard link led out");
}

static void others(uint32_t root, uint32_t lent) {
  check(can_read(walk(root, "2.0", "file")), "what is lent for reading can be read");
  const uint32_t file = walk(root, "2.0", "file"), directory = walk(root, "2.0", NULL);
  check(ASK(12, file, 1) != 0 && ASK(12, file, 2) != 0 && ASK(12, file, 01000) != 0, "opened to write");
  check(ASK(14, directory, TEXT("new"), 2 | 0100, 0777, 0) != 0, "created");
  check(ASK(76, directory, TEXT("file"), 0) != 0, "deleted");
  check(ASK(74, directory, TEXT("file"), lent, TEXT("moved")) != 0, "moved away");
  check(ASK(74, lent, TEXT("file"), directory, TEXT("moved")) != 0, "moved into");
  check(ASK(70, lent, file, TEXT("hard")) != 0, "linked");
  check(ASK(26, file, 1, 0777, 0, 0, LONG(0), LONG(0), LONG(0), LONG(0), LONG(0)) != 0, "changed");
  ASK(12, file, 0);
  check(ASK(118, file, LONG(0), 1, 65) != 0, "written to a file that was opened to read");
  check(ASK(74, lent, TEXT("file"), root, TEXT("3.0")) != 0, "moved into the root");
  check(ASK(72, root, TEXT("9.9"), 0777, 0) != 0, "made in the root");
  check(ASK(76, root, TEXT("1.0"), 0x200) != 0, "deleted a directory of the app");
  check(ASK(20, lent, lent, TEXT("x")) != 0, "renamed a directory of the app");
  check(ASK(122, walk(root, "1.0", NULL)) != 0, "removed a directory of the app");
  static const char *const wrong[] = {"1.1", "3.0", "1", "1.", "-1.0", "1.0x", " 1.0", "4294967297.0", "+1.0"};
  for (size_t i = 0; i < sizeof(wrong) / sizeof(wrong[0]); i++) check(!can_read(walk(root, wrong[i], "file")), wrong[i]);
  // After its command is gone, nothing of a directory can be reached, not even what is open.
  const uint32_t open = walk(root, "2.0", "file");
  check(can_read(open), "open");
  files_unshare(&machine, 2);
  check(ASK(116, open, LONG(0), 100) != 0 && !can_read(open) && walk(root, "2.0", "file") == 0, "read after its end");
}

// Bytes without sense. The sanitizer and the listing of the directory say whether anything happened.
static void noise(unsigned seed) {
  static const uint8_t kinds[] = {8, 12, 14, 16, 18, 20, 22, 24, 26, 30, 32, 40, 50, 52, 54, 70, 72, 74, 76, 104, 108, 110, 116, 118, 120, 122};
  srand(seed);
  for (int i = 0; i < 300000; i++) {
    size = 7 + (size_t)(rand() % 60);
    for (size_t at = 7; at < size; at++) request[at] = (uint8_t)(rand() % 3 == 0 ? rand() : rand() % 4 == 0 ? '.' : 0);
    const uint32_t fid = (uint32_t)(rand() % 40), said = rand() % 50 == 0 ? (uint32_t)rand() : (uint32_t)size;
    if (size >= 11) memcpy(request + 7, &fid, 4);
    memcpy(request, &said, 4);
    request[4] = kinds[(size_t)rand() % sizeof(kinds)];
    machine.devices[DEVICE_FILES].notify(&machine.devices[DEVICE_FILES], 0);
  }
}

int main(int count, char **arguments) {
  if (count != 2 || chdir(arguments[1]) != 0) return 2;
  mkdir("inside", 0700);
  mkdir("inside/folder", 0700);
  mkdir("reading", 0700);
  write_file("secret");
  write_file("inside/file");
  write_file("inside/folder/file");
  write_file("reading/file");
  if (!files_init(&machine)) return 2;
  server = machine.files;
  machine.devices[DEVICE_FILES].machine = &machine;
  files_share(&machine, 1, 0, "inside", false);
  files_share(&machine, 2, 0, "reading", true);
  check(ASK(100, 262144, TEXT("9P2000.L")) == 0, "version");
  check(ASK(104, 1, ~0u, TEXT("root"), TEXT(""), 0) == 0, "attach");
  const uint32_t lent = walk(1, "1.0", NULL);
  check(can_read(walk(lent, "file", NULL)), "a file can be read");
  names(lent);
  links(lent);
  others(1, lent);
  for (unsigned seed = 1; seed <= 4; seed++) noise(seed);
  check(!exists("new") && !exists("made") && !exists("taken") && !exists("x"), "something was made outside");
  struct stat status;
  check(stat("secret", &status) == 0 && status.st_size == 6 && (status.st_mode & 0777) == 0600, "the secret changed");
  files_free(&machine);
  printf("%s\n", failures == 0 ? "Nothing led out of the directory." : "There are ways out.");
  return failures == 0 ? 0 : 1;
}
