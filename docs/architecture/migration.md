# Migration from version 1

Version 1 kept its data in `<documents>/flutterclaw`. Version 2 builds a new data
directory next to it, in `<application support>/flutterclaw`, and never changes the
old one. An update that goes wrong therefore loses nothing.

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

Two things need the user, so "What moved in" does not only tell them:

- Version 1 did not know which account of a messenger is the user's own. The people who
  were let in come over as people who may write, and `owners` stays unset. For each such
  messenger the app asks which of them is the user, and the page of the messenger asks as
  well until there is an answer, even if that is "none of these".
- Routines that ran every day and now run only on the days in their schedule are named,
  and a tap opens them.

## Time and space

Every message is indexed for searching, by words and by groups of three letters. So
`state.db` becomes up to four times as large as the text of the chats, and larger for
Chinese or Japanese. The migration needs that much free space next to the old data, and
the time grows with the text, by about a second for each megabyte. Pictures are only
copied. No more than one line of a transcript is in memory at a time.

## What becomes what

| Version 1 | Version 2 |
|---|---|
| `config.json`: `agent_profiles` | `agents/<id>/agent.json`. The agent that was active becomes `default`, because it answered in the channels. The others get an id made from their name. Temperature and longest answer come with them when they are not the 0.7 and 8192 that version 1 set by itself |
| `config.json`: `model_list`, `provider_credentials` | `providers.<id>` and the keychain. Keys found in plain text move to the keychain |
| `config.json`: `channels` | `channels.<id>`, with the people who were let in and their names. `dm_policy: open` becomes "ask me", and so does an empty list of people, which let everybody in. Groups start turned off. The user is told about each |
| `config.json`: `tools.disabled` | `approvals.tools` with `deny`. When several old tools are one now, turning off any of them turns off the new one |
| `config.json`: `gateway` | `gateway.*`, reachable from this phone only. The old token goes to the keychain as `gateway_version1_token`, for the gateway to make an access key named "Version 1" of it |
| `config.json`: `heartbeat` | A paused routine if `HEARTBEAT.md` says more than the template, else nothing |
| `config.json`: `mcp_servers` | `mcp_servers.<name>` for HTTP servers. Servers started as a program are listed as not supported. One that was set to the old SSE transport is tried over HTTP. A server with headers of its own, or without HTTPS outside the home network, is turned off |
| `workspace/sessions/*.jsonl` | Sessions and messages in `state.db`, chats without an index entry included |
| `rewind` and `compaction` entries | Hidden and summarised rows, as in version 2. They are replayed in order: what was taken back stays away, and nothing else does. The numbers in them count what version 1 had in memory. After a restart or a summary that was not always the conversation, because it brought back messages that had been taken back and left out later ones, so the memory is replayed as well |
| Conversations before a reset | Ended sessions that lead to the present one |
| Session key `telegram:123` | `agent:default:telegram:direct:123`, or `group` when the chat id is one. The ids of Discord do not say, so its old chats count as direct ones and the user is told that groups are off |
| Images and documents inside messages | `media/` |
| The home directory in Linux | The home of `default` there, when Linux is installed again. All agents had one in version 1 |
| `SOUL.md`, `IDENTITY.md` | `SOUL.md`; name and emoji go to `agent.json` |
| `USER.md`, `memory/MEMORY.md` | `memories/USER.md`, `memories/MEMORY.md`, split into entries |
| Entries beyond the size limit | `memories/daily/imported-<date>.md`, and the user is told how many |
| `memory/YYYY-MM-DD.md` | `memories/daily/` |
| `AGENTS.md`, `TOOLS.md` | `workspace/AGENTS.md`, with the tools as a section |
| Other files of the agent's workspace | `workspace/`, without the records version 1 kept there (`automation/rules.json` and the like) and the copies of transcripts in `sessions/` |
| `skills/<name>/` | `skills/<name>/`, unless a bundled skill replaces it |
| `cron/jobs.json` | Routines, which never run for times that have passed. A weekday or a day of the month now counts: version 1 ran `0 9 * * 1` every day, because it took the other field for a match. The user is told about each. They are paused if their schedule cannot be read or means something else now (a day of the month together with a weekday), if they belong to an agent that was not active, or if their only time was missed |

## What is not brought over

Whoever had something of this is told after the update, by name where there is one
(`leftover_import.dart`). What only the edition lacks, Linux and the control of other apps in the
one from Google Play and on iOS, the app says there itself.

- OAuth connections and e-mail accounts of version 1: they could not be created in
  the app and none of their code worked.
- Automation rules, watchers and geofences: they could be created only by the agent
  and could not be seen or removed.
- WhatsApp, which has no adapter in version 2. Its conversations stay readable.
- The connection of old Signal conversations to new messages: version 1 knew people by
  their number, Signal and version 2 by an id. The conversations stay readable.
- Perplexity as a search service.
- The action center, a list in which an agent put things aside for the user. What was not
  dismissed is written to `action-center.md` in the workspace of the agent, or to
  `action-center-version-1.md` if a file of that name is there.
- Plugins of a workspace. Their files are copied with the workspace and nothing runs them.
- The web address that started a task (webhook). Its conversations stay readable.
- The old SSE transport of MCP servers. Version 2 speaks Streamable HTTP, so a server that was
  set to SSE only connects if it speaks that too at the same address.
- A limit of 20 or 40 steps for each answer. Version 1 set these by itself, so the agent
  gets the limit of version 2.
- The tool that wrote spreadsheets (CSV files, which `write_file` writes), and voice calls
  with Gemini Live. *Talk* is there for speaking, with every model.
- The command `/unsafe`. `/sh`, `/doctor`, `/export` and `/agent` are for the owner now, and `/btw`
  and `/rewind` work as before.
- Small things agents could do: react to messages in a messenger as they like (version 2 only
  marks the ones it takes on) or change sent ones, start other
  apps of Android with any action and extras, open several tabs in the browser, and pretend
  to be another browser.
- The sign-in for ClawHub. Version 2 only uses what is public there.
- Provider cookies and browser profiles.
- Everything the iOS virtual machine contained. It was removed with version 2; see the
  changelog. There is no Linux on iOS.
