# Hermes compatibility

FlutterClaw plays two parts in a Hermes setup, and both work without changes to
Hermes.

1. **The phone is a gateway.** Hermes Desktop, the web app, the TUI, the CLI and
   other agents connect to it as they connect to any Hermes server.
2. **The phone is a client and a device.** The app connects to a Hermes server,
   shows its chats, answers its approvals, and lends it the phone.

The reference is Hermes Agent `main` as of January 2027 (1.0.6, commit
`3b947893`). The contract is `hermes-gateway-v1`: JSON-RPC 2.0 over a WebSocket at
`/api/ws`, with a REST surface on the same origin. Hermes publishes it as an
OpenRPC document, against which our messages are validated in tests.

## Hermes has no nodes

"Node" is an OpenClaw word. Hermes knows two ways to use a phone, and we implement
both:

| Mechanism | Transport | What it offers | Needs on the server |
|---|---|---|---|
| **Device access** | REST, polled when a `mobile_*` tool starts | Calendar, reminders, contacts, location, health, alarms | The `hermes-mobile-app-connector` plugin |
| **Device bridge** | `device.*` requests on the WebSocket | A shell: files and commands run on the phone | Nothing |

Device access is what most people want and is offered first. The bridge is off
until the user turns it on for a machine and an agent, exists only where the phone
has a Linux sandbox, and asks before it runs a command unless told
otherwise.

## How our words map

| FlutterClaw | Hermes |
|---|---|
| Agent `<id>` | Profile `<id>` |
| The first agent, `default` | The root profile, which cannot be deleted over the wire |
| Default agent | Active profile (`/api/profiles/active`) |
| Chat | Session |
| Routine | Cron job |
| Machine | Gateway connection |
| Principal | Login or access key |

## Decisions

- **Session authority.** We advertise `session_authority`, `replay_paging` and
  `reply_surface` together, as current clients expect, and implement what they
  promise: durable admissions, revisions, generations and replay.
- **Names stay.** The name of a profile is the permanent id of its agent, so a
  client that remembers one keeps talking to the same agent after another becomes
  the default. A client that asks for `default` after that agent was deleted gets
  the default agent.
- **Truthful identity.** The phone reports the version and name of FlutterClaw. We
  do not pretend to be Hermes and never use the client names of its apps.
- **Unknown is refused.** A method we do not implement is answered with `-32601`,
  an unknown path with 404, in the exact form Hermes uses, so clients hide what is
  not there.
