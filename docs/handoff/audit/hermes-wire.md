# Hermes gateway wire protocol: implementation reference for a Dart server and a Dart client

Source of truth: `/home/user/nousresearch/hermes-agent`, commit `03c5a0cdb689` (2026-12-26). All paths below are relative to that repository. "Desktop" = Electron app `apps/desktop`; "Webapp" = the same renderer hosted in a browser by a Hermes gateway; "TUI" = `ui-tui` (Ink); "shared" = `apps/shared/src`. Everything here was read from source; **nothing was executed against a live gateway**, so every P0 item needs a conformance test with a real client. Where docs and code disagree, code wins and the disagreement is stated (section 14).

Full compact schemas for every one of the 275 methods, 63 canonical overrides, 21 server requests and 83 notifications are in the sidecar file `/tmp/claude-0/s/995877524076/scratchpad/audit/hermes-wire-schemas.txt` (sections `######## m`, `c`, `r`, `n`). The exact schemas of everything in T1 are embedded in Appendix A of this file. The machine-readable original is `apps/shared/src/gateway-contract.openrpc.json` (OpenRPC 1.3.2, doc version `"1"`): generate Dart types from it.

Notation in schemas: `field?` = may be omitted; `T | null` = nullable; `= x` = default when omitted; `(closed)` = `additionalProperties:false`, so an unknown key is refused by the server (requests) or is out of contract (results).

---

## 1. The two decisions that shape everything

### 1.1 One wire, two authority modes

There is one endpoint (`/api/ws`), one envelope (JSON-RPC 2.0) and one mandatory first frame (`gateway.ready`). What differs is who owns the turns:

| | **legacy** ("sidecar") | **canonical** (`hermes-gateway-v1`) |
|---|---|---|
| Server signal | `gateway.ready.payload.session_authority` absent or not `true` | `session_authority: true` |
| Session create | `session.create {cols, title, model, …}` returns `{session_id, info, …}` | `session.create {request_id, source, …}` returns a `CanonicalSnapshot`; same `request_id` = same session |
| Prompt | `prompt.submit` returns `{status:"streaming"\|"queued"\|"steered"\|"redirected"\|"cancelled"}` | returns a durable `AdmissionStatus` receipt keyed by the client's `submission_id` |
| Approvals, single clarify | server-to-client JSON-RPC **requests** `approval` / `clarify`, answered by a response frame | **events** `approval.request` / `clarify.request` with a `prompt_id`, answered by RPC `approval.respond` / `clarify.respond` |
| Edits (title, archive, branch, compress, model, reasoning, cwd, delete) | one method each (`session.title`, `session.archive`, …) | one fenced, idempotent method: `session.mutate` |
| Fences | none | `authority_epoch`, `revision`, `execution_generation` |
| Contract gate read by Desktop | `info.desktop_contract == 8` | `info.desktop_protocol == "hermes-gateway-v1"` |

Which client uses which:

| Client | How the mode is chosen | Evidence |
|---|---|---|
| Desktop, remote URL + token or OAuth | Follows the server: `this.canonical = event.payload?.session_authority === true`, read from `gateway.ready` before any subscriber runs | `apps/desktop/src/api/client.ts:1405-1411` |
| Desktop, local gateway | Canonical from the dial: the URL carries `native_dial=<uuid>` and the ticket travels as a subprotocol | `apps/desktop/src/api/canonical-protocol.ts:12-22`, `client.ts:656-660` |
| Webapp | Canonical: `native_dial=browser` for its own origin. For a *saved* gateway its host relays `/api/relay/<id>/api/ws` and the same `gateway.ready` rule applies | `client.ts:656-660`, `hermes_cli/web_routers/webapp_relay_proxy.py:1-22` |
| TUI, attached with `HERMES_TUI_GATEWAY_URL` | Follows the server: `isCanonical` starts false and is set from `gateway.ready.session_authority === true`; then it calls `runtime.describe` | `apps/shared/src/node/gateway-client.ts` |
| TUI, no env var | Always canonical against the local gateway | same, and `ui-tui/CANONICAL_GATEWAY.md` |
| Official Hermes Mobile app | Closed source (not in this repo). Server-side tests show it sends `client.name = "hermes-mobile"`, `kind = "mobile"`, and that a related client sends `session.create {source:"webui", cols, title}` | `tests/gateway/test_session_presence_handshake.py:31`, `tests/gateway/test_session_create_source_aliases.py:28-33` |

**Decision for the phone server: implement canonical, not legacy.** Current gateways serve canonical, a canonical server gets idempotent submits and proper replay (which a phone that sleeps needs), and the TUI/Desktop follow it automatically. The legacy wire is a compatibility path that Desktop keeps only by stripping keys (`client.ts:130-138`).

**Decision for the phone client: implement both**, selected by `session_authority`. A remote may be an older `hermes serve`, or a Hermes Cloud agent, whose default stays `legacy` (`hermes_cli/web_server_session_relay.py:46-65`).

### 1.2 The WebSocket alone is not enough

The TUI needs only the WebSocket. **Desktop and the Webapp read the session list, the transcript, profiles, config and models over REST** on the same origin. A server that implements only `/api/ws` gives Desktop a connected window with an empty sidebar and chats that open without history. T1 therefore lists HTTP endpoints as well.

---

## 2. Transport and URLs

### 2.1 WebSocket

`ws(s)://host[:port][/basePath]/api/ws?<params>` (`apps/shared/src/websocket-url.ts`; server route `hermes_cli/web_routers/chat_ws.py:669`).

| Query parameter | Meaning |
|---|---|
| `token` | Static session token (token mode) or, on a gated server, a user access token (`hermes_cli/web_server_chat.py:311-359`, `368-372`) |
| `ticket` | Single-use ticket, 30 s TTL (`hermes_cli/dashboard_auth/ws_tickets.py:21,36,52`) |
| `native_dial` | `browser` or a UUID. Client-side marker that forces canonical readiness; the server can ignore it |
| `desktop_login` | Desktop bookkeeping on OAuth remotes; ignore |
| `internal` | Server-process credential; never accept it |

- Desktop token remotes dial exactly `ws(s)://host/prefix/api/ws?token=<urlencoded>` with **no subprotocol** (`apps/desktop/electron/connection-config.ts:102-107`).
- Desktop local dials offer two subprotocols, `hermes-gateway-v1` and `hermes-gateway-ticket.<ticket>`. The server must select **only `hermes-gateway-v1`** in its response and must never echo the ticket (`canonical-protocol.ts:21`, `hermes_cli/web_server_boundary.py:268-293`).
- Other Hermes sockets, not needed for chat: `/api/console`, `/api/pty`, `/api/pub?channel=`, `/api/events?channel=`, `/api/host-terminal`, `/api/audio/speak-stream`, `/api/audio/transcribe-stream`, `/api/display/ws`, `/api/plugins/<id>/…`. Answer the upgrade with HTTP 404.
- Default Webapp/gateway port is **9120** (`apps/docs/content/en/user-guide/mobile.md`). There is no mDNS/Bonjour discovery in the repo: the user pastes a URL. Desktop accepts scheme-less `host:port` (it becomes `http://`), `http://` and `https://`, strips query, hash and trailing slashes, and keeps a path prefix (`connection-config.ts:65-100`).

### 2.2 Framing

- One JSON object per WebSocket **text** frame. No batching (a JSON array is not part of the contract). The client also decodes binary frames as UTF-8. On stdio the same objects are newline-delimited (`tui_gateway/ws.py:3`).
- Maximum frame accepted by Hermes: 384 MiB, because attachments travel as base64 (`webapp_relay_proxy.py`, `_MAX_FRAME`). A phone should set a much smaller limit (recommendation: 40 MiB, enough for a 25 MiB image in base64) and close with 1009.
- Disable per-message compression or use small windows for energy; the reference client does not require any extension.

### 2.3 HTTP

Same origin and base path. Auth header in token mode: `X-Hermes-Session-Token: <token>` (`hermes_cli/web_server.py:244,316-330`); on gated servers `Authorization: Bearer <access_token>` or a session cookie.

- Unauthenticated access to a protected route: **401** JSON `{"detail":"Unauthorized"}`. Public routes: `/api/health`, `/api/status`, `/api/config/defaults`, `/api/config/schema`, `/api/model/info`, `/api/dashboard/themes`, `/api/dashboard/plugins` (`hermes_cli/dashboard_auth/public_paths.py`). For a phone, make only `/api/health` and a reduced `/api/status` public.
- **Every unmatched `/api/*` path must answer `404` with body `{"detail":"No such API endpoint: /api/…"}`** (`hermes_cli/web_server_dashboard.py:322`). Desktop treats exactly that text as "this backend does not have the feature" and hides or degrades it; a bare `{"detail":"Not Found"}`, a 500 or an HTML page is treated as an error (`apps/desktop/src/lib/gateway-rpc.ts:23-59`).
- A handler's own 404 (unknown session) must use a *different* text, for example `{"detail":"Session not found"}`.
- 503 means "busy, keep what you show"; a 500 can blank a list (`hermes_cli/web_routers/sessions.py:447-459`).

### 2.4 Authentication modes a server can advertise

Desktop reads the public `GET /api/status` body (8 s timeout) and decides with one line (`connection-config.ts:1239-1241`): `auth_required` truthy → `oauth`, otherwise → `token`.

**Token mode (recommended for the phone, `auth_required:false`)**: the user pastes the URL and a token into Desktop "Settings > Machines". REST carries `X-Hermes-Session-Token`, the socket carries `?token=`. Compare in constant time. The TUI uses the same token: `HERMES_TUI_GATEWAY_URL='ws://phone:9120/api/ws?token=…' hermes --tui`.

**OAuth/gated mode (`auth_required:true`)**: needed if you want the browser sign-in UX and, as far as the docs show, the official Mobile app ("Hermes detects Nous Portal sign-in automatically and switches **Method** to **Browser**", mobile.md step 5). Endpoints (`hermes_cli/dashboard_auth/routes.py:1-19`):

| Endpoint | Contract |
|---|---|
| `GET /api/auth/providers` | `{"providers":[{"name","display_name","supports_password":bool}]}`; 503 if none (`routes.py:309-326`) |
| `GET /auth/native/authorize?provider&code_challenge&code_challenge_method=S256&redirect_uri=http://127.0.0.1:<port>/cb&state` | RFC 8252 start; 400 on non-S256, missing challenge or non-loopback redirect (`routes.py:409-457`) |
| 302 to `redirect_uri?code=…&state=…` | One-time code |
| `POST /auth/native/token {"code","code_verifier"}` | `{"access_token","refresh_token","token_type":"Bearer","expires_at":<epoch s>,"provider","user_id"}` plus response header `X-Hermes-Login-Id`. **Do not add body keys**: released mobile apps refuse unknown keys (`routes.py:199-212`, `738-757`) |
| `POST /auth/native/refresh {"refresh_token","provider"?}` | same body; 401 `{"error":"session_expired","detail":…}`; 503 when the provider is unreachable (`routes.py:780-817`) |
| `POST /auth/native/logout {"login_id","token","access_token"}` | `{"revoked":bool}` |
| `POST /api/auth/ws-ticket` (Bearer) | `{"ticket":"…","ttl_seconds":30}`; mint one per dial (`routes.py:716-730`) |

`/api/status` then also carries `auth_providers` and `auth_flows` (`["cookie","native_pkce"]` when native PKCE is supported; absent = older machine) (`desktop-native-signin.md`).

**Dart client role**: call `/api/status` first; `auth_required:false` → ask for a token; otherwise run the native PKCE flow with an in-app loopback listener (or a system auth session), store the refresh token in the keychain, and mint a ticket per socket dial. Refresh before `expires_at`; a 401 `session_expired` is terminal and requires a new sign-in.

### 2.5 Upgrade checks and close codes

Hermes validates, in order: credential, Host/Origin, peer IP (`hermes_cli/web_server_boundary.py:296-409`). Closing before accept surfaces as HTTP 403. Origin rules: packaged Electron sends a non-web origin (`file://`, `null`, `app://`), which is trusted; native apps send none; a web origin must match the bound host. **A phone server must accept a missing Origin and non-http origins, and should reject any http(s) Origin that is not its own** (DNS-rebinding and drive-by defence; the token is still required).

| Code | Meaning | Client reaction |
|---|---|---|
| 1000 / 1001 | normal / going away | redial with backoff unless closed locally |
| 1009 | frame too big | redial |
| 1011 | server gave up on this socket: send deadline 30 s, fan-out overflow, dispatch lane stalled 60 s, crash (`tui_gateway/ws.py:95,163,382,417,941`) | redial and replay |
| 1013 | runtime not ready or draining (`gateway/run_api.py:660-668`) | redial with backoff |
| 4400 | bad channel / malformed | do not retry unchanged |
| 4401 | credential missing, invalid or signed out | stop; new token or ticket |
| 4403 | host/origin/profile refused | stop |
| 4404 | no such socket target | stop |
| 4408 | peer not allowed | stop |
| 4409 / 4410 | superseded / expired (terminal sockets) | stop |
| 4513 / 4514 | a relay could not reach / lost the owning gateway (`hermes_cli/web_server_session_relay.py:31-33`) | shown to the user as `code 4513: <reason>`, then redial |

While starting, plain HTTP answers 503 `{"error":"gateway_not_ready","state":"…"}`.

---

## 3. JSON-RPC envelope

```json
{"jsonrpc":"2.0","id":"r7","method":"session.resume","params":{"session_id":"s1"}}      // client request
{"jsonrpc":"2.0","id":"r7","result":{ ... }}                                             // response
{"jsonrpc":"2.0","id":"r7","error":{"code":4001,"message":"not_found","data":{"reason":"not_found"}}}
{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"s1", ...}}  // server event
{"jsonrpc":"2.0","id":"srq-0f3a9c1b2d4e","method":"clarify","params":{"session_id":"s1", ...}} // server request
{"jsonrpc":"2.0","id":"srq-0f3a9c1b2d4e","result":{"answers":{"q1":"Yes"}}}              // client answer, no reply
```

Rules, as implemented by the shared client (`apps/shared/src/json-rpc-channel.ts`) and `tui_gateway/ws.py`:

1. **There is exactly one notification method, `event`.** The real event name is `params.type`. Never send `{"method":"message.delta"}`.
2. Request ids: Desktop sends integers (1, 2, 3…), the shared default is `"r1"`, `"r2"`, heartbeats are `"heartbeat-1"`. **Echo the id with its original JSON type.** Server request ids are strings `srq-<12 hex>` (`tui_gateway/server_requests.py:9,76`) so they never collide.
3. Classification by the client: string `id` + `method` other than `event` → server request; non-null `id` without `method` → response; `error` without id → uncorrelated error, logged; `method == "event"` → event; anything else ignored.
4. A client answers an unknown server request with `-32601`; a window that does not show the session answers `4404` ("not shown", a *decline*, not a settlement).
5. The server answers **every** request exactly once. Some Desktop calls have no deadline (`onboarding.state` uses `NO_DEADLINE`, `apps/desktop/src/store/onboarding-run.ts:306`), so a dropped request can hang a boot step. Responses may be out of order.
6. `params` must be an object. Every request may carry `profile` (string or null); null or omitted means the connection's own profile.
7. Timeouts used by clients: shared default 120 s (`json-rpc-channel.ts:244`); Desktop 30 s, `prompt.submit` 1 800 s, startup calls 60 s (`client.ts:57-67`); connect 15 s (`json-rpc-gateway.ts:94`); approval response 300 s (`:81`).

### 3.1 Error codes

| Code | Meaning | Where |
|---|---|---|
| -32700 | parse error, `id:null` | `tui_gateway/ws.py:1114` |
| -32601 | method not found. **The universal "feature not supported" signal**; canonical adds `data.reason:"unknown_method"` | `gateway/session_controls.py:568-573`, `gateway-rpc.ts:7-21` |
| -32602 | bad params, e.g. unknown model on create with `data {model, provider, suggestions[≤5]}` | programmatic-integration.md |
| -32603 | internal error (handler crash) | `ws.py` |
| 4001 | **canonical refusal**: `message` is the reason token, `data.reason` repeats it, optional `data.field`, `data.detail`, `data.fields[]`, `data.revision`, `data.execution_generation`, `data.admitted` | `session_controls.py:482-592` |
| 5001 | `storage_unavailable` (`data.cause:"disk_full"` possible) | `session_controls.py:592` |
| 4000 | legacy: unknown or malformed params ("out of sync (different versions)") | legacy sidecar |
| 4004, 4009, 4018, 4029, 4030, 4033 | legacy prompt/rewind refusals (4009 = session busy) | programmatic-integration.md |
| 4064 | `profile unavailable` | `tui_gateway/ws_legacy_fallback.py:83-87` |
| 4403 / 4404 / 4500 | client answering a server request: device refused / not this device or not shown / cannot run | `apps/shared/src/user-device.ts`, `json-rpc-channel.ts:113` |

Canonical refusal reasons a server should use verbatim, because Desktop pattern-matches them (`apps/shared/src/session-http-mutations.ts`, `canonical-protocol.ts:337-376`): `permission_denied` (not attached: `field:"subscription"`, `detail:"resume required"`), `not_found`, `session_busy`, `invalid_params`, `revision_conflict`, `stale_generation`, `admission_conflict`, `admission_started`, `runtime_draining`, `runtime_retired`, `profile_mismatch`, `storage_unavailable`, `execution_not_ready`, `unsupported_control`, `queue_held`, `unknown_execution`, `runtime_coordination_required`, `invalid_project`, `session_pinned`, `use_session_mutation_model`.

```json
{"jsonrpc":"2.0","id":12,"error":{"code":4001,"message":"revision_conflict","data":{"reason":"revision_conflict","revision":8,"execution_generation":3}}}
```

---

## 4. Handshake

### 4.1 `gateway.ready` (server, first frame, mandatory)

Desktop holds its connection in `connecting` until this frame arrives; the TUI gives up after 15 s. It is sent immediately after accept, with no session id and no `seq` (`tui_gateway/ws.py:1040-1075`).

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{
  "skin":{"name":"default","colors":{},"branding":{}},
  "skin_etag":"9f2c",
  "change_events":true,
  "heartbeat":true,
  "replay_epoch":"5f0c6f7e0b1e4c0c9f0f2d6a1b3c4d5e",
  "resumed_handshake":true,
  "session_authority":true,
  "reply_surface":true,
  "replay_paging":true}}}
```

See T3 for what each flag switches on in the clients.

### 4.2 What the client sends next

Implemented in `json-rpc-channel.ts:445-470, 740-890`:

1. If the client is Desktop on the *same machine*, `client.capabilities {"desktop_local":true}` is the very first frame. A phone never receives it from a remote Desktop.
2. If `resumed_handshake === true`: **`client.hello`** (10 s budget). Any error, including -32601 or a timeout, falls back on the same socket to step 3.
3. Otherwise `client.capabilities {"server_requests":true}`.
4. Then a separate `client.capabilities {"client":{"name","version","kind"}}`, and, if the server answered `device_bridge:true` and the client offers a device, `client.capabilities {"device":{…}}`.

`client.capabilities` is cumulative: each call only changes the keys it names. Validation: `client.name` 1–64 chars `[a-z0-9._-]`, `version` 1–64 printable ASCII without spaces, `kind` 1–32; malformed → 4001, unknown key → 4000 (`tui_gateway/connection_capabilities.py:36-112`, gateway-local-sessions.md). Known identities: `hermes-desktop`/`desktop`, `hermes-webapp`/`webapp`, `hermes-mobile`/`mobile`, TUI kind `tui`. The phone client should send its own name, for example `{"name":"flutterclaw","version":"2.0.0","kind":"mobile"}`; do not impersonate `hermes-mobile`.

```json
{"jsonrpc":"2.0","id":1,"method":"client.hello","params":{"capabilities":{"server_requests":true}}}
{"jsonrpc":"2.0","id":1,"result":{
  "capabilities_result":{"server_requests":["approval","clarify","secret","sudo"],"declines_not_shown":true,
     "canonical_clarify_batch":true,"client_activity":false,"client_activity_connection":false,
     "project_sessions_paging":false,"device_bridge":false},
  "skin_etag":"9f2c","per_session_replay":[],"open_requests":[]}}
```

`ClientCapabilitiesResult.server_requests` lists the server-request methods this backend **may** send (`connection_capabilities.py:112`). Advertise only what you really emit.

### 4.3 `client.hello` on reconnect

```json
{"jsonrpc":"2.0","id":1,"method":"client.hello","params":{
  "capabilities":{"server_requests":true},
  "replay_epoch":"5f0c…","watermarks":{"s1":418,"s2":90},
  "session_epochs":{"s1":"77aa…"},"session_profiles":{"s1":"default"},
  "replay_budget_bytes":65536}}
```

- `watermarks`: session id → last `seq` dispatched. **At most 256 entries** per map (`gateway/session_hello.py:142`, `json-rpc-gateway.ts:200`), on-screen session first, and the byte budget is spent in that order (`session_hello.py:113-131`).
- `per_session_replay[]` holds one entry per watermark: the `session.events.since` result plus `session_id` and `error: null | "not_found" | "permission_denied" | "profile_mismatch" | "invalid_params"` (`session_hello.py:150-188`). A bad session never fails the whole call.
- `open_requests[]`: server requests still waiting on the listed sessions.
- The client sends watermarks in the fold only when a *previous* connection to the same URL advertised `resumed_handshake`; otherwise it fans out one `session.events.since` per held session as soon as the socket opens (`json-rpc-gateway.ts:714,823-900`). **A server must implement both.**

---

## 5. Liveness

| Mechanism | Rule |
|---|---|
| `gateway.ping` | If `gateway.ready.heartbeat === true` the client sends `{"id":"heartbeat-N","method":"gateway.ping","params":{}}` every 15 s. Reply at once from the socket reader, never behind a turn: `{"jsonrpc":"2.0","result":{"ok":true},"id":"heartbeat-N"}` (`ws.py:1117-1121`) |
| Deadline | Any inbound frame counts as life. After 45 s of silence the client closes and redials. At most 8 pings outstanding. A timer that fires late (laptop or phone slept) gets one grace probe instead of an immediate close |
| Stall probe | When Desktop believes a session is working and nothing arrives, it probes with a 5 s timeout, retries after 3 s, and closes on the second failure (`gateway-liveness-policy.ts:45,66`). `-32601` counts as alive |
| `ping` | Application-level method, `{} → {"pong":true}` (`session_controls.py:781`), used by secondary-connection probes |
| Server side | TCP keepalive 30/10/3, send deadline 30 s (`ws.py:95,460-463`) |

**Energy.** The heartbeat is opt-in by the *server*. With `heartbeat:false` Desktop never sends `gateway.ping`; death is then detected by TCP and by the stall probe only. A 15 s ping keeps a cellular radio in its connected state. Recommended policy for the phone as **server**: `heartbeat:true` on Wi-Fi/charging, and `heartbeat:false` for connections accepted in battery saver (the flag is per connection and is read at each `gateway.ready`). For the phone as **client**: ping only while a turn is running or the chat is on screen; when backgrounded, close the socket cleanly and rely on replay. Never hold an idle socket with a wake lock.

---

## 6. Events, sequence numbers and replay

### 6.1 Event frame

```json
{"jsonrpc":"2.0","method":"event","params":{
  "type":"message.delta","session_id":"s1","payload":{"text":"Hel","turn_id":"a1…","segment":0,"offset":0},
  "replay_epoch":"77aa…","seq":419,
  "authority_epoch":4,"execution_generation":3,"admission_id":"adm-91"}}
```

- `seq` is per session, starts at 1, increments by 1 for every published event of that session, and is assigned under the same lock that writes the frame (`gateway/session_events.py:217-262`, `tui_gateway/event_replay.py:107-127`). Session-less events (`gateway.ready`, `sessions.changed`, `skin.changed`, …) have **no `seq`** and are never replayed.
- `replay_epoch` identifies the numbering. Hermes keeps it in memory, one UUID hex per session stream; it changes when the process restarts or the ring is evicted (`session_events.py:77,165-170,226-229`). If a phone persists its counter it may keep the epoch across restarts, but only if it never reuses a `seq`.
- `authority_epoch`, `execution_generation` and `admission_id` are stamped on frames of a claimed turn. Desktop **drops any frame whose `execution_generation` is lower than the highest it has seen** (`canonical-protocol.ts:711-716`).

### 6.2 `session.events.since`

Request `{session_id, profile?, last_sequence (or last_seen), replay_epoch?, max_bytes?}`. Result:

```json
{"events":[{"type":"message.delta","session_id":"s1","payload":{…},"replay_epoch":"77aa…","seq":419}],
 "latest_seq":431,"last_sequence":431,"epoch":"77aa…","replay_epoch":"77aa…",
 "truncated":false,"snapshot_required":false,"count":1,"more":false,"open_requests":[]}
