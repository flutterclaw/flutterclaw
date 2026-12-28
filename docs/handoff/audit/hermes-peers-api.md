# Hermes programmatic surfaces other than the dashboard/TUI WebSocket: what a FlutterClaw phone must implement

Source: Hermes Agent `main` at `03c5a0cdb689c5e3ef92aca6bb24964ca8ed01f9` (2026-12-26, v1.0.6+). Paths are relative to
`/home/user/nousresearch/hermes-agent`. Docs are in `apps/docs/content/en/` (written `docs:` below); the `website/docs/` tree no longer exists.
Method: static reading only. No Hermes server was run and no request was captured. **Example frames are assembled from the code that
builds them; ids, times and texts are invented.** Items marked *(inferred)* are conclusions, not statements in the source.

Contents: 1 Verdict, 2 Port/auth architecture, 3 API server general, 4 Discovery endpoints, 5 Chat completions, 6 Responses, 7 Runs,
8 Sessions REST, 9 `hermes peer`, 10 Proxy mode, 11 Open WebUI, 12 A2A, 13 Bot relay, 14 Hosted rooms/RoomLink, 15 MCP, 16 Webhooks,
17 ntfy, 18 Relay connector, 19 ACP, 20 Email, 21 Kanban, 22 Phone-specific design, 23 Code vs docs, 24 Conformance checklist.

---

## 1. Verdict and ranking

**No surface in this report makes Hermes Desktop, the TUI, the web app or a mobile client recognise the phone as a Hermes backend.**
Those clients probe `GET /api/health` with `GET /api/status` as fallback (`apps/desktop/electron/backend-health.ts:273-275`) and then use the
JSON-RPC WebSocket `/api/ws`. That is the *dashboard* surface (default port 9119, `hermes_cli/main_dashboard.py:55`), covered by a separate report.

What this report covers is the second meaning of "node": another Hermes **agent/gateway** or a third-party frontend talks to the phone's agent.
The product feature for that is `hermes peer add <name> --url ... --key ...`, and it speaks to the **API server** (default port 8642).

| # | Surface | Needed for "Hermes node"? | Phone as SERVER | Phone as CLIENT | Value | Effort | Priority |
|---|---|---|---|---|---|---|---|
| 1 | API server: health, models, capabilities, sessions, session chat, runs | **Yes** for agent-to-agent (`hermes peer`) | implement | implement | very high | L | **P0** |
| 2 | API server: `POST /v1/chat/completions` streaming | Yes for frontends and proxy mode | implement | implement | very high | M | **P0** |
| 3 | `bot_relay.*`, `groups.capabilities` on `/api/ws` | Desktop calls them; answer honestly | small honest subset | no | high | S (stubs), L (full) | P0 stubs, P1 full |
| 4 | `GET /api/model/options`, skills, toolsets, fork, model lock | no | implement | consume | medium | S-M | P1 |
| 5 | MCP: phone as Streamable HTTP MCP server exposing device tools | no, but works with every MCP client | implement | already a client | high | M | P1 |
| 6 | A2A 1.0 | no | implement | implement | medium | M | P1 |
| 7 | `POST /v1/responses` | no | optional | no | medium | M | P1/P2 |
| 8 | RoomLink (phone as a member of a remote group chat) | no | needs public HTTPS + durable store | no | medium | XL | P2 |
| 9 | Webhooks (phone pushes events to Hermes) | no | no | implement signer | medium | S | P2 |
| 10 | ntfy | no | no | optional NAT-free fallback | low-medium | S-M | P2 |
| 11 | Relay connector, ACP, email, kanban, hosting rooms | no | skip | skip | low | L+ | skip |

**There is no LAN discovery in Hermes.** A search for mDNS/Bonjour/zeroconf found only text strings and URL classification, no advertising or browsing; every peer and connection is typed in as URL + key.
Only A2A has a well-known document. FlutterClaw should therefore show "URL + key" with copy, QR and the ready-made `hermes peer add` command.
A Bonjour advertisement would only help FlutterClaw-to-FlutterClaw.

---

## 2. Architecture decision: two HTTP surfaces that must not share a path space

Hermes serves two different HTTP applications whose routes **collide with different semantics**:

| Path | Dashboard (`hermes_cli/web_routers/`, 9119) | API server (`gateway/platforms/api_server.py`, 8642) |
|---|---|---|
| `GET /api/sessions` | `sessions.py:378`; `limit` default 20, max 100; `order=created|recent`, `archived=exclude|only|include`, `source(s)`, `profile` | `api_server.py:2447`; `limit` default 50, max 200; `title`, `include_hidden`, `include_children`; body `{object:"list",data,...}` |
| `GET/PATCH/DELETE /api/sessions/{id}`, `GET .../messages`, `GET .../messages/{mid}` | `sessions.py:810,1356,1275,1095,1238` | `api_server.py:2554-2648` |
| health | `/api/health`, `/api/status` | `/health`, `/v1/health`, `/health/detailed` |
| cron | `/api/cron/jobs...` | `/api/jobs...` |
| auth | dashboard session token / ticket | `Authorization: Bearer <API_SERVER_KEY>` |

Requirement: run them as **two listeners** (recommended ports 9119-like and 8642) or as two distinct routers selected before path matching.
Do not merge the route tables. One Dart process and one agent core can back both. The current gateway
(`/home/user/flutterclaw/lib/core/gateway/gateway_server.dart`) serves one `shelf` handler: everything except its webhook POST goes to the WebSocket handler,
so there is no HTTP routing at all today.

Every API-server route is also mirrored under `/p/<profile>/...` (`api_server.py:3824-3828`, ingress `:1476`). A phone with one agent should answer
`/p/hermes/...` as an alias of its default profile and return 404 `profile_unknown` for others (section 9 explains why).

---

## 3. API server: general behaviour

Docs: `docs:user-guide/features/api-server.md`. Routes: `api_server.py:1505-1543`; advertised endpoint map: `:62-81`.

### 3.1 Listener and configuration
- Default `127.0.0.1:8642` (`api_server.py:170-171,181-185`). Disabled by default.
- Env: `API_SERVER_ENABLED`, `API_SERVER_KEY`, `API_SERVER_HOST`, `API_SERVER_PORT`, `API_SERVER_CORS_ORIGINS`, `API_SERVER_MODEL_NAME`.
- Config `gateway.api_server` or `platforms.api_server`: `enabled, port, host, key, cors_origins, model_name, max_concurrent_runs=10 (0 = unlimited),
  history_tool_output_max_chars=0, model_routes, direct_model_requests=false, tool_progress_events=true`.
- Precedence: env wins over `config.yaml`, because the loader copies env values into the adapter settings (`gateway/config_env.py:129-137`); that copy happens only when the env has a usable `API_SERVER_KEY`.
- Startup refuses a missing, placeholder or under-16-character key (fatal `api_server_key_invalid`), even on loopback. FlutterClaw: generate 32 random bytes (hex) once,
  keep it in the keychain/keystore, offer "rotate".

### 3.2 Authentication
`Authorization: Bearer <API_SERVER_KEY>`, constant-time compare (`api_server.py:1368`). `/health` and `/v1/health` need no auth; every other route does. Failure (`:1364-1365`), HTTP 401:
```json
{"error":{"message":"Invalid gateway API key (API_SERVER_KEY)","type":"gateway_auth_error","code":"gateway_auth_failed"}}
```

