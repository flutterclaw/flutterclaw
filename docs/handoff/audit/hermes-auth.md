# Hermes: discovery, probing, authentication and connection keep-alive

Purpose: everything a Dart engineer needs so that (a) a Hermes-compatible server embedded in the FlutterClaw app is accepted by the existing Hermes clients, and (b) a Dart client can sign in to, and stay connected with, any real Hermes gateway.

Source of truth: `/home/user/nousresearch/hermes-agent` at `03c5a0cdb689c5e3ef92aca6bb24964ca8ed01f9` (main, 2026-12-26). All paths below are relative to that root unless stated. Mobile connector plugin: `NousResearch/hermes-official-plugins` (MIT), catalog pin `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060`, v2.0.4; cited as `PLUGIN/…` (subdir `hermes-mobile-app-connector`).

Evidence labels: unlabelled = read in source. **[DOC]** = only documentation says so. **[TEST]** = deduced from a test that models a client. **[INFERRED]** = deduction, must be verified against a real client. The official mobile app is closed source: nothing about its UI or HTTP client could be read, only what the server, tests and docs say about it.

Nothing here was run: no server was started and no client was connected. Everything is from reading source.

Out of scope (other audit reports): the session RPC catalogue, events and transcript shapes beyond the first frames.

---

## 0. Decisions in one page

1. **One HTTP origin, one WebSocket.** Every Hermes client talks to `{base}/api/*` (REST) and `{base}/api/ws` (JSON-RPC 2.0 over WebSocket). `{base}` may be `http` or `https` and may have a path prefix. There is no mDNS, no QR, no setup code, no pairing deep link: **the user types a URL**.
2. **Recognition = `GET /api/status` returning JSON.** Desktop decides the auth mode from one field, `auth_required`. No client checks a minimum server version over HTTP.
3. **The WebSocket is the real gate.** All clients need the upgrade accepted plus a first server frame `gateway.ready`. Everything else during Desktop boot is non-fatal.
4. **The official mobile app uses the RFC 8252 "native PKCE" flow** (`/auth/native/authorize`, `/token`, `/refresh`) and dials `/api/ws` with the ticket in `Sec-WebSocket-Protocol` and **no `Origin` header** [TEST]. The token response body must contain **exactly six keys**; a seventh makes released mobile apps refuse it (`hermes_cli/dashboard_auth/routes.py:199-210`).
5. **Phone as server**: always gate it (`auth_required: true`), support three credentials that real clients already use: (i) a random session token (Desktop "Session token", TUI `?token=`), (ii) native PKCE with an approval on the phone screen, (iii) `POST /api/auth/ws-ticket` one-use tickets.
6. **Phone as node of a real Hermes**: the honest, existing mechanism is the "Device Access" API of the official `hermes-mobile-app-connector` plugin (section 11). Any authenticated client may register; it needs no Nous attestation. The Desktop `device.*` bridge is not usable: its `os` enum has no mobile value.
7. **Push**: a third-party app cannot receive pushes through the Nous relay (APNs/FCM credentials belong to the app bundle). The gateway side accepts any `https` relay URL, so FlutterClaw can run its own relay.
8. **Do not identify as an official client.** Use `client.name = "flutterclaw"`, not `hermes-mobile`. Do not mint or claim Portal session ids (`hdk_`, `hmb_`).

---

## 1. The server side at a glance

### 1.1 Which processes listen

| Listener | Default | Notes |
|---|---|---|
| Gateway **Webapp listener** (the one users connect to) | `127.0.0.1:9120`, plain HTTP | config `webapp.{enabled,host,port,public_url,isolate_listener}`; `gateway/webapp_listener.py`. A specific LAN IP bind also gets a loopback companion socket. Token file `<HERMES_HOME>/webapp/session-token`, mode 0600 |
| Standalone `hermes dashboard` / `hermes serve` (older) | `127.0.0.1:9119` | same FastAPI app, "dashboard" surface |
| Gateway native listener (local CLI/TUI/Desktop) | ephemeral loopback port | reached through a local control socket, never typed by a user |
| `api_server` platform (OpenAI-compatible) | `8642`, `/p/<profile>/v1/…` | different product surface, not used by Desktop/Webapp/TUI/Mobile |

TLS is never terminated by Hermes itself: HTTPS comes from Tailscale Serve, a Cloudflare Tunnel or a reverse proxy.

### 1.2 When sign-in is required

`listener_auth_required` (`hermes_cli/web_server_boundary.py:259`): the gate is **off** only if the bind host is loopback **and** no non-loopback public URL is configured. Any other bind is gated. There is no `--insecure` escape hatch [DOC webapp-auth.md]. A gated bind with no provider refuses to start (exit 78/1).

`auth_required` in `/api/status` and `/api/health` reports this state.

### 1.3 Auth providers (pluggable, `hermes_cli/dashboard_auth/base.py`)

| Registry name | Interactive? | `supports_password` | Notes |
|---|---|---|---|
| `nous` | yes | false | Nous Portal OAuth |
| `self-hosted` | yes | false | generic OIDC |
| `basic` | yes | true | username/password (scrypt), 12 h access tokens by default |
| `session-token` | **no** | false | `HERMES_DASHBOARD_SESSION_TOKEN`; never listed in `/api/auth/providers` |
| `drain` and similar | no | false | non-session providers |

Third-party provider names are normal: clients treat `name` as an opaque key and `display_name` as a label. A phone server that registers its own provider name (for example `flutterclaw`) is within the contract.

### 1.4 Request pipeline order (HTTP)

Outermost first (`hermes_cli/web_server.py:478-716`, `hermes_cli/dashboard_auth/middleware.py`):

1. CORS. Only loopback origins on the listener's own port, or the exact configured public origin, are allowed (`web_server_boundary.py:357-370`). No wildcard.
2. Host header check, else `400 {"detail":"Invalid Host header. Dashboard requests must use the bound hostname or the configured public hostname."}` (`web_server.py:506-522`).
3. Auth gate (section 4).
4. Route. Unknown `/api/*` = `404 {"detail":"No such API endpoint: /api/xyz"}`, never HTML (`hermes_cli/web_server_dashboard.py:317-322`).

