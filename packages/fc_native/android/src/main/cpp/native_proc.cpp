// Starts and controls the processes of the sandbox. Kotlin side: NativeProc.kt.
//
// ProcessBuilder cannot give a child a third pipe or a session of its own, and the
// exec contract needs both.
#include <jni.h>

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <fcntl.h>
#include <poll.h>
#include <sys/wait.h>
#include <unistd.h>

#include "syscall_filter.h"

// `_1` is how JNI writes the underscore of the package name.
#define NATIVE(type, name) \
  extern "C" JNIEXPORT type JNICALL Java_ai_flutterclaw_fc_1native_sandbox_NativeProc_##name

namespace {

// The arrays hold UTF-8 bytes: GetStringUTFChars would yield modified UTF-8, which
// changes emoji and NUL.
std::vector<std::string> toStrings(JNIEnv* env, jobjectArray array) {
  std::vector<std::string> out;
  const jsize count = env->GetArrayLength(array);
  out.reserve(static_cast<size_t>(count));
  for (jsize i = 0; i < count; ++i) {
    auto* bytes = static_cast<jbyteArray>(env->GetObjectArrayElement(array, i));
    std::string value(static_cast<size_t>(env->GetArrayLength(bytes)), '\0');
    env->GetByteArrayRegion(bytes, 0, static_cast<jsize>(value.size()),
                            reinterpret_cast<jbyte*>(&value[0]));
    out.push_back(std::move(value));
    env->DeleteLocalRef(bytes);
  }
  return out;
}

std::vector<char*> toPointers(std::vector<std::string>& values) {
  std::vector<char*> out;
  out.reserve(values.size() + 1);
  for (auto& value : values) out.push_back(&value[0]);
  out.push_back(nullptr);
  return out;
}

jintArray toArray(JNIEnv* env, const jint* values, jsize count) {
  jintArray out = env->NewIntArray(count);
  if (out != nullptr) env->SetIntArrayRegion(out, 0, count, values);
  return out;
}

// Descriptors that the child gets as 0 to 3 are first moved away from that range, so
// that no dup2 below overwrites one that is still needed.
int moveHigh(int fd) {
  const int moved = fcntl(fd, F_DUPFD_CLOEXEC, 64);
  const int error = errno;
  close(fd);
  errno = error;
  return moved;
}

void closeOnce(int& fd) {
  if (fd >= 0) close(fd);
  fd = -1;
}

struct Pipes {
  int in[2] = {-1, -1};
  int out[2] = {-1, -1};
  int status[2] = {-1, -1};

  ~Pipes() {
    for (int* pair : {in, out, status}) {
      closeOnce(pair[0]);
      closeOnce(pair[1]);
    }
  }
};

bool openPipes(Pipes& pipes) {
  if (pipe2(pipes.in, O_CLOEXEC) != 0 || pipe2(pipes.out, O_CLOEXEC) != 0) return false;
  pipes.in[0] = moveHigh(pipes.in[0]);
  pipes.out[1] = moveHigh(pipes.out[1]);
  return pipes.in[0] >= 0 && pipes.out[1] >= 0;
}

// Between fork and exec only functions that are safe in a signal handler are allowed:
// another thread may have held any lock when the process was copied.
[[noreturn]] void runChild(int input, int output, int status, int highestFd,
                           const CallFilter& filter, char* const* argv, char* const* envp) {
  setsid();
  dup2(input, 0);
  dup2(output, 1);
  dup2(output, 2);
  dup2(status, 3);
  for (int fd = 4; fd < highestFd; ++fd) close(fd);
  for (int number = 1; number < NSIG; ++number) signal(number, SIG_DFL);
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, nullptr);
  if (filter.apply()) execve(argv[0], argv, envp);
  _exit(127);
}

}  // namespace

