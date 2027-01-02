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
| Your messages, pictures and files, and what an agent reads or finds out while it works for you | The AI provider you chose, or your own model server. Nobody if you chose Apple Intelligence, Gemini Nano or a model that you downloaded, which answer on the phone | Each time an agent works |
| Voice notes and recordings | The first company you connected that can write them down, or what you chose under **Settings, AI account, Pictures and voice notes**. With **Only this phone** they stay here | When one comes with a message and the model cannot hear |
| The description of a picture, and pictures to change | The first company you connected that makes pictures, or the one you chose there | When an agent makes a picture |
| Search words, and the language and the country your phone is set to | The search service: DuckDuckGo, or the one you set. With **Automatic**, and if you turned on **Let DuckDuckGo step in**, DuckDuckGo gets them too when Brave or Tavily does not work. Words for your own server go nowhere else | When an agent searches the web |
| The address of your connection, the language and the country your phone is set to, and all that stands in the web address, as with any browser | Web pages an agent opens | When an agent reads the web |
| The address of your connection, and the language and the country your phone is set to | Web pages that a routine watches | As often as you chose for that routine, also while nobody uses the phone |
| Messages of an agent | WhatsApp, Telegram, Signal, Discord or Slack | If you connect one of them |
| Chats and answers | Your own Hermes and OpenClaw machines | If you connect them |
| What you allowed a machine to use, such as your calendar | That machine and the AI provider it uses | If you lend the phone to it, for each ability |
| Chats, agents, files and routines of this phone | The programs and devices you let in under **Connect, Advanced, Who has access** | While they are connected. There you see who has access, and can end it |
| What you say | The speech recognition of your phone. Apple or Google may process it on their servers | When you dictate, or talk without a live call. With **Settings, Voice, Recognize speech with TinyASR** the app does it itself, and the sound does not leave the phone |
| The address of your connection, and which language you need | Hugging Face, which has the files of TinyASR | Once, when you turn TinyASR on, and again when you download another language |
| The address of your connection, and which model you want | Hugging Face, which has the models you can download | When you download a model to the phone |
| The sound of your voice, and what the agent answers | The AI provider that holds the call, such as Google. By itself only the one the agent uses anyway; **Settings, Voice, Live calls** chooses another one or turns it off, and the phone does it then | In a live call, from its beginning to its end, unless you mute it. The app keeps the words in the chat and not the sound |
| What a tool of a connected service needs | That service | If you connect it and an agent uses it |
| What a program in Linux sends | Where that program connects | When an agent runs it |

A linked device of WhatsApp gets all messages of the number. With **My own number** the app throws away what people and groups write
whom you have not added, before an agent, the storage or a log sees it. What people write whom you have added goes to your agent and the AI provider it
uses, so tell them. With **A number for the agent** it keeps what people write whom you have let in, and
the request of somebody new.

These companies handle your data by their own terms. Read those of the company whose model you use: it sees the most. A free model has
a price of another kind: whoever runs it may use what you write. Models with “contributor” in their name are made for that, and the app asks before you use one. The free plan of Google Gemini is such a case, also for what you say in a live
call.

The app also fetches the public list of models from models.dev, skills from clawhub.ai or GitHub when you look for one (with your token, if you
entered one for ClawHub), the public list of harmful skills from nousresearch.com when you want one from GitHub, and, when you install Linux, the system and its programs from alpinelinux.org. When WhatsApp says that the app is too old for it,
the app looks up the present version at web.whatsapp.com. These requests say nothing about you except the address of your
connection. On Android, the code that reads QR codes comes from Google (ML Kit) and may send figures about its own performance to
Google, never the pictures.

Nobody can reach your phone until you choose **Same Wi-Fi or VPN**. From then on the phone tells its name to others in the network, and
whoever connects learns the version of the app and which model answers, but nothing else before you let them in. In a Wi-Fi network the
connection is not encrypted, so others there could read what is sent. A VPN such as Tailscale prevents that.

## What an agent may see

Calendar, contacts, reminders, location, photos, camera, microphone, health data, notifications and the screen are each used only
after you allowed it in the system's question. Even then, what is private, costs money or cannot be undone is asked for in the app,
with what exactly is going to happen. You can take back every permission, in the app and in the settings of the system.

Health data is read only when you ask for something that needs it, to answer that. It goes to the model that answers you, and to one
of your Hermes machines if you lend it the values that you choose. The answer is part of the chat: when you ask from a messenger or from
another device, it goes there. Nobody else gets it. It is never used for advertising and never sold.

On Android it can be steps, distance, exercise, heart rate, sleep, burned energy, oxygen saturation and weight, and the app only reads
them. On an iPhone it can also be other measurements, such as height, blood pressure, blood sugar, breathing and what you ate and drank,
and an agent can add an entry, such as your weight, when you ask for it.

Where you are is used all the time only for routines that wait for a place, and only if you make one: the system tells the app when
you come or go. The places stay on the phone. The model learns that you arrived or left and the name you gave the place, when the
routine runs.

On Android agents can use other apps for you, once you have turned on the accessibility service of FlutterClaw in the settings of the
phone. An agent then sees the texts and pictures of the apps that you allow it, while it works there, and they go to the AI provider
like the rest of the chat. It gets a banking or password app only if you allow that app by name, and then sees what is on the screen there. What
is in a field for a password stays hidden. The notifications of other apps are read only if you
have turned that on in the settings too, and which apps are on the phone only when an agent needs one of them. Nothing of this is kept
outside of the chat.

## People who write to your agents

If you connect a messenger, others can write to your agent once you let them in. Their messages are stored on your phone and go to
the model like your own. Tell them. When an agent is asked something in a thread of Discord or Slack, what the people who may write
to it have written there before goes to the model as well, once.

## Your email

If you add an email account, the phone connects to your mail service directly and encrypted, and the password stays in the Keychain or
Keystore. For an address that the app does not know, it asks the domain of the address for its servers, and nobody else. Agents read
only what a task needs. What they read is part of the chat and goes to the model. No copy of your mailbox is kept. Before something is
sent, you see it, unless you have allowed it for these people.

## Deleting

You can delete chats, agents, files, accounts and machines, and everything at once under **Settings, Privacy, Delete everything**. A
chat is gone at once; a copy of the files that came with it stays among the files of the agent for 30 days, where you can delete it
yourself. Agents, skills and files that you delete stay in the trash for 30 days, unless you empty it under **Settings, Storage and
backup**. What a file said before an agent changed it stays there as long, at most 20 versions of each file.

Your agents share one browser, which keeps what you sign in to there, as any browser does. **Settings, Privacy, Sign out of all
websites** empties it. An agent can save your sign-ins under a name, for example for a second account. They stay on this phone,
encrypted, and are in no backup. The same button deletes them.

Delete everything before you remove the app from an iPhone: iOS keeps the Keychain of an app that is gone. What was sent to a company
before is deleted by the rules of that company.

## Changes and questions

If an answer is offensive or harmful, **Report this answer** in its menu writes a mail to us with the answer and the name of the
model. You see all of it, and nothing is sent before you send the mail.

Changes of this page are recorded in the [history of the file](https://github.com/flutterclaw/flutterclaw/commits/master/docs/privacy.md).
Questions: contact@flutterclaw.ai
