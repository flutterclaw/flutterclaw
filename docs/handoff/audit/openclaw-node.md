# OpenClaw NODE role: wire contract and mobile command reference (audit 2026-12-26)

Sources of truth (read-only checkouts):

- OpenClaw `/home/user/openclaw/openclaw` @ `3932cdab22c8`, version 2026.12.21. All paths without a prefix are relative to it. Abbreviations: `WS/` = `src/gateway/server/ws-connection/`, `KIT/` = `apps/shared/OpenClawKit/Sources/OpenClawKit/`, `IOS/` = `apps/ios/Sources/`, `AND/` = `apps/android/app/src/main/java/ai/openclaw/app/`, `AND3P/` = `apps/android/app/src/thirdParty/java/ai/openclaw/app/`, `SCH/` = `packages/gateway-protocol/src/schema/`.
- FlutterClaw `/home/user/flutterclaw` @ `57fd65b` (1.0.19+20).

Method: static reading only. Nothing was executed against a live gateway. Claims marked **[inferred]** are conclusions, not quotes from code. Where docs and code disagree the code wins; see section 17.

## 0. Findings that drive the architecture

1. **FlutterClaw has no node client and its gateway cannot accept an OpenClaw client today.** `lib/core/gateway/gateway_server.dart:362-388` reads `params.token` and `params.deviceId`; real clients send `params.auth.token` and `params.device.id`. The signature is never verified, `hello-ok` lacks `server`, `features`, `snapshot` and `auth` (all required by `SCH/frames.ts:102-199`), errors have no `code`, there are no ticks and no `node.*` methods.
2. **Current protocol is v4.** Nodes are accepted at v3 or v4 (`packages/gateway-protocol/src/version.ts:1-4`). Schemas are closed: an unknown key in `connect`, in a frame or in `node.invoke.result` is a rejection.
3. **`client.id` is a closed enum.** A third-party phone must identify as `openclaw-ios` or `openclaw-android` (or `node-host`); there is no "other" value (`packages/gateway-protocol/src/client-info.ts:13-33`). Use `displayName` and `userAgent` to say "FlutterClaw".
4. **Two independent approvals.** (a) device pairing, which rejects the socket until approved; (b) command-surface approval, where the socket is accepted but **every command is unusable** until an operator runs `node.pair.approve`. Bootstrap (QR) pairing approves both at once.
5. **Policy depends on platform strings, not on the vendor.** With the right `platform`/`deviceFamily`, FlutterClaw receives exactly the same default allowlist as the official apps (section 7). A platform that does not match falls to `unknown` = `camera.list`, `location.get`, `system.notify` only.
6. **Dangerous commands are off by default even for official apps**: `camera.snap`, `camera.clip`, `screen.record`, `contacts.add`, `calendar.add`, `reminders.add`, `sms.send`, `sms.search`, `health.summary` need `gateway.nodes.commands.allow`.
7. **Push wake is APNs only.** There is no FCM path at all. The hosted relay accepts only genuine OpenClaw iOS builds (App Attest + receipt). A FlutterClaw App Store build can be woken only through a FlutterClaw-run relay that each gateway operator configures, or by direct APNs with FlutterClaw's own `.p8` on the gateway (not distributable).
8. **Canvas and A2UI are gone from mobile.** `canvas.present/hide/navigate` exist only for macOS nodes; `canvas.eval`, `canvas.snapshot` and `canvas.a2ui.*` were removed in 2026.8.1. Do not implement them.
9. **A node socket can call only 10 RPCs** (section 4). Chat, voice-wake settings, approvals etc. need a second WebSocket with role `operator`, using the same device identity. Both official apps do this.
10. **Energy model of the official apps**: iOS drops both sockets 25 s after backgrounding and relies on silent push, BGAppRefresh and significant-location to reconnect briefly; Android keeps the socket through a `connectedDevice` foreground service. FlutterClaw's silent-audio keepalive on iOS contradicts this and should not be the node strategy.

---

## 1. Transport

| Item | Value | Citation |
|---|---|---|
| URL | `ws://host:18789` or `wss://…`; JSON **text** frames; no subprotocol | `docs/gateway/protocol/transport.md` |
| Max frame before `connect` succeeds | 64 KiB; larger closes `1009 "preauth payload too large"` | `packages/gateway-protocol/src/payload-limits.ts`, `WS/message-handler.ts:225` |
| Queued frames before auth | 16; more closes `1008 "too many pending handshake frames"` | `src/gateway/server-constants.ts:5`, `WS/message-handler.ts:768` |
| Handshake deadline (server) | 30 s; 65 s for browser (Origin header) connections | `packages/gateway-client/src/timeouts.ts:15`, `src/gateway/control-ui-bootstrap-contract.ts:20` |
| Max frame after auth | 25 MiB = 26 214 400 (`policy.maxPayload`) | `src/gateway/payload-limits.ts:1` |
| Server send buffer | 50 MiB (`policy.maxBufferedBytes`); a node over it is closed `1008 "slow consumer"` | `src/gateway/server-constants.ts:1`, `src/gateway/node-event-send.ts:25` |
| Application tick | event `tick {ts}` every **30 000 ms** (`policy.tickIntervalMs`) | `src/gateway/server-constants.ts:6` |
| WebSocket ping (server) | every 25 s; pong grace 25 s; ping write timeout 25 s | `src/gateway/websocket-keepalive.ts:19-22` |
| Compression | permessage-deflate offered to remote clients, threshold 1 KiB; optional | `docs/gateway/protocol/transport.md` |
| Unauthenticated sockets | 128 per IP | `src/gateway/server/preauth-connection-budget.ts:4` |

### 1.1 Frame shapes (`SCH/frames.ts:201-228`, all closed objects)

```jsonc
// request
{"type":"req","id":"<non-empty>","method":"<non-empty>","params":{}, "traceparent":"<=128 chars, optional","expectedProfileId":"optional, operators only"}
// response: exactly one of payload / error is meaningful
{"type":"res","id":"<same id>","ok":true,"payload":{}}
{"type":"res","id":"<same id>","ok":false,"error":{"code":"INVALID_REQUEST","message":"...","details":{},"retryable":true,"retryAfterMs":500}}
// event
{"type":"event","event":"tick","payload":{"ts":1798243230000},"seq":12,"stateVersion":{"presence":3,"health":7}}
```

- `error` = `{code, message, details?, retryable?, retryAfterMs?}`. Codes: `NOT_LINKED`, `NOT_PAIRED`, `AGENT_TIMEOUT`, `INVALID_REQUEST`, `FORBIDDEN`, `APPROVAL_NOT_FOUND`, `UNAVAILABLE`. Machine-readable subtype is `error.details.code`.
- **`seq` exists only on broadcast events.** Events addressed to one node (`node.invoke.request`, `voicewake.changed`, `node.pair.resolved`, …) are serialised as `{type,event,payload}` without `seq` (`src/gateway/node-event-send.ts`). Per-connection sequence-gap detection must ignore frames without `seq`.
- Order of keys and id format are free (official clients use UUIDs).

### 1.2 Close codes

| Code | Reason text | Meaning for the client |
|---|---|---|
| 1002 | `protocol mismatch` | update required; do not loop (`WS/connect-admission.ts:299`) |
| 1007 | `invalid JSON` | client bug (`WS/message-handler.ts:246`) |
| 1008 | `invalid connect params: …`, `invalid handshake: first request must be connect`, `invalid-frame`, `pairing required: … (requestId: …)`, `unauthorized…`, `device signature expired`, `slow consumer`, `client version mismatch`, `nodes disabled`, … | read the preceding `res.error.details`, then follow section 6 |
| 1009 | `preauth payload too large` | connect frame > 64 KiB |
| 1011 | `gateway hello delivery failed` / receive failure | retry with backoff (`WS/connect-hello.ts:476`) |
| 1012 | `browser identity route changed` | browser operators only (`WS/connect-hello.ts:428`) |
| 1013 | gateway starting | retry after `retryAfterMs` (500) |
| 4000 | (client side) tick silence > 2 x `tickIntervalMs` | client closes and reconnects |
| 4001 | `gateway auth changed` (`WS/connect-auth.ts:535,631`), **`node pairing changed; reconnect`** (`WS/authenticated-request-dispatch.ts:506`), `client invalidated: …` | reconnect immediately once; the new handshake tells whether the token is still good |

When the gateway is still starting: `{"code":"UNAVAILABLE","message":"gateway starting; retry shortly","retryable":true,"retryAfterMs":500,"details":{"reason":"startup-sidecars"}}` then close (`WS/connect-admission.ts:88-105`). Requests queued more than 30 s before start get `UNAVAILABLE` with `details.reason:"request-start-timeout"`, `retryable:true` (`WS/authenticated-request-dispatch.ts:675`).

---

## 2. Handshake

```
client                                         gateway
  |------------- WebSocket upgrade --------------->|
  |<-- event connect.challenge {nonce,ts,...} -----|   (sent immediately)
  |-- req connect {… device{signature,nonce} } --->|   (must be the first request)
  |<-- event voicewake.changed / routing.changed --|   (may arrive BEFORE or after hello-ok)
  |<-- res {ok:true,payload:{type:"hello-ok"…}} ---|
```

Because node-directed events are sent from a detached task after registration, **a client must tolerate events between `connect` and its response** (`WS/connect-node-session.ts`, `WS/connect-session.ts`).

### 2.1 `connect.challenge`

```json
{"type":"event","event":"connect.challenge","payload":{"nonce":"11111111-2222-4333-8444-555555555555","ts":1798243200000}}
```

`payload.capabilities` may be present; ignore unknown members. **Use `ts` (gateway clock) as `device.signedAt`**, not the phone clock: skew over 2 min is rejected (`WS/connect-auth.ts:73,430`). Official wait times for this event: iOS 6 s, Android 2 s (`AND/gateway/GatewaySession.kt:2380-2394`). Recommended for FlutterClaw: 6 s, then drop the socket.

### 2.2 `connect` params (`SCH/frames.ts:48-98`; closed objects)

| Field | Type | Req | Node value |
|---|---|---|---|
| `minProtocol`, `maxProtocol` | int >= 1 | yes | official mobile apps send **3 / 4** for the node session (`AND/gateway/GatewaySession.kt:2220`; `KIT/GatewayChannel.swift:635`, `KIT/GatewayConnectFailureBackoff.swift:114`) |
| `client.id` | enum | yes | `openclaw-ios` / `openclaw-android` |
| `client.displayName` | string >= 1 | no | user-editable device name |
| `client.version` | string >= 1 | yes | app version |
| `client.buildId` | string 1..96 | no | omit |
| `client.platform` | string >= 1 | yes | iOS `"iOS 26.1.0"` / `"iPadOS 26.1.0"`; Android exactly `"android"` |
| `client.deviceFamily` | string >= 1 | no (send it) | `"iPhone"` / `"iPad"`; `"Android"` |
| `client.modelIdentifier` | string >= 1 | no | `"iPhone17,1"`; `"Google Pixel 10"` (manufacturer + model) |
| `client.timeZone` | string 1..64 | no | IANA name |
| `client.mode` | enum | yes | `node` |
| `client.instanceId` | string >= 1 | no | stable per-install UUID |
| `role` | string | no (default operator) | `node` |
| `scopes` | string[] | no | `[]` (must be empty for auto-approval paths) |
| `caps` | string[] | no | capability names, section 7.1 |
| `commands` | string[] | no | exact command names you can execute |
| `permissions` | map string -> bool | no | OS permission snapshot, section 7.2 |
| `pathEnv` | string | no | desktop only |
| `computerUse`, `workerRuns`, `modelCatalog`, `knownModelCatalogRevision`, `includeSessionMessageBodies` | | no | do not send from a mobile node |
| `device` | `{id,publicKey,signature,signedAt:int,nonce}` | effectively yes | section 3 |
| `auth` | `{token?,bootstrapToken?,deviceToken?,password?,approvalRuntimeToken?,agentRuntimeIdentityToken?}` | depends | section 5 |
| `locale`, `userAgent` | string | no | `"FlutterClaw/2.0 (iOS 26.1.0)"` |

`client.id` enum: `webchat-ui`, `openclaw-control-ui`, `openclaw-browser-copilot`, `openclaw-tui`, `webchat`, `cli`, `gateway-client`, `openclaw-macos`, `openclaw-linux`, `openclaw-ios`, `openclaw-watchos`, `openclaw-android`, `node-host`, `openclaw-worker`, `test`, `fingerprint`, `openclaw-probe`. `client.mode` enum: `webchat`, `cli`, `ui`, `backend`, `node`, `worker`, `probe`, `test`. Any other value fails schema validation.

Never send `null` for an optional field: the schemas say *absent*, not null.

Example (iOS, QR bootstrap):