```

| Case | Server must answer | Client does |
|---|---|---|
| Same epoch, gap fully in the ring | events with `seq` greater than the watermark, in order | dispatches those with `seq` > cursor |
| Older events evicted | `truncated:true` | jumps to `latest_seq`, emits a local `session.replay_gap`, re-resumes the visible session |
| Epoch unknown or different | `snapshot_required:true`, `events:[]` | re-resumes (`session.resume`) |
| Window larger than 256 KiB and the caller sent `max_bytes` | `snapshot_required:true` (`session_events.py:64,276-310`) | same |
| Page larger than `max_bytes` | first page, `more:true` | asks again from the last `seq` it received, with `max_bytes: 262144` |

Client budgets: first page 64 KiB, next pages 256 KiB, 10 s per request (`json-rpc-gateway.ts:86-90`). Frames that arrive live while a replay is in flight are parked and flushed in `seq` order afterwards; a client must do the same.

### 6.3 Ring sizes and coalescing

Hermes: 512 entries and 4 MiB per session, 64 sessions, 64 MiB per process (`event_replay.py:37-43`). For a phone use 512 entries / 1 MiB per session and 8 MiB total. Consecutive `message.delta` / `reasoning.delta` frames of the same `turn_id` + `segment` are merged into one ring entry whose `seq` is the last chunk's and whose `offset` is the first chunk's; `thinking.delta` is never merged because it *replaces* a status line. Live token frames are batched at 33 ms with the first one sent immediately and any other frame flushing the batch (`ws.py:199`). On a phone, 50 to 100 ms batching costs nothing visible and saves radio and CPU.

### 6.4 Subscription gap closure

`session.resume` must subscribe **atomically** with the snapshot: the snapshot's `last_sequence` is the last event it already contains, and every later event is delivered. When the same connection reconnects with a watermark, Hermes first writes the missing frames and then the resume answer (`session_events.py:260-270`). Clients drop frames whose epoch matches and whose `seq` ≤ `last_sequence`.

### 6.5 Reconnect backoff (client)

Full jitter: `random(0, min(15000, 300 * 2^attempt))` ms; the attempt counter resets only after the socket has stayed open for 5 s (`apps/shared/src/reconnect-backoff.ts:27-57`). The TUI uses 1 s base, 30 s cap, no jitter. On mobile add: do not redial while the OS reports no network, redial immediately on a network-available callback or app foreground.

---

## 7. Session lifecycle (canonical)

### 7.1 `runtime.describe`

`{profile?} → {instance_id, profile_id, authority_epoch, capabilities[], session_create{sources[], parameters[]}, skin?}` (`gateway/session_controls.py:788-797`).

The TUI calls it straight after `gateway.ready` when canonical; failure = `start_timeout` and a reconnect loop. It then refuses locally to create a session if `session_create.sources` lacks its source (`tui`) or `session_create.parameters` lacks a key it wants to send. Advertise the complete list, taken from `gateway/session_policy.py:15-20,115-119` plus `title`:

- `sources`: Hermes advertises `acp, cli, gui, oneshot, tool, tui`. `session.create` also accepts `desktop` and `webui` as aliases of `gui` (`session_policy.py:119`); shipped mobile clients send `webui`, so accept both.
- `parameters`: every key of `CanonicalCreateParams` in Appendix A except `profile`, `request_id`, `source`.
- `authority_epoch`: integer, incremented at each server process start that takes ownership. Persist and increment it on the phone.

### 7.2 `session.create`

```json
{"jsonrpc":"2.0","id":5,"method":"session.create","params":{"request_id":"7b8e…","source":"gui","title":"Trip plan","model":"anthropic/claude-sonnet-4.6","provider":"openrouter","reasoning":"medium"}}
```

- `request_id` is **required in effect**: non-empty string ≤ 256 chars. The session id is derived from (profile, principal, request_id) (`gateway/session_local.py`, `stage_local_session`). Exact retry → same session. Same id with different parameters → `invalid_params`, `data.field:"request_id"`.
- Unknown field → 4001 `invalid_params` with `data.fields:["…"]`. Hermes really does refuse `reasoning_effort` and `fast` here (`tests/gateway/test_session_create_source_aliases.py:28-39`). A phone should be **lenient on input** (ignore unknown keys, map `reasoning_effort`→`reasoning`, `fast:true`→`service_tier:"priority"`): that only widens compatibility.
- `cols` is accepted and ignored.
- Unknown model or provider → `-32602` with `data {model, provider, suggestions}`.
- Result: `CanonicalSnapshot`, and the connection is now **attached** (subscribed). `session.info` is published for other viewers, plus the session-less `sessions.changed`.
- Desktop always sends `source:"gui"` and a UUID `request_id`; it calls `session.create` lazily, on first send (`canonical-protocol.ts:597-625`).
- The TUI may send `config.set {key:"verbose", …}` immediately after create; a refusal is reported as a failed create. Accept it.

### 7.3 `session.resume` (attach + snapshot)

One of `session_id`, `title`, or `latest:"cli"|"tui"`. Aliases a phone must handle: an ID of an ended or compressed segment resolves to the live tip; the reply names the resolved id in `session_id` and `stored_session_id` (`session_controls.py:912-1030`).

- `omit_messages:true` → `messages:[]`, `messages_omitted:true`; `message_count` still true. Desktop uses this and pages history over REST.
- `display_projection:true` (TUI) → also `display_messages`.
- `source:"desktop"` without `omit_messages` → messages carry `display_content`/`display_kind`.
- Opening an ended chat is read-only: it does not reopen it. The first admitted turn does.
- The snapshot carries everything a client needs to paint mid-turn: `running`, `turn_started_at` (epoch s), `execution_generation`, `pending[]` (queued and started admissions), `prompts[]` (open approvals and clarifies), `open_requests[]` (open server requests), `todo_state`, `info`, `last_sequence`, `replay_epoch`.
- `subscription_id` must be used in `session.detach`.

Attach is required before `prompt.*`, `approval.respond`, `clarify.respond`, `session.interrupt/steer/redirect`, `file.attach`, `image.attach_bytes`. Otherwise the server refuses 4001 `permission_denied`, `data {"reason":"permission_denied","field":"subscription","detail":"resume required"}`; Desktop recovers from precisely this answer by issuing `session.resume {session_id, defer_history:true, omit_messages:true}` and retrying (`canonical-protocol.ts:87-104,1252-1300`).

### 7.4 Listing

- `session.list {scope:"live"|"stored" = "live", limit 1..200 = 200, query?, cursor?, workspace?, picker, include_hidden, title?}` → `{sessions[], scope, next_cursor?}`. Newest first. The TUI picker uses `scope:"stored"`.
- `session.active_list {current_session_id?}` → every live session with `status: idle|starting|waiting|working|streaming|resuming`. **This one must be truthful and complete**: Desktop treats a session that is missing from a well-formed list, or `idle`, as "turn ended" and settles the bubble (`apps/desktop/src/store/session-states.ts:370-417`). If you cannot answer, return an error, never a partial list. Mapping used by Hermes (`gateway/session_active_list.py`): running + open request → `waiting`; running → `working`; queued only → `starting`; else `idle`. `id` and `session_key` are both the session id.
- `session.most_recent` → `{session_id|null, …}` (TUI boot, legacy-served).

### 7.5 `session.detach`

`{session_id, subscription_id, end_reason?, reset_to_session_id?} → {session_id, subscription_id, detached:bool}`. `end_reason` matches `^[a-z][a-z_]{0,31}$`; a stale `subscription_id` returns `detached:false`, not an error (`session_controls.py:134,1044-1060`). Detach never stops the turn. A closed socket detaches everything implicitly; turns continue.

### 7.6 `session.mutate`: all edits

Envelope `{session_id, request_id, expected_revision, operation, payload, expected_generation?}`; nothing else is accepted. Processing order (`persistence/sqlite/authority/_mutation.py`):

1. Same principal + session + `request_id` seen before: identical payload → replay the stored receipt; different payload → conflict.
2. `not_found` → 3. `revision_conflict` (current value in `data.revision`) → 4. `stale_generation` → 5. `session_busy` if a turn runs and the operation needs an idle session.

| `operation` | `payload` | Receipt adds |
|---|---|---|
| `rename` | `{title, voice_chat?:true}` | `title` |
| `archive` | `{archived:bool}` | |
| `sidebar` | any non-empty subset of `{title, archived, hidden, pinned, unread, project_membership:{state:"assigned",project_id}\|{state:"detached"}\|{state:"auto"}}` | same keys |
| `delete` | `{keep_pinned?:bool}` | `deleted_ids[]` |
| `branch` | `{title?, through_message_id?:int>0}` | `branched_session_id, copied_messages` |
| `rewind` | `{target_message_id:int>0, preserve_compaction_handoff?}` (must be an active **user** row) | `rewound_count, target_message, new_head_id, replacement_message_id`; generation + 1 |
| `compress` | `{focus?, preview?, partial?, keep_last? (≥1, only with partial)}` | `target_session_id, previous_target_session_id, execution_generation, message_count, summary` |
| `reset` | `{}` | `target_session_id, previous_target_session_id, execution_generation` |
| `model` | `{model, provider?, reasoning?, confirm?}` | `model, provider`; or `{status:"confirmation_required", confirm, confirm_message}`; or `{status:"deferred"}` |
| `reasoning` | `{effort: string\|null}` | `effort` |
| `workspace` | `{cwd}` | `cwd` |
| `edit_policy` | `{policy:"ask"\|"workspace_session"\|"session"}` | |
| `editor_mcp`, `import` | editor integration; bulk import | not needed |

Payload grammar: `persistence/authority/runtime.py:350-455`. `delete, rewind, reset, branch, model, compress` **require** `expected_generation`, otherwise `invalid_params` (`persistence/authority/runtime.py:78`, `_mutation.py:56`). `effort` accepts `none|false|disabled|minimal|low|medium|high|xhigh|max|ultra|persistent` or null for the default (`runtime.py:75-90`).

```json
{"jsonrpc":"2.0","id":21,"method":"session.mutate","params":{"session_id":"s1","request_id":"e1f2…","expected_revision":8,"expected_generation":3,"operation":"rename","payload":{"title":"Lisbon trip"}}}
{"jsonrpc":"2.0","id":21,"result":{"session_id":"s1","revision":9,"execution_generation":3,"operation":"rename","title":"Lisbon trip"}}
```

Every applied mutation publishes `session.updated` with the receipt as payload; `model`, `reasoning`, `workspace` and `edit_policy` also publish `session.info`. Clients hold the CAS pair from `session.info.revision` / `session.updated.revision` and the snapshot. `status` of `preview`, `noop` or `confirmation_required` means nothing was written. After `compress` Desktop immediately calls `session.resume` again (`canonical-protocol.ts:900-905`).

**What clients call**: Desktop's internal names `session.title`, `session.archive`, `session.branch`, … are translated to `session.mutate` before the wire in canonical mode (`canonical-protocol.ts:232-272,505-560`). The real gateway answers `-32601` to all sixteen legacy edit names; do the same.

---

## 8. Turns

### 8.1 `prompt.submit`

```json
{"jsonrpc":"2.0","id":31,"method":"prompt.submit","params":{"session_id":"s1","submission_id":"c0de…","text":"Read notes.md and summarise it"}}
{"jsonrpc":"2.0","id":31,"result":{"admission_id":"adm-91","ref":{"profile_id":"default","session_id":"s1"},"sequence":91,"status":"queued","outcome":null,"authority_epoch":4,"execution_generation":null}}
```

- One of `submission_id` / `input_id` (the same thing; the TUI sends `input_id`) is mandatory. It is the idempotency key: persist it with the outgoing message and reuse it on every retry. The same id with different content → `admission_conflict`.
- The receipt is returned as soon as the prompt is durably stored, **not** at the end of the turn. Desktop throws "Canonical admission receipt destination mismatch" unless `ref.session_id` equals the requested session and `admission_id` is a string (`canonical-protocol.ts:747-895`).
- `status`: `queued | started | unknown | terminal`. `outcome` once terminal: `completed | failed | interrupted | cancelled | …`.
- One FIFO per session. A prompt sent while a turn runs is queued, not refused.
- `attachments:[{path, mime}]` refer to paths returned by `image.attach_bytes` / `file.attach`; without the key, files staged on this connection are consumed (`session_controls.py:1200-1235`).
- `interrupt_admission_id`: "send now": interrupt that running admission and run this next. `queued:true` forces plain queueing. The two are mutually exclusive.
- `display_kind:"hidden"`, `model_override`, `voice_*`, `reply_to`, `turn_author`, `api_text`, `unattended`, `finite`: accept and ignore if unsupported.
- `{"voice_stopped": true}` is the other legal result; only when voice chat is on. Do not return it.
- Persisted retry semantics: `prompt.receipt {session_id, admission_id}` returns the same `AdmissionStatus` later, plus `result`/`usage`.

### 8.2 Event sequence of one turn

Order on the wire, all with `session_id`, `seq`, `replay_epoch`, `authority_epoch`, and from the claim on `execution_generation` + `admission_id`:

| # | Event | Payload | Notes |
|---|---|---|---|
| 1 | `session.info` | `{stored_session_id, pending[], authority_epoch, queue_held, desktop_protocol, running, turn_started_at, execution_generation, revision}` | published on submit (row queued), claim, cancel, settle (`gateway/session_authority.py:604-642`). `execution_generation` + 1 at claim |
| 2 | `message.start` | `{turn_id, user_submission_id?, user_text?, user_attachment_refs?, user_prompt_deferred?}` | other viewers paint the user's prompt from here |
| 3 | `status.update` | `{kind, text}` | optional: retries, waiting, compacting |
| 4 | `thinking.delta` | `{text}` | a *replacement* status line, not appended text |
| 5 | `reasoning.delta` | `{text}` | append; only if the session shows reasoning |
| 6 | `reasoning.available` | `{text}` | full reasoning block, for providers that do not stream it |
| 7 | `message.delta` | `{text, turn_id, segment, offset}` | append at `offset` **in UTF-16 code units** (Dart `String.length` matches) |
| 8 | `message.interim` | `{text, already_streamed, turn_id, segment}` | seals the text shown before a tool call. The next delta has `segment + 1`, `offset 0`. A phone server should always use this form |
| 9 | `message.delta` | `{text:null}` | alternative boundary: closes an open bubble, sent **only** when text was streamed and no `message.interim` sealed it (`gateway/run_turn_runner.py:512-518`). Clients must accept it; it carries no `segment` stamp |
| 10 | `tool.generating` | `{name}` | the model is writing the call |
| 11 | `tool.start` | `{tool_id, name, context, tool_call_id, tool_name, args, labels?}` | `context` = preview ≤ 80 chars; `args` ≤ 64 KiB |
| 12 | `approval.request` | see 9.1 | turn blocks |
| 13 | `tool.progress` | `{tool_id, name, progress, total?, percent?, message?}` | optional; throttle |
| 14 | `tool.complete` | start fields + `{is_error, result, result_text?, duration_s, summary, inline_diff?, todos?, revision?}` | `result` ≤ 64 KiB, truncated objects carry `"truncated":true` |
| 15 | `todo.updated` | `{todos, revision}` | after the todo tool |
| | steps 4–15 repeat per model call | | |
| 16 | `session.usage` | `{usage}` | context meter |
| 17 | `message.complete` | `{text, content, admission_id, outcome, status, reasoning?, usage?, error_surface?, warning?, failure_reason?, response_previewed?, response_reused?, persisted_turn?}` | exactly one per turn, always, also on failure or Stop |
| 18 | `session.info` | as 1, `running:false` | **after** the completion; then the next queued admission is claimed (goto 1) |

Sources: `gateway/run_turn_progress.py:118-145,1108-1150`, `gateway/run_turn_runner.py:480-545`, `tui_gateway/stream_segments.py`, `gateway/session_settlement_recovery.py:69-148,335-345`.

`status` in `message.complete` is `complete | interrupted | error`; `outcome` is `completed | cancelled | failed`. On failure (`status:"error"`) send: `error` = the human message (Desktop falls back to `text` when it is absent); `text` = whatever was streamed, with `partial:true`, or the message itself without `partial`; `error_surface` = `{layer, code, retryable, provider?, model?, resets_at?}`, which carries **no message text**: `layer` is one of `provider | endpoint | streaming | auth | billing | gateway | disk` and picks the card (`agent/error_surface.py:25-50`; Desktop reader `gateway-event/message-stream.ts:93-110`); `code` is the reason, for example `auth`, `billing`, `rate_limit`, `stream_drop`, `context_overflow`, `unknown`. Do not send a separate `error` event in canonical mode. `persisted_turn {row_ids, complete, user_row_id?, final_assistant_row_id?, submission_id}` lets the client bind the streamed bubble to stored rows; send it, otherwise Desktop can paint the reply twice when its history read races the stream.

Example, one tool turn (common stamps omitted after the first frame):

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"session.info","session_id":"s1","seq":101,"replay_epoch":"77aa","authority_epoch":4,"payload":{"stored_session_id":"s1","pending":[{"admission_id":"adm-91","ref":{"profile_id":"default","session_id":"s1"},"sequence":91,"status":"started","outcome":null,"authority_epoch":4,"execution_generation":3,"input_id":"c0de","text":"Read notes.md and summarise it"}],"authority_epoch":4,"queue_held":false,"desktop_protocol":"hermes-gateway-v1","running":true,"turn_started_at":1798300800.12,"execution_generation":3,"revision":8}}}
{"…":"…","params":{"type":"message.start","session_id":"s1","seq":102,"execution_generation":3,"admission_id":"adm-91","payload":{"turn_id":"a1b2","user_submission_id":"c0de","user_text":"Read notes.md and summarise it"}}}
{"params":{"type":"message.delta","seq":103,"payload":{"text":"Reading the file","turn_id":"a1b2","segment":0,"offset":0}}}
{"params":{"type":"message.interim","seq":104,"payload":{"text":"Reading the file","already_streamed":true,"turn_id":"a1b2","segment":0}}}
{"params":{"type":"tool.start","seq":105,"payload":{"tool_id":"call_1","tool_call_id":"call_1","name":"read_file","tool_name":"read_file","context":"notes.md","args":{"path":"notes.md"}}}}
{"params":{"type":"tool.complete","seq":106,"payload":{"tool_id":"call_1","tool_call_id":"call_1","name":"read_file","tool_name":"read_file","context":"notes.md","args":{"path":"notes.md"},"is_error":false,"result":"# Notes…","duration_s":0.04,"summary":"Read 12 lines"}}}
{"params":{"type":"message.delta","seq":107,"payload":{"text":"The notes say…","turn_id":"a1b2","segment":1,"offset":0}}}
{"params":{"type":"message.complete","seq":108,"payload":{"text":"The notes say…","content":"The notes say…","admission_id":"adm-91","outcome":"completed","status":"complete","usage":{"model":"claude-sonnet-4.6","input":1200,"output":80,"total":1280,"context_used":1280,"context_max":200000,"context_percent":1},"persisted_turn":{"row_ids":[501,502,503,504],"complete":true,"user_row_id":501,"final_assistant_row_id":504,"submission_id":"c0de"}}}}
{"params":{"type":"session.info","seq":109,"payload":{"stored_session_id":"s1","pending":[],"running":false,"turn_started_at":null,"queue_held":false,"desktop_protocol":"hermes-gateway-v1","authority_epoch":4,"execution_generation":3,"revision":8}}}
```

On completion also send the session-less `sessions.changed` so other windows refresh their lists, and `session.title {session_id, title}` when an automatic title is generated.

### 8.3 Stop, steer, redirect

| Method | Params | Result | Semantics |
|---|---|---|---|
| `session.interrupt` | `{session_id, execution_generation, hold_queue?}` | `CanonicalSessionHandle` + `hold_stored?` | Stops the turn of that generation. Older generation → `stale_generation`. `hold_queue:true` (the Stop button) also parks queued prompts: `queue_held:true` until the user sends something or calls `prompt.resume_queue` (`session_controls.py:1333-1381`). The turn ends with a normal `message.complete status:"interrupted"` |
| `session.steer` | `{session_id, execution_generation, text, attachments?, voice_aside?}` | `{status:"queued"\|"rejected", text, execution_generation, authority_epoch, delivered?:false, submission_id?}` | Adds a user note at the next tool boundary |
| `session.redirect` | same, no attachments | `status:"redirected"\|"rejected"` | Cuts the current model call and continues with the correction |

If a phone cannot steer, answer `status:"rejected", delivered:false`: Desktop then queues the text as the next prompt (`gateway/session_busy_controls.py:330-411`). That is an honest and complete fallback.

### 8.4 Queue

`prompt.cancel {session_id, admission_id | input_id | admission_ids | input_ids}`; a started admission → `admission_started`. `prompt.replace_queued`, `prompt.steer_queued`, `prompt.resume_queue`, `prompt.resolve_unknown` (after a crash an admission whose effect cannot be proven is `unknown`; the user resolves it), `prompt.recheck_detached_hold`. `pending[].controls` advertises which of `steer` / `replace` the client may offer on a row; omit it if you do not implement them.

**Crash rule for the phone**: the OS can kill the process mid-turn. On restart, increment `authority_epoch`, settle any `started` admission as `outcome:"interrupted"` (or `unknown` when a non-idempotent tool may have run), publish the state, and keep `queued` ones. Never silently re-run a started turn.

---

## 9. Things the server asks the user

### 9.1 Approvals and single clarifies: events + RPC (canonical)

```json
{"params":{"type":"approval.request","session_id":"s1","seq":120,"execution_generation":3,"payload":{
  "kind":"approval","prompt_id":"apr-7","execution_generation":3,"command":"rm -rf build","description":"Delete a directory",
  "choices":["once","deny","session","always"],"approval_kind":"command","timeout_s":300,"created_at":1798300900,"deadline_at":1798301200}}}
{"jsonrpc":"2.0","id":40,"method":"approval.received","params":{"session_id":"s1","request_id":"apr-7"}}
{"jsonrpc":"2.0","id":41,"method":"approval.respond","params":{"session_id":"s1","execution_generation":3,"prompt_id":"apr-7","choice":"once"}}
{"jsonrpc":"2.0","id":41,"result":{"status":"resolved","prompt_id":"apr-7"}}
{"params":{"type":"approval.settled","session_id":"s1","seq":121,"payload":{"prompt_id":"apr-7","execution_generation":3}}}
```

- `choice` must be one of the `choices` offered. `choices` always contains `once` and `deny`; `session` and `always` are optional (`gateway/session_pending_controls.py:47-91`).
- Second answer, or an answer after the timeout → `{"status":"already_resolved"}`, not an error (`:131-172`).
- Always publish `*.settled` to every viewer, whatever settled it (another device, timeout, Stop).
- `clarify.request {kind:"clarify", prompt_id, execution_generation, question, choices[], multi_select, timeout_s?, …}` → `clarify.respond {session_id, execution_generation, prompt_id, answer:string}`; an empty `answer` means "skip".
- Open prompts are also in `CanonicalSnapshot.prompts[]`.

### 9.2 Server-to-client requests

Id `srq-<12 hex>`; default timeout 120 s (`tui_gateway/server_requests.py:76,253`). Sent to **every** attached connection whose `client.hello`/`client.capabilities` had `server_requests:true`. First answer wins. Rules:

- Answer: `{"id":"srq-…","result":{…}}`. The server never replies to it.
- Decline: `{"id":"srq-…","error":{"code":4404 | -32601,…}}`. The request fails only once every connected client declined (`:283-323`).
- Settled elsewhere, timed out or interrupted: event `request.cancel {id, method, reason:"resolved"|"timeout"|"interrupted"}` (`:180`). Close the dialog.
- Survives a reconnect: `open_requests:[{id, method, params}]` appears in `client.hello`, `session.events.since` and `session.resume` results, and the shared client re-delivers them automatically; de-duplicate by id.

| Method | Params → result | Phone server |
|---|---|---|
| `clarify` (batch) | `{session_id, questions:[{qid, question, choices?, multi_select}], answers?, owner?}` → `{answers:{qid:string}, outcome:"submitted"\|"timed_out"\|"cancelled"}` | emit if the agent asks several questions at once; `clarify.lock {request_id, question_id, answer}` locks one answer early |
| `sudo` | `{session_id, command}` → `{value}` | no |
| `secret` | `{session_id, env_var, prompt, metadata?}` → `{value}` | optional: missing API key |
| `vault.*`, `display.install.sudo`, `setup_beat`, `theme.*`, `tour`, `terminal.read`, `window.read`, `preview.*`, `plugin.request` | Desktop UI | no: do not list them in `capabilities_result.server_requests` |
| `device.*` | see section 13 | only when acting for a connected client's computer |
| `approval` | `{session_id, request_id, command, description, choices[]…}` → `{choice, all?, reason?, include?}` | legacy wire only |

**Dart client**: on a *legacy* gateway approvals and all clarifies arrive as `approval` / `clarify` requests, so implement both forms behind one interface.

---

## 10. Config, models, commands and the other families

