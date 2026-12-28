# Hermes clients against the phone

The real clients of [Hermes Agent](https://github.com/NousResearch/hermes-agent) use the headless daemon of this package,
as they would use a phone. Every scenario ends with `ok` or `FAIL`; what was not run did not pass. The results are in
`docs/architecture/hermes.md`.

## What you need

- Linux, and root: `alone.py` gives each script a network of its own, with only `127.0.0.1` and `192.168.1.20`. The usual
  ports are always free there, and nothing outside can be reached. `iptables` cuts the network.
- A folder with `src`, a checkout of Hermes at the commit in `tool/upstream/pins.json`, and `venv`, its Python environment
  (Python 3.14), with the package `pyte` for the pictures of the terminal in addition. Build the terminal client (`ui-tui`),
  `apps/shared` and Desktop (`apps/desktop`) in it with `pnpm install` and `pnpm run build`. If the install skipped the program
  of Electron, `node install.js` in its package fetches it.
- Dart, the Node (26) and pnpm (12) that `package.json` of Hermes asks for, Google Chrome and `Xvfb`.
- The plugin `hermes-mobile-app-connector` of Hermes for the data of a phone in `live.mts`: `MOBILE_PLUGIN`.
- `@modelcontextprotocol/client` from npm, and the Python package `mcp` if `venv` does not have it.

Tested with Hermes Agent 1.0.6 (2026.9.24, commit 8ec821ac; `client`, `terminal`, `cli`, `webapp` and `machine` of `live` also
with d7af4140), Electron 44, `@modelcontextprotocol/client` 2.6.0 and `mcp` 2.3.0,
with 16 GB of memory. With less, or beside other heavy work, the page of Desktop can end with "Target crashed": run it alone.

## Run it

```sh
HERMES_LAB=/path/to/folder ./run.sh                 # everything, about an hour
HERMES_LAB=/path/to/folder ./run.sh client cli      # some scripts
ONLY='approval|stop' LONG_CUT=20 ./run.sh desktop   # some scenarios, with a short "10 minutes"
TARGET=hermes ./run.sh desktop                      # the same with a real Hermes, to compare
```

`run.sh` explains its other settings. Logs, the frames of every connection and the pictures of the windows go to `$OUT`.
Look at the pictures: a scenario only knows what it was told to look for.

| Script | Client |
|---|---|
| `client.mts` | The TypeScript client that Desktop and the web app are made with |
| `terminal.mts` | `hermes --tui` |
| `cli.mts` | `hermes chat` |
| `peers.mts` | `hermes peer`: another Hermes writes to the agents of the phone |
| `mcp.mts` | An MCP client, and `hermes mcp` |
| `guides.mts` | The commands of `docs/connect.md` and `docs/automation.md`, read from there |
| `live.mts` | The other way round: the phone as a client of a real Hermes, with `packages/fc_hermes/live` and `packages/fc_client/live` |
| `webapp.mts` | The web app |
| `desktop.mts` | Hermes Desktop |
| `together.mts` | Hermes Desktop and `hermes --tui` on one chat, and the owner at the phone |

To compare the phone with Hermes, let the same client speak to both and compare what the servers sent. `compare.py` looks at
names and kinds of fields, codes of errors and the order of events, and never at values. `docs/architecture/hermes.md` explains
the differences that are left.

```sh
OUT=/tmp/hermes TARGET=hermes LONG_CUT=8 ./run.sh client
OUT=/tmp/phone LONG_CUT=8 ./run.sh client
python3 -I compare.py /tmp/hermes/hermes.wire.jsonl /tmp/phone/client.wire.jsonl
```

With a real Hermes three scenarios of `client` fail, because it has another page to sign in, does not go on with a turn after a
restart in 40 seconds, and lets a model describe pictures.

`model.py` is the model: a word such as `[[danger]]` in a message says what it does. `proxy.py` stands between client
and server and writes down what they say, without keys.