- **Sign-in is on by default**, also on loopback. See
  [security.md](security.md#the-gateway).
- **A message that changes.** Hermes tells nobody when a stored message gets another
  text; its clients read the messages again after `message.complete`. The words of a
  voice note are written down before the answer begins, so the phone also sends
  `message.updated` with the `message_id`. That event is ours. Clients that do not know
  it ignore it, and the app reads the end of the chat again.
- **Turns and rows.** A client of Hermes finds out by itself which stored messages belong to
  one turn. Ours say it: `turn_id` of a message, and of the answer to `session.resume` while a
  turn runs; `is_error` of the result of a tool that failed; `row_kind: compaction` of a
  summary; `user_row_id` in `message.start`. `approval.settled` and `clarify.settled` say how
  it ended: `choice` and `answered_by` are ours, and `reason` is always there, where Hermes names only why a
  question closed without an answer. Clients that do
  not know these fields ignore them, and [the app can do without](#rows-and-events). A turn that was
  stopped before it said anything leaves a hidden message with `finish_reason: interrupted`, as
  Hermes stores it behind a tool, and a hidden prompt of the same turn that tells the model that the request is over.
- **An answer for a messenger too.** Hermes sends what is said in a client only to that client. When
  a session is a chat of a messenger that is set up, `info` of `session.create`, `session.resume` and
  `session.info` has `deliver_to` with `channel`, `chat_type` and `name`, and `prompt.submit` takes
  `deliver: true` for that one prompt: the answer then also goes to this chat, through the same
  deliveries as every other. Without it the answer stays with the clients. A client that may not
  approve, or that runs on this phone, gets `permission_denied`, a session of no messenger `unsupported_control`. An answer the
  messenger does not have says so in `display_metadata.delivery`, with `channel`, `status` (`waiting`,
  `failed`, `unknown`) and a `reason`, and `message.updated` tells of each change. All of this is ours.
  A server without `deliver_to` gets no `deliver`, and the app offers no choice there.
- **Pictures from the web.** `display_metadata.pictures` of an answer, and `pictures` of its `message.complete`, are the
  addresses in it that can be loaded [without asking](security.md#untrusted-text). They are ours. For the answers of
  a server that does not send them the app asks.
- **When a summary comes.** `context_summary_at` in `info` is the number of tokens at which older messages are summarized, or
  null when that is turned off. It is ours. Without it the app measures how full a chat is by `context_length`.
- **Several questions at once.** `clarify.lock` stores one answer of a request. It can be given anew until
  the last question has one: people go back to an earlier question. `remaining` lists what is still open.
  What was locked counts when the time runs out. Each answer starts the time again, and so does `clarify.activity`, with which
  a client says that somebody is filling in the card.
  A `clarify` request also has the `prompt_id` of what it asks, which is ours: its own `id` is new for each process, and the
  phone makes a notice about the same question. As events, each question has a `prompt_id` that begins with that one.
- **How an answer came to be.** `answered` in `message.complete`, and the same in the `display_metadata` of its row, when it was
  not as usual: `model` (the name of the model), `stands_in_for` (`battery`, `offline`) when another model than the usual one
  answered, and `effort` when the words of the message asked for more or less thought. All of this is ours.
- **A search in the archive, or outside it.** `GET /api/sessions/search` takes `archived` (`exclude`, `only`, `include`) as the
  lists do. In the search it is ours, and without it both are found, as Hermes does. The app asks for each on its own, so that
  archived chats take no places from the others, and sorts out itself what a server without it sends.
- **The face of an agent.** Hermes knows no emoji for a profile. Ours is a note in the open part of the row, `ui_meta.emoji`.
- **Models that need a yes.** `selection_warnings` in the row of a provider has the question for each model that learns from
  what one writes. A new chat has no session that could ask, so the app asks before it keeps the choice. If the server asks the
  same at the first message, the answer counts; if it asks more, the user reads that too. A provider with `unreachable` did not
  answer the server, and the list of models says so.
- **How hard a model thinks.** `reasoning_effort` in `session.info` is empty when nobody has chosen a level, and else the
  level that the model really uses, which is a lower one when it does not have the chosen one. `reasoning_effort_wire` is what
  the model is asked for, also when nobody has chosen it. `capabilities` in `model.options` names the levels of each model. All
  of these are fields of Hermes.
- **Which models see pictures.** `model.options` of Hermes does not say it. Ours is `vision_models` in the row of a provider,
  from model to yes or no, without the models where that would be a guess. It is not in `capabilities`, which the schema
  of Hermes closes. The app asks when a picture is attached, and says so before it is sent.
- **What people choose a model by.** The names, sizes and prices that the phone knows are `model_facts` in the row of a
  provider, from model to `name`, `context_window`, `input_price` and `output_price` (dollars for a million tokens). A
  model in use that its provider does not list has none. The field is ours. From a server without it the app shows the
  ids, and recommends what `featured_models` says.
- **A control that comes too late** is refused with `stale_generation` and names the turn that runs in
  `execution_generation`, so that it can be sent again. A Desktop or web app that has not declared
  `control_refusal_generation`, and a client that takes requests and has not said who it is, do not get the number:
  older builds take it for the turn they show and then miss its start.
- **Models that train on chats.** As in Hermes, `selection_warnings` of a provider has the question for each of them, which a
  client asks for a new chat. `session.mutate` answers `confirmation_required` with a `confirm` to send back, and
  `profiles.configure` and `/api/model/set` answer `confirm_required` until `confirm_expensive_model` comes along.
- **An archived chat** comes back to the list when the owner writes in it, or somebody in a direct chat, with an ordinary
  `sessions.changed`. Hermes leaves one archived that was archived by hand; on a phone it would hide who writes.
- **After a restart** no client can get the events it missed. A client that names a chat in
  `client.hello` whose events are gone is told `snapshot_required`, and gets `session.reclaimed`
  with the reason `lru_evict` as well. Desktop opens its chat again only after the second
  one, and then shows the answer the phone goes on with. Both are messages of Hermes, but Hermes
  itself sends only the first.
- **A waiting message.** It can be cancelled and it can go next (`prompt.send_queued_next`, `send_next` in its `controls`).
  It can neither be edited in its place nor be given to the turn that runs, and `controls` does not name those two.
- **Another model during a turn.** A model or an effort that is chosen while an answer comes is stored and answered with
  `status: deferred`: the turn that runs keeps what it began with, the next one takes the new choice.
- **`/compress`.** The receipt says what became of it, in one sentence (`summary.headline`) without Hermes' line of token
  counts. When no model could write the summary, nothing has changed: `noop` and `aborted` are set, and the sentence says
  why. `--preview` is answered with `lines` and changes nothing. How many of the latest messages stay is the phone's
  choice, so `here [N]` and `--keep N` are refused with `unsupported_control`.
- **Beside the conversation.** `/btw` and `/background` have methods of their own, `prompt.btw` and
  `prompt.background`, because a server refuses them in `slash.exec`. The answer is an event (`btw.complete`,
  `background.complete`) that is no part of the chat and that nobody can ask for again. `/btw` is asked with the end of the
  conversation, 24,000 characters at most, and with a part of what the tools returned, marked as text of others; when something
  is left out, the model is told so and does not claim that it was never said. The same goes for `/btw`
  in a messenger, which is there in direct chats only. The app shows it on a card between
  the messages for as long as it runs, and says that it is lost when the server can no longer repeat its events. A failed
  one begins with `error:`. With a file it goes the way of a message to be uploaded, and is then handed over with these
  methods as well; it is never handed over a second time. The `task_id` of a task in the background is the id of the chat it
  has, as with Hermes. The card leads there when the task is over, because a Hermes server does not show that chat
  earlier, and also while the task waits for the user there, which only a phone lets it do.
- **Commands that a client cannot run** have `slash_exec: false` in `commands.catalog`. The app does not offer them, except
  those it does by itself. The phone says so only of `/btw`.
- **Prompts that nobody typed.** A client marks what it sends by itself with `automatic`, and `gateway.ready` says with
  `automatic_turns` that the phone takes it. It is a prompt like any other, because the phone names no client in a turn and
  notes no presence. Only `deliver` is refused with it: nobody chose to write to somebody else.
- **The line of a wait.** `wait_notice` in the answer to `session.resume` and `session.create` is the last `thinking.delta`
  of the turn that runs, as long as nothing has happened since. It is for those who come in the middle of a wait.
- **Why a turn ended early.** `stop_reason` of `message.complete` is `max_tokens` when the model ran into its output limit
  again and again, and `max_turn_requests` when the agent used all its steps. `silent` says that it chose not to answer, and did not give a file either.
- **`hud_origin`** of a prompt is taken and has no effect: the small window of Desktop that it speaks of can only see the screen of
  a computer.
- **Checkpoints** (`rollback.*`) are not served. They are states of a whole folder; the phone keeps only the earlier version of
  each file that an agent changes (`runtime.md`). Desktop says in the history of a file that there is none.
- **`process.stop`**, which `/stop` of a client calls, ends the helpers of the chat and says how
  many in `delegations`. `killed` is always 0: programs of an agent end with its command.
- **The official Hermes mobile app is closed source.** We never tested against it
  and do not claim that it works.

## Rows and events

A client learns of a chat in two ways: from the rows that the server has stored, and from events while
a turn runs. Both tell the same story, neither tells all of it, and an event does not say in which row
its words will be. This is how the app makes one chat of them. The code is in
`packages/fc_client/lib/src/timeline`.

- **First rows, then events.** The app follows a chat with `session.resume` and holds the events that
  come. Then it reads the last rows, back to the message that the agent works on, and asks for the
  events of the running turn until they begin before the end of the rows. Of these events it takes the
  ones that say more than the rows. A tool is known by the id of its call and what it was called with, a
  text by its number in the turn (`segment`), a thought by its words. Hermes counts only texts, our gateway
  also thoughts without one. A text that Hermes does not report, because it was told so
  (`display.interim_assistant_messages: false`) or said the same before, is not counted: the `offset` of
  the next one goes on behind it. Nothing names a turn that nobody typed in the rows of a Hermes server.
  It begins with the prompt behind the last turn that is stored to its end.
- **Names that stay.** Whoever reads must not lose the place, so whatever is on the screen keeps its id
  for good. A turn is called by the `submission_id` of the message that began it. If there is none, it is
  called by its `turn_id`, or by the number of its first row. A step is called by the call before it. When
  the app learns more later, the first name stays; it is saved together with the last 60 rows of the chat.
- **After a gap.** The connection says with `replay` what it missed, and the events that come again
  close a short gap. When they are gone (`snapshot_required`, or an older server), the app reads rows back
  to something that it knows, and what it saw stays where the rows have nothing about it. What nobody
  can know any more is said that way: a message that may have arrived is "uncertain", and a tool whose
  result is lost is no longer shown as running.
- **Older rows.** They come 100 at a time. Those that nobody sees, such as the rows of a turn that had nothing
  to say, do not count: the app reads on until there is something older to see, and does that by itself when
  the last rows of a chat are all of this kind.
- **What others take back.** After `rewind` or `reset` nobody can tell from new rows how many of the old ones
  are gone, so the app reads back to a row that was there before the change. It never takes back what its own
  user has not seen when they asked for it. The change names the version of the chat from before the app read the
  rows again, and fails when anybody said something since then, or when the connection broke so that these rows
  are not shown yet.
- **Failures.** The row of a failed turn (`failed_turn`) carries `error` and `error_surface` in
  `display_metadata`, as the event did. A chat that is loaded offers the same way out as one that was watched.
  After a tool that is "continue" and never "send again". A limit that the provider has given an end has it in `resets_at`, in
  seconds, counted once when the turn failed. The app counts down a short one; a longer one says the time and can be tried
  before, because it may end earlier.
- **A message that no agent got.** Hermes keeps it as `content_refused` with a notice in `display_metadata`. When the turn
  was stopped before it began, the app shows a stopped answer, otherwise a refusal with that notice.
- **The line below an answer.** With `display.runtime_footer` a server adds one such as `model · 5% · ~/dir`. The event has it
  at the end of `text` and in `runtime_footer`, the row only in `display_metadata`. The app takes it out of the text and shows
  it below, so that it is not copied, shared or read aloud. The phone says there, and only in these fields, when
  another model answered than the one that was chosen, and why.
- **What waits.** `pending` lists the messages in the line, and the notes to the running turn with
  `steering: true`. The app also remembers its own notes, because a Hermes server lists them only until the
  agent took them over. `pending_steer` is something else: in the result of a turn, a note that the
  agent never read. The gateway of Hermes makes the next message of it, and so does the phone, so a client has
  nothing to do. Hermes hands it back only to its command line and in `/v1/runs`; the phone does not.
- **Said once.** A prompt has an id, so it can be sent again until an answer comes. A note has none: when the
  answer to it is lost, the app looks for it in the rows and asks the user if it is not there. What was sent as a
  prompt never becomes a note.
- **Long results.** The app asks for 2,048 characters of each result of a tool (`tool_preview_chars`), as
  Desktop does, and reads the message by its number when somebody opens the step. The results that
  clients show as cards come whole.
- **Without our fields** a client still gets every message, answer and tool in the right order, and
  each turn has its end. It compares words, ids of calls and times instead of `turn_id` and `user_row_id`.
  What it can miss is small: a failed tool whose result does not begin with "Error" looks finished, a
  summary is not mentioned, two turns of a routine or a helper without a message between them can look
  like one, an answered request does not say by whom, and the words of a voice note come with the
  end of the turn. `packages/fc_client/test/e2e/phone_fields_test.dart` runs the app that way, and
  `test/timeline/histories_test.dart` runs random histories of both kinds of server.
- **A search by hand.** `test/timeline/hunt.dart` reads many random histories in no time.
  `test/e2e/crowd.dart` lets several devices use one chat of a real gateway at once, over connections that are slow
  and break, while the phone crashes and somebody rewrites, branches or summarizes.

## Routines

- **Only by hand.** Hermes has no job without a time. The phone sends such a routine as
  `schedule: {kind: "manual"}` with `manual` in `schedule_display`, no `next_run_at` and
  the state `scheduled`. The clients show the words of a kind they do not know. The app
  stores such a routine on a real Hermes as a paused job for `59 23 29 2 *`, and our
  gateway reads that as `manual`.
- **When something happens.** Hermes has no such job either. The phone sends `schedule: {kind: "event"}` with what it waits
  for in `schedule_display`, which clients show, and `next_run_at` when it looks next. `trigger` (the same object that a
  client may send to make one, with `home` for a page in the home network that the owner agreed to, and `job_name` next to
  `job_id` for one that waits for another job) and `trigger_state` (`looked_at`, `changed_at`, `problem`, `has_key`) are ours. A client
  that sends back the `schedule` it was shown changes nothing. The app offers such routines only on the phone.
- **Time zone.** `timezone` of a job is the zone its cron expression is read in, and null follows the phone. As in Hermes a
  change that does not have the field keeps the zone, and null or an empty text takes it away.
- **Runs.** `live_execution` and `latest_execution` are rows of the log of runs as in Hermes.
  A run that did not start is `missed` and one that was stopped is `cancelled`; neither
  is a failure.
- **A result that did not arrive** is told in the words of Hermes: `last_status` is `delivery_failed` with the reason in
  `last_delivery_error`, and `delivery_outcome` of the run is `failed`. `last_delivery_queued` and `last_delivery_unverified` stand for one
  that waits for its messenger and one that may have arrived; `last_status` stays `ok` then. The app shows such a result as not sent and
  offers to send it again, not to run the job again. The protocol has no method for that, so the offer is only there for the phone itself.
- **Ours.** `waiting_reason`, `waiting_kind`, `unread_count`, `changed_by` and `changed_at` of
  a job, and `unread` and `summary` of a run: the first words of its answer, or why it failed, because a
  result that a messenger got is not in the inbox. `inbox.read` takes the id of a run without a chat
  too. Of a Hermes server the app takes what is unread, what a run brought and whether it failed from
  `inbox.list`: the preview of a session is only what the agent was told. Of the phone's own, a run that somebody
  archives leaves this list (`archive`), and `failed` ends when somebody writes in its chat. In the rows of
  sessions `last_turn_failed_at` is ours. A Hermes server does not list which chats
  failed; the app knows it of those it followed at that moment.
- **Waiting.** `waits_for` (`provider`, `limit`, `network`, `phone`) and `retry_at` in a
  `status.update` are ours: the app says in its own words what a turn waits for. An empty
  `thinking.delta` ends the wait. A Hermes server has only a sentence, where the app looks
  for "retrying in … s" and for a limit, and the line of `thinking.delta`, of which the app takes those that begin with
  the sign of a wait. `wait_notice` of `session.resume` is that line for somebody who comes later.
- **How a turn of a Hermes server ends.** `turn.finishing` ends the writing and not the turn. `stop_reason` says that an answer
  is incomplete or that the agent may not do more steps, unless there is a `failure_reason`. After `silent` nothing is left
  of what the agent thought, and a task in the background that ends so is only seen by the one who asked for it here.
- **A reply in the chat of a scheduled job** is answered in a new chat, `continued_session_id`. The app in which it was written
  goes there, once. The others, and whoever comes later, have a line in the old chat that leads to it.
- **What a Hermes server asks.** A paid job (`spend`), a folder (`access`) and changes of files (`edit`, `edit_changes`) have cards
  of their own kind; the changes are shown as a diff that our code makes. The `title` of a question stands among the words of
  the machine and is never the title of the card. While somebody fills in a card, the app says so with `clarify.activity`, at
  most every 15 seconds and only when a key is pressed or something is chosen.
- **Files.** A client sees the workspace of an agent as `/workspace` and everything else of
  the app below `/phone`, in what the socket sends and over REST in chats and routines.
  `/api/fs` and `/api/files` serve the workspace under that name.
- **Deleting** cannot be taken back in either protocol. The app hides a routine first and
  deletes it when the notice with "Undo" is gone.

## Chats of the API

A program that uses `/v1/chat/completions` sends the whole conversation with each request. With
`X-Hermes-Session-Id` it names the session, and the phone goes by what that session holds. Without it
the history in the request decides, as in Hermes:

- **Which session.** The instructions and the first message of the user give the chat a name, and so does
  `X-Hermes-Session-Key`, with which a program keeps its people apart. Up to eight sessions go by one
  name. The one goes on whose questions are the same and whose answers fit best. Of the answers only
  letters and digits are compared, and a part is enough, because programs change what they send back.
  If none fits, a new session begins with the history of the request.
- **Two at once.** A session that is about to get a prompt, or has one waiting, is not given to another request.
- **Pictures.** A session that begins with a history gets the pictures of the user too, the newest 20
  of all messages together. `[picture]` stands for each of the others. The history of a stored response
  has only words.
- **Files of an answer.** A PNG, JPEG, GIF or WebP up to 1 MB is inside the text as
  `![name](data:image/...;base64,...)`, three at most. Hermes takes 5 MB, and not in streams. A program sends the answers back
  with each request, so there is less room where a stream repeats its text, and none once a request has 5 MB. Of every other
  file there is a line with name and size. `GET /v1/runs/{id}` and a stored response have only such lines. In
  answers that come back, `[picture]` stands for the letters of a picture.

## Routes of our own

The API server has two routes that Hermes does not have. Other clients never ask for them.

| Route | What it does |
|---|---|
| `POST /v1/hooks/{id}` | Tells a routine that something happened. The bearer is the key of that routine and opens nothing else; the key of a client does not work here. Any body up to 256 KB, `Idempotency-Key` as with `/v1/runs`. `202`, or `401`, `409` for a paused routine, `413`, `429` |
| `POST /v1/tasks` | What version 1 had: `message` or `text`, and `session_key`. A run like that of `/v1/runs`, with the same rights. It is never refused with `429`: it waits for its turn, behind those with the same name. `session_key` may have a slash, because it is only a name. Also on the port of OpenClaw clients, where version 1 had it. `202` with `ok`, `accepted`, `session_key`, and `run_id`, which is new |

## Conformance

`packages/fc_gateway/test/hermes` replays recorded sessions of a real Hermes
server against ours and compares the messages. `packages/fc_daemon/conformance`
starts the headless daemon and drives it with the real Hermes Desktop, web app,
TUI and CLI, and lets our client use a real Hermes. The tables below are kept up to date with the results.

<!-- conformance:begin -->
28 December 2026, against the headless daemon on Linux with a scripted model. Clients: Hermes Agent 1.0.6 (2026.9.24, commit
`8ec821ac`): Desktop (Electron 44), web app, `hermes --tui`, `hermes chat`, `hermes peer` and the TypeScript client
of `apps/shared`; `@modelcontextprotocol/client` 2.6.0 and `mcp` 2.3.0. ✓ ran and passed, – was not run, "no" is not possible.

On `d7af4140`, later the same day, only these ran again: `client`, `terminal`, `cli`, `webapp`, and `machine` of `live` with the
line below the answers turned on. They passed, with a network gone for 8 s in place of 10 minutes. Desktop, `hermes peer`, MCP and
the other programs of `live` ran on `8ec821ac` only.

| Feature | Desktop | Web app | TUI | `hermes chat` | TypeScript |
|---|---|---|---|---|---|
| Sign in with the page and the number | ✓ | ✓ | no | no | ✓ |
| Sign in with an access key | ✓ | – | ✓ | ✓ | ✓ |
| New chat, list, streaming | ✓ | ✓ | ✓ | ✓ | ✓ |
| Thinking | ✓ | – | ✓ | – | ✓ |
| Tool | ✓ | ✓ | ✓ | ✓ | ✓ |
| Approval: allow, deny | ✓ | allow | ✓ | allow | ✓ |
| Approval: always | ✓ | – | – | – | ✓ |
| Question with choices | ✓ | – | ✓ | ✓ | ✓ |
| Stop | ✓ | ✓ | ✓ | – | ✓ |
| Steer, queue | ✓ | – | ✓ | – | ✓ |
| A waiting message goes next | ✓ | – | – | – | ✓ |
| Edit a message, branch | ✓ | – | – | – | – |
| Second client on the same chat | ✓ | – | ✓ | ✓ | ✓ |
| Network gone for 5 s and for 10 min | ✓ | – | ✓ | – | ✓ |
| Restart of the phone during a turn | ✓ | – | ✓ | – | ✓ |
| Go on with an earlier chat | ✓ | – | ✓ | no | ✓ |
| Pictures and files to the agent | ✓ | – | pictures | pictures | ✓ |
| Pictures and files from the agent | ✓ | – | – | – | ✓ |
| Slash commands | ✓ | – | ✓ | ✓ | ✓ |
| Choose a model, also during an answer | ✓ | – | ✓ | – | ✓ |
| Agents: create, use, delete | ✓ | – | – | – | ✓ |
| Agents: choose the active one | – | – | – | – | ✓ |
| Agents: rename | no | no | no | no | no |
| Routines | ✓ | page | – | – | ✓ |
| Skills, usage | ✓ | page | – | – | ✓ |

| Desktop and the TUI on one chat, the owner at the phone | Result |
|---|---|
| What one says, stops, renames or changes, the other shows | ✓ |
| Permission answered in the window, in the terminal, on the phone; a question answered in the terminal | ✓ |
| Another model during an answer: from the next message on | ✓ |
| A card, and a message sent while the phone is unreachable, over a cut: asked and answered once | ✓ |
| Restart while a command waits for permission and a message for its turn: asked again, then both done | ✓ |

| Other ways in | Result |
|---|---|
| `hermes peer`: add, ask, one chat for a conversation, run in the background, stop, wrong key | ✓ |
| An agent of the phone writes to an agent of a Hermes | not offered |
| MCP at `/mcp`: connect, list, call, refusals, with both client libraries and `hermes mcp add`, `hermes mcp test` | ✓ |
| Every command in [connect.md](../connect.md) and [automation.md](../automation.md) | ✓ |

| The phone as a client of a real Hermes 1.0.6 | Result |
|---|---|
| Sign in with a password in the browser, renewal, sign out, access key, wrong key | ✓ |
| Chats, streaming, tools, approvals, questions, stop, steer, queue, edit, branch, files | ✓ |
| `/btw` while the agent works, with a file and as the first thing in a chat, and `/background` with the chat of the task | ✓ |
| Lists, search, export, agents, models, skills, routines | ✓ |
| Connection lost or silent, message sent twice, restart and crash of the server | ✓ |
| Device access: location, calendar, reminders, contacts, and taking it back | ✓ |
| Device bridge: files, commands, background, asking first, stopping, and taking it back | ✓ |

What does not work, or not in the same way:

- **Renaming an agent** from a client is refused with "The id of an agent cannot be changed. Rename it in FlutterClaw.",
  because Hermes renames the id.
- **`hermes chat -q`** waits up to five minutes for the owner of the phone when a tool needs approval. Hermes itself blocks the
  tool at once. `hermes chat --resume` and `/title` look only at the computer, and `hermes -z` accepts no
  remote server; that is the same with every server.
- **Desktop after a longer cut** shows that the phone is unreachable and catches up by itself. After a restart the phone
  writes the interrupted answer again from the start, at most twice.
- **Desktop's own behavior with remote machines**, the same with a real Hermes: the chat of an agent is not in the list ("No
  chats yet"), a branch of a chat with tools loads until it is opened again, and a message edited in a branch is there twice.
- **Desktop after several restarts in the same window** goes on with an answer and with a card each time. When a later restart
  lost a turn in a tool, so that nothing goes on, "Turn lost during restart" and the name of the model were missing until the
  next message: Desktop takes up a chat again by itself only once for each window.
- **A picture of another client** is a link in Desktop, because it looks for the file on its own computer when its main
  connection is not the phone. Its own pictures and those of the agent are shown.
- **A message sent while a tool runs** waits for its turn. A Hermes with the default settings gives it to the turn that runs.
- **The terminal** does not draw small pictures (`image.render` is refused, the phone does not decode pictures for others),
  and its status line has no times of the model, no tokens for each second and no count of summaries.
- **The preview of a chat** is its latest text. Hermes takes the first message. The note why a turn failed is
  no text of the chat, and a chat whose first turn ended without an answer is named after what was asked.
- **A session that a program names itself** (`POST /api/sessions` with an `id`) keeps that name as a second one: requests may
  use it, and answers and lists have the id of the phone.
- **Not on a phone**, and refused as Hermes refuses it: plugins, projects, worktrees and Git, the browser profile of a
  computer, live voice, managed apps, groups of agents, Kanban, payments. Desktop shows these pages empty or hides them. On the page
  "Voice" the choice of who writes down what you say is empty: it is made in FlutterClaw. The gauge
  of the context stays dark, because we have no breakdown.
- **The web app** is served by the Hermes of a computer and reaches the phone through it. It shares its screens with
  Desktop, so only the basics were run.

Compared with a real server in the same conversations, the methods a phone does not have answer with another code
(`unknown_method`). Older methods answer wrong parameters with 4000 and a sentence, as the published contract says, where the
server often sends 4001; when several things are wrong at once, another one may be named. The result of a tool is its text,
where Hermes sends JSON. The same was done with what a new client asks first: status, sign-in, configuration, lists, a new chat and
resuming it. There the phone has no `/api/logs`, `/api/system/stats`, `/api/webhooks`, `/api/model/auxiliary`,
`/api/sessions/stats` and `/api/dashboard`, which answer 404 as on an older Hermes. Hermes also sends `tool_availability`, `api_mode`,
`credential_hint` and an empty `pending_connection` with a session, `boundary` with an approval, and the looks of its terminal and its themes in
`gateway.ready`; the clients do without them. It announces `platforms.changed`, `projects.changed`, `groups.changed`,
`agent.print` and `notification.show`, for things a phone does not have. We send `agent.terminal.output` while a command runs, and
`status.update` more often.

Not tried: real phones with the app in the background or a locked screen, mobile networks, the official mobile app, models that
see pictures, and messengers as the target of a routine that a client made.
<!-- conformance:end -->
