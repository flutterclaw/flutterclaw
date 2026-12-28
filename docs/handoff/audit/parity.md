# Parity: version 1 (origin/master, 1.0.19) against version 2 (working tree)

Method: reading and searching only. No test, build or device was used; "same" and "more" mean that the code is wired from the page or the agent to the thing, not that it was seen working. The tree was still being changed.
Verdicts: **more**, **same**, **less**, **gone**, **was broken** (version 1 had it, it could not work or nobody could reach it).
Paths: `rt/` = packages/fc_runtime/lib/src, `ph/` = packages/fc_phone/lib/src/tools, `gw/` = packages/fc_gateway/lib/src, `llm/` = packages/fc_llm/lib/src, `v1:` = `git show origin/master:<path>`.

## 1. Chat

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| Streaming answers, thinking level, model per chat | chat screen | lib/features/chat; commands /model, /reasoning | more |
| Photo from camera or gallery | sent at once | plus menu of the composer, waits as a draft; rt/engine/history.dart | more |
| PDF attached | native on Anthropic and OpenRouter, text extracted elsewhere (v1: lib/core/providers/openai_provider.dart:409-560) | read only when the model takes PDF (rt/engine/history.dart `_canRead`); else a note with `media:<sha>` that no tool accepts | **less** |
| TXT and MD attached | content given to every model | content never given: `kind != 'text'` in rt/engine/history.dart; only the note | **gone (defect)** |
| Dictation | microphone, sends by itself | microphone in the composer, lib/device/speech/recognizer.dart | more |
| Realtime voice call (Gemini Live) | call button when a Google model with a key is active; v1: live voice screens, `set_live_voice` | none; `realtime_voice: false` in gw capabilities. Talk (lib/features/talk) uses recognition and voices of the system | **gone**, Talk replaces part of it |
| Read aloud | speaker | menu of a message; Settings, Voice | same |
| Context bar | yes | chat details, /context | same |
| History | last 24 hours, session switcher | Chats: all, pin, archive, rename, trash 30 days | more |
| Search | none | lib/features/search | more |
| Edit, retry, undo, branch | /rewind, /fork | menu of a message; /undo, /retry, /branch | more |
| Send while busy | dropped the message | steer, queue, stop | more |
| Export | /export | chat details, Share (lib/features/chat/chat_details_page.dart:240) | same, no command |

## 2. Slash commands

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| /status /new /reset /compact /model /think /agents /context /bg /fork /help | yes | same or alias (/compress, /reasoning, /branch) | same |
| /rewind | yes | /undo and "Edit" on a message | same |
| /unsafe | yes | /yolo, /approvals | same |
| /btw | aside without keeping it | none | gone |
| /export, /sh, /doctor | yes | Share in the details; `terminal` tool; Settings, Help and Log | gone as commands |
| /verbose, /usage | no effect | /usage works; /verbose none | was broken |
| New: /retry /title /goal /loop /queue /steer /handoff /resume /memory /skills /cron | - | rt/services/commands | more |

