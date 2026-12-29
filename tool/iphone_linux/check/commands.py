"""Checks of what commands do: how they begin and end, their streams, their owners and their directories."""

from __future__ import annotations

import hashlib
import os
import random
import threading
import time

from machine import Machine, Refused

KILL, TERM, HANGUP = 9, 15, 1


def expect(found: object, wanted: object, what: str = "") -> None:
    assert found == wanted, f"{what} {found!r} instead of {wanted!r}"


def gone(machine: Machine, count: int = 0) -> None:
    """Waits until only so many commands have living processes."""
    until = time.monotonic() + 20
    while machine.processes() != count:
        assert time.monotonic() < until, f"{machine.processes()} commands still live"
        # Another command is the clock of the guest: when it has ended, what was sent before is done.
        machine.sh("true")


def exit_codes(world) -> str:
    machine = world.get()
    wanted = {"true": 0, "exit 3": 3, "exit 255": 255, "no-such-program": 127, "/etc": 126, "kill -9 $$": 137,
              "kill -15 $$": 143, "sleep 0.2; exit 7": 7}
    for command, code in wanted.items():
        expect(machine.sh(command)[0], code, command)
    expect(machine.sh(["no-such-program"])[0], 127, "a program that does not exist")
    expect(machine.sh(["/etc"])[0], 126, "a directory as a program")
    expect(machine.sh("true", directory="/no/such/place")[0], 126, "a directory that does not exist")
    begun = time.monotonic()
    for _ in range(50):
        machine.sh(["true"])
    return f"a command takes {(time.monotonic() - begun) * 20:.1f} ms"


def environment(world) -> None:
    machine = world.get()
    output = machine.sh("echo $HOME:$TERM:$LANG:$NAME:$TMPDIR; pwd; id -u",
                        environment={"NAME": "a b=ü", "TMPDIR": "/root"})[1]
    expect(output, "/root:dumb:C.UTF-8:a b=ü:/root\n/root\n0\n")
    expect(machine.sh(["printf", "%s|", "", "two words", "ñ", "'"])[1], "|two words|ñ|'|")


def two_at_once(world) -> None:
    machine = world.get()
    begun = time.monotonic()
    pair = [machine.run(f"for i in 1 2 3 4 5; do echo {name}$i; sleep 0.2; done") for name in "ab"]
    for command, name in zip(pair, "ab"):
        expect(machine.wait(command), 0)
        expect(command.output.decode(), "".join(f"{name}{i}\n" for i in range(1, 6)))
    took = time.monotonic() - begun
    assert took < 1.9 or world.is_slow, f"both together took {took:.2f} s"


def many_at_once(world) -> str:
    machine = world.get()
    started = [machine.run("read line; echo $line") for _ in range(64)]
    try:
        machine.run("true")
        raise AssertionError("a command too many was taken")
    except Refused as refused:
        expect(refused.result, -3)
    for i, command in enumerate(started):
        machine.write(command, f"{i}\n".encode())
    for i, command in enumerate(started):
        expect(machine.wait(command), 0)
        expect(command.output.decode(), f"{i}\n")
    gone(machine)
    return "64 commands"


def takes_input(world) -> str:
    machine = world.get()
    command = machine.run("cat; echo end")
    machine.write(command, b"one\n")
    machine.wait_for_output(command, b"one\n")
    machine.write(command, b"two\n")
    machine.close_input(command)
    expect(machine.wait(command), 0)
    expect(bytes(command.output), b"one\ntwo\nend\n")

    content = random.Random(1).randbytes(12 << 20)
    begun = time.monotonic()
    command = machine.run("sha256sum")
    waits = 0
    for at in range(0, len(content), 100_000):
        while True:
            try:
                machine.write(command, content[at : at + 100_000])
                break
            except Refused as refused:
                expect(refused.result, -3)
                waits += 1
                machine.sh("true")
    machine.close_input(command)
    expect(machine.wait(command), 0)
    expect(command.output.decode().split()[0], hashlib.sha256(content).hexdigest())
    # A command that does not read does not hold up the others.
    lazy = machine.run("sleep 1")
    machine.write(lazy, content[: 1 << 20])
    expect(machine.sh("echo free")[1], "free\n")
    expect(machine.wait(lazy), 0)
    try:
        machine.write(lazy, b"late")
        raise AssertionError("input for a command that has ended was taken")
    except Refused as refused:
        expect(refused.result, -2)
    return f"{12 / (time.monotonic() - begun):.0f} MB/s, waited {waits} times"


