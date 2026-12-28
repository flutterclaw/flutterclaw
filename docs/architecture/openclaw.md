# OpenClaw compatibility

FlutterClaw began as a port of OpenClaw. Version 2 keeps speaking its language in
both directions, for people who have an OpenClaw gateway or its clients.

1. **The phone is a gateway** for the OpenClaw CLI, TUI and Control UI.
2. **The phone is an operator client and a node** of an OpenClaw gateway: it shows
   its sessions and offers its capabilities through `node.invoke`.

The reference is OpenClaw 2026.12.21, gateway protocol version 4.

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
- **Force kill.** `openclaw sessions force-kill` (`sessions.forceKill`) stops the turn of a chat with its subagents and
  drops all that waits there, also what came from a messenger. A usual stop leaves that waiting.
- **Strangers in a messenger** are in `channels.pairing.*`, for clients that may administer. *Dismiss* turns somebody down
  as on the phone, where they stay silent for 30 days; in the reference they can ask again at once.
- **The Control UI is not bundled.** It is served by whoever runs it and can be
  pointed at the phone.

## Nodes

**The phone as a node.** What the user lends is offered as commands of OpenClaw's own apps. On Android with Linux
this includes the commands of a node host: `system.which`, `system.run.prepare` and `system.run`. The agent then
runs commands with its tool `exec` and `host: "node"`.

- `system.run.prepare` answers with what `system.run` will bring along later. Nothing runs yet, so nobody is asked.
- One question for each command. If the gateway asks its owner, and the owner answers in this app, the phone does not
  ask again. If the gateway asks nobody, the card of the phone does.
- Both outputs of a command come back as `stdout`, in the order in which they were written, and `stderr` is empty. The
  sandbox of the phone has one pipe for the two.

**Nodes of the phone.** Other devices can join the phone's gateway as nodes. As with OpenClaw, some commands stay off,
such as `camera.snap`, until they are in `gateway.nodes.commands.allow`. The page of the device in the app has a
switch for each of them. It writes that setting, which counts for every node, and approves the command for this
device at the same time. A client that changes the setting gets a request for approval instead, as in the reference.

## Routines

Both directions use `cron.*`. What the protocol has no word for:

| | Clients of the phone's gateway | The app with an OpenClaw gateway |
|---|---|---|
| Only when somebody starts it | See a disabled job with the cron expression `59 23 29 2 *`. A job that comes in like that becomes such a routine | Writes and reads the same |
| A run is stopped | Not possible | Not possible: a run of a job cannot be aborted by what the gateway tells about it |
| Results nobody has read | Not told | Not known |
| Ends after a number of runs | Not told | Not offered |
| A deleted routine is taken back | Not possible | The app hides the routine and sends `cron.remove` when its notice with "Undo" has gone |

## Conformance

`packages/fc_daemon/conformance` drives the headless daemon with the real OpenClaw
CLI, TUI and Control UI, and connects our client and node to a real gateway.

<!-- conformance:begin -->
<!-- conformance:end -->
