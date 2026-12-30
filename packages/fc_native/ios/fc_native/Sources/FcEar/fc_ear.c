#include "fc_ear.h"

#include "tinyasr.h"

static const void *const functions[] = {
    (const void *)tinyasr_version,
    (const void *)tinyasr_load_file,
    (const void *)tinyasr_free,
    (const void *)tinyasr_session_new,
    (const void *)tinyasr_session_push,
    (const void *)tinyasr_session_finish,
    (const void *)tinyasr_session_free,
    (const void *)tinyasr_file_new,
    (const void *)tinyasr_file_push,
    (const void *)tinyasr_file_finish,
    (const void *)tinyasr_file_next,
    (const void *)tinyasr_file_free,
};

const void *fc_ear_functions(void) { return functions; }
