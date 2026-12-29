# OpenClaw compatibility

FlutterClaw began as a port of OpenClaw. Version 2 keeps speaking its language in
both directions, for people who have an OpenClaw gateway or its clients.

1. **The phone is a gateway** for the OpenClaw CLI, TUI and Control UI.
2. **The phone is an operator client and a node** of an OpenClaw gateway: it shows
   its sessions and offers its capabilities through `node.invoke`.

The reference is OpenClaw 2026.12.22 and its main branch of 28 December 2026 (`0866a234`), gateway protocol
version 4.

## Decisions

- **Two protocols, one agent.** The OpenClaw side is an adapter over the same
  runtime. A chat started in the OpenClaw TUI continues in Hermes Desktop.
- **Session keys** are OpenClaw's: `agent:<id>:<rest>`. A Telegram chat of version
  1, `telegram:123`, becomes `agent:default:telegram:direct:123`. Chats that began in
  the app appear as `agent:<id>:app:<session id>`.
- **`main` still works.** The first agent of a phone is called `default`, as in
  Hermes, and `agents.list` says so. Clients that ask for `main` without having
  read it get the default agent, unless there is an agent with that id.
- **Official client identity.** A gateway approves a phone automatically only if it
  presents itself as `openclaw-android` or `openclaw-ios`. Those identifiers name
  the role in the protocol, so we use them, and put "FlutterClaw" in the display
  name and the user agent, which is what people see.
- **Setup codes and shared tokens** are both accepted, in both directions.
- **A gateway has no name of its own.** Nothing in its greeting tells one gateway from
  another. When one gets another address, a known chat with a random key proves that it is
  the same; `agent:main:main` is everywhere and proves nothing. A new sign-in there is a new
  device for the gateway, and the old entry stays in its list until somebody removes it.
- **Force kill.** `sessions.forceKill`, on the main branch and in no release yet, stops the turn of a chat with its subagents and
  drops all that waits there, also what came from a messenger. A usual stop leaves that waiting.
- **Strangers in a messenger** are in `channels.pairing.*`, for clients that may administer. *Dismiss* turns somebody down
  as on the phone, where they stay silent for 30 days; in the reference they can ask again at once.
- **Who gets the answer** in the chat of a messenger cannot be chosen in the app on a machine of OpenClaw:
  what is written there is answered there. The phone as a server takes `deliver` of `chat.send` as before.
- **A question on the side**, `/btw` or `/side`. The app sends it with `chat.send` around the outbox, also while a run goes on.
  Only one with a file, or one that begins a chat, goes through the outbox, without `queueMode`, which would steer the run.
  The answer is `chat.side_result`, which comes once and is in no transcript, so the app shows it on a card between the
  messages for as long as it runs. The gateway counts the question among the `activeRunIds` of the session; the app does not
  take that for work on the conversation. After a new connection it asks for the session, and a question that is no longer in
  that list is lost. The phone's own gateway does not offer `/btw` to clients of OpenClaw.
- **The Control UI is not bundled.** It is served by whoever runs it and can be
  pointed at the phone.

### Programs made for version 1

Version 1 of the app had a WebSocket on the port that this gateway uses now, with frames of the same form and two methods that people
wrote programs for. This is ours and not in the protocol of OpenClaw, and it is kept apart in
`fc_gateway/lib/src/version_one`. A connection belongs there when its first request is `connect` with `token` at the top of the
parameters and without `minProtocol` and `client`, which the reference refuses.

| Method | Parameters | Answer |
|---|---|---|
| `connect` | `token`, the key of version 1. No other key counts | `type: hello-ok`, `protocol: 3`, `policy.tickIntervalMs` |
| `chat.send` | `text`, and `channelType` with `chatId`, or `sessionKey` | `messageId`, `sessionKey`, once the agent is done. It is a task like those of `POST /v1/tasks` |

`messageId` is a `run_id` of the API server, which has the words of the answer; version 1 did not send them either. Everything else
is refused with `error.message`, and no event is sent after `connect.challenge`.

## Nodes

**The phone as a node.** What the user lends is offered as commands of OpenClaw's own apps. Where Linux is installed
this includes the commands of a node host: `system.which`, `system.run.prepare` and `system.run`. The agent then
runs commands with its tool `exec` and `host: "node"`.

