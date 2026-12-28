"""compare.py REAL.jsonl OURS.jsonl [--extra]: how the phone differs from Hermes.

Both files are logs of proxy.py. Compares the shapes and never the values: the
results and error codes of every method, the payloads of every event,
and what comes after what in a chat.
"""
import collections, json, sys

# Their keys are names of things, not fields.
MAPS = {"commands", "sub", "retired", "tools", "skills", "usage", "args", "canon", "colors", "light_colors", "models", "capabilities", "ui_meta", "ui_meta_revisions"}
# These come when they come.
LOOSE = {"sessions.changed", "platforms.changed", "projects.changed", "cron.changed", "thinking.delta", "gateway.ready", "session.info", "session.usage", "session.title"}


def kind(v):
    return "null" if v is None else "bool" if isinstance(v, bool) else "number" if isinstance(v, (int, float)) else "text" if isinstance(v, str) else "list" if isinstance(v, list) else "object"


def shape(v, path="", out=None):
    out = {} if out is None else out
    out.setdefault(path, set()).add(kind(v))
    if isinstance(v, dict) and path.rsplit(".", 1)[-1] not in MAPS:
        for key, value in v.items():
            shape(value, f"{path}.{key}" if path else key, out)
    elif isinstance(v, list):
        for value in v[:200]:
            shape(value, path + "[]", out)
    return out


class Log:
    def __init__(self, path):
        self.shapes, self.count, self.errors, self.pairs, self.asked = collections.defaultdict(dict), collections.Counter(), collections.defaultdict(set), collections.Counter(), {}
        last = {}
        for line in open(path):
            entry = json.loads(line)
            frame = entry.get("frame")
            if not isinstance(frame, dict):
                continue
            who = entry.get("conn")
            if entry["dir"] == "c2s":
                if "method" in frame:
                    self.asked[who, frame.get("id")] = frame["method"]
            elif frame.get("method") == "event":
                event = frame["params"]
                self.add("event " + event["type"], event.get("payload") or {})
                chat = event.get("session_id")
                if chat and event["type"] not in LOOSE:
                    if (who, chat) in last and last[who, chat] != event["type"]:
                        self.pairs[f"{last[who, chat]} -> {event['type']}"] += 1
                    last[who, chat] = event["type"]
            elif "method" in frame:
                self.add("question " + frame["method"], frame.get("params"))
            elif (who, frame.get("id")) in self.asked:
                method = self.asked[who, frame["id"]]
                if "error" in frame:
                    self.errors[method].add((frame["error"].get("code"), (frame["error"].get("data") or {}).get("reason")))
                else:
                    self.add("answer " + method, frame.get("result"))

    def add(self, name, value):
        self.count[name] += 1
        for key, kinds in shape(value).items():
            seen = self.shapes[name].setdefault(key, [set(), 0])
            seen[0] |= kinds
            seen[1] += 1


real, ours = Log(sys.argv[1]), Log(sys.argv[2])
found = 0


def say(text):
    global found
    found += 1
    print(text)


for name, keys in sorted(real.shapes.items()):
    if name not in ours.shapes:
        say(f"never      {name}")
        continue
    for key, (kinds, count) in keys.items():
        # What every sample of the real one has, a client may count on.
        here = ours.shapes[name].get(key)
        if here is None:
            if count == real.count[name] and "[]" not in key:
                say(f"no key     {name}: {key} ({'/'.join(sorted(kinds))})")
        elif not here[0] <= kinds | {"null"}:
            say(f"other kind {name}: {key} is {'/'.join(sorted(here[0]))}, not {'/'.join(sorted(kinds))}")
    if "--extra" in sys.argv:
        for key in ours.shapes[name].keys() - keys.keys():
            say(f"more       {name}: {key}")
for method in sorted(real.errors.keys() | ours.errors.keys()):
    a, b = real.errors.get(method, set()), ours.errors.get(method, set())
    if a != b:
        say(f"errors     {method}: real {sorted(a, key=str)}, ours {sorted(b, key=str)}")
for pair in sorted(real.pairs.keys() ^ ours.pairs.keys()):
    say(f"order      {'only real' if pair in real.pairs else 'only ours'}: {pair}")
print(f"{found} differences")