def ten_megabytes(world) -> str:
    machine = world.get()
    begun = time.monotonic()
    code, _ = machine.sh("head -c 10000000 /dev/urandom > /tmp/many; sha256sum < /tmp/many; cat /tmp/many", 120)
    expect(code, 0)
    output = bytes(machine._commands[max(machine._commands)].output)
    digest, _, content = output.partition(b"  -\n")
    expect(len(content), 10_000_000)
    expect(hashlib.sha256(content).hexdigest(), digest.decode())
    # The last words of a program that ends at once are not lost either.
    for _ in range(20):
        expect(len(machine.sh("head -c 200000 /tmp/many | base64 -w0; exit 5")[1]), 266668)
    return f"in {time.monotonic() - begun:.1f} s"


def terminal(world) -> None:
    machine = world.get()
    code, output = machine.sh("stty size; tty; [ -t 0 ] && [ -t 1 ] && [ -t 2 ] && echo yes; echo $TERM", size=(97, 31))
    expect((code, output), (0, "31 97\r\n/dev/pts/0\r\nyes\r\nxterm-256color\r\n"))
    command = machine.run(["bash", "-c", "trap 'stty size; exit 4' WINCH; echo ready; while :; do sleep 0.05; done"],
                          size=(80, 24))
    machine.wait_for_output(command, b"ready")
    machine.resize(command, 132, 43)
    expect(machine.wait(command), 4)
    assert b"43 132" in command.output, command.output
    # What one types: interrupt, and the end of the input.
    command = machine.run("echo ready; sleep 100", size=(80, 24))
    machine.wait_for_output(command, b"ready")
    machine.write(command, b"\x03")
    expect(machine.wait(command, 10), 130)
    command = machine.run(["python3", "-q"], size=(80, 24))
    machine.wait_for_output(command, b">>> ")
    machine.write(command, b"6 * 7\n")
    machine.wait_for_output(command, b"42")
    # Python changes the terminal in between, and the end of the input that was typed for the old one is lost then.
    del command.output[: command.output.index(b"42")]
    machine.wait_for_output(command, b">>> ")
    machine.close_input(command)
    expect(machine.wait(command, 20), 0)
    code, output = machine.sh("head -c 1000000 /dev/urandom | base64", size=(80, 24))
    expect(len(output.replace("\r", "").replace("\n", "")), 1333336)


def signals(world) -> None:
    machine = world.get()
    command = machine.run(["bash", "-c", "trap 'echo asked; exit 9' TERM; echo ready; while :; do sleep 0.05; done"])
    machine.wait_for_output(command, b"ready")
    machine.signal(command, TERM)
    expect(machine.wait(command), 9)
    assert command.output.endswith(b"asked\n"), command.output
    # The whole group hears it: children that ignore their parent, and what detached itself.
    command = machine.run("setsid sleep 500 & (trap '' TERM; echo ready; sleep 500 | cat)")
    machine.wait_for_output(command, b"ready")
    machine.signal(command, KILL)
    expect(machine.wait(command), 137)
    gone(machine)
    expect(machine.sh("ps -e -o comm | grep -c '^sleep'")[1], "0\n")
    try:
        machine.signal(command, KILL)
        raise AssertionError("something that is gone was signalled")
    except Refused as refused:
        expect(refused.result, -2)


def caller_gives_up(world) -> str:
    """A timeout of the caller: it kills, and the end comes at once."""
    machine = world.get()
    command = machine.run(["python3", "-c", "while True: pass"])
    time.sleep(0.5)
    expect(command.code, None)
    begun = time.monotonic()
    machine.signal(command, KILL)
    expect(machine.wait(command), 137)
    return f"ended {(time.monotonic() - begun) * 1000:.0f} ms after the signal"


def leaves_a_process(world) -> None:
    machine = world.get()
    begun = time.monotonic()
    command = machine.run("sleep 600 & echo done")
    expect(machine.wait(command), 0)
    assert time.monotonic() - begun < 5, "the end waited for the process that was left"
    expect(bytes(command.output), b"done\n")
    expect(machine.processes(), 1)
    machine.signal(command, KILL)
    gone(machine)


