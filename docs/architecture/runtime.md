# Runtime

`fc_runtime` is the agent. This page explains the decisions behind it; the
contracts themselves are documented in `packages/fc_runtime/lib/src/api`.

## Data directory

```
<application support>/flutterclaw/
  config.json                 settings, never secrets
  state.db                    sessions, messages, prompts, jobs, deliveries, usage
  gateway.db                  signed-in clients and access keys (fc_gateway)
  media/<ab>/<sha256>         attachments, stored once per content
  spill/<session>/<call>.txt  tool results too long for the model, kept for a day
  cache/                      model catalog and skill hub, safe to delete
  agents/<id>/                one directory per agent, shaped like a Hermes home
    agent.json                name, color, model, limits
    SOUL.md                   personality, written by the user
    memories/MEMORY.md        notes of the agent, entries separated by §
    memories/USER.md          what it knows about the user, same format
    memories/daily/           journal; not part of the prompt
    skills/<category>/<name>/SKILL.md
    workspace/                the only place file tools can reach
      AGENTS.md               standing instructions
      .trash/                 deleted files, for 30 days
```

Secrets live in the Keychain or Keystore. `state.db` never stores absolute
paths, because iOS changes them with every update.

## Sessions

A session is one transcript with a permanent id, `YYYYMMDD_HHMMSS_<8 hex>`. What
routes to it is its *key*, `agent:<agent>:<channel>:<chat type>:<chat id>`, which
matches OpenClaw's. Chats of the app and of Hermes clients have no key.

- **Compaction** keeps the id. The replaced rows stay readable and searchable,
  and a summary takes their place for the model.
- **Rewind** hides rows. Rewinding to before a summary brings the original rows
  back.
- **Reset** ends the session and starts another one under the same key.
- Nothing is ever deleted without the user asking for it.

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

Prompts of one session run in order. Up to three sessions run at the same time,
two on battery saver.

One state machine runs every turn, for every surface:

1. Store the user message, with the per-turn facts for the model kept apart from
   the text the user wrote.
2. Read notes the user sent meanwhile (steering). Compact when the last call used
   more than half of the context window, three quarters below 512K.
3. Call the model. Retries and fallbacks belong to `fc_llm`; once text was shown
   it is never taken back.
4. Store the answer **before** running the tools it asks for. If that fails,
   nothing runs.
5. Run the tools, up to three at a time when they cannot disturb each other, and
   store each result as it arrives. Results keep the order of the calls.
6. Go to 2 until the model stops asking for tools.

| Situation | Behavior |
|---|---|
| Arguments are not valid JSON | Ask again up to three times, then tell the model; two such rounds end the turn |
| Unknown tool | Tell the model which tools exist, three times |
| Cut off at the output limit | Continue up to four times; a cut-off tool call never runs |
| Empty answer | Nudge once after tools, twice after thinking only, then retry and fall back |
| The same call again with the same result | Warn at two, refuse at five |
| 60 model calls (30 unattended) | Ask for a summary without tools |
| Failure | A visible note with the reason and a "Continue" action; the error text never reaches the model |

### Stop, steer, redirect

- **Stop** ends the turn and holds the queue. Text already shown is kept.
  A tool that had started is reported as "interrupted, effects unknown".
- **Steer** adds a note after the current tool, in the envelope Hermes uses.
- **Redirect** drops the answer being written and continues with the note.

### After a crash

Each start increases the *authority epoch*. Prompts that an older epoch had
started are looked at once:

- No tool with effects was running and the turn began less than an hour ago: it
  goes back to the front of the queue and continues from what is stored, at most
  twice.
- A tool with effects was running: the prompt becomes `unknown`. The user sees
  what was going on and chooses to continue or to leave it.
- Otherwise it ends as interrupted and offers "Continue".

A system kill in the background is normal on iOS and does not count as a crash.

## The prompt

The system prompt and the list of tools are built once per session and stored.
Every later request repeats them byte for byte, so provider caches keep working;
they are rebuilt only after a compaction or when the user changes the agent.

| Tier | Content |
|---|---|
| Stable, same for every session | `SOUL.md`, how to work, tool guidance, platform notes |
| Context, fixed per session | `AGENTS.md`, skills index, memory, agent and date line (day precision) |
| Per turn, in the user message | Time, battery, channel, quoted message, link previews |

A change of memory in the middle of a session is announced once in a message; the
prompt itself is not touched.

## Tools

A tool declares what it can do to the user, not just what it does:

