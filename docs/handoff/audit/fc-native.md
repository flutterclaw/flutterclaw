# FlutterClaw native layer audit (key: fc-native)

Date: 2026-12-26. Scope: `android/**`, `ios/**`, `scripts/**`, `.github/workflows/**`, the native-facing Dart services, `docs/ios-sandbox-networking.md`, `docs/release.md`. Paths are relative to `/home/user/flutterclaw` unless absolute.

Evidence labels: **[RUN]** = I executed it in `/home/user/lab/fc-native`; **[SRC]** = read in source; **[DOC]** = official page, URL given; **[INFER]** = reasoning, not tested. No Android device, emulator or macOS host was available, so nothing here was run on a phone or built with Xcode.

---

## 0. Decisions to take first

1. **The Android project does not build on Flutter 3.50.4.** Gradle 8.14 is below Flutter's hard minimum of 9.3.1 [RUN]. Section 5 has a combination that configures successfully.
2. **The Android shell is not usable by Hermes today.** It has no bash, a 120 s limit, a stdin that never closes, a deadlock above ~32K characters of output, and it kills only proot, not the commands. Section 2.4 has a replacement; its exec protocol and native helper passed on Linux.
3. **The iOS shell is broken and should not be advertised.** Commands return before finishing and always report exit 0. The idle VM uses about 75% of a core and 591 MB. It also downloads code (guideline 2.5.2). Declare `shell_available=false`.
4. **The background story violates or collides with platform rules on both systems.** iOS plays a silent audio loop (2.5.4). Android uses a `dataSync` foreground service, limited to 6 h per 24 h and not startable at boot.
5. **Google Play forbids the current UI automation use.** The policy says using the Accessibility API to "autonomously initiate, plan, and execute actions" is "strictly prohibited". Split the app into `play` and `full` flavors, as OpenClaw does.
6. **There is no CI** for analysis, tests or builds.

---

## 1. What Hermes needs from a phone shell

Source: `/home/user/nousresearch/hermes-agent` @03c5a0cd: `tui_gateway/contracts/server_requests.py:504-558`, `tui_gateway/contracts/liveness.py:40-104`, `terminal_backends/{device,environment}.py`, `environment_session_env.py`, `apps/desktop/electron/user-device/executor.ts`.

| Topic | Contract |
|---|---|
| Requests (server to client) | `device.authorize`, `device.exec`, `device.cancel`, `device.release`. Error 4403 = grant forgotten |
| Exec params | `device_id, exec_id (1-64), grant, command, login=false, timeout_s 1..86400 (default 180), stdin\|null, cwd\|null` |
| Exec result | `{output, exit_code, truncated}`; stdout+stderr combined, UTF-8 lossy, **tail** kept |
| Output cap | 1 MiB (`DEVICE_EXEC_OUTPUT_CAP`). `fetch_file` moves 512 KiB chunks as base64 (~700 KB), so a smaller cap breaks file transfer |
| Shell | **bash** `-c` / `-lc`, "never a bare /bin/sh" |
| stdin | written, then closed, always (even when null) |
| Exit codes | 124 timeout + `\n[Command timed out after Ns]`; 130 cancel + `\n[Command cancelled]`; 126 missing cwd; 127 spawn error |
| Completion | when the main shell exits, plus a 250 ms drain. **Background jobs keep running** |
| Kill | whole tree, only on timeout or cancel |
| Concurrency | several execs at once, keyed by `exec_id` |

Tools used by its wrapper scripts: `mktemp mv awk grep base64 tail head wc sha256sum`, plus bash builtins `source`, `declare -f/-F/-p`, `alias -p`, `shopt`, `compgen`. File tools (read, write, patch, search) also run through exec. Snapshot files live in `temp_dir` and must persist between execs.

Descriptor constraints that affect us (`liveness.py`): `os` is a **closed enum `windows|macos|linux`**. There is no android or ios value, so an Android phone must say `linux` (accurate for the Alpine guest) and put "Android 17 (Alpine 3.25 sandbox)" in `os_version`. `device_id` must match `^[A-Za-z0-9_-]{8,64}$`. `shell_available=false` is legal and is the right value for iOS. `hardware` may be sent only when the backend answered `device_bridge_hardware`.

---

## 2. Android sandbox

### 2.1 How it works now
File: `android/app/src/main/kotlin/ai/flutterclaw/flutterclaw/SandboxHandler.kt` (888 lines); Dart side `lib/services/sandbox_service.dart`, `lib/tools/sandbox_tools.dart`.

1. `libproot.so` and `libproot-loader.so` ship in `jniLibs` and are executed from `nativeLibraryDir`. This needs extracted libraries.
2. First use downloads the Alpine 3.21.3 minirootfs from dl-cdn.alpinelinux.org and unpacks it with a hand-written tar reader to `filesDir/sandbox/rootfs`. `resolv.conf` is hard-coded to 8.8.8.8/8.8.4.4.
3. Exec: `proot -0 -r <rootfs> -b /dev -b /proc -b /sys -w <wd> /bin/sh -c <cmd>`.
4. One-shot exec collects output; streaming goes through a single EventChannel; a PTY path uses `pty_helper.cpp`.
5. The minirootfs is BusyBox only. **bash, python3, curl and git are absent**, although the tool description promises bash and Python.

### 2.2 Gap against the contract

| Need | Today | Verdict |
|---|---|---|
| bash | `/bin/sh` (ash), `:263` | missing |
| python3, git, ripgrep | not installed | missing |
| Process-tree kill | `destroyForcibly()` on proot only | broken: children survive [RUN] |
| stdin | pipe never closed, `:245-321` | `cat` hangs until timeout |
| Timeout | max 120 s, `sandbox_tools.dart:96,207`; returns -1 | too short, wrong code |
| Concurrency | one global sink (`:72`), one PTY fd (`:67`), stdin goes to the last process (`:541`) | broken |
| Output cap | ~32K chars, head kept, then **deadlock** | broken [RUN] |
| Background jobs | exec waits for them | broken [RUN]: `sleep 4 & echo hi` took 4.0 s |
| Works in background | handler exists only on the Activity engine | broken, D1 |

### 2.3 Defects

