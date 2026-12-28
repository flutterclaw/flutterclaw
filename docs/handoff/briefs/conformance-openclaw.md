Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. Your key: conf_openclaw.

# Task: prove the compatibility with OpenClaw, and fix what is missing
People who come from OpenClaw keep their clients: the Control UI, the TUI, the command line and the apps talk to the phone, and the phone is a client and a node of an OpenClaw gateway. You prove it with the REAL programs, end to end, on the final code.

Sources: docs/architecture/{openclaw,security}.md, /tmp/claude-0/s/995877524076/scratchpad/audit/{openclaw-wire,openclaw-node,openclaw-lab}.md, /home/user/openclaw/openclaw (read-only, 2026.12.21, protocol 4), the lab /home/user/lab/openclaw/scripts (mock model 18998, port 18789; `run.sh`, `client.sh`, `tui-drive.py`, `control-ui.mjs`, `phone.mjs`), `packages/fc_daemon/bin/flutterclaw.dart`.
Only lab tokens, only the mock model.

1. **Real clients against our daemon**, each as a script that can be repeated in packages/fc_daemon/conformance/openclaw/ with a short README: Control UI in Chromium (served by whoever runs it; allowed origins), TUI, CLI (`openclaw agent`, `sessions`, `cron`, `nodes`, `config get`, `status`, `health`), a node made of the official code as far as it runs without a phone (or `phone.mjs`), pairing with request and with setup code/QR.
   For each: list, history, new chat, streaming, tools with approval (once, always, deny), abort, a second client at the same time, reset, compaction, model change, cron jobs, skills, agents and `main` as alias of the default agent, reconnect after a restart of the phone (1012) and after ten minutes, pictures. Look at screenshots of the Control UI: nothing broken, empty or untrue.
   Known question: a reply that repeats text already shown is sent again in the final `chat` event; it must show once in the Control UI and the TUI.
2. **Our client and node against the real gateway**: `packages/fc_openclaw/live`, and the same through `packages/fc_client` (`OpenClawMachine`) and `packages/fc_phone` (node with every command the phone offers; a real agent of the gateway uses the camera, the calendar and `system.run` through the exec tool, which may need `system.run.prepare`).
3. **What a client asks and we refuse**: log it, decide with the source of the client what the user sees, implement what matters.
4. **Older versions**: which clients of the last months speak protocol 3 or 4? What do they see? Say it in the document.
5. Fill the block between `<!-- conformance:begin -->` and `<!-- conformance:end -->` in docs/architecture/openclaw.md: clients and features with result, version, date, and an honest list of what does not work and why.
You own packages/fc_gateway/lib/src/openclaw/** with tests, packages/fc_openclaw/**, packages/fc_daemon/conformance/openclaw/**, docs/architecture/openclaw.md. Other defects: into the report with file, line and a failing test.
- Known: when a device waits for approval, the TUI and the Control UI tell the user to run `openclaw devices approve <id>`, although the phone approves. Which texts of ours do they show (error details, hints, close reason)? If one is shown, it must say "Approve it on the phone". docs/connect.md holds the commands that users are told: every one of them must work.

## How to work next to the others
- Run our side from the snapshot workspace /home/user/lab/snap (a complete state of all packages that compiles), not from the shared tree, which is half edited at times. When you repaired something in the shared tree, copy the package with `/tmp/claude-0/s/995877524076/scratchpad/state/snap.sh <package>` once that package analyzes clean there. The other conformance tester (hermes) uses the same snapshot: copy only packages you changed, and give every process you start its own home, ports and TMPDIR.
- A colleague (key owner_texts) moves sentences for people in fc_gateway and fc_channels into `Phrases`; one (key client-chat) still works in packages/fc_client/lib/src/hermes/chat and may make small edits in packages/fc_hermes; one (key leftovers_runtime) finishes fc_runtime. Re-read a file right before you edit it, keep edits small, keep the shared tree compiling.
- Every script you leave must be able to run again on the final code with one command; the coordinator will run them again before the release.
- Work in the order of what people use most, note each result at once in the progress file, and fix as you go: a defect that is found and not repaired is only half the work.
- Start with a complete list of scenarios (client × feature) in the progress file, and tick them off with the date and the result. A scenario that you could not run stays in the list with the reason.

