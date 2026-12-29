// What the floating point code of TinyEMU needs of its helpers.
#ifndef CUTILS_H
#define CUTILS_H

#include <inttypes.h>
#include <stdint.h>

#define unlikely(x) __builtin_expect(!!(x), 0)
#define no_inline __attribute__((noinline))
#define __maybe_unused __attribute__((unused))

#define xglue(x, y) x##y
#define glue(x, y) xglue(x, y)

typedef int BOOL;
enum { FALSE = 0, TRUE = 1 };

#endif
