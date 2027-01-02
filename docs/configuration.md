# Configuration

At the end, you know where your data is and what every setting does.

## Change a setting

Most of what you want has a page of its own: **Connect**, **Messengers** and **Connectors** there, **Server** behind
**Advanced** there, **Settings**, **AI account**, and the page of an agent. For the rest, open **Settings**,
**Advanced**. Below **Server**, **Machines** and **Log**, what many people change stands on top and is called what it
does, such as **When agents ask you**; the others have the names that Hermes uses. One that also stands on another page
has the same name there, and a tap opens that page. The search finds all of them by the names below. A Hermes or OpenClaw
client that may **Change agents and settings** can change many of them too.

The look of the app, voice and notifications are not in this list. They have their own pages under **Settings**.

## Where everything is

The data is in the private storage of the app, and other apps cannot read it. The backup of your phone (iCloud, or
Google on Android) can hold a copy, but never of your keys. Android does that only if the backup is encrypted with
your screen lock, and leaves out pictures and recordings.

```text
<storage of the app>/flutterclaw/
  config.json                 settings, never keys
  state.db                    chats, routines, deliveries and usage
  gateway.db                  who got in, and the access keys
  whatsapp/                   the link to WhatsApp, which no backup holds
  media/                      pictures and files of messages, each stored once
  agents/<id>/                one folder for each agent
    agent.json                name, color, model and limits
    origins.json              which of its texts are known to be yours
    SOUL.md                   personality
    memories/MEMORY.md        notes of the agent
    memories/USER.md          what it knows about you
    skills/                   instructions for kinds of tasks
    workspace/                the only place its file tools reach
      AGENTS.md               standing instructions
      memory/                 older notes, such as those of version 1 for each day
      attachments/            files that came with messages, and pictures the agent made
      .trash/                 deleted files and earlier versions of changed ones, for 30 days
      .skills/                copies of skills, where commands find their scripts
```

Next to this folder the app keeps its own preferences, what you lend to machines, and what it has read from them.
Linux is in the storage of the app too.

Keys and tokens are never in these files. They are in the Keychain of iOS or the Keystore of Android and do not
move to a new phone, so sign in there again.

## Back up and erase

- **Settings**, **Storage and backup**, **Back up** makes one file with chats, agents, settings and files. Without
  a password it holds no keys. With one, everything is encrypted, and nobody can open it without the password.
  The link to WhatsApp stays out of it in any case: a second phone with the same keys would break both. Link again there.
- **Settings**, **Privacy**, **Delete everything** removes all of it from this phone.

## Settings

An empty default means that nothing is set; the text says what applies then.

**Advanced** shows the settings without a `<…>` in their name. The others belong to the pages of accounts,
messengers and services, which do not offer all of them. With `energy.mode` on `auto`, an Android phone stays
reachable once it has an agent and an account, a messenger, or is open to your network. `always` and
`energy.reliability` are for Android only.

<!-- settings:begin -->

