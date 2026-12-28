# OpenClaw reference lab: the real 2026.12.21 gateway, recorded

Everything here was observed live on 2026-12-26 against the published npm package `openclaw@2026.12.21` (build `2026.12.21-release-65b513ad4024`), running in this container. "Trace NN" means `/home/user/lab/openclaw/traces/NN-*.jsonl`. Source references are to `/home/user/openclaw/openclaw` (commit `3932cdab2`).

**Release and source checkout are not the same code.** The checkout is newer than the npm release although both say 2026.12.21. Proven example: `health.ping` is in the checkout (`src/gateway/server-methods/core-handlers.ts`, `ui/src/api/gateway.ts`), but the release answers `unknown method: health.ping` (trace 08) and the string is absent from its `dist`. `openclaw-wire.md` and `openclaw-node.md` describe the checkout. Support both: implement `health.ping`, and never depend on a server having it.

Values in the traces (tokens, device keys) are lab-only.

---

## 1. Findings that change the Dart implementation

1. **The Control UI needs `auth.recoveryScope` in `hello-ok`.** Without it the page connects and shows "Connected", but the chat stays empty, `chat.send` is never sent, and the composer says "Couldn't save this message. Free browser storage or reconnect to send it." Adding only that field fixes it (`clients/min-ui` against `clients/min-ui-scopeonly`). It is an opaque string, stable per identity. The gateway uses base64url SHA-256 of a JSON array such as `["device-token", <token>]` (`src/gateway/server/ws-connection/connect-hello.ts:128-141`). Neither static audit says it is needed.
2. **The Control UI needs `sessions.messages.subscribe`, not `chat.startup`.** The release UI loads its first history page from the `initialHistory` option of that method and never called `chat.startup`. When the method is unknown, the pane shows `unknown method: sessions.messages.subscribe` with a Retry button and nothing is sent (`clients/min-ui-nomsgsub`).
3. **A 12-method server is enough for the real Control UI chat and the real TUI** (section 7).
4. **The CLI sends no device identity.** With the shared token it connects as `cli`/`cli` or `gateway-client`/`backend`. The gateway keeps the requested scopes for those two pairs on loopback only (`handshake-auth-helpers.ts:150-186`). Any other client without a device connects with `scopes: []`. A Dart server that empties scopes for every device-less client breaks the whole CLI. One that keeps them for everyone weakens security.
5. **The setup code only auto-approves official phone identities.** The client must be `openclaw-android` with platform `android` (optionally followed by a space and more) and family `Android`, or `openclaw-ios` with platform `iOS ...`/`iPadOS ...` and family `iPhone`/`iPad`/`iOS` (`connect-device-metadata.ts:33-47`, compared after normalising). With `platform: "FlutterClaw Android 16"`, the same valid code gave `NOT_PAIRED` (trace 11, part E). Put the FlutterClaw brand in `displayName` only.
6. **With a setup code there is no second approval.** Device, node command surface and an operator token all arrive in one connect (section 5.3). With a shared token, two separate approvals are needed.
7. **Exec approvals are raised only if the client that sent the message declared `caps: ["approvals"]`** (or `exec-approvals`). Otherwise the tool is denied with "Headless runs cannot wait for interactive exec approval" (`src/gateway/server-request-context.ts:223-226`, trace 07c0). Other client identities may also qualify; not tested.
8. **Just before `final`, a `chat` delta arrives with `replace:true` and empty text.** Do not blank the bubble: keep the text until `final`.
9. **Gateway stop** is an event `shutdown {"reason":"gateway stopping"}` followed by close `1012 "service restart"`. Treat 1012 as "reconnect soon", not as an error.
10. **`camera.*` and `location.get` errors from a background phone are never queued**, because a bundled plugin policy owns those commands (`extensions/linux-node/index.ts:16-25`). `screen.record` and `talk.ptt.start` are queued (section 5.5).
11. **Do not return `PERMISSION_MISSING` from a phone.** The gateway turns it into text about the "OpenClaw Mac app". Use specific codes such as `CONTACTS_PERMISSION_REQUIRED`.
12. **Do not prefix node error messages with the code.** The gateway adds `CODE: ` itself, so a prefixed message is shown twice: `CONTACTS_PERMISSION_REQUIRED: CONTACTS_PERMISSION_REQUIRED: grant Contacts permission`.

---

## 2. Lab: start, stop, ports

Directory: `/home/user/lab/openclaw`. Nothing outside it is used (Node 24.24.0 in `node24/`, checksum verified; package in `prefix/`).

```bash
cd /home/user/lab/openclaw/scripts
./mock-start.sh                 # mock OpenAI-compatible LLM, 127.0.0.1:18998
./gw-start.sh                   # REAL gateway, ws://127.0.0.1:18789 (ready in 24-40 s, 0.8-1.1 GB RSS)
./gw-start.sh --reset           # same, wiping state first (see the note below)
./proxy-start.sh                # optional recording proxy, 127.0.0.1:18790 -> 18789
./gw-stop.sh; ./mock-stop.sh; kill $(cat ../logs/proxy.pid)
```