- `system.run.prepare` answers with what `system.run` will bring along later. Nothing runs yet, so nobody is asked.
- One question for each command. If the gateway asks its owner, and the owner answers in this app, the phone does not
  ask again. If the gateway asks nobody, the card of the phone does.
- Both outputs of a command come back as `stdout`, in the order in which they were written, and `stderr` is empty. The
  sandbox of the phone has one pipe for the two.
- When the app goes to the background and lets the connection go, it says so first (`node.event`, `node.presence.alive`).
  The gateway then shows when the phone was last there.
- Other events of a node are not sent. The state of the computer behind a node needs a timer. What the user writes or
  says goes through the connection as a client. Notifications of other apps are read when an agent asks for them. For
  places, the gateway has nothing that listens.

**Nodes of the phone.** Other devices can join the phone's gateway as nodes. As with OpenClaw, some commands stay off,
such as `camera.snap`, until they are in `gateway.nodes.commands.allow`. The page of the device in the app has a
switch for each of them. It writes that setting, which counts for every node, and approves the command for this
device at the same time. A client that changes the setting gets a request for approval instead, as in the reference.

## Routines

Both directions use `cron.*`. What the protocol has no word for:

| | Clients of the phone's gateway | The app with an OpenClaw gateway |
|---|---|---|
| Only when somebody starts it | See a disabled job with the cron expression `59 23 29 2 *`. A job that comes in like that becomes such a routine | Writes and reads the same |
| When something happens | See a job with `every` for a page or a file, as often as the phone looks, and otherwise `59 23 29 2 *`. `description` says what it waits for. Sending the same schedule back changes nothing, another one makes a job with a time of it | Not offered |
| A run is stopped | Not possible | Not possible: a run of a job cannot be aborted by what the gateway tells about it |
| Results nobody has read | Not told | Not known |
| Ends after a number of runs | Not told | Not offered |
| Runs once and is deleted | It stays in the list as done, whatever the client asks. The answer says `deleteAfterRun: false` | The gateway deletes it after a run that worked, which is its default |
| A deleted routine is taken back | Not possible | The app hides the routine and sends `cron.remove` when its notice with "Undo" has gone |

## Conformance

`packages/fc_daemon/conformance` drives the headless daemon with the real OpenClaw
CLI, TUI and Control UI, and connects our client and node to a real gateway.

<!-- conformance:begin -->
28 December 2026, against the headless daemon on Linux with a scripted model. Clients: OpenClaw 2026.12.22 from npm: the
command line, `openclaw tui`, `openclaw node run`, and its Control UI in Chromium. The gateway in the other direction is the
same release. ✓ ran and passed, – was not run, "no" is not possible.

| Feature | Control UI | TUI | Command line |
|---|---|---|---|
| Ask to connect, **Allow** on the phone | ✓ | ✓ | ✓ |
| Wrong key | ✓ | ✓ | ✓ |
| Reply | ✓ | ✓ | ✓ |
| Streaming, Markdown, thinking | ✓ | ✓ | no |
| Permission, answered on the phone | – | allow | allow, deny |
| Permission, answered there: once, always, deny | ✓ | ✓ | no |
| Question with choices | ✓ | ✓ | – |
| Stop | ✓ | ✓ | `sessions.forceKill`, through `gateway call` |
| Picture to the agent | ✓ | – | – |
| History after a new start, second client on the same chat | ✓ | ✓ | – |
| New chat, list, reset | ✓ | ✓ | delete, archive |
| Compact: a long chat, and one too short for it, where the answer says so | short | ✓ | ✓ |
| Choose a model | ✓ | ✓ | ✓ |
| Commands of the phone | ✓ | ✓ | – |
| The address of a chat, opened in another browser | ✓ | no | no |
| Agents, `main` as another name of the first one | ✓ | ✓ | ✓ |
| Routines | ✓ | – | ✓ |
| Restart of the phone | ✓ | ✓ | – |
| The phone is killed while it writes: the answer is written again and stands there once | ✓ | ✓ | – |
| The phone is killed while it asks: the question is there again and can be answered | ✓ | ✓ | – |
| The phone is away for three minutes, and something is sent meanwhile | sent later | says it was not sent | no |
| Skills, messengers, devices | ✓ | – | ✓ |

