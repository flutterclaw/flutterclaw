# CLAUDE.md

Guidance for working in this repository.

## This repository is public

Anybody can read everything that is committed here, also in the history. Never commit, and never put into a commit message, a pull
request or an issue: keys, tokens, passwords, client secrets, signing files, ids of private projects, accounts or devices,
addresses of private servers, or personal data of anybody (names, addresses, messages, screenshots of a real phone). What a
build needs and may not be public comes from a file that `.gitignore` lists, and the app works without it. Look at
`git diff` before every commit. In doubt, leave it out and ask.

## What this is

FlutterClaw is an AI agent that lives on a phone, for Android and iOS. The phone is also a gateway:
clients made for [Hermes Agent](https://github.com/NousResearch/hermes-agent) and
[OpenClaw](https://github.com/openclaw/openclaw) can connect to it, and the app is a client for
their servers and lends them the phone as a device.

The documents in `docs/architecture/` are the specification. Read the one for the part you change,
and change it together with the code: `README.md` (overview and rules), `runtime.md`, `mail.md`, `hermes.md`,
`openclaw.md`, `whatsapp.md`, `security.md`, `energy.md`, `design.md`, `migration.md`, `performance.md`, `since-version-1.md`,
`upstream.md`.

## Commands

```bash
flutter pub get                               # the whole workspace
dart run tool/check_packages.dart             # format, analyze and test every package
dart run tool/check_packages.dart fc_runtime  # only one
dart analyze --fatal-infos lib test           # the app
flutter test                                  # tests of the app
dart run tool/words.dart                      # after a change of a text, in lib/words/parts/*.arb or in say('…')
dart run tool/reference.dart --write          # after a change of settings or tools: the tables in docs/
dart run tool/upstream.dart                   # what changed in Hermes and OpenClaw since our versions
flutter run                                   # on the phone or tablet that is connected
```

`flutter run` deletes an app with another signature from an Android phone first, with all its data.

Without a phone, against real clients:

```bash
cd packages/fc_daemon
dart run bin/flutterclaw.dart --help          # the agent and its gateway on this computer
```

Releases: `./scripts/build-release.sh [android|ios] [--bump]`. The version is in `pubspec.yaml` and nowhere else.

## Where things are

The code is a Dart workspace. Everything below the app and the two packages with native code is plain Dart.

| Path | Content |
|---|---|
| `packages/fc_core` | Cancellation, clock, JSON readers, sockets, JSON-RPC, SSE |
| `packages/fc_llm` | Model providers, accounts, streaming, retries, the catalog of models |
| `packages/fc_runtime` | The agent: sessions, turns, tools, approvals, memory, routines, configuration, migration |
| `packages/fc_gateway` | Serves Hermes and OpenClaw clients, and the API server |
| `packages/fc_channels` | WhatsApp, Telegram, Signal, Discord, Slack |
| `packages/fc_mail` | Email: IMAP, SMTP and reading and writing messages, without anything of the agent |
| `packages/fc_whatsapp` | The protocol of a linked device of WhatsApp, without anything of the agent |
| `packages/fc_daemon` | Puts these together in one isolate; the headless program |
| `packages/fc_hermes`, `packages/fc_openclaw` | Clients of the servers, and the phone as their device |
| `packages/fc_client` | Machines, chats, timelines, outbox: what the screens show |
| `packages/fc_phone` | What the phone can do, as tools for its own agents and lent to agents of other machines |
| `packages/fc_design` | The design system for both platforms, with native bars on iOS 26 |
| `packages/fc_native` | Kotlin and Swift: service, alarms, notifications, sandbox, screen control. Interfaces in `pigeons/` |
| `lib/app` | Shell, navigation, services and parts all screens share |
| `lib/features/<area>` | The screens |
| `lib/words` | Every text of the app, one file per area |
| `lib/local`, `lib/host`, `lib/device` | The phone's own agent for the screens; the phone for the agent; plugins |
| `lib/boot`, `lib/main.dart` | Start, life cycle, everything that comes from outside |

Two isolates: the user interface with the plugins, and the agent (`LocalNode` of `fc_daemon`) with the runtime, the gateway
and the channels. Conversations cross over a socket that speaks the protocol of Hermes; the administration of the phone's own
agents uses typed calls (`node.run`, `node.watch`). The runtime reaches the phone through `HostServices`.

## Rules

- **Protocols.** `hermes-gateway-v1` and OpenClaw's protocol 4 are given by the reference servers. Never invent a method or
  an error; what a phone cannot do is refused the way the protocol says. A field of ours is an exception that other clients can
  ignore, and `hermes.md` lists it. The encoders of `fc_gateway` and the decoders of `fc_hermes`
  and `fc_openclaw` share no code on purpose.
- **Only `fc_runtime` writes** its database, the configuration and the files of the agents.
- **Durable first, and never twice.** Accepted work is on disk before anybody hears of it. After a crash, what may have had an
  effect is reported as unknown and not repeated.
- **Permission.** Tools state their risk; `surface_policy.dart` decides who may do what from where. A card says exactly what is
  going to happen, in words made by our code and never by a model. Text from outside is data and is marked as such.
- **Secrets** live in the keychain. They never appear in logs, errors, prompts, URLs or tests with real values.
- **Energy.** Nothing polls and nothing keeps a timer while idle, except the pulse of the Android service while the phone is a
  server. Whatever keeps the phone awake is a lease, and on an iPhone the silent sound of `BackgroundHold` while it is a server.
- **No telemetry**, no server of ours.

## Style

- Dart 3.14 with its newer features (dot shorthands excepted), `dart format`, `lints`/`flutter_lints` without exceptions.
  Files stay below about 400 lines. Classes are `final` unless they are meant to be extended.
- Names and comments in plain American English. A comment says why, or what a reader cannot see; it never tells the history.
- State: Riverpod only hands out services (`lib/app/services/app_services.dart`). What changes is a `Live` value, read with
  `.watch(context)`. Screens hold no protocol and no plugin.
- Text is drawn with `WholeWords`, or with `NaturalText` when somebody else wrote it, never with `Text`.
- Screens use `fc_design` and nothing from `material_ui`, `cupertino_ui` or raw colors, sizes and durations. Both platforms get their own
  look from the same widget. Amber is reserved for "needs you".
- Texts: `lib/words/parts/<area>.arb`, keys begin with the name of the file; in packages `say('Text with {name}', {...})` with a literal.
  Simple words, sentence case, no exclamation marks; what happens and what to do. After a change the translations of that text are old:
  `lib/words/old.json` lists them.
- Every control works with 200 % text, a screen reader, right-to-left languages, without motion and in dark mode.

## Tests

- Every fix has a test that failed before. No sleeping: use the fake clocks and wait for conditions.
- Packages export their fakes from `lib/testing.dart`: `TestRuntime`, `ScriptedModel`, `FakeHost`, `FakeMachine`, `FakePhone`, `FakeNative`.
- Screens: `test/support/app_harness.dart` (`TestApp`, `AppLooks`) with the sample world of `test/support/sample_world.dart`. `tester.shoot('area/name')`
  writes a picture to `build/shots`; look at it.
- Run several `dart test` at the same time only with a `TMPDIR` for each.

## Platforms

- Android: minSdk 26, targetSdk 36, Java 17 byte code, one app for Google Play and GitHub. Signing with `android/key.properties`, which is never committed.
- iOS: 15.5, the bars of iOS 26 when the system has them. Its Linux runs in a machine inside the app, made by `tool/iphone_linux`; without its files in `Machine/` there is none. Signing: `ios/Flutter/Signing.xcconfig`, never committed.
- One Flutter engine for each process on both platforms. The Android service and the alarms run in it, without a window.
