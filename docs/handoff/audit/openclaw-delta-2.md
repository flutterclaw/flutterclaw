# OpenClaw delta 2026.9 to 2026.12.21 (plus Unreleased) and what FlutterClaw should do

Audience: Dart engineers working on /home/user/flutterclaw. Date of audit: 2026-12-26.
Path shorthands: `OC/` = /home/user/openclaw/openclaw, `FC/` = /home/user/flutterclaw, `lib/` = FC/lib.
Verdicts: ADOPT (implement as upstream does), ADAPT (implement a mobile-sized version), SKIP.

## Method and limits (read first)

- Source of the delta: the 60 curated notes `OC/docs/releases/2026.9.1.md` .. `2026.12.21.md` (about 4.8 MB after removing source lists). They were too large to read line by line. They were condensed by theme and grepped, and headline sections were read. `OC/CHANGELOG/*` contribution records were grepped only lightly. Items may be missing.
- Version tags are the release note where the item was found. Wire facts were read from the current tree (2026.12.21), not from each historical version.
- FlutterClaw findings come from reading code. Only the SSRF guard was executed. Nothing was run on a device. Nothing in FC or OC was modified.
- Anthropic request rules come from the bundled Claude API reference (cached 2026-12-10), not from a live API call.
- Companion reports in the same directory (openclaw-wire.md, openclaw-node.md, openclaw-delta-1.md) were not read or verified by this audit.

---

## 0. Ship blockers found while mapping upstream fixes onto FlutterClaw

These exist in FlutterClaw today, independent of the upgrade.

### 0.1 P0: any chat participant can run shell commands and switch off tool safety

Chain (Telegram):
1. `lib/core/app_providers.dart:1161-1168` builds `TelegramChannelAdapter` without `botUsername`. The only other construction, `lib/core/runtime/isolate_runtime.dart:254-260`, also omits it.
2. `lib/channels/telegram.dart:210` requires an @mention only `if (isGroup && botUsername != null)`, so the check never runs.
3. `lib/channels/telegram.dart:216` applies the DM policy only `if (!isGroup)`.
4. `lib/channels/telegram.dart:221-233` runs `chatCommandHandler` for any text starting with `/`. The handler signature is `(sessionKey, command)`: no sender identity, so no owner check is possible.
5. `lib/core/agent/chat_commands.dart:60-100` dispatches `/sh` (shell in the Alpine sandbox, `_handleShell` at :266) and `/unsafe` (:96). `/unsafe on` (:598-604) calls `toolRegistry.setPersistentUnsafeMode(true)`, which is global to all sessions (`lib/tools/registry.dart:146-150`, checked at :236-246).

Result: a stranger who adds the bot to a group and sends `/sh <cmd>` or `/unsafe on` gets it executed (Telegram bot privacy mode still delivers commands; the exact delivery rules depend on BotFather settings and were not tested). PRoot runs under the app UID and is not a security boundary.

Same pattern in other adapters:
- Discord `lib/channels/discord.dart:233-246`: DM policy only for DMs, then commands. Guild messages are unrestricted and need no mention.
- WhatsApp `lib/channels/whatsapp.dart:275` (DM check only `!isGroup`), commands near :413.
- Slack `lib/channels/slack.dart:204`: empty `allowedUserIds` means everyone; no dmPolicy at all; commands at :216.
- Signal `lib/channels/signal.dart:126`: empty `allowedNumbers` means everyone; commands at :166.
- `_checkDmPolicy` is fail-open: `'allowlist'` with an empty list returns true (`telegram.dart:324-326`; WhatsApp ~:525-528) and `pairingService == null` returns true (`telegram.dart:335`; WhatsApp ~:544-548).

Upstream model to copy:
- `groupPolicy` = `open | allowlist | disabled`, default `allowlist`; `requireMention: true` per group (`OC/docs/gateway/config-channels*`, `OC/docs/channels/groups.md`).
- Owner-only commands gated by `commands.ownerAllowFrom` (entries such as `telegram:123456789`), separate from DM pairing and channel allowlists (`OC/docs/tools/slash-commands.md:136-145`). Pairing approval grants ownership only with `--owner`.
- 11.10: removed or unpaired Discord senders lose access at once; unauthorized DM native commands are dropped silently. 11.5: an explicitly empty `allowFrom` accepts nobody.

Required fix:
- Pass `{senderId, senderName, isGroup, chatId}` to the command handler. Require an owner list for `/sh`, `/unsafe`, `/model`, `/bg`, `/export`, `/agents`, `/compact`, `/reset`.
- Remove `/unsafe` from channels entirely (in-app only, with biometric/confirm).
- Add `groupPolicy` (default `allowlist`) and `requireMention` (default true). Resolve the Telegram bot username with `getMe` at start; accept and strip `/cmd@BotName` (today `/sh@BotName` does not match any case).
- Make every empty allowlist mean "nobody".

### 0.2 P0: Telegram re-processes updates (duplicate agent runs and repeated commands)

`lib/channels/telegram.dart`: `_lastUpdateId` advances only at :296, inside the async handler after success. The poll uses `offset: _lastUpdateId + 1` (:464).
- Every `continue` path (handled slash command, blocked sender, unmentioned group message, empty message) never advances the offset, so Telegram returns the same update again. A handled `/sh ...` would re-run on each poll until a later normal message succeeds.
- The poll loop does not wait for the handler (:252-257), so while an LLM turn runs, the same update is fetched and enqueued again. There is no dedupe (no update-id or message-id set in `telegram.dart`, `router.dart` or `message_queue.dart`).
- A handler exception leaves the offset behind (poison message loop).

Fix: persist the update to a small inbound journal, then advance and persist the offset at receipt time, dedupe by `update_id`. Upstream saves the batch before acknowledging. Also handle 11.7: Telegram can restart update numbering after a long idle period; if a received batch has ids lower than the stored offset, or nothing arrives after long idle, reset the stored offset.

### 0.3 P0: SSRF guard is bypassable (verified by running it)

`lib/services/ssrf_guard.dart` (131 lines) checks hostname strings only, with no DNS resolution. A copy was executed with Dart. Verdict ALLOWED for: `http://127.1/`, `http://2130706433/`, `http://0x7f000001/`, `http://0177.0.0.1/`, `http://[::ffff:127.0.0.1]/`, `http://[::ffff:169.254.169.254]/`, `http://localhost./`, `http://foo.localhost/`, `http://printer.local/`, `http://100.100.100.100/`, `http://198.18.0.1/`, `http://127.0.0.1.nip.io/`, `http://[::0001]/`, `http://[64:ff9b::7f00:1]/`, fullwidth digits `http://１２７.0.0.1/`. Whether the OS resolver then connects for each numeric form was not tested.

