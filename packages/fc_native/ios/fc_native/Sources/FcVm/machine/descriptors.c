#include "descriptors.h"

#include <errno.h>
#include <sys/resource.h>
#include <unistd.h>

#define WANTED 4096
#define KEPT_FOR_APP 256

static int most = WANTED - KEPT_FOR_APP;

void descriptors_prepare(void) {
  struct rlimit limit;
  if (getrlimit(RLIMIT_NOFILE, &limit) != 0) return;
  if (limit.rlim_cur < WANTED) {
    struct rlimit wanted = limit;
    wanted.rlim_cur = limit.rlim_max < WANTED ? limit.rlim_max : WANTED;
    if (setrlimit(RLIMIT_NOFILE, &wanted) == 0) limit = wanted;
  }
  if (limit.rlim_cur >= WANTED) return;
  most = (int)(limit.rlim_cur > 2 * KEPT_FOR_APP ? limit.rlim_cur - KEPT_FOR_APP : limit.rlim_cur / 2);
}

int descriptor_for_guest(int descriptor) {
  // The system gives out the lowest free number, so a high one says how many there are.
  if (descriptor < most) return descriptor;
  close(descriptor);
  errno = EMFILE;
  return -1;
}
