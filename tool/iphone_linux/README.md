# Linux on the iPhone

An iPhone runs no programs but those that came with an app. So the Linux in which agents run commands there is a machine
of its own: an interpreter of RISC-V 64 in C, compiled into the app, that makes no code while it runs. This directory holds
what goes into that machine and what proves that it works, on any Linux computer and without a phone.

| Path | Content |
|---|---|
| `build.sh`, `kernel.config`, `pack.py` | Make the kernel and the initrd from their sources |
| `init/` | The first program in the machine. It prepares the disk, keeps the owners apart and runs the commands |
| `check/` | Starts the engine as it goes into the app and checks it |
| `attack/` | Talks to the server for files in the way a hostile kernel would |
| `../../packages/fc_native/ios/fc_native/Sources/FcVm` | The engine. `include/fcvm.h` is all that the app sees of it |
| `../../packages/fc_native/ios/fc_native/Sources/fc_native/Machine` | What `build.sh` made: `kernel` and `initrd`, 2.3 MB together |

## How it works

**The processor** (`cpu/`) is one RISC-V 64 with the extensions that programs of Alpine are compiled for. Instructions are
taken apart once for each page and then run as a chain of calls. Floating point uses the processor of the phone where it gives
the same bits, and TinyEMU's software elsewhere.

**Idle means asleep.** The kernel has no tick. When the guest waits, the thread of the machine sleeps until the next timer of
the guest or until something arrives, and it is the only thread that stays. The memory of the guest is mapped and not touched
before the guest uses it. What programs free goes back to the phone.

**Commands** go over a console to `init`, in messages described in `machine/protocol.h`. Each owner has its own processes, home
directory, `/tmp` and `/dev/shm`; all share the installed system. A command gets a cgroup, so that "is anything of it left?" and "end
all of it" have an answer that no program can escape. Commands are root without the rights to mount, to load code into the
kernel, to reach devices or to see what belongs to other owners.

**Directories of the phone** are lent for the time of a command, over 9P. The server of the engine names every file by the
command and a path, walks each path one name at a time from the directory that was lent, and follows no link. It believes
nothing that the guest says, and knows no other directory.

**The network** has no interface of the phone behind it. The engine ends each connection of the guest and makes one of its own with the
sockets of the app, so a VPN and the rules of iOS apply. Names are resolved by the phone. Nothing can connect to the guest. Addresses of the
phone itself are refused, whichever way they are written, since the gateway of the app listens there. There is no IPv6 inside the
machine; a server that has nothing else is reached through an address made up for it.

**What was written** is saved as soon as a command has ended and no other follows at once, and within a few seconds while one goes on,
because iOS ends an app without a word. The file system has a journal, so it is whole after an end at any moment.

**The clock** is set with each command, so it is right also after iOS had stopped the app for hours.

## Building

Needed: clang, lld and LLVM's objcopy, make, flex, bison, bc, Python 3, curl, xz and `mke2fs`.

```bash
tool/iphone_linux/build.sh            # downloads and objects go to build/iphone_linux
```

It downloads the sources by version and SHA-256, and writes `kernel` and `initrd`. The same compiler gives the same bytes; the
files in the repository come from clang 18.1.3. Commit them together with what changed them.

A new version of the kernel: change `LINUX` and its hash at the top of `build.sh`, build, run the check, and change the version in
`assets/licenses/iphone-linux.txt`. An option of `kernel.config` that the kernel no longer knows ends the build.

A new version of Alpine is chosen in the app. Use the same one in `check/check.py`.

## Checking

Needed: clang, lld, zlib and Python 3, and for `--sanitize` the libraries of clang (`libclang-rt-18-dev` on Ubuntu).

```bash
tool/iphone_linux/check/check.py                       # everything, about five minutes
tool/iphone_linux/check/check.py --only exit terminal  # what has this in its name
tool/iphone_linux/check/check.py --sanitize            # compiled to find errors with memory
```

It installs Alpine with the packages of the app into a new disk, over the network, and then goes through the promises of
`fcvm.h`: exit codes, input and output without loss, terminals, signals, processes that a command leaves behind, directories and the
ways out of them, owners, the network, the clock after five hours of standstill, a cut-off installation, the processor while idle and
the memory. Each check says how long it took. `--work` keeps the disk for the next run, `--machine` takes a kernel and an initrd
from another place.

## What it costs

Measured on one core of a server with an Intel Xeon that others used as well, with 1 GB for the guest. No phone has run this yet.

| What | Time |
|---|---|
| Start until the first command has ended | 0.2 s |
| A command that does nothing | 17 ms |
| Installing Alpine with its 55 packages, 31 MB over the network | 20 s |
| `apk add nodejs tree` | 15 s |
| `python3 -c pass` | 0.4 s |
| A loop of a million rounds in Python | 2.6 s |
| A loop of ten million rounds in Node | 1.3 s |
| Cloning `expressjs/express`, 2 MB | 2.3 s |
| Cloning `git/git-scm.com`, 170 MB with 42,000 files, with only 256 MB for the guest | 5 min |
| `npm install express`, 65 packages | 1 to 1.5 min |
| `npx -y @modelcontextprotocol/server-filesystem`, until the service answers | 70 s, the next time 27 s |
| Reading and writing in a directory of the phone | 90 MB/s |
| Downloading with TLS | 2 to 3 MB/s |

Programs that calculate run some thirty to sixty times slower than on the computer itself. Idle, with a server in the background, it takes
0.2 % of a core. The process of the check holds 41 MB after a start and 45 MB a minute after a program had used 600 MB.

A profile shows the time in the instructions themselves. Room for more decoded pages (`CODE_PAGES`) made nothing faster.

## The check of the processor

`check/guest/instructions.c` runs about a million instructions with random operands. The sums in
`instructions.expected` are what QEMU 11.1.4 made of the same program:

```bash
qemu-riscv64 -cpu rv64i,m=true,a=true,f=true,d=true,c=true,zicsr=true,zifencei=true,zba=true,zbb=true,zbs=true \
  instructions 208 > instructions.expected
```

When a block differs, `instructions x <block>` prints every instruction of it in both, with all registers.

## Where the parts come from

| Part | Source | License |
|---|---|---|
| `kernel` | [Linux 6.18.71](https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.71.tar.xz), unchanged, with `kernel.config` | GPL-2.0 with the syscall note |
| `/init` in `initrd` | `init/` | As FlutterClaw |
| musl, inside `/init` | Comes with [Zig 0.17.1](https://pypi.org/project/ziglang/0.17.1/), whose compiler builds `/init` | MIT |
| The empty file system in `initrd` | Made by `mke2fs` | No code of it is in there |
| The engine | Begun from [TinyEMU 2019-12-21](https://bellard.org/tinyemu/) by Fabrice Bellard | MIT, see `tinyemu/LICENSE` |
| Alpine Linux | Downloaded by the app from Alpine, not part of it | Those of its packages |

Linux is a program of its own next to the app: the app gives it to the machine as a file, as a computer starts Linux from its disk. Who gets
the app has to get the source of this kernel as well. Its address is above, in the licenses of the app and in `docs/release.md`.
