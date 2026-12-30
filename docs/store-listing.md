# Texts, pictures and forms of the stores

What to enter in the Play Console and in App Store Connect. It has to stay true: compare it with [privacy.md](privacy.md) and with the
[changelog](../CHANGELOG.md) before each release. How to upload is in [release.md](release.md).

## Texts

| Field | Longest | Text |
|---|---|---|
| Name (both) | 30 | FlutterClaw: AI agents |
| Subtitle (App Store) | 30 | They live on your phone |
| Short description (Play) | 80 | AI agents that live on your phone, use its tools and ask before they act. |
| Keywords (App Store) | 100 | whatsapp,telegram,assistant,chat,automation,routines,hermes,openclaw,ollama,gpt,claude,gemini |

Description, for both stores:

```text
FlutterClaw runs AI agents on your phone. They chat, remember, search the web, look at your calendar and do work at set times, with the AI model you choose.

YOUR AGENTS, ON YOUR PHONE
Make several agents, each with a character, a memory and skills of its own. If you allow it, they use your calendar, contacts, location, health data, camera and notifications, and a browser. On Android they can also use other apps for you, while you watch, and have a Linux of their own.

THEY ASK FIRST
What costs money, is private or cannot be undone is asked first, on a card that says exactly what is going to happen: who gets the message, what changes in the file.

ROUTINES
“Every morning at eight, tell me what is on today.” Agents work at set times, or when a page changes or a message comes, and tell you the result.

YOUR MODEL
Sign in with OpenRouter or ChatGPT, use a key of Anthropic, OpenAI, Google Gemini, Mistral, xAI and others, or a model on your own computer. FlutterClaw is free. The AI provider may charge you.

ONE APP FOR ALL YOUR AGENTS
Connect your Hermes Agent and OpenClaw servers and see their chats beside those of the phone. Their apps can also connect to your phone.

MESSENGERS
Talk to your agents from WhatsApp, Telegram, Signal, Discord or Slack. Somebody new has to be let in by you.

YOUR PHONE AS A SERVER
An old phone on a charger is enough. One page shows since when it runs, what stopped it last and whether the messengers are connected, and tests it.

PRIVATE
No account with us, no server of ours, no ads and no analytics. Your chats stay on the phone and go to the AI provider you choose. You can lock the app.

FlutterClaw is open source.
```

On Google Play add this, because its rules want both in the listing. Leave it out for the App Store.

```text
To use other apps, FlutterClaw uses the accessibility service of Android. You turn it on yourself and allow each app by name. What is on the screen of these apps goes to the AI provider you have chosen, while an agent works there.
A routine can start when you arrive at or leave a place. For that, FlutterClaw uses your location also when the app is closed.
```

What’s new in 2.0.0 (Play takes 500 characters):

```text
FlutterClaw is new from the ground up. Your agents, chats, accounts and routines move in by themselves.

• WhatsApp, Telegram, Signal, Discord and Slack, also while the app is closed
• A page that shows how your phone does as a server
• Cards that say exactly what an agent is about to do
• All your Hermes and OpenClaw servers in one app
• Live calls, widgets and shortcuts
• Routines that wait for a page, a message or a place
• Backups, a lock for the app, and no analytics
```

For the App Store write “also while the phone is locked” instead of “also while the
app is closed”, because an iPhone that was swiped away does not answer. The description of the App Store must not
name Android, so leave out the sentence about it.

- **Category:** Productivity.
- **Privacy policy:** <https://github.com/flutterclaw/flutterclaw/blob/master/docs/privacy.md>
- **Website:** <https://flutterclaw.ai>, **support:** <https://github.com/flutterclaw/flutterclaw/issues>, contact@flutterclaw.ai

## Pictures

| For | Size | From |
|---|---|---|
| iPhone | 1206 × 2622 | the tour, on an iPhone 17 Pro |
| iPad | 2064 × 2752 | the tour, on an iPad with 13 inches |
| Android phone | 1080 × 2400 | the tour |
| Android tablet | 1920 × 1200 | the tour |
| Icon for Play | 512 × 512, at most 1 MB | `ios/Runner/Assets.xcassets/AppIcon.appiconset`, made smaller |
| Feature graphic for Play | 1024 × 500, not transparent | has to be made |