| ID | Sev | Where | Defect | Fix |
|---|---|---|---|---|
| D1 | P0 | `MainActivity.kt:67-73`; `lib/core/runtime/isolate_runtime.dart:208`; `sandbox_service.dart:78` | The sandbox channel is registered only on the Activity's engine, but the gateway's runtime registers `RunShellCommandTool` inside the foreground-service isolate. The call throws `MissingPluginException`, which `on PlatformException` does not catch | Register channels on every engine from a process-wide singleton (2.4) |
| D2 | P0 | `MainActivity.kt:157` | `onDestroy` calls `sandboxHandler.cleanup()`: swiping the Activity away kills running commands | Service/Application owns the manager |
| D3 | P0 | `:861-881` | `readCapped` stops reading at the cap; the pipe fills and the command blocks until timeout [RUN] | Keep draining, keep the tail |
| D4 | P0 | `:88,107,283,402,488,560` | SIGKILL to proot orphans its tracees [RUN] | `SIGQUIT` to proot: kills all tracees, including `setsid` ones [RUN] |
| D5 | P0 | `:47-51`, `:186` | SHA-256 values are empty, so verification is skipped | Pin values (2.5) |
| D6 | P0 | `:245-321` | stdin never closed | Close after writing |
| D7 | P1 | `:86-92` | `onCancel` kills every process. Flutter calls it on the old stream when a second listener attaches, so two streams kill each other | Per-exec IDs and streams |
| D8 | P1 | `:172`, `:834` | A cached tarball counts as valid if >500 KB; no HTTP status check, no temp file + rename | `.part` + hash + atomic rename |
| D9 | P1 | `:117` | Rootfs counts as valid if busybox or sh exists, so a half extraction passes; no lock around setup | `.complete` marker, versioned directory, mutex |
| D10 | P1 | `:631` | Path traversal check is `startsWith` without a separator and follows symlinks | Canonical parent check + `File.separator`; never write through a symlink |
| D11 | P1 | `:676`, `:699` | Hard links copied; `skip()` may under-skip; no PAX headers; modes other than exec lost | Use commons-compress |
| D12 | P1 | `:347-429` | PTY child is not a session leader and has no controlling terminal: Ctrl-C and `/dev/tty` fail | `NativeProc` (2.4) |
| D13 | P1 | `:392` | Bytes decoded per 4096-byte chunk: multibyte characters are corrupted | Stateful `CharsetDecoder` |
| D14 | P1 | `:406-409`, `:425`, `:427` | Master closed right after `waitFor` (tail lost, fd reuse); slave closed twice; the exception fallback can **run the command a second time** | Single owner for fds; no re-run |
| D15 | P1 | `:214` | DNS fixed to 8.8.8.8: ignores VPN and IPv6-only networks | Write `resolv.conf` from `LinkProperties.dnsServers` on network change |
| D16 | P2 | `:39` | Pinned to 3.21.3 with no upgrade path; stable is 3.25.1 | 2.5 |
| D17 | P2 | `:62` | Unbounded thread pool, 3+ threads per exec | Limit concurrent execs (e.g. 4) |
| D18 | P2 | `sandbox_tools.dart` | Strips output lines matching `^[~/][^ ]*? # .*`, so real output disappears; `debugPrint` logs commands and output | Remove both |
| D19 | P2 | `pty_helper.cpp` | No EINTR handling, partial writes ignored, `len` not checked against the array | Delete the file |

### 2.4 Replacement design

**Ownership.** One `SandboxManager` object per process, created from `Application`. A small `SandboxPlugin.register(engine)` attaches channels to the Activity engine and to the foreground-service engine. Put it in a local Flutter plugin package (`packages/fc_native`) so `GeneratedPluginRegistrant` registers it on **every** engine without manual wiring. Do the same for ui_automation, overlay and notification channels.

**Exec protocol.** proot exits only when its last tracee exits, so its exit cannot mean "command finished". `--kill-on-exit` is not an option either, because Hermes expects background jobs to survive. Report the main shell's status on fd 3:

```
argv = libproot.so -0 -r <rootfs> -b /dev -b /proc -b /sys -b <workspace>:/root/workspace -w <cwd>
       /bin/sh -c '"$@" 3>&-; ec=$?; echo $ec >&3; exit $ec' fc  /bin/bash -c|-lc <command>
```

Results with the app's x86_64 `libproot.so` and Alpine 3.21.3 rootfs [RUN, `/home/user/lab/fc-native/spawn2.py`; guest shell was BusyBox sh because bash is not in the minirootfs]:

| Case | Result |
|---|---|
| `echo hi; exit 7` | code 7, 0.03 s |
| `cat` with stdin / without stdin | returns the data / returns at once |
| `sleep 31.7 & echo started` | returns in 0.31 s, job still alive; SIGQUIT to proot then removes it |
| `setsid sleep & sleep`, timeout 1 s | code 124, no survivors, including the `setsid` one |
| 5 MB of output | no deadlock, last 1,048,576 bytes kept, `truncated` |
| `kill -9 $$` | 137 |

**Algorithm.**
1. `spawn` returns `{pid, stdin, stdout, status}`. Write stdin on its own thread, then close it.
2. Read stdout into a 1 MiB ring buffer. Drop the leading partial UTF-8 sequence if truncated.
3. When fd 3 delivers a line: exit code known; drain 250 ms; reply. Keep a drainer on stdout until EOF, so background jobs never block or get SIGPIPE.
4. fd 3 at EOF without a line: use `waitPid`; treat as a spawn or proot failure.
5. Timeout or cancel: `Os.kill(pid, SIGQUIT)`; after 2 s `SIGKILL`. Reply 124 or 130 with the exact Hermes text.
6. Check `cwd` first; if missing return 126.
7. Hold a partial wake lock only while an exec runs, with a deadline of `timeout_s + 10`.
8. Keep a registry of proot PIDs with live background jobs, to show in the UI and to stop on `device.release`.

**Native helper.** Replaces `pty_helper.cpp`. Compiled with NDK 28.2 for arm64, armv7 and x86_64 with `-Wall -Wextra -Werror`. Run on a host JVM: pipe and PTY modes, UTF-8 argv including emoji, `setsid`, working `/dev/tty` in PTY mode, no leaked fds, 127 for a bad binary [RUN]. Full file: `/home/user/lab/fc-native/spawn/native_proc.cpp`.

