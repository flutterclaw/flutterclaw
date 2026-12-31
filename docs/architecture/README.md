# Architecture

FlutterClaw runs an AI agent on a phone. The same phone can be reached by the
clients people already use for [Hermes Agent](https://github.com/NousResearch/hermes-agent)
and [OpenClaw](https://github.com/openclaw/openclaw), and it can lend its
sensors, data and Linux sandbox to an agent that runs on another machine.

Version 2 rests on one idea:

> **The phone is a Hermes gateway, and the app is one of its clients.**

Conversations have no private way into the agent. The app speaks `hermes-gateway-v1`
to the runtime on the phone, the same protocol it speaks to a Hermes server at home. If
a chat works, an existing Hermes client can do the same thing, and a chat with
a remote agent looks and behaves like a chat with the local one. Only what the owner
sets up on this phone goes [another way](#processes-and-isolates).

| Document | Content |
|---|---|
| [runtime.md](runtime.md) | Sessions, turns, tools, approvals, memory, cron, configuration and recovery |
| [hermes.md](hermes.md) | What we implement of the Hermes protocols, in both directions, and how it is tested |
| [openclaw.md](openclaw.md) | The same for OpenClaw's protocol v4 and its node role |
| [whatsapp.md](whatsapp.md) | How the phone is a linked device of a WhatsApp number |
| [security.md](security.md) | Who may do what, sign-in, network exposure, secrets, untrusted text |
| [energy.md](energy.md) | Staying available without draining the battery |
| [performance.md](performance.md) | How fast it is, and how to measure that again |
| [design.md](design.md) | Information architecture, design system and interaction rules |
| [migration.md](migration.md) | From the version 1 data to version 2 |
| [since-version-1.md](since-version-1.md) | What changed in OpenClaw since version 1, and what comes from Hermes instead |
| [upstream.md](upstream.md) | How to follow new versions of Hermes and OpenClaw |

## Packages

The repository is a Dart workspace. Everything below the app is plain Dart, so
it is tested without a device and can run headless against real clients.

```
   ┌──────────────────────────── the app (Flutter) ─────────────────────────────┐
   │  lib/features   lib/app         screens; navigation, words, shared parts    │
   │  lib/local      lib/host        runs the daemon; what it needs of the phone │
   │  lib/device                     calendar, camera, browser and the rest      │
   └────┬──────────────┬───────────────────┬───────────────────┬────────────────┘
     fc_design     fc_client            fc_phone            fc_native
        │              │                   │              (Kotlin, Swift)
        │     fc_hermes · fc_openclaw ─────┘         wire models and clients
        │              │
   ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┴ ─ ─ isolate boundary: sockets and host services ─ ─ ─ ─
                       │
                   fc_daemon                         composition, headless binary
              ┌────────┴─────────┐
          fc_gateway        fc_channels ─── fc_whatsapp
              └────────┬─────────┘
         fc_mail ─ fc_runtime ─────── fc_llm
            │          │                 │
            └─────── fc_core ────────────┘
```

| Package | Responsibility | Must not |
|---|---|---|
| `fc_core` | Cancellation, clock, JSON readers, sockets, JSON-RPC, SSE | know about agents or protocols |
| `fc_llm` | Providers, streaming, retries, credentials, model catalog | know about sessions or tools |
| `fc_runtime` | The agent: the only code that writes its data | open a listening socket, import a protocol of clients |
| `fc_gateway` | Serves Hermes and OpenClaw clients | keep agent state of its own |
| `fc_channels` | WhatsApp, Telegram, Discord, Slack, Signal | decide what an agent may do |
| `fc_whatsapp` | The protocol of a linked device of WhatsApp, for `fc_channels` | know about agents or the runtime |
| `fc_mail` | Email for `fc_runtime`: IMAP, SMTP and messages ([mail.md](mail.md)) | know about agents or the runtime |
| `fc_daemon` | Puts the above together in one isolate | contain logic |
| `fc_hermes`, `fc_openclaw` | Clients for remote machines, and this phone as their device | depend on the runtime |
| `fc_client` | Machines, chats, timelines, outbox: what the UI shows | import Flutter |
| `fc_phone` | The tools of the phone, for its own agents and lent to other machines, and what each may do | import Flutter, touch a plugin |
| `fc_design` | Tokens, components and native chrome (Liquid Glass) for both platforms | know about agents |
| `fc_native` | Android service, wake-ups, notifications, Live Activity, voices, the sound of live calls, TinyASR, the models that work on the phone, the controls on the lock screen for what plays, sandbox, screen control | contain product decisions |

The encoders in `fc_gateway` and the decoders in `fc_hermes` are written
separately on purpose. If one side misreads the protocol, their tests against
each other fail instead of agreeing on the same mistake.

## Processes and isolates

There is one process with one Flutter engine. The runtime, the gateway and the
channels share one long-lived isolate, the **daemon isolate**. `main()` starts
it and shows the app once there is a window: on Android the engine belongs to the
process, so the foreground service can run it at boot without an activity, and
the activity attaches to it later. The daemon is never started twice.

- Reads of runtime state are synchronous and consistent, because everything that
  can change it runs on the same isolate. Nothing can happen between taking a
  snapshot and subscribing to what follows.
- Chats of the UI isolate use in-memory sockets that carry the same frames as a
  network connection, so the app is one more client of the protocol. What only the
  owner may do, such as accounts, channels and settings, are typed calls across the
  isolates (`NodeIsolate.run` and `watch`) that no client on the network can make.
- Flutter plugins are only usable on the UI isolate. The runtime reaches them
  through `HostServices`: secrets, platform tools, the shell, wake locks, alarms
  and notifications.
- Closing the UI does not stop a turn. What needs a visible app fails with a
  clear message instead of hanging.

When the isolate of the agent ends by itself, everything that waits for it gets an error,
its leases end, and it is started again once. If it ends again within ten minutes, or
could not start, the service on Android stays and says that the agents are paused, and the
app tries again after 1, 5 and 15 minutes and then every hour. See [energy.md](energy.md).

*Delete everything* leaves a mark next to the data first. From then on there is no way
back: the start that follows deletes what the agents and the app know, whoever ended the
app in between, and removes the mark last.

## Rules

1. **One writer.** Only `fc_runtime` writes `state.db`, the configuration and the
   agents' files.
2. **Durable first.** A prompt is on disk before anyone is told that it was
   accepted. A tool call is on disk before the tool runs. A reply and its
   delivery are stored in one transaction.
3. **Never repeat an effect.** Whatever may have had an effect when the process
   died is reported as unknown, and a person decides.
4. **No idle work.** No timer runs while nothing is due. One alarm waits for the next thing
   to do, and while an Android phone is a server a second one looks at the connections
   every 10 to 30 minutes.
5. **Refuse honestly.** What a phone cannot do is answered with the error the
   protocol defines for it, never with an invented success.
6. **Nothing leaves the phone unasked.** No analytics, no telemetry, no server of
   ours in between. The manifest takes out the part with which ML Kit of Google reports how it is used.
