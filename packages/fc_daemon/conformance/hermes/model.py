"""model.py [PORT] [LOG]: a language model that does what the message says.

Speaks the OpenAI protocol (GET /v1/models, POST /v1/chat/completions). The
last message of the user holds a keyword; without one the answer repeats it.
Paths are relative to the folder the agent works in, so that the same words do
the same on a Hermes server and on the phone.
"""
import base64, json, re, struct, sys, threading, time, uuid, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18999
LOG = open(sys.argv[2], "a", buffering=1) if len(sys.argv) > 2 else None
MODELS = ["mock-1", "mock-2-reasoning"]
MARKDOWN = "# Title\n\nSome **bold** and `code`.\n\n```python\nprint('hi')\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- item 1\n- item 2\n"
seen, lock = {}, threading.Lock()


def shell(command, **more):
    return ("terminal", {"command": command, **more})


def png(size=64):
    """A red square, small enough for a command line."""
    row = b"\0" + b"\xd0\x20\x20" * size
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(row * size)) + chunk(b"IEND", b"")


def question(text, choices, **more):
    return {"question": text, "choices": choices, **more}


# keyword: what the model does in each round of the turn. A text ends the turn
# unless calls come with it; after the last round it quotes the last result.
def rounds(text):
    call = re.search(r"\[\[json:(\w+)\s+(\{.*\})\]\]", text, re.S)
    if call:
        return [("", [(call[1], json.loads(call[2]))])]
    word = re.search(r"\[\[(\w+)\]\]", text)
    red, sizes = question("Which color do you want?", ["red", "green", "blue"]), question("Which sizes?", ["S", "M", "L"], multi_select=True)
    return {
        "tool": [("Let me check that. ", [shell("echo hello-from-tool && uname -s")])],
        "tools2": [("", [shell("echo parallel-a"), ("read_file", {"path": "readme.txt"})])],
        "danger": [("", [shell("rm -rf victim")])],
        "danger2": [("", [shell("rm -rf victim")]), ("", [shell("rm -rf victim2")])],
        "clarify": [("", [("clarify", {"questions": [red]})])],
        "clarify2": [("", [("clarify", {"questions": [red, sizes]})])],
        "slowtool": [("", [shell("sleep 20; echo done")])],
        "bg": [("", [shell("sleep 3; echo bg-done", background=True, notify_on_complete=True)])],
        "todo": [("", [("todo_list", {"todos": [{"id": "1", "content": "first", "status": "in_progress"}, {"id": "2", "content": "second", "status": "pending"}]})])],
        "picture": [("", [shell(f"echo {base64.b64encode(png()).decode()} | base64 -d > square.png; pwd")]), ("Here it is.\nMEDIA:{cwd}/square.png", [])],
        "file": [("", [shell("echo 'one,two' > table.csv; pwd")]), ("The table.\nMEDIA:{cwd}/table.csv", [])],
        "markdown": [(MARKDOWN, [])],
        "empty": [("", [])],
        "reason": [("The answer is 42.", [])],
        "slow": [(" ".join(f"word{i}" for i in range(1, 201)), [])],
    }.get(word[1].lower() if word else "", [])


def words_of(content):
    return content if isinstance(content, str) else "\n".join(p.get("text", "") for p in content or [])