### 3.3 Limits, middleware, headers
- Body limit 10 000 000 bytes (`:186`); over: 413 `{"error":{"message":"Request body too large.","code":"body_too_large"}}`; bad `Content-Length`: 400 `invalid_content_length` (`:624`).
- Security headers on every response: `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `X-XSS-Protection: 0`, `Referrer-Policy: no-referrer`, a `Permissions-Policy`, HSTS.
- CORS (`:585`, `:1280-1291`): off by default. Disallowed `Origin`: bare 403. Allowed `OPTIONS`: 200. `Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS`
  (**PATCH is missing**, so browsers cannot use the PATCH route), `Access-Control-Allow-Headers: Authorization, Content-Type, Idempotency-Key, X-Hermes-Session-Id`,
  `Access-Control-Max-Age: 600`; origin is `*` or echoed with `Vary: Origin`.
- Concurrency (`:1055`, `:3414-3428`): default 10; over: 429, `Retry-After: 1`, code `rate_limit_exceeded`, message `Too many concurrent runs (max N)`. **Phone default should be 1-2**.
- Shutting down: 503 `gateway_draining`, `Retry-After: 1`.

### 3.4 Error envelope (`:700`)
```json
{"error":{"message":"Session not found: api_1","type":"invalid_request_error","param":null,"code":"session_not_found"}}
```
`type`: `invalid_request_error | server_error | rate_limit_error | gateway_auth_error`. `param` and `code` are null or string; some validators send only `message` and `type`.
Clients must tolerate missing keys. The jobs API is the exception: `{"error":"<string>"}`.

Store refusals (session-authority mode) put the code in both `message` and `code`: `invalid_params` 400; `runtime_draining`, `storage_unavailable`, `chain_moved` 503 + `Retry-After: 1`;
`admission_queued` 503 with `x-should-retry: false`; everything else 409 (`permission_denied`, `stale_generation`, `not_found`, `approval_not_pending`, `admission_conflict`, `unknown_execution`).

Booleans in bodies and queries accept `true`, `"1"`, `"true"`, `"yes"`, `"on"`.

### 3.5 Session headers
| Header | Direction | Rule |
|---|---|---|
| `X-Hermes-Session-Id` | request, response | Continue an existing session; history then comes from the server DB, not from `messages`. Max 256 chars; no CR/LF/NUL/path-unsafe characters. The response echoes the id **the client sent**, even if compression rotated the live session (`api_server_openai_routes.py:1022-1031`). |
| `X-Hermes-Session-Key` | request, response | Stable scope for long-term memory. Max 256. 403 if the server has no API key. |
| `Idempotency-Key` | request | See each endpoint. |

### 3.6 SSE framing (`api_server.py:208-215`)
Headers: `Content-Type: text/event-stream`, `Cache-Control: no-cache`, `X-Accel-Buffering: no`, plus session and CORS headers.
Frame: optional `id: <n>\n`, optional `event: <name>\n`, then `data: <one-line JSON>\n\n`. Idle for 10 s: `: keepalive\n\n` (`:189`).
A conforming client ignores comment lines, treats the default event name as `message`, and must not require an `event:` line.

### 3.7 Two server modes
Code has a **legacy** in-memory path and a **canonical** "session authority" path (used when the gateway runner owns a session store). They differ in approval bodies (7.5),
idempotency durability and run projection. `features.run_cancel`, `run_unknown_resolution` and `run_if_busy` are true only in canonical mode, which makes them the client's mode detector.

**For the phone server: implement the legacy shapes, add the canonical fields on output, accept both on input, and advertise the three flags as `false`** unless really implemented.

---

## 4. Health, models, capabilities, model options, skills, toolsets

### 4.1 `GET /health`, `GET /v1/health` (no auth; `api_server.py:2197`)
```json
{"status":"ok","platform":"hermes-agent","version":"1.0.6"}
```
`platform` should stay `"hermes-agent"`. Put the product name in an extra key such as `"runtime":"flutterclaw"` *(inferred: no consumer was found that rejects extra keys)*.

### 4.2 `GET /health/detailed` (auth; `:2202`)
Always 200, even when degraded:
```json
{"status":"ok","readiness":{"status":"ok","checks":{"state_db":{"status":"ok"},"session_store":{"status":"ok"},"config":{"status":"ok"},
"model":{"status":"ok"},"disk":{"status":"ok","used_percent":61.2,"free_bytes":21474836480},
"gateway":{"status":"ok","state":"running","connected_platforms":["api_server"],"platforms":{}},
"background_queues":{"status":"ok","active_api_runs":0,"process_completions":0,"active_delegations":0}}},
"platform":"hermes-agent","version":"1.0.6","gateway_state":"running","platforms":{"api_server":{"state":"connected"}},
"api_server":{"host":"127.0.0.1","port":8642,"active_runs":0,"stored_runs":0,"last_request_at":null,"last_heartbeat":null,
"metrics_today":{"day":"2026-12-26","requests":0,"messages":0,"tokens":0,"latency_p95_ms":null}},
"active_agents":0,"gateway_busy":false,"gateway_drainable":true,"exit_reason":null,"updated_at":"2026-12-26T10:00:00Z","pid":1}
```
Also has top-level `metrics_today` and `last_heartbeat`. P2 for a phone; good place for extra battery/thermal checks.

### 4.3 `GET /v1/models` (`:2247`)
```json
{"object":"list","data":[{"id":"hermes-agent","object":"model","created":1798279200,"owned_by":"hermes","permission":[],"root":"hermes-agent","parent":null}]}
```
Model id: `API_SERVER_MODEL_NAME`, else active profile name, else `hermes-agent`. Aliases from `model_routes` are extra rows whose `parent` is the main name.
This is an **agent** name, not the LLM name. The phone should advertise its agent name (for example `my-phone`).

### 4.4 `GET /v1/capabilities` (`:2284`, flags `:49`)
Schema:
```
object: "hermes.api_server.capabilities"
platform: "hermes-agent"
model: string                       // same id as /v1/models
auth: {type:"bearer", required:bool}
runtime: {mode:"server_agent", tool_execution:"server", split_runtime:false, description:string}
features: { <flag>: bool | string | object }
endpoints: { <name>: {method:string, path:string} }
```
Honest example for a phone after P0 (Hermes itself reports `true` for every flag that is `false` here, except `admin_config_rw`, `jobs_admin`, `memory_write_api`, `audio_api`, `realtime_voice`, which it also reports false):
```json
{"object":"hermes.api_server.capabilities","platform":"hermes-agent","model":"my-phone",
"auth":{"type":"bearer","required":true},
"runtime":{"mode":"server_agent","tool_execution":"server","split_runtime":false,"description":"FlutterClaw agent on a phone"},
"features":{"chat_completions":true,"chat_completions_streaming":true,"responses_api":false,"responses_streaming":false,
"run_submission":true,"runs_idempotency":{"supported":true,"durable":true,"retention_seconds":86400},
"run_status":true,"run_events_sse":true,"run_stop":true,"run_steer":true,"run_approval_response":true,
"tool_progress_events":true,"approval_events":true,"session_resources":true,"model_options":false,
"session_chat":true,"session_chat_streaming":true,"session_fork":false,"session_model_lock":false,"reasoning_streaming":true,
"admin_config_rw":false,"jobs_admin":false,"memory_write_api":false,"skills_api":false,"audio_api":false,"realtime_voice":false,
"session_continuity_header":"X-Hermes-Session-Id","session_key_header":"X-Hermes-Session-Key",
"run_unknown_resolution":false,"run_cancel":false,"run_if_busy":false,"cors":false},
"endpoints":{"health":{"method":"GET","path":"/health"},"health_detailed":{"method":"GET","path":"/health/detailed"},
"models":{"method":"GET","path":"/v1/models"},"chat_completions":{"method":"POST","path":"/v1/chat/completions"},
"runs":{"method":"POST","path":"/v1/runs"},"run_status":{"method":"GET","path":"/v1/runs/{run_id}"},
"run_events":{"method":"GET","path":"/v1/runs/{run_id}/events"},"run_approval":{"method":"POST","path":"/v1/runs/{run_id}/approval"},
"run_steer":{"method":"POST","path":"/v1/runs/{run_id}/steer"},"run_stop":{"method":"POST","path":"/v1/runs/{run_id}/stop"},
"sessions":{"method":"GET","path":"/api/sessions"},"session_create":{"method":"POST","path":"/api/sessions"},
"session":{"method":"GET","path":"/api/sessions/{session_id}"},"session_update":{"method":"PATCH","path":"/api/sessions/{session_id}"},
"session_delete":{"method":"DELETE","path":"/api/sessions/{session_id}"},"session_messages":{"method":"GET","path":"/api/sessions/{session_id}/messages"},
"session_chat":{"method":"POST","path":"/api/sessions/{session_id}/chat"},"session_chat_stream":{"method":"POST","path":"/api/sessions/{session_id}/chat/stream"}}}
```
Other endpoint names Hermes uses: `model_options, responses, skills, toolsets, session_fork, session_model_lock, run_cancel, run_unknown_resolution`.
`hermes peer run` reads `features.runs_idempotency.supported/.durable` and warns when not durable (`hermes_cli/subcommands/peer.py:254`).

### 4.5 `GET /api/model/options` (`:2264`; types in `apps/shared/src/gateway-contract.generated.ts` around L920-1050)
Query: `refresh` (bool), `include_unconfigured` (bool, default true). Error: 500 `model_options_failed`. Same result as the JSON-RPC method `model.options`
(params there: `{profile?, picker_usage?, session_id?, explicit_only?, include_unconfigured?, refresh?}`), so implement once.
```
ModelOptionsResult {
  providers: ModelOptionProvider[]
  model?: string|null
  provider?: string|null
  serving_fallback?: {model:string, provider:string} | null
}
ModelOptionProvider {               // open shape: ignore unknown keys; everything after `name` is optional and nullable
  slug: string; name: string
  models: string[]; total_models: number; featured_models: string[]; unavailable_models: string[]
  is_current: bool; is_user_defined: bool; source: string; aliases: string[]; api_url: string
  auth_type: string; authenticated: bool; key_env: string; warning: string
  capabilities: { [model]: {fast:bool, reasoning:bool, ultrafast?:bool, daybreak?:bool, context_window?:number|null,
                  can_disable_reasoning?:bool|null, persistent_reasoning?:bool, reasoning_efforts?:string[]|null} }
  pricing: { [model]: {input:string, output:string, cache?:string|null, free:bool, discount_percent?, was_input?, was_output?} } // display strings, $ per Mtok
  pricing_pending: bool; usage_pending: bool; free_tier: bool; free_tier_pending: bool; free_tier_row; plan_usage
  usage_multipliers: {[model]:number}; usage_basis; usage_basis_name; usage_free_models: string[]
  limit: {scope:"account"|"models", resets_at?, models?:{[model]:string}}
  usage: {windows?:[{label,used_percent,resets_at?,scope?:"account"|"model"}],
          accounts?:[{id,label?,windows?,state:"ready"|"limited"|"unknown"|"unavailable",resets_at?}], last_known?}
}
```
Minimum for a phone: `slug, name, models, total_models, is_current, authenticated, capabilities`.

### 4.6 `GET /v1/skills` (`:2312`), `GET /v1/toolsets` (`:2324`)
```json
{"object":"list","data":[{"name":"calendar","description":"...","category":"productivity"}]}
{"object":"list","platform":"api_server","data":[{"name":"web","label":"Web","description":"...","enabled":true,"configured":true,"tools":["web_search"]}]}
```
The docs show bare arrays; the code wraps them.

---

## 5. `POST /v1/chat/completions`

Handler `gateway/platforms/api_server_openai_routes.py:889`; stream writer `_write_sse_chat_completion` below `:1175`.

### 5.1 Request
| Field | Type | Meaning |
|---|---|---|
| `messages` | array, required | See rules below |
| `stream` | bool, false | SSE when true |
| `model` | string | **Ignored** unless an alias, or `provider` is also sent, or `direct_model_requests` is on. Echoed in responses. This applies to the OpenAI-style routes only: session chat and `/v1/runs` always honour `model` (`api_server.py:1020-1027`). |
| `provider` | string | Per-request provider override |
| `model_options` | object | `{reasoning:{enabled,effort}}` or `reasoning_effort` in `none,minimal,low,medium,high,xhigh,max,ultra,persistent`; `service_tier` or `fast` |
| `metadata`, `hermes_notification_category` | object / string | Optional; not needed on a phone |
| `tools`, `tool_choice` | any | **Ignored**: tools run on the server |

Message rules:
- `system` messages are joined with `\n` and layered on the agent's own system prompt; they do not replace it.
- Only `user` and `assistant` rows become history; `tool` and others are dropped. The last message is the turn.
- `content` is a string or an array of parts: `{type:"text"|"input_text"|"output_text", text}`; `{type:"image_url", image_url:{url}}` or `{type:"input_image", image_url}` with an `http(s)` or `data:image/` URL;
  `{type:"input_audio", input_audio:{data:<base64>, format:"wav"|"mp3"}}` only in user messages when the model takes audio natively.
- `file`/`input_file`: 400 `unsupported_content_type`; others `invalid_image_url`, `invalid_content_part`; `param` = `messages[<i>].content`.

Session: with `X-Hermes-Session-Id`, server history is used. Without it the id is `api-` + first 16 hex of `sha256("<system>\n<first user message>")`,
so a client that replays its transcript (Open WebUI) lands in one session. Reproduce this exactly; otherwise every Open WebUI message creates a new session.

Idempotency (`Idempotency-Key`): legacy keeps non-streaming results 5 minutes, up to 1000 keys, in memory; canonical is durable; same key with a different body is 409.

### 5.2 Non-streaming response (`:1035-1080`)
```json
{"id":"chatcmpl-3f0c...29 hex","object":"chat.completion","created":1798279200,"model":"hermes-agent",
"choices":[{"index":0,"message":{"role":"assistant","content":"Done.","reasoning_content":"..."},"finish_reason":"stop"}],
"usage":{"prompt_tokens":812,"completion_tokens":14,"total_tokens":826}}
```
- `reasoning_content` only when there is reasoning. `finish_reason`: `stop | length | error | cancelled`.
- Incomplete turn with some text: still **200**, plus `"hermes":{"completed":false,"partial":true,"failed":false,"error":"...","error_code":"iteration_budget_exhausted"|"output_truncated"|"agent_error"}`
  and headers `X-Hermes-Completed: false`, `X-Hermes-Partial`, `X-Hermes-Error` (max 200 chars).
- Failure with no text: **502**, code `agent_incomplete`, type `server_error`, with `error.hermes = {completed,partial,failed}`.
- `MEDIA:<path>` image tags in the final text become `![image](data:...;base64,...)`, up to 5 MB. Streamed deltas are not rewritten.

### 5.3 Streaming: exact order
1. Role chunk: `{"index":0,"delta":{"role":"assistant"},"finish_reason":null}`.
2. Any interleaving of: content chunks; `delta.reasoning_content` chunks; named events `hermes.tool.progress`, `hermes.status`, `approval.request`.
3. If no content was streamed but the turn has a final text, one content chunk with all of it. If a post-turn transform changed the text, one appended chunk.
4. Final chunk: `delta:{}`, `finish_reason`, `usage`; when not `stop`, also `error` and `hermes`.
5. `data: [DONE]`.

```
data: {"id":"chatcmpl-3f0c","object":"chat.completion.chunk","created":1798279200,"model":"hermes-agent","choices":[{"index":0,"delta":{"role":"assistant"},"finish_reason":null}]}

