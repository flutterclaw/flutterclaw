Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md and /tmp/claude-0/s/995877524076/scratchpad/platform-app-brief.md first and follow them. Your key: e2e.

# Task: run the whole app for the first time
Until now every part was tested with stand-ins for its neighbors. You start the real app: real `main()`, real boot, real UI, the agent in its own isolate with its real database, gateway and tools, real sockets, and a scripted model. No phone and no emulator is available here (no KVM). Flutter runs on this machine as a Linux desktop app, though: GTK 3, clang, ninja, cmake and Xvfb are installed (`flutter precache --linux` once).

1. **A desk for the app** outside of the repository: /home/user/lab/desk. A script `sync.sh` copies the repository there (without build folders; again in seconds after a change), adds a Linux runner (`flutter create --platforms=linux .`), and gives the app what Linux does not have: a small implementation of the interfaces of fc_native and of the plugins that have no Linux part (secure storage in a file, permissions that a script answers, notices that are written to a log, camera, contacts and so on from a folder with samples). Prefer replacing at the platform interface or the Pigeon channel, so that lib/ runs unchanged; where lib/ makes that impossible, that is a finding. No `linux/` folder and no special case for Linux goes into the repository.
2. **A driver**: `integration_test` (in the repository if it can run on a phone too: `integration_test/app_test.dart`; only what is about this desk stays in the lab) that uses the app like a person: finds by text and semantics, types, taps, waits for what appears, takes a picture of each step at the size of an iPhone 17 Pro and of a Pixel 10 (both looks can be forced: see how test/support does it).
3. **Go through it**, first with the mock model (/home/user/lab/hermes/bin/mock_llm.py, port 18999, added in the app as "your own server"):
   - first start: Welcome → account → name, color, character → first chat; an answer that streams; a second message while it works; stop; a tool that must ask (allow once, deny); a picture; a long answer with code and a table;
   - a routine that runs by itself while the app is open, its result in the inbox;
   - the phone is found and used by others while the app runs: the real `hermes` command line and TUI of the lab against port 9120 of the desk with sign-in and approval on the phone, an OpenClaw client against port 18789 by setup code, both chatting with the agent while the same chat is open in the app: both sides show the same;
   - a real Hermes server of the lab (other port) and a real OpenClaw gateway of the lab added as machines in the app: sign in, open chats, send, approve, lend the phone (calendar sample), use it from there;
   - close the window and open it again; kill the process in the middle of a turn and start it again: what does the user see?
   - version 1 data (samples as in packages/fc_runtime/test/migration) in the documents folder before the first start of version 2;
   - no network, wrong key, account without credit, the port is taken.
   - dark, large text, German-length words (pseudo-locale: letters doubled), right-to-left.
4. **Repair** what does not work, wherever it is, with a regression test in the right package. Others work in the tree at the same time: small edits, re-read before you edit; if a colleague is on that file right now, send the finding in your report instead.
   Boot has a test of the whole app in one process (test/boot/whole_app_test.dart with test/boot/user.dart and model_server.dart): read it first, it knows many of the traps, and its helpers can be used.
5. Leave the desk in a state in which others can use it: /home/user/lab/desk/README.md with the commands (start, driver, pictures, logs), and the pictures in /home/user/lab/desk/shots with names that say the step.

Report: which steps work and which do not, each defect with cause and what you did, what this desk cannot prove about a real phone.