- **`config.get {key, session_id?, profile?}`**: keys that clients read at boot: `full` (TUI: whole display config; answer `{"config":{"display":{},"voice":{}}}`), `mtime` (`{"mtime": <float>}`, polled), `busy`, `skin`, `verbose`, `details_mode`. Session-scoped keys answer `{key, value, scope:"session"}`: `busy` (`interrupt|steer|queue`), `verbose` (`off|new|all|verbose`), `show_reasoning` (`"1"|"0"`), `yolo` (`"1"|"0"`), `service_tier` (`gateway/session_busy_controls.py`).
- **`config.set {key, value, session_id?, scope?}`** → `{key, value, warning?, confirm_required?…}`. Desktop canonical mode sends only `busy, verbose, yolo, model, reasoning, fast, daybreak, personality, approvals.mode, voice.voice_chat_mode, display.message_reactions, display.in_app_tips, display.in_app_tours` (`canonical-protocol.ts:199-203`). `key:"model"` with a `session_id` → refuse with reason `use_session_mutation_model`; the client uses `session.mutate`.
- **`model.options`** (RPC, TUI) and `GET /api/model/options` (Desktop) return the same body: `{providers:[{slug, name, models:[…], is_current, authenticated, capabilities}], model, provider}`. Return only configured providers unless `include_unconfigured`.
- **`setup.status`** → `{provider_configured:true, ready:true}` and **`setup.runtime_check`** → `{ok:true, provider, model, source}`. Both must succeed or Desktop opens its onboarding (`apps/desktop/src/lib/runtime-readiness.ts:100-175`).
- **Slash commands**: `commands.catalog` → `{pairs:[["/new","Start a chat"]], categories:[{name, pairs}], canon:{alias:command}, sub:{}, skill_count:0, warning:""}`. `slash.exec {session_id, command}` → `{output}`, or `{type:"send", message}` when the command expands into a prompt, or `{type:"skill", …}`. `command.dispatch {name, arg}` for alias/plugin/skill commands. `complete.slash {text}` and `complete.path {word}` → `{items:[{text, display, meta}]}`. For an unknown command return `{output:"Unknown command: /x"}`, not an RPC error. Implement on the phone: `/new /help /model /reasoning /compress /title /undo /usage /status /stop /skills /tools /yolo`.
- **Skills, cron, memory, tools, MCP**: Desktop reads and writes them over **REST** (`/api/skills`, `/api/cron/jobs`, `/api/memory`, `/api/tools/toolsets`, `/api/mcp/servers`), the TUI over `skills.manage`, `cron.manage`, `tools.show`, `toolsets.list`. Each page shows its own unavailable state when the route is missing. Implement cron, skills and toolsets (P1): the phone really has them.
- **Profiles** = isolated agents. FlutterClaw agents map one to one to Hermes profiles. Minimum: one profile named `default` with `is_default:true`. `profiles.list` and `/api/profiles` must agree. If several agents are exposed, honour `profile` on every request and in `profile_id`; an unknown profile → `profile_mismatch`.
- **Groups, bot relay, inbox, kanban, connectors, billing, pets, wake words, vault, displays**: hosted or Desktop features; `-32601` (T2).

---

## 11. REST surface

General rules: JSON, `X-Hermes-Session-Token`, `?profile=` accepted on every read, epoch **seconds** (floats) for times, `ETag`/`304` honoured on the sidebar route.

### 11.1 Required for Desktop/Webapp

**`GET /api/health`** (public) → `{"ok":true,"version":"0.23.0","displayVersion":"…","commit":"…","auth_required":false}` (`hermes_cli/web_routers/status.py:161-172`).

**`GET /api/status`** (public) → at least:

```json
{"version":"0.23.0","release_date":"2026-12-20","auth_required":false,"auth_providers":[],"config_version":1,"latest_config_version":1,
 "config_path":"","env_path":"","hermes_home":"","gateway_running":true,"gateway_state":"running","gateway_pid":null,
 "gateway_exit_reason":null,"gateway_health_url":null,"gateway_updated_at":null,"gateway_platforms":{},
 "active_sessions":0,"active_agents":0,"gateway_busy":false,"install_id":"<stable uuid>","profiles":["default"],"overall":"ok"}
```

`install_id` must be stable per install and unique per phone: Desktop collapses two saved connections with the same value into one. `version` is shown to the user and used in update prompts, so send a version you really track. Shape: `StatusResponse`, `apps/desktop/src/types/hermes.ts:1554`.

**`GET /api/profiles/sessions/sidebar`** `?recents_profile&recents_limit&recents_exclude&cron_limit&messaging_limit&messaging_exclude` →

```json
{"recents":{"sessions":[…SessionInfo],"profiles_truncated":{"default":false},"profiles_usage":{"default":{"tokens":0,"cost_usd":0,"sessions":0}}},
 "cron":{"sessions":[]},"messaging":{"sessions":[],"total":0},"errors":[],"storage":{}}
```

A slice whose read failed must *omit* `sessions`; an empty array means "really none" and clears the sidebar (`hermes_cli/web_routers/profiles.py:988`). A 404 with the "No such API endpoint" text makes the client fall back to three calls of `GET /api/profiles/sessions?limit&offset&min_messages&archived&order&source&exclude_sources&profile` → `{sessions,total,limit,offset,profile_totals?}` (`apps/desktop/src/api/sessions.ts:372-420`). Implement both; they share a query.

**`SessionInfo`** required fields: `id, title|null, preview|null, source, model|null, started_at, ended_at|null, last_active, is_active, message_count, tool_call_count, input_tokens, output_tokens`. Useful optional: `profile, is_default_profile, cwd, project_id, pinned, unread, archived, hidden, parent_session_id, _lineage_root_id, title_source` (`types/hermes.ts:668-820`). `source` for phone chats: `gui`, `tui`, `telegram`, `whatsapp`, `cron`, …; the messaging slice is chosen by it.

**`GET /api/sessions/{id}`** → `SessionInfo` (404 `{"detail":"Session not found"}`).

**`GET /api/sessions/{id}/messages`** `?limit(≤500)&offset&order=oldest|latest&include_compacted&inline_images&tool_preview_chars&before_cursor&profile` → `{session_id, profile, messages[], pagination:{limit, offset, order, returned, has_more?, next_cursor?}}` (`sessions.py:1095`). No `limit` = the latest 500. Messages are always in chronological order. `SessionMessage`: `{id|row_id:int, role:"user"|"assistant"|"tool"|"system", content, tool_calls?, tool_call_id?, tool_name?, reasoning?, display_kind?, display_content?, display_metadata?, timestamp, active?, compacted?, content_truncated?}` (`types/hermes.ts:827-900`). `tool_calls` uses the OpenAI shape `[{id, type:"function", function:{name, arguments:"<json string>"}}]`; a tool row links back with `tool_call_id`. `id` must be the same integer as `row_id` / `persisted_turn.row_ids`. Also `GET …/messages/{message_id}` → `{message}` when a row was truncated.

**`GET /api/sessions/{id}/mutation-snapshot`** → `{session_id, exists, runtime_revision, runtime_generation|null, project_id|null}`; absent session → `exists:false, runtime_revision:0` with HTTP 200 (`sessions.py:860-878`).

**`PATCH /api/sessions/{id}`** body `{request_id, expected_revision, expected_generation?, profile?, title?|archived?|pinned?|unread?|hidden?|project_membership?}` → `{"ok":true, …receipt}`. Same engine as `session.mutate operation:"sidebar"`. **`DELETE`** takes the same identity as *query* parameters; deleting an absent id is `{"ok":true,"already_absent":true}`. Refusals: 403 `permission_denied|profile_mismatch`, 404 `not_found`, 400 `invalid_params`, 422 `invalid_project`, 503 `runtime_draining|storage_unavailable`, everything else 409, always `{"detail":"<reason>"}` (`hermes_cli/web_server_sessions.py:260-315`). If `mutation-snapshot` returns the missing-route 404, Desktop writes without fences.

**`GET /api/sessions/search?q=`** → `{results:[{session_id, lineage_root?, title?, snippet, role|null, source|null, model|null, session_started|null, last_active?, archived?}]}`; empty query → `{"results":[]}` (`sessions.py:491`, `types/hermes.ts:1510`).

**`GET /api/profiles`** → `{"profiles":[{"name":"default","path":"","is_default":true,"model":"…","provider":"…","has_env":true,"skill_count":0,"display_name":"Pixel 10"}]}`; `GET /api/profiles/active` → `{"active":"default","current":"default"}` (`profiles.py:1271-1290`).

**`GET /api/config`**, `/api/config/defaults`, `/api/config/schema`: `/api/config` and `/defaults` return a plain JSON object (may be small); `/schema` returns `{"fields":{},"category_order":[]}` (`config_env.py:86-137`). A failed read is non-fatal at boot. `GET /api/model/info` → `{model, provider, effective_context_length?}`; `GET /api/model/options`; `POST /api/model/set {scope:"main", provider, model}` → `{ok, provider, model}` (`api/models.ts:88-105`).

**Attachments**: RPC `image.attach_bytes` (25 MiB), `file.attach` (`data_url`), `media.attach_bytes` (64 MiB) (`tui_gateway/prompt_attachments.py:21,25`); or REST `/api/chat/image-upload`, `/api/chat/media-upload`.

### 11.2 Valuable next (P1)

`/api/cron/jobs*`, `/api/skills*`, `/api/tools/toolsets*`, `/api/memory*`, `/api/mcp/servers*`, `/api/messaging/*`, `/api/ui-preferences`, `/api/logs`, `/api/fs/{default-cwd,read-data-url,download}` for the workspace, `/api/analytics/usage`, `/api/audio/*`.

### 11.3 Always the standard 404

`/api/git/*`, `/api/ops/*`, `/api/hermes/update*`, `/api/local-models/*`, `/api/cloud/*`, `/api/portal`, `/api/webapp-access/*`, `/api/gateway-connections`, `/api/learning/*`, `/api/pairing`, `/api/webhooks`, `/api/plugins/*`.

There is also an OpenAI-compatible API server in Hermes (`/v1/chat/completions`, `/v1/responses`, `/v1/runs`, `/v1/models`, `/v1/capabilities`). No official UI client needs it; it is an optional extra (P2).

---

## 12. Webapp and official Mobile app

**Webapp → phone.** The browser cannot dial the phone directly (its origin is another gateway). Its host forwards: `/api/relay/<connection id>/<path>` → `<phone base>/<path>` with the saved credential in `X-Hermes-Session-Token`, cookies, `Origin` and `Referer` removed, no redirects followed, connect 15 s, write 60 s (`hermes_cli/web_routers/webapp_relay_proxy.py:1-22`). Sockets are relayed frame by frame. A 401 from the phone becomes 409 `relay_reconnect`. Background reads carry `x-hermes-background: 1`: answer them, but do not treat them as user presence. **A phone that satisfies T1 in token mode therefore works in the Webapp with no SPA to host.** The host must be able to reach the phone (LAN, Tailscale).

**Hermes Mobile (official).** Closed source; only docs exist (`apps/docs/content/en/user-guide/mobile.md`): "Connect to a Self-Hosted Server" → Direct URL → sign-in auto-detected ("Browser" for Nous Portal). Its exact RPC/REST set cannot be derived from this repository. Known: identity `hermes-mobile`; strict parsing of `/auth/native/token`; `source:"webui"` creates. Treat as an explicit test target with a real device.

**Third-party Hermes-Relay (Android)** sends `source:"webui"`, `cols`, `title`, and in its full frame `reasoning_effort` and `fast` (test cited in 7.2): be lenient.

---

## 13. The phone as a client and as a "user device"

Client checklist, in dependency order: connection probe (`/api/status`), auth (2.4), socket + `gateway.ready`, mode switch, `client.hello`, session list over REST (`/api/profiles/sessions/sidebar`, falling back as above) or `session.list`, `session.resume {omit_messages:true}` + REST history, event reducer keyed by (`turn_id`, `segment`, `offset`) and guarded by `execution_generation`, submit with a persisted `submission_id`, prompts (both forms), cursor store per session `{replay_epoch, seq}`, backoff.

**User device.** After the handshake, if `capabilities_result.device_bridge === true`, send `client.capabilities {"device":{…UserDeviceDescriptor}}`. The agent on the remote gateway can then run commands on this device, each run gated by the owner:

| Request | Params → result |
|---|---|
| `device.authorize` | `{session_id, device_id, profile?, tool ≤64, summary ≤500, detail? ≤1e6, tool_call_id?}` → `{grant ≤200, scope:"once"\|"session", expires_in_s?}` or `{denied:true, reason? ≤500}` |
| `device.exec` | `{session_id, device_id, profile?, exec_id 1–64, grant, command, login=false, timeout_s 1–86400 = 180, stdin?, cwd?}` → `{output, exit_code, truncated=false}` |
| `device.cancel` | `{session_id, device_id, exec_id}` → `{cancelled}` |
| `device.release` | `{session_id, device_id, grant}` → `{released:true}` |

Errors: 4403 refused, 4404 not this device, 4500 cannot run (`apps/shared/src/user-device.ts`). `device.*` are never replayed after a reconnect.

Constraints that shape the feature:

- `os` accepts only `"windows" | "macos" | "linux"` (`UserDeviceDescriptor`, Appendix A). There is no `android` / `ios`. The honest option is to describe the **sandbox**: `os:"linux"`, `shell:"/bin/sh"`, `home:"/root"`, `hostname:"<phone name> (Alpine sandbox)"`, `shell_available:true`. That is true of what `device.exec` reaches. A native-phone device type needs an upstream change.
- `mode:"ask"` (default) or `"always"`; `{device_id, mode:"off"}` withdraws it.
- `device.exec` is a remote shell: default to `ask`, scope grants to one session, show a persistent indicator, and never accept without biometrics or an unlocked phone.
- Camera, location, contacts, etc. cannot be expressed as `device.*`. Offer them to a remote Hermes as an **MCP server** hosted by the phone, or as commands inside the sandbox.

---

## T1. Minimal contract a backend must implement

P0 = required for connect, list, open, stream with tools, approve, interrupt, reconnect. D = Desktop, W = Webapp, T = TUI. Exact schemas in Appendix A.

### T1a. WebSocket RPC (client → server)

| Method | Needed by | Used for | If missing |
|---|---|---|---|
| `client.hello` | D W T | fold: capabilities + replay | falls back on the same socket |
| `client.capabilities` | D W T | opt into server requests; identity | server requests never sent |
| `gateway.ping` | D W T | heartbeat when `heartbeat:true` | with `heartbeat:true` unanswered: socket closed after 45 s |
| `ping` | D W | probe of saved connections | -32601 counts as healthy |
| `runtime.describe` | T | canonical boot | TUI never starts |
| `session.create` | D W T | new chat | no chat |
| `session.resume` | D W T | open, attach, snapshot | no chat |
| `session.detach` | D W T | close view | -32601 harmless but leaks subscriptions |
| `session.list` | T | picker | empty picker |
| `session.active_list` | D W | is this turn still alive; background status | state unknown, stuck spinners |
| `session.events.since` | D W T | replay | full resync each time |
| `session.info` | D W | refresh `info` | stale header |
| `session.mutate` | D W T | rename, archive, delete, branch, compress, rewind, model, reasoning | edits fail visibly |
| `session.interrupt` | D W T | Stop | cannot stop |
| `session.steer`, `session.redirect` | D W T | input during a turn | answer `rejected`, client queues |
| `prompt.submit` | D W T | send | |
| `prompt.receipt` | D W T | was my prompt accepted? | duplicate risk after reconnect |
| `prompt.cancel`, `prompt.resume_queue` | D W T | remove queued, lift a Stop hold | queue stuck after Stop |
| `approval.respond` | D W T | approve | turn blocked until timeout |
| `approval.received`, `approval.pending` | D W | delivery ack; recovery | error surfaces |
| `clarify.respond` | D W T | answer a question | turn blocked |
| `config.get`, `config.set` | D W T | TUI boot (`full`, `mtime`, `busy`), toggles | TUI prints error lines |
| `setup.status`, `setup.runtime_check` | D W T | is a provider configured | onboarding screen |
| `model.options` | T | `/model` picker | |
| `commands.catalog`, `complete.slash`, `slash.exec`, `command.dispatch` | D W T | slash commands | no commands |
| `session.most_recent` | T | auto-resume | error line |
| `image.attach_bytes`, `file.attach` | D W T | attachments | attachment error |
| `profiles.list` | D W | agent list | |
| `onboarding.state` | D W | boot gate without a deadline: **answer something** | -32601 is fine, silence is not |

`ping` in Hermes refuses any parameter (`invalid_params`); a phone should ignore them.

Everything else: `-32601` with `{"code":-32601,"message":"Method not found: x","data":{"reason":"unknown_method"}}`.

### T1b. Events (server → client)

Mandatory: `gateway.ready`, `session.info`, `session.updated`, `message.start`, `message.delta`, `message.interim`, `message.complete`, `tool.start`, `tool.complete`, `approval.request`, `approval.settled`, `clarify.request`, `clarify.settled`, `session.replay_gap`, `sessions.changed`.
Recommended: `reasoning.delta`, `reasoning.available`, `thinking.delta`, `status.update`, `session.usage`, `session.title`, `tool.generating`, `tool.progress`, `todo.updated`, `request.cancel`, `subagent.*`, `skin.changed`.

### T1c. Server requests

None is mandatory in canonical mode. Emit `clarify` (batch) only if you send several questions at once; `secret` only if you ask for a key.

### T1d. HTTP (Desktop/Webapp only)

`GET /api/health`, `/api/status`, `/api/profiles`, `/api/profiles/active`, `/api/profiles/sessions/sidebar`, `/api/profiles/sessions`, `/api/sessions`, `/api/sessions/search`, `/api/sessions/{id}`, `/api/sessions/{id}/messages`, `/api/sessions/{id}/messages/{message_id}`, `/api/sessions/{id}/mutation-snapshot`; `PATCH`/`DELETE /api/sessions/{id}`; `GET /api/config`, `/api/config/defaults`, `/api/config/schema`, `/api/model/info`, `/api/model/options`; `POST /api/model/set`; the standard 404 for the rest.

---

## T2. Every method: what it does and what a phone answers

All 275 OpenRPC methods plus the 37 canonical-only ones (312 rows). Columns:

- **Real gateway**: `owner` = served by the session authority; `owner (session)` = only for a session the client holds; `refused` = `-32601` on the shared gateway; `older handler` = answered by the legacy handler today, no compatibility promise. Source: generated lists in `apps/docs/content/en/developer-guide/programmatic-integration.md:95-103`.
- **Callers**: first call site and number of further ones (D Desktop, T TUI, shared).
- **Phone**: **T1** implement first. **P1** the phone can answer honestly, implement next. **P2** optional. **ANSWER** return the fixed honest value. **-32601** do not implement.

How a refusal looks in general. *Desktop*: background reads swallow it; user actions show a toast or an inline error with the message. *TUI*: methods called through `rpc()` print one system line `error: …` and yield `null` (`ui-tui/src/app/useMainApp.ts:644-662`); `gw.request(...).catch()` calls are silent. Rows with a file citation were checked at that call site; rows without one rest on this general behaviour and were not checked individually.

