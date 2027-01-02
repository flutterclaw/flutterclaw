# Messengers

At the end, you write to your agent from WhatsApp, Telegram, Signal, Discord or Slack. Only people you accept get an answer,
unless you choose otherwise.

Open **Connect**, choose one under **Messengers**, follow its steps and tap **Connect**. Those not listed there are
behind **Other messengers**, or **Connect a messenger** once one is connected. Tokens stay in
the keychain. If the messenger cannot be reached at that moment, **Save and connect later** keeps what you typed, and the
phone goes on trying by itself.

## WhatsApp

The phone becomes a linked device of a WhatsApp number, like WhatsApp Web.

**WhatsApp does not allow unofficial programs like this one, and it may block a number that uses one**, above all one
that writes to many strangers. Don’t link a number you can’t do without.

1. Choose whose number it is.

   | Choice | Who gets an answer |
   |---|---|
   | **My own number** | You, in your chat with yourself, and the people and groups you add. What others write never reaches the agent, and they notice nothing |
   | **A number for the agent** | People who write to that number, after you let them. Take a second SIM card for example |

2. Enter the number with `+` and the country code, and tap **Get a code**.
3. Tap **Copy the code and open WhatsApp**. There, open **Linked devices**, tap **Link a device**, then **Link with
   phone number instead**, and enter the code. Come back to FlutterClaw.

If WhatsApp is on another phone, choose that below the number and scan the QR code with it instead.

### With your own number

Your chat with yourself always works, and only there can you allow what the agent asks for. To have the agent answer others
as well, tap **Add a person** on the page of WhatsApp and enter the phone number with `+` and the country code. When that
person writes to you, the agent answers in your chat with them. **Add a group** shows the groups you are in. There the
agent answers when somebody mentions you or replies to you, and in all other groups it does nothing.

- What you write to people yourself is never a task. If you answer somebody while the agent still works on it, its answer
  is not sent.
- The name of the agent stands above its answers, because WhatsApp shows them as yours. You can turn that off.
- Your agent can also write to anybody for you: “Write to Ana that I am late”. It looks for the number in the contacts of the
  phone, and a card shows you the person and the text before anything is sent. If the number is not on WhatsApp, the
  agent hears it.
- **Ask me about new people** tells everybody who writes to you for the first time that you have to accept them, also
  friends and family. So the page begins with **Only people on the list**.

### Linking

With your own number you are known at once. With a number for the agent, you are not known at first: write to it from your own phone and tap **This
is me**.

**Unlink this phone** ends the connection, and so does removing the device in WhatsApp. A backup or a new phone does
not take the link along. Link it again there.

If you come from version 1, WhatsApp goes on by itself. If it asks you to link again, WhatsApp no longer accepts the
old link. A phone that had already moved to version 2 is asked whether to go on with it.

## Telegram

1. In Telegram, open `@BotFather`, send `/newbot` and answer its two questions.
2. Copy the token and paste it under **Bot token**. You can paste the whole message of BotFather.
3. If another service used the bot, turn on **Use the bot only here**. That service stops getting its messages.
4. Tap **Open the bot in Telegram**, agree, and press **Start** in Telegram. Your agent greets you and knows that you are its
   owner. The link works once and for 10 minutes. Do not give it to anybody: whoever starts the bot with it becomes the
   owner. If you use Telegram on another device, write any message to the bot there and tap **This is me** in FlutterClaw.

In a group, a Telegram bot sees only commands, replies and mentions. If you turn **Only when mentioned** off, also
send `/setprivacy` to BotFather, disable privacy for the bot, and add the bot to the group again.

## Discord