def counts_at_the_end(world) -> None:
    """Whoever hears that a command has ended can ask at once whether something is left of it."""
    machine = world.get()
    gone(machine)
    for words in ["true", "echo a | cat", ["no-such-program"], ["bash", "-c", "kill -9 $$"]]:
        for _ in range(20):
            command = machine.run(words)
            machine.wait(command)
            expect(command.living, 0, f"{words}")
    left = machine.run("sleep 600 & echo done")
    machine.wait(left)
    expect(left.living, 1, "with one that was left")
    machine.signal(left, KILL)
    gone(machine)


def background_work(world) -> None:
    machine = world.get()
    server = machine.run("cd /tmp && echo hello > page && nohup python3 -m http.server 8123 > log 2>&1 & echo started")
    expect(machine.wait(server), 0)
    code, output = machine.sh("curl -s --retry 40 --retry-connrefused --retry-delay 1 http://127.0.0.1:8123/page")
    expect((code, output), (0, "hello\n"))
    # What it goes on saying is for nobody, and does not break it.
    noisy = machine.run("(for i in $(seq 30); do echo $i; sleep 0.02; done; echo $? > /tmp/result) & echo out")
    expect(machine.wait(noisy), 0)
    gone(machine, 1)
    expect(machine.sh("cat /tmp/result")[1], "0\n")
    assert b"30" not in noisy.output, noisy.output
    machine.signal(server, HANGUP)
    machine.signal(server, TERM)
    gone(machine)


def directories(world) -> str:
    machine = world.get()
    shared = world.folder("shared")
    os.makedirs(shared + "/only/deep", exist_ok=True)
    with open(shared + "/only/read", "w") as file:
        file.write("of the phone\n")
    os.makedirs(shared + "/write", exist_ok=True)
    mounts = [(shared + "/write", "/workspace", False), (shared + "/only", "/data/only", True)]

    def sh(command: str) -> tuple[int, str]:
        return machine.sh(command, mounts=mounts, directory="/workspace")

    expect(sh("cat /data/only/read && echo of the guest > new && mkdir -p a/b && mv new a/b && cat a/b/new"),
           (0, "of the phone\nof the guest\n"))
    with open(shared + "/write/a/b/new") as file:
        expect(file.read(), "of the guest\n")
    for attempt in ["echo x > read", "rm read", "mkdir new", "mv read other", "chmod 777 read", "ln read hard",
                    "ln -s read soft", "truncate -s 0 read", "touch read", "rmdir deep", "mv read /workspace/"]:
        code, output = sh(f"cd /data/only && {attempt}")
        assert code != 0 and "Read-only" in output, f"{attempt}: {code} {output}"
    expect(sorted(os.listdir(shared + "/only")), ["deep", "read"])
    # What one command sees, another one without that directory does not.
    expect(machine.sh("ls /workspace /data/only")[1], "/data/only:\n\n/workspace:\n")
    expect(sh("printf %s x > s; cp -a /usr/bin/python3* . ; cmp python3 /usr/bin/python3 && rm -r a python3*")[0], 0)
    begun = time.monotonic()
    expect(sh("head -c 50000000 /dev/zero > big && wc -c < big && rm big")[1], "50000000\n")
    return f"{100 / (time.monotonic() - begun):.0f} MB/s written and read"


def many_files(world) -> str:
    """A program cannot take all the descriptors, which the app needs for itself."""
    machine = world.get()
    folder = world.folder("many")
    program = """
import errno, os
files = []
try:
    while len(files) < 6000: files.append(open(f"many{len(files)}", "w"))
except OSError as error:
    print(errno.errorcode[error.errno], len(files), flush=True)
    input()
for file in files:
    file.close()
    os.remove(file.name)
"""
    command = machine.run(["bash", "-c", 'ulimit -n 8000; exec python3 -c "$0"', program], directory="/workspace",
                          mounts=[(folder, "/workspace", False)])
    machine.wait_for_output(command, b"\n")
    error, opened = command.output.decode().split()
    # None is left behind that was made but could not be opened.
    assert error == "ENFILE" and 100 < int(opened) < 4000 and len(os.listdir(folder)) == int(opened), command.output
    machine.write(command, b"\n")
    expect(machine.wait(command, 60), 0, str(command.output))
    expect(os.listdir(folder), [])
    return f"{opened} open at once"