| Risk | Meaning | In the app |
|---|---|---|
| `read` | Workspace, web, harmless device state | runs |
| `readPrivate` | Location, contacts, health, photos, screen | asks, can be remembered |
| `write` | Changes on this phone that can be undone | runs |
| `sandbox` | Commands inside the Linux sandbox | runs, with a hard floor |
| `outbound` | Messages, e-mail, calls, requests that change remote state | asks |
| `control` | Deleting, operating other apps, changing settings | asks |
| `spend` | Money | always asks |

What other surfaces may do is in [security.md](security.md).

Twelve tools are offered from the start: `read_file`, `write_file`, `patch`,
`search_files`, `web_search`, `web_extract`, `memory`, `skill_view`, `clarify`,
`tool_search`, `tool_describe` and `tool_call`. Their names and schemas are those
of Hermes, so prompts and skills written for Hermes work here. Everything else is
found through `tool_search`, which keeps the prompt below 3,500 tokens of
schemas however many tools there are.

| Toolset | Tools |
|---|---|
| `files` | `read_file`, `write_file`, `patch`, `search_files` |
| `web` | `web_search`, `web_extract`, `http_request` |
| `memory` | `memory`, `session_search` |
| `skills` | `skill_view`, `skills_list`, `skill_manage` |
| `planning` | `todo_list`, `clarify`, `delegate_task` |
| `terminal` | `terminal`, `process` |
| `automation` | `cronjob_manage` |
| `messaging` | `send_message` |
| `media` | `vision_analyze`, `image_generate`, `text_to_speech`, `read_document` |
| `device`, `pim`, `health`, `phone_control` | Supplied by the platform |
| `mcp-<server>` | Whatever the server offers |

A result longer than 100,000 characters, or 15 % of the context window, is saved
to `spill/` and replaced by a preview that says how to read the rest.

## Approvals and questions

The tool describes its own action from its arguments: the recipient and the text,
the exact command, the full URL. The model cannot word the request. Every client
attached to the session sees it and the first answer wins. A request that nobody
answers in five minutes is denied; when nobody can answer, it is denied at once.

"Always" stores a rule for one kind of action, such as "messages to Ana on
Telegram". Rules are listed in the settings and can be taken back.

## Memory and skills

Memory is small on purpose: 2,200 characters of notes and 1,375 about the user,
the limits of Hermes. The agent keeps it tidy instead of appending for ever; full
conversations are found with `session_search`. A group conversation never sees
it.

Skills follow [agentskills.io](https://agentskills.io/specification). The prompt
lists their names and one line each; the text is read when a task calls for it.

## Routines

A job runs in a session of its own and its last answer is what gets delivered; an
answer of `[SILENT]` delivers nothing. The next run is stored *before* the
current one starts, so a crash can lose a run but never repeats one. Runs missed
while the phone was off become a single one. After five failures in a row the job
is paused and the user is told.

Neither system lets an app run at an exact minute whenever it likes. The app says
so where it matters: "About 9:00" on Android, "When you open the app, from 9:00"
on iOS, and it offers to run the job on a connected machine instead.

## Configuration

`config.json` uses the keys of Hermes where both have the setting.

| Key | Default | Meaning |
|---|---|---|
| `model.default` | none | `provider/model` for agents without their own |
| `model.fallbacks` | `[]` | Tried in order; empty means never switch |
| `auxiliary.model` | none | Titles, summaries and reviews; none uses the agent's model |
| `providers.<id>` | | `base_url`, `name`, `wire`, `context_window`, `region`, `enabled` |
| `agent.default` | `main` | Default agent |
| `agent.max_turns` | 60 | Model calls per turn |
| `agent.unattended_max_turns` | 30 | The same for jobs and subagents |
| `approvals.mode` | `manual` | `manual`, `smart` or `off` |
| `approvals.timeout` | 300 | Seconds |
| `approvals.tools` | `{}` | `allow`, `ask` or `deny` by tool name or glob |
| `approvals.deny` | `[]` | Command globs that never run |
| `compression.enabled` | true | |
| `compression.threshold` | 0.5 | Share of the context window |
| `memory.memory_enabled`, `memory.user_profile_enabled` | true | |
| `memory.memory_char_limit`, `memory.user_char_limit` | 2200, 1375 | |
| `delegation.max_concurrent_children` | 2 | |
| `web.search_backend` | `auto` | |
| `cron.enabled` | true | |
| `mcp_servers.<name>` | | `url`, `enabled`, `agents` |
| `channels.<id>` | | `enabled` and the settings of the channel |
| `gateway.*` | | See [security.md](security.md) |
| `energy.mode` | `auto` | See [energy.md](energy.md) |

Unknown keys are kept, so that a newer version can be tried and left again.
