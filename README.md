<p align="center">
  <img src="assets/logo.png" alt="FlutterClaw" width="360" />
</p>

<h1 align="center">FlutterClaw</h1>

<p align="center">
  An AI agent that lives on your phone.<br />
  A server for your messengers, and a gateway that <a href="https://github.com/NousResearch/hermes-agent">Hermes Agent</a> and
  <a href="https://github.com/openclaw/openclaw">OpenClaw</a> clients already know how to talk to.
</p>

<p align="center">
  <img src="screenshots/chat-ios.png" width="24%" alt="A chat on an iPhone" />
  <img src="screenshots/approval-ios.png" width="24%" alt="An agent asks before it acts" />
  <img src="screenshots/chats-android.png" width="24%" alt="The chats on Android" />
  <img src="screenshots/connections-android.png" width="24%" alt="A computer signs in to the phone" />
</p>

FlutterClaw runs a complete agent on Android and iOS: sessions, memory, skills, routines, tools and messengers, with the model
you choose. There is no server of ours in between, no account with us and no telemetry.

## What it does

**Your agents, on the phone.** Several agents with their own character, memory, skills and files. A new one introduces itself and
gets to know you. They use the calendar, contacts, reminders to the minute, location, health data, camera, notifications and a browser with
tabs, scripts and sign-ins. They have a
Linux of their own in which they install and run programs. On Android they also use the other apps on your phone, if you allow it:
they open, read, tap and type, while you watch and can stop them. Whatever cannot be undone, costs money or is private is asked first, on a card that says exactly
what is going to happen.

**A gateway for the clients you have.** The phone speaks `hermes-gateway-v1` and version 4 of OpenClaw's protocol. Hermes
Desktop, the Hermes TUI and command line, other Hermes agents (`hermes peer`), the OpenClaw Control UI, its TUI and command
line connect to the phone as they connect to any server. A chat that began in one of them goes on in the others.

**A server you can watch.** The page **Server**, behind **Connect → Advanced**, turns it on and off, says since when it runs and
what stopped it last, shows connections and power, and tests itself. An old phone on a charger is enough. Ask your agent why it did not answer last
night, and it looks it up.

**A client for the servers you have.** The app connects to Hermes and OpenClaw servers, shows their chats beside the phone's own,
answers their questions, and lends them the phone as a device, one ability at a time.

**Messengers.** WhatsApp, Telegram, Signal, Discord and Slack. Somebody new has to be let in by you. On WhatsApp the agent can use your own number: it answers you and
the people you add, and writes to others when you tell it to.

**Email.** Agents search, read, sort and answer your mail, with Gmail, iCloud, Yahoo, GMX, Fastmail and any other service that speaks
IMAP and SMTP. A card shows you every message before it is sent, until you allow more.

**Routines.** Every morning, every two hours, on Monday at nine, or when a page changes, a message or an email comes or you arrive somewhere. They run while the app is closed as far as the system
allows; [energy.md](docs/architecture/energy.md) says what that means on each platform.

**Talk.** A conversation with your voice, on the phone's own speech recognition and voices with every model. If you like, TinyASR recognizes speech inside the app, offline. With a Google Gemini
account it is a live call: the model hears you and speaks by itself, you can interrupt it, and it uses the agent's tools. It goes
on in a strip at the top while you read, write and look at other pages, and what is said appears in the chat.

**Pictures, files and voice notes,** in the app and in messengers. If your model cannot hear, one of your accounts or the phone itself
writes the recording down. Agents can make pictures too.

**Behind a lock, if you want.** Face ID, fingerprint or screen lock before the app opens, and nothing to read among the recent apps.

**From everywhere.** Share text and files to an agent from any app, ask with Siri, Shortcuts, widgets or a quick settings tile, and
answer or approve from the notification.

**At home on each platform.** Liquid Glass with the native bars of iOS 26 and later, Material 3 Expressive with dynamic color on
Android; phones, foldables and tablets; screen readers, large text, right-to-left languages, 20 languages.

## Connect a Hermes or OpenClaw client

1. In the app open **Connect → Advanced → Who has access** and choose **Same Wi-Fi or VPN**.
2. Choose what you connect. The page shows the address or the line to copy: Hermes Desktop, Hermes in the browser or in a
   terminal, another Hermes, the OpenClaw app, `openclaw tui`.
3. Allow it on the phone. Hermes Desktop opens a page with a number, and you choose the same number on the phone.

[connect.md](docs/connect.md) has every step, in both directions. [hermes.md](docs/architecture/hermes.md) and
[openclaw.md](docs/architecture/openclaw.md) list what works, what does not and which versions were tested.

In a Wi-Fi network this connection is not encrypted. Use it where you trust everybody, or through a VPN such as Tailscale.