```cpp
#include <jni.h>
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <string>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <vector>
#include <cstdlib>
#include <cstring>

namespace {
std::vector<std::string> toStrings(JNIEnv* env, jobjectArray arr) {
  std::vector<std::string> out;
  for (jsize i = 0, n = env->GetArrayLength(arr); i < n; ++i) {
    auto s = static_cast<jbyteArray>(env->GetObjectArrayElement(arr, i));  // UTF-8 bytes, not modified UTF-8
    std::string v(env->GetArrayLength(s), '\0');
    env->GetByteArrayRegion(s, 0, static_cast<jsize>(v.size()), reinterpret_cast<jbyte*>(v.data()));
    out.push_back(std::move(v));
    env->DeleteLocalRef(s);
  }
  return out;
}
std::vector<char*> toPtrs(std::vector<std::string>& v) {
  std::vector<char*> p;
  for (auto& s : v) p.push_back(s.data());
  p.push_back(nullptr);
  return p;
}
int high(int fd) {  // move above the 0..3 range so dup2 below never self-aliases
  int n = fcntl(fd, F_DUPFD_CLOEXEC, 64);
  close(fd);
  return n;
}
}  // namespace

// Returns {pid, stdinWrite, stdoutRead, statusRead}; on a PTY stdinWrite == stdoutRead == master. {-errno} on failure.
extern "C" JNIEXPORT jintArray JNICALL Java_ai_flutterclaw_flutterclaw_NativeProc_spawn(
    JNIEnv* env, jclass, jobjectArray jargv, jobjectArray jenvp, jboolean pty, jint rows, jint cols) {
  auto argvS = toStrings(env, jargv);
  auto envS = toStrings(env, jenvp);
  auto argv = toPtrs(argvS);
  auto envp = toPtrs(envS);  // everything that allocates happens before fork()

  int in[2] = {-1, -1}, out[2] = {-1, -1}, st[2] = {-1, -1};
  auto fail = [&](int e) {
    for (int* p : {in, out, st}) for (int i = 0; i < 2; ++i) if (p[i] >= 0) close(p[i]);
    jint v = -e;
    jintArray r = env->NewIntArray(1);
    env->SetIntArrayRegion(r, 0, 1, &v);
    return r;
  };
  if (pipe2(st, O_CLOEXEC) != 0) return fail(errno);
  st[1] = high(st[1]);
  if (pty) {
    int m = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
    char name[64];
    if (m < 0 || grantpt(m) != 0 || unlockpt(m) != 0 || ptsname_r(m, name, sizeof name) != 0) {
      int e = errno; if (m >= 0) close(m); return fail(e);
    }
    out[0] = m;
    out[1] = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (out[1] < 0) return fail(errno);
    out[1] = high(out[1]);
    winsize ws{static_cast<unsigned short>(rows), static_cast<unsigned short>(cols), 0, 0};
    ioctl(out[0], TIOCSWINSZ, &ws);
    termios t{};
    if (tcgetattr(out[1], &t) == 0) { t.c_iflag |= IUTF8; tcsetattr(out[1], TCSANOW, &t); }
  } else {
    if (pipe2(in, O_CLOEXEC) != 0 || pipe2(out, O_CLOEXEC) != 0) return fail(errno);
    in[0] = high(in[0]);
    out[1] = high(out[1]);
  }

  pid_t pid = fork();
  if (pid < 0) return fail(errno);
  if (pid == 0) {  // async-signal-safe calls only
    setsid();
    if (pty) ioctl(out[1], TIOCSCTTY, 0);
    dup2(pty ? out[1] : in[0], 0);
    dup2(out[1], 1);
    dup2(out[1], 2);
    dup2(st[1], 3);
    for (int fd = 4; fd < 4096; ++fd) close(fd);
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, nullptr);
    for (int s = 1; s < 32; ++s) signal(s, SIG_DFL);
    execve(argv[0], argv.data(), envp.data());
    _exit(127);
  }
  close(st[1]); st[1] = -1;
  close(out[1]); out[1] = -1;
  if (!pty) { close(in[0]); in[0] = -1; }
  jint v[4] = {pid, pty ? out[0] : in[1], out[0], st[0]};
  jintArray r = env->NewIntArray(4);
  env->SetIntArrayRegion(r, 0, 4, v);
  return r;
}

// Blocks until the child ends: exit code, or 128 + signal.
extern "C" JNIEXPORT jint JNICALL Java_ai_flutterclaw_flutterclaw_NativeProc_waitPid(JNIEnv*, jclass, jint pid) {
  int s = 0;
  pid_t r;
  do { r = waitpid(pid, &s, 0); } while (r < 0 && errno == EINTR);
  if (r < 0) return -errno;
  return WIFEXITED(s) ? WEXITSTATUS(s) : 128 + WTERMSIG(s);
}

extern "C" JNIEXPORT jint JNICALL Java_ai_flutterclaw_flutterclaw_NativeProc_resize(
    JNIEnv*, jclass, jint master, jint rows, jint cols) {
  winsize ws{static_cast<unsigned short>(rows), static_cast<unsigned short>(cols), 0, 0};
  return ioctl(master, TIOCSWINSZ, &ws) == 0 ? 0 : -errno;
}
```

Kotlin binding. Pass argv as UTF-8 **bytes**: `GetStringUTFChars` yields modified UTF-8 and corrupts emoji.

```kotlin
internal object NativeProc {
  init { System.loadLibrary("fcnative") }
  @JvmStatic external fun spawn(argv: Array<ByteArray>, env: Array<ByteArray>, pty: Boolean, rows: Int, cols: Int): IntArray
  @JvmStatic external fun waitPid(pid: Int): Int
  @JvmStatic external fun resize(master: Int, rows: Int, cols: Int): Int
}
// Wrap each fd exactly once: ParcelFileDescriptor.adoptFd(fd). In PTY mode stdin and stdout are the SAME fd: adopt it once.
```

Channel contract (Pigeon-generated is preferable to hand-written maps):

```
exec(execId, command, login, timeoutMs<=86_400_000, stdin?, cwd?, stream: Boolean) -> {output, exitCode, truncated}
cancel(execId) -> Boolean        writeStdin(execId, bytes)      resize(execId, rows, cols)
events: {execId, type: "out"|"exit"|"setup", ...}    // one broadcast stream, filtered in Dart
```

