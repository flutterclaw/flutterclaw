# Hermes conformance lab: how to run it, what the real gateway does on the wire

Audience: the Dart engineers building the FlutterClaw Hermes gateway, client and phone node.
Everything marked **[M]** was measured here against a running gateway; `file:line` refers to `/home/user/nousresearch/hermes-agent` (read-only), commit `03c5a0cdb689c5e3ef92aca6bb24964ca8ed01f9`, version 1.0.6. The lab runs the same version from its own clone, `/home/user/lab/hermes/src` (tag v1.0.6). Contracts in full: `hermes-wire.md`, `hermes-wire-schemas.txt`. Authentication theory: `hermes-auth.md`. This file is the measured truth; where it disagrees with those, section 12 says so.

Companion files:

| File | What |
|---|---|
| `/tmp/claude-0/s/995877524076/scratchpad/audit/hermes-lab-catalog.md` | Observed payload shape plus a real example for each of the events, server requests, methods and errors in the traces (copy of `/home/user/lab/hermes/traces/CATALOG.md`) |
| `/home/user/lab/hermes/schemas.json` | JSON Schema of the gateway's own pydantic contracts: 275 `METHODS`, 63 `CANONICAL_METHODS`, 21 `SERVER_REQUESTS`, 83 `EVENTS`, 1 `CANONICAL_NAMESPACES`. Keys: `name, params, result, doc`. Use it to generate Dart types and to validate frames in tests |
| `/home/user/lab/hermes/traces/` | Golden traces (section 4) |

Rule for name clashes: when a method exists in both `METHODS` and `CANONICAL_METHODS`, the session authority (native `/api/ws`) serves the **canonical** one.

## 1. Summary for implementers

1. Every real Hermes client that can run on Linux works headless here and can be pointed at any URL: **Hermes Desktop (Electron, real binary)**, **Webapp**, **TUI**, **Python CLI**, plus the shared TypeScript client. Commands in section 3. Use them as the acceptance test of the Dart gateway.
2. `bin/compare.py GOLDEN CANDIDATE` diffs two traces by JSON shape, error code and event order. Run the scenario driver against the Dart gateway, then compare (section 5).
3. The wire is JSON-RPC 2.0 over `/api/ws`. The server speaks first (`gateway.ready`), the client answers with `client.hello`. `desktop_protocol` is `"hermes-gateway-v1"`.
4. **Approvals are events, not server requests**, on this wire; batched clarify and everything `device.*` are server requests.
5. A phone can act for a remote Hermes in two ways, both proven here end to end: the `device.*` bridge (needs a real bash) and the official `hermes-mobile-app-connector` HTTP queue (typed calendar, location, contacts, alarms). The second needs no shell and should come first.
6. After a reconnect, replay arrives in `client.hello`, but **live events resume only after `session.resume`** on the new socket.
7. `session.list` has two disjoint scopes; a client that asks only for one misses chats.

## 2. The lab

Root `/home/user/lab/hermes`. Nothing is installed outside it.

```bash
cd /home/user/lab/hermes
bin/lab.sh mock-start            # mock LLM, http://127.0.0.1:18999/v1
bin/lab.sh gw-start home         # loopback gateway: webapp/WS 127.0.0.1:9120, API server 127.0.0.1:8642
bin/lab.sh gw-start home-auth    # gated gateway (password):   0.0.0.0:9121,           API server 127.0.0.1:8643
bin/lab.sh status
bin/lab.sh gw-stop home-auth; bin/lab.sh gw-stop home; bin/lab.sh mock-stop
bin/lab.sh reset home            # wipe state, keep config.yaml and .env (stops the gateway first)
```

`gw-start` runs `HERMES_HOME=$LAB/<home> hermes gateway run -v --no-supervise` with the lab's venv and waits for `GET /api/status`. Logs and pid files are in `logs/`. Source `labenv.bash` for `LAB`, `HERMES_HOME`, `PATH`, `NO_PROXY`, `PW` (Playwright path) and `lc` (curl for loopback; never type an unquoted `--noproxy *`).

| | `home` | `home-auth` |
|---|---|---|
| Bind | 127.0.0.1:9120 | 0.0.0.0:9121 |
| Credential | contents of `home/webapp/session-token` (new file per home) | user `lab`, password `lab-password-12345` |
| API server key | `lab-api-server-key-0123456789` | `lab-api-server-key-9876543210` |

These credentials exist only in the lab. The password was set with `echo PW | HERMES_HOME=$LAB/home-auth hermes webapp password --username lab --password-stdin`, which stores `dashboard.basic_auth.{username,password_hash,secret}`.

Relevant config (`home/config.yaml`): `model: {provider: custom:mock, default: mock-1}`, `approvals: {mode: manual, timeout: 120}`, `webapp: {enabled, host, port}`, `terminal: {backend: local, cwd: …/work}`.

### 2.1 Mock LLM keywords

Put them in the prompt. The mock is deterministic; without a keyword it answers `Mock reply to: <prompt>`.

| Keyword | Effect |
|---|---|
| `[[reason]]` | streams reasoning first (use model `mock-2-reasoning` for effort settings) |
| `[[tool]]`, `[[tools2]]` | one terminal call; two parallel calls |
| `[[danger]]`, `[[danger2]]` | `rm -rf` on a lab directory: raises an approval |
| `[[clarify]]`, `[[clarify2]]` | one question; two questions, second multi-select |
| `[[slow]]`, `[[slowtool]]`, `[[bg]]`, `[[todo]]`, `[[markdown]]` | long stream, long command, background command, todo tool, rich text |
| `[[400]] [[401]] [[429]] [[429once]] [[500]] [[503]] [[empty]]` | provider failures (`[[empty]]` takes about 45 s of retries) |
| `[[device:terminal\|write\|read\|patch\|search\|find\|long\|danger\|bg\|agent\|all]]` | tools with `device:"user"` |
| `[[json:NAME {args}]]` | call any tool with literal arguments |

## 3. Real clients, headless, against any URL

All of these were run against the lab gateway through the recording proxy (`bin/proxy.sh start LISTEN_PORT TARGET_PORT OUT.jsonl`, `bin/proxy.sh stop LISTEN_PORT`). To test the Dart gateway put its host and port in place of the lab's. `T` is the token the server accepts in `?token=`.

