# Hermes "user device" bridge: implementation reference for FlutterClaw

Date: 2026-12-26. Source: hermes-agent `main` at `03c5a0cdb689` (paths below are relative to that repo unless they start with another project name). FlutterClaw paths are relative to `/home/user/flutterclaw`. "MEASURED" marks results obtained by running Hermes' own Python dispatch code against a fake client that executed the scripts in an Alpine 3.21.3 x86_64 root filesystem (chroot, and again under a PRoot built from termux/proot `60df4f2`). Nothing here was run on a real Android or iOS device.

Contents

1. What it is, and the decision summary
2. Connection prerequisites
3. Declaration: frames, descriptor, answer flags, key gating
4. Which sessions can use the device
5. Stickiness, withdrawal, redeclaration
6. The `device.*` requests (wire contract)
7. Lifecycle and exact orderings
8. What the model sees
9. The `device` terminal backend: exact scripts
10. Alpine/busybox compatibility and required binaries
11. PRoot and WASM: what the executor must do
12. Gap list against FlutterClaw today
13. Reference behaviour of the Desktop client (consent, storage, environment)
14. `computer_use` with `device="user"`
15. `hermes connector-transfer`
16. Official phone surface: the `hermes-mobile-app-connector` plugin
17. Every other way a remote Hermes agent can use a phone
18. Recommended design for phone-native capabilities
19. Server side (if FlutterClaw's own gateway should accept Hermes Desktop's device)
20. Code versus docs disagreements
21. Conformance test checklist
22. What was not verified

---

## 1. What it is, and the decision summary

A connected client (today: Hermes Desktop) tells the gateway, over the same JSON-RPC WebSocket used for chat, "this is my machine". The gateway then adds a `device` parameter to the model's `terminal`, `read_file`, `write_file`, `patch`, `search_files` (and optionally `computer_use`) tools. When the model passes `device="user"`, the gateway sends the client JSON-RPC **requests**: `device.authorize`, `device.exec`, `device.cancel`, `device.release`. **Every tool is reduced to one primitive: run one bash script, optionally with stdin, and return combined output plus exit code.** There is no file API, no PTY and no output streaming on this wire.

Decisions this forces for FlutterClaw:

| Topic | Fact | Consequence |
|---|---|---|
| Shell | Scripts are bash, not POSIX sh (`${!PREFIX*}`, `declare -F`, `PIPESTATUS`, `source`, `builtin`, `>|`). | With busybox `ash` every single call fails (MEASURED). `bash` must be in the rootfs. |
| Binaries | busybox + `bash` covers terminal, read, write, patch, background. Content search breaks without `ripgrep` or GNU grep. V4A "Delete File" needs `python3`. | Ship `bash` + `ripgrep`; add `python3` (or accept that one gap). |
| Process model | Background jobs must outlive the exec that started them. PRoot does not exit until all its tracees exit. | Completion must be read from a status channel, never from PRoot's exit (section 11). |
| Phone OS | `os` accepts only `windows`, `macos`, `linux`. | A phone declares `linux`; that it is a phone can only be said in free text fields (section 8). |
| Eligibility | Only local-surface chats (Desktop/CLI/TUI/web UI source labels) can use the device. | Telegram, Discord etc. chats on the same agent never reach the phone this way. |
| Native features | A separate **official** surface exists for calendar, reminders, health, location, contacts, alarms (section 16). It works from every chat surface and needs no shell. | Implement that plugin's client protocol first for native data, and use the bridge for shell and files. |

---

## 2. Connection prerequisites

* Transport: the gateway's JSON-RPC 2.0 WebSocket (`/api/ws`). stdio transports cannot declare a device: the check is that the transport carries an `auth_identity` attribute (`gateway/session_hello.py:51-54`, `tui_gateway/ws_legacy_fallback.py:53-62`).
* The connection's actor must hold the complete "interactive" grant: `session:create`, `session:read`, `session:submit`, `session:control`, `session:approve`, `session:respond` (`gateway/runtime_bootstrap.py:9-11`). A viewer-only credential cannot declare.
* **No client name, kind, surface or user agent is required.** `client:{name,version,kind}` is attribution only (`gateway/session_client.py:18-44`). FlutterClaw may identify honestly as itself; it must not pretend to be Hermes Desktop, and gains nothing by it.
* Server to client requests must be enabled on the connection: `client.capabilities {server_requests:true}`.

---

## 3. Declaration

### 3.1 Parameter model rules (break these and the whole call is refused)

* All parameter models are `extra="forbid"` (`tui_gateway/contracts/base.py:37`). One unknown top-level key gives JSON-RPC error **4000**.
* A malformed `client` or `device` value gives error **4001**, message `client device is malformed (N problem(s))`, and **nothing** in that call takes effect, including `server_requests` (`tui_gateway/connection_capabilities.py:35-41, 66-134`; `gateway/session_hello.py:81-90`). Send the device in its own call so that a mistake in it cannot disable server requests.
* The same mistake inside `client.hello` is reported as `invalid_params` for field `capabilities.client` and fails the whole hello (`gateway/session_hello.py:116-120`; the docstring says 4001, the code does otherwise).
* `client.capabilities` is incremental: each key present updates only that capability; absent keys leave earlier values alone.

### 3.2 `client.capabilities` parameters (`tui_gateway/contracts/liveness.py:117-136`)

| Key | Type | Default | Meaning |
|---|---|---|---|
| `server_requests` | bool | `false` | The client answers `srq-*` requests. |
| `desktop_local` | bool | `false` | Desktop on the gateway's own machine. A phone never sets it. |
| `client` | `{name, version?, kind?}` or null | null | `name` `[a-z0-9][a-z0-9._-]{0,63}`; `version` 1-64 printable ASCII without spaces; `kind` 1-32 characters, known values `desktop`, `webapp`, `tui`, `mobile` (an unknown kind is dropped, not refused). |
| `device` | descriptor, Off form, or null | absent | Sections 3.3 and 3.4. `null` withdraws. |

### 3.3 `UserDeviceDescriptor` (`tui_gateway/contracts/liveness.py:55-101`)

| Field | Type and limits | Required / default | Shown to the model | Notes for a phone |
|---|---|---|---|---|
| `device_id` | string, 8-64, `^[A-Za-z0-9_-]+$` | required | no | Random per install, persistent. Must never change between reconnects or grants and routes are lost. Do not derive from hardware ids. |
| `mode` | `"ask"` or `"always"` | required | no | The server does not branch on it (it always sends `device.authorize`). Desktop always sends `"always"`. |
| `os` | `"windows"`, `"macos"`, `"linux"` | required | yes, as OS name | `"android"` and `"ios"` are refused (MEASURED). Send `"linux"`: the shell really is Linux. |
| `os_version` | string, max 512 | required | **no** | e.g. `Alpine Linux v3.21 on Android 16`. |
| `arch` | string, max 32 | required | yes | `arm64`, `x64`, `riscv64` (iOS guest). |
| `hostname` | string, max 512 | required | yes | Free text in practice, e.g. `pixel-10`. |
| `username` | string, max 512 | required | yes | `root` under `proot -0`. |
| `home` | string, max 512 | required | yes | `/root` |
| `shell` | string, max 512 | required | yes, verbatim | Best free-text channel to the model (section 8). |
| `shell_available` | bool | required | yes when false | False means "commands cannot run there". Declare `false` or do not declare while the rootfs is not installed. |
| `cwd` | string, max 512 | required | yes | Starting directory; must exist. |
| `temp_dir` | string, max 512 | required | no | Must exist, be writable, and persist between execs (section 9.2). `/tmp`. |
| `computer_use` | bool | `false` | adds the tool | Keep `false` (section 14). |
| `app_version` | string, max 64 | `""` | no | |
| `hardware` | null or object | null | yes | Only after `device_bridge_hardware`. `cpu` string max 512 `""`; `cores` int 0-65536; `memory_gb` 0-1048576; `gpus` list, max 16, of string max 512. |
| `off_profiles` | list, max 512, of string max 128 | `[]` | no | Agents that must not see the device. Only after `device_bridge_profiles`. |
| `on_profiles` | list (same limits) or null | null | no | Allowlist: every other agent is off. Only after `device_bridge_allowlist`. |
| `connection_id` | string, max 128 | `""` | no | The client's own id for this saved gateway connection. Only after `device_bridge_connections`. |

### 3.4 `UserDeviceOff` (`liveness.py:104-114`)

`{"device_id": "...", "mode": "off", "connection_id": ""}` and nothing else. `mode:"off"` together with full descriptor facts is refused. Without `connection_id` it means "the whole device is off everywhere"; with it, only for this saved connection.

### 3.5 Answer flags: `ClientCapabilitiesResult` (`liveness.py:139-176`, built at `connection_capabilities.py:111-121`)

| Flag | Value on a session-authority gateway | On the legacy sidecar |
|---|---|---|
| `server_requests` | sorted list of method names the server may send | same |
| `declines_not_shown`, `canonical_clarify_batch`, `project_sessions_paging` | true | true |
| `client_activity`, `client_activity_connection` | per connection | per connection |
| `device_bridge` | true | true |
| `device_bridge_hardware` | true | true |
| `device_bridge_profiles`, `device_bridge_connections`, `device_bridge_allowlist` | true | **false** |

Old gateways omit flags; treat missing as false.

### 3.6 Key gating (mandatory, `apps/shared/src/json-rpc-channel.ts:931-957`, `apps/shared/src/json-rpc-device-declaration.test.ts:147-202`)

1. Send no `device` key at all unless the last answer on **this socket** had `device_bridge: true`. An older server refuses the key with 4000.
2. Strip `hardware`, `off_profiles`, `connection_id` when the matching flag is missing.
3. If the user's policy needs `on_profiles`, or a scoped Off (`mode:"off"` with `connection_id`), and `device_bridge_allowlist` is missing: **declare nothing**. Never downgrade an allowlist into "available to everyone".
4. `device: null` only to withdraw something already declared on this socket.
5. Serialise redeclarations: wait for one answer before sending the next.

### 3.7 Order after connecting (`json-rpc-channel.ts:820-957`)

```
C  opens socket
S  event gateway.ready {payload:{..., resumed_handshake?: true}}
C  if resumed_handshake: client.hello {capabilities:{server_requests:true}, watermarks, session_epochs, session_profiles, replay_budget_bytes}
   else:                client.capabilities {server_requests:true}
S  answer with flags
C  client.capabilities {client:{name,version,kind}}          (own call)
C  client.capabilities {device:{...}}                        (own call, only if device_bridge)
C  session subscribe/attach/submit ...                       (this is what binds the device, section 5)
```

Example declaration for an Android phone (validates against the real model, MEASURED):

