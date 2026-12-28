# Client UX references: Hermes Desktop, Hermes Mobile, OpenClaw iOS/Android, and what FlutterClaw should take

Date 2026-12-26. This feeds the FlutterClaw redesign. It extends `fc-ui.md` (same folder), which owns the audit of today's app and the proposed information architecture. Nothing there is repeated here except where this report **corrects** it (section 0).

**Path prefixes.** `hermes:` = `/home/user/nousresearch/hermes-agent` (03c5a0cd). `openclaw:` = `/home/user/openclaw/openclaw` (3932cdab2). `hd:` = `hermes:apps/desktop/src`. `docs:` = `hermes:apps/docs/content/en/user-guide`. `ock:` = `openclaw:apps/shared/OpenClawKit/Sources/OpenClawChatUI`. No prefix = `/home/user/flutterclaw`.

**How it was done, and limits.** Read source, docs and copy files; fetched the public pages, both store listings and their iPhone/iPad screenshots with curl on 2026-12-26; read the Hermes Mobile connector plugin (README, OpenAPI, `device/bridge.py`, `device/__init__.py`, `push/pairing.py`) at the commit pinned in the Hermes catalog; `plugin:` below is that directory. **No app was run.** Hermes Mobile is closed source, so its behaviour comes from docs, listings, screenshots and the plugin. I saw no Hermes Mobile screenshots on Android. "Inferred" marks a deduction.

---

## 0. Read this first