```json
{"type":"req","id":"7f0c…","method":"connect","params":{
  "minProtocol":3,"maxProtocol":4,
  "client":{"id":"openclaw-ios","displayName":"FlutterClaw iPhone","version":"2.0.0","platform":"iOS 26.1.0",
            "deviceFamily":"iPhone","modelIdentifier":"iPhone17,1","mode":"node","instanceId":"0b0f…"},
  "role":"node","scopes":[],
  "caps":["screen","camera","location","device","talk","photos","contacts","calendar","reminders","motion"],
  "commands":["screen.record","system.notify","talk.ptt.start","talk.ptt.stop","talk.ptt.cancel","talk.ptt.once",
              "camera.list","camera.snap","camera.clip","location.get","device.status","device.info","photos.latest",
              "contacts.search","contacts.add","calendar.events","calendar.add","reminders.list","reminders.add",
              "motion.activity","motion.pedometer"],
  "permissions":{"camera":true,"microphone":true,"speechRecognition":false,"location":true,"screenRecording":true,
                 "photos":true,"contacts":false,"calendar":false,"reminders":false,"motion":true},
  "device":{"id":"5647…708c","publicKey":"A6EH…VMbg","signature":"Wn3j…RpDA","signedAt":1798243200000,
            "nonce":"11111111-2222-4333-8444-555555555555"},
  "auth":{"bootstrapToken":"example-bootstrap-token"},
  "locale":"en-US","userAgent":"FlutterClaw/2.0.0 (iOS 26.1.0)"}}
```

### 2.3 `hello-ok` (`SCH/frames.ts:102-199`, built in `WS/connect-hello.ts:209-371`)

```json
{"type":"res","id":"7f0c…","ok":true,"payload":{
  "type":"hello-ok","protocol":4,
  "server":{"version":"2026.12.21","bootId":"b1…","controlUiBuildSource":"bundled","connId":"c-42"},
  "features":{"methods":["…"],"events":["…"],"capabilities":["node-permission-errors","…"]},
  "snapshot":{"presence":[],"health":{},"stateVersion":{"presence":1,"health":1},"uptimeMs":123456},
  "auth":{"method":"bootstrap-token","role":"node","scopes":[],"deviceToken":"<node token>","issuedAtMs":1798243200100,
          "deviceTokens":[{"deviceToken":"<operator token>","role":"operator","scopes":["operator.approvals","operator.read","…"],"issuedAtMs":1798243200100}]},
  "policy":{"maxPayload":26214400,"maxBufferedBytes":52428800,"tickIntervalMs":30000}}}
```

Required: `type`, `protocol`, `server.version`, `server.connId`, `features.methods`, `features.events`, `snapshot.{presence,health,stateVersion,uptimeMs}`, `auth.{role,scopes}`, `policy.{maxPayload,maxBufferedBytes,tickIntervalMs}`. Everything else is optional: `server.{buildId,commit,builtAt,bootId,controlUiBuildSource}`, `features.{catalogRevision,catalogUnchanged,capabilities}`, `snapshot.{suspension,appliedConfigHash,configPath,stateDir,sessionDefaults,authMode,…}`, `controlUi*`, `pluginSurfaceUrls`, `auth.{method,deviceToken,issuedAtMs,deviceTokens,…}`, `policy.{attachments,allowedSessionVisibilities,…}`.

`auth.method` is one of `none|token|password|tailscale|device-token|bootstrap-token|trusted-proxy`.

Client actions after `hello-ok`:
1. Persist `auth.deviceToken` for `(gatewayId, deviceId, role)` in the keychain; also persist each `auth.deviceTokens[]` entry under its own role. If the same stored token is returned, keep the stored scopes: `hello.scopes` describes the socket, not the grant (`KIT/GatewayChannel.swift:985-1060`, `AND/gateway/GatewaySession.kt:2063-2096`).
2. Record `features.capabilities`; gate `error.details` on `node-permission-errors` (section 8.3).
3. Adopt `policy.tickIntervalMs` for the watchdog.
4. Remember `server.bootId` to detect restarts.
5. Run the post-connect sequence of section 12.3.

### 2.4 Protocol negotiation

- Accept rule: v4 clients need `min <= 4 <= max`; a client with mode `node` and role `node` may also be v3-only (`WS/connect-admission.ts:257-274`). `hello-ok.protocol` is always 4. A v3-only node is "legacy": plugin-owned caps/commands are filtered and no `pluginSurfaceUrls` are sent (`src/gateway/node-legacy-protocol-filter.ts`).
- Mismatch: `INVALID_REQUEST "protocol mismatch"`, `retryable:false`, `details:{code:"PROTOCOL_MISMATCH",clientMinProtocol,clientMaxProtocol,expectedProtocol:4,minimumProbeProtocol:3,minProtocol:3,maxProtocol:4,gatewayBuildId?}`, close 1002 (`WS/connect-admission.ts:275-300`).
- The "current protocol" rule for the *operator* session is stricter: only v4.

---

## 3. Device identity and signature

- Key: Ed25519. `publicKey` = base64url (no padding) of the raw 32 bytes.
- `device.id` = lowercase hex SHA-256 of those raw 32 bytes (`src/infra/device-identity.ts:62-73`). The gateway recomputes and compares.
- `signature` = base64url(no padding) of the 64-byte Ed25519 signature over the UTF-8 payload string.
- **The device id is the node id** used everywhere (`nodeId`). Keep one identity per install, store the seed in the platform keychain, never sync it across devices (a second device with the same id evicts the first: re-registration replaces the old session).

Payload strings (`packages/gateway-client/src/device-auth.ts`), fields joined with `|`:

```
v3|deviceId|clientId|clientMode|role|scopes|signedAtMs|token|nonce|platform|deviceFamily
v2|deviceId|clientId|clientMode|role|scopes|signedAtMs|token|nonce
```

- `scopes` = scopes joined with `,` in the order sent (empty string for `[]`).
- `token` = `auth.token ?? auth.deviceToken ?? auth.bootstrapToken ?? ""` (`WS/handshake-auth-helpers.ts:201-212`). A password is **not** included.
- `platform`, `deviceFamily`: trimmed, then only ASCII `A-Z` lowercased (not locale-aware lowercasing).
- The gateway tries v3, then v2 (`WS/handshake-auth-helpers.ts:213-227`). Android signs v3 (`AND/gateway/DeviceAuthPayload.kt:8-21`), the iOS app still signs v2 (`KIT/GatewayChannel.swift:669` -> `KIT/DeviceAuthPayload.swift:43-47`). **Use v3**.

