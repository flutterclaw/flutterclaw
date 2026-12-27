"""screen.py COMMAND...: runs a program in a terminal of 120 x 40 that nobody sees.

Reads lines of JSON: {"type": text}, {"key": name}, {"wait": regex, "ms": n},
{"screen": true}. Answers each with one line. Needs pyte.
"""
import fcntl, json, os, pty, re, select, signal, struct, sys, termios, time
import pyte

KEYS = {"enter": "\r", "esc": "\x1b", "up": "\x1b[A", "down": "\x1b[B", "tab": "\t", "space": " ", "ctrl-c": "\x03", "ctrl-d": "\x04"}
pid, terminal = pty.fork()
if pid == 0:
    os.environ.update(TERM="xterm-256color", COLUMNS="120", LINES="40", COLORTERM="truecolor")
    os.execvp(sys.argv[1], sys.argv[1:])
fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
screen = pyte.HistoryScreen(120, 40, history=5000)
stream, alive, pending = pyte.ByteStream(screen), True, b""


def text(everything=False):
    past = ["".join(line[x].data for x in range(120)) for line in screen.history.top] if everything else []
    return "\n".join(line.rstrip() for line in [*past, *screen.display])


def read(seconds):
    global alive
    ready, _, _ = select.select([terminal, sys.stdin] if alive else [sys.stdin], [], [], seconds)
    if terminal in ready:
        try:
            data = os.read(terminal, 65536)
        except OSError:
            data = b""
        if not data:
            alive = False
        else:
            stream.feed(data)
            # What a terminal answers when it is asked who and where it is.
            if b"\x1b[c" in data:
                os.write(terminal, b"\x1b[?62;22c")
            if b"\x1b[6n" in data:
                os.write(terminal, b"\x1b[1;1R")
    return sys.stdin in ready


def answer(order):
    if "type" in order or "key" in order:
        os.write(terminal, (order.get("type") or KEYS[order["key"]]).encode())
        return {}
    if "wait" in order:
        end = time.time() + order.get("ms", 20000) / 1000
        while not re.search(order["wait"], text()):
            if time.time() > end or not alive:
                return {"missing": order["wait"], "screen": text()}
            ready, _, _ = select.select([terminal], [], [], 0.05)
            if ready:
                read(0)
        return {"screen": text()}
    return {"screen": text(True), "alive": alive}


while True:
    if not read(0.2):
        continue
    chunk = os.read(0, 65536)
    if not chunk:
        break
    pending += chunk
    while b"\n" in pending:
        line, pending = pending.split(b"\n", 1)
        print(json.dumps(answer(json.loads(line))), flush=True)