| Method | Purpose (contract summary) | Real gateway | Callers | Phone | Answer / client reaction |
|---|---|---|---|---|---|
| `a2a.forward` | Forward one A2A input into the conversation its identity tuple names. | owner | none | **-32601** | No client source calls it |
| `agents.list` | Registry-wide background process summary for ``/agents``. | refused | none | **-32601** | No client source calls it |
| `approval.pending` | Replay the approvals still waiting on this session (reconnect / polling). | owner | D: `prompts.ts:623` +1 | **T1** | see T1 and Appendix A |
| `approval.received` | Tell the backend the card is on screen, so its timeout clock starts. | owner | D: `prompts.ts:596` | **T1** | see T1 and Appendix A |
| `approval.respond` | Deliver the user's decision on a dangerous command (falls back to durable identity on a stale sid). | owner | D: `canonical-protocol.ts:505` +8, T: `useInputHandlers.ts:520` +1, shared: `gateway-types.ts:450` | **T1** | see T1 and Appendix A |
| `approval.save_rule` | Save an expired approval's proposed rule for next time; never runs the expired action. | older handler | none | **-32601** | No client source calls it |
| `billing.auto_reload` | Enable/disable auto top-up with its threshold and reload amount (billing:manage). | older handler | D: `api.ts:176`, T: `interfaces.ts:127` +1 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `billing.charge` | Start a one-off top-up charge (billing:manage, idempotent). | older handler | D: `api.ts:151`, T: `topup.ts:371` | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `billing.charge_status` | Poll one charge by id. | older handler | D: `api.ts:159`, T: `topup.ts:227` | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `billing.keep_going_on_credits` | Window plans: turn 'Keep going on credits' on/off (billing:manage). | older handler | D: `api.ts:182`, T: `interfaces.ts:129` +2 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `billing.state` | Read-only billing view (no scope); the Nous free tier is answered locally without a portal call. | older handler | D: `api.ts:160`, T: `subscription.ts:70` +2 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `billing.step_up` | Run the billing:manage device flow; the URL/code arrive via billing.step_up.verification. | older handler | D: `api.ts:172`, T: `subscription.ts:111` +1 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `bot_delivery.list` | Read-only: this bot's unsettled message_agent deliveries to local teammates, newest first. | owner | D: `relay.ts:997` +2 | **-32601** | Treated as missing (`teammate-waits.tsx:33` imports the same test). Or `{"sender":"","deliveries":[]}` |
| `bot_relay.cancel` | Cancel a relayed DM (canonical only) | owner | none | **-32601** | No client source calls it |
| `bot_relay.deliver` | Forward an identified DM to the target profile's authority and return its delivery receipt. | owner | D: `canonical-protocol.ts:228` +2 | **-32601** | Relay of messages between bots on different machines through Desktop. Errors swallowed, retried next tick (`hermes-bots/relay.ts:580-592,778-795`) |
| `bot_relay.outbox.drain` | Atomically claim the pending cross-connection envelopes the calling Desktop may carry: unstamped ones and its own. | owner | D: `relay.ts:415` +2 | **-32601** | Relay of messages between bots on different machines through Desktop. Errors swallowed, retried next tick (`hermes-bots/relay.ts:580-592,778-795`) |
| `bot_relay.reply` | Write a relayed reply and/or typed error for an envelope so the sender-side waiter resolves. | owner | D: `relay.ts:1028` | **-32601** | Relay of messages between bots on different machines through Desktop. Errors swallowed, retried next tick (`hermes-bots/relay.ts:580-592,778-795`) |
| `bot_relay.roster.sync` | Replace the calling Desktop's rows in this gateway's view of agents on other connections; answers the accepted row count. | owner | D: `relay.ts:415` +3 | **-32601** | Relay of messages between bots on different machines through Desktop. Errors swallowed, retried next tick (`hermes-bots/relay.ts:580-592,778-795`) |
| `bot_relay.settle` | Settle a relayed DM (canonical only) | owner | none | **-32601** | No client source calls it |
| `browser.manage` | Inspect, attach to, or drop the CDP browser the tools use; ``messages`` narrate a connect. | older handler | D: `slash.ts:1672`, T: `ops.ts:229` | **-32601** | CDP browser on the gateway host; user-triggered `/browser` |
| `clarify.lock` | Lock one answer of a batch clarify request (editable until every question is locked). | owner | D: `client.ts:1154` +3, T: `useMainApp.ts:931`, shared: `gateway-types.ts:444` | **P1** | Lets a client lock one answer of a batch clarify; required if you emit batch `clarify` requests, else -32601 |
| `clarify.respond` | Generation-fenced answer to a pending clarify prompt (empty answer = skipped). | owner | D: `canonical-protocol.ts:505` +2, T: `useMainApp.ts:869` +1, shared: `gateway-types.ts:450` | **T1** | see T1 and Appendix A |
| `cli.exec` | Run ``hermes <argv>`` non-interactively and capture its output; ``blocked`` explains a refusal. | older handler | D: `profile-ops.ts:531` +5 | **-32601** | Runs the `hermes` CLI on the host; there is none. Used by a few Bots dialogs, which show the error |
| `client.activity` | Whether the user is at this client, sent only when ``client.capabilities`` answered ``client_activity: true``; each report… | owner | D: `presence.ts:65` +2, shared: `json-rpc-gateway.ts:408` +2 | **ANSWER** | `{}`. Sent only if you advertise `client_activity:true` (keep it false) |
| `client.capabilities` | What the calling client handles, sent once per connection (after gateway.ready); returns the server→client request methods… | owner | shared: `json-rpc-channel.ts:868` | **T1** | see T1 and Appendix A |
| `client.hello` | The client's FIRST frame after a ``resumed_handshake`` ready: apply its capabilities and answer the whole post-upgrade… | owner | shared: `json-rpc-channel.ts:835` | **T1** | see T1 and Appendix A |
| `clipboard.paste` | Save the host clipboard image into the session and queue it for the next turn. | older handler | T: `useComposerState.ts:567` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `command.dispatch` | Run a quick/plugin/bundle/skill/built-in slash command and answer a structured directive. | owner | D: `slash.ts:781`, T: `createSlashHandler.ts:284`, shared: `slash.ts:135` | **T1** | see T1 and Appendix A |
| `command.observe` | Fire-only: a recognized command the classic CLI or the TUI runs itself; the gateway fires `pre_command` for it in the… | owner | T: `createSlashHandler.ts:52` +1 | **P1** | `{"queued":true}`; Hermes only fires a hook for commands the client runs itself |
| `command.resolve` | Canonical registry command for a name or alias. | older handler | none | **-32601** | No client source calls it |
| `commands.catalog` | Categorized slash metadata (registry, quick, plugin, skill) for completion menus. | owner | D: `use-slash-completions.ts:154` +2, T: `slashCatalog.ts:14` +2 | **T1** | see T1 and Appendix A |
| `complete.path` | Path / @-reference completions for the composer (files, folders, profiles, plugin providers). | owner | D: `use-at-completions.ts:124` +1, T: `useCompletion.ts:73` +1 | **P1** | `{items:[{text,display,meta}]}` from the workspace; `{"items":[]}` is a good first answer |
| `complete.slash` | Ranked slash-command / skill completions for a ``/`` token. | owner | D: `use-live-completion-adapter.ts:8` +2, T: `useCompletion.ts:74` +6 | **T1** | see T1 and Appendix A |
| `config.get` | Read one normalised config value (or the whole effective config) the way the UIs render it. | owner | D: `use-background-sync.ts:1523` +9, T: `createGatewayEventHandler.ts:961` +15 | **T1** | see T1 and Appendix A |
| `config.set` | Change one config key (persisted or session-scoped) and read back the normalised value. | owner | D: `use-session-tile-delegate.ts:594` +18, T: `createGatewayEventHandler.ts:823` +13, shared: `slash-input.ts:1` +1 | **T1** | see T1 and Appendix A |
| `config.show` | Masked, display-ready config summary (model / agent / environment rows). | older handler | none | **-32601** | No client source calls it |
| `connection.respond` | Per-target outcomes from the card, and an optional Continue. | owner (session) | D: `catalog-advanced-dialog.tsx:31` +5, T: `connectionSetupOverlay.tsx:528` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.accounts` | The scoped member's hosted connector accounts, optionally filtered by connector slug. | older handler | D: `rpc.ts:126`, T: `connectorsOverlay.tsx:111` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.accounts.remove` | Remove one hosted connector account owned by the scoped member. | older handler | D: `rpc.ts:143`, T: `connectorsOverlay.tsx:293` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.accounts.rename` | Name or rename one hosted connector account owned by the scoped member. | older handler | D: `rpc.ts:146`, T: `connectorsOverlay.tsx:268` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.catalog` | The hosted connector catalog available to the scoped member. | older handler | D: `rpc.ts:123` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.connect` | Start or re-initiate authorization for named connectors on a session or account operation. | owner (session) | D: `connector-tool.tsx:95` +4, T: `connectorsOverlay.tsx:143` +1 | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.list` | Connector catalog + connection state for one session or profile account owner. | older handler | D: `rpc.ts:121`, T: `connectorsOverlay.tsx:250` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.operation.status` | The current snapshot of one open session or account operation. | owner (session) | D: `rpc.ts:134` +2, T: `connectorsOverlay.tsx:193` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.operation.wake` | The browser leg came back (hermes://connections/done): read the accounts now, not at the next tick. | owner (session) | D: `connector-tool.tsx:63` +3 | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.policy.get` | Policy layers for the scoped member, from organization to member scope. | older handler | D: `rpc.ts:128` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.policy.set` | Apply one scoped member connector or tool-list policy change. | older handler | D: `rpc.ts:140` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `connectors.tools` | The scoped profile's cached or current tool list for one connector. | older handler | D: `rpc.ts:131` | **-32601** | Hosted connector accounts: missing method → "unavailable" (`connectors/data/queries.ts:259`) |
| `cron.cancel` | Cancel a queued cron admission or latch cancellation on a started one. | owner | none | **-32601** | No client source calls it |
| `cron.manage` | List/add/remove/pause/resume cron jobs in the (optionally profile-scoped) cron store. | older handler | D: `cron.tsx:125` +3 | **P1** | Phone has the data. Return cron jobs from the scheduler. Until then -32601: Bots Routines pane shows a load error (`hermes-bots/cron.tsx:118`); the main Cron page uses REST |
| `cron.recover` | Re-observe a firing after a scheduler restart (same request identity). | owner | none | **-32601** | No client source calls it |
| `cron.status` | Status and, once terminal, the result of one cron admission. | owner | none | **-32601** | No client source calls it |
| `cron.submit` | Admit one cron firing into the owning profile's durable FIFO. | owner | none | **-32601** | No client source calls it |
| `delegation.pause` | Block/unblock NEW spawns globally (active children keep running); returns the new state. | owner | T: `agentsOverlay.tsx:839` +1 | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `delegation.status` | Running subagent tree plus the spawn pause flag and limits. | older handler | T: `agentsOverlay.tsx:770` +1 | **P1** | TUI polls it after subagent activity through the noisy helper, so answer `{"active":[],"paused":false,"max_spawn_depth":1,"max_concurrent_children":3}` |
| `diagnostics.share_nous` | Upload a force-redacted debug bundle to Nous-internal diagnostics storage. | older handler | D: `send-diagnostics.ts:123` | **-32601** | Uploads a debug bundle to Nous. Do not implement |
| `display.install` | Run the distro package install on the gateway host; progress streams as display.install.log/.done. | older handler | D: `screen-install.tsx:128` | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.lease.acquire` | Take over: the human named by a viewer id this connection minted controls the screen. | older handler | D: `screen-pane.tsx:481` | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.lease.release` | Hand back. Without a viewer id the release is refused while a human holds unless force. | older handler | D: `screen-pane.tsx:506` | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.observe` | Mint a single-use ticket for /api/display/ws and the server-minted viewer id for this connection. | older handler | D: `screen-pane.tsx:323` +2 | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.start` | Start this profile's Xvnc + Xfce (idempotent); blocks until the display is published. | older handler | D: `screen-open.tsx:78` +1 | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.status` | Runtime + lease snapshot for this profile's screen. | older handler | D: `screen-pane.tsx:218` +4 | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `display.stop` | Stop the screen. Refused (5300, code viewer_mismatch) while a human holds unless force. | older handler | none | **-32601** | No client source calls it |
| `display.switchSandboxImage` | Decide the pending default sandbox image switch for this profile; refused when none is pending. | older handler | none | **-32601** | No client source calls it |
| `display.thumbnail` | One JPEG grab of the bot's screen; read-only, never changes the lease. | older handler | D: `portal-agent-screen.tsx:227` +1 | **-32601** | Remote desktop of the gateway host (Xvnc). -32601 → screen pane marked unavailable, no more probing (`screen-connection.ts:53-60`, `screen-state.ts:71`) |
| `file.attach` | Stage a non-image file into the session workspace and hand back its @file: ref. | owner | D: `directive-content.tsx:74` +4 | **T1** | see T1 and Appendix A |
| `free_tier.ack_notice` | Mark the one-time availability notice as shown on the free-tier identity. | older handler | D: `guide.tsx:232` +1 | **-32601** | Nous free tier; never reached when `free_tier.status.available` is false |
| `free_tier.challenge_result` | Report a browser window outcome for the matching pending attempt; mint remains authoritative. | older handler | D: `free-tier-challenge.ts:15` +2 | **-32601** | Nous free tier; never reached when `free_tier.status.available` is false |
| `free_tier.claim_nudge` | Claim the due sign-in offer; true for exactly one caller each time an offer comes due. | older handler | D: `free-tier-sign-in.ts:260` | **-32601** | Nous free tier; never reached when `free_tier.status.available` is false |
| `free_tier.provision` | Explicit retry of the free-tier identity mint when the boot bootstrap could not create it. | older handler | D: `guide.tsx:211` +1 | **-32601** | Nous free tier; never reached when `free_tier.status.available` is false |
| `free_tier.status` | Pure read of the focused profile's free-tier identity state (no network, no side effects). | older handler | D: `hermes.ts:246` +3 | **ANSWER** | `{"has_guest":false,"enabled":false,"available":false,"notice_pending":false,"model":"","label":""}`, or -32601 (last known state kept, `store/free-tier.ts:92-110`) |
| `gateway.capabilities` | What THIS build enforces (a client withholds a feature unless advertised). | older handler | none | **-32601** | No client source calls it |
| `groups.approve` | Resolve one exact pending approval raised by a local or peer room member. | owner | D: `canonical-group-details.tsx:130` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.attachment.download` | Read one committed attachment for a live room viewer. | owner | D: `canonical-group-workspace.tsx:901` +3 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.attachment.upload` | Store one attachment for a later groups.send manifest (idempotent per upload_id). | owner | D: `canonical-group-workspace.tsx:840` +3 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.capabilities` | Describe the hosted-room protocol implemented by this gateway. | owner | D: `canonical-group-capabilities.ts:40` +15 | **-32601** | Or, to stop retries, answer the honest `{"protocol_version":0,"driver":false,"persistent_process":false,"authority_gateway_id":"","room_link":{"enabled":false},"features":[],"methods":[],"max_log_limit":0}` (classified `legacy`) |
| `groups.context` | Set one hosted room's purpose and shared notes; members see them from the next message. | owner | D: `canonical-group-room-settings.tsx:68` | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.continue` | Grant a discussion paused at its cap (room.activity bounded) one more budget; writes room.continued. | owner | D: `canonical-group-workspace.tsx:34` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.create` | Create a hosted room idempotently; authority is this gateway's stable install identity. | owner | D: `canonical-group-capabilities.ts:31` +6 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.demote` | Fence this gateway's stale room authority against a proven newer epoch. | older handler | none | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.disband` | Permanently tombstone a hosted room id after stopping its work and revoking peer routes. | owner | D: `canonical-group-peer-join.tsx:122` +3 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.discard` | Discard one indeterminate room task after explicit user confirmation. | owner | D: `canonical-group-details.tsx:130` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.list` | List rooms hosted by this gateway, most recently changed first. | owner | D: `canonical-groups.ts:47` +2 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.list_all` | List rooms across this backend's profiles, each tagged with the profile that stores it. | owner | D: `canonical-groups.ts:42` +2 | **ANSWER** | `{"rooms":[],"next_offset":null}` |
| `groups.log` | A monotonic room-log delta after since_seq, bounded by count and page bytes. | owner | D: `canonical-group-workspace.tsx:414` | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.members.update` | Replace the local roster of an idle hosted room while preserving the room and its history. | owner | D: `canonical-group-member-editor.tsx:42` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.peer.invite` | Mint one target-issued room/profile grant for a prospective room home. | owner | D: `canonical-group-peers.ts:62` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.peer.register` | Register and probe one scoped peer route on the room home. | owner | D: `canonical-group-capabilities.ts:256` +3 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.peer.revoke` | Revoke one target-issued grant using its exact profile scope. | owner | D: `canonical-group-peers.ts:217` | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.promote` | Continue a replicated room on this gateway at epoch + 1; requires confirm=true. | older handler | none | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.rename` | Rename one hosted room atomically with its replay event. | owner | D: `canonical-group-workspace.tsx:302` +2 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.replica_state` | The local replica's coverage and authority lineage for one room. | older handler | none | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.replicate` | Persist one authority-stamped replay page into the local replica store; idempotent. | older handler | none | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.retry` | Retry one indeterminate room task after explicit user confirmation. | owner | D: `canonical-group-details.tsx:130` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.send` | Append one inert message.user event idempotently; the actor is server-owned. | owner | D: `canonical-group-history.tsx:73` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.state` | One hosted room's replay cursor and fenced authority state, plus live driver status. | owner | D: `canonical-group-workspace.tsx:431` +5 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `groups.stop` | Durably cancel queued or running work for one hosted room. | owner | D: `canonical-group-workspace.tsx:712` +1 | **-32601** | Hosted multi-agent rooms. The Bots pane degrades to the no-hosted-rooms path; `groups.capabilities` errors are retried every 2 s only while a room is visible (`canonical-group-capabilities.ts:14-37,85-95`) |
| `handoff.fail` | Fail a not-yet-claimed handoff (client poll timeout); CAS against the watcher. | owner | D: `index.ts:741` | **-32601** | Moves a chat to a messaging platform and polls 60 s; the initial refusal is shown. P2: FlutterClaw channels could implement it |
| `handoff.request` | Queue a handoff to a messaging platform's home channel; the gateway watcher claims it. | owner | D: `index.ts:696` | **-32601** | Moves a chat to a messaging platform and polls 60 s; the initial refusal is shown. P2: FlutterClaw channels could implement it |
| `handoff.state` | Poll the handoff row for this session. | owner | D: `index.ts:720` | **-32601** | Moves a chat to a messaging platform and polls 60 s; the initial refusal is shown. P2: FlutterClaw channels could implement it |
| `i18n.catalog` | Pack + overlay messages for one language and surface; the renderer merges them over its bundled catalog. | older handler | D: `backend-packs.ts:42` +1, T: `loader.ts:31` +1, shared: `gateway-types.ts:170` | **-32601** | Client keeps its bundled language pack (`i18n/backend-packs.ts:75-108`) |
| `i18n.languages` | Every language some layer supplies (bundled ∪ user overlay ∪ plugin packs), en first. | older handler | D: `backend-packs.ts:24` +1 | **-32601** | Client keeps its bundled language pack (`i18n/backend-packs.ts:75-108`) |
| `image.attach` | Queue a gateway-visible image file for the next turn. | older handler | D: `index.ts:266` +1, T: `createGatewayEventHandler.ts:1090` +2 | **P1** | Path-based attach of a file that already exists on the gateway host; meaningful inside the phone workspace |
| `image.attach_bytes` | Queue an image uploaded as base64 (remote client); reply mirrors image.attach. | owner | D: `index.ts:261` +3, T: `imageAttachments.ts:118` | **T1** | see T1 and Appendix A |
| `image.detach` | Drop a queued image or audio/video clip before the turn is sent. | older handler | D: `use-composer-actions.ts:1061`, T: `useComposerState.ts:349` +2 | **P1** | Path-based attach of a file that already exists on the gateway host; meaningful inside the phone workspace |
| `image.generate` | Generate an image through the tool's provider dispatcher and hand the renderer a data URL. | older handler | D: `avatar-image.ts:86` +5 | **-32601** | Runs an image provider for avatars; dialog shows the error. P2 if an image tool is configured |
| `image.render` | Lay out a local image for an inline terminal preview (kitty placeholders or half-blocks). | older handler | T: `inlineImage.tsx:91` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `inbox.list` | The owning profile's Inbox: cron run sessions filed by deliver=inbox, newest first. | owner | D: `inbox-nav-badge.tsx:21` +2 | **-32601** | Inbox entry disappears (`store/inbox.ts:216`). P2: cron results could feed it |
| `inbox.read` | Mark one Inbox item read (or unread): the session's shared last_read_at watermark. | owner | D: `inbox.ts:265` +1 | **-32601** | Inbox entry disappears (`store/inbox.ts:216`). P2: cron results could feed it |
| `input.detect_drop` | Recognise a terminal file drop pasted into the composer and turn it into an attachment. | older handler | T: `submissionCore.ts:581` +1 | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `insights.get` | Session/message counts over the last ``days`` for the (optionally scoped) profile store. | older handler | none | **-32601** | No client source calls it |
| `kanban.run` | Native-owner only: admit the dispatcher's current claim on a kanban task. | owner | none | **-32601** | No client source calls it |
| `learning.delete` | Archive a skill (restorable via curator) or remove a memory chunk. | older handler | T: `journey.tsx:196` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `learning.detail` | Node content (SKILL.md or memory chunk) for an edit prefill. | older handler | T: `journey.tsx:222` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `learning.edit` | Rewrite a node's content (SKILL.md or memory chunk). | older handler | T: `journey.tsx:234` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `learning.frames` | Pre-render the /journey timeline (frames + legend/summary) so the TUI walks it locally. | older handler | T: `journey.tsx:166` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `llm.oneshot` | Stateless one-shot LLM completion (titles, ideas) on the session's or the task backend. | owner | D: `projects.ts:1205` +1 | **P1** | Stateless completion used for title and commit text ideas: `{"text":"…"}`. -32601: the feature shows an error (`lib/oneshot.ts:51`) |
| `machine.facts` | Facts about the machine running this backend and its OS account, for the desktop first run. | older handler | none | **-32601** | No client source calls it |
| `mcp.catalog` | Deprecated: always ``{servers: []}`` (the bundled MCP catalog is gone); removed next release. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.add` | Add a server to the profile's config from a CLI preset and/or an explicit config. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.list` | Configured MCP servers for the (scoped) profile, secrets redacted to env-key names. | older handler | D: `rpc.ts:185` | **P1** | Honest: the phone runs MCP clients. Until then -32601: health sweep retries silently (`store/mcp-health.ts:195-210`) |
| `mcp.servers.oauth.callback` | Relay a client-captured redirect into a client_redirect_uri flow. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.oauth.cancel` | Cancel a flow owned by the resolved profile, waking its callback worker. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.oauth.poll` | Poll a flow; approved persists tokens for the profile and returns the probed tools. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.oauth.start` | Begin a PKCE OAuth flow; the client opens auth_url and polls mcp.servers.oauth.poll. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.remove` | Drop a server from the profile's config.yaml. | older handler | none | **-32601** | No client source calls it |
| `mcp.servers.set_api_key` | Store a credential in the profile's .env and reference it from the server config (header or env). | older handler | D: `rpc.ts:183` | **P1** | Honest if the MCP credential store accepts it; else -32601 and the dialog shows the error |
| `mcp.servers.status` | Cached runtime state per configured server; never connects, probes, or starts auth. | older handler | D: `rpc.ts:187` +1 | **P1** | Honest: the phone runs MCP clients. Until then -32601: health sweep retries silently (`store/mcp-health.ts:195-210`) |
| `mcp.servers.test` | Return live server tools when connected (unless refresh=true), else probe; OAuth without token is not ok. | older handler | none | **P1** | Honest: the phone runs MCP clients. Until then -32601: health sweep retries silently (`store/mcp-health.ts:195-210`) |
| `media.attach` | Queue a gateway-visible audio file or video for the next turn; 4016 when it is neither. | older handler | D: `attach-media.ts:56`, T: `useComposerState.ts:468` +4 | **P1** | Path-based attach of a file that already exists on the gateway host; meaningful inside the phone workspace |
| `media.attach_bytes` | Queue an audio file or video uploaded as base64 (remote client); reply mirrors media.attach. | owner | D: `attach-media.ts:17` +1, T: `mediaAttachments.ts:80` | **P1** | 64 MiB cap upstream; accept audio if the model supports it, otherwise refuse with a clear message |
| `message.react` | Set/clear one author's emoji reaction on a message; returns the row's full reaction list. | owner | D: `reactions.ts:100` | **P1** | `{"row_id","reactions":[…]}`. -32601: optimistic reaction rolls back with "Could not react" (`store/reactions.ts:100-113`) |
| `model.disconnect` | Remove every credential (env keys and OAuth state) for a provider. | older handler | T: `modelPicker.tsx:353` | **P1** | Save or remove a provider key from the TUI `/model` picker into the keychain. Security-sensitive: allow only for the owner token |
| `model.options` | Provider/model inventory with the session's selection and, during provider fallback, the serving route. | owner | D: `model-visibility-dialog.tsx:45` +5, T: `modelPickerCatalog.ts:134` +1 | **T1** | see T1 and Appendix A |
| `model.save_key` | Save an API key for a provider and return its refreshed inventory row. | older handler | T: `modelPicker.tsx:292` | **P1** | Save or remove a provider key from the TUI `/model` picker into the keychain. Security-sensitive: allow only for the owner token |
| `onboarding.set_run` | Write onboarding.run in the root profile's config.yaml; answers the new state. | owner | D: `setup-guide.ts:165` +3 | **-32601** | Guided first run on the machine; with `onboarding.state {"run":false,"eligible":false}` it is never started |
| `onboarding.skip` | Skip setup: end the session's onboarding run and close the card that waits. | owner | D: `onboarding-run.ts:196` +1 | **-32601** | Guided first run on the machine; with `onboarding.state {"run":false,"eligible":false}` it is never started |
| `onboarding.start` | Open the onboarding chat in the default profile: create it, write its run record and play the opening. | owner | D: `intro.ts:27` +2 | **-32601** | Guided first run on the machine; with `onboarding.state {"run":false,"eligible":false}` it is never started |
| `onboarding.state` | Whether desktop first-run onboarding is due, and the chat in progress; reads the root profile's config. | owner | D: `onboarding-run.ts:306` +6 | **T1** | see T1 and Appendix A |
| `paste.collapse` | Spill a large paste to a file and hand back the inline placeholder. | older handler | T: `useComposerState.ts:678` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `pdf.attach` | Render a PDF's pages to PNG and queue them as images for the next turn. | older handler | none | **P1** | Render PDF pages to images; otherwise -32601 (visible attach error) |
| `pet.cancel` | Stop an in-flight pet generate/hatch by token (idempotent). | older handler | D: `pet-generate.ts:345` +1 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.cells` | Half-block cell frames (or a kitty placement) for one pet state. | older handler | T: `petPolling.ts:71` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.disable` | Turn the pet display off from the desktop picker. | older handler | D: `pet-gallery.ts:377` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.export` | Export an installed pet as a re-importable .zip. | older handler | D: `pet-gallery.ts:443` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.gallery` | Petdex gallery + local install state (installed-only offline); localOnly skips the remote manifest. | older handler | D: `portal-pet-avatar-picker.tsx:58` +4, T: `petPicker.tsx:52` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.generate` | Candidate base looks for a new pet (draft step); drafts also stream via pet.generate.progress. | older handler | D: `pet-generate.ts:404` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.generate.status` | Whether pet generation is possible (a reference-capable image backend) and which providers. | older handler | D: `pet-generate.ts:114` +1 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.hatch` | Turn a base draft into a full spritesheet pet; progress streams via pet.hatch.progress. | older handler | D: `pet-generate.ts:518` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.info` | Active pet for sprite renderers: spritesheet (base64) + frame geometry + state-row taxonomy. | older handler | D: `pet-info-poll.ts:1` +4 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.info.meta` | Cheap active-pet metadata used to avoid full payload refreshes. | older handler | D: `floating-pet.tsx:136` +2, T: `petPolling.ts:60` | **ANSWER** | `{"enabled":false}`; keeps the TUI and Desktop from polling the full pet. Errors are swallowed |
| `pet.remove` | Uninstall a pet (delete its directory); if it was active, turn the display off. | older handler | D: `pet-generate.ts:211` +4 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.rename` | Rename a pet's display name + realign its slug/dir; follows the active slug in config. | older handler | D: `pet-generate.ts:601` +1 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.scale` | Persist display.pet.scale (clamped to engine bounds) from the desktop slider. | older handler | D: `pet-gallery.ts:424` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.select` | Adopt a pet: install (if needed) + activate; writes display.pet.* to config. | older handler | D: `pet-generate.ts:611` +2, T: `petPicker.tsx:82` | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `pet.thumb` | Idle-frame PNG data URI for the picker (desktop CSP breaks CDN <img>). | older handler | D: `portal-pet-avatar-picker.tsx:71` +2 | **-32601** | Decorative pet. -32601 → gallery "stale / unsupported", no error dialog (`store/pet-gallery.ts:159-168`) |
| `ping` | Cheapest liveness probe; answered on the WS reader thread even while every agent is mid-turn. | owner | D: `status-pulse.tsx:83` +5 | **T1** | see T1 and Appendix A |
| `plugins.catalog.lookup` | One curated plugin-catalog entry by name, from the backend's live catalog (cached, with the in-tree fallback and kill list);… | older handler | D: `plugin-catalog.ts:97` +2 | **-32601** | Desktop falls back to the public feed for the catalog (`lib/plugin-catalog.ts:208`); the plugins page shows an error. Python/JS Hermes plugins cannot run on the phone |
| `plugins.list` | Loaded plugin manager entries (legacy flat view); the Plugins Hub uses plugins.manage list. | owner | none | **-32601** | No client source calls it |
| `plugins.manage` | Plugins Hub backend: list installed plugins, toggle, git-install, re-pin a catalog install, or remove a user install. | older handler | D: `catalog-install-tool.tsx:234` +25, T: `pluginsHub.tsx:61` +2 | **-32601** | Desktop falls back to the public feed for the catalog (`lib/plugin-catalog.ts:208`); the plugins page shows an error. Python/JS Hermes plugins cannot run on the phone |
| `preview.restart` | Spawn a hidden agent that brings the desktop preview's dev server back up. | owner | D: `use-preview-routing.ts:74` +1 | **-32601** | Desktop in-app preview of a dev server |
| `process.kill` | Kill one background process the caller's session owns and return its output snapshot. | owner | D: `composer-status.ts:893` +1 | **P1** | Kill one sandbox process; pair with `process.list` |
| `process.list` | Background processes owned by the caller's session (desktop status stack poll). | owner | D: `slash-desktop-commands.ts:362` +4, T: `useMainApp.ts:750` | **P1** | Attached clients show running background commands. Honest answer when nothing runs: `{"processes":[]}`. An error is swallowed (TUI `useMainApp.ts:750`) |
| `process.stop` | ``/stop``: on the shared owner, kill the background processes ``session_id`` owns (required); a standalone sidecar kills every… | owner | D: `slash.ts:942`, T: `ops.ts:162` | **P1** | `{"killed":0}` when nothing runs |
| `profiles.configure` | Editor Save: apply any subset of a profile's sections and report each one. | older handler | D: `portal-agent-avatar.ts:63` +15 | **P1** | Agent CRUD maps to FlutterClaw agents. Until implemented -32601; editor shows the error |
| `profiles.create` | Create a profile (ws twin of POST /api/profiles), mirroring launch credentials by default. | older handler | D: `profile-local.ts:27` +4 | **P1** | Agent CRUD maps to FlutterClaw agents. Until implemented -32601; editor shows the error |
| `profiles.describe` | Everything the profile editor shows: soul, model pin, skills, toolsets, MCP servers. | older handler | D: `profile-config.tsx:91` +4 | **P1** | Agent CRUD maps to FlutterClaw agents. Until implemented -32601; editor shows the error |
| `profiles.get_asset` | A profile asset as a data URL. | older handler | D: `user-message.tsx:188` +3 | **P1** | Avatar as data URL; -32601 leaves the initial-letter avatar |
| `profiles.list` | Roster of profiles with previews so a client paints without N follow-up calls. | owner | D: `user-message.tsx:172` +19 | **T1** | see T1 and Appendix A |
| `profiles.set_asset` | Store or clear a profile asset (avatar) atomically. | older handler | D: `portal-agent-avatar-sync.ts:133` +10 | **P1** | Avatar as data URL; -32601 leaves the initial-letter avatar |
| `project.facts` | Structured project facts for a cwd so UIs don't re-sniff the workspace. | older handler | none | **-32601** | No client source calls it |
| `projects.add_folder` | Attach a folder to a project (optionally as its primary path). | older handler | D: `projects.ts:1519` +1 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.archive` | Archive (or with ``restore`` un-archive) a project; answers the full listing. | older handler | none | **-32601** | No client source calls it |
| `projects.create` | Create a project from a name + folders; duplicate primary paths are refused (5063). | older handler | D: `projects.ts:1311` +3 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.delete` | Delete a project and its folders; answers the full listing. | older handler | D: `projects.ts:1568` +1 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.discover_repos` | Repos for the desktop overview: scanned-from-disk (cached) ∪ session-derived. | older handler | D: `projects.ts:1038` | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.for_cwd` | Which project (if any) owns a directory, plus the resolved cwd and its git branch. | older handler | none | **-32601** | No client source calls it |
| `projects.get` | One stored project with its folders. | older handler | none | **-32601** | No client source calls it |
| `projects.list` | Every project of the profile (archived included) plus which one is active. | older handler | D: `projects.ts:397` +6 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.project_sessions` | Fully hydrated lanes for one project, from the same grouping as projects.tree. | older handler | D: `portal-project-owner-map.ts:20` +6, shared: `json-rpc-gateway.ts:418` +1 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.record_repos` | Persist repo roots found by the client's (desktop-side) scan; return the merged list. | older handler | D: `projects.ts:1167` | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.remove_folder` | Detach a folder from a project. | older handler | none | **-32601** | No client source calls it |
| `projects.set_active` | Switch (or clear) the active project for the profile. | older handler | D: `projects.ts:1581` | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.set_agents` | Share a project with exactly these agents, or unshare it from the omitted ones. | older handler | D: `portal-projects.ts:290` +1 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.set_primary` | Make one attached folder the project's primary path. | older handler | none | **-32601** | No client source calls it |
| `projects.tree` | Project → repo → lane overview with counts and a few preview sessions per project. | older handler | D: `portal-project-owner-map.ts:20` +9, shared: `json-rpc-gateway.ts:418` +1 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `projects.update` | Patch a project's display fields; answers the refreshed project. | older handler | D: `projects.ts:1426` +3 | **-32601** | `$projectsRpcAvailable=false`, Projects UI hidden (`store/projects.ts:109-112`) |
| `prompt.background` | Run a task on a fresh agent in the background; the answer arrives as background.complete. | owner | D: `slash.ts:1032` +1, T: `session.ts:130` | **P1** | Result arrives as `background.complete`. -32601 → `slash.exec` fallback (`slash.ts:1032-1045`) |
| `prompt.btw` | Side question over a snapshot of the live conversation; the answer arrives as btw.complete. | owner | D: `slash.ts:979` +1, T: `session.ts:151` | **P1** | Side question in a fresh context; result arrives as `btw.complete`. -32601 → client retries through `slash.exec` (`slash.ts:979-992`) |
| `prompt.cancel` | Retire a queued admission; a started one is interrupted in the same call. | owner | D: `discard-lost-prompt.ts:57` +5, T: `useQueue.ts:302` | **T1** | see T1 and Appendix A |
| `prompt.history.add` | Append one prompt the owner sent from Desktop to the profile's prompt history (skipped when it repeats the newest entry or has… | owner | D: `prompt-history.ts:197` | **P1** | `{"ok":true,"remembered":true}`; on error the client keeps its local entry (`prompt-history.ts:190-205`) |
| `prompt.history.list` | The machine owner's prompt history (`<profile home>/.hermes_history`, the file the classic CLI and the TUI complete from), for… | owner | D: `prompt-history.ts:112` | **P1** | `{"entries":["…"]}` newest last, from local prompt history |
| `prompt.receipt` | Current receipt of one admission the caller submitted (or controls). | owner | D: `lost-steer-receipt.ts:233` +4 | **T1** | see T1 and Appendix A |
| `prompt.recheck_detached_hold` | Check a held execution after automatic checks end. Never discard or retry its input. | owner | D: `detached-worker-pause.tsx:111` +2 | **-32601** | Only for turns held by a detached worker process; never emit `detached_hold` |
| `prompt.replace_queued` | Cancel a still-queued admission and admit the edited prompt as a new admission at the back of the FIFO, in one write bound to… | owner | D: `discard-lost-prompt.ts:90` +1, shared: `json-rpc-channel.ts:489` | **P1** | Same engine as `prompt.cancel` + `prompt.submit` in one transaction. Without it omit `"replace"` from `pending[].controls` |
| `prompt.resolve_unknown` | Acknowledge a turn lost across an owner restart; the FIFO behind it resumes. Never requeues the lost input. | owner | D: `discard-lost-prompt.ts:16` +2, T: `useQueue.ts:302` | **P1** | Needed only if you ever return admission status `unknown`; then mandatory, or the queue stays blocked |
| `prompt.resume_queue` | Release the queued input a Stop held (session.interrupt hold_queue) and let the FIFO run. A no-op when nothing is held. | owner | D: `discard-lost-prompt.ts:29` +2 | **T1** | see T1 and Appendix A |
| `prompt.steer_queued` | Hand a still-queued admission's text to the running turn's agent as a steer. The admission reads 'started' with that turn… | owner | D: `discard-lost-prompt.ts:72` +2 | **P1** | Without it omit `"steer"` from `pending[].controls` |
| `prompt.submit` | Send a user turn to a live session; busy sessions queue / steer / redirect instead of refusing. | owner | D: `use-session-tile-delegate.ts:967` +20, T: `submissionCore.ts:316` +1, shared: `gateway-canonical.ts:63` +5 | **T1** | see T1 and Appendix A |
| `provider.auth.refresh` | Re-read, verify, and hot-swap OAuth credentials for a provider, broadcasting the updated health. | older handler | D: `provider-auth-health.ts:209` +1 | **-32601** | Hot-swap OAuth credentials after a provider sign-in; P2 |
| `provider.auth.status` | Current OAuth auth-health snapshots for watched providers in the active profile. | older handler | D: `provider-auth-health.ts:253`, T: `createGatewayEventHandler.ts:1123` | **ANSWER** | `{"providers":[]}`. The TUI calls it at boot through the noisy helper, so an error prints a line (`createGatewayEventHandler.ts:1123`) |
| `reload.env` | Re-read ~/.hermes/.env (CLI /reload parity); built agents keep their pool until /new. | owner | D: `onboarding.ts:616` +2, T: `ops.ts:196` | **P1** | `{"updated":0}` for `reload.env`, `{"status":"reloaded"}` for `reload.mcp`, after really re-reading the config |
| `reload.mcp` | Tear down and rediscover MCP servers for every live session (prompt cache is invalidated). | owner | D: `index.tsx:520` +1, T: `useConfigSync.ts:207` +2 | **P1** | `{"updated":0}` for `reload.env`, `{"status":"reloaded"}` for `reload.mcp`, after really re-reading the config |
| `request.answer` | Answer an open server→client request from a client that never received the frame. | older handler | none | **-32601** | No client source calls it |
| `rollback.diff` | Diff between a checkpoint and the working tree, with an ANSI rendering sized to the TUI. | owner | D: `slash-desktop-commands.ts:119` +2, T: `ops.ts:313` | **-32601** | Checkpoints of a git-like shadow tree. `rollback.list` may answer `{"enabled":false}` |
| `rollback.list` | Checkpoints for the session's cwd; ``enabled: false`` when checkpointing is off. | owner | D: `slash-session-commands.ts:283` +3, T: `canonicalSessionCommands.ts:204` +1 | **-32601** | Checkpoints of a git-like shadow tree. `rollback.list` may answer `{"enabled":false}` |
| `rollback.restore` | Restore the working tree (or one file) to a checkpoint by hash or 1-based index. | owner | D: `slash-desktop-commands.ts:119` +1, T: `ops.ts:341` | **-32601** | Checkpoints of a git-like shadow tree. `rollback.list` may answer `{"enabled":false}` |
| `rollback.session_diff` | The classic CLI's /diff session: everything changed since the session's earliest retained checkpoint, as data for its terminal… | owner | none | **-32601** | No client source calls it |
| `runtime.describe` | Owner identity and the canonical capabilities a client may rely on. | owner | D: `relay.ts:989`, shared: `gateway-canonical.ts:12` +3 | **T1** | see T1 and Appendix A |
| `session.account_usage` | The /usage account blocks for this session's route: provider plan limits, then the Nous balance. | owner | T: `canonicalSessionCommands.ts:248` | **P2** | `/usage` account blocks; -32601 gives an error line in the TUI |
| `session.activate` | Attach the frontend to a live session without closing the previously focused one. | refused | D: `session-rpc-dispatcher.ts:158` +14, T: `submissionCore.ts:251` +3, shared: `gateway-canonical.ts:68` +2 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.active_list` | Live sessions in this process, insertion order (not a DB browser). | owner | D: `use-background-sync.ts:1164` +5, T: `activeSessionSwitcher.tsx:386` +3 | **T1** | see T1 and Appendix A |
| `session.archive` | Set/clear archived (soft-hide, messages kept) on a session + lineage; Desktop PATCH parity. | refused | D: `use-keybinds.ts:467` +15 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.automation` | The classic CLI's /goal, /subgoal, /loop, /heartbeat manager calls (state writes, the goal judge, quality gates), run by the… | owner | none | **-32601** | No client source calls it |
| `session.branch` | Fork a live session into a new stored child that shares the parent's history so far. | refused | D: `index.ts:2457` +5, T: `session.ts:388` | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.branch_stored` | Whole-session branch of a stored parent: the owning backend reads and copies the transcript, which never crosses the wire (a… | refused | D: `index.ts:2471` +4 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.branch_whole` | session.branch of the whole history without echoing the copied transcript back. | refused | D: `index.ts:2457` +3 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.close` | Tear down a live session (its stored row stays resumable). | refused | D: `index.ts:617` +5, T: `useSessionLifecycle.ts:228` +2 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.compress` | Manual /compress of an idle session, optionally focused on a topic. | refused | D: `types.ts:58` +5, T: `session.ts:316` | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.context_breakdown` | Cursor-style split of the context window by category. | owner | D: `use-context-breakdown.ts:177` | **P1** | Honest and useful. Errors: bounded retry, then a dark context meter (`use-context-breakdown.ts:177-205`) |
| `session.control` | Run one allowlisted goal / loop / subgoal / heartbeat action and return the exact resulting snapshot. | owner | D: `session-control.ts:877` | **P1** | Phone keeps the goal/heartbeat features? If not, -32601: the panel shows a failure state (`store/session-control.ts:769-790`) |
| `session.control.read` | Stable, allowlisted snapshot of one live session's goal / loop / heartbeat state. | owner | D: `session-control.ts:769` +1, T: `loopStatus.ts:23` +1 | **P1** | Phone keeps the goal/heartbeat features? If not, -32601: the panel shows a failure state (`store/session-control.ts:769-790`) |
| `session.create` | Mint a live session (agent builds after the reply); a DB row appears on the first prompt unless seeded. | owner | D: `new-session-tab.ts:16` +16, T: `launchOptions.ts:1` +1, shared: `gateway-canonical.ts:12` +10 | **T1** | see T1 and Appendix A |
| `session.cwd.set` | Change a live, idle session's working directory. | refused | D: `use-cwd-actions.ts:148` +2 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.delete` | Delete a stored session + transcripts; refused while it is live here. | refused | T: `useSessionDelete.ts:54` +1 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.detach` | Drop this connection's subscription; a stale subscription id answers detached=false. end_reason (snake_case): the viewer is… | owner | T: `useSessionDelete.ts:71` +2, shared: `gateway-types.ts:275` | **T1** | see T1 and Appendix A |
| `session.events.since` | Replay events after a seq watermark on WS reconnect; truncated means refetch state. | owner | D: `use-undelivered.ts:40` +2, shared: `json-rpc-gateway.ts:53` +2 | **T1** | see T1 and Appendix A |
| `session.events.stats` | Replay-buffer occupancy telemetry (ops/debug). | older handler | none | **-32601** | No client source calls it |
| `session.export` | The /save transcript rendered for the client to write (the gateway writes nothing). | owner | D: `slash-desktop-commands.ts:416`, T: `core.ts:616` +1 | **P1** | Return the rendered transcript; Desktop falls back on -32601 (`slash-desktop-commands.ts:416-422`) |
| `session.foreign.import` | Import a foreign session into this profile's history (idempotent per origin). | older handler | none | **-32601** | No client source calls it |
| `session.foreign.list` | One page of Claude Code / Codex sessions found on the serving backend. | older handler | none | **-32601** | No client source calls it |
| `session.foreign.preview` | Preview a foreign session's tail before importing it. | older handler | none | **-32601** | No client source calls it |
| `session.history` | The durable display transcript (ancestors included, row ids attached). | owner | D: `use-gateway-request.ts:254` +1 | **P1** | Durable display transcript, `{count, messages[]}`; trivial once REST history exists |
| `session.info` | Frozen launch policy projection of one local session. | owner | D: `model-controls-revision-fence-harness.tsx:202` +14, T: `createGatewayEventHandler.ts:1385` +3, shared: `gateway-types.ts:15` | **T1** | see T1 and Appendix A |
| `session.interrupt` | Stop the running turn (and streaming TTS); retires the crash-recovery marker. | owner | D: `hermes.ts:1014` +15, T: `turnController.ts:403` +1 | **T1** | see T1 and Appendix A |
| `session.list` | Human-facing stored sessions, most recent first (sub-agent / kanban sources denied). | owner | D: `canonical-chat.ts:42` +2, T: `activeSessionSwitcher.tsx:372` +5 | **T1** | see T1 and Appendix A |
| `session.most_recent` | Most recent human-facing session; errors fold into a null session_id. | older handler | T: `createGatewayEventHandler.ts:1194` | **T1** | see T1 and Appendix A |
| `session.mutate` | Revision-fenced, retry-idempotent session edit (rename, archive, sidebar, branch, delete, rewind, reset, model, reasoning,… | owner | D: `canonical-protocol.ts:384` +1, T: `useSessionDelete.ts:62` +3 | **T1** | see T1 and Appendix A |
| `session.prune` | Local operator only: the owner deletes the ended sessions `hermes sessions prune` selected, skipping busy sessions and… | owner | none | **-32601** | No client source calls it |
| `session.redirect` | Redirect the active turn (queued for the next turn while the agent is still building). | owner | D: `session-tile-actions.ts:524` +5, T: `useQueue.ts:33` +1, shared: `gateway-canonical.ts:63` +2 | **T1** | see T1 and Appendix A |
| `session.resume` | Attach to a stored session: reuse it if live here, else lazy / deferred / cold / eager rebuild. | owner | D: `session-rpc-dispatcher.ts:157` +40, T: `useSessionLifecycle.ts:789` +8, shared: `gateway-canonical.ts:68` +3 | **T1** | see T1 and Appendix A |
| `session.save` | Export the transcript to ~/.hermes/sessions/saved (classic /save). | owner | D: `slash-desktop-commands.ts:433`, T: `core.ts:643` | **P2** | Writes a file on the gateway host; -32601 shows an error line |
| `session.set_hidden` | Set/clear hidden (out of the default list, still resumable by its owner) on a session + lineage. | refused | none | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.stats` | The session.usage dict on demand: what main's classic CLI read off its agent. | owner | T: `canonicalSessionCommands.ts:239` +1, shared: `usage-tick.ts:3` | **P1** | Return the Appendix A shape with counters you really track |
| `session.status` | Rendered /status text for the session. | refused | D: `desktop-slash-commands.ts:412`, T: `core.ts:277` | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.steer` | Inject text into the next tool result without interrupting the turn. | owner | D: `session-tile-actions.ts:458` +9, T: `useQueue.ts:33` +4, shared: `gateway-canonical.ts:63` +2 | **T1** | see T1 and Appendix A |
| `session.title` | Read or set a live session's title; a title set before the row exists is queued. | refused | D: `session-actions-menu.tsx:184` +7, T: `useSessionLifecycle.ts:593` +2 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.transcript` | One page of a stored conversation's display rows across its compression lineage (live rows and rows a compaction archived,… | owner | none | **-32601** | No client source calls it |
| `session.undo` | Drop the last user turn (and everything after it) from an idle session. | refused | T: `core.ts:772` +1 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.usage` | Token / context / cost counters for the session (+ Nous credit lines when available). | refused | D: `session-info.ts:910` +1, T: `createGatewayEventHandler.ts:623` +2, shared: `usage-tick.ts:3` +1 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.workspace.move` | Re-home a stored session's workspace; git identity is replaced and a live agent follows. | refused | D: `canonical-protocol.ts:272` +5 | **-32601** | Exactly what the real shared gateway does. Desktop translates these to `session.mutate` / `session.resume` / `session.detach` before the wire (`canonical-protocol.ts:232-272,384-390`); never seen from a canonical client |
| `session.worktrees` | The git checkouts this conversation and its subagents ran commands or edited files in, one row per (folder, lane); folders… | owner | D: `use-session-worktrees.ts:82` +1 | **ANSWER** | `{"worktrees":[]}` |
| `setup.runtime_check` | Strict provider check through the same runtime resolution the agent uses on session creation. | owner | D: `runtime-readiness.ts:50` +3, T: `launchOptions.ts:62` | **T1** | see T1 and Appendix A |
| `setup.status` | Loose provider check: is ANY provider auth state discoverable for the (launch or named) profile. | owner | D: `runtime-readiness.ts:109`, T: `launchOptions.ts:53` +4 | **T1** | see T1 and Appendix A |
| `shared_metrics.desktop_connections` | Record one finished Desktop day of saved connections and connect outcomes; recorded=false keeps it. | older handler | D: `desktop-connection-metrics.ts:545` +1 | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_daily` | Record one finished Desktop day (mode use + button presses); recorded=false keeps it for a retry. | older handler | D: `desktop-metrics.ts:587` +2 | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_dislike` | Count one Desktop dislike signal (fire-and-forget; capped per signal per day; a no-op unless on). | older handler | D: `desktop-metrics.ts:1221` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_feature_use` | Count one Desktop area used today (fire-and-forget; once per area per UTC day; a no-op unless on). | older handler | D: `desktop-metrics.ts:1102` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_friction` | Count one Desktop friction event (fire-and-forget; capped per day; a no-op unless on). | older handler | D: `desktop-metrics.ts:1207` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_long_frames` | Record one finished Desktop day's long-frame histogram (uncapped); recorded=false keeps it for a retry. | older handler | D: `desktop-metrics-frames.ts:31` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.desktop_onboarding` | Count one Desktop first-run step transition, once per step+event; recorded=false keeps it for a retry. | older handler | D: `desktop-metrics.ts:1416` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.set` | Write both shared-metrics opt-ins at once (send requires collection) and reconcile consent windows. | older handler | D: `shared-metrics.ts:62` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.slash_command` | Count one user-typed slash command (fire-and-forget; a no-op unless shared metrics are on). | older handler | D: `slash.ts:1812`, T: `createSlashHandler.ts:28` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.startup_latency` | Record one client launch-to-ready latency (fire-and-forget; a no-op unless shared metrics are on). | older handler | D: `report-startup-latency.ts:4` +1, T: `startupLatency.ts:24` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shared_metrics.status` | Pure read of the focused profile's shared-metrics opt-ins (collection, upload, answered). | older handler | D: `guide.tsx:168` +2 | **ANSWER** | `{"enabled":false,"send":false,"decided":true}`. An error is treated as "do not ask" (`store/shared-metrics.ts:46-55`) |
| `shared_metrics.update_run` | Count one Desktop packaged self-update outcome (fire-and-forget; a no-op unless shared metrics are on). | older handler | D: `shared-metrics.ts:137` | **-32601** | Upstream product telemetry. Fire-and-forget; clients ignore failure |
| `shell.exec` | Run a safe (non-dangerous) shell command captured for ``!cmd`` / inline substitution. | owner | T: `useSubmission.ts:170` +2 | **P1** | Runs a safe command (`!cmd`) in the sandbox: `{stdout, stderr, code}`; the canonical form also takes `session_id`. -32601 gives an error line |
| `skills.manage` | Skills hub backend: list the profile's skills or search / browse / inspect / install from the hub. | older handler | T: `skillsHub.tsx:36` +7 | **P1** | Skills list/search/install (TUI). Desktop uses REST |
| `skills.reload` | Re-scan skill dirs; the pre-rendered ``output`` is what /reload skills prints. | owner | T: `ops.ts:112` | **P1** | Skills list/search/install (TUI). Desktop uses REST |
| `slash.exec` | Execute a slash command against the session's slash worker (or a live/plugin shortcut). | owner | D: `slash.ts:517` +8, T: `createGatewayEventHandler.ts:1552` +11 | **T1** | see T1 and Appendix A |
| `spawn_tree.list` | Saved spawn-tree snapshots, newest first. | older handler | T: `ops.ts:444` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `spawn_tree.load` | Read one saved spawn-tree snapshot (path must be under the spawn-trees root). | older handler | T: `ops.ts:480` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `spawn_tree.save` | Persist a finished delegation tree snapshot under the session's spawn-trees dir. | older handler | T: `createGatewayEventHandler.ts:934` | **-32601** | TUI-only convenience on the gateway host (clipboard, terminal art, paste files, learning timeline, saved spawn trees). User-triggered, one error line |
| `subagent.interrupt` | Hard-interrupt one owned child; ``found`` is false when it already finished. | owner | T: `agentsOverlay.tsx:801` | **P1** | Implement with subagents; otherwise -32601 (user-triggered error line) |
| `subagent.list` | Live children owned by this session (other sessions' children never leak). | owner | D: `use-subagent-snapshot.ts:62` +2, T: `useMainApp.ts:740` | **P1** | `{"subagents":[],"delegations":[],"outcomes":[]}` when none; errors swallowed (`useMainApp.ts:740`) |
| `subagent.roster` | Per-conversation counts of live delegated children and running background processes, limited to conversations stored in the… | older handler | D: `use-live-work-roster.ts:229` | **P1** | `{"sessions":[]}` or live counts. -32601: source marked unsupported (`use-live-work-roster.ts:229-240`) |
| `subagent.steer` | Queue steering text into a live delegated child owned by this session. | owner | T: `agentControls.tsx:22` | **P1** | Implement with subagents; otherwise -32601 (user-triggered error line) |
| `subagent.tail` | Last 16KB of an owned child's live transcript. | owner | D: `subagent-transcript.tsx:37`, T: `agentControls.tsx:120` | **P1** | Implement with subagents; otherwise -32601 (user-triggered error line) |
| `subscription.change` | Schedule a downgrade / same-price change or a period-end cancellation. | older handler | D: `api.ts:168`, T: `subscription.ts:126` +1 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `subscription.preview` | Chargeless quote of what a plan change would do (billing:manage). | older handler | D: `api.ts:163`, T: `subscription.ts:101` | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `subscription.resume` | Clear a scheduled downgrade / cancellation (re-enables recurring spend). | older handler | D: `api.ts:166`, T: `subscription.ts:121` | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `subscription.state` | Current plan, tier catalog and usage for the picker; fail-open when logged out. | older handler | D: `use-free-plan-limit.ts:122` +1, T: `subscription.ts:106` +1 | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `subscription.upgrade` | Prorate, charge and flip the plan (billing:manage, idempotent). | older handler | T: `subscription.ts:137` | **-32601** | Nous account and payments. Desktop turns any refusal into `{ok:false, refusal}` for its Billing page (`settings/billing/api.ts:137-147`) |
| `system.battery` | Host battery for the status bar; always resolves, ``available: false`` when unreadable. | older handler | T: `useBatteryPoll.ts:18` +2 | **P1** | `{"available":true,"percent":80,"plugged":false,"category":"good"}`: the phone can answer this better than any server. Polled by the TUI status bar |
| `terminal.resize` | Record the client's column width for server-side rendering. | older handler | T: `useMainApp.ts:822` | **-32601** | The TUI does not send it on a canonical gateway (`useMainApp.ts:818-823`) |
| `tools.configure` | Persist a toolset / MCP enable-disable change and rebuild the session agent so it takes effect now. | older handler | T: `ops.ts:831` | **P1** | `/tools` in the TUI; list grouped tool names |
| `tools.list` | Every toolset with its resolved tool names, flagged against the session's (or config's) enabled set. | older handler | none | **-32601** | No client source calls it |
| `tools.show` | The /tools listing grouped by toolset, including tools deferred behind the tool_search bridge. | owner | T: `canonicalSessionCommands.ts:319` +1 | **P1** | `/tools` in the TUI; list grouped tool names |
| `toolsets.list` | Toolset summaries (no tool names) for the desktop Toolsets tab. | older handler | none | **-32601** | No client source calls it |
| `usage.bars` | Two-bar dollar usage view shared by /usage, /topup and /subscription; fail-open to unavailable. | older handler | none | **-32601** | No client source calls it |
| `vault.add` | Add a login / payment / address item to the local vault. | older handler | D: `vault-settings.tsx:471` | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.list` | Metadata-only listing across the local vault and every unlocked password manager. | older handler | D: `preview-vault-picker.tsx:213` +1 | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.lock` | Forget a manager's session token (every manager when no name is given). | older handler | D: `vault-settings.tsx:339` | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.preview.fill` | Fill a saved login into the in-app browser tab the renderer pinned (never submits). | older handler | D: `preview-vault-picker.tsx:245` | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.remove` | Remove a local vault item by id. | older handler | D: `vault-settings.tsx:548` | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.source.set` | Enable or disable an external password manager (disabling also locks it). | older handler | D: `vault-settings.tsx:333` | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.sources` | Status of every login source (local vault + detected password managers). | older handler | D: `preview-vault-picker.tsx:214` +3 | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.unlock` | Unlock a password manager for this session with its master password. | older handler | D: `preview-vault-picker.tsx:302` +1 | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `vault.update` | Edit a local vault item in place (fields left out keep their stored values). | older handler | D: `vault-settings.tsx:169` +1 | **-32601** | Password vault for browser automation; settings page shows it as unsupported (`vault-settings.tsx:515`) |
| `verification.status` | Best known verification evidence for a cwd/session; read-only, never runs checks. | older handler | none | **-32601** | No client source calls it |
| `voice.record` | VAD-bounded push-to-talk; the transcript arrives as a voice.transcript event. | older handler | T: `createGatewayEventHandler.ts:1554` +1 | **-32601** | Host microphone and speaker for the TUI; user-triggered. Desktop voice uses REST/WS audio routes |
| `voice.toggle` | /voice parity: report, flip voice mode on/off, or toggle speech output. | older handler | T: `createGatewayEventHandler.ts:1553` +1 | **-32601** | Host microphone and speaker for the TUI; user-triggered. Desktop voice uses REST/WS audio routes |
| `voice.tts` | Speak text through the backend TTS engine (barge-in aware). | older handler | T: `voiceReadAloud.ts:32` +2 | **-32601** | Host microphone and speaker for the TUI; user-triggered. Desktop voice uses REST/WS audio routes |
| `wake.feed` | Push client-captured PCM into the armed detector (mic-less remote backends). | older handler | D: `wake-client-capture.ts:296` | **-32601** | Voice wake is a Desktop/host feature; `wake.status` failure is tolerated (`store/wake-word.ts`) |
| `wake.pause` | Release the mic (e.g. while the desktop's browser captures audio). | older handler | D: `wake-word.ts:737` | **-32601** | Voice wake is a Desktop/host feature; `wake.status` failure is tolerated (`store/wake-word.ts`) |
| `wake.resume` | Reclaim the mic after a pause; no-op if the listener isn't armed. | older handler | D: `wake-word.ts:766`, T: `createGatewayEventHandler.ts:1531` +2 | **-32601** | Voice wake is a Desktop/host feature; `wake.status` failure is tolerated (`store/wake-word.ts`) |
| `wake.start` | Arm the wake-word listener for the calling surface; refusals explain why. | older handler | D: `slash.ts:1361` +5, T: `createGatewayEventHandler.ts:1144` +1 | **ANSWER** | `{"started":false,"reason":"unsupported"}`. Called by the TUI at every boot through the noisy helper (`createGatewayEventHandler.ts:1144`) |
| `wake.status` | Everything a client needs to draw the wake-word state and decide whether to (re)arm. | older handler | D: `slash.ts:1340` +3, T: `wake.ts:122` | **-32601** | Voice wake is a Desktop/host feature; `wake.status` failure is tolerated (`store/wake-word.ts`) |
| `wake.stop` | Stop this surface's listener; persist also writes wake_word.enabled: false. | older handler | D: `slash.ts:1376` +8, T: `wake.ts:102` | **ANSWER** | `{"stopped":false,"disabled_persisted":false}`; user-triggered |
| `worker.adopt` | Adopt a registered execution after verifying the live producer claim. | owner | none | **-32601** | No client source calls it |
| `worker.persist` | Sequence-fenced typed persistence write from an adopted worker. | owner | none | **-32601** | No client source calls it |
| `worker.register` | Register a compute worker execution on an idle session. | owner | none | **-32601** | No client source calls it |

Totals: 37 T1, 52 P1, 2 P2, 9 fixed answers, 212 `-32601` (of which 16 are refused by the real gateway too and 47 have no caller in any client source).

---

## T3. Flags, versions and how clients branch

### T3a. `gateway.ready` payload

| Flag | Set to | Client behaviour |
|---|---|---|
| `session_authority` | `true` | selects the canonical protocol in Desktop (`client.ts:1405-1411`) and the TUI. Absent → legacy |
| `resumed_handshake` | `true` | client sends `client.hello` first; may fold watermarks on later connections (`json-rpc-channel.ts:835`, `json-rpc-gateway.ts:714`) |
| `heartbeat` | `true`, or `false` in battery saver | enables the 15 s ping and 45 s deadline |
| `replay_epoch` | process epoch | changed value → client drops its cursors, unless a per-session epoch matches |
| `replay_paging` | `true` if `max_bytes`/`more` implemented | client sends `max_bytes` / `replay_budget_bytes`. An older gateway that refuses extra keys must not advertise it (`json-rpc-gateway.ts:1125`) |
| `reply_surface` | `true` only if `prompt.submit.surface` is honoured | client adds a surface hint to prompts. Accepting and ignoring the field is safe |
| `change_events` | `true` if you push `sessions.changed` etc. | client stops polling lists: saves phone energy. If true you must really push |
| `skin`, `skin_etag` | minimal skin + hash | theme; unchanged etag skips a refetch |
| `skin_profile`, `profile_skins`, `observe_computer` | omit | |

### T3b. `client.capabilities` / `client.hello.capabilities_result`

| Key | Meaning when true | Phone |
|---|---|---|
| `server_requests: string[]` | methods the server may send | `["clarify"]`, plus `"secret"` if used |
| `declines_not_shown` | 4404 is understood as "window does not show it" | true |
| `canonical_clarify_batch` | client may set `clarify_batch:true` on submit and receive the batch `clarify` request | true only if implemented |
| `client_activity`, `client_activity_connection` | client sends `client.activity` presence reports | **false**: saves traffic. True only if you route notifications by presence |
| `project_sessions_paging` | `projects.*` paging | false |
| `device_bridge` | server can use a client's computer | false at first |
| `device_bridge_profiles / _connections / _allowlist / _hardware` | refinements | false |

### T3c. Contract versions

| Value | Where | Rule |
|---|---|---|
| `"hermes-gateway-v1"` | `info.desktop_protocol` in every snapshot and `session.info`; also the WS subprotocol | Desktop accepts as contract 8 (`apps/desktop/src/store/updates.ts:213-345`). Missing on canonical → "backend out of date" prompt |
| `8` | `info.desktop_contract` | legacy only (`tui_gateway/server.py:1363`) |
| `bot_mode_protocol: true` | `profiles.list` | means "this backend injects the teammate-messaging protocol into the system prompt itself". When `false`, Desktop's Bots pane **writes that protocol text into each profile's SOUL.md** (`hermes-bots/soul.ts:145-160`, `data.ts:1025-1027`). Send `true` (the contract default) so a Desktop never edits the phone's agent identity files |
| `install_id` | `/api/status`, `profiles.list` | stable backend identity |
| `auth_flows` | `/api/status` | `["cookie","native_pkce"]` enables native sign-in |
| OpenRPC doc `version: "1"` | file | not on the wire |

### T3d. `runtime.describe.capabilities`

Hermes lists `durable-admission-v1, event-replay-v1, local-cli-create-v1, acp-editor-policy-v1, acp-session-mcp-v1, clarify-batch-v1, plugin-rpc-v1, session-client-v1, session-transcript-v1, session-list-picker-v1, session-list-cursor-v1, client-identity-v1, client-activity-v1, slash-exec-attachments-v1` (`session_controls.py:788-797`). A phone should start with `["durable-admission-v1","event-replay-v1","session-client-v1","session-list-picker-v1","session-list-cursor-v1","client-identity-v1"]` and add others only when implemented.

---

## 14. Where documentation, contract and code disagree

| Topic | Says | Code does | Follow |
|---|---|---|---|
| Canonical method count | programmatic-integration.md: 53 | `x-canonical-methods` has 63 | code |
| Canonical events | the 83 `x-notifications` | six more are published: `session.updated`, `session.replay_gap`, `approval.request`, `approval.settled`, `clarify.request`, `clarify.settled` (`gateway/session_pending_controls.py`, `session_mutations.py:493`, `session_events.py:245`). OpenRPC only has `approval` / `clarify` as legacy server requests | code; schemas in A.2 |
| `message.complete` | closed payload without `content`, `admission_id`, `outcome` | all three are sent (`session_settlement_recovery.py:72-76`), and Desktop reads the canonical form | code |
| `tool.start` / `tool.complete` | closed, no `tool_call_id`, `tool_name`, `is_error` | all three are sent (`run_turn_progress.py:118-145`) | send both spellings |
| `session.info` event | `SessionLiveInfo` | canonical also publishes `{pending, authority_epoch, revision, execution_generation, queue_held, desktop_protocol}` (`session_authority.py:626-635`) | merge partial payloads, never replace |
| `session.active_list` | "live-session control of a standalone tui_gateway" (same doc) | listed under *Served by the gateway* and implemented for owners (`gateway/session_active_list.py`) | implement |
| `session.create.request_id` | optional in the schema | mandatory in effect | generate one |
| `UserDeviceDescriptor.os` | windows, macos, linux | same | see section 13 |

Consequence for Dart: **decode results and events leniently (ignore unknown keys, treat null as absent), encode strictly (only keys of the schema).** Results of closed models may gain keys in newer versions.

---

## 15. Conformance checklist

Run each against the real client, not only against a Dart peer.

1. TUI: `HERMES_TUI_GATEWAY_URL='ws://<phone>:9120/api/ws?token=…' hermes --tui`: no `error:` line at boot, new chat, tool turn, approval, Ctrl+C, `/model`, `/compress`, resume.
2. Desktop: add a machine by URL + token; "Test" passes; sidebar lists phone chats; open a 1 000-message chat; send; approve; Stop with a queued prompt, then resume; rename, pin, archive, delete, branch.
3. Webapp: the same through its relay, including a 25 MiB image.
4. Kill the phone's Wi-Fi during a stream for 10 s and for 5 min: no lost or duplicated text, `seq` strictly increasing, no second execution of the prompt.
5. Kill the app process during a tool call: the turn ends as `interrupted`, is not re-run, the queue survives.
6. Two clients on one chat: approval answered on one closes on the other; both see the same stream.
7. Retry `prompt.submit`, `session.create` and `session.mutate` with the same ids: one effect.
8. Unknown method → `-32601`; unknown `/api/x` → 404 with the exact text; wrong token → 401 / close 4401.
9. Dart client against `hermes gateway` (canonical) and a legacy `hermes serve` (`dashboard.sessions: legacy`).
10. Golden test: validate every emitted frame against the OpenRPC schemas, plus the additions of section 14.

---

## Appendix A. Exact schemas of the T1 contract

Rendered from `gateway-contract.openrpc.json`. Each type appears once. Canonical definitions take precedence over legacy ones of the same method. For anything not here see `/tmp/claude-0/s/995877524076/scratchpad/audit/hermes-wire-schemas.txt`.

### A.1 Canonical methods

```text
METHOD client.hello: params ClientHelloParams -> SessionResumedResult
ClientHelloParams (closed) {
  capabilities?: ClientCapabilitiesParams | null
  replay_epoch?: string | null
  watermarks?: map<string,integer>
  session_epochs?: map<string,string>
  session_profiles?: map<string,string>
  replay_budget_bytes?: integer(minimum=0) | null
}
ClientCapabilitiesParams (closed) {
  server_requests?: boolean = false
  desktop_local?: boolean = false
  client?: CanonicalClientIdentity | null
  device?: UserDeviceDescriptor | UserDeviceOff | null
}
CanonicalClientIdentity (closed) {
  name: string
  version?: string | null
  kind?: string | null
}
UserDeviceDescriptor (closed) {
  device_id: string(minLength=8,maxLength=64,pattern=^[A-Za-z0-9_-]+$)
  mode: "ask"|"always"
  os: "windows"|"macos"|"linux"
  os_version: string(maxLength=512)
  arch: string(maxLength=32)
  hostname: string(maxLength=512)
  username: string(maxLength=512)
  home: string(maxLength=512)
  shell: string(maxLength=512)
  shell_available: boolean
  cwd: string(maxLength=512)
  temp_dir: string(maxLength=512)
  computer_use?: boolean = false
  app_version?: string(maxLength=64) = ""
  hardware?: UserDeviceHardware | null
  off_profiles?: array<string(maxLength=128)>[..512] = []
  on_profiles?: array<string(maxLength=128)>[..512] | null
  connection_id?: string(maxLength=128) = ""
}
UserDeviceHardware (closed) {
  cpu?: string(maxLength=512) = ""
  cores?: integer(minimum=0,maximum=65536) = 0
  memory_gb?: integer(minimum=0,maximum=1048576) = 0
  gpus?: array<string(maxLength=512)>[..16] = []
}
UserDeviceOff (closed) {
  device_id: string(minLength=8,maxLength=64,pattern=^[A-Za-z0-9_-]+$)
  mode: "off"
  connection_id?: string(maxLength=128) = ""
}
SessionResumedResult (closed) {
  capabilities_result: ClientCapabilitiesResult
  skin_etag?: string = ""
  per_session_replay?: array<SessionReplaySnapshot>
  open_requests?: array<OpenRequestEntry>
}
ClientCapabilitiesResult (closed) {
  server_requests: array<string>
  declines_not_shown?: boolean = false
  canonical_clarify_batch?: boolean = false
  client_activity?: boolean = false
  client_activity_connection?: boolean = false
  project_sessions_paging?: boolean = false
  device_bridge?: boolean = false
  device_bridge_profiles?: boolean = false
  device_bridge_connections?: boolean = false
  device_bridge_allowlist?: boolean = false
  device_bridge_hardware?: boolean = false
}
SessionReplaySnapshot (closed) {
  events: array<CanonicalReplayEvent>
  latest_seq: integer
  last_sequence: integer
  epoch: string
  replay_epoch: string
  truncated: boolean
  snapshot_required: boolean
  count: integer
  more?: boolean | null
  open_requests?: array<OpenRequestEntry> | null
  session_id: string
  error?: string | null
}
CanonicalReplayEvent (closed) {
  type: string
  session_id: string
  payload: object
  replay_epoch: string
  seq: integer
  authority_epoch?: integer | null
  execution_generation?: integer | null
  admission_id?: string | null
}
OpenRequestEntry (closed) {
  id: string
  method: string
  params: object
}

METHOD runtime.describe: params RuntimeDescribeParams -> RuntimeDescribeResult
RuntimeDescribeParams = object
RuntimeDescribeResult (closed) {
  instance_id: string
  profile_id: string
  authority_epoch: integer
  capabilities: array<string>
  session_create: SessionCreateDescriptor
  skin?: SkinPayload | null
}
SessionCreateDescriptor (closed) {
  sources: array<string>
  parameters: array<string>
}
SkinPayload {
  name?: string = ""
  description?: string = ""
  colors?: map<string,string>
  light_colors?: map<string,string>
  dark_colors?: map<string,string>
  branding?: map<string,string>
  banner_logo?: string = ""
  banner_hero?: string = ""
  tool_prefix?: string = ""
  help_header?: string = ""
  profile?: string | null
}

METHOD session.create: params CanonicalCreateParams -> CanonicalSnapshot
CanonicalCreateParams (closed) {
  profile?: string | null
  request_id?: string | null
  source?: "cli"|"tui"|"gui"|"acp"|"tool"|"oneshot" = "cli"
  cwd?: string | null
  row_cwd?: string | null
  project_id?: string | null
  model?: string | null
  provider?: string | null
  base_url?: string | null
  api_key?: string | null
  toolsets?: array<string> | null
  reasoning?: string | null
  max_turns?: integer | string | null
  ignore_rules?: boolean = false
  yolo?: boolean = false
  safe_mode?: boolean = false
  ignore_user_config?: boolean = false
  skills?: array<string> | null
  checkpoints?: boolean = false
  accept_hooks?: boolean = false
  pass_session_id?: boolean = false
  editor?: object | null
  title?: string | null
  hidden?: boolean = false
  follow_profile_config?: boolean | null
  service_tier?: string | null
  cwd_explicit?: boolean | null
  run_budget?: number | null
  verbose?: boolean = false
  client_env?: map<string,string> | null
  client?: CanonicalClientIdentity | null
  cols?: integer | null
}
CanonicalSnapshot (closed) {
  session_id: string
  stored_session_id: string
  messages: array<TranscriptMessage>
  messages_omitted?: boolean | null
  display_messages?: array<TranscriptMessage> | null
  message_count: integer
  running: boolean
  turn_started_at?: number | null
  authority_epoch: integer
  replay_epoch: string
  last_sequence: integer
  subscription_id: string
  revision: integer
  execution_generation: integer
  pending: array<CanonicalPendingAdmission>
  queue_held?: boolean | null
  prompts: array<CanonicalPendingPrompt>
  info: CanonicalSnapshotInfo
  pending_connection?: ConnectionRequestPayload | null
  todo_state?: TodoState | null
  open_requests?: array<OpenRequestEntry> | null
}
TranscriptMessage {
  role: string
  text?: string | null
  content?: any | null
  tool_call_id?: string | null
  timestamp?: number | null
  row_id?: integer | null
  display_kind?: string | null
  display_metadata?: any | null
  name?: string | null
  context?: string | null
  args?: object | null
  labels?: array<ToolLabel> | null
  reasoning?: string | null
}
ToolLabel (closed) {
  kind: ToolLabelKind
  app: string
  action: string
  emoji: string
  text: string
  name: string
  preview?: string = ""
}
ToolLabelKind = "connector"|"mcp"|"tool"
CanonicalPendingAdmission (closed) {
  admission_id: string
  ref: CanonicalSessionRef
  sequence: integer
  status: "queued"|"started"|"unknown"|"terminal"
  outcome: string | null
  authority_epoch: integer
  execution_generation: integer | null
  cancelled_input_ids?: array<string> | null
  terminal_input_ids?: array<string> | null
  detached_hold?: CanonicalDetachedHold | null
  input_id: string
  text: string
  controls?: array<"steer"|"replace"> | null
  steering?: boolean | null
  client?: CanonicalClientLabel | null
  automation?: boolean | null
  display_kind?: "hidden" | null
}
CanonicalSessionRef (closed) {
  profile_id: string
  session_id: string
}
CanonicalDetachedHold (closed) {
  first_detected_at: number
  check_deadline_at: number
  remaining_s: number
}
CanonicalClientLabel (closed) {
  name: string
  version?: string | null
  kind?: string | null
}
CanonicalPendingPrompt (closed) {
  kind: "approval"|"clarify"
  prompt_id: string
  execution_generation: integer
  choices: array<string>
  command?: string | null
  description?: string | null
  approval_kind?: "command"|"access"|"network"|"schedule"|"schedule_edit" | null
  optional?: boolean | null
  edit?: object | null
  jobs?: array<ApprovalJob> | null
  question?: string | null
  multi_select?: boolean | null
  timeout_s?: integer | null
  created_at?: number | null
  deadline_at?: number | null
  remaining_s?: number | null
  restored?: boolean | null
  why?: string | null
  effect?: object | null
  file_diff?: ApprovalFileDiff | null
}
ApprovalJob (closed) {
  index: integer
  name?: string = ""
  summary?: string = ""
}
ApprovalFileDiff (closed) {
  path: string
  diff: string
  partial?: boolean = false
}
CanonicalSnapshotInfo (closed) {
  provider?: string | null
  tools?: map<string,array<string>> | null
  skills?: map<string,array<string>> | null
  mcp_servers?: array<McpServerStatus> | null
  version?: string | null
  release_date?: string | null
  update_behind?: any | null
  update_command?: string | null
  branch?: string | null
  project?: ProjectRef | null
  system_prompt?: string | null
  context_length?: integer | null
  enabled_toolsets?: array<string> | null
  tool_availability?: object | null
  tool_availability_warnings?: array<string> | null
  unknown_toolsets?: array<string> | null
  usage?: Usage | null
  desktop_protocol: "hermes-gateway-v1"
  source?: string | null
  model?: string | null
  lazy?: boolean | null
  profile_id?: string | null
  profile_name?: string | null
  cwd?: string | null
  terminal_backend?: string | null
  edit_approval_policy?: "ask"|"workspace_session"|"session" | null
  launch_request?: object | null
  client?: CanonicalClientLabel | null
  reasoning_effort?: string | null
  reasoning_effort_wire?: string | null
  service_tier?: string | null
  fast?: boolean | null
  title?: string | null
  archived?: boolean | null
  started_at?: number | null
  last_active_at?: number | null
  turn_started_at?: number | null
  yolo?: boolean | null
  approval_mode?: string | null
  api_mode?: string | null
  tool_count?: integer | null
  credential_hint?: string | null
  config_warning?: string | null
}
McpServerStatus {
  name?: string = ""
  status?: string | null
  tool_count?: integer | null
  error?: string | null
}
ProjectRef (closed) {
  id: string
  slug: string
  name: string
  primary_path?: string | null
}
Usage {
  model?: string = ""
  input?: integer = 0
  output?: integer = 0
  reasoning?: integer = 0
  prompt?: integer = 0
  completion?: integer = 0
  total?: integer = 0
  calls?: integer = 0
  compressions?: integer | null
  context_used?: integer | null
  context_max?: integer | null
  context_percent?: integer | null
  context_source?: string | null
  context_estimated?: boolean | null
  cache_hit_pct?: integer | null
  cache_read?: integer | null
  cache_write?: integer | null
  avg_latency_s?: number | null
  avg_tps?: number | null
  active_subagents?: integer | null
  dev_credits_spent_micros?: integer | null
  cost_usd?: number | null
  cost_status?: string | null
  plan_gauge?: PlanGauge | null
  cache_warm_until?: number | null
  cache_miss?: PromptCacheMiss | null
}
PlanGauge (closed) {
  id: string
  label: string
  used_bp: integer
  resets_at_ms?: integer | null
}
PromptCacheMiss (closed) {
  scope: string
  observed: string
  requests: integer
  expected: integer
  surprises: integer
  recached_tokens: integer
  written_tokens?: integer = 0
  writes_unknown?: integer = 0
  last?: PromptCacheMissReport | null
  children?: PromptCacheMissChildren | null
}
PromptCacheMissReport (closed) {
  at: number
  kind: string
  cause: string
  confidence: string
  read_tokens: integer
  write_tokens?: integer | null
  prompt_tokens: integer
  diverged_at: string
}
PromptCacheMissChildren (closed) {
  expected: integer
  surprises: integer
  written_tokens: integer
  last?: PromptCacheMissReport | null
}
ConnectionRequestPayload (closed) {
  op_id: string
  seq: integer
  deadline_at: number
  timeout_seconds: number
  targets: array<ConnectionOperationTarget>
  tool_call_id?: string | null
  display?: ConnectionDisplay | null
}
ConnectionOperationTarget (closed) {
  name: string
  kind: ConnectionTargetKind
  action: ConnectionTargetAction
  state: ConnectionTargetState
  resolved?: boolean | null
  detail?: string | null
  instructions?: string | null
  discovery_error?: string | null
  connect_url?: string | null
  connection_id?: string | null
  alias?: string | null
  attempt?: string | null
  required_env?: array<ConnectionTargetEnvField> | null
  launch?: ConnectionTargetLaunch | null
  tools?: array<string> | null
  tool_count?: integer | null
  tools_listing?: string | null
  server_instructions?: string | null
  update?: boolean | null
  disabled?: boolean | null
  removed?: boolean | null
  hint?: string | null
  display?: string | null
  description?: string | null
  tier?: CatalogTier | null
  platforms?: array<string> | null
  repo?: string | null
  sha?: string | null
  subdir?: string | null
  scan?: CatalogScan | null
  requires_hermes?: string | null
  has_desktop_half?: boolean | null
  target_profile?: string | null
  app_state?: CatalogAppState | null
  skill?: string | null
  phase?: InstallPhase | null
  approved?: CatalogApproved | null
  enabled?: boolean | null
  missing_env?: array<string> | null
  server_errors?: array<CatalogServerError> | null
  already_installed?: boolean | null
  upstream_repo?: string | null
}
ConnectionTargetKind = "connector"|"mcp"|"plugin"|"skill"
ConnectionTargetAction = "authorize"|"connect"|"disable"|"enable"|"install"|"reconnect"|"remove"
ConnectionTargetState = "pending"|"initiated"|"connected"|"skipped"|"failed"|"expired"|"not_connected"
ConnectionTargetEnvField (closed) {
  name: string
  required: boolean
  secret: boolean
  default: string
  prompt?: string | null
}
ConnectionTargetLaunch (closed) {
  kind: ConnectionTargetLaunchKind
  target: string
  env?: array<string> | null
  cwd?: string | null
  previous_target?: string | null
}
ConnectionTargetLaunchKind = "remote"|"stdio"
CatalogTier = "official"|"verified"|"community"
CatalogScan (closed) {
  status: CatalogScanStatus
  summary: string
}
CatalogScanStatus = "passed"|"warnings"|"failed"
CatalogAppState = "present"|"missing_app"|"app_not_running"|"unknown"
InstallPhase = "downloading"|"python_packages"|"loading_tools"
CatalogApproved (closed) {
  force: boolean
  enable: boolean
  ref?: string | null
}
CatalogServerError (closed) {
  name: string
  error: string
}
ConnectionDisplay (closed) {
  suggested: array<string>
}
TodoState (closed) {
  todos: array<object>
  revision: integer
}

METHOD session.resume: params CanonicalResumeParams -> CanonicalSnapshot
CanonicalResumeParams (closed) {
  profile?: string | null
  session_id?: string = ""
  title?: string | null
  latest?: "cli"|"tui" | null
  workspace?: string | null
  source?: string | null
  editor?: object | null
  api_key?: string | null
  defer_history?: boolean = false
  omit_messages?: boolean = false
  cols?: integer | null
  display_projection?: boolean = false
}

METHOD session.info: params CanonicalSessionInfoParams -> CanonicalSessionInfo
CanonicalSessionInfoParams (closed) {
  session_id: string
}
CanonicalSessionInfo {
  provider?: string | null
  tools?: map<string,array<string>> | null
  skills?: map<string,array<string>> | null
  mcp_servers?: array<McpServerStatus> | null
  version?: string | null
  release_date?: string | null
  update_behind?: any | null
  update_command?: string | null
  branch?: string | null
  project?: ProjectRef | null
  system_prompt?: string | null
  context_length?: integer | null
  enabled_toolsets?: array<string> | null
  tool_availability?: object | null
  tool_availability_warnings?: array<string> | null
  unknown_toolsets?: array<string> | null
  usage?: Usage | null
  source: string
  model?: string | null
  lazy: boolean
  profile_id: string
  desktop_protocol: string
  profile_name: string
  cwd?: string | null
  edit_approval_policy?: "ask"|"workspace_session"|"session" | null
  launch_request?: object | null
  client?: CanonicalClientLabel | null
  reasoning_effort?: string | null
  reasoning_effort_wire?: string | null
  service_tier?: string | null
  fast?: boolean | null
  title?: string | null
  archived?: boolean | null
  started_at?: number | null
  last_active_at?: number | null
  turn_started_at?: number | null
  yolo?: boolean | null
  approval_mode?: string | null
  api_mode?: string | null
  tool_count?: integer | null
  credential_hint?: string | null
  config_warning?: string | null
}

METHOD session.list: params CanonicalListParams -> CanonicalListResult
CanonicalListParams (closed) {
  profile?: string | null
  scope?: "live"|"stored" = "live"
  limit?: integer = 200
  title?: string | null
  include_hidden?: boolean = false
  workspace?: string | null
  picker?: boolean = false
  query?: string | null
  cursor?: string | null
}
CanonicalListResult (closed) {
  sessions: array<CanonicalSessionListRow>
  scope: "stored"|"live"
  next_cursor?: string | null
}
CanonicalSessionListRow (closed) {
  session_id: string
  id: string
  title: string
  source: string | null
  started_at: number | null
  message_count: integer
  running: boolean
  model?: string | null
  resolved_id?: string | null
  root_title?: string | null
  preview?: string | null
  last_reply?: string | null
  cwd?: string | null
  git_branch?: string | null
  workspace?: string | null
  last_active_at?: number | null
  pinned?: boolean | null
}

METHOD session.detach: params SessionDetachParams -> SessionDetachResult
SessionDetachParams (closed) {
  session_id: string
  subscription_id: string
  end_reason?: string | null
  reset_to_session_id?: string | null
}
SessionDetachResult (closed) {
  session_id: string
  subscription_id: string
  detached: boolean
}

METHOD session.mutate: params SessionMutateParams -> SessionMutateResult
SessionMutateParams (closed) {
  session_id: string
  request_id: string
  expected_revision: integer
  operation: string
  payload: object
  expected_generation?: integer | null
}
SessionMutateResult {
  session_id: string
  operation: string
  revision?: integer | null
}

METHOD session.events.since: params CanonicalEventsParams -> CanonicalEventsResult
CanonicalEventsParams (closed) {
  profile?: string | null
  session_id: string
  last_sequence?: integer = 0
  last_seen?: integer = 0
  replay_epoch?: string | null
  max_bytes?: integer(minimum=0) | null
}
CanonicalEventsResult (closed) {
  events: array<CanonicalReplayEvent>
  latest_seq: integer
  last_sequence: integer
  epoch: string
  replay_epoch: string
  truncated: boolean
  snapshot_required: boolean
  count: integer
  more?: boolean | null
  open_requests?: array<OpenRequestEntry> | null
}

METHOD session.interrupt: params CanonicalInterruptParams -> CanonicalInterruptResult
CanonicalInterruptParams (closed) {
  profile?: string | null
  session_id: string
  execution_generation: integer
  hold_queue?: boolean | null
}
CanonicalInterruptResult (closed) {
  ref: CanonicalSessionRef
  instance_id: string
  authority_epoch: integer
  revision: integer
  execution_generation: integer
  execution_state: "idle"|"running"|"waiting"|"unknown"|"terminal"
  hold_stored?: boolean | null
}

METHOD session.steer: params CanonicalCorrectionParams -> CanonicalCorrectionResult
CanonicalCorrectionParams (closed) {
  profile?: string | null
  session_id: string
  execution_generation: integer
  text: string
  voice_aside?: VoiceAside | null
  attachments?: array<CanonicalAttachment> | null
}
VoiceAside (closed) {
  spoken: boolean
  mode?: "live"|"chained" | null
}
CanonicalAttachment (closed) {
  path: string
  mime: string
}
CanonicalCorrectionResult = CanonicalCorrectionAck | CanonicalVoiceStopped
CanonicalCorrectionAck (closed) {
  status: "queued"|"redirected"|"rejected"
  text: string
  execution_generation: integer
  authority_epoch: integer
  delivered?: false | null
  submission_id?: string | null
}
CanonicalVoiceStopped (closed) {
  voice_stopped: true
}

METHOD session.redirect: params CanonicalCorrectionParams -> CanonicalCorrectionResult

METHOD session.stats: params SessionStatsParams -> SessionStats
SessionStatsParams (closed) {
  session_id: string
}
SessionStats (closed) {
  input_tokens: integer
  output_tokens: integer
  cache_read_tokens: integer
  cache_write_tokens: integer
  prompt_tokens: integer
  completion_tokens: integer
  total_tokens: integer
  reasoning_tokens: integer
  api_calls: integer
  last_prompt_tokens: integer
  context_tokens: integer
  context_length?: integer | null
  config_context_length?: integer | null
  context_source?: string | null
  compression_count: integer
  avg_latency_s?: number | null
  tokens_per_s?: number | null
  last_turn_tokens: integer
  rate_limit?: object | null
  active_subagents: integer
  model: string
  provider: string
  fallback_model?: string | null
  plan_gauge?: PlanGauge | null
  prompt_cache_warm_until?: number | null
  prompt_cache_miss?: PromptCacheMiss | null
}

METHOD prompt.submit: params CanonicalSubmitParams -> CanonicalSubmitResult
CanonicalSubmitParams (closed) {
  profile?: string | null
  session_id: string
  text: string
  submission_id?: string | null
  input_id?: string | null
  queued?: boolean = false
  interrupt_admission_id?: string | null
  attachments?: array<CanonicalAttachment> | null
  finite?: boolean = false
  unattended?: boolean = false
  hermes_launched?: boolean = false
  surface?: string | null
  voice_context?: string | null
  interrupted?: boolean = false
  voice_turn?: boolean = false
  voice_aside?: VoiceAside | null
  display_kind?: "hidden" | null
  title_preview?: string | null
  reply_to?: object | null
  turn_author?: CanonicalTurnAuthor | null
  api_text?: string | null
  goal_resume?: string | null
  model_override?: CanonicalModelOverride | null
  clarify_batch?: boolean = false
  observe_computer?: boolean = false
}
CanonicalTurnAuthor (closed) {
  id?: string | null
  name?: string | null
  is_bot?: boolean = false
  origin?: string | null
}
CanonicalModelOverride (closed) {
  model: string
  provider?: string | null
  reasoning?: string | null
}
CanonicalSubmitResult = AdmissionStatus | CanonicalVoiceStopped
AdmissionStatus (closed) {
  admission_id: string
  ref: CanonicalSessionRef
  sequence: integer
  status: "queued"|"started"|"unknown"|"terminal"
  outcome: string | null
  authority_epoch: integer
  execution_generation: integer | null
  cancelled_input_ids?: array<string> | null
  terminal_input_ids?: array<string> | null
}

METHOD prompt.receipt: params PromptReceiptParams -> PromptReceiptResult
PromptReceiptParams (closed) {
  session_id: string
  admission_id: string
  include_result?: boolean | null
}
PromptReceiptResult (closed) {
  admission_id: string
  ref: CanonicalSessionRef
  sequence: integer
  status: "queued"|"started"|"unknown"|"terminal"
  outcome: string | null
  authority_epoch: integer
  execution_generation: integer | null
  cancelled_input_ids?: array<string> | null
  terminal_input_ids?: array<string> | null
  result?: any | null
  usage?: object | null
  steer_evidence?: "consumed"|"needs_confirmation"|"unknown" | null
}

METHOD prompt.cancel: params PromptCancelParams -> AdmissionStatus
PromptCancelParams (closed) {
  session_id: string
  admission_id?: string | null
  input_id?: string | null
  admission_ids?: array<string> | null
  input_ids?: array<string> | null
}

METHOD prompt.replace_queued: params CanonicalReplaceQueuedParams -> AdmissionStatus
CanonicalReplaceQueuedParams (closed) {
  profile?: string | null
  session_id: string
  admission_id: string
  submission_id: string
  text: string
  surface?: "desktop"|"tui"|"cli" | null
  attachments?: array<CanonicalAttachment> | null
  display_kind?: "hidden" | null
  title_preview?: string | null
  reply_to?: object | null
}

METHOD prompt.steer_queued: params CanonicalSteerQueuedParams -> AdmissionStatus
CanonicalSteerQueuedParams (closed) {
  profile?: string | null
  session_id: string
  admission_id: string
}

METHOD prompt.resume_queue: params CanonicalSessionParams -> CanonicalSessionHandle
CanonicalSessionParams (closed) {
  profile?: string | null
  session_id: string
}
CanonicalSessionHandle (closed) {
  ref: CanonicalSessionRef
  instance_id: string
  authority_epoch: integer
  revision: integer
  execution_generation: integer
  execution_state: "idle"|"running"|"waiting"|"unknown"|"terminal"
}

METHOD prompt.resolve_unknown: params PromptResolveUnknownParams -> AdmissionStatus
PromptResolveUnknownParams (closed) {
  session_id: string
  admission_id: string
  execution_generation: integer
}

METHOD prompt.history.add: params PromptHistoryAddParams -> PromptHistoryAddResult
PromptHistoryAddParams (closed) {
  profile?: string | null
  text: string
}
PromptHistoryAddResult (closed) {
  ok: boolean
  remembered: boolean
}

METHOD prompt.history.list: params ProfileParams -> PromptHistoryListResult
ProfileParams (closed) {
  profile?: string | null
}
PromptHistoryListResult (closed) {
  entries: array<string>
}

METHOD approval.respond: params CanonicalApprovalParams -> PromptResponseResult
CanonicalApprovalParams (closed) {
  profile?: string | null
  session_id: string
  execution_generation: integer
  prompt_id: string
  choice: string
  include?: array<integer> | null
}
PromptResponseResult (closed) {
  status: "resolved"|"already_resolved"
  prompt_id: string
}

METHOD clarify.respond: params ClarifyRespondParams -> PromptResponseResult
ClarifyRespondParams (closed) {
  session_id: string
  execution_generation: integer
  prompt_id: string
  answer: string
}

METHOD clarify.lock: params ClarifyLockParams -> ClarifyLockResult
ClarifyLockParams (closed) {
  request_id: string
  question_id: string
  answer?: any = ""
  profile?: string | null
}
ClarifyLockResult (closed) {
  status: ClarifyLockStatus
  remaining?: array<string> | null
}
ClarifyLockStatus = "ok"|"expired"

METHOD config.get: params ConfigGetParams -> CanonicalConfigGetResult
ConfigGetParams (closed) {
  profile?: string | null
  key: string
  cwd?: string | null
  session_id?: string | null
}
CanonicalConfigGetResult (closed) {
  value?: string | boolean | null
  display?: string | null
  tool_progress?: string | null
  model?: string | null
  provider?: string | null
  providers?: array<ConfigProviderRef> | null
  home?: string | null
  cwd?: string | null
  branch?: string | null
  config?: object | null
  prompt?: string | null
  mtime?: number | null
  mcp_rev?: string | null
  key?: string | null
  scope?: string | null
  options?: array<"normal"|"fast"|"auto"|"cold"|"ultrafast"> | null
}
ConfigProviderRef {
  id: string
  label: string
  aliases?: array<string>
  authenticated?: boolean = false
}

METHOD config.set: params CanonicalConfigSetParams -> ConfigSetResult
CanonicalConfigSetParams (closed) {
  profile?: string | null
  session_id?: string | null
  key: string
  value?: any
  confirm_expensive_model?: boolean | null
  scope?: "session"|"global" | null
}
ConfigSetResult (closed) {
  key: string
  value?: string | boolean | null
  warning?: string | null
  confirm_required?: boolean | null
  confirm_message?: string | null
  scope?: string | null
  deferred?: boolean | null
  tool_progress?: string | null
  cwd?: string | null
  branch?: string | null
  history_reset?: boolean | null
  info?: SessionLiveInfo | null
}
SessionLiveInfo {
  model?: string = ""
  provider?: string = ""
  reasoning_effort?: string = ""
  reasoning_effort_wire?: string = ""
  service_tier?: string = ""
  fast?: boolean = false
  yolo?: boolean = false
  approval_mode?: string = "manual"
  tools?: map<string,array<string>>
  skills?: map<string,array<string>>
  cwd?: string = ""
  branch?: string | null
  project?: ProjectRef | null
  terminal_backend?: string = ""
  personality?: string = ""
  running?: boolean = false
  turn_started_at?: number | null
  title?: string = ""
  stored_session_id?: string = ""
  desktop_contract?: integer | string | null
  version?: string = ""
  release_date?: string = ""
  update_behind?: any | null
  update_command?: string = ""
  usage?: Usage | null
  profile_name?: string | null
  mcp_servers?: array<McpServerStatus>
  system_prompt?: string | null
  credential_warning?: string | null
  lazy?: boolean | null
}

METHOD image.attach_bytes: params ImageAttachBytesParams -> CanonicalAttachedImageResult
ImageAttachBytesParams (closed) {
  session_id: string
  profile?: string | null
  content_base64?: string | null
  data?: string | null
  filename?: string | null
  ext?: string | null
}
CanonicalAttachedImageResult (closed) {
  name?: string | null
  width?: integer | null
  height?: integer | null
  token_estimate?: integer | null
  attached: boolean
  path?: string | null
  count?: integer | null
  remainder?: string | null
  text?: string | null
  bytes?: integer | null
  message?: string | null
  mime: string
}

METHOD profiles.list: params CanonicalProfilesParams -> CanonicalProfilesResult
CanonicalProfilesParams (closed) {
  profile?: string | null
  include_sessions?: boolean = true
}
CanonicalProfilesResult (closed) {
  profiles: array<CanonicalProfileRow>
  bot_mode_protocol?: boolean = true
  install_id?: string = ""
}
CanonicalProfileRow (closed) {
  name: string
  path: string
  is_default?: boolean = false
  model?: string | null
  provider?: string | null
  description?: string = ""
  display_name?: string = ""
  display_name_from_machine?: boolean = false
  skill_count?: integer = 0
  previous_names?: array<string>
  last_session?: ProfileCanonicalSession | null
  worker_session?: ProfileWorkerSession | null
  canonical_session?: ProfileCanonicalSession | null
  ui_meta_revisions?: map<string,integer>
  ui_meta?: object | null
  has_avatar?: boolean = false
}
ProfileCanonicalSession (closed) {
  id: string
  resolved_id: string
  root_title?: string = ""
  title?: string = ""
  preview?: string = ""
  started_at?: number | integer = 0
  last_active?: number | integer = 0
  message_count?: integer = 0
  live_message_count?: integer | null
}
ProfileWorkerSession (closed) {
  id: string
  source?: string = ""
  title?: string = ""
  last_active?: number | integer = 0
}

METHOD shell.exec: params CanonicalShellExecParams -> ShellExecResult
CanonicalShellExecParams (closed) {
  session_id: string
  command: string
  profile?: string | null
}
ShellExecResult (closed) {
  stdout: string
  stderr: string
  code: integer
}

METHOD command.observe: params CommandObserveParams -> CommandObserveResult
CommandObserveParams (closed) {
  session_id: string
  name: string
  arg?: string | null
  profile?: string | null
}
CommandObserveResult (closed) {
  queued: boolean
}

```

### A.2 Canonical events missing from the OpenRPC document (written from source)

```text
EVENT approval.request            (gateway/session_pending_controls.py:47-91)
  kind: "approval"
  prompt_id: string
  execution_generation: integer
  command: string
  description: string
  choices: array<"once"|"deny"|"session"|"always">      once and deny always present
  approval_kind?: "access"|"network"|"schedule"|"schedule_edit"     omitted for a plain command
  jobs?: array<{index: integer, name: string, summary: string}>     answered with include:[index]
  runs_on?: string
  boundary?: ApprovalBoundary
  why?: string
  effect?: ApprovalEffect
  file_diff?: {path: string, diff: string, partial?: boolean}
  edit?: object                                          then choices is ["once","deny"]
  timeout_s?: integer
  created_at?: number, deadline_at?: number              epoch seconds, both or neither
  optional?: true

EVENT clarify.request             (same file :93-107)
  kind: "clarify"
  prompt_id: string
  execution_generation: integer
  question: string
  choices: array<string>                                 may be empty (free text)
  multi_select: boolean
  timeout_s?, created_at?, deadline_at?                  as above

EVENT approval.settled | clarify.settled
  prompt_id: string
  execution_generation: integer

EVENT session.replay_gap          (gateway/session_events.py:244-246) no seq in params
  replay_epoch: string
  latest_seq: integer

EVENT session.updated             one of
  the session.mutate receipt      {session_id, revision, execution_generation, operation, ...projection}
  {session_id, operation:"archive", archived:true}       (gateway/session_viewer_close.py:85)
  {status:"confirmation_required", confirm, confirm_message, payload, committed_model, committed_provider?}
  {status:"refused", operation, reason, target_model?, model?, provider?}      (gateway/session_deferred_pick.py)
```

### A.3 Methods whose wire model is the shared one

```text
METHOD client.capabilities: params ClientCapabilitiesParams -> ClientCapabilitiesResult

METHOD client.activity: params ClientActivityParams -> EmptyResult
ClientActivityParams (closed) {
  sessions: array<string(minLength=1,maxLength=256)>[..16]
  idle_seconds: number(minimum=0)
  basis: "system"|"page"
  can_alert?: boolean | null
  away?: boolean = false
}
EmptyResult = object

METHOD ping: params PingParams -> PingResult
PingParams = object
PingResult (closed) {
  pong: boolean
}

METHOD session.active_list: params SessionActiveListParams -> SessionActiveListResult
SessionActiveListParams (closed) {
  profile?: string | null
  current_session_id?: string | null
}
SessionActiveListResult (closed) {
  sessions: array<SessionActiveItem>
}
SessionActiveItem (closed) {
  current: boolean
  id: string
  last_active: number
  message_count: integer
  model: string
  preview: string
  session_key: string
  source?: string | null
  started_at: number
  status: LiveSessionStatus
  title: string
  turn_started_at?: number | null
}
LiveSessionStatus = "idle"|"starting"|"waiting"|"working"|"streaming"|"resuming"

METHOD session.history: params SessionHistoryParams -> SessionHistoryResult
SessionHistoryParams (closed) {
  session_id: string
  profile?: string | null
}
SessionHistoryResult (closed) {
  count: integer
  messages: array<TranscriptMessage>
  fork_after_row_id?: integer | null
}

METHOD session.most_recent: params SessionMostRecentParams -> SessionMostRecentResult
SessionMostRecentParams (closed) {
  profile?: string | null
}
SessionMostRecentResult (closed) {
  session_id: string | null
  title?: string | null
  started_at?: number | null
  source?: string | null
}

METHOD approval.pending: params ApprovalPendingParams -> ApprovalPendingResult
ApprovalPendingParams (closed) {
  session_id: string
  profile?: string | null
}
ApprovalPendingResult (closed) {
  approvals: array<PendingApproval>
}
PendingApproval {
  request_id?: string | null
  command?: string | null
  description?: string | null
  pattern_key?: string | null
  pattern_keys?: array<string> | null
  allow_permanent?: boolean | null
  allow_session?: boolean | null
  smart_denied?: boolean | null
  choices?: array<string> | null
  tool_name?: string | null
  kind?: string | null
  jobs?: array<ApprovalJob> | null
  runs_on?: string | null
  boundary?: ApprovalBoundary | null
  why?: string | null
  file_diff?: ApprovalFileDiff | null
  rule_proposal?: RuleProposal | null
}
ApprovalBoundary {
  host: "tool_host"|"device"
  availability: "verified"|"configured"|"unavailable"|"unknown"
  mounts: ApprovalBoundaryMounts
  network: ApprovalBoundaryNetwork
}
ApprovalBoundaryMounts {
  scope: "host"|"device"|"listed"|"unknown"
  source: "verified"|"configured"|"unknown"
  paths?: array<string> | null
  host_access?: boolean | null
}
ApprovalBoundaryNetwork {
  policy: "unrestricted"|"on"|"off"|"unknown"
  source: "verified"|"configured"|"unknown"
}
RuleProposal (closed) {
  kind: "command_patterns"
  scope: "profile"
  pattern_keys: array<string>
}

METHOD approval.received: params ApprovalReceivedParams -> ApprovalReceivedResult
ApprovalReceivedParams (closed) {
  session_id: string
  profile?: string | null
  request_id: string
}
ApprovalReceivedResult (closed) {
  acknowledged: boolean
}

METHOD setup.status: params ProfileParams -> SetupStatusResult
SetupStatusResult (closed) {
  provider_configured?: boolean | null
  ready?: boolean | null
  free_tier_account?: boolean | null
  free_tier_route?: boolean | null
  other_providers?: boolean | null
  inference_provider?: string | null
  profile?: string | null
  ok?: boolean | null
  error?: string | null
  error_code?: string | null
  retryable?: boolean | null
  retry_after?: integer | null
}

METHOD setup.runtime_check: params SetupRuntimeCheckParams -> SetupRuntimeCheckResult
SetupRuntimeCheckParams (closed) {
  profile?: string | null
  provider?: string | null
}
SetupRuntimeCheckResult (closed) {
  ok: boolean
  provider?: string | null
  model?: string | null
  source?: string | null
  error?: string | null
  error_code?: string | null
  free_tier_route?: boolean | null
  profile?: string | null
}

METHOD onboarding.state: params OnboardingStateParams -> OnboardingRunStateResult
OnboardingStateParams (closed) {
  profile?: string | null
  assume_fresh?: boolean = false
  sessionless?: boolean = false
}
OnboardingRunStateResult (closed) {
  run: boolean
  eligible: boolean
  session_id?: string | null
  run_id?: string | null
  step?: "preferences"|"model" = "preferences"
  started?: boolean = false
}

METHOD commands.catalog: params CommandsCatalogParams -> CommandsCatalogResult
CommandsCatalogParams (closed) {
  session_id?: string | null
  profile?: string | null
}
CommandsCatalogResult (closed) {
  pairs?: array<array<string>>
  sub?: map<string,array<string>>
  canon?: map<string,string>
  commands?: map<string,CommandCatalogMeta>
  categories?: array<CommandCategory>
  skills?: map<string,SkillCatalogEntry>
  skill_count?: integer = 0
  warning?: string = ""
  plugin_discovery_error?: string = ""
  plugin_commands?: map<string,string>
  plugin_busy_commands?: array<string>
  retired?: map<string,string>
}
CommandCatalogMeta (closed) {
  argument_mode?: ArgumentMode | null
  desktop?: string | null
  desktop_subcommands?: array<string> | null
  slash_exec?: boolean | null
}
ArgumentMode = "options"|"text"|"mixed"
CommandCategory (closed) {
  name: string
  pairs?: array<array<string>>
}
SkillCatalogEntry (closed) {
  usage?: integer = 0
  origin?: string = "local"
}

METHOD slash.exec: params SlashExecParams -> SlashExecResult
SlashExecParams (closed) {
  session_id: string
  command: string
  profile?: string | null
  ask_owner?: string | null
  attachments?: array<SideAttachment> | null
}
SideAttachment (closed) {
  path: string
  mime: string
}
SlashExecResult (closed) {
  output?: string | null
  warning?: string | null
  type?: DispatchType | null
  target?: string | null
  message?: string | null
  notice?: string | null
  goal_resume?: string | null
  display?: string | null
  name?: string | null
  status?: string | null
  attachments_used?: boolean | null
}
DispatchType = "exec"|"alias"|"plugin"|"send"|"skill"|"prefill"

METHOD command.dispatch: params CommandDispatchParams -> CommandDispatchResult
CommandDispatchParams (closed) {
  name: string
  arg?: string | null
  session_id?: string | null
  profile?: string | null
}
CommandDispatchResult (closed) {
  type: DispatchType
  output?: string | null
  target?: string | null
  message?: string | null
  notice?: string | null
  goal_resume?: string | null
  display?: string | null
  name?: string | null
  status?: string | null
}

METHOD complete.slash: params CompleteSlashParams -> CompleteSlashResult
CompleteSlashParams (closed) {
  text?: string | null
  session_id?: string | null
  profile?: string | null
}
CompleteSlashResult (closed) {
  items?: array<CompletionItem>
  replace_from?: integer | null
}
CompletionItem (closed) {
  text: string
  display?: string = ""
  meta?: string = ""
  kind?: string | null
}

METHOD complete.path: params CompletePathParams -> CompletionItemsResult
CompletePathParams (closed) {
  profile?: string | null
  word?: string | null
  cwd?: string | null
  session_id?: string | null
}
CompletionItemsResult (closed) {
  items?: array<CompletionItem>
}

METHOD model.options: params ModelOptionsParams -> ModelOptionsResult
ModelOptionsParams (closed) {
  profile?: string | null
  picker_usage?: boolean = false
  session_id?: string | null
  explicit_only?: boolean = false
  include_unconfigured?: boolean = false
  refresh?: boolean = false
}
ModelOptionsResult (closed) {
  providers: array<ModelOptionProvider>
  model?: string = ""
  provider?: string = ""
  serving_fallback?: PickerFallbackRoute | null
}
ModelOptionProvider {
  slug: string
  name: string
  models?: array<string>
  total_models?: integer | null
  is_current?: boolean | null
  is_user_defined?: boolean | null
  source?: string | null
  aliases?: array<string> | null
  api_url?: string | null
  auth_type?: string | null
  authenticated?: boolean | null
  key_env?: string | null
  warning?: string | null
  featured_models?: array<string> | null
  capabilities?: map<string,ModelCapabilities> | null
  pricing?: map<string,ModelPricing> | null
  pricing_pending?: boolean | null
  usage_pending?: boolean | null
  free_tier?: boolean | null
  free_tier_pending?: boolean | null
  free_tier_row?: boolean | null
  unavailable_models?: array<string> | null
  plan_usage?: PlanUsage | null
  usage_multipliers?: map<string,number> | null
  usage_basis?: string | null
  usage_basis_name?: string | null
  usage_free_models?: array<string> | null
  limit?: ProviderLimit | null
  usage?: ProviderUsage | null
}
ModelCapabilities (closed) {
  fast: boolean
  ultrafast?: boolean = false
  daybreak?: boolean = false
  context_window?: integer | null
  reasoning: boolean
  can_disable_reasoning?: boolean | null
  persistent_reasoning?: boolean = false
  reasoning_efforts?: array<string> | null
}
ModelPricing (closed) {
  input: string
  output: string
  cache?: string | null
  free: boolean
  discount_percent?: integer | null
  was_input?: string | null
  was_output?: string | null
}
PlanUsage (closed) {
  kind: string
  plan?: string | null
  gauges?: array<PlanUsageGauge>
  subscription_model_ids?: array<string>
  featured_model_ids?: array<string>
  paused_reason?: string | null
  credits_pay?: boolean | null
}
PlanUsageGauge (closed) {
  label: string
  left_fraction: number
  style: string
  resets_at_ms?: integer | null
  scope?: string = "all"
  title?: string = ""
}
ProviderLimit (closed) {
  scope: "account"|"models"
  resets_at?: string | null
  models?: map<string,string> | null
}
ProviderUsage (closed) {
  windows?: array<ProviderUsageWindow>
  accounts?: array<ProviderUsageAccount> | null
  last_known?: ProviderUsageLastKnown | null
  on_demand?: boolean | null
  unavailable?: boolean | null
  model_shares?: array<ProviderUsageShare> | null
  display_mode?: "low_only"|"persistent" | null
  precision?: integer | null
  warn_used_percent?: number | null
  danger_used_percent?: number | null
  show_unavailable?: boolean | null
  summary_label?: string | null
}
ProviderUsageWindow (closed) {
  label: string
  used_percent: number
  resets_at?: string | null
  scope?: "account"|"model" = "account"
}
ProviderUsageAccount (closed) {
  id: string
  label?: string = ""
  windows?: array<ProviderUsageWindow>
  state: "ready"|"limited"|"unknown"|"unavailable"
  resets_at?: string | null
}
ProviderUsageLastKnown (closed) {
  windows: array<ProviderUsageWindow>
  as_of: string
  expires_at: string
  reason: "throttled"|"failed"
  retry_at: string
}
ProviderUsageShare (closed) {
  model_id: string
  percent: number
}
PickerFallbackRoute (closed) {
  model: string
  provider: string
}

METHOD file.attach: params FileAttachParams -> FileAttachResult
FileAttachParams (closed) {
  session_id: string
  profile?: string | null
  path?: string | null
  data_url?: string | null
  name?: string | null
  staged_upload?: StagedFileUpload | null
}
StagedFileUpload (closed) {
  install_id: string
  path: string
  profile_home: string
}
FileAttachResult (closed) {
  attached: boolean
  name: string
  path: string
  ref_path: string
  ref_text: string
  uploaded: boolean
}

METHOD media.attach_bytes: params MediaAttachBytesParams -> AttachedMediaResult
MediaAttachBytesParams (closed) {
  session_id: string
  profile?: string | null
  content_base64?: string | null
  data?: string | null
  filename?: string | null
  ext?: string | null
}
AttachedMediaResult (closed) {
  attached: boolean
  kind?: "audio"|"video" | null
  path?: string | null
  mime?: string | null
  name?: string | null
  count?: integer | null
  bytes?: integer | null
  remainder?: string | null
  text?: string | null
  message?: string | null
}

METHOD session.context_breakdown: params SessionContextBreakdownParams -> SessionContextBreakdownResult
SessionContextBreakdownParams (closed) {
  session_id: string
  profile?: string | null
}
SessionContextBreakdownResult (closed) {
  categories: array<ContextCategory>
  context_max: integer
  context_percent: integer
  context_used: integer
  estimated_total: integer
  context_estimated: boolean
  context_source: string
  model: string
  context_files?: array<ContextFileSource> = []
  prompt_cache?: PromptCacheWindow | null
  prompt_cache_miss?: PromptCacheMiss | null
}
ContextCategory (closed) {
  color: string
  id: string
  label: string
  tokens: integer
}
ContextFileSource (closed) {
  label: string
  path: string
  chars: integer
  est_tokens: integer
  loaded: boolean
  status: string
}
PromptCacheWindow (closed) {
  guaranteed_until: number | null
  estimated_until: number | null
  tier: string | null
  confidence: string
  reason: string
  refreshed_at?: number | null
  coverage?: map<string,number> = {}
  warming_off?: boolean = false
  tier_pending?: boolean = false
  learned?: string | null
}

METHOD process.list: params ProcessListParams -> ProcessListResult
ProcessListParams (closed) {
  session_id: string
  profile?: string | null
}
ProcessListResult (closed) {
  processes?: array<ProcessEntry>
}
ProcessEntry {
  session_id: string
  command?: string = ""
  cwd?: string | null
  pid?: integer | null
  owner_task_id?: string | null
  started_at?: string | null
  uptime_seconds?: integer | null
  status?: string = "running"
  output_preview?: string = ""
  output_tail?: string | null
  session_scoped?: boolean | null
  watch_patterns?: array<string> | null
  watch_hit?: boolean | null
  notify_on_complete?: boolean | null
  exit_code?: integer | null
  exited_at?: number | null
  started_epoch?: number | null
  completion_reason?: string | null
  detached?: boolean | null
}

METHOD subagent.list: params SessionParams -> SubagentListResult
SessionParams (closed) {
  session_id: string
  profile?: string | null
}
SubagentListResult (closed) {
  subagents?: array<SubagentSnapshot>
  delegations?: array<FailedDelegation>
  outcomes?: array<DelegationOutcome>
}
SubagentSnapshot (closed) {
  subagent_id: string
  parent_id?: string | null
  depth?: integer | null
  goal?: string | null
  delegation_id?: string | null
  task_index?: integer | null
  model?: string | null
  started_at?: number | null
  status?: SubagentStatus | null
  tool_count?: integer | null
  last_tool?: string | null
  accepting_steer?: boolean | null
  child_session_id?: string | null
}
SubagentStatus = "queued"|"running"|"completed"|"failed"|"error"|"timeout"|"interrupted"
FailedDelegation (closed) {
  delegation_id: string
  task_index?: integer = 0
  status: string
  goal?: string = ""
  error?: string | null
  dispatched_at?: number | null
  completed_at?: number | null
}
DelegationOutcome (closed) {
  delegation_id: string
  task_index: integer
  status: string
}

METHOD delegation.status: params ProfileParams -> DelegationStatusResult
DelegationStatusResult (closed) {
  active: array<ActiveSubagent>
  paused: boolean
  max_spawn_depth: integer
  max_concurrent_children: integer
}
ActiveSubagent {
  subagent_id: string
  parent_id?: string | null
  depth?: integer | null
  goal?: string | null
  delegation_id?: string | null
  model?: string | null
  started_at?: number | null
  status?: string | null
  tool_count?: integer | null
  owner_agent_session_id?: string | null
}

METHOD system.battery: params SystemBatteryParams -> SystemBatteryResult
SystemBatteryParams (closed) {
  profile?: string | null
}
SystemBatteryResult (closed) {
  available: boolean
  percent?: integer | null
  plugged?: boolean | null
  category?: BatteryCategory = "dim"
}
BatteryCategory = "good"|"warn"|"bad"|"critical"|"dim"

METHOD provider.auth.status: params ProviderAuthStatusParams -> ProviderAuthStatusResult
ProviderAuthStatusParams (closed) {
  profile?: string | null
}
ProviderAuthStatusResult (closed) {
  providers: array<ProviderAuthChangedPayload>
}
ProviderAuthChangedPayload (closed) {
  provider: string
  provider_label: string
  status: "healthy"|"stale"|"absent"
  cli_command: string
  checked_at: number
  reason?: string | null
  detail?: string | null
  profile?: string | null
}

METHOD wake.start: params WakeStartParams -> WakeStartResult
WakeStartParams (closed) {
  surface?: string | null
  persist?: boolean | null
  client_capture?: boolean | null
  session_id?: string | null
  profile?: string | null
  persist_if?: string | null
}
WakeStartResult (closed) {
  started: boolean
  reason?: string | null
  hint?: string | null
  phrase?: string | null
  provider?: string | null
  owner_surface?: string | null
  enabled_persisted?: boolean | null
  persist_error?: string | null
  persist_if?: string | null
  capture?: string | null
  sample_rate?: integer | null
  frame_length?: integer | null
  unheard?: array<WakeUnheardPhrase> | null
}
WakeUnheardPhrase (closed) {
  phrase: string
  profile: string
  reason: string
  taken_by?: string | null
}

```

### A.4 Server-to-client requests

```text
REQUEST approval: params ApprovalRequestParams -> ApprovalResult
ApprovalRequestParams {
  session_id: string
  request_id: string
  command?: string = ""
  description?: string = ""
  choices?: array<ApprovalChoice>
  allow_permanent?: boolean | null
  allow_session?: boolean | null
  smart_denied?: boolean | null
  tool_name?: string | null
  gateway_session_id?: string | null
  kind?: ApprovalKind | null
  path?: string | null
  access?: ApprovalAccessLevel | null
  host?: string | null
  label?: string | null
  risk?: string | null
  jobs?: array<ApprovalJob> | null
  runs_on?: string | null
  boundary?: ApprovalBoundary | null
  why?: string | null
  rule_proposal?: RuleProposal | null
  effect?: ApprovalEffect | null
  file_diff?: ApprovalFileDiff | null
}
ApprovalChoice = "once"|"session"|"always"|"deny"
ApprovalKind = "command"|"access"|"network"|"schedule"|"schedule_edit"
ApprovalAccessLevel = "read"|"read_write"
ApprovalEffect (closed) {
  action: ApprovalEffectAction
  recipients?: array<string>
  account?: string | null
  reversible?: boolean | null
  unreadable?: array<string>
}
ApprovalEffectAction = "send"|"draft"|"delete"
ApprovalResult (closed) {
  choice: ApprovalChoice
  all?: boolean | null
  reason?: string | null
  include?: array<integer> | null
}

REQUEST clarify: params ClarifyRequestParams -> ClarifyResult
ClarifyRequestParams (closed) {
  session_id: string
  questions: array<ClarifyQuestion>
  answers?: map<string,string | null> | null
  owner?: string | null
}
ClarifyQuestion (closed) {
  qid: string
  question: string
  choices?: array<string> | null
  multi_select?: boolean = false
}
ClarifyResult (closed) {
  answers?: map<string,string | null> | null
  outcome?: "submitted"|"timed_out"|"cancelled" | null
}

REQUEST secret: params SecretRequestParams -> ValueResult
SecretRequestParams (closed) {
  session_id: string
  env_var: string
  prompt: string
  metadata?: object | null
}
ValueResult (closed) {
  value: string
}

REQUEST sudo: params SudoRequestParams -> ValueResult
SudoRequestParams (closed) {
  session_id: string
  command?: string = ""
}

REQUEST device.authorize: params DeviceAuthorizeRequestParams -> DeviceAuthorizeResult
DeviceAuthorizeRequestParams (closed) {
  session_id: string
  device_id: string
  profile?: string(minLength=1,maxLength=200) | null
  tool: string(maxLength=64)
  summary: string(maxLength=500)
  detail?: string(maxLength=1000000) | null
  tool_call_id?: string(maxLength=200) | null
}
DeviceAuthorizeResult (closed) {
  grant?: string(maxLength=200) | null
  scope?: "once"|"session" | null
  expires_in_s?: integer | null
  denied?: boolean | null
  reason?: string(maxLength=500) | null
}

REQUEST device.exec: params DeviceExecRequestParams -> DeviceExecResult
DeviceExecRequestParams (closed) {
  session_id: string
  device_id: string
  profile?: string(minLength=1,maxLength=200) | null
  exec_id: string(minLength=1,maxLength=64)
  grant: string(maxLength=200)
  command: string
  login?: boolean = false
  timeout_s?: integer(minimum=1,maximum=86400) = 180
  stdin?: string | null
  cwd?: string(maxLength=4096) | null
}
DeviceExecResult (closed) {
  output: string
  exit_code: integer
  truncated?: boolean = false
}

REQUEST device.cancel: params DeviceCancelRequestParams -> DeviceCancelResult
DeviceCancelRequestParams (closed) {
  session_id: string
  device_id: string
  profile?: string(minLength=1,maxLength=200) | null
  exec_id: string(minLength=1,maxLength=64)
}
DeviceCancelResult (closed) {
  cancelled: boolean
}

REQUEST device.release: params DeviceReleaseRequestParams -> DeviceReleaseResult
DeviceReleaseRequestParams (closed) {
  session_id: string
  device_id: string
  profile?: string(minLength=1,maxLength=200) | null
  grant: string(maxLength=200)
}
DeviceReleaseResult (closed) {
  released?: boolean = true
}

```

### A.5 Events

```text
EVENT gateway.ready: params GatewayReadyPayload -> -
GatewayReadyPayload (closed) {
  skin: SkinPayload
  change_events: boolean
  replay_epoch: string
  heartbeat?: boolean | null
  session_authority?: boolean | null
  reply_surface?: boolean | null
  observe_computer?: boolean | null
  skin_etag?: string = ""
  skin_profile?: string | null
  profile_skins?: map<string,SkinPayload> | null
  resumed_handshake?: boolean | null
  replay_paging?: boolean | null
}

EVENT message.start: params MessageStartPayload -> -
MessageStartPayload (closed) {
  display_kind?: string | null
  display_text?: string | null
  notification_category?: string | null
  text?: string | null
  turn_id?: string | null
  user_text?: string | null
  user_attachment_refs?: array<string> | null
  user_submission_id?: string | null
  user_prompt_deferred?: boolean | null
  user_prompt_batch?: boolean | null
}

EVENT message.delta: params MessageDeltaPayload -> -
MessageDeltaPayload (closed) {
  text: string | null
  rendered?: string | null
  verbose?: boolean | null
  turn_id?: string | null
  segment?: integer | null
  offset?: integer | null
}

EVENT message.interim: params MessageInterimPayload -> -
MessageInterimPayload (closed) {
  text: string
  already_streamed: boolean
  turn_id?: string | null
  segment?: integer | null
}

EVENT message.complete: params MessageCompletePayload -> -
MessageCompletePayload (closed) {
  text?: string | any = ""
  usage?: Usage | null
  status?: TurnStatus | null
  reasoning?: string | null
  warning?: string | null
  response_previewed?: boolean | null
  response_reused?: boolean | null
  response_transformed?: boolean | null
  billing?: BillingBlock | null
  failure_reason?: string | null
  rendered?: string | null
  error?: string | null
  recoverable?: boolean | null
  error_surface?: ErrorSurface | null
  partial?: boolean | null
  persisted_turn?: PersistedTurn | null
  paused?: boolean | null
  unsaved?: string | null
}
TurnStatus = "complete"|"error"|"interrupted"
BillingBlock (closed) {
  provider: string
  provider_label: string
  model: string
  billing_url: string | null
  is_nous: boolean
  message: string
  unverified?: boolean | null
}
ErrorSurface {
  layer: string
  code: string
  retryable: boolean
  provider?: string | null
  model?: string | null
  resets_at?: number | null
  billing_url?: string | null
  org_id?: string | null
  usage_limit?: UsageLimit | null
}
UsageLimit (closed) {
  gauge_id: string
  scope: string
  limit_name: string
  resets_at_ms?: integer | null
  message: string
  suggestions?: array<UsageLimitSuggestion>
  credits?: UsageLimitCredits | null
  current_model?: string = ""
}
UsageLimitSuggestion (closed) {
  model: string
  label: string
  note: string
  provider?: string = "nous"
}
UsageLimitCredits (closed) {
  action: string
}
PersistedTurn (closed) {
  row_ids: array<integer>
  complete: boolean
  user_row_id?: integer | null
  final_assistant_row_id?: integer | null
  user_row_ids?: array<integer> | null
  submission_id?: string | null
}

EVENT reasoning.delta: params StreamDeltaPayload -> -
StreamDeltaPayload (closed) {
  text: string
  rendered?: string | null
  verbose?: boolean | null
}

EVENT reasoning.available: params StreamDeltaPayload -> -

EVENT thinking.delta: params StreamDeltaPayload -> -

EVENT tool.generating: params ToolGeneratingPayload -> -
ToolGeneratingPayload (closed) {
  name: string
}

EVENT tool.start: params ToolStartPayload -> -
ToolStartPayload (closed) {
  tool_id: string
  name: string
  context?: string | null
  args?: object | null
  args_text?: string | null
  preview?: string | null
  labels?: array<ToolLabel> | null
}

EVENT tool.progress: params ToolProgressPayload -> -
ToolProgressPayload (closed) {
  tool_id: string
  name: string
  progress: number
  total?: number | null
  percent?: integer | null
  message?: string | null
}

EVENT tool.complete: params ToolCompletePayload -> -
ToolCompletePayload (closed) {
  tool_id: string
  name: string
  args?: object | null
  duration_s?: number | null
  result?: any
  summary?: string | null
  result_text?: string | null
  inline_diff?: string | null
  todos?: array<any> | null
  revision?: integer | null
  labels?: array<ToolLabel> | null
  image_path?: string | null
}

EVENT todo.updated: params TodoUpdatedPayload -> -
TodoUpdatedPayload (closed) {
  todos: array<any>
  revision: integer
}

EVENT status.update: params StatusUpdatePayload -> -
StatusUpdatePayload (closed) {
  kind: string
  text: string
}

EVENT session.info: params SessionLiveInfo -> -

EVENT session.usage: params SessionUsagePayload -> -
SessionUsagePayload (closed) {
  usage?: Usage | null
  input_tokens?: integer | null
  output_tokens?: integer | null
  cache_read_tokens?: integer | null
  cache_write_tokens?: integer | null
  prompt_tokens?: integer | null
  completion_tokens?: integer | null
  total_tokens?: integer | null
  reasoning_tokens?: integer | null
  api_calls?: integer | null
  last_prompt_tokens?: integer | null
  context_tokens?: integer | null
  context_length?: integer | null
  config_context_length?: integer | null
  context_source?: string | null
  compression_count?: integer | null
  avg_latency_s?: number | null
  tokens_per_s?: number | null
  last_turn_tokens?: integer | null
  rate_limit?: object | null
  active_subagents?: integer | null
  model?: string | null
  provider?: string | null
  fallback_model?: string | null
  plan_gauge?: PlanGauge | null
  prompt_cache_warm_until?: number | null
  prompt_cache_miss?: PromptCacheMiss | null
}

EVENT session.title: params SessionTitlePayload -> -
SessionTitlePayload (closed) {
  session_id: string
  title: string
}

EVENT sessions.changed: params SessionsChangedPayload -> -
SessionsChangedPayload {
  profiles?: array<string> | null
  changes?: array<ProfileSessionsChangePayload> | null
  full_refresh?: boolean | null
  broadcast_id?: string | null
}
ProfileSessionsChangePayload (closed) {
  profile: string
  seq: integer
  session_ids?: array<string> | null
  deleted_ids?: array<string> | null
  full_refresh?: boolean = false
  tree_changed?: boolean = false
}

EVENT approval.cancelled: params ApprovalCancelledPayload -> -
ApprovalCancelledPayload (closed) {
  session_id: string
  stored_session_id: string
  reason: string
  cancelled_count: integer
  request_ids: array<string>
}

EVENT request.cancel: params RequestCancelPayload -> -
RequestCancelPayload (closed) {
  id: string
  method: string
  reason: string
}

EVENT error: params ErrorPayload -> -
ErrorPayload (closed) {
  message: string
  code?: string | null
  error_surface?: ErrorSurface | null
}

EVENT background.complete: params SideAgentCompletePayload -> -
SideAgentCompletePayload (closed) {
  task_id: string
  text: string
  question?: string | null
}

EVENT btw.complete: params SideAgentCompletePayload -> -

EVENT subagent.start: params SubagentEventPayload -> -
SubagentEventPayload (closed) {
  goal: string
  task_count: integer
  task_index: integer
  subagent_id?: string | null
  parent_id?: string | null
  child_session_id?: string | null
  delegation_id?: string | null
  depth?: integer | null
  model?: string | null
  tool_count?: integer | null
  toolsets?: array<string> | null
  input_tokens?: integer | null
  output_tokens?: integer | null
  reasoning_tokens?: integer | null
  api_calls?: integer | null
  files_read?: array<string> | null
  files_written?: array<string> | null
  output_tail?: array<SubagentOutputTailEntry> | null
  tool_name?: string | null
  text?: string | null
  status?: SubagentStatus | null
  summary?: string | null
  duration_seconds?: number | null
  tool_preview?: string | null
}
SubagentOutputTailEntry (closed) {
  tool: string
  preview: string
  is_error: boolean
}

EVENT subagent.progress: params SubagentEventPayload -> -

EVENT subagent.complete: params SubagentEventPayload -> -

EVENT skin.changed: params SkinPayload -> -

```