| Client | Command | Result [M] |
|---|---|---|
| **Hermes Desktop** (Electron 44.12.1, Xvfb :99) | `bin/desktop.sh start http://HOST:PORT "$T"`, then `node driver/desktop.cjs OUTDIR 'click:get to work' 'hello' …`; `bin/desktop.sh stop` | chat, device consent card, two `device.exec`, approval card: all worked |
| **Webapp** in Chromium, served by the gateway | `L=$(bin/webapp-link.sh PORT); node driver/webapp.cjs "$L" OUTDIR 'click:get to work' 'hello'` | chat, reasoning, approval, clarify, `/status` |
| **Webapp as a client of a remote gateway** | `python3 bin/webapp_remote.py URL oauth USER PASS` or `… URL token T` (prints a connection id), `POST /api/gateway-connections/{id}/primary`, then open the Webapp of the lab gateway | both modes: chat worked. The bundle comes from the lab, the data from the remote URL |
| **TUI** | `HERMES_HOME=$LAB/clients/tui-home HERMES_TUI_GATEWAY_URL="ws://HOST:PORT/api/ws?token=$T" node src/ui-tui/dist/entry.js`, driven with `bin/pty_run.py OUT SECONDS 'wait:RE' 'send:TEXT' 'key:enter' 'snap:' -- cmd` | chat, approval, clarify, `/status` |
| **Python CLI, one shot** (fastest smoke test) | `HERMES_HOME=$LAB/clients/cli-home HERMES_TUI_GATEWAY_URL="ws://HOST:PORT/api/ws?token=$T" hermes chat -q 'prompt'` | worked on loopback and on the gated listener (token = access token) |
| **Python CLI, interactive** | same environment plus `HERMES_TUI=0`, `hermes --cli` | worked; needs a model configured in its own home |
| **Shared TypeScript client** (the class Desktop extends) | `src/ui-tui/node_modules/.bin/tsx driver/scenarios.mts all` | section 5 |

Notes:

* `hermes -z` against a remote URL fails with `invalid_params`: it sends `unattended:true`, which the native wire refuses. Use `chat -q`.
* Desktop without `HERMES_DESKTOP_HERMES_ROOT` starts its installer (it clones the project). `bin/desktop.sh` sets the root and the Python path, and an isolated `HOME`, `HERMES_HOME` and user data directory under `clients/`.
* Desktop builds: `node scripts/build.mjs` in `src/apps/desktop` (done). It also starts a local gateway of its own under `clients/desktop-home`, which outlives the window (`desktop.sh stop` ends it); the remote is the "primary" because of `HERMES_DESKTOP_REMOTE_URL` + `HERMES_DESKTOP_REMOTE_TOKEN`. The URL without a token is an error (`apps/desktop/electron/desktop-remote-route.ts:220`).
* The official **mobile app is closed source** and has no build here, so nothing about it could be tested.

### 3.1 What each client calls at start-up

`python3 bin/methods.py traces/clients/NAME.jsonl` prints the exact list with counts and examples. A gateway that wants the client to work must answer these; an unimplemented RPC method should answer `-32601`.

**Desktop** (order of first use): `GET /api/health`, `/api/profiles`, `/api/config[?include_defaults]`, `/api/audio/voice-live/status`, `/api/status`, `/api/actions/hermes-update/status?lines`, `/api/hermes/update/check`, `/api/config/defaults`, `POST /api/sessions/owner-backfill` body `{}`, then the socket `/api/ws?token=` with `Origin: file://`, then `GET /api/profiles/active`, `/api/model/info`, `/api/fs/default-cwd`, `/api/git/status?path`, `/api/chat/workspaces?scan`, `/api/profiles/sessions/sidebar?recents_limit&cron_limit&messaging_limit&recents_exclude&messaging_exclude&recents_profile`, `/api/cron/jobs`, `/api/config/issues`, `/api/tools/terminal/backends`, `/api/profiles/sessions?archived&limit&min_messages&offset&order`, `/api/sessions/{id}`. Most carry `?profile=default`. Header `X-Hermes-Session-Token` in token mode, `Authorization: Bearer` in sign-in mode.

**Desktop RPC**: `client.hello`, `client.capabilities` (client), `client.capabilities` (device), `profiles.list {include_sessions:false}`, `inbox.list {limit:200}`, `mcp.servers.status`, `setup.status`, `setup.runtime_check`, `free_tier.status`, `config.get {key:"approvals.mode"}`, `model.options {explicit_only:true}`, `pet.info`, `subagent.roster`, `i18n.languages`, `session.active_list`, `wake.status`, `prompt.history.list`, `shared_metrics.startup_latency`, `shared_metrics.status`, `provider.auth.status`, `projects.tree`. When a chat opens: `prompt.history.add`, `session.create {source:"gui", request_id, cwd, cwd_explicit, service_tier, profile}`, `session.resume {defer_history:true, omit_messages:true}`, `subagent.list`, `process.list`, `session.control.read`, `approval.pending`, `commands.catalog`, `client.activity`, `prompt.submit {surface:"desktop"}`.

**Webapp**: the same, plus `/api/ui-preferences`, `/api/gateway-connections`, `/api/desktop-plugins/{root,list}`, `/api/profiles/{name}/soul`, `/api/skills`, `/api/messaging/platforms`, `/api/tools/toolsets`, `/api/sessions/{id}/timeline?limit`, RPC `groups.list_all`, `projects.list`, `display.status`, `bot_relay.roster.sync`.

**TUI** does **not** send `client.hello`. It sends `client.capabilities {server_requests:true}` and `runtime.describe`, then `provider.auth.status`, `config.get` (`full`, `voice`, `mtime`, `busy`), `commands.catalog`, `setup.status`, `session.create {source:"tui"}`, `session.control.read`, `subagent.list`, `process.list`, `session.list`, `pet.info.meta`, `wake.start`, `prompt.submit {input_id, surface:"tui"}`, and on exit `session.detach {end_reason:"tui_shutdown"}`.

**CLI `chat -q`**: `runtime.describe`, `session.create {source:"oneshot", row_cwd, client_env}`, `config.set`, `provider.auth.status`, `prompt.submit {finite:true}`, `session.stats`, `prompt.receipt`, `session.detach`. Privacy: the CLI sends **its whole process environment** in `client_env`. Do not log it.