| Other ways in | Result |
|---|---|
| The Control UI as a gateway of OpenClaw serves it, pointed at the phone: sign in, chat, load again | ✓ |
| Setup code: an app as node and client, `openclaw node run --pair`, a damaged code, a code made by the command line | ✓ |
| Letting another device in from the command line, with the rights for it | ✓ |
| `openclaw node run` as a node of the phone: `describe`, `invoke`, a program started by an agent, removed again | ✓ |
| An app as a node of the phone: status, picture, calendar, place, notification, "no" of its owner, app in the background | ✓ |
| Restart of the phone, and the phone killed: the nodes come back | ✓ |
| Two nodes of the same name: the command line and the agent are told that the name is not enough, and the start of the id | ✓ |
| One chat in the TUI of three versions at once: every reply once, a permission answered on the phone gone everywhere | ✓ |
| Ten minutes in which nothing happens, with the TUI, the Control UI and a node connected. The setup code has run out then | ✓ |
| Every command for OpenClaw in [connect.md](../connect.md), except `openclaw gateway restart` | ✓ |

| Other versions | Result |
|---|---|
| 2026.12.24-beta.2: command line and TUI, sign in and chat | ✓ |
| 2026.11.35 (extended stable): the same | ✓ |
| 2026.5.12: the same | ✓, but the TUI has to be started again after **Allow** |
| 2026.5.7, protocol 3 | A client is refused with "protocol mismatch". A node may join |

| The phone as a client and a node of a real gateway | Result |
|---|---|
| Sign in with a key and with a setup code, wrong key, used code, removed by the gateway | ✓ |
| Broken connection, message sent twice, restart of the gateway during a run | ✓ |
| Chats: streaming, thinking, permission, stop, picture, model, history, second client, compact, commands, reset | ✓ |
| `/btw` during a run and without one, with a picture, and its answer on a second client | ✓ |
| `/btw` as the first thing in a chat: the gateway refuses it, and the card says so | ✓ |
| Lists, rename, pin, archive, delete, agents, models, routines, skills | ✓ |
| Lending: the two commands that accept the phone, as the app shows them, and taking it back | ✓ |
| Android: every command it lends, called by an agent of the gateway | ✓ |
| Android: a command in the Linux, with the tool `exec` and `host: "node"` | ✓ |
| iPad: `reminders.add`, `reminders.list` | ✓ |
| A question on the phone, answered with no and with yes | ✓ |
| Tools of the phone at `/mcp`, added with `openclaw mcp add` | ✓ |

What does not work, or not in the same way:

- **Pages of the Control UI for what is set on the phone.** Approvals are refused with "What agents may do is set in FlutterClaw on
  the phone." Skills are found and added on the phone. **Set up** of a messenger says that this is done on the phone. The page
  for logs says that this gateway publishes none, and the one for host activity that there is none.
- **Usage** stays empty in the Control UI. It wants the numbers by chat, and the phone counts by day.
- **A picture you sent** shows "Unavailable" in the Control UI, which asks the server the page came from and not the phone. The
  agent did see the picture.
- **"Conversation unavailable"** appears when the Control UI of a gateway is loaded again. **Log in** leads back to the phone.
- **The main chat** is behind the house in the Control UI and not in its list.
- **While the TUI waits**, it prints a hint of its own, `openclaw devices approve`. What counts is **Allow** on the phone.
- **The Control UI needs** loopback or `https`. That is the rule of browsers for the key of a device.
- **A setup code without encryption** gives a phone fewer rights at a real gateway. The agents it writes to may then not use
  the tool `nodes`. A key gives all rights, and so does a code for `wss` or Tailscale, as OpenClaw says.
- **"Always"** is not among the answers of a real gateway in the cases we tried, so the app does not offer it there.
- **Methods the phone does not have**, such as `users.*`, `environments.list` and `plugins.list`, are refused as unknown. The Control
  UI goes on without them. `usage.account` belongs to accounts of a server, and is only asked for when a gateway announces it.

Not tried: `openclaw gateway restart`, since the computer of the test has no service manager; `tailscale serve`, only that
the setting is accepted; the official apps for phones, for which a stand-in with their identity was used; the camera,
places and contacts of a real phone, and its Linux, since the phone here is made up and commands ran in the Bash of the
computer; mobile networks and a locked screen.
<!-- conformance:end -->