Related:
- `lib/tools/http_tools.dart:110` validates only the first URL; redirects are followed by default (:121, :135-136, max 5) without re-validation.
- `http_tools.dart:118` lets the model set `verify_ssl:false`; :209 installs `badCertificateCallback = (_, _, _) => true`.
- `lib/tools/web_tools.dart:281` same first-URL-only check.
- `lib/tools/headless_browser_tool.dart:594` and `:855` check only the URL given to navigate/set_cookie. No `shouldOverrideUrlLoading` or equivalent re-check was found. The tool also exposes `evaluate`, `get_cookies`, `get_storage`.

Upstream equivalents: 11.12 switched outbound IPv6 classification to an allowlist; 11.x confines redirects of configured web-tool hosts to the same host and re-applies private-network checks to provider downloads.

Fix: one `SafeHttpClient`: parse, resolve DNS, classify every resolved address (IPv4: allow only global unicast; IPv6: allow only 2000::/3 minus special ranges, unwrap mapped/NAT64), connect to the vetted address (`HttpClient.connectionFactory`), follow redirects manually with re-check, strip `Authorization`/`Cookie` across origins, cap response bytes. Delete `verify_ssl`. In WebView, re-check in `shouldOverrideUrlLoading` and block private subresources where the platform allows.

### 0.4 P0: current Claude models and retired IDs break requests

Sources: Claude API reference (above); `lib/core/providers/anthropic_provider.dart`, `lib/core/agent/agent_loop.dart`, `lib/data/models/model_catalog.dart`.
- `anthropic_provider.dart:335` always sends `temperature` when `thinkingBudget` is null; the config default is 0.7 (`config.dart:180,198`). Claude Opus 4.7/4.8/5/5.5/5.6, Sonnet 5.x, Haiku 5.5 and Fable reject non-default sampling parameters with HTTP 400. Typing `claude-opus-5-6` as a custom model therefore fails.
- `model_catalog.dart:334-347` marks `claude-haiku-4-5-20251001` `supportsAdaptiveThinking: true` with `defaultEffort:'low'`, and :349-360 does the same for Sonnet 4.5. `agent_loop.dart:2191-2197` then applies the default effort to every turn. `output_config.effort` errors on Haiku 4.5 and Sonnet 4.5.
- `claude-sonnet-4-5-20250514` (:349) is not a valid ID (Sonnet 4.5 was `...-20250929`, Sonnet 4 was `...-20250514`); both are retired on Anthropic-operated platforms (2026-11-30 and 2026-06-15).
- `anthropic_provider.dart:338-343` sends `thinking:{type:'enabled',budget_tokens}`: HTTP 400 on 4.7 and later.

See section 4 for the replacement table.

---

## 1. Gateway and protocol

### 1.1 Version and negotiation

`OC/packages/gateway-protocol/src/version.ts:1-4`: `PROTOCOL_VERSION=4`, `MIN_CLIENT_PROTOCOL_VERSION=4`, `MIN_NODE_PROTOCOL_VERSION=3`, `MIN_PROBE_PROTOCOL_VERSION=3`. v4 predates this window. Operator clients must offer a range containing 4; nodes (role `node` and `client.mode` `node`) may use 3 or 4. Mismatch (`OC/src/gateway/server/ws-connection/connect-admission.ts:257-286`): error `INVALID_REQUEST`, message "protocol mismatch", `details:{code:"PROTOCOL_MISMATCH",clientMinProtocol,clientMaxProtocol,expectedProtocol,minimumProbeProtocol}`, then close 1008.

**Important (9.7):** live reply streaming became incremental deltas while the version stayed 4. Third-party raw clients must implement the new contract (`OC/docs/releases/2026.9.7.md`, "Live reply streaming").

### 1.2 Frames

```
request   {type:"req",   id, method, params?, traceparent?(<=128), expectedProfileId?}
response  {type:"res",   id, ok, payload?, error?}
event     {type:"event", event, payload?, seq?, stateVersion?, recipientProfileId?}
error     {code, message, details?, retryable?, retryAfterMs?}
```

Handshake, from `OC/docs/gateway/protocol/handshake.md` (doc examples):

```json
{"type":"event","event":"connect.challenge","payload":{"nonce":"…","ts":1737264000000}}
```
```json
{"type":"req","id":"…","method":"connect","params":{
 "minProtocol":4,"maxProtocol":4,
 "client":{"id":"cli","version":"1.2.3","platform":"macos","mode":"operator"},
 "role":"operator","scopes":["operator.read","operator.write"],
 "caps":[],"commands":[],"permissions":{},
 "auth":{"token":"…"},"locale":"en-US","userAgent":"openclaw-cli/1.2.3",
 "device":{"id":"device_fingerprint","publicKey":"…","signature":"…","signedAt":1737264000000,"nonce":"…"}}}
```
```json
{"type":"res","id":"…","ok":true,"payload":{"type":"hello-ok","protocol":4,
 "server":{"version":"…","connId":"…"},
 "features":{"methods":["…"],"events":["…"]},
 "snapshot":{"…":"…"},
 "auth":{"role":"operator","scopes":["operator.read","operator.write"]},
 "policy":{"maxPayload":26214400,"maxBufferedBytes":52428800,"tickIntervalMs":15000,
           "attachments":{"maxBytes":20971520,"maxImageBytes":6291456}}}}
```

Docs and code disagree: the doc examples use `client.mode:"operator"` and `client.id:"ios-node"`, but `schema/client-info.ts` enumerates ids `webchat-ui, openclaw-control-ui, openclaw-browser-copilot, openclaw-tui, webchat, cli, gateway-client, openclaw-macos, openclaw-linux, openclaw-ios, openclaw-watchos, openclaw-android, node-host, openclaw-worker, test, fingerprint, openclaw-probe` and modes `webchat, cli, ui, backend, node, worker, probe, test`. Trust the code: send `openclaw-ios`/`openclaw-android` with mode `node` or `ui`; as a server do not reject on unknown values more strictly than needed.

`ConnectParams` (`OC/packages/gateway-protocol/src/schema/frames.ts:48-98`, closed object): `minProtocol,maxProtocol` int>=1; `client{id,displayName?,version,buildId?,platform,deviceFamily?,modelIdentifier?,timeZone?,mode,instanceId?}`; `caps?`, `includeSessionMessageBodies?`, `commands?`, `computerUse?`, `workerRuns?`(deprecated), `permissions?` (map string->bool), `pathEnv?`, `role?`, `scopes?`, `modelCatalog?`, `knownModelCatalogRevision?`, `device?{id,publicKey,signature,signedAt,nonce}`, `auth?{token?,bootstrapToken?,deviceToken?,password?,approvalRuntimeToken?,agentRuntimeIdentityToken?}`, `locale?`, `userAgent?`.

