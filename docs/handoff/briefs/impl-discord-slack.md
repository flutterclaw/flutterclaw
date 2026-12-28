Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. The machine is very busy: run only your own test files, with
"timeout -s KILL 120 dart test <your files>", and "dart analyze" on your own directories while others are writing.

Package: /home/user/flutterclaw/packages/fc_channels (pure Dart, may use dart:io). It is written by three developers at the same time.
The contract between the shared core and the adapters is /home/user/flutterclaw/packages/fc_channels/lib/src/adapter/{channel_event,channel_adapter,service_client}.dart:
read every doc comment, they are normative. The contract towards the runtime is
/home/user/flutterclaw/packages/fc_runtime/lib/src/api/{channel,runtime,prompt,session,interaction,principal,event,host,catalog}.dart.
What was wrong in version 1, with current API facts and links: /tmp/claude-0/s/995877524076/scratchpad/audit/fc-gateway-channels.md, lines 23-220 and 410-505.
References (read-only, both MIT): Hermes /home/user/nousresearch/hermes-agent/gateway/platforms (and its plugins directory for
telegram, discord, slack, signal: search for them), OpenClaw /home/user/openclaw/openclaw/extensions/{telegram,discord,slack,signal}.
Take their hard-won edge cases, not their structure.
The official API documentation is reachable through the proxy with curl; when documentation and a reference disagree, the
documentation of the service wins, and you say so in your report.

## Your part: Discord and Slack
Files: /home/user/flutterclaw/packages/fc_channels/lib/src/discord/**, /home/user/flutterclaw/packages/fc_channels/lib/src/slack/**, /home/user/flutterclaw/packages/fc_channels/test/discord/**, /home/user/flutterclaw/packages/fc_channels/test/slack/**. Export
DiscordChannel (lib/src/discord/discord_channel.dart) and SlackChannel (lib/src/slack/slack_channel.dart), both ChannelKind with a const constructor. Do not edit other files; report
what you need from the contract.

Discord, gateway and REST v10 (https://docs.discord.com/developers):
- Gateway over WebSocket: hello, first heartbeat with jitter, heartbeat acknowledgements (a missed one means a dead connection), identify or resume
  (session id, sequence and resume_gateway_url survive in memory, and across run() calls), op 1, op 7, op 9 with its flag the right way round, READY. Close codes by their documented
  meaning: bad token and disallowed intents need the owner, with the exact page where to fix it; never more than a handful of identifies per hour in a failure loop (respect
  session_start_limit of GET /gateway/bot). Smallest set of intents.
- Direct messages and guild channels, threads as conversations of their own, mentions of the bot (user and its managed role), replies, attachments with a refreshed URL,
  message content that is empty because the intent is missing (tell the owner). Application commands from link.commands with a global
  bulk overwrite only when the list changed; INTERACTION_CREATE for commands and buttons answered within 3 s (deferred), the interaction token used for the first
  answer while it is valid.
- Sending: split at 2000 characters without breaking code blocks or surrogate pairs, allowed_mentions that never ping @everyone, @here or roles, nonce with enforce_nonce so that a retry
  cannot send twice (which turns uncertain outcomes into deferred ones), rate limit buckets and global limits from the headers, files, message flags for silent messages, edits for
  previews, typing, buttons.
Slack, Socket Mode and Web API (https://docs.slack.dev):
- apps.connections.open with the app token, acknowledge each envelope only after link.receive completed but within Slack's 3 s (say how you solve a slow receive), refresh a connection by opening the new
  one before leaving the old one, too_many_websockets, link_disabled. Every Web API answer is checked for ok:false and mapped to an outcome by its error code (documented lists).
- app_mention, message events including file_share and thread_broadcast, no double handling of a mention that arrives as both events, message.im and mpim, threads as conversations (thread_ts), edits
  ignored, slash command with its arguments, block actions. Events are deduplicated by the core through the event id: choose one that is the same when Slack repeats it.
- Sending: Markdown through the block type or parameter the documentation recommends today, split at its limit, unfurls off, files with files.getUploadURLExternal and files.completeUploadExternal,
  previews through chat.update or the streaming methods if the documentation allows them for this kind of app (say which and why), rate limits with Retry-After, buttons.
- fields: bot token (xoxb) and app token (xapp), with help texts that say where to create them and which scopes and events the app needs. Provide the app manifest as
  a constant, so that the owner can create the Slack app in one step.
No token may ever reach a log, an exception or a ChannelProblem.

Test against local fake servers written in the tests (HttpServer and WebSocket on loopback; base URLs are constructor parameters that default to the real services). Convert the findings about Discord and Slack of
the audit into regression tests: op 9 false and true, op 7, op 1, missed acknowledgement, 4004 and 4014 stop, resume after a drop, connection refresh without losing an event, ok:false.