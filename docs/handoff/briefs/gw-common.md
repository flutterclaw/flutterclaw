# The gateway: common part of the briefs

Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it, progress notes included.

Package: /home/user/flutterclaw/packages/fc_gateway (pure Dart, dart:io). It lets existing clients use the agent on the phone. The core exists, is
committed and tested; read it before you write: lib/src/server/** (requests, route table, sockets with back-pressure), lib/src/auth/** (clients,
tickets, sign-in, setup codes, Caller), context.dart, live_connections.dart, gateway.dart, hermes/{auth_routes,replies,hermes_module}.dart.
What it exposes is the runtime: /home/user/flutterclaw/packages/fc_runtime/lib/src/api/*.dart (all of it is normative; reads are synchronous, events
arrive synchronously and in order, so a snapshot and a subscription in the same synchronous step miss nothing).

Five developers work in this package at the same time. Each owns the directories named in their brief (code and test). Do not edit files of others,
nor lib/src/server, lib/src/auth, context.dart, gateway.dart: if the core has a defect or lacks something, make the smallest additive change, say so
in your report, and keep all existing tests green.

## The goal, in the words of the person who ordered it
The phone must be "100 % compatible" and "recognized by the existing clients". A client must work as it does with the real server. So:
- The real servers decide. Order of truth: recorded traces and measured facts (hermes-lab.md, openclaw-lab.md), then the source code of the reference, then
  its schema, then the audit documents, then your memory. Look details up; never invent a field name, a code or an order.
- A feature the phone does not have is refused in exactly the way the reference refuses it, or its capability is not advertised. Never answer with success for
  something that did not happen. Never crash on input a client can send: every handler validates and answers.
- Truthful identity: name FlutterClaw, own version.
- Nothing is sent to a client that may not see it. `caller.principal` says who asks (canApprove, canAdminister). Secrets, tokens, absolute paths of the
  phone and stack traces never leave it. Errors never contain exception texts of Dart.
- Rows and events are built by pure functions from runtime values to JSON maps (easy to test), separate from connection code.

## Energy and memory
No timer while nobody is connected. One heartbeat timer for all connections of a protocol at most, as slow as the protocol allows. Text deltas are joined (first at once, then
every 50 to 100 ms) and encoded once for all subscribers of a session. Bounded buffers everywhere; a client that does not read is disconnected, never waited for.

## Testing
- An integrator is finishing `LocalRuntime.open(...)` in fc_runtime right now, with a helper in package:fc_runtime/testing.dart that opens a real runtime in a temporary directory with a
  scripted model. Watch /tmp/claude-0/s/995877524076/scratchpad/progress/integrate.md for "OPEN WORKS". Until then write encoders and unit tests; from then on test against the real runtime.
  Do not build a big fake runtime.
- `test/support/` is shared: `raw_http.dart`, `fake_runtime.dart`. Add files of your own with your key in the name.
- Unit tests, plus tests that replay what real clients send. End-to-end runs with the real clients follow in a later step by somebody else, but use the labs if you want to
  compare: start your own server in a scratch script on a free port; two reviewers use the lab servers on 9120/9121/8642/8643/18789/18790 now, so do not start, stop or reset those labs.
  Reading traces and running a real client against YOUR port is fine.
- Finish with dart format, `dart analyze --fatal-infos` on the package ("No issues found!") and the complete test suite of the package.
