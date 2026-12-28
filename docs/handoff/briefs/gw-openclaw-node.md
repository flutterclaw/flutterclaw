# OpenClaw protocol: nodes, lists and settings, HTTP. YOUR KEY: gwn
You own: lib/src/openclaw/node/**, lib/src/openclaw/methods/catalog*.dart (and further files you add there with the prefix catalog_), lib/src/openclaw/http.dart, test/openclaw/node/**, test/openclaw/catalog/**.
A colleague ("gwo") publishes the connection and the method table; see /tmp/claude-0/s/995877524076/scratchpad/progress/gwo.md for "TABLE READY". Read first, meanwhile.

Read: audit/openclaw-node.md 0 to 9, 13 and 16; audit/openclaw-wire.md 8, 11, 12, 13 and Appendix B (the verdict for every method); audit/openclaw-lab.md 4, 5.5, 5.7, 6, 7; traces 05, 06, 08, 10 and clients in /home/user/lab/openclaw/traces.

1. Devices that connect with role node (the official mobile apps after a setup code, `openclaw node run`): registration, second approval of their commands, command policy, node.list/describe/rename/invoke/pending.*, node.event, node.invoke.request and result with time limits and idempotency, presence. What nodes offer becomes usable for the agent as one runtime tool
   (`ToolService.register`), named as the reference names it (look it up), with risk and approval per command, offered only while a node is connected.
2. Methods for lists and settings: health, status, models.list and auth status, agents.*, config.get/schema/patch/apply within the runtime's own keys (translate where a client needs OpenClaw's names, refuse what does not exist), cron.*, skills.*, tools.catalog/effective, commands.list, channels.status, usage.*, system-presence, last-heartbeat, logs.tail, talk/tts/voicewake answers, users.prefs,
   update.*, doctor…: a true answer, the neutral answer the reference gives when a feature is off, or the exact refusal. Start with what the clients call at start (openclaw-lab.md §7 and the client traces). A table in test/openclaw/catalog states the decision for EVERY method in Appendix B and a test checks it. Scopes are enforced by the table.
3. HTTP on this port: /health, /healthz, /ready, /readyz as the reference; a small page at / that says what this is (reuse landingPage of the Hermes sign-in pages); everything else 404. /tools/invoke stays closed.
Tests as usual, plus our own node client in fc_openclaw (dev dependency) connected to your host over a real socket.
