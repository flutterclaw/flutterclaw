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

You are an adversarial reviewer. The developers are gone; you own the files named below and fix what you find, with a regression test for each
defect. Do not trust reports or comments: prove. Try to make it lose a message, answer twice, answer the wrong person, let a stranger in, leak a token, drain the
battery, hang, or crash. Then read all the code once more as a maintainer: remove duplication, dead code, needless abstractions, comments that say
nothing. Finish with a clean "dart format", "dart analyze --fatal-infos" and "dart test" of the WHOLE package and report their exact results.

## Yours: the core and how everything fits together
Files: lib/src/core/**, lib/src/adapter/**, lib/fc_channels.dart, lib/testing.dart, test/core/**, test/adapter/**.
Look hard at: the access policy against every kind of chat and malformed settings; the group rules; what an unknown sender can cause (downloads, notifications, replies, storage growth); approval
buttons used by somebody else, twice, late or forged; order and joining of messages; crash points (kill between any two awaits, reopen, and compare what the user sees); the preview that becomes the
answer when the turn failed, was stopped, produced several messages, or ran after another one; reconnect behaviour with a fake clock over a day offline and online, foreground and background; suspend and resume in every
state; configure while connecting; close() during everything; timers left while idle. If LocalRuntime exists in fc_runtime, write end-to-end tests with it (FakeHost, scripted model from fc_llm/testing.dart) with a fake
Telegram server: message to answer, command, approval, restart in the middle.

Report of the developer of the core: The developer did not return a report. Read the code.