`runtime.describe` must be right for the TUI and CLI: they refuse to create a session when their source is missing from `session_create.sources` (`apps/shared/src/gateway-canonical.ts:42`). Real answer:

```json
{"instance_id":"02f2…","profile_id":"/home/user/lab/hermes/home","authority_epoch":3,
 "capabilities":["durable-admission-v1","event-replay-v1","local-cli-create-v1","acp-editor-policy-v1","acp-session-mcp-v1","clarify-batch-v1","plugin-rpc-v1","session-client-v1","session-transcript-v1","session-list-picker-v1","session-list-cursor-v1","client-identity-v1","client-activity-v1","slash-exec-attachments-v1"],
 "session_create":{"sources":["acp","cli","gui","oneshot","tool","tui"],"parameters":["…"]},"skin":{"…":"…"}}
```

### 3.2 Remote connection flow used by the Webapp and Desktop [M]

`traces/clients/webapp-remote.jsonl`, sign-in mode, as the remote server sees it:

1. `GET /api/status` with no credential (must be public and answer `auth_required`, `auth_flows`).
2. Browser: `GET /auth/native/authorize?code_challenge&code_challenge_method=S256&redirect_uri=http://127.0.0.1:PORT/…&state` gives 302 to `/login`, then `POST /auth/password-login`.
3. `POST /auth/native/token {code, code_verifier}` (sent by `python-httpx`).
4. `GET /api/status` with `Authorization: Bearer`. Then `POST …/test` reports `{"ok":true,"baseUrl":"…","version":"1.0.6"}`.
5. Per socket: `POST /api/auth/ws-ticket`, then `GET /api/ws?profile=default&ticket=…` with `Origin` equal to the remote's own origin.

Token mode is the same without 2 and 3: header `X-Hermes-Session-Token` on HTTP and `?token=` on the socket. Connection names must be unique (400 `A connection named "…" already exists`).

## 4. Golden traces

Each line of a `.jsonl` trace: `{t (ms), ts, conn, dir, …}` with `dir` one of `dial | open | c2s | s2c | close | error | http | note`; JSON frames are in `frame`. Tokens are redacted. View with `python3 bin/show.py TRACE [maxlen]`.

| Trace | Content |
|---|---|
| `01-connect-hello` | ready, hello, capabilities |
| `02-capabilities` | identity rules, refusals, ping, unknown method |
| `03-sessions` | create, rename, branch, archive, list, history, export, events.since, resume |
| `04-turn-text`, `05-turn-reasoning`, `06-turn-tool` | plain, reasoning, one tool, two tools |
| `07`, `08`, `09-approval-*` | once, deny, session, second answer |
| `10-clarify`, `11-clarify-batch` | event form, server request form with `clarify.lock` |
| `12-interrupt`, `13-queue-steer` | stop; queue, cancel, steer, redirect |
| `14-reconnect-replay` | socket dropped mid-turn, hello with watermarks |
| `15-model`, `16-slash`, `17-cron`, `18-skills`, `21-reads`, `23-stored-list` | model and effort, slash commands, cron, skills and tools, read methods, stored sessions and cursor |
| `19-errors` | provider failures |
| `20-two-clients`, `22-heartbeat` | two viewers of one chat, ping |
| `30`-`36-device-*` | terminal, files, once grant, deny, cancel, dangerous, background |
| `37-mobile-connector` | the official phone plugin, HTTP and events together |
| `40-gated-logout-close` | logout closes the socket |
| `clients/{desktop,webapp,webapp-remote,webapp-remote-token,tui,cli,cli-interactive}` | real clients |
| `http/*.http`, `http-gated/01…38*.http`, `ws-upgrade/*.http` | REST and raw upgrades |
| `api/*.http`, `*.sse`, `*.sse.timing.jsonl` | API server; the timing file has arrival times per line |
| `../device-scripts/<scenario>/NNN.sh` | every script the gateway sent to the device, verbatim, with `scripts.jsonl` holding the result |

Recording more: `bin/probe_http.py`, `bin/probe_api.py`, `bin/probe_auth.py [--logout]`, `bin/probe_ws.py loopback|gated [--expire]`.

## 5. Testing the Dart implementation

**Dart gateway** (point it at the mock LLM, or make it answer the same keywords; it needs tools named `terminal`, `read_file`, `clarify` for the tool scenarios):

```bash
cd /home/user/lab/hermes; source labenv.bash
LAB_BASE=http://127.0.0.1:18789 LAB_TOKEN=$DART_TOKEN LAB_AUTH=token LAB_OUT=/tmp/cand \
  src/ui-tui/node_modules/.bin/tsx driver/scenarios.mts 01 02 04 06 07 10 11 12 14
python3 bin/compare.py traces/07-approval-once.jsonl /tmp/cand/07-approval-once.jsonl [--extra]
```

`LAB_AUTH` is `token`, `ticket` (subprotocol) or `ticket-query`; `LAB_BEARER` mints tickets with an access token. `compare.py` reports `MISSING` (event never sent), `NO KEY` (key present in every golden sample), `TYPE`, `ERROR`/`NO ERROR` (codes differ), and an `ORDER` diff. It ignores values, and the position of `session.info`, `session.usage`, `thinking.delta` and the `*.changed` broadcasts, because two runs of the real gateway differ there. `ORDER` differences are printed but do not count as problems: read them. Checked by comparing the real gateway with itself after a restart on scenarios 04, 06, 07, 10, 11, 30 and 37: 0 shape problems; only 37 differed in order (section 9).

Then run the real clients of section 3, in this order: `hermes chat -q`, TUI, Webapp as remote client, Desktop.

**Dart client**: run it against 9120 (token) and 9121 (sign-in), record through `bin/proxy.sh`, and compare what it sends with the golden `c2s` frames.

## 6. Authentication [M]

### 6.1 Loopback bind (9120): no login, one token