1. **Phone data access is not a FlutterClaw exclusive.** `fc-ui.md` §11.1 calls it "FlutterClaw's opening" because `docs:mobile.md:190-192` says Device Access is "not currently enabled". The rest of the evidence says it is shipping: Hermes >= 0.23.6 installs `hermes-mobile-app-connector` 2.0.4 by default with 16 `mobile_*` tools for calendar, reminders, Health, contacts, location, alarms and timers (`hermes:plugin-catalog/hermes-mobile-app-connector.yaml`; `docs:features/tools.md` "Phone access through Hermes Mobile"; `hermes:apps/docs/content/en/reference/tools-reference.md:142-170`); the store listings advertise it. Treat the mobile.md FAQ as stale or gated.
2. **The same plugin is an open door.** Its HTTP contract is public and I found no app-identity check in the contract or the bridge code: a signed-in client registers a device and grants, claims requests, posts results ([openapi.yaml at the pinned commit](https://github.com/NousResearch/hermes-official-plugins/blob/104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060/hermes-mobile-app-connector/openapi.yaml)). FlutterClaw can serve all 16 tools to an **unmodified** Hermes. Together with the core "user device" bridge (`terminal`, files), that is the full "phone as Hermes device" story. Shape in §3.12.
3. **Hazard: one push relay per Hermes agent, and a second POST overwrites it silently.** `POST …/pair` without an `install_key` keeps the existing key, answers 200 and **writes our `relay_url` over the stored one** (`plugin:push/pairing.py:505-540`; read, not run). If FlutterClaw does that to an agent already used by Hermes Mobile, the agent's pushes and device wakes go to our relay and the official app goes quiet. Rule: always `GET …/pair` first; if `paired` and the relay is not ours, never POST silently. Offer in-app and background-fetch alerts, or an explicit "Move notifications to FlutterClaw?" that states the consequence. (When the relay is set by the operator in config or environment, a POST cannot change it: `:491-503`.)
   **Second hazard: two phones or two apps sharing the same data.** If more than one registered device holds the grant, a tool call without `device_id` fails with "More than one device is available. Choose a device_id from mobile_devices" (`plugin:device/bridge.py:412-422`). Before turning a grant on, warn if the agent may already have Hermes Mobile paired, and register a distinctive `name` ("Pixel 10, FlutterClaw") so the agent can choose.
4. **What really is unique to FlutterClaw:** the agent itself runs on the phone (no server, no account), with a Linux sandbox, a browser, messaging channels and local automations. Hermes: "The phone never runs the agent" (plugin README). OpenClaw onboarding: "Your agent runs on your own computer" (`openclaw:apps/ios/Sources/Onboarding/OnboardingWizardSteps.swift:265`). An App Store reviewer says "nobody running this app is running openClaw on their iPhone locally" ([listing](https://apps.apple.com/us/app/id6780396132)).
5. **OpenClaw's Live Activity already does what we planned as a differentiator:** Deny / Allow once / answer options / Review / Mute / End call / Stop from the lock screen (`openclaw:apps/ios/ActivityWidget/OpenClawLiveActivity.swift:92-141`). That is the baseline, not a bonus. Ours shows model, tokens, connections, uptime (`ios/FlutterClawWidgets/GatewayLiveActivity.swift:44,150-201,302-333`).

---

## 1. Vocabulary and mental model

### 1.1 Hermes

Structure a user sees: **Machine → Agent → Chat**. The desktop design doc has an explicit renaming table (`hermes:apps/desktop/DESIGN.md:217-250`): Sessions → **Chats**, Artifacts → **Library**, Profiles/bots → **Agents**, Cron/scheduled jobs → **Routines**, Gateways/host → **Machines**. Code, routes and wire keep the old names, so protocol code must not be "corrected".

| Term | Meaning | Source |
|---|---|---|
| Machine | A place Hermes runs. Kinds: Local, Remote machine, SSH, Hermes Cloud. Each needs a unique name. One is Primary | `docs:multi-connection-desktop.md` "The machine registry" |
| Agent (wire: profile) | Isolated memory, skills, model, keys, chats, avatar, voice | `docs:profiles.md`, `docs:bot-mode.md` |
| Agent handle | `@research`, or `@research-homelab` when the name exists on two machines | `docs:multi-connection-desktop.md` "Agents across machines" |
| Chat (session) | Owned by the gateway; can be open on several surfaces at once and all turns join one history | `docs:sessions.mdx` "One Session on Several Surfaces" |
| Bot Chat | The one canonical chat an agent keeps; tapping its name opens it. `Bot Chat` is a stored title | `DESIGN.md:140` |
| Group chat | 2-6 agents, up to 3 rounds, 10 messages a send; `@user` escalates to you | `docs:bot-mode.md` "Groups and group chats" |
| Routine (cron) | Runs outside any chat, own session per run. *Has* a schedule; is not "a schedule" | `DESIGN.md:217-250` |
| Goal | One objective pursued across turns until a judge says done | `docs:features/goals.md` |
| Loop | Prompt repeated inside the current chat. Heartbeats were folded into it | `docs:features/loops.md`, `heartbeat.md` |
| Kanban / Board | Durable multi-agent task queue | `docs:features/kanban.md` |
| Subagent | Child worker of one turn; can be steered or stopped | `docs:features/delegation.md` |
| Skill | On-demand instructions, installed from a **catalog**; agents can write their own | `docs:features/skills.md` |
| Memory | Two stores: agent notes (`MEMORY.md`), user profile (`USER.md`). Optional review before saving | `docs:features/memory.md` |
| Toolset | Named group of tools switched per platform | `docs:features/tools.md` |
| Capabilities | Umbrella for Connectors, Plugins, Skills. Splash calls it "Connections"; mobile also says "Connections" | `DESIGN.md:217-250` |
| Approval modes | Manual, **Smart (default)**, Off | `docs:security.md` |
| Inbox | Results of scheduled runs only | `hd:app/inbox/index.tsx` |
| Your computer | The device in front of the user, lent to a remote agent | `docs:features/execution-on-this-computer.md` |

**When to use loop / goal / routine** is Hermes' own table (`docs:features/loops.md`, last section): loop = poll in this chat; goal = iterate until done; routine = unattended, own chat per run.

### 1.2 OpenClaw

**Gateway → Agent → Session**, with the phone holding two identities: **operator** (chat, approve) and **node** (lend camera, location, etc.). Terms on screen:

- *Gateway*, *setup code*, *Scan QR*, *Pair* (`OnboardingWizardSteps.swift:311-352`). One **focused gateway** owns the node role; others stay connected for chat (`openclaw:docs/platforms/ios.md`, Multiple Gateways).
- *Session* on iOS, *Thread* on Android, *Home* for the main chat (`SidebarContent.kt:122-147`). Inconsistent; do not import.
- *Automations* for cron, everywhere in UI.
- *Permissions* modes: `deny`, `allowlist`, `ask`, `auto` (reviewer model decides), `full` (`openclaw:docs/tools/exec-approvals.md:134-142`).
- *Talk* (live voice), *Voice Wake*, *Side Chat*, *Workboard*, *Snooze*, *Skill Workshop*, *Activity*, *Systems*.
- Defaults differ: OpenClaw **steers** on send while busy (`openclaw:docs/concepts/queue.md:62`); Hermes **interrupts** (`hd:app/chat/composer/busy-submit-state.ts:58`).

### 1.3 What FlutterClaw should say

Adopt the Hermes nouns. They are plainer and are the destination of the project; OpenClaw users map onto them easily.

| FlutterClaw word | Replaces today | Hermes wire | OpenClaw wire | Never on screen |
|---|---|---|---|---|
| **Machine** ("This phone", "Studio Mac") | Gateway, host | connection | gateway | gateway, node, operator, ws, port (Developer only) |
| **Agent** | Agent, vibe | profile, bot | agent | profile |
| **Chat** | Session | session | session, thread | session key |
| **Group chat** | none | room | shared session | room |
| **Routine** | Cron, task, heartbeat | cron job | automation, cron | cron, heartbeat |
| **Goal** | none | goal | goal | Ralph loop |
| **Approval** / **Question** | none | approval / clarify | exec approval / question | clarify, exec |
| **Ask before acting**: *Always ask*, *Ask when it matters*, *Don't ask* | Tool policies | manual, smart, off | ask, auto, full | YOLO, unsafe |
| **Skill**, from the **Catalog** | Skills | skill | skill | hub |
| **Memory**: "About you" and "Notes" | hidden files | USER.md, MEMORY.md | USER.md, MEMORY.md | file names (show under Advanced) |
| **Abilities** (what an agent can use) | 13 switches | toolsets | tools, node caps | toolset |
| **Connections** (outside accounts, MCP) | MCP servers | connectors | MCP, plugins | MCP (Developer) |
| **Channels** (Telegram, WhatsApp...) | Channels | platforms | channels | adapter |
| **Library** | none | artifacts | artifacts, files | artifacts |
| **Helper** (row label), "3 helpers working" | subagents | subagent | subagent | delegate_task |
| **Inbox** | none | approvals + inbox | attention | n/a |
| **Agents may use this phone** | none | user device, `mobile_device` | node | node |

Three notes:

- Use a **synonym layer in search and help**, not in the UI: typing "cron", "session", "profile", "gateway", "automation" or "node" in Settings search must find the right page. That is what makes the app familiar to both communities without two vocabularies.
- When connected to OpenClaw keep the same nouns, but quote the server's term once where the user must act on the other side: "Create a code on Studio Mac: Settings > Devices > Connect a device" (`ios.md:57`).
- Two Hermes naming traps: "Connections" means *machines* in one splash and *apps* elsewhere. We reserve it for apps. "Library" is generated files only.

### 1.4 Slash commands: compatible set

Keep the Hermes names, since users type them on every surface: `/new`, `/retry`, `/undo`, `/title`, `/branch`, `/compress`, `/goal`, `/loop`, `/steer`, `/queue`, `/stop`, `/model`, `/reasoning`, `/memory`, `/skills`, `/handoff`, `/yolo`, `/help`. Accept the OpenClaw spellings as aliases on OpenClaw machines (`/compact`, `/reset`, `/reasoning on`). The menu must come from the connected machine's catalogue, and unknown commands are passed through, never swallowed. *Protocol owners: confirm the exact catalogue call per server.*

---

## 2. Feature matrix

Legend: Y yes, P partial, N no, ? not established. HD = Hermes Desktop, HM = Hermes Mobile, OI = OpenClaw iOS, OA = OpenClaw Android, FC = FlutterClaw today. Verdict: **Must** (relaunch), **Should** (next), **Later**, **No**. HM column: from store listings, screenshots, `docs:mobile.md` and the connector plugin.

### 2.1 Machines and agents
| Feature | HD | HM | OI | OA | FC | Verdict and note |
|---|---|---|---|---|---|---|
| Agent runs on the device | Y (computer) | N | N | N | **Y** | **Must** keep. Core identity |
| Connect to remote Hermes | Y | Y | N | N | N | **Must** |
| Connect to remote OpenClaw | N | N | Y | Y | N | **Must** |
| Several machines at once | Y | Y | Y | Y | N | **Must** |
| Agents from all machines in one list | Y | Y | P (focused) | P | N | **Must** |
| QR / setup code | P (Web access) | N documented | Y | Y | N (QR tool only) | **Must**; scan both kinds |
| LAN discovery | ? | ? | Y | Y | N | **Should** |
| SSH tunnel to machine | Y | Y (listing) | N | P (terminal) | N | **Later** |
| Hosted cloud account | Y | Y | N | N | N | **Later**: connect to an existing Hermes Cloud agent; **No** hosting of our own |
| Phone data as tools for remote agent | N | Y (gated?) | Y | Y | N (local only) | **Must** (goal 1) |
| Phone sandbox as remote terminal | Y (bash on computer) | N | N | N | N | **Should**; differentiator |
| Create / edit / duplicate agent | Y | P | P (dashboard) | P | Y | **Must** |
| Export / import agent | Y | ? | N | N | P | **Should** |

### 2.2 Chat
| Feature | HD | HM | OI | OA | FC | Verdict and note |
|---|---|---|---|---|---|---|
| Streaming Markdown, code, tables | Y | Y | Y | Y | Y (slow) | **Must**, with paced tail (§3.2) |
| Folded work ("Worked for 18 s") | Y | Y | Y | ? | N | **Must** |
| Thinking disclosure | Y | ? | Y (off by default) | ? | P | **Must** |
| Send while busy: steer / queue | Y | ? | Y | Y | N, drops the message (`app_providers.dart:2507`) | **Must** |
| Visible, editable queue | Y | ? | Y | Y | N | **Must** |
| Offline outbox | P (drafts held) | ? | Y | Y | N | **Must** |
| Staged attachments, any file | Y | Y | Y | Y | N (photo sends at once) | **Must** |
| Voice note (audio) | N | Y | Y | Y | P | **Should** |
| Dictation into the draft | Y | Y | Y | Y | N (auto-sends) | **Must** |
| Slash menu | Y | ? | Y | Y | Y (14) | **Must**, server-driven |
| @ files / agents | Y | ? | Y | Y | N | **Should** |
| Model + effort per chat | Y | Y | Y | Y | Y | **Must** |
| Fork / rewind / edit and resend | Y | ? | Y | Y | P | **Must** fork, edit; **Should** rewind |
| Side chat | Y (`/btw`) | ? | Y | Y | N | **Later** |
| Reply to a quote | Y | ? | Y | Y | N | **Should** |
| Reactions | ? | ? | Y | Y | N | **Later** |
| Source cards | P | ? | Y | Y | N | **Should** |
| Mermaid, zoomable | Y | ? | Y | Y | N | **Should** |
| Interactive HTML/SVG in chat | Y | N (review asks) | Y | Y | N | **Later**, sandboxed view |
| Files opened natively, not paths | Y | ? | P (reviews complain) | P | N | **Must** |
| Live browser card and takeover | Y | ? | P | Y | Y (own screen) | **Must**; port into chat |
| Read aloud | Y | Y | Y | Y | Y | **Must** |
| Context meter | Y | ? | Y | Y | Y (bar) | **Must**, quiet until 75% |
| Suggested next prompt | Y | ? | P | N | N | **Later** |
| Find in chat | Y | ? | Y | ? | N | **Should** |

### 2.3 Chat list
| Feature | HD | HM | OI | OA | FC | Verdict |
|---|---|---|---|---|---|---|
| Full history | Y | Y | Y | Y | N (24 h) | **Must** |
| Search content | Y | ? | Y | Y | N | **Must** |
| Pin, archive, rename | Y | ? | Y | Y | N | **Must** |
| Unread, running, waiting marks | Y | P (stuck, reviews) | Y | Y | N | **Must** |
| Snooze | N | N | Y | Y | N | **Should** (local if server lacks it) |
| Colour per chat | N | N | Y | ? | N | **No**; avatar is the colour |
| Projects / folders | Y | N | Y | P | N | **Later** |
| Group chats | Y | Y | P (shared) | P | N | **Should** view and post; **Later** create |
| Quick switch to recent chats | Y | N (review complaint) | Y | Y | P | **Must** (§3.8) |

### 2.4 Control and automation
| Feature | HD | HM | OI | OA | FC | Verdict |
|---|---|---|---|---|---|---|
| Approval cards, scopes | Y | Y | Y | Y | N | **Must** |
| Approve from notification | n/a | Y | Y | ? | N | **Must** |
| Question cards | Y | Y | Y | Y | N (Android UI tool only) | **Must** |
| Ask-before-acting modes | Y | ? | Y | P | N | **Must** |
| Inbox across machines | P (routine results) | ? | P (sidebar) | P | N | **Must**; better than both |
| Routines list, run now, history | Y | Y | Y | Y | P (5 min to 24 h only) | **Must** |
| Location, health, file and URL triggers | N | N | N | N | Y | **Must** keep, fold into Routines |
| Goals | Y | ? | Y | ? | N | **Should** |
| Loops | Y (by slash) | ? | P | P | N | **Later** as UI; slash works |
| Kanban | Y | N | P (dashboard) | N | N | **No**, read-only card at most |
| Live helpers: steer, stop | Y | P | Y | ? | P | **Must** view and stop; **Should** steer |
| Memory view and edit | Y | ? | P | N | N | **Must** |
| Memory save review | Y | ? | N | N | N | **Should** |
| Skills catalog | Y | Y | Y | Y | Y | **Must** |
| Usage and cost | Y | ? | Y | Y | N | **Should** |
| Remote terminal | Y | Y (reported) | P | Y | P (sandbox) | **Later** |

### 2.5 Phone surfaces
| Feature | HD | HM | OI | OA | FC | Verdict |
|---|---|---|---|---|---|---|
| Push for reply/approval/result | n/a | Y | Y | Y | N remote | **Must**; needs relay decision |
| Encrypted previews | n/a | Y | generic text | ? | N | **Must** |
| Live Activity | n/a | Y (counts only) | Y (interactive) | N | P (tokens) | **Must**, interactive |
| Android live / ongoing notification | n/a | ? | n/a | P | P (foreground) | **Must** |
| Widgets | n/a | ? | N found | ? | N | **Should** |
| Share into agent | n/a | Y | Y | Y | iOS deep link only | **Must** both |
| Siri, Shortcuts, assistant | n/a | Y | Y | Y | P | **Must** Ask/Talk intents; **Should** the rest |
| Live voice call | Y (4 engines) | Y | Y | Y | P (Gemini only) | **Must** |
| Wake word | Y | ? | Y | Y | N | **Later**; battery cost |
| Watch | n/a | N | Y | Y (Wear) | N | **Later** (watch gets notification actions free) |
| App lock (Face ID) | n/a | Y | ? | ? | N | **Must** |
| iPad / foldable layout | n/a | **N** (stretched) | Y | Y (tabletop, fold-aware) | N | **Must** |
| Android screen control | n/a | N | N | N | Y | **Must** keep, with session consent |
| Hosts messaging channels itself | Y | N | N | N | Y | **Must** keep |
| Languages | several | English only (iOS listing) | 22 | many | 20 | **Must** keep 20, fix quality |
| Tracking in privacy label | n/a | "Data Used to Track You" | ? | ? | Firebase analytics | **Must** opt-in only |
| Pets, skins | Y | N | mascot | N | N | **No** pets; accents only |

---

## 3. Interaction patterns to adopt

Each entry: reference behaviour, then **FlutterClaw rule**.

### 3.1 Composer

**Primary button: one place, one meaning at a time.** OpenClaw's `ChatComposerPrimaryRole.resolve` (`ock:ChatComposerPrimaryRole.swift:20-60`) is the cleanest version. Port it as a pure function with table tests:

```dart
enum PrimaryRole { talk, send, stop }

PrimaryRole? primaryRole({
  required bool hasDraft,        // text or staged attachment
  required bool canSendDraft,    // policy allows sending during this reply
  required bool canStop,         // a stoppable reply, or one just sent
  required bool replyElsewhere,  // running, not stoppable from here
  required bool capturingVoice,  // dictation or voice note
  required bool talkAvailable,
  bool? liveCallCanStop,         // null = no live call
}) {
  if (liveCallCanStop != null) return liveCallCanStop ? PrimaryRole.stop : null;
  if (canStop) return hasDraft && canSendDraft ? PrimaryRole.send : PrimaryRole.stop;
  if (replyElsewhere && !hasDraft && !capturingVoice) return PrimaryRole.stop; // shown, disabled
  if (talkAvailable && !hasDraft && !capturingVoice) return PrimaryRole.talk;
  return PrimaryRole.send;
}
```

This **replaces** `fc-ui.md` §12.4 "stop is a separate button". To keep Stop reachable while a draft exists, put a second Stop in the working row (§3.3) and in the Live Activity.

- **Stop guard.** Stop appears under the finger that just tapped Send. OpenClaw keeps it dimmed and inert for 700 ms (`ock:ChatComposerStopGuard.swift`); Hermes sends on pointer-up and swallows the trailing click (`hd:app/chat/composer/touch-send-tap.ts`). Use the 700 ms guard.
- **Send while busy.** Follow the *machine's* policy, because the same user meets it elsewhere: Hermes `interrupt` by default, OpenClaw `steer`. On this phone default to **steer**, falling back to queue. **Long-press Send** opens *Steer now* / *Queue next* (/ *Stop and send* on Hermes). OpenClaw already uses that gesture (`openclaw:docs/platforms/ios.md:137`). Say the consequence in the accessibility hint: "Sends without stopping the reply" or "Stops the reply and sends".
- **When steer is impossible → queue**: attachments, slash command, pending approval, quote reply (`busy-submit-state.ts:42-52`). Attachment in interrupt mode ends the turn first.
- **Queue strip** above the composer: "2 queued", expandable; each row Edit, Delete, Send now (steer). Stop **pauses** the queue and expands it with *Resume* / *Discard* (`hd:i18n/en.ts` `queueResumeTip`: "Paused by Stop, resume sending the queued turns"). On Hermes the queue lives on the server and every device sees it, so render server state, never a local copy.
- **Uncertain delivery.** Hermes has distinct copy for correction reached / unanswered / unknown / ran separately (`en.ts` `steerAnswered*`, `steerUnknown*`). Collapse to three states: *Sent*, *Not sent* (Try again, Edit, Discard), *May not have arrived* (Check chat, Send again). Never auto-resend the third.
- **Plus menu** (sheet on iOS, menu on Android): Photos strip with recent items, Camera, Files, Location, Command. Android adds "Screen" only when screen sharing is on. Everything **stages** as a chip; nothing sends itself.
- **Attachment limits** are the machine's. Check before upload and phrase as size plus remedy. For video, resend compressed 1080p then 720p (`ios.md:145-165`).
- **Mic.** Tap = dictate into the draft, final transcript only. Long-press = voice note with its own Send and ×; the draft survives (`android.md:173`). Empty composer: primary button is Talk.
- **Model and effort.** One pill, "Sonnet · High", opening one sheet: search, Favourites, Recent, all; effort as a segmented control; "This chat" / "Default for this agent". On compact Hermes folds model, effort, approvals and project into one summary pill (`hd:app/chat/composer/compact-controls-sheet.tsx`) and restores the caret on close. We do the same with **model · effort · ask mode**. A switch that loses context or a feature confirms: *Switch anyway* / *Keep current model*.
- **Slash menu.** Opens on `/` at the start of the draft; groups Commands and Skills; filtered as typed; one-line description; tap inserts, a command without arguments runs. A visible *Command* item in the plus menu makes it discoverable.
- **Drafts** keyed by (machine, agent, chat), stored on every pause of 500 ms. If the chat vanished: "Restored your unsent message" + Undo (`en.ts` `restoredDraftNotice`).
- **Placeholder** names the agent: "Ask Molty anything" (`portalPlaceholders`). Rotate only on a new chat; never animate.
- **Wrong-target protection.** While switching agent: "Will send to {agent}" chip (`hd:app/chat/composer/send-target-hint.tsx`).

### 3.2 Streaming

- First token paints at once; later text is flushed at most every **150 ms** and only when the user is not touching (`ock:ChatViewModel+StreamPacing.swift:4-35`). In Flutter: a `Ticker`-free `Timer(150 ms)` that commits to a *tail* notifier; hold commits while `ScrollPosition.activity` is a drag; parse Markdown only for the last open block, freeze closed blocks as cached widgets. That is about 6-7 rebuilds a second instead of ~30.
- Follow the tail only when within 48 dp of the bottom; otherwise show a "Jump to latest" pill with a dot. Sending always jumps.
- When a chat opens, restore reading position; if unread, land on the first unread message.
- The final message is announced once to screen readers, not per flush. Live region text: "{agent} replied".
- Stop leaves partial text labelled **Stopped**; a truncated reply gets **Cut short** + *Continue*.
- Table wider than the screen scrolls inside its own card; long code opens a reader with Copy and Share.

### 3.3 Thinking and tools

- **While working**: a single live row under the last text, "Checking your calendar… · 12 s", with a trailing Stop. The verb is present tense for the current step and past tense for finished ones (`hd:components/assistant-ui/tool/run-summary.ts`, `CATEGORY_COPY`). Hermes desktop prints a row per step; on a phone show the live row plus at most two finished rows above it.
- **After**: everything before the final message folds into **"Worked for 18 s · 3 steps"**. Port the Hermes rules (`hd:components/assistant-ui/thread/turn-work-fold.tsx`, header comment; `docs:desktop.md:301`):
  1. The last text never folds. If stopped, whatever was said last stays.
  2. A long answer (over ~600 characters) followed by a short closing line also stays.
  3. Images, files, consent and approval receipts stay outside and split the fold.
  4. A user message sent mid-turn splits it.
  5. Thoughts alone never create a "Worked" fold; they are already one line.
- **Summary grammar**: fixed clause order edit, explore, search, read, browse, interact, analyse, run, delegate, other; one item is named ("Edited wiring.tsx"), several are counted ("read 3 pages"); failures last. Add phone clauses before `other`: "checked your calendar", "used your location", "took a photo", "sent 1 message". **ICU plurals in the ARB files, whole-clause strings**; do not lower-case and concatenate as Hermes does, it breaks German, Arabic and Japanese. Join with a list formatter.
- **Expanded**: steps in order; each shows human name, target, duration, **where it ran** ("This phone", "Studio Mac"), result; "Details" opens raw input and output.
- **Red only for an explicit failure.** Missing file or exit 1 from a search is neutral (`DESIGN.md:2029+`). A step that failed and was retried successfully does not colour the summary.
- **Thinking** is off by default; Settings > Chat > Show thinking: *Hidden, Summary line, Full*. Open row follows the tail only while near its bottom.
- **Never show function names.** Hermes Mobile leaks "Schedule cronjob" in a store screenshot. Lint: a tool without a label shows "Used a tool" + the MCP server's display name.

### 3.4 Approval cards

Reference: `hd:components/assistant-ui/tool/approval.tsx`, `hd:i18n/en_approval.ts`, `ock:ChatDecisionCard.swift`, `docs:security.md` "Why you are being asked".

Layout, top to bottom: question title; **what** (command, diff or recipient list in a well); **where it runs**; effect and reversibility; why it asks; actions.

```
Molty wants to run a command
┌──────────────────────────────────────┐
│ rm -rf build/                        │   mono, 4 lines then "Show all"
└──────────────────────────────────────┘
Runs on Studio Mac · can't be undone
Asked because it deletes files
[ Deny ]                  [ Allow once ]
          More options
```

| Rule | Detail |
|---|---|
| Choices come from the server | Hermes sends `once`, `session`, `always`, `deny`, and may withhold `session`/`always`; render only what is offered |
| Order of width | Main pair: *Deny*, *Allow once*. "More options": *Allow for this chat*, *Always allow…*, *Deny and say why* (optional, 500 characters) |
| Always is a second step | Dialog "Always allow this?" showing the exact pattern and where to undo it |
| Session answers cover one chat | Say "for this chat" |
| Copy is honest | "Can be undone", "Can't be undone", or "Can't tell whether this can be undone". No fourth option |
| Connected apps | Name recipients and account ("Sends to ana@…, as you@…"); if unread, say "recipients not read". A new recipient asks again |
| Several waiting | Stack, "1 of 3". No "Allow all". Swiping left = Deny (Hermes) needs an Undo snackbar for 4 s before sending, **or** skip the swipe. Recommendation: skip it on the phone; it conflicts with back and list gestures |
| Sending | Buttons show progress; the card leaves only after the machine confirms |
| Answered elsewhere | Card settles to "Allowed on Studio Mac". First answer wins on both products |
| Offline | Keep the card, disable buttons: "Studio Mac is offline. It is still waiting for your answer." Offer Reconnect |
| Timed out | Default 300 s on Hermes. "Not run. No answer in time." + *Ask it to try again*. Unattended runs deny by default |
| Never remember a tap that never landed | Do not queue approvals in the outbox. A late "allow" is dangerous |
| Biometric | Optional: require Face ID/fingerprint for *Always*, for *Don't ask* mode and for lock-screen approvals. Default on for *Always* |
| Accessibility | Focus goes to the title, not to Allow. No default action on hardware Enter. *Allow once* is not destructive-red; *Deny* is plain |
| Settled receipt | One line in the chat: "You allowed: remove build/ · 14:02" |

**Ask modes** (agent page and composer pill): *Always ask* (Hermes manual, OpenClaw `ask`), *Ask when it matters* (smart, `auto`; default), *Don't ask* (off, `full`; confirmation, amber pill while on, per-chat option that ends with the chat). OpenClaw `deny` and `allowlist` appear as *Blocked* and *Only what I've allowed* on OpenClaw machines. If the mode could not be read, say *Unknown*, never guess.

### 3.5 Question cards

Copy from `hd:i18n/en_clarify.ts`; behaviour from `hd:components/assistant-ui/clarify/pending.tsx` and OpenClaw question cards.

- "Pick one" / "Select all that apply"; options are 48 dp rows; last row "Other (type your answer)" expands a field.
- Batch: one card, answers staged locally and editable, "2 of 3 answered", one *Confirm and continue*; *Skip* always present. When the server delivers one at a time, show "Question 1" without a false total.
- Single question, single choice: tap answers immediately, no confirm.
- Typing in the composer while a question is open answers it; label the composer "Answer Molty".
- Countdown only in the last minute. Lock when answered elsewhere. After settling, collapse to question + answer.
- Secrets: masked field, never trimmed, never written to transcript or logs.

### 3.6 Background work

- **Dock above the composer**, one line: "2 helpers · 1 process running". Expands to rows: name, elapsed, latest activity; *Steer*, *Stop* (`docs:features/delegation.md` "Live activity above the composer"). Preview at most 3. Finished rows fade after 60 s; the message in the chat is the record.
- Latest activity is an observation. **No percentage bars** for agent work.
- "Stalled" is a separate word from "running": "no progress for 7 min".
- A goal is a pinned card: text, turn count against its budget, Pause / Edit / Stop. Editing affects the next turn.
- Tasks started from a chat stay in that chat's dock. Leaving the chat never stops them.

### 3.7 Routines

From `hermes:apps/desktop/DESIGN.md:1489-1540`:
- Groups: **Needs attention, Scheduled, Paused, Finished**. Row: name, plain schedule, next run, last result.
- Editor reads the schedule back: "Weekdays at 8:30. First run: Monday 29 December, 8:30". Presets once, hourly, daily, weekdays, weekly, monthly, custom.
- Failure banner: "Yesterday's run failed" + reason + *Retry* + *Details*.
- **Delete with Undo**: routine is paused and hidden while the snackbar is up, and deleted when it closes; survives a crash by finishing on next launch.
- "Create in chat" button.
- FlutterClaw addition: a **When** picker with two families, *At a time* and *When something happens* (arrive/leave a place, a page or file changes, a health value, a message arrives). Under a phone-hosted routine show how exact it is: "iOS decides the exact moment; usually within an hour" (wording to be confirmed by the background-execution audit). Offer *Run on Studio Mac instead*.

### 3.8 Chat list and switching

- Sections: **Needs you** (only if any), **Pinned**, **Today**, **Earlier**. Attention order everywhere: approval, question, failure, running, unread (`DESIGN.md:177`).
- Row: avatar, title, one status or preview line, time; machine tag only when more than one machine is shown. Status words from `hd:i18n/en.ts` row: "Needs you", "Working", "2 running", "Draft".
- Swipe: leading = Pin (full) and Unread; trailing = Archive (full) and More. Android: configurable, same defaults. Archive has Undo. Delete only in the menu, with confirmation. OpenClaw Android requires archive-first; we do not.
- Context menu: Pin, Mark unread, Rename, Snooze, Fork, Continue on…, Share, Archive, Delete.
- Snooze options and wake rules as OpenClaw (`ios.md:175`): 1 h, 3 h, this evening 18:00, tomorrow 9:00, next Monday 9:00; wakes on message or completed run; never stops work.
- Routine-created chats stay out of the list; they live in the routine and in search.
- Search covers titles and content across machines, grouped by machine; offline machines show "Not searched: Studio Mac is offline".
- **Recents switcher**: tap the chat title for the 8 most recent chats (with status dots). iPad and Android expanded: always visible list. Answers a top Hermes Mobile review complaint.
- **Status must self-heal.** Hermes Mobile reviews report chats stuck "running" until restart. On reconnect and foreground, reconcile every running row with the server; if a run has no event for 90 s, query it; if unanswerable show "Status unknown", not "Working".

### 3.9 Connection and offline

Hermes ladder for switching (`DESIGN.md` feedback section): nothing for the first 2 s, a quiet pill to 10 s, then an inline strip saying messages will wait. Apply it to every reconnect:

| State | Where | Copy |
|---|---|---|
| Online | nowhere, green dot only on Machines | none |
| Under 2 s | nothing | none |
| 2-10 s | pill under the title | "Reconnecting…" |
| Over 10 s | strip above composer | "Studio Mac isn't answering. Messages will send when it's back." *Try now* |
| Phone offline | same strip | "You're offline. …" |
| Sign-in expired | strip, action | "Sign in again to Studio Mac" *Sign in* |
| Version mismatch | strip + Machine detail | "Studio Mac needs OpenClaw 2026.x or later for approvals" |
| Address changed certificate | full stop, never auto-accept | shows old and new fingerprint |

- Transcript stays painted and the draft editable. Cached content says "Updated 2 h ago" only in lists.
- **Outbox** per machine: 50 messages, 48 h, ordered, attachments counted (48 MB on OpenClaw Android). Rows in the transcript with a clock. *Forget machine* states that it deletes login, cached chats and N unsent messages.
- **Connection doctor** (Machine > Fix connection): check in order network, DNS, private network (Tailscale, VPN), port, certificate, sign-in, protocol, device role; one plain sentence and one button per failure; copy diagnostics with secrets removed. OpenClaw Play reviews (2.5 stars) are mostly about this step: "Gateway connected, tailscale connected, message stuck in que".
- Test means *chat works*: Hermes probes HTTP **and** WebSocket before saying "Reachable" (`docs:multi-connection-desktop.md`). Do the same.
- One dismissed banner stays dismissed for the same failure (`openclaw:apps/ios/README.md`).

### 3.10 Onboarding

1. **"Where does your agent live?"** *On this phone* ("Works right away. Needs an AI account.") · *On my computer or server* ("Hermes or OpenClaw") · *Look around first* (scripted demo, no network).
2. **Remote**: one screen, one field plus camera. The field accepts anything: `https://host`, a setup code, a pairing link. Detect the product, then show only the needed step.
   - Hermes: probe the address, read the advertised sign-in, open system browser, return, pick agents. Users type the HTTPS address with no port (`docs:mobile.md` §5); if they typed `:9120` over HTTPS, offer to drop it.
   - OpenClaw: QR or setup code from Settings > Devices > Connect a device, or `openclaw qr`. Show the endpoint before applying credentials ("Review this endpoint", `OnboardingWizardConnectionSections.swift:190`). Read QR from a saved picture too (Android does).
   - Wait for approval: exact command to copy, live state, no polling button.
3. **Don't have one yet?** "Send the setup guide to my computer" (share sheet), as OpenClaw does (`OnboardingNewUserGuideSheet.swift:55`).
4. Pick agents → first chat, composer focused, three suggestions.
5. No permission prompt during onboarding. Notifications are offered when the first run takes longer than 20 s: "Want to know when it's done?"
6. **Share this phone?** is a card on the machine page and, on first need, in chat (§3.12). Never bundled into connect. OpenClaw does bundle a security notice ("The connected OpenClaw agent can use device capabilities you enable"); keep the sentence, move the moment.

### 3.11 Notifications, Live Activity, widgets

- Classes, same as Hermes Mobile (`docs:mobile.md` §6): **Agent replies, Approvals and questions, Routines and deliveries, Machine status**; plus *Helpers finished*, off. Per machine override; per chat mute. *Replies from my computer*: Always / Only when I'm away / Never; approvals ignore it.
- Android: one channel per class; approvals high importance; `VISIBILITY_PRIVATE` with a generic public version. iOS: Time Sensitive only for approvals and questions; communication-style notification with the agent's avatar.
- Actions: approvals *Deny*, *Allow once* (unlock required); questions with 2 options or fewer as buttons, else *Answer*; replies: inline reply. `always` is never a notification action.
- Remote handling: dismiss on every device once answered. A tap on a stale approval opens "Already answered on Studio Mac".
- Privacy: previews encrypted end to end where the machine supports it; else generic text. OpenClaw sends generic text for *Agent finished*.
- **Live Activity states**: *Working* (agent avatar, human step, timer rendered by the system, Stop) → *Needs you* (question text, Deny/Allow once or options) → *Done* (first line, dismiss after 5 min) → *Voice call* (mute, end). Update on step change only, never per second. Hermes pushes only counts and hashed ids; for a remote Hermes the step text must come from the app's own socket, so in the background it falls back to "Working · 2 agents".
- Widgets: *Ask* (small, opens composer), *Next routine*, *Needs you (n)*, agent shortcuts. Control Center / Quick Settings tile: *Talk*. App Intents: Ask agent, Start voice, Run routine, Approve waiting (opens app).

### 3.12 Lending the phone to a remote agent

Three product surfaces, one consent model. Hermes copy for the computer: "Let {agent} on {machine} use this computer?" with *Don't allow* / *Allow*, asked **once per agent on first use**, answer stored on the device, card disappears if the turn stops, Off revokes at once (`hd:components/assistant-ui/tool/device-consent.tsx`, `en_approval.ts:57-61`, `docs:features/execution-on-this-computer.md`). The mobile plugin adds per-capability grants with read/write split and calendar/health scopes.

**FlutterClaw card, first request:**

```
Let Vera on Studio Mac see your calendar?
It wants: events for tomorrow
Results go into the chat on Studio Mac and to its AI provider.
[ Don't allow ]     [ This time ]     [ Allow ]
Choose which calendars ›
```

- Then the OS permission prompt, only after *Allow*. If the OS denied it, the card says so and links to Settings.
- Three answers: *This time* (one request), *Allow* (until turned off), *Don't allow* (Off; can be turned on in the agent's page). *This time* does not exist in the Hermes plugin. Offer it only where the request reaches us:
  - **OpenClaw node commands and the Hermes user-device bridge**: the request arrives, so the first-use card works as drawn.
  - **Hermes `mobile_*` tools: it does not.** Without a stored grant nothing is queued; the tool fails at once with "No device has shared this data with the current agent" (`plugin:device/bridge.py:412-415`) and tells the agent to send the user to "Hermes Agent Settings → Device Access, select agent '{name}'" (`plugin:device/__init__.py:36-39`). So for Hermes agents register the grant for each category set to *Ask each time* or *On*, and enforce *Ask each time* on the phone by showing the card when the request is claimed (answer `unavailable` on refusal; the request lives 5 min). Categories that are *Off* are not registered.
  - Users will be told to look for **"Device Access"**, so that phrase must be a search synonym in Settings and the subtitle of the "What agents can use" page.
- Matrix per agent: *Off / Ask each time / On*, plus read or change where relevant. Groups: Calendar, Reminders, Contacts, Health, Location, Camera, Notifications, Alarms, Files, Linux sandbox, Screen control.
- **Screen control and sandbox are never "On" from the card.** Screen control needs a session: persistent banner "Vera is controlling this phone · Stop", ends on lock or after 10 min idle, blocks password fields and banking apps.
- **Use log**: time, agent, machine, what, result size. Hermes keeps arguments and results 24 h on the host; ours is local and clearable.
- Requests while locked or in background: camera, location and screen answer *unavailable* with a reason ("The phone is locked"), so the agent can say it.
- Remote agents on messaging channels do not get the phone by default (Hermes excludes messaging-platform chats from user-device).

**Wire facts for whoever implements the Hermes side** (plugin routes under `/api/plugins/hermes-mobile-app-connector/`, authenticated by the normal dashboard session, `?profile=` selects the agent):

| Step | Call | Notes |
|---|---|---|
| Is it there | `GET setup` | protocol, version, live profiles |
| Register or change grants | `PUT devices/{id}` body `{name, grants[], token (32-128), scope{calendar_ids, calendars[], health_metrics[], health_write_metrics[], contact_fields[]}, features[]}` | all four base scope keys required; unknown keys rejected |
| Take work | `POST devices/{id}/pending` + header `X-Hermes-Mobile-Device-Token` | up to 4 requests, 35 s lease |
| Answer | `POST devices/{id}/results/{request_id}` body `{lease, result:{status: succeeded/unavailable/failed, data, error, observed_at}}` | repeat is a no-op |
| Expiry | n/a | request 5 min, tool waits 20 s then pending |
| Wake | relay `POST /devices/{id}/wake` | only with a relay; without one, claim on foreground and while the socket is open |

Operation → grant (`plugin:device/bridge.py:22-31`): `calendar.events` → `calendar.read`; `calendar.create` → `calendar.write`; `reminders.list` → `reminders.read`; `reminders.create|complete|update` → `reminders.write`; `health.summary` → `health.read`; `health.log` → `health.write`; `location.current` → `location.read`; `contacts.search` → `contacts.read`; `alarms.list|create|cancel`, `timers.start` → `alarms.manage`. Features: `reminders.update`, `reminders.query`. Any other grant name rejects the whole registration ("Unknown permission", `:247-248`), so never send FlutterClaw-only abilities here. A grant without its scope is dropped on registration (for example `calendar.read` with no `calendar_ids`, `:250-258`). Reminders are iOS only; Android answers `unavailable`. The shape of `data` per operation is not in the OpenAPI and was not studied here.

An Android gap to exploit later: the plugin has no camera, notifications, SMS or phone-sandbox operation; those reach Hermes only through the user-device bridge or an MCP server hosted by the phone.

### 3.13 Voice

- Two tiers as in Hermes: *live engine* (speech to speech, delegates every real request to the agent, so one brain answers with its tools and approvals) and *chained* (dictate, answer, speak) for any model (`docs:features/voice-mode.md` "Desktop: live voice engines"). Our current Gemini-only voice becomes one engine behind the same screen. Billing safety: never auto-enable a paid live engine on upgrade; Hermes pins existing configs to chained.
- Speaking interrupts playback; the agent is told it was cut off. "Stop" ends both.
- Screen: avatar with level animation, captions (on by default), Mute, Speaker, Keyboard, End. Swipe down = minimised pill; the chat stays usable. An approval during a call is **shown and announced, but answered by touch**.
- States in words: Listening, Thinking, Speaking, Muted (`en.ts` composer).
- End after 60 s of silence with a 10 s notice: battery and per-minute cost.

---

## 4. Visual language

### 4.1 What each one looks like

| | Hermes Desktop | Hermes Mobile (screenshots) | OpenClaw iOS | OpenClaw Android |
|---|---|---|---|---|
| Canvas | Navy `#0a0a1a`, `#0d0d1e`, artwork behind the frame | Navy near `#000020` | Charcoal, black sidebar | `#0E1015` |
| Accent | `#0000F2`, "one brand gesture" (`DESIGN.md:628`) | blue, green tool tree | crimson `#CD3535` | `#FF5C5C` / `#D13C3C` |
| Type | Oswald display, Mona Sans, JetBrains Mono | system-like sans | brand display + body | Manrope, 22/17/14/12/11 |
| Shape | tight: 4 card, 8 floating, 12 composer | pills, glass circles | glass chrome, 22 card with 10 inner well | 6-18, flat + 1 dp border |
| Motion | 120-240 ms, `cubic-bezier(.2,.8,.2,1)`, navigation never animates, spinner stepped at 24 fps to save energy (`DESIGN.md:1219,1236`) | ? | claw mascot | system |
| Chat | user bubble hugging right, max 380 px; reply without bubble; column 960 | same | user bubble max 560 pt; column 760 pt | same family |
| Weak spots | dense; small type; many densities | iPad is a stretched phone; no accessibility features declared on the listing | dashboard web pages mixed with native | pairing errors, web panels |

All four are dark-first, technical and flat. All agree on: no bubble for replies, one filled button per region, 44/48 minimum targets, semantic colour separate from brand, and work folded into one line. **Copy these five; they are now category conventions.**

### 4.2 Our own identity

Direction already in `fc-ui.md` §12.8: *quiet paper, vivid agent*. Concretely, to avoid looking like either reference:

| Decision | Do | Do not |
|---|---|---|
| Base | Light and dark equally designed; true neutral surfaces with a slight warm cast | navy, charcoal-only, purple seed `#6750A4` |
| Colour | Colour comes from **the agent**: 10 curated hues, each with tested light/dark/high-contrast pairs; it tints avatar, user bubble, send button and Live Activity of that agent. App chrome stays neutral. Android: optional dynamic colour for chrome only | one brand colour on everything; electric blue; crimson |
| Approvals | A single "needs you" amber used for nothing else | red for approvals |
| Type | SF Pro and Roboto Flex by system roles; one expressive setting: large agent name in heavier optical size on the empty chat | condensed display face, pixel icons, custom body font |
| Shape | iOS concentric corners, system glass on bars and floating controls only; Android Expressive shapes on FAB, send, selection | glass or blur in the transcript; hand-made glass |
| Icons | SF Symbols on iOS, Material Symbols Rounded on Android, one semantic map | same icon font on both |
| Signature | The avatar: a simple soft form, not a robot, claw or orb; breathes slowly while working, opens while listening, still otherwise. Static under Reduce Motion | mascot, pets, starfields, per-launch artwork |
| Machine cue | Small glyph (phone, laptop, cloud) next to the name | colour-coding machines |
| Density | One density; text size follows the system up to accessibility sizes | three density modes |

Tokens: spacing 4-8-12-16-24-32; chat text 17 pt / 16 sp at 1.4; secondary 13 pt / 14 sp minimum; column cap 760; user bubble cap 78% or 560; card radius 22 with well 10 on iOS (matches OpenClaw's concentric maths: 12 margin + 10), Material `large` on Android.

Motion and energy: use system springs for navigation and sheets; no repeating animation outside a visible working avatar; run that at 24-30 fps by stepping, as Hermes does; no animation when the chat is not visible. Haptics: send, approval answered, routine finished, error.

Editorial voice: short, first name for the agent, verbs on buttons, no "Loading…", no exclamation marks, no product jargon. Errors state what happened, what is safe, what to do.

---

## 5. Fifteen ideas that beat both on a phone

Ordered by value for effort. "Basis" is what exists in this repo today.

| # | Idea | Behaviour | Basis today | Risk / dependency | P / effort |
|---|---|---|---|---|---|
| 1 | **An agent with no server** | Paste a key or sign in, chat in under a minute; "On this phone" is a complete product, offline history included. Neither competitor can | `AgentLoop`, sandbox, 40+ tools | Onboarding blocks Anthropic keys (`auth_page.dart:184-207`) | P0 / M |
| 2 | **One Inbox for every machine** | Approvals, questions, failures, results and pairing from this phone, Hermes and OpenClaw in one place, ordered by urgency. Hermes' Inbox holds only routine results; OpenClaw's attention is per gateway | `action_center_service.dart` | Needs machine-scoped event layer | P0 / L |
| 3 | **Decide with context on the lock screen** | Live Activity / notification shows the question, where it runs and whether it can be undone; Deny or Allow once after unlock | `live_activity_service.dart`, widget extension | Relay for remote push; App Intents in the extension | P0 / L |
| 4 | **Phone as a drop-in Hermes device** | Serve the 16 `mobile_*` tools to stock Hermes, and OpenClaw node commands, from one consent matrix and one use log | calendar, contacts, health, location, geofence, camera tools | §0.3 relay and duplicate-device clashes; plugin protocol may change | P0 / L |
| 5 | **Continue on…** | From any chat: *Continue on Studio Mac* or *Continue on this phone*. Sends a readable summary + chosen attachments as a new chat on the target, links both ends. Not a hidden state copy | sessions, compaction summariser | Hermes `/handoff` targets messaging platforms, not machines; v1 is app-side | P1 / M |
| 6 | **Offline, still useful** | When the machine is down: message waits in the outbox, with *Ask the agent on this phone instead* (only if one exists; says what it cannot see) | local agent, `connectivity_service.dart` | Never automatic: different memory, cost and privacy | P1 / M |
| 7 | **Routines that notice** | "When I arrive at the office…", "If I slept under 6 hours…", "When this page changes…". Raw location and health stay on the phone; only the outcome goes to a remote agent, if asked | geofence, watcher, automation, health services | Geofences use a Dart position stream (`geofence_service.dart:1-9`); move to native region monitoring first | P1 / L |
| 8 | **Phone sandbox for a remote agent** | Hermes on a server runs a command in the phone's Alpine: test a mobile-network path, process a photo without uploading it | PRoot, iOS WASM Alpine, `sandbox_service.dart` | iOS speed and background limits; user-device bridge expects bash on the device; off by default | P2 / L |
| 9 | **Browser takeover inside the chat** | Live card of the agent's browser; tap to take over for a login or captcha; *Hand back*. Passwords typed by the user never reach the transcript | `headless_browser_tool.dart` with takeover | Memory on low-end phones | P1 / M |
| 10 | **A real iPad and foldable app** | Sidebar + chat + inspector; Stage Manager, keyboard shortcuts, drag files in; tabletop posture for calls. Hermes Mobile on iPad is a stretched phone | none | Router and per-pane state | P0 layout, P1 inspector / L |
| 11 | **Share anything, to anyone** | Share sheet: pick agent (suggested by recent use), add a caption, *Send* or *Add to chat*; works offline via outbox; returns to the previous app | iOS deep link, `media_tools.dart` | iOS extension memory limits; Android share targets | P0 / M |
| 12 | **Hands-free that respects hands** | Call from AirPods or car button, captions, minimised pill, approval announced and answered by touch; works with any model via chained mode | `gemini_live/`, STT, TTS | CarPlay/Android Auto entitlement is separate: Later | P1 / L |
| 13 | **Honest battery** | Machine page: "Running agents on this phone used 6% today". Mode picker *Always on / When I'm using it / While charging*; suggests moving a routine to a server | `battery_service.dart`, foreground service | Per-app battery is not readable on iOS; show run time and wakeups instead of a percentage there | P1 / M |
| 14 | **Show me what it did on my phone** | A daily, plain list: "Vera read 3 events · Molty sent 1 WhatsApp · 2 commands in the sandbox", each with *Undo* where real, *Turn off* always | tool results, security service | Needs a structured action log | P1 / M |
| 15 | **Drive the phone, visibly** (Android) | The agent operates another app while a floating pill shows each step; pause by touching the screen; asks before Send, Pay, Delete. An OpenClaw Play review asks for this | `ui_automation_service.dart`, overlay | Play accessibility policy: must stay optional, declared, never in onboarding | P1 / L |

Cross-cutting advantages to state in the store listing once true: no tracking (Hermes Mobile's label lists tracking), 20 languages, declared accessibility features, open source (a Hermes Mobile reviewer asks for it).

---

## 6. Do not copy

1. **Drawer as the main navigation** (OpenClaw, Hermes Mobile). Reviews of Hermes Mobile complain about narrow titles and no quick recents. Tabs + recents instead.
2. **Web dashboard pages inside the app** for basics (OpenClaw iOS: Activity, Systems, Workboard, Devices). If a server feature has no native screen, link out and say so.
3. **Three densities, Simple vs Advanced mode, classic vs redesign.** One layout; a Developer section.
4. **Vendor account as a gate.** Self-hosting through Hermes Mobile's documented path uses Nous sign-in; users complain. We never require a FlutterClaw account.
5. **Terminal metaphors, model names and token counts** in primary UI.
6. **A mobile FAQ that contradicts the listing.** One capability table generated from code feeds docs, store text and Settings.
7. **Brand look**: names, orb, claw, navy/blue, crimson, Oswald. Use "Works with Hermes" / "Works with OpenClaw" only after checking each project's trademark terms.

---

## 7. Acceptance checks for the redesign

- A Hermes Desktop user finds, without help: a chat pinned on the desktop, its queue, the approval mode, a routine's last run. An OpenClaw user finds: steer, snooze, setup by QR.
- Send during a reply never loses text, in all of: steer, queue, interrupt, offline, app killed.
- Double-tapping Send never stops the reply (700 ms guard).
- A running mark disappears within 5 s of reconnect if the run ended meanwhile.
- Approval answered on desktop clears on the phone's card, Inbox, notification and Live Activity.
- Turning on a grant that another registered device already holds shows a warning.
- Connecting FlutterClaw to a Hermes agent paired with Hermes Mobile leaves `GET …/pair` unchanged unless the user confirmed the move.
- No raw tool name, wire noun or untranslated string in any screenshot test, in English, Spanish, German, Arabic, Japanese.
- Streaming a 5,000-word reply: at most 7 transcript commits a second; closed blocks are not rebuilt.
- 200% text and VoiceOver/TalkBack: first message, approval, question, create routine.

---

## 8. Sources

Public pages, all fetched 2026-12-26: [Hermes mobile page](https://hermesagent.com/mobile) · [Hermes Agent, App Store](https://apps.apple.com/us/app/hermes-agent-by-nous-research/id6807440627) (4.7, 224 ratings; iPad supported; no accessibility features declared) · [Hermes Agent, Google Play](https://play.google.com/store/apps/details?id=ai.nousresearch.hermes.mobile) (4.1, 903 reviews) · [OpenClaw, App Store](https://apps.apple.com/us/app/id6780396132) (3.6, 95 ratings) · [OpenClaw, Google Play](https://play.google.com/store/apps/details?id=ai.openclaw.app) (2.5, 386 reviews) · [Hermes Mobile connector README](https://github.com/NousResearch/hermes-official-plugins/blob/104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060/hermes-mobile-app-connector/README.md). Review quotes are individual opinions, not measurements. Launch coverage: [emergent.sh](https://emergent.sh/news/nous-research-launches-hermes-mobile-ios-android).

Best files to open next:

| For | File |
|---|---|
| Copy to adapt | `hd:i18n/en_approval.ts`, `en_clarify.ts`, `en_inbox.ts`, `en.ts:3432-3930` |
| Work fold and summaries | `hd:components/assistant-ui/thread/turn-work-fold.tsx`, `tool/run-summary.ts`; `ock:ChatCompletedWorkSummary.swift` |
| Composer state | `ock:ChatComposerPrimaryRole.swift`, `ChatComposerStopGuard.swift`; `hd:app/chat/composer/busy-submit-state.ts` |
| Decision cards | `ock:ChatDecisionCard.swift`, `ChatQuestionCard.swift`; `hd:components/assistant-ui/tool/approval.tsx` |
| Outbox | `ock:ChatViewModel+Outbox.swift`, `ChatOutboxEditViews.swift` |
| Snooze | `ock:ChatSessionSnooze.swift` |
| Live Activity | `openclaw:apps/ios/ActivityWidget/OpenClawLiveActivity.swift` |
| Fold and tabletop | `openclaw:apps/android/app/src/main/java/ai/openclaw/app/ui/{WindowLayout,TabletopLayout,FoldAwareContent}.kt` |
| Onboarding errors | `openclaw:apps/android/app/src/main/java/ai/openclaw/app/ui/OnboardingFlow.kt:205-254,1865-2119` |

## 9. Open questions

1. Is Device Access live in the current store build of Hermes Mobile, or gated? The FAQ and the listing disagree. Needs a device.
2. Will we run a push relay? Without one, remote approvals arrive only while the app is open or on background fetch. If yes: who hosts it, and what is the relay protocol the plugin expects (`/notify`, `/activity`, `/devices/{id}/wake`)?
3. Propose upstream (`hermes-official-plugins`) more than one relay per agent? Today the pairing file holds one.
4. What does each operation return in `data`? Needed before implementing §3.12; the plugin tests are the likely source.
5. Which Android and iOS minimums for the new look? Hermes Mobile requires iOS 26 and Android 9; OpenClaw iOS 26.2; this app supports iOS 15 and Android 8.
6. Both repos are MIT licensed (`hermes:LICENSE`, `openclaw:LICENSE`), so code and copy may be adapted with the notice kept. MIT grants no trademark rights: is "Works with Hermes / OpenClaw" acceptable to each project?
