# Privacy

FlutterClaw is a program on your phone. There is no FlutterClaw account and no server of ours, so we receive nothing: no chats, no
analytics, no crash reports. This page says what stays on the phone, what leaves it, and who gets it.

## What stays on your phone

Agents, chats, memory, files, routines and settings are stored in the private storage of the app. Keys and sign-ins are in the
Keychain (iOS) or protected by the Keystore (Android).

If you have turned on the backup of your phone, it contains the data of FlutterClaw like that of other apps. On Android that happens
only where the backup is encrypted with the lock of your phone, and without the pictures and files of chats. On iOS your settings for
iCloud decide how it is protected. Keys are not in it.

A backup that you make in FlutterClaw is a file, which goes where you put it. Without a password, everybody who gets it can read your
chats, and it holds no keys. With a password, all of it is encrypted, the keys too.

## What leaves your phone

| What | To whom | When |
|---|---|---|
| Your messages, pictures and files, and what an agent reads or finds out while it works for you | The AI provider you chose, or your own model server | Each time an agent works |
| Voice notes and recordings | The first company you connected that can write them down, or the one you set in `stt.provider` | When one comes with a message and the model cannot hear |
| The description of a picture, and pictures to change | The first company you connected that makes pictures, or the one you set in `image_gen.provider` | When an agent makes a picture |
| Search words | The search service: DuckDuckGo, or the one you set | When an agent searches the web |
| The address of your connection and all that stands in the web address, as with any browser | Web pages an agent opens | When an agent reads the web |
| Messages of an agent | Telegram, Signal, Discord or Slack | If you connect one of them |
| Chats and answers | Your own Hermes and OpenClaw machines | If you connect them |
| What you allowed a machine to use, such as your calendar | That machine | If you lend the phone to it, for each ability |
| What you say | The speech recognition of your phone. Apple or Google may process it on their servers | When you dictate or talk |
| What a tool of a connected service needs | That service | If you connect it and an agent uses it |

These companies handle your data by their own terms. Read those of the company whose model you use: it sees the most.

The app also fetches the public list of models from models.dev, skills from clawhub.ai when you look for one, and on Android, in the
edition with Linux, the system image from alpinelinux.org. These requests say nothing about you except the address of your
connection. On Android, the code that reads QR codes comes from Google (ML Kit) and may send figures about its own performance to
Google, never the pictures.

## What an agent may see

Calendar, contacts, reminders, location, photos, camera, microphone, health data, notifications and the screen are each used only
after you allowed it in the system's question. Even then, what is private, costs money or cannot be undone is asked for in the app,
with what exactly is going to happen. You can take back every permission, in the app and in the settings of the system.

Health data is read only when you ask for something that needs it, to answer that. It goes to the model that answers you, and to one
of your Hermes machines if you lend it the values that you choose. Nobody else gets it. It is never used for advertising and never
sold. On Android it can be steps, distance, exercise, heart rate, sleep, burned energy, oxygen saturation and weight. On an iPhone it can
also be other measurements, such as height, blood pressure, blood sugar, breathing and what you ate and drank. On an iPhone an agent can also add an entry, such as your weight, when you ask for it.
On Android the app only reads health data and cannot change it.

## People who write to your agents

If you connect a messenger, others can write to your agent once you let them in. Their messages are stored on your phone and go to
the model like your own. Tell them.

## Deleting

You can delete single messages, chats, agents, accounts and machines, and everything at once under **Settings, Privacy, Delete
everything**. Do that before you remove the app from an iPhone: iOS keeps the Keychain of an app that is gone. What was sent to a
company before is deleted by the rules of that company.

## Changes and questions

If an answer is offensive or harmful, **Report this answer** in its menu writes a mail to us with the answer and the name of the
model. You see all of it, and nothing is sent before you send the mail.

Changes of this page are recorded in the [history of the file](https://github.com/flutterclaw/flutterclaw/commits/master/docs/privacy.md).
Questions: contact@flutterclaw.ai