| Setting | Default | Meaning |
|---|---|---|
| `model.default` |  | Used by agents without a model of their own. Written as provider/model. |
| `model.fallbacks` |  | Tried in this order when a model does not answer. Without a list, your other accounts take over. An empty list means that no other model ever answers. |
| `auxiliary.model` |  | Writes titles, summaries and reviews. Without one, the model of the agent does it. |
| `providers.<id>.name` |  | The name you see in lists. |
| `providers.<id>.base_url` |  | Where the server is, starting with https://. |
| `providers.<id>.wire` |  | The protocol the server speaks. Most of them speak openai_chat. One of `openai_chat`, `openai_responses`, `anthropic_messages`, `gemini`, `bedrock`. |
| `providers.<id>.context_window` |  | How many tokens the models of this server can read, if what the app found out is wrong. At least 1024. |
| `providers.<id>.region` |  | The AWS region, for Amazon Bedrock. |
| `providers.<id>.enabled` |  | On unless you turn it off, which keeps the settings and the key. |
| `agent.default` | `default` | Id of the agent that answers where no other one is chosen. |
| `agent.max_turns` | `120` | After this many calls the agent stops and says how far it got. It stops earlier when it only repeats itself. 1 to 500. |
| `agent.unattended_max_turns` | `120` | The same limit for routines and for helpers of an agent. 1 to 500. |
| `approvals.mode` | `manual` | manual asks you. smart lets a model allow what is harmless and asks you about the rest. off asks only before money is spent and about tools whose rule is ask. One of `manual`, `smart`, `off`. |
| `approvals.timeout` | `300` | When nobody answers for this many seconds, it counts as a no. 10 to 86400. |
| `approvals.tools.<name>` |  | By name of a tool or toolset, or by a pattern such as mcp-*. allow lets it run without asking, ask always asks, deny never lets it run. One of `allow`, `ask`, `deny`. |
| `approvals.deny` | empty | Shell commands that never run, whoever asks. * stands for any text, as in git push*. |
| `compression.enabled` | `true` | Replaces the older part by a summary before the chat gets too long for the model. You still see all of it. |
| `compression.threshold` | `0.5` | How full the context window of the model may get: 0.5 is half. 0.1 to 0.95. |
| `memory.memory_enabled` | `true` | Lets the agent keep notes in MEMORY.md and gives them to every new chat. |
| `memory.user_profile_enabled` | `true` | Lets the agent keep what it learns about you in USER.md and gives it to every new chat. |
| `memory.flush_min_turns` | `6` | When older messages are replaced by a summary, the agent first keeps what matters later in its memory, if at least this many of them are yours. 0 turns it off. |
| `memory.memory_char_limit` | `2200` | At most this many characters. They are sent with every message, so more of them cost more. 200 to 20000. |
| `memory.user_char_limit` | `1375` | At most this many characters. They are sent with every message, so more of them cost more. 200 to 20000. |
| `delegation.max_concurrent_children` | `2` | Helpers an agent starts for parts of a task. Further ones wait for their turn. 1 to 8. |
| `delegation.max_depth` | `3` | How many levels of helpers there can be. With 1, helpers start no others. All levels count as helpers at the same time. |
| `web.search_backend` | `auto` | auto, searxng, brave, tavily or duckduckgo. auto takes the first of them that is set up. Brave and Tavily need a key. |
| `web.search_fallback` | `false` | When Brave or Tavily is chosen and does not work, DuckDuckGo gets the search words instead. With auto it always does. Searches on your own server never go anywhere else. |
| `web.searxng_url` |  | Your own search server, if you have one. |
| `web.local_hosts` | empty | Names or addresses in your own network, such as nas.local or 192.168.1.20:8080. Agents open pages there and download files from there. All others in your network stay closed to them. |
| `stt.enabled` | `true` | When this is off, agents are told that there is a voice note they cannot hear. |
| `stt.provider` | `auto` | Id of an AI provider, such as openai, groq, mistral, gemini or openrouter. local uses only the speech recognition of the phone. auto takes the first connected account that can, and the phone after that. |
| `stt.language` | empty | Two letters, such as en. If it is empty, the language is detected. |
| `stt.<id>.model` |  | Which model of this AI provider turns recordings into text. Without it, a good one is chosen. |
| `image_gen.provider` | `auto` | Id of an AI provider: openai, gemini, openrouter or xai, or of a server you added. auto takes the first connected account that can. off never makes pictures. |
| `image_gen.model` |  | Which model of this AI provider makes pictures. Without it, a good one is chosen. Any server with the interface of OpenAI can make them once its model is named here. |
| `voice_call.provider` | `auto` | Id of an AI provider, such as gemini. auto uses the account of the agent, if it can hold calls. off never does: then the phone turns speech into text and reads answers aloud. |
| `voice_call.model` |  | Which model of this AI provider holds the calls. Without it, a good one is chosen. |
| `voice_call.voice` |  | Name of the voice, such as Kore. Without it, the AI provider chooses. |
| `skills.hub_url` | `https://clawhub.ai` | Where skills are searched for and installed from. |
| `cron.enabled` | `true` | When this is off no routine starts by itself. You can still start one by hand. |
| `cron.event_runs_per_day` | `50` | How often one routine that waits for something to happen may run in 24 hours. What happens after that waits. 1 to 1000. |
| `email_accounts.<id>.address` |  |  |
| `email_accounts.<id>.name` |  | What others see as the sender. |
| `email_accounts.<id>.imap.host` |  | The name of the server, such as mail.example.com. |
| `email_accounts.<id>.imap.port` |  | Usually 993. 1 to 65535. |
| `email_accounts.<id>.imap.security` |  | tls encrypts from the start. starttls begins without encryption and turns it on before anything else is said. One of `tls`, `starttls`. |
| `email_accounts.<id>.imap.user` |  | Only where it is not the email address. |
| `email_accounts.<id>.smtp.host` |  | The name of the server, such as mail.example.com. |
| `email_accounts.<id>.smtp.port` |  | Usually 465. 1 to 65535. |
| `email_accounts.<id>.smtp.security` |  | tls encrypts from the start. starttls begins without encryption and turns it on before anything else is said. One of `tls`, `starttls`. |
| `email_accounts.<id>.smtp.user` |  | Only where it is not the email address. |
| `mcp_servers.<id>.url` |  | Where the server is, starting with https://. |
| `mcp_servers.<id>.command` |  | Instead of an address: the program that is the server, such as npx. It runs in the Linux of the phone. Only the app on the phone adds or changes one. |
| `mcp_servers.<id>.args` |  | What follows the command. ${NAME} stands for one of its variables. |
| `mcp_servers.<id>.env.<name>` |  | Environment variables. ${NAME} stands for the value in the secure storage of the phone. |
| `mcp_servers.<id>.workspace` |  | Id of an agent. Without this setting the command sees no files of the agents. |
| `mcp_servers.<id>.title` |  | What the app and the agents call it. Without this setting it is the name of the entry. |
| `mcp_servers.<id>.enabled` |  | On unless you turn it off, which keeps the settings and the token. |
| `mcp_servers.<id>.agents` |  | Ids of agents. Without this setting all of them may use it, with an empty list none. |
| `channels.<id>.enabled` |  | Off until you turn it on. Turning it off keeps the settings and the token. |
| `channels.<id>.agent` |  | Id of the agent that answers. Without one, the default agent does. Empty after its agent was deleted: then nobody answers. |
| `channels.<id>.dm_policy` |  | ask lets you decide about each new sender and is the default. allowlist answers only the people listed here. open answers everybody, strangers with few tools and no memory. off answers nobody, not even you, except in your chat with yourself. One of `ask`, `allowlist`, `open`, `off`. |
| `channels.<id>.allow_from` |  | Ids of the people the agent answers in direct messages, besides you. |
| `channels.<id>.owners` |  | Ids of your accounts in this messenger. Only they can give permission from a chat. |
| `channels.<id>.groups.<chat id>.enabled` |  | Off until you turn it on. Turning it off keeps the settings. |
| `channels.<id>.groups.<chat id>.require_mention` |  | The agent answers only messages that mention it, reply to it or go on with it in a thread. On unless you turn it off. |
| `channels.<id>.groups.<chat id>.allow_from` |  | Ids of people in this group. Without this setting everybody in the group may write, with an empty list only you. |
| `channels.<id>.groups.<chat id>.agent` |  | Id of the agent for this group. Without one, the agent of the messenger answers. |
| `channels.<id>.show_progress` |  | Shows in the chat what the agent writes while it works, keeps it there, and marks your message when the agent takes it on. On unless you turn it off. |
| `channels.<id>.voice_replies` |  | Sends a voice message with the answer to a voice note, spoken by the voice of the phone. On unless you turn it off. |
| `gateway.enabled` | `true` | Lets Hermes and OpenClaw clients use this phone. |
| `gateway.lan` | `false` | Lets devices in the same network connect, which have to sign in first. What they send and read is not encrypted there. |
| `gateway.port` | `9120` | Where Hermes clients connect. 1024 to 65535. |
| `gateway.openclaw_port` | `18789` | OpenClaw apps try port 18789 by themselves. 1024 to 65535. |
| `gateway.allowed_hosts` | empty | Host names under which clients reach the phone, besides its addresses, its names at home such as phone.local or phone.lan, and *.ts.net. |
| `gateway.allowed_origins` | empty | Their addresses, such as https://chat.example.com. All other web pages are refused. |
| `gateway.peer_api` | `true` | Lets other programs give your agents tasks and talk to them as if they were a server of OpenAI. Each needs a key of its own. |
| `gateway.peer_api_port` | `8642` | Programs made for Hermes try port 8642 by themselves. 1024 to 65535. |
| `gateway.nodes.commands.allow` | empty | Names of OpenClaw such as camera.snap or screen.record. Agents can use them only if they are listed here. |
| `gateway.nodes.commands.deny` | empty | Names of OpenClaw. They are refused on every device. |
| `energy.mode` | `auto` | open: while the app is open. charging: also while the phone charges. always: all the time, on iOS until the system ends the app. auto: always once the phone has an agent and an account, otherwise open. |
| `energy.reliability` | `auto` | While they can be reached all the time, on Android only. auto: the phone stays awake while it charges, and on battery while WhatsApp, Discord, Slack or Signal is connected. Otherwise it looks at its connections every few minutes. maximum: it always stays awake, which needs much more battery. saving: it never stays awake for this, and answers can be late. |
| `energy.cheaper_model` | `true` | At 10 % and below, without a charger, a cheaper model of a connected account answers when nobody waits in the app, if it can do the same. |

<!-- settings:end -->

## Tools

The list of what agents can do is in [tools.md](tools.md). How long they may run without asking is under
`approvals` above.
