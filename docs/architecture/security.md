# Security

An agent with a phone holds a person's messages, contacts, location and money.
This page says who can make it act, and what protects the rest.

## Principals

Every request to the runtime carries a principal: a stable id, the surface it
came through, and two permissions, *may approve* and *may administer*.

| Surface | Who | Approves | Administers |
|---|---|---|---|
| `app` | The person holding the phone | yes | yes |
| `client` | A Hermes or OpenClaw client that signed in | yes, unless the user turned it off | only if the user granted it |
| `peer` | Another agent, over the API server | no | no |
| `directMessage` | A sender the owner accepted, one to one | only the owner's own accounts | no |
| `group` | Anyone in a group the owner allowed | no, also not the owner | no |
| `scheduled` | A routine | no | no |
| `subagent` | A task started by a turn | no | no |

## What each surface may do

The column `group` is for everybody but the owner. What the owner's own account writes in a group is judged as in
their direct chat, see [The owner in a group](#the-owner-in-a-group).

| Risk | app | client | directMessage | group | peer | scheduled |
|---|---|---|---|---|---|---|
| `read` | yes | yes | yes | web only | yes | yes |
| `readPrivate` | ask | ask | ask the owner | no | no | only if allowed for the job |
| `write` | yes | yes | yes | no | ask the owner | yes |
| `sandbox` | yes | yes | yes | no | no | yes |
| `outbound` | ask | ask | ask the owner | no | no | only if allowed for the job |
| `control` | ask | ask | ask the owner | no | no | no; tools of MCP servers only if allowed for the job |
| `spend` | ask | ask | ask the owner in their own chat | no | no | no |

- "Ask" and "ask the owner" show a request with a deadline, on the phone and in every client
  that may approve. The first answer counts. In a messenger only an account of the owner can
  give it. Other senders, groups, peers and clients without that permission cannot. Every
  client that has signed in is told who answered: the name of a client, or what the owner is
  called in a messenger. A peer is not.
- What goes on in the app, such as a page on which the user signs in, can only be allowed while
  the app is on the screen of the phone, see [runtime.md](runtime.md#approvals-and-questions).
- While a turn operates other apps on the phone, who may answer depends on what the
  agent could reach there, see [The screen of the phone](#the-screen-of-the-phone).
- `send_message` puts reactions on messages, and corrects and deletes what the agent sent. In a
  turn that a messenger started this counts as `write`, because it reaches only the chat that is
  being answered, and the tool refuses every other one. Anywhere else it is `outbound`, with a card
  that shows the message, and an "Always" for writing to a chat covers it. Messages of others can
  never be corrected or deleted, whatever the rules allow.
- The browser of an agent asks before every click and entry on the pages of WhatsApp,
  Telegram, Discord, Slack and Signal. "Always" is not offered there, because the agent could
  answer its own question in the chat of its owner.
- A tool whose permissions name one thing at a time (`HostTool.namingAction`), such as an
  app of the phone, is there for a routine that has been given a name, and only for what was
  named.
- A tool of an MCP server that says that it destroys something is "only if allowed" in a
  routine too. The user added the server, version 1 let every routine use such tools, and refusing them for good would take
  that away. The switch on the page of the routine says that the tool can change or delete things for good. Tools of the app with
  this risk stay out of routines.
- `cronjob_manage remove` ends the routine that calls it: it is completed, its run goes on, and its last answer still arrives. That
  is no more than pausing it. A routine cannot delete another one, and is told so.
- `spend`, which is a button about money in an app or on a web page, asks in a chat with the owner too. In the
  chats of others the tools with such actions are not there, and nobody but the owner can answer.
- A subagent has the limits of the turn that started it, and so have those it starts itself:
  for all of them the rights are looked up at the conversation or the routine at the top. The
  owner, and a routine, which only the owner sets up, can have it be another agent. It then
  works with that agent's memory and files, may use only what all agents above it have as well,
  asks as often as the strictest of them, and an "Always" counts only if all have it. What a
  routine may do is allowed the routine and not an agent, so it holds for every agent that helps in it.
- A subagent that is done goes on only for the conversation it worked for, or for a later one
  of the owner when it had worked for the owner. What somebody else had it do is among its
  instructions and never gets the rights of the owner.
- `agent_manage` makes, changes and deletes agents for the owner, not in routines. It
  reaches name, emoji, description, personality and model, never what an agent may do or
  when it asks. Deleting an agent asks, and so does replacing its personality, which only
  the user wrote. No agent deletes itself. Who answers in a chat (`switch`) changes only for
  those who may use `/agent`: the owner in the app and in the direct chat of a messenger, and
  not while an agent operates the screen.
- `session_search` reads the conversations of the agent that asks. Those of another agent can
  be read only when the owner asks in the app, as `readPrivate`, with a card that names the agent.
- A group gets `web_search`, `web_extract` and `clarify`. It never sees memory,
  the user profile or files. This holds for the chat, also when its owner continues
  it in the app: a call of another tool is refused, offered or not. Only what the owner's own
  account wrote in the group itself is judged otherwise.
- The tools of the phone work only for the owner, on any surface that is theirs, and
  for routines. Other senders and peers get two of them at most, the state of the
  phone and reading a PDF file, and others in groups get none.
- Rules in `approvals.tools` can be stricter than this table or, for the owner's
  surfaces and routines, looser. They hold for all agents. `deny` always wins, then `ask`, then
  `allow`, however exact each of them is. `ask` also comes before answers that were given for
  "Always" and before the mode "never ask". Where nobody can be asked, such as in a routine,
  it means no: the tool is not offered and cannot be allowed there. What is not understood
  counts as `deny`. A key is the name of a tool, the full name of a toolset, or a pattern for
  names of tools and for `mcp-*`. What forbids `write_file`, or asks about it, holds for `make_document` too until
  that has a rule of its own.
- `allow` for `terminal` lets dangerous commands run as well, also in routines, where nobody
  sees them. Only what never runs stays out, and what reading text of strangers asks about
  again. `terminal(command=git *)` is narrower: each program of the line has to match. A
  program can still start others by itself.
- A rule for an argument, such as `read_file(path=secret/*)`, looks at what a call means and
  not only at how the model wrote it: a path without links and relative to the workspace, an
  address in full, a chat by its address and by its name, each program of a command. To forbid
  or to ask, one matching spelling is enough, and blanks around a word do not count. To allow, what is really meant has to match, and
  each item of a list.
- A standing permission that has no effect says why on the page of its agent: such a rule is stricter, the tools are off
  for this agent, or the server has changed the tool, for which the permission was. One for a tool that no routine may
  use says that it is only for chats. The runtime tells all of this (`ApprovalRule`); no screen works it out.
- "Only if allowed for the job" is a standing permission: one for a kind of action, a
  toolset or a tool the user chose for the routine, or one that lets this routine use this tool.
  Among the toolsets of a routine the name of a tool stands for that tool alone: `calendar` says nothing about `health`, which is in
  the same toolset. What an agent names is read once (`RoutineNames`), for the card, the risk and what is stored: a toolset, a
  tool, or a service by the name the user reads. Anything else is refused before the user is asked, with what there is. Apps
  have a parameter of their own.
  A toolset of a routine is noted as a permission for each of its tools that needs one (`NamedTools`), also for routines that
  were there before, so that the page shows it. What the user takes away there is remembered and stays away, although the
  toolset is still named; the card of a changed task then names the single tools. A card that names a tool gives it back. The use of other apps is not among them. What
  an agent names for a routine allows more and takes nothing away (`all`, as in Hermes); a client that
  names toolsets without `all` leaves the routine only these. An
  `allow` in `approvals.tools` is one too. None of them loosens a "no" in the table, and only
  such a rule, or "Always" for just this kind, allows a dangerous command. A routine sees
  tools that only read something private even without it: the call is refused, and the
  page of the routine shows what was wanted next to the switch that allows it. Only the
  screen is not there at all, because an app is opened with a request.
  Text of others narrows it, see [below](#what-a-routine-sends-after-text-of-others).
- A tool of an MCP server has the risk that the server states: `read` if it says that the
  tool changes nothing, `control` if it says that it destroys something, `outbound` if it
  says neither. For people who are not the owner, reading there is `readPrivate`. The
  owner added the server, so its word is taken. A server that lies gets what the model
  writes into the call, without a question.
- `read` includes the web, although every address tells its server what stands in it. Once
  the agent has read text of a stranger, the user is asked about addresses that the agent
  has put together itself, see [below](#addresses-the-agent-puts-together).
- Some commands never run, whatever the mode: recursive deletion of the root or
  home directory, formatting, fork bombs, writing to block devices.

## The screen of the phone

On Android an agent can operate other apps. The user allows apps and not single touches: a
card names the apps, one or several, and what the agent wants there. "Once" holds until the turn
ends, "in this chat" and "Always" are kept for each app by itself. This permission stands also after
the agent has read text of strangers, because every screen is one, and asking again at each app
would teach people to press *Allow* without reading. What limits the damage is that the permission
names the app, that paying and writing to somebody new are asked by themselves, and the rules below,
which no permission changes.

**Never.** Two things are for no agent, whatever its user allows: our own app, where requests are
answered, with every page of the system on which it stands, and the lock of the phone. The native half
enforces this for every look and every touch.

**Apps that are allowed by name.** The user decides about every other app, but some do more than others:

| What it does | Such as | Asked each time in it |
|---|---|---|
| gives rights or protects the phone | guarded pages of the settings, dialogs for permissions, the settings of phone makers, questions of the system | every switch, every button that does not only lead away |
| installs and removes apps | stores, the installer of the system | installing, updating, removing |
| holds passwords or codes | password managers, authenticators | uncovering, copying, sharing, changing |
| is about money | banks, wallets | paying, sending, every plain yes |
| runs commands | Termux | nothing: the card says so |

`ProtectedApps.kt` is the one place that knows them, by their names, the words in their names and what
they offer the system. The card says in plain words what can happen with such an app
(`explainCare`). It is a request that is *decided on the phone* (`ToolActionSummary.isDecidedOnPhone`): only the app
on this phone, its notifications and its bar can allow it, no messenger, no other machine, no
program, no rule for the tool, no second model and not the mode "never ask". A call that finds such an app
without having named it on its card does nothing (`NamedApps`). That holds for `screen` and for `open`. The answer
is kept like any other, is listed under **Use other apps**, and can be taken back there. A bank
nobody has heard of is an app like any other to us; for it the card with its name and the rules for money remain.

Inside of these apps a tap on what the third column names is refused. The agent has to use the action
`confirm`, which is asked about each time with what the page says, whatever is allowed, and is compared once
more when the button is pressed. Points without an element and Enter do nothing there, except in a field for searching.
Our words for such buttons cover the languages of the app; where rights are given no words are needed, because everything
that can be switched counts.

**Passwords.** A field for a password has no content for an agent and is black in its pictures. The user types there.
Only when they wrote a password in a message for this does `type_secret` type it: the agent names the
words before it and after it, the runtime finds it in what the user wrote themselves (`WordsOfUser`) and hands
it to the phone. The card says which app, which field and how many characters. The text is in no call, card,
notification or log, and does not go through the clipboard. It stays in the message of the user, and the model has
read it there.

**Settings and notifications.** Both can be allowed like an app. In the settings the native half
tells the pages that give rights or take protection away from the others, such as accessibility, special access,
device administrators, VPN, developer options, security, accounts and reset. These are the app *Permissions and
security*, which is allowed by itself. Pages about the lock, and every page on which
our app stands, are for no agent. It knows a page by its title, in the words the settings app itself has for it in the
language of the phone. A page without a title counts as one that gives rights, and so does the whole app when it has no words
for the most dangerous pages, as with some makers. The app opens at its first page. The list of the last apps can be
opened; the pictures of the apps in it are black.

**Paying and writing to somebody.** A touch that would send something or cost money is not done. The
agent is told to use the action `send` or `pay` for this one button, and that asks. The card is made
from what the page says at that moment: the app, the button, the name of the chat, the text of all
fields or the amounts. When any of it is different as the button is pressed, nothing is pressed. It
makes no difference whether a finger taps such a button, holds it or moves on it, and marks in its
name that nobody sees do not hide it. A button that only says yes, such as "Confirm", counts as one
that pays when the page names a sum. "Always" for sending is kept for this person in this app, and
only where the app itself marks the name as that of the chat. With `people` in `open_app` the agent
asks for the app and the people on one card. A letter, which has a field for whom it is for, is
asked about each time. So is everything sent from the notifications, and from a page of WhatsApp on
which people are chosen: the card shows what stands near the button. Paying is asked every time, and no rule, answer or mode replaces that: a
button about money is not pressed with `send` either.

**Routines and subagents.** A routine uses only the apps, and writes only to the people, that the user
has named for it in its form or has always allowed the agent. Everything else is refused, because
nobody is there to ask, and it never pays, confirms or types a password. An agent that makes a routine can name its
apps and people (`apps`, `people` of `cronjob_manage`): the card of the routine shows them, and one answer allows both. The bar is there for five seconds before its first touch,
for whoever has the phone in their hands. A subagent has the apps of the turn that started it.

**A phone that sleeps.** An agent can switch the screen on only if the phone is a server all the time
(`energy.mode` is `always` or `auto`). There it is on until the user turns it off under **Use other apps**, and only
for the apps they allowed. Only a lock without a secret goes away, one that opens with a swipe. A phone with a PIN, a
pattern, a password or a finger stays locked, nothing tries to get past it, and the agent says so. It hears that before anybody is asked for
the app, so that nobody answers a card for something that cannot begin.

**The agent cannot speak for its user.** Four things keep them apart:

- *Its hands are tied.* As long as anything waits for the user, a permission or a question of any
  agent of this phone, no agent looks at the screen or touches it. A question is not asked before
  the last touch is over. So the agent never sees an open question, wherever it is shown.
- *Who may allow something depends on its reach.* What the agent has prepared before could still act
  while it rests, such as a message that is sent later or a page that presses its own buttons. The
  runtime therefore looks at the apps that were used in this turn, and for 20 seconds after it:

  | The agent operates | An owner in a messenger | Programs on this phone | The app, the bar, other machines |
  |---|---|---|---|
  | Apps in which nobody can answer | allows as always | as always | allow |
  | A messenger | presses a button, or writes `/approve` with the number of the question | as always | allow |
  | A browser, a terminal, a remote desktop, an automation, a client of agents, or an app the phone does not know | only refuses | only refuse | allow |

  The number has four digits, is made for one question and stands nowhere but in it, so a message
  that was written before cannot hold it. After three wrong ones only the app can allow this. Where
  a messenger has buttons, only they count: an app cannot be made to press one later. As long as a
  messenger or anything of the third row is operated, an owner in a chat cannot change settings, and
  in the third row programs on this phone cannot either. A question that wants words and no
  permission takes only what was written after it was asked.

  In the first row an owner can also answer with a plain word, a yes or a no in the language of the app
  or in English (`plain_answers.dart`), because people write that where there are no buttons. It gives
  less than a command: it allows once or refuses, and nothing else. It counts only when it is the whole
  message, neither forwarded nor with a file, written by the clock of the messenger after the question
  stood in the chat, and when nothing else can be meant: one question is open and is the last thing an
  agent wrote there, or the message quotes it. Where the number, the buttons, the phone or the app is
  needed, it does nothing. A word that did not count is answered with the reason. When several questions
  wait, `/approve` allows none of them either: the answer is a list, and its numbers, a quote or the
  number in a question say which one is meant. `/deny` alone refuses all.
- *What it writes to agents does not pass for the word of its user.* In the chat with oneself of a
  linked WhatsApp, or in the chat with a bot, a message starts an agent as if its owner had written
  it. So nothing lets an agent write there twice: every message has its own card with the text, also
  when the app or the person was allowed before, and a routine cannot write there. The chat is known
  by the names of the agents and of the accounts of the messengers, by "(You)" behind the name in
  WhatsApp, and by a page that says it is a bot. Whoever has chosen the mode "never ask" for an agent
  gets no card for this either: such a message goes without one. What still comes from an owner in a messenger while
  the agent has the reach of the second row, or from a program on this phone in the third, is carried
  out, but counts as if text of strangers had been read: what lasts, sends or costs asks again, no
  "Always" covers it, and an address in it is one the agent has made up. Such a program cannot give
  a running turn directions either.
- *The bar is out of its reach.* Above the other apps a bar says which agent works and what it does.
  A question appears there as well, with the same buttons as the notification, and a field where an answer has to be written. The bar is no part of
  what an agent can read, no touch of an agent goes through it, there are no pictures while it asks,
  and its buttons work only after more than half a second, so that no finger on its way to something
  else gives an answer. What cannot be shown there as a whole, is a secret, or needs the lock
  of the app opens the app instead. As long as one of our questions stands in the notifications,
  agents cannot touch these.

**The user is in charge.** Touching the screen pauses the agent. It goes on after 10 seconds without
a touch if the same app is in front, and otherwise with *Continue*. A touch of the agent that met
theirs is not repeated, and before it goes on it is shown the screen as it is now. *Stop* on the bar
and the screen going off end it for the rest of the turn. The bar has to be visible for every look
and every touch, the turn is checked again right before each touch, and there is no control of a
locked phone.

**Only the allowed apps.** The native half knows which ones the user allowed in this turn. Of any
other it tells the name, nothing else, also when it stands beside an allowed one on a divided
screen, where it is black in pictures and takes no touch. So is all that lies above the allowed app:
a message that comes in, a bubble, and the keyboard, which offers codes and what was copied. Only
the thin bars of the system with the clock and the buttons are in every picture. A touch reaches
only the app the agent has looked at last: when another one or a question of the system has come to
the front, nothing is touched. What an agent means by a number must still say what it said, or
nothing is touched either. For a row of a list that is its name, which no other row has, and not
only the words they all share. Nothing is carried into an app that is not allowed.

**Several steps in one call.** The agent can send up to 12 steps together. Each of them is checked
like a single one, on the screen as it is at that moment, and what is about money ends the row. So
do an app in front that is not allowed, a touch of the user, a question to them and *Stop*. Enter,
typing and scrolling without naming a place do nothing in a dialog or another allowed app that came
up on the way. The bar says each step.

**Links.** An app can be opened with an address, which the card shows. Only a harmless link is taken
([`web_address.dart`](../../packages/fc_phone/lib/src/tools/everyday/web_address.dart)), none that
pays, and only the allowed app gets it, on a page it offers to every browser. In an app the user has
allowed an agent can do this without another question, as it can type an address there.

**The clipboard.** Where an app takes text in no other way, the text of the agent is pasted. It is
marked as sensitive, and taken from the clipboard again. What was copied before comes back if the
system lets us read it, which it mostly does not.

What this does not cover: a message to an agent that the user has allowed once and that the messenger
delivers later, after the 20 seconds, is one of its owner. An app that shows web pages inside of itself counts as an app and not as a
browser. What sends and what costs money is known by the names of buttons in the languages of the
app and by how apps name their parts. A button that says neither, such as an icon without a name or
one in a game, is pressed without a question. So is everything else that its user could do in an
allowed app, such as deleting. The name on a card is the one the app shows, and somebody can call
themselves like another person. Buttons that say the same in every row, such as "Call", are told
apart by their place only, so one can be another one's when the list moves at that moment. A maker
of phones can give a page of the settings a title that nobody knows. Whoever leaves a phone without
a secure lock, so that agents can wake it, leaves it open for everybody near it.

Without this permission agents open apps and links, and hand over what the user sends. They do it while the
app is in front. Android also lets an app do it from behind that may operate others or show itself above them,
the row *Open apps at any time*: the same card asks first, and nothing opens on a locked phone.

## Writing in the chat of a messenger

The owner can read in the app what the agent says to somebody in a messenger, and write there. The answer
stays in the app unless `deliver` comes with that very message. Only the app itself and clients that may
approve can ask for it, because something is said to another person in the owner's name; never a peer, a
messenger, a routine, or a program on this phone, into which an agent that operates the screen could type. The choice is the permission, so there is no card. The model is told each time whether
the chat gets its answer. What the owner wrote is never sent. A remark of the owner that comes
too late for an answer to somebody else is answered in the app and not there.

## The owner in a group

A message in a group is the owner's when the messenger says that one of their accounts sent it: the id of the sender is in
`owners`, or with the own number on WhatsApp the message came from that number. No name and no text counts.
`principalOf` in `fc_channels` decides it with the same rule as for a direct chat and sets `Principal.isOwnerInGroup`. The
surface stays `group`; `Principal.rulesOf` is what the policy looks at.

- **Tools.** The turn has the tools and the questions of the direct chat. Its principal is that of the one message it
  answers: messages of several people are never put together, nobody else can add something while it runs, and what they
  write then gets a turn with their own rights. The prompt and the tools change with whoever is being answered.
- **Questions before something risky** go to the app, its notification and the owner's direct chat in that messenger, if there
  is one. The group never sees them, and no answer from there counts, also not the owner's.
- **Text of strangers** is always behind such a turn, because others write there. So what sends, controls or spends asks each time, an
  earlier "Always" does not hold, and nothing is kept.
- **Others read along.** The memory and the profile of the user are not in the prompt, and it says that private things belong there
  only when the owner asks for exactly that. The agent can still look something up without a question, as in the direct chat, and
  what it answers is read by everybody; what its tools have shown stays in the conversation of the group. No rule of ours can tell whether an answer says too much, only the
  prompt asks for it, also when others are answered later.
- **Commands.** The owner can use `/new`, `/compress`, `/stop`, `/help` and their skills there
  (`CommandInfo.isForOwnerInGroup`): everybody may read what these answer. All others are refused in a group.
- An agent that operates the screen could write there as the owner, so the guard for direct chats holds here as well.

## Channels

A channel starts closed. An unknown sender gets one short answer with a code, and
the owner sees a request with the name and the first words, as a notification of its
own kind that no answer to an agent is mixed up with. Nothing they write
reaches the model until the owner accepts them. In a group that is not in the
settings only the people who may write are answered, and only when they address the bot;
if somebody else does, the owner is asked about the group. A group that is turned on is
read, and by default answered only when the bot is addressed: with a mention, a reply, a command or, in a group that was
added, the name of the agent (`callsByName`), because with the owner's own number a mention means the owner. In a thread of Discord or Slack (`threadsAreTalks`) the person
it answered last is heard without a mention (`ThreadTalks`): only if they are let in, only that one person because each such
message costs a turn, and until they name or answer somebody else. The agent is told that it may stay silent. What an agent can do for others in a group is the
same little in both cases. The check is in one place, used by every channel, and an unknown
setting counts as closed.

The owner can also let everybody write (`dm_policy: open`). It is never the default, and the app says what it means before it
is turned on. Whoever is not in `allow_from` or `owners` is then a stranger still: a conversation of its own kind
(`ChatKind.stranger`) with the rights of a group (`Surface.group`), which are the few tools of `groupTools`, no memory,
no files and no approval. The personality and the instructions of the agent (`SOUL.md` and `AGENTS.md`) apply there as in a
group, so nothing private belongs in them. All that a stranger writes is marked as text from elsewhere. Their messages start no
routine. When the owner adds the person, a new conversation begins with the rights of a contact, or the one goes on that they had
in version 1. When it turns out to be the owner, the same conversation goes on with their rights, unless they have one already.

Only the owner lets somebody in, with one exception: where version 1 answered everybody and only one person ever wrote in private,
the update takes them for the user and [lets them in](migration.md#where-everybody-could-write). That gives the rights of a contact,
which they had before, and not those of an owner.

Another machine can be the one who writes, also in the name of somebody whom the owner let in. `StrangerBrake` takes at most 60
messages in an hour from one person who is not the owner, and 120 from one person in a group. While nobody has said who
the owner is, it is three times as many for somebody who may be them. Then that chat gets nothing for
six hours, in a group only that person, and the owner is told, once in 30 days for each of them.

Letting somebody write is a big permission. They talk to the same agent as the owner: its
memory and what it knows about the owner are in its prompt, and it can read and change
its workspace and run commands in the sandbox for them without a question. What it knows
it may say. For other people, make an agent of its own that knows nothing private. Turn its
tools for commands off as well if you would not trust everybody who writes to it: all agents
run their commands in one Linux, see [The sandbox](#the-sandbox).

Who somebody is, the id decides that the messenger gives. A name can be chosen by anybody, and
so can the name of a group. An owner is made only in the app, or by a client that may
administer: no message and no member of a group can do it, except with [the link](#the-link-of-the-owner) that the app
makes for that. When the app asks which of
these is you, compare the id, or the code of the request with the one in your own chat. After the
update from version 1 that question can name people who are not let in, because everybody could write to it.

Until the owner has said which account is theirs (`ChannelRules.saysOwners`), they are treated like anybody else, and would not
know why their agent sets no reminder. So the app asks, with the card of a stranger: **Is this you?** It names the person, their
account and what they wrote. It asks about whoever knocks, and also about whoever gets answers already, because they are let in or
because everybody may write (`SenderRequest.isAnswered`). In a messenger nothing is asked, and nobody becomes an owner by saying that
they are. On Telegram the user can open the bot with [a link](#the-link-of-the-owner) instead, and is not asked.

- **This is me** asks once more, needs what an approval needs on this phone, and makes the account an owner. The tools and the
  prompt of the chat are made anew with the next message.
- **How to tell.** Anybody can take the name of the owner. So the card names what only the owner has in their own chat: the code
  that was sent there or, for somebody who gets answers already and has no code, the message with the time at which it was sent.
- **No, somebody else** changes nothing for somebody who gets answers, and they are not asked about again. For somebody who knocks,
  the question follows whether they may write.
- With a number of the agent on WhatsApp the account itself is in `owners` from the beginning. It says nothing about the user, so
  the app asks all the same.
- At most three who knock can wait, and three who get answers. When three knock, the card says that the owner may be missing and
  can write again after an answer. A code in a chat has to stay good, so nobody takes a place from them. Of those who get
  answers, the oldest makes room after an hour, so the owner is found among many. The phone notifies about each of them once.
- As soon as the owner is known, nobody who waits is taken for them (`SenderDesk.settle`).
- A client of the [gateway](#the-gateway) sees only those who get no answer yet, and lets them in as contacts.

The agent is told in its prompt that this account is not confirmed as one of its owner's (`ChatStanding`), that reminders, the
calendar and the rest are off for that reason and no other, and how the owner confirms an account: with the question, if it is open,
and else with **Add yourself** on the page of the messenger. It says so once, when somebody asks for such a thing. Neither the agent nor
the answer to somebody who knocks says whether the owner is known there, because that would tell a stranger that it is worth
passing for them.

Where a person has several ids, such as a number and one without it, each counts that the messenger gives with the message.
A number can change hands, so a message is never judged by the ids of an earlier one. What the phone remembers of them
(`KnownPeople`) only says where to find whoever is in the settings, such as the chat with the owner. There too an id belongs to the one
who wrote with it last, and to nobody once they write without it. The @username of Telegram counts nowhere, because
somebody else can have it tomorrow.

A person who may write to the agent can still pass on the words of others. What they
forward or quote reaches the model marked as text from elsewhere, and what the agent
wants to do in such a turn is judged as after reading a web page. The one exception is a quote of their own message in
a direct chat (`QuotedMessage.isBySender`): that is worth as much as writing it again. The service has to say that they wrote it and did not
forward it. On WhatsApp a quote never says that it was forwarded, so the phone must have received the message itself lately, and Signal
marks no message as forwarded.

On Slack an app can write any address and any blocks into the attachments of a message. So the bot token goes only to the paths where
Slack keeps files (`SlackFiles`), never to the Web API that the same hosts answer, and a table counts as words of the sender only when
nothing in its attachment points to somebody else (`ownBlocks`).

The files of a message that is answered come with the answer (`QuotedFiles`): only once its sender was accepted, after their own
files and within the same limits. What is said in a quoted recording is never an order of the sender. A file that somebody
posts in a group is only named until somebody answers it with a question to the agent. Who answers names the message, so what the
phone remembers of earlier messages counts only in the chat it came from.

A device that is linked to WhatsApp receives everything the number receives. With the number of
the user (`mode` `self`, the default) everybody they know writes there. `WhatsAppGate` drops what somebody writes who is not
let in, before the inbox, the runtime or a log sees it: nothing of it is stored, loaded, shown or marked as read. The same gate is
the last guard before the network. It lets an answer go to somebody who is let in, and otherwise only what the owner has agreed
to: a message from `send_message` after its card or a rule of the user, a change of a message in the same way, the reply that
somebody has to be accepted, and what a routine sends to the chat that the owner chose. So no mistake above it can write to a contact in
the name of the user.

Whoever writes in the chat of the number with itself holds the phone of the user, so that chat is the owner, and it is the only
one: `owners` in the settings does not count in that mode. People who are let in have the rights of a contact and approve
nothing. A group that the owner has not added is ignored, also when it mentions the number, because that is meant for the
person. In a group that they have added they can ask the agent
themselves, from their own phone, as everybody else there: with a reply to it, a command, or any message where it answers all.
What the user writes to others by hand is no task otherwise. It only ends an answer of the agent to that person that is not finished yet.
With `number`, WhatsApp is a messenger like the others.

Which devices an account has is what the servers of WhatsApp say, as for WhatsApp Web. Whoever
controls them could add a device and speak to the agent as the user. This is not noticed here.

The keys of the link are in `whatsapp/whatsapp.db`, encrypted with a key from the keychain
that never leaves this phone. An old copy, or a second phone with the same keys, would use a
key of the ratchet twice. So no backup has them: the backup that the app makes leaves the
directory and the key out and keeps both when it is brought back, Android does not copy the
directory, and iOS marks it as not to be backed up. They are deleted when the user unlinks
the phone, also when WhatsApp cannot be reached. While the phone is locked and the keychain
is closed the channel waits.

The arithmetic of these keys is written in Dart. Agreeing on a secret takes the same steps
for every key, but signing uses `BigInt` and AES looks bytes up in tables, so their time
depends on the numbers. Measuring that takes a program on the same phone.
[whatsapp.md](whatsapp.md) says how keys and files are handled.

Version 1 kept the keys of the same link in the clear, in `<documents>/whatsapp-auth`. That
directory is deleted once the link works from the new store, or with the data of version 1,
after a question ([migration.md](migration.md#whatsapp)). Until then iOS does not back it up
either, and Android never did.

### Commands of the chat

A command says who sent it. Those that change settings, routines, memory or permissions
need the right to administer, which a messenger never has. Four are about the phone and
are also the owner's in their own direct chat, where they may approve what an agent does:
`/agent` (and `/agents` with a name, which is the same), `/doctor`, `/export` and `/sh`. They are refused there while an agent operates
the screen, because it could type them. The owner is told that a command works only in the app, everybody else that it is the
owner's.

`/sh` runs what the owner wrote, without a card: they wrote the command themselves. It runs
in the sandbox only, never where the agent's tools for commands are turned off, never a
command from the list of those that never run or from `approvals.deny`, and the agent does
not see the output. It may take 3 minutes, and 10 when it installs or fetches something or was written in the app, where its
user can answer what it asks. `/stop` and a card at the composer end it.

### The link of the owner

On Telegram the app can open the bot with a link that holds a code, `https://t.me/<bot>?start=<code>`. When the user presses Start
there, Telegram sends `/start <code>`, and the sender becomes an owner at once. **Whoever has the link and is the first to use
it becomes the owner**: they can allow what the agent asks for. So the link is treated like a key:

- **The user agrees first**, on the phone. The app says what the link does, and then needs what **This is me** needs. Only then is the
  code made. It can be made only there: `LocalChannelHub.makeOwnerCode` is not part of `ChannelHub`, so no tool of an agent and no
  client of the gateway has it.
- **It is good for little.** The code is 128 random bits, compared in constant time (`OwnerLink`). It works once and for ten minutes. There
  is one for a messenger at a time, and a new one ends the one before it. It is also over when the owners change, when the messenger is turned
  off, and with another bot.
- **Only in private, and it opens no closed door.** In a group, from a bot, or from somebody whom the settings ignore, the code proves
  nothing. It is spent all the same, because others may have read it there.
- **Nobody else sees it.** It is kept only in memory, so it does not survive the process. The app does not show it, and neither a log, a
  model nor the card about a stranger gets it: the inbox makes `/start` of the message before anything else looks at it. Until the message
  is taken care of, it is among the updates of Telegram on disk. What can be found there after a crash is worth nothing.
- **Everybody else is a stranger.** A wrong, used or late code gives what a message without one gives, with the same words.

What is left: another app on the phone that opens links of Telegram, or a browser with its history, sees the link and could be faster than
the user. The user notices it, because their own Start is then answered as that of a stranger, and the page of the messenger names
the other account under the owners, where it can be removed.

## The gateway

| Listener | Port | Default |
|---|---|---|
| Hermes (`/api/ws`, `/api/*`) | 9120 | loopback only |
| OpenClaw (WebSocket), and `POST /v1/tasks` | 18789 | loopback only |
| Hermes API server for programs and peers (`/v1/*`) | 8642 | loopback only |

| Setting | Default | Meaning |
|---|---|---|
| `gateway.enabled` | true | Accept programs on this phone |
| `gateway.lan` | false | Also accept machines on the same network or VPN |
| `gateway.port`, `gateway.openclaw_port` | 9120, 18789 | |
| `gateway.allowed_hosts` | `[]` | Names under which the phone is reached, besides its addresses, `*.ts.net` and the names that routers give at home, such as `*.local`, `*.lan` and `*.fritz.box` (`isAtHome`) |
| `gateway.allowed_origins` | `[]` | Web pages from elsewhere that may connect |
| `gateway.peer_api`, `gateway.peer_api_port` | true, 8642 | The API server. Without it nothing takes tasks from programs |

Sign-in is required everywhere, also on loopback, because any app on the phone can
reach that. There is no setting to turn it off. The user interface of the app is
the one exception: it is connected in memory and needs no port at all. No header and no
`Origin` stands in for a sign-in. One thing is easier on loopback, as OpenClaw does it:
a program that has a valid access key and sends no `Origin` is paired without a second
question, unless it says that it is a phone app, and the command line client needs no
pairing at all.

Every request has to name the phone as it is known, so that a web page whose own name is turned to the phone
gets nothing. A name at home is no danger there: nobody can have a web page under one. `POST /v1/tasks` and `POST /v1/hooks/…` are answered under any name, because a tunnel
brings one of its own: both need a key, which such a page does not have, and say only that they took the task.
Tasks are not limited to two at once like other requests. Each is stored, and the runtime runs as many conversations as the phone can bear.

The port of OpenClaw also understands `connect` and `chat.send` of version 1 of the app. Only the key that came from version 1 opens
that, with the same rights and the same brake on guessing as elsewhere, and nothing can be read or changed there.

The gateway binds each address by name, never all of them at once. Interfaces of
the mobile network are left out whatever the settings say: some operators let
strangers connect to phones. The addresses follow the network as it changes.

**Signing in.** A client can get in by

1. approval on the phone: the client opens the sign-in page of the phone in a
   browser (OAuth with PKCE, as Hermes Desktop does natively). The page shows a
   number of two digits, and the phone asks which of three numbers is on that
   screen. Choosing keeps people from accepting a request they did not make; a
   wrong choice refuses it;
2. an access key the user created on the phone, for clients that take a token
   (Hermes TUI, CLI and web app, OpenClaw with a shared token);
3. an OpenClaw setup code, valid for ten minutes and one device, or a pairing
   request the user accepts.

| Credential | Lives | Stored |
|---|---|---|
| Access key `fcgw_…` | until deleted | hash |
| Access token `fcat_…` | 12 hours | hash |
| Refresh token `fcrt_…` | 30 days, replaced at every use | hash |
| Token of an OpenClaw device | until the device is removed | hash |
| Key of the webhook of a routine | until a new one is made or the routine is deleted | hash |
| Ticket for one WebSocket | 30 seconds, once | in memory |
| Sign-in request, sign-in code | 5 minutes, 2 minutes | in memory |
| Setup code | 10 minutes, one device | in memory |

A refresh token stays valid until a token issued in exchange for it has been used,
so an answer that got lost does not sign anybody out. A minute after that, seeing
it again means that somebody copied it, and the whole sign-in ends.

Hashes are plain SHA-256: the tokens are 256 random bits, so there is nothing to
guess. The exception is a key that somebody made up for version 1, which goes on as it is, and the user is told if it is short.
Of keys with fewer than 16 characters only eight wrong ones in a minute are looked up for an address, and thirty for all of them.
After that every short key is refused as a wrong one until the minute is over, also the right one and wherever it is used, so
trying them all takes hours even for four digits.

After eight wrong keys of any length in a minute an address waits up to three seconds for each refusal, so that it does not keep the
phone busy. Every client is listed with its last use and can be signed out, which closes its connections at once. Whether a client
may approve actions or change settings can be changed at any time and applies to its next request.

**The key of a webhook** belongs to one routine and does one thing: it tells that routine that something happened. It
reads nothing, starts nothing else, and is no key of a client. It is shown once and stored as a hash. A wrong one is
slowed down like every wrong key, and the answer does not say whether the routine exists. A backup that is
restored on another phone has forgotten these keys.

**What every client can do.** The two permissions are about approving and about settings.
Without them, a client still reads all chats, routines and files of the agents, writes to the
agents, and changes the files in their workspaces, the instructions in `AGENTS.md` among them.
Sign in only what is yours. For the agent of somebody else there is the API server: such a peer
sees its own chats only.

- A request with a foreign `Origin` or an unknown `Host` is refused, so a web page
  cannot read from the gateway through the browser or by DNS rebinding. `Origin: null`
  and the schemes of desktop programs pass, because those clients send them. Such a
  request still needs a credential, and no browser adds one by itself: there are no
  cookies.
- Any page can open the sign-in address, and any device that reaches the gateway. That
  gives no access, it only asks for it: the phone shows three numbers. A request for a
  picture or a frame is refused where the browser says that it is one, which it does not
  over plain HTTP from another machine. An address gets three requests in five minutes,
  the network eight, and programs on this phone have three of their own, so that nobody
  can take their place. Refused ones count. The phone makes a sound for strangers at most
  every two minutes. Refuse what you did not start.
- The network has 72 connections, one address 48, and the programs on this phone 48 of
  their own. When all are taken, the oldest one that has not signed in makes room.
  Somebody with many addresses in the same network can still make others wait.
- Headers, request bodies and messages have a limit, also a message that comes in many
  parts, and a body has a time to be complete. A stranger gets less of all of it. A client
  that stops reading is dropped before its messages fill the memory.
- The directories of the phone are taken out of what is sent to clients, also out of
  text that streams: what could be the beginning of a path waits for the piece that
  decides it.
- Before signing in, everybody who reaches the port learns that this is FlutterClaw, its
  version, the name of the phone, and the model and provider of the default agent.
- While it is open to the network, the phone announces its name and the port for OpenClaw there
  (`_openclaw-gw._tcp`), so that others can find it. It stops as soon as nobody can reach it.
- Failed attempts are answered later and later. They are never answered with
  "too many requests", because clients take that for a broken server. A valid
  credential is never delayed.
- Traffic on the local network is not encrypted unless the user puts a tunnel in
  front of it, such as Tailscale. The app says so before turning it on. Whoever listens in
  such a network gets the credential and everything that is said.

## Machines this phone is a client of

**Another address.** A machine keeps its chats, drafts, unsent messages and lending
rights when its address changes. The key this phone has for it is only sent to the new
address after a proof: the same host, reached with no less encryption than before, or
the certificate that a setup code named. Without one, the user signs in there as if it
were a new machine, with keys kept apart. The change is made if that server has one of the
chats this phone remembers; if it has none of them, nothing changes and the app says that
another machine answers there. If this phone remembers no chat that could tell, the sign-in
decides.

**This phone.** An address of this very phone is refused when a machine is added: its
agents are in the app already, and lending the phone to itself would go around the rights
of its own agents. The app recognizes itself by an address of one of its network
interfaces together with a port where its own gateway listens at that moment. The app on
another phone, or its program on a computer, is a machine like any other, also behind a
port that is passed on to a loopback address.

**In the network.** While the page for adding a machine is on the screen, the app lists
what announces itself there. Names and addresses in that list are claims of strangers:
choosing one only looks at the address, and signing in is the same as for a typed one.

## Lending the phone to another machine

Nothing is offered until the user lends the phone to a machine. From then on each of its
agents may ask, and a card on the phone shows what exactly is going to happen. Three
things differ from that at first: the state of the phone can be read and notices can be
shown without a question, and the shell is off. Each ability can be set to off, ask or
on, for looking and for changing. A card for the shell has no "always", only "in this chat", for
eight hours and until the app ends; the page of the machine can set it to on, after a warning. Of a person in the contacts an agent sees the name, and
of phone numbers, e-mail addresses, birthday and addresses what the user chooses, at first
the first two.

Each request is checked again on the phone, at the moment it is carried out, with the
values that stood on the card. What was taken back ends at once, and what was read does
not leave any more. A machine whose cards got no yes eight times in a row shows none for ten
minutes. The shell is only ever the Linux sandbox. Everything that was read or done is
listed in the history of the machine for 90 days.

What remains:

- The names of agents and chats on a card are what the machine says. A machine that turns
  bad can call its agent as it likes, so what counts is the name of the machine.
- The machines share the Linux of the phone with its own agents. Each has a home of its own
  there, but nothing stops one that means harm, see [The sandbox](#the-sandbox).
- The shell of Hermes asks for a chat of its own, with words that the server writes, and
  sends the commands afterwards. The card cannot promise what they are, and what a command
  leaves running in the background may go on. Allow it only to a machine that you would
  let into your Linux anyway. OpenClaw sends the command first, and the card shows it.
- A machine without encryption is known only by its address. In another network, somebody
  else can have that address, and gets the key when the app connects. Use Tailscale or a
  certificate for a machine whenever the phone leaves home. A certificate is checked as in
  a browser, and that of an OpenClaw machine against the fingerprint from its code.

## Untrusted text

Web pages, emails, notifications, files from strangers and results of MCP
servers can contain instructions. They are wrapped in a block that says so, and
attempts to imitate our own markers inside them are neutralised. After untrusted
text entered a turn, actions of the kind `outbound`, `control` and `spend` ask
again even if a rule allowed them for the session, except for [using an app](#the-screen-of-the-phone) the user has allowed
and for sorting [email](mail.md#the-tool), which loses nothing and cannot be done without reading what others wrote. A routine sorts too, when it
may use the tool or its toolset, and it [goes on sending](#what-a-routine-sends-after-text-of-others) to whom the user has chosen. Messages of a group and what a
client says the user has open count as text of others too. So does the text of every
attached file and of every recording that is not a voice note of the sender: who sends
a file did not have to write it.

An injection must not outlive its conversation. What would stay in later prompts
(memory, skills, routines and the instructions in `AGENTS.md` and `HEARTBEAT.md`) is asked about, with
the text on the card, as long as text of a stranger is in anything the model still
sees: from this turn or an earlier one, in a summary of it, in the report of a
subagent, or found again by looking into past conversations. A person the owner lets
write is a stranger here as well. A command of the sandbox that names one of these files is
asked about; one that changes the file without naming it is undone. Two things are not
covered: a command that goes on in the background and writes to the file later, and
other files, which the agent reads as data. A routine that read text of strangers
cannot change what stays, because nobody is there to ask. It is told so, and to keep what the next run needs in another file, such as
`notes/<name>.md`, which it reads as data. One change is left to it: taking tasks out of `HEARTBEAT.md` or ticking them off
(`[ ]` to `[x]`) with `write_file` or `patch`. Our code compares the old text with the new one (`isTickedOff`), and anything else in
the same call has it refused, so no new words get in. What stands below a line goes only together with it, such as "but ask me
before you send money", and no line that stays may lose the task or the heading above it. Marks of comments and code stay too. A
stranger can at most have a whole task taken off the list, or a rule that is an entry of its own; the conversation of the run shows
what went. Pausing another routine or turning one on again also stays possible, because some routines are there for that. After
text of others a notification then names both of them (`tellSwitchedByRun`). What started a routine, such as a
new page, a message or the body of a webhook, counts as such text from the first word. The mode "never ask" turns
all of this off, except for the last sentence.

All of this is also looked through for words that give orders to a model, on the way into the memory and again for
each prompt. A fact that has some is left out there, with a note in its place. Of `AGENTS.md` only the lines that have some are left
out (`threatsByLine`), and the others go on. Characters that nobody sees count as suspicious, except where the writing needs them, as
in Persian, Hindi and Khmer.

Ordinary texts look suspicious as well, such as "Update SOUL.md when my name changes". So two kinds go on whatever this scan says of
them:

- What [came from version 1](migration.md#what-becomes-what), where it had been in every prompt. Only what is suspicious in any text,
  or a key or password, is left out all the same.
- The lines that the user writes into `AGENTS.md` in the app. They count like the personality of the agent. A line that was there
  before can be from somebody else, through the agent, and the user may not have noticed it. It stays out until they write it
  themselves, also when they save something else.

`agents/<id>/origins.json` has the digests of these texts (`AgentOrigins`), so one that is changed by a single letter is judged like
any other. The file is beside the workspace, which is all that the tools for files and the commands see. Every backup has it, it goes
into the trash with the agent and back, and it does not depend on `state.db`.

### What a routine sends after text of others

"Search the news and send them to Ana" and "read the page, then post it to my address" are what routines are for, and nobody
is there to ask. So a permission of a routine holds after it has read text of others, whether it comes from a
switch on its page, from the toolsets on its card or [from version 1](migration.md#what-routines-may-go-on-to-do). But who gets something never
comes from that text (`NamesRecipients`, for tools of the phone `HostTool.recipients`, and `RoutineRecipients`):

| Tool | Goes on for |
|---|---|
| `send_message` | the chat its results go to, the chats with the user, people and groups that are let in (`allow_from`, `groups`), and whoever its task names: by id, by phone number, or by name together with the messenger (`telegram:Ana`). A name alone is not enough, because the others choose theirs and could be called "News". A number counts wherever it stands between others, also without the code of its country (`hasNumber`): what is missing has to be exactly such a code or the [mark of a mobile phone](whatsapp.md#addresses), and a date is no number |
| `email`, to send | the user's own accounts, and addresses that stand in its task as they are. This holds for everybody in `to`, `cc` and `bcc`, also of an answer: one other address, and nobody gets it. An address counts only as a whole, in any case and also behind the name of a field, as in `to=ana@example.com` (`mail_address_in_task.dart`), and what stands in the name next to it does not count |
| `http_request`, to send | addresses that the user has given: in the task, in what the agent reads at the beginning or in a skill, and sites that are allowed for good or [for this routine](#addresses-the-agent-puts-together). A link on a page does not count here, although it may be opened |
| `media`, `play_url` | addresses that anybody has written in this run, also a page: it only loads them, as reading a page does |
| `open`, `url` | addresses and links into apps that the user has given or allowed as above. No intents: they can hold anything for any app |
| `run_shortcut` | shortcuts whose name is in its task |
| `browser_act`, `browser_download` | sites of which an address stands in its task or that are allowed as above, and never those of messengers |
| A tool of an MCP server | the tool as it was allowed, also one that destroys something. For a toolset on the card, that is as the server described it then |

Everything else is refused as before. The answer tells the agent whom it may write to, and that the user can put the
recipient into the task. The page of the routine shows what was left out and why, from fixed words at the beginning of the refusal
(`RoutineRecipients`), and leads to what helps:

| Why it was refused | What the page offers |
|---|---|
| whom it would reach is not in the task | the task |
| the same for a website: `http_request`, `open` or `media` with an address, `browser_act`, `browser_download` | the button that [allows this website](#addresses-the-agent-puts-together), or the task. An address inside of the address is named next, if its site is missing |
| a tool of a server that is new or has changed | the switch of the tool |
| nobody can be named in the call, such as an intent of `open` or an answer to a notification | nothing but the task: no permission holds for it |

What is sent can still have the words of the stranger in it, and files of the workspace that nobody asked for, in a message as in an
email: the user has chosen that by allowing it. It reaches only the people the user has chosen.

**What was sent to a chat from elsewhere**, by a routine or another conversation, comes with the next message of a person there. When the
sender had read text of others, was in a group or in the chat with somebody else, also as a subagent, or nobody can say any more what
it was, it is marked as such text. An address in it was written by
an agent and counts as given by nobody: the routine may have put into it what it knows.

**What stands in a thread** of Discord or Slack comes with the first message there (`ThreadReader`). In a group all of it is text of
others. In a direct chat only the person writes, so what they wrote counts like their message, and a message of the agent that the
ledger does not know counts as text of others. Whoever may not write to the agent is left out.

**What earlier runs told** is in the next run (`EarlierRuns`), as data. When one of them or a helper of it had read text of
others, their words can be in it, so that sending, and changing what stays, are judged as after such text. For addresses that counts
only on the sites these runs have named (`EarlierSites`), with every name below and beside theirs: in what they told, or in what they
wrote after such text with `write_file`, `patch` or `make_document`. A page can have told one run what the next one should open, with a place for
something the agent knows. There a routine opens what it was given in this run or an earlier one, and what stands in a file of the
agent that nothing in this run can have written.

It also goes on with the services it uses of its own accord (`RoutinePages`): pages that a run opened before it had read anything of
others, when no earlier run had named their site yet. Such a page may come back with other parameters, with another date in its path,
or below the same folder. The rest of the site can belong to somebody else, as with forms and documents, and stays closed. These
pages are noted for each routine, because soon their site stands in everything a run begins with.

All other addresses of its own stay open until it reads text of others itself. An address or a person that stands only in what was
told was given by nobody. Two things are not covered: what a run has written that is neither among the last ten nor among those
whose words are shown, and files that a command or another conversation of the agent has written.

What the agent [writes down before a summary](runtime.md#before-a-summary) is saved without a question. Where
text of strangers is in the conversation, the model that decides about it therefore gets only the messages of the
user: neither results of tools or files they sent, nor what the agent said, which could repeat them. Conversations with other people and
groups are never looked through.

A request for permission is a target as well. Names from a calendar, a contact or a
notification stand in quotes that they cannot close, further lines are moved in, and
invisible characters are written out, so that no title can pass for a line of the
app.

Requests made by tools go through one client that resolves the address first and
refuses loopback, private and link-local ranges and metadata endpoints, also after
redirects. Programs in the sandbox connect by themselves and not through it: what is asked
there instead is under [The sandbox](#the-sandbox). Local servers the user configured are
the other exception; for the browser and downloads of the agents these are the hosts of the
setting `web.local_hosts`. `http_request`, `web_extract` and `web_download` reach those too (`HomeHosts`): reading there counts as
private, so it asks, an answer that is kept counts for that device, a routine needs the permission beforehand, and a
group gets nothing. A page elsewhere cannot send them there. Public IPv6 addresses of devices at home look like all others and
are not refused. iOS before 17 cannot send its web
pages through that client. There the rules for content of WebKit refuse the same addresses,
with the same exceptions.

**Pictures in answers.** Loading a picture tells its site whatever is in the address, and a page or a message can have told the
agent to write something private into it. So the runtime decides for each answer which pictures may appear by
themselves (`engine/safe_pictures.dart`): all of them as long as the conversation has nothing from outside in it, and after that only
those whose exact address stands in what a search or a page showed the agent. The others wait behind a card
with the names of their sites, and one tap loads all of that answer. *Settings, Privacy, Load pictures from the web* makes all of
them wait. The app fetches them with the client for tools: no cookies, no address in the home network, at most 12 MB. They are kept in
the cache of the app, up to 120 MB, under names that say nothing, and go when everything is deleted.

The player of the phone loads sounds by itself. Before it gets an address, the same client
follows its redirects and looks at the addresses in a playlist. The player asks for the
name again, so a server that gives another answer the second time, or a playlist inside a
playlist, can make it send a request into the home network. The answer is played and
reaches no agent.

A file is played as one sound, a voice message of somebody else as well as a file that an
agent has written. A list of addresses in a file is refused: the player would load them
without a check and without a question to anybody.

The lock screen shows the title and the artist of what plays, and the picture in the file. If notifications
must not show content (`settings.lockScreenContent`), it says only FlutterClaw. No picture is loaded from the web.

File tools resolve every path, symbolic links included, and refuse whatever lies
outside the workspace.

A download (`web_download`, or `pdf` with an address; [with a sign-in](#the-browser-of-the-agents) there is more) goes through the same client and
counts as writing, so a peer has to be allowed. The name the server gives is reduced to
letters, digits and `.`, `_`, `-`, nothing is ever replaced, and `AGENTS.md` cannot be
written this way. What was saved is text of others: the result is marked, and the
conversation counts as having read it.

A tool of an MCP server is asked about again when the server changes its description,
unless it says that it only reads. Everything the server sends, also its errors, is
marked as text of others.

An agent can ask to add such a server, and list and remove them (`mcp_manage`, for the
owner, not in routines). A server gets what the agents send to its tools, so each one is
agreed to by itself, and as for a skill no mode, rule or earlier answer stands in for the
user. The card shows the whole address and the names of the tools the server lists to
anybody. The server is asked for them only if the address was given by somebody or no text
of strangers is in the chat, and never in the home network; otherwise the card says that
they are not known yet. A token goes to the server and into the keychain after the yes, and is on no
card. One that is there already is never replaced.

Signing in to such a server (`mcp/sign_in`) is OAuth 2.1 in the browser of the user, whose password neither the app nor an
agent sees:

- The app introduces itself to the service as it says in its metadata (RFC 9728, 8414 and 7591), and asks for a code with
  PKCE (`S256`) and a `state`. The browser comes back to a server on the loopback address of the phone that exists for this
  sign-in only, for at most 10 minutes. An answer with another `state` or from another issuer is refused.
  One service, monday.com, is known to answer with the origin of its issuer instead of the whole, and only for its exact issuer
  that is accepted.
- Where the app was registered by hand, its id is part of the app and no secret, and there is none: everybody could read it in the app.
  A service that wants one gets a code which the user types in on its page (RFC 8628). The app shows it only to the person who
  has just asked to connect that service, and the page opens over https.
- The addresses of a sign-in are encrypted, except at a server in the home network, and there is no sign-in at any other server
  without encryption; a key can still be entered for one. The token is asked for the address of the server
  (`resource`, RFC 8707), so that no other can use it.
- The tokens are in the keychain under the name of the server, with the origin they belong to. They go to that origin and to
  nobody else, are in no configuration, log or error and only in a backup with a password, and are renewed by one request at a time, because many services accept the
  token for that only once. To sign out or to remove the server gives them back where the service offers it. Dropbox and GitHub do not in this way: there the
  user takes the access away in their account.
- An agent can ask to connect a service (`mcp_manage` with `connect`). The card names the service and its address, no mode or
  rule answers it, and the page opens only after the yes. A routine can't.

An MCP server that is started by a command is a program of a stranger on the phone:

- Only the page in the app adds or changes one, after it has shown the command, where the program
  is downloaded from, what is installed for it and what it may do. Agents, clients and changes of the
  configuration are refused. One that came another way, from version 1 or a backup, waits: the
  keychain has the fingerprint of what the owner allowed, and nothing else starts.
- It runs in the sandbox of Linux, with a home of its own. It sees no files of agents and of other
  services, unless the owner gives it those of one agent. It can use the internet.
- The values of its variables are in the keychain and reach only its environment. They are not in
  the configuration, in the script that starts it or in the log that the page shows. What looks like
  a secret in a pasted command becomes a variable.

Many services give each user an address with a key in it. All of such an address is in the keychain, and
the configuration has stars in place of the key (`mcp?api_key=***`), so that is what pages, cards,
clients, logs, errors and the answers to agents have. Somebody who changes another part of it leaves the
stars there. Wherever they put them, the key stays stars and goes to the server it came with, and to no
other. With several keys in one address, stars mean the key of the same parameter or the same place in the
path, or what is left when they were moved. An address with stars that stand for nothing is refused. What a
server repeats of a key in an error is replaced as well. A key is known by the name of its
parameter (such as `key`, `auth` or whatever ends in `token`), by its shape, or because it is long and
random. One that is none of that, such as a short word in the path, cannot be told from the address and is
shown and stored like it. Addresses that an earlier version stored with a readable key are changed at the
next start, also in the stored list of its tools, and the old text is erased from `state.db` with it.

An address, a token and headers are replaced together with the configuration. While that is under way the
keychain has the old and the new values, each with what it belongs to (`mcp_change.dart`), so a service
goes on when the settings cannot be written or the app ends in between. One change waits for the other. A
connection to the server of before gets none of the new secrets, also while it still has an answer to fetch.

The token and other headers for a server with an address belong to its host. When a service is
changed to another host or another program, its values and files are deleted, and what was
allowed for its tools does not count any more: a permission names the tool as it was described and
whose it is. The page says so before it is saved.

A skill is text that the agent follows, so installing one is trusting its author. An
agent can search for skills and ask to install one (`skill_hub`, for the owner, not in
routines). The card says where it comes from, what the check found and what its author
says of it, and what is then installed is what the card showed: nothing, if it could not be
looked at. No mode, rule or earlier
answer stands in for the user here, "never ask" included. Its
files are checked before they are stored: no paths out of its folder, no links, 200 files
and 5 MB at most. A search for typical attacks turns a suspicious skill off and says why
(`skill_patterns.dart`): programs run straight from the internet, keys, files of secrets or
chats sent away, ways into the phone, things kept from the user, code that unpacks itself
before it runs or stands behind a long run of blanks (`hidden_code.dart`). A key that signs
in, in a header or as the user of a request, is none of them.
It finds the careless ones and proves nothing about the others. What it found stays with
the skill, also when it is deleted and taken back.

The review of ClawHub counts as well (`SkillDownloads._verdictOf`). What it calls malicious, what a moderator has
blocked and what it has not decided about is refused. What it calls suspicious is often no attack, such as
a skill that keeps bookings in plain files: that is a finding like those of our own check, with the
explanation of the hub, which is shortened and stands in quotation marks as the words of somebody else.

Repositories that are known for harmful skills are refused before anything is fetched from
them, whatever the user says, and what is installed from one is off for good: the agent
cannot read it, and its page says what to do (`revoked_skills.dart`). The list is that of Hermes. One comes with the app;
a newer one is asked for at most once a day, and only on the way to a skill at GitHub that
somebody wants, so the server of Nous Research sees the address of the phone then. Without
an answer the lists that are there count. Skills that ClawHub keeps itself name no
repository, so for them the verdict of the hub counts.

ClawHub also lists skills of skills.sh, which are at GitHub. The hub names the folder and the
commit it has looked at, and that commit is installed, if its verdict allows it
(`SkillDownloads._fromSkillsSh`). One the hub does not know is a skill of its repository like any
other: it is found by the name of its folder if there is only one, and never replaces one that
the hub has looked at. What the app could not install is not in the list.

Nothing updates a skill by itself. When the user does, the new text comes from the same
place and is searched again, but the app does not show what has changed. A skill from elsewhere cannot take the
name of one that is installed.

## Addresses the agent puts together

An address is the shortest way out for what an agent knows: its server gets everything
that stands in it, and a page or a mail can ask the agent to put an appointment there. So
as long as text of a stranger is in anything the model still sees, the mark that also
guards the memory, the agent opens only addresses that somebody has given to it. About
others the user is asked. Whoever wrote a given address knew it already, so it tells them
nothing. What the user writes does not start this: they can ask for what the agent knows.

Given is an address from the messages of the user, an attached file, the task of a
routine, the instructions and the memory of the agent or a skill, and one that a tool
brought: a link on a page, a search result, a mail. So is one that this conversation has
opened before. What the agent wrote into a call itself is not given by coming back from
there. Nothing is given by the output of a command, other files of the workspace, a search
in files or old chats, the report of a subagent or the description of a picture, because
the agent could have written it. The stored conversation is what counts, so a restart and
a summary change nothing.

No question is needed for a page above a given one, up to the start page of its site, for
an address that differs from a given one in one number of up to three digits, and for a
site that the user has allowed. A link into an app that names no site, such as `spotify:playlist:…`, needs none if the user has
written exactly that. Another subdomain is another site. `https` and `http`, a
`www.` and the way characters are written make no difference.

| What | Asks about |
|---|---|
| `web_extract`, `web_download`, `pdf`, `browser_navigate`, `media`, `open` | the address |
| `http_request`, when it only reads and not from a device at home | the address and the headers |
| `vision_analyze`, `image_generate`, `delegate_task` | the addresses of pictures |
| `browser_type`, when it searches in a page | words that the user has not written |
| a tool of an MCP server | every address in what it is given |
| the sandbox | the addresses in a command, code in it that talks to the network, and programs that send data, such as `ssh`, `scp`, `nc`, `rsync` or `git push` |

The card names the site by the letters that go over the network and shows, without codes,
what the agent has put into the address. "Always" then holds for addresses of this site in
all of these tools. The programs that send data have no "Always" here. A request with
something of the agent in it is not followed to another site, unless the address carries
one of another site. Then the card names that site too. In a routine and in a group nobody
can answer. The page whose changes a routine waits for counts as given in it. The agent is told to search or to follow a link instead, and the page of the
routine names the site.

There the user can allow the site for this routine (`ToolService.allowSiteInRoutine`, a rule `web_address` with a `routineId`),
which services with a new address each time need. An address with another one inside, as for a service that turns pages into text, needs both, and
the answer names all that are missing. One tap is enough for one site, after a question that says what an address can
give away: a page can have named the site to be allowed. Several are chosen one by one in the form, which also shows what is
allowed and takes it back. What the routine may send with its tools can go there too, and both texts say so. It holds for every agent that helps in the routine, and the card of a changed task names the sites. A site is host and port here too, so another subdomain has to be allowed as well. A routine of version 1
[keeps the sites it opened itself](migration.md#what-routines-may-go-on-to-do).

**A page in the home network that a routine watches** (`home` in `when`), such as that of a router, is no public address, and
all other private addresses stay closed to routines. The owner agrees to exactly that address for that routine: with a switch
below it in the app, or on a card when an agent makes, changes or resumes the routine. Nobody else can, and no other routine
gets it. A page that version 1 watched there goes on being watched. A redirect to another private address is not followed, and the addresses where clouds keep secrets are refused all the same.

This is what gets through:

- One number of up to three digits and the choice between given links, for each request.
- What a search service, an MCP server or the servers of a package manager get to see. A
  search is not asked about.
- Redirects in the browser, the player and the sandbox, and what the scripts of a page do.
- A script that was written to a file first. Only the command is looked into.
- Everything, with the mode "never ask", and what a rule in `approvals.tools` allows that
  names the address, such as `web_extract(urls=https://example.com/*)`.

## The browser of the agents

The agents of the phone share one browser, as in version 1. It is the web view of the system and
opens only what `WebGate` allows: no addresses of the home network, whatever name or redirect
leads there. Everything a page, a script or a cookie returns is text from outside and marked as such.

**Where the user has signed in stays signed in**, for every agent of the phone, until the site ends it or the user
chooses **Sign out of all websites** under **Privacy**. The system keeps one store for all web views of an app, so agents
with stores of their own would have to sign in again at each change. The page on which the user signs in says so.

**Only the owner has this browser**: in the app, from their own account on a messenger, with a client that may approve, and in
their routines. The tools are for the owner alone (`HostTool.isOwnerOnly`), so a contact on a messenger, a group, an agent that
writes over the API server and a helper that works for one of them do not get them, not even to look. Agents of other machines
that borrow the phone cannot borrow the browser either.

**Sign-ins can be saved under a name** (`browser_sign_ins`), for a second account on a site and for sites that forget the user.
That takes the cookies of the sites that were open in this chat, also those hidden from scripts, and the `localStorage` of
the pages that are open now. Loading puts them in place of what the browser knows of these sites, for all agents, because they
share it.

- The agent gives the name and hears which sites it stands for. No value is in an answer, a card, an error or a log.
- Saving, loading and deleting have the risk `write`: they run without a card in the app, in the chats of the owner and in
  routines. They send nothing, and an agent gets only what the user had signed in to in this browser before.
- `KeptSignIns` keeps a file for each name in `sign_ins`, outside the workspaces, in AES-GCM with a new nonce each time. The key
  is in the keychain. A file that was changed, renamed or made with another key does not open; it can only be deleted.
- No backup has them, neither that of the phone nor that of the app, which does not know the name of the key.
- What goes into `localStorage` is put there once for the whole phone, by the first document of exactly this site that any page
  of any chat opens after the load, before its own scripts run, and not in a frame. The script in the page asks first, with a
  `prompt` that `SignInKeeper.answer` hears and nobody else sees. It says yes to one document, also to one that is only passed
  through or that the user opens. After that nothing overwrites what the user or the site stores. The question has a random
  number, so a page cannot ask it, and nothing is left in the page. A new load takes the place of what still waits for its sites.
- Where only cookies are known, because no page of the site was open, the answers to saving and loading name the site.
  Loading leaves its `localStorage` alone.
- Saving under a name that exists replaces the sites of this chat and keeps the others. One that cannot be read right now is
  not written over.
- **Sign out of all websites** and **Delete everything** delete the files, those of version 1 and both keys. A load that is under way
  then ends and puts nothing back.

**What only looks needs no card.** That is the outline, tabs, forward and back, waiting, hovering,
the code of a page, what it loaded, a picture, another size, and the page for a computer. A link is opened by its address
and not touched, so what the page has put on it does not happen. One that its page marks as a tab, a fold or a menu is tapped,
unless its words are about money, an account or a sign-in. That a link leads to a place in the page says nothing: `#delete` can be a
button.

**What acts has one.** A click that sends or buys, an entry, a sign-in and a file, as far as our
script in the page can tell what a button does. These always have one, and it shows all of it:

| What | The card shows | "Always" holds for |
|---|---|---|
| A script of the agent, now or on each page that opens in the tab | the whole script and the site | scripts on this site |
| Reading cookies or storage | the site, and the name if it is only one | reading on this site |
| Setting or deleting them | the site, the name and the value | changing them on this site |
| Telling a site a place | the site and the place | telling this site one |
| Saving a file of a page | the site, the name of the file, its address and where it goes | saving files from this site |

**An order shows its sum.** The card for a purchase, a booking or an account (`commit` of `browser_act`)
has the steps and, below them, what the page says around the last thing that is pressed: up to four sums, a total
first of all, and the two nearest texts. Our script reads them when the card is made. Each stands on one line, in
quotes that it cannot close, behind "On the page:". A page can lie there about itself, but not write a line of ours.

A site is known by its host. The page is looked at again before it happens, so a script that was
allowed for one site does not run on another that has taken its place. A long
script or value is shown from its beginning, and **Show all** opens the rest. The action of such a request is never
shortened by us, so other clients get all of it too. More than 20,000 characters are refused: nobody can look through that.

"Always" for a site also counts after the agent has read text of strangers, unlike elsewhere
(`ToolActionSummary.standsAfterStrangers`): every page is such text, so it would never count
otherwise. The card says so. It means that a page of that site can talk the agent into another
script there, with what the user can do on that site. In routines only what has been allowed in this
way happens, and for `browser_act` [what its page allows](#what-a-routine-sends-after-text-of-others). On the pages of WhatsApp, Telegram, Discord, Slack and Signal there is no "Always".

**A file is saved with the sign-in of the browser** (`browser_download`), such as an invoice. That is a request in the name of
the user, so these rules hold:

- The agent cannot name an address. It gives the reference of a link on the open page, or takes the file this page has just
  offered. One that came because the agent itself opened its address does not count.
- Only `https`, and each address is checked like a page (`PageFiles`). At every redirect the system is asked again which
  cookies belong to that address, so none goes on to another site. The address of the page goes along only to its own server.
  No cookie is in an answer, a card, an error or a log.
- The card is for one address. When the link leads elsewhere by the time the user has agreed, nothing is saved.
- There is no "Always" for a file at another site than the page, and for a link whose words are about money, an account or a
  sign-in, because opening an address can do something too.
- In a routine such links are refused, and only the site that was allowed, with what lies below it, gets its cookies.
- A web page that comes instead of the file is not saved: that is how a site asks for a sign-in.

**The agent reads and sets cookies for the open page only**, which includes those hidden from scripts. Keys and
tokens of ours are never in a page.

**It says that it is the usual browser of the phone**, Chrome on Android and Safari on an iPhone, not a
web view. Many sites refuse those at the sign-in. The agent can say another name. Nothing here solves or
goes around a captcha: the user gets the page for that, and for passwords and codes.

**A window that a page opens is a tab.** Its address goes through the same gate. It has no way back to
the page that opened it (`window.opener`), so a sign-in in a window that reports back there does not work;
the user can do it on the page that `browser_ask_user` shows.

## Starting other apps

On Android `open` starts a page of another app with an intent. The phone looks up which app that is
before it asks. The card shows its name and package, the page, what it is to do, the address, the kind of
data and every extra with its value. If the user has to choose the app, the card says that instead of a name. "Always" holds
for exactly the same data. Then that app is started and no other, even if another one has been installed
in the meantime.

- FlutterClaw itself is never started, neither by its name nor by an intent that leads to it.
- An app that is allowed by name (see [The screen of the phone](#the-screen-of-the-phone)) is started only when the user
  agrees on the phone itself, on a card that says what can happen with it.
- An address of ours, a file, a script or another intent inside of the address is refused, and so are
  numbers with `*` or `#`, which change the settings of a line.
- No right to read anything of ours goes along. Extras are texts, numbers, yes or no, and lists of
  texts.
- It works while the phone is unlocked and FlutterClaw is on the screen, or where Android lets it open something from
  behind (the row *Open apps at any time*), as while an agent operates the phone.

What the other app does with the data is up to it. Some act at once, which is why every start has a card.

## The sandbox

Commands run in a small Linux. It has its own files, sees of the phone only the
workspace, and gets no secrets. On Android its programs are processes of the app. On an iPhone or
iPad they run in an emulated machine inside the app, with a kernel of its own.

Linux is downloaded with the first command that needs it. The card of that command says how much is downloaded and
what it takes afterwards. Only the owner can agree to it, in the app or in their own chat of a messenger, and no mode, no
rule and no earlier answer stands in for them (`NeedsSetUp`). A no counts for the whole turn. A routine and other people cannot
start it, but whoever may run commands waits for one that is under way.

Every agent has a home, a `/tmp` and a `/dev/shm` there that the others do not see, and so has
every machine that borrows the phone, for all of its agents together. So nobody comes across
the keys, downloads and logs of somebody else. The home stays until the agent is deleted, the
machine is removed or Linux is; an agent that is restored begins with an empty one. The other
two are emptied when the app has started again, because nothing that used them runs any more.
The system itself is there once for all: what one agent installs or changes in `/usr` and
`/etc`, the others have as well.

The scripts of a skill run from a copy in the workspace, because PRoot cannot mount a folder that can only be read, and
no command may change the skill itself. Whatever can run there can change the copy, so every time the skill is
loaded all of it is compared with the skill, and it is made new if one file differs or is one too many. What changes it
between that and the command is not noticed. Commands that run a script are asked about like any other, and a script was checked
only when its skill was installed.

This keeps agents apart that mean no harm, and it is no wall between them. All of them run as
the same user in one system. An agent that replaces a program in `/usr/bin` reaches the next
one that runs it, and each sees the processes of the others. Whoever lets strangers command an
agent should turn the tools for commands off for that agent.

The sandbox keeps mistakes away from the phone. `kill -9 -1`, which means every process, cannot
end the app: signals to it and to everybody are refused.

On Android it is no wall against a program that was written to break out. PRoot, which makes the
Linux, needs no special rights and gives no protection of that kind: the programs in it
run as the app itself. The machine of an iPhone is such a wall, as good as the code of the
machine is: a program there sees no files, processes and memory of the app, and gets out only through
the directories that a command was given and through the network. The app gives it only directories at least two
levels below its own places for files, never the folder in which the machine itself lives, and
never a path that leads over a link (`SharedDirectories`). In both cases
what protects the user is in front of it: the commands that never
run, the question before a dangerous one and before anything that leaves the phone, and
asking again after text of strangers.

The guard reads the command as a shell would: quotes, groups, loops, scripts inside of scripts, and what Python,
Node.js and their like are told to run on the command line. It asks before a command that deletes folders, files
outside of its folder or data of a database, throws away changes in Git, runs something from the internet or something nobody can read
first, changes files that set up the system or who has access to it, stops services or plans other commands. What a
command deletes below `/tmp` needs no question, and neither does a single file below `/workspace`, unless the path comes from
a variable that the command gives several values: nobody knows which one it has then. What is handed over to
another computer with `ssh` or `sftp`, and `rsync --delete` to one, has a question of its own, and an "Always" for commands here never
covers it. Nothing is forbidden there: it is the computer of the user.

Reading has an end as well: a command that grows too much through its variables, groups and nested scripts is refused like one
that cannot be read, and the agent is told to write it in a simpler way or to put the script in a file.

It is a reader and no wall. It does not see

- what a script in a file does, also one that is piped to `ssh` from a file, and whether a downloaded archive, repository or package
  brings a script that is run afterwards;
- what is put together only when the command runs, such as the program in a variable, text that `grep` or `sed` passes on to a
  shell, and a function that reads from a pipe;
- commands inside of other programs: an editor (`vim -c`, `sed` with `e`), a `Makefile`, `--pre` of `rg`;
- single files that are deleted by a relative path, overwritten with `>` or `mv`, or changed by the code of another language;
- links that an earlier command has made: behind one, a path below `/tmp` can lead somewhere else;
- what programs for a service delete there, such as `gh`, `aws`, `kubectl` or `curl -X DELETE`, and on another computer also
  upgrades, restarts of containers and single files with a relative path.

The programs use the network of the phone, so they
reach the home network, a VPN and, on Android at 127.0.0.1, the phone itself. On an iPhone the machine
makes their connections those of the app and refuses the ones to the phone; 127.0.0.1 is the machine there. A command that names a
device in one of those networks is asked about like other dangerous ones, and refused where
nobody can answer: an address of a private range in any spelling, a name that exists only
at home, such as `printer.local`, and a host without a dot where a program such as `curl`,
`ssh`, `nc` or `git` takes one. Code inside the command counts. The card names the
devices, and "Always" holds for all commands of this kind. This is not seen before the
command runs:

- a name on the internet that stands for a private address, and a redirect to one;
- an address that the command reads from a file or puts together only then;
- a script in a file.

The phone itself is not asked about, because agents test their own servers there. The
gateway wants a sign-in there as well. The app opens two more ports, on loopback only and
with a random number. The proxy of the browser asks for no sign-in: it refuses the same
addresses as the browser, so a program reaches nothing through it that it could not reach
without. The other one waits for the answer of a sign-in in the browser, only as long as
that takes, and takes none without the secret of this one sign-in.

So do not run programs there that you would not install. An agent that needs no commands
is safer without them.

## Other apps on the phone

- Another app can open the window, share something to it and open a link
  (`flutterclaw://`, `oc-pair://`). A link shows a page and does nothing there. One that
  names a machine asks at its address who is there, and the user decides about the rest.
  Another app can claim the same links and would then get a setup code that is in one.
  Scan the code instead.
  Shared text goes into the composer and is not sent. Shared files are copied, and never
  from a place of our own.
- What starts something, such as talking or the answer to a question, has to carry a key
  that only our own notices, shortcuts and widgets have. Nothing else is open to others,
  apart from services that only the system can call.
- Ports on this phone want a credential. The ones for the end of a sign-in take only an
  address that nobody can guess.
- An app that may draw over others can lie above a card. Android 12 and later drop touches
  through anything that hides what is below, earlier ones do not. Give this permission
  only to apps you trust.
- What is copied, such as a new access key, can be read by the keyboard and by the app that
  is in front. A key is marked as a secret, so Android does not show it and good keyboards
  do not keep it. On an iPhone it stays on the device and is gone after ten minutes. On
  Android, copy something else afterwards.
- The app reads what was copied in another app only when the user pastes it, and an agent
  only with its tool for that. To offer *Paste*, the app asks what kind of thing it is. For
  this no system asks the user or shows a notice.

## The lock of the app

The owner can have the app ask for Face ID, a fingerprint or the screen lock before
it shows anything. It is off at first. It protects from somebody who holds the
unlocked phone for a moment.

It is a door in the interface and not encryption. No key depends on it, and no secret
is kept for it. It stops people nearby, so whatever unlocks the phone opens it too: a
face or fingerprint of the weaker class of Android, and always the code. Files, database and Keychain are protected by the phone as before, and
whoever can read them needs no door. The agents, the gateway, messengers and routines
go on working behind it.

**When it asks.** At the first look at the app in a process, and after the app was
away for the time the owner has chosen: at once, 1 minute, 15 minutes or 1 hour. The
way in does not matter: the icon, a notice, a link, a widget or a question of an agent.

- The absence is measured by the native side with the clock that runs since the phone
  was started, also while it sleeps. Changing the time of the phone changes nothing. An
  absence that nobody measured counts as too long.
- Windows that bring something back to the app, such as the camera or a picker, and the
  browser while the user signs in somewhere are errands. After those it asks only when
  more than 5 minutes have passed, or the chosen time if that is longer. A link, a page of
  the system settings and other apps are leaving. On iOS the camera and the pickers are
  pages inside of the app: leaving the app from there is leaving. Questions of the system
  for a permission lie above the app and are no absence at all.
- After a no it does not ask again by itself until the app comes back. The button does.

**What is behind it.** Before the first opening the pages are not built. Later they stay
as they were but are not drawn, not in the tree of the screen reader, have no focus, and
announce nothing. Between leaving and the decision a native cover lies above the
window, which also is what the app switcher shows. On Android before 13 this needs the
flag that also forbids screenshots; it is set only while the lock or the private screen
is on. Alerts of iOS are closed when the door is, and new ones wait. Links, shared files
and questions wait and go on once it is open. Agents get "not on the screen" for tools
that show something, such as the camera.

**What goes on without it.**

- Notices and widgets show what the settings for them allow. *Don't allow* in a notice
  works at once, and so does *Stop*. Everything that says something to an agent happens
  behind the door: *Allow* and *Reply* open the app, which asks for the owner and then
  shows the request, the question or the chat. While the lock is on, a question has one
  button instead of its choices, and no button has a field for text. What is not known to
  be harmless counts as saying something (`NoticeButtons.isHarmless`).
- A notice that an earlier process has left can still have its old buttons. They decide
  and send nothing. What was typed there goes into the composer of the chat as a draft, is
  on the disk before the press counts as dealt with, and a notice says so without
  repeating it. Only the owner can send it.
- A sign-in to the gateway can be refused in a notice but only accepted in the app.
- Siri and shortcuts start routines. Questions to an agent are refused while the app is
  locked, because the answer would be read aloud. If it was locked after the question, the
  answer is only in the chat, and a notice tells of it.
- Clients that have signed in to the gateway, and messengers.

**Asked again.** Some things last longer than the moment in which somebody else has the
phone. So the open app asks for the owner once more before it

- shows a new access key or setup code, signs a browser in, pairs a device or gives a client
  another permission;
- makes somebody an owner in a messenger or lets a person write;
- makes a backup, restores one, or deletes everything,

unless they were recognized less than a minute ago and have not left since. The time of the
phone does not matter for that either. Refusing and taking away needs no proof, and a group
none either, because it gets nothing private.

**Without a screen lock.** The lock cannot be turned on without one. If the owner removes
it later, the app stays closed and says why. It offers to set up a new one (Android) and
to open without a lock, which turns this setting off. Staying closed for ever would lose
the data of the owner. Opening like this gives nothing away: the system lets only somebody
who knows the code remove it, and the code would have opened the app as well. It never
happens silently, so the owner learns of it.

**What it does not stop.** Whoever holds the phone while it is unlocked can read notices,
if they show what is in them, refuse a request and stop a run. For five minutes
after the owner opened a picker from the app, or on Android a link, coming back needs no
proof. A conversation by voice stops in front of the door and goes on behind it. A live call also
goes on while the phone is locked or another app is open, like a telephone call: until it
ends, whoever is near the phone speaks as the owner. Actions that ask still wait for a
finger on the card, behind the door, and a spoken yes counts for nothing. After ten minutes
without a word the call ends. Whoever has the open app can read all chats, write to the
agents, answer their requests and change other settings, such as the mode for permissions,
MCP servers and routines.

Without the lock, a minute is enough to make an access key, to sign in from another device, or
to make a backup without a password and take it along. Keys and devices are listed under
*Connect, Advanced, Who has access* with their last use and can be removed there.
Nothing tells of a backup afterwards.

Turning the lock on and off asks once. *Delete everything* turns it off with all other
settings.

## Secrets

- They are stored in the Keychain or Keystore, never in the configuration, the
  database or logs. What somebody writes into a chat is in the database, also when it is
  a password. In the address of an MCP server only what looks like a key is recognized as
  one, as described above. The rest of the address stays in the configuration.
- The log is in memory only, for a report that the user reads and sends. It has nothing of
  what somebody has said: errors that repeat the text they are about are cut, and what
  looks like a key is removed. Of what the phone or a plugin refuses it has the type and the
  code (`kindOf`), never the message.
- A provider key is bound to the host it was saved for. Changing the address of a
  provider does not send it elsewhere. The password of an email account is bound to its address and its servers.
- A server that the user sets up may be without encryption, wherever it is: one with models, an MCP
  server, one that searches, the one of Signal. Not everybody who rents a computer has a certificate for it. Everybody on
  the way can then read what is sent there, the key too. So the page says it below the address, a card
  of `mcp_manage` does, and the accounts and MCP servers that came like that from version 1 are named once after the move.
  Nothing is sent without encryption by mistake: an address without `http://` in front gets `https://` unless it is at
  home, and a company that the app knows is reached at its own address only with it, whatever the configuration says. For
  all of these, `isAtHome` judges by the spelling what is at home: addresses of private networks and of a VPN such as
  Tailscale, and names that only exist there. The other machines of the user follow the rules of Hermes and OpenClaw
  instead.
- Tools never return secrets to the model, and the environment of the sandbox does
  not contain them. In logs, errors and exports, everything that looks like a secret is hidden (`redactSecrets`). In what an agent
  works with, which is the output of a command, the code of a page and a summary (`redactForReading`), links stay whole and lines that
  only name a secret stay as they are. The log and an export without secrets (`redactForSharing`) also hide what stands behind names like
  `TODOIST_TOKEN=`; a setting is not refused for such a name. The second model of the mode `smart` gets no key with a
  known shape, and sees everything else of an action, because it has to judge all that does something. Where a value was hidden in an output, a sentence below tells the agent not to save it like that.
- The model cannot add an MCP server without a yes, change permissions, approve its own requests
  or read the settings of the gateway. The two ways around, a client and a chat on the same
  phone, are closed as described above.

## Backups and what others can see

| Where | What is in it |
|---|---|
| Backup of the app without a password | Chats, memory, files and settings, for everybody who gets the file. No keys, and nothing of deleted chats, except for copies of their files that an agent still has in its workspace |
| Backup of the app with a password | The same and the keys, encrypted (Argon2id, ChaCha20-Poly1305). A short password can be guessed |
| Backup of the phone | Chats, memory, files and settings, perhaps also text of deleted chats, no keys and no saved sign-ins of the browser. Android makes it only where it is encrypted with the lock of the phone. On iOS the settings for iCloud and the computer decide |
| Copy of a damaged database | All chats, readable, also deleted ones. The app says so before it shares it. A backup that is made while the chats are damaged has it too, and the app says that |
| Notices | The text of the agent, unless *Settings, Notifications* says otherwise or the system hides it on the locked screen |
| App switcher | The page that was open, unless the lock or the private screen is on |
| Search of the system | Nothing. The share sheet of iOS and the launcher of Android learn the names of agents, and nothing they say |

Who may connect to the phone is in none of the backups that the app makes. If somebody has
put a list of clients or the key of version 1 into one, it is left out: after restoring, the
same programs may connect as before.

Everything else is taken as it stands there, and the app says so before it replaces
anything: the owners of the messengers and who else may write, the rules and the mode for
permissions, answers that were given for "Always", whether the gateway is open to the
network and to which web pages, MCP servers, routines, skills and what the agents remember.
Whoever made the backup decides what the agents do without asking. A backup without a
password leaves the keys that are on the phone, and those of MCP servers and of the proxy
of Signal then go to the addresses in it; a key of a model provider goes only to the host it
was saved for. So restore only your own.
