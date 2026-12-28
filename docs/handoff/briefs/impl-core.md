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

## Your part: the shared core
Files: /home/user/flutterclaw/packages/fc_channels/lib/src/core/**, /home/user/flutterclaw/packages/fc_channels/lib/fc_channels.dart, /home/user/flutterclaw/packages/fc_channels/lib/testing.dart (a FakeChannel kind and adapter that tests
of other packages can use), /home/user/flutterclaw/packages/fc_channels/test/core/**, tests of ServiceClient in /home/user/flutterclaw/packages/fc_channels/test/adapter/**. You may make small additive changes to
lib/src/adapter/** (tell in your report). The adapters live in lib/src/{telegram,signal,discord,slack}/ and export one class each:
TelegramChannel, SignalChannel, DiscordChannel, SlackChannel implements ChannelKind, with a const constructor, in
lib/src/<id>/<id>_channel.dart. Export them from the library once those files exist; do not write them.

Build LocalChannelHub implements ChannelHub, created with the ClawRuntime, the list of ChannelKinds, a ServiceClient, Clock and Random,
with start(), suspend(), resume(), sync({budget}) and close(). Pieces, each small and tested on its own:

1. Supervisor, one per enabled and configured channel. Runs the adapter, reports the ChannelView states, reconnects with
   ReconnectBackoff from fc_core: cap 15 s while the app is in the foreground, 5 min in the background, longer on battery saver; a
   service's retryAfter is respected; a connection counts as stable after 60 s. While the phone is offline
   (HostServices.status.isOnline) there is no attempt and NO TIMER: the change of status starts it. A problem that needs the owner
   stops it until settings change or the owner turns it on again. Start, stop and reconfigure are serialised; stopping waits until the
   adapter left nothing behind (bounded, then logged). suspend() closes all connections, resume() reopens them, sync() uses the
   adapters that can sync and gives up at the budget.
2. AccessPolicy: a pure function from event and settings to run | contextOnly | askOwner | drop. Fails closed: an unknown or missing value
   is the strictest one, an empty list means nobody. Settings under channels.<id>: enabled, agent (id, default agent when missing),
   dm_policy ask (default) | allowlist | off, allow_from [sender ids], owners [sender ids of the owner's own accounts, implicitly allowed and
   the only ones whose principal may approve], groups {<chat id>: {enabled, require_mention (default true), allow_from, agent}}. A group
   that is not listed is dropped; when the bot is addressed there for the first time, the owner gets one SenderRequest with isGroup. Bots,
   our own messages, and messages older than a limit after having been offline (default 24 h for direct chats, 1 h for groups) do not
   reach the agent. Ids of a sender match through aliases too. The policy runs before anything that costs data or tells the
   sender something: download, typing, reaction, reply.
3. Requests of unknown senders: stored in runtime.storage, at most 3 per channel, one short reply with a code per sender and day, expiry
   after 7 days, never logged. decide(allow) adds the sender to allow_from (or the group to groups) through ConfigService.patch and
   tells them they can write now; decide(deny) keeps them silent for 30 days.
4. Inbox: turns accepted events into prompts. Session through SessionService.ofKey with the key
   agent:<agent>:<channel>:direct|group:<chat id>[:thread:<thread id>] (chat ids lowercase only where the service ignores case).
   Principal: id "<channel>:<sender id>", surface directMessage or group, canApprove only for owners. The submission id is the
   event id, so a repeated event changes nothing, also after a restart; events that do not become prompts (commands, buttons) need a
   durable memory of their own of bounded size. receive() completes when the admission is on disk. Consecutive messages of the same
   sender that arrive within 600 ms, and the messages of an album, become one prompt (Telegram splits long pastes); no timer runs
   otherwise. Attachments go through MediaService after acceptance, with a size limit that is lower on metered networks; what was not
   downloaded is mentioned to the model. Quoted messages, sender name and channel go into PromptSubmission.context as untrusted facts,
   wrapped the way the runtime wraps untrusted text (look at fc_runtime/lib/src/tools/pipeline/untrusted.dart; if it is not exported, say so
   and write the minimal equivalent). contextOnly group messages: keep the last 20 per chat in memory, give them as context to the next
   prompt of that chat. Lines starting with a slash go to CommandService; its reply is delivered through DeliveryService.
   A StopRequested or "/stop" interrupts the running turn. deliver is set on every prompt, so the runtime sends the answer.
5. Presenter: shows what a running turn does in the chat it came from, by listening to runtime.events only while a channel turn runs:
   typing sign (at most 2 min, not while a preview is visible), preview of the text at the adapter's interval, a new preview after a tool
   round. When the runtime then calls ChannelHub.send for that chat, the preview becomes the first part of the answer; a preview
   without an answer is dropped. Setting channels.<id>.show_progress (default true). Never more than one request in flight per chat.
6. Questions: an ApprovalPrompt raised by an owner's own direct chat is asked there with buttons (Allow once, Always when offered, Deny) or, without
   buttons, as text answered by /approve and /deny; nobody else is ever shown it. A ClarifyPrompt is asked with buttons or numbered
   lines, and the next message of that sender in that chat answers it. Button values are unguessable, belong to one prompt and one sender.
   When the prompt is settled elsewhere the question is closed with the outcome.
7. send(): finds the adapter, never throws, and never turns an error into a success. canSend tells the truth.
8. configure(): validates the fields of the kind, calls verify, stores secrets with HostServices.secrets under channel_<id>_<key> and the
   settings with ConfigService.patch, and restarts the channel. A failed verification changes nothing.

Idle means idle: with every channel connected and no traffic, the core has no active timer. Write a test that fails otherwise (count timers with
a Zone). Test crash points: process death between receive and acknowledgement, between admission and answer.
Use FakeHost from fc_runtime/testing.dart. If LocalRuntime (fc_runtime/lib/src/runtime/ or similar) already exists when you need it, write one
end-to-end test with it and a scripted model; otherwise use a small fake ClawRuntime and say so.