def answer(body):
    """(status, thoughts, text, calls, seconds between words)"""
    messages = body.get("messages", [])
    last = max((i for i, m in enumerate(messages) if m["role"] == "user"), default=0)
    # What the phone adds is not what the user said.
    text = re.sub(r"^\[Facts for this message.*?\n\]\s*", "", words_of(messages[last].get("content")) if messages else "", flags=re.S)
    # Asked for a title, a summary and the like: such requests have no tools.
    if not body.get("tools") and "title" in (words_of(messages[0].get("content")) + text[:400]).lower():
        return 200, "", "Mock session title", [], 0
    code = re.search(r"\[\[(4\d\d|5\d\d)(once)?\]\]", text)
    if code:
        with lock:
            seen[text] = seen.get(text, 0) + 1
        if not code[2] or seen[text] == 1:
            return int(code[1]), "", "", [], 0
        return 200, "", "Recovered.", [], 0
    since = messages[last + 1:]
    done = sum(m["role"] == "assistant" for m in since)
    results = [words_of(m.get("content")) for m in since if m["role"] == "tool"]
    steps = rounds(text)
    if done < len(steps):
        say, calls = steps[done]
        if "{cwd}" in say:
            say = say.replace("{cwd}", re.search(r"/[\w./-]+", results[-1])[0])
        thoughts = "Let me think. First I weigh the options. Then I pick one." if "[[reason]]" in text else ""
        return 200, thoughts, say, calls, 0.15 if "[[slow]]" in text else 0
    pictures = sum(p.get("type") == "image_url" for p in messages[last].get("content") or [] if isinstance(p, dict)) if messages else 0
    if results:
        return 200, "", "Done. Last tool result: " + results[-1][:300], [], 0
    return 200, "", f"Mock reply to: {text.strip()[:200]}" + (f" ({pictures} pictures)" if pictures else ""), [], 0


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def reply(self, status, value, **headers):
        data = json.dumps(value).encode()
        self.send_response(status)
        for name, text in {"Content-Type": "application/json", "Content-Length": str(len(data)), **headers}.items():
            self.send_header(name, text)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if not self.path.endswith("/models"):
            return self.reply(404, {"error": {"message": "no such path"}})
        self.reply(200, {"object": "list", "data": [{"id": m, "object": "model", "created": 1700000000, "owned_by": "mock", "context_length": 200000} for m in MODELS]})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        status, thoughts, text, calls, pause = answer(body)
        if LOG:
            LOG.write(json.dumps({"at": time.time(), "status": status, "text": text, "calls": calls, "body": body}) + "\n")
        if status != 200:
            return self.reply(status, {"error": {"message": f"The model was told to fail with {status}", "type": "rate_limit_error" if status == 429 else "server_error"}}, **({"Retry-After": "1"} if status == 429 else {}))
        asked = len(json.dumps(body["messages"])) // 4
        said = max(1, len(text + thoughts) // 4 + 20 * len(calls))
        usage = {"prompt_tokens": asked, "completion_tokens": said, "total_tokens": asked + said}
        calls = [{"id": "call_" + uuid.uuid4().hex[:20], "type": "function", "function": {"name": n, "arguments": json.dumps(a)}} for n, a in calls]
        ending = "tool_calls" if calls else "stop"
        about = {"id": "chatcmpl-" + uuid.uuid4().hex[:24], "created": int(time.time()), "model": body.get("model")}
        if not body.get("stream"):
            message = {"role": "assistant", "content": text} | ({"tool_calls": calls} if calls else {}) | ({"reasoning_content": thoughts} if thoughts else {})
            return self.reply(200, about | {"object": "chat.completion", "choices": [{"index": 0, "message": message, "finish_reason": ending}], "usage": usage})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def send(delta=None, finish=None, **more):
            choices = [] if delta is None else [{"index": 0, "delta": delta, "finish_reason": finish}]
            self.wfile.write(f"data: {json.dumps(about | {'object': 'chat.completion.chunk', 'choices': choices} | more)}\n\n".encode())
            self.wfile.flush()

        try:
            send({"role": "assistant", "content": ""})
            for kind, whole in (("reasoning_content", thoughts), ("content", text)):
                for word in re.findall(r"\S+\s*|\s+", whole):
                    send({kind: word})
                    time.sleep(pause or 0.01)
            for i, call in enumerate(calls):
                send({"tool_calls": [{"index": i} | call]})
            send({}, ending)
            send(usage=usage)
            self.wfile.write(b"data: [DONE]\n\n")
        except OSError:
            pass  # Stopped by the agent.


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
