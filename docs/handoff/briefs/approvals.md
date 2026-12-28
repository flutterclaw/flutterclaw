# Task: what a card says ("host tools v2 and richer approvals")

Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first, then docs/architecture/{runtime,security,design}.md (approvals), and these sources completely:
fc_runtime `api/{tool,host,interaction}.dart`, `tools/{host_tool,tool_traits}.dart`, `tools/pipeline/{approver,tool_executor}.dart`, `tools/policy/tool_policy.dart`, `engine/local_interactions.dart`;
fc_phone `lib/src/tools/**`; fc_daemon `lib/src/host/host_proxy.dart`; fc_gateway `hermes/encode/open_prompt_rows.dart` and how OpenClaw requests are encoded; fc_hermes `ApprovalPrompt`;
fc_client `hermes/asks/ask_values.dart` and `api/asks.dart`; lib/app/parts/ask_card.dart and lib/app/look/deeds.dart (what the card can show).

You own for this task: those files in all packages and their tests. Everything else stays as it is; keep every public name that is not mentioned here. Nobody else edits these packages meanwhile.

Today the card of a tool of the phone shows its raw arguments ("calendar: delete / id: 4711"), "always" covers a tool and its action whoever the recipient is, and most of what our own app and the clients of Hermes can show
(recipient, file, change, place, whether it can be undone) never leaves the runtime. The user decides about calendars, messages, money and files on this card: it has to be right, specific and impossible to fake.

## 1. Facts of an action
`ToolActionSummary` gets `facts` (`ActionFacts`, immutable, all optional): `operation` (the value of the argument `action`, such as `delete`), `recipients` (as the user knows them: names and numbers), `path` (in the workspace), `diff`
(unified, cut honestly with a line that says how much is missing), `site` (host of a request), `runsOn` (the sandbox, an MCP server), `canBeUndone` (null when unknown). `ApprovalPrompt` carries the summary's facts.
Fill them in every built-in tool where they are known (files: path and diff of `patch` and of `write_file` over an existing file; terminal: runsOn; http_request: site, method; send_message: recipients; MCP: runsOn; cronjob, memory, skills).

## 2. Tools of the phone
- `HostToolProvider.describe(HostToolCall call)` → `Future<ToolActionSummary>`: asked only when a card is about to be shown. May look things up (the title and time of the event that is going to be deleted, the name behind a number, the app, the page), never changes anything,
  has a time limit in the runtime (3 s; afterwards the present raw text) and never fails the call. A text it looked up is data of the phone or of strangers: it must not be able to look like a line of our own (see how `_indented` does it now).
- Scope of "always" per call: this recipient, this app, this site, this shortcut, this calendar action; null where "always" would be careless. The label says it in words.
- `HostTool.isOwnerOnly` (people the owner lets write to the agent do not get it: calendars, contacts, alarms, clipboard, notifications, health, photos …; decide with docs/architecture/security.md), and per value of `action`: risk (exists), `needsScreen`, `hasUntrustedOutput`, `isParallelSafe`. Path arguments.
- `HostToolProvider.turnEnded(String turnId)`, called once for every turn that used a tool of the phone, however it ended (also stopped, failed, deleted chat): the control of the screen ends there (`ScreenTool.endTurn`).
- Across the isolates (fc_daemon): the same, copied values, cancellation, tests in both directions.
- fc_phone implements `describe`, scopes and `isOwnerOnly` for every tool, in the words of the app: read lib/words/parts for the sentences that exist. The runtime speaks English to models; the card's own words come from the app where it knows the operation (`lib/app/look/deeds.dart`), so `action` is the content (what is sent, which event), not a sentence with "wants to".

## 3. On the wire and in the client
- Hermes: fill the optional fields its clients know (read apps/shared/src/gateway-contract.openrpc.json and how the TUI, Desktop and web app of /home/user/nousresearch/hermes-agent show them): `tool_name, why, risk, path, host, label, runs_on, effect{action,recipients}, file_diff{path,diff}, pattern/covers`, plus our own `tool_action`.
  The text a client shows that knows none of them must still say everything.
- OpenClaw: the fields its approval requests have.
- fc_client maps all of it into `ApprovalAsk`, also for remote machines; the diff and long texts are bounded in memory and on the wire.

## 4. Small things in the same places
- `user_message.dart`: quoted messages, link previews and the text of other members of a group enter a turn without marking it as untrusted. Mark them. Export the function that wraps untrusted text and use it in fc_channels instead of its copy (that one file in fc_channels is yours too).
- Memory, skills and AGENTS.md written in a turn that contains untrusted text: an injection would live on. Ask in that case even where writing is allowed, with a card that says why; same rule for routines.
- Export from fc_runtime what fc_phone had to copy: the guard for addresses of the internet and the local network, `WorkspacePaths`.
- `NoticeKind.sender`: somebody new wants to write to an agent; the channels tell the owner with it (docs in api/host.dart, fc_channels `strangers`).

Tests: unit tests per tool for text, facts and scope; "always" for one recipient does not cover another; hostile titles; the time limit; a card through runtime → gateway → fc_client with a real socket for calendar, message, file change and command. Update docs/architecture/{runtime,security}.md.
Report as the brief says, plus: the final signatures, and for each tool one example of a card (operation, action, recipients, scope label).
