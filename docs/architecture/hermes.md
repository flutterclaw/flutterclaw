# Hermes compatibility

FlutterClaw plays two parts in a Hermes setup, and both work without changes to
Hermes.

1. **The phone is a gateway.** Hermes Desktop, the web app, the TUI, the CLI and
   other agents connect to it as they connect to any Hermes server.
2. **The phone is a client and a device.** The app connects to a Hermes server,
   shows its chats, answers its approvals, and lends it the phone.

The reference is Hermes Agent `main` as of December 2026 (1.0.6, commit
`03c5a0cd`). The contract is `hermes-gateway-v1`: JSON-RPC 2.0 over a WebSocket at
`/api/ws`, with a REST surface on the same origin. Hermes publishes it as an
OpenRPC document, against which our messages are validated in tests.

## Hermes has no nodes

"Node" is an OpenClaw word. Hermes knows two ways to use a phone, and we implement
both:

| Mechanism | Transport | What it offers | Needs on the server |
|---|---|---|---|
| **Device access** | REST, polled when a `mobile_*` tool starts | Calendar, reminders, contacts, location, health, alarms | The `hermes-mobile-app-connector` plugin |
| **Device bridge** | `device.*` requests on the WebSocket | A shell: files and commands run on the phone | Nothing |

Device access is what most people want and is offered first. The bridge is off
until the user turns it on for a machine and an agent, exists only on Android,
where there is a Linux sandbox, and asks before it runs a command unless told
otherwise.

## How our words map

| FlutterClaw | Hermes |
|---|---|
| Agent `<id>` | Profile `<id>` |
| The first agent, `default` | The root profile, which cannot be deleted over the wire |
| Default agent | Active profile (`/api/profiles/active`) |
| Chat | Session |
| Routine | Cron job |
| Machine | Gateway connection |
| Principal | Login or access key |

## Decisions

- **Session authority.** We advertise `session_authority`, `replay_paging` and
  `reply_surface` together, as current clients expect, and implement what they
  promise: durable admissions, revisions, generations and replay.
- **Names stay.** The name of a profile is the permanent id of its agent, so a
  client that remembers one keeps talking to the same agent after another becomes
  the default. A client that asks for `default` after that agent was deleted gets
  the default agent.
- **Truthful identity.** The phone reports the version and name of FlutterClaw. We
  do not pretend to be Hermes and never use the client names of its apps.
- **Unknown is refused.** A method we do not implement is answered with `-32601`,
  an unknown path with 404, in the exact form Hermes uses, so clients hide what is
  not there.
- **Sign-in is on by default**, also on loopback. See
  [security.md](security.md#the-gateway).
- **A message that changes.** Hermes tells nobody when a stored message gets another
  text; its clients read the messages again after `message.complete`. The words of a
  voice note are written down before the answer begins, so the phone also sends
  `message.updated` with the `message_id`. That event is ours. Clients that do not know
  it ignore it, and the app reads the end of the chat again.
- **The face of an agent.** Hermes knows no emoji for a profile. The rows of our profiles have `emoji`, which is ours.
- **After a restart** no client can get the events it missed. A client that names a chat in
  `client.hello` whose events are gone is told `snapshot_required`, and gets `session.reclaimed`
  with the reason `lru_evict` as well. Desktop opens its chat again only after the second
  one, and then shows the answer the phone goes on with. Both are messages of Hermes, but Hermes
  itself sends only the first.
- **`process.stop`**, which `/stop` of a client calls, ends the helpers of the chat and says how
  many in `delegations`. `killed` is always 0: programs of an agent end with its command.
- **The official Hermes mobile app is closed source.** We never tested against it
  and do not claim that it works.

## Routines

- **Only by hand.** Hermes has no job without a time. The phone sends such a routine as
  `schedule: {kind: "manual"}` with `manual` in `schedule_display`, no `next_run_at` and
  the state `scheduled`. The clients show the words of a kind they do not know. The app
  stores such a routine on a real Hermes as a paused job for `59 23 29 2 *`, and our
  gateway reads that as `manual`.
- **Runs.** `live_execution` and `latest_execution` are rows of the log of runs as in Hermes.
  A run that did not start is `missed` and one that was stopped is `cancelled`; neither
  is a failure.
- **Ours.** `waiting_reason`, `waiting_kind`, `unread_count`, `changed_by` and `changed_at` of
  a job, and `unread` of a run without a chat. `inbox.read` takes the id of such a run
  too. Of a Hermes server the app takes what is unread, and what a run brought, from
  `inbox.list`: the preview of a session is only what the agent was told. In the rows of
  sessions `last_turn_failed_at` is ours. A Hermes server does not list which chats
  failed; the app knows it of those it followed at that moment.
- **Deleting** cannot be taken back in either protocol. The app hides a routine first and
  deletes it when the notice with "Undo" is gone.

## Conformance

`packages/fc_gateway/test/hermes` replays recorded sessions of a real Hermes
server against ours and compares the messages. `packages/fc_daemon/conformance`
starts the headless daemon and drives it with the real Hermes Desktop, web app,
TUI and CLI. The tables below are kept up to date with the results.

<!-- conformance:begin -->
<!-- conformance:end -->
