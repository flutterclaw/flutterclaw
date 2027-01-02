# Since version 1

Version 1 was a port of OpenClaw 2026.3 to the phone: its agent, its files, its commands and a gateway of its own.
Its last commit is `57fd65b` of 13 June 2026, and it did not follow what OpenClaw changed after March.
A current OpenClaw could not connect to it: it wants protocol 4 (since 2026.5.12), while version 1 answered with 3,
looked for the token in the wrong place, sent no `chat` and `tick` events and dropped the binary frames of the Apple apps.
Version 2 is a new program built on the ideas and the protocol of Hermes Agent, because stability was what the owner asked for.
OpenClaw is now a second protocol in front of the same agent, in both directions, as of 2026.12.22.

This page says what became of each part. How things work is in the other documents, and how to follow the two projects
from now on is in [upstream.md](upstream.md). Versions are those of the release notes in which we found a change; it can be older.
Paths without a beginning are below `packages/`.

## What changed in OpenClaw, and what we did with it

*Taken* means the same behavior, *own way* the same purpose with another solution, *left out* that version 2 has nothing like it.

| Area | Changed upstream since 2026.3 | Version 2 | Where |
|---|---|---|---|
| **Protocol, sign-in** | Protocol 4 with `deltaText` and `replace` (5.12), live text in pieces (9.7) | Taken, as a server and as a client. Protocol 3 is refused for operators | `fc_gateway/lib/src/openclaw`, `fc_openclaw`, [openclaw.md](openclaw.md) |
| | Signed device identity, scopes for each method, setup codes for one use (3.12) | Taken. Only the owner of the phone lets a device in | `fc_gateway/lib/src/openclaw/auth` |
| | Fingerprint of the certificate in the setup code (12.13) | Taken as a client. The phone serves no TLS; the way from outside is a VPN | `fc_openclaw/lib/src/connection/connector.dart` |
| | OpenAI-compatible HTTP | Own way: the API server of Hermes. `POST /v1/tasks` works as it did, and so do `connect` and `chat.send` of the old WebSocket | [automation.md](../automation.md) |
| **Nodes** | Commands of a phone, approved in a second step (3.31), dangerous ones off | Taken, in both roles | `fc_openclaw/lib/src/node`, `fc_gateway/lib/src/openclaw/node` |
| | `system.run` on a node | Taken where the phone has Linux. It asks for each command by itself | `fc_phone/lib/src/lending/openclaw` |
| | Work that waits for a sleeping phone (3.11) | Taken for commands that need the screen of an iPhone | `openclaw_node.dart` |
| | Signs of life from the background (4.27) | Taken: the phone says when it goes to sleep. It does not wake up to say more | `openclaw_node.dart` |
| | Forwarded notices | Left out: an agent reads them when it needs them | [openclaw.md](openclaw.md#nodes) |
| | Push through the relay of OpenClaw (3.11) | Left out: it accepts only the apps of OpenClaw | |
| | `screen.record`, SMS, call log, `health.summary`, `mobile.ui.*`, push-to-talk | Left out of what the phone lends. Its own agents have health data and, on Android, the screen | `fc_phone/lib/src/tools` |
| **Sessions, storage** | Sessions in SQLite (8.1) | Taken as an idea, with the design of Hermes | `fc_runtime/lib/src/store` |
| | Pin, rename, archive, branch, unread (7.1, 8.1), messages that wait without a network (7.1) | Taken | `session_change.dart`, `fc_client/lib/src/outbox` |
| | Interrupted work goes on after a restart (9.2) | Own way: only if nothing with an effect was running, at most twice | [runtime.md](runtime.md#after-a-crash) |
| **Agent loop, compaction** | A call stays with its result (4.5), the new summary replaces the old one (4.24), the last messages stay as they are (3.1) | Taken, with the thresholds of Hermes | `engine/compaction_plan.dart`, `engine/compactor.dart` |
| | A stable prompt for caches (4.5) | Own way: frozen for each session, the time goes into the message | `engine/system_prompt.dart` |
| | An end for loops without progress (4.11), steering (5.3) | Taken, in the form of Hermes | `tools/pipeline/loop_guard.dart` |
| | Saving memory before a summary | Taken, beside the summary, which never waits for it | `engine/memory_keeper.dart` |
| | Compacting while idle (11.5) | Left out: costs money and battery | |
| **Memory** | Search with embeddings, a wiki, *Knowledge* (11.10) | Left out: two small files and a search by words | [runtime.md](runtime.md#memory-and-skills) |
| | *Dreaming* came and went (retired in 12.21) | Left out | |
| | What an agent remembers can be seen and changed | Taken | `services/memory`, `lib/features/agents` |
| **Models, providers** | New rules of the providers for thinking and sampling, thinking replayed with its signature | Taken, read from the name of the model | `fc_llm/lib/src/transport` |
| | OpenAI Responses, lists of models fetched at run time, sign-in with an account of OpenAI or OpenRouter (4.22) | Taken. The WebSocket transport is left out | `fc_llm/lib/src/transport`, `catalog`, `auth` |
| | *Overloaded* is not a rate limit (3.7), an end for silent answers (4.10) | Taken | `fc_llm/lib/src/error`, `router` |
| **Tools** | *Tool Search* (12.1) | Taken with the names of Hermes. Twelve tools are there from the start | `tools/discovery` |
| | Permission modes for a session (8.1), `ask_user` (11.5) | Own way: `manual`, `smart` or `off` for an agent, answers for once, a chat or always, and `clarify` | `tools/policy`, `clarify_tool.dart` |
| | MCP over streamable HTTP (3.31), sign-in to MCP servers (4.25) | Taken: a key, or OAuth in the browser with the connectors of the app and any other server that offers it | `fc_runtime/lib/src/mcp` |
| | Code Mode, Deep Research (11.10), MCP Apps, video and music | Left out: no JavaScript runtime, long runs, no need yet | |
| | Taking over the browser of the agent | Own way: `browser_ask_user` shows the page to the user. Tabs, scripts, cookies, storage and sign-ins saved under a name are there as well | `fc_phone/lib/src/tools/web` |
| **Skills, plugins** | Agents find skills without having read them all (10.1), checks before installing (3.31), verdict of ClawHub | Taken | `services/skills` |
| | *Skill Workshop* with proposals and versions (9.3) | Own way: the agent writes, the user can read, pin and turn off, and old text goes to the trash | `services/skills/local_skills.dart` |
| | Skills made for a computer | Own way: the model of the agent proposes a new text, the user sees the changes and decides | `services/skills/skill_adapter.dart` |
| | Plugins and their market | Left out: they need Node | |
| **Messengers** | Mention needed in groups (3.22), an empty list means nobody | Taken, in one place for all of them | `fc_channels/lib/src/core/access_policy.dart` |
| | Messages survive a restart, unclear sends are not repeated (7.1, 8.1), Telegram counts anew after a pause (11.7) | Taken | `core/inbox.dart`, `telegram/telegram_receiver.dart` |
| | Drafts and topics of Telegram (3.2) | Taken | `telegram/telegram_live.dart` |
| | WhatsApp | Own way: a linked device, by a code or a QR code. With the number of the user the agent hears the chat with oneself, and the people and groups the user adds | `fc_channels/lib/src/whatsapp`, `fc_whatsapp` |
| | Voice channels of Discord | Left out: no need yet | |
| | Mail through plugins and Gmail hooks | Own way: IMAP and SMTP on the phone, with a tool and a trigger | [mail.md](mail.md) |
| **Automations** | The heartbeat became an ordinary automation (8.1, 11.5) | Taken: a routine that reads `HEARTBEAT.md`. One that was on goes on. New ones are not offered as an example: they need a file that the user would have to write | `migration/routine_import.dart` |
| | Missed runs, waiting after failures, pause after many of them (3.8, 4.x) | Taken in the form of Hermes: one run for all missed ones, pause after five regular runs that failed | `services/cron` |
| | Watchers and events as triggers (7.1, 10.10) | Own way: a routine can wait for a page, a file, an email, a message, a webhook, a place, the charger or another routine. Our code looks, at most every 5 minutes, and a model is asked only when something changed | `services/cron/local_cron_triggers.dart` |
| **First start** | *Bootstrap*: a new agent asks who it is and who the user is, guided by `BOOTSTRAP.md` | Own way: the same conversation, which the agent begins after the setup, without a file. The app keeps in `agent.json` whether it is still to come | [runtime.md](runtime.md#the-first-conversation) |
| **Voice** | Realtime *Talk* over the gateway (5.12) | Own way: *Talk* with an agent of the phone is a live call when its account can hold one (Gemini), with the session, tools and cards of every turn. Otherwise it uses the speech recognition and voices of the phone, with every model. It goes on in a strip above all pages, as the bar of version 1 did above the chat. Gateway clients are refused | [runtime.md](runtime.md#voice-calls), `lib/features/talk` of the app |
| **Security** | Fences around text from outside, checked addresses, redaction (3.2 to 11.12) | Own way, see [below](#security-defects-of-version-1) | [security.md](security.md) |
| **Performance, energy** | Fewer events (11.5), slow clients dropped, no wake-up for nothing (5.3) | Taken, and stricter: no timer while idle but the pulse of the server | [energy.md](energy.md), [performance.md](performance.md) |

Writing in the chat of a messenger from the app sent the answer there every time. Now it stays in the app until
the owner chooses otherwise, see [design.md](design.md).

## What comes from Hermes

Version 1 lost work in ways that no repair of one function could end: two isolates wrote the same files, a routine that was
interrupted never ran again, and a message could be answered twice. Hermes has rules against this, so we took the rules
and wrote them in Dart. Of its code only the search for harmful skills is
in the app ([upstream.md](upstream.md#the-list-of-harmful-skills)).

| What | Why |
|---|---|
| **One gateway protocol**, `hermes-gateway-v1`, also between the app and its own agent | Every conversation goes one way into the agent, and real clients test it for us. A client that was away asks for what it missed, by number |
| **Admission before work**: a prompt has an id of the sender and is on disk before anybody hears of it | A phone loses its connection all the time. Sending again is safe |
| **Epoch, revision and generation** | An old tap on *Stop* or an old edit cannot hit newer work |
| **One loop** for chats, messengers and routines, and calls stored before they run | After a crash it is known what ran. What may have had an effect is not repeated |
| **One database** with full-text search; a summary hides rows and deletes none | One writer, and nothing is lost by compaction |
| **Bounded memory**: `MEMORY.md` with 2,200 characters and `USER.md` with 1,375, or [as much as came from version 1](migration.md#what-becomes-what) | The prompt stays small and equal, so caches work |
| **Skills** as folders with one line in the prompt, and the first twelve tools with their schemas | What is written for Hermes works here |
| **Approvals**: once, this chat, always, no; no answer is a no; some commands never run | The same question can be answered on any connected client |
| **Profiles** as the shape of an agent and its folder | An agent of the phone is a profile for a Hermes client, and one of a server is an agent in the app |
| **Routines** with a new session for each run, `[SILENT]`, and the next time stored before the start | A crash can lose a run and never repeats one |
| **Device access and device bridge** | The phone lends its data and its Linux to a Hermes server. See [hermes.md](hermes.md#hermes-has-no-nodes) |

Where Hermes is made for a computer we differ: 120 model calls for a turn instead of no limit, three tools at a time, two
helpers at work, no background reviews, and no clock that looks every minute.

## Security defects of version 1

The numbers are those of the audit of December 2026. The tests are below `packages/`, named by file and test.

| Defect of version 1 | What prevents it now | Test |
|---|---|---|
| **S-01** Tools could be sent to the phone itself and the home network, by a name, a redirect or an odd spelling | `SafeHttp` resolves the name, checks all addresses, connects to the checked one and looks at each redirect again. The browser goes through `WebGate`. Commands of the Linux sandbox go through neither: one that names a device in the home network or a VPN is asked about, and refused where nobody can answer. What a command only learns while it runs is not seen, and the phone itself is not asked about ([The sandbox](security.md#the-sandbox)) | `safe_http_test`: *refuses*; `address_guard_test`: *refused spellings*; `web_gate_test`, `browser_safety_test`; `home_network_test`, `host_kind_test` |
| **S-02** Everybody in a Telegram group could use the agent | `decideAccess` asks the owner about an unknown group. Others than the owner get three tools in a group | `access_policy_test`: *groups*; `tool_policy_test`: *a group gets a few tools by name* |
| **S-03** `/sh`, `/unsafe` and `/model` worked for everybody who got through | `/sh` is for the owner only, keeps to the commands that never run, to `approvals.deny` and to tools that are turned off. `/unsafe on` turns off the questions of one agent, not the rules, and `/unsafe` alone only says how far that reaches. Commands carry who sent them: approvals, routines, memory and the default model need the owner. In a group everybody has `/stop`, and the owner a few that show nothing private. Whoever may write can choose the model of their own chat, and can ask the agent to use the sandbox | `local_commands_test`: *a contact sees and runs only what is harmless*, *nothing works in a group*; `device_commands_test` |
| **S-04** An empty list, or no pairing service, let everybody in | A missing, empty or broken value gives the least access. `*` means nobody. Everybody gets an answer only where the owner chose `open`, with the tools of a group | `access_policy_test`: *an empty allowlist lets nobody in*, *a wildcard means nothing* |
| **S-05** Slack and Signal had no rule for direct messages | The same `decideAccess` for all messengers | `access_policy_test`: *direct messages*; `inbox_test`: *from a stranger never reaches the model* |
| **S-06** Text of web pages came in unmarked, and link previews as a message of the system | Text of others is wrapped, and imitated marks are taken apart. No links are loaded unasked. After such text the user is asked again | `executor_test`: *from strangers cannot leave their wrapper*; `tool_policy_test`: *text of strangers*; `standing_text_test` |
| **S-07** The gateway took any page, any size and any number of guesses, one token could do everything, and errors told internals | Rules for `Host` and `Origin`, 64 KB before the sign-in for OpenClaw, limits for connections, delays, tokens stored as hashes, scopes for each method | `guards_test`, `crowd_test`; `http_listener_test`: *a failure of a module says nothing about it*, *nobody sends much before signing in*; `openclaw/catalog/decisions_test`: *a reader can change nothing* |
| **S-08** The agent could add MCP servers and start programs with them | A server with an address is added from a chat only after the owner has agreed to this one address, in every mode, and no tool changes the settings of the gateway. Clients need the right to administer. Only the page in the app adds a program, which runs in the sandbox after the owner has seen what it is | `mcp_manage_tool_test`: *asks also in the mode that never asks*; `own_settings_test`; `rest/lists_test`: *are added over HTTP only*, *changes need an administrator* |
| **S-09** A new file below a linked folder could lie outside the workspace | `WorkspacePaths` resolves the nearest folder that exists | `workspace_path_test`: *may not lead outside, also not for a file that is new* |
| **S-10** The name of a skill was used as a path, for writing and deleting, and a skill from the net was installed without a question | Names have a fixed form, archives are checked, and a tool of the agent installs from the net only after the user has agreed to this one skill | `local_skills_test`: *names and files cannot leave the directory*; `skill_package_test`: *refuses*; `skill_hub_tool_test`: *asks also with the mode that never asks* |
| **S-11** The agent could read the cookies of any site | Each site is asked about: the card says whose cookies or which script, and an answer holds for this site only. Only the cookies of the open page can be read | `browser_script_test`, `browser_limits_test` |
| **S-12** The token of the Telegram bot could reach the log | Errors never name the address, and what looks like a token is removed | `telegram_send_test`: *the token is in no log, problem or outcome*; `service_client_test`: *and never names the address* |
| **S-13** `/unsafe` switched the checks off for all, and the refusal told the model about it | Answers hold for a call, a chat or one kind of action. Some commands never run. A refusal tells the model not to try again | `tool_policy_test`: *answers*; `command_guard_test`: *never runs* |
| **S-14** The model could turn off the check of certificates | There is no such argument | `web_tools_test`: *cannot turn certificate checks off*; `safe_http_test`: *refuses a certificate it cannot check* |
| **S-15** Pairing codes were in the log | `SenderDesk` logs nothing, and no failure of an answer to a stranger quotes it | `pairing_code_test` |
| **S-16** Sign-in with a browser: was in order | Still checks `state` and uses PKCE | `fc_llm/test/auth/sign_in_test` |
| **S-17** Answers of the Shortcuts app: was in order | Still found by an id that nobody can guess | `test/device/everyday/shortcuts_test` of the app |

The audit named these as well, as reasons not to ship:

| Defect of version 1 | What prevents it now | Test |
|---|---|---|
| Telegram delivered the same message again and again, and commands ran each time | An update is on disk before the offset moves, and runs once | `telegram_receive_test`: *offset*; `telegram_hub_test`: *a message is answered once, also across a restart* |
| Requests for current models had fields that the service refuses | What a model accepts is read from its name | `model_rules_test`, `request_goldens_test` |
| `upload_file` of the browser could send any file of the app | Only files of the workspace, and the user sees which one | `browser_tools_test`: *gives a file of the workspace, and only that* |

## What a phone does not have, on purpose

- **An agent that uses FlutterClaw itself or the lock of the phone on the screen.** It could answer its own requests.
  Version 1 kept it from no app; the user now decides about every other one.
- **Plugins and Code Mode.** Both need a JavaScript runtime. Tools of others come as MCP servers.
- **Coding agents as a backend.**
- **The files of OpenClaw.** We speak its protocol. `openclaw.json` and its workspace are neither read nor written.
- **The Control UI.** It comes from a gateway on a computer and can be pointed at the phone.
- **Worktrees, cloud workers, a terminal for clients, dashboards and canvas.** They belong to a computer.
- **Asking a model for nothing.** What a routine waits for is noticed without one. Only a routine at set times, such as
  the one that replaces the heartbeat, asks each time.
- **Access without a sign-in**, by a setting or through a proxy.

For these, connect a machine that runs OpenClaw or Hermes. Its chats are in the same app, and it can use the phone.