data: {"id":"chatcmpl-3f0c","object":"chat.completion.chunk","created":1798279200,"model":"hermes-agent","choices":[{"index":0,"delta":{"reasoning_content":"The user wants..."},"finish_reason":null}]}

event: hermes.tool.progress
data: {"tool":"web_search","emoji":"\ud83d\udd0d","label":"flutter 4 release","toolCallId":"call_1","status":"running"}

event: hermes.tool.progress
data: {"tool":"web_search","toolCallId":"call_1","status":"completed"}

data: {"id":"chatcmpl-3f0c","object":"chat.completion.chunk","created":1798279200,"model":"hermes-agent","choices":[{"index":0,"delta":{"content":"Here is"},"finish_reason":null}]}

data: {"id":"chatcmpl-3f0c","object":"chat.completion.chunk","created":1798279200,"model":"hermes-agent","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":812,"completion_tokens":14,"total_tokens":826}}

data: [DONE]

```
Rules:
- `hermes.tool.progress` (`:993-1009`): `running` carries `tool, emoji, label, toolCallId, status`; `completed` only `tool, toolCallId, status`. Tools starting with `_` are suppressed;
  `completed` is sent only if `running` was. No failure status and no result. Off with `tool_progress_events: false` (`api_server.py:1029`).
- `hermes.status`: `{"kind":string,"text":string}` (retry notices and similar). Transient display only.
- `approval.request`: section 7.4 payload with `run_id` **equal to the completion id**. Resolve with `POST /v1/runs/{completion_id}/approval`; after the turn that answers 409.
- **Client disconnect interrupts the agent.** On a phone, a backgrounded remote client therefore kills the turn. Use runs for work that must survive.
- Crash mid-stream: a chunk with `finish_reason:"error"`, then `[DONE]`.

---

## 6. `POST /v1/responses` (P1/P2)

Handler `api_server_openai_routes.py:1392`; GET `:1531`; DELETE `:1544`. Open WebUI supports it as experimental and still resends full history, so chat completions is enough at first.

Request: `input` (string or item array, required; 400 `Missing 'input' field`), `instructions?`, `previous_response_id?` (unknown: 404), `conversation?` (exclusive with `previous_response_id`: 400),
`conversation_history?`, `store?=true`, `stream?=false`, `model?/provider?/model_options?`, `truncation:"auto"` (keeps last 100 messages), `metadata?`.

Envelope:
```json
{"id":"resp_<28 hex>","object":"response","status":"completed","created_at":1798279200,"model":"hermes-agent","output":[
{"id":"rs_1","type":"reasoning","status":"completed","summary":[{"type":"summary_text","text":"..."}]},
{"id":"fc_1","type":"function_call","status":"completed","name":"web_search","arguments":"{\"q\":\"x\"}","call_id":"call_1"},
{"id":"fco_1","type":"function_call_output","status":"completed","call_id":"call_1","output":"..."},
{"type":"message","role":"assistant","content":[{"type":"output_text","text":"..."}]}],
"usage":{"input_tokens":812,"output_tokens":14,"total_tokens":826}}
```
`status`: `completed | failed | cancelled | incomplete` (`in_progress` in `response.created`). `error:{code:"agent_error",message}` on failure.
Tool output is a plain string without streaming but `[{"type":"input_text","text":...}]` with streaming.

SSE: every frame has `event:` and JSON `type` + `sequence_number` (monotonic from 0). Order:
`response.created` -> for each item `response.output_item.added` ... `response.output_item.done`, with inside: reasoning `response.reasoning_summary_part.added`, `response.reasoning_summary_text.delta`/`.done`,
`response.reasoning_summary_part.done`; text `response.output_text.delta` `{item_id,output_index,content_index:0,delta,logprobs:[]}` (batched 50 ms) and `response.output_text.done`;
tool: `function_call` added+done, later `function_call_output` added+done -> one of `response.completed|failed|cancelled|incomplete` `{response:{...}}`.
**No `[DONE]`.** `hermes.status` frames have no `sequence_number`. Mid-turn commentary is a message item with `phase:"commentary"`. The terminal envelope trims arguments over 500 and outputs over 1000 chars.
Disconnect interrupts the agent and stores an `incomplete` snapshot. Retention: 100 responses LRU.
`GET /v1/responses/{id}`: envelope or 404. `DELETE`: `{"id":"resp_...","object":"response","deleted":true}`.

---

## 7. Runs: the durable, reconnectable way to drive an agent

Code: `gateway/platforms/api_server_runs.py`. **Recommended transport for FlutterClaw as client**, because it survives radio loss and app suspension.

### 7.1 `POST /v1/runs` (`:872`)
Body: `input` (string or messages array, required), `session_id?`, `instructions?`, `conversation_history?`, `previous_response_id?`, `model?/provider?/model_options?`,
`author?` (7.7), `if_busy?` in `queue|steer|interrupt` (canonical only; bad value 400 `invalid_if_busy`).
Header `Idempotency-Key`: 1-255 visible ASCII (400 `invalid_idempotency_key`); same key + different body 409 `idempotency_key_conflict`; kept 24 h.

Response **202**:
```json
{"run_id":"run_<32 hex>","status":"started","replayed":false}
```
`delivery` (`started|queued|steered|interrupted`) appears when `if_busy` was used. A replay returns the same `run_id`, `replayed:true` and header `Idempotency-Replayed: true`.
A `session_id` owned by another chat platform: 409 `permission_denied`. A `hosted_room_*` session without a room grant: 403 `room_grant_required`.

### 7.2 `GET /v1/runs/{run_id}` (`:1359`)
```json
{"object":"hermes.run","run_id":"run_ab12","status":"completed","created_at":1798279200.1,"updated_at":1798279210.4,
"session_id":"api_1798279200_1a2b3c4d","model":"hermes-agent","last_event":"run.completed","output":"Done.",
"usage":{"input_tokens":812,"output_tokens":14,"total_tokens":826,"cache_read_tokens":0,"cache_write_tokens":0},
"runtime":{"provider":"openrouter","model":"...","route_source":"global"},"completed":true,"partial":false,"interrupted":false}
```
Optional: `runtime.requested`, `turn_exit_reason`, `pending_steer`, `error`, `approval` (the pending 7.4 event), `shutdown_requested_at`, `delivery`.
Canonical projection adds `pending_controls[]` (7.6), `admission_id`, `execution_generation`, `steer_evidence?` (`api_server_authority_runs.py:86-127`).

| Status | Terminal | Note |
|---|---|---|
| `queued`, `running`, `stopping` | no | |
| `waiting_for_approval` | no | A clarify prompt alone does **not** change status from `running` in canonical mode; look at `pending_controls` |
| `completed`, `failed`, `cancelled` | yes | `partial` or budget-exhausted turns are `failed`; user-interrupted turns are `cancelled` (`api_server_runs.py:269-290`) |
| `interrupted` | yes | Gateway shutdown |
| `unknown` | **no** | Canonical: outcome lost in a crash; must be settled by `/resolve-unknown`. A poller that stops here blocks the session. |

Unknown run: 404 `run_not_found`. Status kept 3600 s, event stream 300 s after the end (`:3691-3692` in `api_server.py`).

### 7.3 `GET /v1/runs/{run_id}/events` (`:1366`)
- Waits up to 1 s for a run that is not registered yet, then 404.
- First bytes `: open\n\n`. Frames have `id: <seq>` and **no `event:` line**; the name is in the JSON, and `seq` is repeated inside.
- Resume: `Last-Event-ID` header or `?last_seq=`. Backlog 1000 events. If part was lost, first frame is `replay.truncated` `{oldest_retained_seq, requested_seq?}` (without `id`/`seq`): re-read `GET /v1/runs/{id}`.
- Slow subscriber (256 queued events) or a write blocked 5 s: closed **without** the closing comment. Normal end: `: stream closed\n\n`. So: no closing comment means reconnect.
- Disconnecting does **not** stop the run.

```
: open