```json
{"jsonrpc":"2.0","id":7,"method":"client.capabilities","params":{"device":{
 "device_id":"phone-0a1b2c3d","mode":"always","os":"linux","os_version":"Alpine Linux v3.21 on Android 16",
 "arch":"arm64","hostname":"pixel-10","username":"root","home":"/root",
 "shell":"bash 5.2 in Alpine Linux on an Android 16 phone (PRoot, no real root); phone features: run `phone help`",
 "shell_available":true,"cwd":"/root","temp_dir":"/tmp","computer_use":false,"app_version":"1.0.0",
 "hardware":{"cpu":"Google Tensor G5","cores":8,"memory_gb":16,"gpus":[]},
 "off_profiles":["work"],"connection_id":"home-server"}}}
```

Answer (abridged): `{"jsonrpc":"2.0","id":7,"result":{"server_requests":["approval","clarify","device.authorize","device.cancel","device.exec","device.release",...],"device_bridge":true,"device_bridge_hardware":true,"device_bridge_profiles":true,"device_bridge_connections":true,"device_bridge_allowlist":true,...}}`.

Off: `{"method":"client.capabilities","params":{"device":{"device_id":"phone-0a1b2c3d","mode":"off"}}}`. Withdraw on this socket: `{"device":null}`.

While the gateway is draining for a restart it applies only `server_requests`, `client`, and a device **withdrawal**; a new declaration is ignored and must be sent again after reconnecting (`connection_capabilities.py:28-32, 91-92`; `gateway/user_device_bridge.py:105-133, 195-233`).

---

## 4. Which sessions can use the device

* Only sessions whose live source is `Platform.LOCAL` (`gateway/user_device_bridge.py:173-186`). Every messaging platform is excluded, including the owner's own DMs, and delegated children of such chats. The legacy sidecar opts in for all its chats (`allows_unregistered_local_device`).
* `session.create` source labels that yield a local chat: `cli`, `tui`, `gui`, `acp`, `tool`, `oneshot`; the aliases `desktop` and `webui` are stored as `gui` (`gateway/session_policy.py:115-119`; the comment there says shipped mobile clients send `webui`). Any other label is refused. FlutterClaw should create chats with `source:"gui"`, or `"webui"` like other mobile clients.
* Moving a chat to a messaging platform (`/handoff`) withdraws the device from it (`release_if_not_local`, 189-192). Closing or evicting a session drops the route (`release_session_devices`, 300-307).
* Delegated sub-agents of an eligible chat follow the chat's device.

---

## 5. Stickiness, withdrawal, redeclaration (`gateway/user_device_bridge.py`)

The gateway keeps one `SessionDeviceRoute` per `(profile_id, session_id)` (97-102). A route holds: descriptor, the socket, `withdrawn`, `device_off`, and a `GrantBook`.

