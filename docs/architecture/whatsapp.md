# WhatsApp

`fc_whatsapp` is a linked device of a WhatsApp number, like WhatsApp Web. There is no
official way for a program to be one, so the protocol is known from what others found
out, and WhatsApp may change it on any day. The package knows nothing about agents.
Whoever may write to one is decided in `fc_channels`; see [security.md](security.md)
and [runtime.md](runtime.md).

| Directory of `lib/src` | Content |
|---|---|
| `api` | What the rest of the app uses: `WhatsAppClient`, messages, why a link ended |
| `wire`, `noise`, `proto`, `crypto` | Stanzas, the encrypted connection, the messages inside, primitives |
| `connection`, `linking` | Signing in, staying connected, fetching what waited, becoming a device |
| `signal` | Sessions with devices, and the keys of groups |
| `people` | Which devices somebody has, who is in a group, what proves that people know each other |
| `messages` | Sending and receiving, receipts, asking again |
| `media` | Files, encrypted here and checked here |
| `store` | `whatsapp.db`: the link, all keys, what arrived and what was sent |

## Linking

A phone that is linked already keeps that link until the owner has confirmed the new one. Then
the new link takes its place on the disk in one transaction, and the server hears that the old
device is gone. An attempt that ends before the first sign in, for whatever reason, leaves
nothing behind: if the owner had confirmed it, WhatsApp is told that the device is not there.

## A key is used once

A key that encrypts two messages gives both away, and a state that the other side does not
have makes everything after it unreadable. So the state goes to the disk before the stanza
goes to the server. If the app ends in between, a key is lost, which the other side bears.

A message that is sent is stored with that state for 14 days, because devices may ask for it
again. Sending the same id again sends the stored message, whatever the caller says now. If
the connection ends before the server answers, the outcome is *unknown*, and only the
caller can decide to send again. The channel does so over the next connection, if there is one within a
minute (`SendAgain`): WhatsApp shows a message with the same id once.

## Whether the connection is there

A connection can die without a word: the phone slept, the router forgot it, the network is another
one. Two things find out.

- While the processor runs, a ping goes out when nothing arrived for 30 s. If nothing arrives in the 20 s
  after it, the connection has ended.
- Timers stand still while the phone sleeps. So `checkConnection()` looks at the clock that counted
  the sleep. A ping or a query that is overdue ends the connection at once. If the server was heard
  within the last 6 s all is well, and otherwise it gets one ping with 6 s to answer. An attempt to
  connect that has taken too long is given up as well.

