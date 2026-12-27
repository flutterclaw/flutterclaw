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
7. Show the user what was brought over and what was not.

After 30 days of use the app offers to delete the old directory. It never does so by
itself.

## What becomes what

| Version 1 | Version 2 |
|---|---|
| `config.json`: `agent_profiles` | `agents/<id>/agent.json`. The default agent becomes `main`, the others get an id made from their name |
| `config.json`: `model_list`, `provider_credentials` | `providers.<id>` and the keychain. Keys found in plain text move to the keychain |
| `config.json`: `channels` | `channels.<id>`. `dm_policy: open` becomes "ask me", and the user is told |
| `config.json`: `gateway` | `gateway.*`. The old token becomes an access key named "Version 1" |
| `config.json`: `heartbeat` | A paused routine if `HEARTBEAT.md` says more than the template, else nothing |
| `config.json`: `mcp_servers` | `mcp_servers.<name>` for HTTP servers. Servers started as a program are listed as not supported |
| `workspace/sessions/*.jsonl` | Sessions and messages in `state.db`, chats without an index entry included |
| `rewind` and `compaction` entries | Hidden and summarised rows, as in version 2 |
| Session key `telegram:123` | `agent:main:telegram:direct:123`, or `group` when the chat id is one |
| Images and documents inside messages | `media/` |
| `SOUL.md`, `IDENTITY.md` | `SOUL.md`; name and emoji go to `agent.json` |
| `USER.md`, `memory/MEMORY.md` | `memories/USER.md`, `memories/MEMORY.md`, split into entries |
| Entries beyond the size limit | `memories/daily/imported-<date>.md`, and the user is told how many |
| `memory/YYYY-MM-DD.md` | `memories/daily/` |
| `AGENTS.md`, `TOOLS.md` | `workspace/AGENTS.md`, with the tools as a section |
| Other files of the agent's workspace | `workspace/` |
| `skills/<name>/` | `skills/<name>/`, unless a bundled skill replaces it |
| `cron/jobs.json` | Routines, paused if their schedule cannot be read |

## What is not brought over

- OAuth connections and e-mail accounts of version 1: they could not be created in
  the app and none of their code worked.
- Automation rules, watchers and geofences: they could be created only by the agent
  and could not be seen or removed.
- Provider cookies and browser profiles.
- Everything the iOS virtual machine contained. It was removed with version 2; see the
  changelog.