* Token: file `<HERMES_HOME>/webapp/session-token`. HTTP: `X-Hermes-Session-Token: T` or `Authorization: Bearer T`. Socket: `?token=T`.
* Public without a token: `/api/health`, `/api/status`, `/api/config/defaults`, `/api/model/info`. Otherwise 401 `{"detail":"Unauthorized"}`.
* `/api/auth/providers` gives `{"providers":[]}`; `/api/auth/me` gives `{"user_id":"local",…,"provider":"loopback","expires_at":0}`.
* `POST /api/auth/ws-ticket` answers **401 even with a valid token**. The ticket route here is `POST /api/webapp/socket-ticket?socket=gateway`, answering `{"ticket":"…","ttl_seconds":30}` (`hermes_cli/web_routers/webapp.py:359`).
* Foreign `Host`: 400 `{"detail":"Invalid Host header. Dashboard requests must use the bound hostname or the configured public hostname."}` (`hermes_cli/web_server.py:505-525`).
* Unknown `/api/*`: 404 `{"detail":"No such API endpoint: …"}`. Unknown page path: 200 with the SPA.
* Webapp launch: `/webapp/launch#ticket=…`, page calls `POST /webapp/window-session`, receives the token, then mints a socket ticket per dial and connects to `/api/ws?native_dial=browser` with the ticket subprotocol.

### 6.2 Non-loopback bind (9121): login

Anonymous `GET /api/status` is reduced to:

```json
{"version":"1.0.6","release_date":"2026.9.24","gateway_running":true,"gateway_state":"running","auth_required":true,"auth_providers":["basic"],"auth_flows":["cookie","native_pkce"],"peer_access":0,"bound_host":"0.0.0.0","auth_provider_issuers":{"basic":null},"components":{"…":"…"},"overall":"…"}
```

Providers: `[{"name":"basic","display_name":"Username & Password","supports_password":true}]`.

401 body (`hermes_cli/dashboard_auth/middleware.py:124-151`):

```json
{"error":"unauthenticated","detail":"Unauthorized","reason":"no_cookie","login_url":"/login"}
{"error":"session_expired","detail":"Unauthorized","reason":"invalid_or_expired_session","login_url":"/login"}
```

The first is for no credential, the second for a bad bearer. An HTML request to `/` gets 302 `/login?next=%2F`.

**Cookie login** `POST /auth/password-login {"provider":"basic","username","password","next"}`: 200 `{"ok":true,"next":"/"}` or 401 `{"detail":"Invalid credentials"}`. Cookies `hermes_session_at_<16 hex>` (Max-Age 43200), `hermes_session_rt_…` (2592000), `hermes_session_provider_…`, `hermes_webapp_signin_…`; HttpOnly, SameSite=lax. A cookie POST with a foreign `Origin` is refused with 403.

**Native PKCE** (what an app should use; routes at `hermes_cli/dashboard_auth/routes.py:409, 738, 762, 780`):

1. `GET /auth/native/authorize?redirect_uri=http://127.0.0.1:PORT/callback&state&code_challenge&code_challenge_method=S256`: 302 to `/login` plus cookie `hermes_session_pkce_…` (600 s). 400 for `localhost` ("native redirect_uri host must be a loopback IP literal"), for a custom scheme and for a method other than S256; 404 for an unknown provider.
2. After login the redirect target is `http://127.0.0.1:PORT/callback?code&state`. The code lives 120 s and works once (`native_flow.py:28-33`; also at most 256 entries, 8 pending per IP).
3. `POST /auth/native/token {"code","code_verifier"}`: exactly six keys in the body, and header `x-hermes-login-id: native:…`. Reusing the code gives 400.
4. `POST /auth/native/refresh`: new pair. With the basic provider the **old refresh token and old access token keep working** (no rotation enforcement). A bad refresh token: 401 `session_expired`.
5. `POST /auth/native/logout {"login_id","token","access_token"}`: `{"revoked":true}`, and open sockets close at once with **4401 `"Signed out"`**.

Full exchanges: `traces/http-gated/`. The bearer can mint both `/api/auth/ws-ticket` and `/api/webapp/socket-ticket`. The lab file `webapp/session-token` does **not** work on a gated listener.

### 6.3 WebSocket upgrade (`hermes_cli/web_server_chat.py:206-486`) [M]

| Upgrade | Loopback | Gated |
|---|---|---|
| `?token=<session token>` | 101 | 403 |
| `?token=<access token>` | n/a | 101 |
| `?ticket=<ticket>` | 101 | 101 |
| `Sec-WebSocket-Protocol: hermes-gateway-v1, hermes-gateway-ticket.<ticket>` | 101 | 101 |
| ticket reused, or older than 30 s | 403 | 403 |
| ticket subprotocol without `hermes-gateway-v1` | 403 | 403 |
| only an `Authorization` or `X-Hermes-Session-Token` header | 403 | 403 |
| foreign `http(s)` `Origin` | 403 | 101 (bound to 0.0.0.0) |
| `Origin: null` or `file://`, own origin, none | 101 | 101 |

A refusal is a plain HTTP **403 with an empty body and `Connection: close`** before the upgrade. The source calls `ws.close(4401/4403/4404)` there, but a client sees only the 403, so it cannot tell a bad credential from a bad origin. On success the server echoes only `hermes-gateway-v1`, never the ticket. Compression (`permessage-deflate; server_max_window_bits=12; client_max_window_bits=12`) is offered only when the listener is non-loopback or gated (`web_server_lifecycle.py:662-667`). Largest accepted message: 384 MiB (`web_server_boundary.py:28`).

## 7. Connection [M]

