"""Checks of the machine itself: installing, starting and stopping, the network, the clock, and what it costs."""

from __future__ import annotations

import hashlib
import os
import random
import re
import socket
import subprocess
import threading
import time

from commands import KILL, expect, gone
from machine import Machine, Refused

VERSION = "3.25.1-r1"


def installs(world) -> str:
    """On an empty disk, with the packages of the app. An installation that is cut off leaves no usable system."""
    if os.path.exists(world.disk):
        os.remove(world.disk)
    machine = world.get()
    expect(machine.version(), "")
    try:
        machine.run("true")
        raise AssertionError("a command ran without a system")
    except Refused as refused:
        expect(refused.result, -1)
    begun = time.monotonic()
    command = machine.install(world.archive, VERSION, world.packages)
    expect(machine.wait(command, 900), 0, command.output.decode()[-600:])
    took = time.monotonic() - begun
    expect(machine.version(), VERSION)
    fetched = re.search(r"OK: (.*)", command.output.decode())
    blocks = os.stat(world.disk).st_blocks * 512 / 1e6
    return f"{took:.1f} s, {fetched.group(1) if fetched else ''}, {blocks:.0f} MB on the phone"


def cut_off(world) -> str:
    """Whether the program ends at once, or the machine is stopped in good order."""
    disk = os.path.join(world.work, "cut.img")
    for is_killed in (True, False):
        for words in (b"Unpacking", b"/55) Installing git"):
            if os.path.exists(disk):
                os.remove(disk)
            with Machine(world.program) as machine:
                machine.start(world.kernel, world.initrd, disk)
                command = machine.install(world.archive, VERSION, world.packages)
                machine.wait_for(lambda: words.split(b")")[-1] in command.output, 600, "half an installation")
                if is_killed:
                    os.kill(machine.pid, KILL)
                else:
                    machine.stop()
                    expect(command.code, 137)
            with Machine(world.program) as machine:
                machine.start(world.kernel, world.initrd, disk)
                expect(machine.version(), "")
    # The next try starts from the beginning and works.
    with Machine(world.program) as machine:
        machine.start(world.kernel, world.initrd, disk)
        expect(machine.wait(machine.install(world.archive, VERSION, []), 300), 0)
        expect(machine.sh("cat /etc/alpine-release")[1], "3.25.1\n")
        # A package that does not exist, and a file that is no archive.
        broken = machine.install(world.archive, VERSION, ["no-such-package"])
        assert machine.wait(broken, 300) != 0
        expect(machine.version(), "")
        assert machine.wait(machine.install(world.program, VERSION, []), 300) != 0
        expect(machine.version(), "")
    os.remove(disk)
    return "4 times"


def cold_start(world) -> str:
    world.get()
    world.drop()
    times, first = [], []
    for _ in range(5):
        with Machine(world.program) as machine:
            begun = time.monotonic()
            times.append(machine.start(world.kernel, world.initrd, world.disk))
            expect(machine.sh("echo x")[1], "x\n")
            first.append(time.monotonic() - begun)
    return f"ready after {sorted(times)[2] * 1000:.0f} ms, the first command done after {sorted(first)[2] * 1000:.0f} ms"


def stops_and_starts(world) -> str:
    machine = world.get()
    machine.sh("echo kept > ~/kept; echo temporary > /tmp/lost; seq 200000 > ~/numbers")
    running = machine.run("echo ready; sleep 600")
    machine.wait_for_output(running, b"ready")
    took = machine.stop()
    expect(running.code, 137)
    expect(machine.states[-1], ("off", ""))
    # The system needs a moment to take away a thread that has ended.
    until = time.monotonic() + 2
    while "fcvm" in (threads := _threads(machine)):
        assert time.monotonic() < until, threads
    descriptors = [os.readlink(f"/proc/{machine.pid}/fd/{name}") for name in os.listdir(f"/proc/{machine.pid}/fd")]
    assert not any(world.work in name for name in descriptors), descriptors
    machine.start(world.kernel, world.initrd, world.disk)
    expect(machine.sh("cat ~/kept; ls /tmp; seq 200000 | cmp - ~/numbers && echo same")[1], "kept\nsame\n")
    # Without a goodbye, as iOS ends an app. What a command wrote is there a second later, and what one writes that goes on
    # some seconds later.
    machine.run("while :; do date +%s >> ~/going; sleep 0.2; done")
    time.sleep(6)
    machine.sh("echo written > ~/written")
    time.sleep(1)
    now = time.time()
    os.kill(machine.pid, KILL)
    world.drop()
    written, last = world.get().sh("cat ~/written; tail -n 1 ~/going; rm ~/written ~/going ~/numbers")[1].split()
    expect(written, "written")
    assert now - int(last) < 5, f"{now - int(last):.0f} seconds are lost"
    return f"stopped in {took * 1000:.0f} ms"


def _threads(machine: Machine) -> str:
    names = []
    for thread in os.listdir(f"/proc/{machine.pid}/task"):
        try:
            with open(f"/proc/{machine.pid}/task/{thread}/comm") as file:
                names.append(file.read().strip())
        except (FileNotFoundError, ProcessLookupError):
            pass
    return " ".join(names)


