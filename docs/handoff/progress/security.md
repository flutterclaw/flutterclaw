# security — attack the whole app.  Lab: scratchpad/security/lab.py (netns phone=192.168.1.20, remote=.66-.71;
# daemon = conf_hermes bundle). a1/a2 (auth), a3 (sockets) run against the REAL headless daemon. No code committed.
# NB: docs/architecture/security.md + runtime.md were committed by coordinator at 20:35 (<10 min) → I did NOT edit
#     them; the two doc changes below are handed to the coordinator as exact text.

## PRINCIPALS / POLICY TABLE
- surface_policy.dart matches the security.md table exactly (read by hand, exhaustive switch). HOLDS.
- OwnerOnly (session_search) / UsesOwnerAccount (mcp) enforced in tool_policy. group=only groupTools. subagent can't
  delegate (delegate_task surfaces exclude subagent). HOLDS.

## CHANNELS / UNTRUSTED TEXT / INJECTION PERSISTENCE
- "Injection must not outlive its conversation": memory/skill/cron/write_file(AGENTS.md)/patch/terminal all re-ask when
  stranger text is in the turn; routine that read strangers cannot change what stays (PromptSettledBy.policy). HOLDS,
  proven: `dart test test/tools/policy/standing_text_test.dart` = 21 passed.
- neutralizeMarkers/wrapUntrusted neutralise fake markers + hidden chars; withVisibleControls writes out control chars in
  cards. HOLDS (read).

## GATEWAY (proven vs real daemon, a1/a2)
- Sign-in required everywhere incl loopback; no off switch; app UI in-memory only. HOLDS.
- DNS-rebinding/Host: foreign/unknown Host -> 400; no Host -> 400. Dotless/.local/.ts.net/literal allowed BY DESIGN
  (cannot be pointed at phone). HOLDS.
- Origin: foreign -> 403 (http + WS upgrade); loopback other-port -> 403; null & non-http schemes allowed (need
  credential). HOLDS.
- PKCE sign-in: wrong verifier/burnt code -> 400; code single-use; prefetch Sec-Purpose -> 503. HOLDS.
- WS ticket: one-time + 30s; replay -> 403; evil Origin on upgrade -> 403. HOLDS.
- refresh rotation + replay-detection; logout closes WS at once (4401); api-server key gates /v1 & /health/detailed;
  /health public. HOLDS.
- Attempt limiter delays bad creds (12 fails ~16s) but valid cred never delayed (0.0s); never 429. HOLDS.
- Secrets: fcgw_/fcat_/fcrt_ NOT on disk or in stderr; redactSecrets covers fc(gw|at|rt)_, xai-, jwt, many vendors. HOLDS.
- Mobile interfaces excluded; binds per-address; IPv6 public-reachability caution. HOLDS (read network.dart).

## SSRF / NETWORK EGRESS
- http_request/web_extract: SafeHttp resolves then connects to the CHECKED ip, re-checks each redirect, strips creds
  cross-origin, refuses private/link-local/metadata. HOLDS (read safe_http.dart).
- Browser tool: all page/frame/redirect/script/ws traffic via loopback WebGate proxy that checks at connect; WebRTC
  stripped; private hosts refused. HOLDS (read web_gate.dart/web_view.dart).
- **FINDING-1 (medium): media.play_url is NOT covered by the SSRF guarantee.** The native player gets the raw hostname
  and does its own fetching: (a) it follows 3xx redirects into private/metadata ranges, (b) it re-resolves the name so a
  host that checked public can rebind to a LAN ip (TOCTOU). Initial host IS pre-checked (WebAddresses.refusalOf), and the
  tool is outbound+ownerOnly (owner approves the INITIAL url). Worst case: BLIND SSRF to the home network / cloud
  metadata (no body returned to the model; it only tries to decode audio). Makes security.md's blanket "requests made by
  tools go through one client … also after redirects" FALSE. Fix is native (route the stream through WebGate, or disable
  redirects + pin the checked ip) → documented, not patched. (open-issue:312)

