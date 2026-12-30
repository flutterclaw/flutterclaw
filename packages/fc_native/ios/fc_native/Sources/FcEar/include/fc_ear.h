#ifndef FC_EAR_H
#define FC_EAR_H

/* The functions of TinyASR that Dart calls, in the order of `EarFunctions.names` in
 * lib/src/ear/ear_functions.dart. Somebody has to name them in here: the library is static, and the
 * linker leaves out what nobody uses. */
const void *fc_ear_functions(void);

#endif