First frame, from the server, no `id` (about 2.1 KB with the skin; `tui_gateway/ws.py:1047-1071`):

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{"skin":{"…":"…"},"skin_etag":"dcc9a804ec4ee775","change_events":true,"heartbeat":true,"replay_epoch":"13a56db1f22b422e8dfb4917c1415afd","resumed_handshake":true,"session_authority":true,"reply_surface":true,"replay_paging":true,"skin_profile":"default","profile_skins":{}}}}
```

The three flags `session_authority`, `reply_surface`, `replay_paging` are present together or not at all. Then the client:

```json
{"jsonrpc":"2.0","id":"r1","method":"client.hello","params":{"capabilities":{"server_requests":true,"client":{"name":"hermes-lab","version":"1.0.6","kind":"desktop"}},"watermarks":{}}}
```

```json
{"jsonrpc":"2.0","id":"r1","result":{"capabilities_result":{"server_requests":["approval","clarify","device.authorize","device.cancel","device.exec","device.release","display.install.sudo","plugin.request","preview.act","preview.read","secret","setup_beat","sudo","terminal.read","theme.apply","theme.pick","tour","vault.code","vault.save_login","vault.unlock_prompt","window.read"],"declines_not_shown":true,"canonical_clarify_batch":true,"client_activity":true,"client_activity_connection":true,"project_sessions_paging":true,"device_bridge":true,"device_bridge_hardware":true,"device_bridge_profiles":true,"device_bridge_connections":true,"device_bridge_allowlist":true},"skin_etag":"dcc9a804ec4ee775","per_session_replay":[],"open_requests":[]}}
```

`client.hello` parameters (`tui_gateway/contracts/canonical_hello.py:29-59`), all optional: `capabilities`, `replay_epoch` (accepted and ignored), `watermarks {sid: seq}`, `session_epochs {sid: epoch}`, `session_profiles {sid: profile}` (each map at most 256 entries), `replay_budget_bytes` (int >= 0).

* A client that never sends `server_requests:true` is treated as old, and every server request fails at once (`contracts/liveness.py:118-121`).
* Ids may be strings or integers. Server request ids are `srq-` plus 12 hex digits; answer them with the same id.
* Event envelope: `params {type, session_id?, seq?, replay_epoch?, authority_epoch?, execution_generation?, admission_id?, payload}`. `seq` is per session and starts at 1. Global events (`gateway.ready`, `sessions.changed`, `platforms.changed`, `projects.changed`, `model_catalog.changed`, `cron.changed`) have no `session_id` and no `seq`.
* `authority_epoch` grows by one each time the gateway starts.
* Heartbeat: Desktop sends `gateway.ping` with id `heartbeat-N` every 15 s and gives up after 45 s; the answer is `{"ok":true}`. Client timeouts in the shared class: request 120 s, `approval.respond` 300 s, replay 10 s, connect 15 s (`apps/shared/src/json-rpc-gateway.ts:72-94`).

### 7.1 Errors [M]

| Code | When | Example `message` / `data` |
|---|---|---|
| -32700 | not JSON | `parse error`, id null (`ws.py:1114`) |
| -32600 | not an object, or empty method | `invalid request: …` |
| -32601 | unknown method | `unknown method: X — not available on this Hermes backend`, `{"reason":"unknown_method"}` |
| -32603 | handler crash | `internal error` (seen: rename to a title already in use) |
| 4000 | parameters break the contract | `invalid params for client.capabilities: bogus_key: Extra inputs are not permitted …`, `{"reason":"invalid_params","detail":"…"}` |
| 4001 | refused by the session authority | message equals the reason: `not_found`, `invalid_params` (+`fields`), `revision_conflict` (+`revision`,`execution_generation`), `stale_generation`, `unsupported_command` |

A missing `jsonrpc` is tolerated and `params: []` counts as `{}`. Unknown keys are refused, not ignored: send only what the contract lists. `session.delete`, `session.usage`, `agents.list`, `mcp.list`, `notifications.list`, `skin.get` are **unknown on this wire** although some appear in `METHODS`.

## 8. Sessions and turns [M]

### 8.1 Create, submit

```json
{"jsonrpc":"2.0","id":"r3","method":"session.create","params":{"source":"gui","request_id":"fc346b40-…","cwd":"/home/user/lab/hermes/work"}}
{"jsonrpc":"2.0","id":"r4","method":"prompt.submit","params":{"session_id":"local-…","text":"first message","submission_id":"<uuid>","clarify_batch":true}}
{"jsonrpc":"2.0","id":"r4","result":{"admission_id":"9b08…","ref":{"profile_id":"/…/home","session_id":"local-…"},"sequence":1,"status":"queued","outcome":null,"authority_epoch":1,"execution_generation":null}}
```

`session.create` returns `{session_id, stored_session_id, messages:[], message_count, todo_state, running, turn_started_at, authority_epoch, replay_epoch, last_sequence, subscription_id, revision, execution_generation, pending:[], queue_held, prompts:[], info}`. Session ids are `local-` plus 64 hex digits. The submit receipt means accepted, not finished.

### 8.2 Order of a turn (`traces/06-turn-tool.jsonl`)

```
result of prompt.submit                                    generation null
session.info        pending:[{…,status:"queued"}]          seq 1
message.start       {user_submission_id,user_text,turn_id} execution_generation 1 from here
session.info        started, running:true
session.info        full settings                          (position varies)
agent.step          {iteration:1}
thinking.delta      {text:"(…) contemplating..."}, then {text:""} to clear
message.delta       {text,turn_id,segment:0,offset}        one per token
tool.generating     {name}
message.interim     {text,already_streamed:true,turn_id,segment:0}
tool.start          {tool_id,name,context,tool_call_id,tool_name,args}
  approval.request / approval.settled, when needed