## FILE TOOLS / SANDBOX
- Path confinement resolves symlinks, re-checks around access, documents residual dir-swap TOCTOU. HOLDS.
- PRoot sandbox: SandboxBoundaryTest (Kotlin, real proot) is strong: mounts refused, hard-link/rename/symlink of app
  files blocked, new syscalls ENOSYS, workspace-became-link refused. BUT PRoot is ptrace-based and the guest runs as the
  app's uid → **DOC GAP**: no architecture doc states the sandbox is a containment convenience, not a security boundary,
  and that a same-uid guest could reach app memory/other app processes (ptrace / /proc/pid/mem) absent PR_SET_DUMPABLE(0)
  on the app's own processes. syscall_filter sets NO_NEW_PRIVS+seccomp but not DUMPABLE; that would harden the APP
  processes, not the guest. fc_native is being edited by native2 → NOT touched; documented for coordinator. (open 303)

## DoS / EXHAUSTION (a3, proven)
- 96 global / 48 per-address conn cap enforced. Memory bounded under slow-loris + dripping bodies (rss ~130MB). HOLDS.
- **FINDING-2 (low-med): loopback not reserved.** With gateway.lan ON, a LAN attacker from 2 source IPs fills all 96
  slots with dripping bodies (1 byte/20s evades the 30s body-pause timeout; actively-dripping conns aren't "idle" so the
  125s reaper leaves them) and starves NEW loopback/local-client connections for the flood's duration. App UI unaffected
  (in-memory). Recoverable. Proposal: reserve headroom for loopback+isOwn in Gate._onSocket (cap remote at
  _maxConnections - reserve). Not patched: low severity, LAN-only, deterministic test needs faked remote addr. (energy/sec)
- **FINDING-3 (low): owner sign-in flood.** 8 global pending sign-in requests (3/addr) from LAN make the owner's own
  new-client sign-in return 503 until cleared on the phone. Bounded, visible (bogus requests ring the phone). Doc already
  says "few are allowed". Residual risk only.

## SECRETS / MISC
- No model tool reads gateway settings / adds MCP / approves; approvals can only be answered by app/client/owner.
  Screen-control: while a turn operates the screen, approvals from directMessage + any on-phone surface are refused
  (isOnlyForApp + _canBeOperated), remote machines + the app still allow. HOLDS, tested (interactions_test).
  Residual: an agent operating the screen of a *signed-in admin web client on the phone* could change approval SETTINGS
  there (not an approval answer) — doc's "model cannot change permissions" is aspirational for that vector. (open 343)

## DELIVERABLE DOC EDITS (for coordinator — security.md + runtime.md are hot, hand off):
1. security.md SSRF para: after "Local servers the user configured are the exception." add a sentence that the media
   player (play_url) is the exception: its host is checked first, but the player follows redirects and re-resolves the
   name itself, so play_url must be treated as able to reach the local network; the user keeps the LAN safe by not
   approving play_url for hosts they do not trust.
2. security.md + runtime.md sandbox: add that the Linux sandbox isolates the file view, hides new syscalls and carries no
   secrets, but is NOT a wall against a determined program: it runs as the app's own user, so the protections that matter
   are the command floor (never root-delete/format/fork-bomb/block-device, every mode), approval of risky commands, and
   re-asking after untrusted text — not PRoot itself.