| Item | Value |
|---|---|
| Shared token | `lab-shared-token-0123456789abcdef` (`GW_TOKEN`) |
| Environment | `scripts/env.sh`: own HOME and state dir, telemetry/updates/Bonjour off, no proxy or API keys |
| Config | `state/openclaw.json`, seeded from `scripts/config.base.json` |
| Logs | `logs/gateway.log`, `logs/mock.log`, `logs/mock-requests.jsonl` (every prompt and tool list sent to the model) |
| HTTP probes | `/health`, `/healthz` -> `{"ok":true,"status":"live"}`; `/ready`, `/readyz` -> `{"ready":true,...}` |

**Config differences from the defaults**, applied by scenario s02 and kept in the state dir: `tools.exec.mode:"ask"`, `gateway.nodes.pairing.autoApproveLocal:false`, and `gateway.nodes.commands.allow` = `camera.snap, camera.clip, screen.record, contacts.add, calendar.add, reminders.add, sms.send, sms.search, health.summary`. After `--reset`, run `./run.sh s01-operator-connect.mjs` and `./run.sh s02-config-patch.mjs` again before the others. With the default `autoApproveLocal`, a loopback operator device is paired silently (`approvedVia:"silent"`).

### Mock LLM keywords (put them in a chat message)

| Text | Effect |
|---|---|
| anything else | `Mock reply to: <text>` streamed word by word |
| `[[slow]]` | long slow stream, for abort |
| `[[reason]]` | reasoning then text (session model `mock/mock-reasoning`) |
| `[[markdown]]` | heading, code, table |
| `[[tool]]`, `[[approve]]`, `[[slowtool]]` | `exec` calls |
| `[[nodes]]`, `[[node-invoke CMD {json}]]` | `nodes` tool: status, or invoke |
| `[[json:TOOL {args}]]` | any tool call |
| `[[empty]]`, `[[400]]`, `[[401]]`, `[[429]]`, `[[500]]` | empty answer or HTTP error |

`[[401]]` puts the provider in a cooldown of about one minute; later turns fail until it ends. `[[500]]` takes about 94 s of retries.

---

## 3. How to capture and how to test our Dart code

### 3.1 Scripted scenarios

`./run.sh <scenario>.mjs` writes `traces/<name>.jsonl`. One JSON object per line:

```json
{"t":1798327194328,"dt":2420,"conn":"pixel","dir":"recv","bytes":257,"frame":{"type":"event","event":"node.invoke.request","payload":{}}}
```

`dir` is `open, send, send-raw, recv, recv-bin, ws-ping, close, error, http-reject, note`. Read a trace with `./show.py ../traces/05-node-android.jsonl --max 400 [--conn admin] [--grep regex]`.

**Run the same driver against the Dart gateway:**

```bash
GW_URL=ws://127.0.0.1:<port> GW_TOKEN=<token> TRACE_DIR=/home/user/lab/openclaw/traces-dart \
IDENTITIES=/home/user/lab/openclaw/traces-dart/ids.json ./run.sh s01-operator-connect.mjs
```

Then compare key sets and ordering with the golden trace (ids, timestamps and tokens differ). s04, s05 and s07 are the most useful. s02 and s11 need the OpenClaw config or CLI. The override was checked by driving s01 through the proxy.

**Test our Dart node/client:** point it at `ws://127.0.0.1:18789` with the shared token, or at the proxy (18790) to record it. Approve with the CLI commands in section 6.

`scripts/lib.mjs` (connect, signing, waits) and `scripts/phone.mjs` (fake Android/iPhone with canned answers) are reusable. `SECS=100 ./run.sh phone-live.mjs [--ios]` keeps a fake phone online.

### 3.2 Recording proxy for real clients

```bash
./proxy-start.sh [upstream host:port] [options]     # listens on 127.0.0.1:18790
echo my-tag > ../logs/proxy-tag                     # file name used for the next connections
./calls.py ../traces/clients/my-tag.jsonl --max 300 # method, params, ok/error, bytes, latency
```

| Option | Use |
|---|---|
| `--ui` | Serve the published Control UI bundle here and forward only WebSockets. **This is how to put the real UI in front of the Dart gateway** |
| `--allow m1,m2` | Answer every other method with `unknown method: X` and advertise only the allowed ones |
| `--events e1,e2` | Drop other events |
| `--minimal-hello` | Reduce `hello-ok` to the required fields |
| `--keep-auth f1,f2` | With `--minimal-hello`, keep these `auth` fields |

The proxy tag is one shared file: do not run two recorded clients at once.

---

## 4. Trace index