**Known limits to test on a device [INFER].** (a) Android 12+ kills "phantom" child processes beyond a system-wide limit (32 by default); heavy builds can hit it (https://github.com/termux/termux-app/issues/2366). (b) Android 17 adds per-app memory limits (https://developer.android.com/about/versions/17/behavior-changes-all#app-memory-limits). (c) proot on a 16 KB kernel. (d) ELF binaries inside the rootfs must themselves be aligned for 16 KB kernels.

### 2.5 Rootfs provisioning

Hashes from `https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/<arch>/latest-releases.yaml`, fetched 2026-12-26, Alpine **3.25.1** (2026-12-15):

| ABI | File | Bytes | SHA-256 |
|---|---|---|---|
| arm64-v8a | `alpine-minirootfs-3.25.1-aarch64.tar.gz` | 4,048,131 | `ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964` |
| armeabi-v7a | `alpine-minirootfs-3.25.1-armv7.tar.gz` | 3,198,979 | `8613f913a130001b88e2477f6c032da5c170eb7854aff9a5f3e25c6225235469` |
| x86_64 | `alpine-minirootfs-3.25.1-x86_64.tar.gz` | 3,722,961 | `b1382140c8e6c1b83d2aa7a1e2f1ea96d049110e9e75f79ea64af63ec0fa5a53` |

- **Pre-bake our own rootfs in CI** instead of running `apk add` on the user's first command: `bash coreutils grep gawk sed findutils tar gzip curl ca-certificates git python3 ripgrep`. Publish per ABI with a signed manifest. First use then needs one verified download.
- Layout: `sandbox/rootfs-<version>/` + `.complete`; `sandbox/home/` bind-mounted to `/root`, so upgrades keep user data. Extract to `rootfs-<version>.tmp`, then rename. Delete the previous version after the first successful exec.
- Conformance probe after install and on version change: run a script that uses every item in section 1. Set `shell_available` from its result, not from file existence.

---

## 3. iOS sandbox

### 3.1 How it works now
`ios/Runner/WasmSandboxHandler.swift` (1146 lines) downloads a 127,141,987-byte WASM image from a GitHub release into Documents. It contains the TinyEMU RISC-V emulator and Alpine. wazero (through `ios/c2w-net-ios/network.go`, with a gvisor user-space network) or WAMR interprets it. One persistent VM is driven through stdin/stdout pipes, and an echoed marker is meant to signal the end of each command.

### 3.2 Measurements with the real image and the real `network.go`, on Linux [RUN]

| Metric | Value |
|---|---|
| Boot to first READY | 62 s wall, 55.7 s CPU (machine was loaded) |
| Resident memory | **591 MB** |
| **Idle** CPU | 3.73 CPU-s every 5 s, about 75% of one core; never stopped |
| `sleep 3; echo done` | returned after ~1.0 s with no output |
| Exit code | always 0 |

### 3.3 Defects

| ID | Sev | Where | Defect |
|---|---|---|---|
| I1 | P0 | `:466`, `:954` | The guest terminal echoes stdin, so `contains(sentinel)` matches the echoed `echo "__WAMR_EXIT__$?"` line. Commands finish early and later ones are out of step. READY has the same flaw (`:410`, `:789-793`) |
| I2 | P0 | `:510`, `:707` | The code parses the literal `$?"`, gets nil, and returns 0. Failures look like successes to the agent |
| I3 | P0 | session lifecycle | No idle shutdown |
| I4 | P0 | `:122` | Hash check disabled. Actual digest: `e99387410388ca2199e261a514f3eedb44cde2e61178c61b1de6719521a9568c` |
| I5 | P1 | `network.go:132,152,175` | `closeWazeroFiles()` locks `mu`, already held by `StartVM`: deadlock on every error path |
| I6 | P1 | `network.go:228-239` | The old VM's goroutine clears the state of a newly started VM |
| I7 | P1 | `network.go:147` | NAT maps guest 192.168.127.254 to host 127.0.0.1: guest code can reach the app's own gateway on 18789 |
| I8 | P1 | `:446`, `:953` | `String(bytes:encoding:.utf8) ?? ""` drops a whole chunk when a character is split |
| I9 | P1 | exec path | No lock during a command; concurrent execs interleave. `maxOutputBytes` unused; output discarded on timeout (`:687`); stderr never drained |
| I10 | P1 | `:107-112` | WAMR teardown closes fds while the VM thread still runs |
| I11 | P2 | `:1041` | Image stored in Documents without backup exclusion |
| I12 | P2 | `:168`, `:380` | `print` logs every command |
| I13 | P2 | `ios/Flutter/WAMR.xcconfig` | Commits `C2WNET_AVAILABLE` although the framework is git-ignored: a clean clone may compile code whose module is missing |

`docs/ios-sandbox-networking.md` and the README describe networking and a pre-booted kernel that do not match the code or the build workflow. Delete or rewrite.

### 3.4 Recommendation
**Remove the Linux VM from the default iOS build and declare `shell_available=false`.** Reasons: guideline 2.5.2 forbids downloading code that "introduces or changes features or functionality"; the 4.7 exceptions cover HTML5/JavaScript mini apps and "retro game console and PC emulator apps" that download **games**; memory and CPU are unsuitable for a phone. The iPhone stays useful to Hermes as a client and through native capabilities (camera, location, calendar, notifications, files). This removes ~1,150 lines of Swift, the Go bridge, both xcframeworks and two pods.

If the product owner wants it anyway, use a separate opt-in build and: replace the marker protocol with a guest agent process that speaks length-prefixed frames; as a minimum patch, `stty -echo` plus a per-command random nonce printed in two halves; stop the VM after 30 s idle and on `didEnterBackground`; bind the hash; block the NAT route to loopback.

---

## 4. Platform and store compliance

### 4.1 Android rules that apply

| Rule | Source | Effect here |
|---|---|---|
| Since 2026-08-31 new apps and updates must target API 36; existing apps API 35 | [Play target API](https://support.google.com/googleplay/android-developer/answer/11926878) | Flutter's default target (36) is right. Extensions ended 2026-11-01 |
| `dataSync` limited to 6 h per 24 h in background, reset when the user opens the app. Not stopping in time crashes the app | [FGS timeout](https://developer.android.com/develop/background-work/services/fgs/timeout) | The gateway declares `dataSync\|remoteMessaging`, so it can be timed out. I found no statement that a second type lifts the limit; assume it does not |
| `dataSync` may not start from `BOOT_COMPLETED` | [service types](https://developer.android.com/develop/background-work/services/fgs/service-types) | `background_service.dart:282` `autoRunOnBoot: true` fails on Android 15+ |
| `remoteMessaging` is for relaying text messages between a user's devices | same, [Play FGS](https://support.google.com/googleplay/android-developer/answer/13392821) | Does not describe an AI gateway; Play review risk |
| `connectedDevice` covers external devices over a **network connection**; needs e.g. `CHANGE_NETWORK_STATE` in the manifest | same | Best fit for "linked to your Hermes/OpenClaw gateway", and what OpenClaw's Play flavor uses |
| Background FGS start through `SYSTEM_ALERT_WINDOW` needs a visible overlay | [Android 15](https://developer.android.com/about/versions/15/behavior-changes-15) | The permission no longer helps by itself |
| No edge-to-edge opt-out; predictive back on by default at target 36, `onBackPressed` not called | [Android 16](https://developer.android.com/about/versions/16/behavior-changes-16) | Handle insets everywhere; set `enableOnBackInvokedCallback="true"` and use `PopScope` for interception (no `WillPopScope` in `lib`) |
| Orientation/resizability limits ignored on sw>=600dp; no opt-out at target 37 | Android 16 page and [Android 17](https://developer.android.com/about/versions/17/behavior-changes-17) | Adaptive layouts needed |
| `ACCESS_LOCAL_NETWORK` runtime permission at target 37, for outgoing **and incoming** LAN traffic; denied TCP usually looks like a **timeout** | [Local network](https://developer.android.com/privacy-and-security/local-network-permission) | Hits LAN gateways and mDNS. Do not declare or request it while targeting 36 |
| Background audio needs a while-in-use FGS at target 37 | Android 17 page | Voice/TTS replies in background |
| Certificate transparency on by default at target 37 | same | Test self-hosted gateways with private CAs |
| 16 KB pages: updates without support blocked from **2027-02-01** | [Page sizes](https://developer.android.com/guide/practices/page-sizes) | See 4.3 |
| Health permissions without a rationale activity are revoked | Android 16 page | The manifest has none |

### 4.2 Google Play policy

| Policy | Text (source) | Consequence |
|---|---|---|
| Device and Network Abuse | an app "may not download executable code (such as dex, JAR, .so files) from a source other than Google Play"; exception for a VM or interpreter with indirect access to Android APIs ([link](https://support.google.com/googleplay/android-developer/answer/16559646)) | The rootfs contains ELF binaries run natively by proot. proot is not a VM or interpreter, so I would not rely on the exception [INFER]. Play flavor: no downloaded rootfs |
| Accessibility API | "Any use ... that enables an app to autonomously initiate, plan, and execute actions or decisions is strictly prohibited"; assistants are not eligible for `isAccessibilityTool` ([link](https://support.google.com/googleplay/android-developer/answer/10964491)) | Agent-driven UI automation cannot ship on Play. `full` flavor only |
| `QUERY_ALL_PACKAGES` | not allowed when "the required task can be done with a less broad app-visibility method" ([link](https://support.google.com/googleplay/android-developer/answer/10158779)) | Replace with a launcher-intent `<queries>` |

Outside Play:
- Accessibility needs the "Allow restricted settings" step on Android 13+ for sideloaded apps. The onboarding must show it.
- Under Android 17 Advanced Protection, services that are not accessibility tools are blocked and existing grants revoked ([report](https://thehackernews.com/2026/03/android-17-blocks-non-accessibility.html); secondary source). Detect with `AdvancedProtectionManager` and explain.
- Developer verification: unregistered apps are restricted on certified devices in Brazil, Indonesia, Singapore and Thailand since 2026-09-30, worldwide in 2027; ADB and an "advanced flow" remain ([Google](https://developer.android.com/blog/posts/android-developer-verification-rolling-out-to-all-developers-on-play-console-and-android-developer-console)). **GitHub APKs need a verified developer identity and registered package name + key.**

### 4.3 16 KB page size
- LOAD segments: every arm64 and x86_64 library in the published v1.0.19 APK is aligned to at least 0x4000, and `zipalign -c -P 16` passes [RUN].
- RELRO: applying Google's written rule, one library fails: `libdatastore_shared_counter.so` (androidx.datastore), RELRO end 0x6000. The next writable segment starts at 0x9428, so the over-protected page holds no writable data and it should not crash [INFER]. datastore **1.2.1** and 1.3.0 pass the rule; 1.1.7 has the same layout as the APK [RUN]. Force `androidx.datastore:datastore-*:1.2.1` or newer if Play Console flags it.
- Add both checks to CI (section 6).

### 4.4 Android manifest and code defects

| ID | Sev | Where | Defect | Fix |
|---|---|---|---|---|
| A1 | P0 | `lib/tools/device_tools.dart:205` | Uses `exactAllowWhileIdle`, but no manifest declares `SCHEDULE_EXACT_ALARM`. The plugin then raises `exact_alarms_not_permitted` (`FlutterLocalNotificationsPlugin.java:775`), so **`schedule_reminder` fails on Android 12+** [SRC] | Use `inexactAllowWhileIdle` by default. Optionally declare `SCHEDULE_EXACT_ALARM`, check `canScheduleExactNotifications()`, and offer the settings screen. Do not use `USE_EXACT_ALARM` (reserved for alarm and calendar apps) |
| A2 | P0 | manifest, `background_service.dart:281-286` | FGS types, boot start, and a 5 s repeating event with a permanent wake lock that re-sums all sessions for the notification | `connectedDevice`; event-driven updates; no permanent wake lock |
| A3 | P1 | manifest | No Health Connect rationale (`ACTION_SHOW_PERMISSIONS_RATIONALE` + `VIEW_PERMISSION_USAGE` alias) | Add, or move Health to an optional feature |
| A4 | P1 | manifest | No `allowBackup`/`dataExtractionRules`: cloud backup may include transcripts, and secure-storage data restored without its key | `allowBackup="false"` + extraction rules |
| A5 | P1 | manifest | No `networkSecurityConfig`; cleartext is needed only for loopback and user-approved LAN hosts | Explicit config; use wss elsewhere |
| A6 | P1 | manifest | No `flutterclaw://` intent filter (iOS has the scheme), so pairing links fail | Add filter and an App Link |
| A7 | P1 | `accessibility_service_config.xml` | `typeAllMask` with an empty handler (`FlutterClawAccessibilityService.kt:47`) wakes the process for every UI event; `flagRequestFilterKeyEvents` is unused | `accessibilityEventTypes="typeWindowStateChanged"`, drop the flag, enable the component only on opt-in |
| A8 | P1 | `FlutterClawAccessibilityService.kt:252` | Password field text is returned to the model | Skip nodes with `isPassword` |
| A9 | P1 | same `:165`, `:202-238` | New executor per screenshot, never shut down; 200-node cap without telling the caller; `clickElement` does not climb to a clickable ancestor | Shared executor; report truncation; climb parents |
| A10 | P1 | `MainActivity.kt:392,462` | App listing and icon work on the main thread | Background dispatcher |
| A11 | P1 | `MainActivity.kt:413-456` | Launches model-chosen intents with arbitrary extras and reports success without checking | Allow-list actions, user confirmation, honest result |
| A12 | P1 | `MainActivity.kt:37`, `GatewayNotificationListener.kt:43` | Listener added on each `onCreate`; not added at boot; calls `startForegroundService` just to refresh a notification | Register once; use `NotificationManager.notify` |
| A13 | P1 | `background_service.dart:227` | The notification's "Open" button has no handler; `VISIBILITY_PUBLIC` shows status on the lock screen | Set content intent; `VISIBILITY_PRIVATE` |
| A14 | P1 | `app/build.gradle.kts` | Release falls back to the **debug key** when `key.properties` is missing; `docs/release.md` calls this fine | Fail unless `-PallowDebugSigning` |
| A15 | P2 | manifest | `extractNativeLibs` is deprecated in the manifest | `packaging.jniLibs.useLegacyPackaging = true`, only in the flavor with proot |
| A16 | P2 | `res/values*/styles.xml` | Legacy `Theme.Light.NoTitleBar`, no Android 12 splash | `Theme.SplashScreen`, themed/monochrome icon, `localeConfig` |
| A17 | P2 | `OverlayStatusView.kt`, `TouchFeedbackOverlay.kt` | Fixed hex colours and no content descriptions; touch effects force `LAYER_TYPE_SOFTWARE` on full-screen views with blur, which redraws the whole screen on the CPU each frame. (Scanned for patterns, not reviewed line by line) | One small ripple in a small window, hardware layer, dynamic colour, honour "remove animations" |
| A18 | P2 | dependencies | Merged manifest of v1.0.19 includes `AD_ID` and AdServices permissions through Firebase Analytics | Remove Analytics, or `tools:node="remove"` |

Naming trap: `GatewayNotificationListener` is not an Android `NotificationListenerService`. The app cannot read notifications; OpenClaw can (`DeviceNotificationListenerService`).

### 4.5 Flavors (follow OpenClaw)
Precedent: `/home/user/openclaw/openclaw/apps/android/app/build.gradle.kts:403-414` @3932cdab2. Its `play` flavor uses FGS `connectedDevice|microphone`; `thirdParty` adds `location`, the accessibility service (disabled by default), background location, SMS and call log.

| | `play` | `full` (GitHub/F-Droid) |
|---|---|---|
| Hermes/OpenClaw client, node capabilities, chat | yes | yes |
| proot shell | no (`shell_available=false`) | yes |
| UI automation, overlays | no | opt-in |
| Background location, package listing | no / launcher query | opt-in |
| FGS | `connectedDevice\|microphone` | + `location` |

```xml
<!-- src/main: replaces the current service entry -->
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" />
<uses-permission android:name="android.permission.CHANGE_NETWORK_STATE" />
<service android:name="com.pravera.flutter_foreground_task.service.ForegroundService"
         android:foregroundServiceType="connectedDevice|microphone" android:exported="false" />
```
Pass the type explicitly at `startService` (`serviceTypes`): start with `connectedDevice` only. Adding `microphone` requires `RECORD_AUDIO` granted and the app in the foreground, otherwise the start throws. Play still requires a declaration and video for each type. `connectedDevice` is started by the user pressing "Connect" and stops with "Disconnect".

### 4.6 iOS rules that apply

| Rule | Source | Effect here |
|---|---|---|
| 2.5.4: background services "only ... for their intended purposes" | [Guidelines](https://developer.apple.com/app-store/review/guidelines/) | `ios_background_audio_service.dart:61-72` loops `silence.mp3` at volume 0.01 to stay alive. **Remove** |
| 2.5.2: no downloaded code | same | Section 3.4 |
| 5.1.2(i): disclose and get explicit permission before sharing personal data "with third-party AI" | same | Consent screen naming the configured provider before the first message |
| 5.1.3: health data | same | Never use for other purposes; name the data collected |
| Xcode 26 / iOS 26 SDK mandatory since 2026-04-28; minimum target iOS 13 since 2026-09-09 | [Requirements](https://developer.apple.com/news/upcoming-requirements/) | Build with Xcode 26.x or newer |
| UIScene required when building with the SDK after iOS 26, "otherwise, your app won't launch" | [TN3187](https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle) | **Already met**: scene manifest + `SceneDelegate` + implicit engine |
| Required-reason APIs / privacy manifest | Requirements page | No `PrivacyInfo.xcprivacy` exists |
| Local network privacy: outgoing TCP to LAN and Bonjour need permission; **listening does not**; undetermined + background = denied with no prompt | [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) | Add the usage string and Bonjour types; trigger the prompt in the foreground during pairing |
| CocoaPods trunk read-only from 2026-12-02 (announced date) | [CocoaPods](https://blog.cocoapods.org/CocoaPods-Specs-Repo/) | Finish the SwiftPM migration (5.4) |

### 4.7 iOS background model without silent audio
An iOS app cannot keep an always-on WebSocket. The design must say so to the user and to the gateway.

| Situation | Mechanism |
|---|---|
| App open | Live WebSocket; the device is reported available |
| User starts a long agent run, then leaves | `BGContinuedProcessingTask` (iOS 26+). Must start in the foreground from a user action, report progress, and can be cancelled from the system Live Activity ([doc](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)). It may use the network. The system may still expire it |
| Same, iOS 15-25 | `beginBackgroundTask` for a short grace period, then close cleanly |
| Remote wake | APNs alert push; tapping it reconnects. Silent push is best effort |
| Voice session | `audio` mode only while a real conversation records or plays |
| Location triggers | `CLMonitor` / region monitoring instead of the Dart position stream |

### 4.8 iOS project defects

| ID | Sev | Where | Defect | Fix |
|---|---|---|---|---|
| X1 | P0 | `ios_background_audio_service.dart:61-72`, `background_service.dart:43-48` | Silent audio keep-alive | Delete service and asset |
| X2 | P0 | `ios/` | No privacy manifests for app or widget | See snippet; confirm reasons against the final binary |
| X3 | P1 | `AppDelegate.swift:31,125-144` | Activates a `.playback` audio session at every launch, which can stop the user's music | Activate only for voice |
| X4 | P1 | `Info.plist` | No `NSLocalNetworkUsageDescription`, `NSBonjourServices`, `ITSAppUsesNonExemptEncryption`; generic purpose strings | Add; make each string say what and when |
| X5 | P1 | `Info.plist:83-88` | `ai.flutterclaw.heartbeat` and `.refresh` are permitted, but no Swift file registers them | Register or remove |
| X6 | P1 | `Runner.entitlements` | `healthkit.access = health-records` (clinical records) is not used and has no matching usage string | Remove |
| X7 | P1 | `SceneDelegate.swift` | Cold-launch URL sent before Dart listens; `super` not called in `openURLContexts` | Buffer until Dart asks; call `super` |
| X8 | P1 | `project.pbxproj` | Widget has hard-coded version 1.0 (1); must match the app. Firebase plist is referenced (`:11,193,369`) but git-ignored, so a clean clone fails | Use `$(FLUTTER_BUILD_NAME)`/`$(FLUTTER_BUILD_NUMBER)`; make Firebase optional |
| X9 | P1 | `GatewayLiveActivity.swift` | Data through app-group UserDefaults with an empty `ContentState`, so APNs cannot update it; static uptime string; force unwrap `:6`; no `widgetURL`, no buttons, no stale date, no accessibility labels | Real `ContentState`; `Text(timerInterval:)`; `staleDate`; App Intent "Stop"; support tinted/clear rendering |
| X10 | P2 | `project.pbxproj` | `LastUpgradeCheck 1510`, C++ `gnu++0x`, duplicate Podfile.lock phases (`:419,:441`), team ID committed | Regenerate from the Flutter template |
| X11 | P2 | `secure_key_store.dart` | Default accessibility (unlocked only): reads fail in background on a locked phone | `KeychainAccessibility.first_unlock_this_device` |

```xml
<!-- ios/Runner/PrivacyInfo.xcprivacy: starting point -->
<key>NSPrivacyTracking</key><false/>
<key>NSPrivacyAccessedAPITypes</key><array>
  <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryUserDefaults</string>
        <key>NSPrivacyAccessedAPITypeReasons</key><array><string>CA92.1</string><string>1C8F.1</string></array></dict>
  <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
        <key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string></array></dict>
  <dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryDiskSpace</string>
        <key>NSPrivacyAccessedAPITypeReasons</key><array><string>E174.1</string></array></dict>
</array>
```
(1C8F.1 = app-group defaults. I wrote the reason codes from memory: check them against Apple's list. Add `NSPrivacyCollectedDataTypes` to match the App Store answers.)

### 4.9 Other Dart services

| Where | Defect | Fix |
|---|---|---|
| `geofence_service.dart:282-283` | Compares after assigning, so state changes are never saved; continuous Dart position stream is costly and stops when suspended | Native geofencing (`GeofencingClient`, `CLMonitor`) |
| `connectivity_service.dart` | VPN, satellite and "other" count as Wi-Fi; metered guessed from "cellular" | Native `NET_CAPABILITY_NOT_METERED`, `NWPath.isExpensive/isConstrained` |
| `battery_service.dart` | No power-save signal | Add `isPowerSaveMode` / `isLowPowerModeEnabled`; defer heartbeats and background runs |
| `live_activity_service.dart` | Update sends host `''`, port 0; updates every 5 s, also attempted on Android; ends all activities on each start | Update on state change only |
| `overlay_service.dart` | Static handler per isolate; `setResponseChannel` is overwritten by the last engine | Route by engine through the plugin |
| `ios_gateway_service.dart` | 15 s watchdog; agent wiring duplicated in start and restart | One builder; lifecycle-driven |

---

## 5. Toolchain upgrade

### 5.1 Android versions
Flutter 3.50.4 values from `/home/user/sdk/flutter/packages/flutter_tools/lib/src/android/gradle_utils.dart:34-102` and `gradle/src/main/kotlin/DependencyVersionChecker.kt:88-113`.

| Component | Repo | Hard minimum | Warns below | **Use** |
|---|---|---|---|---|
| Gradle | 8.14 | 9.3.1 | 9.5.0 | **9.5.0** |
| AGP | 8.11.1 | 9.1.1 | 9.3.1 | **9.3.1** (max known to Flutter: 9.4) |
| Kotlin | 2.2.20 | 2.4.10 | 2.4.20 | **2.4.20** |
| JDK | 17+ | 17 | - | **21** to run Gradle, bytecode 17 |
| NDK | flutter default | - | - | **28.2.13676358** |
| compileSdk / targetSdk | 36 / 36 | - | - | **36 / 36**; move to 37 as a separate change after `ACCESS_LOCAL_NETWORK` work |
| minSdk | 26 | 23 | - | **26** (health plugin) |
| google-services | 4.3.15 | - | - | drop, or 4.4.4 (tested) up to 4.6.0 |
| desugar_jdk_libs | 2.1.4 | - | - | 2.1.5 |

OpenClaw runs newer versions (AGP 9.5.1, Gradle 9.8.2, Kotlin 2.4.21), but it is not a Flutter app: do not copy them.

### 5.2 What happens in practice [RUN]
Lab copy, old lockfile, task `:app:help` (configuration only; no app was compiled).

| Step | Result |
|---|---|
| Unmodified | Fails: "Gradle version (8.14.0) is lower than Flutter's minimum supported version of 9.3.1" |
| Versions above | Fails: `flutter_contacts` 2.0.0 `build.gradle:27` reads `/opt/homebrew/Caskroom/flutter/3.32.4/...` unless `FLUTTER_ROOT` is set |
| + `FLUTTER_ROOT` | Fails: `flutter_inappwebview_android` 1.1.3 `build.gradle:44` uses `proguard-android.txt`, removed in AGP 9 |
| + `android.r8.proguardAndroidTxt.disallowed=false` | **BUILD SUCCESSFUL** (1m38s) |

Real fixes: `flutter_contacts` **2.6.4** resolves the SDK path properly. `flutter_inappwebview` has only 1.1.3 / 6.1.5 as stable, and 6.2.0-beta.3 (2026-02-04) as the newest; replace it with `webview_flutter` or keep the Gradle property. Flutter also warns that plugins applying the Kotlin Gradle Plugin "will fail to build" in future versions; in the old lockfile these are battery_plus, device_calendar, device_info_plus, firebase_analytics, flutter_contacts, flutter_foreground_task, flutter_tts, health, live_activities, mobile_scanner, package_info_plus, pdfx, record_android, share_plus, shared_preferences_android and speech_to_text.

### 5.3 Exact edits

`android/gradle/wrapper/gradle-wrapper.properties`
```diff
-distributionUrl=https\://services.gradle.org/distributions/gradle-8.14-all.zip
+distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-all.zip
```
`android/settings.gradle.kts`
```diff
-    id("com.android.application") version "8.11.1" apply false
+    id("com.android.application") version "9.3.1" apply false
-    id("com.google.gms.google-services") version("4.3.15") apply false
-    id("org.jetbrains.kotlin.android") version "2.2.20" apply false
+    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
```
`android/app/build.gradle.kts`
```diff
-    id("com.google.gms.google-services")
-    id("kotlin-android")
     id("dev.flutter.flutter-gradle-plugin")
-    kotlinOptions { jvmTarget = JavaVersion.VERSION_17.toString() }
+// top level, as in the Flutter template
+kotlin { compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 } }
-    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
+    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
```
(I tested with `kotlin-android` and google-services still applied. Removing them follows the template but needs its own run.)

`android/gradle.properties`: keep `android.newDsl=false` and `android.builtInKotlin=false`; **the Flutter 3.50.4 template sets both**. Raise `-Xmx` as the template does (8G) only on machines that have it; use 4G in CI.

Flavors, signing, packaging and shrinking:
```kotlin
android {
  flavorDimensions += "store"
  productFlavors {
    create("play") { dimension = "store" }
    create("full") { dimension = "store"; applicationIdSuffix = ".full" }   // or the same ID: see open questions
  }
  packaging { jniLibs { useLegacyPackaging = true } }   // needed while proot is executed from nativeLibraryDir
  buildTypes { release { isMinifyEnabled = true; isShrinkResources = true } }
}
```
Move `src/main/jniLibs` (proot) to `src/full/jniLibs` and the accessibility service to `src/full/AndroidManifest.xml`. Dart selects features with `appFlavor`.

### 5.4 iOS project
- Requirements: Flutter 3.50.4 needs Xcode 15 and recommends 16; the App Store needs **26+**. Its template target is iOS 15.0; the repo uses 15.5. Raising to **16.x or 17** would simplify Live Activities and widgets but drops devices: product decision.
- Regenerate `Runner.xcodeproj` from the template (`flutter create --platforms=ios` in a scratch directory, then re-add the widget target, entitlements and app group). Take `STRING_CATALOG_GENERATE_SYMBOLS` and the asset symbol settings from the template.
- SwiftPM: `FlutterGeneratedPluginSwiftPackage` is already integrated. Remaining pods:

| Pod today | SwiftPM version available |
|---|---|
| flutter_foreground_task 9.2.1 | 11.0.3 (also UIScene support since 10.0.0) |
| health 13.3.1 | 14.0.0 |
| pdfx 2.9.2 | 2.11.1 |
| permission_handler_apple 9.4.7 | 9.7.0 |
| device_calendar 4.3.3 | none (last release 2024-09); replace with `device_calendar_plus` |
| flutter_tts 4.2.5 | none in 4.2.5; replace or call `AVSpeechSynthesizer` from `fc_native` |
| flutter_inappwebview_ios 1.1.2 | only 1.2.0-beta.3; prefer `webview_flutter` |
| WAMR, C2WNet | removed (3.4) |

When all are gone, delete `Podfile`, `Podfile.lock` and the podspecs. Presence of `Package.swift` was checked in each pub package; I could not run an Xcode build.

### 5.5 Scripts
- `scripts/build-proot.sh`: pin the termux/proot commit and the talloc 2.4.2 SHA-256; add `-Wl,-z,max-page-size=16384`; remove `|| { ... continue }`, which hides failures; write a provenance file. Current binary reports `v1.0.1-dirty`. proot is GPL-2.0: ship the licence and a source link.
- `scripts/build-release.sh`: `sed -i ''` works only on macOS; analysis runs before `pub get` and three times in total; use `--export-method`/ExportOptions for the store rather than ad hoc; add `--obfuscate --split-debug-info`.
- `build-wamr-ios.sh`, `build-c2wnet-ios.sh`, `ios-sandbox/` and `build-ios-sandbox.yml`: delete with the iOS VM. If kept, pin container2wasm and use one Dockerfile (the workflow duplicates it inline).
- `docs/release.md`: Android only, manual, debug-signing allowed. Replace with the tag-driven workflow below.

---

## 6. CI design

Verified versions: `actions/checkout` v7.0.1, `actions/setup-java` v6.3.0, `actions/upload-artifact` v7.0.2, `subosito/flutter-action` v2.24.0, `gradle/actions` v6.5.0 (from `git ls-remote --tags`, 2026-12-26). `macos-26` is arm64 with Xcode 26.6 by default, simulators up to iOS 26.5, CocoaPods 1.17.0 ([image](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)); `ubuntu-latest` is now 26.04. Pin runner labels, and pin third-party actions by commit SHA.

`.github/workflows/ci.yml` (sketch, not executed):
```yaml
name: ci
on: { push: { branches: [main] }, pull_request: {} }
permissions: { contents: read }
concurrency: { group: "ci-${{ github.ref }}", cancel-in-progress: true }
env: { FLUTTER_VERSION: "3.50.4" }
jobs:
  dart:
    runs-on: ubuntu-24.04
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v7
      - uses: subosito/flutter-action@v2
        with: { flutter-version: "${{ env.FLUTTER_VERSION }}", cache: true }
      - run: flutter pub get --enforce-lockfile
      - run: dart format --output=none --set-exit-if-changed lib test
      - run: flutter analyze
      - run: python3 scripts/check_l10n_keys.py
      - run: flutter test --coverage
  android:
    runs-on: ubuntu-24.04
    timeout-minutes: 45
    strategy: { fail-fast: false, matrix: { flavor: [play, full] } }
    steps:
      - uses: actions/checkout@v7
      - uses: actions/setup-java@v6
        with: { distribution: temurin, java-version: "21" }
      - uses: gradle/actions/setup-gradle@v6
      - uses: subosito/flutter-action@v2
        with: { flutter-version: "${{ env.FLUTTER_VERSION }}", cache: true }
      - run: flutter pub get --enforce-lockfile
      - run: flutter build apk --release --flavor ${{ matrix.flavor }}
        env: { ORG_GRADLE_PROJECT_allowDebugSigning: "true" }
      - run: scripts/ci/check-apk.sh build/app/outputs/flutter-apk/app-${{ matrix.flavor }}-release.apk ${{ matrix.flavor }}
      - run: ./gradlew :app:test${{ matrix.flavor == 'play' && 'Play' || 'Full' }}DebugUnitTest
        working-directory: android
  sandbox-conformance:      # exec protocol against the x86_64 proot and the pre-baked rootfs
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      - run: scripts/ci/sandbox-conformance.sh
  ios:
    runs-on: macos-26
    timeout-minutes: 45
    steps:
      - uses: actions/checkout@v7
      - uses: subosito/flutter-action@v2
        with: { flutter-version: "${{ env.FLUTTER_VERSION }}", cache: true }
      - run: flutter pub get --enforce-lockfile
      - run: flutter build ios --simulator --debug --no-codesign
```

`scripts/ci/check-apk.sh` must fail when:
1. `zipalign -c -P 16 4` fails, or an arm64/x86_64 LOAD alignment is below 0x4000 (`llvm-readelf -Wl`).
2. The `play` APK contains `libproot`, `BIND_ACCESSIBILITY_SERVICE`, `QUERY_ALL_PACKAGES`, `ACCESS_BACKGROUND_LOCATION` or `SYSTEM_ALERT_WINDOW` (`aapt2 dump xmltree`).
3. Size grows past an agreed budget.

`sandbox-conformance.sh` cases: those in 2.4, plus stdin >64 KB, two parallel execs, cancel, UTF-8 split at the cap, missing cwd, and the real Hermes snapshot bootstrap script.

Prerequisite: a clean clone must build **without** Firebase files. Today `google-services.json` and `GoogleService-Info.plist` are git-ignored but required.

Release workflow: on tag `v*`, a protected environment with the keystore and App Store Connect API key; build AAB (`play`), split APKs (`full`) and IPA; attach SHA-256 sums, SBOM and `actions/attest-build-provenance`. Nightly: Android emulator integration test (API 36, and a 16 KB image).

---

## 7. Order of work

| # | Work | Priority | Effort | Depends on |
|---|---|---|---|---|
| 1 | Gradle 9.5.0 / AGP 9.3.1 / Kotlin 2.4.20, plugin updates, optional Firebase | P0 | M | - |
| 2 | `ci.yml` | P0 | S | 1 |
| 3 | `packages/fc_native`: channels on every engine | P0 | M | 1 |
| 4 | `SandboxManager` + `NativeProc` + conformance tests | P0 | L | 3 |
| 5 | Pre-baked, hashed, versioned rootfs | P0 | M | 2 |
| 6 | Remove silent audio and the iOS VM; new iOS background model | P0 | L | - |
| 7 | `play`/`full` flavors, FGS types, manifest hardening | P0 | M | 1 |
| 8 | Reminder fix (A1) | P0 | S | - |
| 9 | Privacy manifests, local network, entitlements, AI consent | P0 | S | - |
| 10 | Energy: remove 5 s ticks, wake lock, accessibility event flood | P1 | M | 3 |
| 11 | SwiftPM only, template Xcode project | P1 | M | 6 |
| 12 | Live Activity and overlay redesign | P1 | M | 6 |
| 13 | targetSdk 37 and `ACCESS_LOCAL_NETWORK` | P2 | M | 7 |

## 8. Not verified
- No compile of the Android app on the new toolchain: only configuration succeeded. R8 rules are untested.
- No iOS build. No run on a device: proot under Android's seccomp/SELinux with SIGQUIT, phantom-process limits and 16 KB kernels need device tests before release.
- The exec tests used BusyBox as the guest shell, not bash, and x86_64 only.
- iOS VM figures come from Linux on a loaded shared machine; phones will differ.
- Store outcomes are my reading of the policies, not decisions by Google or Apple.