id: 0
data: {"event":"tool.started","run_id":"run_ab12","timestamp":1798279201.2,"tool":"web_search","preview":"flutter 4","tool_call_id":"call_1","seq":0}

id: 1
data: {"event":"tool.completed","run_id":"run_ab12","timestamp":1798279202.9,"tool":"web_search","duration":1.7,"error":false,"tool_call_id":"call_1","seq":1}

id: 2
data: {"event":"message.delta","run_id":"run_ab12","timestamp":1798279203.0,"delta":"Here is","seq":2}

id: 3
data: {"event":"run.completed","run_id":"run_ab12","timestamp":1798279204.0,"completed":true,"partial":false,"interrupted":false,"output":"Here is ...","usage":{"input_tokens":812,"output_tokens":14,"total_tokens":826},"runtime":{},"seq":3}

: stream closed

```
| `event` | Extra fields |
|---|---|
| `message.delta` | `delta` |
| `message.interim` | `text`, `already_streamed` (commentary; do not append twice when true) |
| `reasoning.available` | `text` |
| `tool.started` | `tool, preview, tool_call_id?` |
| `tool.completed` | `tool, duration, error(bool), tool_call_id?, preview?` (max 500) |
| `subagent.start`, `subagent.complete` | `goal, task_count, task_index, subagent_id, child_session_id, delegation_id, parent_id, depth, model, tool_count, status, summary, duration_seconds, input_tokens, output_tokens, reasoning_tokens, api_calls, cost_usd, files_read, files_written, output_tail, preview` (present when known) |
| `approval.request` | 7.4 or 7.6 |
| `approval.responded` | `choice, request_id?, resolved` (legacy) |
| `approval.settled`, `clarify.request`, `clarify.settled` | canonical, 7.6 |
| `run.steered` | `accepted` |
| `run.queued` | `message` |
| `run.completed` | `completed, partial, interrupted, output, usage, runtime` |
| `run.failed` | `error` + flags |
| `run.cancelled`, `run.interrupted` | flags / `error` |

### 7.4 `approval.request`, legacy (`api_server.py:90-102`)
```json
{"event":"approval.request","run_id":"run_ab12","timestamp":1798279205.0,"request_id":"apr_9","command":"rm -rf build","description":"Deletes files",
"smart_denied":false,"allow_session":true,"allow_permanent":true,"choices":["once","session","always","deny"]}
```
`choices` is `[once,session,always,deny]`, `[once,session,deny]` or `[once,deny]` according to `smart_denied`/`allow_*`. `effect` is optional. Texts are redacted before sending.

### 7.5 Control endpoints
| Endpoint | Body | Success | Errors |
|---|---|---|---|
| `POST .../approval` legacy (`:1468`) | `{choice, request_id?, all? or resolve_all?}`; `choice` also accepts aliases like `approve` | `{"object":"hermes.run.approval_response","run_id","choice","request_id"?,"resolved":n}` | 400 `invalid_approval_choice`, `invalid_approval_request`; 409 `approval_not_active`, `approval_not_pending` |
| `POST .../approval` canonical | exactly `{request_id, execution_generation, choice}`; `request_id` is the event's **`prompt_id`** (`api_server_authority_runs.py:144-157`) | `{"run_id","status":"resolved"|"already_resolved","prompt_id"}` | store refusals (3.4) |
| `POST .../clarify` (`:1534`, canonical) | exactly `{request_id, execution_generation, answer}`; empty answer = skip | same | same |
| `POST .../steer` (`:1550`) | `{input}` or `{message}` or `{text}` | `{"object":"hermes.run.steer","run_id","accepted":true}` | 409 `run_not_accepting_steer`, `steer_not_accepted`; 400 `invalid_steer_input` |
| `POST .../stop` (`:1618`) | `{}` | `{"run_id","status":"stopping","admission_id"?}` | 409 `run_not_active` |
| `POST .../cancel` (`:1651`, canonical) | `{}`; withdraws a queued run | run projection + `reason:"withdrawn"` | 409 `run_not_cancellable` |
| `POST .../resolve-unknown` (`:1672`, canonical) | exactly `{admission_id, execution_generation}` | projection | store refusals |

**Client rule:** if the event has `prompt_id`, send the canonical body with exactly three keys; if it has `request_id`, send the legacy body.
**Server rule for the phone:** emit both ids with the same value, accept both bodies, ignore an unexpected `execution_generation` only if it equals the current one or is absent.

### 7.6 Canonical prompts (`gateway/session_pending_controls.py:51-117`)
Emitted on the run SSE and listed in `pending_controls` (there with `remaining_s`, no `event` key):
```json
{"event":"approval.request","run_id":"run_ab12","timestamp":1798279205.0,"kind":"approval","prompt_id":"apr_9","execution_generation":4,
"command":"rm -rf build","description":"Deletes files","choices":["once","deny","session","always"],"timeout_s":300,"created_at":1798279205.0,"deadline_at":1798279505.0}
{"event":"clarify.request","run_id":"run_ab12","timestamp":1798279206.0,"kind":"clarify","prompt_id":"clr_2","execution_generation":4,
"question":"Which calendar?","choices":["Work","Home"],"multi_select":false}
{"event":"approval.settled","run_id":"run_ab12","timestamp":1798279210.0,"prompt_id":"apr_9","execution_generation":4}
```
Optional approval fields: `approval_kind` (when not a command), `jobs:[{index,name,summary}]`, `runs_on`, `boundary`, `why`, `effect`, `file_diff`, `edit` (then choices are only once/deny), `optional`.
Schedule cards with `jobs` need an `include:[index...]` selection for an allow; `api_server_authority_runs.py:145-147` accepts only the three keys, and an allow without `include` is refused (`session_pending_controls.py:201-219`), so a REST client should only offer Deny or point to the WebSocket client.
On `*.settled`, remove the card: someone else answered.

### 7.7 `author` (`agent/turn_author.py:55-85`)
`{"id":string?, "name":string?, "is_bot":bool?, "origin"?:string, "hops"?:int 1..1000}`; at least `id` or `name`; each text max 200 chars, control characters stripped. Not an object: 400 `invalid_author`.
Ids: `bot:<profile>` same install, `bot:<origin>/<profile>` another machine (`origin` = hostname on a peer DM). Preserve `hops`: it is the bot-to-bot loop guard.

---

## 8. Sessions REST

### 8.1 Session row
`id, source, user_id, model, title, started_at, ended_at, end_reason, message_count, tool_call_count, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, reasoning_tokens,
estimated_cost_usd, actual_cost_usd, api_call_count, parent_session_id, last_active, preview, _lineage_root_id, pinned, archived, hidden, has_system_prompt, has_model_config, is_internal_child`.
Times are unix seconds (float). Unknown values are null. The system prompt and model config are never returned, only the `has_*` flags.

### 8.2 Endpoints
| Endpoint | Input | Output | Errors |
|---|---|---|---|
| `GET /api/sessions` (`:2447`) | `limit` 50 (max 200), `offset`, `source`, `include_children`, `title` (exact), `include_hidden` (only with `title`) | `{"object":"list","data":[row],"limit":50,"offset":0,"has_more":false}` | |
| `POST /api/sessions` (`:2501`) | `{id? or session_id?, title?, system_prompt?, source?, model?, provider?, model_options?, require_model_lock?}` | 201 `{"object":"hermes.session","session":row}`; default id `api_<unix>_<8 hex>` | 409 `session_exists`, `session_deleted`; 400 `invalid_session_id`, `invalid_title`, `invalid_system_prompt` |
| `GET /api/sessions/{id}` (`:2554`) | | `{"object":"hermes.session","session":row}` | 404 `session_not_found` |
| `PATCH /api/sessions/{id}` (`:2562`) | only `title, end_reason, pinned, archived, hidden, unread` | same | 400 `unsupported_session_field`, `invalid_session_field` |
| `DELETE /api/sessions/{id}` (`:2604`) | | `{"object":"hermes.session.deleted","id","deleted":true}` | 409 `session_active_turn` |
| `GET .../messages` (`:2641`) | `limit` 500 (max 500), `offset`, `order=oldest|latest`, `before_cursor`, `include_compacted`, `tool_preview_chars` 1..65536 | `{"object":"list","session_id","data":[message],"pagination":{limit,offset,order,returned,has_more?,next_cursor?}}`; default is the latest 500 | 400 `invalid_pagination` |
| `GET .../messages/{int}` (`:2648`) | | `{"object":"hermes.message","session_id","data":message}` | 404 `message_not_found` |
| `POST .../fork` (`:2655`) | `{id? or session_id?, title?}` | 201 session; **source session ends with `end_reason:"branched"`** | 409 `session_exists` |
| `POST .../model` (`:3136`) | `{model, provider?, model_options?}` | `{"object":"hermes.session.model_lock","session_id","runtime":{provider,model,route_source,requested,model_lock:"accepted"}}` | 400 `missing_model`; 409 `model_lock_unavailable`; 500 `model_lock_persistence_failed` |

Message: `id(int), session_id, role, content, tool_call_id, tool_calls, tool_name, timestamp, token_count, finish_reason, reasoning, reasoning_content, display_kind, content_truncated, content_bytes, content_chars`.
With `tool_preview_chars`, long tool rows come back truncated; fetch the full row by id. Use it on mobile data.

### 8.3 `POST /api/sessions/{id}/chat` (`:2930`)
Body `{message or input, system_message? or instructions?, author?, model?/provider?/model_options?, require_model_lock?}`. Synchronous:
```json
{"object":"hermes.session.chat.completion","status":"completed","session_id":"api_...","message":{"role":"assistant","content":"Hi"},
"usage":{"input_tokens":10,"output_tokens":2,"total_tokens":12},"runtime":{"provider":"...","model":"...","route_source":"global"}}
```
`session_id` may differ from the path (compression); follow it. For a live Bot Chat: `delivery_id` is added, or **202** `{"object":"hermes.session.chat.queued","session_id","status","delivery_id"}` after about 5 minutes, or 502.
400 `missing_message`, `invalid_author`, `invalid_system_message`. Hermes re-runs a transiently failed turn once.

### 8.4 `POST /api/sessions/{id}/chat/stream` (`:2977`)
SSE **with** `event:` names. Every payload has `session_id, run_id, seq, ts`. Raw UTF-8 JSON. No `[DONE]`. Order:
```
event: run.started
data: {"session_id":"s1","run_id":"run_ab","seq":1,"ts":1798279200.1,"user_message":{"role":"user","content":"Hi"},"runtime":{}}

