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
- **The Control UI is not bundled.** It is served by whoever runs it and can be
  pointed at the phone.

## Conformance

`packages/fc_daemon/conformance` drives the headless daemon with the real OpenClaw
CLI, TUI and Control UI, and connects our client and node to a real gateway.

<!-- conformance:begin -->
<!-- conformance:end -->
