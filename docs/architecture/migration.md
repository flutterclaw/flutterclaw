# Migration from version 1

Version 1 kept its data in `<documents>/flutterclaw`, and the link to WhatsApp beside it in
`<documents>/whatsapp-auth`. Version 2 builds a new data directory in
`<application support>/flutterclaw` and never changes the old data. An update that goes
wrong therefore loses nothing.

## Steps

1. If the new directory exists, start normally.
2. If there is no version 1 data, create an empty one.
3. Otherwise read the old data and write the new directory under a temporary name.
4. Compare the counts of agents, chats, messages, jobs and skills with the source.
5. Store the secrets under their new names in the keychain.
6. Rename the temporary directory. This is the only step that makes the migration
   count, so it can be repeated after an interruption at any point.
7. Show the user what was brought over and what was not. The report stays in the new
   directory as `migration.json`. It has counts and kinds of notices, never a secret or
   something the user wrote.

A damaged line, file or setting costs only itself and is named in the report. When the
phone is locked, its storage is full or the keychain does not answer, nothing has
changed and the app tries again later. The user need not wait for that: they can start
without the old data. The mark `flutterclaw.without-version-1` next to the new directory
remembers it. The page about storage says that the old data is still there, and tries
again when the user asks. What it builds then takes the place of the data by the same
steps as a backup that is brought back, and an attempt that fails changes nothing.

`migrateFromVersion1` in `fc_runtime` does all of this. Call it before
`LocalRuntime.open`, from one isolate of one process only: two migrations at the same
time would remove each other's temporary directory.

The old directory stays. The page about storage shows from the first day how large it is
and until when it is better kept: 30 days after the migration. It can be deleted at any
time, after a question that says what is lost. When the 30 days are over, the inbox offers
it once. The app never deletes it by itself.

What was brought over and what was not stands on one page, at the first start and from then on under **Settings**,
**Storage and backup**, **Moved from version 1**. The report is written once, and much of what it says is put right afterwards. So each
note is judged by the phone as it is now (`openNotes` in `lib/app/parts/moved_open.dart`), whoever has put it right, the user or a later
start:

- One about an account, a service, a messenger, a routine, a permission or an access goes when that works again, is set in another
  way or is deleted, and one about an agent goes with it. The news in the inbox goes with the last of its notes.