The workflow `devices` takes the pictures of a life that is made up, without any real person in them. Its iPad has 11 inches, which
Apple does not take, so make those on a Mac:

```sh
scripts/ci/ios-devices.sh build test/devices/tour_main.dart
IPAD="iPad Pro 13-inch (M5)" scripts/ci/ios-devices.sh tour light ipad
```

A chat, a card with a question, the list of chats, routines and the memory of an agent tell the most.

## Privacy

Both stores ask what the app collects, and they mean different things by it.

**App Store → App Privacy: “Data Not Collected”.** Apple calls it collecting when we, or a company whose code is in the app, can keep the
data. Neither happens: requests go from the phone to the AI company the user chose, and there is nobody else’s code in the iPhone app that
sends anything. `PrivacyInfo.xcprivacy` says the same. Explain in the review notes that people bring their own account.

**Google Play → Data safety.** Google calls everything collected that leaves the phone.

| Kind of data | Collected | Shared | Optional | For |
|---|---|---|---|---|
| Messages, other content of the user | yes | yes, with the chosen AI company | no | How the app works |
| Photos, videos, sound, files | yes | yes | yes | How the app works |
| Calendar, contacts, location, health and fitness | yes | yes | yes | How the app works |
| Installed apps, notifications and texts of other apps | yes | yes | yes | How the app works |
| Web pages that agents open | yes | yes | yes | How the app works |
| Diagnostics, identifier of the installation | yes, by ML Kit when a QR code is read | no | yes | Analytics of ML Kit |

- Encrypted on the way: **no**. Everything goes through https, except to servers and machines that the user sets up without it, and
  Google asks about all data.
- Deleting data: the user deletes everything in the app, under **Settings → Privacy → Delete everything**. There are no accounts with us.
- The app has no ads and does not read the advertising ID.

Compare the row of ML Kit with [its own page](https://developers.google.com/ml-kit/android-data-disclosure).

## Age

Answer the questions, and the stores work out the rating.

| Question | Answer |
|---|---|
| Violence, sexual content, gambling, drugs, horror made by us | none |
| Unrestricted access to the web | yes: agents open any page the user asks for |
| Answers of an AI, or a chatbot | yes. What they say is up to the model that the user chose, and an answer can be reported |
| People can write to each other | yes, through the messengers that the user connects |
| Content of users is shown to others | no |
| Health or medical topics | yes: agents answer questions about the health data of the phone. The app gives no diagnosis |
| Location is shared with other people | no |
| Buying things in the app, ads | no |

The audience is adults: most AI companies ask for an age of 13 to 18 years. Do not choose an age group of children.

## Notes for the reviewers

Both stores want to try the app, and it does nothing without a model. Give them a key with a small credit that you delete afterwards, and these
steps. For Apple leave out the line that begins with “On Android”:

```text
FlutterClaw has no accounts of its own. People bring an account of an AI provider.

1. Tap “Get started”, choose OpenRouter, tap “Use a key instead”, paste the key from these notes and tap “Connect”. The page says what is sent to the provider before you connect. Tap “Continue”, “Continue” once more below the name of the assistant, and “Start chatting”.
2. Write “What is on my calendar today?”. The agent asks for permission in the app, then the system asks for the calendar.
3. An answer can be reported in its menu: Report this answer.

Audio in the background is for spoken conversations (Talk), for music and podcasts that an agent plays, and for answering: the phone is the server of the user's own assistants, and people write to them from their messengers while they use other apps or the phone is locked. The page Server, under Connect, Advanced, says that it runs, and Answer all the time on the page Connect turns it off. With a Google Gemini key a conversation is a live call, which goes on while the phone is locked. Fetch and processing are for routines at set times.
Location “always” is for routines that wait until the user arrives at or leaves a place: Routines, New routine, Repeat, When something happens, You arrive somewhere. It is asked when such a routine is saved. The place stays on the phone.
The local network is used to find and reach computers of the user that run Hermes Agent or OpenClaw. Nothing there is needed to try the app.
Linux, under Connect, Advanced, is a small computer of its own inside the app, on an iPhone an emulated one. Agents run commands in it after the user has allowed them. Its files come from Alpine Linux and are checked against a checksum. It cannot reach other apps.
On Android: Settings, What agents can use, Use other apps turns on the accessibility service and has a test.
Pages without https are allowed only in the browser of the agents, which opens any page the user asks for.
```
