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

## Your part: Telegram and Signal
Files: /home/user/flutterclaw/packages/fc_channels/lib/src/telegram/**, /home/user/flutterclaw/packages/fc_channels/lib/src/signal/**, /home/user/flutterclaw/packages/fc_channels/test/telegram/**, /home/user/flutterclaw/packages/fc_channels/test/signal/**. Export
TelegramChannel (lib/src/telegram/telegram_channel.dart) and SignalChannel (lib/src/signal/signal_channel.dart), both ChannelKind with a const constructor. Do not edit other files; report what
you need from the contract.

Telegram, current Bot API (check https://core.telegram.org/bots/api and its changelog):
- Long polling with getUpdates (50 s, allowed_updates as a JSON array). The offset advances past an update only after link.receive
  completed for it, is remembered durably, and an update that is filtered or not understood is confirmed as well, so nothing is ever fetched twice in a loop. Hand
  over the updates of a batch without waiting for each other. Cancelling ends the request in flight at once. 401 and 404 need the owner, 409
  means another program uses the token or a webhook is set (offer what to do), 429 respects retry_after.
- Text, captions, photos (largest useful size), documents, voice, audio, video, stickers (as their emoji), locations and contacts as text, albums,
  replies, topics (message_thread_id, also in private chats), callback queries (answered at once), stopped_message_generation if it exists as documented,
  forwarded messages marked as such. Groups: mention of the bot by @username or text_mention entity, reply to the bot, or command addressed to
  it; entity offsets are UTF-16 units. supergroup migration (migrate_to_chat_id).
- Sending: Markdown to what Telegram supports today. Decide between rich messages and entities by reading the documentation; the result must never fail because of
  odd Markdown: build entities yourself instead of a parse_mode, split at 4096 UTF-16 units without breaking entities, surrogate pairs, code blocks or
  words, and fall back only on a documented capability error, never on 429 or a timeout. reply_parameters, link previews, silent messages, media
  with captions, voice notes only for OGG/Opus, MP3 and M4A. Drafts for previews in private chats if the documentation confirms them; edits in groups.
- setMyCommands from link.commands (names with underscores), sendChatAction, inline keyboards.
- The token is part of the URL: it must never reach a log, an exception or a ChannelProblem.
Signal, through signal-cli-rest-api (https://github.com/bbernhard/signal-cli-rest-api): fields url and number; mode from GET /v1/about; WebSocket on
/v1/receive/{number} for the json-rpc modes, otherwise requests with a timeout of 30 s; groups, quotes, mentions, attachments in both
directions, note to self (the owner writing to themselves from another device, a natural way to use the agent when the number is their
own), typing, styled text; every HTTP error is an outcome.

Test against local fake servers written in the tests (HttpServer on loopback; make the base URL a constructor parameter that defaults
to the real service). Convert the findings about Telegram and Signal of the audit into regression tests: no update handled twice, 409, 429, timeouts that may have arrived, restart
in the middle of a batch, cancel during a long poll.