event: message.started
data: {"session_id":"s1","run_id":"run_ab","seq":2,"ts":1798279200.1,"message":{"id":"msg_1","role":"assistant"}}

event: assistant.delta
data: {"session_id":"s1","run_id":"run_ab","seq":3,"ts":1798279200.9,"message_id":"msg_1","delta":"Hel"}

event: assistant.completed
data: {"session_id":"s1","run_id":"run_ab","seq":4,"ts":1798279201.4,"message_id":"msg_1","content":"Hello","completed":true,"partial":false,"interrupted":false,"runtime":{}}

event: run.completed
data: {"session_id":"s1","run_id":"run_ab","seq":5,"ts":1798279201.4,"message_id":"msg_1","completed":true,"partial":false,"interrupted":false,"messages":[],"usage":{},"runtime":{}}

event: done
data: {"session_id":"s1","run_id":"run_ab","seq":6,"ts":1798279201.4}

```
`seq` starts at 1 (`api_server.py:909-930`). On the wire the event-specific keys come first and the four envelope keys last; parse by name.
Mid-turn events: `tool.started|tool.completed|tool.failed` `{message_id, tool_name, preview, args, tool_call_id?}`; `tool.progress` `{message_id, tool_name:"_thinking", delta}` = reasoning;
`assistant.commentary` `{message_id, text, already_streamed}`; `approval.request` (7.4 + `message_id`). Terminal: `run.completed|failed|cancelled`. Exception: `error` `{message}` then `done`. Live Bot Chat: `run.queued`.
Disconnect interrupts the turn, but the reply that was produced stays readable at `GET /v1/runs/{run_id}`. Not replayable.
This stream has tool arguments and typed commentary, so it is the richest REST stream for a chat UI.

### 8.5 Jobs (P2 on the phone)
`GET /api/jobs?include_disabled=` -> `{"jobs":[...]}`; `POST` `{name (max 200), schedule, prompt (max 5000), deliver="local", skills?, repeat?, paused?, paused_reason?, timezone?}` -> `{"job":{...}}`;
`GET|PATCH|DELETE /api/jobs/{12 hex}`; `POST .../pause|resume|run`. Errors `{"error":"..."}`: 400, 404 `Job not found`, 501 cron unavailable, 424 scheduler problem (`:3218-3301`).

---

## 9. `hermes peer`: how a Hermes user adds the phone (P0 acceptance test)

Code: `hermes_cli/subcommands/peer.py`; docs: `docs:user-guide/bot-mode.md`.

### 9.1 User steps
```
hermes peer add my-phone --url http://192.168.1.20:8642 --key <API_SERVER_KEY> --note "Pixel"
hermes peer dm my-phone "What is on my calendar today?"
hermes peer run my-phone "Summarise my photos" --idempotency-key job-1
hermes peer status my-phone <run_id>
hermes peer stop my-phone <run_id>
hermes peer list | hermes peer remove my-phone
```
Name: `^[a-z0-9][a-z0-9_-]{0,63}$`. URL goes to `config.yaml` `bot_peers.<name>.{url,note}`; key to `~/.hermes/.env` as `HERMES_PEER_MY_PHONE_KEY`. **Plain HTTP on a LAN address is accepted.**
Target `my-phone/<profile>` uses `/p/<profile>/`. Once added, any Hermes Bot Chat agent can call `message_agent(target="my-phone")`. Exit codes 0/1/2; `--json` available.

### 9.2 Exact wire sequence
Headers: `Authorization: Bearer <key>`, `Content-Type: application/json`, `User-Agent: hermes-peer-dm`. Every response must be a JSON **object**. Timeouts: 600 s for dm, 30 s for the rest (`:37-38`).
1. Only for the profile name `hermes`: `GET /p/hermes/health`. A 404 `profile_unknown` gives the user an ambiguity error, so the phone should serve this alias.
2. `GET /api/sessions?limit=200&title=Bot+Chat&include_hidden=1` -> first row whose trimmed `title` is exactly `Bot Chat` (`:158-174`).
3. If none: `POST /api/sessions` `{"title":"Bot Chat","source":"bot_peer_dm"}` -> `session.id` (`:177-202`). If a hidden one exists and the listing did not show it, the title collision breaks the peer permanently. **`title` + `include_hidden` must work.**
4. dm: `POST /api/sessions/{id}/chat` `{"message":"...","author":{...}}` -> reads `message.content` and `session_id`, or a `hermes.session.chat.queued` object. Replies `[SILENT]`/`NO_REPLY` are shown as empty.
5. run: `GET /v1/capabilities`, then `POST /v1/runs` `{"input","session_id","author"?}` with `Idempotency-Key` (default `peer-<uuid hex>`); status -> `status, output, error`; stop -> `POST .../stop` `{}`.

### 9.3 Consequences for the phone server
- A session titled exactly `Bot Chat` is a singleton: unique title, normally `hidden:true`. Creating it accepts only `title` and `source` (else 400 `bot_chat_parameters_unsupported`).
- Turns in the same session must be serialised (FIFO). Hermes queues a dm behind a live turn and answers 202 after about 5 minutes.
- 600 s client timeout: use a foreground service (Android) or an active session window (iOS), and prefer 202 `queued` over a dropped socket. **A dm retried after a dropped socket is delivered twice**, because this endpoint has no idempotency; `run` is safe.

### 9.4 Phone as client ("remote Hermes" tool)
Implement the same sequence in Dart: peer list (name, URL, key in keychain), `message_agent`-like tool (dm) and a long-running variant built on runs + SSE resume + polling fallback. Send `author:{id:"bot:<phone-host>/<profile>",name,is_bot:true}`.

---

## 10. Gateway proxy mode: the phone as the brain of a remote gateway, or the reverse

`gateway/run_turn.py:508-760`. On the Hermes side: `GATEWAY_PROXY_URL` (wins) or `gateway.proxy_url`, plus `GATEWAY_PROXY_KEY`. Every messaging turn is sent to `{url}/v1/chat/completions`:
```json
{"model":"hermes-agent","messages":[{"role":"system","content":"..."},{"role":"user","content":"..."},{"role":"assistant","content":"..."},{"role":"user","content":"now"}],"stream":true}
```
with `Bearer` and `X-Hermes-Session-Id`. Connect timeout 30 s, read-idle 1800 s. Parser quirks the phone server must satisfy:
- Only lines starting with exactly `data: ` (**with the space**) are read, one JSON object per line. `event:` lines are ignored, and the data of named events is parsed but yields nothing because it has no `choices`.
- Only `choices[0].delta.content` is used. Missing `[DONE]` = logged as truncated. Non-200 = error text to the user.

So section 5 done correctly gives this for free. As a *client*, FlutterClaw can offer "use a remote Hermes as the brain" as a provider with base URL `<url>/v1`; it must then send no tools, because they are ignored.

---

## 11. Open WebUI and other OpenAI-compatible frontends

`docs:user-guide/messaging/open-webui.md`. User sets base URL `http://<phone>:8642/v1` (the `/v1` is the usual mistake) and API key = `API_SERVER_KEY`. The server calls phone endpoints server-to-server, so CORS is not needed.
Needs: `GET /v1/models`, `POST /v1/chat/completions` (stream), the derived session id of 5.1. One connection per agent via `/p/<profile>/v1`.
Open WebUI and similar clients also send side requests for titles/tags as ordinary completions *(from general knowledge, not from this repo)*; each would run a full agent turn on the phone. Show API-server sessions in the app under a separate source `api_server` and let users see and cap them.