## 3. Tools of the agent

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| Files: read, write, edit, append, list | 5 tools | read_file, write_file, patch, search_files | more |
| Memory: search, get, write | 3 | memory, session_search; Memory page | more |
| web_search | DuckDuckGo, Brave, Tavily | rt/tools/web/search_backends.dart, plus SearXNG; lib/local/api/web_search.dart exists, its page is in work | same once the page is there |
| Perplexity | stub | none | was broken |
| web_fetch, http_request | 2 | web_extract, http_request | same |
| web_image_search | yes | none | gone |
| Browser | web_browse, about 38 actions | 8 browser_* tools, asks before it sends anything | less: no tabs, scripts, cookies, profiles, user agent, request blocking |
| User takes over the browser | request_user_action | browser_ask_user | same |
| Shell | Android and iOS | terminal, process: Android `full` only | **less** |
| Spreadsheets | spreadsheet_read, spreadsheet_write | none; Python in `full` | **gone** on iOS and `play` |
| PDF of the workspace | pdf | ph/paper/pdf_tool.dart, with pictures of pages | more |
| Image generation | image_generate (OpenAI compatible) | none, although rt/engine/tool_round.dart:23, lib/app/look/deeds.dart:198, rt/migration/legacy_tools.dart:20 and docs/architecture/runtime.md:218 name it | **gone, not told** |
| Speech as a tool | tts | media, action speak | same |
| Music | media_play, media_control | media | same |
| Camera, video, QR | yes | camera | same |
| Pick files and photos | yes | files_from_user, camera | same |
| Device status | invented data | phone_status, real | was broken |
| Notification by the agent | send_notification | result of a chat or routine becomes a notice; no tool for a free notice | less, small |
| Reminders on Android | broken | routine or alarm | was broken |
| Clipboard, share, location | yes | clipboard, share, location | same |
| Health on Android | broken | health summary | was broken, works |
| Health on iOS | read | summary and log | more |
| Calendar | list, create | also change, delete | more |
| Contacts | search, create, update | contacts | same |
| E-mail and OAuth tools | dead | compose prepares a mail | was broken |
| Shortcuts (iOS) | run_shortcut with `runId`, `callbackUrl` in its input | x-callback-url, result comes back by itself | more, but old shortcuts that open `callbackUrl` must lose that step |
| Screen control | 16 ui_* tools | screen: open_app, look, tap, long_press, type, swipe, scroll, press, apps; `full` only | less for `play`; else same with consent per app |
| Android intents with extras | yes | open (url, app, settings, map) | less, few |
| Overlay question, status chip | yes | notices, Live Activity | same purpose |
| Send to messengers | message | send_message, also files | same |
| Reactions, editing of sent messages | yes | none as a tool | gone, few |
| Agents made and switched by talking | agent_create, update, delete, switch | none; Agents page, /agents, /profile | **gone** |
| Subagents | broken | delegate_task | was broken, works |
| Schedules | cron_* | cronjob_manage | more |
| Automation rules, routes, geofences, watchers, action center | no page, partly dead | none | gone, told |
| Skills by talking | skill_* | skill_manage, skill_view, skills_list | same |
| MCP servers by talking | mcp_server_* | Settings, Services only | gone, few |
| New: alarms, torch, vibration, activity, reminders (iOS), notifications (full), questions, tasks, other devices | - | ph/ | more |

## 4. Models and accounts

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| OpenRouter, OpenAI, Anthropic, xAI, Google, DeepSeek, Groq, Ollama, Bedrock | yes | llm/provider/known_providers.dart | same |
| Own server | custom | Accounts, your own server, finds its models | more |
| Zhipu, Qwen, Volcengine | README only, by custom address | by "your own server" | same |
| Sign-in | none | OpenRouter, ChatGPT | more |
| Mistral, Nous, Ollama Cloud | none | yes | more |
| Several keys per provider | page with rotation (v1: ui/widgets/key_rotation_section.dart) | stored and tried in order (rt/services/models/credential_vault.dart), kept by the migration; the pages show one key and "Replace key" | **less**: cannot be seen, added knowingly or removed one by one |
| Fallback models | by provider router | per agent and phone | more |
| Temperature, longest answer | per agent | none | gone, in migration.md only |
| Usage and cost | none | Settings, Usage | more |

## 5. Messengers

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| Telegram, Discord, Slack | yes | packages/fc_channels; Settings, This phone, Messengers | more |
| Signal | yes | yes, through signal-cli-rest-api | same |
| WhatsApp | unofficial, refused by the service | through a Hermes or OpenClaw server | gone, told |
| Voice notes understood | Whisper endpoint of the active provider (v1: lib/channels/router.dart, lib/core/app_providers.dart:943) | the file arrives (packages/fc_channels/lib/src/core/file_intake.dart); heard only by models with audio input (17 of 19 Gemini, 2 of 26 OpenAI, none of Anthropic, xAI, DeepSeek, Groq) | **gone for most, not told** |
| Voice note as the answer | synthesized | none | **gone, not told** |
| Photos | yes | yes | same |
| Text files and PDF | Telegram kept a reference to the file, the others took only pictures and sound; whether an agent could read a document was not traced | accepted, then the same defect as in the chat | **defect** (not a loss) |
| Who may write | pairing, list, open, off | let in by the owner; open is no more | same, safer |
| Approvals in the messenger | none | yes | more |