Test vector (computed locally with Node's `crypto`; use it as a Dart unit test, Ed25519 is deterministic):

```
seed (hex)  000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f
publicKey   A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg
device.id   56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c
clientId openclaw-ios, mode node, role node, scopes [], signedAt 1798243200000,
token example-bootstrap-token, nonce 11111111-2222-4333-8444-555555555555, platform "iOS 26.1.0", family "iPhone"

v3 payload  v3|56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c|openclaw-ios|node|node||1798243200000|example-bootstrap-token|11111111-2222-4333-8444-555555555555|ios 26.1.0|iphone
v3 sig      Wn3jriyTjD_KQPhww_JRcZmcQ6YwFRkFsQn-x4uS1D2pfekE6R0acSPClw2eLZjDDJqkH9ELFwRj7kTwfTRpDA
v2 payload  v2|56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c|openclaw-ios|node|node||1798243200000|example-bootstrap-token|11111111-2222-4333-8444-555555555555
v2 sig      Oajv7HuSm5Lv4Q2XrzeDPHySdy84-J55_yRF8kiybUwRgMnu_i2uKjK3ZkguBnUUa7_Ic8zaMWP0UXMOnmtQDA
```

Rejections, checked in this order (`WS/connect-auth.ts:423-454`); all are `INVALID_REQUEST`, close 1008 with the message as reason, `details:{code,reason}`:

| Order | Message | `details.code` | `details.reason` |
|---|---|---|---|
| 1 | `device identity mismatch` | `DEVICE_AUTH_DEVICE_ID_MISMATCH` | `device-id-mismatch` |
| 2 | `device signature expired` (more than 2 min) | `DEVICE_AUTH_SIGNATURE_EXPIRED` | `device-signature-stale` |
| 3 | `device nonce required` | `DEVICE_AUTH_NONCE_REQUIRED` | `device-nonce-missing` |
| 4 | `device nonce mismatch` | `DEVICE_AUTH_NONCE_MISMATCH` | `device-nonce-mismatch` |
| 5 | `device signature invalid` | `DEVICE_AUTH_SIGNATURE_INVALID` | `device-signature` |
| 6 | `device public key invalid` | `DEVICE_AUTH_PUBLIC_KEY_INVALID` | `device-public-key` |

No `device` at all: `NOT_PAIRED "device identity required"`, `details.code:"DEVICE_IDENTITY_REQUIRED"`.

---

## 4. What a node socket may call and receive

Methods with required role `node` (`src/gateway/methods/core-descriptors.ts:174,251-262`; enforced by `src/gateway/role-policy.ts`):

`skills.bins`, `node.pluginSurface.refresh`, `node.pluginTools.update`, `node.skills.update`, `node.runnerInventory.update` (unadvertised), `node.pending.drain`, `node.pending.pull`, `node.pending.ack`, `node.invoke.progress`, `node.invoke.result`, `node.event`.

Operators cannot call these and nodes cannot call anything else. So `chat.*`, `sessions.*`, `voicewake.get/set`, `node.list`, `exec.approval.*`, `talk.*` require the **operator** session.

Events that reach a node socket:

| Event | Kind | Payload |
|---|---|---|
| `connect.challenge` | targeted | section 2.1 |
| `tick` | broadcast | `{ts}` |
| `shutdown` | broadcast | `{reason, restartExpectedMs?, updateRunId?}` |
| `gateway.suspension`, `update.available` | broadcast | state objects; safe to ignore |
| `node.invoke.request` | targeted | section 8 |
| `node.invoke.cancel`, `node.invoke.input` | targeted | streaming commands only |
| `node.pair.resolved` | targeted on approval | `{requestId,nodeId,decision:"approved",ts}` |
| `voicewake.changed`, `voicewake.routing.changed` | targeted at connect and on change | section 11.1 |

`node.pluginSurface.refresh {surface,observedUrl?}` returns `{surface,pluginSurfaceUrls:{<surface>:url},expiresAtMs}`; only relevant for `canvas`, not needed on mobile.

`node.skills.update {skills:[{name(1-64, ^(?!.*--)[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?$),description 1-1024,content 1-65536}]}` (at most 64) and `node.pluginTools.update {tools:[{pluginId,name ^[A-Za-z][A-Za-z0-9_-]{0,63}$,description,parameters?,command?,mcp?{server,tool}}]}` publish node-hosted skills/tools (`SCH/nodes.ts:118-150`). This is a real opportunity: FlutterClaw could publish on-device MCP tools through a node, but such tools execute through `mcp.tools.call.v1`, a desktop command that is not in the mobile allowlist (needs `gateway.nodes.commands.allow`).

---

## 5. Authentication and device pairing

### 5.1 Credential selection (client)

Order used by the official clients (`AND/gateway/GatewaySession.kt:1885-1951,2708-2757`):

1. A stored **device token** for `(gateway, deviceId, role)` in `auth.deviceToken` (Android/TS also mirror it as `auth.token` in some paths; the signature `token` is whichever of `token`, `deviceToken`, `bootstrapToken` is first present, so send **only one**).
2. A fresh **bootstrap token** from a setup code (`auth.bootstrapToken`), which wins when the user has just scanned a code.
3. The shared gateway token (`auth.token`) or password (`auth.password`) typed by the user.

If a shared token is rejected with `details.canRetryWithDeviceToken:true` and the endpoint is trusted, retry **once** with the stored device token. On `AUTH_DEVICE_TOKEN_MISMATCH|STALE|LEGACY`, delete the stored token and re-pair.

### 5.2 Setup code (QR)

- Encoding: `base64url(JSON)`, optionally with the prefix `oc-pair://` (`src/pairing/setup-code-payload.ts:77`).
- JSON: `{"url":"wss://…","urls":["…"](optional, max 8),"bootstrapToken":"…","expiresAtMs":<int, optional>,"tlsFingerprint":"<sha256, optional>"}` (`src/pairing/setup-code-payload.ts:5-12,108-116`). `url` must be ws/wss without userinfo. If `expiresAtMs` has passed, tell the user the code expired ("Pairing setup code has expired.").
- When `urls` is present, probe them (LAN first, then tailnet/public) and store the one that answers.
- Bootstrap tokens live 10 minutes and are single use (`src/infra/device-bootstrap.test.ts:215`).
- A join URL `https://…/j/<22 chars>` is for headless hosts only; show "use the mobile QR code".
- Produced by `openclaw qr` (`--limited` for the restricted profile), the Control UI, or RPC `device.pair.setupCode` (operator.admin).

Bootstrap profiles (`src/shared/device-bootstrap-profile.ts:22-82`):

| Profile | Roles | Operator scopes granted |
|---|---|---|
| limited | node + operator | approvals, questions, read, talk.secrets, write |
| full (`mobile-full`; default for wss://) | node + operator | the above + `operator.admin` |
| node | node | none |
| voice-node (ESP32 `node-host` satellites only) | see code | `operator.read`, `operator.talk` |

**The operator token hand-off is conditional on identity**: only `client.id=openclaw-ios` with platform `ios*|ipados*` and family `iphone|ipad|ios`, or `openclaw-android` with platform `android*` and family `android`, receive `auth.deviceTokens` with the operator token (`WS/connect-device-metadata.ts:33-75`). A `node`-only setup code is auto-approved for `node-host` and the iOS app id, but not for the Android app id. Sending the exact platform strings of section 2.2 therefore also determines whether the chat session works after scanning one QR.

### 5.3 Cleartext rule

Official mobile apps allow `ws://` only for loopback, `10.0.2.2` (emulator), RFC 1918, `169.254/16`, `.local`, and IPv6 `fe80::/10`, `fc00::/7`; raw tailnet IPs over ws are refused (`AND/gateway/GatewayHostSecurity.kt`). Everything else requires `wss://`. TLS pinning: SHA-256 of the leaf certificate, from the setup code (`tlsFingerprint`) or trust-on-first-use with explicit confirmation. A Bonjour TXT fingerprint must never overwrite a stored pin.

### 5.4 Discovery

Bonjour `_openclaw-gw._tcp` in `local.` (plus an optional wide-area domain). TXT keys (`docs/gateway/bonjour.md:67-90`): `role=gateway`, `displayName`, `lanHost`, `gatewayPort`, `transport=gateway`, `gatewayTls=1`, `gatewayTlsSha256`, `gatewayDirectReachable=1`, `tailnetDns`, `sshPort`, `cliPath`. TXT is unauthenticated: use only as hints. Config `openclaw.discovery.mdns.mode` = `minimal|full|off`; a loopback-only gateway advertises only when SSH is reachable. iOS needs `NSBonjourServices` = `_openclaw-gw._tcp` and `NSLocalNetworkUsageDescription`.

### 5.5 Pairing-required flow (`WS/connect-device-pairing.ts:575-655`)

An unknown device with valid shared auth (or none) gets:

```json
{"type":"res","id":"7f0c…","ok":false,"error":{"code":"NOT_PAIRED",
 "message":"pairing required: device is not approved yet",
 "details":{"code":"PAIRING_REQUIRED","reason":"not-paired","requestId":"req-123",
   "remediationHint":"…","recommendedNextStep":"wait_then_retry","retryable":true,"pauseReconnect":false,
   "deviceId":"5647…708c","requestedRole":"node","requestedScopes":[]}}}
```

then close `1008 "pairing required: device is not approved yet (requestId: req-123)"`.

- `reason`: `not-paired` | `role-upgrade` ("device is asking for a higher role than currently approved") | `scope-upgrade` ("…more scopes…") | `metadata-upgrade` ("device identity changed and must be re-approved"). `approvedRoles`, `approvedScopes` accompany upgrades.
- For role `node` with a live request the gateway always sets `wait_then_retry`, `retryable:true`, `pauseReconnect:false`.
- The pending request expires **5 min after the last retry** (`src/infra/device-pairing-state.kernel.ts:9`), so the client must keep retrying (documented as "at least every 30 seconds", `docs/nodes/pairing-and-status.md`) while its pairing screen is visible, and show the `requestId` plus the command to run: `openclaw devices approve <requestId>`.
- Changing role, scopes or key creates a new `requestId`.
- Other outcomes: `PAIRING_REJECTED`, `PAIRING_EXPIRED` -> stop, offer "Request again". Rate limit -> `AUTH_RATE_LIMITED` with `retryAfterMs`.
- Auto-approval (gateway config `gateway.nodes.pairing`, `docs/gateway/pairing.md:87-122`): `autoApproveLocal` (default true, loopback), `autoApproveCidrs`, `sshVerify` (default on, 7 s; `src/gateway/node-pairing-ssh-verify.ts:32`). They apply only to a **scopeless, node-only, first-time** request (`src/gateway/node-pairing-auto-approve.ts:6-48`). That is why `scopes` must be `[]`.
- **Metadata pinning**: platform and family are stored at approval. A changed `platform`/`deviceFamily` triggers `metadata-upgrade`; OS version bumps inside the same family are tolerated for `openclaw-ios` (`^(ios|ipados)(\s|$)`) and `openclaw-android` (`^android(\s|$)`). Never change these strings between FlutterClaw releases.

Operator RPCs for approving (FlutterClaw's operator session or its server side): `device.pair.list {}`, `device.pair.approve {requestId}`, `device.pair.reject {requestId}`, `device.pair.remove {deviceId}`, `device.pair.rename` (name up to 64), `device.token.rotate`, `device.token.revoke`; events `device.pair.requested`, `device.pair.resolved {requestId,deviceId,decision,ts}`.

### 5.6 Reconnect decision table

Built from `packages/gateway-client/src/reconnect-policy.ts:8-62`, `KIT/GatewayErrors.swift:155-178`, `AND/gateway/GatewaySession.kt:2804-2830`.

| `error.details.code` | Action |
|---|---|
| `PAIRING_REQUIRED` with `pauseReconnect:false` or `recommendedNextStep:"wait_then_retry"` | keep retrying every ~2-6 s **while in foreground**, up to 30 s apart; stop in background |
| `PAIRING_REQUIRED` otherwise, `PAIRING_REJECTED`, `PAIRING_EXPIRED` | stop; user action |
| `AUTH_TOKEN_MISMATCH` | one retry with device token if allowed, otherwise ask for credentials |
| `AUTH_DEVICE_TOKEN_MISMATCH`, `_STALE`, `_LEGACY` | clear stored token, stop, re-pair |
| `AUTH_BOOTSTRAP_TOKEN_INVALID` | setup code used/expired: ask for a new one (use stored tokens if both roles exist) |
| `AUTH_TOKEN_MISSING`, `AUTH_TOKEN_NOT_CONFIGURED`, `AUTH_PASSWORD_*`, `AUTH_SCOPE_MISMATCH`, `AUTH_VERIFIED_USER_REQUIRED` | stop; user action |
| `AUTH_RATE_LIMITED` | stop auto-retry; allow after `retryAfterMs` |
| `DEVICE_IDENTITY_REQUIRED`, `DEVICE_AUTH_*` (except below) | client bug or clock; stop |
| `DEVICE_AUTH_NONCE_MISMATCH`, `DEVICE_AUTH_SIGNATURE_EXPIRED` | reconnect once with a new challenge |
| `PROTOCOL_MISMATCH` | stop; "update the app / gateway" |
| no code, `UNAVAILABLE`, network error, 1011/1012/1013/4000/4001 | exponential backoff |

`details.recommendedNextStep` values: `retry_with_device_token`, `update_auth_configuration`, `update_auth_credentials`, `wait_then_retry`, `review_auth_configuration`.

---

## 6. Command-surface approval (second gate)

Code: `src/gateway/node-connect-reconcile.ts`, `WS/connect-node-session.ts:100-215`, `src/infra/node-pairing-authz.ts`.

At each connect the gateway computes, per node:

1. `declared` = sent `commands` ∩ allowlist for the platform (section 7). Commands outside the allowlist are "withheld" and logged, not rejected.
2. If a whole family is withheld, the matching cap (`camera`, `computer`, `location`, `screen`) is dropped from `declaredCaps`.
3. `effective` = approved ∩ declared. This is what `node.list` shows and what `node.invoke` allows.
4. If any declared command or cap is not approved, **or** a permission is `true` that was not approved as `true`, a `node.pair.requested` event is broadcast to operators with scope `operator.pairing`.

Consequences:

- The connection **succeeds** with an unapproved surface; there is no error to the node. The app must show "Connected, waiting for approval of capabilities". It learns the result from `node.pair.resolved {decision:"approved"}` on its own socket (`src/gateway/server-methods/nodes.pairing.ts:208-230`; consumed in `IOS/Model/NodeAppModel.swift:5452-5470`), or from `node.describe` on its operator session (`approvalState`: `approved | pending-approval | pending-reapproval | unapproved`, `pendingRequestId`).
- Already approved commands keep working while an addition is pending.
- `false` permissions never need approval. **Granting an OS permission later causes a re-approval prompt** (Android docs: "Any widening requires node reapproval").
- Pending surface requests do not expire; they disappear when the declared set becomes a subset of the approved set.
- To limit prompts, FlutterClaw should declare all commands it *can* implement at first pairing (even if the OS permission is not yet granted: return `*_PERMISSION_REQUIRED`), rather than adding commands as permissions are granted. iOS does this for contacts/calendar/reminders/photos.
- First surface is auto-approved when the device pairing came from: bootstrap token, SSH verification, or silent local approval (`WS/connect-node-session.ts:118-170`). Not for `autoApproveCidrs`.

Scopes required of the approver (`src/infra/node-pairing-authz.ts`): only pairing -> `operator.pairing`; any ordinary command -> + `operator.write`; `system.run*`, `system.which`, `system.execApprovals.*`, `browser.proxy*`, `fs.listDir`, `terminal.upload` -> + `operator.admin`.

RPCs (`SCH/nodes.ts:85-96`): `node.pair.list {}` -> `{pending[],paired[]}`; `node.pair.approve {requestId}`; `node.pair.reject {requestId}`; `node.pair.remove {nodeId}`; `node.rename {nodeId,displayName}`. CLI: `openclaw nodes pending|approve|reject|status|describe`. An app paired with a full profile can approve its own node from its operator session (Android: "Approve access and continue").

```json
{"type":"event","event":"node.pair.requested","seq":88,"payload":{
  "requestId":"npr-1","nodeId":"5647…708c","displayName":"FlutterClaw iPhone","platform":"iOS 26.1.0","version":"2.0.0",
  "caps":["camera","device"],"commands":["camera.list","device.info","device.status"],
  "requiredApproveScopes":["operator.pairing","operator.write"],"ts":1798243201000}}
{"type":"event","event":"node.pair.resolved","payload":{"requestId":"npr-1","nodeId":"5647…708c","decision":"approved","ts":1798243260000}}
```

---

## 7. Capabilities, permissions and the gateway command policy

### 7.1 Capability strings

- iOS enum (`KIT/Capabilities.swift`): `canvas browser camera screen computer voiceWake talk location device watch photos contacts calendar reminders motion health`.
- Android enum (`scripts/protocol-gen-kotlin.ts:79-145`): `canvas camera sms talk location device notifications system photos contacts calendar motion callLog voiceWake mobileUI`.
- Caps actually sent, iOS (`IOS/Gateway/GatewayConnectionController+Capabilities.swift:170-199`): `screen` always; `camera` if enabled in settings (default on); `voiceWake` if enabled; `location` if mode is not off; `device`, `talk` always; `watch` if WatchConnectivity is supported; `photos`, `contacts`, `calendar`, `reminders` always; `motion` if the hardware is available; `health` if enabled.
- Caps actually sent, Android (`AND/node/InvokeDispatcher.kt:140-160`): `device`, `notifications`, `system`, `talk`, `contacts`, `calendar` always; `camera` (setting, default **off**), `sms`, `location`, `photos`, `motion`, `callLog`, `voiceWake`, `mobileUI` conditional.
- Commands sent, iOS (same file `:207-239`): always `screen.record`, `system.notify`, `chat.push`, `talk.ptt.{start,stop,cancel,once}`; the rest follows its cap. Android: the table in `AND/node/InvokeDispatcher.kt:91-121`, filtered by gate.

A capability is descriptive; `node.invoke` checks **commands**.

### 7.2 Permission maps

- iOS keys (`…+Capabilities.swift:83-108`, `IOS/Permissions/MediaAuthorizationSnapshot.swift`): `camera`, `microphone`, `speechRecognition`, `location`, `screenRecording`, `photos`, `contacts`, `calendar`, `reminders`, `motion`.
- Android keys (`AND/node/AndroidPermissionSnapshot.kt:34-52`): `camera`, `microphone`, `location` (fine or coarse), `locationPrecise`, `locationBackground`, `smsSend`, `smsRead` (telephony required), `notificationListener`, `notifications` (always true below SDK 33), `photos`, `contactsRead`, `contactsWrite`, `calendarRead`, `calendarWrite`, `callLog`, `motion`.

Permissions are informational for the gateway except for the approval diff and presence activity (`permissions.accessibility===true` is required for `node.presence.activity`, `src/gateway/server-methods/nodes.event.ts:168-171`). Official apps re-register (reconnect) when the snapshot changes.

### 7.3 Platform resolution (`src/gateway/node-command-policy.ts:140-200`)

Input is NFKD-normalised, trimmed, lowercased.

| Result | Condition |
|---|---|
| ios | platform exactly `ios` with family containing one of `iphone/ipad/ios` exactly, or empty family; or platform matches `^(?:ios\|ipados) \d+(?:\.\d+){0,2}$` **and** family is `iphone`, `ipad` or `ios` |
| android | platform `android` with family `android` or empty; or `^android \d+(?: \(sdk \d+\))?$` with family `android`. `"Android 8.1.0"` does **not** match -> send plain `android` |
| watchos | `^watchos \d+…$` with family `apple watch` or `watchos` |
| macos / windows / linux | analogous |
| unknown | everything else |

If `platform` were empty the family substring decides, but `platform` is mandatory.

### 7.4 Default allowlist per platform (`src/gateway/node-command-policy.ts:87-137`)

| Command | iOS | Android | unknown | Dangerous (explicit `allow` needed) |
|---|---|---|---|---|
| camera.list | yes | yes | yes | |
| camera.snap, camera.clip | no | no | no | **yes** |
| screen.record | no | no | no | **yes** |
| location.get | yes | yes | yes | |
| system.notify | yes | yes | yes | |
| device.info, device.status | yes | yes | no | |
| device.permissions, device.health, device.apps | no | yes (`device.apps` removed if `wizard.appRecommendations:false`) | no | |
| notifications.list, notifications.actions | no | yes | no | |
| contacts.search, calendar.events | yes | yes | no | |
| contacts.add, calendar.add, reminders.add | no | no | no | **yes** |
| reminders.list, photos.latest, motion.activity, motion.pedometer | yes | yes | no | |
| callLog.search | no | yes | no | |
| sms.send, sms.search | no | no | no | **yes** |
| health.summary | no | no | no | **yes** |
| mobile.ui.observe, mobile.ui.act | no | yes | no | |
| watch.status, watch.notify | only family `iphone` (`:356-359`) | no | no | |
| talk.ptt.start/stop/cancel/once | if the node declares cap `talk` or any `talk.*` command (`:334-343`) | same | same | |
| chat.push | **no** (declared by iOS, referenced nowhere in the gateway) | no | no | needs `allow` |
| canvas.* | no (plugin default macOS only, `extensions/canvas/index.ts:122-126`) | no | no | |
| system.run, system.run.prepare, system.which, execApprovals, fs.listDir, terminal.upload, browser.proxy, mcp.tools.call.v1 | no | no | no | needs `allow` |

Operator overrides: `gateway.nodes.commands.allow: string[]` adds (also dangerous ones and `system.run` on mobile), `gateway.nodes.commands.deny: string[]` always wins (`:384-398`). **The policy has no vendor check: a third-party node with matching platform strings gets this same table.**

FlutterClaw's onboarding should print the exact snippet, e.g.:

```json
{"gateway":{"nodes":{"commands":{"allow":["camera.snap","camera.clip","screen.record","contacts.add","calendar.add","reminders.add"]}}}}
```

Rejections of `node.invoke` by policy: `INVALID_REQUEST` with `details:{reason,command}`; `reason` is `command required`, `command not allowlisted`, `node did not declare commands` or `command not declared by node` (`:460-475`).

---

## 8. Command invocation

### 8.1 Operator side (for FlutterClaw acting as gateway or operator)

`node.invoke {nodeId, command, params?, timeoutMs?:int>=0, idempotencyKey (required), sessionKey?, turnSourceChannel?, turnSourceTo?, turnSourceAccountId?, turnSourceThreadId?}` (`SCH/nodes.ts:158-169`) -> `{ok:true,nodeId,command,payload,payloadJSON}`. Default timeout 30 000 ms; `0` = no deadline.

### 8.2 Request event to the node (`SCH/nodes.ts:241-248`)

```json
{"type":"event","event":"node.invoke.request","payload":{
  "id":"inv-9","nodeId":"5647…708c","command":"camera.snap",
  "paramsJSON":"{\"facing\":\"back\",\"maxWidth\":1600,\"quality\":0.95,\"format\":\"jpg\"}",
  "timeoutMs":30000,"idempotencyKey":"k-1"}}
```

- `paramsJSON` is a **JSON string**, may be absent or `null` when the command has no params. `sessionKey` may also be present. Parse leniently: accept unknown members, and an object under `params` as fallback (the reference node host does, `src/node-host/invoke-payload.ts`).
- `timeoutMs` absent -> 30 000; `0` -> no timeout (`KIT/GatewayNodeSession.swift:74`).
- Run invokes concurrently, one task each (Android: one coroutine per invoke). Serialise only the hardware (camera mutex, UI automation mutex).

### 8.3 Result RPC (`SCH/nodes.ts:178-191`, closed)

```json
{"type":"req","id":"r-1","method":"node.invoke.result","params":{
  "id":"inv-9","nodeId":"5647…708c","ok":true,
  "payloadJSON":"{\"format\":\"jpg\",\"base64\":\"/9j/4AAQ…\",\"width\":1600,\"height\":1200}"}}
{"type":"res","id":"r-1","ok":true,"payload":{"ok":true}}
```

```json
{"type":"req","id":"r-2","method":"node.invoke.result","params":{
  "id":"inv-9","nodeId":"5647…708c","ok":false,
  "error":{"code":"NODE_BACKGROUND_UNAVAILABLE",
           "message":"NODE_BACKGROUND_UNAVAILABLE: camera/screen/talk commands require foreground"}}}
```

- Send **either** `payload` (JSON value) **or** `payloadJSON` (string). Commands without a result send neither. Do not send `null` members: the gateway tolerates `payloadJSON:null` and `error:null` (`src/gateway/server-methods/nodes.handlers.invoke-result.ts:9-27`) but nothing else.
- `error` = `{code?,message?,details?}`; `details` = `{capabilities:string[>=1, unique], state}` and is only legal for permission errors. Send it **only if** `hello-ok.features.capabilities` contains `node-permission-errors`, otherwise older gateways reject the frame (`src/node-host/client.ts:26-32`). `retryable`/`retryAfterMs` are not part of the wire error.
- `nodeId` must equal the connected device id or the RPC fails `INVALID_REQUEST "nodeId mismatch"`.
- `{"ok":true,"ignored":true}` means the invoke already timed out or was cancelled: drop it silently.
- Send the result only on the **same socket** that delivered the request. If the socket changed, discard.
- RPC timeout for the acknowledgement on Android: the invoke timeout clamped to 15-120 s (`AND/gateway/GatewaySession.kt:2959-2969`).

`error.details.state`: `not-determined`, `denied`, `restart-required`, `stale-grant`, `disabled-in-openclaw` (`packages/gateway-protocol/src/node-permissions.ts`). Capability names used by OpenClaw: `notifications`, `accessibility`, `eventPosting`, `screenRecording`, `camera`, `microphone`, `speechRecognition`, `location`, `computerControl`, `canvas`. With code `PERMISSION_MISSING` this makes the gateway publish a structured "permission missing" card to clients. iOS and Android currently do not use it for phone commands; using it is allowed and gives better UX.

### 8.4 Error codes

Enum known to clients (`KIT/NodeError.swift:3-12`): `NOT_PAIRED`, `UNAUTHORIZED`, `NODE_BACKGROUND_UNAVAILABLE`, `INVALID_REQUEST`, `UNAVAILABLE`, `NODE_NOT_READY`, `SYSTEM_RUN_DENIED`, `PERMISSION_MISSING`. Any non-empty string is legal on the wire; Android sends specific codes such as `CAMERA_PERMISSION_REQUIRED`.

How operators see it: `UNAVAILABLE`, message `CODE: message`, `details:{nodeError:{code,message},nodeCommandDispatched,permissionMissing?}`.

Convention to follow in FlutterClaw: `code` = specific stable code; `message` = `"CODE: human text"`. Reason: on Android both carry the code; on iOS the generic `UNAVAILABLE` is used with the specific code only in the message prefix. Agents and docs match on the prefix, so always include it.

Generic errors:

| Situation | code | message |
|---|---|---|
| unknown command | `INVALID_REQUEST` | `INVALID_REQUEST: unknown command` (`IOS/Model/NodeAppModel.swift:3052`, `AND/node/InvokeDispatcher.kt:131`) |
| missing params where required | `INVALID_REQUEST` | `INVALID_REQUEST: paramsJSON required` (`IOS/…:3820`) |
| app reconnecting / lifecycle transition | `NODE_NOT_READY` | `Node lifecycle transition in progress` (`KIT/GatewayNodeSession.swift:1062`) |
| node-side timeout | iOS `UNAVAILABLE`; Android `TIMEOUT` | `node invoke timed out` |
| cancelled | `UNAVAILABLE` | `node invoke cancelled` |
| background | `NODE_BACKGROUND_UNAVAILABLE` | iOS `NODE_BACKGROUND_UNAVAILABLE: camera/screen/talk commands require foreground` (`IOS/…:2944`); Android `NODE_BACKGROUND_UNAVAILABLE: command requires foreground` (`AND/node/InvokeDispatcher.kt:133`) |

`NODE_NOT_READY` is retried by the gateway after 100, 250, 500 and 1000 ms (`src/gateway/node-invoke-readiness.ts:5`). Use it for the short window between `hello-ok` and handlers being ready, never as a general error.

Gateway-generated codes: `TIMEOUT`, `NOT_CONNECTED`, `DISCONNECTED`, `PAIRING_CHANGED`, `ROUTE_CHANGED`, `ABORTED`, `POLICY_CHANGED`, `APPROVAL_AUTHORITY_CLOSED`, `UNAVAILABLE`.

### 8.5 Foreground-only commands

| Platform | Foreground required | Behaviour |
|---|---|---|
| iOS | every `camera.*` (including `camera.list`), `screen.*`, `talk.*` | code above; **the gateway queues the command** (8.6) when it came from an operator, not an agent run |
| Android | `camera.list`, `camera.snap`, `camera.clip`, `talk.ptt.once` (`AND/node/InvokeDispatcher.kt:91-121`) | code above; no queue |

Order of checks: known command -> foreground -> setting/hardware gate -> OS permission -> execute (`AND/node/InvokeDispatcher.kt:126-137`). iOS adds: camera switched off in app -> `UNAVAILABLE "CAMERA_DISABLED: enable Camera in iOS Settings → Camera → Allow Camera"`.

If the app goes to background during a capture, cancel it and return `NODE_BACKGROUND_UNAVAILABLE`.

### 8.6 Queue-until-foreground (iOS platforms only)

Condition (`src/gateway/server-methods/nodes.invoke-foreground.ts:8-29`): platform starts with `ios` or `ipados`, command starts with `camera.`, `screen.`, `talk.` (or plugin-restricted), and the node error has code `NODE_BACKGROUND_UNAVAILABLE` **or** a message containing `BACKGROUND_UNAVAILABLE`. The caller gets (`src/gateway/server-methods/nodes.invoke.ts:591-613`):

```json
{"code":"UNAVAILABLE","message":"node command queued until iOS returns to foreground","retryable":true,
 "details":{"code":"QUEUED_UNTIL_FOREGROUND","queuedActionId":"act-1","nodeId":"5647…","command":"camera.snap",
            "wake":{"path":"no-registration","available":false,"throttled":false},
            "nodeError":{"code":"NODE_BACKGROUND_UNAVAILABLE","message":"…"}}}
```

TTL 10 min, 64 per node (`src/gateway/server-methods/nodes-policy.ts:9-10`), in memory, de-duplicated by idempotency key. Android nodes cannot use this queue.

**Caveat [inferred]**: `location.get` failing with a `LOCATION_BACKGROUND_UNAVAILABLE` message is not queued because the command prefix does not match.

### 8.7 Streaming commands (not used by mobile commands)

`node.invoke.progress {invokeId,nodeId,seq:0..,chunk<=16384 chars}` (node -> gateway), `node.invoke.input {id,nodeId,seq,payloadJSON<=16384}` and `node.invoke.cancel {invokeId,nodeId}` (gateway -> node) (`SCH/nodes.ts:193-263`). A mobile node should still honour `node.invoke.cancel` by cancelling the matching task.

---

## 9. Pending work

### 9.1 Foreground actions

`node.pending.pull {}` -> `{nodeId,actions:[{id,command,paramsJSON:string|null,enqueuedAtMs}]}`
`node.pending.ack {ids:[non-empty, >=1]}` -> `{nodeId,ackedIds,remainingCount}` (`src/gateway/server-methods/nodes.pending.ts:114-154`).

If the calling socket is not the node's current one: `UNAVAILABLE "node pairing changed while <operation> was active"` (`src/gateway/server-methods/nodes.shared.ts:10-17`); reconnect and pull again.

Client algorithm (iOS): trigger on scene active, node connected, and `node.pair.resolved` approved; call `pull` (6 s timeout); for each action **sequentially**, stop if not in foreground; skip ids already completed; dispatch through the normal command handler (the result is not returned to anyone); on success `ack` that id (6 s); on failure stop. Remember completed ids per gateway to survive a lost ack.

### 9.2 Pending work items (`src/gateway/node-pending-work.ts:38-195`)

`node.pending.drain {maxItems?:1..10=4}` -> `{nodeId,revision,items:[{id,type:"status.request"|"location.request",priority:"default"|"normal"|"high",createdAtMs,expiresAtMs?,payload?}],hasMore}`. A synthetic `{id:"baseline-status",type:"status.request",priority:"default"}` is always added if there is room. Enqueued by operators with `node.pending.enqueue {nodeId,type,priority?:normal|high,expiresInMs?:1000..86400000,wake?}` -> `{nodeId,revision,queued,wakeTriggered}` (default TTL 24 h). The official phone apps do not call `drain`; optional for FlutterClaw. A node may answer `status.request` with `node.event node.host.stats` and `location.request` with a presence beacon.

---

## 10. `node.event` (node -> gateway)

RPC params `{event, payload?, payloadJSON?}`; `payloadJSON` wins (`src/gateway/server-methods/nodes.event.ts:62-64`). Result `{ok:true,event,handled,reason?}` (`SCH/nodes.ts:78-83`); some events return just `{ok:true}`. Unknown event -> `handled:false, reason:"unsupported_event"` (not an error). `invalid_payload`, `stale_connection`, `pairing_changed` are other common reasons. Dispatch table: `src/gateway/server-node-events.ts:212-708`.

| Event | Payload | Notes |
|---|---|---|
| `node.presence.alive` | `{trigger, sentAtMs?, displayName?, version?, platform?, deviceFamily?, modelIdentifier?, pushTransport?}`; `trigger` = `background`,`silent_push`,`bg_app_refresh`,`significant_location`,`manual`,`connect` | sets `lastSeenAtMs`/`lastSeenReason`; `persisted`, `throttled` (60 s), `missing_device_identity`, `persist_failed` (`:662-706`) |
| `node.host.stats` | `{cpuCount 1..4096, memoryTotalBytes, memoryFreeBytes, loadAverage?[3], diskTotalBytes?+diskAvailableBytes? (paired), cpuModel? (<=256), uptimeMs?, networkRxBytes?, networkTxBytes?}` closed; free <= total | send at connect, on approval, every 60 s while connected. iOS sends only cpu + memory because disk APIs need a "required reason"; Android adds the disk pair |
| `push.apns.register` | section 12.4 | reasons `registered`, `revoked`, `registration_failed` |
| `voice.transcript` | `{text (<=20000), sessionKey?, eventId? \| providerEventId? \| transcriptId? \| callId?+sequence? \| timestamp?}` | starts an agent turn from voice; de-dupe window 1500 ms |
| `agent.request` | `{message, sessionKey?, thinking?, deliver?, attachments?[{type,mimeType,fileName,content(base64)}], receipt?, timeoutSeconds?, key?}` | starts an agent run (deep links, share sheet) |
| `notifications.changed` | `{change:"posted"\|"removed", key, sessionKey?, packageName?, title?, text?}` | Android notification forwarding |
| `exec.started/finished/denied` | `{sessionKey (default node-<id>), runId, host:"node", command, exitCode?, timedOut?, success?, output? (tail 180 chars), reason?, suppressNotifyOnExit?}` | only with `system.run` |
| `node.presence.activity` | `{idleSeconds 0..2592000, source?:"app"\|"system", saturated?}` or `{action:"clear"}` | macOS only; requires `permissions.accessibility:true`, else `permission_required` |
| `chat.subscribe`, `chat.unsubscribe` | `{sessionKey}` | legacy; skip |
| `node.desktop.availability`, `mcp.elicitation`, `node.update.status`, `worker.processes.changed` | | desktop only |

iOS also emits `location.update {lat,lon,accuracyMeters,source}` (`IOS/Location/SignificantLocationMonitor.swift:38`), but **no gateway handler exists**; it returns `unsupported_event`. Do not implement.

```json
{"type":"req","id":"e-1","method":"node.event","params":{"event":"node.presence.alive",
 "payloadJSON":"{\"trigger\":\"silent_push\",\"sentAtMs\":1798243300000,\"displayName\":\"FlutterClaw iPhone\",\"version\":\"2.0.0\",\"platform\":\"iOS 26.1.0\",\"deviceFamily\":\"iPhone\",\"modelIdentifier\":\"iPhone17,1\",\"pushTransport\":\"direct\"}"}}
{"type":"res","id":"e-1","ok":true,"payload":{"ok":true,"event":"node.presence.alive","handled":true,"reason":"persisted"}}
```

**Presence model**: "active computer" presence is macOS only. A phone node shows `connected`, `connectedAtMs`, `lastSeenAtMs`, `lastSeenReason`, `hostStats` in `node.list` (`docs/nodes/presence.md`, `src/shared/node-list-types.ts:29-72`).

---

## 11. Voice in the node context

### 11.1 Voice wake (`docs/nodes/voicewake.md`)

- Trigger list is **global, owned by the gateway**; default `["openclaw","claude","computer"]`; max 32 triggers, 64 chars each (`src/gateway/server-utils.ts:5-10`). Push to nodes: `voicewake.changed {triggers:string[]}` at connect and whenever edited.
- Routing: `voicewake.routing.changed {config:{version:1,defaultTarget,routes:[{trigger,target}],updatedAtMs}}`, target = `{mode:"current"}` | `{agentId}` | `{sessionKey}`, max 32 routes.
- Reading/changing needs the operator session: `voicewake.get`, `voicewake.set {triggers}`, `voicewake.routing.get`, `voicewake.routing.set {config}`.
- On detection the node sends the command as a chat message/`voice.transcript` to the resolved session.
- iOS: suppressed in background and while Talk/camera/recording own the microphone. Android: on-device recognition, keeps running in the background only while a microphone foreground service is active; pauses for Talk, dictation, voice notes and playback.
- Advertise cap `voiceWake` only while the feature is enabled.

### 11.2 Push-to-talk commands

`talk.ptt.start {}` -> `{captureId}`; `talk.ptt.stop {}`, `talk.ptt.cancel {}`, `talk.ptt.once {}` -> `{captureId,transcript?,status}`. Status values: `queued` (transcript handed to chat), `empty`, `idle` (nothing active), `offline` (gateway chat unavailable), `cancelled`, `busy`, and `transcribed` (iOS transcription-only) (`IOS/Voice/TalkModeManager.swift:1226-1608`, `AND/voice/TalkModeManager.kt:819-932`). A second `start` while capturing returns the running `captureId`. After success the gateway broadcasts `talk.event` to operators.

Talk itself (realtime voice, `talk.catalog`, `talk.session.*`, `talk.client.create`, `talk.speak`) is an **operator-session** feature, covered in the operator audit. The node side needs only cap `talk` + the four commands.

---

## 12. Lifecycle, energy and push wake

### 12.1 iOS reference behaviour

| Item | Value | Citation |
|---|---|---|
| Connect timeout / challenge wait | 30 s / 6 s | `KIT/GatewayChannel.swift:65` |
| Client WebSocket ping | every 15 s; 2 misses -> reconnect | `KIT/GatewayChannel.swift:77` |
| Tick watchdog | no tick for 2 x `tickIntervalMs` | `KIT/GatewayChannel.swift:1343` |
| Default RPC timeout | 15 s | `KIT/GatewayChannel.swift:95` |
| Backoff | 500 ms x2 up to 30 s; outer node loop `min(8, 0.5*1.7^n)` s | `KIT/GatewayConnectFailureBackoff.swift` |
| Pairing retry | only in foreground; first 2 s after activation, then >= 6 s | `IOS/Model/NodeAppModel.swift:137-155` |
| Backgrounding | `beginBackgroundTask`, 25 s grace, then both sockets closed and reconnects suppressed, unless background Talk is active | `IOS/Model/NodeAppModel.swift:1927-1976` |
| Returning after >= 3 s | probe with operator `health`, 1 s timeout; reconnect if dead | `IOS/Model/NodeAppModel.swift:1905` |
| Background refresh | `BGAppRefreshTask` `<bundle>.bgrefresh`, 15 min (min 60 s) | `IOS/OpenClawApp.swift:84,286` |
| Wake handling | silent push / refresh / significant location -> 30 s reconnect lease, wait up to 12 s for connection (poll 250 ms), send `node.presence.alive`, disconnect | `IOS/Model/NodeAppModel.swift:10412-10426` |
| Beacon throttle | 10 min between successes | `IOS/Push/BackgroundAliveBeacon.swift:8` |
| Significant-location wake throttle | 180 s | `IOS/Model/NodeAppModel.swift:8536` |
| Background modes | audio, fetch, location, remote-notification | `apps/ios/project.yml:174-178` |

### 12.2 Android reference behaviour

| Item | Value | Citation |
|---|---|---|
| OkHttp ping | 30 s; write timeout 60 s; read timeout 0 | `AND/gateway/GatewaySession.kt:1722-1724` |
| Connect total / RPC / challenge | 20 s / 12 s / 2 s | `:341,363,2380` |
| Backoff | attempt n (cap 10): `min(n<=6 ? 8000 : 60000, 350*1.7^n)` ms; at the 60 s cap a random 30-60 s | `:324-328` |
| Stable connection | >= 10 s up resets the counter | `:321` |
| Network change | `ConnectivityManager.NetworkCallback.onAvailable` wakes the loop | `:2483-2519` |
| Background survival | foreground service types `connectedDevice` (+ `microphone` while voice is active, + `location` with background location, third-party build only), `START_STICKY` | `AND/NodeForegroundService.kt:147-175,322-324`, `apps/android/app/build.gradle.kts:408-412` |
| On background | stop voice, send `node.presence.alive {trigger:"background"}` at most every 10 min | `AND/NodeRuntime.kt:3221-3323`, `AND/node/NodePresenceAliveBeacon.kt:13` |
| Host stats | 60 s | `AND/NodeRuntime.kt:3234-3263` |
| Location | last known fix first when `maxAgeMs` allows; `desiredAccuracy` is advisory (only `coarse` changes behaviour); 2 km grid when precise is off | `AND/node/LocationHandler.kt`, `LocationCoarsener.kt:65` |
| Push | none (no FCM dependency) | |

### 12.3 Recommended FlutterClaw node lifecycle

1. Keep one connection manager per gateway with two logical sessions (node, operator) that share identity, network observer and backoff clock, so the radio wakes once.
2. Ping: rely on the server's 25 s ping and 30 s tick; send client pings only in foreground (15-25 s). In Dart, `WebSocket.pingInterval` is enough. Do not add another heartbeat.
3. Post-connect order: persist tokens -> `push.apns.register` (if permitted) -> `node.host.stats` -> `node.pending.pull` (foreground) -> start 60 s stats timer (skip while in low-power mode **[suggestion]**; stats have no liveness role).
4. iOS background: 25 s grace, then clean close. Never keep the node alive with silent audio.
5. Android: opt-in persistent node with `connectedDevice` FGS. Replace the current `dataSync` type: Android 15+ caps it at 6 h per day.
6. Backoff with jitter; no retries without network; no retries in background on iOS outside a wake lease.
7. Reconnect (to re-register) when declared commands, caps or permissions change; debounce 1-2 s after returning from system settings.

### 12.4 Push wake (iOS only)

Gateway behaviour when an operator/agent invokes a disconnected node (`src/gateway/server-methods/nodes.wake.ts`, `src/gateway/node-wake-state.ts:9-11`, `nodes-policy.ts:7-8`):

1. silent wake, throttled to one per 15 s, wait up to 3 s for reconnect (poll 150 ms);
2. forced second wake, wait up to 12 s;
3. visible nudge "OpenClaw needs a quick reopen" / "Tap to reopen OpenClaw and restore the node connection.", at most one per 10 min;
4. fail: `UNAVAILABLE "node not connected"`, `details:{code:"NOT_CONNECTED",…}`.

Payloads (`src/infra/push-apns.ts:470-500`): 

```json
{"aps":{"content-available":1},"openclaw":{"kind":"node.wake","nodeId":"5647…","ts":1798243300000,"reason":"node.invoke"}}
{"aps":{"alert":{"title":"OpenClaw needs a quick reopen","body":"Tap to reopen OpenClaw and restore the node connection."},"sound":"default"},"openclaw":{"kind":"push.test","nodeId":"5647…","ts":1798243300000}}
```

Silent: `apns-push-type: background`, priority 5. Others: `openclaw.kind` in `exec.approval.requested|resolved`, `plugin.approval.requested|resolved` (categories `openclaw.exec-approval`, `openclaw.plugin-approval`; body has `approvalId`, `gatewayDeviceId`), `agent.finished {gatewayDeviceId,sessionId}`. The nudge title is fixed text with the OpenClaw name, so FlutterClaw users would see "OpenClaw needs a quick reopen".

**Registration** via `node.event push.apns.register` (`src/gateway/server-node-events-apns.ts:46-98`):

```jsonc
// direct: gateway talks to APNs with its own key
{"transport":"direct","token":"<hex APNs token>","topic":"ai.flutterclaw.flutterclaw","environment":"production","agentFinished":true}
// relay
{"transport":"relay","relayHandle":"…","sendGrant":"…","gatewayDeviceId":"<gateway device id>","installationId":"…",
 "distribution":"official","relayOrigin":"https://relay.example","tokenDebugSuffix":"ab12","topic":"…","environment":"production","agentFinished":true}
// stop agent-finished pushes
{"revokeOnly":true,"agentFinished":false}
```

`transport` defaults to `direct`; `environment` = `sandbox|production`. For relay, `gatewayDeviceId` must equal the gateway's id or the result is `registration_failed`. The gateway deletes the registration on APNs 410 or 400 `BadDeviceToken`.

**Can FlutterClaw use it?**

| Mode | Requirement | Usable by FlutterClaw |
|---|---|---|
| Direct | gateway env `OPENCLAW_APNS_TEAM_ID`, `OPENCLAW_APNS_KEY_ID`, `OPENCLAW_APNS_PRIVATE_KEY_P8` (or `OPENCLAW_APNS_PRIVATE_KEY` / `_PATH`) for the team that signs the app (`src/infra/push-apns.ts:93-127`) | only for self-signed builds; shipping our `.p8` to users would let anyone push to all users |
| Hosted relay `https://ios-push-relay.openclaw.ai` (`src/infra/push-apns.relay.ts:22-23`) | registration needs App Attest + App Store receipt of the official app | **No** |
| Own relay | gateway operator sets `gateway.push.apns.relay.baseUrl` or `OPENCLAW_APNS_RELAY_BASE_URL`; registration `relayOrigin` must match it | **Yes, but** one relay per gateway: pointing it at ours breaks official iOS push on that gateway |

Relay contract to implement if we run one: gateway -> `POST {base}/v1/push/send`, headers `authorization: Bearer <sendGrant>`, `x-openclaw-gateway-device-id`, `x-openclaw-gateway-signed-at-ms`, `x-openclaw-gateway-signature` = base64url Ed25519 over `openclaw-relay-send-v1\n<deviceId>\n<signedAtMs>\n<bodyJson>`; body `{relayHandle,pushType,priority,payload}` -> `{ok,status,apnsId?,reason?,environment?,tokenSuffix?}`. Default timeout 10 s, min 1 s, redirects not followed, http only on loopback with `OPENCLAW_APNS_RELAY_ALLOW_HTTP` (`src/infra/push-apns.relay.ts`). App -> relay registration (`IOS/Push/PushRelayClient.swift`): `POST /v1/push/challenge {}` -> `{challengeId,challenge,expiresAtMs}`; `POST /v1/push/register {challengeId,installationId,bundleId,environment,relayProfile,apnsEnvironment,proofPolicy,distribution,<gateway identity>,appVersion,apnsToken,appAttest,receipt}` -> `{relayHandle,sendGrant,expiresAtMs?,tokenSuffix?,status}`; our own app may use any private registration API since only the *send* half is seen by the gateway.

Without push, an iOS FlutterClaw node is reachable only while the app is in foreground, during the 25 s grace, or in background-refresh windows. The UI must say so honestly.

### 12.5 watchOS HTTP node transport

`/api/nodes/watch/{challenge(GET),connect,disconnect,poll,result(POST)}` (`src/gateway/watch-node-http.ts:100-125,1015-1045`): 20 s long poll, 75 s idle, 64 KiB bodies, 32 queued events. Restricted to the watch client and to `device.info`, `device.status`, `system.notify`. Relevant only if FlutterClaw ships a watch app.

---

## 13. Command reference

Notation: `T?` optional; "clamp" = out-of-range values are clamped, not rejected. "Error" columns list message prefixes; on iOS the wire `code` is usually `UNAVAILABLE`, on Android the wire `code` equals the prefix. Results are JSON objects. All timestamps named `*ISO` are ISO-8601 with zone. iOS list-type commands fall back to defaults when params fail to decode; add-type commands fail.

FlutterClaw target rule: implement the **union** below with the same names and ranges on both platforms; where platforms differ, the FlutterClaw column of section 14 states the choice.

### 13.1 camera.*  (cap `camera`; permissions `camera`, `microphone`)

Sources: `KIT/CameraCommands.swift:3-125`, `IOS/Camera/CameraController.swift:22-256`, `AND/node/CameraCaptureManager.kt:178-409`, `AND/node/CameraHandler.kt:14-96`, `docs/nodes/camera.md`.

**camera.list** `{}` -> `{devices:[{id:string,name:string,position:string,deviceType:string}]}`; `position` = `front|back|external|unspecified` (`AND/node/CameraCaptureManager.kt:119,428-429`).

**camera.snap**

| Param | Type | iOS | Android |
|---|---|---|---|
| facing | `front` \| `back` | user preference, else front | user preference, else front |
| maxWidth | int | default 1600; <=0 -> default | default 1600 |
| quality | number | default 0.9, clamp 0.05-1 | default 0.95, clamp 0.1-1 |
| format | `jpg` \| `jpeg` | jpg | jpg |
| deviceId | string? | exact id | exact id |
| delayMs | int? | default 0, clamp 0-10000 | ignored |

Result `{format:"jpg",base64,width:int,height:int}`. Base64 stays under 5 MiB (recompress, then downscale). The gateway validates `format` in jpg/jpeg/png, `base64` or `url`, `width`, `height` (`src/cli/nodes-camera.ts:57-86`). The agent tool sends `{facing,maxWidth:1600,quality:0.95,format:"jpg",delayMs?,deviceId?}`; `facing:"both"` is expanded by the tool into two invokes.

**camera.clip** `{facing?,durationMs?=3000,includeAudio?=true,format?="mp4",deviceId?}` -> `{format:"mp4",base64,durationMs:int,hasAudio:bool}`. `durationMs` clamp: iOS 250-60000, Android 200-60000. Android raw file limit 18 MiB, else `PAYLOAD_TOO_LARGE "camera clip is N bytes; max is M bytes. Reduce durationMs and retry."`. The caller's invoke timeout is `durationMs + 30 s`.

Errors: Android `CAMERA_DISABLED`, `CAMERA_PERMISSION_REQUIRED: grant Camera permission`, `MIC_PERMISSION_REQUIRED`, `CAMERA_BUSY: another camera capture is active`, `MIC_BUSY: another audio capture is active`, `INVALID_REQUEST: unknown camera deviceId 'X'`. iOS `CAMERA_DISABLED: …`, `Camera permission denied`, `Microphone permission denied`, `INVALID_REQUEST: camera device not found: X; run camera.list …`.

`camera.ptz.status/control` are macOS only; skip.

### 13.2 screen.record  (cap `screen`; iOS only among phones)

`KIT/ScreenCommands.swift:13`, `IOS/Screen/ScreenRecordService.swift:70-224`, `IOS/Model/NodeAppModel.swift:3173`.

Params `{screenIndex?:int (0 only),durationMs?=10000 (clamp 250-60000),fps?=10 (clamp 1-30),format?="mp4",includeAudio?=true}` -> `{format:"mp4",base64,durationMs?,fps?,screenIndex?,hasAudio:bool}`.
Errors: `INVALID_REQUEST: screen format must be mp4`, `Invalid screen index N`, `SCREEN_CAPTURE_BUSY: …`, background code. iOS uses ReplayKit in-app capture: **only FlutterClaw's own UI is recorded**, and iOS shows a consent dialog. The official Android app does **not** implement it (docs claim otherwise, section 17). `screen.snapshot` is desktop only.

### 13.3 location.get  (cap `location`; permission `location`)

`KIT/LocationCommands.swift`, `IOS/Model/NodeAppModel.swift:3060-3120`, `AND/node/LocationHandler.kt:55-100`, `docs/nodes/location-command.md`.

Params `{timeoutMs?=10000 (Android clamp 1000-60000),maxAgeMs?,desiredAccuracy?="precise": coarse|balanced|precise}`.
Result:

```json
{"lat":48.2,"lon":16.37,"accuracyMeters":12.5,"altitudeMeters":182.0,"speedMps":0.0,"headingDeg":270.0,
 "timestamp":"2026-12-26T10:00:00Z","isPrecise":true,"source":"gps"}
```

Optional: `altitudeMeters`, `speedMps`, `headingDeg`, `source` (iOS never sends it, `IOS/Model/NodeAppModel.swift:3108-3117`; Android sends the provider `gps|network|fused`). With precise off: Android rounds to a 2 km grid, `accuracyMeters>=2000`, omits altitude/speed/heading, `isPrecise:false`.
Errors: `LOCATION_DISABLED`, `LOCATION_PERMISSION_REQUIRED`, `LOCATION_BACKGROUND_UNAVAILABLE` (needs "Always"), `LOCATION_TIMEOUT: no fix in time`, `LOCATION_UNAVAILABLE`. **Works in background** when Always/background permission is granted.

### 13.4 device.*  (cap `device`; no permission)

`KIT/DeviceCommands.swift`, `IOS/Device/*`, `AND/node/DeviceHandler.kt:138-320`.

**device.status** `{}`:

```json
{"battery":{"level":0.82,"levelPercent":82,"state":"charging","lowPowerModeEnabled":false},
 "thermal":{"state":"nominal"},
 "storage":{"totalBytes":256000000000,"freeBytes":90000000000,"usedBytes":166000000000},
 "network":{"status":"satisfied","isExpensive":false,"isConstrained":false,"interfaces":["wifi"]},
 "uptimeSeconds":86400.5}
```

`battery.level` optional 0-1; `battery.state` `unknown|unplugged|charging|full`; `thermal.state` `nominal|fair|serious|critical` (Android: none/light, moderate, severe, critical and above); `network.status` `satisfied|unsatisfied|requiresConnection`; `interfaces` of `wifi|cellular|wired|other`.

**device.info** `{}` -> `{deviceName,modelIdentifier,systemName,systemVersion,appVersion,appBuild,locale}` (strings).

**device.permissions** (Android) `{}` -> `{permissions:{camera,microphone,location,sms,notificationListener,notifications,photos,contacts,calendar,callLog,motion}}`, each `{status:"granted"|"denied",promptable:bool}`; `sms` also has `capabilities:{send:{status,promptable},read:{status,promptable}}`.

**device.health** (Android) `{}` -> `{memory:{pressure:"normal|moderate|high|critical|unknown",totalRamBytes,availableRamBytes,usedRamBytes,thresholdBytes,lowMemory},battery:{state,chargingType:"ac|usb|wireless|dock|none",temperatureC?,currentMa?},power:{dozeModeEnabled,lowPowerModeEnabled},system:{securityPatchLevel?}}`. Pressure from available/total: <=5 % critical, <=15 % high, <=30 % moderate.

**device.apps** (Android, opt-in setting) `{query?,limit?=100 (1-200),includeSystem?=false,includeDisabled?=false,includeNonLaunchable?=false}` -> `{count,totalMatched,truncated,visibility:"android-visible"|"launcher",includeSystem,includeDisabled,apps:[{label,packageName,system,enabled,launchable}]}`. Error `INSTALLED_APPS_SHARING_DISABLED`. Implemented without `QUERY_ALL_PACKAGES`.

### 13.5 notifications.*  (Android; cap `notifications`; permission `notificationListener`)

`AND/node/NotificationsHandler.kt:36-74`, `AND/node/DeviceNotificationListenerService.kt`.

**notifications.list** `{}` -> `{enabled:bool,connected:bool,count:int,notifications:[{key,packageName,postTimeMs,isOngoing,isClearable,title?,text?,subText?,category?,channelId?}]}`; strings up to 512 chars; own package excluded. When access is off it returns `enabled:false` rather than an error.

**notifications.actions** `{key,action:"open"|"dismiss"|"reply",replyText?}` -> `{ok:true,key,action}`. `INVALID_REQUEST`: `key required`, `action required (open|dismiss|reply)`, `replyText required for reply action`.

Forwarding (`notifications.changed` events): off by default, allow/block list, quiet hours, max 20 events/min; WhatsApp, Telegram, Discord, Signal packages excluded because they have channels.

### 13.6 system.notify  (always; permission `notifications`)

`KIT/SystemCommands.swift:15-60`, `IOS/Model/NodeAppModel.swift:3215-3250`, `AND/node/SystemHandler.kt:17-130`.

`{title:string,body:string,sound?:string (none|silent|off|false|0 = silent),priority?:"passive"|"active"|"timeSensitive",delivery?:"system"|"overlay"|"auto"}` -> no payload. `delivery` is macOS-relevant; ignore. Android channels `openclaw.system.notify.{passive|active|timesensitive}` map to importance low/default/high.
Errors: `INVALID_REQUEST: empty notification`, `NOT_AUTHORIZED: notifications` (Android: `NOT_AUTHORIZED: enable OpenClaw notifications and the selected priority in Android Settings`), `NOTIFICATION_FAILED: …`.

### 13.7 contacts.*  (cap `contacts`)

`KIT/ContactsCommands.swift`, `IOS/Contacts/ContactsService.swift:34-113`, `AND/node/ContactsHandler.kt:17-333`.

**contacts.search** `{query?:string,limit?=25 (1-200)}` -> `{contacts:[Contact]}`; `Contact` = `{identifier,displayName,givenName,familyName,organizationName,phoneNumbers:string[],emails:string[]}`. Name search only; no query returns the first `limit`. iOS "limited" contacts access is accepted.

**contacts.add** `{givenName?,familyName?,organizationName?,displayName?,phoneNumbers?:string[],emails?:string[]}` -> `{contact:Contact}`. iOS returns the existing contact when a phone/email already matches.
Errors: `CONTACTS_PERMISSION_REQUIRED: grant Contacts permission`, `CONTACTS_INVALID: include a name, organization, phone, or email`, `CONTACTS_UNAVAILABLE` (Android).

### 13.8 calendar.*  (cap `calendar`)

`KIT/CalendarCommands.swift`, `IOS/Calendar/CalendarService.swift:20-134`, `AND/node/CalendarHandler.kt:23-213`.

**calendar.events** `{startISO?=now,endISO?=start+7d,limit?=50 (1-500)}` -> `{events:[{identifier,title,startISO,endISO,isAllDay,location?,calendarTitle?}]}`.

**calendar.add** `{title,startISO,endISO,isAllDay?=false,location?,notes?,calendarId? (strict),calendarTitle?}` -> `{event:{…same}}`.
Errors: `CALENDAR_PERMISSION_REQUIRED`, `CALENDAR_INVALID: title required | startISO required | endISO required | endISO must be after startISO`, `CALENDAR_NOT_FOUND: …`, `CALENDAR_UNAVAILABLE`. Android stores all-day events as UTC midnights with end >= start + 1 day. iOS 17+ needs *full access* to list.

### 13.9 reminders.*  (iOS; cap `reminders`)

`KIT/RemindersCommands.swift`, `IOS/Reminders/RemindersService.swift:19-152`.

**reminders.list** `{status?="incomplete": incomplete|completed|all,limit?=50 (1-500)}` -> `{reminders:[{identifier,title,dueISO?,completed:bool,listName?,notes?}]}`.
**reminders.add** `{title,dueISO?,notes?,listId? (strict),listName?}` -> `{reminder:{…}}`.
Errors: `REMINDERS_PERMISSION_REQUIRED`, `REMINDERS_INVALID: title required | dueISO must be ISO-8601`, `REMINDERS_LIST_NOT_FOUND`. Android has no system store and does not declare them, though the Android policy allows `reminders.list`.

### 13.10 photos.latest  (cap `photos`)

`KIT/PhotosCommands.swift`, `IOS/Media/PhotoLibraryService.swift:12-104`, `AND/node/PhotosHandler.kt:22-234`.

`{limit?=1 (1-20),maxWidth?=1600 (Android clamp 240-4096),quality?=0.85 (clamp 0.1-1)}` -> `{photos:[{format:"jpeg",base64,width,height,createdAt?:ISO}]}` newest first. Per photo <= 300*1024 base64 chars; Android total <= 340*1024 chars. Reduce quality in steps of 15 down to 25, then scale x0.75. Never return more than `limit` (the agent tool errors). Error `PHOTOS_PERMISSION_REQUIRED: grant Photos permission`, `PHOTOS_UNAVAILABLE`. iOS limited library access counts as granted. Google Play restricts `READ_MEDIA_IMAGES`; the official Play flavor omits photos.

### 13.11 motion.*  (cap `motion`)

`KIT/MotionCommands.swift`, `IOS/Motion/MotionService.swift:9-60`, `AND/node/MotionHandler.kt:88-257`.

**motion.activity** `{startISO?=start of today,endISO?=now,limit?=200 (1-1000)}` -> `{activities:[{startISO,endISO,confidence:"low|medium|high|unknown",isWalking,isRunning,isCycling,isAutomotive,isStationary,isUnknown}]}` (most recent `limit`, ascending).
**motion.pedometer** `{startISO?,endISO?}` -> `{startISO,endISO,steps?,distanceMeters?,floorsAscended?,floorsDescended?}`.
Android has no history: any range param fails with `MOTION_RANGE_UNAVAILABLE` / `PEDOMETER_RANGE_UNAVAILABLE`; activity is a 20-sample accelerometer estimate; pedometer is steps since boot. Errors: `MOTION_UNAVAILABLE`, `PEDOMETER_UNAVAILABLE`, `MOTION_PERMISSION_REQUIRED`.

### 13.12 health.summary  (iOS; cap `health`; opt-in)

`KIT/HealthCommands.swift`, `IOS/Health/HealthSummaryService.swift:74`, `IOS/Model/NodeAppModel.swift:3352`, `docs/platforms/ios-healthkit.md`.

`{period:"today"}` (required) -> `{period:"today",startISO,endISO,timeZoneIdentifier,stepCount?:int,sleepDurationMinutes?:int,restingHeartRateBpm?:number,workoutCount?:int,workoutDurationMinutes?:int}`; omit unavailable metrics (HealthKit does not reveal read denial). Errors `INVALID_REQUEST: period must be today`, `HEALTH_ACCESS_DISABLED: …`. Aggregates only, by design.

### 13.13 sms.*, callLog.search  (Android sideload build only)

`AND3P/node/SmsManager.kt:55-453`, `AND/node/SmsHandler.kt`, `AND3P/node/CallLogHandler.kt:13-138`.

**sms.send** `{to,message}` -> `{ok:true,to}`. Errors `SMS_UNAVAILABLE`, `SMS_PERMISSION_REQUIRED`, `INVALID_REQUEST: 'to' phone number required`, `… 'message' text required`, `SMS_SEND_FAILED`.
**sms.search** `{startTime?:ms,endTime?:ms,contactName?,phoneNumber?,keyword?,type?:int,isRead?:bool,includeMms?=false,conversationReview?=false,limit?=25 (1-200),offset?=0}` -> `{ok:true,count,messages:[{id,threadId,address,person,date,dateSent,read,type,body,status,transportType?}],mmsRequested?,mmsEligible?,mmsAttempted?,mmsIncluded?}`; with `includeMms`, `offset+limit <= 500`. Errors `SMS_QUERY_FAILED` + the above.
**callLog.search** `{limit?=25 (1-200),offset?=0,cachedName?,number?,date?:ms exact,dateStart?:ms,dateEnd?:ms,duration?:s,type?:int}` -> `{callLogs:[{number,cachedName,date,duration,type}]}` (Android `CallLog.Calls.TYPE` ints). Errors `CALL_LOG_PERMISSION_REQUIRED`, `CALL_LOG_UNAVAILABLE`.

Google Play policy forbids these permissions for this class of app; the official Play flavor ships stubs. FlutterClaw needs a separate flavor too.

### 13.14 mobile.ui.*  (Android sideload; cap `mobileUI`; accessibility service)

`AND3P/node/MobileUiHandler.kt`, `AND3P/accessibility/AccessibilitySnapshotter.kt:8-95`. Reached by the agent tool `mobile_ui`, never by generic `nodes invoke`.

**mobile.ui.observe** `{}` -> `{snapshotId,capturedAtMs,package,windowTitle,nodes:[{ref,parentRef,role,text,contentDescription,viewId,bounds:[l,t,r,b],flags:{clickable,editable,scrollable,enabled,focused},actions:["activate","long_press","set_text","scroll_forward",…]}]}`; at most 400 nodes, depth 40, 200 chars per text, 4000 visited. Errors `SERVICE_DISABLED`, `MOBILE_UI_OBSERVE_FAILED`, `MOBILE_UI_UNAVAILABLE: accessibility service is not connected`.

**mobile.ui.act** `{snapshotId,action}`, `action` = `{type:"activate",ref}` | `{type:"set_text",ref,text}` | `{type:"scroll",ref,direction:"forward"|"backward"}` | `{type:"tap",x,y}` | `{type:"swipe",x1,y1,x2,y2,durationMs}` | `{type:"global_action",name:"back"|"home"|"recents"|"notifications"}` | `{type:"wait",ms}` -> `{code,message}`, `code` in `completed`, `accepted_but_unverified`, `target_stale`, `target_not_found`, `action_not_supported`, `action_rejected`, `gesture_cancelled`, `package_changed`, `service_disabled`, `secure_content`, `timed_out_outcome_unknown`. Outcomes are **results, not errors**. Actions are serialised; gesture timeout 10 s.

### 13.15 talk.ptt.*, chat.push, watch.*

- `talk.ptt.*`: section 11.2. Foreground rules: section 8.5.
- **chat.push** (iOS) `{text,speak?=true}` -> `{messageId?}`; shows a notification/chat bubble and speaks it. Not allowlisted anywhere: low value.
- **watch.status** `{}` -> `{supported,paired,appInstalled,reachable:bool,activationState:string}`. **watch.notify** `{title,body,priority?,promptId?,sessionKey?,gatewayStableID?,kind?,details?,expiresAtMs?,risk?:"low"|"medium"|"high",actions?:[{id,label,style?}]}` -> `{deliveredImmediately,queuedForDelivery,transport}` (`KIT/WatchCommands.swift:646-721`). Only if FlutterClaw ships a watchOS app.

### 13.16 system.run family (node host; optional for FlutterClaw's sandbox)

`src/node-host/invoke.ts:196-544`, `src/node-host/invoke-types.ts`, `src/node-host/invoke-system-run.ts`, `docs/nodes/node-exec.md`.

- **system.which** `{bins:string[]}` -> `{bins:{<name>:<absolute path>}}` (only those found). Error `INVALID_REQUEST: bins required`.
- **system.run.prepare** `{command:string[],rawCommand?,cwd?,agentId?,sessionKey?}` -> `{plan:{argv,cwd,agentId,sessionKey,policySnapshot…},execHost?,execPolicy:{security,ask},allowAlwaysCoverage:{complete,patterns}}`.
- **system.run** `{command:string[] (required),rawCommand?,systemRunPlan?,cwd?,env?:map,executionContext?,pty?,timeoutMs?,needsScreenRecording?,agentId?,sessionKey?,approved?:bool,approvalDecision?,approvalSource?,runId?,suppressNotifyOnExit?}` -> `{pty?,exitCode?,timedOut,success,stdout,stderr,error:string|null}` (`src/node-host/invoke-system-run.ts:881-893`).
- Denials: code `SYSTEM_RUN_DENIED`, message reasons `security=deny`, `approval required`, `allowlist miss`, … plus `node.event exec.denied`.
- **Approval model**: the node owns the final decision through a local approvals file (`system.execApprovals.get/set`, exposed to operators only as `exec.approvals.node.get/set`); the gateway collects the human decision, then forwards `approved`/`approvalDecision` after sanitising params (`src/gateway/node-invoke-system-run-approval.ts`). Invoked only by the agent `exec` tool with `host=node`; `node.invoke` from the generic tool refuses it.
- Mobile nodes need `gateway.nodes.commands.allow: ["system.run","system.run.prepare","system.which"]` and an operator.admin approval. FlutterClaw's PRoot/WASM sandbox could serve this safely; no official phone app does. Treat as P2 differentiator.

### 13.17 Removed or non-mobile

`canvas.present {url?,placement?{x,y,width,height}}`, `canvas.hide`, `canvas.navigate {url}`: macOS only. `canvas.eval`, `canvas.snapshot`, `canvas.a2ui.push/pushJSONL/reset`: **removed** (`docs/releases/2026.8.1/plugins-and-integrations.md:712`; `docs/web/dashboards.md:234`). Widgets are now HTML on the gateway dashboard. `computer.act`, `browser.proxy`, `fs.listDir`, `terminal.upload`, `mcp.tools.call.v1`, `agent.cli.claude.run.v1`, `worker.*`, `node.update.v1`: desktop/host only.

---

## 14. FlutterClaw mapping and gaps

State at `57fd65b`. "Reuse" = the service underneath is usable with a new non-interactive entry point. **Do not route node commands through the existing `Tool.execute()`**: tools prompt for permissions, return prose or differently named keys, and some open UI. Build `NodeCommandHandler`s on services shared by both.

| Command(s) | Existing FlutterClaw code | Gap | Work |
|---|---|---|---|
| camera.list / snap / clip | `lib/tools/camera_tools.dart:17-130` (ImagePicker, user must press the shutter) | headless capture, `facing`, `deviceId`, base64 sizing, busy mutex | new native capture (AVFoundation / CameraX) via Pigeon, or `camera` plugin; M |
| screen.record | none | everything | iOS ReplayKit plugin; Android skip or MediaProjection as an extension; M |
| location.get | `lib/tools/location_tools.dart:10-90` (geolocator; keys `accuracy_meters`…) | shape `lat/lon/accuracyMeters/isPrecise/timestamp`, `maxAgeMs`, no prompt, background rules, coarse grid | S |
| device.status | `lib/tools/device_tools.dart:14-40` **returns hard-coded mock values** (battery 85, wifi); real sources exist: `battery_service.dart`, `connectivity_service.dart` | thermal, storage, network flags, uptime | small native plugin; S. Fix the mock regardless |
| device.info | `package_info_plus` | model id, OS version | `device_info_plus`; S |
| device.permissions / health / apps | `ui_list_apps` (native) | payloads, sharing toggle | S-M |
| system.notify | `SendNotificationTool`, `notification_service.dart` | priority channels, silent, error codes | S |
| notifications.list / actions + `notifications.changed` | none (`GatewayNotificationListener.kt` is only a foreground-service notification helper, not a `NotificationListenerService`) | Android listener service, reply/dismiss, forwarding policy | M |
| contacts.search / add | `lib/tools/contacts_tools.dart` (limit 20 fixed, no given/family/organisation) | payload, limit, iOS de-dupe | S |
| calendar.events / add | `lib/tools/calendar_tools.dart` (device_calendar) | payload, ids, strict calendar lookup, all-day | S |
| reminders.list / add | `schedule_reminder` = local notification, **not** EventKit | EventKit reminders plugin (iOS) | S-M |
| photos.latest | none (picker only) | PhotoKit / MediaStore query + size budget | `photo_manager` or native; S-M |
| motion.activity / pedometer | none | CoreMotion / sensors | M |
| health.summary | `lib/tools/health_tools.dart` (`health` 13) | aggregation into the `today` summary, toggle | S |
| sms.*, callLog.search | none | handlers + sideload flavor | M (P2) |
| mobile.ui.observe / act | `ui_automation_service.dart`, `FlutterClawAccessibilityService.kt`; tools `ui_tap`, `ui_swipe`, `ui_type_text`, `ui_find_elements`, `ui_click_element`, `ui_global_action`, `ui_launch_app`, `ui_screenshot`, `ui_batch_actions` | snapshot + ref model, stale detection, outcome codes | M |
| talk.ptt.* | `speech_to_text_service.dart`, `voice_recording_service.dart`, `gemini_live/` | capture ids, statuses, hand-off to operator chat | M |
| voice wake | none | on-device recogniser + global triggers | L (P2) |
| system.run / which | `RunShellCommandTool`, `sandbox_service.dart` | approvals store, plan/deny protocol | L (P2) |
| watch.* | none | needs a watch app | skip |

FlutterClaw features with no OpenClaw node equivalent (clipboard, share, geofence, shortcuts, media, TTS): keep as local tools; do not invent command names on the wire, since unlisted commands are withheld by every gateway.

Protocol/platform infrastructure missing entirely:

| Need | Available today | Action |
|---|---|---|
| Ed25519 identity | `cryptography ^2.9.0` (has Ed25519), `flutter_secure_storage ^10` | `DeviceIdentityStore`, test vector section 3 |
| Protocol codecs | `lib/core/gateway/protocol.dart` (v3, partial) | rewrite as v4 frames, shared by client and server |
| Reconnecting dual-session client | none | new `OpenClawGatewayClient` |
| Bonjour discovery + advertising | none | `nsd`/`bonsoir` or native |
| QR setup code | `mobile_scanner ^7.2` | parser of section 5.2 |
| APNs token + relay | Firebase Core/Analytics only | native registration (P1/P2) |

### 14.1 Android manifest and build

Missing: `CAMERA`, `ACTIVITY_RECOGNITION`, `READ_MEDIA_IMAGES` + `READ_MEDIA_VISUAL_USER_SELECTED`, `ACCESS_NETWORK_STATE`/`CHANGE_NETWORK_STATE`, `NEARBY_WIFI_DEVICES` (neverForLocation), `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `FOREGROUND_SERVICE_MICROPHONE`, `FOREGROUND_SERVICE_LOCATION`, notification-listener service, and (sideload flavor) `SEND_SMS`, `READ_SMS`, `READ_CALL_LOG`.
Reconsider: `FOREGROUND_SERVICE_DATA_SYNC` / `foregroundServiceType="dataSync|remoteMessaging"` (`AndroidManifest.xml:53-55`), `QUERY_ALL_PACKAGES`, `SYSTEM_ALERT_WINDOW`, `ACCESS_BACKGROUND_LOCATION` belong in the sideload flavor. Official app: minSdk 31, targetSdk 36, compileSdk 37 (`apps/android/app/build.gradle.kts:352-381`), flavors `play` and `thirdParty`. FlutterClaw minSdk is 26.

### 14.2 iOS plist and entitlements

Missing: `NSMotionUsageDescription`, `NSRemindersFullAccessUsageDescription`, `NSLocalNetworkUsageDescription`, `NSBonjourServices` (`_openclaw-gw._tcp`), background mode `location` (only if significant-location wake is adopted), BG task id for refresh of the node. Present: camera, microphone, speech, contacts, calendars full access, HealthKit, photo library, `remote-notification`.

---

## 15. Implementation checklist: FlutterClaw as OpenClaw node (client)

1. [P0] Identity, v3 signature, connect, hello-ok parsing with unknown-field tolerance; events before `hello-ok` accepted.
2. [P0] Setup-code QR + manual host/token + error-detail-driven reconnect table (5.6).
3. [P0] Two sessions with one identity: `node` (scopes `[]`) and `operator`. Store both bootstrap tokens. If the operator session needs approval show the same pairing card.
4. [P0] Exact platform strings: iOS `"iOS X.Y[.Z]"`/`"iPadOS X.Y[.Z]"` + `iPhone`/`iPad`; Android `"android"` + `"Android"`.
5. [P0] Dispatcher: unknown -> foreground -> gate -> permission -> execute, with timeouts, cancellation, same-socket result, max payload guard (result < 25 MiB frame; budget 5 MiB base64 for images, 18 MiB raw for clips).
6. [P0] Commands: `device.info`, `device.status`, `system.notify`, `location.get`, `camera.list/snap`, `contacts.search`, `calendar.events`; Android `device.permissions`, `device.health` (the OpenClaw Android live capability test expects `device.health`, `device.info`, `device.permissions`, `device.status`).
7. [P0] Surface-approval state in UI (`waiting for approval`, `needs re-approval`) + "approve from here" when the operator session holds `operator.admin` or `operator.pairing` + required scope.
8. [P1] `node.pending.pull/ack`, presence beacon, host stats, permission-change re-registration.
9. [P1] Remaining commands; per-capability toggles; dangerous ones clearly marked with the gateway `allow` snippet.
10. [P1] iOS background policy of 12.1; Android `connectedDevice` FGS.
11. [P2] Voice wake, `system.run`, own APNs relay, sideload flavor for SMS/call log.

## 16. Implementation checklist: FlutterClaw gateway accepting OpenClaw nodes (server)

Current defects: section 0.1 and `lib/core/gateway/gateway_server.dart:250-388`. The gateway binds to `127.0.0.1` by default (`lib/data/models/config.dart:676`; other hosts are allowed when a token is set, `gateway_server.dart:116-125`), so remote phones cannot reach it out of the box; accepting nodes means an explicit "LAN/Tailscale access" mode with TLS. Official mobile clients refuse cleartext outside the ranges of 5.3, so plain ws on a private LAN address is accepted by them.

Minimum behaviour for official iOS/Android apps to work as nodes:

1. On open send `connect.challenge {nonce,ts}`; 64 KiB pre-auth limit; 30 s handshake deadline; first request must be `connect`, otherwise `INVALID_REQUEST "invalid handshake: first request must be connect"` and close 1008 with the same text; schema failures answer `INVALID_REQUEST "invalid connect params: …"` + 1008 (`WS/message-handler.ts:303-334`).
2. Validate protocol window: accept when range covers 4 (or role+mode node covering 3). Reply `protocol:4`.
3. Verify device id, `signedAt` skew (2 min), nonce, signature v3 then v2 (the iOS app sends v2).
4. Auth precedence: device token, bootstrap token, shared token, password. Hash tokens at rest. Rate-limit failures per IP -> `AUTH_RATE_LIMITED` + `retryAfterMs`.
5. Pairing store: `{deviceId, publicKey, displayName, platform, deviceFamily, clientId, roles{role:{tokenHash,scopes,issuedAt}}, approved surface {caps,commands,permissions}, lastSeen…}`. Pending requests with 5 min TTL refreshed on retry. Errors exactly as in 5.5.
6. Issue `auth.deviceToken`; on bootstrap also `auth.deviceTokens` with the operator token. Generate setup codes (5.2) and show the QR.
7. `hello-ok` must satisfy the required list of 2.3; the Swift/Kotlin clients read `policy.tickIntervalMs`, `auth.*`, `server.version`, `features.methods/capabilities`. Advertise `node-permission-errors` once `error.details` is accepted.
8. Send `tick` every `tickIntervalMs` (30 000). Clients close with 4000 after 2 missed intervals, so **no tick = disconnect every 60 s**.
9. Role gate: node sockets limited to the list of section 4; answer others with `INVALID_REQUEST "unauthorized role: node"` (`src/gateway/server-methods/method-authorization.ts:124-128`).
10. Surface reconciliation (section 6) and the policy table (7.4) with user-editable allow/deny; emit `node.pair.requested` / `node.pair.resolved`.
11. `node.invoke` broker: id -> pending completer keyed by `(nodeId, connId)`, timeout, disconnect -> `DISCONNECTED`, `NODE_NOT_READY` retries, `ignored:true` for late results; accept both `payload` and `payloadJSON`; tolerate `payloadJSON:null`, `error:null`.
12. `node.event`: handle `node.presence.alive`, `node.host.stats`, `voice.transcript`, `agent.request`, `notifications.changed`, `exec.*`; answer unknown with `{ok:true,event,handled:false,reason:"unsupported_event"}`. `push.apns.register`: return `handled:false, reason:"registration_failed"` until push exists.
13. `node.pending.pull` -> `{nodeId,actions:[]}` and `node.pending.ack` at minimum; iOS calls `pull` on every foreground.
14. Operator methods `node.list` (`{ts,nodes:[…]}`, entries as in `src/shared/node-list-types.ts:29-72`), `node.describe`, `node.pair.*`, `device.pair.*`, `node.rename`, `voicewake.get/set`. iOS also probes `health` on the operator session with a 1 s timeout.
15. Send `voicewake.changed` after registration.
16. Error objects always `{code,message}`; the current `{message}`-only shape fails strict decoding.
17. Expose nodes to the local agent as one `nodes` tool (actions status, describe, notify, camera_snap, location_get, …, invoke), mirroring OpenClaw.
18. Energy: a phone acting as gateway for other nodes keeps the radio awake (tick + ping every 25-30 s per node). Enable only while the user turns it on; show a battery notice.

Conformance test without devices: drive the server with the TypeScript reference client `packages/gateway-client`, and the Dart client against a real gateway (`openclaw gateway`), checking the golden frames of sections 2, 5, 6, 8, 9, 10.

---

## 17. Docs versus code (code wins)

| Topic | Docs | Code |
|---|---|---|
| tick interval | `docs/gateway/protocol/handshake.md:91-92` example shows 15000 | 30 000 (`src/gateway/server-constants.ts:6`) |
| Example connects | operator example has `client.mode:"operator"` (`handshake.md:44`); node example has `client.id:"ios-node"` (`handshake.md:238`) | both are rejected by the schema enums (`packages/gateway-protocol/src/client-info.ts:13-33`) |
| Android `screen.record` | listed in `docs/nodes/troubleshooting.md` permission matrix | not registered in `AND/node/InvokeDispatcher.kt:91-121` |
| iOS camera permission error | `*_PERMISSION_REQUIRED` codes | code `UNAVAILABLE`, message `Camera permission denied` |
| Location codes | stable codes listed in `docs/nodes/location-command.md` | iOS puts them only in the message prefix; wire code is `UNAVAILABLE` or `NODE_BACKGROUND_UNAVAILABLE` |
| camera facing default | `front` | user preference on the phone, `front` if unset |
| iOS `location.update` event | not documented | emitted by iOS, unhandled by the gateway |
| `chat.push` | not documented | declared by iOS, never allowlisted |
| A2UI / canvas on mobile | older guides and FlutterClaw-era docs | removed since 2026.8.1 |

## 18. Not verified

- No live handshake was run; frames above are derived from schemas and code. The signature vector was computed with the documented algorithm, not checked by a running gateway.
- Exact APNs relay registration field types beyond names (App Attest payloads) were not needed and not traced.
- Whether App Store / Play review accepts an app that identifies as `openclaw-ios`/`openclaw-android` in a protocol field, and whether the OpenClaw project objects to it: ask upstream for a third-party client id.
- Behaviour of gateways older than 2026.7 with nodes sending `permissions` or v4-only fields.
