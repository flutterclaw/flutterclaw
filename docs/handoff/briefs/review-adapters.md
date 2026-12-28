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

## Yours: the four adapters against the documentation of the services
Files: lib/src/{telegram,signal,discord,slack}/**, test/{telegram,signal,discord,slack}/**.
Open the official documentation for every method, field, limit, error and close code the code uses and compare: names, types, units (UTF-16 or bytes or code points), limits, which errors are permanent. Check that
every outcome of send is honest: a timeout after the request went out is uncertain unless a nonce makes repeating safe, a partial success is never "deferred". Fuzz the Markdown converters and splitters with random and nasty
input (nested and unclosed marks, code fences, tables, links with brackets, emoji with joiners, right-to-left text, 100,000 characters) and assert the invariants: nothing lost, limits kept, offsets valid, no split surrogate pair. Drive
connection handling with fakes that behave badly: close at every step, never answer, answer garbage, repeat events, deliver out of order. Search for tokens in every log record and exception.

Report on Telegram and Signal: The developer did not return a report. Read the code.

Report on Discord and Slack: The developer did not return a report. Read the code.