## Models

| Sign in with the browser | With a key | On your own computer |
|---|---|---|
| OpenRouter, ChatGPT | Anthropic, OpenAI, Google Gemini, Groq, DeepSeek, xAI, Mistral, AWS Bedrock, Nous, Ollama Cloud | Ollama, LM Studio, vLLM and every other server with an OpenAI or Anthropic interface |

Phones with Apple Intelligence or Gemini Nano can also answer by themselves: free, without an account and without internet.
Phones with 8 GB of memory or more can run an open model that you download, such as Qwen3.5 or Gemma 4.

[models.md](docs/models.md) says how to connect each of them, and your own server.

## Android and iOS

| | Android | iOS |
|---|---|---|
| Agents, gateway, routines, chats with your other machines | yes | yes |
| WhatsApp, Telegram, Signal, Discord and Slack | all the time | until iOS ends the app |
| Calendar, contacts, location, health, camera, newest photos | yes | yes |
| Routines that wait for a place | yes | yes |
| Reminders and shortcuts of the phone | no | yes |
| Linux (Alpine), in which agents run programs | in PRoot | in a machine inside the app |
| Using the other apps on the phone | yes | no |
| Reading and answering the notifications of other apps | yes | no |

The app for Android is the same on Google Play and on the [releases page](https://github.com/flutterclaw/flutterclaw/releases).
Messengers and clients are answered on iOS too while you use other apps or the phone is locked. When iOS has ended the app, or after
a restart, open it once.

## Coming from version 1

Version 2 moves your agents, chats, memory, accounts, messengers and routines the first time it starts, and never changes the old
data. [migration.md](docs/architecture/migration.md) lists what becomes what and what has no successor.

## Roadmap

- **Answers after iOS has ended the app.** Nothing runs then until you open it. A small relay that you can run yourself would wake
  the phone for a question or a message.
- **A `phone` command in Linux**, so that scripts of an agent can use the phone's tools.
- **Live calls with more companies** than Google.
- **Writing Word, Excel and PowerPoint files.** Agents read them today, and write them only with Python in Linux.
- **The official mobile app of Hermes** has not been tried with the phone's gateway.

## Build it

You need the Flutter version named in [`.flutter-version`](.flutter-version). Android needs JDK 21, iOS needs Xcode 26.

```bash
git clone https://github.com/flutterclaw/flutterclaw.git
cd flutterclaw
flutter pub get
flutter run
```

No keys and no configuration files are needed. [release.md](docs/release.md) has signing and releases.

Is FlutterClaw from a store or a release on that phone already? Make a backup in the app first. Android does not replace it with a
build that has another signature, so `flutter run` deletes it, with all its chats and agents.

Without a phone, the same agent and gateway run on a computer, for tests with real clients:

```bash
cd packages/fc_daemon && dart run bin/flutterclaw.dart --help
```

## Guides

| Guide | |
|---|---|
| [connect.md](docs/connect.md) | Hermes and OpenClaw to the phone, the phone to your machines, lending the phone |
| [models.md](docs/models.md) | Accounts, keys and your own model server |
| [messengers.md](docs/messengers.md) | WhatsApp, Telegram, Signal, Discord and Slack |
| [routines.md](docs/routines.md) | Work at set times, with examples |
| [automation.md](docs/automation.md) | Use the agents from scripts and other programs |
| [configuration.md](docs/configuration.md), [tools.md](docs/tools.md) | Every setting and every tool |
| [privacy.md](docs/privacy.md) | What stays on the phone and what leaves it |
| [translating.md](docs/translating.md) | How to correct a text in your language |

## How it is made

A Dart workspace. The agent, the protocols and the messengers are plain Dart, tested without a device; the app adds the design
system, the screens and the native code. Start with [docs/architecture](docs/architecture/README.md):
[runtime](docs/architecture/runtime.md), [Hermes](docs/architecture/hermes.md), [OpenClaw](docs/architecture/openclaw.md),
[WhatsApp](docs/architecture/whatsapp.md),
[security](docs/architecture/security.md), [energy](docs/architecture/energy.md), [performance](docs/architecture/performance.md),
[design](docs/architecture/design.md).

Issues and pull requests are welcome; [CONTRIBUTING.md](CONTRIBUTING.md) has the commands that CI runs. The translations were
made by AI: if you speak one of the languages, a correction of a single word helps.

## Thanks

FlutterClaw implements the protocols of [Hermes Agent](https://github.com/NousResearch/hermes-agent) by Nous Research and
[OpenClaw](https://github.com/openclaw/openclaw), both MIT, and has learned from both. It is not affiliated with either.

## Contact

[contact@flutterclaw.ai](mailto:contact@flutterclaw.ai)

## License

MIT
