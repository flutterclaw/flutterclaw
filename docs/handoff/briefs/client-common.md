Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. The machine is very busy: run only your own test files, with
"timeout -s KILL 120 dart test <your files>", and "dart analyze" on your own directories while others are writing.

# fc_client: what the screens of the app work with
Package: /home/user/flutterclaw/packages/fc_client (pure Dart, no Flutter, dart:io allowed). Four developers write it at the same time.

The contract towards the app is lib/src/api/**: read all of it, the doc comments are normative. The contract among the four of you is lib/src/ports/**.
Both compile now. You may make small additive changes to them when something is missing or wrong (say so in your report, and keep the others compiling); ask yourself first whether the
screen really needs it. The design the screens follow: /home/user/flutterclaw/docs/architecture/design.md, sections "Structure", "The chat", "Approvals", "Questions", "Connections", "First start".

Who does what:
| Key | Files | Work |
|---|---|---|
| client-chat | lib/src/hermes/chat/**, lib/src/timeline/** | An open chat on a Hermes server: the timeline and everything one can do in it |
| client-hermes | lib/src/hermes/** except chat/ | HermesMachine: connection, lists, agents, models, routines, skills, requests of all chats, sign-in, examination |
| client-openclaw | lib/src/openclaw/** | OpenClawMachine with all of that for OpenClaw |
| client-fleet | lib/src/{store,outbox,fleet,finder}/** | ClientMemory and Outbox on sqlite, the Fleet, finding out what is at an address |
Tests go to test/<same directory>/. Export public classes from lib/fc_client.dart (append only your lines). Nobody edits the files of somebody else.

Two protocol packages do the wire work and are finished (they are being reviewed at this moment, small changes are possible): package:fc_hermes and
package:fc_openclaw. Read their public classes before you write anything they already do. Do not edit them; if something is missing or wrong there, work around it in one clearly named place and report it.
Truth about the servers: /tmp/claude-0/s/995877524076/scratchpad/audit/{hermes-wire,hermes-lab,hermes-lab-catalog,openclaw-wire,openclaw-lab}.md, and the sources in /home/user/nousresearch/hermes-agent and /home/user/openclaw/openclaw (read-only).
How the best apps behave: audit/client-ux-refs.md, sections 3 to 6.

## Rules that decide about the quality
- The phone's own agent is a Hermes server too, reached through a socket in memory. There is one implementation for both, and it must be good enough for the best experience on the phone.
- This code runs in the isolate that draws the screen. Nothing may block it for more than 4 ms: small pages, no work per token but appending it, no copying of a whole conversation for a change at its end. JSON of more than 32 KB is
  decoded away from it if the protocol package does not do that yet (report it).
- Events that change nothing visible cause no change of a Live value. During a streamed answer the timeline changes only when an item appears, changes its state or ends. Unchanged items stay identical objects. Test this by counting.
- Nothing is polled. No timer runs while nothing happens. What nobody listens to is not loaded and not subscribed.
- Ids of items are stable across: writing a message, its confirmation, the end of a turn, a reconnection, loading the chat again, and a restart of the app. The screen depends on it for scroll position and animation.
- An error is a Trouble with the kind that leads to the right remedy. Its detail never contains a key, a token or a URL with credentials. Never swallow an error without a log line; never log contents of messages.
- Every answer to a request may arrive after the chat, the machine or the app has moved on. Every await is a place where the connection can be gone.
- Old servers: Hermes servers that do not speak the canonical protocol yet and OpenClaw gateways of protocol 3 work as far as the protocol package supports them; abilities say what is missing.

## Tests
Against fakes that speak the protocol (package:fc_hermes and fc_openclaw have test servers in their test/ directories that you can learn from, or copy if small), with recorded traffic where it exists (audit/hermes-lab-catalog.md,
/home/user/lab/hermes/traces, /home/user/lab/openclaw). For Hermes there is a better one: the gateway of this app itself (packages/fc_gateway with TestRuntime of fc_runtime) is being finished right now by others; when its Hermes module works, one
end-to-end test in packages/fc_client/test/e2e can use it as a dev_dependency. Do not wait for it. The real servers in /home/user/lab are in use by reviewers: do not start, stop or reset them.
Do not run any git command that writes. Awaiting StreamController.close() without a listener never completes: use unawaited.

## Added while you were working (04:58 UTC)
lib/src/ports/loans.dart and MachineContext.loans: what this phone lends to a machine (implemented by packages/fc_phone). The machine does the talking:
- client-hermes: while connected and Loans.toHermes(id) is not null, run a DeviceAccessClient with its sharing, capabilities and journal (share and withdraw on Loans.changes, claimNow when the app comes to the foreground), and hand loan.shell to the HermesConnection as `device`. Work for the machine counts as isBusy.
- client-openclaw: while Loans.toOpenClaw(id) is not null, keep a second connection with role node (OpenClawNode with the loan's handlers) beside the operator, with the same device identity; its approval on the server is a state the user has to see (Trouble or an ask of the machine). Commands in progress count as isBusy.