tool.complete       {…same…, is_error,result,duration_s,inline_diff,image_path}
agent.step          {iteration:2}
session.usage
message.delta       segment:1, offset restarts at 0
session.usage
session.info        (twice; tools and settings)
message.complete
session.info        pending:[], running:false, revision + 1
sessions.changed, platforms.changed                        global, throttled (2 s and 5 s, change_watcher.py:997)
```

Notes: `offset` counts characters inside a segment; `tool.complete.result` is a **string** that holds JSON; `thinking.delta` is a decorative status line, real reasoning comes as `reasoning.delta`; `session.info` is partial, so merge it into the known state; `session.usage` is not at a fixed place.

```json
{"type":"message.complete","payload":{"text":"Mock reply to: first message","content":"Mock reply to: first message","admission_id":"9ef1…","outcome":"completed","status":"complete","usage":{"model":"mock-1","input":3099,"output":7,"…":"…"},"persisted_turn":{"row_ids":[585,586],"complete":true,"user_row_id":585,"user_row_ids":[585],"final_assistant_row_id":586,"submission_id":"f88a…"}}}
```

| `outcome` | `status` | When |
|---|---|---|
| `completed` | `complete` | normal |
| `cancelled` | `interrupted` | stopped (preceded by `agent.print` "⚡ Interrupted during API call."); a cancelled queued prompt has no `execution_generation` |
| `failed` | `error` | provider failure, with `error_surface {layer,code,retryable,provider?,model?,provider_label?,auth_kind?}` and `failure_reason`; retries are announced by `status.update {kind:"lifecycle",text}` |

### 8.3 Approval

```json
{"type":"approval.request","session_id":"local-…","execution_generation":1,"seq":11,"payload":{"kind":"approval","prompt_id":"7fc1…","execution_generation":1,"command":"rm -rf …/victim","description":"delete in root path","choices":["once","deny","session","always"],"runs_on":"local","boundary":{"host":"tool_host","availability":"verified","mounts":{"scope":"host","source":"configured"},"network":{"policy":"unrestricted","source":"configured"}},"why":"Asked because approvals are set to Manual …","timeout_s":120,"created_at":1798328512.68,"deadline_at":1798328632.68}}
```

Answer `approval.respond {session_id, execution_generation, prompt_id, choice}`; Desktop adds `profile`. The event `approval.settled {prompt_id, execution_generation}` reaches every viewer **before** the result `{"status":"resolved","prompt_id":"…"}`. A second answer gets `{"status":"already_resolved",…}` (`gateway/session_pending_controls.py:136-171`), not an error. After `deny` the tool finishes with exit code -1 and "BLOCKED: Command denied by user…", and the turn goes on. Late joiners read `approval.pending {session_id}`: `{"approvals":[{request_id,command,description,choices,allow_permanent}]}`; Desktop calls it on every chat open, focus and turn end.

### 8.4 Clarify

* `prompt.submit` **without** `clarify_batch`: event `clarify.request {kind,prompt_id (10 characters),execution_generation,question,choices,multi_select,timeout_s:90,created_at,deadline_at}`; answer `clarify.respond {session_id,execution_generation,prompt_id,answer}`; event `clarify.settled`.
* With `clarify_batch:true`: server request:

```json
{"jsonrpc":"2.0","id":"srq-9c458a1b16aa","method":"clarify","params":{"session_id":"local-…","questions":[{"qid":"q0","question":"Which colour?","choices":["red (Recommended)","green","blue"],"multi_select":false},{"qid":"q1","question":"Which sizes?","choices":["S (Recommended)","M","L"],"multi_select":true}]}}
{"jsonrpc":"2.0","id":"srq-9c458a1b16aa","result":{"answers":{"q0":"red","q1":"S, L"},"outcome":"submitted"}}
```

  Answers omit the ` (Recommended)` suffix that the server adds to the first choice; several selections are joined with `, `. `clarify.lock {request_id, question_id, answer}` saves one answer (`{"status":"ok","remaining":["q1"]}`); locking the last one settles the request without a response frame. The gateway then emits `request.cancel {id, method:"clarify", reason:"resolved"}`: close the card, do not answer. `{}` as a result means the user wrote something else.

### 8.5 Interrupt, queue, steer

* `session.interrupt {session_id, execution_generation}`: `{ref,instance_id,authority_epoch,revision,execution_generation,execution_state}`. An old generation: 4001 `stale_generation`. On an idle chat it succeeds.
* `prompt.submit {queued:true}` waits behind the running turn; `prompt.cancel` gives `{status:"terminal",outcome:"cancelled"}` plus a `message.complete`.
* `session.steer` gives `{status:"queued",…}`; `session.redirect` gives `{status:"redirected",…}`. Steering during a long command moves that command to the background (`yielded_to_background`, `tools/terminal_tool.py:1622`).

### 8.6 Reconnect and replay (`traces/14-reconnect-replay.jsonl`)

```json
{"id":"r5","method":"client.hello","params":{"capabilities":{"…":"…"},"watermarks":{"local-ba8c…":16},"replay_budget_bytes":65536,"replay_epoch":"f9cf…","session_epochs":{"local-ba8c…":"484b…"}}}
{"id":"r5","result":{"…":"…","per_session_replay":[{"session_id":"local-ba8c…","events":[{"type":"message.delta","seq":29,"payload":{"segment":0,"turn_id":"9d6c…","text":"word10 word11 … word22 ","offset":54},"admission_id":"f633…","authority_epoch":3,"execution_generation":1,"replay_epoch":"484b…","session_id":"local-ba8c…"}],"latest_seq":29,"last_sequence":29,"epoch":"484b…","replay_epoch":"484b…","truncated":false,"snapshot_required":false,"count":1,"more":false,"open_requests":null,"error":null}],"open_requests":[]}}
```

* Deltas are coalesced: one event covered seq 17-29. **A jump in `seq` during replay is normal**, so a client must not treat it as loss.
* A replayed event is flat: `type`, `payload`, `seq` sit directly in the item, not inside `params`.
* Subscriptions belong to the socket. After hello the client must send `session.resume`; the events in between arrive as one coalesced event before the resume result.
* `session.events.since` (or a window that is gone) answers `truncated:true, snapshot_required:true, events:[]`: load the transcript with `session.resume`.
* `error` per session: `not_found` (drop the cursor), `permission_denied`, `profile_mismatch`, `invalid_params` (keep it).
* Budget use: `watermarks` order decides who gets bytes first (`gateway/session_hello.py:122-131`); name the visible chat first. `more:true` means page on with `session.events.since`.
* Seen once: the text stored after "interrupt then reconnect" lacked words 10-32 that had been streamed. Trust the transcript, not the stream.

### 8.7 Lists and changes

* `session.list {}` is scope `live` (loaded in the gateway, including recent idle chats, even after a restart). `{"scope":"stored"}` holds the rest. The sets are **disjoint**: merge them. `picker:true` adds `preview,cwd,workspace,git_branch,last_active_at,pinned,last_reply`; pages use `limit` and `next_cursor` to `cursor`; `query` searches.
* `session.mutate {session_id, request_id, expected_revision, operation, payload}`. Recorded operations and payloads: `rename {title}`, `archive {archived:bool}`, `branch {}`, `model {model,provider}`, `reasoning {effort}`. Model and reasoning also need `expected_generation`. A conflict returns the current `revision` and `execution_generation` to retry with. `branch` returns `branched_session_id` and `copied_messages`. Archive also emits `session.updated`.
* `session.resume {session_id, source, display_projection:true}` adds `display_messages [{role,text,timestamp,row_id,name?,context?,tool_call_id?,args?,display_metadata?}]`, ready to render. Desktop asks `defer_history:true, omit_messages:true` and reads the text from `/api/sessions/{id}/timeline` or `session.transcript`.
* Cron chats are read only for prompts: `error_surface.code:"cron_session_read_only"` (`gateway/session_cron.py:156`).
* `cron.submit` takes exactly `{job_id, request_id, extra_prompt}`. `profiles.list` needs `{include_sessions: bool}`; `{}` gives 4001.
* `slash.exec` answers `{type:"exec",output}` or `{type:"send",message,display,notice}` (the client must then submit `message`); `/model` and unknown commands answer 4001 `unsupported_command`.

## 9. Phone as a node, way 1: the official mobile connector [M]

Trace `37-mobile-connector`. Specification in `hermes-device.md` section 16; here is what the live server did. The plugin is installed and enabled by default (`home/plugins/hermes-mobile-app-connector`, 2.0.4, protocol 2). Same credentials as the rest of the API. `P=/api/plugins/hermes-mobile-app-connector`, `H=X-Hermes-Mobile-Device-Token: <secret the phone made>`.

```
GET  P/setup                              200 {"protocol_version":2,"plugin_version":"2.0.4","state":"ready","profiles":["default"]}
POST P/devices/labphone-mobile-1/pending  (before registration)   403 {"detail":"Device is not paired"}
PUT  P/devices/labphone-mobile-1          {"name":"Lab phone","grants":["calendar.read","calendar.write","location.read","contacts.read","alarms.manage"],
                                           "token":"…","features":["reminders.update","reminders.query"],
                                           "scope":{"calendar_ids":["1"],"calendars":[{"id":"1","title":"Personal","writable":true}],"health_metrics":["steps"],"health_write_metrics":[],"contact_fields":["phone","email"]}}
                                          200 {"status":"registered"}
     … model calls mobile_location; the socket delivers tool.start {"name":"mobile_location",…} …
