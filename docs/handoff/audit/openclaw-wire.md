# OpenClaw Gateway wire protocol: implementer's reference for FlutterClaw

Source of truth: OpenClaw checkout `/home/user/openclaw/openclaw`, HEAD `3932cdab22c8`, version 2026.12.21, read 2026-12-26. Short file names: `connect-*.ts`, `message-handler.ts` are in `src/gateway/server/ws-connection/`; `connection.ts` in `src/gateway/server/`; other bare gateway names in `src/gateway/` or `src/gateway/server-methods/`. All paths are relative to that checkout unless prefixed `FC:` (= `/home/user/flutterclaw`).

**How this was established.** By reading source. No gateway was started, no official client was connected to a prototype, and no test suite was run. Schema blocks marked *generated* were printed from the TypeBox schemas in `packages/gateway-protocol` (1227 named schemas), not retyped. The Ed25519 vectors in 5.3 were computed with Node's crypto from the documented layout; they were not cross-checked against a live OpenClaw process. The example frames in sections 2-10 were checked against those schemas with a small ad hoc validator, and pass; cited line numbers were checked to exist, with a sample read back. Neither proves that a real client accepts a real Dart server: that test is still to be done. Where docs and code disagree the code wins, and section 15 lists the disagreements. Statements marked **[inference]** are design conclusions, not observed behaviour.

**Contents**: 1 Must-know list · 2 Versions · 3 Frames, errors · 4 Handshake · 5 Device identity · 6 Auth, tokens · 7 Pairing, setup codes, QR · 8 Scopes, event guards · 9 Seq, tick, limits, idempotency · 10 Chat · 11 Other method families · 12 HTTP, discovery, TLS · **13 T1 minimal set per client** · **14 T3 what breaks FlutterClaw** · 15 Doc/code disagreements · 16 Dart operator client · Appendix A schemas · **Appendix B T2 table of all 600 methods**

---

## 1. The things that will stop you if you miss them

1. **iOS and macOS send every frame as a BINARY WebSocket message** (`task.send(.data(data))`, `apps/shared/OpenClawKit/Sources/OpenClawKit/GatewayChannel.swift:686` for connect, `:1687` for RPC). FlutterClaw does `if (message is! String) return;` (`FC:lib/core/gateway/gateway_server.dart`, `_handleMessage`), so an iPhone's `connect` is dropped without any reply. Accept text and binary; decode both as UTF-8 JSON. The official server always sends text (`src/gateway/server/connection.ts:317`).
2. **Protocol is 4, and `hello-ok` must carry it.** Operator clients send `minProtocol:4,maxProtocol:4`.
3. **`hello-ok` is strictly decoded.** `server`, `features`, `snapshot`, `auth`, `policy` and their required children (4.4) must all be there.
4. **Schemas are closed.** Nearly every request object has `additionalProperties:false`. An extra key from a Dart *client* is an `INVALID_REQUEST`. A Dart *server* should ignore unknown keys instead, except as noted in 13.6.
5. **The credential lives in `params.auth.token`**, never `params.token`.
6. **Unknown methods must produce exactly** `{"code":"INVALID_REQUEST","message":"unknown method: <name>"}` (`src/gateway/server-methods.ts:419`). Android, iOS and the CLI compare that text.
7. **`health.ping` is mandatory for the Control UI.** On `unknown method: health.ping` the web client stops, reports `protocol mismatch` and does not retry (`ui/src/api/gateway.ts:738-757`). It is the only method found with that effect.
8. **`health` must return `ok:true`.** iOS polls it and tears down its sockets when the check fails.
9. **A chat delta without a baseline kills the connection.** iOS and Android reconnect if the first delta of a run lacks the full `message` snapshot. Sending the full `message` on every delta is legal and is the safe choice.
10. **`seq` is per connection** and must have no holes. One skipped number makes every official client close with 4000 and reconnect.
11. **Android waits only 2 s for `connect.challenge`** (`GatewaySession.kt`, `awaitConnectChallenge`, `withTimeout(2_000)`); iOS waits 6 s (`GatewayChannel.swift:76`). Send it immediately on open, before any slow work.
12. **Bonjour-discovered gateways are TLS-only on mobile.** Plain `ws://` works only for a manually entered or setup-code LAN address (12.3).

---

## 2. Versions and negotiation

`packages/gateway-protocol/src/version.ts:1-4`

| Constant | Value | Meaning |
|---|---|---|
| `PROTOCOL_VERSION` | 4 | current |
| `MIN_CLIENT_PROTOCOL_VERSION` | 4 | floor for operators |
| `MIN_NODE_PROTOCOL_VERSION` | 3 | floor for nodes |
| `MIN_PROBE_PROTOCOL_VERSION` | 3 | floor for `client.mode:"probe"` |

Acceptance (`src/gateway/server/ws-connection/connect-admission.ts`, `admitGatewayConnect`), any one of:

- `maxProtocol >= 4 && minProtocol <= 4`
- `client.mode == "probe" && maxProtocol >= 3 && minProtocol <= 4`
- `role == "node" && client.mode == "node" && maxProtocol >= 3 && minProtocol <= 3` (legacy node; plugin-owned commands are filtered)

`hello-ok.protocol` is always 4. On mismatch: error response, then close **1002** `protocol mismatch` (`connect-admission.ts:282,299`):

```json
{"type":"res","id":"1","ok":false,"error":{"code":"INVALID_REQUEST","message":"protocol mismatch","retryable":false,
 "details":{"code":"PROTOCOL_MISMATCH","clientMinProtocol":3,"clientMaxProtocol":3,"expectedProtocol":4,
 "minimumProbeProtocol":3,"minProtocol":4,"maxProtocol":4,"gatewayBuildId":"..."}}}
```

`reloadRequired:true` is added for the Control UI only. What clients send: iOS/macOS operator 4..4, iOS node 3..4, Android 3..4 on both sockets, Control UI 4..4 (`ui/src/api/gateway-connect-plan.ts:282-283`).

A v5 existed briefly twice and was reverted both times (2026-05-16 and 2026-10-24, `packages/gateway-protocol/CHANGELOG.md`). Do not implement v5.

---

## 3. Frames and errors

One JSON object per WebSocket message. `packages/gateway-protocol/src/schema/frames.ts:201-230`, all closed objects.

```ts
Request  = { type:"req", id:string(>=1), method:string(>=1), params?:unknown, traceparent?:string(<=128), expectedProfileId?:string(1..128) }
Response = { type:"res", id:string, ok:boolean, payload?:unknown, error?:ErrorShape }
Event    = { type:"event", event:string, payload?:unknown, seq?:int>=0, stateVersion?:{presence:int,health:int}, recipientProfileId?:string }
ErrorShape = { code:string, message:string, details?:unknown, retryable?:boolean, retryAfterMs?:int>=0 }
```

- `params` may be absent **or null**: Android calls `sessions.subscribe` and `health` with null params (`NodeRuntime.kt:1894`, `ChatController.kt:5982`). Treat null as `{}`.
- `health.ping` answers `{"type":"res","id":"..","ok":true}` with no payload (`server-methods/core-handlers.ts:67`).
- `stateVersion` is an **object**, not an int.
- Responses may arrive out of order. Requests are concurrent; correlate on `id`.

### 3.1 Error codes

Top-level `code` (`gateway-error-codes.ts`): `INVALID_REQUEST`, `NOT_PAIRED`, `FORBIDDEN`, `APPROVAL_NOT_FOUND`, `UNAVAILABLE`; deprecated `NOT_LINKED`, `AGENT_TIMEOUT`; also `WIZARD_NOT_FOUND`, `SETUP_ADMISSION_BUSY`.

| Situation | code | message | details |
|---|---|---|---|
| unknown method | `INVALID_REQUEST` | `unknown method: X` | none |
| bad params | `INVALID_REQUEST` | `invalid X params: at root: unexpected property 'y'` | none |
| missing scope | `FORBIDDEN` | `missing scope: operator.write` | `{code:"MISSING_SCOPE", missingScope, requiredScopes:[..]}` |
| still starting | `UNAVAILABLE` | `X unavailable during gateway startup` | `{reason:"startup-sidecars", method}`, `retryable:true`, `retryAfterMs:500` |
| handler failure | `UNAVAILABLE` | text | optional |

Two matching details. Authorization runs **before** the handler lookup, so an under-scoped caller sees the scope error first. And Android retries `chat.history` without `inputRunIds` only on the literal text `invalid chat.history params: at root: unexpected property 'inputRunIds'` (`ChatController.kt:8566-8576`). If you do validate strictly, reproduce that format. Never return an exception's `toString()`.

`details.code` values on RPC errors (`gateway-error-details.ts`): `CRON_JOB_NOT_FOUND, MISSING_SCOPE, MCP_APP_VIEW_EXPIRED, OUTBOUND_DELIVERY_QUEUED, USER_PREFS_LIMIT_EXCEEDED, ARCHIVED_SESSION_LABEL_IN_USE, SESSION_COMPANION_BUSY, PROJECT_CLONE_FAILED, UNKNOWN_AGENT_ID, WIZARD_NOT_FOUND, SETUP_ADMISSION_BUSY, GITHUB_PUBLICATION_SELECTION_REJECTED, SESSION_WORKSPACE_RECOVERY_REQUIRED, TASK_WORKTREE_SOURCE_REQUIRED, TASK_HISTORY_PREVIEW_CAPACITY, CLAWHUB_RISK_ACKNOWLEDGEMENT_REQUIRED, TEMPLATE_REVIEW_REQUIRED, PENDING_INPUT_NOT_RETIRED, OPENCLAW_CONFIG_READONLY`.

`details.code` values on `connect` errors (`connect-error-details.ts`): `AUTH_REQUIRED, AUTH_UNAUTHORIZED, AUTH_TOKEN_MISSING, AUTH_TOKEN_MISMATCH, AUTH_TOKEN_NOT_CONFIGURED, AUTH_PASSWORD_MISSING, AUTH_PASSWORD_MISMATCH, AUTH_PASSWORD_NOT_CONFIGURED, AUTH_BOOTSTRAP_TOKEN_INVALID, AUTH_DEVICE_TOKEN_MISMATCH, AUTH_DEVICE_TOKEN_STALE, AUTH_DEVICE_TOKEN_LEGACY, AUTH_SCOPE_MISMATCH, AUTH_RATE_LIMITED, AUTH_TAILSCALE_IDENTITY_MISSING, AUTH_TAILSCALE_PROXY_MISSING, AUTH_TAILSCALE_WHOIS_FAILED, AUTH_TAILSCALE_IDENTITY_MISMATCH, AUTH_IDENTITY_HEADER_REQUIRED, AUTH_VERIFIED_USER_REQUIRED, AUTHENTICATED_PROFILE_UNAVAILABLE, OPERATOR_ACCESS_DENIED, CONTROL_UI_BUILD_MISMATCH, CONTROL_UI_ORIGIN_NOT_ALLOWED, PROTOCOL_MISMATCH, CONTROL_UI_DEVICE_IDENTITY_REQUIRED, DEVICE_IDENTITY_REQUIRED, DEVICE_AUTH_INVALID, DEVICE_AUTH_DEVICE_ID_MISMATCH, DEVICE_AUTH_SIGNATURE_EXPIRED, DEVICE_AUTH_NONCE_REQUIRED, DEVICE_AUTH_NONCE_MISMATCH, DEVICE_AUTH_SIGNATURE_INVALID, DEVICE_AUTH_PUBLIC_KEY_INVALID, PAIRING_REQUIRED, PAIRING_REJECTED, PAIRING_EXPIRED, CLIENT_VERSION_MISMATCH`.

`recommendedNextStep`: `retry_with_device_token | update_auth_configuration | update_auth_credentials | wait_then_retry | review_auth_configuration`.

### 3.2 Close codes

| Code | Reason | When (`src/gateway/server/`) |
|---|---|---|
| 1000 | (none) | handshake timeout, normal close |
| 1002 | `protocol mismatch` | `ws-connection/connect-admission.ts:299` |
| 1007 | `invalid JSON` | pre-auth, `ws-connection/message-handler.ts:246` |
| 1008 | `invalid request frame`, `invalid role`, `device identity required`, `too many pending handshake frames`, `<pairing message> (requestId: <id>)`, `pairing approved/rejected/expired`, `slow consumer`, `credential-replaced`, `nodes disabled`, `repeated unauthorized calls` | policy; `message-handler.ts:312,768`, `connect-admission.ts:308`, `connect-auth.ts:381`, `connection.ts:304,550` |
| 1009 | `preauth payload too large` | first frame over 64 KiB, `message-handler.ts:225` |
| 1011 | `gateway hello delivery failed` | internal |
| 1012 | `service restart`, `node capabilities changed` | `connection.ts:278,537` |
| 1013 | `gateway starting` | try again later, `connect-admission.ts:118` |
| 4000 | `tick timeout`, `connect timeout`, `event sequence gap` | sent **by clients** (`packages/gateway-client/src/client.ts:1180`, `protocol-client.ts:362,534`) |
| 4001 | `gateway auth changed`, `operator role changed`, `node pairing changed; reconnect`, `gateway policy changed`, `client invalidated: <reason>` | authority revoked live |

---

## 4. Handshake

```
C -> S  WebSocket upgrade (path /, no subprotocol)
S -> C  event connect.challenge            (immediately, no seq)
C -> S  req connect                        (first frame; <= 64 KiB)
S       validate -> version -> role -> origin -> auth -> device signature -> pairing -> attach
S -> C  res ok payload=hello-ok            (same id)   or   res error + close
S       process frames the client pipelined after connect (max 15)
S -> C  events, starting at seq 1
```

### 4.1 `connect.challenge` (`src/gateway/server/connection.ts:336`)

```json
{"type":"event","event":"connect.challenge","payload":{"nonce":"5b0c1c1e-6f3a-4d0e-9f57-3a1c0f1f7a10","ts":1798300000000,"capabilities":["model-catalog-snapshot"]}}
```

`nonce` must be a non-blank string and `ts` a non-negative integer in epoch ms; iOS treats anything else as invalid. Clients sign **your** `ts`, so a wrong phone clock on the client side does not matter. `capabilities` is optional; the official value is `["computer-run-steps","model-catalog-snapshot","chat-cursor-subscribe-pipeline-v1","model-catalog-revision"]`. Omit it unless you implement those.

### 4.2 Timers and limits

| Item | Value | Source |
|---|---|---|
| server handshake timeout | 30 s; 65 s if the upgrade carried `Origin` | `gateway-client/src/timeouts.ts:15`, `control-ui-bootstrap-contract.ts:20` |
| pre-auth frame | 64 KiB | `gateway-protocol/src/payload-limits.ts:1` |
| pipelined frames before hello | 15, kept in order, dropped if connect fails | `message-handler.ts:762-768` |
| unauthenticated sockets per IP | 128 | server default |
| iOS: challenge / whole connect | 6 s / 30 s | `GatewayChannel.swift:76,65` |
| Android: challenge | 2 s | `GatewaySession.kt` |

A phone should use a much lower unauthenticated-socket cap than 128 **[inference]**; 8 is ample.

### 4.3 `connect` params

Generated schema: Appendix A.1. Example, Android operator:

```json
{"type":"req","id":"c1","method":"connect","params":{
 "minProtocol":3,"maxProtocol":4,
 "client":{"id":"openclaw-android","displayName":"Pixel","version":"2026.12.21","platform":"android","mode":"ui","instanceId":"...","deviceFamily":"Android","modelIdentifier":"Google Pixel 10"},
 "role":"operator",
 "scopes":["operator.admin","operator.approvals","operator.questions","operator.read","operator.talk.secrets","operator.write"],
 "caps":["ui-desktop-commands","agent-kind","usage-refreshing","model-selection-policy","presence-deltas","health-summary","question-form-message","personal-session-pins"],
 "auth":{"token":"..."},
 "device":{"id":"<sha256 hex>","publicKey":"<b64url>","signature":"<b64url>","signedAt":1798300000000,"nonce":"5b0c..."},
 "locale":"en-US","userAgent":"OpenClawAndroid/2026.12.21 (Android 17; SDK 37)"}}
```

- `role`: `operator` (default when absent) or `node`. Anything else: `invalid role`, 1008.
- `client.id` enum: `webchat-ui, openclaw-control-ui, openclaw-browser-copilot, openclaw-tui, webchat, cli, gateway-client, openclaw-macos, openclaw-linux, openclaw-ios, openclaw-watchos, openclaw-android, node-host, openclaw-worker, test, fingerprint, openclaw-probe`.
- `client.mode` enum: `webchat, cli, ui, backend, node, worker, probe, test`. **There is no `operator` mode**, despite the docs example.
- A Dart client must use an id from the enum or a real gateway rejects it. **[inference]** For FlutterClaw as an operator use `gateway-client` with mode `ui`; as a node use `node-host` with mode `node`. Do not impersonate `openclaw-ios`/`openclaw-android`: the setup-code bootstrap path treats those ids specially and pins platform metadata.
- `caps` are client opt-ins. Unknown caps are ignored. Do not send one you cannot honour: several change what the server sends.

Client caps in `GATEWAY_CLIENT_CAPS` (`client-info.ts`; meanings in `docs/gateway/protocol/handshake.md:198-217`): `hello-feature-catalog-v1, agent-kind, approvals, approval-review-evidence, chat-cursor-commands-on-demand, chat-only-assistant-text, chat-send-timing, chat-video-upload, chat-queue-status, chat-history-queue-observation, chat-history-compact-delta-v1, chat-history-silent-reply, exec-approvals, health-summary, hello-health-on-demand, hello-presence-self, inline-widgets, invite-pending-profiles, long-operation-receipts-v1, model-catalog-refresh-wait, model-catalog-snapshot, model-selection-policy, model-wait-status, no-question-input, optional-auth-account-name, question-form-message, question-requester-session, run-tool-bindings, roster-message-bodies-optional, secret-store-owner, session-scoped-events, session-editor-attachment-warnings, session-editor-inline-video, session-scoped-stream-deltas, personal-session-pins, session-search-match-lines, session-row-deltas, session-event-field-refs, shutdown-update-run-id, plugin-approvals, presence-deltas, presence-on-demand, task-suggestions, template-greeting-pending, template-scripts, terminal-offset-seq, terminal-session-metadata, terminal-upload-path-style, tool-events, compact-tool-events, ui-agent-github-settings, ui-commands, ui-desktop-commands, ultrafast, update-host-install, usage-refreshing`.

### 4.4 `hello-ok`

Generated schema: Appendix A.1. Smallest payload that satisfies the required fields:

```json
{"type":"res","id":"c1","ok":true,"payload":{
 "type":"hello-ok","protocol":4,
 "server":{"version":"2026.12.21","connId":"7d0e..."},
 "features":{
   "methods":["health","health.ping","status","agents.list","sessions.list","sessions.subscribe","chat.history","chat.send","chat.abort"],
   "events":["connect.challenge","tick","shutdown","health","presence","chat","agent","sessions.changed","session.message"],
   "capabilities":[]},
 "snapshot":{"presence":[],"health":{},"stateVersion":{"presence":0,"health":0},"uptimeMs":1234,
   "sessionDefaults":{"defaultAgentId":"main","mainKey":"main","mainSessionKey":"agent:main:main","scope":"per-sender"}},
 "auth":{"role":"operator","scopes":["operator.read","operator.write"],"deviceToken":"<43 chars>","issuedAtMs":1798300000000},
 "policy":{"maxPayload":26214400,"maxBufferedBytes":52428800,"tickIntervalMs":30000}}}
```

- Required: `type, protocol, server.version, server.connId, features.methods, features.events, snapshot.presence, snapshot.health, snapshot.stateVersion.presence, snapshot.stateVersion.health, snapshot.uptimeMs, auth.role, auth.scopes, policy.maxPayload, policy.maxBufferedBytes, policy.tickIntervalMs`.
- `snapshot.sessionDefaults` is optional in the schema, but Android builds its main-chat binding from `mainSessionKey`/`mainKey`. Always send it.
- `auth.scopes` is what was **granted**; clients gate UI on it. Echoing the request without checking it misleads the client.
- `features.methods` drives feature hiding in every client. **Advertise only what works. An omission is graceful; a false advertisement produces visible errors.**
- `features.capabilities` is a contract list. Advertise nothing until implemented. Two are worth doing early: `chat-send-routing-contract` (without it iOS keeps live sending but disables its offline outbox) and `published-model-catalog` (without it iOS shows an empty model list).
- `snapshot.authMode`, `bindHost` and `tailscaleMode` go to admins only.
- With client cap `hello-feature-catalog-v1`, add `features.catalogRevision = base64url(sha256(JSON.stringify([methods,events,capabilities])))`; if the client also sent `hello-feature-catalog-v1:<same rev>`, methods and events may be empty with `catalogUnchanged:true`. Optional.
- Official real values: 25 MiB payload (`src/gateway/payload-limits.ts:1`), 50 MiB buffer and 30 000 ms tick (`src/gateway/server-constants.ts:1,6`), attachments 20 MiB with 6 MiB per image. A phone should advertise smaller numbers in `policy` **[inference]**; clients read them.

---

## 5. Device identity and signature

### 5.1 Encodings (`src/infra/device-identity.ts:69`, `packages/gateway-client/src/device-auth.ts`)

- Key: Ed25519. `device.publicKey` = base64url **without padding** of the raw 32 bytes. The server tolerates standard base64 and PEM on input.
- `device.id` = lowercase hex SHA-256 of the raw 32-byte key (64 chars).
- `device.signature` = base64url, no padding, of the 64-byte signature over the UTF-8 payload.
- `device.signedAt` = the challenge `ts`. `device.nonce` = the challenge nonce.

### 5.2 Payload (fields joined with `|`)

```
v3|<deviceId>|<clientId>|<clientMode>|<role>|<scopes joined by ,>|<signedAtMs>|<token or empty>|<nonce>|<platform>|<deviceFamily>
v2|<deviceId>|<clientId>|<clientMode>|<role>|<scopes joined by ,>|<signedAtMs>|<token or empty>|<nonce>
```

- A server must accept **both**: try v3, then v2. iOS and Android send v3. **The Control UI signs v2** (`buildDeviceAuthPayload`, `ui/src/api/gateway-connect-plan.ts:252`).
- `platform` and `deviceFamily`: trim, then lowercase **ASCII A-Z only**; empty string if absent. Dart's `toLowerCase()` is Unicode-aware, so map code units 65..90 by hand.
- Scopes are in the order sent, not sorted. If `scopes` is omitted, the field is empty.
- Server-side token: `auth.token ?? auth.deviceToken ?? auth.bootstrapToken ?? ""`. A password is never signed.

### 5.3 Test vector

Computed for this report from the private seed `00 01 .. 1f`.

```
seed      000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
publicKey A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg
deviceId  56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c
v3 input  v3|56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c|openclaw-android|ui|operator|operator.read,operator.write|1798300000000|tok_example|5b0c1c1e-6f3a-4d0e-9f57-3a1c0f1f7a10|android|android
v3 sig    NGd6bBAm4-N0nbeKhdyMkfxaw6KuO4gL5oQnsSUb_V9yXxq2a6N8qwvkJy67LZDunaBHS51D7eDBG9y37QWRBA
v2 input  v2|56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c|openclaw-android|ui|operator|operator.read,operator.write|1798300000000|tok_example|5b0c1c1e-6f3a-4d0e-9f57-3a1c0f1f7a10
v2 sig    LSP4g4FXokaOG2h3u_nCOETB3wNuAig9bh4OnAkM1ERSMbJof5StjK6K05rKmrofzZ0m8RCY734OrrT26xVwCQ
```

### 5.4 Verification order (`src/gateway/server/ws-connection/connect-auth.ts:425-454`)

Each failure is `INVALID_REQUEST` with `details:{code, reason}` and close 1008.

| Check | message | details.code / reason |
|---|---|---|
| derived id equals `device.id` | `device identity mismatch` | `DEVICE_AUTH_DEVICE_ID_MISMATCH` / `device-id-mismatch` |
| `abs(now - signedAt) <= 120000` (`:73`) | `device signature expired` | `DEVICE_AUTH_SIGNATURE_EXPIRED` / `device-signature-stale` |
| nonce present | `device nonce required` | `DEVICE_AUTH_NONCE_REQUIRED` / `device-nonce-missing` |
| nonce equals this socket's | `device nonce mismatch` | `DEVICE_AUTH_NONCE_MISMATCH` / `device-nonce-mismatch` |
| signature | `device signature invalid` | `DEVICE_AUTH_SIGNATURE_INVALID` / `device-signature` |
| key parses | `device public key invalid` | `DEVICE_AUTH_PUBLIC_KEY_INVALID` / `device-public-key` |

No `device` at all: Control UI gets `web app requires device identity (use HTTPS or localhost secure context)` (`:350`); others get `NOT_PAIRED` / `device identity required`, 1008 (`:378-381`). Exceptions: a loopback `gateway-client`/`backend` caller; and an operator with valid shared auth, which is admitted with its scopes **cleared to `[]`** (a direct-local CLI keeps them).

---

## 6. Authentication

`gateway.auth.mode`: `none | token | password | trusted-proxy`, plus `allowTailscale`.

`params.auth` is one closed object: `{ token?, bootstrapToken?, deviceToken?, password?, approvalRuntimeToken?, agentRuntimeIdentityToken? }`. A phone gateway needs the first four.

### 6.1 Server evaluation order (`src/gateway/server/ws-connection/auth-context.ts`)

1. Shared credential (`auth.token` or `auth.password`, by mode). Compare in constant time.
2. `auth.bootstrapToken`. Needs a signed device; valid only for the profile it was issued for.
3. Device token: `auth.deviceToken`, else `auth.token`. **A client may place its device token in `auth.token`**, so try it there before failing.

The Control UI copies its token into `auth.password` when no password is set (`authPassword ??= authToken`, `ui/src/api/gateway-connect-plan.ts`). In token mode, ignore `password` when `token` is present; do not reject the pair.

Failure: `INVALID_REQUEST`, `details:{code, authReason, canRetryWithDeviceToken, recommendedNextStep}`, close 1008. Rate limiting: `AUTH_RATE_LIMITED`, `retryable:true`, `retryAfterMs`.

### 6.2 Which codes stop a client from retrying

`packages/gateway-client/src/reconnect-policy.ts:9-28`. Returning one of these ends the reconnect loop until the user acts, so do not use them for transient faults: `AUTH_TOKEN_MISSING, AUTH_TOKEN_NOT_CONFIGURED, AUTH_BOOTSTRAP_TOKEN_INVALID, AUTH_PASSWORD_MISSING, AUTH_PASSWORD_NOT_CONFIGURED, AUTH_PASSWORD_MISMATCH, AUTH_RATE_LIMITED, AUTH_DEVICE_TOKEN_MISMATCH, AUTH_DEVICE_TOKEN_STALE, AUTH_DEVICE_TOKEN_LEGACY, AUTH_SCOPE_MISMATCH, AUTH_VERIFIED_USER_REQUIRED, CONTROL_UI_ORIGIN_NOT_ALLOWED, CONTROL_UI_BUILD_MISMATCH, PAIRING_REQUIRED, PAIRING_REJECTED, PAIRING_EXPIRED, CONTROL_UI_DEVICE_IDENTITY_REQUIRED, DEVICE_IDENTITY_REQUIRED`.

`PAIRING_REQUIRED` keeps retrying if `details.pauseReconnect == false` or `recommendedNextStep == "wait_then_retry"`. `AUTH_TOKEN_MISMATCH` allows one retry with a stored device token.

For a temporarily unready phone (app cold start, engine loading) use `UNAVAILABLE` + `retryable:true` + `retryAfterMs:500` and close **1013**. Clients clamp the delay to 100..2000 ms.

### 6.3 Device tokens

Issued per (deviceId, role) in `hello-ok.auth.deviceToken` with `issuedAtMs`: 32 random bytes, base64url without padding, 43 characters (`src/infra/pairing-token.ts`). Bound to the device key, so a stolen token is useless without a valid signature. Persist only a hash **[inference]**.

- Rotate: `device.token.rotate {deviceId, role, scopes?}` returns `{token, tokenDelivery:"in-band"}` to the device itself or `{tokenDelivery:"withheld-cross-device"}` to another caller.
- Revoke: `device.token.revoke {deviceId, role}`. Close that device's sockets with 4001.

---

## 7. Pairing and setup codes

### 7.1 Approval flow (`src/gateway/server/ws-connection/connect-device-pairing.ts`)

1. A device passes auth and signature but is unknown, or wants a higher role, more scopes, or has changed pinned metadata.
2. The server stores a pending request (TTL 5 min, `src/infra/device-pairing-state.kernel.ts:9`) and broadcasts `device.pair.requested`.
3. It answers `connect` with an error and closes:

```json
{"type":"res","id":"c1","ok":false,"error":{"code":"NOT_PAIRED","message":"pairing required: device is not approved yet",
 "details":{"code":"PAIRING_REQUIRED","reason":"not-paired","requestId":"b7f2...","deviceId":"5647...",
 "requestedRole":"operator","requestedScopes":["operator.read"],"recommendedNextStep":"wait_then_retry","pauseReconnect":false,"retryable":true}}}
```

Close: `1008`, reason `pairing required: device is not approved yet (requestId: b7f2...)`.

4. An operator with `operator.pairing` calls `device.pair.approve {requestId}`. The server broadcasts `device.pair.resolved` and returns `{requestId, device}`.
5. The client reconnects and receives `hello-ok` with `auth.deviceToken`.

| reason | message |
|---|---|
| `not-paired` | `pairing required: device is not approved yet` |
| `role-upgrade` | `pairing required: device is asking for a higher role than currently approved` |
| `scope-upgrade` | `pairing required: device is asking for more scopes than currently approved` |
| `metadata-upgrade` | `pairing required: device identity changed and must be re-approved` |

`requestId` must match `^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`. Other optional details: `remediationHint, waitForResolution, tickIntervalMs, approvedRoles, approvedScopes`.

**Control UI variant**: the socket stays open. Details carry `waitForResolution:true` and `tickIntervalMs:30000`; the server ticks every 30 s, then sends `device.pair.resolved {requestId, deviceId, decision:"approved"|"rejected"|"expired", ts}` and closes 1008 `pairing <decision>`. The close-and-retry form also works **[inference from the reconnect policy; not exercised]**.

Loopback clients are auto-approved silently by the official gateway. **On a phone, do not copy that**: any other app on the device can reach `127.0.0.1`. Require the shared token at least **[inference]**.

An approver cannot see other devices' requests unless it is an admin or has no device id (`server-methods/devices.ts:414-437`), and `device.pair.list` returns `{pending:[], paired:[]}` with tokens redacted.

### 7.2 Setup code and QR (`src/pairing/setup-code-payload.ts:6-140`)

JSON, base64url-encoded without padding:

```json
{"url":"ws://192.168.1.40:18789","urls":["ws://192.168.1.40:18789","wss://phone.tail1234.ts.net"],"bootstrapToken":"Yk3v...","expiresAtMs":1798300600000,"tlsFingerprint":"<sha256>"}
```

- `url` and `bootstrapToken` are required. `urls` has 1..8 entries. `expiresAtMs` is a safe non-negative integer. A decoder rejects a `url` that is not already normalized: `ws`/`wss` scheme, no userinfo, **no trailing slash**, no query.
- **The QR holds `oc-pair://<setupCode>`.** The prefix match is case-insensitive. The bare code is what users paste.
- Bootstrap tokens live 10 min (`src/infra/device-bootstrap.worker-types.ts:5`).
- iOS also accepts raw JSON and `host/port/tls/token/password` keys (`DeepLinks.swift:101-420`). `tlsFingerprint` is honoured only with `wss`.
- Plain `ws://` is accepted by the mobile apps only for loopback, private LAN, `.local` hosts, or the Android emulator. Tailscale and public hosts must be `wss://` (`src/pairing/setup-code.ts`, `describeSecureMobilePairingFix`).

Bootstrap handoff:

1. The app scans the code and connects as **role `node`, scopes `[]`, mode `node`**, with `auth.bootstrapToken` and a signed device.
2. A valid token approves the device with no prompt. `hello-ok.auth` returns the node `deviceToken` **and** `deviceTokens:[{deviceToken, role:"operator", scopes:[...], issuedAtMs}]` (`connect-hello.ts:352-354`).
3. The app stores both and opens a second socket as `operator`. If `deviceTokens` is missing the app has no operator credential, so chat cannot connect **[inference from the code]**. Both apps persist these tokens only over `wss`, or over `ws` to a loopback, LAN or `.local` host (`GatewayChannel.swift:917-925`, `GatewaySession.kt:1956-1959`), so the plain-LAN QR route does work.

The server recognises a mobile bootstrap client by id, platform and family together: `openclaw-android` with platform `/^android(\s|$)/` and family `android`; `openclaw-ios` with platform `ios`/`ipados` and family `iphone`/`ipad`/`ios`.

Profiles (`src/shared/device-bootstrap-profile.ts:35-61`): *limited* = roles `node, operator`, scopes `operator.approvals, operator.questions, operator.read, operator.talk.secrets, operator.write`; *full* adds `operator.admin`. Default a phone to *limited* **[inference]**. The cost: Android's source notes that `sessions.patch` for model switching needs `operator.admin` (`ConnectionManager.kt:35-39`), and `sessions.reset` is an admin method.

---

## 8. Scopes

`src/shared/operator-scope-compat.ts`, `src/gateway/operator-scopes.ts`. Known: `operator.admin, operator.read, operator.write, operator.approvals, operator.pairing, operator.questions, operator.talk, operator.talk.secrets, operator.cron, operator.sessions.read, operator.sessions.write` (and `session-share.steer`).

- `admin` satisfies every `operator.*`.
- `write` satisfies `read, talk, cron, sessions.read, sessions.write`.
- `read` or `sessions.write` satisfies `sessions.read`.
- `node` connections have no scopes. They may call only node-role methods, and operators may not call those.

Per-method scope: Appendix B.

### 8.1 Who receives which event (`src/gateway/server-broadcast-scopes.ts:25-111`)

| Needs | Events |
|---|---|
| nothing | `health, shutdown, gateway.suspension, tick, update.available` |
| `sessions.read` | `agent, chat, chat.metadata.changed, chat.side_result, progressCard.changed, presence, users.prefs.changed, mentions.*, sessions.changed, sessions.processes.changed, session.message, session.narration, session.observer, session.suggestion, session.reaction, session.typing, session.tool, socket.drain, board.*, projects.checkoutOptions.changed, plugins.controlUi.changed` |
| `read` | `cron, cron.inventory.changed, heartbeat, ui.command, task.suggestion, talk.event, config.changed, agent.identity.changed, skills.changed, plugins.changed, voicewake.changed, voicewake.routing.changed, node.presence, node.hostStats, node.runnerInventory.changed, session.operation, session.sharing, portal.changed` |
| `write` | `model-run-output, worktrees.branches.changed` |
| `approvals` | `exec.approval.*, plugin.approval.*, openclaw.approval.*, session.approval` |
| `questions` | `question.*` |
| `talk` | `talk.mode, talk.voice.change` |
| `pairing` | `device.pair.*, node.pair.*` |
| `admin` | `terminal.*, update.run.changed, plugins.install.progress, openclawId.people.changed` |

An event with no guard entry is not sent to operators. Apply the same default-deny.

---

## 9. Sequence, keepalive, limits, idempotency

**seq** (`src/gateway/server-broadcast.ts`): one counter per connection. The first broadcast event is `seq:1`. It increments for every broadcast addressed to that client, including one dropped as slow, so the client sees the hole and resynchronises. `connect.challenge` and the targeted `node.invoke.*` events carry **no** `seq` (`node-invoke-request.ts:39-41`). Responses never do.

On a gap a client delivers the frame only if it is a terminal `chat` event, then closes with 4000 `event sequence gap` and reconnects (`protocol-client.ts:518-538`; same in `GatewayChannel.swift:1206-1225` and `GatewaySession.kt:2333`). There is **no replay**. Recovery is a new connection plus `chat.history`.

**tick**: `{"type":"event","event":"tick","payload":{"ts":...},"seq":N}` every 30 000 ms, to nodes as well (`server-maintenance.ts:465-468`). Clients close with 4000 after 2 x `policy.tickIntervalMs` of silence. For battery you may advertise a longer interval, since clients honour the value; the 30 s default exists to survive NAT and mobile idle timers **[inference]**.

**WebSocket ping**: the server pings every 25 s with a 25 s pong grace, 90 s for the Control UI (`src/gateway/websocket-keepalive.ts:19-21`), then terminates.

**health** event: refreshed every 60 s and on change.

**Limits**: 25 MiB per frame after hello; 50 MiB send buffer, beyond which `dropIfSlow` events are dropped and anything else closes the socket with 1008 `slow consumer`. Compression is `permessage-deflate` for frames of 1 KiB and up; optional.

**Idempotency**: `idempotencyKey` is required on `chat.send`, `send`, `agent` and `poll`. Dedupe TTL 5 min, 1000 entries (`server-constants.ts:8-9`). A repeat returns the first result, or `{runId, status:"in_flight"}` while running. For `chat.send` **the idempotency key becomes the `runId`**, and clients rely on that.

**shutdown**: `{reason, restartExpectedMs?}`. Send it before stopping the foreground service, then close 1012.

---

## 10. Chat

### 10.1 Session keys

`agent:<agentId>:<rest>`. The main session is `agent:<agentId>:<mainKey>`, normally `agent:main:main` (`packages/session-url-contract/src/session-key.ts:43-47`). Channel forms: `agent:<id>:<channel>:direct:<peer>`, `agent:<id>:<channel>:<peerKind>:<peer>` (`src/routing/session-key.ts:207-231`). A bare `main` from a client means the default agent's main session and must be canonicalised (`session-key.ts:96-107`). FlutterClaw's `telegram:123` keys therefore need a mapping, for example `agent:main:telegram:direct:123`. Echo one canonical form everywhere: Android rejects a history response whose `sessionKey` is a different session (`ChatController.kt:8598`).

### 10.2 `chat.send`

Schema: Appendix A.3. Clients actually send `sessionKey, message, idempotencyKey` plus, optionally, `agentId, thinking, timeoutMs, attachments, queueMode, replyToId`. Ignore the remaining fields you do not implement, except `requireIdle`, `expectedSessionId` and `expectedLeafEntryId`: those are preconditions, so reject them rather than silently proceeding **[inference]**.

```json
{"type":"req","id":"42","method":"chat.send","params":{"sessionKey":"agent:main:main","message":"hola","idempotencyKey":"5d3c..."}}
{"type":"res","id":"42","ok":true,"payload":{"runId":"5d3c...","status":"started","messageSeq":7}}
```

- **Acknowledge at once**, then run in the background. iOS allows 30 s plus bytes/32 ms for this request. FlutterClaw awaits the whole run.
- `runId` equals `idempotencyKey`.
- Attachment: `{type:"image", mimeType, fileName, content:<base64>}`.
- Business refusals are `INVALID_REQUEST`/`UNAVAILABLE` with `details.reason` among `session-incarnation-changed, active-leaf-changed, chat-session-busy, chat-input-failed, chat-request-conflict`.
- Slash commands arrive as ordinary messages (`/new`, `/stop`, `/model x`).

### 10.3 `chat` event

Schemas: Appendix A.3. Every payload has `runId, sessionKey, agentId?, seq, state`. This inner `seq` is the run's own counter, unrelated to the frame `seq`.

```json
{"type":"event","event":"chat","seq":12,"payload":{"runId":"5d3c","sessionKey":"agent:main:main","agentId":"main","seq":3,"state":"delta","deltaText":"Hola","message":{"role":"assistant","content":[{"type":"text","text":"Hola"}],"timestamp":1798300001000}}}
{"type":"event","event":"chat","seq":13,"payload":{"runId":"5d3c","sessionKey":"agent:main:main","agentId":"main","seq":5,"state":"delta","deltaText":", mundo"}}
{"type":"event","event":"chat","seq":14,"payload":{"runId":"5d3c","sessionKey":"agent:main:main","agentId":"main","seq":9,"state":"final","stopReason":"stop","message":{"role":"assistant","content":[{"type":"text","text":"Hola, mundo"}],"timestamp":1798300002000}}}
```

| state | Extra fields | Rules |
|---|---|---|
| `delta` | `deltaText`, `replace?:true`, `message?` | `message` is the **full accumulated** text. Required on the first delta per recipient and run, on any `replace`, and after any lost baseline |
| `final` | `message?`, `stopReason?`, `yielded?` | flush pending text first; omit `message` for a deliberately silent reply |
| `aborted` | `errorMessage?`, `stopReason?`, `message?` | after `chat.abort` |
| `error` | `errorMessage`, `errorKind` (`refusal, timeout, rate_limit, context_length, state_contention, unknown`), `errorDetail?`, `stopReason?` | |
| `status` | `phase`, `waitReason?`, `retry?` | progress before text. `waiting_for_model` only to clients with cap `model-wait-status` |

- Pacing is 75 ms (`LIVE_TEXT_PACING_MS`, `src/gateway/server-chat.ts:108`). Do not emit one frame per token. A slower 100-150 ms saves radio and CPU on a phone **[inference]**.
- Exactly one terminal state per run, always, including on a crash or an OS kill (emit it on recovery).
- Sending the full `message` in every delta is correct but costs O(n²) bytes on long answers. Start with it, then drop to `deltaText` only after tracking a baseline per connection **[inference]**.
- Live text buffer is capped at 500 000 characters.

### 10.4 `agent` event

`{runId, seq, stream, ts, data, sessionKey?, agentId?}`. Streams: `assistant` (`data.text` cumulative, `data.delta`), `thinking`, `tool`, `item`, `lifecycle` (`data.phase: start|end|error`), `notice`. Tool cards need `tool`: `data:{phase:"start"|"update"|"result", name, toolCallId, args?, ..}` (`src/agents/embedded-agent-subscribe.handlers.tools.start.ts:410-419`). Chat works without any `agent` events; you lose tool cards and thinking.

### 10.5 `chat.history`

Minimal response accepted by all clients:

```json
{"sessionKey":"agent:main:main","sessionId":"0d9f...","messages":[
 {"role":"user","content":[{"type":"text","text":"hola"}],"timestamp":1798300000500,"__openclaw":{"id":"m6","seq":6}},
 {"role":"assistant","content":[{"type":"text","text":"Hola, mundo"}],"timestamp":1798300002000,"__openclaw":{"id":"m7","seq":7,"runId":"5d3c"}}],
 "thinkingLevel":"off","hasMore":false}
```

- iOS strictly requires `sessionKey`. Android requires every element of `messages` to be an object with a string `role`.
- `messages` are oldest first; `timestamp` is epoch ms. `__openclaw.id`/`seq` are the stable identity used for dedupe.
- Full responses may add `defaults, sessionInfo, fastMode, verboseLevel, pendingInputs, inFlightRun, activity, deltaCursor, olderCursor, newerCursor, nextOffset, totalMessages, metadata` (`chat-history-handler.ts:614-640`, `src/gateway/chat-history-response-page.ts:341-359`).
- **`inFlightRun:{runId,text}` restores a live answer after a reconnect.** Implement it; phones reconnect constantly.
- **Omit `deltaCursor`** until delta history exists. When present, clients send `cursor` and expect `{kind:"delta",..}` or `{kind:"reset"}`. Never return `kind` on a full page.
- Paging: honour `limit` (max 1000) and `offset`; return `hasMore` and `nextOffset`. Honour `maxBytes` (default 512 KiB, max 6 MiB).

`chat.startup` (Control UI) = the same response plus `metadata` (the `chat.metadata` result), and it subscribes the connection to the session. For the `shortId` form return `{resolution:{ok:false,..}, messages:[]}` on a miss.

`chat.abort {sessionKey, runId?}` returns `{ok:true, aborted:boolean, runIds:[]}`; not finding a run is not an error (`chat-abort-handler.ts:219,267,392`).

`chat.metadata {agentId?, sessionKey?}` returns at least `{commands:[], models:[]}`.

### 10.6 Transcript and list updates

- `session.message`: `{sessionKey, agentId?, message, messageId?, messageSeq?}`, sent when a message is committed. Needed so that messages from other channels, or from another client, appear live.
- `sessions.changed`: `{sessionKey, agentId?, phase|reason, runId?, ts, session?:SessionRow}`. Phases `message, start, end, error`; reasons include `create, new, send, patch, delete, reset, groups` (`sessions-create.ts:868`). The bare `{sessionKey, phase:"message", ts}` is legal (`server-session-events.ts:449-456`) and makes clients refetch.
- `sessions.subscribe {}` must return `{"subscribed":true}`; the Control UI throws otherwise (`ui/src/lib/sessions/session-event-subscription.ts:39-50`).
- `sessions.messages.subscribe {key}` returns `{key:<canonical>}` and `..unsubscribe` returns `{ok:true}`.
- **Routing**: a client without cap `session-scoped-events` receives every chat event. The Control UI sends that cap; iOS sends `session-scoped-stream-deltas`. Honouring neither and broadcasting everything is safe because clients filter by `sessionKey`, but it wastes battery. Echo `session-scoped-stream-deltas` in `features.capabilities` only once you filter by subscription.

---

## 11. Other method families

Param schemas are in Appendix A; scope and verdict for each method in Appendix B. This section gives result shapes that are not in the schemas, and semantics.

**health** (`operator.read`; `server-methods/health.ts:29-40`): `{ok:true, ts, durationMs, channels:{}, channelOrder:[], channelLabels:{}, heartbeatSeconds, agents:[], sessions:{path:"", count, recent:[]}}`. All keys are present even when empty. Android accepts any success; iOS reads `ok`.

**health.ping** (`operator.read`, since 2026.12): `ok:true`, no payload.

**status**: `{runtimeVersion?, heartbeat:{defaultAgentId, agents:[]}, channelSummary:[], queuedSystemEvents:[], sessions:{paths:[], count, defaults:{model,contextTokens}, recent:[], byAgent:[]}, ...}` (`src/status/summary.ts:555-647`). `heartbeat, channelSummary, queuedSystemEvents, sessions` are the required four. FlutterClaw's `{state, currentSessionKey, activeConnections}` shares nothing with it.

**agents.list** `{}`: `{defaultId, mainKey, scope:"per-sender"|"global", agents:[{id, name?, identity?:{name?,emoji?,avatar?}, model?:{primary}, workspace?}]}`. **Android does not finish connecting until this succeeds with at least one selectable agent** (`NodeRuntime.kt`, `refreshAgentsFromGateway`).

