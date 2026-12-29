// The descriptors of the process, which the guest shares with the app.
#ifndef FCVM_DESCRIPTORS_H
#define FCVM_DESCRIPTORS_H

// Lets the process have more of them. iOS begins with 256, which the build of a program inside the guest uses up.
void descriptors_prepare(void);
// For one that was just opened for the guest, or -1. When there are few left it is closed again, and the result is -1 with
// EMFILE: the guest can work around that, the database of the app cannot.
int descriptor_for_guest(int descriptor);

#endif