def no_way_out(world) -> None:
    """Links and two dots do not lead out of a directory, and nothing leads to the disk or the kernel."""
    machine = world.get()
    shared = world.folder("escape")
    inside = shared + "/inside"
    os.makedirs(inside + "/folder", exist_ok=True)
    with open(shared + "/secret", "w") as file:
        file.write("SECRET\n")
    for name, target in {"relative": "../secret", "absolute": shared + "/secret", "up": "..", "root": "/"}.items():
        if not os.path.islink(f"{inside}/{name}"):
            os.symlink(target, f"{inside}/{name}")
    mounts = [(inside, "/w", False)]
    attempts = """cat relative; cat absolute; cat up/secret; cat ../secret; cat folder/../../secret; ls up; ls /w/..
        ln -s ../secret mine; cat mine; ln -s .. top; cat top/secret; cat top/inside/../secret; ls root/
        cat /proc/self/cwd/../secret; cat /proc/1/root/host/*/secret; ls /host /disk; cat /proc/1/cwd/secret
        ln relative hard; cat hard; echo x > mine; echo x > ../secret; mv folder up/; find -L . -maxdepth 3 -name secret"""
    output = machine.sh(attempts, mounts=mounts, directory="/w")[1]
    assert "SECRET" not in output, output
    with open(shared + "/secret") as file:
        expect(file.read(), "SECRET\n")
    # The guest swaps a directory for a link while it is read, again and again.
    race = """(for i in $(seq 300); do mkdir d; echo inside > d/secret; mv d e; ln -s .. d; rm -r e; rm d; done) &
        for i in $(seq 1500); do cat d/secret 2>/dev/null; done; wait"""
    output = machine.sh(race, 120, mounts=mounts, directory="/w")[1]
    assert "SECRET" not in output, "the race led out"
    for attempt in ["mount -t tmpfs x /mnt", "mount -t 9p -o trans=virtio files /mnt", "umount /proc/sys",
                    "mknod /tmp/disk b 254 0", "mknod /tmp/memory c 1 1", "echo 1 > /proc/sys/kernel/panic",
                    "echo c > /proc/sysrq-trigger", "date -s 2001-01-01", "unshare -m true", "unshare -Ur true",
                    "chroot /proc/1/root ls /disk", "hostname evil", "ip link set eth0 down", "poweroff -f",
                    "ls /sys/fs/cgroup/cgroup.procs", "cat /dev/vda", "cat /dev/vport0p0", "dmesg -c"]:
        code, output = machine.sh(attempt)
        assert code != 0, f"{attempt}: {output}"


def owners(world) -> None:
    machine = world.get()
    first = machine.run("for i in ~ /tmp /dev/shm; do echo mine > $i/own; done; echo ready; sleep 300")
    machine.wait_for_output(first, b"ready")
    output = machine.sh("ls -A ~ /tmp /dev/shm; ps -e -o args; ls /disk; cat /proc/*/environ | tr '\\0' '\\n'",
                        owner="b", environment={"WHO": "b"})[1]
    assert "own\n" not in output and "sleep 300" not in output and "WHO=b" in output, output
    machine.sh("kill -9 -1", owner="b")
    expect(first.code, None)
    expect(machine.sh("cat ~/own /tmp/own /dev/shm/own")[1], "mine\n" * 3)
    machine.signal(first, KILL)
    machine.wait(first)


def forgets(world) -> None:
    machine = world.get()
    left = machine.run("echo x > ~/x; sleep 600 & echo ready; sleep 600", owner="short-lived")
    machine.wait_for_output(left, b"ready")
    machine.forget("short-lived")
    expect(machine.wait(left), 137)
    expect(machine.sh("ls -A ~ /tmp", owner="short-lived")[1], "/root:\n\n/tmp:\n")
    machine.forget("short-lived")
    gone(machine)
    try:
        machine.forget("../a")
        raise AssertionError("a name that is a path was taken")
    except Refused as refused:
        expect(refused.result, -4)


def from_many_threads(world) -> None:
    """Every function may be called from any thread."""
    machine = world.get()
    failures: list[str] = []

    def work(number: int) -> None:
        for round_ in range(6):
            text = f"{number}-{round_}"
            code, output = machine.sh(f"echo {text}; cat > /dev/null; exit {round_}", owner=f"t{number % 3}")
            if (code, output) != (round_, text + "\n"):
                failures.append(f"{text}: {code} {output!r}")

    threads = [threading.Thread(target=work, args=(i,)) for i in range(8)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    expect(failures, [])


CHECKS = [exit_codes, environment, two_at_once, many_at_once, takes_input, ten_megabytes, terminal, signals,
          caller_gives_up, leaves_a_process, counts_at_the_end, background_work, directories, many_files,
          no_way_out, owners, forgets, from_many_threads]