| Trace | Content |
|---|---|
| 01-operator-connect | challenge, signed connect (v3 and v2), `hello-ok`, device token in `auth.deviceToken` and `auth.token` |
| 02-config-get-patch | `config.get`, redaction, `config.patch` with missing/stale/valid hash |
| 03-operator-pairing, 03b-pairing-upgrades | approval, retry, scope/role/metadata upgrades, token rotation, removal |
| 04-connect-errors | 20+ connect failures with exact errors and close codes; bad frames before and after auth |
| 05-node-android | both approvals, invokes, policy errors, `node.event`, pending queue, `skills.bins` |
| 06-node-iphone, 06b-node-foreground-queue | background errors, timeout, disconnect, reconnect, surface change, queue pull/ack/drain |
| 07a-chat-stream, 07b-chat-abort | streaming, history, duplicate key, abort, `inFlightRun` |
| 07c-chat-tool-approval, 07c0-approval-caps | tool streams, approve, deny, missing cap |
| 07d-chat-errors, 07e-chat-attachment, 07f-chat-reasoning-empty | provider errors, image attachment, thinking stream |
| 08-catalog (+ `.summary.json`) | 53 read-only calls: health, status, agents, models, config, skills, cron, tools, commands... |
| 09-sessions | sessions create/list/patch/describe/preview/reset/delete, `agent`, cron add/run/update/remove, and the events a second client sees |
| 10-agent-uses-phone | the agent's `nodes` tool driving a phone |
| 11-setup-code-bootstrap | setup codes and bootstrap-token flow |
| 12-idle-shutdown | ticks, WebSocket pings, gateway stop |
| clients/*.jsonl, clients/screens/*.png | real CLI, TUI, node host, Control UI, and the reduced-server runs (`min-*`) |

---

## 5. Wire behaviour verified live

### 5.1 Handshake

Sent by the server on open:

```json
{"type":"event","event":"connect.challenge","payload":{"nonce":"c38beab4-9713-421c-aa44-960b8cc85c44","ts":1798326937401,"capabilities":["computer-run-steps","model-catalog-snapshot","chat-cursor-subscribe-pipeline-v1","model-catalog-revision"]}}
```

Accepted connect:

```json
{"type":"req","id":"op-1","method":"connect","params":{"minProtocol":4,"maxProtocol":4,"client":{"id":"gateway-client","displayName":"Lab operator","version":"2026.12.21","platform":"linux","mode":"ui","instanceId":"lab-operator"},"role":"operator","scopes":["operator.admin","operator.read","operator.write","operator.approvals","operator.questions","operator.pairing"],"caps":["tool-events"],"auth":{"token":"lab-shared-token-0123456789abcdef"},"locale":"en-US","userAgent":"lab-driver/1.0","device":{"id":"eb5a2bbb31cd1010a95c35a05ad2dbaee4f74016a9f73699e6e653ee3b03842e","publicKey":"q8e0R08a3UXHxErnjaQ9hUOxO5pjHpy5QwlMnZpDtgw","signature":"-alKrPqebzfJewg1mIzdiKmmEG9vwdpLE0SZ4kbhzl3RtQ1UwKuB1a6Wh2L8lf8i_4Ys_L1g7dLKwSMtVRodAA","signedAt":1798326937401,"nonce":"c38beab4-9713-421c-aa44-960b8cc85c44"}}}
```

This pair is a usable test vector. Signed text (joined with `|`): `v3, device.id, client.id, client.mode, role, scopes joined by ",", signedAt, token, nonce, lowercase platform, lowercase deviceFamily ("" when absent)`. v2 stops at the nonce. The token field is the credential sent: shared, device or bootstrap. Checked by verifying real clients' signatures: **TUI and node host sign v3, Control UI signs v2**. Accept both.

`hello-ok` facts:

- About 23 KB for a normal operator, 20 KB for the Control UI. It advertises 597 methods, 75 events and 70 capabilities; full lists are in trace 01.
- Beyond the documented fields: `snapshot.suspension {"phase":"accepting"}`, `snapshot.appliedConfigHash`, `sessionDefaults.{modelConfigured,ownership,selectionRequired}`, `controlUiWidgetKinds`, `controlUiLinkReaders`, `pluginSurfaceUrls.canvas`, `auth.{roleAllowsAdmin,recoveryScope,recoveryMigrationAllowed}`. `configPath`, `stateDir`, `authMode`, `bindHost` and `tailscaleMode` appear for admin operators only.
- `policy`: `maxPayload 26214400`, `maxBufferedBytes 52428800`, `tickIntervalMs 30000`, `attachments {maxBytes 19464192, maxImageBytes 6291456}`.

The smallest `hello-ok` that worked with the real Control UI (`clients/min-ui-scopeonly`):

```json
{"type":"hello-ok","protocol":4,"server":{"version":"2026.12.21","connId":"971376c6-8724-413d-9880-80c769e1de8c"},"features":{"methods":["health","status","agents.list","sessions.list","sessions.subscribe","sessions.messages.subscribe","sessions.patch","chat.history","chat.send","chat.abort","models.list","node.list"],"events":["chat","agent","session.message","sessions.changed","tick","health","presence","shutdown"]},"snapshot":{"presence":[],"health":{"ok":true},"stateVersion":{"presence":0,"health":0},"uptimeMs":1,"sessionDefaults":{"defaultAgentId":"main","mainKey":"main","mainSessionKey":"agent:main:main"}},"auth":{"role":"operator","scopes":["operator.admin","operator.read","operator.write","operator.approvals","operator.questions","operator.pairing"],"deviceToken":"<token>","recoveryScope":"<opaque>"},"policy":{"maxPayload":26214400,"maxBufferedBytes":52428800,"tickIntervalMs":30000}}
```

### 5.2 Keepalive, sequence, stop (trace 12)

- `tick {"ts":...}` every 30 s on a clock shared by all sockets, so the first one can arrive right after hello.
- A WebSocket **ping** every 25 s after each connect. The library must answer with pong.
- `seq` is per connection and starts at 1. The challenge, `node.invoke.request`, node-side `node.pair.resolved` and `voicewake.*` have no `seq`.
- Events to an operator can carry a frame-level `recipientProfileId`. Ignore unknown frame-level keys.

### 5.3 Pairing

| Situation | Result |
|---|---|
| New device, shared token | `NOT_PAIRED`, details `PAIRING_REQUIRED`, `reason:"not-paired"`, then close 1008. Retrying returns the same `requestId` |
| Same, role node | details add `recommendedNextStep:"wait_then_retry"`, `retryable:true`, `pauseReconnect:false` |
| Device token only, more scopes | `AUTH_SCOPE_MISMATCH`; **no pending request is created** |
| Shared token, more scopes | `PAIRING_REQUIRED`, `reason:"scope-upgrade"`, plus `approvedRoles`, `approvedScopes` |
| Metadata changed, loopback, shared token, native UI client | approved silently; the token is rotated |
| Metadata changed, device token only | `NOT_PAIRED "device pairing changed during connect"` (`connect-operator-access.ts:160-170`) |
| `device.token.rotate` for another device | `tokenDelivery:"withheld-cross-device"`; its socket closes 1008 |
| `device.pair.remove`, `node.pair.remove` | that socket closes `4001 "device removed"` |

```json
{"type":"res","id":"odd-1","ok":false,"error":{"code":"NOT_PAIRED","message":"pairing required: device is not approved yet","details":{"code":"PAIRING_REQUIRED","reason":"not-paired","requestId":"95c2dec1-cb26-4450-a1c3-097b218ac2c8","remediationHint":"Approve this device from the pending pairing requests.","recommendedNextStep":"wait_then_retry","retryable":true,"pauseReconnect":false,"deviceId":"4419869be97086f9441c4394aecc813c034cb9641f3838de032f9dfbc217fda1","requestedRole":"node"}}}
```

**Two approvals for a node on a shared token.** After device approval the node connects and gets `hello-ok`, but operators receive `node.pair.requested` with `requiredApproveScopes` (`["operator.pairing","operator.write"]`). Until `node.pair.approve`, `node.list` shows `approvalState:"pending-approval"`, empty `caps`/`commands`, and `pendingDeclared*`. Invoking it then fails with the misleading `UNAVAILABLE "node pairing changed while invocation was active"` (`PAIRING_CHANGED`), which is also the answer for an unknown `nodeId`. If the node later declares new commands or permissions, the state is `pending-reapproval` and the old commands keep working.

**Setup code / QR (trace 11).** The code is unpadded base64url of:

```json
{"url":"ws://127.0.0.1:18789","bootstrapToken":"5ZIeK3dVtWU1ezt21vC-J31IExdDTU-GL5gPA4V9MFc","expiresAtMs":1798328409028}
```

- Valid for 10 minutes and one device. The node sends it as `auth.bootstrapToken` and signs with it. Any reuse, even by the same device, gives `AUTH_BOOTSTRAP_TOKEN_INVALID`.
- Create it with `openclaw qr --json --url <ws url>` or RPC `device.pair.setupCode {"publicUrl":"..."}`, which returns `setupId, expiresAtMs, setupCode, qrDataUrl (PNG data URL), gatewayUrl, auth, urlSource, access`. Without a URL, on a loopback-only gateway, it fails with details `DEVICE_PAIR_GATEWAY_LOOPBACK_ONLY`.
- Access is `full` for loopback or `wss://`. For `ws://192.168.1.50:18789` it is reduced: `"access":"limited","accessDowngraded":true`. Limited omits `operator.admin`.
- `hello-ok.auth` returns both tokens. Store them per role:

```json
{"method":"bootstrap-token","role":"node","scopes":[],"deviceToken":"TaxZt4S_...","issuedAtMs":1798327815837,"deviceTokens":[{"deviceToken":"8cos0jwP...","role":"operator","scopes":["operator.admin","operator.approvals","operator.questions","operator.read","operator.talk.secrets","operator.write"],"issuedAtMs":1798327815837}]}
```

- Operators then see `device.pair.resolved`, `node.pair.resolved`, `device.pair.setup.completed {"setupId","deviceId","deviceName","access","ts"}`. The node's commands worked at once. A second socket (`mode:"ui"`, same device id, operator token) connected with the granted scopes.
- `openclaw node run --pair <full code>` was **not** auto-approved: a full code covers phones only.

### 5.4 Errors

All are `res` with `ok:false`, then close 1008 with the message as reason (cut at about 120 characters), unless noted. Trace 04.

| Case | `details.code` or message | Close |
|---|---|---|
| Wrong shared token | `AUTH_TOKEN_MISMATCH`, `canRetryWithDeviceToken:true` | 1008 |
| No credential | `AUTH_TOKEN_MISSING` | 1008 |
| Bad device token | `AUTH_DEVICE_TOKEN_MISMATCH` | 1008 |
| Bad or used setup code | `AUTH_BOOTSTRAP_TOKEN_INVALID` | 1008 |
| Id is not the hash of the key / bad signature / wrong nonce / 10 min old | `DEVICE_AUTH_DEVICE_ID_MISMATCH` / `_SIGNATURE_INVALID` / `_NONCE_MISMATCH` / `_SIGNATURE_EXPIRED` | 1008 |
| Foreign `Origin` (any client), or Control UI id without `Origin` | `CONTROL_UI_ORIGIN_NOT_ALLOWED` | 1008 |
| Unknown key, null optional, unknown client id or mode | `invalid connect params: at /client: unexpected property 'foo'` and similar | 1008 |
| Unknown role | `invalid role` | 1008 |
| Protocol 3..3 or 5..5 | `PROTOCOL_MISMATCH` | **1002** |
| First frame is not connect | `invalid handshake: first request must be connect` | 1008 |
| Invalid JSON, before or after auth | no `res` | **1007** `invalid JSON` |
| First frame has a wrong shape | no `res` | 1008 `invalid request frame` |
| First frame over 64 KB | no `res` | **1009**, empty reason |

```json
{"code":"INVALID_REQUEST","message":"protocol mismatch","retryable":false,"details":{"code":"PROTOCOL_MISMATCH","clientMinProtocol":3,"clientMaxProtocol":3,"expectedProtocol":4,"minimumProbeProtocol":3,"minProtocol":4,"maxProtocol":4,"gatewayBuildId":"..."}}
```

After auth the socket stays open for ordinary errors:

- Admin operator, unknown method: `INVALID_REQUEST "unknown method: nope.method"`. **Non-admin operator, same call: `FORBIDDEN "missing scope: operator.admin"`** with details `{"code":"MISSING_SCOPE","missingScope":"operator.admin","requiredScopes":["operator.admin"]}`.
- Wrong role: `INVALID_REQUEST "unauthorized role: operator"` or `"unauthorized role: node"`.
- Extra params are usually rejected: `invalid agents.list params: at root: unexpected property 'nope'`. `health` tolerated them.

### 5.5 Node commands

Request to the phone, and answer:

```json
{"type":"event","event":"node.invoke.request","payload":{"id":"1ad96432-ab6b-43f5-a3bb-c994f3af6b8c","nodeId":"8834...","command":"location.get","paramsJSON":"{\"desiredAccuracy\":\"balanced\",\"timeoutMs\":10000}","timeoutMs":30000,"idempotencyKey":"inv-1798327194324-2"}}
{"type":"req","id":"pixel-2","method":"node.invoke.result","params":{"id":"1ad96432-ab6b-43f5-a3bb-c994f3af6b8c","nodeId":"8834...","ok":true,"payloadJSON":"{\"lat\":-34.6037,\"lon\":-58.3816,\"accuracyMeters\":12.5,\"altitudeMeters\":25,\"speedMps\":0,\"headingDeg\":0,\"timestamp\":\"2026-12-26T23:19:54.331Z\",\"isPrecise\":true,\"source\":\"gps\"}"}}
```

`paramsJSON` can be null. `sessionKey` is added when the agent uses the generic invoke action. The operator receives `{"ok":true,"nodeId","command","payload","payloadJSON"}`; a command with no payload gives `payloadJSON:null`.

Failures seen by the operator:

| Case | Error |
|---|---|
| Node returned an error | `UNAVAILABLE "<CODE>: <message>"`, `details {nodeError:{code,message}, nodeCommandDispatched:true}` |
| Timeout | `UNAVAILABLE "TIMEOUT: node invoke timed out"`; no cancel event was observed. A late result is answered `{"ok":true,"ignored":true}` |
| Socket dropped mid-call | `UNAVAILABLE "DISCONNECTED: node disconnected (device.info)"` |
| Node offline | `node not connected`, `NOT_CONNECTED` |
| Not allowed by gateway policy | `INVALID_REQUEST`, `details {"reason":"command not allowlisted","command":"canvas.present"}` |
| Not declared by the phone | `INVALID_REQUEST`, `details {"reason":"command not declared by node","command":"sms.send"}` |
| `NODE_NOT_READY` from the phone | the gateway retries (3 attempts, about 100 ms then 250 ms apart) |

- `canvas.*` is not allowlisted for Android or iOS. `chat.push` was withheld on iOS.
- The gateway does not deduplicate: the same `idempotencyKey` sent twice reached the phone twice.
- iOS background errors: `camera.*` and `location.get` return `INVALID_REQUEST` with `details {nodeError, nodeCommandDispatched:true, policyDenied:false, code:"NODE_BACKGROUND_UNAVAILABLE"}`. `screen.record` and `talk.ptt.start` are queued:

```json
{"code":"UNAVAILABLE","message":"node command queued until iOS returns to foreground","retryable":true,"details":{"code":"QUEUED_UNTIL_FOREGROUND","queuedActionId":"a33463c7-e5ab-4c8c-aa37-a594ac749e44","nodeId":"de97...","command":"screen.record","wake":{"path":"no-registration","available":false,"throttled":false},"nodeError":{"code":"NODE_BACKGROUND_UNAVAILABLE","message":"..."}}}
{"nodeId":"de97...","actions":[{"id":"a33463c7-e5ab-4c8c-aa37-a594ac749e44","command":"screen.record","paramsJSON":"{\"durationMs\":3000}","enqueuedAtMs":1798327251200}]}
{"nodeId":"de97...","ackedIds":["a33463c7-e5ab-4c8c-aa37-a594ac749e44"],"remainingCount":1}
```

(caller error, then results of `node.pending.pull {}` and `node.pending.ack {"ids":[...]}`)

- `node.event {event, payloadJSON}` returns `{"ok":true,"event","handled","reason"}`: `updated`, `persisted`, `throttled`, `unsupported_event`, `invalid_payload`.
- A node socket may also call `health` and `skills.bins`. `node.list`, `chat.history` and unknown methods give `unauthorized role: node`.
- After hello a node receives `voicewake.changed {"triggers":["openclaw","claude","computer"]}` and `voicewake.routing.changed`.
- Reconnecting with only the node device token needs no approval, also after an OS version change (iOS 26.1.0 to 26.2.0).
- A second socket with the same device id did not close the first within 2 s, though new invokes go to the new one. Close your own old socket.

**What the agent sends a phone** (trace 10, tool `nodes`):

| Tool action | Command received |
|---|---|
| `status`, `describe` | nothing (answered from the registry) |
| `location_get`, `device_status`, `notifications_list` | `location.get`, `device.status`, `notifications.list`, all with `paramsJSON:"{}"` |
| `camera_snap` with `facing:"both"` | two calls: `{"facing":"front","maxWidth":1600,"quality":0.95,"format":"jpg"}`, then `back` |
| `notify` | `system.notify {"title","body"}` |
| `invoke` | the raw command, plus `sessionKey` |

All with `timeoutMs:30000`. The photo reached the model as an image.

### 5.6 Chat

`chat.send` returns `{"runId":"...","status":"started","messageSeq":52}`. `messageSeq` was missing on a session's first turn, and `serverTiming` can appear. `runId` equals the `idempotencyKey`. A repeated key returns `status:"in_flight"`, even just after the end.

Observed order for a simple turn:

1. `session.message` (user), which can arrive before the ack; `sessions.changed`
2. `chat` `state:"status"`, phase `preparing_workspace`, `preparing_context`, `starting_model`
3. `agent` lifecycle `start`, `model`
4. `chat` `state:"delta"`: the first has `deltaText` and a full `message`; later ones only `deltaText`. About 75 ms apart
5. `session.message` (assistant)
6. `chat` delta `{"deltaText":"","replace":true,"message":{... text ""}}`
7. `agent` lifecycle `finishing`, `end`
8. `chat` `state:"final"` with the complete message; `sessions.changed`

```json
{"type":"event","event":"chat","payload":{"runId":"run-1798327695318-1","sessionKey":"agent:main:main","agentId":"main","seq":26,"state":"final","stopReason":"stop","message":{"role":"assistant","content":[{"type":"text","text":"The answer is 42."}],"timestamp":1798327696058,"openclawDisplayContent":[]}},"seq":29}
```

- **Thinking** is only on the `agent` event: `{"stream":"thinking","data":{"text":"<accumulated>","delta":"...","itemId":"..."}}`, ending with `data.phase:"persisted"`. In history it is a `{"type":"thinking","thinking":"..."}` block.
- **Empty model reply**: the gateway prompted the model again within the same run.
- **Abort**: `chat.abort {"sessionKey","runId"}` returns `{"ok":true,"aborted":true,"runIds":[...]}`. The `chat` event has `state:"aborted"`, `stopReason:"rpc"` and the partial message, and arrived before the response. Aborting nothing returns `aborted:false` with `ok:true`.
- **Joining mid-run**: `chat.history` includes `inFlightRun {runId, text, startedAt, events}`.
- **Provider errors**: `state:"error"` with `errorMessage` and usually `errorDetail {provider, model, failoverReason, providerRuntimeFailureKind, httpStatus}`.
- **History**: user `content` is a plain string or blocks. Tool calls are assistant blocks `{"type":"toolCall","id","name","arguments"}`; results are messages with `role:"toolResult","toolCallId","toolName","content","isError"`. `role:"system"` entries with `__openclaw.kind:"reset"` mark resets.
- **Attachments** come back as `__openclaw.media[] {url:"media://inbound/...", contentType, kind, fileName, sizeBytes, width, height}`.
- `chat.history` with `cursor` returns `{"kind":"delta","messages":[{"message":{...}}],"deltaCursor","sessionInfo","stateRevision",...}`: messages are **wrapped** in this form.
- `/status` and `/new` answer as a `chat` final with `seq:1` and no `agentId`.

**Tools** (need cap `tool-events`), on `agent`: `item` (`phase` start/update/end), `tool` (`start` with `args`, `update` with `partialResult`, `result` with `result`, `isError`), `command_output` (`delta`, `end` with `exitCode`, `durationMs`), `approval`.

**Approvals:** `exec.approval.requested` has `id`, `request {command, cwd, allowedDecisions, unavailableDecisions, sessionKey, runId, toolCallId, ...}`, `createdAtMs` and `expiresAtMs` (30 minutes later). Offer only `allowedDecisions`: here it was `["allow-once","deny"]`. Answer with `exec.approval.resolve {"id","decision"}`. Repeating the same answer is fine; an unknown id gives `INVALID_REQUEST "unknown or expired approval id"`.

### 5.7 Sessions, agent, cron, config

- `sessions.create {}` returns `{ok, key:"agent:main:dashboard:<uuid>", sessionId, entry, runStarted, publicRead, resolved}`. With `message` it also starts a run and returns `runId`, `status`, `messageSeq`.
- `sessions.patch {"key","label"}` returns `{ok, path, key, entry, resolved}`; `null` clears a value. `resolved.thinkingLevels` lists the valid levels. Errors: `Unknown provider "nope". Use /models to list providers.`, `invalid thinkingLevel (use off|minimal|low|medium|high|ultra)`. `execAsk`/`execSecurity` are retired: use `permissionMode` (`read-only|guarded|workspace|full`). `archived` needs `expectedSessionId`.
- `sessions.delete` returns `{ok, key, deleted, archived:[file]}`; a second delete gives `deleted:false`. The main session cannot be deleted.
- `agent` sends **two responses with the same id**: `{"runId","sessionKey","agentId","status":"accepted","acceptedAt"}`, then `{"runId","status":"ok","summary":"completed","result":{"payloads":[{"text","mediaUrl"}],"meta":{...}}}`.
- `cron` events: `action` `added, started, finished, updated, removed`, each with `jobId` and `job`. A run can finish with `status:"ok"` and `completionStatus:"failed"` when delivery has no channel.
- `config.patch` without `baseHash`: `config base hash required for messages; re-run config.get and retry with baseHash`. Stale: `config changed since last load; re-run config.get and retry`. Secrets read as `__OPENCLAW_REDACTED__`. `config.changed {path, changedPaths, hash, ts}` is sent although it is not in `features.events`.
- Result keys and sizes for the 53 catalog calls: `traces/08-catalog.summary.json`. Large ones: `skills.status` 50 KB, `tools.effective` 70 KB, `chat.metadata` 26 KB. Avoid polling them from a phone.

---

## 6. Real clients that run headless here

All were run against the real gateway through the recording proxy. `scripts/client.sh <tag> <args>` runs the CLI with a separate, clean client home. To target another gateway, change the URL or the proxy upstream.

```bash
cd /home/user/lab/openclaw/scripts
U="--url ws://127.0.0.1:18790 --token lab-shared-token-0123456789abcdef"

./client.sh t1 gateway call health $U
./client.sh t2 gateway call sessions.list --params '{"limit":1}' $U      # any method
./client.sh t3 gateway health $U
./client.sh t4 devices list $U          ; ./client.sh t4 devices approve <requestId> $U
./client.sh t5 nodes pending $U --json  ; ./client.sh t5 nodes approve <requestId> $U
./client.sh t6 nodes invoke $U --node "Lab node host" --command system.which --params '{"bins":["ls"]}'

# These have no --url (or were run without it): use a client home whose config points at the gateway
export CLIENT_HOME=/home/user/lab/openclaw/client-remote     # gateway.mode=remote, gateway.remote.url/token
./client.sh t7 health ; ./client.sh t7 status ; ./client.sh t7 gateway probe
./client.sh t8 nodes status ; ./client.sh t8 nodes list ; ./client.sh t8 nodes describe --node "Lab Pixel" --json
./client.sh t9 nodes location get --node "Lab Pixel"
./client.sh t9 nodes camera snap --node "Lab Pixel" --facing front
./client.sh t9 nodes notify --node "Lab Pixel" --title Hi --body There
./client.sh t10 agent --message "hello" --session-key agent:main:main --json
./client.sh t11 models list ; ./client.sh t11 cron list ; ./client.sh t11 qr --json --remote
unset CLIENT_HOME

# TUI under a pty: <tag> <seconds> <text to type> -- <args>
./tui-drive.py t12 30 'hello\r' -- tui $U --session main

# Node host (needs device approval, then node approval)
CLIENT_HOME=/home/user/lab/openclaw/client-node OPENCLAW_GATEWAY_TOKEN=lab-shared-token-0123456789abcdef \
  ./client.sh t13 node run --host 127.0.0.1 --port 18790 --no-tls --display-name "Lab node host"

# Control UI in Chromium: opens, chats, screenshots into traces/clients/screens
. ./env.sh; PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TAG=t14 PAGES=sessions,cron node control-ui.mjs
```

| Client | Connects as | Methods used |
|---|---|---|
| CLI, one command | `cli`/`cli`, token only, no device, 4..4, least scope for the method. One socket per call | `health`, `node.list`, `node.invoke`, `node.pair.list`, `device.pair.list`, `agent`, `device.pair.setupCode` |
| CLI `health`, `models list`, second half of `status` | `gateway-client`/`backend`, no device | `health {"includeSessionMaintenanceWarnings":true}`, `models.list {"view":"default","includeDetails":true}`, `status {"includeChannelSummary":false,"includeCliProjection":true}` |
| `gateway probe`, first half of `status` | `cli`/`probe`, **3..4**, no device | `health`, `status`, `system-presence`, `config.get`. Against the real gateway all but `health` returned `MISSING_SCOPE`, and the command still reports "Reachable: yes" |
| TUI | `openclaw-tui`/`ui`, v3 signature, pairing needed | `sessions.subscribe`, `agents.list`, `models.list`, `plugin.approval.list`, `question.list`, `taskSuggestions.list`, `chat.history`, `commands.list`, `chat.send`, `sessions.describe`, `sessions.list` |
| Node host | `node-host`/`node`, v3, device token after pairing | `node.skills.update`, `node.pluginTools.update`, `node.event` (`node.host.stats`), `node.runnerInventory.update`, `node.invoke.result` |
| Control UI | `openclaw-control-ui`/`webchat`, v2, sends the token in both `auth.token` and `auth.password`, pairing needed | 54 different methods in one visit to five pages; `clients/control-ui.jsonl` |

Notes:

- `openclaw health` and `openclaw status` reject `--url`. `openclaw-wire.md` section 13.4 is wrong for this release.
- `openclaw sessions` and `openclaw agents list` read local files, not the gateway: useless for conformance. `gateway status` produced no traffic to the configured remote URL.
- `nodes` commands call `node.list` on one socket (`operator.read`) and the action on another (`operator.write`).
- A pending TUI, node host or Control UI retries by itself and connects once approved.
- The Control UI offered to switch gateway when opened from another origin with `?gatewayUrl=...`, and needs a click. Use the proxy's `--ui` instead: same origin, no click.

---

## 7. How little server the real clients need

The proxy hid everything except: `health, status, agents.list, sessions.list, sessions.subscribe, sessions.messages.subscribe, sessions.patch, chat.history, chat.send, chat.abort, models.list, node.list`, and the events `chat, agent, session.message, sessions.changed, tick, health, presence, shutdown`.

| Client | Result |
|---|---|
| Control UI, full `hello-ok` | history, send, streaming and markdown work |
| Control UI, minimal `hello-ok` + `recoveryScope` | works |
| Control UI, minimal `hello-ok` without `recoveryScope` | connected but unusable (finding 1) |
| Control UI without `sessions.messages.subscribe` | unusable (finding 2) |
| TUI, minimal `hello-ok` | works; ignores the missing `plugin.approval.list`, `question.list`, `commands.list`, `sessions.describe` |

**`features.methods` does not stop all calls.** Some features are gated on it (for example `plugins.controlUi.list` or the TUI's `taskSuggestions.list`), but the Control UI still called unadvertised methods and retried several with back-off for the whole visit: `exec.approval.list`, `plugin.approval.list`, `openclaw.approval.list`, `question.list`, `users.prefs.get`, `agent.identity.get`. Implement these as cheap stubs so a browser does not keep the phone's radio awake. Real empty answers: `[]` for the three approval lists, `{"questions":[]}`, `{"status":"ok","entries":{}}`, `{"agentId":"main","name":"Assistant","nameSource":"default","avatar":"A"}`.

Shapes the Control UI relies on:

```json
{"method":"sessions.messages.subscribe","params":{"subscriptionId":"cdb590c1-...","key":"agent:main:main","includeApprovals":true,"initialHistory":{"toolResultMaxChars":512,"knownState":{},"limit":8,"maxBytes":262144}}}
{"subscribed":true,"key":"agent:main:main","agentId":"main","approvalReplay":{"sessionKey":"agent:main:main","updatedAtMs":1798328177450,"approvals":[],"truncated":false},"initialHistory":{"ok":true,"payload":{"sessionKey":"...","sessionId":"...","messages":[]}}}
{"method":"chat.send","params":{"sessionKey":"agent:main:main","sessionId":"18236405-...","message":"hello","deliver":false,"expectedLeafEntryId":"3be277db-...","idempotencyKey":"3c1ef099-..."}}
{"method":"chat.history","params":{"sessionKey":"agent:main:main","toolResultMaxChars":2000,"knownState":{"pendingInputs":"<hash>","sessionInfo":"<hash>"},"cursor":"<deltaCursor>","limit":80,"maxBytes":262144,"inputRunIds":["3c1ef099-..."]}}
```

These runs used the real gateway's answers for the allowed methods. How the UI copes with a server that ignores `initialHistory`, `cursor` or `knownState` was **not** tested: try it first with the Dart server.

---

## 8. Corrections to the static audits

| Static claim | Live result (release 2026.12.21) |
|---|---|
| Control UI: `health.ping` must exist | The release neither has nor calls it. Needed for newer builds only |
| Control UI calls `chat.startup` on load | It uses `sessions.messages.subscribe` with `initialHistory` |
| Minimal hello has no mention of `recoveryScope` | Required by the Control UI |
| `openclaw health --url ...` | Option not recognised; use `gateway health --url` or a remote config |
| A failed method fails the full `gateway probe` | It still reported "Reachable: yes" with limited diagnostics and exit code 0 |
| 1009 reason `preauth payload too large` | 1009 with an empty reason |
| A second socket with the same device id evicts the first | First socket still open after 2 s |
| Node sockets: 10 RPCs only | `health` also works |

---

## 9. Not covered

- The official iOS and Android apps (no devices or emulators). `phone.mjs` imitates their declared identity and commands from source.
- LAN, TLS/`wss://`, Tailscale, Bonjour discovery, push wake: loopback only.
- Real expiry of a setup code; more than one agent; channels; voice audio; binary frames; attachments near the size limits.
- `openclaw node run` with a node-profile setup code.
- `system.run` on the node host: only `system.which` was invoked.