# SECOND HALF (20:44 on; ten-minute rule lifted, repairs are mine)
CORRECTION of the first half: strangers on the Wi-Fi made the daemon grow 22 -> 132 MB before signing in (96 connections x 1 MB of headers): the claim "limited before it signed in" did NOT hold for memory.
CORRECTION: a page in a browser of the same phone/computer CAN reach the gateway: <img src=http://127.0.0.1:9120/auth/native/authorize?...> rang the phone (302, a1.py), and "Origin: null" (sandboxed frame) is let through. Being repaired.
READY 20:46 packages/fc_phone/lib/src/tools/{web/sound_sources.dart,everyday/media_tool.dart,device_tools.dart} packages/fc_phone/lib/fc_phone.dart packages/fc_phone/test/tools packages/fc_runtime/lib/fc_runtime.dart (F1 play_url follows redirects and playlists with checks)
READY 20:50 packages/fc_gateway/lib/src/server packages/fc_gateway/lib/src/auth/authenticator.dart packages/fc_gateway/test/server/crowd_test.dart (F2: places of this phone, strangers make room, headers and duration of bodies limited)
READY 21:06 packages/fc_gateway/lib/src/auth/sign_in.dart packages/fc_gateway/lib/src/hermes/auth_routes.dart packages/fc_gateway/test/auth/sign_in_test.dart packages/fc_gateway/test/gateway_test.dart lib/host/notices/need_notices.dart lib/host/notices/notice_center.dart test/host/notices_test.dart (F3: refused sign-ins count for 5 minutes, own room for this phone, pictures and frames of web pages do not ring, one sound in 2 minutes for strangers)
READY 21:06 packages/fc_core/lib packages/fc_core/test/message_meter_test.dart packages/fc_gateway/lib/src/server/gateway_socket.dart packages/fc_gateway/test/server/http_listener_test.dart packages/fc_gateway/test/support/ipv6_loopback.dart (socket_wrapper.dart moved from fc_gateway to fc_core; a WebSocket message in many frames had no limit on both sides)
READY 21:06 packages/fc_phone/lib/src/consent/{card_pace,lending_gate}.dart packages/fc_phone/test/lending/lending_gate_test.dart (d: 8 cards of a machine without a yes, then none for 10 minutes)
READY 21:06 packages/fc_runtime/lib/src/mcp packages/fc_runtime/test/mcp/mcp_test.dart (e: JSON-RPC errors -326xx of an MCP server reached the model as our own words and did not mark the turn)
READY 21:07 packages/fc_runtime/lib/src/services/skills/local_skills.dart packages/fc_runtime/test/services/skills/local_skills_test.dart (e: a skill of another publisher could take the place of an installed one through its name)
READY 21:13 packages/fc_runtime/lib/src/api/runtime.dart packages/fc_runtime/lib/src/engine/interactions.dart packages/fc_runtime/lib/src/services/commands/local_commands.dart packages/fc_runtime/test/{services/support/fake_engine,tools/support/fake_parts}.dart packages/fc_gateway/lib/src/hermes/{wire/method_table,rest/rest_context,rest/model_routes}.dart packages/fc_gateway/lib/src/openclaw/{methods/method_table,wire/connection}.dart packages/fc_gateway/test/operated_screen_test.dart packages/fc_phone/lib/src/tools/web/browser_{deed_tools,steps}.dart packages/fc_phone/test/tools/web/browser_cards_test.dart (F5: no administration from this phone while the screen is operated; messengers in the browser ask every time)
READY 21:17 packages/fc_runtime/lib/src/tools/registry.dart packages/fc_runtime/lib/src/services/commands/slash_command.dart packages/fc_gateway/test/operated_screen_test.dart (F5, two more places: /skills install and permissions of routines)
READY 21:17 packages/fc_core/lib/src/redact.dart packages/fc_core/test/redact_test.dart packages/fc_daemon/lib/src/isolate/node_isolate.dart packages/fc_daemon/bin/flutterclaw.dart packages/fc_runtime/test/kernel/error_outline_test.dart (log: SqliteException and FormatException repeated chat text; belongs together with lib/app/services/log_book.dart + test, whose Flutter test still waits for a slot)
READY 21:20 lib/app/services/log_book.dart test/app/services/log_book_test.dart lib/features/talk/talk_page.dart test/features/talk/talk_page_test.dart (log repeats nothing that was said; a conversation by voice no longer goes on in front of the locked app)
READY 21:20 lib/words/parts/settings.arb + lib/words generated (backup without a password: everybody can read the chats), docs/architecture/security.md docs/architecture/runtime.md docs/privacy.md
NOTE lock_cover_test.dart "news are not read aloud behind the door" fails at line 308 (state 21:13, applock is working on it; no change of mine there)

## Verdicts at the end (21:28); security.md is written to match them
- Gateway limits: HOLD now. Rebuilt daemon in the netns: two addresses with 120 connections, the client of this phone gets 200 at once; 900 KB of headers each: 22 -> 35 MB (before 132); a dripping body ends after 67 s with 408.
- "A web page cannot reach the gateway": did not hold for the sign-in page. A picture from another site gets 403 now and does not ring (a1.py). Over plain HTTP from another machine browsers do not say what a request is for: remains, 3 in 5 minutes.
- Limits of messages: did NOT hold for WebSocket messages in many frames, both directions. Repaired.
- Lending: gate holds; the text was not exact (defaults, shell). Flood of cards repaired. Hermes shell and machines without encryption: remaining risks, written down.
- MCP: names, fingerprint, tokens, redirects hold; errors -326xx did not count as text of others. Repaired. readOnlyHint is believed: written down.
- Skills: paths, links, bombs hold; another publisher could replace a skill by its name. Repaired.
- Providers: no redirect with the key, key not in error texts: holds (secrets_test).
- Other apps: exported components, key of our intents, content addresses, PendingIntents hold by reading; not tried on a device. Overlays on Android 8 to 11 and the clipboard: written down.
- Logs: "nothing that was said" did NOT hold for SqliteException and FormatException. Repaired.
- Lock: a conversation by voice went on in front of the locked app. Repaired.
- PRoot patch: not tried, see the report.