* **Binding.** `note_connection` (243-275) runs when a declaring connection subscribes/attaches to the session (`gateway/session_authority.py:531`) or submits a prompt (`:1070`). The most recent declaring connection wins (it replaces another device's route); a turn already being built keeps the device it started with (`tests/gateway/test_turn_device_selection.py:54`). `session_route` (278-297) also adopts a viewer that attached first and declared later. Declaring alone binds nothing.
* **Disconnect.** The route stays, marked not connected. Tool calls then fail at once with "the Hermes Desktop app is not connected" (no waiting for a reconnect). Reconnect, redeclare the same `device_id` and reattach: route and grants resume (271).
* **Several devices.** Phone and Desktop both attached to one chat: the one that attached or submitted last owns `device="user"`. A phone that merely opens a chat therefore **takes the device over from the user's computer**. Recommendation: declare the device only when the user enabled it for that agent, default off.
* **Off for the whole device** (`device:null`, or `mode:"off"` without `connection_id`): withdraws every route with this socket or the same `device_id` (127-166). Running commands are not cancelled by the server: the client must kill them.
* **Off per agent** (`off_profiles`, or absent from `on_profiles`; `_is_off` 236-240): withdraws only routes with the same `device_id` **and** the same `connection_id`.
* **Off then on**: the route is un-withdrawn with an empty grant book: a new `device.authorize` follows.
* A different `device_id` on the same socket replaces the route.
* Turning the device on or changing a fingerprint field (`device_id, os, arch, hostname, username, home, shell, shell_available, cwd, computer_use`; `tools/user_device/descriptor.py:23-24`) rebuilds the agent once at the next turn, which costs a prompt cache miss. **Keep these values constant**: do not put battery level, IP, or free memory in them. `mode`, `hardware`, `os_version`, `temp_dir`, `app_version` are not part of the fingerprint.

---

## 6. The `device.*` requests

### 6.1 Framing (`gateway/session_server_requests.py`)

Server to client: `{"jsonrpc":"2.0","id":"srq-<12 hex>","method":"device.exec","params":{"session_id":"...", ...}}`.
Client to server on **the same socket**: `{"jsonrpc":"2.0","id":"srq-...","result":{...}}` or `{"jsonrpc":"2.0","id":"srq-...","error":{"code":4403,"message":"..."}}`.

* Only the targeted connection's answer settles a device request; it must hold `session:respond` and be attached to that session (74-88).
* Requests are sent once. They are **not** replayed on reconnect and are not listed in `client.hello`'s `open_requests`. If the socket closes while one is pending, the server gives up on it at once.
* When the server gives up (timeout or interrupted turn) it publishes event `request.cancel {id, method, reason}` with `reason` one of `timeout`, `interrupted`, `shutdown`, `resolved`, `session_closed`. For a device request answered normally no event is sent (300-305). On `request.cancel` for a pending `device.authorize`: dismiss the card, and drop the grant if the person had already said yes. For a `device.exec`, the server sends `device.cancel` as well.
* Requests for **different** exec_ids can be in flight at the same time (a background poll during a foreground command, parallel tool calls, several chats). The client must run them concurrently and may answer out of order.

### 6.2 Common parameters (`tui_gateway/contracts/server_requests.py:484-491`)

`session_id` string; `device_id` string: if it is not yours answer 4404; `profile` string 1-200 or absent. If `profile` is absent (legacy sidecar) judge by the strictest setting you hold for that machine.

### 6.3 Methods (`server_requests.py:494-558`)

**`device.authorize`**. Server waits **600 s** (`tools/user_device/dispatch.py:39`).

| Param | Type |
|---|---|
| `tool` | string max 64: `terminal`, `read_file`, `write_file`, `patch`, `search_files`, `computer_use`, `process_manage` (renewal), or a connector tool |
| `summary` | string max 500, one line |
| `detail` | string max 1,000,000 or null: the full command / file content / patch |
| `tool_call_id` | string max 200 or null |

Result, granted: `{"grant":"<max 200 chars>","scope":"once"|"session","expires_in_s":43200}`. `session` covers later calls of the same chat until expiry; if `expires_in_s` is missing the server assumes 12 h. `once` covers one tool call, and is kept while a background process that call started is alive.
Result, refused: `{"denied":true,"reason":"off"}`. `reason` max 500; the value `off` produces a specific message; any other text is shown to the model in parentheses.

**`device.exec`**. Server waits `timeout_s + 30` s (`terminal_backends/device.py:29`).

| Param | Type | Default |
|---|---|---|
| `exec_id` | string 1-64 (32 hex today) | |
| `grant` | string max 200 | |
| `command` | string, a bash script, no length limit | |
| `login` | bool: run `bash -l -c` | `false` |
| `timeout_s` | int 1-86400 | `180` |
| `stdin` | string or null (UTF-8 text) | null |
| `cwd` | string max 4096 or null | null |

Result: `{"output":"...","exit_code":0,"truncated":false}`. `output` is stdout and stderr merged in arrival order, decoded as UTF-8 with replacement, keeping the **tail** when over the client's cap and then setting `truncated:true`. The model is extra-forbid in the contract: add no other keys.

**`device.cancel`** `{exec_id}` answers `{"cancelled":true|false}`; server waits 10 s. Kill the whole process tree of that exec. The pending `device.exec` must still be answered (exit code 130).
**`device.release`** `{grant}` answers `{"released":true}`; server waits 10 s.

### 6.4 Error codes

| Code | Meaning | Server reaction |
|---|---|---|
| **4403** | Refused: setting off, unknown/expired/foreign grant, duplicate `exec_id` | On `device.exec`: drops the grant, sends **one** new `device.authorize`, retries the exec once (`terminal_backends/device.py:86-101`) |
| **4404** | Not this device, or device not declared on this socket | Reported as not run |
| **4500** | Could not run (no bash, spawn failure) | Reported as not run |
| -32601 | Method not handled | Reported as not run |
| -32603 | Handler crashed | Reported as not run |

Not-run results are shown to the model as exit 126 with a line starting `[the user's computer did not run this`. No answer at all is shown as `[no answer from the user's computer; this may have run`. **Never answer an error if the script may have started**: return a result.

### 6.5 Exit code conventions the client must produce (`apps/desktop/electron/user-device/executor.ts:19-28`)

| Situation | `exit_code` | Appended to `output` |
|---|---|---|
| normal | the shell's code (killed by a signal: 1) | |
| `timeout_s` reached | **124** after SIGKILL of the process group | `\n[Command timed out after Ns]` |
| `device.cancel` | **130** | `\n[Command cancelled]` |
| spawn error | 127 | error text |
| `cwd` missing | 126 (script is prefixed with `cd -- '<cwd>' || exit 126` and a newline) | |

### 6.6 Example exchange (captured payloads; ids shortened)

```json
S {"jsonrpc":"2.0","id":"srq-5b0c1d2e3f40","method":"device.authorize","params":{"session_id":"s-1","profile":"default","device_id":"phone-0a1b2c3d","tool":"terminal","summary":"Run a command: echo hi; id -u; pwd","detail":"echo hi; id -u; pwd","tool_call_id":"call_1"}}
C {"jsonrpc":"2.0","id":"srq-5b0c1d2e3f40","result":{"grant":"g-6a02bb42","scope":"session","expires_in_s":43200}}
S {"jsonrpc":"2.0","id":"srq-77aa01bb23cc","method":"device.exec","params":{"session_id":"s-1","profile":"default","device_id":"phone-0a1b2c3d","exec_id":"9f0e...32hex","grant":"g-6a02bb42","command":"<bootstrap script, 9.2>","login":true,"timeout_s":30}}
C {"jsonrpc":"2.0","id":"srq-77aa01bb23cc","result":{"output":"\n__HERMES_CWD_3b3fa2d9bb9a__/root__HERMES_CWD_3b3fa2d9bb9a__\n","exit_code":0,"truncated":false}}
S {"jsonrpc":"2.0","id":"srq-0d1e2f3a4b5c","method":"device.exec","params":{"...":"...","command":"<wrapped command, 9.3>","timeout_s":180}}
C {"jsonrpc":"2.0","id":"srq-0d1e2f3a4b5c","result":{"output":"hi\n0\n/root\n\n__HERMES_PIPE_3b3fa2d9bb9a__0__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/root__HERMES_CWD_3b3fa2d9bb9a__\n","exit_code":0,"truncated":false}}
```

The trailing markers must reach the server unmodified: do not trim, normalise newlines, strip ANSI or colour codes, or append anything after them except the notes in 6.5.

---

## 7. Lifecycle and exact orderings

First `device="user"` call in a chat: `device.authorize` (tool named) then bootstrap exec (`login:true`, 30 s) then the command. Later calls with a live session grant: exec only. One execution environment is kept per (device, chat); its working directory starts at `descriptor.cwd` and follows `cd`.

* **Once grant**: authorize, exec(s), `device.release`. A `write_file` is 3 execs under one grant, `patch` 5. Do not consume a once grant on the first exec: it ends with `device.release` (or its expiry).
* **Once grant plus background process**: release is postponed until the process ends.
* **Grant forgotten by the client** (app restarted, 4403): one re-authorize and one retry. For background polling, the renewal has `tool:"process_manage"` and summary `Keep checking on a background command already running on your computer` (`tools/user_device/routes.py:106-125`).
* **Late Allow**: if the person approves after the command's own timeout passed, the server never starts the command (`tests/gateway/test_user_device_requests.py:201`). The client must still answer the authorize or drop the card on `request.cancel`.
* **Timeout**: the client enforces `timeout_s` itself; the server also sends `device.cancel` when its own timer fires. Expect a cancel for an exec that has already ended: answer `{"cancelled":false}`.
* **Terminal limits**: default 180 s, foreground maximum 600 s; longer requests are promoted to background (`tools/terminal_tool.py:82-83, 1021`). A trailing `&` in a foreground command is refused or converted. Tool output is limited to 100,000 characters for the model (`:1996`).
* **Dangerous commands** go through Hermes' ordinary `approval` request first, with `runs_on:"device"` (`approval/boundary.py:180-211`). The UI must show where the command will run. This is separate from `device.authorize`: with a session grant the person sees one card, without it two.

Summaries the consent card will receive (`dispatch.py:52-82`): `Run a command: <first line>`, `Run a command in <workdir>: ...`, `Start a background command: ...`, `Read <path>`, `Write <path>` (detail is the content), `Edit <path>` (detail `--- replace ---\n<old>\n--- with ---\n<new>`), `Apply a patch` (detail is the patch), `Search <path> for <pattern>` (detail is JSON arguments), `Use your screen: <action>`.

---

## 8. What the model sees

Rendered by running `agent/user_device_prompt.py` with the descriptor of 3.7 (MEASURED):

```
## User's computer
The user is chatting from the Hermes Desktop app on their own computer, which is connected and lets you act on it. Tools with a `device` parameter (terminal, read_file, write_file, patch, search_files) act on your machine by default; pass device="user" to act on the user's computer:
- User's computer: Linux arm64, Google Tensor G5, 8 cores, 16 GB memory; hostname pixel-10; user root; home /root
- Your machine: Linux x64, Intel(R) Xeon(R) Processor @ 2.10GHz, 4 cores, 16 GB memory
- Shell for device="user": bash 5.2 in Alpine Linux on an Android 16 phone (PRoot, no real root); phone features: run `phone help` (POSIX shell)
- Starting directory: /root
Use device="user" when the user asks about or wants something done on their own computer, files or apps, or when the task needs their local machine. Files, processes and installed programs on the two machines are separate. Actions on the user's computer may wait for the user to approve them.
```

Tool schema gains `"device":{"type":"string","enum":["agent","user",<ssh machine ids>]}` (`tools/user_device/schema.py:20-39`).

* The text always says "Hermes Desktop app" and "computer". It cannot be changed from the client. The only client-controlled text is `shell`, `hostname`, `username`, `home`, `cwd`, `arch`, `hardware.cpu`, `hardware.gpus`.
* Put the phone facts and the entry point of the CLI shims into **`shell`** (max 512 characters), as above. Keep it factual: this is a system prompt.
* `os_version`, `app_version`, `temp_dir`, `mode` never reach the model.

---

## 9. The `device` terminal backend: exact scripts

All scripts below are real captures. `RAW` blocks are the complete `command` value. `PAYLOAD` blocks are only the inner command, unquoted; on the wire it always sits inside the wrapper of 9.3. Marker suffixes (12 or 32 hex characters) are random.

### 9.1 How the client runs `command`

`bash -c "<command>"`, or `bash -l -c "<command>"` when `login`, in a new session/process group, stdin from `stdin` then closed, stdout and stderr merged into one buffer. Median script size is 1.3 KB, but `stdin` can be megabytes (whole file contents) and `command` can also be large (heredocs), so do not pass the script through an argv or `ARG_MAX`-limited path without checking: a single argv string is limited to 128 KiB on Linux with 4 KB pages (`MAX_ARG_STRLEN`). For larger scripts write the script to a private temp file and run `bash <file>`, or feed `bash -c 'eval "$(cat <&9)"' 9<file`. Desktop passes it in argv (`executor.ts`).

Expected environment: `HOME`, `USER`, `PATH`, `TERM` (`dumb` is fine), `LANG=C.UTF-8`, `TMPDIR`. No `BASH_ENV`/`ENV`. Working directory irrelevant unless `cwd` is given; scripts `cd` themselves.

### 9.2 Bootstrap: first exec of every (device, chat) environment (`login:true`, `timeout_s:30`)

It writes a snapshot of the login shell's exported variables, functions and aliases to `<temp_dir>/hermes-snap-<id>.sh`. Every later command sources it and rewrites it, which is how `cd`, `export` and functions persist although each command is a new bash.

RAW:

```bash
umask 077
__hermes_snap_tmp=$(mktemp /tmp/hermes-snap-3b3fa2d9bb9a.sh.tmp.XXXXXXXXXX) || exit 1
{ ( unset ${!HERMES_SESSION_*} ${!HERMES_CRON_AUTO_DELIVER_*} AI_AGENT HERMES_AGENT HERMES_DELEGATED_CHILD_CONTEXT HERMES_CRON_SESSION ${!HERMES_RPC_*} HERMES_KERNEL_DIR HERMES_UI_SESSION_ID 2>/dev/null; builtin export -n SHELLOPTS BASHOPTS 2>/dev/null; export -p; ) || true; } >| "$__hermes_snap_tmp"
__hermes_fns=$(declare -F | awk '{print $3}' | grep -vE '^_[^_]') || true
[ -n "$__hermes_fns" ] && declare -f $__hermes_fns >> "$__hermes_snap_tmp" 2>/dev/null || true
alias -p >> "$__hermes_snap_tmp"
echo 'shopt -s expand_aliases' >> "$__hermes_snap_tmp"
echo 'set +e' >> "$__hermes_snap_tmp"
echo 'set +u' >> "$__hermes_snap_tmp"
mv -f "$__hermes_snap_tmp" /tmp/hermes-snap-3b3fa2d9bb9a.sh || rm -f "$__hermes_snap_tmp"
builtin cd -- /root 2>/dev/null || true
printf '\n__HERMES''_CWD_3b3fa2d9bb9a__%s__HERMES''_CWD_3b3fa2d9bb9a__\n' "$(pwd -P)"
```

Answer: `{"output": "\n__HERMES_CWD_3b3fa2d9bb9a__/root__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}`

The environment object is dropped after 300 s without use (`TERMINAL_LIFETIME_SECONDS`, `terminal_backends/lifecycle.py:166-215`) unless a background process runs in it, so a later call bootstraps again with a new id, and `export`s are lost. Old snapshot files are left behind; the client should delete them.

If the bootstrap fails, Hermes falls back to `login:true` for every command, after a `true` probe of up to 15 s.

Consequences:
* `temp_dir` must be the same real directory for all execs of the chat and must not be wiped between them. If the snapshot disappears nothing crashes, but exported variables and functions are lost.
* **Everything in the sandbox's exported environment is written to that file in the clear** (mode 0600). Never put provider API keys, gateway tokens or a capability secret in the exec environment.
* **A variable you set per exec is overwritten by the snapshot of the previous exec** (MEASURED: `EXEC_TAG=second` read back as `first`). Do not try to pass an exec id or a capability token to CLI shims through the environment; use the peer process id (section 18.3).

### 9.3 Wrapper around every command (`terminal_backends/environment_session_env.py:316-400`)

RAW, for `terminal(command="echo hi; id -u; pwd", device="user")`:

```bash
source /tmp/hermes-snap-3b3fa2d9bb9a.sh >/dev/null 2>&1 || true
export AI_AGENT="${AI_AGENT:-hermes-agent}" HERMES_AGENT="${HERMES_AGENT:-true}"
export GIT_PAGER="${GIT_PAGER:-cat}" PAGER="${PAGER:-cat}"
builtin cd -- /root 2>/dev/null || { __hermes_d=/root
while [ -n "$__hermes_d" ] && ! builtin cd -- "$__hermes_d" 2>/dev/null; do
  case $__hermes_d in /*/*|[!/]*/*) __hermes_d=${__hermes_d%/*};; /?*) __hermes_d=/;; *) __hermes_d=;; esac
done
[ -n "$__hermes_d" ] || builtin cd -- "$HOME" 2>/dev/null || builtin cd / || exit 126
printf '\n__HERMES''_CWDFB_3b3fa2d9bb9a__%s__HERMES''_CWDFB_3b3fa2d9bb9a__\n' "$(pwd -P)"; }
eval 'echo hi; id -u; pwd

__hermes_rc=$? __hermes_ps=("${PIPESTATUS[@]}"); (exit $__hermes_rc) && :'
__hermes_ec=$?
umask 077
__hermes_snap_tmp=$(mktemp /tmp/hermes-snap-3b3fa2d9bb9a.sh.tmp.XXXXXXXXXX) && { { ( unset ${!HERMES_SESSION_*} ${!HERMES_CRON_AUTO_DELIVER_*} AI_AGENT HERMES_AGENT HERMES_DELEGATED_CHILD_CONTEXT HERMES_CRON_SESSION ${!HERMES_RPC_*} HERMES_KERNEL_DIR HERMES_UI_SESSION_ID 2>/dev/null; builtin export -n SHELLOPTS BASHOPTS 2>/dev/null; export -p; ) || true; } >| "$__hermes_snap_tmp" && mv -f "$__hermes_snap_tmp" /tmp/hermes-snap-3b3fa2d9bb9a.sh; } 2>/dev/null || rm -f "$__hermes_snap_tmp" 2>/dev/null || true
printf '\n__HERMES''_PIPE_3b3fa2d9bb9a__%s__HERMES''_PIPE_3b3fa2d9bb9a__\n' "${__hermes_ps[*]-}"
printf '\n__HERMES''_CWD_3b3fa2d9bb9a__%s__HERMES''_CWD_3b3fa2d9bb9a__\n' "$(pwd -P)"
exit $__hermes_ec
```

Answer: `{"output": "hi\n0\n/root\n\n__HERMES_PIPE_3b3fa2d9bb9a__0__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/root__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}`

Rules:
* `cd` fallback: `terminal` walks up to the nearest existing parent and reports it with a `__HERMES_CWDFB_` marker line; the file tools use `builtin cd -- <cwd> || exit 126`.
* `exit N` inside a user command ends the script before the markers are printed. That is normal (captured: `{"output":"bar\n/tmp\n","exit_code":3}`).
* Commands containing a heredoc use a plain `eval '<cmd>'` without the `PIPESTATUS` capture.

### 9.4 `write_file` (3 execs)

1. Probe, PAYLOAD:

```bash
if [ -f '/root/proj/a.py' ]; then head -c 3 '/root/proj/a.py' 2>/dev/null | base64 2>/dev/null; echo __HERMES_WF_c5361372db327f071e22e66a55522e8a__; cat '/root/proj/a.py' 2>/dev/null; else echo __hermes_missing__; fi
```

2. Atomic write, content in `stdin`, PAYLOAD (`stdin` was `"def f():\n    return 1\n"`):

```bash
set -e; d='/root/proj'; t='/root/proj/a.py'; if [ -L "$t" ]; then rt="$(readlink -f "$t" 2>/dev/null || realpath "$t" 2>/dev/null || true)"; [ -n "$rt" ] && { t="$rt"; d="$(dirname "$t")"; }; fi; mkdir -p "$d"; tmp="$(mktemp -p "$d" '.hermes-tmp.XXXXXX' 2>/dev/null || mktemp "$d/.hermes-tmp.$$.XXXXXX" 2>/dev/null || { tmp="$d/.hermes-tmp.$$"; : > "$tmp" && echo "$tmp"; })"; [ -n "$tmp" ] || { echo "atomic write: could not create temp file" >&2; exit 1; }; trap 'rm -f \"$tmp\"' EXIT; if [ -e "$t" ]; then m="$(stat -c%a "$t" 2>/dev/null || stat -f%Lp "$t" 2>/dev/null || true)"; [ -n "$m" ] && chmod "$m" "$tmp" 2>/dev/null || true; fi; cat > "$tmp"; if [ ! -e "$t" ]; then chmod "=rw" "$tmp" 2>/dev/null || true; fi; mv -f "$tmp" "$t"; trap - EXIT
```

3. Verify, PAYLOAD:

```bash
sha256sum '/root/proj/a.py' 2>/dev/null
```

Python, JSON and YAML are syntax-checked on the server first (an invalid `.json` was refused before any exec). For some extensions a check like `command -v node >/dev/null 2>&1 && echo 'yes'` follows.

### 9.5 `read_file` (1 exec; 3 when the file is missing)

PAYLOAD:

```bash
if [ -f '/root/proj/a.py' ]; then wc -c < '/root/proj/a.py' 2>/dev/null; echo __HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__; head -c 1000 '/root/proj/a.py' 2>/dev/null | base64 2>/dev/null; __hs=$?; echo __HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__; sed -n '1,2000p' '/root/proj/a.py' 2>/dev/null | cut -b1-8001 2>/dev/null; __hr=$?; echo __HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__; wc -l < '/root/proj/a.py' 2>/dev/null; echo __HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__; tail -c 1 '/root/proj/a.py' 2>/dev/null | wc -l; echo __HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__; echo "$__hs $__hr"; elif [ -e '/root/proj/a.py' ] || [ -L '/root/proj/a.py' ]; then echo __hermes_not_regular__; else echo __hermes_missing__; fi
```

Answer: `{"output": "22\n__HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__\nZGVmIGYoKToKICAgIHJldHVybiAxCg==\n__HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__\ndef f():\n    return 1\n__HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__\n2\n__HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__\n1\n__HERMES_RF_1b21944f32d58b8d47fe4573fae8c0d8__\n0 0\n\n__HERMES_PIPE_3b3fa2d9bb9a__0__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/tmp__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}`

Missing file: output `__hermes_missing__`, then `ls -1 -- '<dir>' 2>/dev/null` and the same with `| head -50` to suggest names. Binary extensions (`.png`, `.dat`, ...) are refused by the server without any exec.

### 9.6 `patch`

Replace mode is 5 execs: read all bytes, probe, write, verify, re-read. The read, PAYLOAD:

```bash
{ set +x; } 2>/dev/null; echo __HERMES_RB_62c3190e7e9ba0a843bcdddca0445ed8__; { head -c 524288 | base64; } < '/root/proj/a.py'; __hb=$?; echo __HERMES_RB_62c3190e7e9ba0a843bcdddca0445ed8__; wc -c < '/root/proj/a.py'; echo __HERMES_RB_62c3190e7e9ba0a843bcdddca0445ed8__; echo $__hb
```

Files over 512 KiB are continued in chunks, PAYLOAD (then `sha256sum` or `shasum -a 256` over the whole file):

```bash
echo __HERMES_FETCH_5298ee0ccbb2__; tail -c +524289 < /root/p2/big.txt | head -c 524288 | base64; echo __HERMES_FETCH_5298ee0ccbb2__
```

One chunk is up to 699,052 base64 characters plus line breaks (about 708 KB), so the output cap must be above about 750 KB. With a smaller cap every file whose base64 form (4/3 of its size) exceeds the cap cannot be patched: FlutterClaw's current 64 KiB cap would stop at files of about 48 KB. Use 1 MiB like Desktop. With a 256 KiB cap Hermes refused the patch safely (`tests/gateway/test_user_device_bridge.py`).

V4A mode (`mode:"patch"`) first reads every touched file, then applies. Delete, captured with python3 present, PAYLOAD:

```bash
python3 -c "import base64; exec(base64.b64decode('aW1wb3J0IHNodXRpbCwgcGF0aGxpYiwgc3lzCnAgPSBwYXRobGliLlBhdGgoIi9yb290L3AyL2RlbC50eHQiKQpyZWN1cnNpdmUgPSBGYWxzZQp0cnk6CiAgICBpZiBwLmlzX2RpcigpIGFuZCBub3QgcC5pc19zeW1saW5rKCk6CiAgICAgICAgaWYgcmVjdXJzaXZlOgogICAgICAgICAgICBzaHV0aWwucm10cmVlKHApCiAgICAgICAgZWxzZToKICAgICAgICAgICAgcHJpbnQoJ2lzIGEgZGlyZWN0b3J5OiAnICsgc3RyKHApLCBmaWxlPXN5cy5zdGRlcnIpOyBzeXMuZXhpdCgyKQogICAgZWxzZToKICAgICAgICBwLnVubGluaygpCmV4Y2VwdCBGaWxlTm90Rm91bmRFcnJvcjoKICAgIHBhc3MKZXhjZXB0IEV4Y2VwdGlvbiBhcyBleGM6CiAgICBwcmludChzdHIoZXhjKSwgZmlsZT1zeXMuc3RkZXJyKTsgc3lzLmV4aXQoMSkK').decode())"
```

Without `python3` it retries with `python` and then fails with `Failed to delete ...: python: command not found`, **after earlier hunks were already applied** (MEASURED).

### 9.7 `search_files`

Every search starts with `test -e '<path>' && echo exists || echo not_found` and (once per environment) `command -v rg 2>/dev/null`.

Content, with ripgrep, PAYLOAD (`timeout_s` 60):

```bash
set -o pipefail; '/usr/bin/rg' --line-number --no-heading --with-filename --max-columns 2000 --max-columns-preview -e 'foo' -- '/root/p2' | head -n 51
```

followed by a completeness probe, PAYLOAD (`timeout_s` 30, shortened here to the first 600 characters; the remainder is more `--glob '!...'` arguments):

```bash
set -o pipefail; '/usr/bin/rg' --hidden --no-ignore --count --with-filename  --glob '!.Trash/**' --glob '!**/.Trash/**' --glob '!.archive/**' --glob '!**/.archive/**' --glob '!.backups/**' --glob '!**/.backups/**' --glob '!.cache/**' --glob '!**/.cache/**' --glob '!.git/**' --glob '!**/.git/**' --glob '!.gradle/**' --glob '!**/.gradle/**' --glob '!.hg/**' --glob '!**/.hg/**' --glob '!.m2/**' --glob '!**/.m2/**' --glob '!.mypy_cache/**' --glob '!**/.mypy_cache/**' --glob '!.next/**' --glob '!**/.next/**' --glob '!.nox/**' --glob '!**/.nox/**' --glob '!.npm/**' --glob '!**/.npm/**' --glob '!.nug ...
```

Files only, PAYLOAD:

```bash
set -o pipefail; '/usr/bin/rg' --line-number --no-heading --with-filename -l -e 'foo' -- '/root/p2' | head -n 51 | while IFS= read -r row || [ -n "$row" ]; do printf '%s%s\n' '@hermes-file@ ' "$row"; done
```

File names, PAYLOAD (then a `find` for matching directories):

```bash
set -o pipefail; '/usr/bin/rg' --files -g '*.txt' -- '/root/p2' | head -n 51
```

```bash
find -H '/root/p2' -mindepth 1 \( -type d -name '.*' ! -path '/root/p2' \) -prune -o -type d ! -name '.*' -name '*.txt' -printf '%T@ %p\n' 2>/dev/null | sort -rn
```

Order `modified` uses `rg --version` then `rg --files --sortr=modified`.

Without ripgrep: `command -v grep >/dev/null 2>&1 && echo 'yes'`, then PAYLOAD:

```bash
set -o pipefail; grep -rnHE --exclude-dir='.*' -e 'return' -- '/root/proj' | head -n 51 | cut -c1-2000
```

On busybox this answers `"grep: unrecognized option: exclude-dir=.*\nBusyBox v1.37.0 (2025-01-17 18:12:01 UTC) multi-call binary.\n\nUsage: grep [-HhnlLoqvsrRiwFE] [-m N] [-A|B|C N] { PATTERN | -e PATTERN... | -f FILE... } [FILE]...\n\nSearch for PATT"...`

File names without ripgrep, PAYLOAD:

```bash
set -o pipefail; find -H '/root' \( -type d -name '.*' ! -path '/root' \) -prune -o \( -type f -o \( -type d ! -path '/root' \) \) ! -name '.*' -name '*.py' -print | head -n 51
```

### 9.8 Background processes (`terminal(background=true)`; `terminal_backends/process_registry.py:877-900, 1010-1030`)

Launch, `timeout_s` 10, PAYLOAD:

```bash
mkdir -p /tmp && { set -m; ( nohup bash -lc 'for i in 1 2 3; do echo tick $i; sleep 1; done; sleep 60' > /tmp/hermes_bg_proc_e42c0bd10104.log 2>&1; rc=$?; printf '%s\n' "$rc" > /tmp/hermes_bg_proc_e42c0bd10104.exit ) </dev/null >/dev/null 2>&1 & echo $! > /tmp/hermes_bg_proc_e42c0bd10104.pid && cat /tmp/hermes_bg_proc_e42c0bd10104.pid; }
```

Answer: `{"output": "7202\n\n__HERMES_PIPE_3b3fa2d9bb9a__0__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/tmp__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}` (the pid).

**The launching exec must be answered in well under 10 s, while the job keeps running.** The job redirects its own stdio away, so nothing holds the exec's pipes; the shell exits immediately. Desktop answers 250 ms after the shell exits (`DEVICE_EXEC_DRAIN_MS`).

Poll, every ~2 s for as long as the job runs, `timeout_s` 10, PAYLOAD:

```bash
if kill -0 "$(cat /tmp/hermes_bg_proc_e42c0bd10104.pid 2>/dev/null)" 2>/dev/null; then T=run; else T="exit:$(cat /tmp/hermes_bg_proc_e42c0bd10104.exit 2>/dev/null | tr -dc '0-9')"; fi; O=0; S=$({ wc -c < /tmp/hermes_bg_proc_e42c0bd10104.log; } 2>/dev/null | tr -dc '0-9'); S=${S:-0}; if [ "$S" -lt "$O" ]; then O=0; fi; case "$T" in exit:*) ;; *) N=0; P=$S; while [ "$P" -gt "$O" ] && [ "$N" -lt 3 ]; do B=$(tail -c +$P /tmp/hermes_bg_proc_e42c0bd10104.log 2>/dev/null | head -c 1 | od -An -to1 | tr -dc '0-9'); case "$B" in 2[0-7][0-7]) P=$((P-1)); N=$((N+1));; *) break;; esac; done; if [ "$N" -gt 0 ] || [ "$P" -eq "$S" ]; then B=$(tail -c +$P /tmp/hermes_bg_proc_e42c0bd10104.log 2>/dev/null | head -c 1 | od -An -to1 | tr -dc '0-9'); case "$B" in 3[0-3][0-7]) L=2;; 3[4-5][0-7]) L=3;; 3[6-7][0-7]) L=4;; *) L=1;; esac; if [ "$L" -gt $((N+1)) ]; then S=$((P-1)); fi; fi; esac; echo "$S $O $T"; if [ "$S" -gt "$O" ]; then tail -c +$((O+1)) /tmp/hermes_bg_proc_e42c0bd10104.log 2>/dev/null | head -c $((S-O)); fi
```

Answers: `{"output": "21 0 run\ntick 1\ntick 2\ntick 3\n\n__HERMES_PIPE_3b3fa2d9bb9a__0 0__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}` then `{"output": "21 21 run\n\n__HERMES_PIPE_3b3fa2d9bb9a__1__HERMES_PIPE_3b3fa2d9bb9a__\n\n__HERMES_CWD_3b3fa2d9bb9a__/__HERMES_CWD_3b3fa2d9bb9a__\n", "exit_code": 0, "truncated": false}`. First line is `<log size> <offset> run|exit:<code>`, then the new bytes.

Kill, `timeout_s` 5, PAYLOAD:

```bash
kill -- -7202 2>/dev/null || kill 7202 2>/dev/null
```

* Refused or unanswered polls are not an exit. After 120 s without contact the process is reported lost (`terminal_backends/process_registry_env_log.py:103`).
* There is no stdin to a background process and no PTY through this backend.
* Energy: one background job costs 30 execs per minute. On a phone each is a PRoot start (or a WASM VM round trip). Nothing in the protocol lets the client slow this down. Show running jobs in the app with a Stop button and end them when the user turns the device off.

### 9.9 File fetch (used by `computer_use` screenshots and patching)

`[ -f F ] && wc -c < F`, then the chunk script of 9.6, then the checksum. A `MEDIA:<path>` in the agent's reply is **not** fetched from the user's device: `gateway/media_fetch.py:87-97` only looks at the agent's own remote terminal backend. **There is no supported way for the model to pull a binary file (a photo) through `device="user"`** apart from printing base64 into a terminal result, which is limited to 100,000 characters. See section 18.4.

---

## 10. Alpine/busybox compatibility and required binaries

### 10.1 Results (MEASURED, Hermes' real scripts)

| Capability | busybox `ash` as the shell | busybox + `bash` | + `ripgrep` | full GNU set + `python3` |
|---|---|---|---|---|
| bootstrap, terminal, cwd/env persistence | **FAIL** (`builtin: not found`, exit 126; `bad substitution`) | PASS | PASS | PASS |
| write_file (new, overwrite, symlink, mode kept, UTF-8) | FAIL | PASS | PASS | PASS |
| read_file (paging, long lines, missing, directory) | FAIL | PASS | PASS | PASS |
| patch replace (CRLF, 880 KB file) | FAIL | PASS | PASS | PASS |
| patch V4A update/add | FAIL | PASS | PASS | PASS |
| patch V4A **Delete File** | FAIL | **FAIL** (no python3) | **FAIL** | PASS |
| search content | FAIL | **FAIL** (busybox grep has no `--exclude-dir`; the model even receives a bogus match made of the usage text) | PASS | PASS |
| search files, default order | FAIL | PASS | PASS | PASS |
| search files, order `modified` | FAIL | **FAIL** (no `find -printf`) | PASS | PASS |
| background start, poll, kill; timeout | FAIL | PASS | PASS | PASS |
| `sudo ...` | n/a | exit 127, harmless | same | same |

### 10.2 What to install

Minimum: `apk add bash ripgrep` (about 13 MiB total rootfs on x86_64). Add `python3` (about 22 MiB) for V4A delete and because agents routinely run Python. Useful: `git`, `curl`, `jq`, `file`, `openssh-client-default`, `procps-ng`, `coreutils`, `findutils`, `grep`. The full set measured 75 MiB.

Installed sizes measured on x86_64: bash 1.2 MiB, ripgrep 3.3 MiB, coreutils 1 MiB, git 6.5 MiB, python3 22 MiB.

All three exist in Alpine 3.21 for aarch64, armv7 and riscv64 (repository index checked 2026-12-26: `bash-5.2.37-r0`, `python3-3.12.16-r0` in main, `ripgrep-14.1.1-r0` in community).

Ship these preinstalled in the rootfs archive instead of running `apk add` on first use: the first `device="user"` call must work offline and within 30 s (bootstrap timeout). Rebuild with a pinned SHA-256 per ABI.

If size matters more than completeness, a tiny `python3` shim that only accepts `-c "import base64; exec(base64.b64decode('...').decode())"` would be brittle; prefer the real package.

### 10.3 Binaries the scripts call

`bash` (4 or later features used: `${!PREFIX*}`, `PIPESTATUS`, `declare -F`), `awk grep mktemp mv rm mkdir chmod chown cat head tail cut sed wc tr od base64 sha256sum` (or `shasum`) `stat readlink realpath test printf ls find sort nohup sleep kill seq touch`, optional `rg`, `python3`, `node` (lint probe only), `cua-driver`, `hermes`. All but the optional ones exist in busybox 1.37. `setsid`, `file` and `perl` are not required.

---

## 11. PRoot and WASM: what the executor must do

### 11.1 PRoot does not exit while a background job lives (MEASURED)

PRoot's event loop runs until `waitpid` reports no children (`src/tracee/event.c`, around lines 625-690), so it stays until **all** tracees exit, and it sets `PTRACE_O_EXITKILL` (257-277), so killing PRoot kills everything it traces.

* A `nohup sleep 6 &` launch: the shell finished at once, PRoot exited after 6.04 s.
* SIGKILL of the PRoot process: its background job died with it.

So today's `process.waitFor()` in `SandboxHandler.kt:281` would block on every background launch until the job ends, hit the 10 s timeout, call `destroyForcibly()`, and kill the job. **Every `terminal(background=true)` would fail.**

Working approach (the whole scenario set passed under PRoot with it):

```
proot -0 -r <rootfs> -b /dev -b /proc -b /sys -w /root \
  /bin/sh -c '__n=<nonce>; exec 3>&2; "$@" 2>&1 3>&-; printf "%s %s\n" "$__n" "$?" >&3' _ \
  /bin/bash -c '<command>'
```

* Process stdout = merged command output. Process stderr = status channel: read lines until one starts with `<nonce> `; the number after it is the exit code. PRoot's own warnings also arrive there; ignore them.
* On the status line: keep reading stdout for up to 250 ms, then answer. Do **not** wait for the PRoot process, and do not kill it: it is now the supervisor of any background job. Close the parent's stdin end after writing `stdin`.
* Reap it on a waiter thread when it finally exits.
* Timeout or cancel: SIGKILL the PRoot process. EXITKILL takes the whole tree. Then answer 124 or 130.
* Device turned Off, or the user presses Stop: kill all PRoot processes for that agent, including those that only supervise background jobs. (Desktop leaves background jobs running after Off; on a phone that would mean invisible battery use, so diverge and tell the user.)
* If PRoot dies without a status line (crash, `SIGKILL` by the system's phantom process limit): answer a result with exit 1 and the tail, not an error.
* Keep `/bin/sh` for the outer shell (busybox starts faster) and bash for the script.

Process ids are host pids, and a second PRoot instance can signal a first one's processes, so Hermes' `kill -0` and `kill -- -<pid>` work across execs (MEASURED).

Latency on this x86_64 machine: PRoot start 7-10 ms; median exec 68 ms under PRoot against 17 ms in a chroot; `write_file` 0.36 s against 0.11 s. Expect several times more on a phone; measure.

Android specifics to handle:
* Android 12+ kills "phantom" child processes beyond 32 per device by default, and processes of apps in the background. Run execs only while a foreground service is active, cap concurrent execs (suggest 8), and surface a killed job as such.
* `PROOT_LOADER` must stay in `nativeLibraryDir` (execute permission), as today.
* 16 KB page size and arm64-only ABIs: the shipped `libproot.so` must be rebuilt accordingly; its version and EXITKILL behaviour were not checked here.

### 11.2 iOS (TinyEMU/WASM)

One VM with one serial console cannot satisfy section 6: a poll during a foreground command would block, stdin and output would mix with the console, and invalid UTF-8 would be dropped. Needed:

1. A small agent process inside the guest, started at boot (a static binary, or a Python script since the image already has python3), speaking a length-prefixed protocol over a dedicated channel (virtio-console port, or a virtio-9p request/response directory if only that is available). Messages: `start {id, script(base64), login, stdin(base64), cwd, timeout}`, `kill {id}`, `result {id, output(base64), code, truncated}`.
2. The agent forks each script with `setsid`, enforces timeout and cancel with `kill(-pgid, SIGKILL)`, merges stdout and stderr, keeps the last 1 MiB, applies the 250 ms drain. No PRoot problem here: real processes, real init.
3. The guest needs `ripgrep` added to `scripts/ios-sandbox/Dockerfile` (bash, python3, git, curl, jq, file are present). It exists for that architecture (`ripgrep-14.1.1-r0` in Alpine 3.21 community/riscv64; checked in the repository index on 2026-12-26).
4. Boot takes up to 120 s in today's code against a 30 s bootstrap timeout: declare the device only when the VM is ready, or answer `device.authorize` only after boot (it has 600 s).
5. iOS suspends the app shortly after it leaves the foreground, and the socket closes. The route then reads "not connected". Declare the phone as a device on iOS only as a foreground feature, and say so in the UI. Default off.

---

## 12. Gap list against FlutterClaw today

| # | Requirement | Android now (`android/app/src/main/kotlin/ai/flutterclaw/flutterclaw/SandboxHandler.kt`) | iOS now (`ios/Runner/WasmSandboxHandler.swift`) |
|---|---|---|---|
| 1 | bash | `/bin/sh -c` (`:263, 357, 445`); rootfs has no bash | bash in the image |
| 2 | ripgrep / python3 | not installed | python3 yes, ripgrep no |
| 3 | output cap 1 MiB, tail kept | 65,536 bytes (`:53`) | 65,536 bytes (`:609`) |
| 4 | merged stdout+stderr in order | two separate buffers (`:278-279`) | console mix |
| 5 | stdin for each exec, then EOF | none on `sandbox_exec` | none |
| 6 | concurrent execs | possible | one shell, serial |
| 7 | cancel one exec | `sandbox_kill` kills all | Ctrl+C or VM teardown |
| 8 | finish while a background job lives | blocked by `waitFor` (`:281, 400, 486`) | shell-level only |
| 9 | exit codes 124 / 130 | -1 on timeout | custom |
| 10 | trustworthy rootfs | **SHA-256 pins are empty** (`:47-51, 185-187`) so the download is not verified | checked separately |
| 11 | byte-exact output | string based | strips TinyEMU noise, drops invalid UTF-8 |
| 12 | login shell | none | persistent shell |

Implementation order: (a) rootfs with bash, ripgrep, python3 and real pins; (b) new native method `deviceExec(execId, script, login, stdin bytes, cwd, timeoutS)` returning bytes, and `deviceCancel(execId)`; (c) Dart `UserDeviceAuthority` (grants, settings, consent); (d) `UserDeviceBridge` on the JSON-RPC channel; (e) descriptor and declaration with key gating; (f) UI.

Suggested Dart surface:

```dart
abstract interface class DeviceExecutor {
  Future<DeviceExecResult> run(DeviceExecSpec spec); // completes with 124/130 on timeout/cancel, never throws after start
  Future<bool> cancel(String execId);
  Future<void> killAll({String? agentKey});
}
typedef DeviceExecResult = ({String output, int exitCode, bool truncated});
```

---

## 13. Reference behaviour of the Desktop client

(`apps/desktop/electron/user-device/{authority,executor,ipc,descriptor,settings}.ts`, `apps/shared/src/user-device.ts`)

* **Setting per agent**, keyed by JSON `["<connectionId>","<profile>"]`, values `on` / `off` / unset, stored with a UUID `deviceId` in `user-device.json`. No request `profile`: apply the strictest setting held for that machine.
* **First use**: `device.authorize` from an unset agent parks a consent card "Let <agent> use this computer?" (Allow / Don't allow). The answer is saved for that agent. Off answers at once `{denied:true, reason:"off"}`; undecided without a window answers `reason:"not allowed yet"`.
* **Grants**: 24 random bytes, base64url; always `scope:"session"`, 12 h (`GRANT_TTL_S`). Bound to (session, agent). Kept in memory only.
* **Checks on `device.exec`**, in order: device id (4404 "This window is a different device."), setting (4403), grant exists / not expired / same chat (4403: "Unknown grant: the user has not allowed this action.", "The grant has expired.", "The grant belongs to another chat."), `exec_id` not in use (4403), shell available (4500). Timeout clamped to 1..86400, default 180.
* `device.cancel` and `device.release` are honoured only from the same session and agent.
* Any setting change revokes that agent's grants; Off also kills its running foreground commands.
* **Environment scrubbing** before spawn: removes variables matching `TOKEN`, `SECRET`, `PASSWORD`, `PASSWD`, `CREDENTIAL`, `_KEY$`, and prefixes `HERMES_`, `npm_config_`, `npm_package_`, `pnpm_config_`, `ELECTRON_`. A phone should do better: build the environment from an allowlist.
* Never declares to a gateway running on the same machine (`client.ts:600-604`). For FlutterClaw: never declare to its own embedded gateway.
* `mode:"ask"` (a card per action with "Allow once" and "Allow for this chat") is legal in the contract although today's Desktop always sends `always`.

Recommended for FlutterClaw: default off; per agent choice Off / Ask every time / Allow; Ask returns `once` or `session` grants; a persistent, visible indicator while a grant is live; a log of executed scripts (show the PAYLOAD, not the wrapper); a push or local notification when a card is waiting and the app is in the background.

---

## 14. `computer_use` with `device="user"`

Offered only when `computer_use:true`. It is not a device method: Hermes runs the `cua-driver` CLI through `device.exec` (`tools/computer_use/cua_backend_device.py`). Captured with a stub driver (MEASURED), one `capture(mode="vision", app="screen")` is 12 execs:

1. Start a daemon, PAYLOAD (`timeout_s` 60):

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver status --socket /tmp/hcua-bd16bdf990.sock >/dev/null 2>&1 || { nohup sh -c 'cua-driver serve --no-permissions-gate --permission-mode standard --socket /tmp/hcua-bd16bdf990.sock & d=$!; while kill -0 $d 2>/dev/null; do sleep 30; if [ ! -e /tmp/hcua-bd16bdf990.sock.alive ] || [ -n "$(find /tmp/hcua-bd16bdf990.sock.alive -mmin +10 2>/dev/null)" ]; then cua-driver stop --socket /tmp/hcua-bd16bdf990.sock >/dev/null 2>&1; kill $d 2>/dev/null; fi; done; rm -f /tmp/hcua-bd16bdf990.sock.alive' >/tmp/hcua-bd16bdf990.sock.log 2>&1 </dev/null & }
for _ in $(seq 1 60); do cua-driver status --socket /tmp/hcua-bd16bdf990.sock >/dev/null 2>&1 && exit 0; sleep 0.5; done
echo 'cua-driver did not start on this computer'; tail -5 /tmp/hcua-bd16bdf990.sock.log; exit 1
```

2. `cua-driver mcp --socket <sock>` with stdin (three JSON lines); it must answer `initialize` (id 1) and `tools/list` (id 2) as JSON lines on stdout:

```json
{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "hermes", "version": "1"}}}
{"jsonrpc": "2.0", "method": "notifications/initialized"}
{"jsonrpc": "2.0", "id": 2, "method": "tools/list"}
```

3. One exec per call, PAYLOAD, JSON on stdout:

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call start_session '{"session": "hermes-adc4c70edba8"}' --socket /tmp/hcua-bd16bdf990.sock
```

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call set_config '{"max_image_dimension": 1456, "session": "hermes-adc4c70edba8"}' --socket /tmp/hcua-bd16bdf990.sock
```

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call set_agent_cursor_enabled '{"enabled": false, "cursor_id": "hermes-adc4c70edba8", "session": "hermes-adc4c70edba8"}' --socket /tmp/hcua-bd16bdf990.sock
```

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call get_config '{"session": "hermes-adc4c70edba8"}' --socket /tmp/hcua-bd16bdf990.sock
```

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call set_config '{"key": "capture_scope", "value": "desktop", "session": "hermes-adc4c70edba8"}' --socket /tmp/hcua-bd16bdf990.sock
```

```bash
touch /tmp/hcua-bd16bdf990.sock.alive; cua-driver call get_desktop_state '{"session": "hermes-adc4c70edba8", "screenshot_out_file": "/tmp/hermes-cua-shot-c4757eaeec6a.png"}' --socket /tmp/hcua-bd16bdf990.sock
```

4. Size, chunked base64 fetch (max 32 MiB) and `rm -f` of the screenshot.

Further driver tools used by the action set: `get_window_state`, `list_apps`, `list_windows`, `end_session`, click variants, `drag`, `scroll`, `type_text`, `hotkey`, `press_key`, `set_value`, `move_cursor`, `mouse_button_down/up`, `mouse_drag`, `bring_to_front`, `run_steps`, `get_cursor_position`, `get_displays`, `get_screen_size`.

A phone could ship a `cua-driver`-compatible shim backed by an Android AccessibilityService. The model prompt, element model (pid, window id) and actions are desktop shaped, every step costs several execs, and Google Play restricts accessibility use to declared purposes. Declare `computer_use:false`; if UI automation is wanted, expose it as phone-specific commands (section 18).

---

## 15. `hermes connector-transfer`

For connector attachments Hermes sends one `device.exec` with `command:"hermes connector-transfer"`, `login:true`, `cwd` set, and `stdin` = JSON `{"operation":"scan"|"upload"|"pull","path":...,"mode":...,"files"|"uploads":[...]}`; `timeout_s` 900 for scan, 3600 for upload and pull (`tools/user_device/transfer.py:35-37`). The answer is the last stdout line `{"hermes_transfer_gzip":"<base64 of gzip JSON>"}`, at most 900 KiB. Exit 127 means "helper not installed" and is reported cleanly; 126 means the directory is missing. A phone without a `hermes` executable needs no work. This is the only place the server uses the `cwd` parameter.

---

## 16. Official phone surface: the `hermes-mobile-app-connector` plugin

Source read: NousResearch/hermes-official-plugins at `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060`, plugin version 2.0.4, the commit pinned by `plugin-catalog/hermes-mobile-app-connector.yaml` (`tier: official`, `default: true`, installed by default on Hermes 0.23.6 and newer). File names in this section are relative to that plugin. The examples were produced by running the plugin's own FastAPI router (MEASURED).

This is how the official Hermes Mobile apps offer Calendar, Reminders, Health, Contacts, location, alarms and timers to the agent. **Any phone app that holds a dashboard/webapp login of the user's own gateway can implement it, with no change on the server.** It is a pull queue over HTTP: the agent's tool call puts a request in the profile's queue; the phone claims it, executes it natively, and posts the result. It works from every chat surface (Telegram, cron, Desktop), unlike the bridge.

### 16.1 Endpoints

Prefix `/api/plugins/hermes-mobile-app-connector`, on the same HTTP origin and with the same authentication as the rest of the dashboard/webapp API (cookie or bearer session of the logged-in owner). `?profile=<name>` selects the agent; each profile has its own queue, so register with each one the user enabled.

| Call | Body / header | Answer |
|---|---|---|
| `GET /setup` | | `{"protocol_version":2,"plugin_version":"2.0.4","state":"ready","profiles":["default"]}`. 404 means not installed. |
| `PUT /devices/{device_id}` | registration, 16.2 | `{"status":"registered"}` |
| `POST /devices/{device_id}/pending` | header `X-Hermes-Mobile-Device-Token` | `{"requests":[...]}`: claims up to 4 under a 35 s lease each |
| `POST /devices/{device_id}/results/{request_id}` | same header; `{"lease","result"}` | the updated request record |
| `GET /requests/{request_id}` | | request record |
| `GET /pair`, `POST /pair {relay_url, install_key?}`, `DELETE /pair` | | push relay pairing, 16.6 |
| `GET /sessions/silent` | | sessions muted for push |

Errors are `{"detail":...}`: 400 invalid profile or pairing input; 401 `Device pairing token required` (header missing or shorter than 32); 403 `Device is not paired` (unknown device or wrong token); 404 profile; 409 refused (`Unknown permission`, expired, revoked, other lease); 415 non-JSON pair body; 422 schema; 503 storage busy, retry.

### 16.2 Registration

```json
{"name":"Pixel 10",
 "grants":["calendar.read","calendar.write","contacts.read","location.read","alarms.manage"],
 "token":"<random, 32 to 128 characters, kept in Keystore/Keychain>",
 "scope":{"calendar_ids":["1"],"calendars":[{"id":"1","title":"Personal","writable":true}],
          "health_metrics":[],"health_write_metrics":[],"contact_fields":["phone","email"]},
 "features":["reminders.update","reminders.query"]}
```

* `device_id` 1-128 characters (use the same id as the bridge). `name` 1-128. The server stores only a SHA-256 of `token`.
* `grants` max 16, from exactly: `calendar.read`, `calendar.write`, `reminders.read`, `reminders.write`, `health.read`, `health.write`, `location.read`, `contacts.read`, `alarms.manage` (`device/bridge.py:23-31`). Anything else gives 409 `Unknown permission`. Note `alarms.manage`, not `alarms`.
* Grants without scope are dropped silently: calendar grants need `calendar_ids`; `health.read` needs `health_metrics`; `health.write` needs `health_write_metrics`; `contacts.read` needs `contact_fields` (subset of `phone`, `email`, `birthday`, `address`).
* `calendar_ids` max 128, each 1-256 characters; `calendars[].title` cut at 300.
* `health_write_metrics`: weight, body_fat, dietary_energy, protein, carbohydrates, fat, sugar, fiber, sodium, caffeine, water, mindful_minutes. `health_metrics` adds steps, walking_running_distance, cycling_distance, flights_climbed, active_energy, resting_energy, exercise_minutes, stand_minutes, heart_rate, resting_heart_rate, walking_heart_rate, heart_rate_variability, vo2_max, respiratory_rate, blood_oxygen, blood_pressure, blood_glucose, wrist_temperature, lean_body_mass, body_mass_index, height, sleep, workouts.
* `features` max 64; the server knows `reminders.update` and `reminders.query`.
* Registering again replaces everything. Removing a grant or changing a scope cancels queued requests that need it and deletes their cached results. To withdraw completely, register with `grants: []`; the tools then disappear from the agent (the check is cached for about 30 s).
* The tools are offered to the model only when at least one device has non-empty grants. With two devices sharing one grant the model must pass `device_id`.

### 16.3 Claiming and answering

```json
{"requests":[{"id":"f4af6279e0424118851e141a1f9bc10d","profile":"default","device_id":"phone-0a1b2c3d",
 "operation":"location.current","arguments":{},"status":"running","created_at":1798326702.74,"expires_at":1798327002.74,
 "result":null,"lease":"f82a212041684fdab255cd0c0a41a6fd"}]}
```

```json
{"lease":"f82a212041684fdab255cd0c0a41a6fd",
 "result":{"status":"succeeded","data":{"latitude":-34.6,"longitude":-58.4,"accuracy_m":12.0,"timestamp":"2026-12-26T23:20:00Z"},
           "observed_at":"2026-12-26T23:20:01Z"}}
```

* `result.status`: `succeeded`, `unavailable` (the OS or permission prevents it now), `failed`; plus `data` (free-form object, **not schema-checked by the server**) or `error` (text). Whole result max 128,000 bytes as compact JSON.
* Same lease and same result posted again: 200, no effect. Another lease: 409.
* The lease lasts 35 s. If the phone does not answer in time the request can be claimed again, **including writes**. So persist "request id executed, result" before posting and, on a second claim of the same id, post the saved result instead of acting again.
* Requests expire 300 s after creation; a claimed one not before its lease ends. States: pending, running, succeeded, unavailable, failed, expired, cancelled. At most 32 open requests per profile. Records are kept 24 h.
* The phone's own current settings are authoritative: re-check grant, OS permission and scope when executing.

### 16.4 Operations (`device/bridge.py:23-31, 285-395, 405-470`; tool schemas in `device/__init__.py`)

| Operation (grant) | Arguments | What the tool description promises in `data` |
|---|---|---|
| `calendar.events` (calendar.read) | `start`, `end` ISO with zone, range up to 31 days; `calendar_ids?` | events from shared calendars |
| `calendar.create` (calendar.write) W | `title`, `start`, `end`; `notes?`, `calendar_id?` (default: the shared default or only writable calendar) | id of the event |
| `reminders.list` (reminders.read) | `status?` incomplete/completed/all; `due_start?`, `due_end?`, `completed_start?`, `completed_end?`, `include_undated?`, `list_ids?` max 50, `query?` max 200, `limit?` 1-100 default 50, `offset?` | `reminders` with id, title, list, list_id, notes, priority, due or due_date + all_day; `lists` (id, title, writable, default); total; next_offset |
| `reminders.create` (reminders.write) W | `title` max 1000; one of `due`/`due_date`; `notes?` max 4000; `list_id?` or `list?`; `priority?` none/low/medium/high | id |
| `reminders.update` (reminders.write) W | `id` plus at least one of title, notes, due, due_date, clear_due:true, list_id, list, priority, completed | |
| `reminders.complete` (reminders.write) W | `id` | |
| `health.summary` (health.read) | `start`, `end`; `metrics?`; `interval?` hour/day/week/month | buckets, metrics.<name> with unit, total or average/min/max/latest, series; null for no data |
| `health.log` (health.write) W | `entries` 1-20 of `{metric, value}`; `date?`; `food?` | |
| `location.current` (location.read) | none | position with timestamp and accuracy |
| `contacts.search` (contacts.read) | `query` max 200; `limit?` 1-10 default 5; `fields?` | `contacts` (matches only) |
| `alarms.list` (alarms.manage) | none | alarms and timers this app set |
| `alarms.create` (alarms.manage) W | `at` ISO, or `time` HH:MM with `weekdays?`; `label?` max 100 | id |
| `timers.start` (alarms.manage) W | `duration_seconds` 1-86400; `label?` | id |
| `alarms.cancel` (alarms.manage) W | `id` | |

W = write. The model supplies an `idempotency_key`, checked by the server and not sent to the phone. Arguments total max 16,000 bytes. Units for `health.log`: water mL, caffeine and sodium mg, dietary_energy kcal, macronutrients g, weight kg, body_fat percent, mindful_minutes minutes.

Android mapping: Calendar Provider; Health Connect; ContactsContract; Fused or platform location; AlarmManager exact alarms owned by the app. There is no system Reminders store on Android: do not grant reminders there, or back them with an app-owned list if the product wants one (then declare it honestly in the UI). iOS mapping: EventKit, HealthKit, Contacts, CoreLocation, AlarmKit.

### 16.5 Latency and energy

The tool waits at most 20 s, then returns a pending record; the model may call `mobile_request_result` later, and with push configured one follow-up reply is scheduled when data arrives.

Without a relay nothing wakes the phone. Efficient triggers, in this order:
1. While a chat is open and the socket is live, the gateway sends event `tool.start` with the tool's name (`tui_gateway/contracts/events.py:483`). If it starts with `mobile_`, call `pending` at once. No polling needed. (Derived from the two contracts; not tried end to end.)
2. On app foreground, on socket reconnect, and after answering a request, call `pending` once.
3. Push wake (16.6) when the app is in the background.
4. Do not poll on a timer in the background.

### 16.6 Push relay

`POST /pair {relay_url}` makes the plugin mint an install key and returns `{install_key, install_id (hex SHA-256 of the key), preview_key (base64, 32 bytes), relay_url, source, notifications_ready}`. `relay_url` must be https (http only for localhost).

The gateway then calls the relay with `Authorization: Bearer <install_key>`:
* `POST {relay}/devices/{device_id}/wake` with body `{}`: the relay must send a silent push (APNs background, FCM data message) to that device.
* `POST {relay}/notify`: a notification whose real text is encrypted in `hermes.sealed = {"v":1,"data": base64(nonce 12 bytes || AES-256-GCM ciphertext and tag)}`, additional data `"hermes-preview-v1:" + install_id`. Plaintext JSON: `title`, `subtitle`, `body` (max 600), `thread_id`, `hermes{profile, session_id, request_id, kind, ...}`, `issued_at`.

FlutterClaw needs its **own** relay, because APNs and FCM credentials belong to its own bundle id. It must not point at the official relay. The relay's client-facing registration protocol is not part of the plugin and is ours to define. A gateway profile has one relay pairing: pairing FlutterClaw replaces or conflicts with an existing pairing of the official app (operator-set values win; a different supplied key is a conflict). Ask before pairing.

---

## 17. Every other way a remote Hermes agent can use a phone

| Way | How | Pros | Cons | Verdict |
|---|---|---|---|---|
| **Device bridge** (sections 2-13) | Client declares over the chat socket | No server change; no open port; NAT friendly; works for any shell task and file | Local chats only; needs a live socket; model is told "Hermes Desktop app"; no binary transfer; 2 s polls | **P0** Android, foreground-only on iOS |
| **mobile_device plugin** (16) | HTTP queue | Official; all chat surfaces including cron; typed tools; asynchronous; per profile grants | Fixed set of operations; needs a dashboard login; background needs a relay | **P0** |
| **MCP server on the phone** | Host config `mcp_servers.<name>: {url, headers, transport, timeout 300, connect_timeout 60, keepalive_interval 180, trust: full or untrusted, tools:{include,exclude}, auth, ssl_verify}` (`apps/docs/content/en/reference/mcp-config-reference.md`) | Standard; custom typed tools; image results supported (image blocks are cached as media, `tools/mcp/handlers.py:617-646`); all surfaces; `trust: untrusted` asks for approval on every call; also usable by OpenClaw and others | The host must reach the phone: Tailscale or a tunnel; a listening server costs battery; iOS cannot listen in the background; user edits host config | **P1/P2** opt-in, Android, over Tailscale |
| **SSH machine** | `hermes machines add <label> [user@]host[:port] --description --key --port`; tools take `device="<id>"` when the entry has `agentExec:true` (`hermes_cli/machines_cmd.py:306-345`, `tools/user_device/machines.py:27-43`) | All five tools; every surface; no app protocol | sshd (dropbear) must run in PRoot and be reachable; key management; background limits; not on iOS; consent moves to the host | P2, documentation only |
| **Terminal backend = ssh to the phone** | `TERMINAL_ENV=ssh` | The agent's own machine is the phone; `MEDIA:` files are fetched | As above, and takes the agent's own machine away | Not recommended |
| **A2A peer** | Phone runs an agent card server (`/.well-known/agent-card.json`, port 9900); host uses `a2a_*` tools, off by default (`user-guide/messaging/a2a.md`) | FlutterClaw's own agent answers in natural language and applies its own policy | Needs reachability; second LLM; host setup | P2 |
| **Host-side plugin** (own platform adapter or tool plugin) | Python plugin on the host, the phone connects out to it | Any capability; reverse connection; can use `plugin.request` (`tui_gateway/contracts/server_requests.py:452-473`) to reach its own client half | User must install third-party host code; maintenance against Hermes releases | P2: only if official surfaces prove insufficient; offering upstream operations to `hermes-official-plugins` is better |
| **Platform channel** (phone as messaging platform) | `gateway/platforms/ADDING_A_PLATFORM.md` | Chat only | Gives no device capabilities; excluded from the bridge | No |
| **OpenClaw node role** | `node.invoke` capabilities on an OpenClaw gateway | Rich camera, location, SMS, notifications, screen commands | OpenClaw only; Hermes has no such role | Keep for OpenClaw compatibility; share the native handlers |

Hermes has **no "node" role**. "Being a Hermes node" means in practice: device bridge plus the mobile connector.

---

## 18. Recommended design for phone-native capabilities

### 18.1 One native capability layer, three front ends

Build one Dart/Kotlin/Swift service `PhoneCapabilities` (permission state, per-agent policy, consent, audit log, execution). Expose it through:
1. the `mobile_device` client (typed, official) for calendar, reminders, health, location, contacts, alarms;
2. a `phone` command inside the sandbox for everything else, reachable by a Hermes agent through `device.exec`;
3. the OpenClaw node command set, and later an MCP server.

Do not duplicate: `phone` may offer the first group too, for on-device agents, but the policy decision is made in the shared layer.

### 18.2 The `phone` CLI

A script at `/usr/local/bin/phone` in the rootfs. Text or JSON on stdout, errors on stderr, exit 0 success, 3 denied by the user, 4 unavailable, 2 usage. `phone help` lists only what is enabled now.

| Command | Android | iOS |
|---|---|---|
| `phone help`, `phone status [--json]` (battery, network, screen on, permissions) | yes | yes |
| `phone camera capture [--front] --out FILE.jpg` | yes, app must be visible or a camera foreground service active | foreground only |
| `phone clipboard get` / `set` | get only while the app has focus (Android 10+) | get shows the paste prompt |
| `phone notify --title T --text -` | yes | yes |
| `phone notifications list [--app ID]` | with notification listener access | not possible |
| `phone sms list` / `send` | only in builds that can hold the SMS permissions (Google Play restricts them) | compose sheet only |
| `phone share FILE`, `phone open URL` | yes | yes, foreground |
| `phone photos search --since ... --limit N --out DIR` | photo picker or media permission | limited library |
| `phone files pick --out DIR` | Storage Access Framework | document picker |
| `phone tts TEXT`, `phone torch on|off`, `phone volume N` | yes | partly |
| `phone ui dump|tap|swipe|type|screenshot` | AccessibilityService, separate explicit opt-in, never in the default build for Play without policy review | not possible |

### 18.3 How the shim reaches the app

Android under PRoot: the app listens on a UNIX socket in its private directory and binds that directory into the sandbox (`-b <files>/bridge:/run/phone`). MEASURED under PRoot with a listener outside: `curl --unix-socket /run/phone/b.sock http://phone/v1/location`, and with busybox alone `nc local:/tmp/b.sock`. So the shim can be a small shell script without extra packages.

Authorisation, because every process in the sandbox can open the socket:
* Read `SO_PEERCRED` on accept. The peer pid is the real process, and its parent chain leads to the PRoot process of one exec (MEASURED: chain `[nc, bash, proot]`). Map that to the exec id, hence to the agent and grant; reject anything not descending from a live exec or a tracked background job.
* **Do not** use an environment variable or a token file for this. The snapshot replaces per-exec variables with stale ones and stores them on disk (9.2).
* A `device.authorize` grant allows shell commands, not phone data. Apply a second policy per agent and capability (Off / Ask / Allow), and show the native consent card on first use. The shim blocks while the card is open, so remember the exec's `timeout_s` (default 180): after about 150 s return exit 4 with "waiting for the user; run again".
* On Android check that the kernel and SELinux policy allow the same app's children to connect to a filesystem socket in `filesDir`; keep the path below 108 bytes. Not tested here.

iOS: the guest agent of 11.2 forwards shim calls over the same channel (message `phone {exec id, argv, stdin}`).

How the model learns about it: the `shell` descriptor field ("run `phone help`"), plus a short `/root/README.md`. In FlutterClaw's own embedded agent, use normal tools instead.

### 18.4 Getting images and files to the remote agent

`read_file` refuses images and there is no device-to-agent binary fetch (9.9). Options:
1. **Best today**: the app attaches the photo to the chat as a normal user attachment through the gateway's ordinary attachment methods ("Send this photo to the agent"), started by the user or by `phone camera capture --attach` after consent.
2. MCP server on the phone returning an image block.
3. Small text results (OCR, barcode, location) computed on the phone and printed by the shim: cheap in tokens and private. Prefer these.
4. A camera operation in the official plugin, proposed upstream.

### 18.5 Security checklist

* Default off for every agent and connection. Never declare to the embedded gateway.
* The grant decision is made on the phone. Treat `profile` as a label from the authenticated gateway, not as proof about anything else.
* PRoot is **not** a security boundary: a process under it runs with the app's uid. With `-b /proc -b /dev -b /sys` it can still see the app's own files if it escapes path translation. Keep credentials in Keystore/Keychain with per-use keys, out of any file or environment the sandbox can read, and consider an isolated process or separate uid later.
* Remove the empty SHA-256 pins for the Alpine rootfs.
* Delete `<temp_dir>/hermes-*` when a chat's device access ends.
* Audit log on the phone: time, agent, tool, summary, exit code, and phone capability calls.

### 18.6 Energy checklist

* Hold the socket and a foreground service only while a device grant is live or a job runs; otherwise let the app sleep and rely on push.
* Start PRoot per exec, no idle shells. Stop the iOS VM after an idle period.
* Show background jobs; warn when one runs longer than, say, 15 minutes on battery (30 execs per minute, 9.8).
* No timer polling for the mobile connector (16.5).

---

## 19. Server side: accepting Hermes Desktop's device in FlutterClaw's own gateway

Useful only if FlutterClaw's embedded gateway should be a target for Hermes Desktop/TUI: a phone agent could then work on the user's computer. Priority P2.

* **Omitting `device_bridge` is safe**: Desktop then never sends the key (3.6). Do not advertise flags you do not implement.
* If implemented: accept the declaration with the validation of 3.3; bind on attach/submit; send `device.*` with string ids beginning `srq-`; include `profile`; wait 600 s for authorize and `timeout_s + 30` for exec; keep session grants for `expires_in_s`; on 4403 re-authorize once; release once grants; publish `request.cancel` on timeout.
* The client runs any bash script, so FlutterClaw's own scripts may be far simpler than Hermes' wrapper. On Windows the shell is Git Bash with paths like `/c/Users/...`.
* Add the `device` parameter to FlutterClaw's own `run_shell_command`, `read_file`, `write_file`, `edit_file` tools only while a device is connected.

---

## 20. Code versus docs disagreements

1. `apps/docs/content/en/user-guide/mobile.md:190-192` says Device Access integrations "are not currently enabled", while `user-guide/features/tools.md`, `reference/tools-reference.md:142-165` and the default-installed plugin document and ship them. The server side works (MEASURED). Whether the official app exposes them now could not be checked.
2. `gateway/session_hello.py` docstring says a malformed `client` part of `client.hello` is refused with 4001; the code answers `invalid_params`.
3. `mode: ask|always` in the contract suggests server behaviour; the server only treats `off` specially, and Desktop always sends `always`.
4. Contract comments speak of Electron as the authority; the checks are entirely client-side and any client can implement them.
5. `apps/shared` tests use `device_id: "dev-1"`, which the real server refuses (minimum 8 characters).
6. Plugin texts say "iPhone" although Android is supported.

---

## 21. Conformance test checklist

Unit (Dart): key gating table of 3.6; 4404 before declaration; 4403 for off, unknown, expired, foreign grant and duplicate exec id; once-grant survives several execs until release; `request.cancel` closes the card and drops the grant; concurrent execs answered out of order.

Executor (device or emulator), run the scripts of section 9 literally:
1. bootstrap then `cd /tmp && export FOO=bar` then `echo $FOO; pwd` gives `bar` and `/tmp`.
2. `exit 3` gives code 3 and no error.
3. stdin with 1 MB of UTF-8 reaches `cat` unchanged; stdin null gives immediate EOF.
4. 1.5 MB of output: last 1 MiB returned, `truncated:true`, no split UTF-8 crash.
5. background launch with `sleep 60` is answered in under 1 s; the job is alive 5 s later; poll shows `run`; kill works; poll shows `exit:`.
6. `sleep 30` with `timeout_s:2` answers 124 within 3 s with no process left; cancel answers 130.
7. poll during a 60 s foreground command is answered within 2 s.
8. 880 KB file patch round trip: checksums match.
9. search with ripgrep: content, files, count, `modified`.
10. V4A delete.

End to end: run hermes-agent on a computer, connect FlutterClaw, create a chat with `source:"gui"`, and ask for one call of each tool with `device="user"`. `tests/gateway/test_user_device_bridge.py::_DesktopDevice` in hermes-agent is a ready reference client. The capture harness used for this report is in `/tmp/claude-0/s/995877524076/scratchpad/hd/harness/` (`cap.py`, `run.py`, `run2.py`, `run3.py`, `mob.py`) with logs in `/tmp/claude-0/s/995877524076/scratchpad/hd/out/`; this is a scratch directory and will not persist, and the copied sources, Python environment and root filesystems it needs were already deleted to free disk space.

---

## 22. What was not verified

* Nothing ran on an Android or iOS device: PRoot measurements are x86_64 with a current termux/proot build, not the `libproot.so` files shipped in the app.
* No full gateway was started: scripts were captured by calling Hermes' real tool dispatch with a fake route; the plugin was exercised through its own router without the dashboard's authentication layer.
* `computer_use` was captured with a stub driver, so only the command shapes are proven, not the click path.
* Order `modified`, V4A delete and content search failures on busybox were seen on Alpine 3.21.3; later Alpine releases may differ.
* The behaviour of the official mobile app and its relay is not visible in the sources read.
* Sections 16.5 (trigger 1) and 18 are design proposals based on the contracts, not tested designs, except where marked MEASURED.