`Host` rules (`web_server_boundary.py:151-184`): syntactically valid authority required (no `://`, whitespace, `/ ? # @ < > " ' \`, no unbracketed IPv6). Bound to `0.0.0.0`/`::` = any valid host accepted. Bound to loopback = only loopback names. Bound to a specific IP = that IP, plus loopback names if a companion socket exists, plus configured public hosts.

### 1.5 Base-path (reverse proxy prefix)

`X-Forwarded-Prefix: /hermes` is normalised (max 256 chars, `hermes_cli/dashboard_auth/prefix.py:21,61`). It is applied to redirects, cookie paths, asset URLs and `window.__HERMES_BASE_PATH__`. Clients keep the prefix of the URL the user typed and append `/api/...` to it. A phone server has no proxy in front and only needs to ignore the header (honouring it from untrusted peers is wrong).

### 1.6 Static Webapp serving

`mount_spa` (`hermes_cli/web_server_dashboard.py:150-340`): `GET /assets/*` immutable; any other unmatched non-API path returns `index.html` with an injected script that sets `__HERMES_DASHBOARD_EMBEDDED_CHAT__`, `__HERMES_BASE_PATH__`, `__HERMES_AUTH_REQUIRED__`, `__HERMES_INITIAL_PROFILE__`, `__HERMES_UI_SURFACE__` (`"webapp"`), `__HERMES_DASHBOARD_PROFILE__`. The dashboard and Webapp surfaces never embed the session token in HTML. Missing bundle = JSON 404. `hermes serve` serves no HTML at all: `404 {"error": …}`. **Serving a SPA is therefore optional for being recognised as a backend**: native Desktop, TUI, Webapp relay and the mobile app never load `/`.

---

## 2. HTTP endpoints a client hits before the WebSocket

All JSON. Unless stated, no request body and no special headers.

### 2.1 `GET /api/health` (public)

`hermes_cli/web_routers/status.py:161-175`

```json
{"ok": true, "version": "1.0.6", "displayVersion": "1.0.6", "commit": "03c5a0c…", "auth_required": true}
```

`commit` is `string|null`. It is used by Desktop to refuse re-adopting a **locally spawned** backend from another checkout; it is not a gate for remote URLs. A non-Hermes implementation should send `null`.

Used by: Desktop readiness (5 s per probe, poll every 500 ms, 180 s total budget) and liveness (10 s). `apps/desktop/electron/backend-health.ts:18,24,274`, `remote-liveness.ts:3`.

Interpretation by Desktop: 2xx = up. `404`, or anonymous `401` whose body contains `no_cookie` = older backend, falls back to `/api/status` (`backend-health.ts:198-207,299-301`). Other `401/403` = "sign in again", terminal. `502/503/504` = keep polling.

### 2.2 `GET /api/status[?profile=<name>]` (public)

`hermes_cli/web_routers/status.py:587-752`. This is **the** probe.

Fields used by clients for recognition:

| Field | Type | Meaning |
|---|---|---|
| `version` | string | shown in the UI only |
| `auth_required` | bool | selects Desktop's auth mode (`authModeFromStatus`, `connection-config.ts:1240`) |
| `auth_providers` | string[] | provider registry names |
| `auth_flows` | string[] | `[]` when ungated; `"cookie"` when gated; plus `"native_pkce"` when at least one interactive provider exists (password providers count) (`status.py:383-398`) |
| `peer_access` | int | peer-to-peer contract number, `0` when unsupported |
| `install_id` | string, **omitted** when unknown | stable identity, used to collapse two URLs of the same machine (`status.py:666-668`, `main.ts:13685`) |
| `gateway_running`, `gateway_state` | bool, string\|null | liveness for the UI |
| `overall` | `"ok"`\|`"degraded"` | |
| `components` | object | `{gateway,dashboard,storage,platforms}` each `{"status": "ok"…}` |
| `profiles`, `parked_profiles`, `gateway_mode` | array, array, string | topology |

Full key list on a verified call: `version, release_date, import_keep_host:1, import_operations:1, profile_import:1, config_version, latest_config_version, can_update_hermes, gateway_running, gateway_state, gateway_platforms, gateway_exit_reason, gateway_updated_at, gateway_heartbeat_stale_s, gateway_shared_with, active_agents, gateway_busy, gateway_drainable, restart_drain_timeout, active_sessions, auth_required, auth_providers, auth_flows, peer_access, nous_session_valid, bound_host/auth_provider_issuers (direct loopback only), install_id?, config_unset, config_file_tooling, real_browser_profile, real_browser_profile_blocker?, fs_rename, fs_rename_pending?, session_relay?, components, overall, memory/disk advisories, profiles, parked_profiles, isolated_profile, gateway_mode, multiplex_standalone_reason`, and on an ungated bind also `hermes_home, config_path, env_path, gateway_pid, gateway_health_url, gateways`.

`import_*`, `profile_import`, `config_unset`, `fs_rename` are **capability flags**: a phone must omit them unless it implements the feature.

A signed-out caller of a gated Webapp listener gets only (`status.py:558-560`): `version, release_date, gateway_running, gateway_state, overall, components, auth_required, auth_providers, auth_flows, peer_access, bound_host, auth_provider_issuers`. So **`install_id` is only available after sign-in**.

Unknown `?profile=` = 404 when signed in, ignored when signed out.

Real-shape example, signed out, gated:

```json
{"version":"1.0.6","release_date":"2026-12-20","gateway_running":true,"gateway_state":"running",
 "auth_required":true,"auth_providers":["basic"],"auth_flows":["cookie","native_pkce"],"peer_access":1,
 "components":{"gateway":{"status":"ok"},"dashboard":{"status":"ok"},"storage":{"status":"ok"},"platforms":{"status":"ok"}},
 "overall":"ok"}
```

### 2.3 `GET /api/auth/providers` (public)

`routes.py:309-324`

```json
{"providers":[{"name":"basic","display_name":"Username and password","supports_password":true}]}
```

Empty list = nothing to sign in with interactively (token-only deployment or private loopback launch). Zero session providers = `503 {"detail":"no auth providers registered"}`. Failure is swallowed by Desktop: the label becomes a generic one.

### 2.4 `POST /api/auth/ws-ticket` (authenticated, empty body)

`routes.py:716-729` → `{"ticket":"<43 chars base64url>","ttl_seconds":30}`. One WebSocket upgrade per ticket.

### 2.5 `GET /api/auth/me` (authenticated)

`routes.py:684` → `{"user_id","email","display_name","org_id","provider","expires_at"}`; `expires_at` unix seconds. Loopback token session: `{"user_id":"local","email":"","display_name":"Local","org_id":"","provider":"loopback","expires_at":0}`.

### 2.6 `GET /api/profiles` (authenticated)

`hermes_cli/web_routers/profiles.py:94-116,1219`. Desktop roster source for every saved connection, 8 s timeout (`main.ts:13828`).

```json
{"profiles":[{"name":"default","path":"/data/hermes","is_default":true,"model":"claude-sonnet-5","provider":"anthropic",
  "has_env":true,"skill_count":12,"gateway_running":true,"description":"","description_auto":false,
  "display_name":"Hermes","bot_title":"","ui_meta":{},"distribution_name":null,"distribution_version":null,
  "distribution_source":null,"has_alias":false}],
 "unfinished_deletes":[]}
```

`GET /api/profiles/active` (l.1271) → `{"active":"default","current":"default"}`.

### 2.7 `POST /api/webapp/socket-ticket?socket=<name>[&plugin=<id>][&profile=<name>]`

Used only by the browser Webapp served by the same origin (`hermes_cli/web_routers/webapp.py`). Sockets: `gateway`, `host-terminal`, `speak-stream`, `transcribe-stream`, `relay`, `plugin`. Answer `{"ticket","ttl_seconds"[,"plugin"][,"connection_id"]}` + `Cache-Control: no-store`. Errors: 400 `Unknown socket`, 404 when the surface does not mint it. Batch form: JSON body `{"sockets":[…]}`, at most 64, body at most 8 KiB (`web_session_sockets.py:56-61`). A phone server needs it only if it also hosts the browser SPA.

### 2.8 Desktop's non-fatal boot reads

Issued in parallel with the WebSocket dial after connecting (`apps/desktop/src/app/gateway/hooks/use-gateway-boot.ts:1650-1850`): `GET /api/config`, `GET /api/config/defaults`, `GET /api/profiles/sessions/sidebar?…`, `GET /api/fs/default-cwd`. Any failure is tolerated ("Config is nice-to-have; chat still works without it", `use-hermes-config.ts:182`). They must be **JSON** errors: HTML with status 200 produces "The endpoint is likely missing on the Hermes backend", and any 3xx is an error because Desktop never follows redirects (`electron/api-transport.ts:318-340,685`).

---

## 3. Failure bodies a client must understand (and a server must reproduce)

| Status | Body | Meaning |
|---|---|---|
| 400 | `{"detail":"Invalid Host header. …"}` | URL host not accepted by the listener |
| 401 | `{"error":"unauthenticated","detail":"Unauthorized","reason":"no_cookie","login_url":"/login?next=…"}` | gated, no credential (`middleware.py:121-136`) |
| 401 | `{"error":"session_expired","detail":"Unauthorized","reason":"invalid_or_expired_session"\|"signed_out","login_url":…}` | refresh or sign in again |
| 401 | `{"detail":"Unauthorized"}` | ungated loopback listener, wrong or missing session token (`web_server.py:599`) |
| 403 | `{"detail":…}` | cross-origin cookie write |
| 403 | `{"detail":"profile_scope_mismatch"}` | native ticket used for another profile |
| 404 | `{"detail":"No such API endpoint: /api/x"}` | route missing |
| 413 | `{"detail":"Request body too large"}` | `POST /auth/*` over 64 KiB (`body_limit.py:12`) |
| 429 | `{"detail":"Too many login attempts. Try again shortly."}` | more than 10 password attempts per 60 s per IP |
| 500 | `{"error":"dashboard_unavailable"}` | web app failed to load (`gateway/run_api.py:230`) |
| 503 | `{"error":"gateway_not_ready","state":"starting\|draining\|…"}` | poll again (`gateway/run_api.py:618`) |
| 503 | `{"detail":"Auth provider 'nous' unreachable"}` | keep the session, retry later |

HTML routes return `302 /login?next=…` instead of 401.

---

## 4. Authentication: exact server behaviour

### 4.1 Public paths

Exact `/api` paths that never need auth (`dashboard_auth/public_paths.py:9-23`): `/api/health`, `/api/status`, `/api/config/defaults`, `/api/config/schema`, `/api/model/info`, `/api/dashboard/themes`, `/api/dashboard/plugins`, `/api/cron/fire`. Also public: `/login`, `/auth/login`, `/auth/callback`, `/auth/logout`, `/auth/password-login`, `/auth/native/{authorize,token,refresh,logout}`, `/api/auth/providers`, OAuth callbacks, static assets.

### 4.2 Credentials accepted on REST, in order

(`middleware.py:287-430`)

1. A principal already authenticated by the native-ticket seam: header `X-Hermes-Gateway-Ticket`, loopback only, any `Origin` header disqualifies it.
2. `Authorization: Bearer <access_token>`.
3. Session cookies.
4. `X-Hermes-Session-Token: <token>` (only when no cookies are present and the `session-token` provider is configured, on a gated listener). On an ungated loopback listener this header or `Authorization: Bearer` is compared with the listener's own token.

Provider unreachable never logs the user out: it answers 503.

**Webapp listener restriction**: an access token is accepted standalone (Bearer, `?token=`) only if it was issued through `/auth/native/token` or `/auth/native/refresh`, or is the deployment session token, or is a Nous Portal native pass (`webapp_sign_in.py:1-200`). A token copied out of a browser cookie does not work.

### 4.3 Cookies

`hermes_cli/dashboard_auth/cookies.py:36-53`

| Cookie | Content | Lifetime |
|---|---|---|
| `hermes_session_at` | access token | token expiry |
| `hermes_session_rt` | refresh token | 30 days |
| `hermes_session_provider` | provider name | with the session |
| `hermes_session_pkce` | pending sign-in | 10 min |
| `hermes_sso_attempt` | loop breaker | 60 s |
| `hermes_webapp_signin` | HMAC binding | with the session |

Prefix `__Host-` on HTTPS, `__Secure-` behind a path prefix, none on plain HTTP. `HttpOnly; SameSite=Lax; Path=/`. The Webapp listener appends `_<16 lowercase hex>` (a gateway digest) because cookies are not port-scoped. Desktop recognises every variant (`connection-config.ts:46-58`).

Cookie-authenticated writes require a same-origin `Origin`, or no `Origin` with `Sec-Fetch-Site` absent or `none` (`request_utils.py:57-86`), else 403.

### 4.4 Browser sign-in pages

- `GET /login?next=` HTML. (An unauthenticated request for any *other* HTML page is redirected here, or straight to `/auth/login?provider=N` when exactly one OAuth provider exists; the `hermes_sso_attempt` cookie limits that to once per 60 s.)
- `GET /auth/login?provider=<name>&next=` starts the upstream OAuth round trip; `GET /auth/callback?code&state` ends it.
- `POST /auth/password-login` with JSON `{"provider":"basic","username":"…","password":"…","next":""}` → `200 {"ok":true,"next":"/"}` plus cookies. Errors: 401 `Invalid credentials`, 404 `Unknown provider`, 429, 503, 400 when the pending native sign-in was started for another provider (`routes.py:597-645`).
- `POST /auth/logout` → 302 `/login`.

### 4.5 Native-app flow (RFC 8252, brokered by the gateway)

This is what Desktop, the Webapp's saved connections and the mobile app use, whatever the upstream provider is. The client never sees upstream OAuth details.

**Step 1.** Generate `verifier` = base64url(32 random bytes), `challenge` = base64url(SHA-256(verifier)) without padding, `state` = base64url(24 random bytes) (`electron/native-oauth.ts:72-82`). Start an HTTP server on `127.0.0.1`, ephemeral port.

**Step 2.** Open in the **system browser**:

```
GET {base}/auth/native/authorize
      ?code_challenge=<challenge>&code_challenge_method=S256
      &redirect_uri=http%3A%2F%2F127.0.0.1%3A53999%2Fcallback
      &state=<state>[&provider=<name>]
```

Server rules (`routes.py:409-459`): method must be `S256` (400), challenge required (400), `redirect_uri` must be `http://127.0.0.1[:port]/…` or `http://[::1][:port]/…`. **`localhost`, `https` and custom schemes are refused with 400.** Several providers and no `provider` = HTML chooser. Unknown provider = 404. Non-interactive provider = 400. Pending limits: 8 per IP, 256 total, 600 s; over the limit = 503 (`native_flow.py:28-33`).

Password provider: 302 to `/login`, PKCE cookie carries the broker handle, and `POST /auth/password-login` then answers `next` = the loopback redirect and sets no cookies.

**Step 3.** Browser lands on `http://127.0.0.1:53999/callback?code=<gateway code>&state=<state>`, or `?error=access_denied`. Verify `state`, show a small "Signed in, return to the app" page.

**Step 4.**

```http
POST {base}/auth/native/token
Content-Type: application/json

{"code":"…","code_verifier":"…"}
```

```http
200 OK
X-Hermes-Login-Id: native:…

{"access_token":"…","refresh_token":"…","token_type":"Bearer","expires_at":1798329600,"provider":"nous","user_id":"…"}
```

Code is single use with a 120 s life. Any failure = `400 {"detail":"Invalid or expired authorization code."}`.

**Step 5, renewal.** `POST {base}/auth/native/refresh` `{"refresh_token":"…","provider":"nous"}` → same shape. **The refresh token rotates: persist the new one before using the access token.** `401 {"error":"session_expired","detail":"Refresh token expired or invalid; start a new sign-in."}` = sign in again. 503 = keep tokens, retry. 400 = empty token. Reference clients renew when less than 60 s remain (`native-oauth.ts:323-328`).

**Step 6, sign out.** `POST {base}/auth/native/logout` `{"login_id":"native:…","token":"<refresh>","access_token":"<access>"}` → `{"revoked":true|false}`. Closes that login's open sockets with **4401**.

`login_id` compatibility (server side, `routes.py:187-210`): the id goes in the header only. It is repeated in the body only for Desktop/gateway v1.1.0, recognised by `X-Hermes-Session-Token: null`, a `python-httpx/` User-Agent, or redirect path `/webapp/gateway-connections/oauth/callback`. **Released mobile apps refuse a body with any key besides the six** (test `tests/hermes_cli/test_webapp_gated_sign_out.py:597-615`, whose modelled mobile User-Agents are `Hermes/54 CFNetwork/… Darwin/…` and `ktor-client`). A server may omit the login id completely, as the standalone dashboard does (same test file, `test_native_answers_name_no_login_where_the_server_keeps_none`).

Client timeouts in Desktop: whole sign-in 5 min (`native-oauth-login.ts:51`), token POST 15 s, refresh 10 s, logout 5 s.

### 4.6 WebSocket credentials

`hermes_cli/web_server_chat.py:205-440` (`_ws_auth_reason`)

| How | Gated listener | Ungated loopback |
|---|---|---|
| `Sec-WebSocket-Protocol: hermes-gateway-v1, hermes-gateway-ticket.<ticket>` | yes, 30 s single use | yes |
| `?ticket=<ticket>` | yes, 30 s single use | Webapp one-use ticket |
| `?token=<token>` | user **access token** accepted standalone (4.2), or the deployment session token | the listener's session token (constant-time compare) |
| `?internal=` | server-spawned children only | not applicable |
| Cookies, `Authorization` header | **not used** for the upgrade | no |

Subprotocol rules: exactly one base protocol and exactly one ticket protocol; the server echoes **only** `hermes-gateway-v1`, never the ticket string. Plugin sockets use the separate pair `hermes-plugin-v1` + `hermes-plugin-ticket.<ticket>`.

Because `?token=` accepts the access token, and it is checked at connect time only, a reconnecting client must refresh the token first. Prefer tickets: URLs end up in logs.

### 4.7 WebSocket Host, Origin and peer checks

`web_server_boundary.py:296-410`

- Host: same rule as HTTP.
- Origin absent = allowed. Origin with a non-http(s) scheme, or `null` (packaged Electron: `file://`, `app://`) = allowed. `http(s)` Origin must name the listener's own host. The Webapp relay sends `Origin: <scheme>://<saved host:port>` when it dials another gateway (`webapp_relay_proxy.py:505-507`), so same-origin must pass.
- Peer: a loopback bind accepts only loopback peers.

### 4.8 WebSocket close codes

| Code | Where | Meaning | Client action |
|---|---|---|---|
| 4401 | `/api/ws` before accept; after accept on sign-out (`web_session_sockets.py:63`) | bad, expired or used credential; signed out | mint a fresh ticket once; if that is a 401, sign in |
| 4403 | `/api/ws` before accept (`chat_ws.py:105-119`) | chat disabled, Host/Origin/peer refused, ticket's profile not served | do not loop fast; show the reason |
| 1013 | gateway starting, draining or stopping (`run_api.py:615-718`) | try again later | backoff |
| 1011 | app failed to load (`run_api.py:227`) | server error | backoff |
| 4513 / 4514 | standalone serve relaying to the gateway (`web_server_session_relay.py:31-33`) | gateway unavailable / lost | backoff |
| 4400 | `/api/pub`, `/api/events` | invalid channel | bug |
| 4404, 4408 | `/api/pty`, `/api/console`, `/api/host-terminal` (`web_server_chat.py:462-492`) | chat disabled / peer not allowed | not `/api/ws` |
| 4404 | Webapp relay | saved gateway removed | stop |

A close **before** accept reaches clients as a failed upgrade with HTTP **403** and no code. A client therefore cannot tell 4401 from 4403 at dial time; it must probe `/api/auth/me` or re-mint a ticket to find out.

---

## 5. First frames and staying connected

### 5.1 Two wires behind the same URL

`gateway.ready` decides which session contract the client speaks for the life of that socket:

| `payload.session_authority` | Contract | Who |
|---|---|---|
| `true` | canonical "`hermes-gateway-v1`" (`runtime.describe`, `session.create {source,…}`, epochs, admissions) | every current gateway |
| absent / false | the older in-process `tui_gateway` contract | kept for old remotes; Desktop: "Remote legacy servers keep their existing protocol" (`apps/desktop/src/api/canonical-protocol.ts:1-4`, `client.ts:1406-1411`) |

Subsequent `gateway.ready` frames on the same socket cannot flip the choice (`dial-readiness.ts:90-98`).

A server must set `session_authority: true` **only** if it really implements the canonical contract. TUI then immediately calls `runtime.describe` (5.4) and treats a failure as a transport failure.

### 5.2 Server's first frame

`tui_gateway/ws.py:1021-1073`. Sent right after accept, before reading anything:

```json
{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{
  "skin":{"name":"default","description":"","colors":{},"light_colors":{},"dark_colors":{},"branding":{},
          "banner_logo":"","banner_hero":"","tool_prefix":"","help_header":""},
  "skin_etag":"3f1c…","change_events":true,"heartbeat":true,"replay_epoch":"b1946ac9…",
  "resumed_handshake":true,"session_authority":true,"reply_surface":true,"replay_paging":true}}}
```

| Key | Type | Meaning |
|---|---|---|
| `skin` | object, `{}` allowed | theme |
| `skin_etag` | string, default `""` | |
| `change_events` | bool, required | server broadcasts `*.changed`, so clients poll less |
| `heartbeat` | bool | server answers `gateway.ping`; the client heartbeat starts only when `true` |
| `replay_epoch` | string, required | changes when the server process restarts; resets the client's watermarks |
| `resumed_handshake` | bool | server answers `client.hello` |
| `session_authority`, `reply_surface`, `replay_paging`, `observe_computer` | bool, omitted when false | |
| `skin_profile`, `profile_skins` | string, object | host-scoped multi-profile sockets only |

Schema: `tui_gateway/contracts/events.py:56-88`.

**Deadlines**: Desktop connect 15 s, then `gateway.ready` within 15 s of the dial (`dial-readiness.ts:13`), else "Hermes gateway protocol readiness timed out". TUI 15 s, else `gateway.start_timeout`. Desktop's Test button: open within 10 s, then any frame or 750 ms still open (`gateway-ws-probe.ts:33-38`).

### 5.3 Client's first requests

If `resumed_handshake` is true (`json-rpc-channel.ts:824-857`, `gateway/session_hello.py`):

```json
{"jsonrpc":"2.0","id":1,"method":"client.hello","params":{
  "capabilities":{"server_requests":true},
  "watermarks":{"20261226_101500_ab12cd":412},
  "replay_budget_bytes":65536,"session_epochs":{"20261226_101500_ab12cd":"7"},"session_profiles":{}}}
```
```json
{"jsonrpc":"2.0","id":1,"result":{"capabilities_result":{…},"skin_etag":"3f1c…","per_session_replay":[],"open_requests":[]}}
```

Timeout 10 s; any error falls back to the legacy sequence on the same socket, never a redial. Otherwise:

```json
{"jsonrpc":"2.0","id":1,"method":"client.capabilities","params":{"server_requests":true}}
{"jsonrpc":"2.0","id":2,"method":"client.capabilities","params":{"client":{"name":"hermes-desktop","version":"1.0.6","kind":"desktop"}}}
```

The client label always travels in its own `client.capabilities` call. Desktop may also send `{"desktop_local":true}` and `{"device":{…}}` in separate calls (the last only if the server said `device_bridge: true`). Accepted keys: `server_requests, client, desktop_local, device`; unknown key = 4000, malformed `client`/`device` = 4001; `-32601` for the whole method is tolerated.

Result (`tui_gateway/connection_capabilities.py:130-140`). Flags drive client features; **a phone should return only what it implements**:

```json
{"server_requests":["approval.request","clarify.request","…"],"declines_not_shown":true,"canonical_clarify_batch":true,
 "client_activity":true,"client_activity_connection":true,"project_sessions_paging":true,
 "device_bridge":true,"device_bridge_hardware":true,"device_bridge_profiles":true,"device_bridge_connections":true,"device_bridge_allowlist":true}
```

Declaring `server_requests: true` is mandatory for a client that wants to answer approvals or questions: without it the server treats the client as pre-v7 and fails each prompt immediately (`json-rpc-channel.ts:859-866`).

Client label rules (`gateway/session_client.py:20-45`): object with `name` (required, `[a-z0-9][a-z0-9._-]{0,63}`), `version` (1-64 printable ASCII, no spaces), `kind` (1-32 chars; known: `desktop`, `webapp`, `tui`, `mobile`; an unknown kind is dropped, not refused). FlutterClaw: `{"name":"flutterclaw","version":"2.0.0","kind":"mobile"}`.

### 5.4 `runtime.describe` (canonical wire)

`gateway/session_controls.py:783-799`; result model `tui_gateway/contracts/canonical.py:466-477`.

```json
{"instance_id":"…","profile_id":"/home/me/.hermes","authority_epoch":7,
 "capabilities":["durable-admission-v1","event-replay-v1","local-cli-create-v1","acp-editor-policy-v1","acp-session-mcp-v1","clarify-batch-v1","plugin-rpc-v1","session-client-v1","session-transcript-v1","session-list-picker-v1","session-list-cursor-v1","client-identity-v1","client-activity-v1","slash-exec-attachments-v1"],
 "session_create":{"sources":["acp","cli","gui","oneshot","tool","tui"],
   "parameters":["accept_hooks","api_key","base_url","checkpoints","client","client_env","cwd","cwd_explicit","editor","follow_profile_config","ignore_rules","ignore_user_config","max_turns","model","pass_session_id","project_id","provider","reasoning","request_id","row_cwd","run_budget","safe_mode","service_tier","skills","source","title","toolsets","verbose","yolo"]},
 "skin":{…}}
```

TUI refuses to create a session, client-side, when its launch source is missing from `session_create.sources` (`apps/shared/src/gateway-canonical.ts:42`). Server aliases on `session.create`: `desktop` and `webui` are created as `gui` (`gateway/session_policy.py:115-119`; `webui` is what "shipped mobile clients" send, the test names the third-party Hermes-Relay app).

### 5.5 Heartbeats, reconnects

| Side | Rule | Source |
|---|---|---|
| Client | `{"jsonrpc":"2.0","id":"heartbeat-7","method":"gateway.ping","params":{}}` every 15 s; socket dead after 45 s without any inbound frame | `json-rpc-channel.ts:250-251` |
| Server | answers `{"jsonrpc":"2.0","result":{"ok":true},"id":"heartbeat-7"}` **from the socket reader**, even when handlers are busy | `tui_gateway/ws.py:1117` |
| Server | WebSocket ping/pong 20 s / 20 s on non-loopback binds, two consecutive misses close; none on loopback; detection budget kept under a 100 s proxy idle cap | `hermes_cli/web_server_keepalive.py:1-70` |
| Client | RPC timeout 120 s, `approval.respond` 300 s | `json-rpc-gateway.ts:72,81` |
| Client | Reconnect: 300 ms × 2^n, cap 15 s, full jitter; a socket must stay open 5 s to reset the ladder | `reconnect-backoff.ts` |
| TUI | attach reconnect 1 s to 30 s | `node/gateway-client.ts` |
| Desktop | one reconnect attempt is capped at 20 s; a toast after 5 min of failures; saved connections back off to 5 min | `lib/with-timeout.ts:20`, `use-gateway-boot.ts:165`, [DOC] |
| Desktop | HTTP liveness `GET /api/health` 10 s; 3 failures inside 60 s = down | `remote-liveness.ts:3-28` |

Max frame 384 MiB on real servers (base64 attachments). A phone should enforce a lower cap; answer oversize with close 1009. permessage-deflate is offered on non-loopback binds and is optional.

Malformed JSON gets `{"jsonrpc":"2.0","error":{"code":-32700,"message":"parse error"},"id":null}` and the socket stays open.

**Energy note for the phone-as-server role**: one attached Desktop costs a ping every 15 s per socket, a WebSocket ping every 20 s if the server sends them, and while Bot Mode is open a roster `GET /api/profiles` about every 5 s (`main.ts:13760-13800` comment "the Bot Mode poll runs every 5s"). The radio never idles. Real behaviour, not tunable from the server, except: do not send server pings (the client's heartbeat suffices), support `ETag`/304 on roster and sidebar reads, and stop listening when the user turns "Serve on network" off.

---

## 6. Version and compatibility gates

| Gate | Where | Effect if not satisfied |
|---|---|---|
| Minimum version over HTTP | none found | `/api/status.version` is display only |
| `commit` in `/api/health` | local spawned backends | not applied to a URL |
| `desktop_protocol` / `desktop_contract` in `session.info` and session snapshots | `apps/desktop/src/store/updates.ts:231,294-360` | persistent warning toast "backend out of date" (snooze 24 h), **not a block** |
| `session_create.sources` | TUI, section 5.4 | session creation refused locally |
| Subprotocol echo `hermes-gateway-v1` | local CLI/TUI dial only | "Gateway protocol mismatch; update/restart required" |
| Control-socket `runtime_protocol: 1` | local/SSH attach only | `incompatible` |
| Official plugin `requires_hermes: ">=0.23.6"` | plugin installer | plugin not installed |

`reportBackendContract(contract, protocol)`: `protocol === "hermes-gateway-v1"` passes; another explicit protocol string counts as contract 0; no protocol = numeric `desktop_contract`, which must be exactly 8 (lower = "backend out of date", higher = "app out of date"). `desktop_contract` history (`updates.ts:205-231`): v2 `file.attach` RPC, v3 `approvals.mode` config RPCs and `session.info` reconciliation, v4 explicit Fast-off, v5 large WebSocket frames for one-shot `file.attach`, v6 keyed `plugins.manage` rows, **v7 server-to-client JSON-RPC requests for every blocking prompt**, v8 current.

For a phone this marker is a promise about behaviour, not a password. Send `desktop_protocol: "hermes-gateway-v1"` only when the canonical wire passes the conformance tests in the session-protocol report. If the phone ships a partial implementation, omit it: Desktop still works and shows the warning, whose "Update Hermes" button would call an update RPC that the phone must answer with a clear error.

Desktop contract number and canonical protocol are both in-repo constants. Pin the Hermes commit in FlutterClaw's conformance tests and re-check these two constants on each upstream release.

---

## 7. How each client finds a server

- **Discovery**: none. No mDNS/Bonjour/zeroconf, SSDP or LAN scan exists in the repo. FlutterClaw may add Bonjour for its own clients; existing Hermes clients will not see it.
- **QR / setup codes / deep links**: none for a gateway URL. The Desktop `hermes://` handler knows `blueprint`, `mcp/install`, `plugin/install`, `copilot-key/start`, `close-preview`, `launch` only (`main.ts:16410-16612`). QR codes in the repo are for app download and for messaging-platform setup.
- `gateway/pairing.py` is **not** client pairing: it is the 8-character code that approves an unknown *messaging* user (Telegram, WhatsApp…) with a 1 h expiry.
- So the phone's UI must show a copyable URL (and token) for the user to type or paste.

---

## 8. RECOGNITION CHECKLIST

Notation: `{B}` = base URL, no trailing slash. "Fatal" = the client does not consider the server usable.

### 8.1 Hermes Desktop: saved connection (Settings → Machines → Add connection → Remote machine)

URL normalisation (`connection-config.ts:65-100`): no scheme = `http://`; only `http`/`https`; query, fragment and trailing slashes dropped; path prefix kept. `192.168.1.40:9120` is therefore valid input. **Plain HTTP is accepted without a warning gate** and documented for LAN/VPN use (`user-guide/desktop.md:815-850`).

**A. Authentication "Session token" (the default)**. No probe happens while typing.

| # | Request | Minimum valid answer | If it fails |
|---|---|---|---|
| 1 | Test: `GET {B}/api/status` with `X-Hermes-Session-Token: <T>` (8 s) | 200, JSON object; `version`, `install_id` optional | 401/403 = credential refused; HTML or 3xx = "endpoint is likely missing"; **fatal** |
| 2 | Test: `WS {B}/api/ws?token=<T>` (10 s) | 101, then a frame or 750 ms open | "Reached the gateway over HTTP, but the live WebSocket (/api/ws) connection failed"; **fatal** |
| 3 | Open: `GET {B}/api/health` with the same credential (5 s, poll 500 ms, budget 180 s) | `{"ok":true}` 200; or 404 then `/api/status` | 401/403 terminal, 5xx keeps polling |
| 4 | Roster: `GET {B}/api/profiles` (8 s, ~5 s poll in Bot Mode) | `{"profiles":[{"name":"default"}]}` | the connection shows offline; `default` is added when absent |
| 5 | `WS {B}/api/ws?token=<T>` | 101 + `gateway.ready` within 15 s | **fatal**, retried with backoff |
| 6 | `client.hello` or `client.capabilities` | result or `-32601` | tolerated |
| 7 | in parallel: `/api/config`, `/api/config/defaults`, `/api/profiles/sessions/sidebar`, `/api/fs/default-cwd` | JSON; errors tolerated | degraded UI |
| 8 | `session.list` / `session.create` / `session.resume` … | per wire (5.1) | |

In this mode `auth_required` is not consulted. A gated server that accepts the token on header and `?token=` is fully valid; that is how a real gateway with `HERMES_DASHBOARD_SESSION_TOKEN` behaves.

**B. Authentication "Sign in"**.

| # | Request | Minimum valid answer | If it fails |
|---|---|---|---|
| 1 | `GET {B}/api/status` (8 s, no credential) | `{"auth_required":true,"auth_flows":["cookie","native_pkce"], …}` | "can't tell yet"; sign-in falls back to the embedded window |
| 2 | `GET {B}/api/auth/providers` (8 s) | `{"providers":[{"name","display_name","supports_password"}]}` | generic label |
| 3a | **All providers `supports_password: true`** (or no `native_pkce`): an app window loads `{B}/login` and polls its cookie jar every 750 ms (reveal at 2.5 s, silent deadline 12 s) for `hermes_session_at*`/`hermes_session_rt*` | an HTML page that ends by setting those cookies | user stays on the page |
| 3b | **At least one non-password provider and `native_pkce`**: system browser at `{B}/auth/native/authorize?…`, loopback callback, `POST {B}/auth/native/token` (15 s) | section 4.5 | error shown, no automatic fallback (`main.ts:14076-14090`) |
| 4 | `POST {B}/api/auth/ws-ticket` with Bearer or cookies (8 s; on 401 one refresh and retry) | `{"ticket":"…","ttl_seconds":30}` | sign-in required |
| 5 | `WS {B}/api/ws?ticket=<t>&desktop_login=<uuid>` | 101 + `gateway.ready` | **fatal** |
| 6+ | as in A | | |

Strategy code: `resolveLoginStrategy`, `native-oauth.ts:110-123`. Note the Desktop dial to a remote uses the **query** form of the ticket and has an `Origin` of `file://`/`app://`/`null`; a fresh ticket is minted for every (re)connect. **Unknown query parameters (`desktop_login`, `native_dial`) must be ignored.**

**C. Primary machine → Remote machine, first run**: same as B step 1, but the mode is chosen automatically: `auth_required: true` = Sign in, `false` = token field (`global-remote-session-route.ts:110-140`). A gated phone that wants the token field offered here cannot get it: the user must use Saved connections or the environment variables below. This is a reason to support the sign-in flow too.

**D. Environment**: `HERMES_DESKTOP_REMOTE_URL` + `HERMES_DESKTOP_REMOTE_TOKEN` (both required) = mode A, overrides settings (`main.ts:7947-7955,8367`). `HERMES_DESKTOP_REMOTE_READY_TIMEOUT_MS` only concerns SSH-started remotes (`remote-lifecycle.ts:76-90`).

Extra per-connection HTTP headers can be configured (Cloudflare Access service tokens); they are also added to the upgrade.

### 8.2 Webapp

**A. The Webapp served by the server itself** (browser opens `{B}/`). Needs the SPA bundle and many `/api/*` routes. Order: `GET /` (302 to `/login` when gated) → sign-in → `GET /` with injected bootstrap → `GET /api/profiles` → `POST /api/webapp/socket-ticket?socket=gateway[&profile=]` (20 s) → `WS /api/ws?native_dial=browser[&profile=]` with protocols `hermes-gateway-v1, hermes-gateway-ticket.<t>`; the server must echo `hermes-gateway-v1`. `native_dial=browser` makes the page assume the canonical wire even before `gateway.ready` (`client.ts:656-660`). Not a goal for a phone.

**B. A real gateway's Webapp with the phone saved as another machine** (server-side relay). This is a real use: the user's PC gateway lists the phone. All requests come from the PC's Python process, not from a browser:

| # | Request | Minimum valid answer |
|---|---|---|
| 1 | Test: `GET {B}/api/status` with `X-Hermes-Session-Token` or Bearer (8 s, no redirects) | status < 400; non-JSON tolerated (`gateway_connections_probe.py:50-62`); 401/403 = "refused the saved credential" |
| 2 | Sign-in option: `GET /api/status` must list `native_pkce` in `auth_flows`; then section 4.5 with redirect path `/webapp/gateway-connections/oauth/callback` | six-key token answer; `login_id` read from header or body |
| 3 | REST through `/api/relay/<id>/<path>` = `{B}/<path>` | JSON. Only headers that describe the body are passed back; a 401 becomes `409 relay_reconnect` in the browser |
| 4 | `POST {B}/api/auth/ws-ticket` (Bearer mode only) | ticket |
| 5 | `WS {B}/api/ws?…&token=<T>` or `&ticket=<t>`, `Origin: <scheme>://<host:port of {B}>`, offered subprotocols copied from the browser, open timeout 15 s, no compression | 101 + `gateway.ready` (`webapp_relay_proxy.py:495-508`) |

Consequence: the phone must accept a same-origin `Origin` equal to the URL the user typed, and must tolerate being offered `hermes-gateway-v1` without a ticket protocol when the credential is in the query.

### 8.3 TUI and CLI

There is **no** `hermes connect <url>`. A remote is given by one environment variable:

```bash
HERMES_TUI_GATEWAY_URL='ws://192.168.1.40:9120/api/ws?token=<T>' hermes
HERMES_TUI_GATEWAY_URL='wss://host.tailnet.ts.net/api/ws?token=<T>' hermes
```

| # | Step | Minimum valid answer |
|---|---|---|
| 1 | URL must be `ws`/`wss` with a host; "Invalid explicit gateway WebSocket URL; no local fallback" otherwise (`hermes_cli/gateway_client.py:391-404`) | |
| 2 | WebSocket dial of the URL **verbatim**: no subprotocols, no extra headers, 10 s open timeout (Python) / 15 s to ready (Ink) | 101 |
| 3 | first frame | `gateway.ready` |
| 4 | if `session_authority: true`: `runtime.describe` | result with `session_create.sources` containing `tui` (Ink) / `cli` (Python). Failure = socket dropped and redialled |
| 5 | `session.create {"source":"tui", …}` | per canonical wire |

No HTTP request precedes the socket. Use `?token=`: a `?ticket=` URL works once and then fails on the first reconnect. With no `session_authority` the Ink TUI uses the legacy wire (`node/gateway-client.ts:216-232`). The Python one-shot/chat path always calls `runtime.describe` (`hermes_cli/gateway_chat.py:197`), so it needs the canonical wire.

Profile selection travels as `profile` in RPC params, for Desktop remotes too (their ticketed URL has no profile, `main.ts:13920-13940`). `?profile=` on `/api/ws` is only sent by browser Webapp dials and read by the standalone serve relay (`web_server_session_relay.py:503`), which closes 4403 when it contradicts the ticket.

### 8.4 Official Hermes mobile app

Closed source, so this list combines docs, server comments and tests. App: "Hermes Agent by Nous Research", iOS 26+ (`id6807440627`), Android 9+ (`ai.nousresearch.hermes.mobile`) [DOC mobile.md].

UI flow [DOC]: *Connect to a Self-Hosted Server* → **Direct** → full `https://<host>` URL without port → "Hermes detects Nous Portal sign-in automatically and switches **Method** to **Browser**" → Connect → sign in → choose agents. An **SSH mode** also exists (`developer-guide/gateway-ssh-clients.md`: "Desktop or mobile SSH mode").

| # | Request | Basis | Minimum valid answer |
|---|---|---|---|
| 1 | `GET {B}/api/status` (public) | [INFERRED] "detects … automatically" can only come from here and #2 | `auth_required`, `auth_flows` with `native_pkce`, `auth_providers` |
| 2 | `GET {B}/api/auth/providers` | [INFERRED] | providers array; `supports_password` decides Browser vs. password form |
| 3 | `GET {B}/auth/native/authorize…` in a browser, redirect `http://127.0.0.1:<port>/callback` | server refuses anything but a loopback redirect, "every app uses `/callback`" [TEST `test_webapp_gated_sign_out.py:634`] | section 4.5 |
| 4 | `POST {B}/auth/native/token` | [TEST] | **exactly** the six keys; login id in the header only |
| 5 | `POST {B}/api/auth/ws-ticket` with Bearer | [TEST `test_webapp_ws_originless_remote_ticket.py`] | ticket |
| 6 | `WS {B}/api/ws`, subprotocols `hermes-gateway-v1, hermes-gateway-ticket.<t>`, **no Origin** | [TEST] the Android app (ktor); `run_api.py:656-657` | 101 echoing `hermes-gateway-v1`, then `gateway.ready` |
| 7 | `GET {B}/api/profiles`, then session RPCs; label observed in tests `{"name":"hermes-mobile"…,"kind":"mobile"}` | [TEST] | see 2.6 |
| 8 | `POST {B}/auth/native/refresh` | [TEST] | six keys again |
| 9 | `GET/POST {B}/api/plugins/hermes-mobile-app-connector/{setup,pair,…}`; plugin sockets with `?ticket=` and no Origin | [TEST `test_plugin_ws_tickets.py:640+`], plugin README | 404 = plugin missing: notifications unavailable [INFERRED non-fatal] |

Strictness known: refuses unknown JSON keys in the token body. **Assume it may be equally strict on other bodies**: for `/api/status`, `/api/auth/providers`, `/api/auth/ws-ticket` and `/api/profiles`, send only keys that upstream sends, with upstream types.

Plain `http://`: the server test models a remote peer on a LAN address dialling `ws`, reported as issue #147361 for the Android app, so direct LAN use existed on Android; docs only show HTTPS. iOS behaviour under App Transport Security is unknown. **Verify on real devices before promising "works with the official mobile app".**

---

## 9. FlutterClaw as a server: the recipe

### 9.1 Principles

- Report your own identity. `version` is FlutterClaw's own version. `display_name` of the provider and of the default profile say "FlutterClaw". Do not reuse `nous`/`basic`/`session-token` semantics you do not implement, and do not use Nous logos or product names as your own identity.
- The gate is always on when the socket is reachable from another device. `auth_required: false` is only honest on a loopback-only bind.
- Real JSON for every path under `/api/`. Never 3xx, never HTML.

### 9.2 Minimum route set

| Route | Auth | Answer |
|---|---|---|
| `GET /api/health` | public | 2.1 with `"commit": null` |
| `GET /api/status` | public | 9.3 |
| `GET /api/auth/providers` | public | `{"providers":[{"name":"flutterclaw","display_name":"FlutterClaw (approve on phone)","supports_password":false}]}` |
| `GET /auth/native/authorize` | public | HTML approval page (9.4), 400s of section 4.5 |
| `POST /auth/native/token`, `/refresh`, `/logout` | public | section 4.5 |
| `GET /api/auth/me` | yes | 2.5 with `"provider":"flutterclaw"` |
| `POST /api/auth/ws-ticket` | yes | 2.4 |
| `WS /api/ws` | ticket or token | sections 4.6 and 5 |
| `GET /api/profiles`, `/api/profiles/active` | yes | 2.6; one row per FlutterClaw agent, exactly one `is_default: true`, first name `default` |
| `GET /api/config`, `/api/config/defaults` | yes, public | `{}` or the subset you support |
| `GET /api/profiles/sessions/sidebar` | yes | see the sessions report; a JSON 404 is tolerated |
| `GET /api/fs/default-cwd` | yes | JSON; 404 tolerated |
| `GET /login` | public | HTML: "This is a FlutterClaw phone. Sign in from your Hermes app." or the approval page |
| any other `/api/*` | yes | 401 first when unauthenticated, then `404 {"detail":"No such API endpoint: /api/x"}` |

### 9.3 `/api/status` for a phone

Signed out:

```json
{"version":"2.0.0","release_date":"2026-12-26","gateway_running":true,"gateway_state":"running",
 "auth_required":true,"auth_providers":["flutterclaw"],"auth_flows":["native_pkce"],"peer_access":0,
 "components":{"gateway":{"status":"ok"},"dashboard":{"status":"ok"},"storage":{"status":"ok"},"platforms":{"status":"ok"}},
 "overall":"ok"}
```

Signed in, add: `"install_id":"<stable random UUID created at first launch>"`, `"profiles"`, `"parked_profiles":[]`, `"gateway_mode"`, `"active_agents"`, `"active_sessions"`, `"gateway_busy"`, `"gateway_platforms":{}`.

- `auth_flows`: real gateways send `["cookie","native_pkce"]`. Send `"cookie"` only if `/login` can set the session cookies.
- `install_id` must be unique per installation and survive app updates. A copied id would make Desktop merge two machines into one row.
- No capability flag (`import_*`, `profile_import`, `fs_rename`, `config_unset`) unless implemented. `profile_import`/`import_keep_host` advertise data transfer to the phone.

### 9.4 Approval-on-phone sign-in (recommended, works with unmodified clients)

A provider with `supports_password: false` plus `native_pkce` makes Desktop, the Webapp's saved connections and (inferred) the mobile app open `{B}/auth/native/authorize…` in a browser and wait for the loopback redirect. The spec leaves the page's content to the server, so the phone can render its own page:

1. Validate parameters exactly as in 4.5. Allocate a pending record: `challenge`, `redirect_uri`, `state`, peer IP, expiry 600 s, and a random 2-3 character **match code**. Caps 8 per IP, 256 total (a phone can use 3 and 16).
2. Return HTML that shows the match code and polls a non-guessable status URL (or uses a plain form submit loop with `<meta http-equiv="refresh">`, which needs no script).
3. The phone shows a sheet and, if the app is in background, a local notification: "Allow *Hermes Desktop at 192.168.1.20* to control FlutterClaw? Code **K7**." Require device unlock (biometrics) to approve. Show scopes in plain words.
4. On approval the page navigates to `redirect_uri?code=<32 random bytes b64url>&state=<state>` (302 or script). On denial `redirect_uri?error=access_denied&state=…`; Desktop reports "Sign-in cancelled" (`native-oauth-login.ts:190-203`).
5. `POST /auth/native/token`: the code is single use, 120 s, deleted on any attempt; `base64url(sha256(code_verifier)) == challenge` with a constant-time compare.
6. Issue random opaque tokens: access 12 h or less, refresh 30 days rotating. Store only SHA-256 digests, with a device label, creation time and last use. Keep the previous refresh token valid for a short overlap (for example 60 s) bound to the same rotation, because a lost response would otherwise sign the client out.
7. Show "Connected computers" in Settings, with revoke. Revoking closes the open sockets with 4401.

Body keys: exactly the six of 4.5 (`expires_at` integer unix seconds). Login id, if you keep one, only in `X-Hermes-Login-Id`. If you do support `/auth/native/logout`, also repeat it in the body for the three frozen v1.1.0 signatures (4.5), or omit the id everywhere; both are valid.

### 9.5 Session token (required for the TUI, simplest for Desktop)

- 32 random bytes, base64url, generated on device, shown with a copy button, regenerable (closes sockets that used it with 4401).
- Accept it on `X-Hermes-Session-Token`, `Authorization: Bearer` and `?token=`. Constant-time compare. Rate-limit failures per IP.
- It grants owner access. Say so in the UI. Prefer 9.4 whenever a browser is available. Never log query strings.
- Provide the two copyable strings: `http://192.168.1.40:9120` + token (Desktop) and `HERMES_TUI_GATEWAY_URL='ws://192.168.1.40:9120/api/ws?token=…'` (TUI).

Password sign-in is not needed. If it is ever added: `supports_password: true` sends Desktop to an embedded window on `/login` that must set `hermes_session_at[_<16 hex>]` cookies, and REST must accept these cookies with the CSRF rule of 4.3. That is more surface than 9.4 for less safety.

### 9.6 `/api/ws` upgrade algorithm

```
parse Host -> invalid/unaccepted: 403 on upgrade
Origin present and scheme is http/https: host[:port] must equal Host -> else 403
Origin "null", file:, app:, or absent -> ok
credential:
  protocols = split(Sec-WebSocket-Protocol)
  t = the only "hermes-gateway-ticket.*"; requires exactly one "hermes-gateway-v1"; malformed set -> 403
  else ?ticket= ; else ?token= ; else 403
  ticket: constant-time lookup, delete first, then check age <= 30 s
accept: Sec-WebSocket-Protocol: hermes-gateway-v1  only if the client offered it; never echo the ticket
ignore unknown query parameters (native_dial, desktop_login, profile)
send gateway.ready before reading
```

If the client offered `hermes-gateway-v1` but put the credential in the query (Webapp relay), echo `hermes-gateway-v1`: a WebSocket client may treat a missing selection as fine, but a selection it did not offer as an error. `dart:io` note: `WebSocketTransformer.upgrade(request, protocolSelector: (p) => 'hermes-gateway-v1')` throws when the selector's answer is not among the offered values, and echoes whatever is returned, so return the base protocol, never `p.first`. Authenticate before calling `upgrade`, and answer 403 with `request.response` on refusal, which is what Hermes clients see today.

Answer `gateway.ping` directly in the socket listener, before any queue, so a long tool run cannot delay it past 45 s.

### 9.7 What would make a phone be rejected, and the honest fix

| Symptom | Cause | Fix |
|---|---|---|
| "endpoint is likely missing" | HTML or redirect under `/api` | JSON 404, no redirects |
| Green HTTP test, red WebSocket | Host/Origin check, wrong token on `/api/ws`, or `/api/ws` not implemented | 9.6 |
| "protocol readiness timed out" | no `gateway.ready` within 15 s | send it first |
| Chat opens, approvals never show | server ignored `server_requests: true`, or emits `<kind>.request` events instead of JSON-RPC requests | implement contract v7 server→client requests |
| Repeating "backend out of date" toast | no `desktop_protocol`/`desktop_contract` | implement and declare the canonical wire |
| Mobile app sign-in fails after approval | extra key in token body, `expires_at` as string | six keys, integer |
| `redirect_uri` error on sign-in | custom scheme or `localhost` | loopback IP literal only |
| Two phones shown as one | shared `install_id` (restored backup, cloned device) | regenerate when the keychain marker does not match the stored id |
| Desktop cannot connect after a few minutes | phone OS suspended the app | section 10.3 |
| Certificate error | self-signed HTTPS | clients use normal TLS validation and offer no bypass; use plain HTTP inside a VPN/LAN, or a real certificate |
| Desktop offers no token field for the "primary machine" | `auth_required: true` | use Saved connections, 9.4, or the env pair |

---

## 10. Reaching a phone

### 10.1 What the clients allow

| Client | `http://LAN-IP:port` | `http://100.x.y.z` / MagicDNS | HTTPS with public CA | Self-signed HTTPS |
|---|---|---|---|---|
| Desktop | yes | yes | yes | no |
| Webapp saved connection (server relay) | yes | yes, if the PC running that gateway is on the tailnet | yes | no |
| TUI/CLI `ws://` | yes | yes | yes | no |
| Browser opening the phone's own pages | yes, without secure-context APIs | same | yes | warning page |
| Official mobile app | Android: evidence of LAN use [TEST]; iOS unknown | same | documented path | no [INFERRED] |

Hermes itself allows plain HTTP on LAN (`hermes webapp --host 0.0.0.0`, `hermes webapp register --lan`) and advises HTTPS, VPN or trusted LAN; it warns never to port-forward the port to the internet.

### 10.2 Transport options for the phone

1. **LAN**: bind `0.0.0.0:9120` (same default port as Hermes, so `192.168.1.40:9120` matches the docs), show the Wi-Fi IPv4 address, and refuse to bind on cellular-only connectivity unless a VPN interface is chosen. Traffic, including the token, is readable on that network: say so, and default to off. IP changes with DHCP; watch connectivity and refresh the displayed URL.
2. **Tailscale app on the phone**: the phone has a stable `100.x` address and MagicDNS name; traffic is encrypted by WireGuard, so plain `http://phone-name:9120` is acceptable under every client's rules. FlutterClaw needs no Tailscale code: bind `0.0.0.0` or the VPN interface address. Inbound reachability of app listeners through the Android/iOS Tailscale apps and `tailscale serve` support there are not described in the Hermes repo; test on devices [INFERRED].
3. **HTTPS**: needs a terminator in front. From the repo: Tailscale Serve and Cloudflare Tunnel run on a computer. Embedding `tsnet` through the project's existing Go toolchain (C2WNet) is possible in principle and large; not evaluated here.
4. **Reverse direction (best for energy)**: the phone connects *out* to the user's real Hermes gateway as a client plus Device Access node (sections 11, 12). No inbound reachability needed, works on cellular, survives NAT.

Never offer internet exposure without TLS and sign-in.

### 10.3 Lifecycle limits

- iOS suspends the app shortly after backgrounding; listening sockets stop answering. Desktop will show the phone offline and retry with backoff up to 15 s (saved connections up to 5 min). Present iOS serving as "while the app is open" and keep the screen awake only with user consent.
- Android can serve from a foreground service with a persistent notification. Doze and OEM killers still apply on battery.
- On return to foreground: rebind, keep the same `install_id`, **change `replay_epoch` only if the process restarted**, keep tokens valid. Clients then resume without a new sign-in.
- Local-network permission on iOS (`NSLocalNetworkUsageDescription`) is required for LAN peers.

---

## 11. FlutterClaw as a node of a real Hermes: Device Access

This is the only surface in Hermes that lets an agent on a server act on a phone. It is implemented by the official plugin `hermes-mobile-app-connector` (default-installed on Hermes ≥ 0.23.6, `plugin-catalog/hermes-mobile-app-connector.yaml`), MIT. Nothing in it checks which app registers. Precondition: the client is signed in to the gateway (section 12).

Code/doc disagreement: `user-guide/mobile.md` says "Device Access integrations (Calendar, Health…) are not currently enabled", while plugin 2.0.4 ships the full API and tools. Read as: the official app does not expose it yet.

The other device bridge, `client.capabilities {device:{…}}` with `device.exec`, is for a *computer*: `UserDeviceDescriptor.os` accepts `windows|macos|linux` only (`tui_gateway/contracts/liveness.py:55+`). Do not declare a phone there.

### 11.1 Endpoints

Base `{B}/api/plugins/hermes-mobile-app-connector`, normal gateway credential, `?profile=<agent>` selects the agent. Each agent has its own registry. Source: `PLUGIN/dashboard/device_api.py`, `PLUGIN/device/bridge.py`, `PLUGIN/openapi.yaml`.

**Probe**: `GET /setup` → `{"protocol_version":2,"plugin_version":"2.0.4","state":"ready","profiles":["default","coder"]}`. 404 = plugin absent or disabled for that server. (In multi-listener servers a stopped plugin may answer 404 with the generic API body.)

**Register or update**: `PUT /devices/{device_id}`

```json
{"name":"Pixel 10","grants":["calendar.read","location.read","alarms.manage"],
 "token":"<32-128 chars, random, generated by the phone>",
 "scope":{"calendar_ids":["c1"],"calendars":[{"id":"c1","title":"Work","writable":true}],
          "health_metrics":["steps","sleep"],"health_write_metrics":["water"],"contact_fields":["phone","email"]},
 "features":["reminders.update","reminders.query"]}
```
→ `{"status":"registered"}`. Limits: name 1-128, at most 16 grants, at most 64 features, at most 128 calendars. `features` is optional. `device_id` is chosen by the phone and must be stable; `token` authenticates later calls. Unknown grant names are refused (409); unknown features are ignored. The server drops a grant whose scope is empty: `calendar.*` without `calendar_ids`, `health.read` without `health_metrics`, `health.write` without `health_write_metrics`, `contacts.read` without `contact_fields` (`bridge.py:239-262`).

There is no DELETE route. **To withdraw, `PUT` again with fewer grants, or `"grants":[]`**: queued requests that no longer qualify become `cancelled` and their stored results are erased. Register on every change of an OS permission. A device with no grants makes no tool available; the agent's tool list is cached about 30 s. Register `features: ["reminders.update","reminders.query"]` if implemented, otherwise the agent tells the user that "the Hermes Agent app on the iPhone is too old", a text the plugin hard-codes. Tool descriptions also name "Hermes Agent Settings" and "Apple Health": users of FlutterClaw will see the official app's name in agent replies.

Grants: `calendar.read`, `calendar.write`, `reminders.read`, `reminders.write`, `health.read`, `health.write`, `location.read`, `contacts.read`, `alarms.manage`. `contact_fields`: `phone|email|birthday|address`.

**Claim work**: `POST /devices/{device_id}/pending`, header `X-Hermes-Mobile-Device-Token: <token>`, no body:

```json
{"requests":[{"id":"…","profile":"default","device_id":"…","operation":"calendar.events",
  "arguments":{"start":"2026-12-27T00:00:00Z","end":"2026-12-28T00:00:00Z"},
  "status":"running","created_at":1798300000.41,"expires_at":1798300300.41,"result":null,"lease":"<32 hex>"}]}
```

`created_at`/`expires_at` are floating-point unix seconds (parse as `num`).

Up to 4 per call; the lease lasts 35 s, after which the request can be claimed again.

**Answer**: `POST /devices/{device_id}/results/{request_id}`, same header:

```json
{"lease":"<32 hex>","result":{"status":"succeeded","data":{"events":[]},"observed_at":"2026-12-26T23:59:00Z"}}
```

`status`: `succeeded | unavailable | failed`; `error` string for the last two. At most 128 000 bytes. Repeating the same answer is idempotent.

**Read back**: `GET /requests/{request_id}`.

**Errors** `{"detail":…}`: 401 device token missing or under 32 chars; **403 device token wrong or device unknown (the login is still valid, do not sign out)**; 409 refused by a rule; 422 invalid body; 503 storage busy, retry.

### 11.2 Operations and arguments

From `PLUGIN/device/__init__.py:305-380` and `PLUGIN/device/bridge.py:22-30,284-460`. `instant` = ISO 8601 with timezone; `day` = `YYYY-MM-DD`. `*` = required. The phone receives only these arguments (`device_id`, `wait_seconds`, `idempotency_key`, `notify_when_ready` are stripped).

| Operation (grant) | Arguments | Expected `data` |
|---|---|---|
| `calendar.events` (calendar.read) | `start`* instant, `end`* instant (at most 31 days), `calendar_ids` string[] ⊆ shared; default all shared | `{"events":[…]}`, up to 50 |
| `calendar.create` (calendar.write) | `title`*, `start`*, `end`*, `notes`, `calendar_id` | `{"id":"…"}` |
| `reminders.list` (reminders.read) | `status` incomplete\|completed\|all, `due_start`, `due_end`, `completed_start`, `completed_end` instants (completed_* only with `status:"completed"`), `include_undated` bool, `list_ids` ≤50, `query` ≤200, `limit` 1-100 (50), `offset` | `{"reminders":[{id,title,list,list_id,notes,priority,due\|due_date+all_day}], lists:[{id,title,writable,default}], total, next_offset}` |
| `reminders.create` (reminders.write) | `title`* ≤1000, one of `due` instant / `due_date` day, `notes` ≤4000, one of `list_id` ≤256 / `list` ≤300, `priority` none\|low\|medium\|high | the reminder |
| `reminders.update` (reminders.write) | `id`*, at least one of `title, notes, due, due_date, clear_due:true, list_id, list, priority, completed` | the reminder |
| `reminders.complete` (reminders.write) | `id`* | the reminder |
| `health.summary` (health.read) | `start`*, `end`* (exclusive, up to 2 years), `metrics`, `interval` hour\|day\|week\|month (hour ≤4 days, day ≤92 days) | buckets plus `metrics.<category>`: summed ones `{unit,total,series}`, others `{unit,average,minimum,maximum,latest,series}`; `sleep`, `mindfulness`, `workouts` special; `null` = no data |
| `health.log` (health.write) | `entries`* 1-20 `{metric*,value*>0}`, `date` instant, `food` | status |
| `location.current` (location.read) | none | `latitude`, `longitude`, accuracy, timestamp |
| `contacts.search` (contacts.read) | `query`* ≤200, `limit` 1-10 (5), `fields` ⊆ phone, email, birthday, address | `{"contacts":[{"name":…}]}` |
| `alarms.list` (alarms.manage) | none | alarms and timers set by this app: id, label, kind, state, schedule |
| `alarms.create` (alarms.manage) | exactly one of `at` instant / `time` `HH:MM`; `weekdays` monday…sunday only with `time`; `label` ≤100 | id |
| `timers.start` (alarms.manage) | `duration_seconds`* 1-86400, `label` | id |
| `alarms.cancel` (alarms.manage) | `id`* | status |

`data` is free-form JSON for the plugin: it is passed to the model as is. The shapes above come from tool descriptions and tests, so they are what the agent is told to expect, not validated. Units for `health.log`: water mL, caffeine and sodium mg, dietary_energy kcal, protein/carbohydrates/fat/sugar/fiber g, weight kg, body_fat percent, mindful_minutes minutes.

Health metrics for reading: active_energy, blood_glucose, blood_oxygen, blood_pressure, body_fat, body_mass_index, caffeine, carbohydrates, cycling_distance, dietary_energy, exercise_minutes, fat, fiber, flights_climbed, heart_rate, heart_rate_variability, height, lean_body_mass, mindful_minutes, protein, respiratory_rate, resting_energy, resting_heart_rate, sleep, sodium, stand_minutes, steps, sugar, vo2_max, walking_heart_rate, walking_running_distance, water, weight, workouts, wrist_temperature. For writing: body_fat, caffeine, carbohydrates, dietary_energy, fat, fiber, mindful_minutes, protein, sodium, sugar, water, weight.

Rules: request TTL 300 s (15-900), at most 32 pending, arguments ≤ 16 000 bytes; if two devices grant the same data the agent must name a `device_id`; a tool call waits up to 20 s for the phone, then returns pending; results are pruned after 24 h; writes carry an idempotency key.

### 11.3 Delivery without the Nous relay

There is no long-poll and no push to a third-party app, so the phone must call `/pending`:

- while the app is in foreground and signed in: every 2-3 s only while a turn is running for that agent (known from the session socket), otherwise every 15-30 s, plus once on each resume;
- on background wake (own relay, section 13, or OS background task): one claim loop until empty;
- answer `unavailable` immediately when a permission was withdrawn, so the agent does not wait 20 s.

Camera, screen, canvas, SMS, notifications listing, shell: **no Device Access operation exists**. FlutterClaw's richer tools (40+) can only be offered to a real Hermes in another honest way: an MCP server exposed by the phone, or a small FlutterClaw plugin for Hermes in the public plugin catalog (plugins may register tools and `/api/plugins/<id>/…` routes and sockets). Design choice for the architecture phase.

---

## 12. FlutterClaw as a client of a real Hermes gateway

### 12.1 URL entry

Accept what Desktop accepts: trim; no scheme means `http://` for IP literals, `localhost`, single-label, `.local`, `.lan`, and `https://` first for public names (Desktop always assumes `http://`; trying https first for public names is a safe improvement); keep the path prefix; drop query and fragment. When the user pastes `ws(s)://…/api/ws?token=…`, extract base and token. Warn on `http://` to a public address. Ports: 9120 default hint, 9119 for old dashboards.

### 12.2 Probe and method selection

```
GET {B}/api/status            timeout 8 s, followRedirects=false, Accept: application/json
  network error / TLS error  -> show exact class (DNS, refused, timeout, certificate)
  3xx                        -> show target; often an access proxy or http->https; offer the https URL
  HTML                       -> "not a Hermes gateway, or an access proxy is in front"
  400 "Invalid Host header"  -> server not configured for this name (webapp.public_url / --host)
  200 JSON without "version" and "auth_required" -> not Hermes
  auth_required == false     -> session token (loopback/tunnel case)
  auth_required == true:
      GET {B}/api/auth/providers (8 s, best effort)
      "native_pkce" in auth_flows and providers not empty -> Browser sign-in (default)
      else                                                -> session token only
```

`HttpClient` in `dart:io` follows redirects for GET by default: set `request.followRedirects = false`. Keep tokens bound to the exact base URL that issued them and never send them after a redirect.

### 12.3 Browser sign-in on a phone

Use section 4.5 for **every** interactive provider, password ones included: the system browser page handles the form, the app never sees the password. Several providers: pass `provider=<name>` from a picker, or omit it and let the server render the chooser.

- Loopback server: `HttpServer.bind(InternetAddress.loopbackIPv4, 0)`, path `/callback`, `redirect_uri = http://127.0.0.1:<port>/callback`. A custom scheme or universal link is refused by the server.
- Open in Custom Tabs (Android) or `SFSafariViewController`/`ASWebAuthenticationSession` (iOS), not an embedded WebView. These stay inside the app's foreground session, so the loopback server keeps running; an external Safari switch could suspend the app before the redirect arrives [INFERRED, test on device]. When the callback arrives, answer a small page and dismiss the sheet programmatically. `ASWebAuthenticationSession` cannot itself catch an `http` callback; the loopback server does.
- Timeout 5 min; cancel closes the server. Validate `state`; treat `error=access_denied` as cancel.
- Redeem at once (120 s limit). Store tokens in Keychain/Keystore, together with `provider`, `expires_at`, `user_id`, `X-Hermes-Login-Id`, and the base URL.
- This works against a gateway protected by Nous Portal OAuth without FlutterClaw being registered with Nous: the gateway's own OAuth client does the upstream round trip. Do not call Portal endpoints and do not try to obtain Portal passes.

Reference implementation to port: `hermes_cli/gateway_connections_oauth.py` (Python, complete, including paste-back of the redirect URL when the browser is on another machine) and `apps/desktop/electron/native-oauth*.ts`.

### 12.4 Requests

```http
GET {B}/api/profiles HTTP/1.1
Authorization: Bearer <access>
Accept: application/json
User-Agent: FlutterClaw/2.0.0 (Android)
```

Never send an `Origin` header, cookies, or `X-Hermes-Session-Token: null` (that last one selects the frozen v1.1.0 answer shape, 4.5). In session-token mode send `X-Hermes-Session-Token: <T>` and no `Authorization`.

Token renewal, single-flight per connection:

```
ensureFresh(): if expires_at - now < 60 s -> refresh()
refresh(): mutex; POST /auth/native/refresh {refresh_token, provider} (10 s)
   200 -> persist both tokens atomically, then release waiters
   401 -> delete tokens, state = signInRequired
   503, network, timeout -> keep tokens, retry with backoff
on REST 401: refresh once, replay once (GET, or requests that are idempotent), then signInRequired
```

Two concurrent refreshes with the same rotating token can sign the user out: the mutex is mandatory, also across Dart isolates (foreground service).

### 12.5 Socket

```
loop:
  ensureFresh()
  ticket = POST /api/auth/ws-ticket            (8 s; 401 -> refresh once)
  ws = WebSocket.connect("{ws(s)}://host[:port]{prefix}/api/ws",
        protocols: ["hermes-gateway-v1", "hermes-gateway-ticket.$ticket"])
  require ws.protocol == "hermes-gateway-v1"
  first frame must be gateway.ready within 15 s
  client.hello (resumed_handshake) or client.capabilities {server_requests:true}
  client.capabilities {client:{name:"flutterclaw",version,kind:"mobile"}}
  if session_authority: runtime.describe
  heartbeat 15 s / 45 s only if payload.heartbeat
on close/failure: section 4.8; backoff random(0, min(15 s, 300 ms * 2^n)); reset after 5 s stable
```

`dart:io` `WebSocket.connect` sends no `Origin`, which is the shape the server treats as a native client. Session-token mode has no ticket route guarantee on every old server, so dial `?token=<T>` there. Set `pingInterval` to null: the application heartbeat suffices and the server already pings on LAN binds; `dart:io` answers pings automatically.

Upgrade refused with HTTP 403: re-mint once; if minting works and the dial is still refused, report "server refuses this address (Host/Origin) or chat is disabled" instead of "signed out".

Background: close the socket cleanly when the app is backgrounded with no running turn, keep the watermarks (`session_id → last seq`, `replay_epoch`), and resume through `client.hello` on return. Do not try to keep a socket alive in the background on iOS.

### 12.6 Ungated loopback/SSH servers

If `auth_required` is false the server is bound to loopback, so a phone can only see it through a tunnel: treat it as SSH mode.

### 12.7 SSH mode (optional)

`developer-guide/gateway-ssh-clients.md` specifies it for "Desktop or mobile SSH mode":

1. `hermes gateway tickets --probe --json` → `{"protocol":1,"purposes":["native-http","native-profile-create","native-profile-registry","interactive"],"windows_service_session":false}`. Unknown command = old Hermes: fallback `hermes serve --isolated`. After a successful probe never fall back.
2. `hermes gateway attach --start --json` → one object with `url`, `protocols`, and `endpoint{api_origin,profile_id,instance_id,authority_epoch,runtime_protocol:1,supervisor,capabilities[],control_home,code_sha}`. The gateway started this way exits after about 10 idle minutes.
3. Forward the loopback port of `api_origin` over the same SSH connection.
4. Keep `hermes gateway tickets --serve --json` running: line-delimited JSON, max 65 536 bytes per line. First line `{"type":"hello","protocol":1,"endpoint":{…}}` or `{"type":"error","error":{"code":"absent|starting|draining|incompatible|inaccessible|conflict","reason_code":"…","message":"…"}}`. Then requests `{"id":7,"purpose":"native-http","profile":"coder"}` → `{"id":7,"ok":true,"ticket":"…","expires_in":30}` or `{"id":7,"ok":false,"error":{"code":"invalid_request|unsupported_purpose|unknown_profile|profile_not_served|ticket_unavailable","message":"…"}}`. Omit `profile` rather than sending `null`.
5. REST: one ticket per request in `X-Hermes-Gateway-Ticket`, **no Origin**. WebSocket: subprotocols as in 4.6 with an `interactive` ticket.

A Dart SSH library that supports exec channels and local forwarding is required. Value: users with SSH only and no web listener.

### 12.8 Profiles (Hermes "agents")

- List: `GET /api/profiles`. Label: `display_name` or `name`. Order: `is_default` first.
- REST: append `?profile=<name>`; omit it for the server's own profile. Some POST bodies use `profile` instead (`connection-config.ts:865-934`).
- RPC: `profile` in params; one socket serves all agents of a multiplexed gateway.
- `/p/<profile>/…` URLs belong to webhooks and the OpenAI-compatible `api_server`, not to `/api/*`.
- Names: lowercase ids; `default` is the root agent; `hermes, test, tmp, root, sudo` are reserved.

### 12.9 Hermes Cloud and peers

Cloud agents live on hosts ending `.agents.nousresearch.com` and `.agents.staging-nousresearch.com` (`apps/shared/src/hermes-cloud.ts`). Desktop and the official app reach them with Portal-minted machine passes (`sid` prefixes `hdk_`, `hmb_`, `plugins/dashboard_auth/nous/__init__.py:45`), which FlutterClaw must not request. The gateway-brokered flow of 4.5 is available on any gated listener, so the same sign-in code should work there; not verified. A sleeping cloud machine wakes on requests: avoid background polling (Desktop skips `/api/profiles` for that reason, `main.ts:13808`).

`/api/peer/…` is agent-to-agent access with its own passes (`hermes_cli/dashboard_auth/peer_pass.py`). `developer-guide/relay-connector-contract.md` is about messaging relay connectors (`hermes gateway enroll`), and `hosted-profile-owners.md` about ownership of hosted agents: neither is involved when a client connects.

---

## 13. Push notifications

### 13.1 Roles

```
agent event -> plugin on the gateway -> HTTPS relay -> APNs/FCM -> app decrypts the preview
```

The relay is chosen by the pairing call, so it is replaceable. The Nous relay's URL and its device-registration API are **not** in any public source; the official app supplies the URL when it pairs. Its APNs/FCM credentials can only target the official bundle.

- **Third-party app + Nous relay**: not possible, and must not be attempted.
- **Third-party app + own relay**: possible. The plugin accepts any `https` URL (`http` only for localhost), without userinfo, query or fragment. The operator can also set `HERMES_MOBILE_PUSH_RELAY_URL`/`platforms.push.relay_url`. Limitation: **one relay per agent**. If the user also uses the official app, pairing FlutterClaw with another relay replaces its relay: warn, and never overwrite an existing pairing silently (`GET /pair` first).
- **Third-party backend (phone) + official app**: the phone could serve `/setup` and `/pair` and post to the relay URL the app gives it. Technically consistent with the public contract; whether Nous permits it is a policy question. Low value (the phone would notify another phone). Not recommended.

### 13.2 Pairing endpoints

`GET {B}/api/plugins/hermes-mobile-app-connector/pair` → `{"paired":false,"install_id":null,"relay_url":null,"source":null,"notifications_ready":false}`

`POST …/pair` with `Content-Type: application/json`, `{"relay_url":"https://push.example.org","install_key":null}` →

```json
{"install_key":"<32-256 [A-Za-z0-9_-]>","install_id":"<sha256 hex of install_key>","preview_key":"<base64, 32 bytes>",
 "relay_url":"https://push.example.org","source":"plugin","notifications_ready":true}
```

Errors: 400 naming the bad field, 404, 409 a different key is configured, 415 not JSON, 503. `source`: `plugin|environment|config`. `DELETE …/pair` removes the plugin's own pairing. `GET …/sessions/silent` → `{"silent":["<session ids>"]}`.

### 13.3 What the gateway sends to the relay

All: `Authorization: Bearer <install_key>`, `User-Agent: hermes-mobile-app-connector/2.0.4`, JSON. Never follow redirects to another origin.

`POST {relay}/notify` (15 s):

```json
{"title":"Hermes Agent","body":"New activity. Open Hermes Agent to view.","kind":"reply",
 "thread_id":"<hmac hex>",
 "hermes":{"session_id":"…","source":"gui","sealed":{"v":1,"data":"<base64>"},"event_id":"<hmac hex>"}}
```

`kind`: `reply, approval, clarify, input, sudo, secret, turn_error, credits, delivery, system`. Clear fields inside `hermes`: `session_id`, `source` (desktop, gui, ios, android, mobile, web, cli, tui, subagent), `is_subagent`, and `desktop_active` (only for a `reply` with source `desktop`). `thread_id` is omitted when there is no thread. When sealing is impossible: `"private_preview_unavailable": true` in place of `sealed` and `event_id`, never plaintext. Expected answer: `{"status":"sent|muted|filtered|skipped|failed","sent":1,"failed":0,"pruned":0,"filtered":0}`.

Preview decryption (`PLUGIN/push/privacy.py`): `data` = 12-byte nonce ‖ ciphertext ‖ 16-byte tag; AES-256-GCM with `preview_key`; AAD = UTF-8 `"hermes-preview-v1:" + install_id`. Plaintext JSON (≤ 2000 bytes): `title` ≤100, `subtitle` ≤100, `body` ≤600, `thread_id` ≤256, `hermes{profile,profile_name,session_id,session_key,kind,request_id,question_id,answer_mode,platform,source}`, `issued_at`. `thread_id` outside = HMAC-SHA256(preview key, `"thread:"+id`) hex; `event_id` = HMAC-SHA256(preview key, `"event:"+canonical JSON`) hex, use it to de-duplicate. Decrypt in an iOS Notification Service Extension or an Android data-message handler.

`POST {relay}/activity` (10 s): `{"v":1,"source":"<uuid>","profile_key":"<16 hex>","seq":12,"ttl_seconds":300,"agents":[…]}`; full snapshots, heartbeat 120 s. For Live Activities and Live Updates.

`POST {relay}/devices/{device_id}/wake` (4 s), body `{}`: wakes a Device Access phone to claim `/pending`.

### 13.4 Without any relay

Foreground: events over the socket. Background: nothing reliable on iOS; on Android an optional foreground service with the socket. State this honestly in the UI and make the relay a later, optional component (a small stateless service with FlutterClaw's own APNs key and FCM project).

---

## 14. Code and documentation disagreements

| Topic | Docs | Code | Trust |
|---|---|---|---|
| Device Access | "not currently enabled" (`mobile.md`) | plugin 2.0.4 ships routes, queue and 16 tools | code, but the official app may hide it |
| Default port of a remote | parts of `web-dashboard.md` say 9119 | Webapp listener 9120, dashboard 9119 | both exist; probe what the user typed |
| "--insecure" | `webapp-auth.md`: no such mode | comments in `status.py`, `global-remote-session-route.ts` still mention `--insecure` | stale comments |
| `/api/ws` close codes | `_ws_gate` docstring: 4404/4408 | those apply to pty/console/host-terminal; `/api/ws` uses 4401/4403 | code |
| `webui` create source | "shipped mobile clients" (`session_policy.py:117`) | the test names the third-party Hermes-Relay app | the alias is safe to use, `gui` is canonical |
| Client that sends `ws-ticket` in the subprotocol from remote | `gateway-ssh-clients.md` describes subprotocol tickets as loopback-native | Webapp gate accepts them from remote peers (#147361) | code |

---

## 15. Conformance tests to write in Dart

Server side, black box against the embedded server:

1. Every row of 8.1 A/B, 8.2 B, 8.3, 8.4 as a scripted client, asserting status, content type and exact key sets (golden: six-key token body; providers; ws-ticket).
2. `redirect_uri` matrix: `http://127.0.0.1:1/callback` ok, `http://[::1]:1/x` ok, `http://localhost:1/x`, `https://127.0.0.1/x`, `flutterclaw://cb` → 400.
3. Upgrade matrix: absent/null/`file://`/`app://`/same-origin Origin ok; foreign http Origin 403; ticket reuse 403; ticket at 31 s 403; ticket protocol without base protocol 403; ticket never echoed.
4. First frame is `gateway.ready`; `gateway.ping` answered in < 1 s while a tool blocks for 60 s.
5. Unknown `/api/x`: 401 JSON signed out, 404 JSON signed in, never HTML.
6. Revocation closes sockets with 4401 and invalidates refresh.
7. Scoped to CI: run the real `apps/shared` Node client and `hermes_cli.gateway_connections_probe` from the pinned Hermes commit against the Dart server.

Client side: run the Dart client against a real `hermes gateway` with the `basic` provider in a container: sign-in through 4.5, refresh rotation, two parallel requests with an expired token, sign-out, 503 while restarting, socket resume.

Manual, on devices: official mobile app (iOS and Android) against the phone over LAN http and Tailscale; Desktop on macOS/Windows/Linux; TUI.

---

## 16. Source index

| Area | Files |
|---|---|
| Gate, cookies, flows | `hermes_cli/dashboard_auth/{middleware,routes,native_flow,ws_tickets,cookies,request_utils,prefix,body_limit,public_paths,login_page,base}.py`, `hermes_cli/webapp_sign_in.py` |
| Host/Origin/peer | `hermes_cli/web_server_boundary.py` |
| WS auth and routes | `hermes_cli/web_server_chat.py`, `hermes_cli/web_routers/chat_ws.py`, `hermes_cli/web_session_sockets.py`, `gateway/run_api.py`, `tui_gateway/ws.py` |
| Status, profiles | `hermes_cli/web_routers/{status,profiles,webapp}.py` |
| Saved connections (server as client) | `hermes_cli/gateway_connections*.py`, `hermes_cli/web_routers/{gateway_connections*,webapp_relay_proxy}.py` |
| Desktop main | `apps/desktop/electron/{connection-config,global-remote-session-route,native-oauth,native-oauth-login,oauth-login-window,oauth-rest-request,backend-health,remote-liveness,gateway-ws-probe,api-transport,main}.ts` |
| Desktop renderer | `apps/desktop/src/api/{client,canonical-protocol,dial-readiness}.ts`, `src/store/updates.ts`, `src/app/gateway/hooks/use-gateway-boot.ts` |
| Shared client | `apps/shared/src/{json-rpc-channel,json-rpc-gateway,reconnect-backoff,websocket-url,gateway-canonical}.ts`, `apps/shared/src/node/gateway-client.ts` |
| CLI | `hermes_cli/gateway_client.py`, `ui-tui/src/gatewayClient.ts` |
| Handshake | `gateway/{session_hello,session_client,session_controls,session_contract,session_policy}.py`, `tui_gateway/{connection_capabilities.py,contracts/events.py,contracts/canonical.py}` |
| Tests that model clients | `tests/hermes_cli/test_webapp_gated_sign_out.py`, `tests/hermes_cli/test_plugin_ws_tickets.py`, `tests/gateway/test_webapp_ws_originless_remote_ticket.py`, `tests/gateway/test_session_create_source_aliases.py` |
| Mobile connector | `PLUGIN/{README.md,openapi.yaml,push/*,device/*,dashboard/*}` |