`HelloOk` (same file :102-197): `{type:"hello-ok", protocol, server{version,buildId?,commit?,builtAt?,bootId?,controlUiBuildSource?,connId}, features{methods[],events[],capabilities?,catalogRevision?,catalogUnchanged?}, snapshot, controlUi*?, pluginSurfaceUrls?, auth{method?,deviceToken?,recoveryMigrationAllowed?,recoveryScope?,role,scopes[],roleAllowsAdmin?,profileActivityViewerId?,sessionCap?,issuedAtMs?,deviceTokens?[{deviceToken,role,scopes,issuedAtMs}]}, policy{maxPayload,maxBufferedBytes,tickIntervalMs,attachments?{maxBytes,maxImageBytes,maxVideoUploadBytes?},allowedSessionVisibilities?,hasMultipleSessionSharingIdentities?}}`. `auth.method` is one of `none|token|password|tailscale|device-token|bootstrap-token|trusted-proxy`.

`snapshot` (`schema/snapshot.ts:213-229`): `presence[]`, `health{}`, `stateVersion`, `uptimeMs` required; `suspension?, appliedConfigHash?, configPath?, stateDir?, sessionDefaults?, controlUiIdentityUrl?, authMode?, bindHost?, tailscaleMode?, updateAvailable?, updateSchedule?`.

Device signature: device id = hex SHA-256 of the raw Ed25519 public key (`OC/src/infra/device-identity.ts:62-69`, key is base64url). v3 payload (`OC/packages/gateway-client/src/device-auth.ts:40-58`) is `v3|deviceId|clientId|clientMode|role|scopes joined by ","|signedAtMs|token or ""|nonce|platform|deviceFamily`, the last two trimmed and ASCII-lowercased. `signedAt` must be within +/-2 min of server time (`connect-auth.ts:73,427-431`). Error codes: `DEVICE_AUTH_NONCE_REQUIRED, ..._NONCE_MISMATCH, ..._SIGNATURE_INVALID, ..._SIGNATURE_EXPIRED, ..._DEVICE_ID_MISMATCH, ..._PUBLIC_KEY_INVALID`.

### 1.3 Limits, timeouts, close codes (`OC/docs/gateway/protocol/transport.md`, `auth.md`)

- Pre-connect frame max 64 KiB; after hello `maxPayload` 26214400, `maxBufferedBytes` 52428800, tick 15000 ms; up to 15 pipelined frames (64 KiB each) right after connect.
- Unauthenticated connections capped at 128 per IP. Handshake timeout 30 s (65 s when Origin is present; env `OPENCLAW_HANDSHAKE_TIMEOUT_MS`).
- Request start wait 30 s, then retryable `UNAVAILABLE` with `details.reason:"request-start-timeout"`; startup returns retryable `startup-sidecars`.
- Close codes: 1007 invalid JSON, 1008 invalid handshake / pairing pending / too many pending frames, 1011 hello delivery failed, 4000 client-initiated after 2x tick silence. Server sends WS pings; pong within 25 s (90 s Control UI). permessage-deflate for remote payloads >=1 KiB.
- Missing scope: code `FORBIDDEN`, `details:{code:"MISSING_SCOPE",missingScope,requiredScopes}`.
- Reference client: request timeout 30 s, reconnect backoff 1 s..30 s, chat attachments 20 MB (images 6 MB).
- Auth errors: `AUTH_TOKEN_MISMATCH, AUTH_SCOPE_MISMATCH, OPERATOR_ACCESS_DENIED, PAIRING_REQUIRED` with `details.recommendedNextStep` (`retry_with_device_token|update_auth_configuration|update_auth_credentials|wait_then_retry|review_auth_configuration`), `details.requestId`, `waitForResolution`.

### 1.4 Chat streaming and chat methods

`OC/docs/gateway/protocol/rpc-bootstrap-and-events.md` (~:169-179), `schema/logs-chat.ts`:
- `chat` event base `{runId, sessionKey, agentId?, spawnedBy?, seq}`; `state` = `status|delta|final|aborted|error`.
- `delta`: `{state:"delta", message?, deltaText, replace?, usage?}`. The first frame carries a full `message` snapshot that already includes `deltaText` (do not append twice); later frames omit `message`. `replace:true` means `deltaText` is the whole text (may be empty).
- `final`: `{message?, usage?, stopReason?, yielded?}`. `aborted`: `{errorMessage?, localModelMayStillBeFinishing?}`. `errorKind`: `refusal|timeout|rate_limit|context_length|state_contention|unknown`.
- `agent` events carry `data.delta`/`data.text`/`data.replace`. `seq` is per connection; a gap means reconnect and refetch.
- Caps `session-scoped-stream-deltas`, `chat-only-assistant-text`.
- `chat.send` (`logs-chat.ts:421`): `sessionKey`, `message` (string), `idempotencyKey` required; optional `agentId, sessionId, expectedSessionId, requireIdle, thinking, fastMode (bool|"auto"|"ultrafast"), queueMode, deliver, originating*, replyToId, attachments, timeoutMs`.
- `chat.history` (:40): `sessionKey` required; `agentId?, cursor?, limit?, offset?, maxBytes?(>=1024), maxChars?(<=500000), toolResultMaxChars?, sessionId?, messageId?`.
- `chat.abort` (:470): `sessionKey`; `agentId?, sessionId?, runId?, preserveSideRuns?, discardPendingInput?, userInitiated?`.

Illustrative frames (constructed from the schema, not captured):
```json
{"type":"req","id":"7","method":"chat.send","params":{"sessionKey":"agent:main:main","message":"hi","idempotencyKey":"b1c2"}}
{"type":"event","event":"chat","seq":12,"payload":{"runId":"r1","sessionKey":"agent:main:main","seq":1,"state":"delta","deltaText":" world"}}
```

### 1.5 Delta items

| Ver | Change | Relevance | Verdict | FC files |
|---|---|---|---|---|
| 9.1 | Device token rotate/revoke; scoped durable approvals | Needed for paired clients | ADAPT | gateway_server.dart, pairing_service.dart |
| 9.7 | Incremental chat deltas (above) | Any streaming client/server | ADOPT | protocol.dart, gateway_server.dart, new client |
| 10.1 | Old native-app connection fallbacks for pre-July-2026 gateways retired | No need to emulate old dialects | SKIP legacy | n/a |
| 11.5 | `health` event only on change (use `tick` for liveness, `health` RPC); slimmer tool/progress events with `chat.message.get` for full output; refetch `chat.history` on message-phase `sessions.changed` lacking messageId/messageSeq; presence deltas; `includeLastMessage` | Cuts radio/CPU use | ADOPT | gateway_server.dart, client |
| 12.6 | `chat.history`/`chat.startup` return `hasQueuedInput`; `chat.send` `expectedSessionId` fails with `session-incarnation-changed` after reset | Prevents sending into a reset session | ADOPT | gateway_server.dart, chat UI |
| 12.8 | `/pair` setup codes require `operator.admin`; stale device tokens not counted as password guesses; clients clear retired credential | Pairing correctness | ADOPT | pairing flow |
| 12.19 | Nodes/clients detect a dead connection after the wall clock moves back | Use monotonic timers (`Stopwatch`) for liveness | ADOPT | new client |