## Own addresses (job 3)
21:53 rule built in fc_runtime (tools/addresses/*, tools/policy/{own_request_rule,stranger_text,command_floor}.dart, store/transcript_store.dart); analyzer clean, old policy/web/pipeline tests green. Next: fc_phone, tests, app, words, docs.
22:11 fc_runtime tests written and green (own_addresses, given_addresses, web_address, runtime/own_addresses); 5000 messages/20 MB: 35-400 ms the first time a site is asked about, <1 ms later
01:10 docs written (security.md, tools.md, routines.md, runtime.md); messenger test green; proof in a scratch copy: without the rule 70+ of the new tests fail (runtime), 3 of 5 (phone), 2 of 2 (channels). Waiting for heavy: may_test, own_address_card_test.
READY 01:18 packages/fc_runtime/lib/src/tools/addresses/ (7 new files), packages/fc_runtime/lib/src/tools/net/host_name.dart, packages/fc_runtime/lib/src/tools/policy/{own_request_rule,stranger_text,command_floor}.dart, packages/fc_runtime/lib/src/store/transcript_store.dart; my lines in api/{host,tool}.dart, store/state_store.dart, mcp/mcp_tool.dart, tools/{host_tool,registry,tool_traits}.dart, tools/net/safe_http.dart, tools/pipeline/{spill_store,tool_executor,untrusted}.dart, tools/policy/{call_decision,command_finding,command_patterns,shown_action,tool_policy,tool_rules}.dart, tools/web/{web_extract_tool,http_request_tool,web_page}.dart, tools/agent/{vision_tool,image_generate_tool,delegate_task_tool,image_source}.dart; tests test/tools/addresses/web_address_test.dart, test/tools/policy/{own_addresses,given_addresses}_test.dart, test/tools/support/{chat,address}_fixture.dart, test/runtime/own_addresses_test.dart, test/store/query_plan_test.dart
READY 01:18 packages/fc_phone/lib/src/tools/web/browser_tools.dart, packages/fc_phone/lib/src/tools/everyday/{media_tool,open_tool}.dart, packages/fc_phone/test/tools/web/own_addresses_test.dart, packages/fc_channels/test/core/own_addresses_test.dart
READY 01:18 lib/features/routines/result/{run_report,result_section}.dart, lib/features/routines/may/refused_banner.dart, lib/words/parts/routines.arb (routinesRefusedSites), lib/words/phrases/en.json (my notes), test/features/routines/may_test.dart, test/app/parts/own_address_card_test.dart
READY 01:18 docs/architecture/{security,runtime}.md, docs/{tools,routines,privacy}.md
VERDICT 01:18 job 3 done: rule, card, messenger, routine page and documents; analyzer clean, tests green, and red without the rule.

## Commands that reach the home network
READY 01:57 (repair of dc429f7) packages/fc_runtime/lib/src/tools/policy/{named_hosts,home_network,program_arguments,command_patterns}.dart, packages/fc_runtime/lib/src/tools/addresses/command_requests.dart, packages/fc_runtime/test/tools/policy/{command_guard,home_network}_test.dart, packages/fc_runtime/test/tools/net/host_kind_test.dart
  1. `scp notes.txt host:`: a name without a dot is a device at home now, so it asks; the test names x.example instead.
  2. two patterns grew with the square of the length (a scheme without a limit, digits without a limit); limited. The slowest hostile text took 17.8 s here and takes 0.3 s now, measured with a small program.
  Analyzer clean. The test files themselves still wait for a slot of heavy; the result follows here.
02:07 command_guard_test, host_kind_test, phrases_test and test/tools/{net,policy,addresses} are green through heavy, with both repairs. The first run of the new home_network_test and browser_limits_test showed mistakes of the tests themselves (not of the code); corrected, second run waits. Do not commit home_network_test.dart and browser_limits_test.dart before the next line.
