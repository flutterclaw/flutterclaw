# Hermes clients against the phone

The real clients of [Hermes Agent](https://github.com/NousResearch/hermes-agent) use the headless daemon of this package,
as they would use a phone. Every scenario ends with `ok` or `FAIL`; what was not run did not pass. The results are in
`docs/architecture/hermes.md`.

## What you need

- Linux, and root: `alone.py` gives each script a network of its own, with only `127.0.0.1` and `192.168.1.20`. The usual
  ports are always free there, and nothing outside can be reached. `iptables` cuts the network.
- A folder with `src`, a checkout of Hermes at the commit in `docs/architecture/upstream.md`, and `venv`, its Python environment.
  Build the terminal client (`ui-tui`), `apps/shared` and Desktop (`apps/desktop`) in it with `npm ci` and `npm run build`.
- Dart, Node 22 or later, Google Chrome and `Xvfb`.
- `@modelcontextprotocol/client` from npm, and the Python package `mcp` if `venv` does not have it.

Tested with Hermes Agent 1.0.6 (2026.9.24, commit 03c5a0cd), Electron 44, `@modelcontextprotocol/client` 2.3.1 and `mcp` 2.3.0.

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
| `live.mts` | The phone as a client of a real Hermes: `packages/fc_hermes/live` |
| `webapp.mts` | The web app |
| `desktop.mts` | Hermes Desktop |
| `compare.mts` | The same conversations with both servers, frame by frame |

`model.py` is the model: a word such as `[[danger]]` in a message says what it does. `proxy.py` stands between client
and server and writes down what they say, without keys.