1. In the [developer portal](https://discord.com/developers/applications), press **New Application** and open
   **Bot**.
2. Still under **Bot**, turn on **Message Content Intent**. Without it your agent cannot read what people write.
3. Press **Reset Token**, copy the token and paste it under **Bot token**. Discord shows it once.
4. Tap **Add to a server** and choose a server. The bot asks to see channels, write in channels and threads,
   attach files and read the message history.

## Slack

1. In FlutterClaw, tap **Copy the manifest**.
2. At [api.slack.com/apps](https://api.slack.com/apps), press **Create New App**, choose **From a manifest** and
   paste it. The manifest sets every permission, the events, Socket Mode and the `/claw` command.
3. Install the app in your workspace. Copy the **Bot User OAuth Token** under **OAuth & Permissions**. It starts
   with `xoxb-`.
4. Under **Basic Information**, create an app-level token with the scope `connections:write`. It starts with
   `xapp-`.
5. Type `/invite @FlutterClaw` in each channel where the agent should answer.

## Signal

Signal has no bots. You need a computer that runs
[signal-cli-rest-api](https://github.com/bbernhard/signal-cli-rest-api), with a number registered or linked there.

1. Run the server in `normal` or `native` mode. In `json-rpc` mode, messages that arrive while the phone is offline
   are lost.
2. Under **Server**, enter its address, for example `http://192.168.1.20:8080`. Outside your own network, use
   `https`: without it, others could read your messages on the way.
3. Under **Number**, enter the number with `+` and the country code. With your own number, write to
   **Note to Self**.
4. **Sign-in** (`user:password`) is only for a proxy in front of the server that asks for one.

## Who may write

A stranger gets a short reply with a code, and your phone shows a request in the **Inbox**, a button on the page **Chats**.

- **Let them write** accepts the person. Ask for the code if you are not sure who it is.
- **Not this person** turns them down. Strangers are not answered again for 30 days.
- **This is me**, on the page of the messenger, makes the account an owner. Owners may always write, and in a
  direct chat they can answer approvals: with the buttons, or with a plain "yes" or "no" in the language of the app or in English.
  Yes allows it once, `/approve always` from now on. On WhatsApp, Telegram and Signal a 👍 or 👎 on the question does the same as
  yes or no, and other reactions do nothing. When several questions wait, answer the message you mean, or write
  `/approve` to get a list with numbers. While an agent uses a messenger on your phone, only `/approve` with the number that
  stands in the question counts, and while it uses a browser there, only the app can allow something.

On Telegram, the button **Open the bot in Telegram** does the same, and there is no code to compare.

Make yourself an owner first. Approvals that others cause are never shown to them.

On the page of the messenger, under **Who may write**, choose what happens to new people.

| Choice | What happens to a new person |
|---|---|
| **Ask me about new people** | They wait until you let them write |
| **Only people on the list** | They get no answer |
| **Everybody** | They get an answer |
| **No direct messages** | Nobody is answered in direct chats, not even you. Your chat with yourself on WhatsApp still works |

With **Everybody**, whoever writes costs you what your AI provider charges. People you have not added can chat with the agent
and have it look things up on the web. They get none of its memory, your files or your phone, they cannot approve
anything, and their messages start no routine. What you write in the personality and the instructions of the agent holds for
them too, so keep private things out of there.

After 60 messages from one person within an hour, which is more than a person writes, the agent is silent in that chat for
6 hours, and a notification tells you. In a group it is 120 messages from one person, and only that person gets no answer.
Otherwise two agents could answer each other for ever. This holds for people you have added as well, and never for you.

**Who answers** chooses the agent. Whoever may write can give it tasks, so accept only people you trust with it.

People need not write first. **Add yourself** and **Add a person** take the id that the messenger uses, and say where
to find it:

| Messenger | Person | Group |
|---|---|---|
| Telegram | The number of the account, not the @username | The link of a message in a private group, or the number that begins with a minus |
| Discord | The user ID | The link or the ID of the channel |
| Slack | The member ID, such as `U012AB3CD` | The link or the ID of the channel |
| WhatsApp | The phone number with `+` and the country code | Nothing: you choose it from the groups the number is in |
| Signal | The phone number with `+` and the country code | The id that begins with `group.`, from your server |

If you come from version 1, the people you had let in may still write. The app asks once which of them is you. If everybody could
write to your agent there, it names those who did: tap yourself, and your conversation goes on. If it was only you, it does so by
itself. On Discord and Slack it first needs a message from you.

## Groups

For others in a group your agent only talks, searches the web and reads pages. When you write there with your own account, it can
do what it does in your direct chat. What needs your permission it asks you in the app and in your direct chat, never in the
group. Everybody in the group reads its answers, so ask for private things in your direct chat.

Add the bot to a group and mention it. You and the people who may write to your agent get an answer. When somebody else
mentions it, you are asked: in **Inbox**, choose **Let the group write**, or use **Add a group** on the page
of the messenger. Everybody in the group may then write, and the agent answers when somebody mentions it, replies to it or says its
name: "Molty, when is dinner?" With your own WhatsApp number only **Add a group** counts, because a mention of you is usually
meant for you. Nobody can mention your agent there, so you and the others call it by its name. It answers every message once
you turn **Only when mentioned** off for this group.

Tap the group on the page of the messenger to change that: turn it off and on, let it answer every message, choose
another agent for this group, or let only some people write.

On Discord and Slack a thread is a conversation of its own. When your agent begins to talk in one, it reads once what stands there
already: the first message and the latest ones, up to 30. Messages of people who may not write to it are left out.
Whoever it answered last in a thread goes on without mentioning it, until they mention or answer somebody else. Everybody else
mentions it once. When such a message was not meant for it, your agent can stay silent.

In a channel of Slack your agent answers in a thread below your message, and each question there is a conversation of its own. It knows
what was said in the channel just before. With **Only when mentioned** off, it answers in the channel itself, and the channel is one conversation.

## Write in a chat yourself

Open the chat in the app and write. The line above the message field says who gets the answer:

- **Answer only here**: nothing leaves the app. Use it to ask your agent about the chat.
- **Answer also to Ana on WhatsApp**: the answer of your agent is sent to the chat. Your own message is not.

It begins with **Answer only here**, and the app remembers your choice for each chat. If the messenger does not
have the answer, a line below it says why.

## Commands in a chat

In a direct chat, `/help` lists the commands. `/new` starts a new conversation and `/stop` stops an answer. Some commands,
such as `/memory` and `/cron`, work only in the app. `/whoami` says whether the agent takes you for the owner. In a
group everybody has `/stop`, and you also have `/new`, `/compress`, `/help` and your skills.

Slack knows only `/claw`, so write the command behind it: `/claw new`, `/claw doctor`, `/claw sh ls`. Anything else is a question to your
agent, such as `/claw stop smoking tips`. If it takes a sentence for a command or the other way round, put a slash before the word:
`/claw /title My trip to Rome`. In a thread Slack takes no slash, so begin with an exclamation mark there, as in `!stop` or `!new`.
In a channel, Slack shows what you write behind `/claw` to nobody else. What the app answers to a command only you see. What your agent
answers to a question everybody sees, without the question: mention it instead, and ask for private things in your direct chat.

## While the agent works

You can correct your agent. What you write to it directly while it works for you, it reads before its next step. What it
does at that moment it still finishes, and when it is already writing its answer, yours gets the next one. A message that is only the word **stop**, in
English or the language of the app, ends its work like `/stop`.

Photos, files, voice notes, forwarded messages and replies to a certain message wait until it is done, and so does what
you write after them, or while it waits for your permission. It answers all of that together. Write `/queue` and your
text when something should wait on purpose. In a group everything waits, and `/stop` is the way to stop it.

In Telegram you can also change a message instead of writing another one: your agent takes up the new words and knows the old ones.
This works for the last message you wrote to it, for 15 minutes, or longer while it still works for you. In a group the
message has to address it. A changed message never counts as your answer to a question, and a command never runs again. In
other messengers, write what should be different.

Work that goes on beside the chat, by a helper or after `/bg` and a task, asks you in the chat you gave it from and names its task.
Answer with a button, with `/approve` or `/deny`, or as a reply to that message, because anything else you write is for the chat.
Slack does not tell the app which message you reply to: answer a question without buttons in the app there.

Your message gets an 👀 as soon as the agent has taken it on. What the agent writes before it uses a tool stays in the
chat, without a sound, so that a long task can be followed. **Show what it is doing** on the page of the messenger turns
both off. On WhatsApp other people get the 👀 only with **Show what it has read**.

When you write to your agent directly, it can also react to a message with another emoji, correct what it sent and delete it for everybody.
Ask it to, or tell it when it should. From other chats it asks you first, as for a message. For other people it does none of this. It can never correct or delete what
others wrote. The messengers have limits:

| Messenger | Reactions | Correct | Delete |
|---|---|---|---|
| WhatsApp | Any emoji | For 15 minutes | For 48 hours |
| Telegram | The ones Telegram gives to bots; the agent takes the nearest | Yes | For 48 hours |
| Discord | Any emoji | Yes | Yes |
| Slack | Emoji that Slack has a name for, also your own | As your workspace allows | As your workspace allows |
| Signal | Any emoji | For 24 hours | For 24 hours |

A message with files, or one that was so long that it went out in parts, can only be deleted.

A Slack app that was created earlier may not add reactions yet. Add the `reactions:write` scope under **OAuth &
Permissions** and install the app again.

When your agent needs you on a web page, to sign in for example, it says so in the chat, and your phone shows a
notification. Open the app and tap **Open the page**. That works for five minutes, and not from the chat.

## Voice notes, files and pictures

- **Voice notes** are written down, and your agent answers what you said. An
  [account that can](models.md#pictures-and-voice-notes) does it, or else the phone, unless the model hears by itself.
  With **Answer voice notes aloud** on the page of the messenger, a voice message with the answer follows the written
  one, in the voice this phone reads with. Very long answers are only written. On WhatsApp it arrives as a voice message
  from a phone with Android 10 or later, and as a sound file that plays in the chat from others.
- **Files**: your agent reads texts, tables, PDF and Office files. A forwarded file or recording counts as something
  another person wrote, not as your order. On Slack it also reads a table that you paste into a message, up to about 4,000
  characters.
- **Tables** in an answer arrive as text in columns, because only Slack draws them. On Discord a wide one becomes a list, which
  reads better on a phone.
- **Pictures** go to the model if it can see. What your agent draws comes back as a picture.
- **Replies**: answer a picture, a recording or a file with a question, such as "What does it say?", and your agent looks at it, no
  matter who sent it. In a group it only knows the names of files until somebody does that. On Signal this works for messages that
  arrived since the app was started, and on Slack you have to send the file again.

## In the background

- **Android**: with a messenger connected, the app stays connected in the background, also after the phone was
  restarted and unlocked once, and shows a notification. If the app has to be allowed to run in the background, the page
  of the messenger says so and **Allow** asks for it. If somebody pressed **Stop** in the notification, open **Connect**
  and tap **Your agents have stopped**, or open the app again.
- **iOS**: with a messenger connected, the app also answers while you use other apps or the phone is locked, and the lock screen
  shows that. During a telephone call it waits, and goes on after it. When iOS needs the memory, after a restart, and when
  you swipe the app away it is over: open FlutterClaw once, and what arrived meanwhile is answered. **Server mode**, under
  **Connect**, **Advanced**, keeps the app open on an iPhone or iPad that stays on a charger, so that iOS leaves it alone.
- **Both**: **Answer all the time** on the page **Connect**, and **Only while charging** under **Advanced** there, decide whether it does this.

What arrives together after the phone was away is answered together. In a direct chat your agent knows when each message was written,
so "in 20 minutes" counts from then.

## What goes wrong

| What you see | What to do |
|---|---|
| The agent did not write to somebody from your WhatsApp number | It may write to people you have added. For all others it needs your **Allow** on the card, each time or for good |
| **Needs attention** on a messenger | Open it. It shows what the service said. Usually the token is wrong or revoked |
| WhatsApp says that this phone is not linked any more | Tap **Link again**. Somebody removed the device, or WhatsApp did. A notification tells you once |
| WhatsApp has blocked the number | Open WhatsApp on the phone with that number and ask for a review |
| The code of WhatsApp ran out | Tap **Get a new code**. Each one works for a short time |
| The bot never answers you | Accept yourself in **Inbox**, and check **Answer messages** is on |
| An old message got no answer | Messages that waited more than 24 hours (groups: 1 hour) are skipped |
| Messages are missing after the app was closed | On Discord and Slack the agent looks into the chats, channels and threads where somebody wrote to it last, and nowhere else: write again in a new chat or a new thread. Taps on buttons are lost. Signal in `json-rpc` mode does not keep messages for you |
| No request for a new person | Three can wait at a time. Answer the others first |
| The agent cannot hear a voice note | Connect an account that writes them down, see above |
| A large file is not read | The limit is 25 MB. Telegram gives an agent at most 20 MB. On mobile data it is 5 MB in groups, for people you have not let in and for videos that the model cannot watch, and with Data Saver or Low Data Mode for everybody. Send the file again on Wi-Fi |
| The agent says that it cannot read this kind of message | Telegram has kinds that an agent cannot open, such as stories. Send the text or the file itself. In a private chat it says so once a day, in a group never |