`checkConnection()` runs after each pulse of the service, whenever the system wakes the app, and when
the network has changed; see [energy.md](energy.md#rules). It also runs before a message is sent, or
the message would go into a dead connection and its outcome would be unknown. Such a message
waits and goes out over the next connection. A dead socket is dropped without a farewell, so that the
next attempt begins while the phone is still awake. What people wrote meanwhile waits at the server, and
is answered once.

When the server says that another connection took over the link, it is mostly an old one of this phone. The
channel waits five minutes and tries again, twice. The third time in a row only the owner can go on: two phones with
the same link would otherwise push each other out for ever. Conflicts that are six hours apart are not in a row; a
connection that lived as long as the other phone waits proves nothing.

## A message that arrives

1. It is decrypted, and stored in the inbox in the same transaction as the new state.
2. The listener gets it. The messages of a chat come one after the other; chats do not wait
   for each other.
3. When the listener is done, the entry is deleted and the server gets the receipt.

If the app ends after the first step, the entry is handed over at the next start, and the
server brings the message again, which is then recognized as a duplicate. An entry that is
damaged is deleted and holds back none of the others. If the listener
fails, no receipt goes out. The server brings what waited in batches of 100 and the next
batch is only asked for when the last one is done, so a week without a connection does not
fill the memory.

Status updates, channels, bots of WhatsApp and calls are confirmed and dropped before
anything is decrypted. Somebody else who claims to be another device of the owner is dropped
too, and so is what the owner writes to a kind of chat that has no address here: it must not be
taken for a note to themselves.

A photo in HD comes twice: the usual picture, and later a copy that names it. The copy is confirmed and dropped when a message
with a file and that id was handed over. The last 1,000 of these ids are kept (`with_file`), written in the transaction that stores the
message. Without the first picture the copy is the message. The same goes for videos, other formats and previews. What is only a
part of another message, such as the picture of a poll option or the cover of an event, is never a message. The pictures of an
album are.

The channel drops what another agent of this app writes into the chat with oneself: the old and
the new phone of somebody, both linked to their number, would answer each other for ever. The
random bytes that each message has (`messageSecret`) carry a mark for this, only in that chat.
They are encrypted with the text, so the server cannot see it. Programs that are not ours have no
such mark.

The receipt says that a message arrived on an inactive device. This device never says that it
is available, because the phone of the owner would stop to ring. It says once in each connection
that it is *unavailable*, together with the name of the owner: without that some people see no name
next to what the agent writes. The name comes with the messages that the owner writes on the phone.
Whether people hear that something was read depends on the privacy settings of the account as well.
A message that the agent takes on gets a reaction with eyes. The reaction says that the message was read, so it is left out
where `read_receipts` is off, except in the chat with oneself, where it tells nobody anything.

Of the reactions of others only a new one on a message that this device sent reaches the channel, as `WaMessage.reaction`. The core
takes a thumb up or down on an open question as yes or no, through the same function as the typed word, and drops everything else:
a reaction never starts a turn.

An agent can put a reaction of its own on a message, and correct and delete what it sent. These
are messages of the protocol that name another one, written by `edit`, `revoke` and `react` of
`WhatsAppClient`. The apps ignore a correction after 15 minutes and a deletion after two days
without a word, so the adapter refuses them then, and so it does with a reaction that is not one emoji. With the number of the owner all of this goes
to other chats only after the owner has agreed to it, like a message to somebody who is not let in; see
[security.md](security.md#channels).

The inbox and the messages that were sent are encrypted on the disk like the keys. What a reply
quotes is only kept in memory, for the last 400 messages.

A reply repeats the message it answers, with the address and the key of its file, so that file can be loaded as long as the server has it.
Where the reply leaves it out, it comes from those 400 messages, if it was in the same chat. They also say whether somebody
wrote a message themselves, because clients leave the sign of a forwarded message out of a quote.

## Addresses

People have a number and a second id without it, the LID, and a stanza may name them either
way. The store learns pairs from stanzas, device lists and groups. Sessions always belong to the
LID when it is known, so that there is one with each device. The rest of the app gets the
number when it is known, and the other name as an alias.

Argentina, Mexico and Brazil mark mobile numbers with a digit that people write or leave out, and an account
has only one of both forms. So the other one is an alias as well (`otherFormOfNumber`), and a message for which WhatsApp finds
no account under one goes to the other.

## Sending

Each device of the other side and each other device of the owner gets its own copy, in groups
only the key of the group. The hash of all devices that the server has comes with its answer. If it is
another one, the list of devices or members is forgotten and asked for again with the next
message. If the server still says the same after that, it is not asked for once more, or each
message would cost these questions. Otherwise a list of devices is good for an hour and a group
for a day, and a notification ends both at once.

When somebody leaves a group, its key is made anew before the next message.

An account gives people it writes to a token once a week, and shows the one it got from them.
Without one the server may refuse a first message (463). This is `notAllowed`: the owner
has to write to that person once with WhatsApp itself.

## What cannot be read

| | Limit |
|---|---|
| We ask for a message again | 5 times, and not after 14 days. From the second time on, or without a session, with new keys |
| Somebody asks us | 5 times for each message and device, at most 100 messages at once, and only a device of somebody the message was for |

Anything else that somebody asks for is not answered, and changes no session.

## Files

A file is fetched only over HTTPS from `*.whatsapp.net`, also after a redirect. It is
decrypted while it streams, and never gets longer than the sender said, or than 100 MB
if they did not say. The hash and the MAC are only known at its end: whoever reads the stream
may use the file when the stream ends without an error, and not before.

Files that are sent are encrypted before they leave the phone, with a key of their own.
Ogg Opus goes as a voice message, and MP3 and AAC as a sound that plays in the chat. Spoken answers
are Opus on Android 10 and later. Older ones and iOS cannot write such files, so there they are sounds.

## What is missing

- What people edit or delete is not followed.
- A file that WhatsApp has deleted is gone. The phone of the sender is not asked for it.
- The *reporting token*, with which people can prove to WhatsApp what they report, is not
  sent. The sources disagree about how it is made, and Baileys leaves it out of most messages
  because it makes it of the padded bytes. Messages without one arrive.
- What an official client sends besides messages: questions about experiments and blocked people,
  numbers for statistics, and the index that lets a video start before it is complete.
- Calls, status updates, channels and communities.

## Tests

`FakeWhatsAppServer` in `testing.dart` speaks the protocol, with phones that link and
encrypt. Several real clients can talk to each other through it, and
`fc_daemon/test/whatsapp_end_to_end_test.dart` runs a whole agent behind one, also through a sleep
in which the connection died. `test/boot/messenger_test.dart` of the app follows a pulse, another
network, a restart and a removed link from the system down to a `FakeWhatsApp`.

The fake was written from the same knowledge as the client, so it cannot notice where both are
wrong. Three things look past it:

- `test/vectors` and `test/conformance/functions.json` hold bytes that Baileys made from fixed
  input: stanzas, messages, link codes, sign in, files.
- `test/conformance/exchange.json` holds what Baileys itself sends in some twenty situations, from linking
  to a lost key of a group. `exchange_test.dart` puts our client into the same situations and
  compares the stanzas. Each difference that is meant has its reason there.
- `dart run tool/reach.dart` goes to the real server with new keys, checks who it is, and waits for
  the first picture to scan. It needs no account and links nothing. Run it rarely.

What only a real number can show is in [device-checks.md](../device-checks.md).

For a new version of Baileys, make both files again. Install it with `npm install --ignore-scripts` in a
directory of its own, and keep it off the network while it runs, for example with `unshare -n`
and the loopback device switched on. `UPSTREAM` is the `file://` address of its `lib` directory, with
a slash at the end:

```bash
cd packages/fc_whatsapp
node test/conformance/upstream/functions.mjs test/conformance/functions.json
dart run test/conformance/upstream/record.dart test/conformance/exchange.json
```

`record.dart` lets Baileys, our client and the phones of the fake talk to each other, and fails if one
of them does not understand another.