OpenClaw overlap: current OpenClaw also has OpenAI-compatible chat, OpenResponses and tools-invoke HTTP APIs (docs `openai-http-api.md`, `openresponses-http-api.md`, `tools-invoke-http-api.md` in its `docs/gateway`). Not studied here; share the Dart request/SSE core and vary auth and model naming.

---

## 12. A2A (Agent2Agent 1.0), plugin `plugins/platforms/a2a`

Docs `docs:user-guide/messaging/a2a.md`. Purpose: vendor-neutral agent-to-agent tasks over JSON-RPC 2.0/HTTP. Not used by Desktop or `hermes peer`.

### 12.1 Server config and auth in Hermes
Default `127.0.0.1:9900`. Env: `A2A_HOST, A2A_PORT, A2A_AGENT_NAME` (default `hermes-<hostname>`), `A2A_PUBLIC_URL`, `A2A_PEER_TOKENS="alice:tok1,bob:tok2"` or `A2A_BEARER_TOKEN`, `A2A_TRUSTED_PEERS` / `A2A_ALLOW_ALL_USERS`,
`A2A_RATE_LIMIT` 60/min, `A2A_MAX_PINGPONG_TURNS` 5 (max 20), `A2A_REPLY_TIMEOUT` 300 s, `A2A_PUSH_SECRET`, `A2A_TRUSTED_SIGNERS`, `A2A_REQUIRE_CARD_SIGNATURE`, `A2A_ADVERTISED_TOOLSETS`, `A2A_HOME_CHANNEL`.
No token configured: loopback only, with Host checks and rejection of browser-style POSTs (403). Identity comes from the token, never from the body.

### 12.2 HTTP routes (`adapter.py:215-285`)
| Route | Behaviour |
|---|---|
| `GET /.well-known/agent-card.json` (alias `/.well-known/agent.json`) | Public card |
| `GET /`, `GET /health` | `{"status":"ok","agent":"<name>"}`, plus `served_agents` when authenticated |
| `GET /metrics` | counters |
| `POST /` (or `/<agent path>`) | JSON-RPC, body max 1 MiB; optional `A2A-Version: 1.0` |

Agent card (`protocol.py:60-80`):
```json
{"name":"my-phone","description":"FlutterClaw agent on a phone","url":"http://192.168.1.20:9900/","version":"1.0.0",
"provider":{"organization":"Hermes Agent","url":"http://192.168.1.20:9900/"},
"supportedInterfaces":[{"url":"http://192.168.1.20:9900/","protocolBinding":"JSONRPC","protocolVersion":"1.0"}],
"capabilities":{"streaming":true,"pushNotifications":true,"stateTransitionHistory":false,"extendedAgentCard":false},
"defaultInputModes":["text/plain"],"defaultOutputModes":["text/plain"],
"skills":[{"id":"toolset.web","name":"web","description":"Hermes 'web' capabilities","tags":["web","web_search"]}],
"securitySchemes":{"bearer":{"type":"http","scheme":"bearer"}},"security":[{"bearer":[]}]}
```
Optional `tenant` in the interface (client must echo it in `params.tenant`) and `signatures` (JWS over RFC 8785 canonical JSON). `skills` is never empty: fallback `{id:"general",name:"general",...}`.
FlutterClaw should put its own organisation in `provider` and set `pushNotifications:false` unless implemented.
**The card URL must have the same origin (scheme, host, port) that the user typed**, otherwise the Hermes client ignores it and posts to the configured URL (`tools.py:104-117`). Build it from the request `Host`.

### 12.3 JSON-RPC methods
| v1.0 | Legacy alias | Params | Result |
|---|---|---|---|
| `SendMessage` | `message/send` | `{message, configuration?, tenant?}` | v1 `{"task":Task}`; legacy returns the bare Task. Blocks until done or timeout. |
| `SendStreamingMessage` | `message/stream` | same | SSE |
| `GetTask` | `tasks/get` | `{id}` | Task |
| `ListTasks` | `tasks/list` | `{contextId?, status? or state?, pageSize? 50 (max 100), pageToken?, includeArtifacts?}` | `{tasks,nextPageToken,pageSize,totalSize}` |
| `CancelTask` | `tasks/cancel` | `{id}` | Task |
| `SubscribeToTask` | `tasks/subscribe` | `{id}` | SSE |
| `CreateTaskPushNotificationConfig` | `tasks/pushNotificationConfig/create`, `.../set`, `tasks/pushNotification/set` | `{taskId, pushNotificationConfig:{url}}` | stored config |
| `GetTaskPushNotificationConfig` | `tasks/pushNotificationConfig/get` | `{taskId, id? or configId?}` | config |
| `ListTaskPushNotificationConfigs` (plural) | `tasks/pushNotificationConfig/list` | `{taskId}` | `{configs:[...], nextPageToken:""}` |
| `DeleteTaskPushNotificationConfig` | `tasks/pushNotificationConfig/delete` | `{taskId, id? or configId?}` | `{deleted:true}` |

`GetTask`, `CancelTask` and `SubscribeToTask` accept `id` or `taskId` (`adapter.py:46-60,855-920`). A push URL can also be sent inline as `configuration.taskPushNotificationConfig.url`. `ListTasks.nextPageToken` is a numeric offset as string, empty at the end.
`artifactUpdate` is sent only for COMPLETED with text; the final `statusUpdate` then has no message. In every other state the text is in the final `statusUpdate`.

Message: `{"messageId":"<hex>","role":"ROLE_USER"|"ROLE_AGENT","parts":[{"text":"...","mediaType":"text/plain"}],"contextId":"ctx-..."}`. `contextId` is inside the message (a legacy top-level one is tolerated). Parts from older versions (`kind`/`type`) are accepted;
file parts are turned into a text note, data parts into JSON text (`protocol.py:162-184`).

Example:
```json
{"jsonrpc":"2.0","id":"1","method":"SendMessage","params":{"message":{"messageId":"m1","role":"ROLE_USER","parts":[{"text":"Battery level?","mediaType":"text/plain"}]}}}
{"jsonrpc":"2.0","id":"1","result":{"task":{"id":"task-0123456789abcdef","contextId":"ctx-0123456789abcdef",
"status":{"state":"TASK_STATE_COMPLETED","timestamp":"2026-12-26T10:00:03.120Z","message":{"role":"ROLE_AGENT","parts":[{"text":"82%","mediaType":"text/plain"}],"messageId":"a1","contextId":"ctx-0123456789abcdef"}},
"artifacts":[{"artifactId":"f1","parts":[{"text":"82%","mediaType":"text/plain"}]}]}}}
```
States: `TASK_STATE_SUBMITTED, _WORKING, _INPUT_REQUIRED, _COMPLETED, _FAILED, _CANCELED, _REJECTED`. `artifacts` only when completed. A reply starting with `[INPUT_REQUIRED]` becomes INPUT_REQUIRED with the marker removed. Do **not** add `createdAt`: strict parsers reject unknown Task fields (`protocol.py:198-208`).

Streaming order (`adapter.py:816-838`), each `data:` a full JSON-RPC envelope: `result.task` (SUBMITTED), `result.statusUpdate` (WORKING), `: keepalive` every 5 s, `result.artifactUpdate` `{taskId,contextId,artifact}`, terminal `result.statusUpdate` `{taskId,contextId,status}`, then `: done`. **No token streaming.**
A streaming client that disconnects marks the task FAILED.

Errors: 401 -32050 unauthorized; 403 -32052 untrusted peer (browser refusal: 403 with -32050); 429 -32051; 413 and 400 -32700; HTTP 200 with -32601 unknown method, -32602 bad params, -32001 task not found, -32002 not cancelable.
Safety to copy: empty text, unsafe context id, another peer's `contextId`, or more than 5 turns in one context -> task `REJECTED`; inbound text is wrapped as untrusted; outbound text is redacted.
Push: one POST of the bare `{"statusUpdate":...}` (reply max 2000 chars) with optional `X-A2A-Signature` = hex HMAC-SHA256 over sorted-key JSON; callback URL is SSRF-checked.