### 1.6 Gap table: `lib/core/gateway/gateway_server.dart` vs current OpenClaw

| Item | FlutterClaw today | Needed |
|---|---|---|
| Challenge | sends `{nonce, ts}` (:265-272) | OK |
| Token | reads `params.token` (:371) | `params.auth.token` (keep old key only for FC's own old clients) |
| Version | ignores min/max; replies `protocol:3` (:382-386) | validate, reply 4, PROTOCOL_MISMATCH |
| hello-ok | type, protocol, policy.tickIntervalMs | add server, features, snapshot, auth, maxPayload, maxBufferedBytes |
| `tick` | never emitted though advertised | emit every 15 s only while a client is connected |
| Errors | `{message}` only (:295) | `{code,message,details?,retryable?}` |
| Methods | `sessions.history`, `tools.exec`, `cron.create/delete`, `session_key` snake_case | `chat.history/send/abort`, `sessions.list/subscribe/patch/reset`, `tools.catalog/invoke`, `agents.list`, `models.list`, `health`, `status`, `cron.list/add/update/remove/run/runs`, camelCase `sessionKey` (method names from `OC/src/gateway/methods/core-descriptors.ts`) |
| Roles/scopes | one shared token grants everything, incl. `tools.exec` and `config.patch` | operator/node roles, scopes, per-device tokens |
| Hardening | no frame-size cap, handshake timeout, connection cap, auth rate limit, Origin check | add all |
| Webhook (:128-200) | Bearer compare with `!=` (:136), unbounded `readAsString` (:151), caller picks `session_key`/`channel_type` | constant-time compare, size cap, key prefix restriction |

Positive: the server fails closed when the token is empty (:367-370) and refuses non-loopback binds without a token (:116-120). Side effect: with the default empty token nothing can connect until the user sets one; generate a random token at first run.

---

## 2. Nodes and mobile apps

FlutterClaw has **no node-role client**; it only serves. To be "a paired node of a remote OpenClaw gateway" it must be written from zero.

Wire (`OC/packages/gateway-protocol/src/schema/nodes.ts`):
- Event `node.invoke.request` `{id,nodeId,command,paramsJSON?,timeoutMs?,idempotencyKey?}` (:241).
- Method `node.invoke.result` `{id,nodeId,ok,payload?,payloadJSON?,error?{code?,message?,details?}}` (:178).
- `node.invoke.progress` `{invokeId,nodeId,seq,...}`; cancel event `{invokeId,nodeId,...}`; `node.event` `{event,payload?,payloadJSON?}` (:200); pending drain `maxItems` 1..10; `node.pluginTools.update`, `node.skills.update`.

Connect as node: role `node`, `scopes:[]`, `caps` e.g. `["camera","canvas","screen","location","voice"]`, `commands` list, `permissions` map (example in handshake.md :229ff).

Default command allowlists (`OC/docs/nodes/command-policy.md`):
- iOS: `camera.list, location.get, device.info, device.status, contacts.search, calendar.events, reminders.list, photos.latest, motion.activity, motion.pedometer, system.notify`.
- Android: iOS set plus `notifications.list, notifications.actions, device.permissions, device.health, device.apps, callLog.search, mobile.ui.observe, mobile.ui.act`.
- Dangerous, need gateway `gateway.nodes.commands.allow`: `camera.snap, camera.clip, camera.ptz.control, screen.record, contacts.add, calendar.add, reminders.add, health.summary, sms.send, sms.search`.
- Talk nodes: `talk.ptt.start/stop/cancel/once`.
- Errors: `NODE_BACKGROUND_UNAVAILABLE`, `*_PERMISSION_REQUIRED`, `LOCATION_DISABLED, LOCATION_PERMISSION_REQUIRED, LOCATION_BACKGROUND_UNAVAILABLE, LOCATION_TIMEOUT, LOCATION_UNAVAILABLE`.
- `location.get` params `{timeoutMs,maxAgeMs,desiredAccuracy:"coarse"|"balanced"|"precise"}`, result `{lat,lon,accuracyMeters,altitudeMeters,speedMps,headingDeg,timestamp,isPrecise,source}`.

Pairing: setup code = base64url(JSON) containing `url` and a single-use `bootstrapToken`, URL form prefix `oc-pair://` (`OC/src/pairing/setup-code-payload.ts:73-77`, `setup-code.ts:425-433`), 10-minute expiry (`OC/docs/channels/pairing.md`). Full access includes `operator.admin` (wss/loopback only); limited access is `operator.approvals, questions, read, talk.secrets, write`. Plain `ws` only for loopback, private LAN, `.local`, emulator; tailnet/public require `wss`. Discovery: Bonjour `_openclaw-gw._tcp`, TXT `role=gateway, gatewayPort, gatewayTls=1, gatewayTlsSha256` (`OC/docs/gateway/bonjour.md:67-88`). Node approval: `openclaw nodes pending` / `approve`.

| Ver | Change | Relevance | Verdict | FC |
|---|---|---|---|---|
| 9.1 | Fuller Android app, Quick Start onboarding | UX reference | ADAPT | ui/onboarding |
| 9.3 | Android coarsens location when precise permission is absent | Privacy | ADOPT | location tool |
| 9.4 | Android notification replies (only offered choices) | Useful | ADAPT | notification_service.dart |
| 9.5 | Multiple saved gateways on iOS/Android | Needed for remote mode | ADOPT | new client + settings |
| 9.x-12.1 | Android: reconnect backoff; close and reconnect an overloaded socket instead of unbounded backlog; release camera after failed recording; all-day calendar events off by one east of UTC; contacts.search display name; coalesce pending updates per ongoing notification; forwarded notifications labelled untrusted; Back closes keyboard first | Same bugs are easy to have | ADOPT as test checklist | camera, calendar, contacts, notification tools |
| current docs | `mobile.ui.observe` / `mobile.ui.act` node commands | FC already has UI automation; expose with these names | ADAPT | ui_automation_service.dart |
| 9.2 | Apple Watch direct Talk; later `openclaw-watchos` client id | Not now | SKIP | |
| 11.4 | iOS setup codes no longer stored in preferences | Secret hygiene | ADOPT | pairing storage (keychain) |
| 11.x | iOS private key and operator grant kept out of web storage | Same | ADOPT | |
| 12.13 | Android refuses a gateway certificate that does not match the fingerprint in the secure setup code; 11.3 rejects a blank TLS fingerprint | TLS pinning | ADOPT | new client |

---

## 3. Agent runtime, compaction, memory

Upstream compaction today (`OC/docs/concepts/compaction.md`): compacts before a request at 85% of the window (or window minus reply space if smaller), at about 12.8 MiB or 8,000 entries, on `/compact [<=800 chars]`, and once after a context-overflow rejection with one retry. Keys under `agents.defaults.compaction`: `enabled=true, idle=true, keepRecentTokens=20000, timeoutSeconds=180, postIndexSync="async", notifyUser=false, maxActiveTranscriptBytes unset, memoryFlush.enabled=true, memoryFlush.softThresholdTokens=4000, memoryFlush.forceFlushTranscriptBytes="2mb"`. A failed summary tries fallback models; a degraded checkpoint is logged, history is not deleted.

| Ver | Change | Relevance | Verdict | FC |
|---|---|---|---|---|
| 9.2 | Resume interrupted tasks after restart; 9.5/11.x queued messages and in-progress replies survive restart | Mobile OS kills the app often: highest-value runtime item | ADOPT | agent_loop.dart, session_manager.dart, message_queue.dart |
| 9.2 | Cross-agent cooperation by default (`tools.sessions.visibility`, `tools.agentToAgent`) | Keep off by default on phone | ADAPT | subagent_tools.dart |
| 9.5 | Completed work folds into a "Worked" row | UI | ADOPT | chat UI |
| 9.6 | Decision Models (small model for internal decisions); utility model | Cheap titles/summaries | ADAPT | provider_router.dart |
| 11.4 | Recognized credentials redacted in compaction summaries; 10.2 masking across long tool output; 11.13 short header credentials masked | FC has no redaction at all (no redact/mask code found) | ADOPT | agent_loop.dart, session_manager.dart, logging |
| 11.5/12.12 | Opt-in idle compaction, only when last request >=150,000 tokens and the model supports keep-warm | Costs money and battery | SKIP | |
| 12.5 | Context-engine extension points | Plugin feature | SKIP | |
| 12.21 | Warnings about incomplete summaries off by default | | ADOPT | |
| 12.21 | `/btw` side question uses the session model by default | FC has `/btw` | ADOPT | chat_commands.dart |
| 11.10 | Knowledge: opt-in memory provider over a linked Markdown vault; 12.18 Knowledge switch | Nice later | SKIP for now | |
| 12.21 | **Dreaming retired** (no automatic sweeps, diary or promotion) | Do not port Dreaming | SKIP | |
| Unreleased | Memory falls back to keyword search when the endpoint has no embeddings (404/405/501) | Many FC providers lack embeddings | ADOPT | memory tools |
| Unreleased | `setup --baseline` no longer writes starter workspace files; `AGENTS.md, SOUL.md, IDENTITY.md, USER.md, BOOTSTRAP.md` are created by the first conversation | Onboarding parity | ADAPT | workspace bootstrap |
| 9.7 | Retired `TOOLS.md` notes moved into `AGENTS.md` by Doctor | FC still injects TOOLS.md and HEARTBEAT.md (`agent_loop.dart:2083-2090`) | ADAPT (read TOOLS.md if present, stop creating it) | agent_loop.dart |

Note: FC already does a memory flush before compaction (`agent_loop.dart:1495-1500, 1708-1792`). FC auto-continues up to 2 extra rounds (`agent_loop.dart:554-555, 754-782`) and has no identical-call loop guard; upstream has a repeat guard on by default (`tools.loopDetection.enabled=true`, `OC/docs/tools/loop-detection.md`): ADOPT, it saves tokens and battery.

---

## 4. Models and providers

Current Anthropic set (Claude API reference; `OC/docs/providers/anthropic.md` ~:185-227 agrees on ids/aliases):

| Model id | Ctx / max out | USD per MTok in/out | Thinking rule |
|---|---|---|---|
| `claude-opus-5-6` (alias `opus`) | 1M / 128K | 4 / 20 | adaptive only; `disabled` and `budget_tokens` 400; default effort `medium` |
| `claude-sonnet-5-6` (`sonnet`) | 1M / 128K | 2 / 10 | same |
| `claude-fable-5-1` (`fable`), `claude-fable-5-2` | 1M / 128K | 10/50, 8/40 | thinking always on; omit `thinking` |
| `claude-haiku-5-5` (`haiku`) | 1M / 128K | 0.10/0.50 (<=100K), 0.50/2.50 | adaptive; `disabled` only at effort <= high |
| `claude-haiku-4-5` | 200K / 64K | 1 / 5 | `budget_tokens`; no effort |

Request rules for the Anthropic provider:
1. Make capability flags per model: `thinkingMode: adaptive|budget|none`, `supportsSampling`, `effortLevels`, `defaultEffort`. Unknown `claude-*` id: adaptive, no sampling params, no assistant prefill (upstream does this too).
2. Effort goes in `output_config:{effort}`, GA; drop the `effort-2025-11-24` beta header (`anthropic_provider.dart:242-248`). Adaptive thinking needs no interleaved-thinking header.
3. Send `thinking:{type:"adaptive"}` on 4.6/4.7/4.8 (omitting it means no thinking there). `display:"summarized"` is needed to show reasoning; default is `omitted`.
4. Preserve `thinking` blocks and signatures verbatim across tool turns; FC discards them (no `signature` handling in the provider). Keep history append-only: on 5.5/5.6/Fable replayed thinking is tied to model, account and conversation.
5. Handle `stop_reason` `refusal` (and `schema_enforcement_failed` when strict tools are used). Never use forced `tool_choice` on 5.5+.
6. Bedrock ids take the `anthropic.` form; `us.anthropic.*` entries at `model_catalog.dart:397-441` are old generation.

Other providers per the notes: 9.2 GPT-6 Astra (1,050,000 ctx, 128K out, default active budget 272K); 9.6 GPT-6 Sol/Luna, Grok 4.7; 9.9 GPT-6.1 Sol; 12.10 GPT-6.3 Astra, persistent reasoning; 9.2 Meta Muse Spark 1.3; 9.4 GPT Image 2.5; Gemini 3.8 Live/Flash and Gemini 4 (hydrogen 1,048,576 ctx / 65,536 out, carbon, neon); Sora removed. Unreleased: OpenAI-protocol routes send tools with `strict:false`.

| Item | Verdict | FC |
|---|---|---|
| Replace catalog: stale `gemini-3-flash-preview, gpt-4.1, gpt-4o` (:281-311), Claude 4.5/4.6 (:334-441), `gemini-2.5/3.1-preview` (:474-549); default `gpt-4o` (`config.dart:178,196`); `pdf_tool.dart:189` fallback `claude-opus-4-6`; `subagent_tools.dart:89` | ADOPT | listed |
| Fetch model lists and capabilities at runtime (`GET /v1/models` returns `max_input_tokens, max_tokens, capabilities` for Anthropic) with a bundled fallback | ADOPT | model_discovery_service.dart |
| `_isReasoningModel` matches only `^o\d` (`openai_provider.dart:237-241`): GPT-5/6 reasoning models likely need `max_completion_tokens`/no temperature. Verify against OpenAI docs before changing | ADAPT | openai_provider.dart |
| 9.7 Sign in with ChatGPT, Agents API | SKIP for now | oauth_service.dart |

---

## 5. Tools

| Ver | Change | Relevance | Verdict | FC |
|---|---|---|---|---|
| 12.1 | Tool Search, on by default: model sees a name directory (<=18,000 chars) plus `tool_search`, `tool_describe`, `dispatch_action`; core tools keep full schemas (`OC/docs/tools/tool-search.md`) | FC sends 40+ schemas every turn: tokens, latency, battery | ADOPT | registry.dart, agent_loop.dart |
| 12.1 | Code Mode | Needs a JS runtime | SKIP | |
| 9.4 | Automatic command review; 11.x approval modes Read only / Ask me / Auto-review / Full access; exec approvals with `askFallback: deny` default (`OC/docs/tools/exec-approvals.md`) | FC has regex blocking only (`security_scanner.dart`, `registry.dart:226-250`); `security_service.dart` is unused | ADOPT the four modes and Allow once/Always/Deny cards | registry.dart, new approvals UI |
| 11.5 | `ask_user`: 1-3 questions, `header` cut to 12 chars, 2-4 options, `multiSelect?`, `requiredAction{reason,instructions,url?}`, default timeout 900 s, returns `no_answer` | Native cards are ideal on phones | ADOPT | new tool + UI |
| 11.10 | Deep Research, on by default | Long background runs do not fit mobile | SKIP (maybe via remote gateway) | |
| 9.3/11.10/12.x | Live browser view and "Take control" handoff | FC has headless WebView: show it and let the user finish logins | ADAPT | headless_browser_tool.dart |
| 9.1 | Mermaid in chats | UI | ADAPT | chat renderer |
| 10.1 | MCP Apps (interactive MCP UI) | Later | SKIP | |
| 9.9 | MCP OAuth/refresh refuses cross-origin redirects carrying credentials | FC MCP transport sends custom headers (`services/mcp/mcp_transport.dart:108,164,204`); redirect behaviour not verified | ADOPT: disable auto-redirect on credentialed calls | mcp_transport.dart |
| 9.1 | Deny-list of outbound network destinations | Pairs with 0.3 | ADAPT | ssrf_guard.dart |
| 10.8/10.9 | Browser-tool restriction bypass through generic node invoke; workspace-only restrictions applied to media tools | Policy must be enforced at one choke point, including gateway `tools.exec` and tools that take file paths | ADOPT | registry.dart |

`upload_file` (`headless_browser_tool.dart:1372-1384`) reads any absolute `file_path` (10 MB cap) with no workspace check and injects it into the current page. With prompt injection this exfiltrates app files, including `config.json` (outside the workspace). P0: route through `resolveWithinWorkspace` and require approval.

---

## 6. Skills, ClawHub, plugins, MCP

| Ver | Change | Verdict | FC |
|---|---|---|---|
| 9.3/10.5 | Skill Workshop: proposals, review, versions, undo; 9.4 turn past conversations into skills (`skills.proposals.*`) | ADAPT (simple review and undo before an agent-written skill activates) | skill_tools.dart, skills UI |
| 10.1 | Agent finds relevant skills without loading the whole library | ADOPT: list name+description only, load `SKILL.md` on demand. Today `skills_service.dart:335-350` inlines every enabled skill's full text and interpolates name/description unescaped | skills_service.dart |
| 9.5 | Plugins install without restart; atomic updates | SKIP (no plugins) | |
| 11.1 | ClawHub archive downloads/redirects to private origins blocked | ADOPT with SafeHttpClient | skills_service.dart |
| 9.x | `skills.securityVerdicts`, `skills.skillCard` methods | ADOPT: show verdict before install | skills_service.dart |

Security in FC: `installSkill`/`installSkillFromContent` write `'$ws/skills/$slug/SKILL.md'` (`skills_service.dart:487, 504`) and `removeSkill` recursively deletes `'$ws/skills/$name'` (:518-523) with no validation in the service. The agent path splits `slug` on `/` and takes the last segment (`skill_tools.dart:237,251,284`), which can still be `..` or empty: a slug ending in `/..` writes to `$ws/SKILL.md`. `skill_remove` only removes a skill that matches a loaded workspace entry by name (`skill_tools.dart` ~:500-513), which limits the delete. Also `confirm:true` is an argument the model itself can set, so it is not user consent. Fix: validate `^[a-z0-9][a-z0-9._-]{0,63}$`, reject `.`/`..`, and require a UI approval.

---

## 7. Channels

| Ver | Fix or feature | Verdict | FC |
|---|---|---|---|
| 11.7/12.1 | Telegram polling recovers after update numbering restarts | ADOPT | telegram.dart (see 0.2) |
| 11.10 | Telegram: flood-control 429 and ambiguous-network handling for final replies; never resend when the outcome is unclear (9.x) | ADOPT. FC parses `retry_after` for polling (:262, :478) | telegram.dart |
| 10.6 | Telegram follows IPv4-first when IPv6 is broken | ADAPT | |
| 9.9/11.5 | Discord: cancelling a turn stops pending sends and retries (11.5); waiting message no longer blocks newer ones (9.9); no default tool noise in progress drafts | ADOPT | discord.dart, router.dart |
| 11.1 | Discord attachment downloads no longer inherit private-network permissions | FC uses bare `Dio()` with no size cap (`discord.dart` ~:270-295): add SafeHttpClient and cap | discord.dart |
| 11.5 | WhatsApp: reuse the original message ID on retry (no duplicates); answers messages missed during downtime; `@lid` mapping retry; phone-digit false mentions (11.10) | ADOPT | whatsapp.dart, lib/whatsapp |
| 11.10 | WhatsApp logs a rate-limited explanation when access rules block a message | ADOPT | whatsapp.dart |
| 11.5 | Signal sends `Last-Event-ID` on reconnect; 11.10 never downloads view-once media | ADAPT: FC uses long-poll `GET /v1/receive/{account}` (`signal.dart:100-117`); skip view-once attachments | signal.dart |
| 11.x | Slack Socket Mode reconnect/outage status; save events before acking | ADOPT if slack stays | slack.dart |
| 11.13 | WebChat: target-less sends from a WebChat turn no longer leak to a bound external group | ADOPT rule: default reply target is the originating chat | message_tool.dart |

FC `message_tool.dart` lets the agent send to any channel and target. Add a cross-context restriction (default: current chat only; other targets need approval). FC router offline queue is in memory only (max 100): persist it.

---

## 8. Automations (cron and heartbeat)

Vocabulary and model changed: **heartbeat is now an ordinary automation job** (11.5). `OC/docs/gateway/heartbeat.md`: Doctor converts `heartbeat` settings and `HEARTBEAT.md`; OpenClaw no longer reads the file. New installs have a disabled "Proactive check" job, every 30 min, waits until idle, delivers to the owner DM, skips when notes are empty, prompt: "Review your automation scratch checklist and relevant session context. Do not infer or repeat old tasks from prior conversations. Take useful action only when needed. Use NO_REPLY when there is nothing to tell the user."

Job shape (`OC/packages/gateway-protocol/src/schema/cron.ts`):
- `schedule`: `{kind:"at",at}` | `{kind:"every",everyMs,anchorMs?}` | `{kind:"cron",expr,tz?,staggerMs?}` | `{kind:"on-exit",command,cwd?}` | `{kind:"stream",command[],cwd?,mode?,match?,batchMs?,maxBatchBytes?}` | `{kind:"event",source,options}` (:133-165).
- `sessionTarget`: `main|isolated|current|session:<id>`; `wakeMode`: `now|next-heartbeat` (deprecated, ignored).
- `payload`: `systemEvent{text}` | `agentTurn{message,model?,fallbacks?,thinking?,timeoutSeconds?,toolsAllow?}` | command `{argv[]}` | script.
- `cron.add` (:620-640): `name, schedule, sessionTarget, wakeMode, payload`, optional `delivery{mode: announce|webhook|none}, failureAlert, pacing{min?,max?}, activeHours{start,end,timezone?}, idleOnly, trigger{script,once?}`.

| Ver | Change | Verdict | FC |
|---|---|---|---|
| 9.1 | `cron.skipMissedJobs` (default false): on startup advance overdue recurring jobs without running them | ADOPT, and default true on phones to avoid a burst after the OS wakes the app | cron_service.dart |
| 9.x | `NO_REPLY` stays silent; quiet checks attach nothing | ADOPT | heartbeat_runner.dart, cron_service.dart |
| 9.x | Skip routine checks while the agent is busy | ADOPT | heartbeat_runner.dart |
| 10.1/12.7 | Condition watchers: run a cheap check, call the model only on change; keep state until required delivery succeeds | ADAPT (big energy win) | watcher_service.dart |
| 10.10 | Event-triggered automations | ADAPT to mobile events (geofence, notification, battery) | automation_service.dart |
| 12.18 | Suggestions for recurring automations | ADAPT later | UI |
| 12.21 | Self-repairing automations | SKIP for now | |
| 11.x | Run history with transcript, "OK - Error/Unknown" delivery states, Run now on paused jobs | ADOPT in UI | cron UI |

FC today: `heartbeat_runner.dart` runs immediately on start then `Timer.periodic` (clamp 5..1440 min, :40-46), sends the whole `HEARTBEAT.md` each time, no quiet reply, no busy skip. `cron_service.dart:132` wakes every 60 s forever. Fix: one scheduler that computes the next due time and arms a single timer; use BGTaskScheduler/WorkManager when backgrounded.

---

## 9. Security

### 9.1 Upstream fixes mapped to FlutterClaw

| Ver | Upstream fix | FC affected? | Evidence |
|---|---|---|---|
| 11.10/11.5 | Channel allowlist, revocation and empty-list semantics | **YES, critical** | 0.1 |
| 11.12 | IPv6 SSRF special ranges; redirect confinement | **YES** | 0.3 |
| 10.9 | Workspace-only restriction on media/file tools | **YES** | `upload_file`, section 5 |
| 11.4 | Symlink containment (nested/dangling links, redirected parents) | **Partly** | `tools/fs_tools.dart:17-60`: for a not-yet-existing target it keeps the logical path and does not resolve parent symlinks, so a write through a symlinked parent can escape. No symlink creator was found (workspace is not bound into PRoot), so defence in depth: resolve the deepest existing ancestor |
| 11.4/11.13/10.2 | Credential redaction in summaries, logs, tool output | **YES** (none present) | no redact/mask code found |
| 11.3 | Config reads exposing env values | Low | `_handleConfigGet` (:615-646) returns `token_set`, no secrets |
| 11.x | `?token=` query credentials rejected | Not found | webhook uses header |
| 11.x | Sanitize peer-supplied metadata in logs | Unchecked | gateway_server.dart |
| 9.9 | MCP cross-origin credential redirects | Unverified | mcp_transport.dart |
| 11.1 | Downloads/redirects to private origins (ClawHub, Discord) | **YES** | skills_service.dart, discord.dart |
| 10.8 | Hidden reasoning leaking into streams | Unaffected today (thinking blocks not parsed); keep it so when adding them | anthropic_provider.dart |
| 10.9 | IMAP From spoofing; malformed MCP addresses | Unchecked (FC has email_service.dart) | |
| 12.8 | Pairing codes need admin | FC pairing approval has no owner concept | pairing_service.dart |
| 12.13/11.3 | TLS fingerprint pinning, blank fingerprint refused | Will apply to the new client | |

### 9.2 Untrusted content (upstream hardening FC lacks)

`OC/docs/gateway/security/prompt-injection.md` :50-54 and `OC/src/security/external-content.ts`: web pages, search results, hook payloads and downloaded files are wrapped as `<<<EXTERNAL_UNTRUSTED_CONTENT id="<16 hex>">>> ... <<<END_EXTERNAL_UNTRUSTED_CONTENT id="<same>">>>` (random id so content cannot forge the end), and chat-template tokens (`<|im_start|>`, `<|im_end|>`, `<|endoftext|>`, `[INST]`, `<<SYS>>`, `<s>`, `</s>`, `<|channel|>` etc., list at :40-80) are stripped. FC wraps nothing (web_tools, http_tools, email, notifications, webhook). ADOPT. Also 12.21 removed the post-web-content file quarantine: do not port it.

Other: `pairing_service.dart` writes files non-atomically (8-char codes, 3 pending per channel, 60 min): use atomic rename.

---

## 10. Voice and Talk

| Ver | Change | Verdict | FC |
|---|---|---|---|
| 9.5/9.6 | GPT Live in calls/meetings; Android realtime Talk | ADAPT: add an OpenAI realtime backend beside Gemini Live | services/gemini_live |
| 10.10 | Split speech mode (separate speech and reasoning models) | ADAPT later | |
| 11.10 | Android mic mute | ADOPT | voice UI |
| 12.x | iOS single Talk/Send/Stop button; Start Live Voice Shortcut | ADOPT | chat composer, iOS App Intents |
| 9.3 | Searchable meeting transcripts | SKIP | |

FC pins `models/gemini-3.1-flash-live-preview` in comments/config (`services/gemini_live/live_session_config.dart:8`); upstream is on Gemini 3.8 Live. Verify the current id with Google before changing.

---

## 11. UI and UX patterns introduced upstream

ADOPT for the redesign:
- Transcript: continuous history loading; completed work collapsed into a "Worked" row (9.5); grouped tool-call rows / timeline; progress cards.
- Composer: "+" Add sheet; one button for Talk/Send/Stop; drafts persist (11.10); ask about files while work runs (12.18).
- Model picker as a sheet; Permissions sheet with Read only / Ask me / Auto-review / Full access.
- Approval and question cards inline; notifications can answer them.
- Sessions: nested child sessions, paused-subagent indicator (11.5), hide automation/worker sessions from the main list (12.21), offline cached session list.
- Performance: reuse prepared Markdown, do not rebuild on keystrokes; share sheet; iOS 26 pending-suggestion actions.
- Web/desktop only (SKIP): sidebar redesigns (10.5), Chat Details panel (10.10), drag and drop (12.21), SSH machines, portals, dashboards, Templates gallery (12.1, maybe later), public share links (9.3/10.5), Incognito sessions (9.7: 24 h expiry; ADAPT cheaply as a non-persisted chat).

---

## 12. Config and schema

Upstream file: `~/.openclaw/openclaw.json` (JSON5). Top-level families (`OC/docs/gateway/configuration-reference.md`): `agents, bindings, session, messages, talk, channels, tools, models, worktree*, discovery, update, acp, wizard, mcp, skills, plugins, browser, ui, desktop, gateway, cloudWorkers, hooks, env, secrets, auth, $include, audit, logging, diagnostics, telemetry, cron, memory, storage.locations, database`. Notable keys: `gateway.auth.mode` = `token|password|trusted-proxy|none`; `gateway.tls`; `gateway.nodes`; `gateway.uploads.enabled`; `gateway.sessionControl.{publicationReadEnabled,publicationWriteEnabled,steeringEnabled}` default false. Model selection: `agents.defaults.model.primary: "anthropic/claude-opus-5-6"` (provider/model) plus `agents.defaults.models{}`; per-agent `agents.entries.<id>`. Upstream accepts no legacy aliases at runtime; migration is `openclaw doctor --fix` only.

FC (`FC/docs/configuration.md`, `lib/data/models/config.dart`): `agents.defaults{model_name,max_tokens,temperature,max_tool_iterations}`, `model_list[{model_name,model,api_key}]`, `channels{telegram,discord}{enabled,token,allow_from}`: a different, snake_case dialect. README claims "100% API-compatible with OpenClaw WebSocket protocol and config format": **false on both counts** today.

Verdict ADAPT: keep a typed FC store, rename toward upstream concepts (`model.primary`, `fallbacks`, `dmPolicy`, `groupPolicy`, `allowFrom`, `commands.ownerAllowFrom`, `tools` allow/deny, `automations`), add `schemaVersion` with one-way migration, and expose an upstream-shaped view through `config.get/patch` rather than writing openclaw.json. `temperature` must become optional (null = provider default). Secrets: keychain `$ref` already used; extend to Signal/WhatsApp (not covered by `_resolveChannelAndGatewaySecrets`, `config.dart` ~:1650-1730), and check that this resolver does not drop non-secret fields when it rebuilds channel objects.

---

## 13. Performance and energy

| Item | Source | Verdict |
|---|---|---|
| Delta streaming, on-change health, presence deltas, slim events | 9.7, 11.5 | ADOPT |
| Bounded outbound queue per socket; disconnect slow consumers | 9.x Android, `maxBufferedBytes` | ADOPT |
| Tool Search and on-demand skills (smaller prompts, better cache hits) | 10.1, 12.1 | ADOPT |
| Loop/repeat guard | current docs | ADOPT |
| Condition watchers instead of periodic LLM turns | 10.1 | ADAPT |
| Typing/render work: reuse parsed Markdown, no rebuild per keystroke | 11.5 and native apps | ADOPT |
| Single next-due timer instead of 60 s ticks | FC `cron_service.dart:132` | ADOPT |
| Cache session history incrementally; FC reads whole JSONL with `readAsLines` (`session_manager.dart:882`) | FC | ADAPT (isolate + tail load) |

---

## 14. Vocabulary and vision (use these names in docs and UI)

`OC/VISION.md`: "the AI that actually does things", runs on your devices, in your channels, with your rules; names went Warelay, Clawdbot, Moltbot, OpenClaw; personal and team assistant (shared Gateway); plugins over core; one memory plugin slot; ClawHub; MCP server and client.

`OC/GLOSSARY.md` (use -> avoid):
- **Gateway** (capitalized service) not "server". "computer running OpenClaw".
- **agent** not "assistant". **session** (container) not conversation/thread. **chat** (exchange), **chat history** (saved messages) not transcript; **transcript** is only for speech.
- **reply** not response/turn. **subagent** not sub-agent. **side chat**. **goal**. **queued message**. **steer** not guide. **compaction**. **workspace**.
- **automation** not cron job/job/scheduled task/heartbeat. **Template**.
- **approval** (agent wants to do something) vs **access request** (person/device). **permissions** = agent modes Read only, Ask me, Auto-review, **Full access**; people/devices have **access** (**Admin access** is a device level). **Teammate** replaces the Operator role label. **admin**, **owner**, **creator**, **guest**.
- **pair**: say **DM pairing** (sender) or **device pairing** (hardware); not "node pairing" in user copy. **device** not node/runner. **Gateway secret** not Gateway token. **secret reference**. **sign in** not log in.
- **model provider**, **account** not API key/auth profile, **primary model** not default model, **fallback model**, **utility model**, **effort** not thinking level.
- **plugin**, **skill**, **Skill Workshop**, **tool**, **MCP server**, **channel** not messaging app, **ClawHub**.
- **memory**, **Talk** not realtime voice / Talk mode.
- **incognito session**, **Control UI**.

Code identifiers and wire names keep their spelling (`node`, `cron.*`).

---

## 15. Recommended order of work

1. P0 security: 0.1 channel authorization and owner gating; 0.3 SafeHttpClient; `upload_file` containment; skill slug validation.
2. P0 correctness: 0.2 Telegram offsets; 0.4 model capability rules and catalog.
3. P1 protocol: v4 conformant server (section 1.6), then node-role client with device identity and setup codes (section 2).
4. P1 safety and runtime: approvals and four permission modes, untrusted-content wrapping, redaction, restart recovery.
5. P2: Tool Search, on-demand skills, automations model, UI patterns, Talk.

## 16. Open questions

- Should FlutterClaw stay OpenClaw-config compatible, or only wire compatible? (Recommendation: wire only.)
- Do current OpenClaw operator clients require methods beyond those listed to render a session (they read `features.methods`)? Needs a live interop test against OC 2026.12.21.
- Which channels are worth keeping on a phone (Slack Socket Mode, Signal via external signal-cli, WhatsApp)?
- Is `/sh` over chat a product feature at all?
