# OpenClaw clients against the phone, and the phone against an OpenClaw gateway

The official programs of [OpenClaw](https://github.com/openclaw/openclaw) use the headless daemon of this package, as they
would use a phone. Our own client and what it lends use the official gateway. Every scenario ends with `ok` or `failed`;
what was not run did not pass. The results are in `docs/architecture/openclaw.md`.

## What you need

- Linux, and root: `lan.py` gives each scenario a network of its own, in which the phone has the address `192.168.77.1`.
  Clients count as another computer there, and nothing outside can be reached.
- A folder, `OPENCLAW_LAB`, with
  - `node24`, a Node 24, and `prefix`, made with `npm install -g --prefix prefix openclaw@2026.12.22`;
  - `term`, a folder in which npm installed `@xterm/headless`.
- Dart, `curl`, and Playwright with its Chromium.

Tested with OpenClaw 2026.12.22. The model is `mock_model.mjs`, which does what the last message says, such as `[[slow]]`.

## Run it

```sh
OPENCLAW_LAB=/path/to/folder ./run.sh             # everything, about 40 minutes
OPENCLAW_LAB=/path/to/folder ./run.sh tui node    # some scenarios
```

`run.sh` explains its other settings. One part of a scenario runs with its name, on a network of its own:

```sh
python3 -I lan.py node tui.mjs stop
```

| Scenario | What it drives |
|---|---|
| `cli.mjs` | The command line: `agent`, `cron`, `nodes`, `config get`, `status`, `health` |
| `tui.mjs` | `openclaw tui`, in a terminal nobody sees |
| `control_ui.mjs` | The published Control UI in Chromium |
| `pairing.mjs` | By request, with a setup code, and from the command line of another device |
| `node.mjs` | `openclaw node run`, and a stand-in for the apps with their own connection code; the agent uses both |
| `versions.mjs` | Older releases, and what protocol 3 is told |
| `idle.mjs` | Ten minutes in which nothing happens |
| `gateway.mjs` | The official gateway: `packages/fc_openclaw/live`, the commands of `docs/connect.md`, and `our_app/`, the client and the lending of the app |
| `page.mjs` | The Control UI as an official gateway serves it, pointed at the phone |

`recorder.mjs` stands between client and phone and writes every frame to `<scenario>.frames.jsonl`. Look at the pictures in
`shots`: a scenario only knows what it was told to look for.