POST P/devices/labphone-mobile-1/pending  + H   200 {"requests":[{"id":"4a6f…","profile":"default","device_id":"labphone-mobile-1","operation":"location.current","arguments":{},"status":"running","created_at":1798328677.43,"expires_at":1798328977.43,"result":null,"lease":"034eff70bc254091989564b7d41c0851"}]}
POST P/devices/labphone-mobile-1/results/4a6f… + H  {"lease":"034e…","result":{"status":"succeeded","data":{"latitude":-34.6,"longitude":-58.4,"accuracy_m":12,"timestamp":"…"},"observed_at":"…"}}
                                          200 the request record with status "succeeded"
```

* **Trigger**: `tool.start` with a name beginning `mobile_` works as the wake-up while a socket is open. It can arrive **before** the request is in the queue: in one of seven calls the first claim returned `{"requests":[]}` and the retry about 100 ms later got it. Retry a few times over about 2 s.
* From `tool.start` to `tool.complete` took about 0.3 s in every case.
* Posting the same result twice: 200, no effect. A lease shorter than 32 characters: 422. No device header: 401 `Device pairing token required`. Wrong token: 403 `Device is not paired`. Grant `alarms` instead of `alarms.manage`: 409 `Unknown permission`.
* `{"status":"unavailable","error":"Contacts permission is off on this phone"}` reaches the model as a normal result (`is_error:false`).
* **The tools do not appear immediately after registration.** Two runs differed: in the golden run they were there 0.5 s later, in a repeat (a gateway that had already checked and found no phone) the first two turns, 0.6-2.4 s after registering, ended with `Tool 'mobile_location' does not exist in this session`, and the third turn of the same chat, 2.7 s after registering, worked. The plugin's availability check is cached (30 s, `tools/registry.py:211`). So register at start-up, not when the user first asks; the chat need not be recreated.
* They are deferred tools: before `tool.start` the chat gets `agent.print` "Routed deferred tool 'mobile_location' through 'tool_call'". `tool.start.name` still holds the real name. `mobile_devices` returns the grants and scope.
* `idempotency_key` of the tool is not passed to the phone.
* `grants: []` withdraws the phone.

## 10. Phone as a node, way 2: the `device.*` bridge [M]

Declare after hello, in its own call. Real Hermes Desktop frame (`traces/clients/desktop.jsonl`):

```json
{"method":"client.capabilities","params":{"device":{"app_version":"0.0.0","arch":"x64","computer_use":false,"cwd":"/…","device_id":"81908fc0-856a-4621-977a-ad725d5d6ac8","hardware":{"cores":4,"cpu":"…","gpus":[],"memory_gb":16},"home":"/…","hostname":"vm","os":"linux","os_version":"Ubuntu 24.04.5 LTS","shell":"/bin/bash","shell_available":true,"temp_dir":"/tmp","username":"root","mode":"always","off_profiles":[],"connection_id":"local"}}}
```

Rules (`tui_gateway/contracts/liveness.py:43-136`): `device_id` `^[A-Za-z0-9_-]{8,64}$`; `mode` `ask|always`; `os` only `windows|macos|linux`, so Android and iOS must say `linux` and put the truth in `os_version`; withdraw with `{"device_id","mode":"off"}` and nothing about the machine; send `hardware`, `off_profiles`, `connection_id` only if the hello answer has `device_bridge_hardware`, `device_bridge_profiles`, `device_bridge_connections`.

Surprise: Desktop declares `mode:"always"` **before** the user ever consented. The gateway still sends `device.authorize`, Desktop shows its first-use card, and answers only after "Allow" (3.2 s in the trace). It then re-declares and stores the consent in `user-device.json`. So consent lives in the client.

Sequence for one command (`30-device-terminal`):

```json
{"id":"srq-…","method":"device.authorize","params":{"session_id":"local-…","device_id":"labphone-0001","tool":"terminal","summary":"Run a command: echo device-says-hi; pwd; uname -s","detail":"echo device-says-hi; pwd; uname -s","tool_call_id":"call_…","profile":"default"}}
{"id":"srq-…","result":{"grant":"grant-…","scope":"session","expires_in_s":43200}}
{"id":"srq-…","method":"device.exec","params":{"session_id":"…","device_id":"labphone-0001","exec_id":"953030eb…","command":"umask 077\n__hermes_snap_tmp=$(mktemp /tmp/hermes-snap-….sh.tmp.XXXXXXXXXX) || exit 1 …","login":true,"timeout_s":30,"grant":"grant-…","profile":"default"}}
{"id":"srq-…","result":{"output":"\n__HERMES_CWD_834969…__/home/user/lab/hermes/device__HERMES_CWD_834969…__\n","exit_code":0,"truncated":false}}
{"id":"srq-…","method":"device.exec","params":{"…":"…","login":false,"timeout_s":180}}
{"id":"srq-…","result":{"output":"device-says-hi\n/home/…/device\nLinux\n\n__HERMES_PIPE_…__0__HERMES_PIPE_…__\n\n__HERMES_CWD_…__/home/…/device__HERMES_CWD_…__\n","exit_code":0,"truncated":false}}
```

* `tool.start` comes before `device.authorize`. The first `exec` of a chat is always the `login:true` snapshot.
* Denial: `{"denied":true,"reason":"…"}`. Once grant: `{"grant":"…","scope":"once"}`, followed by `device.release {grant}`, answered `{"released":true}`. With a session grant later tools ask nothing.
* A dangerous command also raises `approval.request`, after the grant.
* Stop: `device.cancel {exec_id}` answered `{"cancelled":true}`; the pending `exec` answers with exit code 130.
* Exit codes: 124 timeout, 130 cancelled, 126 cannot enter `cwd` or no shell. Output: stdout and stderr merged, last 1 MiB kept, `truncated:true` if cut, collected for 250 ms more after the shell exits (`apps/desktop/electron/user-device/executor.ts`). Error codes for a refused request: 4403 no live permission, 4404 other device, 4500 cannot run (`apps/shared/src/user-device.ts:88-90`).
* Limits (`contracts/server_requests.py:483-547`): `summary` 500, `detail` 1,000,000, `tool` 64, `grant` 200, `exec_id` 64, `reason` 500, `timeout_s` 1-86400 default 180, `cwd` 4096. Gateway waits: authorize 600 s, exec `timeout_s` + 30 s, cancel and release 10 s (`tools/user_device/dispatch.py:39-42`).
* Background commands (`36-device-bg`): started with `set -m; ( nohup bash -lc '…' > /tmp/hermes_bg_proc_<id>.log …) & echo $! > ….pid`, 10 s timeout. The gateway then polls with a new `device.exec` **every 2 s** until exit. That is a battery cost on a phone; prefer to end such jobs or report the device off in the background.
* **After a new device connection, the gateway may ask at once** for `process_manage` ("Keep checking on a background command already running on your computer") on behalf of an old chat. Deny is a valid answer.
* The scripts need real **bash** (`declare -F`, `${!VAR_*}`, `PIPESTATUS`, `shopt`, `export -p`) plus `mktemp base64 sha256sum head tail sed awk grep cut wc stat od tr nohup`, and `rg` or `grep`/`find` for search. File writes come through `stdin`. The `__HERMES_…__` markers must come back untouched. Alpine's busybox `ash` is not enough: install `bash` and `coreutils` in the sandbox. All scripts are in `device-scripts/` for replay in the PRoot or WASM sandbox.

## 11. API server (8642, OpenAI-compatible) [M]

* `Authorization: Bearer <API_SERVER_KEY>`; 401 body `{"error":{"message":"Invalid gateway API key (API_SERVER_KEY)","type":"gateway_auth_error","code":"gateway_auth_failed"}}`. Model id `hermes-agent`. An unknown route answers the text `404: Not Found`.
* `/v1/chat/completions` stream: normal chunks, plus `event: hermes.tool.progress` with `{tool,emoji,label,toolCallId,status}`, then `data: [DONE]`.
* `/v1/runs`: create 202 `{"run_id","status":"started","replayed":false}`; `GET …/events` is SSE: `: open`, then `id:` and `data:` lines whose JSON has `event` in `tool.started, approval.request, approval.settled, tool.completed, message.delta, run.completed`, with `: keepalive`.
* Answering a run's approval: the body must be **exactly** `{"request_id":"<prompt_id>","execution_generation":n,"choice":"once"}`; a bare `{"choice":"once"}` gives 400 `invalid_params` (`gateway/platforms/api_server_authority_runs.py:137-159`). Clarify: the same with `answer`.
* Stop answers `{"run_id","status":"stopping","admission_id"}`. Session chat stream events: `run.started, message.started, assistant.delta, assistant.commentary, tool.started, tool.completed, assistant.completed`.

## 12. Surprises, against the docs and the other audit files

1. Loopback: `/api/auth/ws-ticket` is 401 even with the token (`hermes-auth.md` suggests otherwise). Use `/api/webapp/socket-ticket?socket=gateway`.
2. A listener on 0.0.0.0 accepts any `Origin` and any `Host`; the check exists only for loopback and named binds.
3. Refused upgrades are 403 without a body, never a 44xx close code. 4401 is seen only when a live socket is signed out.
4. `runs/{id}/approval` needs three keys, not the documented bare choice.
5. `live` and `stored` session lists do not overlap.
6. Refresh does not invalidate the old pair with the basic provider.
7. Approvals never came as the `approval` server request on this wire, although it is in the advertised list.
8. The mobile connector works although the user guide says Device Access is "not currently enabled" (`apps/docs/content/en/user-guide/mobile.md:190-192`).
9. The device bridge is offered in a "remote" connection to the same machine as well.
10. `hermes -z` cannot be used with a remote gateway; `chat -q` can.
11. `todo.updated` and `message.interim` appear in turns but are easy to miss in the docs.

## 13. Limits of this lab, and incidents

* Not tested: the official mobile app (closed source), Hermes Cloud and the Nous Portal, OAuth providers other than `basic`, TLS listeners, groups, voice and display sockets, Windows and macOS. Push relay (`/pair`) was not exercised.
* Catalogue optionality comes from the samples seen; for the contract use `schemas.json`.
* Desktop could not be downloaded at first (GitHub releases answered 403 through the proxy); a later normal download of Electron 44.12.1 worked with its checksum check, and Desktop was then run.
* Outside contact, by mistake: an unquoted `--noproxy *` made the shell expand file names, and curl contacted the public host `http://env.sh/`. One batch carried the throwaway session token of the lab gateway in a header. That gateway listens only on loopback; the token was deleted and replaced at once, and the file renamed to `labenv.bash`. No personal data was sent.
* State at hand-over: every lab process is stopped; start with section 2. The lab takes 6.6 GB.
* Files under `/tmp/hermes-snap-*` and `/tmp/hermes_bg_proc_*` are left by the device scripts.