def packages(world) -> str:
    machine = world.get()
    begun = time.monotonic()
    code, output = machine.sh("apk add --no-cache nodejs tree && tree --version", 600)
    expect(code, 0, output[-500:])
    return f"node and tree in {time.monotonic() - begun:.1f} s"


def programs(world) -> str:
    machine = world.get()
    times = []

    def check(name: str, command: str, wanted: str) -> None:
        begun = time.monotonic()
        code, output = machine.sh(command, 300)
        expect((code, output), (0, wanted), name)
        times.append(f"{name} {time.monotonic() - begun:.2f}")

    check("python", "python3 -c 'import json, ssl, sqlite3; print(json.dumps(sum(range(1000))))'", "499500\n")
    check("python-loop", "python3 -c 'print(sum(i * i % 7 for i in range(1000000)))'", "1999998\n")
    check("git", "rm -rf r; git init -q r && cd r && seq 100 > a && git add . && git -c user.name=a -c user.email=a "
          "commit -qm first && git log --format=%s", "first\n")
    check("clone", "rm -rf c && git clone -q --depth 1 https://github.com/bellard/mquickjs c 2>/dev/null || "
          "git clone -q --depth 1 https://github.com/octocat/Hello-World c && ls -d c", "c\n")
    check("node", "node -e 'console.log([3, 1, 2].sort().join())'", "1,2,3\n")
    check("node-loop", "node -e 'let s = 0; for (let i = 0; i < 1e7; i++) s += i % 7; console.log(s)'", "29999994\n")
    check("sort", "seq 200000 | shuf | sort -n | sha256sum | cut -c 1-8",
          hashlib.sha256("".join(f"{i}\n" for i in range(1, 200001)).encode()).hexdigest()[:8] + "\n")
    return ", ".join(times)


# --- The network ---


class Echo:
    """A server on this computer, which the guest knows as here.test."""

    def __init__(self, kind: int):
        self.socket = socket.socket(socket.AF_INET, kind)
        self.socket.bind(("127.0.0.1", 0))
        self.port = self.socket.getsockname()[1]
        self.is_datagram = kind == socket.SOCK_DGRAM
        if not self.is_datagram:
            self.socket.listen(16)
        threading.Thread(target=self._serve, daemon=True).start()

    def _serve(self) -> None:
        while True:
            try:
                if self.is_datagram:
                    data, peer = self.socket.recvfrom(65536)
                    self.socket.sendto(data, peer)
                else:
                    connection, _ = self.socket.accept()
                    threading.Thread(target=self._echo, args=(connection,), daemon=True).start()
            except OSError:
                return

    @staticmethod
    def _echo(connection: socket.socket) -> None:
        # Takes everything, and only answers when the other side is done.
        with connection:
            taken = bytearray()
            while part := connection.recv(1 << 20):
                taken += part
            connection.sendall(hashlib.sha256(taken).hexdigest().encode() + b"\n" + taken)


def network(world) -> str:
    machine = world.get()
    stream, messages = Echo(socket.SOCK_STREAM), Echo(socket.SOCK_DGRAM)
    program = f"""
import hashlib, os, socket, sys
data = os.urandom(20_000_000)
s = socket.create_connection(("here.test", {stream.port}))
s.sendall(data); s.shutdown(socket.SHUT_WR)
back = b"".join(iter(lambda: s.recv(1 << 20), b""))
assert back == hashlib.sha256(data).hexdigest().encode() + b"\\n" + data, len(back)
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.settimeout(5); u.connect(("here.test", {messages.port}))
for size in (1, 1400, 60000):
    u.send(data[:size]); assert u.recv(65536) == data[:size], size
def error(kind, *address):
    s = socket.socket(socket.AF_INET, kind); s.settimeout(5)
    try:
        s.connect(address); s.send(b"x"); s.recv(1); return "nothing"
    except OSError as e: return type(e).__name__ + str(e.errno)
print(error(socket.SOCK_STREAM, "here.test", 1), error(socket.SOCK_DGRAM, "here.test", 1))
own = "{own_address()}"
for address in ["10.0.2.2", "10.0.2.3", own]: print(error(socket.SOCK_STREAM, address, {stream.port}))
print(error(socket.SOCK_DGRAM, own, {messages.port}))
print(os.system("getent hosts no-such-host.invalid"))
"""
    begun = time.monotonic()
    code, output = machine.sh(["python3", "-c", program], 120)
    took = time.monotonic() - begun
    # Refused by a server that is not there; "no route" to the phone itself.
    expect((code, output), (0, "ConnectionRefusedError111 ConnectionRefusedError111\n" + "OSError113\n" * 4 + "512\n"))
    # Nobody reads for a while, and nothing gets lost.
    slow = f"import socket; s = socket.create_connection(('here.test', {stream.port})); s.sendall(b'x' * 5_000_000); " \
           f"s.shutdown(1); import time; time.sleep(1); n = 0\nwhile d := s.recv(100000): n += len(d); time.sleep(0.005)\n" \
           f"print(n)"
    expect(machine.sh(["python3", "-c", slow], 120)[1], "5000065\n")
    expect(machine.sh("ping -c 1 -W 2 10.0.2.2 > /dev/null; echo $?")[1], "0\n")
    begun = time.monotonic()
    expect(machine.sh("curl -sS -o /dev/null -w '%{http_code}' https://dl-cdn.alpinelinux.org/alpine/")[1], "200")
    return f"20 MB there and back in {took:.1f} s, a page with TLS in {time.monotonic() - begun:.2f} s"