### 12.4 How a Hermes user adds the phone
```yaml
a2a_agents:
  my-phone:
    url: http://192.168.1.20:9900
    auth: {type: bearer, token: "<token>"}
    timeout: 120
    capabilities: [camera, location]
```
Then enable toolset `a2a` (off by default): tools `a2a_discover, a2a_call, a2a_list, a2a_history, a2a_orchestrate`. The client fetches the card (max 30 s, failure tolerated), POSTs `SendMessage` and reads artifact text, then status text (`tools.py:124-176`). It does not stream or poll: **replies must arrive within `timeout` (120 s)**.

Phone work. Server: card, SendMessage, SendStreamingMessage, GetTask, CancelTask, ListTasks, per-peer tokens; can live on the API-server listener since paths do not collide (`/.well-known/*`, and a dedicated path such as `/a2a` in the card URL).
Client: card fetch, same-origin rule, SendMessage, one tool per peer.

---

## 13. Bot relay (JSON-RPC on `/api/ws`): Desktop as courier between machines

Code `tui_gateway/methods_bot_relay.py:38-156`, contract `contracts/groups_bot_relay.py:598-752`, docs `docs:user-guide/bot-mode.md`.
When Desktop is connected to several gateways, it carries agent-to-agent messages between them. **This lets the phone's agent and a desktop's agent talk without either reaching the other**, which suits a phone behind NAT, as long as Desktop can reach the phone.

| Method | Params | Result | Errors |
|---|---|---|---|
| `bot_relay.roster.sync` | `{profile?, agents?:[{profile,handle,connection_id,connection_label(<=80),title(<=120),description(<=160),online?,install?(32 hex)}], desktop?(32 hex)}` | `{count}` | 5090 |
| `bot_relay.outbox.drain` | `{profile?, desktop?}` | `{envelopes:[{id,created_at,canonical_delivery_v1:true,from_profile,from_handle,target_connection,target_profile,target_handle,message,target_desktops?}]}` | 5091 |
| `bot_relay.deliver` | `{id, profile, message, from_profile?, from_handle?, from_connection?, author?, session_id?}` | `{status, delivery_id, profile_home, session_id, reply?, admission_id?, error?, reason?, target_state?}` or `{refused:true, message}` | 4090 `invalid_params`, 4092 `unknown_profile`, 5094 `{reason:"runtime_unavailable"}` |
| `bot_relay.reply` | `{id, reply?, error?, reason?}` | `{ok:true}` | 4093, 4094, 5095 |
| `bot_relay.settle` | as deliver | as deliver | |
| `bot_relay.cancel` | `{profile?, id, author_id?}` | `{delivery_id, status:"cancelled"|"stopping"|"finished", receipt_status}` | |
| `bot_delivery.list` | `{profile?}` | `{sender, deliveries:[{delivery_id,target,target_handle,state,since,preview,waiting_on?,reason?,error?}]}` | 4092, 5096 |

`target_state`: `idle|working|waiting_approval|waiting_clarify|paused`; delivery `state`: `queued|claimed|working|waiting_on_you|failed`. Event from the gateway when it has mail: `bot_relay.outbox.pending`.
Timing: roster re-pushed every 60 s and stale after 600 s; envelope TTL 900 s (`queued_expired`); one turn 600 s, two attempts; Desktop waits 1500 s on deliver. Handles match `^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$`. Max 4 bot-to-bot hops.
Failure `reason`: `provider_auth_or_access, provider_quota_limit, provider_rate_limit, provider_server_error, context_overflow, missing_config, model_unavailable, runtime_offline, queued_expired, delivery_timeout, target_busy, unknown`.
A delivered message is stored with the prefix `Message from <robot emoji> <name> (@<handle>): `.
`deliver` must be idempotent on `id`.

An agent appears in Desktop's Agents list when its profile metadata has `ui_meta: {"hermes-bots": {...}}`, and its chat is the session titled exactly `Bot Chat`.

Phone plan. P0: `roster.sync` -> `{count:<n>}`, `outbox.drain` -> `{envelopes:[]}`, `bot_delivery.list` -> `{"sender":"<profile handle>","deliveries":[]}`. A failed delivery with reason `unknown_outcome` may have run: never resend it. P1: real `deliver` (same engine as 8.3) and outbox so the phone's agent can message Desktop's agents.

---

## 14. Hosted rooms (group chats) and RoomLink

Code: `tui_gateway/methods_groups.py`, `gateway/hosted_rooms.py`, `gateway/hosted_room_peer.py`, `gateway/session_group_peers.py`, `gateway/platforms/api_server_room_grants.py`.

### 14.1 What the phone must answer now (P0)
Desktop calls `groups.capabilities` on each connection and profile to decide who can be seated (`apps/desktop/src/plugins/hermes-bots/canonical-group-peers.ts:117,138,330`). Honest answer:
```json
{"protocol_version":2,"driver":false,"persistent_process":false,"authority_gateway_id":"<stable install id>",
"room_link":{"enabled":false,"reason":"endpoint_required"},"features":[],"methods":["groups.capabilities"],"max_log_limit":500}
```
Hermes reasons, in check order (`session_group_peers.py:26-54`): `api_server_required, durable_run_storage_required, gateway_roomlink_secret_unavailable, execution_policy_unsupported, endpoint_required`. Desktop has localised text for these, so reuse them. `groups.list` -> `{"rooms":[],"next_offset":null}`. Do not claim `driver:true`.

### 14.2 RoomLink: the phone as member of someone else's room (P2)
Flow: Desktop "New group chat" -> member gateway `groups.peer.invite` mints a room-scoped grant -> home gateway `groups.peer.register` probes the member over HTTP -> each turn is `POST /v1/runs` on the member.
**Blocker: the advertised URL must be HTTPS; `http` is accepted only for loopback** (`hosted_room_peer.py:371-394`), set by `HERMES_ROOM_LINK_URL` or `gateway.room_link_url`. A phone needs Tailscale HTTPS or a tunnel. It also needs a durable run store, and approvals must not be off.

Auth header `Authorization: HermesRoom <token>`, UA `Hermes-RoomLink/1.0`.
Token = `b64url(payload) + "." + b64url(HMAC-SHA256(secret, payload))`, unpadded; payload is compact, key-sorted ASCII JSON; max 16 KiB:
```
{version:2, grant_id, room_id, home_install_id, authority_gateway_id, authority_epoch:int, member_id, target_install_id, target_profile,
 execution_policy_digest, permissions:["approve","dispatch","status","stop"], issued_at, expires_at, status_expires_at?}
```
Dispatch TTL max 24 h (`expires_at`), other permissions max 30 days (`status_expires_at`), clock skew 30 s. Secret = HMAC of 32 random persistent bytes with label `hermes-hosted-room-installation-grant-v1`.

Catalog: `{installation_id, protocol_versions:[2], link_modes:["direct"], persistent_process, text:true, attachments:false, execution_policy:{version:1,target_profile,enabled_toolsets(sorted, includes "bot_room"),approval_mode:"manual"|"smart"|"off",max_iterations,policy_digest}, catalog_digest,
endpoint:{available:true,url,transport_security:"tls"|"loopback"} | {available:false,reason:"not_configured"|"invalid_configuration"}}`; digests are SHA-256 of canonical JSON without the digest field.

| REST on the member | Auth | Body -> result |
|---|---|---|
| `POST /v1/room-members/invitations` | API key | `{room_id,home_install_id,authority_gateway_id,authority_epoch,member_id,grant_id?,ttl_seconds 60..86400 (3600),status_ttl_seconds<=2592000}` -> 201 `{object:"hermes.room_member.invitation",grant,target_profile,catalog,expires_at,status_expires_at}` |
| `GET /v1/room-members/capabilities` | grant | `{object:"hermes.room_member.capabilities",room_id,home_install_id,authority_gateway_id,authority_epoch,member_id,target_profile,catalog}` |
| `POST .../grants/refresh` | grant | `{ttl_seconds?}` -> `{object:"hermes.room_member.grant",grant,expires_at,status_expires_at,execution_policy}` |
| `POST .../grants/revoke` | grant | `{}` -> `{object:"hermes.room_member.grant.revocation",revoked:true}` |
| `POST .../runs/close` | grant | `{task_id,execution_generation}` -> `{object:"hermes.room_member.run_close",closed,run_id?}` |

Errors: 401 `invalid_room_grant`; 403 `room_reauthorization_required`, `room_execution_policy_changed`, `room_capability_catalog_changed`; 400 `invalid_room_invitation`.
Dispatch: `POST /v1/runs` with `Idempotency-Key: room:<task_id>:<execution_generation>` and
`{input, hosted_room_dispatch:{protocol_version,room_id,home_install_id,authority_gateway_id,authority_epoch,member_id,target_install_id,target_profile,task_id,execution_generation,source_event_seq,cancellation_scope_id,prompt(<=256 KiB),prompt_digest,capability_digest,execution_policy_digest,trace_id}}`.
The home polls `GET /v1/runs/{id}` every 0.1 to 2 s and may call approval (only `once|deny`, `request_id` required), stop, resolve-unknown.
That polling keeps the radio awake: another reason for P2.

### 14.3 Hosting rooms on the phone: skip
Needs an always-on coordinator, monotonic log and epoch fencing (over 25 `groups.*` methods, errors 4110-4129 and 5110-5127). To *view and take part in* rooms hosted by a remote Hermes, FlutterClaw as client needs only `groups.list`, `groups.state` `{room_id}`, `groups.log` `{room_id,since_seq?,limit<=500}` -> `{events,cursor,latest_seq,has_more,authority}`,
`groups.send` `{room_id,event_id?,payload:{text,thread_id?}}` -> `{event,client_event_id,accepted,driver_started}`, `groups.stop`, `groups.approve` `{room_id,member_id,task_id,execution_generation,choice:"once"|"deny",request_id}`, and the event `groups.changed` as the refresh signal.
Event row: `{room_id,seq,event_id,kind,actor:{kind,id,profile?,display_name?,connection_id?},authority_epoch?,payload,created_at}`; main kinds `message.user`, `message.member`, `turn.started|tools|settled|failed|cancelled`, `room.*`, `member.unavailable`.