## 6. Agents, memory, skills, services

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| Several agents, emoji, character | yes | Agents, 6 types and 3 characters | same |
| First conversation in which the agent finds its name (BOOTSTRAP.md) | yes | Welcome and New agent ask instead | gone, few |
| Workspace files | yes | Agents, Files | same |
| Memory as a page | none | Agents, Memory | more |
| Bundled skills | 5 | 10; headless-browser is gone because the browser needs none | more |
| ClawHub browse, install | yes | Skills, Find skills; also GitHub, with a check | more |
| ClawHub sign-in | yes | none | gone, in migration.md only |
| MCP over HTTP | yes | Settings, Services; rt/mcp | same |
| MCP by command (stdio) | Android | none; the migration names each one | **gone**, in migration.md only |
| MCP over the old SSE transport | yes | none (rt/mcp/mcp_connection.dart sends POST first, no `endpoint` event) | gone, not told |
| Tool switches | 13 | per agent and tool: on, ask, off | more |
| Heartbeat | yes | paused routine | same purpose |

## 7. Gateway and automation

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| OpenClaw clients | own dialect, no real client could connect | version 4 | more |
| Hermes clients | none | hermes-gateway-v1 | more |
| Webhook POST /v1/tasks | yes | /v1/runs, /v1/chat/completions, /v1/responses (docs/automation.md) | same, told |
| Start with the phone | Android | Android | same |
| Access | one token | sign-in per connection, ended one by one | more |

## 8. System

| Feature | Version 1 | Version 2: where | Verdict |
|---|---|---|---|
| Linux, Android | Alpine 3.21, tools by apk | `full` only; bash, git, python3, ripgrep, jq, curl included (SystemImage.kt) | **gone in `play`**, more in `full` |
| Linux, iOS | virtual machine | none | gone, told |
| Background, iOS | silent sound kept the app alive | none; the work stops soon after the app leaves the screen | **less**, on purpose |
| Background, Android | service, 5 second timer | service when wanted, alarms; uses less energy | same |
| Live Activity | technical | run and clock | more |
| Share into the app | none | both | more |
| Siri, Shortcuts, widgets, Control Center, quick settings tile, launcher shortcuts | none | ios/Runner/Intents, ios/FlutterClawWidgets, fc_native surfaces | more |
| Notifications with reply and approve | none | both | more |
| Languages | 20 | only English in lib/words/arb today; translations are planned | **less until they are done** |
| Theme, haptics, wallpaper colors | none | Settings, Appearance | more |
| Backup, restore, delete everything | none | Settings, Storage and Privacy | more |
| Log, report | none | Settings, Help | more |
| Bundled .shortcut files, "Explore integrations" | files nobody could reach | none | was broken |
| Firebase analytics | yes | none | gone, told |

## 9. Against the official phone apps (their documentation of December 2026; not run)

| What a user notices | OpenClaw iOS / Android | Hermes Mobile | Version 2 | Verdict |
|---|---|---|---|---|
| Agent runs on the phone | no | no | yes | ahead |
| Hermes and OpenClaw in one app | no | no | yes | ahead |
| Push while the app is closed (iOS) | yes, own relay | yes, encrypted | no | **behind**, on the roadmap |
| Live voice through a realtime model | yes | yes | no | **behind** |
| Voice note as a file from the composer | yes | yes | no recording in the composer | **behind** |
| Wake word | yes | not documented | no | behind, costs battery |
| Watch | Apple Watch and Wear OS apps | no | notices only | behind |
| Side chat | yes | not documented | no | behind, small |
| Snooze a chat | yes | no | no | behind, small |
| Reactions, reply to a quote | yes | not documented | no | behind, small |
| Mermaid diagrams | yes | not documented | shown as code | behind, small |
| App lock with face or finger | not documented | yes, by its listing | no; `authenticate` in fc_native has no caller | behind |
| Assistant button of Android | yes | not documented | no | behind, small |
| Files of any kind in a message | yes | yes | sent, often not readable | **behind** (section 1) |
| Screen control, Linux, messengers hosted by the phone | no | no | yes (`full`; messengers in both) | ahead |
| Subscription or account needed | no | Nous account | no | ahead |
