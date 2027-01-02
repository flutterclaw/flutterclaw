# Runtime

`fc_runtime` is the agent. This page explains the decisions behind it; the
contracts themselves are documented in `packages/fc_runtime/lib/src/api`.

## Data directory

```
<application support>/flutterclaw/
  config.json                 settings, never secrets
  state.db                    sessions, messages, prompts, jobs, deliveries, usage
  gateway.db                  signed-in clients and access keys (fc_gateway)
  whatsapp/whatsapp.db        the link to WhatsApp and its keys (fc_whatsapp), in no backup
  media/<ab>/<sha256>         attachments, stored once per content
  spill/<session>/<call>.txt  tool results too long for the model, kept for a day
  cache/                      model catalog, models of own servers, skill hub; safe to delete
  revoked-skills.json         repositories of harmful skills, beyond those the app came with
  agents/<id>/                one directory per agent, shaped like a Hermes home
    agent.json                name, color, model, limits
    origins.json              its directory in version 1, and which of its texts are from there or from the user
    SOUL.md                   personality, written by the user
    memories/MEMORY.md        notes of the agent, entries separated by §
    memories/USER.md          what it knows about the user, same format
    skills/<category>/<name>/SKILL.md
    workspace/                the only place file tools can reach
      AGENTS.md               standing instructions
      memory/                 older notes, such as those of version 1 for each day
      attachments/            copies of files that came with messages
      .trash/                 deleted files, and what files said before an agent changed them
      .skills/<agent>/<name>/ copies of skills, where commands find their scripts; safe to delete
```

Secrets live in the Keychain or Keystore. `state.db` never stores absolute
paths, because iOS changes them with every update.

One runtime uses the directory at a time. `state.db` is locked for as long as it
is open, so a second runtime is refused, in the same process or in another one,
and a process that died leaves nothing in the way.

## Start, stop and housekeeping

`LocalRuntime.open` reads the store, begins a new epoch, builds the parts and
then starts them in this order: tools, MCP, prompts (which recover what the last
process left), deliveries, routines, housekeeping. It returns when the runtime is
ready. Everything slow, such as the first look into the keychain, goes on in the
background. Channels are attached afterwards; until then their messages wait.

`close` stores new prompts without starting them, lets running turns finish for
the time it was given, stops them otherwise, and then ends the other parts, the
database last. Nothing is lost when the process dies instead: that is what recovery
is for, and it is tested by copying the directory in the middle of a turn, a tool
and a delivery.

There are no periodic timers. An idle runtime has at most one timer, for the next
routine, besides the alarm it sets with the platform.

The housekeeping runs at most once a day: 20 seconds after a start when it is
due, or else when something woke the runtime anyway, such as the end of a turn,
an alarm or a charger. It waits while prompts are open or the phone has to save
energy. It removes old bookkeeping, stored tool results, files, agents and skills
that were deleted 30 days ago, versions of files as old as that, and attachments nothing refers to; then it refreshes
the model catalog. Attachments from before a database was set aside stay as long as that file: its chats may need them.

## What changed

`ClawRuntime.events` tells clients which list to read again (`CatalogChanged`).
What belongs to one agent carries its id, and tools are announced for each agent.
What all agents share carries the id of the default agent. Changing a setting
announces `config` and the lists built from that section, such as `tools` for
`mcp_servers`.

## Sessions

A session is one transcript with a permanent id, `YYYYMMDD_HHMMSS_<8 hex>`. What
routes to it is its *key*, `agent:<agent>:<channel>:<chat type>:<chat id>`, which
matches OpenClaw's. Chats of the app and of Hermes clients have no key.