def own_address() -> str:
    """An address of this computer that is not 127.0.0.1. No packet is sent for it."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.connect(("192.0.2.1", 9))
        return probe.getsockname()[0]


# --- The clock, and what it costs ---


def clock(world) -> str:
    machine = world.get()

    def difference() -> float:
        before = time.time()
        found = float(machine.sh("date +%s.%N")[1])
        return found - (before + time.time()) / 2

    first = difference()
    assert abs(first) < 0.5 or world.is_slow, first
    begun = time.monotonic()
    machine.sh("sleep 2")
    assert 2 <= time.monotonic() - begun < 2.5 or world.is_slow, "two seconds of the guest are not two seconds"
    # The system stops the app for five hours. A program that waited for one of them goes on.
    waiting = machine.run(["python3", "-uc", "import time; print('ready'); time.sleep(3600); print('awake')"])
    machine.wait_for_output(waiting, b"ready")
    time.sleep(0.5)
    machine.jump(5 * 3600)
    after = difference() - 5 * 3600
    assert abs(after) < 0.5 or world.is_slow, after
    expect(machine.wait(waiting, 10), 0)
    code, output = machine.sh("sleep 0.1; echo fine")
    expect((code, output), (0, "fine\n"))
    assert not any("stall" in note or "lockup" in note for note in machine.notes), machine.notes[-3:]
    world.drop()
    return f"{first * 1000:.0f} ms off, {after * 1000:.0f} ms after five hours"


def _used(machine: Machine) -> float:
    with open(f"/proc/{machine.pid}/stat") as file:
        fields = file.read().rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def _resident(machine: Machine) -> float:
    with open(f"/proc/{machine.pid}/status") as file:
        return int(re.search(r"VmRSS:\s+(\d+)", file.read()).group(1)) / 1024


def instructions(world) -> str:
    """Every kind of instruction with random operands, against what QEMU made of them."""
    folder = world.folder("guest")
    source = os.path.join(os.path.dirname(os.path.abspath(__file__)), "guest", "instructions")
    subprocess.run(
        ["clang", "--target=riscv64-linux-gnu", "-march=rv64gc", "-mabi=lp64d", "-O2", "-static", "-nostdlib"]
        + ["-ffreestanding", "-fuse-ld=lld", "-o", os.path.join(folder, "instructions"), source + ".c"],
        check=True,
    )
    with open(source + ".expected", encoding="ascii") as file:
        expected = file.read().split()
    code, output = world.get().sh(["/guest/instructions", str(len(expected))], 600, mounts=[(folder, "/guest", True)])
    found = output.split()
    different = [i for i, sum_ in enumerate(expected) if i >= len(found) or found[i] != sum_]
    assert code == 0 and not different, f"exit code {code}, other sums in the blocks {different[:20]}"
    return f"{len(expected) * 5000} instructions"


def idle(world) -> str:
    """With a program that waits in the background, as a server does."""
    world.drop()
    machine = world.get()
    command = machine.run("python3 -m http.server 8124 > /dev/null 2>&1 & sleep 3")
    machine.wait(command)
    seconds = 20
    before = _used(machine)
    time.sleep(seconds)
    share = (_used(machine) - before) / seconds * 100
    machine.signal(command, KILL)
    gone(machine)
    assert share < 1 or world.is_slow, f"{share:.2f} % of a core"
    return f"{share:.2f} % of a core"


def memory(world) -> str:
    world.drop()
    machine = world.get()
    machine.sh("true")
    start = _resident(machine)
    machine.sh("python3 -c 'x = bytearray(600_000_000); print(len(x))'")
    machine.sh("cat /usr/bin/* > /dev/null")
    until = time.monotonic() + 100
    # What programs gave back comes back to the phone by itself, what was remembered of files after a minute.
    while (end := _resident(machine)) > start + 60 and time.monotonic() < until:
        time.sleep(1)
    assert end < start + 60 or world.is_slow, f"{start:.0f} MB at the start, {end:.0f} MB in the end"
    return f"{start:.0f} MB after the start, {end:.0f} MB after a program had used 600 MB"


def too_much_memory(world) -> None:
    machine = world.get()
    code, _ = machine.sh("python3 -c 'x = bytearray(3_000_000_000); print(len(x))'", 120)
    assert code in (1, 137), code
    code, _ = machine.sh("python3 -c '\nx = []\nwhile True: x.append(bytearray(10_000_000))'", 120)
    assert code in (1, 137), code
    expect(machine.sh("echo alive")[1], "alive\n")


BEFORE = [installs, cold_start]
AFTER = [instructions, packages, programs, network, stops_and_starts, too_much_memory, memory, idle, clock, cut_off]