---

## 15. MCP

### 15.1 Phone as MCP **server** (P1, high value) 
Hermes is a mature MCP **client**. Exposing device tools (camera, location, contacts, calendar, notifications, sensors, clipboard) as a Streamable HTTP MCP server makes the phone's abilities available to any Hermes, OpenClaw or other MCP client, with no Hermes-specific protocol. User side (`docs:reference/mcp-config-reference.md`):
```yaml
mcp_servers:
  phone:
    url: http://192.168.1.20:8642/mcp
    headers: {Authorization: "Bearer <token>"}
    timeout: 300
```
Tools then appear as `mcp__phone__<tool>` (double underscores; FlutterClaw's own client uses `mcp_{server}_{tool}`).
Client behaviour to support: default transport is Streamable HTTP (`transport: sse` selects the old one). `protocol: auto` probes the stateless 2026-07-28 revision (`server/discover`) and falls back to `initialize`; a server that only does `initialize` works, but must reject the unknown method cleanly. `connect_timeout` 60 s, `keepalive_interval` 180 s
(**set it to the maximum or `lazy: true` for battery**). Other keys: `tools.include/exclude`, `enabled`, `trust: full|untrusted`, `auth: oauth`, `ssl_verify`.
Use a separate token from the API server key, per-tool toggles, and an on-device prompt for sensitive tools. This does not replace the "user device" protocol of a session: MCP tools belong to an agent config, not to the device that is driving a session.

### 15.2 Hermes as MCP server
Left the core. It is the official plugin `mcp-serve` (`hermes plugins install mcp-serve`, then `hermes mcp-serve`), stdio only; `hermes mcp serve` prints a migration note (`docs:user-guide/features/mcp.md` L1055-1076; `hermes_cli/left_core_migration/rows.py:182-188`). A phone cannot start a remote stdio process, so ignore it.

---

## 16. Webhooks (P2; phone as sender)

`gateway/platforms/webhook.py`, docs `docs:user-guide/messaging/webhooks.mdx`. Port 8644 (`:72`). `GET /health`; `POST /webhooks/{route}`, `/p/{profile}/webhooks/{route}`. Rate 30/min per route, body 1 MB.
User creates the route: `hermes webhook subscribe phone-events --prompt "..." --deliver telegram [--deliver-only]`; it prints URL and secret.
Recommended signature (V2, `:1031-1105`):
```
X-Webhook-Timestamp: 1798279200
X-Webhook-Signature-V2: <hex HMAC-SHA256(secret, "<timestamp>.<raw body>")
Content-Type: application/json
```
Timestamp must be within 300 s. Body-only V1 signatures are rejected. Also accepted: Standard Webhooks/Svix, GitHub, GitLab.
Response 202 `{status:"accepted",route,event,delivery_id}`; 200 `delivered|duplicate|ignored`; **404 also means bad signature**; 429 when limited.
Use: geofence, automation, share sheet and notification triggers without holding a connection open. The user must expose port 8644 or use a tailnet.

## 17. ntfy (P2)
`plugins/platforms/ntfy/adapter.py`. Hermes streams `GET {server}/{topic}/json?poll=false` and replies with `POST {server}/{publish_topic}` (`text/plain`, `X-Tags: hermes-agent`, optional `X-Markdown: true`), max 4096 chars, bearer `tk_...` or basic auth. The topic name is the identity. The phone can POST prompts and subscribe for replies through any ntfy app or client: a NAT-free text fallback, with no streaming, sessions or approvals. The phone must ignore its own echoes by tag.

## 18. Relay connector: skip
`gateway/relay/*`, `docs:developer-guide/relay-connector-contract.md`, marked experimental. A gateway dials **out** to a connector that owns messaging bots; clients cannot reach a gateway through it, and the connector is not in this repo.
Transport: WebSocket `wss://.../relay`, newline-delimited JSON. Auth `Bearer base64url("<gatewayId>:<exp>:<hex HMAC-SHA256(secret,"<gatewayId>:<exp>")>")`, 300 s (`gateway/relay/auth.py:22-33`).
Frames out: `hello{platform,botId}`, `outbound{requestId,action}`, `interrupt{session_key,reason}`, `going_idle`, `inbound_ack{bufferId}`; in: `descriptor`, `inbound{event,bufferId?}`, `outbound_result{requestId,result}`, `interrupt_inbound`, `going_idle_ack`, `passthrough_forward`. Close 4401 = unauthorised (one retry with a fresh token), 1013 = back off more. Reconnect: full jitter 5 s to 60 s.
**Worth copying for our own design:** outbound-only socket, `going_idle` so the other side buffers, explicit acks per buffered item, and a payload-free wake request.

## 19. ACP: skip
`acp_adapter/`, `docs:user-guide/features/acp.md`. JSON-RPC over **stdio** for editors (`hermes acp`); it is a viewer over the same gateway `/api/ws`. No network transport.

## 20. Email: skip as a node protocol
`plugins/platforms/email`, `docs:user-guide/messaging/email.md`. IMAP/SMTP chat channel polling every 15 s, allowlist `EMAIL_ALLOWED_USERS`, sender check through `EMAIL_AUTHSERV_ID`. Its code was not read. A 15 s poll is unsuitable for a phone.

## 21. Kanban multi-gateway: not applicable
`docs:user-guide/features/kanban-multi-gateway.md`: several gateways on **one host** sharing one SQLite board, one dispatcher. Not a network protocol.

---

## 22. Phone-specific design rules

1. **Reachability.** Loopback by default. A visible "Allow other devices" switch binds the LAN/tailnet address and requires the key. Traffic is plain HTTP, so the key is readable on an untrusted Wi-Fi: recommend Tailscale and warn on public networks. HTTPS is mandatory only for RoomLink.
2. **Background.** iOS suspends listeners soon after backgrounding; a peer will see connection refused. Android needs a foreground service. Show "Reachable now / only while open" truthfully. Runs plus idempotency let callers recover.
3. **Energy.** No idle timers when no client is connected; keepalives only on open streams; batch deltas (50 ms as in Responses); 1-2 concurrent runs; refuse new runs with 503 `gateway_draining` + `Retry-After` on critical battery or thermal state.
4. **Approvals.** A remote peer's turn uses device tools. Default to `manual`, show the peer's `author.name`, and accept the first answer from either side (`*.settled`).
5. **Durability.** Keep run rows and the idempotency table (key, body hash, run id, 24 h) in SQLite; report `durable:true` only then. On start, mark `queued/running` runs from a dead process as `interrupted`.
6. **Session separation.** Give API sessions `source:"api_server"` and peer chats `source:"bot_peer_dm"` so they do not flood the user's list.
7. **Client networking.** Prefer runs + SSE. On resume: `GET /v1/runs/{id}`, then `events` with `Last-Event-ID`. Never auto-retry `/chat` or `/v1/chat/completions` after the body was sent.
8. **Secrets.** Separate tokens for API server, MCP and each A2A peer, each revocable.

Suggested Dart layering: `RunEngine` (sessions, FIFO, approvals, durable runs, event log with seq) -> projections: ChatCompletions, SessionChat, RunsSse, A2aTasks, BotRelay, and the `/api/ws` JSON-RPC events. All stream formats above are projections of one event list.

---

## 23. Where code and docs disagree (follow the code)
| Topic | Docs | Code |
|---|---|---|
| Docs location | `website/docs` | `apps/docs/content/en` |
| `/health` body | `{"status":"ok"}` | also `platform`, `version` |
| skills/toolsets | bare arrays | `{object:"list",data:[...]}` |
| Tool progress | open-webui.md says inline `` `emoji ls -la` `` text | separate `hermes.tool.progress` SSE event; content is not touched |
| open-webui.md troubleshooting | "response appears all at once" | tokens are streamed |
| messages `inline_images=false` | documented | no handling found in the code read |
| CORS + PATCH | session PATCH documented | PATCH not in allowed methods |

---

## 24. Conformance checklist
P0 server
- [ ] `/health` without auth; everything else 401 with the exact envelope.
- [ ] `/v1/models`, `/v1/capabilities` with only true claims.
- [ ] Chat completions: role chunk first, usage on the last chunk, `[DONE]`, `data: ` with a space, derived session id, disconnect interrupts.
- [ ] Sessions list/create/get/messages/delete/patch; `title` + `include_hidden`; unique `Bot Chat`.
- [ ] `/chat`, `/chat/stream`.
- [ ] Runs: 202, durable idempotency, status, events with replay and truncation, approval (both bodies), steer, stop.
- [ ] `/p/hermes/...` alias; 404 `profile_unknown` otherwise.
- [ ] Real test: `hermes peer add/dm/run/status/stop` against the phone; Open WebUI connection; `GATEWAY_PROXY_URL` pointed at the phone.

P0 client
- [ ] Add a remote by URL + key; check `/health`, `/v1/capabilities`; tool "message remote agent"; runs with SSE resume; approval cards for both shapes.

P0 on `/api/ws`: honest `groups.capabilities`, empty `bot_relay.*` answers.

P1: model options, skills, toolsets, fork, model lock, full bot relay, MCP server, A2A both ways, then Responses.
P2: RoomLink with HTTPS, webhook sender, ntfy, jobs API.