- One that only tells what became of the old data stays: what was damaged, too long or
  [not brought over](#what-is-not-brought-over).
- A new key for the access named "Version 1" cannot be told from the short old one. That note stays until the access is removed.

Some things need the user or are theirs to change, so that page does not only tell them:

- Version 1 did not know which account of a messenger is the user's own. The people who
  were let in come over as people who may write, and `owners` stays unset. For each such
  messenger the app asks which of them is the user, and the page of the messenger asks as
  well until there is an answer. Whoever writes meanwhile is asked about with a [card](security.md#channels),
  in the inbox and as a notification. All of this ends with the answer, even if that is "none of these". Where version 1 answered
  everybody, [those who wrote](#where-everybody-could-write) are in that question too.
- Routines that ran every day and now run only on the days in their schedule are named,
  and a tap opens them.
- A routine that waits for a place needs the location at all times, which version 1 did not ask for. It
  is named as well, and its page asks.
- Routines keep what they were allowed: version 1 never asked about a tool, and nobody is there to ask while one runs. See
  [What routines may go on to do](#what-routines-may-go-on-to-do). The user is told once, with where to change it.

## WhatsApp

After the update WhatsApp goes on by itself, as long as WhatsApp still accepts the link. If
it does not, the page of WhatsApp says **Link again**, and nothing else is lost.

The migration turns `channels.whatsapp` on when there is a link with the account that the
phone signed (`creds.json`). It is the number of the user (`mode` `self`), unless version 1 was set up with a number of its
own. The people who were let in are answered again in both cases, also on a phone that had moved in before the app
answered others from the number of the user.

| `dm_policy` of version 1 | Number of the user | Number of the agent |
|---|---|---|
| `pairing` | Only the people who were let in. Others got a code | "Ask me" |
| `allowlist` | The list | The list |
| `allowlist` with an empty list, which let everybody in | Only people the user adds | "Ask me" |
| `open` | Everybody, with few tools for strangers | The same |
| `disabled` | Only the chat with oneself | Nobody |

Where everybody could write to a number of the agent, the user is found [as on the other messengers](#where-everybody-could-write).

The keys are not moved by the migration, because their store needs a key from the keychain.
The agent does it at its next start, before it opens WhatsApp, in one transaction:

| Version 1 | Store of WhatsApp |
|---|---|
| `creds.json`: keys of the device, what the phone signed, push name, routing | The link |
| `pre-key-<id>.json`, signed prekey | Prekeys, with those WhatsApp has already |
| `identity-*.json`, `signalIdentities` | Identities |
| `session-*.json` with a complete state | Sessions |
| `sender-*.json` | Sender keys of groups |
| `lidToPn`, `pnToLid`, privacy tokens | Who is who, and the tokens |

A session that is incomplete, and keys of messages that arrived out of order, are left
behind. The next message of that person cannot be read; WhatsApp is asked for it again, and
it comes with a new session. Files that are too large, links and damaged files are skipped,
and without the keys of the device there is no link to take.

WhatsApp has two ids for everybody, the number and one that ends in `@lid`. Version 1 called a chat by the one that the
last message had come with, mostly the latter, and this version calls it by the number. So the conversations get the number
where `creds.json` knows it, in either of its two lists: writing from another device overwrote a pair in one of them. Two of
the same person become one that goes on, the one that was used last, and one that leads to it, as after a reset.

A phone that moved in before this version could take the link over is not changed
without asking: weeks have passed. The inbox and the page of WhatsApp offer to go on with
the old link, or to leave it. The offer stands until the settings have the link, also when the app ends in between.

The files of version 1 have private keys in the clear. They are deleted once the link works
with its new store. Until then they count as data of version 1 on the page about storage,
which says before deleting them that WhatsApp may have to be linked again.

## Telegram, Discord, Slack and Signal

Version 1 called a chat by the id that came with a message, whatever that was. The adapters of this version know more, and say
with each message where the same conversation could have been before (`ChatRef.formerly`). Before anything is decided about the
message, `OldChats` in `fc_channels` lets it go on at its new place (`SessionService.moveChat`):

| | In version 1 | Now |
|---|---|---|
| Telegram | A group was one chat, with topics or without | *General* is the group itself, so the conversation goes on there. That is also so when a group gets its topics later. The other topics begin anew: nobody wrote down what was said in which |
| Discord | A private chat, a channel of a server and a thread looked the same | A private chat has the same place. A channel or a thread goes on as a group, a thread inside its channel |
| Slack | A channel was one chat | It has the same place, and goes on where the agent answers without a mention. Answers never went into a thread, and one begins anew, also below each mention in a channel |
| Signal | People had their number, where it was known | They have the id that Signal gives them. A message names both |

If there is a conversation at the new place already, as on a phone that had 2.0.0 in between, the one that was used last goes on, and
the other one stays readable behind it, as after a reset. The app can end at any point: the next message does what is left.

Version 1 answered every message in every channel of Discord it could read. So a chat of version 1 that proves to be a group with
its next message is turned on in the settings (`groups`), for every message as it was, unless the user has said something about it
since. A thread turns on the channel it is in, because the rules know only that.

### Where everybody could write

Version 1 answered whoever wrote when its list of people was empty, or when it was told to (`dm_policy: open`). Now somebody who is
not let in gets a code or is [a stranger](security.md#channels), and the user would be one like anybody else: without their
conversation, with few tools and without the results of their routines. So it counts who ever had a private chat on that messenger,
however long ago (`OpenAccess`):

- **Only one, and nobody was on a list:** they are let in (`allow_from`).
- **Several:** nobody can tell which one is the user, so nobody is let in without a word. All of them are in the question which of
  these is you, with the names that version 1 knew. One tap makes that one the owner, and everything goes on for them.

On Telegram and Signal, and on WhatsApp with a number of the agent, a private chat has the id of the person. On Discord and Slack it
has one of its own. There the chats wait (`app.channels.<id>.old_people` in `state.db`) for their next message, which says who is in
them, and before somebody is let in Discord is asked which of the others are private. Nobody is offered any more once the user has
said who they are, or connects another account. Whoever they have turned down stays out.

A program could name its conversation like a chat, such as `telegram:4711`. Version 1 noted that a program had been the first there and
nothing more, so it can still be the chat of the user. It is left out only where nobody seems to be in it: when the messenger has no
ids like that, and on Telegram, beside another chat, when nobody has pressed Start in it, which a bot gets as the message `/start`
before any other. Elsewhere nothing tells, so it counts, and the user is asked: without their own chat, somebody else would pass for
them.

### What routines may go on to do

Each routine of the agent that was active gets the permissions that the switches on its page stand for (`ApprovalRule` with a
`routineId`), also the heartbeat and those that come of rules, watchers and places: `calendar`, `contacts`, `location`, `health`,
`activity`, `clipboard`, `camera`, `media`, `open`, `run_shortcut`, `browser_act`, `email`, `http_request` and `send_message`. The user sees them there and can take each of them away.
`version1_routines_test.dart` in `fc_phone` compares this list (`RoutinePermissions.before`) with every tool there is: what did in version 1 what needs a permission in
a routine now is in it, or has its reason there. `browser_script` is not in it, because a script can send anything anywhere. A tool gets
none when all that did the same in version 1 was turned off, and where only a part was, the rule in `approvals.tools` still
forbids that part. What the [table](security.md#what-each-surface-may-do) refuses in every routine stays refused, and apps to operate have to be named on
the page of the routine.

A routine that asks the same services each day, for the weather or for prices, makes their addresses itself, which it could not do
any more after the first answer. So it may go on to open the sites that its old conversation (`cron:<id>`, `automation:<id>`,
`heartbeat:main`) opened of its own accord (`sitesOpenedBy`): those in its task, and those that nothing in the conversation had named
before, no page, no result and no summary. In that of a rule the messages count as text of others as well, because what set it off
stands there. It is the site as [everywhere](security.md#addresses-the-agent-puts-together), host and port, and of more than 30 the
last ones.

What a routine may do with a tool of an MCP server is for the tool as the server describes it, which is not known before the server was asked. So
the migration leaves a note (`app.mcp.routines.<name>` in `state.db`) with the address of the server and the routines. The first
list of tools makes permissions of it (`McpMovedRoutines`) and removes it. What the server changes later has to be allowed again. Tools that
say that they destroy something are among them, as in version 1, which did not look at that. Until that first contact the card on which
an agent changes the task of such a routine names the service under "May use without asking".

### Where results of routines go

Version 1 told the agent to send each result to the chats that were in use on the messengers, whoever was in them. Now a routine has one
place, which must not be somebody else's. Of the private chats that version 1 still had on its list, where one stayed for 30 days after
its last message, `chatForResults` takes

1. the one with an account that the user has called their own, or with their own number on WhatsApp. Then no other one on that
   messenger counts;
2. otherwise the only one with somebody who still may write. Where everybody may, a chat with a stranger could be the user's as well,
   but not one that [only a program](#where-everybody-could-write) seems to have used. Who is in a chat of Discord is known with its
   next message, and on Slack too, if there is more than one chat or person. Somebody who links WhatsApp anew with a number for the
   agent lets people in after the update, so there it must be a single person.

The settings can name somebody by another id than version 1 had, such as the one of Signal without a number. A message of theirs
tells that it is the same person (`ChannelHub.idsOf`). Two chats with one person count as one, the one used last.

While nobody can tell, the results are in the app and the chats wait (`migration.results` in `state.db`). `ResultsLater` looks again
after each change of a messenger and each message in one of these chats. A routine that somebody has changed since is left as it is.

## Time and space

Every message is indexed for searching, by words and by groups of three letters. So
`state.db` becomes up to four times as large as the text of the chats, and larger for
Chinese or Japanese. The migration needs that much free space next to the old data, and
the time grows with the text, by about a second for each megabyte. Pictures are only
copied. No more than one line of a transcript is in memory at a time.

## What becomes what

| Version 1 | Version 2 |
|---|---|
| `config.json`: `agent_profiles` | `agents/<id>/agent.json`. The agent that was active becomes `default`, because it answered in the channels. The others get an id made from their name. Temperature and longest answer come with them when they are not the 0.7 and 8192 that version 1 set by itself. Version 1 wrote a model into each of them and changed it in all together, so one with the default model gets none: it follows the default |
| `config.json`: `model_list`, `provider_credentials` | `providers.<id>` and the keychain, [as version 1 used them](#accounts-and-their-keys). Keys found in plain text move to the keychain. The other models of the list become `model.fallbacks`, in their order, because version 1 tried them by itself; with only one model the setting stays unwritten |
| `config.json`: `channels` | `channels.<id>`, with the people who were let in and their names. `dm_policy: open` stays, with few tools for people who are not on the list. An empty list of people, which let everybody in, becomes "ask me", and with the user's own WhatsApp number nobody is asked. [Who wrote](#where-everybody-could-write) can be let in all the same. A group with a conversation goes on for every message that reaches the bot, on Slack only for the people of the list if it had some. The user is told |
| `config.json`: `channels.signal.api_url` | `channels.signal.url`. A name and a password in it, for a proxy in front of the server, go to the keychain as its sign-in (`channel_signal_login`), written as they were: version 1 sent them like that |
| `config.json`: `tools.disabled` | `approvals.tools` with `deny`. When several old tools are one now, only the actions that do the same are turned off, such as `camera(video=true)` for the video recording. Where a rule cannot name them all, as for the screenshot, the whole new tool is |
| `config.json`: `live_voice_name`, `live_voice_model_id` | `voice_call.voice`, when another voice than the usual one was chosen for calls, and `voice_call.model`, when one was chosen |
| Dictation sent what was said after three seconds of silence | It still does. *Send what I dictate* on the page *Voice* turns that off |
| The accessibility service, with which an agent could operate every app | The user allows each app by name. Every app can be allowed but FlutterClaw itself and the lock of the phone, see [security.md](security.md#the-screen-of-the-phone). A phone that answers all the time switches its screen on for this without being told |
| `config.json`: `gateway` | `gateway.*` with the same port. It is open to the network (`lan`) if it was, which needed a token, and the user is told. `webhook_enabled: false` turns the API server off. `auto_start` also decides `energy.mode`: `always`, or `open` if it was off; the page "Let your agents stay on" of the first start has the switch for it. The old token goes to the keychain as `gateway_version1_token`, for the gateway to make an access key named "Version 1" of it. One with fewer than 16 characters is one the user made up: it goes on too, and they are told that others in the network might guess it |
| The token of ClawHub in the keychain | `skills_hub_token` there |
| `config.json`: `heartbeat` | A routine that [does what is in `HEARTBEAT.md`](runtime.md#the-heartbeat), at the same interval, from 5 minutes to a day. It goes on if the heartbeat was on, and is paused if it was off. Nothing if `HEARTBEAT.md` says no more than the template. The user is told |
| `config.json`: `mcp_servers` | `mcp_servers.<name>`. Tokens, headers, variables and addresses with a key in them go to the keychain. A name and a password in the address become the header that the requests had. Headers that every request has anyway are left out. A server started by a command waits until the user allows it on its page, and for Linux if that is missing. One without encryption goes on, and the user is told if it is outside the home network |
| `config.json`: `email_accounts` | `email_accounts.<id>`, always encrypted, with the password from the keychain. Version 1 had no page for them, so only who wrote them into the file has any. Without a password, or without usable servers, the user is told |
| `workspace/sessions/*.jsonl` | Sessions and messages in `state.db`, chats without an index entry included |
| `rewind` and `compaction` entries | Hidden and summarised rows, as in version 2. They are replayed in order: what was taken back stays away, and nothing else does. The numbers in them count what version 1 had in memory. After a restart or a summary that was not always the conversation, because it brought back messages that had been taken back and left out later ones, so the memory is replayed as well |
| Web address `POST /v1/tasks` | The same address, port and key. A program goes on in the conversation it names, whatever the name is: version 1 noted by which way the first message came (`channelType`). A name like that of a chat on a messenger (`telegram:123`) stands for that chat as before, and it [can be the one of the user](#where-everybody-could-write). None is refused because others run. Any name of the phone is taken there, as a tunnel needs it |
| Conversations before a reset | Ended sessions that lead to the present one, also when that is still empty because `/new` was the last thing in a messenger. The empty one keeps its model, is not counted, and is where the results of routines go on arriving |
| `agent:<agent>:…`, and `…_bg_<time>` of a task that `/bg` started | Conversations of helpers, which are not among the chats of the user. In a messenger they are no chat: nobody has that id |
| Tokens and cost in `sessions.json` | They stay with the conversation, for `/usage`. How many requests there were, and on which days, is not known |
| Session key `telegram:123` | `agent:default:telegram:direct:123`, or `group` when the chat id is one. On WhatsApp a person has [their number](#whatsapp) there. Where version 1 knew less about a chat than this version, its conversation goes on [with the next message](#telegram-discord-slack-and-signal) |
| Images and documents inside messages | `media/` |
| The home directory in Linux | The home of `default` there, when Linux is installed again; on an iPhone its directory `flutterclaw-1`. All agents had one in version 1 |
| `SOUL.md`, `IDENTITY.md` | `SOUL.md`; name and emoji go to `agent.json` |
| `BOOTSTRAP.md` | Not copied. If it says something, the first conversation was not finished, and the agent [goes on with it](runtime.md#the-first-conversation) in the next empty chat. Version 1 had told it to empty the file at the end. It had not told an agent that was made in the app, so its file, `Welcome! This is your first interaction with …`, stayed for ever and says nothing |
| `USER.md`, `memory/MEMORY.md` | `memories/USER.md`, `memories/MEMORY.md`, split into entries. Version 1 put up to 20,000 characters of each into every prompt. So when one is longer than the usual limit, `memory.memory_char_limit` or `memory.user_char_limit` is raised, to what the agent with the longest needs and as much again as a new agent has, up to 20,000 |
| Entries and instructions that [look like orders](security.md#untrusted-text) | They are in the prompt as before, word for word. `origins.json` has the digest of each entry and each line, so what is changed or added later is judged by itself. Without the characters that nobody sees |
| Entries beyond 20,000 characters | `workspace/memory/imported-<date>.md`, and the user is told how many |
| `memory/YYYY-MM-DD.md` and all else there | `workspace/memory/`, where the agent finds [older notes](runtime.md#older-notes) |
| `AGENTS.md`, `TOOLS.md` | `workspace/AGENTS.md`, with the tools as a section. What one of its releases put into any of these documents by itself is left out |
| Other files of the agent's workspace | `workspace/`, without the records version 1 kept there (`automation/rules.json` and the like, which become routines) and the copies of transcripts in `sessions/` |
| `automation/rules.json`, `watcher/watchers.json`, `geofence/fences.json` | Routines that start [because something happened](runtime.md#what-starts-because-something-happened). A rule and the watcher or place that set it off become one, with the tasks of the rules it led to. A rule that waited for a scheduled task starts [after that routine](runtime.md#what-starts-because-something-happened), and results go where those of scheduled tasks go. What version 1 had copied to another agent comes once. What only noted that something happened is paused, because nobody said what to do then, and so is what waited for something that version 1 never told it. A watcher that looked more often than every 5 minutes looks every 5 minutes, one of a page in the home network goes on there, and of more than 20 places the rest are paused |
| The path of the old workspace in skills, notes, tasks and conversations (`/data/user/0/…/flutterclaw/agents/<uuid>/list.csv`) | It stays in the text, and the tools for files take it for the same file in `workspace/`, on every phone. Version 1 had named this directory in each prompt. That of another agent is refused, as it was there: `origins.json` says which one the agent had. `…/flutterclaw/workspace`, from the time of a single agent, counts for all |
| Reminders that were planned (`schedule_reminder`) | [Reminders](runtime.md#reminders). On Android fc_native reads the list of the plugin that kept them, once; on iOS the system still has them |
| `skills/<name>/` | `skills/<name>/`, unless a bundled skill replaces it |
| `cron/jobs.json` | Routines. One that repeats goes on with its next time, and one with an interval keeps the minute at which it ran. A step larger than its field (`*/60`, `0 */24`) becomes the first value of the field, as version 1 read it, and weekdays that end before they begin (`5-1`) are written one by one. A single date that has passed runs once at the first start, late, as version 1 did it, unless version 1 stopped in the middle of it. A day of the month together with a weekday still has to match both, which cron says as `*/31,1-7 * 1`. Results [go to a messenger](#where-results-of-routines-go) as soon as it is known which chat there is the user's; until then they are in the app. A weekday or a day of the month now counts: version 1 ran `0 9 * * 1` every day, because it took the other field for a match. The user is told about each. They are paused if their schedule cannot be read or cannot be said in cron (`13 * 5`, only a Friday the 13th), if they belong to an agent that was not active and so never ran, or if they may have run already |

## Accounts and their keys

Version 1 had a list of accounts and a list of models, and sent the key of an account to whatever address stood next to
the one or the other. This version binds a key to one host. So an account at another address than the usual one of its
company becomes a server of one's own, and everything that got a key keeps it (`provider_import.dart`):

- **The account** of a model is that of its company. When there were several, version 1 stored which one the user had picked
  for a model, and did not look at it. That one counts only if the company itself has no account any more, because then the
  model did not answer.
- **The address** is that of the model, then that of its account, then the usual one of the company. A company without
  one was OpenAI for version 1, so an account "Custom" without an address becomes one there. Models of Zhipu, Volcengine
  and Qwen, which could only be written into the file by hand, become servers of one's own at the address version 1 used.
- **A model at another address** than its account got the key of the account all the same. That server gets it here too.
- **Amazon Bedrock** answered in the region of the account, whatever region stood next to a model. Its models all go to
  the account. A region that was written in capitals is the same region.
- **The key of a model** went before that of its account. Here an account has several keys, which are tried in their
  order, so the one that the model in use had comes first: its own, or else that of its account. In use is the model of the
  agent that was active, then the default model, then those of the other agents.
- **Further keys of a company** ("Key rotation") were stored in version 1 and never sent. They come after the others, if all
  accounts of the company were at the same server. If not, nothing says to which one they belong, and they stay out.
- **The name of a model** stays as it was, also when it begins with that of a company, as `groq/compound` does. Only the
  company itself, apart from OpenRouter and Groq, knows none with its own name in front, so there it goes: `openai/…` at
  OpenAI.
- **Without encryption** a server goes on, also outside the home network, and the user is told which one it is
  (`addressNotEncrypted`), see [security.md](security.md#secrets).

Only an address that is none, or that has a password or something behind a question mark in it, turns an account off. The
user is told what is wrong with it. The account keeps its id, its name, its key and the rest of its address, and is in the list of
accounts as not connected. So the agents and chats with a model there go on once it is connected again, from the note or from its
page. One whose address is none is in no list, and its note leads to the accounts. It never answered, and whoever enters it again
makes a new one.

## Shortcuts of Apple

A shortcut made for version 1 got a JSON object with `runId` and `callbackUrl` and opened that link as its
last step. `run_shortcut` still puts both into an input that is a JSON object, and into an empty one, and takes
`flutterclaw://callback` with the right id as the answer. The link does nothing else in the app. An input that is plain text
stays as it is; version 1 never sent one.

## Sign-ins of the browser

What the browser of the agents was signed in to last stays: it is the same store of the system.

The browser profiles that an agent had saved under a name with `save_profile` (`browser_profiles/*.enc`) become saved sign-ins of the
same name, which `browser_sign_ins` loads. The app does this itself (`OldSignIns`), after the agents have started, because the files and
their key belong to the phone and not to an agent. It happens once, also on a phone that has gone through 2.0.0, as long as
the files are there. A name that exists already wins. One that cannot be read, such as a cut file, is left out and stops no other.
When the app ends in between, the storage is full or the keychain is locked, it is not done: the next use and the next start try
again and leave alone what is there. The old files stay as they are until the data of version 1 is deleted; only a name that an agent
deletes before all are taken over goes there too, or it would come back. Version 1 knew the `localStorage` only of the page
that was open; that of the others stays as it is when the profile is loaded, and the answer says so.

When the user deletes the data of version 1, the profiles are taken over first (`Replacing.deleteOldVersion`). If that fails, the
rest is deleted to make room and it is tried once more. If it still fails, their folder and their key stay, the user is told, and
can delete again later. **Delete everything** and **Sign out of all websites** do not wait for that.

## What is not brought over

What a user made or set up and will miss is told after the update, by name where there is one
(`leftover_import.dart`): rules, watchers and places without a successor, the action center, plugins
and the search service. Whoever comes from an iPhone or iPad, or had Linux
on Android, also reads that Linux has to be installed once more, until it is. The rest is only listed here.

The app for Android has the id and the key of version 1, so it is installed over it and over every version
2, and the rights that the user gave stay. The names of the services that the user switches on in the
settings must not change, because Android keeps the switch by the name. So the accessibility service has the name of
version 1, `ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService`. Version 2.0.0 called it `.screen.ScreenService`, and that
one stays for whoever switched it on there. Only one of the two works and is listed; the app switches the other one off at its
first start (`AccessState.kt`). Nothing else that version 1 had is remembered by its name.

At the first start the Live Activities of version 1 are ended on an iPhone, because nothing draws them any more, and Android forgets
its channels for notifications.

- OAuth connections of version 1: they could not be created in the app and none of their
  code worked.
- Rules, watchers and places that nothing here corresponds to: a page without an address that may be opened, a file
  outside the workspace, a rule with a condition that no trigger has. The page "Moved from version 1" names each with its
  reason.
- The action center, a list in which an agent put things aside for the user. What was not
  dismissed is written to `action-center.md` in the workspace of the agent, or to
  `action-center-version-1.md` if a file of that name is there.
- Another default conversation for `POST /v1/tasks` (`webhook_default_session_key`), which only the file could set. A task
  without a `session_key` goes to `webhook:default`.
- Plugins of a workspace. Their files are copied with the workspace and nothing runs them.
- A limit of 20 or 40 steps for each answer. Version 1 set these by itself, so the agent
  gets the limit of version 2, which is 120. Any other limit counts three times, because version 1
  went on by itself twice.
- `/unsafe` without a word, which allowed the next call that was refused: a card asks about each one now. `/unsafe on` and `off`
  are other names for `/yolo`, and some commands never run. `/sh`, `/doctor`, `/export` and `/agent` are for the owner now, and `/btw`
  and `/rewind` work as before.
- Provider cookies, and further keys of a company that [belong to nobody](#accounts-and-their-keys).
- What was installed in the Linux of an Android phone, for example with `apk` or `pip`. The home directory moves when Linux is
  installed again, and the old system is deleted then.
- The WebSocket of version 1, but for `connect` and `chat.send`, which [go on](openclaw.md#programs-made-for-version-1).
- What was installed in the Linux of an iPhone. Version 1 had one for another processor. The files of its machine are
  deleted at the first start, and Linux is installed again when the user wants it. Its home directory and the files it
  shared with the app then move to `flutterclaw-1` in the home of `default` (`OldSandbox.swift`).

Version 1 listed Perplexity as a search service, but its code only answered that it was not yet implemented, so nothing
is lost with it. Whoever had turned it on is told that the agents search with another service.

## From 2.0.0

The data of version 2.0.0 is opened as it is. `state.db` and `client.db` go to the new schema by their
`user_version`; `config.json` is not rewritten, so that a setting it does not have has the value that is usual now, and
one that was chosen stays. `packages/fc_daemon/test/fixtures/home-2.0.0.tar.gz` is a home that version 2.0.0 wrote and that ended in the
middle of its work, and `update_test.dart` opens it: nothing is missing, what may have been done is not repeated, and the
second start does nothing.

One thing is put right: a routine for which an agent had named a toolset had only a few others beside it, and has all its
ordinary tools now. A routine that a client restricted stays restricted.

### What 2.0.0 had left behind

The migration of 2.0.0 knew less than the one above. A home that it made gets the rest once, at the first start of this
version, as long as the data of version 1 is still on the phone. `moveRestIn` in `fc_runtime` does it, before
`LocalRuntime.open` and in an isolate of its own, like the migration. `isRestMissing` tells whether there is reason to: the
`migration.json` that 2.0.0 wrote has no `version`, and that of this version has 2. So nothing is missing in a new home, in
one that this version moved in, and in a backup that was brought back, which has no `migration.json`.

The importers run once more, into a home beside the real one, and only these pieces are taken from there:

| Piece | Comes over if |
|---|---|
| Rules, watchers, places | their agent is still there. They are paused when there are too many routines or places already |
| The heartbeat, and routines with a day and a weekday or a step larger than its field | 2.0.0 had paused the routine, and nobody has changed it |
| [What routines may do](#what-routines-may-go-on-to-do) | nobody has changed the routine |
| Conversations on WhatsApp under the number of the person | version 1 knew it |
| Conversations of helpers and programs that 2.0.0 took for some of the user | nobody has written in them since. What `/bg` had started in a messenger leaves it anyway, and is a chat of the app if somebody has |
| Results of a routine to a messenger | nobody has changed the routine, and it is the same bot or number. [Which chat](#where-results-of-routines-go) depends on who may write now. For WhatsApp, which 2.0.0 did not have, they wait until it is set up, with the old link or a new one, and somebody can write there |
| Who wrote [where everybody could](#where-everybody-could-write) | it is the same bot or number, there is no fixed list, and the user has not said who they are. The only one is let in if nobody else has been since, nobody was taken off the list, and they were not turned down |
| The address of a Signal server with a name and a password | 2.0.0 had left it out, and nobody has entered another one or another number since. Signal is turned on again if it was on |
| Services that are programs | no service has their name. They wait for consent |
| Services that 2.0.0 had turned off: with headers, with a key in the address, without encryption | it had said so, and they are still off and at the same address, whatever stood behind its question mark. They become what the migration above makes of them, with everything that belongs to their name. A token that the user has entered since stays |
| Services that 2.0.0 had left out because of an `@` in the address | it had said so, no service has their name, and none that has ever answered is at the same address |
| A key that 2.0.0 had left readable in the address of a service | the address is still the same. The key goes to the keychain, and stars take its place |
| Headers of a service that the user has turned on since, and the sign-in from its address | it is still at the same address. The sign-in only if it has never answered and has no token. What 2.0.0 had cut off the address does not come back: the user has made it work without |
| Groups without a mention | it is the same bot or number, and the user has not said yes or no to the group. Of the people who may write there, those who still are let in |
| Rules for tools that were off | everything that 2.0.0 wrote for the old tool is still there, and the user has no rule for the same tool. The finer rules take the place of the wide ones |
| The opening to the network | the gateway is on or off as 2.0.0 left it, and nobody has said how far it reaches |
| The web address for tasks, if it was off | nobody has said anything about it |
| Other models as stand-ins | the model they stand in for is still the one of version 1. Only those with an account that is still there |
| A model whose name or account 2.0.0 wrote down wrong, or whose account it did not know, also in single conversations | it still says so, and the account is there |
| The default model, in every agent that had it | the agent and `model.default` still have that model. 2.0.0 had written it into each, so that another default changed nothing for them |
| Temperature, longest answer and steps of an agent | the agent has none, or the number of 2.0.0 |
| Name and emoji of an agent that `IDENTITY.md` has as `**Name**: Luna` | the agent still has those that 2.0.0 had found instead. It keeps its id |
| `AGENTS.md` and `TOOLS.md` as the first releases of version 1 wrote them, and the line "Not yet defined" | they are still there word for word. 2.0.0 took them for the words of the user, so these go |
| Entries and instructions that [look like orders](security.md#untrusted-text) | nobody has changed the entry or the line. They are in the prompt again |
| Which folder an agent had in version 1, for [the paths](#what-becomes-what) that name it | the agent is still there |
| Accounts that 2.0.0 had turned off because of their address | it had said so, and they are still off and at the same one |
| Why an account or a service is off, which 2.0.0 did not say or said wrong | it had said that it is off, and it still is. About one that the user has turned on, nothing is said any more |
| Accounts of Zhipu, Volcengine and Qwen, and those without an address, with their keys | the empty entry of 2.0.0 is still there. Where the account is there already, only their keys come, behind those that the user has changed |
| The key of the account for a server that a model named | the server has none yet, and the account still has this one |
| The order of the keys | nobody has added, renamed, moved or paused one |
| Amazon Bedrock in a region that was written in capitals | account and key are as 2.0.0 left them, in the region that it took instead |
| Models of Bedrock in another region than their account, of agents and of single conversations | they are as 2.0.0 wrote them. The servers that it had made of these regions go: they had no key and never answered |
| Email accounts, model and voice of calls, `memory.flush_min_turns`, the token of ClawHub, the action center, names of tasks that programs start | nothing is in their place |

What the user has done with 2.0.0 counts more. Nothing that they changed or deleted comes back, and an agent that is gone gets
nothing, nor does a messenger that was removed or has another bot. What acts by itself comes neither freer nor stricter than with
the migration above.

**What the agents knew** needs nothing of version 1. 2.0.0 had put the notes of single days, and all facts beyond 2,200 characters
of `MEMORY.md` and 1,375 of `USER.md`, into `agents/<id>/memories/daily`, where neither the agent nor the user could open them. So
`RestOfMemory` brings them back whenever the runtime starts and finds this directory, also without the old data and in a backup of
2.0.0:

- The facts go into the memory again, behind what is there now, and none comes twice. One that was deleted with 2.0.0 stays away.
- While nobody has set `memory.memory_char_limit` or `memory.user_char_limit`, they are raised [as above](#what-becomes-what). Agents
  in the trash count too, so there is room for one that is taken back later. A limit that the user has raised counts, and only as many
  come back as fit. Whoever has made the memory smaller than usual gets nothing back into it.
- The notes, and the facts that do not fit, go to `workspace/memory/`, where they are [older notes](runtime.md#older-notes). If the
  agent has a file with the same name by now, they get another one.
- The note about facts that did not fit says how many are left, or goes.

It also puts the facts back into the prompts that 2.0.0 had left out there because they [look like orders](security.md#untrusted-text).
Neither 2.0.0 nor this version lets anybody write such a fact. So those that an agent has when the start finds no texts in its
`origins.json` are from version 1, and what gets into the memory later is left out. That cannot be said of `AGENTS.md`, which the
agent writes itself. Without the old data its suspicious lines stay out until the user writes them again. The first builds of this version
have noted in `state.db` (`version1.texts`) which document was from version 1. Where it still is that one, its lines stay in the prompt.

Conversations on Telegram, Discord, Slack and Signal need nothing of this. They go on [with the next message](#telegram-discord-slack-and-signal),
whichever version brought them over. But what happened with 2.0.0 stays:

- A conversation that began with it, because the old one was not found, does not become one with the old one. The newer one goes on.
- A conversation that somebody had ended with `/new` just before the update has gone on. The results of routines arrive in that chat
  again, but the conversation is not ended a second time.
- Tokens and cost of the time before 2.0.0 are not added. These conversations have counted anew since.
- Results that were in the app instead of a messenger are not sent there afterwards.
- What somebody wrote where 2.0.0 did not answer, such as in a channel of Discord, was not kept and gets no answer.
- Whoever was turned down when it asked about them stays out, also if it was the user. The page of the messenger can add them.

Four things of the migration above do not come:

- A single date that was over when 2.0.0 came stays paused. It is too long ago now.
- `energy.mode` stays as it is. The usual value already means all the time once there is an agent and an account, and
  "only while the app is open" would take it away from messengers that 2.0.0 kept connected.
- A messenger that was open to everybody goes on asking about new people. Nothing opens to strangers without a word.
- Plugins are not mentioned: the user knows by now.

The app can end at any point:

1. The attempt is counted in `migration.json`. After three that ended the app nothing new is begun.
2. Everything is worked out beside the home, in which nothing has changed.
3. The new secrets go into the keychain.
4. One transaction stores the routines in `state.db`, with a note (`migration.rest`) of what is left to do in the files. After an
   interruption before this it begins again. After a later one the next start goes on from the note, also without the old data
   and after the third attempt.
5. Each value in `config.json` and `agent.json`, and each document, is changed only if it is still the one that was expected there. The note has only a
   digest of that one, and `config.json.bak` becomes the same as `config.json`: 2.0.0 had left keys readable in the addresses of
   services.
6. `migration.json` gets its `version`, and under `later` what has come, if there is anything to tell.

A locked keychain or a full phone postpones it to the next start and does not count as an attempt. The agents start in any case.

The inbox then says once that more from version 1 has arrived, with how much, and a tap shows the notes about it. For somebody who
sees the news about the server above the chats, that card says it as well. The first steps do not come back.

`packages/fc_daemon/test/fixtures/moved-2.0.0.tar.gz` has two homes that the real 2.0.0 made of the same data of version 1, which is in it
too: one as it was left, and one with which somebody has lived. `accounts-2.0.0.tar.gz`, `keys-2.0.0.tar.gz` and `picked-2.0.0.tar.gz`
are other phones, with the accounts, keys, models and services that 2.0.0 turned off or got wrong, and `knowing-2.0.0.tar.gz` is one
whose agents know a lot. `rest_test.dart`, `rest_accounts_test.dart` and `rest_documents_test.dart` compare what 2.0.0 left with what
this version makes of that data. So they fail when the migration learns something new, until it is decided whether these homes get
that as well.