- **Compaction** keeps the id. The replaced rows stay readable and searchable,
  and a summary takes their place for the model. A tap on its notice in the chat shows it.
  Before that, the agent writes down what other conversations should know; see
  [memory](#before-a-summary).
- **Rewind** hides rows. Rewinding to before a summary brings the original rows
  back.
- **Reset** ends the session and starts another one under the same key.
- Both end a turn that was cut off. It could not go on without its messages, and
  what it had done must not be done again in the new session.
- Nothing is ever deleted without the user asking for it.
- **Unread** is a session with an answer that nobody has looked at. One that goes to the
  messenger it was asked in is read there and does not count, unless it could not be
  delivered: that marks the session until the answer arrives or somebody opens it.
- **Archived** is a session that is out of the list until the owner writes in it from the app, a client
  or their own direct chat, or somebody else does in a direct chat. The prompt brings it back as it is
  stored. Messages in a group, routines, other agents and prompts nobody wrote do not.
- **Search** (`SearchStore`) gives each conversation one place, for its best message, before the limit counts: one long chat
  would take all places otherwise. What a search leaves out, such as routines or the archive, is left out in the query for the
  same reason. The app says "at least" when an answer is as long as it can be (`ChatFeedState.isCut`).
  Only when nothing has the words, and each has four letters or more, the index of parts is asked for them inside longer
  words ("versicherung" in "Krankenversicherung"); accents count there. `session_search` tells the model so, and looks for places
  with only some of the words after that.

Two numbers protect clients from acting on old information. `revision` grows with
every change, and a mutation names the one it was based on. `generation` grows
with every turn, so a late tap on Stop cannot stop the next one.

## Prompts and turns

```
submit ─▶ queued ─▶ started ─▶ terminal: completed · failed · interrupted · cancelled
                       │
                       └─ process died, a tool may have had effects ─▶ unknown
```

`submit` returns when the prompt is on disk. A repeated submission by the same
principal returns the stored admission, which makes retries safe for clients and
lets a messaging channel acknowledge a message only once it cannot be lost.

Prompts of one session run in order. In the direct chat of a messenger, plain text that the same person writes
while a turn runs is a note to that turn, see [Steer](#stop-send-next-steer-redirect). What waits there is
answered together: the next turn takes all of it as one message, in the transaction that claims it (`joined_prompts.dart`). Its facts say which message answers what (and, in a direct chat, when it was
written if that is more than ten minutes ago), because the phone may have been away for hours. A voice note is not put together with writing, and
a command or a skill is answered alone. When such a turn goes on after a crash, the message that is
stored in the conversation is what was asked, because the prompt has only the first part. Up to three sessions run at the same time, two
when the phone has to save energy. When its battery is almost empty or it is too hot,
routines wait and people do not; see [energy.md](energy.md).

One state machine runs every turn, for every surface:

1. Store the user message, with the per-turn facts for the model kept apart from
   the text the user wrote. Then read its files; see [below](#files-and-recordings).
2. Read notes the user sent meanwhile (steering). Compact when the last call used
   more than half of the context window, three quarters below 512K.
3. Call the model. Retries and the change to another model belong to `fc_llm`; once
   text was shown it is never taken back. Which others may answer is told
   [below](#when-another-model-answers).
4. Store the answer **before** running the tools it asks for. If that fails,
   nothing runs.
5. Run the tools, up to three at a time when they cannot disturb each other (fewer
   when the phone has to save energy), and store each result as it arrives. Results
   keep the order of the calls.
6. Go to 2 until the model stops asking for tools.

| Situation | Behavior |
|---|---|
| Arguments are not valid JSON | Read them as they were meant when there is only one way to (`json_repair.dart`): a real line break in a text, a comma too many, a code fence. What the model left open was cut off and never runs. Otherwise ask again once, then tell the model; the fourth such answer ends the turn |
| A model works with tools, or is asked again | Over chat completions it gets its own thoughts back (`transport/thoughts.dart`), in the field its server reads and only from the same server and model; else it has forgotten why it made a call. Those that refuse an answer without thoughts get a space for one that has none. A server that does not know the field is asked once more without it, for as long as the app runs. The thoughts count for when a summary comes |
| Arguments of a small model | A blank text for an optional number or choice counts as not given, except where the schema takes `null`. What stands beside the name in `tool_call` instead of in `arguments` is taken; a server gets only names it knows. Our own tools tell which names they ignored |
| A call comes as text, because the server does not read the markup of the model | `fc_llm` leaves it out of the answer (`call_tags.dart`) and the model is asked once to make the call properly. Such a text never runs: it could be quoted from a page. In a code block it stays |
| Unknown tool | Tell the model which tools exist, three times |
| The model takes no tools | `fc_llm` asks it again without them, tells it that it can talk but not act, and offers them again after an hour |
| The model refuses a picture, or so many of them | Leave out all but the newest, then that one too, and ask again. A line about each stays, so later messages of the chat work |
| The content of a request is refused | The turn ends. Its request stays in the chat and is sent again with the next message, which another model can answer. When that one is refused too, the turns that were refused before are left out for good and it is asked once more (`refused_turns.dart`): the filter reads the whole conversation. A line in their place names the tools they had used, and a summary never holds them |
| The provider says that a picture or the whole request is too large (`turn_pictures.dart`) | Make the [copies](#files-and-recordings) that an older chat does not have, then copies of 1,024 pixels, and ask again each time. Only what is still too large is left out: of the whole request the oldest pictures first, or the one that is the largest. A line says why, and names `vision_analyze` where that helps |
| The model refuses the level of thinking | Ask again without one, and remember it. A level goes to every model whose levels are known, also on a server of the user, and to no other |
| The provider refuses a PDF, a recording or a video, or the request is too large or too long since one came (`refused_files.dart`) | Ask again without the newest one, then without the others: of the kinds that its words name, else of those that no answer came after. Only when it then answers, a note takes their place for good, which names `pdf` to an agent that has it; otherwise they stay in the chat. One that is too large goes at once |
| Cut off at the output limit | Continue a text up to four times. A tool call that was cut off never runs: `fc_llm` only names it (`cutCalls`), and the model is told, four times, to make smaller calls. Then the next model is asked once, and without one the turn fails and says why |
| The connection breaks in the middle of the answer | Continue up to four times. What the model then repeats of the last 300 characters, 32 or more, is left out, and otherwise the rest begins on a new line where two words would stick together (`AnswerSeam`). The row keeps what was shown as its text and what the model wrote as its `api_content` |
| Cut off because the window is full | Make room first, then continue. Without anything to summarize, what came is the answer |
| The provider says that it broke the answer off (`finish_reasons.dart` of `fc_llm`) | The same as a broken connection: nothing shown yet means another attempt or another model, shown text is continued, and no call of it runs |
| The answer only says what comes next ("Let me now read the events.") | Say that nothing happened and ask to go on or to finish, at most twice a turn. `announced_action.dart` is narrow: the last sentence has to say that it happens now and not that it does not, and nothing may ask or wait for the user. Where only the last answer arrives (routines, helpers, other agents), it is asked to repeat what was worth telling. A response whose messages are all marked as remarks (`commentary` of the Responses API) counts as well, whatever it says |
| Empty answer | Nudge once after tools, twice after thinking only, then retry and fall back |
| The model only repeats itself | `repetition.dart` of `fc_llm` stops the stream from 16,000 characters on, and knows a loop in a text that was cut from 400 on. It is never continued: the turn fails and says why, people keep what was shown, and the model gets one round of it back. A call that ends in 4,096 blanks is asked for again. Rules and numbers are those of Hermes |
| The output limit went into thinking | Ask once more without thinking, or with the least the model can do, for this one request. Where the window is full, make room instead. The second time the next model is asked, and without one the turn fails and says why |
| The context window is full | Shorten old results, then summarize, as often as it takes. Three summaries in a row that make no room end the turn, and people read that the window is too small. A long chat that is refused with a 400 without any reason is taken for too long as well, once a turn and only when a model can write the summary. The tools are told which results the model still reads in full (`ToolBox.historyShortened`): what went out of the conversation can be read again, and a file that went out is not replaced as a whole before that |
| The same call again with the same result | Warn at two, refuse at five. Counted anew when results were shortened or summarized |
| A tool fails eight times in a row and nobody can be asked | It is refused for the rest of the turn, except commands and pages (`toolsThatMayFail`): their failures are part of the work |
| Eight rounds of tools in a row that bring nothing new (`progress_watch.dart`). A failed command or page with other arguments is new, up to twenty in a row. So is what was read before results were shortened or summarized, for the first three times in a turn | Ask how far it got, without tools |
| 120 model calls | The same |
| Failure | A visible note with the reason and a "Continue" action; the error text never reaches the model |

### When another model answers

A model that does not answer, is overloaded or gone, whose key is refused or whose credit is used up is
replaced by the next one of `modelsFor`. A refusal of the content is an answer, also when it comes with the
status of a bad key or of a broken server (`content_refusal.dart`): no other model and no other account is
asked, and no key rests for it.

Each model gets three quick attempts, or two when it says nothing and another one could answer. When nobody is left to take over,
a turn waits (`RetryPolicy`): as long as the provider says, up to ten minutes, and otherwise five more times after 15, 30, 60, 60
and 60 seconds. That is for limits, an overloaded or broken provider and one that says nothing. It is also for a connection that
fails while the phone is online, when the provider has answered since the turn began (`LlmRequest.answeredBy`); at an address that
never has, a typing error is likelier, and the turn fails after the quick attempts. It is the same with the app open or not, and the chat shows when it goes on. What a turn can do without, such as a title or the
[summary](#when-no-model-can-write-a-summary) by a model, does not wait.
With several accounts only the last model is waited for.

A phone that is offline asks nobody: a request waits two minutes for the network with the app open, ten in the background. Then
the turn goes on waiting by itself (`network_wait.dart`), once no model at home can answer instead. It gives back its lease and its place
among the sessions, is marked as suspended, and asks again when the system reports a network and a place is free. Nothing is
polled, no tool runs twice, and Stop ends it. After 6 hours, or 24 for somebody in a messenger, it fails as before, and only then
does anybody get an apology. The time limit of a helper stands still meanwhile. Calls, routines, titles and summaries do not
wait like this, nor does a turn whose models are all at home.

A server may be silent for three minutes, and for up to ten when its model is known to think for long (`silenceLimit`). The
Responses API of a company reports at once that it has begun, so its first event has only two minutes, three for a very long
request and five with high effort (`firstEventLimit`). What counts is the next event of the answer. Other bytes, such as the
comments of OpenRouter while a request waits for its turn, only say that the server is there: while they arrive the limit is four
times as long, once for each request (`SilenceWatch`). A computer of one's own (`ProviderConfig.isLocal`: at home, or in a VPN
such as Tailscale) first loads the model and reads the chat, so it has 15 minutes until the first event. After three minutes
without a byte it gets one small `GET`, and when it cannot be reached any more, the request ends. After the 15 minutes the same
server is not asked again.

A key that was refused or has reached a limit rests (`CredentialPool`) for as long as the provider says, and otherwise for some
minutes. Providers count most limits for each model, so only the model that was asked rests and a smaller one of the same key still
answers. The whole key rests when the refusal says that the limit is one of the account, such as the hours of a plan or the free
requests of OpenRouter, and when one of more than an hour is not explained. Google names a wait of some seconds also when the requests
of a day are used up: the id in its details tells, and they are back at 08:00 UTC. A limit of money
that somebody has set is `billing`, whatever its status, and rests for an hour at most, because they can raise it at any time. A 401 or 403
whose code names a limit says nothing about the key, and no token is renewed for it.

A turn that ends at a limit counts once when it is over (`withLimitEnd`), and its row keeps the moment in `limit_ends_at`. The chat,
notices, routines and the owner in a messenger hear the time on the clock of the phone. Anybody else hears only in how many hours or
minutes to try again, and never why.

A key of OpenAI can be restricted. When it lacks only the Responses API (`Missing scopes: api.responses.write`), the same
request goes out over chat completions, and `RouteMemory` keeps that for the key until the app starts again. A key that lacks
more is `keyRestricted`: it is right, so nobody is told to look for a typing error.
When a provider refuses because the credit does not cover the longest answer, but says what it covers ("can only afford 7117"),
the same account is asked for a shorter one, also with the calls of the next ten minutes, unless less than 4,000 tokens are
left and another key or model may answer. Such a key rests only for five minutes. Below some 500 tokens the credit
counts as used up.

| `fallbacks` of the agent, or else `model.fallbacks` | Who takes over |
|---|---|
| Not written | One model of every other connected account: the one that was used last with it, or its recommended one |
| A list | These, in this order |
| Empty (`"never"` in `agent.json`) | Nobody |

`StandIns` puts those first that can do what the chosen model can (tools, pictures) and cost about the same, and a
model on the phone or in the home network last. It leaves out models whose window is too small for the conversation.
The rest of the turn stays with the model that answered; the next message begins with the chosen one again. The
answer keeps who gave it instead of whom, and why (`StandIn`). People read it once: with the next answers only
when another model or another reason came up. In a messenger the owner gets it as a message of its own, and
others get nothing. Routines and helpers have the same list.

Small calls beside the conversation (`sideRequest`: summaries, the memory, reviews, titles, what a tool asks a model) have a limit
for the length of the answer. Thoughts count in it, so a model with levels is asked to think little, or not at all for a
title and for the review of an action, and gets 8,000 or 16,000 tokens on top of the answer.

On a server of the user's own the limit is sent as `max_completion_tokens` to models whose name begins with gpt-5, gpt-6, o1, o3
or o4, and as `max_tokens` otherwise. A server that refuses the one is asked with the other, now and from then on.

### When no model can write a summary

A summary that fails replaces nothing. The messages stay, the turn goes on, and the models that failed are left alone for 1, 5
and then 15 minutes, for one minute when they could not be reached, and for ten when the reason does not pass by itself.
Only when more than 92 % of the window is in use, or the provider has refused the length, a list made by rules takes the
place of the messages, and it says so to people. Never without a connection: then no answer could come either. `/compress`
always tries, never uses the rules, and says why nothing was summarized. What counts as a summary is any answer with a heading,
however a small model writes it, and a longer text without one.

### The model of the phone

Recent phones bring a model with them: Apple Intelligence, reached through the Foundation Models of iOS 26 and later, and Gemini
Nano, reached through the Prompt API of ML Kit. The host lends it as `PhoneModel`, and for the agent it is the provider `phone`,
which is only there where the phone has one. Nothing is sent, so it has no key, no address and no price.

- **State.** `PhoneModelState` says whether it is ready, turned off, not downloaded or being downloaded. The host asks at the
  start, when the app comes back to the screen, after a download, and before an answer when it was not ready. Nothing polls.
- **Tools.** The model only asks for a tool. The call goes through our runtime with its approvals like any other, also on iOS,
  where the framework would run it by itself. Older versions of Gemini Nano take no tools.
- **A small window.** It has about 4,000 tokens, less than our usual instructions. Below 16,000 (`small_window.dart`) a turn
  gets short instructions, at most five tools with short descriptions, shorter results and shorter summaries, and what is
  summarized is not looked through for the memory. One of the tools is `memory`, because people expect an assistant to remember
  what they ask it to. It has a short form (`ToolDescriptor.shortSpec`): one change without a list. Such a call is brought into the
  form of the whole schema (`TakesShortCalls`) before the check, the rules and the card see it. Where the tool is missing, the
  instructions tell the model to say that it cannot remember, and where the user can write it.
- **Nobody takes over** from it unless the user has written `fallbacks`: whoever chose it may have done so because nothing leaves
  the phone. It takes over from another model only when it has tools and room for the conversation; without internet this is so for
  every model on the phone or at home. A turn that was built for a large window never goes to it.
- **Android** answers only the app on the screen. A routine or a message from a messenger fails with a sentence that says so.
- Text only. Pictures go the way of every model that sees none.

### Models that were downloaded

The app also runs open models itself, with LiteRT-LM on both platforms, on the graphics chip. For the agent they are the provider
`downloaded`, through the same `PhoneModel`: `downloadable` lists those the phone could run, and `PhoneModelRequest.model` says which
one answers. All that is said above is true of them, except:

- **Pictures.** A model whose file has the part for them (`OpenModelFile.seesImages`, of ours Gemma 4 E2B and E4B) looks at the
  newest two pictures the user sent, as JPEG or PNG; the engine gets their files. Older ones and pictures that a tool returned are
  only named to it.
- **Which ones** (`open_model_file.dart`): a fixed list, each pinned to a revision and a checksum at Hugging Face. A phone is offered those
  that its memory is enough for. The number of bytes in the list is a little below what a phone is sold with, because the system
  reports less.
- **Window** (`OpenModelFile.windows`). It follows the memory of the phone, up to what the file has room for: Gemma 4 E2B reads 8,192
  tokens with 8 GB and 32,768 with 12 GB, and Gemma 4 E4B, whose weights take twice the memory, 16,384 with 12 GB. The files of Qwen3.5 are made for 4,096. A model on the phone gets short instructions
  and at most five tools whatever its window is (`isSmallModel`): the room is for the conversation.
- **Download** (`open_model_store.dart`): only when the user asks, in an isolate of its own, with a lease for as long as it takes. A
  part keeps the ending `.part` and is continued with a range. The file gets its name only after its checksum is right, so
  what has its name is complete. Whatever broke off for the network goes on when the app is on the screen again.
- **Files.** `open_models/<id>/` has the model and `prepared/`, where the engine keeps what it made for the graphics chip. They are
  deleted together and are in no backup.
- **Memory** (`OpenModels` in fc_native). One engine at a time. It stays for three minutes after an answer, because
  loading takes seconds, and is freed at once when the system runs low on memory, on iOS also when the app leaves the screen, where the
  graphics chip may not be used. An answer that runs then ends with a sentence that says so.
- **Looking ahead.** Some files have a second, tiny model that guesses the next words. It is used where the published measurements
  of that file show that it is faster.
- **Speed.** Each answer tells how long loading and the first word took and how many tokens came in a second. It goes to the log, without a
  word of the chat, and to **Measure the speed**.

### Another model or effort for one turn

- **Without a network or battery** (`stand_in.dart`) another model goes before the usual ones of a turn, which stay behind it. Not
  when an empty list says that no other model may ever answer. Without a network it is a model of the user's own server, asked for its models at that moment, so one out of reach is never chosen. On an almost
  empty battery it is a cheaper one, among those the user has chosen and those recommended of the companies that read the
  conversation anyway. It must use tools and read what the usual one can.
- **Words of the owner** (`thinking/`) such as "think harder" set the effort of their turn, within what the model can and never
  below what the user has set, except for "don't think". Only a request at the start or the end of a clause counts, and none
  in quotes or code.

Both are told with the answer (`AnswerNotes`).

When nobody has chosen an effort, nothing is said about it, and the app calls that "Automatic". Only a model that is known to think
more than medium by itself is asked for medium, or for high when it has no medium (`gentlerEffort`): such a model is slow and dear
without it. Never is one asked for more than it does by itself. If the provider then refuses the request for any reason of its form,
it is asked again without the level, so that a level nobody has chosen never ends a chat. What a model does by
itself comes from the list of its provider (OpenRouter, Ollama, LM Studio) or, for a few models, from their name (`thinksMostByItself`).

### Files and recordings

What came with a message is read once, as the first step of its turn, so that the
message is in the chat at once and Stop works meanwhile. The result is stored with
the message and never changes, which keeps prompt caches valid. A turn that ended
before that is done leaves it to the next one.

Before that, a file from a messenger is downloaded. When the connection breaks, `FileIntake` starts again after 2 and after 5
seconds, for a minute in all, because the chat waits. What the service refuses is asked for once, and the model hears why a
file is missing.

| Kind | What the model gets |
|---|---|
| Text, source code, tables, mail, calendar and contact files | The text, up to 15 % of the context window or 25,000 tokens for all files together, and where to read on |
| Office files (docx, xlsx, xls, pptx, odt, ods, odp, epub, rtf) | Their text, in the same way |
| Pictures | A JPEG copy of at most 2,048 pixels of those with more than 1 MB, and of those in a format that the model or most models do not read, such as HEIC. Small ones and moving GIFs go as they are |
| PDF files, videos | The file, if the model and its provider take it. If not, a line that names the tool to open it with |
| Voice notes and other recordings | The sound, if the model hears. If not, what is said in it |
| Anything else | Its name, kind and size |

Outside groups, a copy lies in `attachments/` of the workspace, under a name that
follows from the content. It is made again when a tool names it, and deleted when no
message refers to it any more.

The copy of a picture is made by the phone (`HostServices.copyPicture`), once, before the first request that has the picture; the same
holds for pictures that tools return. It lies in `media/` and is named inside the record of the message, so it lives as long as the
original, and each request repeats the same bytes. People, `attachments/` and tools have the original. The program for a computer
makes no copies: the model is told which format it cannot see and to ask for a JPEG, and not to look with a tool that could not show
it either.

What the author of a message spoke, a *voice note*, becomes the text of the message:
the model, the search and all clients see it there. Every other recording and every
file is text of others and is marked as such, because the user may only have passed it
on. A messenger says what is a voice note; one that was forwarded does not count.

Recordings are written down by the first connected account that can (`stt.*`), then
by the servers the user added, that of the agent's model first. One whose list of models has any
for recordings (`listed_media.dart`: by what the list says of a model, else by its name) is known like an account and
asked with that model. Of the others nobody knows whether they can, so they are
tried with `whisper-1` (`guessedEars`), and one that says no, also by refusing the key, is remembered in
`DeafServers` until its key or address changes or the app starts again. One that cannot be reached is left out for ten
minutes, or until the phone changes between a metered and an unmetered network. A server that is known to have the model
is left out in the same way, but for good only when it has no such address (404, 405, 501), and any other refusal counts for
ten minutes. One that the user has chosen is asked each time. What a guess is answered never counts against the key
(`TranscriptionRequest.isGuess`), so conversations go on with that server. The last is the recognition of the phone (`HostServices.transcribe`; iOS, Android 13 and later, and
never over the network), which needs to know the language: `stt.language`, or the one the
user speaks with the app. Where the user has turned on TinyASR and its model is there, `PhoneHost` asks that first, from Android 10 on
and on every iPhone; see *TinyASR* in [design.md](design.md). When neither can, the agent is told that it cannot
hear, and once in a chat what the user can do about it. The inbox of the app says so
too when nobody but the phone was to do it.

`image_generate` uses the first account that makes pictures (`image_gen.*`) and is not
offered without one. Servers the user added come after the accounts, that of the agent's model
first, when their list of models has one for pictures. The list is kept with that of the
models that chat. Each such server is asked for it once after a start of the app
(`learnServers`); one that did not answer is asked again when the network changes, at most
every five minutes. A picture that is changed keeps its shape: unless the agent names one, the request has none, and a new picture is landscape.
Pictures to change go to such a server as `multipart/form-data`. A request that is
refused with 400 or 422 is sent once more without `response_format`.
A picture that such a server answers with an address is loaded from its own origin or from a
public one. The card names who gets the description and the pictures for it, and all of
them when several have a model of the name the agent gave. It makes at most
four pictures for a call and eight for a turn.
The model in `image_gen.model` may be one of any account whose server has the interface
of OpenAI, and the agent may name another one of the user's models and a quality.
When the only model that would be used is gone (`modelNotFound`, `modelEntitlement`), the next one of the same
account makes the picture, and the result tells the agent to say so. When the account that was chosen is not
connected, the tool is absent and says why. Disconnecting an account takes back the choice of it for pictures; one
for recordings stays, because they go to nobody else than the user has said.
`mediaModelsOf` tells the app the models of each account for both tasks, and `mediaModelsFor` those that are in use.
A provider that refuses a picture is not followed by another one. The costs of both
are booked on the chat like those of any call.

`text_to_speech` and the spoken answers of a messenger (`voice_replies`) use the voice of
the phone (`HostServices.speechSynthesis`), with the voice and speed the user chose for
reading aloud. The words go nowhere else than where reading aloud sends them. The result
is AAC in an MPEG-4 file. A messenger whose voice messages have to be Opus (`needsOpus`, which is
WhatsApp) gets Ogg Opus from Android 10 on, and the AAC file elsewhere. A phone without a voice, and
a computer, offer neither.

### Stop, send next, steer, redirect

- **Stop** ends the turn and holds the queue. Text already shown is kept. Where no words of the answer show that it was
  cut off, a hidden line on the side of the user (`Nudge.stopped`) tells the model that the request is over; otherwise it would do it
  together with the next one. Summaries keep this line.
  A tool that had started is reported as "interrupted, effects unknown". Its helpers end with it. The command `/stop` also
  ends those of earlier turns. Before it does, it drops the results that nobody has read yet, because the queue may go on
  meanwhile (`PromptService.stopHelpers`). `/new` does the same for the old chat; any other stop leaves them alone.
  The agent reads once, in a hidden note with its next turn, that the user stopped them and that no result comes.
- **Taking back.** `/undo`, `/retry` and an edited message end the helpers of the turns that go, and drop their results in the
  same transaction (`SubagentReports.takeBack`). Helpers of turns that stay go on.
- **Send next** puts one waiting prompt before all others, stops the turn that runs and lets a held queue go on.
  The latest pick goes first. Only the rest of a turn that was cut off stays before it. The model is not told that the
  stopped request is over, because the new message may correct it.
- **Steer** adds a note after the current tool, in the envelope Hermes uses. It acts with the rights of the turn, so nobody
  in a group adds one to the turn of somebody else, and a client that may not approve adds none to a turn of the owner.
- **Steer from a messenger** (`PromptService.correct`, `corrections.dart`) is how a correction arrives in time. It is plain
  text, without files, a quote or anything forwarded, in a direct chat, from the person the turn works for and with the
  rights the turn has. It waits as a prompt of its own when the turn asks for something, or when something else of that
  person waits, because the order would turn around. Nothing is broken off, so there is no pause at the start of a turn
  as in Hermes, where the message would drop the answer. The note is on disk with the whole prompt it was made of. It
  becomes that prompt, ahead of the queue, when the turn ends without reading it: with its answer, a failure, a stop, the
  end of the app, or as `unknown` after a crash. `/queue` waits on purpose. A message that its sender edits (Telegram)
  takes the same way, or becomes a new prompt once the turn is over, and the model is told what it said before. That counts for
  the last message somebody wrote to the agent (`last_words.dart`), never for a command or an answer to a question.
- **Redirect** drops the answer being written and continues with the note.

### Goals

`/goal <text>` of the owner sets a goal for the conversation (`engine/goals.dart`, among the options of the session). The agent
writes down its steps with `todo_list` and goes on by itself while some are open: the transaction that ends a turn also stores the next
one, as a hidden prompt `goal:<turn>`, so it exists once also after a crash. No model judges whether the goal is achieved, as
one does in Hermes: open steps are a fact, and a judge is a paid call after each turn that can be wrong.

- Before it goes on, it waits for what people have written, for its helpers and for commands it wants to hear of.
- It pauses after Stop, a failure, an action that was not allowed, a question, two turns that left the steps as they were and 20
  turns in all, when the battery is low and when the phone is too hot. An answer to the question or to the refusal lets it go
  on. Everything else needs `/goal resume`, which also gives it 20 more turns.
- Why it paused or ended stands in the chat as a row that no model reads, and goes to the messenger the goal came from.
- `/goal` alone or with `status`, `pause`, `resume`, `clear`, `stop` or `done` is never a new goal and costs no call, except for
  `resume`. For anybody but the owner `/goal <text>` is one task, as before.
- If text of strangers is in the conversation, the next turn begins with the mark that it is, because no person came in between.

### After a crash

Each start increases the *authority epoch*. Prompts that an older epoch had
started are looked at once:

- No tool with effects was running and the turn began less than an hour ago, less than
  6 hours when it only waited for the phone or the network, or less than a day when a person wrote it in a messenger: it goes back to the front of the queue and continues from what is stored, at most
  twice.
- A tool with effects was running: the prompt becomes `unknown`. The user sees
  what was going on and chooses to continue or to leave it.
- Otherwise it ends as interrupted and offers "Continue".

In the last two cases a person who wrote in a direct chat of a messenger gets a message that there
is no answer, because they see nothing of the app.

If other prompts of the session ran in between, the model decides again about
the calls that had not begun: what it wanted may be out of date.

When the phone itself loses power, what the system has not written to the flash memory yet is
gone as well. So a prompt that is accepted, a tool with effects that begins, a message on its
way and a run of a routine are written through (`StateStore.durable`) before the next step.
Everything else can miss its last seconds, and is done again.

A system kill in the background is normal on iOS and does not count as a crash, and neither does the end of the process while a
turn waits for the network.

A session with `NewSession.isTemporary`, such as that of a question beside a chat, does
not go on: whoever asked is gone. The start deletes it.

A damaged `state.db` is moved aside as `state.db.damaged-<time>`, never deleted,
and the runtime starts with a new one. `ClawRuntime.data` names that file, and it says
when the phone has no space left to store anything.

### Backup

`data.copyTo` writes a copy of `state.db` while the agent works, through the backup
interface of SQLite. The copy is one file that has everything stored until it was
finished. Put into an empty data directory as `state.db`, it is what the next start opens. The
copy may carry damage that nobody has met yet, so whoever makes a backup of it or brings one back
asks `isSoundDatabase` first, which reads all of it. The app still makes a backup of a damaged one, because agents,
memory and files are sound: `replaceDamagedCopy` puts an empty database into it and the damaged one beside that, as
`state.db.damaged-<time>`. The user is told that the chats are missing, and the phone that restores it shows the file.

A copy also holds what was deleted: in free pages, and the words in the search indexes. For a backup,
`removeDeletedFrom` merges the indexes and writes the copy anew, and the files below `media/` that no message, waiting
prompt or unsent delivery of the copy needs stay out. In `state.db` itself the deleted text stays until its place is used again.

What was under way in a copy has gone on where the copy was made, so the first start with
one does none of it again. Turns end and offer "Continue", messages that waited in a chat
are held until the user lets them go on, those from messengers are dropped, and answers that
were to be sent count as unknown. A routine goes on with its next time; one that has none is
paused, and the user is told. The copies that the phone makes itself, for iCloud or Google,
do not say that they are copies: with those a start is like one after a crash.

## The first conversation

An agent and its user get to know each other in a conversation that the agent begins. `AgentProfile.isNew`
says that this is still to come. It is true for the first agent of the phone, for a further one that was
created without a description and a personality, and for one from version 1 whose `BOOTSTRAP.md` was not
empty. `agent.json` keeps it as `is_new`, only as long as it is true.

`beginFirstConversation` is called by the app when somebody looks at an empty chat with such an agent and has
not begun to write. It checks the account, creates a session and submits a hidden prompt, `engine/first_conversation.dart`. What
follows is a turn like any other and costs one small answer. The prompt says how such a conversation goes: greet in
the language of the app, say in everyday words what is possible on this phone, ask one or two things, keep what is learned with
`memory`, and change the name or, with a card, the personality with `agent_manage`. An errand comes first.

- **Clients.** Hermes stores the prompt with `display_kind: hidden`, as it does for everything nobody
  typed, and clients of OpenClaw do not get it. They see a session in which the agent spoke first.
- **The model** gets it as the first message of the session, so what follows has a beginning. No other session has it.
- **The end.** Nothing has to end it. The agent counts as met as soon as the prompt is on disk, or when the user
  writes to it first, in the app or in a client.
- **A crash.** The session and the prompt have fixed ids for each agent, so a second attempt finds both. A turn that was cut off
  is treated like any other; see [below](#after-a-crash).
- **Without an account** that answers nothing happens, and the next empty chat tries again.
- **As a call.** Where a model can hold calls the app asks first whether to write or to talk. A call in a new chat gives
  the same prompt to the open connection, and the agent has the first word there.

## The prompt

The system prompt and the list of tools are built once per session and stored.
Every later request repeats them byte for byte, so provider caches keep working;
they are rebuilt only after a compaction, when the user changes the agent or the
language of the app, or when the person in the chat of a messenger becomes the owner or stops being it.

| Tier | Content |
|---|---|
| Stable, same for every session of one kind | `SOUL.md`, how to work, tool guidance, notes of the platform and its tools |
| Context, fixed per session | Where the answers go and what can be shown there (`surface_note.dart`), `AGENTS.md`, skills index, memory, agent and date line (day precision), language of the app |
| Per turn, in the user message | Time, battery, channel, quoted message, link previews, and once what changed of the memory and the skills |

The stable part depends on what never changes in a session and is the same for many. Routines and helpers, where nobody
can stop the agent, are told to do the task and not to widen it; in a chat, a complaint is a request to fix it. Models
that work in silence (`gpt`, `codex`) are asked for short updates where one person reads along. What sends the agent to
`session_search` and `cronjob_manage` is there only for those who may use these tools; an agent sets up at once what it was
asked to tell or to remind of, and offers anything else. The texts are in `prompt_guidance.dart`.

A tool of the platform can have a sentence there (`HostTool.note`), also while it cannot be used: so an
agent knows that it could use other apps, and tells its user how to turn that on. If it uses the tool all the
same while the app is on the screen, the app shows its own page **Use other apps** (`Phone.showWayTo`), never the settings of Android
at once: Google Play wants the user to read first what an agent sees there and where that goes, and to agree. A session that began
before finds the tool with `tool_search` once it is on.

The agent answers in the language of the message. The language of the app counts when that tells
nothing: a routine, a first greeting, "ok". In the app it may use all of Markdown with tables, code and formulas, and
pictures from the web as `![title](address)`; for a messenger it is told what that one can show.

A change of memory in the middle of a session is announced once in a message; the
prompt itself is not touched.

A picture an agent takes of the screen of the phone is soon out of date. When there are more than
six in a conversation, all but the last two leave the requests together, and their words stay. After
that a provider reads again what follows the first of them, so this happens once in five pictures
and not with each.

## Tools

A tool declares what it can do to the user, not just what it does:

| Risk | Meaning | In the app |
|---|---|---|
| `read` | Workspace, web, harmless device state | runs |
| `readPrivate` | Location, contacts, health, photos, screen | asks, can be remembered |
| `write` | Changes on this phone that can be undone, files with their [earlier version](#earlier-versions-of-files) | runs |
| `sandbox` | Commands inside the Linux sandbox | runs, with a hard floor |
| `outbound` | Messages, email, calls, requests that change remote state | asks |
| `control` | Deleting, operating other apps, changing settings | asks |
| `spend` | Money | always asks |

A tool of the platform can state the risk of each value of its argument
`action`: listing a calendar is `readPrivate`, deleting from it `control`. In the
same way an action can say that it needs the screen, that it brings text of others,
or that it can run next to other calls. The platform is told when a turn that used
its tools has ended, so that it can close what it opened. It is also told while the user is asked
anything, and says whom an agent on its screen could reach (`ScreenReach`): both decide who may answer, see
*The screen of the phone* in [security.md](security.md). A request can cover several things of the same kind, such as apps, and the
answer is kept for each of them (`ToolActionSummary.grants`). An action can be asked about each time
(`HostTool.askedEachTime`), and a card can say that only the user at this phone decides
(`ToolActionSummary.isDecidedOnPhone`); then nothing else stands in for them. An action that needs a password
the user wrote gets it from the runtime (`HostTool.wordsOfUser`), so that no call holds it.

A tool that opens web addresses says which ones are in its arguments (`OpensAddresses`; for
a tool of the platform `addressArgument` and `pageTextArgument`). Without that, nobody is
asked about what the agent put into them: see *Addresses the agent puts together* in
[security.md](security.md).

Commands of the `terminal` tool start in the workspace of the agent, which they
see at `/workspace`; nothing else of the app is shown to them. That holds for
ordinary programs and is no wall against hostile ones, which run as the app itself:
see *The sandbox* in [security.md](security.md).

Where Linux is not set up yet, the tool is there all the same (`SetUpShell.setup` of the host), and its first call asks,
installs it with the progress shown at the step, and runs. `/sh` says what it takes and does it with `/sh setup`; in the
app it leads to the page of Linux.

The input of a command is closed, so that one which reads it by mistake does not wait. The
model sets `interactive` for a command that asks something only the user knows; that holds
when the user asked in the app, the only place with a field for it. The input is a pipe and
no terminal: a program that insists on one, such as `ssh` asking for a password, does not
work, and what is typed is not echoed, stored or logged. `ForegroundCommands` of the runtime
lists the commands a conversation waits for; stopping one of them ends it alone, and the
model is told that the user did. The last lines of the output are kept for the screen, which hears of changes at
most every 150 ms and only while it looks. A command that ended with a question and had no input says so to the model.

With `background` it is the agent who answers such a command: the actions `submit`, `write` and `close` of the tool
`process`, named as in Hermes, reach its input, a named pipe in `/tmp`. What is typed into a shell is judged like a command of
its own, with the line that was begun before, and the text for another program like a script for it.

A command names its owner (`ShellCommand.owner`): each agent has a home, a `/tmp` and a
`/dev/shm` of its own, and what is installed is there for all of them. A command that goes on
in the background keeps its log in the home, so that it can still be read when the app was
ended meanwhile. The number of its process is in `/tmp`, which is empty after a new start, when
the same number can belong to another process.

Nobody waits for such a command, unless the model sets `notify`. The same holds for one that is given more time than the
600 seconds a call may take: it goes on in the background instead of being stopped in the middle (`goesOnAlone`).
`JobWatch` then waits in the sandbox for the end, holds a lease meanwhile and tells the session in a hidden prompt with the
exit code and the end of the output. Who is to hear of it is stored with the job until they have, and the prompt has a submission id made
of the id of the job, so after a crash it is told once. What `process` has shown already is not told again. Two at most are
waited for, each for two hours; then the session hears that the command still runs and that the phone is not kept awake for
it any longer. A routine or a subagent is told to wait with `process` instead, because its result is made when its turn ends.

What other surfaces may do is in [security.md](security.md).

Twelve tools are offered from the start: `read_file`, `write_file`, `patch`,
`search_files`, `web_search`, `web_extract`, `memory`, `skill_view`, `clarify`,
`tool_search`, `tool_describe` and `tool_call`. With the permission to use other apps, `screen` is one
more (`isEager`), because it is the usual way to do something on the phone. Their names and schemas are those
of Hermes, so prompts and skills written for Hermes work here. Everything else is
found through `tool_search`, which keeps the prompt below 3,500 tokens of
schemas however many tools there are.
A model also searches for what it has in its list already, and an empty answer
reads as "there is none". So `tool_search` names those too, as to be called
directly, and `tool_describe` loads them and lists them under `in_your_list`.

| Toolset | Tools |
|---|---|
| `files` | `read_file`, `write_file`, `patch`, `search_files`, `calculate`, `make_document` |
| `web` | `web_search`, `web_extract`, `http_request`, `web_download` |
| `memory` | `memory`, `session_search` |
| `skills` | `skill_view`, `skills_list`, `skill_manage`, `skill_hub` |
| `planning` | `todo_list`, `clarify`, `delegate_task` |
| `terminal` | `terminal`, `process` |
| `automation` | `cronjob_manage` |
| `agents` | `agent_manage` |
| `services` | `mcp_manage` |
| `messaging` | `send_message` |
| `email` | `email`, see [mail.md](mail.md) |
| `media` | `vision_analyze`, `image_generate` |
| `discovery` | `tool_search`, `tool_describe`, `tool_call` |
| `phone`, `personal`, `camera`, `screen`, `browser`, `documents` | Supplied by the platform; these are the tools the gateway offers at `/mcp` |
| `nodes` | `nodes`, from the gateway: devices that help, which joined as nodes of OpenClaw |
| `mcp-<server>` | Whatever the server offers |

A search for pages at DuckDuckGo needs no account. It names the app as `FlutterClaw` and nothing more, unlike the
other web requests, which begin with `Mozilla/5.0`: DuckDuckGo asks for a person when the client of Dart
says it is a Mozilla browser.

Searches and pages are asked for in the language and the country of the system, `DeviceStatus.locale` (`WebRegion`), not in
the language of the app. Each service gets only names of its own list (`SearchRegions`); a tag without a country, such as
`es-419`, names none, and DuckDuckGo then goes by the address of the connection.

`SearchServices` says who answers a search. With `auto` these are Brave and Tavily as far as they are set up, and DuckDuckGo
after them: when one refuses its key, is at its limit or does not answer, the next one is asked, and the result says so and
has the `problem` for the settings page. Words for a service the user picked go to nobody else, unless
`web.search_fallback` allows DuckDuckGo, and words for an own SearXNG server never do. When a site answers 401, 403, 429,
451 or 503, `web_extract` says that the page may open in the browser, if the agent has one.

`webText` decodes what a server sends: the mark at the beginning counts more than the header, and that more than what the
page says about itself. Text that says nothing is UTF-8 when most of it can be that. Otherwise `guessCharset` looks for
Japanese, Korean, simplified Chinese or Russian, for files of the workspace too, and stays with Windows-1252 when it is not
sure; `read_file` says that it guessed.

`readPage` makes Markdown of the main part of a page. Menus, forms and boxes with a name such as `sidebar`, `share` or `comments`
are left out, unless they hold the title, the article or more than half of the text. What a style hides is never shown; the
result only says so when it is most of the page. The address of a link around a whole card stands at the heading of the card,
each address stands once, and without what only counts visitors. A letter (`readLetter`) keeps all of its text and addresses.

`browser_snapshot` with the view `text` writes Markdown with addresses too (`8_article.js`), also in the cells of tables. The outline
has none, because it comes back with every step. Of several links in a row to the same page only the first has its address, and one around
several blocks has it behind them. Left out are those that stay on the page, those above 300 characters and the links in code.

The page of a video on YouTube has no text. `web_extract` takes title, channel, date, length, description and chapters from the
data for its scripts (`fetchVideo`), and when YouTube refuses that page or asks for consent, title and channel from its official
address for other sites, `/oembed`. The result always says that the words of the video were not read, so that no model sums it up
from the title. There is no official way to read them without an account, and an unofficial one is not used.

`send_message` also reacts to a message (`react`), corrects one (`edit`) and deletes one (`delete`). The
model names a message by an id of ours: `m` and a number for what came in, ten characters of the
delivery for what the agent sent. It hears them from the action `list` with a chat as target and from the
result of sending. `ChatMessages` looks them up in the messages and the deliveries, so that an invented id
names nothing, and only what this agent sent can be corrected or deleted. Later changes count there: a
card shows the text that stands in the chat now, and what was deleted is not changed again. When a channel
gets another account, the hub refuses changes of messages from before, because two bots of Telegram use
the same ids in the chat with one person. The change is an `OutgoingMessage`
with a `MessageChange` and goes through the deliveries like a message: it is stored first, and one that
was cut off is reported and not repeated. The tool waits up to 20 seconds to tell the model what became of
it. A reaction that fails is told only to the model. `ChannelView.changes` says what a messenger offers.

`host_status` answers "why did you not answer last night?", which an agent cannot know: it slept
too. The app puts the report together when it is asked (`lib/host/server/host_report.dart`): since
when the phone runs and what started it, when it was off and why, how often each messenger lost its
connection in the last day, which account has a problem, and whether the system holds the app back.
It names no address, no number and no text of an account, is offered to the owner alone
(`HostTool.isOwnerOnly`) and is not among what is lent to other machines. Interruptions are kept in
memory only (`LinkGaps`), so they are gone after a new start.

A result longer than 100,000 characters, or 15 % of the context window, is saved
to `spill/` and replaced by a preview that says how to read the rest. Answers of services are often
one line for everything, so a line over 2,000 characters goes on in the next one there. In a file of the workspace
`read_file` shows the beginning of such a line and goes on with `column`; `FileLedger` knows the file once all
parts were read, so that `write_file` may replace it. A CSV or TSV file that was not UTF-8 gets a byte order mark
then and keeps it, because Excel shows wrong accents without one. Neither `write_file` nor `patch` puts text into a file
whose name says Office document or PDF, or in the place of one (`not_plain_text.dart`): no program would open it. An
error is cut to
2,048 characters, except the output of a command that failed: it gets the same room as that of one that
worked.

`calculate` works out an expression, or the sum, average, count, smallest or largest number of a column in a CSV file, by
another column and for rows whose cells are or begin with a value. Numbers are exact fractions and are rounded only when
written. How a column writes its numbers is decided once from all of its cells; when none shows it, the result says what was
assumed. Currencies, from a column `currency` or next to the numbers, are never added, and rows that do not count are named.
It is found with `tool_search`, which the prompt says, because its schema would cost everybody.

`search_files` reads files piece by piece in an isolate, up to 50 MB each, in every encoding `read_file` knows. It takes
patterns as ripgrep does (`searchPattern`), and never says "no matches" about a file it did not look into: such files are
named, pictures and the like only when nothing was found. A search without a match says when the case of the letters, or
characters with a meaning in patterns, are the reason.

`patch` finds its text also with other white space or quotes, with the line numbers of `read_file`, and with codes such as
`\u00e9` for letters. Lines that only resemble it can say where a change belongs, and never what is changed: a line that goes
away has to be there as written, and so has a text of one line, because one with another name, date or amount is another
entry of a list. Otherwise nothing is changed, and the answer shows the closest place.

**MCP servers** are reached over Streamable HTTP, and a server from before it over its
event stream (the HTTP with SSE transport of 2024-11-05). That stream is opened for one
request and closed after it, so nothing stays open either way. The address the stream names
for messages must be on the same server, or the token would leave it.

A server may close the stream while it works on a call. If it has named an event, the rest is asked for, after the pause it
names (`retry`, between 1 and 60 seconds) and as often as it closes the stream, until the time limit of the call. Five failures
in a row end it. The call itself is never sent again.

The first question to a server is `server/discover` of the version without sessions. Whatever an older
server answers to it, also a 500 or something that is no JSON-RPC, leads to the handshake with `initialize`, in which
2024-11-05 is fine too. Only an outage (429, 502 and above, no answer) ends the attempt. A session that the server no
longer knows is replaced and the call is sent again, once. That is so after a 404, and after a
refused request that says it, as servers made with the TypeScript SDK do with a 400. The same words in an
answer with 200 come from a tool and lead to nothing. A refusal without JSON-RPC (a quota, a plan, a missing right) gives its
reason to the model, marked as text of others, and below 500 the call counts as not carried out (`mcp_refusal.dart`).
A 403 without a reason is a server that wants a login only when no key was sent.
A service that says no to one call works: it stays connected after an answer from 400 to 499 to the call itself that has a reason,
and after a 429. It does not after a 404 or 405 (a wrong address), or when opening the connection is refused. When the login is
fine but does not cover the call (`insufficient_scope`), the model reads how the service names what is missing, and the page of the
service offers *Give it more access*. What the user signed in for and did not get is kept with the sign-in (`refused` in
`McpGrant`) until they sign out, so nobody is sent to sign in for it a second time.

What a tool returns reaches the model whole (`mcp_results.dart`): its texts, and `structuredContent` too unless a text
has the same data. A picture or a recording is shown. Any other file is saved in `attachments/` of the workspace under a free
name, up to 15 MB, and counts as a file of others when it is read. A server that announces `resources` gets one more tool,
`mcp_<server>_read_resource` (`mcp_resources.dart`), which lists them and reads one, also one that a result only links to.
It goes through the same rules as the tools of the server. Prompts of servers are not used. The description of a tool is
kept up to 20,000 characters, and says so where it was cut.

Connections are made on first use, so after a start nobody has asked the servers yet. One whose tools are known counts
as connected, as it was the last time, unless it wanted a login then. That is noted (`mcp.wants_login.<name>`), as the end of a
sign-in is. One that never answered is not connected yet; only one that the user turned off is off.

**Connectors** are servers that are known to work with this app (`mcp/connectors.dart`): a name, an address, what it is for
and how the user connects it, by a sign-in, by a key or without either. The list is part of the app and is asked from nobody.
A connector becomes an ordinary server under its own name as soon as it is connected, and not before. Only services are in it
that let any app introduce itself and come back to the phone; others need a key, or are not in it. A service that wants the app to
be registered by hand is in it when whoever built the app has done that (`RegisteredApp`, [release.md](../release.md)): Dropbox, which
knows only three addresses on the phone, and GitHub, which otherwise takes a key.

To sign in (`mcp/sign_in`, rules in [security.md](security.md)) is a step of its own: `startSignIn` finds who signs people in
for the server and gives the page, and `finishSignIn` waits until the browser is back. Two that wait for the same one get the
same answer. Nothing is stored until the service has given its token: whoever gives up, closes the app or waits for more than
10 minutes leaves everything as it was. GitHub gives a code that the user types in on its page (RFC 8628). Nothing comes back
then, so the phone asks as often as GitHub says while somebody waits, for 15 minutes at most. The token is renewed before it runs out or after a refusal. When the service says that it does not
renew it any more, with any status that is not about a busy service, the server wants a login, which the tab *Connect* counts, and
no call is tried in vain. A refusal without a word of the service may come from the network and ends nothing; the page of the
server then offers to sign in again.

An agent finds connectors with `mcp_manage` (`search`) and asks for one with `connect`. After the yes of the user the app
opens the page of the service, and the tool waits for the end, so that the agent can go on with the task in the same turn.
Email, calendar, contacts and messengers are no services: for these, both answer with the tool of the app or the page where
the user sets it up (`in_the_app.dart`), and no other company is named.

A second account of a service is a server of its own at the same address, with a name, a token and permissions of its own. Its
title differs, such as *Notion (Work)*, because the descriptions of its tools begin with that. The user adds it on the page of the
first one, an agent with `connect`, the address and a new name. Without a name, `connect` means the server that is there.

A server that is started by a command (`npx`, `uvx`, `python`) runs in the Linux of the phone
(`McpProcess`, `McpSandbox`), and in the headless program where that allows commands. JSON-RPC goes
in lines over its input and output. Its error output goes to a file of 32 kB in its home, which the
page of the service shows. What the command needs is installed with `apk` the first time. A server
starts with the first use of one of its tools, and once after it was added, to learn them. It ends
after five idle minutes, or at once when the phone is about to sleep, and at most three run at a
time. It has five minutes to start, because launchers download the program first. After a crash it
is started again with pauses of 1, 2, 4 and 8 seconds, and after five in a row it is left alone for
an hour, or until the owner connects it again. A line may have 20 MB.

A call that was cut off is reported as unknown and is not repeated, by a program and by a server with an address: a lost
connection, an error from 500 on, an answer that cannot be read and the end of the time limit (`ToolResult.isUnknown`, stored
as `ToolEffect.unknown`). The model then reads in our words, outside of what is quoted, that it has to look before it calls
again. A failure before the call left the phone, as in the handshake, says that it was not carried out. Tools that only read
need neither. The time limit of every other tool with effects, and `http_request` with a method that writes, do the same.

A service keeps its name in the configuration, which is part of the names of its tools and of
permissions. What the owner changes on its page is `title`. A change of the address to another host, or of the command
to another program (`McpProgramKind.source`: the package without its version, or the whole command),
makes it another service: see [security.md](security.md).

**Helpers.** A task of `delegate_task` may name a model, or another agent of the
phone. That helper is a session of the other agent, with its personality, memory
and workspace, and the result comes back to the conversation that asked. What it
may do is in [security.md](security.md).

A helper starts others in the same way, three levels deep (`delegation.max_depth`).
It never waits in its turn: the turn ends, results come as prompts, and the helper is
done when its last one has reported. So it holds no place while it waits, all levels
share `delegation.max_concurrent_children`, and none can block another. Whoever is
stopped takes everybody below along.

A turn that begins with a result takes the others with it that wait for the same person and chat, up to the 30,000 characters
that one may have (`withWhatFollows`). Each result says how many helpers still work, so that the agent can keep back what
makes sense only as a whole.

Three calls in a row whose helpers fail are enough (`FailedHelpers`): the third result says so, and in a turn that a result
began the agent starts no more. A message, a new run or a helper that succeeds sets this back. Helpers of one call
that fail together count once, and those that somebody stopped do not count.

A task can have a time limit, in which waiting for the network does not count. When it is over, running tools end, the model gets one
more call without tools to say what there is, and a minute later the turn is
interrupted. The parent reads what was said and that the time was over. It also reads why a helper failed, that it used up its
steps or that the user stopped it, in words of ours and never in those of a provider (`subagentEnding`). A helper that
is done can go on with another task in the same session (`continue`), also in a later
conversation of the owner; `action: list` shows the last ones.

**Changing over.** `agent_manage` with `switch` does what `/agent` does, for the same
people. In a messenger the setting of the channel changes. In the app the result of the
tool names the agent (`answersNext`), and the app opens a new chat with it when the
turn is complete and the user still looks at the chat (`PhoneAgents.wanted`).
`call_voice` lists the voices of the account that holds [voice calls](#voice-calls) and
writes `voice_call.voice`, which counts from the next call on. `session_search` with
`status` tells the model, the tokens and the cost of a conversation.

**Office files.** `make_document` makes a `.docx` from Markdown or an `.xlsx` from rows, in plain Dart
(`tools/files/making/`) and in an isolate that ends with the turn. It never replaces a file: a name that is taken gets a
number. A formula comes only from the field for formulas and is read completely (`checkedFormula`): it may use functions that
only calculate, and cells of the same file. Everything else that begins with `=` is text, and a link in a document opens only
a web page, an email or a call. It makes no PDF and says so.

**Files from the web.** `web_download` saves a file into the workspace, under
`downloads/` when no path is given: at most 50 MB, 10 MB over mobile data, and it
never replaces a file or writes the instructions of the agent. A tool of the
platform does not reach the web itself. It names in `HostTool.download` the
argument that can be an address, and the runtime downloads the file by the same
rules before the call: this is how `pdf` reads a PDF at an address. The one exception is `browser_download`, because only the
browser knows the sign-in of the user. It gets the file itself (`PageFiles`) and saves it with `saveDownload`, by the same rules.

A file goes with an answer only when something made it for the user: a picture or speech that was generated, or a file that the
agent attaches with `send_message` (`attach`), which counts as part of the answer and asks for nothing. Without a messenger this is
all that `send_message` offers, and it goes with its toolset `messaging` when the user switches that off. The prompt of each
place that can show a file says so (`surface_note.dart`), because an agent otherwise writes only the name of the file. A photo that a tool took
for the model to look at stays with the model (`ToolResult.isForUser`). A program that asks over the API gets text with small
pictures inside, and the model hears this in that chat (`filesForProgram`).

### Earlier versions of files

Before `write_file` or `patch` changes a file, `EarlierVersions` copies what it says into the `.trash` of the workspace, and the
result tells the agent the path. `.origins.json` beside the entries knows the place of each, and which ones are versions and not
deleted files.

- One copy for each file and turn: what the agent has written itself in the same turn is not kept, what somebody else has
  written in between is. Nothing is kept when text is added to the end or nothing changes.
- All files of a patch are copied before the first one changes. When a copy cannot be made, for instance on a full phone, nothing
  is written.
- A routine, which may write its state every few minutes, keeps one version of each file a day.
- Versions stay for 30 days, at most 20 of a file and 50 MB of all; the oldest go first. A file above 5 MB has none, and the
  result says so.
- Commands in the terminal write without this: what they replace is gone.
- Read again, a version of an attachment is text of others, as the attachment was.

In *Settings, Storage and backup* they are listed apart from deleted files. Restoring one puts it in the place of the file, which
becomes a version itself.

## Approvals and questions

The tool describes its own action from its arguments: the recipient and the text,
the exact command, the full URL. The model cannot word the request. Every client
attached to the session sees it and the first answer wins. A request that nobody
answers in five minutes is denied; when nobody can answer, it is denied at once.

`OpenPrompt.origin` says for whom the agent asks, where the answer to the work goes, and which helper asks. With it a messenger
asks for helpers after the turn and for a chat of `/bg`: in the chat the work came from, or in the owner's direct chat for a group.
Such a question names its task, and only a button, `/approve`, `/deny` or a reply that quotes it answers it. Everything else
written there belongs to the conversation of that chat. Work from the app is asked only in the app.

Several questions of `clarify` are answered one by one, and the runtime keeps each answer when it comes (`keepAnswers`).
It can be given anew until the last question has one. Every answer, and a client that says that somebody is filling in
the card, starts the five minutes again, up to half an hour in all: the turn keeps the phone awake meanwhile. When the time
is over, the answers so far count, and the agent reads which questions have none. An approval never gets more time.

A tool of the phone looks up what the arguments name: the request to delete an
event shows the title and time the calendar has for that id, not those the agent
wrote. It has three seconds for that and never asks for a permission. When it
fails or takes longer, the request shows the bare arguments and can only be allowed
once.

Some work only the user can finish, in the app: sign in on a page, or solve a captcha
(`browser_ask_user`). A tool says so with `ToolDescriptor.waitsForUser`. When the app is not on the
screen, such a call waits like every other question, with a notification, a card in the
chat and in the inbox, and a message in the messenger the task came from. `goesOnInApp` marks
the request: it can be refused from everywhere and allowed only while the app is on the
screen of this phone, where the page then opens. It ends with the same deadline. Like every
question it does not survive the process: the old one is closed, and the turn asks again when it goes on. A routine has nobody to wait for, so it is
refused there, and so are all other tools that need the screen of the app.

While an agent operates other apps, a question that needs a text is answered on the bar above them as well. The text goes with
the id of the question it was written for, as an answer from a chat does, so it can never answer the next one.

`action` is the complete text, for clients that show nothing else. Its parts are in
`facts` as well: operation, recipients, file and change, site, place, whether it can
be undone, and the content without the rest. Texts have a limit and say how much is
missing. Characters that hide something are written out.

| Fact | Hermes | OpenClaw |
|---|---|---|
| the whole action | `command` | `command` |
| why it is asked | `description` | `warningText` |
| tool, operation | `tool_name`, `tool_action`* | `toolName` |
| content alone | `tool_content`* | |
| recipients | `effect`, for messages | |
| file, change | `path`, `file_diff` | |
| site | `host` | |
| place | `runs_on` | `host` |
| can be undone | `can_be_undone`*, `effect.reversible` | |
| goes on in the app | `goes_on_in_app`* | |
| what "always" covers | `covers`*, `why` | `warningText` |

Fields with * are our own; clients of Hermes ignore them.

"Always" stores a rule for one kind of action, such as "messages to Ana on
Telegram". The tool says how far it reaches, and one recipient, site or app never
covers another. The rule `web_address` for a site is shared by all tools that open web
addresses. `ToolService.allowInRoutine` stores a rule for one routine instead,
which covers all a tool does there, and `allowSiteInRoutine` a `web_address` for it. With `apps` and `people` in `cronjob_manage` the card of the routine
asks for the apps it uses on the screen, and the answer is kept for each of them. It ends with the routine and, for a tool of an
MCP server, when the server describes it differently. It [holds after text of others](security.md#what-a-routine-sends-after-text-of-others) for whom the user has chosen. When an agent changes the task
of such a routine, the user is asked again. Some actions have no "always" at all, such as deleting an event or
answering a notification. Rules are listed on the page of the agent, under *Advanced*, *When it asks*, and can be taken back
there.

## Voice calls

Some models hear and speak by themselves over an open connection. `ClawRuntime.calls` holds one call at a
time with such a model, in an ordinary session. `fc_llm` keeps the connection (`LiveClient`); today that is
the Live API of Gemini.

A call is not a second kind of agent. The model gets the frozen prompt of the session, the same tools, the last
words of the conversation and a note on how to speak. What it answers goes through turns:

1. Once it begins to answer, the words that were heard are admitted as a prompt of the owner. The sound
   does not wait for that.
2. The turn of that prompt asks for its answers as always, and `CallExchange` gives it what the call says. So calls
   of tools meet the same policy, the same cards, the same limits and the same bookkeeping as in writing, and none
   runs before the question is stored.
3. The results go back into the call. What was said is stored as the answer.

| What happens | What the call does |
|---|---|
| Words are understood after the answer has begun | The message is written anew (`MessageRevised`) |
| The user interrupts | The answer ends with what was said so far. Tools that run are stopped, and the model learns what became of them |
| A tool needs the owner | The card opens, and nothing the microphone hears is sent until it is answered. A spoken yes is no approval, and would only cut the work short |
| A message comes in writing | It is told to the model and answered aloud, if it is the owner's and has no files. Others are answered in writing, and the model is told |
| The connection is lost | It is made again with the same conversation. Tools go on. An unanswered question is asked again |
| The model says nothing for 45 seconds | The models of the agent write the answer |
| The call ends while tools run | They go on, and the models of the agent write the answer |
| Nobody says anything for ten minutes | The call ends |

The tokens of a call are booked with their price, but do not count as the length of the conversation: the model of the
call gets only a part of it. For the same reason nothing is summarized during a call.

`voice_call.provider` decides who holds calls. `auto` takes the account the agent uses anyway, and only that: whose
servers hear the voice of the user is not for the app to choose. `off` leaves the recognition and the voices of the
phone.

In the app, `TalkDesk` (`lib/features/talk`) holds the one conversation by voice, whatever page is open: a `LiveTalk`, which has the call, or
a `Talk`, which takes over when there is none. Neither stays on "Connecting": a start that fails in a way nobody expects ends
where the user can try again. Without a call, taking the sound and turning the microphone off have a limit of 15 seconds, and
the recognition of the system has one of its own; a question of the system to the user has none. What the owner writes in the chat of a call becomes a part of it. The
sound goes from `NativeLine` of `fc_native`, which takes the echo out, through the isolate of the app to the runtime and back. A call
in a new chat creates its session first, and a call without a word leaves none behind.

## Memory and skills

Memory is small on purpose: 2,200 characters of notes and 1,375 about the user,
the limits of Hermes. Only who brings more from version 1 [has higher ones](migration.md#what-becomes-what).
The agent keeps it tidy instead of appending for ever. The prompt and the tool ask it to save lasting facts, standing wishes and
corrections unasked, because nothing looks back at a short chat; a one-off request is no preference. Full
conversations are found with `session_search`, by when something was said and not by when its
conversation began. What has every word is looked for first. When there is none, what has some of them counts, and the result
says so; `OR` and "exact phrases" work. Short words, which are mostly little ones such as "is", do not count alone; an empty
result names those it has not looked for (`adviceAfterNothing`). In Hebrew, Arabic, Hindi and the like words of three letters do
count. Chinese, Japanese, Korean and Thai, and words with signs between their letters as in Hindi, have an index of parts with
three letters, and for shorter words all messages are read (`SearchWords`). Words that are written without spaces are looked for
as one, and an empty result asks for spaces. A day there is one where the user is, as in the prompt, and each result names the zone of its times. Without
words it tells what was said at a time: the conversations of that day and the notes of it, and in one of them its messages. Runs of
routines come behind the chats, so that one each hour does not hide them. Only the owner is "user" in a result: others stand in
brackets with the name they have chosen, as in the conversation itself, and what a routine was asked is its "task". Of the
conversation it is called in it shows what a summary has replaced, which
the model does not see any more. After the best match stand up to six later messages of the people in that conversation
(`saidLater`), because "actually, the other one" has none of the words that are looked for. The prompt of a group conversation never
has it, whoever writes there. A group has two prompts, one for its owner and one for everybody else
(`Principal.isOwnerInGroup`), and a turn gets the one of the person it answers.

Skills follow [agentskills.io](https://agentskills.io/specification). The prompt
lists their names and one line each; the text is read when a task calls for it. The list stays as it was frozen. When a skill
was added, changed, turned off or deleted since, the next message tells it once, with all that is different from the list
(`SkillNews`). What was told stands in the display data of its row, so an undo or a summary makes it right again. What the agent
did in the same conversation counts as told. A skill whose tools are away for now is no news. Small models and others than the
owner in a group hear nothing, because they have no skills. What
a skill lacks is told as `SkillInfo.need` (another system, Linux, or tools by name), so
an app can lead there; `unavailableReason` says the same as a sentence. Why one from elsewhere could
not be installed or looked for is a `SkillFault`, so that an app says it in its own words.
an app can lead there; `unavailableReason` says the same as a sentence. The programs that it names
(`metadata.openclaw.requires`, `prerequisites.commands`) are only shown, on its page and to the agent that reads it: most are
`curl` or `jq`, whose work a tool does as well, and nobody starts Linux to look for them (`SkillInfo.programs`).

Commands see only the workspace, so when a skill with other files is loaded and the agent can run commands, its files are
copied to `.skills/<agent>/<name>/` of the workspace of the conversation (`skill_copies.dart`), and
`${HERMES_SKILL_DIR}`, `${CLAUDE_SKILL_DIR}`, `$SKILL_DIR` and `{baseDir}` in its text become that path. It is so with
`skill_view`, with a skill as a command and with those of a routine. Loading it again makes the copy the same as the skill.
It goes when the skill is deleted, turned off or blocked. Without commands the text stays as it is and says that the scripts need Linux.
A routine is told which of its skills it has to do without.

The skill `flutterclaw` tells where things are in the app, by the names of its pages (`test/words/app_skill_test.dart`
compares them with the words of the app), and what to do when something does not work. While it is on, the index tells the
agent to read it before it promises to change a setting, and that what to call the user and the language and style of its
replies are none. Whoever renames or moves a page changes the skill as well.

The skill `use-the-phone` is bundled where the platform has the tool `screen`. What is special about a
single app, such as where its search is, the tool adds itself when the app is opened
(`app_notes.dart`), so it costs nothing before.

Who replaces a whole text or all memories gives the version they have read as `base`. If the
agent has written in between, the call is refused with `revision_conflict`.

### Older notes

An agent can have more notes as files in the folder `memory` of its workspace. Version 1 wrote one there for each day, and
what was too long for a prompt is there after the update. The prompt does not hold them. After the memory, and for whoever
gets that, one line says how many there are, from when to when, and with which tools the agent finds them. Of their names it
quotes only one that the app itself gives, because any other can come from a web page.

`session_search` finds them as well (`searchNotes`), after the conversations: for each file the paragraph that says the
most, without regard to capitals and accents. Notes with only some of the words are shown when nothing has all of them. An
agent that looks into the conversations of another one does not see its notes. A folder or a file that is a link counts as
absent.

### Before a summary

A summary only lives as long as its conversation. So while it is made, `MemoryKeeper` shows the
part it replaces to a model, with nothing but the memory tool, and what is saved is shown as a call of
that tool. The model of the conversation does not read these rows; it gets the memory itself with the
next prompt. The summary never waits: it is stored first, what is still looking then has ten seconds,
and a failure is only logged. When there is no summary after all, it ends as well, and the next one does not look through
the same messages again. Nobody is asked, so what would need a question is not saved.

It happens in conversations of the owner and in routines, not in groups, with other people, other agents or
helpers. Where text of strangers was read, see [security.md](security.md). It happens when at least six of the
replaced messages are the user's (`memory.flush_min_turns`, 0 for never).

## Deleting an agent

`AgentRemoval` is the one place that knows what belongs to an agent or names it:
routines, sessions, permissions, processes in the background, what other packages
stored under `agentKey`, MCP servers that were limited to it and messengers it
answers in. Whatever stayed would belong to the next agent with the same id.

What it leaves open is closed and not handed to somebody else. A server only that
agent could use is then for nobody. A messenger waits until the user chooses another
agent, because the default one may know things that are not for those people.

From the moment an agent is deleted nothing new begins for it, and what it does is stopped
first. While a chat of it is being summarized the deletion is refused, before anything is gone.

The app keeps an agent it deletes for 30 days, and with its folder what the runtime does not
keep: chats, routines, messengers and servers. An agent that comes back gets all of it again,
except a messenger that has got another agent since, or a chat that was begun there meanwhile.

## Accounts

A key is bound to the host and port it was given for. An edited address, in the app or
in `config.json`, never takes it along; `ModelService.connect` keeps everything else of
a server that moves.

Whether a key works is known from the last call that failed (`ProviderView.problem`),
and only since the start. `ModelService.check` asks. That is free where the provider
has a request that needs the key and creates nothing. Such a request does not notice an
empty balance, so a problem with the bill stays until an answer was paid.

The first account that is connected brings the default model. `ProviderView.hasCredit` says whether one with a price will
answer: OpenRouter tells at `/key` whether the account has ever bought credit (`is_free_tier`) and is asked after its
sign-in as well, and where the check asks for a word, its bill tells. For an account without credit the default is a free
model, if it has one. A model that trains on chats (`ModelInfo.trainsOnChats`: its provider says so, or its id has the part
`contributor`) is never chosen or recommended by the app, never stands in, and no agent gives it to a helper, whatever it costs;
whoever picks one agrees to `consentFor` first. Nobody knows more about credit than that: an account that has used up what it bought counts as one with credit,
no answer within five seconds is an unknown one, and nothing of it is stored.

A sign-in ends when the browser comes back to an address on the phone. If it cannot,
the user copies that address, and `finishLogin` takes it while the first call still
waits. An address of something else does not end the sign-in.

In mainland China (`DeviceStatus.isInMainlandChina`: the region of the phone or of its App Store account) companies
without a license there are not offered (`ProviderInfo.isOfferedInChina`): they are not listed and cannot be connected, and
their models are left out of what other companies sell, clients of the gateway included. Accounts that exist, models that
were chosen and servers of the user's own stay as they are.

OpenCode Go is signed in to with a device code: the browser opens on the page of OpenCode with the code filled in, and the app asks
until the user has decided. The access token is renewed with a refresh token that works once, so the new one is saved at once. Every
request names its conversation in `x-opencode-session`, which OpenCode demands. A key of OpenCode works as well.

## Routines

A job runs in a session of its own and its last answer is what gets delivered; an
answer of `[SILENT]` [delivers nothing](#nothing-to-say). The next run is stored *before* the
current one starts, so a crash can lose a run but never repeats one. Runs missed
while the phone was off or almost empty become a single one. When five regular runs in
a row fail, the job is paused and the user is told. See [what happens after a failure](#after-a-failure).

A run that gives work to helpers goes on until the last of them has reported, and the
answer to that report is its result; what the agent says in between is delivered nowhere. A run that
ends in another way takes its helpers along.

Each run has a conversation of its own, so its prompt says when the last one was and how it ended, and has what the last ten
told: their answers, and what they sent with `notify` or `send_message`, the latest first and about 8,000 characters in all. A
task such as "a word that you never sent before" needs it. Of the latest there are up to 6,000 characters, taken from its chat. Each
one before that has 700, made of the beginning of every line, so that the headings of a list are all there. A small model gets
4,000 in all, and 700 also of the latest. However many silent runs came in between, and for longer than the 90 days that runs are
kept: a run that has told something is marked (`cron_runs.told`), and the last ten of them stay.

An answer that did not reach its messenger is not told. The prompt says at it that the user has not got it and may hear it again,
that nobody knows whether it arrived, or that it is still on its way, as it is at that moment. What goes to the app counts as told.

All of it is [data and not a task](security.md#what-a-routine-sends-after-text-of-others). A routine of
version 1 begins with the conversation it had there, which `meta` remembers (`cron.before.<id>`) until ten runs have followed.
Each prompt also says what a run cannot change once it has read text of others, and that notes belong in a file.
When the task names tools of version 1, the prompt says what they are called now, and so does the answer to a call of one.

Runs that failed or were cut short tell the next one what they had sent, and say that they did not get to the end.

A result that goes to no chat reaches the user as a notification. So does a run that has failed, with why, wherever its
result goes. Both are shown
also while the app is on the screen, unless the chat of that run is: a routine ends by itself, on no page the user looks at. The prompt says that this is the notification the task may ask
for, and that `notify` is not to be called for the result. Version 1 told its agent to end every scheduled task with a call of
`send_notification`, and there would be two notifications for each run. So that name is not among the new ones then. Where the result
goes to a messenger it is, because version 1 sent both there too.

### Nothing to say

`[SILENT]` is the sign of an agent that has nothing to say, and `engine/silence.dart` is the only place that reads it. Models dress
it up, so what counts depends on what is lost when too much is taken for silence:

| Where | What is silent |
|---|---|
| A chat in which the sign was not offered | The sign alone, letter for letter |
| Groups and strangers | The sign alone, also in code, bold or small letters, with a full stop, or as `NO_REPLY`. One in the last line is cut off and the rest is delivered |
| News of background work in a chat | The same, and an answer that opens with the sign and adds a few words |
| Runs of routines | Also an answer with the sign alone on its first or last line, and one that is nothing but the sign with one wrong letter or without its end |

When 300 characters or more follow the sign, they are a report and are delivered without it. `[CRON_FAILURE]` at the beginning wins.
What a routine held back stays readable in its chat and its history, and the next run does not take it for told. While an answer
streams, a beginning or a last line that can still become the sign waits, because text that was shown is never taken back. Files
that the agent attached in a chat are sent even when it says nothing.

### The heartbeat

The routine whose task is `HeartbeatRoutine.prompt` does what is in `HEARTBEAT.md` of the agent. So do those whose task is one of
`heartbeatExamples`, the words in which 2.0 offered it as an example in the language of the app. No screen offers it any more, because
it needs a file that the user would have to write. The lines of that file, without headings and
comments, go into the message of the run: they are a task of the user, with all addresses in them. When there is
none, the run ends as silent without asking a model. So the file is guarded like `AGENTS.md`, except that a run may always take
[tasks out or tick them off](security.md#untrusted-text).

### Runs and results

A run can be stopped (`CronService.cancel`). A job says who changed it last, and its
runs count as unread until somebody opens their session or calls `markRead`. A result
that goes to a messenger is read there.

When the messenger does not take the result, the run stays good: nothing is paused, tried again or counted as a failure. What
became of the answer stands at the answer itself, where `AnswerFate` notes it, and `CronService.unsentOf` reads it there; whatever
else the run has sent is no result. If it was refused, the run is unread in the app, and the routine has one notification that names
it and takes the place of the one before, until a result arrives. `CronService.sendAgain` sends the stored answer and runs
nothing. A result that waits for its messenger, or may have arrived, is no failure.

A run that deletes its own routine with `cronjob_manage` completes it instead: `CronService.delete` stops the run, and its answer
would be lost.

`RunByHand` is the schedule of a job that never starts by itself. It is on, has no next
run and is never over. In the protocols it is described in
[hermes.md](hermes.md#routines) and [openclaw.md](openclaw.md#routines).

`ToolCatalog.allowInRoutine` lets a job use a tool. For a tool that is allowed by names, `only` says
which name.

### A run that was started in a chat

`cronjob_manage` with `run` notes in the transaction that begins the run which conversation asked, and for whom (`RunAsker`). When
the run fails, is cut short or its result does not arrive, `RunReports` puts a hidden prompt into that conversation, so that the
agent can correct the routine at once. Its submission id is made of the id of the run, so it is told once, also over a restart.
Each is a turn nobody has typed: after three of them without a word of the user the rest waits. What waits, a good run and one that
the user has stopped are told with the next message of whoever asked, before it and for the model only (`runsBefore`).
What a run has left after it read text of others stays such text. Nobody hears of runs that a routine, one of its helpers, *Run now* or
another client has started.

### What a chat knows of it

A routine writes into a chat whose conversation has no trace of it, and so does `send_message` from somewhere else. So the
next message of a person there brings along what has arrived in the chat since their last one and is of no
conversation of this chat (`sentBefore`), for the model only: at most three days old, 4,000 characters together (1,500 for a small
model), the latest first. It is stored with the message, so it is there once and the prompt before it stays the same. The owner's chat also
names the routine. A thread is a conversation of its own, so its first message brings the message of the agent that the thread hangs
on as well, as long as the ledger has it (30 days). On Slack what is addressed to the agent in a channel opens a thread below it
(`answersInThreads`), if the group needs a mention: its first message brings what came and was overheard in the channel, and nothing has to be read. What else stands in the thread the adapter reads, if it is a `ReadsThreads`
(Discord and Slack): once, before the first prompt there, for at most 4 seconds, and only if the sender was let in. What the sender had from strangers stays text of strangers, see [security.md](security.md).
Words of the app itself, such as what a command answers, are marked with `OutgoingMessage.isByApp` and left out: no agent has said them.

### After a failure

The same work is tried again after 1, 5 and 30 minutes, unless the user has to do something first (`needsUser`) or the
next regular time comes before. These tries do not count: a job is paused after five *regular* runs in a row
have failed. `cron.trouble.<id>` in `meta` keeps what a job knows of its failures until it works again (`CronTrouble`).

- **A provider that has no answer for anybody** says nothing about the job: no connection, overloaded, an error of the
  server, no answer in time, a limit that is used up, also one of money when its end is known, each before a model has answered. It never pauses a job that has
  another date. Work that no regular run would do again, the only date of a job or something that happened, is
  tried once an hour for a day, and without a connection for as long as it takes.
- **A limit** with a time at which it ends is waited for, at most a day, also past regular times. To ask
  before would use up more of it.
- **What is done is not done again.** When the run had carried out a call that changes something, or may have,
  the next try goes on in the same chat, in which the call stands with its result. It gets a message of its own that says so, with the mark
  of text of others if there is some. Otherwise it begins anew. So it does when the task, the skills or the tools were changed in the
  meantime, also while the run went on (`cron.changed.<id>` in `meta` names that run). What the user has done by hand is not tried
  again, except for something that happened.
- **The user hears of it** in the app, and in the chat that waits for the result, in the transaction that ends the run. Not while another
  try follows within half an hour, once for each outage, and in the chat only when the reason is another one than
  before. Other people than the owner only read that it did not work, without the reason and the name, which often is the beginning of the
  task. `[CRON_FAILURE]` is a sign for us and never sent.
- **A run that was cut off** by the end of the app or by heat is not tried again, because nobody knows what was done. It is told like a
  failure. What the user stops is not.

### A permission that is missing

Nobody can be asked while a run goes on. So `cronjob_manage` says when a routine is made or changed which tools its runs may
not use yet, but only those that its task names or that the agent has used in this chat. What a run is refused for want of a
permission is noted (`MissingPermissions`, `cron.missing.<id>` in `meta`) and told with its end: a notification that opens the page of the
routine, and a message in the chat of the owner that gets the results. Each tool once, until the user has decided about the tools of
this routine. Nothing is told of what the user has taken away, and nothing after text of others, which may be what wants it.

### What starts because something happened

`RunWhen` is the schedule of a job that waits for a `CronTrigger`. `CronTriggers` notices what happens, and nothing else
about such a job is special: runs, limits, permissions, delivery and `[SILENT]` are those of every job.

| Trigger | How it is noticed |
|---|---|
| `PageChanged`, `FileChanged` | A look of our own code at the pace of the job, one hour if nothing else is said and never below 5 minutes, or 15 while the phone [saves energy](energy.md#what-it-costs-to-wait-for-something). A page is asked with `ETag` and `Last-Modified`; its text is compared, not its code. The first look only remembers, and so does the first one after `pageReader` rose, the version of our reader of pages, or after the phone got another language: neither may start a run |
| `MailCame` | A look at the inbox, at the same pace: one question for the number of the next message, and the headers of what came since. The first look only remembers. See [mail.md](mail.md#waiting-for-mail) |
| `MessageCame` | A messenger reports a message after it is stored and its sender was let in |
| `WebhookCame` | `POST /v1/hooks/{id}` of the API server, with the key of this job |
| `PlaceCrossed` | The system, through `HostServices.places`: arriving, leaving or both, 50 m around the place at least |
| `RoutineEnded` | Another routine of the same agent has a result. It is told in the transaction that ends its run |
| `ChargerConnected` | `DeviceStatus` turns from not charging to charging |

- **On disk first.** What happened is a row with a key of its own, so the same thing told twice counts once. Then the
  job is due: at once for places and the charger, because iOS gives the app only seconds, and after 30 seconds for the
  others. All that waits by then makes one run. The rows are taken in the same transaction in which the run begins, so a
  crash loses neither.
- **A model is asked only for something.** A look that finds nothing new, and one that fails, cost no request. After
  five failures in a row over a day or longer the job is paused and the user is told why. A page without any word, as
  those that scripts make, counts as a failure; an empty file does not.
- **The agent hears what the first look saw.** `firstLook` waits for the look that began with the job, 20 seconds at most,
  and the result of `cronjob_manage` has the beginning of the text in the fence (`ToolResult.quote`), or why nothing could
  be read.
- **What it means is data.** The prompt of the run says in our words what happened. What was found, sent or written is
  put into the fence for [text from outside](security.md#untrusted-text).
- **Routines cannot start each other for ever.** An event has the depth of the run that caused it, plus one. A file that a
  job changed itself does not wake it, and after five in a row the next one is left out and says so. Routines that wait for
  one another are checked when they are saved: a circle is refused, and so is a chain of more than five. 50 runs a day
  (`cron.event_runs_per_day`) are the end for each job; what happens then waits, at most 100 things.
- **One after the other.** What a routine gets from the one before is its result, as data. One that had nothing to say
  (`[SILENT]`) has a result too, and the next one is told so. A run that failed starts nothing. When the one before is
  deleted or paused, the page of the next says so.
- **Pages at home.** An address in the home network is opened only for a routine whose owner agreed to exactly that address
  (`isHome`), see [security.md](security.md#addresses-the-agent-puts-together).
- **At the border of a place** a phone seems to come and go, and on a wireless charger it can lose the current again and
  again. What repeats within ten minutes counts once.
- **No more is kept than is read.** What waits for one run has 24,000 characters together, whatever was sent. The rest is
  cut off, and the agent is told so.

`cronjob_manage` shows the first 300 characters of a task, and all of it for `list` with a `job_id`. A longer one is replaced only by a
call that gives the `prompt_id` shown there, so an agent cannot lose what it has not read.

There can be 100 routines that are on or paused (`LocalCron.maxJobs`). One that is finished does not count until it is turned on
again. It stays until somebody deletes it; `list` of the tool has only the ten that ended last and says how many more there are.
`repeat` is the number of runs after which a routine ends, and 0 takes that away. One that had reached it stays finished until
`resume`.

A routine in the time zone of another city stays there when its time is changed without a zone, and the answer of the tool says so,
because the user may have meant their own clock. The card shows the zone. Every time the tool gives is one of the clock of the
phone with its offset (`2027-01-05T08:00:00+01:00`, `times_in` names the zone), because small models repeat it as it is.

The tool has one parameter for all of them, `when`, next to `schedule`. Its action `look` looks at once at
the page or the file of a job and says whether something is new, without running the job.

### Reminders

Without a time `notify` shows its notification at once. While the app is on the screen it comes without a sound. A
reminder sounds then as well, because the user asked to be told at that time.

"Remind me at 9 to call Ana" is no routine. The tool `notify` with a time (`at`, or `time` and `weekdays`) hands a finished
notification to the phone, which keeps it and shows it by itself: no model, no network, no running app. `list` and `cancel`
are actions of the same tool. `in_minutes` is for "in ten minutes", so that a small model has nothing to calculate. `at` stands before it, because a small
model prefers what it reads first, and turns with a small window name the next days with their dates.

| | Kept by | Comes |
|---|---|---|
| Android | `Reminders` in fc_native, with one exact alarm for the next one. It is set again after a restart, an update and a change of the clock or the time zone. What came due while the phone was off is shown right after | To the minute. Where the user took the permission for exact alarms back (Android 12), as late as a [routine](energy.md#how-late-a-routine-may-be) |
| iOS | `UNCalendarNotificationTrigger` | To the minute. iOS keeps 64 for an app |

One that comes once is a moment, wherever the phone is then. One that repeats is a time on the clock of the phone. The app
allows 50. The page of the routines lists them, also those that were set from a messenger, and a tap opens the chat they
came from.

What the owner asks for in their private chat with the agent on a messenger also comes there, as a finished message. The runtime does
that part (`ChatReminderCalls`, `ChatReminders`), and the phone the other: the same reminder has the same id in both, and is listed, cancelled
and deleted as one.

- **Kept** in `chat_reminders` in `state.db`, before the agent hears that it is set. They are no routines: no list of those
  shows them, and nothing that holds a routine back holds them, such as an empty battery or `cron.enabled`.
- **On time** with the alarm of the routines, which is set for whichever comes first. So the app wakes for it on Android. On an iPhone
  the message is on time only while the app is open, and else follows when it runs again. The notification does not depend on that,
  and the agent is told to say so.
- **Once.** That it is due and that it is handed to the delivery ledger is one transaction. From there it is a message like any
  other: one that may have arrived is reported and never repeated, and one for a messenger that is off waits a day and is then
  reported. One that repeats is left out while its messenger is off or removed, or it would be reported every day.
- **To the owner only.** If the chat is not one of the owner any more when the time comes, nothing is sent there.
- **Late** by more than ten minutes, it says for when it was. Of one that repeats, times that were missed are one message.
- Where the phone may not show notifications, the message comes alone, and the agent says so.

A reminder from the app, from a routine, from a subagent or from a group comes to the phone only: a group is no place for what one person
wants to remember.

### Zones and exact times

Offsets of the phone's own zone and of all others come from the IANA database. The app
brings one with the `timezone` package. The systems have one too: Android 10 and later
update it through Google Play, iOS and older versions of Android with the system. The
newer of the two is used, so an old phone does not fall behind and a new rule does not
have to wait for a release. The package is updated before each release, see
[release.md](../release.md).

An agent works to the minute on Android, with an exact alarm like that of a [reminder](#reminders), see
[energy.md](energy.md#how-late-a-routine-may-be). iOS does not always let it. The app says
what holds where a time is chosen: on iOS on time while the app is open or held in the background, else hours late or not at all, with the
advice to give what must be on time to an agent on a machine that is always on.

## Configuration

`config.json` uses the keys of Hermes where both have the setting.

| Key | Default | Meaning |
|---|---|---|
| `model.default` | none | `provider/model` for agents without their own |
| `model.fallbacks` | none | Tried in order. Without it the other accounts take over by themselves; `[]` means never |
| `auxiliary.model` | none | Titles, summaries and reviews; none uses the agent's model |
| `providers.<id>` | | `base_url`, `name`, `wire`, `context_window`, `region`, `enabled`. The `region` of Bedrock decides the address when there is no `base_url`; an AWS address decides the region a request is signed for. One that is off is asked nothing, and is in the lists as not connected |
| `agent.default` | `default` | Default agent. Ids are permanent; the first agent is called `default` |
| `agent.max_turns` | 120 | Model calls per turn |
| `agent.unattended_max_turns` | 120 | The same for jobs and subagents |
| `approvals.mode` | `manual` | `manual`, `smart` or `off` |
| `approvals.timeout` | 300 | Seconds |
| `approvals.tools` | `{}` | `allow`, `ask` or `deny` by tool name or glob |
| `approvals.deny` | `[]` | Command globs that never run |
| `compression.enabled` | true | |
| `compression.threshold` | 0.5 | Share of the context window |
| `memory.memory_enabled`, `memory.user_profile_enabled` | true | |
| `memory.flush_min_turns` | 6 | Messages of the user in the replaced part from which on the agent looks for what to remember before a summary; 0 for never |
| `memory.memory_char_limit`, `memory.user_char_limit` | 2200, 1375 | |
| `delegation.max_concurrent_children` | 2 | Of all levels together |
| `delegation.max_depth` | 3 | 1 to 3; with 1, helpers start no others |
| `web.search_backend` | `auto` | |
| `web.search_fallback` | `false` | Whether DuckDuckGo may answer when a chosen Brave or Tavily does not work |
| `web.searxng_url` | none | Address of a SearXNG server |
| `web.local_hosts` | `[]` | Hosts of the home network, with or without a port, that the browser of the agents may reach, and `web_extract`, `web_download` and `http_request`, which ask before they read there. All other private addresses are refused |
| `stt.enabled` | true | Whether recordings become text |
| `stt.provider` | `auto` | Id of a provider, or `local` for the phone alone |
| `stt.language` | empty | ISO 639-1; empty finds out |
| `stt.<provider>.model` | none | Instead of the model the app would take |
| `image_gen.provider` | `auto` | Id of a provider, or `off` |
| `image_gen.model` | none | Without it, one that is known or that the server lists |
| `skills.hub_url` | `https://clawhub.ai` | Where skills come from. The token of an account at ClawHub is in the keychain (`skills_hub_token`) and goes to `https://clawhub.ai` only. Nothing needs it: it raises the limits of the hub |
| `cron.enabled` | true | |
| `cron.event_runs_per_day` | 50 | How often what happened may start one job within 24 hours |
| `mcp_servers.<name>` | | `url`, or `command`, `args` and `env` as Hermes and OpenClaw write them; `workspace` (an agent whose files the command may use), `title`, `enabled`, `agents`; without `agents` all of them may use it. Only the app on the phone writes `command`, `args`, `env` and `workspace` |
| `channels.<id>` | | See below |
| `gateway.allowed_hosts`, `gateway.allowed_origins` | `[]` | More names of the phone, and web pages that may connect |
| `gateway.*` | | See [security.md](security.md) |
| `energy.mode` | `auto` | When the agents can be reached: `open`, `charging`, `always`. See [energy.md](energy.md) |
| `energy.reliability` | `auto` | How much battery that may cost: `maximum`, `saving`. See [energy.md](energy.md) |

An agent can have its own model, approval mode and turn limit; the values here
apply to agents that have none. It can also have a temperature and a longest
answer, which without a value are left to the model.

The settings of a channel are the same everywhere, and each channel may add its
own:

| Key of `channels.<id>` | Without it | Meaning |
|---|---|---|
| `enabled` | | Turning it off keeps the settings |
| `agent` | the default agent | Who answers |
| `dm_policy` | `ask` | `ask` about new senders, `allowlist`, `open` for everybody, or `off`. See [security.md](security.md#channels) for what a stranger gets with `open` |
| `allow_from` | nobody | Ids of senders who may write |
| `owners` | nobody | Ids of senders that are the user; only they approve from a chat |
| `groups.<chat id>` | people who may write are answered when they mention the agent or go on with it in a thread, the owner is asked about others | `enabled`, `require_mention` (true), `allow_from` (everybody), `agent` |
| `show_progress` | on | Show in the chat what the agent writes while it works. What it says before it uses a tool stays as a message without sound. A message it takes on is marked with eyes, where the messenger has reactions |
| `voice_replies` | on | A voice note is also answered with a voice message, spoken by the voice of the phone. Answers over 3000 characters, or with sound of their own, are only written |

Somebody can have several ids, such as a number and one without it on Signal and WhatsApp, and on Discord and Slack a
private chat has an id of its own. The settings may name them by any id that comes with their messages, and stay as they were
typed. A channel learns from the messages what belongs together, and keeps it for whoever is in its settings (`KnownPeople`).
`ChannelHub.idsOf` tells the runtime. So the chat with the user is known (`ownersChat`) before they write again, also after a
restart: for `send_message` to the bare name of a messenger, `/handoff`, questions about something in a group, the results of
routines and the home of Hermes clients. A routine knows in the same way whom it may write to because they are let in. Which ids
count is in [security.md](security.md#channels).

A messenger without a token is linked: its own app confirms this phone as another device.
`ChannelHub.link` makes such a link and tells each step, first a `ShowLinkCode` or one
`ShowLinkQr` after the other, then `LinkConfirming`, and at the end `ChannelLinked`. Only then are the
settings written, among them the `account`, and an attempt that nobody listens to any more changes
nothing. There is one attempt at a time, and the channel stays disconnected meanwhile, because
two connections of one device end each other. Removing the channel ends the link.

| Key of `channels.whatsapp` | Without it | Meaning |
|---|---|---|
| `account` | | The linked number, written by linking |
| `mode` | `self` | `self` is the number the user writes with, `number` one of the agent. Both follow the rules above |
| `read_receipts` | off | People see that a message was read which the agent answers, and that it is typing. Without it only the chat of the user with themselves is marked with eyes |
| `sign_answers` | on | With `self`: the name of the agent stands above its answers |

Linking turns `read_receipts` on. With `self` it sets `dm_policy` to `allowlist` with an empty list, with `number` to `ask`.

With `self` three things are different. The only owner is the account itself, whatever `owners` says, and its chat with
itself is answered whatever `dm_policy` says. A group that is not in `groups` is ignored, without a question. And
`WhatsAppGate` asks the rules about each message before the core sees it, so that whoever is not let in leaves no trace, and
whoever is added is there at once, without connecting again. Before the network it asks them once more: an
`OutgoingMessage` goes to somebody who is let in, or it is `isApproved`. That says that the owner has agreed to it: `send_message`
sets it, whose policy asked for permission, and the runtime for the chat that the owner chose for a routine. What a client sends with
OpenClaw's `send` does not have it.

When a messenger ends a channel for good, by ending the link or by blocking the account, the
owner gets one notice about it. Everything else that needs attention stands on the page of the
channel.

The schema has no defaults for entries with free names, so whoever reads these
applies the middle column.

Unknown keys are kept, so that a newer version can be tried and left again.
