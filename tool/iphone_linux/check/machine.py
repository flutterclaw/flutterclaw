"""The machine as Python sees it, through the small program vm.c."""

from __future__ import annotations

import subprocess
import threading
import time

SEPARATOR = "\x1f"
STATES = ["off", "starting", "ready", "failed"]


class Refused(Exception):
    """A call of fcvm.h that did not return FCVM_OK."""

    def __init__(self, result: int):
        super().__init__(f"result {result}")
        self.result = result


class Command:
    def __init__(self, number: int):
        self.number = number
        self.output = bytearray()
        self.code: int | None = None
        self.living = 0  # What fcvm_processes said at its end.
        self.started_at = time.monotonic()
        self.ended_at = 0.0


def _word(value: object) -> str:
    text = str(value).encode("utf-8", "surrogateescape")
    return "".join(chr(b) if 32 <= b < 127 and b != 37 else f"%{b:02X}" for b in text)


class Machine:
    def __init__(self, program: str, environment: dict[str, str] | None = None):
        self._process = subprocess.Popen(
            [program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=environment
        )
        self.pid = self._process.pid
        self.notes: list[str] = []
        self.states: list[tuple[str, str]] = []
        self._commands: dict[int, Command] = {}
        self._results: list[tuple[int, int, str]] = []
        self._changed = threading.Condition()
        self._calls = threading.Lock()
        self._is_over = False
        self._reader = threading.Thread(target=self._read, daemon=True)
        self._reader.start()

    def _command(self, number: int) -> Command:
        return self._commands.setdefault(number, Command(number))

    def _read(self) -> None:
        stream = self._process.stdout
        assert stream is not None
        while line := stream.readline():
            kind, _, rest = line.decode("utf-8", "replace").rstrip("\n").partition(" ")
            data = b""
            if kind == "output":
                number, count = map(int, rest.split())
                data = stream.read(count)
            with self._changed:
                if kind == "output":
                    self._command(number).output += data
                elif kind == "ended":
                    number, code, living = map(int, rest.split())
                    command = self._command(number)
                    command.code = code
                    command.living = living
                    command.ended_at = time.monotonic()
                elif kind == "state":
                    state, _, why = rest.partition(" ")
                    self.states.append((STATES[int(state)], why))
                elif kind == "note":
                    self.notes.append(rest)
                elif kind == "result":
                    result, number, text = rest.split(" ", 2)
                    self._results.append((int(result), int(number), text))
                self._changed.notify_all()
        with self._changed:
            self._is_over = True
            self._changed.notify_all()

    def wait_for(self, condition, seconds: float, what: str):
        """Waits until condition() is true. Fails when the program ends or the time is over."""
        until = time.monotonic() + seconds
        with self._changed:
            while not (value := condition()):
                left = until - time.monotonic()
                if self._is_over:
                    raise AssertionError(f"the program ended while waiting for {what}: {self.notes[-5:]}")
                if left <= 0:
                    raise AssertionError(f"no {what} after {seconds} s: {self.notes[-5:]}")
                self._changed.wait(left)
            return value

    def call(self, *words: object, data: bytes = b"") -> tuple[int, str]:
        with self._calls:
            stdin = self._process.stdin
            assert stdin is not None
            self._results.clear()
            stdin.write(SEPARATOR.join(map(_word, words)).encode() + b"\n" + data)
            stdin.flush()
            result, number, text = self.wait_for(lambda: self._results and self._results[0], 120, "result")
        if result != 0:
            raise Refused(result)
        return number, text

    # --- fcvm.h ---

    def start(self, kernel: str, initrd: str, disk: str, disk_bytes: int = 8 << 30, memory: int = 1024) -> float:
        begun = time.monotonic()
        self.states.clear()
        self.call("start", kernel, initrd, disk, disk_bytes, memory)
        self.wait_for(lambda: self.states and self.states[-1][0] in ("ready", "failed"), 60, "machine")
        assert self.states[-1][0] == "ready", f"{self.states} {self.notes[-10:]}"
        return time.monotonic() - begun

    def stop(self) -> float:
        begun = time.monotonic()
        self.call("stop")
        return time.monotonic() - begun

    def run(
        self,
        command: str | list[str],
        owner: str = "a",
        directory: str = "",
        size: tuple[int, int] = (0, 0),
        mounts: list[tuple[str, str, bool]] | None = None,
        environment: dict[str, str] | None = None,
    ) -> Command:
        """Starts a command. A string is given to sh."""
        words = ["sh", "-c", command] if isinstance(command, str) else command
        places = [word for host, guest, is_read_only in mounts or [] for word in (host, guest, int(is_read_only))]
        extra = [f"{name}={value}" for name, value in (environment or {}).items()]
        number, _ = self.call(
            "run", owner, directory, *size, len(mounts or []), *places, len(words), *words, len(extra), *extra
        )
        with self._changed:
            return self._command(number)

    def write(self, command: Command, data: bytes) -> None:
        self.call("write", command.number, len(data), data=data)

    def close_input(self, command: Command) -> None:
        self.call("close", command.number)

    def signal(self, command: Command, number: int) -> None:
        self.call("signal", command.number, number)

    def resize(self, command: Command, columns: int, rows: int) -> None:
        self.call("resize", command.number, columns, rows)

    def forget(self, owner: str) -> None:
        self.call("forget", owner)

    def processes(self) -> int:
        return self.call("processes")[0]

    def version(self) -> str:
        return self.call("version")[1]

    def install(self, archive: str, version: str, packages: list[str]) -> Command:
        number, _ = self.call("install", archive, version, len(packages), *packages)
        with self._changed:
            return self._command(number)

    def jump(self, seconds: int) -> None:
        """Lets hours pass in which the system had stopped the app."""
        self.call("jump", seconds)

    # --- What the checks need often ---

    def wait(self, command: Command, seconds: float = 60) -> int:
        self.wait_for(lambda: command.code is not None, seconds, f"end of command {command.number}")
        assert command.code is not None
        return command.code

    def wait_for_output(self, command: Command, text: bytes, seconds: float = 60) -> None:
        self.wait_for(lambda: text in command.output, seconds, f"{text!r} in {bytes(command.output[-300:])!r}")

    def sh(self, command: str | list[str], seconds: float = 60, **options) -> tuple[int, str]:
        """Runs a command to its end, without input. The exit code and the output."""
        started = self.run(command, **options)
        try:
            self.close_input(started)
        except Refused:
            pass  # It is over already.
        code = self.wait(started, seconds)
        return code, started.output.decode("utf-8", "replace")

    def close(self) -> None:
        if self._process.poll() is None:
            assert self._process.stdin is not None
            self._process.stdin.close()
            try:
                self._process.wait(20)
            except subprocess.TimeoutExpired:
                self._process.kill()
                self._process.wait()
        self._reader.join(5)

    def __enter__(self) -> "Machine":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()