**sessions.list**: `{ts, path, count, defaults:{modelProvider, model, contextTokens}, sessions:[SessionRow], hasMore?, nextOffset?, totalCount?}` (`src/shared/session-types.ts:61-86`). `SessionRow` requires only `key` and `kind`; send also `sessionId, label, displayName, derivedTitle, updatedAt, agentId, channel, status, model, modelProvider, totalTokens`, and `hasActiveRun` (in the gateway's row type, `src/gateway/session-utils.types.ts:82`, though not in the schema; the row is an open object).

**sessions.create** returns `{ok:true, key, sessionId, entry, runStarted}`; `{key}` alone satisfies the Control UI mock. **sessions.patch** `{key, label?, model?, thinkingLevel?, pinned?, archived?, ..}` returns `{ok:true, path, key, entry, resolved?}`; `null` clears a field. **sessions.delete** returns `{ok:true, key, deleted, archived:[]}`. `sessions.reset` and `sessions.compact` need `operator.admin`. `sessions.unsubscribe` was removed.

**models.list** `{view?: default|configured|provider-config|all, agentId?}`: `{models:[{id, name, provider, contextWindow?, reasoning?, available?}]}`. **models.authStatus**: `{ts, providers:[]}`. Never return key material.

**config.get** `{}`: `{path, exists, raw, parsed, resolved, valid, config, hash, issues:[], warnings:[], legacyIssues:[]}` (`src/config/types.openclaw.ts:107-129`). iOS and Android read `config.session.mainKey`, `config.session.scope` and `config.ui`. Redact secrets. **config.patch / set / apply** take `{raw, baseHash}`: a missing hash fails with `config base hash required; re-run config.get and retry`, a stale one with `config changed since last load; re-run config.get and retry` (`config-write-snapshot.ts:19-33`). `raw` is a JSON5 **string**, not an object. FlutterClaw's config is not OpenClaw's: serve a read-only projection and refuse writes **[inference]**.

**cron.list**: `{jobs:[CronJob], snapshotRevision, total, offset, limit, hasMore, nextOffset, deliveryPreviews?}` (`src/cron/service/list-page-types.ts:21-29`). **cron.runs**: `{entries:[], ..page}`. **cron.run** returns at once with `{ok:true, ran:boolean, reason?}` or an `enqueued` + `runId` form (`cron-run.ts:58-106`). Names are `cron.add` and `cron.remove`, never `create`/`delete`.

**tools.catalog** `{agentId?}`: `{agentId, profiles:[], groups:[{id,label,source:"core"|"plugin",tools:[{id,label,description,source,defaultProfiles:[]}]}]}`. **tools.invoke** replaces FlutterClaw's `tools.exec`.

**skills.status**: a report with `skills:[]`. `skills.bins` is a node-role method.

**system.info**: schema A.7; about 14 required fields. If you cannot fill it, do not advertise it: iOS calls it only when advertised.

**voicewake.get** returns `{triggers:string[]}`; **voicewake.set** `{triggers}` returns the same and broadcasts `voicewake.changed {triggers}`. **voicewake.routing.set** was removed.

**tts.status**: `{enabled, auto, provider, persona, personas:[], fallbackProvider, fallbackProviders:[], prefsPath, providerStates:[]}`. **tts.speak** `{text, ..}` returns `{audioBase64, provider, outputFormat, mimeType, fileExtension}`. **tts.convert** returns `audioPath`, a path on the gateway host and useless remotely; prefer `tts.speak`.

**talk.\***: `talk.config` (dynamic scope; secrets need `operator.talk.secrets`), `talk.catalog`, `talk.client.*` (client-owned realtime), `talk.session.*` (gateway relay), `talk.speak`. Without them the native apps fall back to local speech recognition plus `chat.send`.

**web.login.start / wait**: channel QR login (WhatsApp). `start {force?, timeoutMs?, accountId?}` returns `{qrDataUrl?, message, connected?}`; `wait {currentQrDataUrl?, ..}` long-polls and may return a rotated QR (`server-methods/web.ts:207-239`).

**exec approvals**: the server broadcasts `exec.approval.requested {id, request:{..}, createdAtMs, expiresAtMs}`; an operator answers `exec.approval.resolve {id, decision:"allow-once"|"allow-always"|"deny"}`; the server broadcasts `exec.approval.resolved`. `exec.approval.list` restores pending ones after reconnect. `approval.get/resolve` are the unified newer forms. This maps directly onto a FlutterClaw tool-confirmation prompt.

**gateway.identity.get**: `{deviceId, publicKey}`, the gateway's own Ed25519 identity.

**users.prefs.get** `{keys}`: iOS asks for `["ui.accent"]`, best effort. **users.self**: optional.

### 11.1 Nodes

This is what an OpenClaw phone gives to a gateway, and what FlutterClaw would do when acting as a node.

- Connect with `role:"node"`, `scopes:[]`, `client.mode:"node"`, `caps:[..]`, `commands:[..]`, `permissions:{name:bool}`.
- The server sends `node.invoke.request {id, nodeId, command, paramsJSON?, timeoutMs?, idempotencyKey?}`. **`paramsJSON` is a JSON string.** No frame `seq`.
- The node replies with the *method* `node.invoke.result {id, nodeId, ok, payload?|payloadJSON?, error?:{code,message}}`. Partial output goes through `node.invoke.progress`; cancellation arrives as `node.invoke.cancel`.
- `node.event {event, payload?|payloadJSON?}` for node-initiated events.
- Operators use `node.list` -> `{ts, nodes:[NodeListNode]}`, `node.describe {nodeId}`, `node.invoke {nodeId, command, params, timeoutMs, idempotencyKey}`.
- **Commands need a second approval** after device pairing (`node.pair.*`), and changing the declared set re-triggers it (`docs/gateway/pairing.md`).

Commands enabled by default (`src/gateway/node-command-policy.ts:29-112`). iOS: `camera.list, location.get, device.info, device.status, contacts.search, calendar.events, reminders.list, photos.latest, motion.activity, motion.pedometer, system.notify`. Android: `camera.list, location.get, notifications.list, notifications.actions, system.notify`, the `device.*` set, and further personal-data commands. **Blocked unless the gateway owner allows them** (`:87-96`): `camera.snap, camera.clip, camera.ptz.control, screen.record, contacts.add, calendar.add, reminders.add, sms.send, sms.search, health.summary`.

---

## 12. HTTP, discovery, TLS

### 12.1 HTTP on the same port (default 18789)

| Path | Default | Notes |
|---|---|---|
| `/health`, `/healthz` | on | liveness (`src/gateway/gateway-http-route-contracts.ts:2-3`) |
| `/ready`, `/readyz` | on | readiness |
| `POST /tools/invoke` | on | 2 MB body; `{tool, args, sessionKey?}` -> `{ok:true,result}`; 400/401/403/404/405/408/413/429/500/503 |
| `POST /v1/chat/completions`, `GET /v1/models`, `POST /v1/embeddings` | **off** | OpenAI-compatible. `model` is an **agent target**: `openclaw`, `openclaw/default`, `openclaw/<agentId>` |
| `POST /v1/responses` | **off** | OpenResponses |

Auth is `Authorization: Bearer <token or password>` and grants **every** operator scope, admin included; `x-openclaw-scopes` is ignored in token mode. Headers `x-openclaw-agent-id`, `x-openclaw-session-key`, `x-openclaw-model`. `tools/invoke` blocks `exec, spawn, shell, terminal, fs_write, fs_delete, fs_move, apply_patch, sessions_spawn, sessions_send, automations, gateway, plugins, nodes, computer, mobile_ui` by default.

For a phone, ship `/health` and, if wanted, `/v1/chat/completions` as opt-in. Leave `/tools/invoke` **off**: it is remote code execution behind one shared secret **[inference]**.

### 12.2 Bonjour

Service `_openclaw-gw._tcp` (`src/infra/bonjour-discovery.ts:79`). TXT keys: `role=gateway, displayName, lanHost=<host>.local, gatewayPort, transport=gateway, gatewayTls=1, gatewayTlsSha256, gatewayDirectReachable=1`, optionally `tailnetDns`. Android reads `lanHost, gatewayPort, gatewayTls, gatewayTlsSha256` (`GatewayDiscovery.kt:324-328`). Never put a token in TXT.

### 12.3 TLS rules in the mobile clients

- Android, discovered: TLS always, unless the host is loopback (`ConnectionManager.kt`, `resolveTlsParamsForEndpoint`). Manual: cleartext only for a local host with the TLS toggle off.
- iOS: TLS required unless `LoopbackHost.isLocalNetworkHost` (`GatewayConnectionController+Capabilities.swift:101`).
- A fingerprint from TXT is a hint. The user confirms it on first use and the app pins it.

So a phone gateway has two workable routes: **setup-code QR with `ws://<LAN IP>`** (no certificate, traffic readable on the LAN), or **a self-signed certificate** with `tlsFingerprint` in the QR and `gatewayTlsSha256` in TXT. The second is the right default **[inference]**.

---

## 13. T1: minimal set per client

"Must" means the client fails or disconnects without it. "Should" means a visible hole. Columns come from reading each client's startup path; the Control UI column is cross-checked with its own mock gateway (`ui/src/test-helpers/control-ui-e2e.ts:1380-1905`), whose fallback for any unlisted method is `{}`.

| Method / event | iOS | Android | Control UI | CLI |
|---|---|---|---|---|
| `connect.challenge`, `connect`, `hello-ok` | must | must | must | must |
| binary inbound frames | **must** | no | no | no |
| `tick` | must | must | must | long calls |
| `health` | **must** (`ok:true`) | must (chat shows unhealthy otherwise) | should | must (`openclaw health`) |
| `health.ping` | no | no | **must** | no |
| `status` | no | no | no | must (`openclaw status`) |
| `agents.list` | should | **must** | must | should |
| `sessions.list` | must | must | must | must |
| `sessions.subscribe` | should | should | **must** (`subscribed:true`) | no |
| `sessions.messages.subscribe` / `unsubscribe` | must for deltas* | should | must* | no |
| `chat.history` | must | must | must | TUI |
| `chat.startup` | no | no | must | no |
| `chat.metadata` | should | should | should | no |
| `chat.send`, `chat.abort` | must | must | must | TUI |
| `chat` event | must | must | must | TUI |
| `agent` | no | no | no | must (`openclaw agent`) |
| `config.get` | should | should | should | probe |
| `models.list` | needs capability | should | should | should |
| `system-presence` | no | no | no | probe |
| `voicewake.get`, `talk.config` | should | should | no | no |
| `device.pair.*` | should | should | should | `openclaw devices` |
| node role, `node.event`, `node.pending.pull/ack` | must for setup code | must for setup code | no | no |
| `sessions.create/patch/delete` | should | should | should | no |

\* Only if you filter deltas by subscription; broadcasting to all makes it a formality, but answer it successfully.

**The smallest list that covers all four:** `connect, health, health.ping, status, agents.list, sessions.list, sessions.subscribe, sessions.messages.subscribe, sessions.messages.unsubscribe, sessions.create, sessions.patch, sessions.delete, chat.history, chat.startup, chat.metadata, chat.send, chat.abort, models.list, config.get, agent, agent.wait, device.pair.list, device.pair.approve, device.pair.reject, node.event, node.pending.pull, node.pending.ack`, plus events `connect.challenge, tick, shutdown, health, chat, agent, session.message, sessions.changed, device.pair.requested, device.pair.resolved`.

### 13.1 iOS

Two sockets. (a) node: protocol 3..4, `openclaw-ios`/`node`, scopes `[]`, caps such as `screen, camera, voiceWake, location, device, talk, watch, photos, contacts, calendar, reminders, motion, health` (`GatewayConnectionController+Capabilities.swift:135-152`). (b) operator: protocol 4..4, mode `ui`, scopes `operator.read, operator.write, operator.talk.secrets, operator.approvals, operator.questions` and `operator.admin` when it holds a shared credential (`NodeAppModel.swift:5738-5776`).

After hello, on the operator socket: event subscription; `system.info` if advertised; `config.get`; `users.prefs.get`; `agents.list`; `talk.config`; `voicewake.get`; then a `health` poll with a 6 s timeout. Failure of the best-effort calls is tolerated. **Failure of `health` drops both sessions**, except that an authorization error turns the monitor off.

Session list decoding requires only `sessions[]`. Default RPC timeout 15 s. Backoff 500 ms doubling to 30 s.

### 13.2 Android

Two sockets, protocol 3..4 on both. Order after hello: `agents.list` (blocks "connected"), then `chat.history` for `mainSessionKey`, `sessions.subscribe` with null params, `users.self`, `config.get`, `voicewake.get`, approvals, and node/device lists if advertised (`NodeRuntime.kt:1452-1545`). Most features are gated on `features.methods`.

### 13.3 Control UI

- `client.id: openclaw-control-ui`, `mode: webchat`, v2 signature, 4..4, scopes `operator.admin, read, write, approvals, questions, pairing`.
- **Browser constraints.** WebCrypto Ed25519 needs a secure context, so a UI on `http://192.168.x.x` cannot produce a device identity and is refused by the official server. It must be opened from localhost or HTTPS, and the server must allow its `Origin`. An HTTPS page cannot open `ws://` to a LAN phone, so it needs `wss://`.
- Calls on load: `chat.startup`, `sessions.subscribe`, `sessions.list`, `agents.list {includeSessionPlacement:true}`, `models.list`, `users.self`, then per page. The sidebar health panel needs `operator.admin` (`sidebar-gateway-health.ts:119`).
- After inbound silence it sends `health.ping` (10 s timeout). See item 7 in section 1.
- If the phone serves the UI itself, `<basePath>/control-ui-config.json` is also needed (`src/gateway/control-ui-bootstrap-contract.ts:4`). `CONTROL_UI_BUILD_MISMATCH` applies only to same-host origins; omit `server.buildId` to avoid it **[inference]**. Bundling the UI is not recommended for v1.

### 13.4 CLI

`id: cli`, `mode: cli`, one connection per command (`src/gateway/call.ts:703-719`). For `openclaw agent`, a first response with `status:"accepted"` is treated as an ack, not the result (`packages/gateway-client/src/pending-request.ts:366`). The CLI asks for the least scope the method needs and retries on `MISSING_SCOPE`. Use `openclaw health --url ws://<ip>:18789 --token T`. `openclaw gateway probe` calls `health`, `status`, `system-presence` and `config.get` together (`src/gateway/probe.ts:514-518`), so one missing method fails the full probe. `openclaw agent` uses `agent` and expects **two responses with the same id**: `{runId, status:"accepted"}`, then the final result (`--expect-final`).

### 13.5 Reaction to unknown or missing methods

| Client | Behaviour |
|---|---|
| iOS | Mostly gated on `features.methods`. Falls back on exact `unknown method: question.list`, or a message containing `unknown method`/`unimplemented` |
| Android | Gated on `features.methods`. Exact-text fallbacks for `sessions.branches.list`, `question.list` |
| Control UI | Hides features through `isGatewayMethodAdvertised` (`ui/src/lib/gateway-methods.ts:15-33`); shows the error if a page is opened anyway; **fatal for `health.ping`** |
| CLI | Prints the error, exit code 1. `requiredMethods` checks `hello.features` and says `active gateway does not support required method "X"` |

### 13.6 Leniency policy for the Dart server **[inference]**

Ignore unknown request keys and unknown caps. Reject a wrong type, an unknown `role`, a bad signature, or a failed precondition. Use the exact error texts in 3.1. If you do not support `inputRunIds`, either ignore it or send exactly the text Android matches.

---

## 14. T3: changes since the March 2026 v3 that break FlutterClaw

FlutterClaw's gateway was last touched 2026-06-13 (`FC:` git log). v4 landed upstream on 2026-05-07 (commit `330ba1f`), so it was already out of date.

### 14.1 Protocol changes (`packages/gateway-protocol/CHANGELOG.md`)

| Change | When | Effect |
|---|---|---|
| Protocol 3 -> 4; `canvasHostUrl` replaced by `pluginSurfaceUrls` | 2026-05-07 | operators sending 4..4 refuse a v3 gateway |
| General clients at v3 rejected; nodes and probes keep v3 | 2026-07-06 | a v3 Dart operator client cannot connect |
| Setup-code pairing requires approval binding to the device (#81292) | 2026-05 | |
| `FORBIDDEN`/`MISSING_SCOPE` machine-readable errors (#110925) | 2026-07 | was free text |
| Typed `SessionRow`; spawn-lineage fields removed from `sessions.patch` (#111861) | 2026-07 | |
| Question items: `id` -> `questionId` (#111041) | 2026-07 | |
| Removed `terminal.text`, `sessions.compaction.get`, `sessions.unsubscribe`, `voicewake.routing.set` (#121387) | 2026-08 | |
| Removed `talk.session.join/startTurn/endTurn/cancelTurn` (#121387) | 2026-08 | |
| Removed `hello-ok.deviceAuthMigration`, `chat.send.expectedRunId` | 2026-08 | |
| `execSecurity`/`execAsk` rejected by `sessions.patch`; use `permissionMode` (#132740) | 2026-08 | |
| `health.ping` added; required by the Control UI | 2026-12 | |
| A2UI widgets retired; protocol briefly v5, reverted to v4 | 2026-10-24 | do not implement A2UI |

Whether each item was present at FlutterClaw's fork point was not checked against a March 2026 checkout: this clone is shallow. The table lists what the changelog dates after it.

### 14.2 Defects in the current implementation

File `FC:lib/core/gateway/gateway_server.dart` unless noted.

| # | Defect | Where | Fix |
|---|---|---|---|
| 1 | Binary frames silently dropped: iOS and macOS can never connect | `_handleMessage`, `if (message is! String) return;` | accept `List<int>` |
| 2 | `hello-ok` lacks `server, features, snapshot, auth, maxPayload, maxBufferedBytes`; `protocol: 3` | `_handleConnect` | 4.4 |
| 3 | Token read from `params.token`; clients send `params.auth.token` | `_handleConnect` (`:371`) | 6 |
| 4 | Device read from `params.deviceId`; `device` ignored, so no signature, nonce, pairing or device tokens | `:379` | 5, 7 |
| 5 | No scopes. Any authenticated client can run `tools.exec` and `config.patch` | `_handleMethod` | 8 |
| 6 | Failed auth leaves the socket open: unlimited guesses, no rate limit, non-constant-time compare | `_handleRequest`, `:371` | close 1008, back off |
| 7 | Errors have no `code`, and leak `toString()` of exceptions | `_handleRequest` | 3.1 |
| 8 | Unknown method yields `UnimplementedError` text | `_handleMethod` default | `unknown method: X` |
| 9 | No `tick`: clients drop the socket after 2 x interval | absent | 9 |
| 10 | No events reach clients: `broadcast()` has no `seq` and nothing feeds it chat | `broadcast` | 9, 10 |
| 11 | `chat.send` needs `{channelType, chatId, text}`; blocks until the run ends; returns `{messageId, sessionKey}` | `_handleChatSend`, `FC:lib/core/gateway/protocol.dart:256-298` | 10.2 |
| 12 | No `chat.history`, `chat.abort` or streaming | absent | 10 |
| 13 | `sessions.list` returns a bare array | `_handleSessionsList` | 11 |
| 14 | Non-existent names: `sessions.history, sessions.rename, agents.send, agents.messages, agents.switch, tools.exec, cron.create, cron.delete` | `_handleMethod` | `chat.history, sessions.patch{label}, chat.send, (none), (none), tools.invoke, cron.add, cron.remove` |
| 15 | snake_case params (`session_key`, `agent_id`); upstream is camelCase | throughout | |
| 16 | `status`, `agents.list`, `tools.catalog`, `config.get` shapes differ | handlers | 11 |
| 17 | `stateVersion` typed `int`; it is an object | `protocol.dart:28,53` | |
| 18 | Bad JSON ignored; unsafe casts throw | `protocol.dart`, `tryParse` | 1007 / 1008 |
| 19 | No size cap, backpressure, handshake timeout or ping | absent | 4.2, 9 |
| 20 | Process-wide `_state`, `_currentSessionKey`: wrong with two sessions | `_handleChatSend` | per-run state |
| 21 | Loopback bind by default, no setup code, no Bonjour, no TLS: no official phone can find or reach it | `_validatedHost`, config | 7.2, 12 |

**Conclusion: replace, do not patch.** The frame envelope and the challenge are the only parts that survive, and no official client can complete a handshake with the present server.

---

## 15. Where docs and code disagree

| Topic | Docs | Code |
|---|---|---|
| `tickIntervalMs` | 15000 (`docs/gateway/protocol/handshake.md:91`) | 30000 (`server-constants.ts:6`) |
| `client.mode` | `"operator"` (`handshake.md:44`) | not in the enum; use `ui`, `cli`, `backend`.. |
| node client id | `"ios-node"` (`handshake.md:238`) | not in the enum; `openclaw-ios`, `node-host` |

FlutterClaw's `ConnectClient` comments (`operator`/`node` modes) follow the docs example, so its client would be rejected.

---

## 16. Dart operator client checklist

1. Open the socket, wait for `connect.challenge` (30 s), then send `connect` with protocol 4..4, an allowed client id and mode, and a v3 signature over the server's `ts` and `nonce`.
2. Credential order (`packages/gateway-client/src/connect-auth.ts`): explicit token; else stored device token; bootstrap token only if neither exists. On `AUTH_TOKEN_MISMATCH` with `canRetryWithDeviceToken`, retry once with the stored token, only on a trusted endpoint.
3. Persist `auth.deviceToken` per (gateway, role) in secure storage, and every entry of `auth.deviceTokens`.
4. Gate every feature on `features.methods`, `features.capabilities` and `auth.scopes`.
5. Request timeout 30 s; reconnect 1 s doubling to 30 s with jitter; honour `retryAfterMs`; stop on the codes in 6.2.
6. Watch for silence over 2 x `tickIntervalMs`, then close 4000 and reconnect. Suspend the watchdog while the app is backgrounded.
7. Track frame `seq`; on a gap, process a terminal `chat` event, then reconnect.
8. Rebuild text from `message` when present; otherwise append `deltaText`; honour `replace`. Reconcile with `final`, then `chat.history`.
9. Reuse one `idempotencyKey` across retries of the same send.
10. Send only schema keys; the server is strict. On `NOT_PAIRED`, show `requestId` and wait.

---

## Appendix A. Schemas (generated)

Printed from the TypeBox source by a small tool, in TypeScript-like notation. An object without `/*open*/` is closed (`additionalProperties:false`). `integer<min:0>` etc. are validator constraints. `…` marks a depth cut. Native Swift and Kotlin models are generated from the same schemas, so required fields are strict-decode requirements on iOS.

All 1227 schemas as JSON Schema: `/tmp/claude-0/s/995877524076/scratchpad/oc-schema/tool/schemas.json` (scratch file, not durable; copy it if you want it as a test fixture).

### A.1 Connection

```ts
ConnectParams = {
  minProtocol: integer<min:1>
  maxProtocol: integer<min:1>
  client: {
    id: "webchat-ui"|"openclaw-control-ui"|"openclaw-browser-copilot"|"openclaw-tui"|"webchat"|"cli"|"gateway-client"|"openclaw-macos"|"openclaw-linux"|"openclaw-ios"|"openclaw-watchos"|"openclaw-android"|"node-host"|"openclaw-worker"|"test"|"fingerprint"|"openclaw-probe"
    displayName?: string<minLen:1>
    version: string<minLen:1>
    buildId?: string<minLen:1,maxLen:96>
    platform: string<minLen:1>
    deviceFamily?: string<minLen:1>
    modelIdentifier?: string<minLen:1>
    timeZone?: string<minLen:1,maxLen:64>
    mode: "webchat"|"cli"|"ui"|"backend"|"node"|"worker"|"probe"|"test"
    instanceId?: string<minLen:1>
  }
  caps?: Array<string<minLen:1>><default:[]>
  includeSessionMessageBodies?: boolean
  commands?: Array<string<minLen:1>>
  computerUse?: unknown
  workerRuns?: {
    bundleHash: string<minLen:64,maxLen:64,pattern:"^[a-f0-9]{64}$">
    openclawVersion: string<minLen:1,maxLen:128>
    protocolFeatures: Array<string<minLen:1,maxLen:128>><maxItems:64,uniqueItems:true>
    bundlePrewarm?: integer<min:1,max:9007199254740991>
  }
  permissions?: Record<string,boolean>
  pathEnv?: string
  role?: string<minLen:1>
  scopes?: Array<string<minLen:1>>
  modelCatalog?: { agentId?: string<minLen:1>; sessionKey?: string<minLen:1> } | { agentId?: string<minLen:1>; shortId: string<minLen:1>; slugHint?: string<minLen:1> }
  knownModelCatalogRevision?: "" | string<pattern:"^[A-Za-z0-9_-]{43}$">
  device?: {
    id: string<minLen:1>
    publicKey: string<minLen:1>
    signature: string<minLen:1>
    signedAt: integer<min:0>
    nonce: string<minLen:1>
  }
  auth?: {
    token?: string
    bootstrapToken?: string
    deviceToken?: string
    password?: string
    approvalRuntimeToken?: string
    agentRuntimeIdentityToken?: string
  }
  locale?: string
  userAgent?: string
}

HelloOk = {
  type: "hello-ok"
  protocol: integer<min:1>
  server: {
    version: string<minLen:1>
    buildId?: string<minLen:1,maxLen:96>
    commit?: string<pattern:"^[0-9a-f]{7,40}$">
    builtAt?: string<minLen:1>
    bootId?: string<minLen:1,maxLen:96>
    controlUiBuildSource?: "bundled" | "configured"
    connId: string<minLen:1>
  }
  features: {
    catalogRevision?: string<pattern:"^[A-Za-z0-9_-]{43}$">
    catalogUnchanged?: unknown
    methods: Array<string<minLen:1>>
    events: Array<string<minLen:1>>
    capabilities?: Array<string<minLen:1>>
  } | {
    catalogRevision: string<pattern:"^[A-Za-z0-9_-]{43}$">
    catalogUnchanged: true
    methods: Array<string<minLen:1>><maxItems:0>
    events: Array<string<minLen:1>><maxItems:0>
    capabilities?: unknown
  }
  snapshot: {
    suspension?: { phase: "accepting" | "preparing" | "draining" | "prepared" }
    presence: Array<{
      connectionId?: string<minLen:1>
      host?: string<minLen:1>
      clientId?: string<minLen:1>
      ip?: string<minLen:1>
      version?: string<minLen:1>
      platform?: string<minLen:1>
      deviceFamily?: string<minLen:1>
      modelIdentifier?: string<minLen:1>
      timeZone?: string<minLen:1>
      mode?: string<minLen:1>
      lastInputSeconds?: integer<min:0>
      reason?: string<minLen:1>
      tags?: Array<string<minLen:1>>
      text?: string
      ts: integer<min:0>
      onlineSince?: integer<min:0>
      lastActivityAt?: integer<min:0>
      connectionLastActivityAt?: integer<min:0>
      deviceId?: string<minLen:1>
      roles?: Array<string<minLen:1>>
      scopes?: Array<string<minLen:1>>
      instanceId?: string<minLen:1>
      user?: {
        id: string<minLen:1>
        identity?: { type: "profile"; id: string<minLen:1> }
        email?: string<minLen:1>
        name?: string<minLen:1>
        avatarUrl?: string<minLen:1>
        isGuest?: boolean
      }
      watchedSessions?: Array<string<minLen:1>>
    }>
    health: {
      ok?: true
      coreReady?: boolean
      ts?: integer<min:0>
      durationMs?: integer<min:0>
      eventLoop?: {
        degraded: boolean
        degradedSinceMs?: integer<min:0> | null
        reasons: Array<"event_loop_delay" | "event_loop_utilization" | "cpu">
        intervalMs: number<min:0>
        delayP99Ms: number<min:0>
        delayMaxMs: number<min:0>
        utilization: number<min:0>
        cpuCoreRatio: number<min:0>
        cpuBreakdown?: {
          mainThreadCoreRatio?: number<min:0>
          workerCoreRatio?: number<min:0>
          otherThreadsCoreRatio?: number<min:0>
          hostUtilization?: number<min:0,max:1>
          hostCpuCount?: integer<min:1>
        }
      }
      plugins?: {
        loaded: Array<string>
        errors: Array<{
          id: string
          origin: string
          activated: boolean
          activationSource?: string
          activationReason?: string
          failurePhase?: string
          error: string
        }>
        unavailable?: Array<{
          id: string
          state: "configured-unavailable"
          diagnostic: { kind: "plugin-verification"; reason: string; detail: string }
        }>
      }
      contextEngines?: {
        quarantined: Array<{ engineId: string; owner?: string; operation: string; reason: string; failedAt: integer<min:0> }>
      }
      deliveryQueues?: {
        failed: Array<{
          queueName: string
          count: integer<min:0>
          oldestFailedAt?: integer<min:0>
          retainedCount?: integer<min:0>
          oldestUnresolvedAt?: integer<min:0>
        }>
        ingressFailed?: Array<{ channelId: string; accountId: string; count: integer<min:0>; oldestFailedAt?: integer<min:0> }>
        ingressPressure?: Array<{
          channelId: string
          accountId: string
          laneCount: integer<min:0>
          pendingCount: integer<min:0>
          claimedCount: integer<min:0>
          blockedCount: integer<min:0>
          oldestReceivedAt: integer<min:0>
        }>
      }
      modelPricing?: {
        state: "ok" | "degraded" | "disabled"
        sources: Array<{
          source: "openrouter" | "litellm" | "bootstrap" | "refresh"
          state: "ok" | "degraded"
          lastFailureAt?: integer<min:0>
          detail?: string
        }>
        lastFailureAt?: integer<min:0>
        detail?: string
      }
      configReload?: { hotReloadStatus: "active" | "disabled" }
      childRuntime?: { execPath: string; available: boolean }
      channels?: Record<string,unknown>
      channelOrder?: Array<string>
      channelLabels?: Record<string,string>
      heartbeatSeconds?: integer<min:0>
      defaultAgentId?: string
      agents?: Array<{
        agentId: string
        name?: string
        isDefault: boolean
        heartbeat: {
          enabled: boolean
          every: string
          everyMs: integer<min:0> | null
          prompt: string
          target: string
          model?: string
          session?: string
          ackMaxChars: integer<min:0>
        }
        sessions: {
          path: string
          count: integer<min:0>
          recent: Array<{ key: string; updatedAt: integer<min:0> | null; age: integer<min:0> | null }>
        }
      }>
      sessions?: {
        path: string
        count: integer<min:0>
        recent: Array<{ key: string; updatedAt: integer<min:0> | null; age: integer<min:0> | null }>
      }
    }
    stateVersion: { presence: integer<min:0>; health: integer<min:0> }
    uptimeMs: integer<min:0>
    appliedConfigHash?: string<minLen:1> | null
    configPath?: string<minLen:1>
    stateDir?: string<minLen:1>
    sessionDefaults?: {
      defaultAgentId: string<minLen:1>
      modelConfigured?: boolean
      ownership?: "sole" | "legacy" | "explicit"
      selectionRequired?: boolean
      mainKey: string<minLen:1>
      mainSessionKey: string<minLen:1>
      scope?: string<minLen:1>
    }
    controlUiIdentityUrl?: string<minLen:1>
    authMode?: "none" | "token" | "password" | "trusted-proxy"
    bindHost?: string<minLen:1>
    tailscaleMode?: "off" | "serve" | "funnel"
    updateAvailable?: {
      currentVersion: string<minLen:1>
      latestVersion: string<minLen:1>
      channel: string<minLen:1>
      currentSha?: string<minLen:1>
      upstreamRef?: string<minLen:1>
      upstreamSha?: string<minLen:1>
      repositoryUrl?: string<minLen:1>
      commitsBehind?: integer<min:0>
      commits?: Array<{ sha: string<minLen:1>; subject: string<maxLen:120> }><maxItems:5>
    }
    updateSchedule?: {
      channel: string<minLen:1>
      autoEnabled: boolean
      install?: {
        kind: "package" | "git" | "immutable" | "unknown"
        git?: {
          currentSha?: string<minLen:1>
          upstreamSha?: string<minLen:1>
          repositoryUrl?: string<minLen:1>
          commitAtMs?: integer<min:0>
          installedAtMs?: integer<min:0>
          status: "current"
        } | {
          currentSha?: string<minLen:1>
          upstreamSha?: string<minLen:1>
          repositoryUrl?: string<minLen:1>
          commitAtMs?: integer<min:0>
          installedAtMs?: integer<min:0>
          status: "behind"
          commitsBehind: integer<min:1>
        } | {
          currentSha?: string<minLen:1>
          upstreamSha?: string<minLen:1>
          repositoryUrl?: string<minLen:1>
          commitAtMs?: integer<min:0>
          installedAtMs?: integer<min:0>
          status: "ahead"
          commitsAhead: integer<min:1>
        } | {
          currentSha?: string<minLen:1>
          upstreamSha?: string<minLen:1>
          repositoryUrl?: string<minLen:1>
          commitAtMs?: integer<min:0>
          installedAtMs?: integer<min:0>
          status: "diverged"
          commitsAhead: integer<min:1>
          commitsBehind: integer<min:1>
        } | {
          currentSha?: string<minLen:1>
          upstreamSha?: string<minLen:1>
          repositoryUrl?: string<minLen:1>
          commitAtMs?: integer<min:0>
          installedAtMs?: integer<min:0>
          status: "unavailable"
          reason: "fetch-failed" | "no-upstream" | "no-upstream-sha" | "comparison-failed" | "git-unavailable"
        }
        immutable?: {
          root: string<minLen:1>
          currentSha: string<pattern:"^[a-f0-9]{40}$">
          currentPath: string<minLen:1>
          activationEnabled?: boolean
          releaseRetention?: {
            version: 1
            mode: "inspect"
            keepVerifiedGenerations: 3
            pins: Array<{ sha: string<pattern:"^[a-f0-9]{40}$">; identity: string<minLen:1> }>
            generations: Array<{
              sha: string<pattern:"^[a-f0-9]{40}$">
              path: string<minLen:1>
              identity: string<minLen:1>
              buildDigest: string<pattern:"^[a-f0-9]{64}$">
              publishedRevision: integer<min:0>
              verifiedRevision: … | …
            }>
          }
          activation?: {
            operationId: string<format:"uuid">
            phase: "prepared" | "draining" | "stopping" | "stopped" | "publishing" | "starting" | "verifying" | "rollback-stopping" | "rollback-publishing" | "rollback-starting" | "rolled-back" | "recovery-required"
            previousSha: string<pattern:"^[a-f0-9]{40}$">
            candidateSha: string<pattern:"^[a-f0-9]{40}$">
            failure?: string<minLen:1>
            recoveryCommand?: string<minLen:1>
          }
          lastActivation?: {
            operationId: string<format:"uuid">
            outcome: "succeeded" | "rolled-back"
            selectedSha: string<pattern:"^[a-f0-9]{40}$">
            verifiedAtMs: integer<min:0>
            gateway?: { pid: integer<min:1>; bootId: string<minLen:1>; version: string<minLen:1>; buildId: string<minLen:1> }
          }
          prepared?: {
            sha: string<pattern:"^[a-f0-9]{40}$">
            path: string<minLen:1>
            buildDigest: string<pattern:"^[a-f0-9]{64}$">
            preparedAtMs: integer<min:0>
          }
        }
      } | {
        kind: "host"
        owner?: {
          schemaVersion: 1
          owner: "macos-app" | "desktop-app" | "container-image" | "immutable-deployer"
          displayName: string<pattern:"\\S">
          updateHint: string<pattern:"\\S">
        }
        git?: unknown
        immutable?: unknown
      }
      target?: { kind: "package"; version: string<minLen:1> } | { kind: "git"; upstreamRef: string<minLen:1>; upstreamSha: string<minLen:1>; commitsBehind: integer<min:0> }
      campaign?: {
        id: string<minLen:1>
        state: "waiting-for-idle" | "countdown" | "applying"
        announcedAtMs: integer<min:0>
        applyAtMs?: integer<min:0>
        holdUntilMs?: integer<min:0>
        forceAtMs: integer<min:0>
        updatedAtMs: integer<min:0>
      }
    }
  }
  controlUiUrl?: string<minLen:1>
  controlUiClawUrl?: string<minLen:1>
  controlUiBasePath?: string<minLen:1>
  controlUiTabs?: Array<{
    pluginId: string<minLen:1>
    id: string<minLen:1>
    label: string<minLen:1>
    description?: string
    icon?: string
    path?: string
    placement?: string
    slug?: string<maxLen:64,pattern:"^[a-z0-9]+(?:-[a-z0-9]+)*$">
    requiresGatewayAuth?: boolean
    group?: "control" | "agent"
    order?: number
  }>
  controlUiWidgetKinds?: Array<{ pluginId: string<minLen:1>; kind: string<minLen:1>; label: string<minLen:1> }>
  controlUiLinkReaders?: Array<{
    pluginId: string<minLen:1>
    id: string<minLen:1>
    label: string<minLen:1>
    icon?: string
    linkReader: {
      hosts: Array<string<minLen:1,maxLen:253>><minItems:1,maxItems:16>
      pathPattern: string<minLen:2,maxLen:1024>
      detailMethod: string<minLen:1,maxLen:128>
      previewMethod?: string<minLen:1,maxLen:128>
      imageMethod?: string<minLen:1,maxLen:128>
      sessionScoped?: boolean
      progressive?: boolean
    }
  }>
  pluginSurfaceUrls?: Record<string,string<minLen:1>>
  auth: {
    method?: "none" | "token" | "password" | "tailscale" | "device-token" | "bootstrap-token" | "trusted-proxy"
    deviceToken?: string<minLen:1>
    recoveryMigrationAllowed?: true
    recoveryScope?: string<minLen:1>
    role: string<minLen:1>
    scopes: Array<string<minLen:1>>
    roleAllowsAdmin?: boolean
    profileActivityViewerId?: string<minLen:1,maxLen:128> | null
    sessionCap?: "write" | "suggest" | "view" | "invited" | "none"
    issuedAtMs?: integer<min:0>
    deviceTokens?: Array<{
      deviceToken: string<minLen:1>
      role: string<minLen:1>
      scopes: Array<string<minLen:1>>
      issuedAtMs: integer<min:0>
    }>
  }
  policy: {
    maxPayload: integer<min:1>
    maxBufferedBytes: integer<min:1>
    tickIntervalMs: integer<min:1>
    attachments?: { maxBytes: integer<min:1>; maxImageBytes: integer<min:1>; maxVideoUploadBytes?: integer<min:1> }
    allowedSessionVisibilities?: Array<"shared" | "read-only" | "suggest" | "draft">
    hasMultipleSessionSharingIdentities?: boolean
  }
}

PresenceEntry = {
  connectionId?: string<minLen:1>
  host?: string<minLen:1>
  clientId?: string<minLen:1>
  ip?: string<minLen:1>
  version?: string<minLen:1>
  platform?: string<minLen:1>
  deviceFamily?: string<minLen:1>
  modelIdentifier?: string<minLen:1>
  timeZone?: string<minLen:1>
  mode?: string<minLen:1>
  lastInputSeconds?: integer<min:0>
  reason?: string<minLen:1>
  tags?: Array<string<minLen:1>>
  text?: string
  ts: integer<min:0>
  onlineSince?: integer<min:0>
  lastActivityAt?: integer<min:0>
  connectionLastActivityAt?: integer<min:0>
  deviceId?: string<minLen:1>
  roles?: Array<string<minLen:1>>
  scopes?: Array<string<minLen:1>>
  instanceId?: string<minLen:1>
  user?: {
    id: string<minLen:1>
    identity?: { type: "profile"; id: string<minLen:1> }
    email?: string<minLen:1>
    name?: string<minLen:1>
    avatarUrl?: string<minLen:1>
    isGuest?: boolean
  }
  watchedSessions?: Array<string<minLen:1>>
}

TickEvent = { ts: integer<min:0> }

ShutdownEvent = { reason: string<minLen:1>; restartExpectedMs?: integer<min:0>; updateRunId?: string<minLen:1> }

```

### A.2 Pairing and tokens

```ts
DevicePairListParams = {}

DevicePairApproveParams = { requestId: string<minLen:1> }

DevicePairRejectParams = { requestId: string<minLen:1> }

DevicePairRemoveParams = { deviceId: string<minLen:1> }

DevicePairRenameParams = { deviceId: string<minLen:1>; label: string<minLen:1,maxLen:64> }

DevicePairSetupCodeParams = {
  publicUrl?: string<minLen:1>
  preferRemoteUrl?: boolean
  includeQr?: boolean
  bootstrapProfile?: "limited"|"node"|"voice-node"
  joinUrl?: true
}

DevicePairSetupCodeResult = {
  setupId?: string<minLen:1,maxLen:128>
  setupCode: string<minLen:1>
  joinUrl?: string<minLen:1>
  command?: string<minLen:1>
  serviceCommand?: string<minLen:1>
  installedCommand?: string<minLen:1>
  versionNote?: string<minLen:1>
  qrDataUrl?: string<maxLen:16384,pattern:"^data:image/png;base64,">
  gatewayUrl: string<minLen:1>
  gatewayUrls?: Array<string<minLen:1>><minItems:2,maxItems:8,uniqueItems:true>
  auth: "token" | "password" | "trusted-proxy"
  urlSource: string<minLen:1>
  access?: "full" | "limited" | "node"
  accessDowngraded?: boolean
  expiresAtMs?: integer<min:0>
}

DevicePairSetupStatusResult = {
  completion?: {
    setupId: string<minLen:1,maxLen:128>
    deviceId: string<minLen:1>
    deviceName?: string<minLen:1>
    access: "full" | "limited" | "node"
    ts: integer<min:0>
  }
  deliveryUncertain?: {
    setupId: string<minLen:1,maxLen:128>
    deviceId: string<minLen:1>
    deviceName?: string<minLen:1>
    access: "full" | "limited" | "node"
    ts: integer<min:0>
  }
}

DeviceTokenRotateParams = { deviceId: string<minLen:1>; role: string<minLen:1>; scopes?: Array<string<minLen:1>> }

DeviceTokenRevokeParams = { deviceId: string<minLen:1>; role: string<minLen:1> }

DevicePairRequestedEvent = {
  requestId: string<minLen:1>
  deviceId: string<minLen:1>
  publicKey: string<minLen:1>
  displayName?: string<minLen:1>
  platform?: string<minLen:1>
  deviceFamily?: string<minLen:1>
  clientId?: string<minLen:1>
  clientMode?: string<minLen:1>
  browserOrigin?: string<minLen:1>
  role?: string<minLen:1>
  roles?: Array<string<minLen:1>>
  scopes?: Array<string<minLen:1>>
  remoteIp?: string<minLen:1>
  silent?: boolean
  isRepair?: boolean
  ts: integer<min:0>
}

DevicePairResolvedEvent = { requestId: string<minLen:1>; deviceId: string<minLen:1>; decision: string<minLen:1>; ts: integer<min:0> }

DevicePairSetupCompletedEvent = {
  setupId: string<minLen:1,maxLen:128>
  deviceId: string<minLen:1>
  deviceName?: string<minLen:1>
  access: "full" | "limited" | "node"
  ts: integer<min:0>
}

```

### A.3 Chat and agent

```ts
ChatSendParams = {
  sessionKey: string<minLen:1,maxLen:512>
  agentId?: string<minLen:1>
  sessionId?: string<minLen:1>
  expectedSessionId?: string<minLen:1>
  requireIdle?: true
  retryAbortedAttempt?: string<minLen:1>
  message: string
  mentions?: Array<{
    profileId: string<minLen:1,maxLen:256>
    access?: "read" | "suggest" | "send"
    start: integer<min:0,max:9007199254740991>
    end: integer<min:1,max:9007199254740991>
  }><maxItems:10>
  appContext?: Array<{
    title: string<minLen:1,maxLen:200>
    uri?: string<maxLen:2048>
    icon?: string<maxLen:8192>
    description?: string<maxLen:4096>
  }><minItems:1,maxItems:16>
  workContext?: {
    page: string<minLen:1,maxLen:64>
    title?: string<maxLen:96>
    sessionKey?: string<maxLen:192>
    sessionId?: string<maxLen:64>
    agentId?: string<maxLen:64>
    workspace?: string<maxLen:224>
    file?: string<maxLen:224>
    selection?: string<maxLen:640>
    detail?: Record<string,string<maxLen:128>>
  }
  intent?: {
    kind: "session-goal-start"
    version: 1
    issuedAtMs: integer<min:0>
    expectedCompletedGoal?: { id: string<minLen:1>; updatedAt: number } /*open*/
  }
  useTalkSettings?: true
  thinking?: string
  fastMode?: boolean | "auto" | "ultrafast"
  fastAutoOnSeconds?: integer<min:1>
  queueMode?: "steer"|"followup"|"collect"|"interrupt"
  deliver?: boolean
  originatingChannel?: string
  originatingTo?: string
  originatingAccountId?: string
  originatingThreadId?: string
  replyToId?: string<minLen:1>
  attachments?: Array<{ /*open*/
    recordingRevision?: string<minLen:1,maxLen:128>
    type?: string
    mimeType?: string
    fileName?: string
    origin?: "paste" | "file"
    videoUploadId?: string<minLen:1,maxLen:64>
    content?: unknown
    sizeBytes?: number
    durationMs?: number
    width?: number
    height?: number
  }>
  toolBindings?: Record<string,unknown>
  timeoutMs?: integer<min:0>
  systemInputProvenance?: {
    kind: "external_user"|"inter_session"|"internal_system"
    originSessionId?: string
    sourceSessionKey?: string
    sourceChannel?: string
    sourceTool?: string
    sourceRole?: "subagent"
    sourceRelation?: "parent"
    sourcePromptPrefix?: string
    sourceSummary?: string
    jobId?: string
    runId?: string
  }
  systemProvenanceReceipt?: string
  suppressCommandInterpretation?: boolean
  widgetPrompt?: true
  expectedLeafEntryId?: string<minLen:1> | null
  expectedSessionRoutingContract?: string<minLen:1>
  expectedPermissionMode?: "read-only" | "guarded" | "workspace" | "full" | null
  expectedToolOverrides?: {
    mcpServers?: Record<string,boolean>
    mcpToolsDeny?: Record<string,Array<string<minLen:1>>>
    skills?: Record<string,boolean>
    webSearch?: boolean
  } | null
  idempotencyKey: string<minLen:1>
}

ChatHistoryParams = {
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  resumeToolEventsForRun?: string<minLen:1,maxLen:256>
  cursor?: string
  knownState?: {
    pendingInputs?: string<minLen:1,maxLen:64>
    sessionInfo?: string<minLen:1,maxLen:64>
    commands?: string<minLen:1,maxLen:64>
  }
  limit?: integer<min:1,max:1000>
  maxBytes?: integer<min:1024>
  offset?: integer<min:0>
  pendingBefore?: integer<min:1>
  inputRunIds?: Array<string<minLen:1,maxLen:256>><minItems:1,maxItems:50,uniqueItems:true>
  messageId?: string<minLen:1>
  sessionId?: string<minLen:1>
  maxChars?: integer<min:1,max:500000>
  toolResultMaxChars?: integer<min:1,max:500000>
}

ChatStartupParams = {
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  resumeToolEventsForRun?: string<minLen:1,maxLen:256>
  cursor?: string
  knownState?: {
    pendingInputs?: string<minLen:1,maxLen:64>
    sessionInfo?: string<minLen:1,maxLen:64>
    commands?: string<minLen:1,maxLen:64>
  }
  limit?: integer<min:1,max:1000>
  maxBytes?: integer<min:1024>
  offset?: integer<min:0>
  pendingBefore?: integer<min:1>
  inputRunIds?: Array<string<minLen:1,maxLen:256>><minItems:1,maxItems:50,uniqueItems:true>
  messageId?: string<minLen:1>
  sessionId?: string<minLen:1>
  maxChars?: integer<min:1,max:500000>
  toolResultMaxChars?: integer<min:1,max:500000>
} | {
  shortId: string<minLen:1>
  slugHint?: string<minLen:1>
  agentId: string<minLen:1>
  limit?: integer<min:1,max:1000>
  maxBytes?: integer<min:1024>
  toolResultMaxChars?: integer<min:1,max:500000>
}

ChatMetadataParams = {
  agentId?: string<minLen:1>
  includeModels?: boolean
  ifRevision?: string<minLen:1>
  authProfileId?: string<minLen:1,maxLen:256>
  sessionKey?: string<minLen:1>
}

ChatAbortParams = {
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  sessionId?: string<minLen:1>
  runId?: string<minLen:1>
  preserveSideRuns?: boolean
  discardPendingInput?: boolean
  userInitiated?: boolean
}

ChatInjectParams = {
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  message: string<minLen:1>
  label?: string<maxLen:100>
}

ChatMessageGetParams = {
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  sessionId?: string<minLen:1>
  messageId: string<minLen:1>
  maxChars?: integer<min:1,max:8000000>
}

ChatDeltaEvent = {
  runId: string<minLen:1>
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  seq: integer<min:0>
  state: "delta"
  message?: unknown
  deltaText: string
  replace?: boolean
  usage?: unknown
}

ChatFinalEvent = {
  runId: string<minLen:1>
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  seq: integer<min:0>
  state: "final"
  message?: unknown
  usage?: unknown
  stopReason?: string
  yielded?: true
}

ChatAbortedEvent = {
  runId: string<minLen:1>
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  seq: integer<min:0>
  state: "aborted"
  localModelMayStillBeFinishing?: true
  message?: unknown
  errorMessage?: string
  stopReason?: string
}

ChatErrorEvent = {
  runId: string<minLen:1>
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  seq: integer<min:0>
  state: "error"
  message?: unknown
  errorMessage?: string
  errorKind?: "refusal" | "timeout" | "rate_limit" | "context_length" | "state_contention" | "unknown"
  suppressErrorNotice?: boolean
  errorDetail?: {
    provider?: string<maxLen:300>
    model?: string<maxLen:300>
    failoverReason?: string<maxLen:300>
    rateLimitResetAt?: number<max:8640000000000000,exclusiveMinimum:0>
    providerRuntimeFailureKind?: string<maxLen:300>
    providerErrorCode?: string<maxLen:300>
    providerErrorType?: string<maxLen:300>
    httpStatus?: integer<min:100,max:599>
    providerErrorMessagePreview?: string<maxLen:300>
  }
  usage?: unknown
  stopReason?: string
}

ChatStatusEvent = {
  runId: string<minLen:1>
  sessionKey: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  seq: integer<min:0>
  state: "status"
  phase: "waiting_for_state" | "preparing_workspace" | "naming_worktree" | "preparing_worktree_base" | "creating_worktree" | "running_setup" | "provisioning_environment" | "preparing_context" | "memory_flushing" | "starting_model" | "waiting_for_model"
  waitReason?: "response" | "slot"
  retry?: {
    attempt: integer<min:1,max:10>
    maxAttempts: integer<min:1,max:10>
    reason: "rate_limit" | "overloaded" | "server_error" | "timeout" | "output_limit"
    retryAt?: number<min:0>
  }
}

ChatRunStartupPhase = "waiting_for_state" | "preparing_workspace" | "naming_worktree" | "preparing_worktree_base" | "creating_worktree" | "running_setup" | "provisioning_environment" | "preparing_context" | "memory_flushing" | "starting_model" | "waiting_for_model"

AgentEvent = {
  runId: string<minLen:1>
  seq: integer<min:0>
  stream: string<minLen:1>
  ts: integer<min:0>
  spawnedBy?: string<minLen:1>
  isHeartbeat?: boolean
  data: Record<string,unknown>
  preamble?: { retainedText?: string }
}

AgentParams = {
  message: string<minLen:1>
  agentId?: string<minLen:1>
  provider?: string
  model?: string
  to?: string
  replyTo?: string
  sessionId?: string
  sessionKey?: string
  createSessionIfMissing?: boolean
  expectedExistingSessionId?: string<minLen:1>
  expectedExistingSessionLifecycleRevision?: string<minLen:1> | null
  thinking?: string
  deliver?: boolean
  attachments?: Array<unknown>
  channel?: string
  replyChannel?: string
  accountId?: string
  replyAccountId?: string
  threadId?: string
  groupId?: string
  groupChannel?: string
  groupSpace?: string
  timeout?: integer<min:0>
  bestEffortDeliver?: boolean
  lane?: string
  cwd?: string<minLen:1>
  cleanupBundleMcpOnRunEnd?: boolean
  modelRun?: boolean
  promptMode?: "full" | "minimal" | "none"
  extraSystemPrompt?: string
  bootstrapContextMode?: "full" | "lightweight"
  bootstrapContextRunKind?: "default" | "heartbeat" | "cron"
  acpTurnSource?: "manual_spawn"
  internalRuntimeHandoffId?: string<minLen:1>
  execApprovalFollowupExpectedSessionId?: string<minLen:1>
  internalEvents?: Array<{
    type: "task_completion"
    source: "subagent"|"cron"|"image_generation"|"video_generation"|"music_generation"
    childSessionKey: string
    childSessionId?: string
    announceType: string
    taskLabel: string
    status: "ok"|"timeout"|"error"|"unknown"
    statusLabel: string
    result: string
    noVisibleResult?: boolean
    modelRouteChange?: string
    attachments?: Array<{
      type?: "image"|"audio"|"video"|"file"
      path?: string
      url?: string
      mediaUrl?: string
      filePath?: string
      mimeType?: string
      name?: string
      sizeBytes?: number
      durationMs?: number
      width?: number
      height?: number
    }>
    mediaUrls?: Array<string>
    statsLine?: string
    replyInstruction: string
  }>
  inputProvenance?: {
    kind: "external_user"|"inter_session"|"internal_system"
    originSessionId?: string
    sourceSessionKey?: string
    sourceChannel?: string
    sourceTool?: string
    sourceRole?: "subagent"
    sourceRelation?: "parent"
    sourcePromptPrefix?: string
    sourceSummary?: string
    jobId?: string
    runId?: string
  }
  suppressPromptPersistence?: boolean
  sessionEffects?: "visible" | "internal"
  sourceReplyDeliveryMode?: "automatic" | "message_tool_only"
  disableMessageTool?: boolean
  swarmCollector?: boolean
  swarmOutputSchema?: Record<string,unknown>
  voiceWakeTrigger?: string
  idempotencyKey: string<minLen:1>
  label?: string<minLen:1,maxLen:512>
}

AgentWaitParams = { runId: string<minLen:1>; timeoutMs?: integer<min:0>; resumed?: boolean }

```

### A.4 Sessions

```ts
SessionsListParams = {
  source?: "sidebar"|"dashboard"|"activity"|"sessions-page"|"chat-pane"|"agent-roster"|"command-palette"|"skill-workshop"|"workboard-lifecycle"|"sessions-search"
  ifRowsRevision?: string<maxLen:64>
  rowMode?: "compact" | "dashboard" | "sidebar"
  limit?: integer<min:1>
  offset?: integer<min:0>
  activeMinutes?: integer<min:1>
  activityPulseBoundaries?: Array<number<min:0>><minItems:2,maxItems:64>
  activeOnly?: boolean
  snoozedOnly?: boolean
  requireLastInteraction?: boolean
  sortBy?: "updatedAt" | "lastInteractionAt" | "activity"
  includeGlobal?: boolean
  includeUnknown?: boolean
  excludeSubagents?: boolean
  excludeSubagentKeys?: boolean
  excludeCron?: boolean
  excludeCronKeys?: boolean
  excludeSystem?: boolean
  excludeDock?: boolean
  configuredAgentsOnly?: boolean
  includeDerivedTitles?: boolean
  includeLastMessage?: boolean
  includeActivitySummary?: boolean
  label?: string<minLen:1,maxLen:512>
  projectId?: string<minLen:1>
  workspaceDir?: string<minLen:1>
  group?: string
  environmentId?: string<minLen:1>
  pinned?: boolean
  boardFace?: "chat" | "dashboard"
  hasBoard?: boolean
  creatorId?: string<minLen:1>
  ownerId?: string<minLen:1>
  ownerFirst?: boolean
  involvingMe?: boolean
  profileRelation?: { profileId: string<minLen:1>; relationship: "owned" | "created" | "involving" }
  involvingProfileId?: string<minLen:1>
  includePeople?: boolean
  includeOwnerSessionCounts?: boolean
  unreadAgentsOnly?: boolean
  includeAgentActivity?: boolean
  spawnedBy?: string<minLen:1>
  sidebarChildren?: boolean
  subagentView?: "working" | "finished"
  agentId?: string<minLen:1>
  search?: string
  searchTitlesOnly?: boolean
  archived?: boolean | "all"
}

SessionRow = { /*open*/
  key: string
  rowMode?: "compact" | "dashboard" | "sidebar"
  sharedFacts?: Array<integer<min:0>>
  sessionId?: string
  hasMessages?: boolean
  lifecycleRevision?: string<minLen:1>
  sessionModelRevision?: string<minLen:1>
  incognito?: true
  kind: "direct" | "group" | "global" | "unknown"
  label?: string
  autoLabel?: string
  icon?: string
  color?: string
  channelAvatarUrl?: string<minLen:1>
  boardFace?: "chat" | "dashboard"
  hasBoard?: boolean
  boardPresentation?: "split" | "expanded"
  displayName?: string
  titlePending?: boolean
  derivedTitle?: string
  lastMessagePreview?: string
  lastAssistantMessage?: { text: string; timestamp: number }
  channel?: string
  classification?: string<minLen:1>
  agentId?: string<minLen:1>
  accountId?: string<minLen:1>
  peerKind?: string<minLen:1>
  isMain?: boolean
  isBackground?: boolean
  isDock?: boolean
  chatType?: "direct" | "group" | "channel"
  activitySummary?: {
    canEnsure?: boolean
    text?: string<maxLen:900>
    updatedAt?: integer<min:0>
    state: "current" | "stale" | "updating" | "unavailable"
  }
  updatedAt?: number | null
  snapshotAt?: number
  ancestorRevision?: string<minLen:1>
  hiddenFromInvolvingMe?: boolean
  archived?: boolean
  archivedAt?: number
  archivedBy?: {
    type: "human" | "agent" | "system"
    id?: string<minLen:1>
    label?: string<minLen:1>
    avatarUrl?: string<minLen:1>
    identity?: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
      type: "remote"
      pluginId: string<minLen:1>
      domain: string<minLen:1>
      idKind: string<minLen:1>
      id: string<minLen:1>
    } | {
      type: "observation"
      pluginId: string<minLen:1> | null
      accountId: string<minLen:1> | null
      senderKind: "human" | "bot" | "unknown"
      id: string<minLen:1>
    } | { type: "legacy"; actorType: string; source: string | null; id: string }
  }
  archiveReason?: "manual" | "active-session-cap" | "age-retention" | "stale-dashboard" | "restart-recovery"
  pinned?: boolean
  sidebarRoot?: boolean
  sidebarParentHidden?: boolean
  sidebarParentKey?: string
  pinnedAt?: number
  snoozedUntil?: number
  snoozedAt?: number
  unread?: boolean
  lastReadAt?: number
  markedUnreadAt?: number
  lastActivityAt?: number
  lastInteractionAt?: number
  status?: "queued" | "running" | "done" | "failed" | "interrupted" | "killed" | "timeout"
  backgroundProcessCount?: integer<min:1>
  waitingForBackgroundProcess?: boolean
  yieldWaitReasons?: Array<"children" | "background-command" | "message"><minItems:1,maxItems:3>
  lastRunError?: string
  suppressErrorNotice?: boolean
  providerReview?: {
    id: string<minLen:1>
    runId: string<minLen:1>
    explanation?: string<maxLen:65536>
    continuationMessage?: string<maxLen:1024>
    canContinue: boolean
  }
  lastRunId?: string<minLen:1>
  activeLeafEntryId?: string<minLen:1> | null
  spawnedBy?: string
  parentSessionKey?: string
  parentSessionId?: string
  controlOwnerSessionKey?: string
  childOwnerSessionKeys?: Array<string<minLen:1>><maxItems:2>
  childSessions?: Array<string>
  sidebarMoves?: { added: Array<string>; removed: Array<string> }
  forkedFromParent?: boolean
  spawnDepth?: number
  subagentRole?: "orchestrator" | "leaf"
  subagentControlScope?: "children" | "none"
  swarmGroupId?: string
  swarm?: {
    groups: Array<{
      groupId: string<minLen:1>
      createdAt: number<min:0>
      children?: Array<{ sessionKey: string<minLen:1>; status: "queued" | "running" | "done" | "failed" }><maxItems:64>
      queued: integer<min:0>
      running: integer<min:0>
      done: integer<min:0>
      failed: integer<min:0>
    }><maxItems:5>
    otherActiveGroups: integer<min:0>
  }
  deviceFolder?: { deviceId: string<minLen:1>; path: string<minLen:1,maxLen:4096> }
  worktree?: { id: string; branch: string; repoRoot: string } /*open*/
  worktreeState?: "ready" | "removed-snapshot" | "removed-fresh" | "unavailable"
  repositoryWorkspaceId?: string<minLen:1>
  repository?: { url: string<minLen:1,maxLen:2048>; ref?: string<minLen:1,maxLen:1024>; branch: string<minLen:1> }
  execNode?: string
  execCwd?: string
  spawnedWorkspaceDir?: string
  spawnedCwd?: string
  projectId?: string
  workspaceDir?: string
  cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red"
  permissionMode?: "read-only" | "guarded" | "workspace" | "full"
  communication?: { send?: "always" | "ask" | "never"; receive?: "always" | "ask" | "never" }
  effectiveCommunication?: { send: "always" | "ask" | "never"; receive: "always" | "ask" | "never" }
  sandboxMode?: "off"
  nativeRuntimeConsent?: string<minLen:1>
  permissionModePending?: boolean
  sessionRoot?: string
  createdVia?: "operator" | "spawn" | "channel" | "cron" | "talk" | "run" | "plugin" | "internal"
  createdSurface?: "plugin-dock" | "github-publication" | "side-chat"
  createdActor?: {
    type: "human" | "agent" | "system"
    id?: string<minLen:1>
    label?: string<minLen:1>
    avatarUrl?: string<minLen:1>
    identity?: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
      type: "remote"
      pluginId: string<minLen:1>
      domain: string<minLen:1>
      idKind: string<minLen:1>
      id: string<minLen:1>
    } | {
      type: "observation"
      pluginId: string<minLen:1> | null
      accountId: string<minLen:1> | null
      senderKind: "human" | "bot" | "unknown"
      id: string<minLen:1>
    } | { type: "legacy"; actorType: string; source: string | null; id: string }
  }
  owner?: {
    actor: {
      type: "human" | "agent" | "system"
      id?: string<minLen:1>
      label?: string<minLen:1>
      avatarUrl?: string<minLen:1>
      identity?: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
        type: "remote"
        pluginId: string<minLen:1>
        domain: string<minLen:1>
        idKind: string<minLen:1>
        id: string<minLen:1>
      } | {
        type: "observation"
        pluginId: string<minLen:1> | null
        accountId: string<minLen:1> | null
        senderKind: "human" | "bot" | "unknown"
        id: string<minLen:1>
      } | { type: "legacy"; actorType: string; source: string | null; id: string }
    }
    assignedBy?: {
      type: "human" | "agent" | "system"
      id?: string<minLen:1>
      label?: string<minLen:1>
      avatarUrl?: string<minLen:1>
      identity?: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
        type: "remote"
        pluginId: string<minLen:1>
        domain: string<minLen:1>
        idKind: string<minLen:1>
        id: string<minLen:1>
      } | {
        type: "observation"
        pluginId: string<minLen:1> | null
        accountId: string<minLen:1> | null
        senderKind: "human" | "bot" | "unknown"
        id: string<minLen:1>
      } | { type: "legacy"; actorType: string; source: string | null; id: string }
    }
    assignedAt?: number<min:0>
  }
  participants?: Array<{
    identity: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
      type: "remote"
      pluginId: string<minLen:1>
      domain: string<minLen:1>
      idKind: string<minLen:1>
      id: string<minLen:1>
    } | {
      type: "observation"
      pluginId: string<minLen:1> | null
      accountId: string<minLen:1> | null
      senderKind: "human" | "bot" | "unknown"
      id: string<minLen:1>
    } | { type: "legacy"; actorType: string; source: string | null; id: string }
    label?: string<minLen:1>
    avatarUrl?: string<minLen:1>
  }><maxItems:4>
  expandedParticipants?: Array<{
    identity: { type: "profile"; id: string<minLen:1> } | { type: "agent"; id: string<minLen:1> } | {
      type: "remote"
      pluginId: string<minLen:1>
      domain: string<minLen:1>
      idKind: string<minLen:1>
      id: string<minLen:1>
    } | {
      type: "observation"
      pluginId: string<minLen:1> | null
      accountId: string<minLen:1> | null
      senderKind: "human" | "bot" | "unknown"
      id: string<minLen:1>
    } | { type: "legacy"; actorType: string; source: string | null; id: string }
    label?: string<minLen:1>
    avatarUrl?: string<minLen:1>
  }><maxItems:32>
  participantCount?: integer<min:0>
  visibility?: "shared" | "read-only" | "suggest" | "draft"
  sharingRole?: "admin" | "owner" | "member" | "viewer"
  invitedAccess?: "read" | "suggest" | "send"
  invitedPermission?: "read-only" | "guarded" | "workspace" | "full"
  sendDisabledReason?: string<minLen:1> | null
  workspaceReadDisabledReason?: string<minLen:1> | null
  createdAt?: number
  forkSource?: { sessionKey: string; sessionId: string; entryId?: string } /*open*/
  previousSessionId?: string
  inputTokens?: number
  outputTokens?: number
  usageReport?: { state: "available" | "unavailable" } /*open*/
  totalTokens?: number
  totalTokensFresh?: boolean
  contextTokens?: number
  estimatedCostUsd?: number
  promptCacheExpiresAt?: number
  model?: string
  modelProvider?: string
  modelDisplayName?: string
  activeModel?: string
  activeModelProvider?: string
  modelOverrideSource?: "user" | "auto" | "inherited" | null
  toolOverrides?: {
    mcpServers?: Record<string,boolean>
    mcpToolsDeny?: Record<string,Array<string<minLen:1>>>
    skills?: Record<string,boolean>
    webSearch?: boolean
  }
}

SessionsSubscribeParams = {
  source?: "sidebar"|"dashboard"|"activity"|"sessions-page"|"chat-pane"|"agent-roster"|"command-palette"|"skill-workshop"|"workboard-lifecycle"|"sessions-search"
  ifRowsRevision?: string<maxLen:64>
  rowMode?: "compact" | "dashboard" | "sidebar"
  limit?: integer<min:1>
  offset?: integer<min:0>
  activeMinutes?: integer<min:1>
  activityPulseBoundaries?: Array<number<min:0>><minItems:2,maxItems:64>
  activeOnly?: boolean
  snoozedOnly?: boolean
  requireLastInteraction?: boolean
  sortBy?: "updatedAt" | "lastInteractionAt" | "activity"
  includeGlobal?: boolean
  includeUnknown?: boolean
  excludeSubagents?: boolean
  excludeSubagentKeys?: boolean
  excludeCron?: boolean
  excludeCronKeys?: boolean
  excludeSystem?: boolean
  excludeDock?: boolean
  configuredAgentsOnly?: boolean
  includeDerivedTitles?: boolean
  includeLastMessage?: boolean
  includeActivitySummary?: boolean
  label?: string<minLen:1,maxLen:512>
  projectId?: string<minLen:1>
  workspaceDir?: string<minLen:1>
  group?: string
  environmentId?: string<minLen:1>
  pinned?: boolean
  boardFace?: "chat" | "dashboard"
  hasBoard?: boolean
  creatorId?: string<minLen:1>
  ownerId?: string<minLen:1>
  ownerFirst?: boolean
  involvingMe?: boolean
  profileRelation?: { profileId: string<minLen:1>; relationship: "owned" | "created" | "involving" }
  involvingProfileId?: string<minLen:1>
  includePeople?: boolean
  includeOwnerSessionCounts?: boolean
  unreadAgentsOnly?: boolean
  includeAgentActivity?: boolean
  spawnedBy?: string<minLen:1>
  sidebarChildren?: boolean
  subagentView?: "working" | "finished"
  agentId?: string<minLen:1>
  search?: string
  searchTitlesOnly?: boolean
  archived?: boolean | "all"
  includeMessageBodies?: boolean
}

SessionsMessagesSubscribeParams = {
  key: string<minLen:1>
  agentId?: string<minLen:1>
  subscriptionId?: string<minLen:1,maxLen:128>
  mode?: "narration"
  includeApprovals?: true
  includeLiveToolOutput?: true
  initialHistory?: {
    cursor?: string
    knownState?: {
      pendingInputs?: string<minLen:1,maxLen:64>
      sessionInfo?: string<minLen:1,maxLen:64>
      commands?: string<minLen:1,maxLen:64>
    }
    limit?: integer<min:1,max:1000>
    maxBytes?: integer<min:1024>
    toolResultMaxChars?: integer<min:1,max:500000>
    inputRunIds?: Array<string<minLen:1,maxLen:256>><minItems:1,maxItems:50,uniqueItems:true>
  }
}

SessionsMessagesUnsubscribeParams = { key: string<minLen:1>; agentId?: string<minLen:1>; subscriptionId?: string<minLen:1,maxLen:128> }

SessionsPreviewParams = { keys: Array<string<minLen:1>><minItems:1>; limit?: integer<min:1>; maxChars?: integer<min:20> }

SessionsDescribeParams = {
  key: string<minLen:1>
  agentId?: string<minLen:1>
  includeNativeSubagents?: boolean
  includeDerivedTitles?: boolean
  includeLastMessage?: boolean
}

SessionsResolveParams = {
  key?: string<minLen:1>
  sessionId?: string<minLen:1>
  label?: string<minLen:1,maxLen:512>
  reference?: { key: string<minLen:1>; slug?: string<minLen:1> }
  shortId?: string<minLen:1>
  slugHint?: string<minLen:1>
  agentId?: string<minLen:1>
  spawnedBy?: string<minLen:1>
  includeGlobal?: boolean
  includeUnknown?: boolean
  allowMissing?: boolean
}

SessionsCreateParams = {
  key?: string<minLen:1>
  idempotencyKey?: string<minLen:1>
  agentId?: string<minLen:1>
  surface?: "plugin-dock" | "side-chat"
  label?: string<minLen:1,maxLen:512>
  displayName?: string<minLen:1,maxLen:500>
  titleSource?: string<maxLen:1000>
  category?: string<minLen:1,maxLen:512>
  model?: string<minLen:1>
  agentRuntime?: string<minLen:1>
  contextWindow?: string<minLen:1>
  thinkingLevel?: string<minLen:1>
  cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red" | null
  fastMode?: boolean | "auto" | "ultrafast"
  permissionMode?: "read-only" | "guarded" | "workspace" | "full"
  communication?: { send?: "always" | "ask" | "never"; receive?: "always" | "ask" | "never" }
  toolOverrides?: {
    mcpServers?: Record<string,boolean>
    mcpToolsDeny?: Record<string,Array<string<minLen:1>>>
    skills?: Record<string,boolean>
    webSearch?: boolean
  }
  incognito?: boolean
  visibility?: "shared" | "read-only" | "suggest" | "draft"
  catalogId?: string<minLen:1>
  parentSessionKey?: string<minLen:1>
  spawnDepth?: integer<min:1>
  fork?: boolean
  forkFrom?: "last-completed"
  emitCommandHooks?: boolean
  succeedsParent?: boolean
  timeoutMs?: integer<min:0>
  task?: string
  message?: string
  widgetPrompt?: true
  mentions?: Array<{
    profileId: string<minLen:1,maxLen:256>
    access?: "read" | "suggest" | "send"
    start: integer<min:0,max:9007199254740991>
    end: integer<min:1,max:9007199254740991>
  }><maxItems:10>
  attachments?: Array<{ /*open*/
    recordingRevision?: string<minLen:1,maxLen:128>
    type?: string
    mimeType?: string
    fileName?: string
    origin?: "paste" | "file"
    videoUploadId?: string<minLen:1,maxLen:64>
    content?: unknown
    sizeBytes?: number
    durationMs?: number
    width?: number
    height?: number
  }>
  projectId?: string<minLen:1>
  projectGitUrl?: string<minLen:1,maxLen:2048>
  repository?: { url: string<minLen:1,maxLen:2048>; ref?: string<minLen:1,maxLen:1024> }
  deviceFolder?: { deviceId: string<minLen:1>; path: string<minLen:1,maxLen:4096> }
  worktree?: boolean
  worktreeSource?: "empty"
  worktreeBaseRef?: string<minLen:1>
  worktreeName?: string<pattern:"^[a-z0-9][a-z0-9-]{0,63}$">
  execNode?: string<minLen:1>
  cwd?: string<minLen:1>
}

SessionsSendParams = {
  key: string<minLen:1>
  agentId?: string<minLen:1>
  message: string
  mentions?: Array<{
    profileId: string<minLen:1,maxLen:256>
    access?: "read" | "suggest" | "send"
    start: integer<min:0,max:9007199254740991>
    end: integer<min:1,max:9007199254740991>
  }><maxItems:10>
  thinking?: string
  attachments?: Array<{ /*open*/
    recordingRevision?: string<minLen:1,maxLen:128>
    type?: string
    mimeType?: string
    fileName?: string
    origin?: "paste" | "file"
    videoUploadId?: string<minLen:1,maxLen:64>
    content?: unknown
    sizeBytes?: number
    durationMs?: number
    width?: number
    height?: number
  }>
  timeoutMs?: integer<min:0>
  idempotencyKey?: string<minLen:1>
}

SessionsAbortParams = {
  key?: string<minLen:1>
  runId?: string<minLen:1>
  agentId?: string<minLen:1>
  clearQueued?: boolean
  userInitiated?: boolean
}

SessionsPatchParams = {
  sidebarParentKey?: string<minLen:1>
  key: string<minLen:1>
  agentId?: string<minLen:1>
  archiveUndoToken?: string<minLen:1,maxLen:128>
  expectedArchivedAt?: integer<min:0>
  expectedSessionId?: string<minLen:1>
  expectedLifecycleRevision?: string<minLen:1> | null
  expectedPermissionMode?: "read-only" | "guarded" | "workspace" | "full" | null
  expectedSandboxMode?: "off" | null
  expectedNativeRuntimeConsent?: string<minLen:1> | null
  expectedToolOverrides?: {
    mcpServers?: Record<string,boolean>
    mcpToolsDeny?: Record<string,Array<string<minLen:1>>>
    skills?: Record<string,boolean>
    webSearch?: boolean
  } | null
  expectedMarkedUnreadAt?: number<min:0> | null
  expectedSidebarRoot?: boolean
  expectedSidebarParentKey?: string<minLen:1> | null | { hiddenAt: number<min:0> }
  expectedCategory?: string<minLen:1,maxLen:512> | null
  expectedArchived?: boolean
  expectedSidebarAncestors?: Array<{
    key: string<minLen:1>
    agentId?: string<minLen:1>
    expectedSessionId: string<minLen:1>
    expectedSidebarRoot: boolean
    expectedSidebarParentKey?: string<minLen:1> | null | { hiddenAt: number<min:0> }
    expectedCategory: string<minLen:1,maxLen:512> | null
  }><maxItems:128>
  label?: string<minLen:1,maxLen:512> | null
  autoLabel?: string<minLen:1,maxLen:512> | null
  icon?: string | null
  color?: string | null
  category?: string<minLen:1,maxLen:512> | null
  boardFace?: "chat" | "dashboard"
  boardPresentation?: "split" | "expanded" | null
  statusNote?: string<maxLen:120> | null
  attention?: "hand"|"key"|"alert"|"flag"|"lock"|"hourglass" | null
  ttlMinutes?: integer<min:1,max:120>
  archived?: boolean
  requestArchiveUndo?: true
  pinned?: boolean
  sidebarRoot?: boolean
  snoozedUntil?: integer<min:1> | null
  unread?: boolean
  contextWindow?: string<minLen:1> | null
  thinkingLevel?: string<minLen:1> | null
  cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red" | null
  fastMode?: boolean | "auto" | "ultrafast" | null
  toolOverrides?: {
    mcpServers?: Record<string,boolean>
    mcpToolsDeny?: Record<string,Array<string<minLen:1>>>
    skills?: Record<string,boolean>
    webSearch?: boolean
  } | null
  verboseLevel?: string<minLen:1> | null
  traceLevel?: string<minLen:1> | null
  reasoningLevel?: string<minLen:1> | null
  responseUsage?: "off" | "tokens" | "full" | "on" | null
  elevatedLevel?: string<minLen:1> | null
  execHost?: string<minLen:1> | null
  execSecurity?: string<minLen:1> | null
  execAsk?: string<minLen:1> | null
  execNode?: string<minLen:1> | null
  permissionMode?: "read-only" | "guarded" | "workspace" | "full" | null
  communication?: { send?: "always" | "ask" | "never" | null; receive?: "always" | "ask" | "never" | null } | null
  sandboxMode?: "off" | null
  nativeRuntimeConsent?: string<minLen:1> | null
  model?: string<minLen:1> | null
  agentRuntime?: string<minLen:1> | null
  completionOwnerSessionKey?: string<minLen:1> | null
  inheritedToolPolicyVersion?: 1 | null
  inheritedToolAllow?: Array<string<minLen:1>> | null
  inheritedToolDeny?: Array<string<minLen:1>> | null
  sendPolicy?: "allow" | "deny" | null
  groupActivation?: "mention" | "always" | null
}

SessionsResetParams = {
  key: string<minLen:1>
  agentId?: string<minLen:1>
  reason?: "new" | "reset"
  expectedSessionId?: string<minLen:1>
}

SessionsDeleteParams = {
  key: string<minLen:1>
  agentId?: string<minLen:1>
  deleteTranscript?: boolean
  purge?: boolean
  expectedSessionId?: string<minLen:1> | null
  expectedLifecycleRevision?: string<minLen:1>
  expectedSessionUpdatedAt?: number<min:0>
  emitLifecycleHooks?: boolean
  archivedOnly?: boolean
}

SessionsCompactParams = { key: string<minLen:1>; agentId?: string<minLen:1>; maxLines?: integer<min:1> }

```

### A.5 Agents, models, tools, skills

```ts
AgentsListParams = { includeSessionPlacement?: boolean }

AgentsListResult = {
  sessionPlacement?: {
    hasDispatchableCloudProfile?: true
    requiredProfile?: {
      id: string<minLen:1>
      providerId?: string<minLen:1>
      executionModes?: Array<"worker-turn" | "remote-exec">
      inference?: "worker"
    }
  }
  defaultId: string<minLen:1>
  ownership?: "sole" | "legacy" | "explicit"
  selectionRequired?: boolean
  mainKey: string<minLen:1>
  scope: "per-sender" | "global"
  agents: Array<{
    id: string<minLen:1>
    utilityModel?: string<minLen:1>
    status?: "degraded"
    admissionRefusal?: {
      agentId: string<minLen:1>
      paths: Array<string<minLen:1>>
      reason: string<minLen:1>
      repairHint: string<minLen:1>
      embeddedOwnerId: string<minLen:1>
      code: "agent-database-ownership-mismatch"
    } | {
      agentId: string<minLen:1>
      paths: Array<string<minLen:1>>
      reason: string<minLen:1>
      repairHint: string<minLen:1>
      code: "agent-database-inspection-pending" | "agent-database-inspection-failed" | "agent-database-held" | "agent-deletion"
    }
    kind?: "agent" | "system"
    createdVia?: "operator" | "agent" | "template"
    creatorAgentId?: string<minLen:1> | null
    createdAt?: integer<min:0>
    name?: string<minLen:1>
    description?: string<minLen:1>
    recommendedPrompts?: Array<string<minLen:1,maxLen:128>><maxItems:3>
    identity?: {
      name?: string<minLen:1>
      theme?: string<minLen:1>
      emoji?: string<minLen:1>
      avatar?: string<minLen:1>
      avatarUrl?: string<minLen:1>
    }
    workspace?: string<minLen:1>
    workspaceGit?: boolean
    model?: { primary?: string<minLen:1>; fallbacks?: Array<string<minLen:1>> }
    agentRuntime?: {
      id: string<minLen:1>
      fallback?: "openclaw" | "none"
      workspaceEnvironment?: { kind: "provider-hosted"; label: string<minLen:1> }
      cloudPlacementSupported?: boolean
      cloudPlacementExecutionMode?: "worker-turn" | "remote-exec"
      devicePlacement?: {
        requiredNodeCommands: Array<string<minLen:1,maxLen:128>><maxItems:32,uniqueItems:true>
        consumesWorkerSlot: boolean
      }
      devicePlacementSupported?: boolean
      source: "env" | "agent" | "defaults" | "model" | "provider" | "implicit" | "session" | "session-key"
    }
    thinkingLevels?: Array<{ id: string<minLen:1>; label: string<minLen:1>; fallback?: boolean }>
    thinkingOptions?: Array<string<minLen:1>>
    thinkingDefault?: string<minLen:1>
    thinkingInheritedDefault?: string<minLen:1>
    defaultPermissionMode?: "read-only" | "guarded" | "workspace" | "full"
    newSessionPermissionMode?: "read-only" | "guarded" | "workspace" | "full"
  }>
}

AgentsCreateParams = {
  name: string<minLen:1>
  agentId?: string<minLen:1>
  onboarding?: boolean
  locale?: string<minLen:1,maxLen:64>
  expectedOwnerId?: string<minLen:1>
  workspace?: string<minLen:1>
  model?: string<minLen:1>
  emoji?: string
  avatar?: string
}

AgentsUpdateParams = {
  agentId: string<minLen:1>
  name?: string<minLen:1>
  workspace?: string<minLen:1>
  model?: string<minLen:1> | null
  agentRuntime?: string<minLen:1>
  emoji?: string
  avatar?: string
}

AgentsDeleteParams = { agentId: string<minLen:1>; deleteFiles?: boolean }

AgentIdentityParams = { agentId?: string<minLen:1>; sessionKey?: string }

AgentIdentityResult = {
  agentId: string<minLen:1>
  name?: string<minLen:1>
  nameSource?: "config"|"agent"|"workspace"|"default"
  avatar?: string<minLen:1>
  avatarSource?: string<minLen:1>
  avatarStatus?: "none"|"local"|"remote"|"data"
  avatarReason?: string<minLen:1>
  emoji?: string<minLen:1>
}

AgentsFilesListParams = { agentId: string<minLen:1> }

AgentsFilesGetParams = { agentId: string<minLen:1>; name: string<minLen:1> }

AgentsFilesSetParams = {
  agentId: string<minLen:1>
  name: string<minLen:1>
  content: string
  expectedWorkspace?: string<minLen:1>
  expectedHash?: string<minLen:64,maxLen:64,pattern:"^[a-fA-F0-9]{64}$">
  expectedMissing?: true
}

ModelsListResult = {
  models: Array<{
    id: string<minLen:1>
    name: string<minLen:1>
    provider: string<minLen:1>
    providerName?: string<minLen:1>
    providerIcon?: { source: "builtin"; name: string<minLen:1> } | { source: "asset"; url: string<minLen:1> }
    alias?: string<minLen:1>
    family?: string<minLen:1,maxLen:64,pattern:"^[a-z0-9]+(?:-[a-z0-9]+)*$">
    tags?: Array<string<minLen:1>>
    available?: boolean
    manualSelectionAllowed?: boolean
    unavailableReason?: "missing-auth" | "auth-failed" | "cooldown" | "unsupported-runtime"
    unavailableUntil?: integer<min:0>
    contextWindow?: integer<min:1>
    contextTokens?: integer<min:1>
    local?: boolean
    contextWindows?: Array<{ id: string<minLen:1>; label: string<minLen:1>; contextWindow: integer<min:1> }>
    contextWindowDefault?: string<minLen:1>
    reasoning?: boolean
    thinkingLevels?: Array<{ id: string<minLen:1>; label: string<minLen:1>; fallback?: boolean }>
    thinkingDefault?: string<minLen:1>
    effectiveFastMode?: boolean | "auto" | "ultrafast"
    serviceTiers?: Array<string<minLen:1>>
    availableAccessPrograms?: { cyber: Array<"standard" | "daybreak_blue" | "daybreak_red"> }
    cyberAccessProgramDefault?: "standard" | "daybreak_blue" | "daybreak_red"
    supportsFastMode?: boolean
    supportsServiceTierRecovery?: boolean
    serviceTierObservation?: { requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }
    serviceTierObservations?: Array<{ requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }>
    supportsTools?: boolean
    input?: Array<"text" | "image" | "audio" | "video" | "document">
    agentRuntime?: {
      id: string<minLen:1>
      fallback?: "openclaw" | "none"
      workspaceEnvironment?: { kind: "provider-hosted"; label: string<minLen:1> }
      cloudPlacementSupported?: boolean
      cloudPlacementExecutionMode?: "worker-turn" | "remote-exec"
      devicePlacement?: {
        requiredNodeCommands: Array<string<minLen:1,maxLen:128>><maxItems:32,uniqueItems:true>
        consumesWorkerSlot: boolean
      }
      devicePlacementSupported?: boolean
      source: "env" | "agent" | "defaults" | "model" | "provider" | "implicit" | "session" | "session-key"
    }
    apiKeySupported?: boolean
    runtimeChoices?: Array<{
      agentRuntime: {
        id: string<minLen:1>
        fallback?: "openclaw" | "none"
        workspaceEnvironment?: { kind: "provider-hosted"; label: string<minLen:1> }
        cloudPlacementSupported?: boolean
        cloudPlacementExecutionMode?: "worker-turn" | "remote-exec"
        devicePlacement?: {
          requiredNodeCommands: Array<string<minLen:1,maxLen:128>><maxItems:32,uniqueItems:true>
          consumesWorkerSlot: boolean
        }
        devicePlacementSupported?: boolean
        source: "env" | "agent" | "defaults" | "model" | "provider" | "implicit" | "session" | "session-key"
      }
      available?: boolean
      manualSelectionAllowed?: boolean
      unavailableReason?: "missing-auth" | "auth-failed" | "cooldown" | "unsupported-runtime"
      unavailableUntil?: integer<min:0>
      contextWindow?: integer<min:1>
      contextTokens?: integer<min:1>
      local?: boolean
      contextWindows?: Array<{ id: string<minLen:1>; label: string<minLen:1>; contextWindow: integer<min:1> }>
      contextWindowDefault?: string<minLen:1>
      reasoning?: boolean
      thinkingLevels?: Array<{ id: string<minLen:1>; label: string<minLen:1>; fallback?: boolean }>
      thinkingDefault?: string<minLen:1>
      effectiveFastMode?: boolean | "auto" | "ultrafast"
      serviceTiers?: Array<string<minLen:1>>
      availableAccessPrograms?: { cyber: Array<"standard" | "daybreak_blue" | "daybreak_red"> }
      cyberAccessProgramDefault?: "standard" | "daybreak_blue" | "daybreak_red"
      supportsFastMode?: boolean
      supportsServiceTierRecovery?: boolean
      serviceTierObservation?: { requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }
      serviceTierObservations?: Array<{ requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }>
      supportsTools?: boolean
      input?: Array<"text" | "image" | "audio" | "video" | "document">
    }><maxItems:8>
    defaultModelRuntimes?: {
      base: {
        agentRuntime: {
          id: string<minLen:1>
          fallback?: "openclaw" | "none"
          workspaceEnvironment?: { kind: "provider-hosted"; label: string<minLen:1> }
          cloudPlacementSupported?: boolean
          cloudPlacementExecutionMode?: "worker-turn" | "remote-exec"
          devicePlacement?: {
            requiredNodeCommands: Array<string<minLen:1,maxLen:128>><maxItems:32,uniqueItems:true>
            consumesWorkerSlot: boolean
          }
          devicePlacementSupported?: boolean
          source: "env" | "agent" | "defaults" | "model" | "provider" | "implicit" | "session" | "session-key"
        }
        available?: boolean
        manualSelectionAllowed?: boolean
        unavailableReason?: "missing-auth" | "auth-failed" | "cooldown" | "unsupported-runtime"
        unavailableUntil?: integer<min:0>
        contextWindow?: integer<min:1>
        contextTokens?: integer<min:1>
        local?: boolean
        contextWindows?: Array<{ id: string<minLen:1>; label: string<minLen:1>; contextWindow: integer<min:1> }>
        contextWindowDefault?: string<minLen:1>
        reasoning?: boolean
        thinkingLevels?: Array<{ id: string<minLen:1>; label: string<minLen:1>; fallback?: boolean }>
        thinkingDefault?: string<minLen:1>
        effectiveFastMode?: boolean | "auto" | "ultrafast"
        serviceTiers?: Array<string<minLen:1>>
        availableAccessPrograms?: { cyber: Array<"standard" | "daybreak_blue" | "daybreak_red"> }
        cyberAccessProgramDefault?: "standard" | "daybreak_blue" | "daybreak_red"
        supportsFastMode?: boolean
        supportsServiceTierRecovery?: boolean
        serviceTierObservation?: { requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }
        serviceTierObservations?: Array<{ requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }>
        supportsTools?: boolean
        input?: Array<"text" | "image" | "audio" | "video" | "document">
      }
      alternatives: Array<{
        agentRuntime: {
          id: string<minLen:1>
          fallback?: "openclaw" | "none"
          workspaceEnvironment?: { kind: "provider-hosted"; label: string<minLen:1> }
          cloudPlacementSupported?: boolean
          cloudPlacementExecutionMode?: "worker-turn" | "remote-exec"
          devicePlacement?: {
            requiredNodeCommands: Array<string<minLen:1,maxLen:128>><maxItems:32,uniqueItems:true>
            consumesWorkerSlot: boolean
          }
          devicePlacementSupported?: boolean
          source: "env" | "agent" | "defaults" | "model" | "provider" | "implicit" | "session" | "session-key"
        }
        available?: boolean
        manualSelectionAllowed?: boolean
        unavailableReason?: "missing-auth" | "auth-failed" | "cooldown" | "unsupported-runtime"
        unavailableUntil?: integer<min:0>
        contextWindow?: integer<min:1>
        contextTokens?: integer<min:1>
        local?: boolean
        contextWindows?: Array<{ id: string<minLen:1>; label: string<minLen:1>; contextWindow: integer<min:1> }>
        contextWindowDefault?: string<minLen:1>
        reasoning?: boolean
        thinkingLevels?: Array<{ id: string<minLen:1>; label: string<minLen:1>; fallback?: boolean }>
        thinkingDefault?: string<minLen:1>
        effectiveFastMode?: boolean | "auto" | "ultrafast"
        serviceTiers?: Array<string<minLen:1>>
        availableAccessPrograms?: { cyber: Array<"standard" | "daybreak_blue" | "daybreak_red"> }
        cyberAccessProgramDefault?: "standard" | "daybreak_blue" | "daybreak_red"
        supportsFastMode?: boolean
        supportsServiceTierRecovery?: boolean
        serviceTierObservation?: { requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }
        serviceTierObservations?: Array<{ requestedTier: string<minLen:1>; responseTier?: string<minLen:1> }>
        supportsTools?: boolean
        input?: Array<"text" | "image" | "audio" | "video" | "document">
      }><maxItems:8>
    }
    recommended?: boolean
  }>
  providerPresentations?: Record<string,{
    providerName?: string<minLen:1>
    providerIcon?: { source: "builtin"; name: string<minLen:1> } | { source: "asset"; url: string<minLen:1> }
  }>
  sessionModelRevision?: string<minLen:1>
  recording?: { supported: boolean; revision: string<minLen:1> }
  modelSelectionPolicy?: { restricted: true; defaultModel: string<minLen:1> | null }
  decisionModels?: Array<{
    id: string<minLen:1>
    provider: string<minLen:1>
    name: string<minLen:1>
    pluginId: string<minLen:1>
    capabilities?: {
      questionTypes: Array<"boolean" | "choice" | "score"><minItems:1,maxItems:3,uniqueItems:true>
      maxQuestions?: integer<min:1,max:9007199254740991>
      maxChoiceAlternatives?: integer<min:1,max:9007199254740991>
      maxScoreLevels?: integer<min:1,max:9007199254740991>
      maxInputTokens?: integer<min:1,max:9007199254740991>
      inputTokenScope?: "encoded-question" | "state-plus-each-criterion"
      requiresBooleanCriteria?: boolean
      confidence?: "provider-specific" | "none"
    }
  }>
  defaultModels?: {
    automaticUtilityModel: string<minLen:1> | null
    utilityRuntime?: { id: string<minLen:1>; kind: "api" | "cli" | "harness"; label: string<minLen:1> }
  }
  utilityModel?: { modelRef: string<minLen:1>; source: "config" | "provider-default" } | { modelRef: null; source: "disabled" | "none" }
  refreshFailed?: boolean
  refreshFailures?: Array<{ acquisition: "provider" | "native"; provider?: string<minLen:1> }>
  pendingProviders?: Array<string<minLen:1>>
  accountSelection?: { kind: "automatic"; label: string<minLen:1,maxLen:256> } | {
    kind: "personal"
    label: string<minLen:1,maxLen:256>
    authProfileId?: string<minLen:1,maxLen:256>
    source?: "auto" | "user" | "user-link"
  } | {
    kind: "shared"
    label: string<minLen:1,maxLen:256>
    authProfileId: string<minLen:1,maxLen:256>
    source?: "auto" | "user" | "user-link"
  }
  providerOutcomes?: Array<{
    provider: string<minLen:1>
    profileId?: string<minLen:1>
    unlistedConfiguredModelIds?: Array<string<minLen:1>>
    status: "ready" | "auth-rejected" | "unavailable"
  }>
}

ModelsAuthStatusParams = { refresh?: boolean; refreshUsage?: boolean; agentId?: string }

ToolsCatalogParams = { agentId?: string<minLen:1>; includePlugins?: boolean }

ToolsCatalogResult = {
  agentId: string<minLen:1>
  profiles: Array<{ id: "minimal" | "coding" | "messaging" | "full"; label: string<minLen:1> }>
  groups: Array<{
    id: string<minLen:1>
    label: string<minLen:1>
    source: "core" | "plugin"
    pluginId?: string<minLen:1>
    tools: Array<{
      id: string<minLen:1>
      label: string<minLen:1>
      description: string
      source: "core" | "plugin"
      pluginId?: string<minLen:1>
      optional?: boolean
      risk?: "low" | "medium" | "high"
      tags?: Array<string<minLen:1>>
      fullDescription?: string
      parameters?: Array<{ name: string<minLen:1>; required: boolean; type?: string<minLen:1>; description?: string }>
      defaultProfiles: Array<"minimal" | "coding" | "messaging" | "full">
    }>
  }>
}

ToolsInvokeParams = {
  name: string<minLen:1>
  args?: Record<string,unknown>
  sessionKey?: string<minLen:1>
  agentId?: string<minLen:1>
  confirm?: boolean
  idempotencyKey?: string<minLen:1>
  conversationReadOrigin?: "direct-operator"
}

ToolsInvokeResult = {
  ok: boolean
  toolName: string<minLen:1>
  output?: unknown
  requiresApproval?: boolean
  approvalId?: string<minLen:1>
  source?: "core" | "plugin" | "mcp" | "channel" | string
  error?: { code: string<minLen:1>; message: string<minLen:1>; details?: unknown }
}

CommandsListParams = {
  sessionKey?: string<minLen:1>
  agentId?: string<minLen:1>
  projectId?: string<minLen:1>
  provider?: string<minLen:1>
  scope?: "text" | "native" | "both"
  includeArgs?: boolean
}

CommandsListResult = {
  commands: Array<{
    name: string<minLen:1,maxLen:200>
    nativeName?: string<minLen:1,maxLen:200>
    textAliases?: Array<string<minLen:1,maxLen:200>><maxItems:20>
    description: string<maxLen:2000>
    category?: "session" | "options" | "status" | "management" | "media" | "tools"
    source: "native" | "skill" | "plugin"
    skillDisplayName?: string<minLen:1,maxLen:200>
    skillModelVisible?: boolean
    skillReferenceable?: boolean
    scope: "text" | "native" | "both"
    acceptsArgs: boolean
    args?: Array<{
      name: string<minLen:1,maxLen:200>
      description: string<maxLen:500>
      type: "string" | "number" | "boolean"
      required?: boolean
      choices?: Array<{ value: string<maxLen:200>; label: string<maxLen:200> }><maxItems:50>
      dynamic?: boolean
    }><maxItems:20>
    clientPresentation?: { when: "no-arguments"; action: { kind: "device-pairing" } }
  }><maxItems:500>
}

SkillsStatusParams = { projection?: "names"; agentId?: string<minLen:1>; sessionKey?: string<minLen:1>; refresh?: boolean }

SkillsInstallParams = {
  agentId?: string<minLen:1>
  name: string<minLen:1>
  installId: string<minLen:1>
  dangerouslyForceUnsafeInstall?: boolean<deprecated:true>
  timeoutMs?: integer<min:1000>
} | {
  agentId?: string<minLen:1>
  source: "clawhub"
  slug: string<minLen:1>
  version?: string<minLen:1>
  force?: boolean
  timeoutMs?: integer<min:1000>
} | {
  agentId?: string<minLen:1>
  source: "upload"
  uploadId: string<minLen:1>
  slug: string<minLen:1>
  force?: boolean
  sha256?: string<minLen:64,maxLen:64,pattern:"^[a-fA-F0-9]{64}$">
  timeoutMs?: integer<min:1000>
}

SkillsUpdateParams = { skillKey: string<minLen:1>; enabled?: boolean; apiKey?: string; env?: Record<string,string> } | { agentId?: string<minLen:1>; source: "clawhub"; slug?: string<minLen:1>; all?: boolean; force?: boolean }

```

### A.6 Config and cron

```ts
ConfigGetParams = {}

ConfigSetParams = { raw: string<minLen:1>; baseHash?: string<minLen:1> }

ConfigPatchParams = {
  raw: string<minLen:1>
  baseHash?: string<minLen:1>
  sessionKey?: string
  deliveryContext?: { channel?: string; to?: string; accountId?: string; threadId?: string | number }
  note?: string
  restartDelayMs?: integer<min:0>
  replacePaths?: Array<string<minLen:1>><maxItems:256>
  response?: "summary"
}

ConfigApplyParams = {
  raw: string<minLen:1>
  baseHash?: string<minLen:1>
  sessionKey?: string
  deliveryContext?: { channel?: string; to?: string; accountId?: string; threadId?: string | number }
  note?: string
  restartDelayMs?: integer<min:0>
}

ConfigSchemaParams = {}

ConfigSchemaResponse = {
  schema: unknown
  uiHints: Record<string,{
    label?: string
    help?: string
    docsUrl?: string
    tags?: Array<string>
    group?: string
    groups?: Array<{ id: string<minLen:1>; title: string<minLen:1>; order?: integer; properties: Array<string<minLen:1>> }>
    order?: integer
    advanced?: boolean
    sensitive?: boolean
    placeholder?: string
    multiline?: boolean
    inheritedDefault?: boolean
    presentation?: "phone-number"
    itemTemplate?: unknown
  }>
  version: string<minLen:1>
  generatedAt: string<minLen:1>
}

CronJob = {
  id: string<minLen:1>
  declarationKey?: string<minLen:1,maxLen:200,pattern:"\\S">
  displayName?: string<minLen:1,maxLen:200,pattern:"\\S">
  ownerProfileId?: string<minLen:1>
  canManage?: boolean
  pendingOwnerProfileId?: string<minLen:1>
  owner?: { agentId?: string<minLen:1>; sessionKey?: string<minLen:1>; accountId?: string<minLen:1> }
  scheduledToolPolicy?: { version: 1; mode: "trusted" } | { version: 1; mode: "account"; ownerSessionKey: string<minLen:1>; ownerAccountId: string<minLen:1> }
  streamExecutionHost?: "gateway" | "sandbox"
  payloadSource?: { kind: "pluginCommand"; pluginId: string<minLen:1>; command: string<minLen:1> } | { kind: "scriptCopy"; runAsProfileId?: string<minLen:1> }
  agentId?: string<minLen:1>
  sessionKey?: string<minLen:1>
  name: string<minLen:1>
  description?: string
  enabled: boolean
  deleteAfterRun?: boolean
  createdAtMs: integer<min:0,max:8640000000000000>
  updatedAtMs: integer<min:0,max:8640000000000000>
  configRevision?: string<minLen:1,maxLen:128>
  reauthorizationRequired?: boolean
  schedule: { kind: "event"; source: string<minLen:1,pattern:"^[a-z0-9][a-z0-9._-]*$">; options: Record<string,unknown> } | { kind: "at"; at: string<minLen:1> } | { kind: "every"; everyMs: integer<min:1,max:8640000000000000>; anchorMs?: integer<min:0,max:8640000000000000> } | { kind: "cron"; expr: string<minLen:1>; tz?: string; staggerMs?: integer<min:0,max:8640000000000000> } | { kind: "on-exit"; command: string<minLen:1>; cwd?: string<minLen:1> } | {
    kind: "stream"
    command: Array<string<minLen:1>><minItems:1>
    cwd?: string<minLen:1>
    mode?: "line" | "match"
    match?: string
    batchMs?: integer
    maxBatchBytes?: integer
  }
  pacing?: { min?: string<minLen:1,pattern:"\\S">; max?: string<minLen:1,pattern:"\\S"> }
  activeHours?: {
    start: string<pattern:"^([01][0-9]|2[0-3]):[0-5][0-9]$">
    end: string<pattern:"^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$">
    timezone?: string<minLen:1>
  }
  idleOnly?: boolean
  cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red"
  trigger?: { script: string<minLen:1,maxLen:65536>; once?: boolean }
  sessionTarget: "main" | "isolated" | "current" | string<pattern:"^session:.+">
  wakeMode: "next-heartbeat" | "now"
  payload: { kind: "systemEvent"; text: string<minLen:1>; toolsAllow?: Array<string>; toolsAllowIsDefault?: boolean } | {
    kind: "agentTurn"
    message: string<minLen:1>
    model?: string
    fallbacks?: Array<string>
    thinking?: string
    timeoutSeconds?: number<min:0>
    allowUnsafeExternalContent?: boolean
    lightContext?: boolean
    skipIfScratchEmpty?: boolean
    includeReasoning?: boolean
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  } | {
    kind: "command"
    argv: Array<string<minLen:1>><minItems:1>
    cwd?: string<minLen:1>
    env?: Record<string,string>
    input?: string
    timeoutSeconds?: number<min:0>
    noOutputTimeoutSeconds?: number<min:0>
    outputMaxBytes?: integer<min:1>
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  } | {
    kind: "script"
    script: string<minLen:1,maxLen:65536>
    timeoutSeconds?: number<min:1>
    toolBudget?: integer<min:1>
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  }
  delivery?: {
    mode: "none"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    target?: "owner"
    directPolicy?: "allow" | "block"
    to?: string<minLen:1,pattern:"\\S">
  } | {
    mode: "announce"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    target?: "owner"
    directPolicy?: "allow" | "block"
    completionDestination?: { mode: "webhook"; to: string<minLen:1,pattern:"\\S"> }
    to?: string<minLen:1,pattern:"\\S">
  } | {
    mode: "webhook"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    to: string<minLen:1,pattern:"\\S">
  }
  failureAlert?: false | {
    threadId?: string | number
    after?: integer<min:1>
    channel?: "last" | string<minLen:1,pattern:"\\S">
    to?: string<minLen:1,pattern:"\\S">
    cooldownMs?: integer<min:0>
    includeSkipped?: boolean
    mode?: "announce" | "webhook"
    accountId?: string<minLen:1>
  }
  state: {
    nextRunAtMs?: integer<min:0,max:8640000000000000>
    admissionDeferred?: {
      reason: string
      sinceMs: integer<min:0,max:8640000000000000>
      attempts: integer<min:1>
      retryAtMs: integer<min:0,max:8640000000000000>
    }
    scheduleActivatedAtMs?: integer<min:0,max:8640000000000000>
    oneShotEnded?: true
    runningAtMs?: integer<min:0,max:8640000000000000>
    lastRunAtMs?: integer<min:0,max:8640000000000000>
    lastMeaningfulResult?: {
      outcome: "progress" | "done" | "blocked" | "needs_attention"
      summary: string<minLen:1,maxLen:2000,pattern:"\\S">
      atMs: integer<min:0,max:8640000000000000>
    }
    review?: {
      reviewedAtMs: integer<min:0,max:8640000000000000>
      configRevision: string<minLen:1>
      offer?: { kind: "script"; script: string<minLen:1>; reason: string<minLen:1>; tokensPerRun?: integer<min:1> } | { kind: "prompt"; message: string<minLen:1>; reason: string<minLen:1> }
    }
    lastRunStatus?: "ok" | "error" | "skipped"
    lastStatus?: "ok" | "error" | "skipped"
    lastError?: string
    lastDiagnostics?: {
      summary?: string
      entries: Array<{
        ts: integer<min:0>
        source: "cron-preflight" | "cron-setup" | "model-preflight" | "agent-run" | "tool" | "exec" | "delivery"
        severity: "info" | "warn" | "error"
        message: string
        toolName?: string
        exitCode?: number | null
        truncated?: boolean
      }>
    }
    lastDiagnosticSummary?: string
    lastErrorReason?: "auth" | "auth_permanent" | "format" | "rate_limit" | "overloaded" | "billing" | "server_error" | "route_unavailable" | "timeout" | "tls_certificate" | "context_overflow" | "model_not_found" | "session_expired" | "empty_response" | "no_error_details" | "unclassified" | "unknown"
    lastDurationMs?: integer<min:0>
    consecutiveErrors?: integer<min:0>
    scheduleErrorCount?: integer<min:0>
    autoDisabled?: {
      reason: "consecutive-failures" | "schedule-errors" | "account-unavailable"
      atMs: integer<min:0,max:8640000000000000>
      consecutiveErrors: integer<min:1>
    }
    consecutiveSkipped?: integer<min:0>
    lastDelivered?: boolean
    lastDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
    lastDeliveryError?: string
    deliverySuppressionReason?: string
    lastFailureNotificationDelivered?: boolean
    lastFailureNotificationDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
    lastFailureNotificationDeliveryError?: string
    lastFailureAlertAtMs?: integer<min:0,max:8640000000000000>
    lastTriggerEvalAtMs?: integer<min:0,max:8640000000000000>
    triggerEvalCount?: integer<min:0>
    lastTriggerFireAtMs?: integer<min:0,max:8640000000000000>
    triggerState?: unknown
    streamStatus?: "starting" | "running" | "restarting" | "stopped" | "disabled" | "error"
    streamError?: string
    streamConsecutiveFailures?: integer<min:0>
    streamRestartExhausted?: boolean
    streamSourceIdentity?: string
    sourceIdentity?: string
    streamDroppedBatches?: integer<min:0>
    streamCoalescedBatches?: integer<min:0>
    streamLastStartedAtMs?: integer<min:0,max:8640000000000000>
    streamLastExitAtMs?: integer<min:0,max:8640000000000000>
  }
  nextRunAtMs?: integer<min:0,max:8640000000000000>
  lastRunAtMs?: integer<min:0,max:8640000000000000>
  lastRunStatus?: "ok" | "error" | "skipped"
  lastRunError?: string
  lastDelivered?: boolean
  lastDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
  lastDeliveryError?: string
  deliverySuppressionReason?: string
  lastFailureNotificationDelivered?: boolean
  lastFailureNotificationDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
  lastFailureNotificationDeliveryError?: string
  canAcceptTransfer?: boolean
  transferBlockedBySuspension?: true
}

CronListParams = {
  sessionKey?: string<minLen:1>
  sessionAgentId?: string<minLen:1>
  includeDisabled?: boolean
  limit?: integer<min:1,max:200>
  offset?: integer<min:0>
  query?: string
  enabled?: "all" | "enabled" | "disabled"
  scheduleKind?: "all" | "at" | "every" | "cron" | "on-exit" | "stream" | "event"
  lastRunStatus?: "all" | "ok" | "error" | "skipped" | "unknown"
  trigger?: "all" | "conditional" | "unconditional"
  sortBy?: "nextRunAtMs" | "updatedAtMs" | "name"
  sortDir?: "asc" | "desc"
  agentId?: string<minLen:1>
  compact?: boolean
  includeDeliveryPreviews?: boolean
}

CronStatusParams = {}

CronGetParams = { id: string<minLen:1> } | { jobId: string<minLen:1> }

CronAddParams = {
  name: string<minLen:1>
  activationPending?: true
  declarationKey?: string<minLen:1,maxLen:200,pattern:"\\S">
  displayName?: string<minLen:1,maxLen:200,pattern:"\\S">
  owner?: { agentId?: string<minLen:1>; sessionKey?: string<minLen:1>; accountId?: string<minLen:1> }
  agentId?: string<minLen:1> | null
  sessionKey?: string<minLen:1> | null
  description?: string
  enabled?: boolean
  deleteAfterRun?: boolean
  schedule: { kind: "event"; source: string<minLen:1,pattern:"^[a-z0-9][a-z0-9._-]*$">; options: Record<string,unknown> } | { kind: "at"; at: string<minLen:1> } | { kind: "every"; everyMs: integer<min:1,max:8640000000000000>; anchorMs?: integer<min:0,max:8640000000000000> } | { kind: "cron"; expr: string<minLen:1>; tz?: string; staggerMs?: integer<min:0,max:8640000000000000> } | { kind: "on-exit"; command: string<minLen:1>; cwd?: string<minLen:1> } | {
    kind: "stream"
    command: Array<string<minLen:1>><minItems:1>
    cwd?: string<minLen:1>
    mode?: "line" | "match"
    match?: string
    batchMs?: integer
    maxBatchBytes?: integer
  }
  pacing?: { min?: string<minLen:1,pattern:"\\S">; max?: string<minLen:1,pattern:"\\S"> }
  activeHours?: {
    start: string<pattern:"^([01][0-9]|2[0-3]):[0-5][0-9]$">
    end: string<pattern:"^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$">
    timezone?: string<minLen:1>
  }
  idleOnly?: boolean
  cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red"
  trigger?: { script: string<minLen:1,maxLen:65536>; once?: boolean }
  sessionTarget: "main" | "isolated" | "current" | string<pattern:"^session:.+">
  wakeMode: "next-heartbeat" | "now"
  payload: { kind: "systemEvent"; text: string<minLen:1>; toolsAllow?: Array<string>; toolsAllowIsDefault?: boolean } | {
    kind: "agentTurn"
    message: string<minLen:1>
    model?: string
    fallbacks?: Array<string>
    thinking?: string
    timeoutSeconds?: number<min:0>
    allowUnsafeExternalContent?: boolean
    lightContext?: boolean
    skipIfScratchEmpty?: boolean
    includeReasoning?: boolean
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  } | {
    kind: "command"
    argv: Array<string<minLen:1>><minItems:1>
    cwd?: string<minLen:1>
    env?: Record<string,string>
    input?: string
    timeoutSeconds?: number<min:0>
    noOutputTimeoutSeconds?: number<min:0>
    outputMaxBytes?: integer<min:1>
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  } | {
    kind: "script"
    script: string<minLen:1,maxLen:65536>
    timeoutSeconds?: number<min:1>
    toolBudget?: integer<min:1>
    toolsAllow?: Array<string>
    toolsAllowIsDefault?: boolean
  }
  delivery?: {
    mode: "none"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    target?: "owner"
    directPolicy?: "allow" | "block"
    to?: string<minLen:1,pattern:"\\S">
  } | {
    mode: "announce"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    target?: "owner"
    directPolicy?: "allow" | "block"
    completionDestination?: { mode: "webhook"; to: string<minLen:1,pattern:"\\S"> }
    to?: string<minLen:1,pattern:"\\S">
  } | {
    mode: "webhook"
    channel?: "last" | string<minLen:1,pattern:"\\S">
    threadId?: string | number
    accountId?: string<minLen:1>
    bestEffort?: boolean
    failureDestination?: {
      threadId?: string | number
      channel?: "last" | string<minLen:1,pattern:"\\S">
      to?: string<minLen:1,pattern:"\\S">
      mode?: "announce" | "webhook"
      accountId?: string<minLen:1>
    }
    to: string<minLen:1,pattern:"\\S">
  }
  failureAlert?: false | {
    threadId?: string | number
    after?: integer<min:1>
    channel?: "last" | string<minLen:1,pattern:"\\S">
    to?: string<minLen:1,pattern:"\\S">
    cooldownMs?: integer<min:0>
    includeSkipped?: boolean
    mode?: "announce" | "webhook"
    accountId?: string<minLen:1>
  }
}

CronUpdateParams = {
  id: string<minLen:1>
  patch: {
    ownerProfileId?: string<minLen:1>
    name?: string<minLen:1>
    displayName?: string<minLen:1,maxLen:200,pattern:"\\S"> | null
    agentId?: string<minLen:1> | null
    sessionKey?: string<minLen:1> | null
    description?: string
    enabled?: boolean
    deleteAfterRun?: boolean
    schedule?: { kind: "event"; source: string<minLen:1,pattern:"^[a-z0-9][a-z0-9._-]*$">; options: Record<string,unknown> } | { kind: "at"; at: string<minLen:1> } | { kind: "every"; everyMs: integer<min:1,max:8640000000000000>; anchorMs?: integer<min:0,max:8640000000000000> } | { kind: "cron"; expr: string<minLen:1>; tz?: string; staggerMs?: integer<min:0,max:8640000000000000> } | { kind: "on-exit"; command: string<minLen:1>; cwd?: string<minLen:1> } | {
      kind: "stream"
      command: Array<string<minLen:1>><minItems:1>
      cwd?: string<minLen:1>
      mode?: "line" | "match"
      match?: string
      batchMs?: integer
      maxBatchBytes?: integer
    }
    pacing?: { min?: string<minLen:1,pattern:"\\S">; max?: string<minLen:1,pattern:"\\S"> } | null
    activeHours?: {
      start: string<pattern:"^([01][0-9]|2[0-3]):[0-5][0-9]$">
      end: string<pattern:"^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$">
      timezone?: string<minLen:1>
    } | null
    idleOnly?: boolean | null
    cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red" | null
    trigger?: { script: string<minLen:1,maxLen:65536>; once?: boolean } | null
    sessionTarget?: "main" | "isolated" | "current" | string<pattern:"^session:.+">
    wakeMode?: "next-heartbeat" | "now"
    payload?: {
      kind: "systemEvent"
      text?: string<minLen:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "agentTurn"
      message?: string<minLen:1>
      model?: string | null
      fallbacks?: Array<string> | null
      thinking?: string | null
      timeoutSeconds?: number<min:0> | null
      allowUnsafeExternalContent?: boolean
      lightContext?: boolean
      skipIfScratchEmpty?: boolean
      includeReasoning?: boolean
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "command"
      argv?: Array<string<minLen:1>><minItems:1>
      cwd?: string<minLen:1>
      env?: Record<string,string>
      input?: string
      timeoutSeconds?: number<min:0> | null
      noOutputTimeoutSeconds?: number<min:0>
      outputMaxBytes?: integer<min:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "script"
      script?: string<minLen:1,maxLen:65536>
      timeoutSeconds?: number<min:1> | null
      toolBudget?: integer<min:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    }
    delivery?: {
      mode?: "none" | "announce" | "webhook"
      target?: "owner" | null
      directPolicy?: "allow" | "block" | null
      channel?: "last" | string<minLen:1,pattern:"\\S"> | null
      threadId?: string | number | null
      accountId?: string<minLen:1> | null
      bestEffort?: boolean
      failureDestination?: {
        threadId?: string | number | null
        channel?: "last" | string<minLen:1,pattern:"\\S"> | null
        to?: string<minLen:1,pattern:"\\S"> | null
        mode?: "announce" | "webhook" | null
        accountId?: string<minLen:1> | null
      } | null
      completionDestination?: { mode: "webhook"; to: string<minLen:1,pattern:"\\S"> } | null
      to?: string<minLen:1,pattern:"\\S"> | null
    }
    failureAlert?: false | {
      threadId?: string | number | null
      after?: integer<min:1> | null
      channel?: "last" | string<minLen:1,pattern:"\\S"> | null
      to?: string<minLen:1,pattern:"\\S"> | null
      cooldownMs?: integer<min:0> | null
      includeSkipped?: boolean | null
      mode?: "announce" | "webhook" | null
      accountId?: string<minLen:1> | null
    } | null
    state?: {
      nextRunAtMs?: integer<min:0,max:8640000000000000>
      runningAtMs?: integer<min:0,max:8640000000000000>
      lastRunAtMs?: integer<min:0,max:8640000000000000>
      lastRunStatus?: "ok" | "error" | "skipped"
      lastStatus?: "ok" | "error" | "skipped"
      lastError?: string
      lastErrorReason?: "auth" | "auth_permanent" | "format" | "rate_limit" | "overloaded" | "billing" | "server_error" | "route_unavailable" | "timeout" | "tls_certificate" | "context_overflow" | "model_not_found" | "session_expired" | "empty_response" | "no_error_details" | "unclassified" | "unknown"
      lastDurationMs?: integer<min:0>
      consecutiveErrors?: integer<min:0>
      consecutiveSkipped?: integer<min:0>
      lastDelivered?: boolean
      lastDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
      lastDeliveryError?: string
      lastFailureNotificationDelivered?: boolean
      lastFailureNotificationDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
      lastFailureNotificationDeliveryError?: string
      lastFailureAlertAtMs?: integer<min:0,max:8640000000000000>
      lastTriggerEvalAtMs?: integer<min:0,max:8640000000000000>
      triggerEvalCount?: integer<min:0>
      lastTriggerFireAtMs?: integer<min:0,max:8640000000000000>
      triggerState?: unknown
      streamStatus?: "starting" | "running" | "restarting" | "stopped" | "disabled" | "error"
      streamError?: string
      streamConsecutiveFailures?: integer<min:0>
      streamRestartExhausted?: boolean
      streamDroppedBatches?: integer<min:0>
      streamCoalescedBatches?: integer<min:0>
      streamLastStartedAtMs?: integer<min:0,max:8640000000000000>
      streamLastExitAtMs?: integer<min:0,max:8640000000000000>
    }
  }
  expectedConfigRevision?: string<minLen:1,maxLen:128>
} | {
  jobId: string<minLen:1>
  patch: {
    ownerProfileId?: string<minLen:1>
    name?: string<minLen:1>
    displayName?: string<minLen:1,maxLen:200,pattern:"\\S"> | null
    agentId?: string<minLen:1> | null
    sessionKey?: string<minLen:1> | null
    description?: string
    enabled?: boolean
    deleteAfterRun?: boolean
    schedule?: { kind: "event"; source: string<minLen:1,pattern:"^[a-z0-9][a-z0-9._-]*$">; options: Record<string,unknown> } | { kind: "at"; at: string<minLen:1> } | { kind: "every"; everyMs: integer<min:1,max:8640000000000000>; anchorMs?: integer<min:0,max:8640000000000000> } | { kind: "cron"; expr: string<minLen:1>; tz?: string; staggerMs?: integer<min:0,max:8640000000000000> } | { kind: "on-exit"; command: string<minLen:1>; cwd?: string<minLen:1> } | {
      kind: "stream"
      command: Array<string<minLen:1>><minItems:1>
      cwd?: string<minLen:1>
      mode?: "line" | "match"
      match?: string
      batchMs?: integer
      maxBatchBytes?: integer
    }
    pacing?: { min?: string<minLen:1,pattern:"\\S">; max?: string<minLen:1,pattern:"\\S"> } | null
    activeHours?: {
      start: string<pattern:"^([01][0-9]|2[0-3]):[0-5][0-9]$">
      end: string<pattern:"^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$">
      timezone?: string<minLen:1>
    } | null
    idleOnly?: boolean | null
    cyberAccessProgram?: "standard" | "daybreak_blue" | "daybreak_red" | null
    trigger?: { script: string<minLen:1,maxLen:65536>; once?: boolean } | null
    sessionTarget?: "main" | "isolated" | "current" | string<pattern:"^session:.+">
    wakeMode?: "next-heartbeat" | "now"
    payload?: {
      kind: "systemEvent"
      text?: string<minLen:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "agentTurn"
      message?: string<minLen:1>
      model?: string | null
      fallbacks?: Array<string> | null
      thinking?: string | null
      timeoutSeconds?: number<min:0> | null
      allowUnsafeExternalContent?: boolean
      lightContext?: boolean
      skipIfScratchEmpty?: boolean
      includeReasoning?: boolean
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "command"
      argv?: Array<string<minLen:1>><minItems:1>
      cwd?: string<minLen:1>
      env?: Record<string,string>
      input?: string
      timeoutSeconds?: number<min:0> | null
      noOutputTimeoutSeconds?: number<min:0>
      outputMaxBytes?: integer<min:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    } | {
      kind: "script"
      script?: string<minLen:1,maxLen:65536>
      timeoutSeconds?: number<min:1> | null
      toolBudget?: integer<min:1>
      toolsAllow?: Array<string> | null
      toolsAllowIsDefault?: boolean
    }
    delivery?: {
      mode?: "none" | "announce" | "webhook"
      target?: "owner" | null
      directPolicy?: "allow" | "block" | null
      channel?: "last" | string<minLen:1,pattern:"\\S"> | null
      threadId?: string | number | null
      accountId?: string<minLen:1> | null
      bestEffort?: boolean
      failureDestination?: {
        threadId?: string | number | null
        channel?: "last" | string<minLen:1,pattern:"\\S"> | null
        to?: string<minLen:1,pattern:"\\S"> | null
        mode?: "announce" | "webhook" | null
        accountId?: string<minLen:1> | null
      } | null
      completionDestination?: { mode: "webhook"; to: string<minLen:1,pattern:"\\S"> } | null
      to?: string<minLen:1,pattern:"\\S"> | null
    }
    failureAlert?: false | {
      threadId?: string | number | null
      after?: integer<min:1> | null
      channel?: "last" | string<minLen:1,pattern:"\\S"> | null
      to?: string<minLen:1,pattern:"\\S"> | null
      cooldownMs?: integer<min:0> | null
      includeSkipped?: boolean | null
      mode?: "announce" | "webhook" | null
      accountId?: string<minLen:1> | null
    } | null
    state?: {
      nextRunAtMs?: integer<min:0,max:8640000000000000>
      runningAtMs?: integer<min:0,max:8640000000000000>
      lastRunAtMs?: integer<min:0,max:8640000000000000>
      lastRunStatus?: "ok" | "error" | "skipped"
      lastStatus?: "ok" | "error" | "skipped"
      lastError?: string
      lastErrorReason?: "auth" | "auth_permanent" | "format" | "rate_limit" | "overloaded" | "billing" | "server_error" | "route_unavailable" | "timeout" | "tls_certificate" | "context_overflow" | "model_not_found" | "session_expired" | "empty_response" | "no_error_details" | "unclassified" | "unknown"
      lastDurationMs?: integer<min:0>
      consecutiveErrors?: integer<min:0>
      consecutiveSkipped?: integer<min:0>
      lastDelivered?: boolean
      lastDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
      lastDeliveryError?: string
      lastFailureNotificationDelivered?: boolean
      lastFailureNotificationDeliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
      lastFailureNotificationDeliveryError?: string
      lastFailureAlertAtMs?: integer<min:0,max:8640000000000000>
      lastTriggerEvalAtMs?: integer<min:0,max:8640000000000000>
      triggerEvalCount?: integer<min:0>
      lastTriggerFireAtMs?: integer<min:0,max:8640000000000000>
      triggerState?: unknown
      streamStatus?: "starting" | "running" | "restarting" | "stopped" | "disabled" | "error"
      streamError?: string
      streamConsecutiveFailures?: integer<min:0>
      streamRestartExhausted?: boolean
      streamDroppedBatches?: integer<min:0>
      streamCoalescedBatches?: integer<min:0>
      streamLastStartedAtMs?: integer<min:0,max:8640000000000000>
      streamLastExitAtMs?: integer<min:0,max:8640000000000000>
    }
  }
  expectedConfigRevision?: string<minLen:1,maxLen:128>
}

CronRemoveParams = { id: string<minLen:1>; expectedConfigRevision?: string<minLen:1,maxLen:128> } | { jobId: string<minLen:1>; expectedConfigRevision?: string<minLen:1,maxLen:128> }

CronRunParams = {
  id: string<minLen:1>
  mode?: "due" | "force" | "if-enabled"
  expectedProcessInstanceId?: string<minLen:1>
  waitTimeoutMs?: integer<min:0,max:2147483647>
} | {
  jobId: string<minLen:1>
  mode?: "due" | "force" | "if-enabled"
  expectedProcessInstanceId?: string<minLen:1>
  waitTimeoutMs?: integer<min:0,max:2147483647>
}

CronRunsParams = {
  agentId?: string<minLen:1>
  view?: "full" | "summary"
  scope?: "job" | "all"
  id?: string<minLen:1,pattern:"^[^/\\\\]+$">
  jobId?: string<minLen:1,pattern:"^[^/\\\\]+$">
  runId?: string<minLen:1>
  limit?: integer<min:1,max:200>
  offset?: integer<min:0>
  statuses?: Array<"ok" | "error" | "skipped"><minItems:1,maxItems:3>
  status?: "all" | "ok" | "error" | "skipped"
  deliveryStatuses?: Array<"delivered" | "not-delivered" | "unknown" | "not-requested"><minItems:1,maxItems:4>
  deliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
  query?: string
  sortDir?: "asc" | "desc"
}

CronRunLogEntry = {
  result?: { outcome: "no_change"; summary?: string<minLen:1,maxLen:2000,pattern:"\\S"> } | {
    outcome: "progress" | "done" | "blocked" | "needs_attention"
    summary: string<minLen:1,maxLen:2000,pattern:"\\S">
  }
  ts: integer<min:0>
  jobId: string<minLen:1>
  action: "finished"
  status?: "ok" | "error" | "skipped"
  completionStatus?: "succeeded" | "failed" | "unknown"
  error?: string
  errorReason?: "auth" | "auth_permanent" | "format" | "rate_limit" | "overloaded" | "billing" | "server_error" | "route_unavailable" | "timeout" | "tls_certificate" | "context_overflow" | "model_not_found" | "session_expired" | "empty_response" | "no_error_details" | "unclassified" | "unknown"
  summary?: string
  diagnostics?: {
    summary?: string
    entries: Array<{
      ts: integer<min:0>
      source: "cron-preflight" | "cron-setup" | "model-preflight" | "agent-run" | "tool" | "exec" | "delivery"
      severity: "info" | "warn" | "error"
      message: string
      toolName?: string
      exitCode?: number | null
      truncated?: boolean
    }>
  }
  delivered?: boolean
  deliveryStatus?: "delivered" | "not-delivered" | "unknown" | "not-requested"
  deliveryError?: string
  deliverySuppressionReason?: string
  failureNotificationDelivery?: { delivered?: boolean; status: "delivered" | "not-delivered" | "unknown" | "not-requested"; error?: string }
  delivery?: {
    intended?: {
      channel?: string
      to?: string | null
      accountId?: string
      threadId?: string | number
      source?: "explicit" | "last" | "owner"
    }
    resolved?: {
      channel?: string
      to?: string | null
      accountId?: string
      threadId?: string | number
      source?: "explicit" | "last" | "owner"
      ok: boolean
      error?: string
    }
    messageToolSentTo?: Array<{ channel: string; to?: string; accountId?: string; threadId?: string }>
    receipts?: Array<{ channel: string; to: string; accountId?: string; threadId?: string | number; messageId: string }>
    fallbackUsed?: boolean
    delivered?: boolean
  }
  sessionId?: string<minLen:1>
  sessionKey?: string<minLen:1>
  runId?: string<minLen:1>
  runAtMs?: integer<min:0>
  durationMs?: integer<min:0>
  nextRunAtMs?: integer<min:0>
  triggerFired?: boolean
  model?: string
  provider?: string
  usage?: {
    input_tokens?: number
    output_tokens?: number
    total_tokens?: number
    cache_read_tokens?: number
    cache_write_tokens?: number
  }
  jobName?: string
}

```

### A.7 System, nodes, approvals, media

```ts
SystemInfoParams = {}

SystemInfoResult = {
  machineName: string
  hostname: string
  platform: string
  release: string
  arch: string
  osLabel: string
  lanAddress?: string
  port?: integer
  runtime?: "node" | "bun"
  nodeVersion: string
  pid: integer
  processInstanceId?: string<minLen:1>
  uptimeMs: integer
  hostUptimeMs?: integer<min:0>
  cpuCount: integer
  cpuModel?: string
  loadAverage?: Array<unknown><minItems:3>
  memoryTotalBytes: integer
  memoryFreeBytes: integer
  eventLoop?: {
    degraded: boolean
    degradedSinceMs?: integer<min:0> | null
    reasons: Array<"event_loop_delay" | "event_loop_utilization" | "cpu">
    intervalMs: number<min:0>
    delayP99Ms: number<min:0>
    delayMaxMs: number<min:0>
    utilization: number<min:0>
    cpuCoreRatio: number<min:0>
    cpuBreakdown?: {
      mainThreadCoreRatio?: number<min:0>
      workerCoreRatio?: number<min:0>
      otherThreadsCoreRatio?: number<min:0>
      hostUtilization?: number<min:0,max:1>
      hostCpuCount?: integer<min:1>
    }
  }
  processMemory?: {
    rssBytes: integer<min:0>
    heapUsedBytes: integer<min:0>
    heapTotalBytes: integer<min:0>
    externalBytes?: integer<min:0>
    arrayBuffersBytes?: integer<min:0>
  }
  diskTotalBytes?: integer
  diskAvailableBytes?: integer
  diskPath?: string
  disks?: Array<{ path: string<minLen:1>; totalBytes: integer<min:1>; availableBytes: integer<min:0> }>
  defaultAgentUtilityModel?: {
    status: "auto"
    model: string<minLen:1>
    runtime?: { id: string<minLen:1>; kind: "api" | "cli" | "harness"; label: string<minLen:1> }
  } | {
    status: "configured"
    model: string<minLen:1>
    runtime?: { id: string<minLen:1>; kind: "api" | "cli" | "harness"; label: string<minLen:1> }
  } | { status: "disabled" } | { status: "unavailable" }
}

NodeListParams = {}

NodeDescribeParams = { nodeId: string<minLen:1> }

NodeInvokeParams = {
  nodeId: string<minLen:1>
  command: string<minLen:1>
  params?: unknown
  timeoutMs?: integer<min:0>
  idempotencyKey: string<minLen:1>
  sessionKey?: string<minLen:1>
  turnSourceChannel?: string
  turnSourceTo?: string
  turnSourceAccountId?: string
  turnSourceThreadId?: string | number
}

NodeInvokeRequestEvent = {
  id: string<minLen:1>
  nodeId: string<minLen:1>
  command: string<minLen:1>
  paramsJSON?: string
  timeoutMs?: integer<min:0>
  idempotencyKey?: string<minLen:1>
}

NodeInvokeResultParams = {
  id: string<minLen:1>
  nodeId: string<minLen:1>
  ok: boolean
  payload?: unknown
  payloadJSON?: string
  error?: {
    code?: string<minLen:1>
    message?: string<minLen:1>
    details?: {
      capabilities: Array<string<minLen:1>><minItems:1,uniqueItems:true>
      state: "not-determined"|"denied"|"restart-required"|"stale-grant"|"disabled-in-openclaw"
    }
  }
}

NodeInvokeProgressParams = { invokeId: string<minLen:1>; nodeId: string<minLen:1>; seq: integer<min:0>; chunk: string<maxLen:16384> }

NodeInvokeCancelEvent = { invokeId: string<minLen:1>; nodeId: string<minLen:1> }

NodeEventParams = { event: string<minLen:1>; payload?: unknown; payloadJSON?: string }

NodePairListParams = {}

NodePairApproveParams = { requestId: string<minLen:1> }

NodePendingAckParams = { ids: Array<string<minLen:1>><minItems:1> }

ExecApprovalRequestParams = {
  id?: string<minLen:1>
  command?: string<minLen:1>
  commandArgv?: Array<string>
  systemRunPlan?: {
    argv: Array<string>
    cwd: string | null
    commandText: string
    commandPreview?: string | null
    agentId: string | null
    sessionKey: string | null
    policySnapshot?: {
      security: "deny" | "allowlist" | "full"
      ask: "off" | "on-miss" | "always"
      askFallback: "deny" | "allowlist" | "full"
      autoAllowSkills: boolean
      allowAlways?: boolean
      allowlistRules: Array<{ pattern: string; argPattern?: string; source?: "allow-always" }>
    }
    mutableFileOperand?: { argvIndex: integer<min:0>; path: string; sha256: string } | null
  }
  env?: Record<string,string>
  cwd?: string | null
  nodeId?: string<minLen:1> | null
  host?: string | null
  security?: string | null
  ask?: string | null
  acceptsNote?: boolean<deprecated:true>
  warningText?: string | null
  scope?: {
    kind: "message-send"
    target: string<minLen:1,maxLen:128>
    recipientCount: integer<min:1,max:1000000>
    recipients?: Array<string<minLen:1,maxLen:128>><maxItems:5>
    audience?: "internal" | "external"
  } | {
    kind: "payment"
    amount: string<minLen:1,maxLen:40>
    currency: string<minLen:1,maxLen:12>
    target: string<minLen:1,maxLen:128>
  } | { kind: "external-post"; target: string<minLen:1,maxLen:128>; visibility: "public" | "restricted" } | {
    kind: "standing-grant"
    automation: string<minLen:1,maxLen:128>
    command: string<minLen:1,maxLen:256>
    expiresInDays?: integer<min:1,max:3650>
  }
  unavailableDecisions?: Array<"allow-always"><minItems:1,maxItems:1>
  commandSpans?: Array<{ startIndex: integer<min:0>; endIndex: integer<min:1> }>
  agentId?: string | null
  resolvedPath?: string | null
  sessionKey?: string | null
  sessionId?: string | null
  runId?: string | null
  toolCallId?: string | null
  turnSourceChannel?: string | null
  turnSourceTo?: string | null
  turnSourceAccountId?: string | null
  turnSourceThreadId?: string | number | null
  approvalReviewerDeviceIds?: Array<string<minLen:1>>
  requireDeliveryRoute?: boolean
  suppressDelivery?: boolean
  deliverToApprovalClientsOnly?: boolean
  timeoutMs?: integer<min:1>
  twoPhase?: boolean
}

ExecApprovalResolveParams = {
  id: string<minLen:1>
  decision: string<minLen:1>
  reviewer?: {
    channel: string<minLen:1>
    accountId: string<minLen:1>
    senderId: string<minLen:1>
    conversationId?: string<minLen:1>
  }
  grantExpiresInDays?: integer<min:1,max:3650>
}

TalkConfigParams = { includeSecrets?: boolean }

TalkSpeakParams = {
  text: string<minLen:1>
  voiceId?: string
  modelId?: string
  outputFormat?: string
  speed?: number
  rateWpm?: integer<min:1>
  stability?: number
  similarity?: number
  style?: number
  speakerBoost?: boolean
  seed?: integer<min:0>
  normalize?: string
  language?: string
  latencyTier?: integer<min:0>
}

TtsSpeakParams = { text: string<minLen:1> }

TtsSpeakResult = {
  audioBase64: string<minLen:1>
  provider: string<minLen:1>
  outputFormat?: string
  mimeType?: string
  fileExtension?: string
}

WebLoginStartParams = {
  channel?: string<minLen:1>
  force?: boolean
  timeoutMs?: integer<min:0>
  verbose?: boolean
  accountId?: string
}

WebLoginWaitParams = {
  channel?: string<minLen:1>
  sessionKey?: string<minLen:1>
  timeoutMs?: integer<min:0>
  accountId?: string
  currentQrDataUrl?: string<maxLen:16384,pattern:"^data:image/png;base64,">
}

WakeParams = { /*open*/
  mode: "now" | "next-heartbeat"
  text: string<minLen:1>
  sessionKey?: string<minLen:1>
  agentId?: string<minLen:1>
}

SendParams = {
  to: string<minLen:1>
  message?: string
  mediaUrl?: string
  mediaUrls?: Array<string>
  buffer?: string
  filename?: string
  contentType?: string
  asVoice?: boolean
  gifPlayback?: boolean
  channel?: string
  accountId?: string
  agentId?: string
  replyToId?: string
  threadId?: string
  forceDocument?: boolean
  silent?: boolean
  parseMode?: "HTML"
  sessionKey?: string
  idempotencyKey: string<minLen:1>
}

PollParams = {
  to: string<minLen:1>
  question: string<minLen:1>
  options: Array<string<minLen:1>><minItems:2,maxItems:12>
  maxSelections?: integer<min:1,max:12>
  durationSeconds?: integer<min:1,max:604800>
  durationHours?: integer<min:1>
  silent?: boolean
  isAnonymous?: boolean
  threadId?: string
  channel?: string
  accountId?: string
  idempotencyKey: string<minLen:1>
}

ChannelsStatusParams = { probe?: boolean; timeoutMs?: integer<min:0>; channel?: string<minLen:1> }

LogsTailParams = { cursor?: integer<min:0>; limit?: integer<min:1,max:5000>; maxBytes?: integer<min:1,max:1000000> }

```

`ModelsListParams` (raw JSON Schema):

```json
{"type":"object","properties":{"agentId":{"type":"string","minLength":1},"sessionKey":{"type":"string","minLength":1},"recordingTarget":{"type":"object","required":["provider","model"],"properties":{"provider":{"type":"string","minLength":1},"model":{"type":"string","minLength":1},"agentRuntime":{"type":"string","minLength":1}},"additionalProperties":false},"authProfileId":{"type":"string","minLength":1,"maxLength":256},"provider":{"type":"string","minLength":1},"includeDetails":{"type":"boolean"},"includeProviderCapabilities":{"type":"boolean"},"includeDefaultModels":{"type":"boolean"},"preparedOnly":{"type":"boolean"},"refresh":{"type":"boolean"},"view":{"anyOf":[{"type":"string","const":"default"},{"type":"string","const":"configured"},{"type":"string","const":"provider-config"},{"type":"string","const":"all"}]}},"additionalProperties":false,"allOf":[{"not":{"properties":{"preparedOnly":{"const":true},"refresh":{"const":true}},"required":["preparedOnly","refresh"]}},{"not":{"required":["sessionKey","authProfileId"]}},{"not":{"required":["sessionKey","recordingTarget"]}}]}
```

---

## Appendix B. T2: every gateway method with a verdict (generated)

Extracted from `src/gateway/methods/core-descriptors.ts` and `core-descriptors.appended.ts`: 600 core methods. Plugins can add more.

- **Scope**: `node` = node role only; `dynamic` = depends on params. *hidden* = callable but not listed in `features.methods` by the official gateway.
- **Since**: release month in the registry. `<=2026.7` means it predates tracking.
- **Used by**: the method name occurs as a string literal or generated constant in that client's non-test source (i iOS/macOS shared code, a Android, u Control UI, c CLI/TUI). This is a text search: it shows a reference, not that the call happens at startup, and it can miss names built at runtime.
- **Verdict** is a judgement for a single-user phone gateway. *implement* = real behaviour; *stub or later* = optional, and if you answer it, return the typed empty result; *omit* = leave out of `features.methods` and return `unknown method`.

Never advertise a stub that pretends to have done something. `config.set`, `config.patch`, `config.apply`, `update.*`, `terminal.*`, `secrets.*` and `plugins.*` are omitted deliberately: the phone has no equivalent, or exposing it remotely is unsafe.

Totals: implement P0 27, implement P1 65, omit 472, stub or later P2 36.

### `agent` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `agent` | dynamic | <=2026.7 | i a u c | implement P0 |
| `agent.identity.get` | read | <=2026.7 | i u | implement P1 |
| `agent.wait` | write | <=2026.7 | i u c | implement P0 |

### `agents` (10)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `agents.list` | read | <=2026.7 | i a u c | implement P0 |
| `agents.create` | admin | <=2026.7 | u c | implement P1 |
| `agents.update` | admin | <=2026.7 | u | implement P1 |
| `agents.delete` | admin | <=2026.7 | u c | implement P1 |
| `agents.files.list` | read | <=2026.7 | u | implement P1 |
| `agents.files.get` | read | <=2026.7 | u | implement P1 |
| `agents.files.set` | admin | <=2026.7 | u | implement P1 |
| `agents.workspace.list` | read | 2026.7 | i a | omit |
| `agents.workspace.get` | read | 2026.7 | i a | omit |
| `agents.avatar.generate` | admin | 2026.10 | u | omit |

### `approval` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `approval.get` | approvals | 2026.7 | i a u c | implement P1 |
| `approval.resolve` | approvals | 2026.7 | i a u c | implement P1 |
| `approval.history` | approvals | 2026.7 | u | stub or later P2 |

### `artifacts` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `artifacts.list` | read | <=2026.7 | i u | omit |
| `artifacts.get` | read | <=2026.7 | - | omit |
| `artifacts.download` | read | <=2026.7 | i a u c | omit |

### `assistant` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `assistant.media.get` | read *hidden* | <=2026.7 | - | omit |

### `attach` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `attach.grant` | admin | <=2026.7 | c | omit |
| `attach.revoke` | admin | <=2026.7 | c | omit |

### `audit` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `audit.list` | read | 2026.7 | c | omit |
| `audit.activity.list` | read | 2026.7 | c | omit |
| `audit.run.inspect` | read | 2026.7 | u c | omit |

### `backup` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `backup.status` | read | 2026.9 | u | omit |
| `backup.recordOutcome` | admin | 2026.9 | c | omit |

### `board` (9)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `board.get` | read | <=2026.7 | u | omit |
| `board.update` | write | <=2026.7 | u | omit |
| `board.widget.put` | write | <=2026.7 | u | omit |
| `board.widget.grant` | approvals | <=2026.7 | u | omit |
| `board.widget.appView` | read | 2026.7 | u | omit |
| `board.event` | write | <=2026.7 | u | omit |
| `board.prompt.authorize` | read | 2026.7 | u | omit |
| `board.data.read` | read | 2026.7 | u | omit |
| `board.action` | write | 2026.7 | u | omit |

### `canvas` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `canvas.document.view` | read | 2026.9 | u | omit |
| `canvas.document.preview` | read | 2026.9 | u | omit |

### `catalog` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `catalog.browse` | read | 2026.9 | - | omit |
| `catalog.searchKeywords` | read | 2026.9 | - | omit |

### `channels` (7)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `channels.status` | read | <=2026.7 | a u c | implement P1 |
| `channels.start` | admin | <=2026.7 | c | stub or later P2 |
| `channels.stop` | admin | <=2026.7 | c | stub or later P2 |
| `channels.logout` | admin | <=2026.7 | u c | stub or later P2 |
| `channels.pairing.list` | pairing | 2026.7 | u c | omit |
| `channels.pairing.approve` | dynamic | 2026.7 | u c | omit |
| `channels.pairing.dismiss` | pairing | 2026.7 | u | omit |

### `chat` (13)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `chat.history` | read | <=2026.7 | i a u c | implement P0 |
| `chat.startup` | read | <=2026.7 | u | implement P0 |
| `chat.metadata` | read | <=2026.7 | i a u | implement P0 |
| `chat.message.get` | read | <=2026.7 | i a u c | implement P1 |
| `chat.abort` | write | <=2026.7 | i a u c | implement P0 |
| `chat.send` | write | <=2026.7 | i a u c | implement P0 |
| `chat.inject` | admin *hidden* | <=2026.7 | - | omit |
| `chat.toolTitles` | write | <=2026.7 | - | omit |
| `chat.predict` | write | 2026.10 | u | omit |
| `chat.pendingInputs.dismiss` | write | 2026.10 | u | omit |
| `chat.steerNow` | write | 2026.11 | u | omit |
| `chat.pendingInputs.own` | sessions.read | 2026.11 | u | omit |
| `chat.videoUpload` | write | 2026.12 | i | omit |

### `commands` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `commands.list` | read | <=2026.7 | i u c | implement P1 |

### `computer` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `computer.status` | read | 2026.9 | - | omit |
| `computer.invoke` | write | 2026.9 | - | omit |

### `config` (7)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `config.get` | read | <=2026.7 | i a u c | implement P0 |
| `config.schema` | read | <=2026.7 | u | stub or later P2 |
| `config.schema.lookup` | read | <=2026.7 | u | stub or later P2 |
| `config.set` | admin | <=2026.7 | u | omit |
| `config.apply` | admin | <=2026.7 | u | omit |
| `config.patch` | admin | <=2026.7 | i u c | omit |
| `config.openFile` | admin *hidden* | <=2026.7 | u | omit |

### `connect` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `connect` | admin *hidden* | <=2026.7 | i a u c | implement P0 |

### `controlUi` (6)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `controlUi.githubPreview` | read | <=2026.7 | - | omit |
| `controlUi.sessionPullRequests.subscribe` | read | 2026.7 | i u | omit |
| `controlUi.sessionPreview` | read | 2026.8 | u | omit |
| `controlUi.sessionPullRequests.checks` | read | 2026.9 | u | omit |
| `controlUi.linkPreview` | read | 2026.9 | u | omit |
| `controlUi.githubDetail` | read | 2026.9 | - | omit |

### `conversations` (4)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `conversations.send` | admin | <=2026.7 | - | omit |
| `conversations.turn` | admin | <=2026.7 | - | omit |
| `conversations.turn.cancel` | admin | <=2026.7 | - | omit |
| `conversations.list` | admin | <=2026.7 | u | omit |

### `cron` (15)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `cron.get` | read | <=2026.7 | i a u c | implement P1 |
| `cron.list` | read | <=2026.7 | i a u c | implement P1 |
| `cron.status` | read | <=2026.7 | a u c | implement P1 |
| `cron.add` | admin | <=2026.7 | i u c | implement P1 |
| `cron.update` | admin | <=2026.7 | i a u c | implement P1 |
| `cron.remove` | admin | <=2026.7 | i a u c | implement P1 |
| `cron.run` | admin | <=2026.7 | i a u c | implement P1 |
| `cron.runs` | read | <=2026.7 | i a u c | implement P1 |
| `cron.scratch.get` | admin | 2026.7 | u c | omit |
| `cron.scratch.set` | admin | 2026.7 | u c | omit |
| `cron.history` | read | 2026.9 | - | omit |
| `cron.bind` | admin | 2026.10 | c | omit |
| `cron.acknowledgeFailure` | read | 2026.11 | u | omit |
| `cron.listSuspended` | cron | 2026.12 | u | omit |
| `cron.reauthorize` | cron | 2026.12 | u | omit |

### `debugProxy` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `debugProxy.capture` | admin | 2026.9 | c | omit |

### `desktop` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `desktop.observe` | admin | 2026.8 | i a u | omit |
| `desktop.launch` | admin | 2026.8 | u | omit |
| `desktop.release` | admin | 2026.9 | u | omit |

### `device` (12)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `device.pair.list` | pairing | <=2026.7 | a u c | implement P0 |
| `device.pair.approve` | pairing | <=2026.7 | a u c | implement P0 |
| `device.pair.reject` | pairing | <=2026.7 | a u c | implement P0 |
| `device.pair.remove` | pairing | <=2026.7 | a u c | implement P1 |
| `device.pair.rename` | pairing | 2026.7 | u c | implement P1 |
| `device.token.rotate` | pairing | <=2026.7 | u | implement P1 |
| `device.token.revoke` | pairing | <=2026.7 | u | implement P1 |
| `device.pair.setupCode` | admin *hidden* | <=2026.7 | i u c | implement P1 |
| `device.pair.setupStatus` | admin *hidden* | 2026.8 | u | implement P1 |
| `device.pair.code` | admin *hidden* | 2026.11 | c | omit |
| `device.scopes.requestUpgrade` | read | 2026.8 | u | omit |
| `device.scopes.waitUpgrade` | read | 2026.8 | u | omit |

### `diagnostics` (6)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `diagnostics.stability` | read | <=2026.7 | c | omit |
| `diagnostics.lanes` | read | 2026.8 | u | omit |
| `diagnostics.cpuProfile` | admin | 2026.9 | - | omit |
| `diagnostics.heapProfile` | admin | 2026.9 | - | omit |
| `diagnostics.heapSnapshot` | admin | 2026.9 | - | omit |
| `diagnostics.capabilities` | read | 2026.10 | c | omit |

### `doctor` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `doctor.memory.status` | read | <=2026.7 | u c | omit |

### `environments` (10)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `environments.list` | dynamic | 2026.7 | i u | omit |
| `environments.status` | read | 2026.7 | u | omit |
| `environments.create` | admin | 2026.7 | - | omit |
| `environments.destroy` | admin | 2026.7 | u | omit |
| `environments.prepare` | admin | 2026.9 | u | omit |
| `environments.session.status` | read | 2026.9 | u | omit |
| `environments.session.create` | admin | 2026.9 | - | omit |
| `environments.session.destroy` | admin | 2026.9 | - | omit |
| `environments.session.exec` | admin | 2026.9 | - | omit |
| `environments.adoptSuggestedProfile` | admin | 2026.10 | u | omit |

### `exec` (12)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `exec.approval.get` | approvals | <=2026.7 | i a | implement P1 |
| `exec.approval.list` | approvals | <=2026.7 | i a u c | implement P1 |
| `exec.approval.request` | approvals | <=2026.7 | - | implement P1 |
| `exec.approval.waitDecision` | approvals | <=2026.7 | - | implement P1 |
| `exec.approval.resolve` | approvals | <=2026.7 | i a | implement P1 |
| `exec.approvals.get` | admin | <=2026.7 | u c | omit |
| `exec.approvals.set` | admin | <=2026.7 | c | omit |
| `exec.approvals.node.get` | admin | <=2026.7 | c | omit |
| `exec.approvals.node.set` | admin | <=2026.7 | c | omit |
| `exec.approval.grants.list` | approvals | 2026.8 | u c | omit |
| `exec.approval.grants.revoke` | approvals | 2026.8 | u c | omit |
| `exec.approvals.native.commit` | admin | 2026.10 | c | omit |

### `factory` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `factory.githubPublication.redeem` | admin | 2026.10 | - | omit |

### `fs` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `fs.listDir` | dynamic | <=2026.7 | i u | omit |

### `gateway` (8)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `gateway.identity.get` | read | <=2026.7 | i | implement P1 |
| `gateway.restart.preflight` | read | <=2026.7 | - | omit |
| `gateway.restart.request` | admin | <=2026.7 | c | omit |
| `gateway.suspend.prepare` | admin | 2026.7 | c | omit |
| `gateway.suspend.status` | read | 2026.7 | c | omit |
| `gateway.suspend.resume` | admin | 2026.7 | c | omit |
| `gateway.suspend.handoff` | admin | 2026.9 | c | omit |
| `gateway.stop.request` | admin | 2026.9 | c | omit |

### `health` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `health` | read | <=2026.7 | i a u c | implement P0 |
| `health.ping` | read | 2026.12 | u | implement P0 |

### `hooks` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `hooks.status` | read | 2026.7 | c | omit |

### `last-heartbeat` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `last-heartbeat` | read | <=2026.7 | u c | stub or later P2 |

### `logs` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `logs.tail` | read | <=2026.7 | a u c | stub or later P2 |

### `mcp` (23)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `mcp.app.view` | read | <=2026.7 | u | omit |
| `mcp.app.listTools` | read | <=2026.7 | u | omit |
| `mcp.app.listResources` | read | <=2026.7 | u | omit |
| `mcp.app.listResourceTemplates` | read | <=2026.7 | u | omit |
| `mcp.app.readResource` | read | <=2026.7 | u | omit |
| `mcp.app.callTool` | write | <=2026.7 | u | omit |
| `mcp.app.updateModelContext` | write | <=2026.7 | u | omit |
| `mcp.authLogin` | admin | 2026.9 | u c | omit |
| `mcp.authLogout` | admin | 2026.10 | u c | omit |
| `mcp.app.onboard` | write | 2026.9 | u | omit |
| `mcp.app.discover` | write | 2026.9 | u | omit |
| `mcp.app.launch` | write | 2026.9 | u | omit |
| `mcp.app.settings` | write | 2026.9 | u | omit |
| `mcp.app.mention` | write | 2026.9 | u | omit |
| `mcp.app.formResource` | write | 2026.9 | u | omit |
| `mcp.app.modelContext` | read | 2026.9 | u | omit |
| `mcp.app.removeModelContext` | write | 2026.9 | u | omit |
| `mcp.app.writeResource` | write | 2026.9 | u | omit |
| `mcp.app.subscribeResource` | read | 2026.9 | u | omit |
| `mcp.app.unsubscribeResource` | read | 2026.9 | u | omit |
| `mcp.app.openFile` | read | 2026.9 | u | omit |
| `mcp.events.list` | read | 2026.10 | u | omit |
| `mcp.authStatus` | read | 2026.11 | i u | omit |

### `memory` (4)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `memory.search` | read | 2026.7 | c | omit |
| `memory.get` | read | 2026.9 | - | omit |
| `memory.status` | read | 2026.9 | - | omit |
| `memory.search.owner` | admin | 2026.9 | - | omit |

### `mentions` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `mentions.list` | read | 2026.8 | u | omit |
| `mentions.dismiss` | read | 2026.8 | u | omit |

### `message` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `message.action` | write | <=2026.7 | c | omit |

### `migrations` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `migrations.memory.plan` | admin | 2026.7 | u c | omit |
| `migrations.memory.apply` | admin | 2026.7 | u c | omit |

### `models` (9)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `models.list` | read | <=2026.7 | i a u c | implement P0 |
| `models.authStatus` | read | <=2026.7 | i a u c | stub or later P2 |
| `models.authLogout` | admin | <=2026.7 | i u | omit |
| `models.probe` | admin | <=2026.7 | i u | omit |
| `models.authOrderSet` | admin | 2026.8 | u | omit |
| `models.authRefresh` | admin | 2026.9 | a c | omit |
| `models.authLogin` | admin | 2026.9 | i a u c | omit |
| `models.authSetApiKey` | admin | 2026.9 | i a u c | omit |
| `models.authProfileRename` | admin | 2026.11 | u | omit |

### `nativeHook` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `nativeHook.invoke` | admin *hidden* | <=2026.7 | c | omit |

### `node` (20)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `node.pair.list` | pairing | <=2026.7 | a c | implement P1 |
| `node.pair.approve` | pairing | <=2026.7 | a u c | implement P1 |
| `node.pair.reject` | pairing | <=2026.7 | u c | implement P1 |
| `node.pair.remove` | pairing | <=2026.7 | u c | implement P1 |
| `node.rename` | pairing | <=2026.7 | c | implement P1 |
| `node.list` | read | <=2026.7 | a u c | implement P1 |
| `node.describe` | read | <=2026.7 | c | implement P1 |
| `node.pending.drain` | node | <=2026.7 | - | stub or later P2 |
| `node.pending.enqueue` | write | <=2026.7 | - | stub or later P2 |
| `node.invoke` | dynamic | <=2026.7 | c | implement P1 |
| `node.pending.pull` | node | <=2026.7 | i | implement P0 |
| `node.pending.ack` | node | <=2026.7 | i | implement P0 |
| `node.invoke.progress` | node | <=2026.7 | - | implement P1 |
| `node.invoke.result` | node | <=2026.7 | i a | implement P1 |
| `node.event` | node | <=2026.7 | i a | implement P0 |
| `node.update` | pairing | 2026.12 | u | omit |
| `node.pluginSurface.refresh` | node | <=2026.7 | i a | omit |
| `node.pluginTools.update` | node | <=2026.7 | - | omit |
| `node.skills.update` | node | <=2026.7 | - | omit |
| `node.runnerInventory.update` | node *hidden* | 2026.8 | - | omit |

### `openclaw` (15)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `openclaw.chat` | admin | <=2026.7 | a u c | omit |
| `openclaw.chat.history` | admin | 2026.7 | u | omit |
| `openclaw.changes.list` | admin | <=2026.7 | u | omit |
| `openclaw.approval.list` | approvals | <=2026.7 | i a u c | omit |
| `openclaw.setup.detect` | admin | <=2026.7 | u c | omit |
| `openclaw.setup.activate` | admin | <=2026.7 | u | omit |
| `openclaw.setup.activate.start` | admin | 2026.8 | u c | omit |
| `openclaw.setup.auth.start` | admin | <=2026.7 | u | omit |
| `openclaw.setup.prepare.start` | admin | <=2026.7 | u | omit |
| `openclaw.setup.verify` | admin | <=2026.7 | u c | omit |
| `openclaw.setup.auto` | admin | 2026.10 | u | omit |
| `openclaw.setup.runtime.start` | admin | 2026.10 | u | omit |
| `openclaw.setup.options` | admin | 2026.11 | u | omit |
| `openclaw.setup.welcome` | admin | 2026.12 | u c | omit |
| `openclaw.setup.welcome.start` | write | 2026.12 | i u c | omit |

### `openclawId` (9)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `openclawId.status` | read | 2026.11 | u c | omit |
| `openclawId.people` | admin | 2026.11 | u c | omit |
| `openclawId.authority` | admin | 2026.11 | u c | omit |
| `openclawId.account` | read | 2026.11 | u | omit |
| `openclawId.membership` | sessions.read | 2026.12 | i u | omit |
| `openclawId.enrollment.pending` | sessions.read | 2026.12 | u | omit |
| `openclawId.enrollment.approve` | sessions.read | 2026.12 | i u | omit |
| `openclawId.formerPeople` | admin | 2026.12 | u | omit |
| `openclawId.reset` | admin | 2026.12 | u c | omit |

### `plugin` (5)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `plugin.approval.list` | approvals | <=2026.7 | i a u c | omit |
| `plugin.approval.request` | approvals | <=2026.7 | - | omit |
| `plugin.approval.waitDecision` | approvals | <=2026.7 | - | omit |
| `plugin.approval.resolve` | approvals | <=2026.7 | c | omit |
| `plugin.surface.refresh` | read | <=2026.7 | i a u | omit |

### `plugins` (20)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `plugins.uiDescriptors` | read | <=2026.7 | u | omit |
| `plugins.sessionAction` | dynamic | <=2026.7 | - | omit |
| `plugins.list` | read | <=2026.7 | i u c | omit |
| `plugins.search` | read | <=2026.7 | - | omit |
| `plugins.install` | admin | <=2026.7 | i u c | omit |
| `plugins.setEnabled` | admin | <=2026.7 | i u c | omit |
| `plugins.uninstall` | admin | <=2026.7 | u c | omit |
| `plugins.refresh` | admin | <=2026.7 | - | omit |
| `plugins.inspect` | read | 2026.8 | u c | omit |
| `plugins.controlUi.list` | read | 2026.9 | u | omit |
| `plugins.controlUi.reload` | admin | 2026.9 | u | omit |
| `plugins.controlUi.report` | read | 2026.9 | u | omit |
| `plugins.controlUi.status` | admin | 2026.9 | - | omit |
| `plugins.catalog.browse` | read | 2026.9 | u | omit |
| `plugins.catalog.categories` | read | 2026.9 | u | omit |
| `plugins.catalog.get` | read | 2026.9 | i u | omit |
| `plugins.reload` | admin | 2026.9 | u c | omit |
| `plugins.credentials.inspect` | admin | 2026.9 | u | omit |
| `plugins.skills.read` | read | 2026.9 | u | omit |
| `plugins.recipes` | read | 2026.12 | - | omit |

### `poll` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `poll` | write *hidden* | <=2026.7 | u c | stub or later P2 |

### `portal` (6)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `portal.list` | read | 2026.8 | u | omit |
| `portal.open` | write | 2026.8 | u | omit |
| `portal.close` | write | 2026.8 | u | omit |
| `portal.session.list` | write | 2026.9 | - | omit |
| `portal.session.open` | write | 2026.9 | - | omit |
| `portal.session.close` | write | 2026.9 | - | omit |

### `presence` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `presence.activity` | sessions.read | 2026.9 | u | omit |
| `presence.query` | read | 2026.9 | - | omit |

### `progressCard` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `progressCard.get` | read | 2026.8 | i a u | stub or later P2 |
| `progressCard.put` | write | 2026.8 | i u | omit |
| `progressCard.refresh` | write | 2026.9 | i u | omit |

### `projects` (9)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `projects.list` | read | 2026.8 | u | omit |
| `projects.register` | admin | 2026.8 | u | omit |
| `projects.remove` | admin | 2026.8 | u | omit |
| `projects.add` | write | 2026.8 | u | omit |
| `projects.searchRemote` | write | 2026.8 | u | omit |
| `projects.checkoutOptions` | read | 2026.10 | u | omit |
| `projects.moveSessionOptions` | write | 2026.11 | u | omit |
| `projects.moveSession` | write | 2026.11 | u | omit |
| `projects.rename` | admin | 2026.11 | u | omit |

### `push` (7)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `push.test` | write *hidden* | <=2026.7 | c | stub or later P2 |
| `push.web.vapidPublicKey` | write *hidden* | <=2026.7 | u | omit |
| `push.web.subscribe` | write *hidden* | <=2026.7 | u | omit |
| `push.web.unsubscribe` | write *hidden* | <=2026.7 | u | omit |
| `push.web.test` | write *hidden* | <=2026.7 | u | omit |
| `push.web.preferences.get` | read | 2026.8 | u | omit |
| `push.web.preferences.set` | write | 2026.8 | u | omit |

### `question` (5)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `question.request` | questions | 2026.7 | - | implement P1 |
| `question.waitAnswer` | questions | 2026.7 | - | implement P1 |
| `question.resolve` | questions | 2026.7 | i a u c | implement P1 |
| `question.get` | questions | 2026.7 | i a u c | implement P1 |
| `question.list` | questions | 2026.7 | i a u c | implement P1 |

### `secrets` (7)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `secrets.reload` | admin | <=2026.7 | c | omit |
| `secrets.resolve` | admin | <=2026.7 | c | omit |
| `secrets.store.list` | admin | 2026.8 | u | omit |
| `secrets.store.set` | admin | 2026.8 | u c | omit |
| `secrets.store.delete` | admin | 2026.8 | u c | omit |
| `secrets.store.import` | admin | 2026.9 | c | omit |
| `secrets.store.allowedHosts` | admin | 2026.9 | u c | omit |

### `send` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `send` | write | <=2026.7 | i a u c | stub or later P2 |

### `session` (16)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `session.discussion.info` | read | 2026.7 | u | omit |
| `session.discussion.open` | write | 2026.7 | u | omit |
| `session.visibility.set` | write | 2026.7 | u | omit |
| `session.members.list` | read | 2026.7 | - | omit |
| `session.members.add` | write | 2026.7 | i u | omit |
| `session.members.remove` | write | 2026.7 | u | omit |
| `session.suggestions.add` | write | 2026.7 | i u | omit |
| `session.suggestions.list` | read | 2026.7 | i u | omit |
| `session.suggestions.resolve` | write | 2026.7 | i u | omit |
| `session.reactions.set` | write | 2026.9 | i a u | omit |
| `session.reactions.list` | read | 2026.9 | i a u | omit |
| `session.typing` | write | 2026.7 | i u | omit |
| `session.members.listEvidence` | read | 2026.8 | i u | omit |
| `session.publicShare.set` | write | 2026.9 | u | omit |
| `session.members.setAccess` | write | 2026.11 | i u | omit |
| `session.members.revokeToolGrant` | write | 2026.12 | u | omit |

### `sessions` (81)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `sessions.list` | read | <=2026.7 | i a u c | implement P0 |
| `sessions.subscribe` | read | <=2026.7 | i a u c | implement P0 |
| `sessions.messages.subscribe` | read | <=2026.7 | i a u | implement P0 |
| `sessions.messages.unsubscribe` | read | <=2026.7 | i a u | implement P0 |
| `sessions.preview` | read | <=2026.7 | i | implement P1 |
| `sessions.describe` | read | <=2026.7 | i a u c | implement P1 |
| `sessions.rewind` | admin | <=2026.7 | i a u | stub or later P2 |
| `sessions.fork` | write | <=2026.7 | i a u | stub or later P2 |
| `sessions.create` | dynamic | <=2026.7 | i a u c | implement P0 |
| `sessions.send` | write | <=2026.7 | - | implement P1 |
| `sessions.abort` | write | <=2026.7 | i a u c | implement P1 |
| `sessions.patch` | dynamic | <=2026.7 | i a u c | implement P0 |
| `sessions.reset` | admin | <=2026.7 | i u c | implement P1 |
| `sessions.delete` | dynamic | <=2026.7 | i a u c | implement P0 |
| `sessions.compact` | admin | <=2026.7 | i u c | implement P1 |
| `sessions.groups.list` | read | <=2026.7 | i a u | stub or later P2 |
| `sessions.resolve` | read *hidden* | <=2026.7 | i a u c | implement P1 |
| `sessions.usage` | read *hidden* | <=2026.7 | i u | stub or later P2 |
| `sessions.search` | read | <=2026.7 | i u | implement P1 |
| `sessions.files.list` | read | <=2026.7 | u | omit |
| `sessions.files.get` | read | <=2026.7 | u | omit |
| `sessions.files.download` | read | 2026.10 | u | omit |
| `sessions.files.set` | admin | <=2026.7 | u | omit |
| `sessions.files.reveal` | admin | <=2026.7 | u | omit |
| `sessions.viewers.set` | read | 2026.7 | i u | omit |
| `sessions.branches.list` | read | <=2026.7 | i a u | omit |
| `sessions.branches.switch` | admin | <=2026.7 | i a u | omit |
| `sessions.goal.update` | write | 2026.8 | i u | omit |
| `sessions.goal.clear` | write | 2026.8 | i u | omit |
| `sessions.pluginPatch` | admin | <=2026.7 | - | omit |
| `sessions.cleanup` | admin | <=2026.7 | c | omit |
| `sessions.groups.defaults` | write | 2026.8 | i u | omit |
| `sessions.groups.put` | write | <=2026.7 | i u | omit |
| `sessions.groups.rename` | write | <=2026.7 | i u | omit |
| `sessions.groups.update` | write | 2026.8 | i u | omit |
| `sessions.groups.delete` | write | <=2026.7 | i u | omit |
| `sessions.get` | read *hidden* | <=2026.7 | - | omit |
| `sessions.usage.timeseries` | read *hidden* | <=2026.7 | u | omit |
| `sessions.usage.logs` | read *hidden* | <=2026.7 | u | omit |
| `sessions.steer` | write | <=2026.7 | - | omit |
| `sessions.diff` | read | <=2026.7 | i a u | omit |
| `sessions.catalog.list` | read | 2026.7 | i a u c | omit |
| `sessions.catalog.read` | read | 2026.7 | u | omit |
| `sessions.catalog.continue` | write | 2026.7 | a u | omit |
| `sessions.catalog.archive` | write | 2026.7 | i u | omit |
| `sessions.dispatch` | dynamic | 2026.7 | u | omit |
| `sessions.reclaim` | write | 2026.7 | i u | omit |
| `sessions.observer.visibility` | read | 2026.7 | i a u | omit |
| `sessions.companion.ask` | read | 2026.7 | - | omit |
| `sessions.companion.state` | read | 2026.7 | - | omit |
| `sessions.companion.reset` | write | 2026.7 | - | omit |
| `sessions.patchMany` | dynamic | 2026.8 | i u | omit |
| `sessions.catalog.startTerminal` | admin | 2026.8 | u | omit |
| `sessions.move` | dynamic | 2026.8 | u | omit |
| `sessions.assignOwner` | write | 2026.8 | i u | omit |
| `sessions.github.publish` | sessions.write | 2026.8 | u | omit |
| `sessions.github.options` | read | 2026.8 | u | omit |
| `sessions.github.status` | read | 2026.8 | u | omit |
| `sessions.github.confirm` | write | 2026.8 | u | omit |
| `sessions.title.prepare` | write | 2026.8 | u | omit |
| `sessions.storage.status` | admin | 2026.9 | u | omit |
| `sessions.storage.run` | admin | 2026.9 | u | omit |
| `sessions.activitySummary.ensure` | write | 2026.9 | u | omit |
| `sessions.setInvolvement` | read | 2026.9 | i u | omit |
| `sessions.providerReview.continue` | write | 2026.9 | u | omit |
| `sessions.catalog.import` | write | 2026.9 | u c | omit |
| `sessions.files.assets` | read | 2026.9 | u | omit |
| `sessions.processes.list` | read | 2026.9 | u | omit |
| `sessions.processes.stop` | write | 2026.9 | u | omit |
| `sessions.github.action` | dynamic | 2026.10 | - | omit |
| `sessions.github.readiness` | read | 2026.10 | - | omit |
| `sessions.files.preview` | read | 2026.10 | u | omit |
| `sessions.files.preview.release` | read | 2026.10 | u | omit |
| `sessions.groups.create` | write | 2026.10 | u | omit |
| `sessions.catalog.resolve` | read | 2026.10 | u | omit |
| `sessions.steerTarget` | write | 2026.11 | - | omit |
| `sessions.steerActive` | write | 2026.11 | - | omit |
| `sessions.files.stat` | read | 2026.11 | u | omit |
| `sessions.catalog.route` | sessions.read | 2026.11 | u | omit |
| `sessions.trajectoryArchive.status` | admin | 2026.12 | c | omit |
| `sessions.trajectoryArchive.ack` | admin | 2026.12 | c | omit |

### `set-heartbeats` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `set-heartbeats` | admin | <=2026.7 | c | omit |

### `skills` (37)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `skills.status` | read | <=2026.7 | i a u c | implement P1 |
| `skills.bins` | node | <=2026.7 | - | stub or later P2 |
| `skills.library.list` | read | 2026.8 | u c | omit |
| `skills.library.read` | read | 2026.8 | u c | omit |
| `skills.library.save` | write | 2026.8 | u c | omit |
| `skills.library.mutate` | write | 2026.8 | u c | omit |
| `skills.library.activate` | write | 2026.8 | u c | omit |
| `skills.library.import` | write | 2026.8 | u c | omit |
| `skills.library.upload` | write | 2026.8 | u c | omit |
| `skills.search` | read | <=2026.7 | a u | omit |
| `skills.detail` | read | <=2026.7 | a u | omit |
| `skills.securityVerdicts` | read | <=2026.7 | u | omit |
| `skills.skillCard` | read | <=2026.7 | u | omit |
| `skills.upload.begin` | admin | <=2026.7 | - | omit |
| `skills.upload.chunk` | admin | <=2026.7 | - | omit |
| `skills.upload.commit` | admin | <=2026.7 | - | omit |
| `skills.install` | admin | <=2026.7 | a u | omit |
| `skills.update` | admin | <=2026.7 | i a u | omit |
| `skills.curator.status` | read | <=2026.7 | - | omit |
| `skills.curator.pin` | admin | <=2026.7 | - | omit |
| `skills.curator.unpin` | admin | <=2026.7 | - | omit |
| `skills.curator.restore` | admin | <=2026.7 | - | omit |
| `skills.proposals.list` | read | <=2026.7 | - | omit |
| `skills.proposals.inspect` | read | <=2026.7 | - | omit |
| `skills.proposals.historyStatus` | read | <=2026.7 | - | omit |
| `skills.proposals.historyScan` | admin | <=2026.7 | - | omit |
| `skills.proposals.create` | admin | <=2026.7 | - | omit |
| `skills.proposals.update` | admin | <=2026.7 | - | omit |
| `skills.proposals.revise` | admin | <=2026.7 | - | omit |
| `skills.proposals.requestRevision` | admin | <=2026.7 | - | omit |
| `skills.proposals.apply` | admin | <=2026.7 | - | omit |
| `skills.proposals.reject` | admin | <=2026.7 | - | omit |
| `skills.proposals.quarantine` | admin | <=2026.7 | - | omit |
| `skills.proposals.events.list` | read | 2026.7 | - | omit |
| `skills.proposals.evaluate` | admin | 2026.7 | - | omit |
| `skills.files.get` | read | 2026.10 | u | omit |
| `skills.categories` | read | 2026.11 | u | omit |

### `status` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `status` | read | <=2026.7 | i a u c | implement P0 |

### `storage` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `storage.locations.list` | read | 2026.9 | - | omit |
| `storage.locations.probe` | read | 2026.9 | u | omit |

### `system` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `system.info` | read | <=2026.7 | i u c | implement P1 |

### `system-event` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `system-event` | admin | <=2026.7 | - | omit |

### `system-presence` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `system-presence` | sessions.read | <=2026.7 | i u c | implement P1 |

### `systems` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `systems.history` | read | 2026.12 | u | omit |

### `talk` (21)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `talk.catalog` | read | <=2026.7 | i a u | stub or later P2 |
| `talk.config` | dynamic | <=2026.7 | i a u | stub or later P2 |
| `talk.speak` | talk | <=2026.7 | i a u | stub or later P2 |
| `talk.mode` | talk | <=2026.7 | i | stub or later P2 |
| `talk.client.create` | talk | <=2026.7 | i a u | omit |
| `talk.client.transcript` | talk | <=2026.7 | i u | omit |
| `talk.client.close` | talk | <=2026.7 | i a u | omit |
| `talk.client.toolCall` | talk | <=2026.7 | i a u | omit |
| `talk.client.steer` | talk | <=2026.7 | i u | omit |
| `talk.session.create` | talk | <=2026.7 | i a u | omit |
| `talk.session.appendAudio` | talk | <=2026.7 | i a u | omit |
| `talk.session.cancelOutput` | talk | <=2026.7 | i a u | omit |
| `talk.session.acknowledgeMark` | talk | <=2026.7 | i a u | omit |
| `talk.session.submitToolResult` | talk | <=2026.7 | i a u | omit |
| `talk.session.steer` | talk | <=2026.7 | i a u | omit |
| `talk.session.close` | talk | <=2026.7 | i a u | omit |
| `talk.voice.get` | talk | 2026.9 | i a | omit |
| `talk.voice.set` | talk | 2026.9 | i a | omit |
| `talk.voice.complete` | talk | 2026.9 | i a u | omit |
| `talk.client.say` | talk | 2026.10 | - | omit |
| `talk.dictation.recovery` | talk | 2026.12 | u | omit |

### `taskSuggestions` (4)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `taskSuggestions.list` | read | <=2026.7 | c | omit |
| `taskSuggestions.create` | write | <=2026.7 | - | omit |
| `taskSuggestions.accept` | admin | <=2026.7 | c | omit |
| `taskSuggestions.dismiss` | write | <=2026.7 | c | omit |

### `templates` (15)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `templates.catalog.search` | read | 2026.10 | u c | omit |
| `templates.catalog.detail` | read | 2026.10 | u | omit |
| `templates.catalog.preview` | read | 2026.10 | u | omit |
| `templates.drafts.create` | admin | 2026.10 | u | omit |
| `templates.drafts.read` | admin | 2026.10 | u | omit |
| `templates.drafts.save` | admin | 2026.10 | - | omit |
| `templates.drafts.review` | admin | 2026.10 | u | omit |
| `templates.drafts.signIn` | admin | 2026.11 | u | omit |
| `templates.drafts.publish` | admin | 2026.10 | u | omit |
| `templates.add.plan` | read | 2026.10 | u c | omit |
| `templates.add.apply` | admin | 2026.10 | u c | omit |
| `templates.add.status` | admin | 2026.11 | u | omit |
| `templates.scripts.list` | admin | 2026.12 | u | omit |
| `templates.scripts.review` | admin | 2026.12 | u | omit |
| `templates.scripts.enable` | admin | 2026.12 | u | omit |

### `terminal` (7)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `terminal.open` | admin | 2026.7 | u | omit |
| `terminal.input` | admin | 2026.7 | u | omit |
| `terminal.resize` | admin | 2026.7 | u | omit |
| `terminal.close` | admin | 2026.7 | u | omit |
| `terminal.attach` | admin | 2026.7 | u | omit |
| `terminal.list` | admin | 2026.7 | u | omit |
| `terminal.upload` | admin | 2026.7 | u | omit |

### `themes` (4)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `themes.list` | read | 2026.9 | u | omit |
| `themes.get` | read | 2026.9 | u | omit |
| `themes.set` | write | 2026.9 | u | omit |
| `themes.import` | write | 2026.9 | - | omit |

### `toolUsage` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `toolUsage.status` | admin | 2026.11 | - | omit |
| `toolUsage.import` | admin | 2026.11 | - | omit |
| `toolUsage.reset` | admin | 2026.11 | - | omit |

### `tools` (10)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `tools.catalog` | read | <=2026.7 | u | implement P1 |
| `tools.effective` | read | <=2026.7 | i u c | implement P1 |
| `tools.invoke` | write | <=2026.7 | - | implement P1 |
| `tools.github.status` | read | 2026.8 | u | omit |
| `tools.github.configure` | admin | 2026.8 | u | omit |
| `tools.github.authorize.start` | admin | 2026.8 | - | omit |
| `tools.github.authorize.poll` | admin | 2026.8 | - | omit |
| `tools.github.authorize.cancel` | admin | 2026.8 | - | omit |
| `tools.github.read` | sessions.read *hidden* | 2026.10 | - | omit |
| `tools.github.search` | sessions.read *hidden* | 2026.10 | - | omit |

### `transcripts` (5)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `transcripts.list` | read | 2026.8 | u | omit |
| `transcripts.get` | read | 2026.8 | u | omit |
| `transcripts.export` | read | 2026.9 | u | omit |
| `transcripts.status` | read | 2026.9 | u | omit |
| `transcripts.summarize` | write | 2026.9 | u | omit |

### `tts` (9)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `tts.status` | read | <=2026.7 | u c | implement P1 |
| `tts.providers` | read | <=2026.7 | c | stub or later P2 |
| `tts.enable` | write | <=2026.7 | c | stub or later P2 |
| `tts.disable` | write | <=2026.7 | c | stub or later P2 |
| `tts.setProvider` | write | <=2026.7 | c | stub or later P2 |
| `tts.speak` | write | 2026.7 | i a u | implement P1 |
| `tts.personas` | read | <=2026.7 | c | omit |
| `tts.convert` | write | <=2026.7 | c | omit |
| `tts.setPersona` | write | <=2026.7 | c | omit |

### `ui` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `ui.command` | write | 2026.7 | i a u | omit |
| `ui.command.result` | read | 2026.10 | u | omit |

### `update` (8)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `update.status` | admin | <=2026.7 | u | omit |
| `update.run` | admin | <=2026.7 | u c | omit |
| `update.hold` | admin | 2026.8 | u | omit |
| `update.runs.get` | admin | 2026.9 | u | omit |
| `update.runs.list` | admin | 2026.9 | u | omit |
| `update.report` | admin | 2026.9 | u | omit |
| `update.handoffSentinel` | admin *hidden* | 2026.10 | - | omit |
| `update.recovery.cleanup` | admin | 2026.10 | c | omit |

### `usage` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `usage.status` | read | <=2026.7 | i a u | stub or later P2 |
| `usage.cost` | read | <=2026.7 | c | stub or later P2 |

### `users` (36)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `users.self` | read | <=2026.7 | i a u c | stub or later P2 |
| `users.prefs.get` | read | 2026.8 | i a u | stub or later P2 |
| `users.prefs.set` | read | 2026.8 | i a u | stub or later P2 |
| `users.list` | read | <=2026.7 | i u c | omit |
| `users.linkEmail` | admin | <=2026.7 | c | omit |
| `users.setDisplayName` | read | <=2026.7 | u | omit |
| `users.setAvatar` | read | <=2026.7 | u | omit |
| `users.setRole` | admin | 2026.8 | u | omit |
| `users.listAuthLinks` | read | 2026.8 | - | omit |
| `users.listModelAccounts` | read | 2026.8 | u c | omit |
| `users.selectModelAccount` | write | 2026.8 | u c | omit |
| `users.linkAuthProfile` | admin | 2026.8 | u | omit |
| `users.unlinkAuthProfile` | write | 2026.8 | u c | omit |
| `users.authConnect.start` | write | 2026.8 | u c | omit |
| `users.authConnect.answer` | write | 2026.8 | u c | omit |
| `users.authConnect.status` | write | 2026.8 | u c | omit |
| `users.authConnect.cancel` | write | 2026.8 | c | omit |
| `users.authConnect.catalog` | write | 2026.8 | u c | omit |
| `users.github.status` | read | 2026.8 | u | omit |
| `users.github.authorize.start` | read | 2026.8 | - | omit |
| `users.github.authorize.poll` | read | 2026.8 | - | omit |
| `users.github.authorize.cancel` | read | 2026.8 | - | omit |
| `users.github.disconnect` | read | 2026.8 | u | omit |
| `users.mentionable` | read | 2026.8 | i u | omit |
| `users.linkChannelIdentity` | admin | 2026.9 | u | omit |
| `users.unlinkChannelIdentity` | admin | 2026.9 | - | omit |
| `users.listChannelIdentities` | admin | 2026.9 | - | omit |
| `users.personalFile.get` | read | 2026.9 | i u | omit |
| `users.personalFile.set` | read | 2026.9 | i u | omit |
| `users.merge` | admin | 2026.9 | c | omit |
| `users.background.get` | read | 2026.9 | u | omit |
| `users.background.upload` | write | 2026.9 | u | omit |
| `users.background.remove` | write | 2026.9 | u | omit |
| `users.channelIdentity` | sessions.read | 2026.10 | u | omit |
| `users.create` | admin | 2026.12 | - | omit |
| `users.github.publishingPreference` | read | 2026.12 | u | omit |

### `voicewake` (3)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `voicewake.get` | read | <=2026.7 | i a u | implement P1 |
| `voicewake.set` | write | <=2026.7 | a u | implement P1 |
| `voicewake.routing.get` | read | <=2026.7 | - | omit |

### `wake` (1)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `wake` | write | <=2026.7 | u c | stub or later P2 |

### `web` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `web.login.start` | admin *hidden* | <=2026.7 | u | stub or later P2 |
| `web.login.wait` | admin *hidden* | <=2026.7 | u | stub or later P2 |

### `webSearch` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `webSearch.status` | read | 2026.9 | u | omit |
| `webSearch.test` | admin | 2026.9 | u | omit |

### `wizard` (4)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `wizard.start` | admin | <=2026.7 | u | omit |
| `wizard.next` | admin | <=2026.7 | i a u c | omit |
| `wizard.cancel` | admin | <=2026.7 | i a u c | omit |
| `wizard.status` | admin | <=2026.7 | u | omit |

### `worker` (2)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `worker.desktop.observe` | admin | 2026.8 | - | omit |
| `worker.desktop.launch` | admin | 2026.8 | - | omit |

### `worktrees` (10)

| Method | Scope | Since | Used by | Verdict |
|---|---|---|---|---|
| `worktrees.list` | write | 2026.7 | i u c | omit |
| `worktrees.branches` | write | 2026.7 | i u | omit |
| `worktrees.create` | write | 2026.7 | u c | omit |
| `worktrees.remove` | admin | 2026.7 | u c | omit |
| `worktrees.restore` | admin | 2026.7 | u c | omit |
| `worktrees.gc` | admin | 2026.7 | u c | omit |
| `worktrees.recoverFile` | admin | 2026.10 | c | omit |
| `worktrees.recoverRemoval` | admin | 2026.9 | c | omit |
| `worktrees.retireSnapshot` | admin | 2026.9 | c | omit |
| `worktrees.sessionOwners` | write | 2026.12 | u | omit |