// Returns {pid, stdin, stdout, status}, or {-errno}. The three descriptors are non-blocking and
// belong to the caller.
NATIVE(jintArray, spawn)(JNIEnv* env, jclass, jobjectArray jargv, jobjectArray jenvp) {
  auto argvStrings = toStrings(env, jargv);
  auto envpStrings = toStrings(env, jenvp);
  auto argv = toPointers(argvStrings);
  auto envp = toPointers(envpStrings);

  auto failure = [env](int error) {
    const jint value = -error;
    return toArray(env, &value, 1);
  };
  Pipes pipes;
  if (pipe2(pipes.status, O_CLOEXEC) != 0) return failure(errno);
  pipes.status[1] = moveHigh(pipes.status[1]);
  if (pipes.status[1] < 0) return failure(errno);
  if (!openPipes(pipes)) return failure(errno);
  for (int fd : {pipes.status[0], pipes.out[0], pipes.in[1]}) {
    if (fd >= 0) fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  }

  const long limit = sysconf(_SC_OPEN_MAX);
  const int highestFd = limit > 0 && limit < 65536 ? static_cast<int>(limit) : 65536;
  const CallFilter filter(getpid(), getpgrp());
  const pid_t pid = fork();
  if (pid < 0) return failure(errno);
  if (pid == 0) {
    runChild(pipes.in[0], pipes.out[1], pipes.status[1], highestFd, filter, argv.data(),
             envp.data());
  }

  const jint result[4] = {pid, pipes.in[1], pipes.out[0], pipes.status[0]};
  pipes.in[1] = pipes.out[0] = pipes.status[0] = -1;  // now owned by the caller
  return toArray(env, result, 4);
}

// {read end, write end} of a pipe that wakes a thread waiting in poll, or {-errno}.
NATIVE(jintArray, pipe)(JNIEnv* env, jclass) {
  int ends[2];
  if (pipe2(ends, O_CLOEXEC | O_NONBLOCK) != 0) {
    const jint error = -errno;
    return toArray(env, &error, 1);
  }
  const jint result[2] = {ends[0], ends[1]};
  return toArray(env, result, 2);
}

// Waits until one of `fds` is ready. `events` holds what to wait for and receives what
// happened. Entries of -1 are skipped. Returns how many are ready, 0 after the timeout.
NATIVE(jint, poll)(JNIEnv* env, jclass, jintArray jfds, jintArray jevents, jint timeoutMillis) {
  constexpr jsize kMost = 8;
  const jsize count = env->GetArrayLength(jfds);
  if (count > kMost || env->GetArrayLength(jevents) != count) return -EINVAL;
  jint fds[kMost];
  jint events[kMost];
  env->GetIntArrayRegion(jfds, 0, count, fds);
  env->GetIntArrayRegion(jevents, 0, count, events);
  pollfd entries[kMost];
  for (jsize i = 0; i < count; ++i) entries[i] = {fds[i], static_cast<short>(events[i]), 0};
  const int ready = poll(entries, static_cast<nfds_t>(count), timeoutMillis);
  if (ready < 0 && errno != EINTR) return -errno;
  for (jsize i = 0; i < count; ++i) events[i] = ready > 0 ? entries[i].revents : 0;
  env->SetIntArrayRegion(jevents, 0, count, events);
  return ready < 0 ? 0 : ready;
}

// Bytes read, 0 at the end, or -errno.
NATIVE(jint, read)(JNIEnv* env, jclass, jint fd, jbyteArray buffer) {
  char chunk[16384];
  const jsize capacity = env->GetArrayLength(buffer);
  const size_t wanted = std::min(sizeof chunk, static_cast<size_t>(capacity));
  ssize_t count;
  do count = read(fd, chunk, wanted);
  while (count < 0 && errno == EINTR);
  if (count < 0) return -errno;
  env->SetByteArrayRegion(buffer, 0, static_cast<jsize>(count),
                          reinterpret_cast<const jbyte*>(chunk));
  return static_cast<jint>(count);
}

// Bytes written, which can be fewer than asked for, or -errno.
NATIVE(jint, write)(JNIEnv* env, jclass, jint fd, jbyteArray buffer, jint offset, jint length) {
  char chunk[16384];
  const jsize wanted = std::min(static_cast<jint>(sizeof chunk), length);
  env->GetByteArrayRegion(buffer, offset, wanted, reinterpret_cast<jbyte*>(chunk));
  if (env->ExceptionCheck()) return -EINVAL;
  ssize_t count;
  do count = write(fd, chunk, static_cast<size_t>(wanted));
  while (count < 0 && errno == EINTR);
  return count < 0 ? -errno : static_cast<jint>(count);
}

NATIVE(jint, close)(JNIEnv*, jclass, jint fd) { return close(fd) == 0 ? 0 : -errno; }

// A negative pid addresses the process group, as in kill(2).
NATIVE(jint, kill)(JNIEnv*, jclass, jint pid, jint signal) {
  return kill(pid, signal) == 0 ? 0 : -errno;
}

// Blocks until the child ends, then forgets it: exit code, or 128 plus the signal.
NATIVE(jint, waitFor)(JNIEnv*, jclass, jint pid) {
  int status = 0;
  pid_t result;
  do result = waitpid(pid, &status, 0);
  while (result < 0 && errno == EINTR);
  if (result < 0) return -errno;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
