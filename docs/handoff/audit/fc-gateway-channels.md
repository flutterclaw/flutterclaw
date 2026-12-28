# FlutterClaw audit: embedded gateway, channel adapters, WhatsApp port

Scope: `lib/core/gateway/*`, `lib/channels/*`, `lib/whatsapp/**` (generated proto excluded), `lib/services/{pairing_service,channel_validation,deep_link_service,notification_service}.dart`, `docs/gateway-webhook.md`, `docs/configuration.md`. Date 2026-12-26. All paths are relative to `/home/user/flutterclaw` unless prefixed. `HERMES/` = `/home/user/nousresearch/hermes-agent`, `OPENCLAW/` = `/home/user/openclaw/openclaw`.

Evidence labels: **[RUN]** reproduced by running the project's own code in `/home/user/lab/fc-gateway-channels/app`; **[SRC]** established by reading code on both sides; **[DOC]** taken from a platform document; **[INF]** inference that has not been run.

## 0. Verdict

| Area | State today | Evidence |
|---|---|---|
| WhatsApp connect / pair | **Dead.** Server rejects the hardcoded client version with `<failure reason=405>`; no QR is ever produced. With only the version constant changed, the same code completes the handshake and gets 6 QR refs. | [RUN] against `wss://web.whatsapp.com` |
| WhatsApp after pairing | DM text plausible, **group replies impossible**, media send broken, multi-device contacts corrupt the session. | [RUN]/[SRC] |
| Telegram | Receives, but **replays updates in a tight loop**: one `/new` ran 134 times in 2 s; one ordinary message caused 430 polls in 2 s and a new agent run for each completed one. | [RUN] |
| Discord | Works until the first non-resumable session, then loops on RESUME every 2 s forever. | [RUN] |
| Slack | Text path works; audio in and out dead; errors invisible. | [SRC]/[DOC] |
| Signal | Works only in `normal`/`native` mode; hot loop (687 requests in 2 s) on any non-200; json-rpc mode unsupported. | [RUN]/[SRC] |
| Embedded gateway | Speaks an OpenClaw-looking private dialect. **No current OpenClaw or Hermes client can connect.** | [SRC] |
| Access control | Groups bypass all policies on every channel; `allowlist` with an empty list means "everyone". | [SRC] |
| Android | Service isolate and UI isolate do not share state: pairing approvals do not take effect, and saving channel settings starts a second adapter. | [SRC] |

Test coverage of all of this is zero (`test/` holds three files; only `operational_hardening_test.dart` touches `MessageQueue`, and only the single-session case).

## 1. Architecture and message flow

### 1.1 Who owns the runtime

```
Android                                              iOS
UI isolate            foreground-service isolate     single isolate
 ChannelRouter(UI)     IsolateRuntime.bootstrap       channelRouterProvider ── AgentLoop A / MessageQueue A
 (not auto-started)     GatewayServer                 IosGatewayService     ── AgentLoop B / MessageQueue B + GatewayServer
                        ChannelRouter + adapters
                        AgentLoop + MessageQueue
```

- Android: `lib/core/runtime/isolate_runtime.dart:73-186` builds its own ConfigManager, SessionManager, PairingService, AgentLoop, MessageQueue, ChannelRouter, GatewayServer, with a reduced 13-tool registry (`:189-211`). The UI isolate skips channel start (`lib/core/app_providers.dart:1322-1338`).
- iOS: `lib/services/ios_gateway_service.dart:85-131` creates a second AgentLoop and MessageQueue. A webhook and a Telegram message for the same session can therefore run concurrently, which defeats the per-session lane. `cronService` is not passed, so `cron.*` RPCs fail there.

### 1.2 Inbound and outbound

```
platform socket/poll -> Adapter -> ChannelRouter._handleIncoming (voice transcription)
  -> agentHandler -> MessageQueue.enqueue (per-session lane, coalesce, global cap 4)
  -> AgentLoop.processMessage -> ChannelRouter.sendMessage -> Adapter.sendMessage
```

- Session key is `channel:chatId` (`lib/channels/channel_interface.dart:65`). There is no account, thread/topic or profile component, so Telegram topics, Slack threads and Discord threads merge into one transcript, and per-profile routing (which Hermes requires) cannot be expressed.
- Nothing streams to a channel. `onIntermediateMessage` sends extra finished messages.
- `photoUrls` is written by Telegram (`telegram.dart:363-377`) and Discord (`discord.dart:288-294`) but never read by any consumer. Images are silently dropped; a photo without a caption reaches the agent as an empty message.

## 2. P0 defects

### 2.1 Telegram update replay [RUN]

`lib/channels/telegram.dart:296` is the only place that advances `_lastUpdateId`, and it runs **after the agent finishes**. Meanwhile `_pollLoop` (`:176-278`) keeps calling `getUpdates` with the old offset, and Telegram answers immediately because the update is unconfirmed ("An update is considered confirmed as soon as getUpdates is called with an offset higher than its update_id", https://core.telegram.org/bots/api#getupdates). Every `continue` path never advances it at all: non-message `:187`, empty `:208`, unmentioned `:212`, denied DM `:218`, handled slash command `:231`.

Measured with a local fake Bot API returning one update (`/home/user/lab/fc-gateway-channels/app/test/tg_test.dart`):

| Scenario | Result |
|---|---|
| `/new` | 134 `getUpdates`, 134 replies, command executed **134 times in 2 s** |
| `hello`, agent takes 3 s | **430** `getUpdates` in 2 s; 4 agent runs started within 10 s, with hundreds more queued |

Other consequences: a denied stranger receives the pairing code in a loop, and Telegram rate-limits the bot. On failure (`:300`) the update is never confirmed, so a message that crashes the agent is retried until the process dies.

Fix: confirm on receipt, dedupe durably, process later.

```dart
for (final u in updates) {
  final id = u['update_id'] as int;
  if (await _inbox.claim('telegram', '$id')) {   // persisted before the offset moves
    unawaited(_dispatch(u));                     // all filtering happens here
  }
  _offset = id + 1;                              // unconditional
}
```

Persist `_offset` so a service restart does not replay. OpenClaw does the equivalent with an ingress spool, dedupe and polling lease (`OPENCLAW/extensions/telegram/src/{polling-session,polling-lease,message-dispatch-dedupe,polling-liveness}.ts`).

### 2.2 WhatsApp is refused by the server [RUN]

`lib/whatsapp/socket/wa_socket.dart:124` hardcodes `[2, 3000, 1035194821]`.

| `client_revision` | Source | Result of running FlutterClaw's own socket |
|---|---|---|
| 1035194821 | repo | Noise handshake OK, then `<failure reason="405">` on every attempt, noise key rotated each time, no QR in 30 s |
| 1060846557 | live `https://web.whatsapp.com/sw.js`, 2026-12-26 | `iq type=set xmlns=md [pair-device]`, `refs=6`, QR emitted |

So the transport, Noise XX, registration payload and token dictionary are sound; the version is the first blocker. Reference values: Baileys 7.0.0-rc14 (used by OpenClaw) `1043857760`, 7.3.1 (npm latest, 2026-12-25) `1060042243`. Whether rc14's fallback value is still accepted was not tested.

**Escalation for already linked users [SRC]:** on 405 the code rotates and persists a new `noiseKey` even when a session is linked (`wa_socket.dart:617-624`, `lib/whatsapp/baileys.dart:274-285`), then `:626-638` treats it as a terminal bad session and the UI asks to relink, wiping auth (`lib/ui/screens/channels/whatsapp_config.dart:267`). The comment "Mirror Baileys/OpenClaw" is wrong: Hermes documents the opposite rule, "The session is kept: a 405 is not a logout, so do not re-pair" (`HERMES/scripts/whatsapp-bridge/bridge.js`, close handler). If the server applies the same version check to logins as to registrations (only registration was tested), every user linked before the version expired loses the link on next start [INF].

Fix:

```dart
// version_resolver.dart
Future<List<int>> resolve() async {
  final live = await _fetchClientRevision();      // GET /sw.js, regex client_revision, 15 s bound
  final best = [live, _cached, _bundled].whereType<int>().reduce(max);
  if (live != null) await _cache.save(best);
  return [2, 3000, best];
}
// on 405: never touch noiseKey or creds; invalidate the cached version, resolve again,
// back off min(3 s * 2^(n-1), 5 min), after 3 refusals show "app update needed".
```

This is the policy of `createVersionResolver`/`createCloseBackoff` in `HERMES/scripts/whatsapp-bridge/bridge_helpers.js:807-850`. OpenClaw reads the same `sw.js` in `OPENCLAW/extensions/whatsapp/src/session.ts` (called at `:168`, implemented around `:370-384`).

### 2.3 Android: UI isolate and service isolate diverge [SRC]

- `PairingService` memoises pending and approved sets (`lib/services/pairing_service.dart:188-240`). Approving in the UI writes the file, but the service isolate keeps its cached set, so `isApproved` (`:87-90`) stays false until the service restarts. In the other direction the UI's 10 s poll (`lib/ui/screens/channels_screen.dart:443`) re-reads its own cache and never shows new requests.
- There is no IPC: `onReceiveData` is empty (`lib/services/background_service.dart:224`) and nothing calls `sendDataToTask`.
- Settings screens call `channelControl.reload(...)` (`telegram_config.dart:175`, `discord_config.dart:173`, `slack_config.dart:148`, `signal_config.dart:117`), which starts a **second** adapter in the UI isolate. Telegram then returns 409 Conflict, Discord and Slack answer twice.
- `whatsapp_config.dart:108-167` starts its own WhatsApp client on the same auth directory as the service isolate, and routes messages directly to `agentLoop.processMessage`, bypassing MessageQueue. Two writers on one Signal store corrupt ratchets.
- `isolate_runtime.dart:308-320` registers WhatsApp in an `unawaited` closure that races `router.start()`: the adapter may never start, or mutate `_adapters` during iteration.
- The isolate router has no `chatCommandHandler`, no transcription and no TTS wiring, so on Android `/status` goes to the LLM and voice notes become "[transcription not configured]".

Fix: one owner per platform (section 6.1) and a typed command port. The UI must never construct adapters.

### 2.4 Access control fails open [SRC]

| Rule | Location | Effect |
|---|---|---|
| Groups skip policy | `whatsapp.dart:275`, `telegram.dart:216`, `discord.dart:237` | Any member of any shared group or guild triggers an agent with tools |
| Mention gate never configured | `botUsername` is not passed at `isolate_runtime.dart:253-261` nor `app_providers.dart:1161`; Discord, Slack and WhatsApp have no gate | Every group message starts a paid run |
| Empty `allowlist` = allow all | `telegram.dart:325`, `discord.dart:341`, `whatsapp.dart:525`, `signal.dart:126`, `slack.dart:204` | Selecting "allowlist" before adding a user opens the bot to the world |
| No DM policy at all | `slack.dart`, `signal.dart` | Default is open |
| `pairingService == null` = allow | `telegram.dart:335`, `discord.dart:351`, `whatsapp.dart` pairing branch | Wiring error becomes open access |
| `status@broadcast` and newsletters treated as DMs | `whatsapp.dart:245-289` (only `isJidGroup` is checked); emitted at `message_recv.dart:333` | Each contact's status post creates a pairing request, filling the 3 pending slots; with `open` it starts an agent run |

A group member can therefore prompt-inject an agent that has files, HTTP, calendar and messaging tools. WhatsApp's group text reply fails (2.5), but tools still execute. Hermes' shared policy is explicit about failing closed (`HERMES/gateway/platforms/access_policy_mixin.py`).

### 2.5 Poisoned outbound queue, and WhatsApp group replies that can never work

- `lib/whatsapp/messages/message_send.dart:274-279` encrypts with our sender key, but `SenderKeyManager.createDistributionMessage` (`signal/sender_key.dart:85`) has **no caller**. Every group send throws `Bad state: No sender key for ... in ...` **[RUN]**.
- `lib/channels/router.dart:138-187`: a failed send is queued; the next successful send flushes, hits the failed item, `addFirst`s it and stops. One permanently failing message blocks every queued message behind it for that channel. A Discord reply over 2000 characters does the same.
- Flush runs only after another successful send, never on reconnect, so replies produced offline wait for unrelated traffic and arrive after newer ones. The queue is memory-only.

Fix: classify failures as `transient | permanent | ambiguous`; drop and surface permanent ones; flush on the adapter's `connected` transition; persist. Hermes' semantics are a good template: pending, attempting, delivered, failed, max 3 attempts, 24 h expiry, visible marker on ambiguous redelivery (`HERMES/gateway/delivery_ledger.py`, `dead_targets.py`).

### 2.6 MessageQueue starvation [RUN]

`lib/core/agent/message_queue.dart:81-86` parks a message for an idle session when 4 runs are active; `_drainNext(key)` (`:163`) drains only the finishing session. Test: 4 busy sessions plus a fifth; 3 s after all four ended, `active=0 pending(s5)=1 completed=false`. The user's message is lost until they write again.

```dart
} finally {
  _activeSessions.remove(key); _globalActiveCount--;
  _pump();   // FIFO over all keys with pending items that are not active, while count < cap
}
```

Coalescing also keeps only the first message's `channelContext` (`:131-150`), so reply targets and message ids of later messages are lost.

### 2.7 Discord never recovers from Invalid Session [RUN]

`lib/channels/discord.dart:178-187` inverts the flag. Discord: `d=false` "is most of the time" and requires a fresh Identify; `d=true` means a resume may be tried (https://docs.discord.com/developers/events/gateway). The code keeps the session on `false`. Observed: `op2, op6, op6, op6, op6, op6, op6` at 2 s intervals, indefinitely. A phone that slept past the resume window is permanently deaf until restart, while `isConnected` (`:64`) still reports true.

## 3. Adapter review against current APIs

### 3.1 Telegram (Bot API 10.5, 2026-11-22)

Source: https://core.telegram.org/bots/api-changelog.

| Topic | Current platform | FlutterClaw |
|---|---|---|
| Streaming | `sendMessageDraft` (9.3; all bots since 9.5; empty text shows "Thinking…" since 10.0), `sendRichMessageDraft` (10.1). Private chats only; the draft is a 30 s preview that must be finalised with the real send. `can_stop`/`keep_on_stop` and the `stopped_message_generation` update (10.3) | None |
| Rich text | `sendRichMessage` (10.1): markdown, html or blocks; tables, headings, math; up to 32768 characters | Legacy `parse_mode: Markdown` (`:502`), 4000-char chunks that can split entities |
| Replies | `reply_parameters` | `reply_to_message_id` (`:505`, `:539`), which no longer appears in the reference |
| Topics | `message_thread_id`, also topics in private chats | Not handled |
| `allowed_updates` | Must be a JSON array | Sent as `allowed_updates=message` (observed). The official server fails to parse it as JSON and returns 0 = "unchanged" (`get_allowed_update_types`, https://github.com/tdlib/telegram-bot-api/blob/master/telegram-bot-api/Client.cpp), so the filter is silently ignored and unwanted updates reach the replay bug |
| Voice | OGG/Opus, MP3 or M4A | WAV sent as `voice.ogg` (`:527-546`); failure only logged |

Further defects:
- `:509-522` retries as plain text on **any** error, including 429 and timeouts. Timeouts produce duplicates; 429 is made worse. Only a 400 entity-parse error should fall back.
- `retry_after` is honoured only for polling, not for sends. 409 Conflict and an active webhook are not recognised; they look like generic errors with backoff to 300 s.
- `stop()` (`:88-96`) cannot cancel the in-flight 30 s poll. Restart inside that window gives two pollers. Pass a Dio `CancelToken`.
- Audio is downloaded (`:205`) **before** the DM policy (`:217`): any stranger can consume the user's mobile data.
- Reactions `⏳` and `✅` (`:292`, `:298`) cost two calls per message. `setMessageReaction` accepts a fixed list; use documented ones such as 👀 and 👍. Failure is swallowed (`:138`). (The emoji list is rendered as images, so I could not text-match the two used here; verify with one live call.)
- `edited_message`, media groups and callback queries are ignored. `_chatQueues` never shrinks.
- The token is part of the URL. `DioException.toString()` may include the request URI, and `channel_validation.dart` shows `e.message ?? e.toString()` in the UI. Redact `bot\d+:[\w-]+` centrally in logging and error mapping.

Recommended send path: private chat, `sendRichMessageDraft` at most about once per second with `can_stop: true`, then `sendRichMessage`; group, one placeholder then throttled `editMessageText`; on capability errors, `sendMessage` with entities. OpenClaw's `draft-stream.ts` and `rich-block-split.ts` cover the edge cases.

### 3.2 Discord (gateway v10)

- **Fatal close codes ignored** (`:150-160`). 4004 (bad token), 4013 and 4014 (disallowed intents) are marked non-reconnectable (https://docs.discord.com/developers/topics/opcodes-and-status-codes). FlutterClaw reconnects every 2 s; if a session id is absent that is an Identify every 2 s. Clients are limited to 1000 Identifies per 24 h, after which Discord terminates sessions and **resets the bot token**. The most common setup mistake, the Message Content intent left off, gives 4014 and reaches 1000 in about 35 minutes [INF: arithmetic from the 2 s delay plus connection time].
- The exponential backoff at `:95-120` never triggers: `WebSocketChannel.connect` returns before connecting, so failures arrive via `onError`/`onDone` and use the fixed 2 s path. Offline means a radio wake every 2 s.
- No ACK tracking, so zombie sockets are undetected; op 1 from the server is ignored; no first-beat jitter; `resume_gateway_url` is not stored (`:208-211`). Discord requires each of these.
- `_scheduleReconnect` uses an uncancellable `Future.delayed`; `stop()` then `start()` within 2 s yields two sockets.
- `sendMessage` has no 2000-character split, no `allowed_mentions` (the model can emit `@everyone`) and no `nonce`/`enforce_nonce`.
- `/` commands are plain text matching. Discord's client intercepts typed slash commands, so register application commands and handle `INTERACTION_CREATE`.

### 3.3 Slack

- `files.upload` (`:317`): deprecated April 2024, "scheduled to be sunset on November 12, 2025" (https://docs.slack.dev/reference/methods/files.upload). Replace with `files.getUploadURLExternal`, upload, `files.completeUploadExternal`.
- Slack returns HTTP 200 with `ok:false`. `chat.postMessage` (`:325`) never checks it, so `not_in_channel`, `invalid_auth` and similar are silent message loss.
- `if (subtype != null) return` (`:198`) drops `file_share` and `thread_broadcast`; the whole audio block below (`:232-266`) is unreachable for uploads.
- `disconnect` (`:177`) tears down and waits a fixed 10 s. Slack refreshes connections "once every few hours" and allows up to 10 sockets (https://docs.slack.dev/apis/events-api/using-socket-mode). Open the replacement first, then close the old one. A bad app token also retries every 10 s forever.
- No dedupe on `event_id`/`retry_attempt`: a lost ack becomes a second agent run.
- Model output is Markdown but is sent as mrkdwn, in blind 3000-unit substrings that can split a surrogate pair. Use `markdown_text` (max 12,000 characters) or streaming with `chat.startStream`/`appendStream`/`stopStream` (https://docs.slack.dev/reference/methods/chat.startStream).
- Slash command arguments are discarded (`:217-219`); `isGroup` is never set.

### 3.4 Signal (signal-cli-rest-api)

Checked against https://github.com/bbernhard/signal-cli-rest-api/blob/master/src/api/api.go.

| Point | Server | FlutterClaw |
|---|---|---|
| Receive in json-rpc modes | WebSocket upgrade on `/v1/receive/{number}` | Plain GET, gets an error, then **687 requests in 2 s [RUN]** because `:110` returns normally and `_pollLoop` (`:87-90`) recurses with no delay |
| Receive in normal/native | `timeout` query, **default 1 s** | Not passed (`:101`): continuous one-second polling, each starting `signal-cli` on the server and keeping the phone radio up |
| Attachments out | `data:<MIME>;filename=<F>;base64,<DATA>` | `mime:voice.ext:<DATA>` (`:215`), invalid |
| Attachments in | Metadata by id, fetched from `/v1/attachments/{id}` | Reads an inline `data` field (`:143`), so voice never arrives |
| Groups | `dataMessage.groupInfo` | Ignored (`:118-190`): a group message is answered as a **private DM** to its author |

`isConnected` is `_running` (`:64`), and HTTP errors on send are ignored (`:219-229`), so the UI shows connected and messages vanish. Use the WebSocket when `GET /v1/about` reports a json-rpc mode; otherwise poll with `timeout=30`.

### 3.5 Router

Beyond 2.5: `startAdapter` has no retry; no adapter reports a reason for being offline; temporary audio is not removed on exceptions; WhatsApp logs phone JIDs at info level (`whatsapp.dart:252-257` and others). Adapters need an explicit state (`connecting, connected, degraded, needsAuth, needsUserAction, stopped`) for the new UI.

## 4. WhatsApp port vs upstream Baileys

Compared with `baileys` 7.0.0-rc14 (OpenClaw's pin, plus `OPENCLAW/patches/baileys@7.0.0-rc14.patch`), 7.0.0-rc.9 and 7.3.1. Hermes pins `@whiskeysockets/baileys` 7.0.0-rc13. The Dart port is about 13,700 lines without generated code.

### 4.1 What matches

- Token dictionaries: all 1259 non-empty single and double-byte tokens identical and in the same order as rc14 (scripted comparison).
- Protobuf: every scalar/message field line in rc14's `WAProto.proto` is present and vice versa (scripted comparison).
- Noise XX math, registration payload (`wa_socket.dart:317-435`), `pair_success.dart`: field-by-field equal, and confirmed live up to QR stage.

### 4.2 Would pairing work today?

1. **As shipped: no** (405, 2.2).
2. **With the version fixed: reaches QR.** Scan completion is untested, as it needs a real account.
3. **QR payload:** `auth/qr_auth.dart:155` emits `ref,noise,identity,adv`. Baileys rc14 and 7.3.1 emit `https://wa.me/settings/linked_devices#ref,noise,identity,adv,<platformId>` with platform id 1 for Chrome. The 6.7.24 legacy line (2026-07-29) still emits the four-field form, so the old form was probably still accepted then, but this is not proof. Switch to the new form; it costs two lines.

```dart
const chrome = 1; // CompanionWebClientType.CHROME
final qr = 'https://wa.me/settings/linked_devices#'
    '${[ref, noiseB64, identityB64, advB64, chrome].join(',')}';
```

4. **Passkey step ("Shortcake"):** since about 30 June 2026 WhatsApp sends some accounts a `passkey_prologue_request` after the scan and will not finish linking without a WebAuthn assertion for rpId `whatsapp.com` (https://github.com/WhiskeySockets/Baileys/issues/2672, still open). FlutterClaw acks and then hangs. Hermes implements the exchange (`HERMES/scripts/whatsapp-bridge/passkey_{flow,crypto,socket,browser}.js`, MIT) but signs in a real Chrome window on the WhatsApp Web origin. **A third-party mobile app cannot produce that assertion**: platform passkey APIs bind the rpId to the app's associated domains [INF from platform design]. Affected accounts can only be linked through a computer.
5. **Pairing by phone number is the flow that matters**: the phone running FlutterClaw is normally the same phone running WhatsApp, and it cannot scan its own screen. `auth/pairing_code_auth.dart` is not a working implementation, and no UI calls it:

| Step | Baileys | Dart |
|---|---|---|
| Code | Generated by the client: Crockford base32 of 5 random bytes | Waits for the server to return one |
| `link_code_pairing_wrapped_companion_ephemeral_pub` | salt(32) + iv(16) + AES-256-CTR(PBKDF2(code), ephemeral pub) | Raw noise public key |
| `companion_server_auth_key_pub` | Noise public key | Identity public key |
| Platform | id `1` + display name | `FlutterClaw:14.4.1`, no display |
| `link_code_companion_reg` notification | Derives shared secret, sends `companion_finish` | Only logged (`baileys.dart:775`) |

### 4.3 Defects after login

| # | Defect | Location | Consequence |
|---|---|---|---|
| W1 | Sender key never distributed; no `participants`, `phash`, `addressing_mode` | `message_send.dart:262-294` | Group send always throws [RUN] |
| W2 | DM sent only to one address; no USync device list, no `deviceSentMessage` for own devices | `:186-256`, vs `relayMessage` in rc14 `messages-send.js:428` | Contact's and owner's other devices show "Waiting for this message" [INF] |
| W3 | Decryption address drops the device id (`_normalizeChatJid`) | `message_recv.dart:418-443`, `:1481` | All devices of a contact share one ratchet; a message from WhatsApp Web overwrites the phone's session and later messages fail with Bad MAC |
| W4 | Retry receipts resend with the same broken session and ignore the `keys` bundle | `baileys.dart:586-600`, `:1380-1421` | A broken session never repairs |
| W5 | Media builders omit url, key and hashes; `uploadMedia` is never called by the send path and uses a `w:m` `media type/hash/size` query instead of `media_conn` + auth token | `message_send.dart:322-360`, `media_upload.dart:115-149` | Voice replies are empty messages |
| W6 | `encodeFrame` allocates the counter, awaits AES, then writes | `wa_socket.dart:759-766` | Concurrent sends can leave out of order; server drops the connection |
| W7 | `_dispatchFrames` not awaited | `:569-571` | Inbound frames may be processed out of order |
| W8 | Noise certificate chain not verified; the comment claims it is | `noise_handler.dart:188-189` | Loses server authentication beyond TLS. Baileys checks leaf and intermediate against a pinned key |
| W9 | Only the first message is `pkmsg`, before any reply | `session_cipher.dart:91-128` | If the first is lost, all later ones are undecryptable. Signal repeats `pkmsg` until the peer answers |
| W10 | Skipped keys are capped at 1000 but never evicted | `double_ratchet.dart:268` | Long-lived sessions eventually throw forever |
| W11 | Creds and Signal state written with plain `writeAsString`, no transaction around load/encrypt/store | `auth_state.dart:351`, `signal_store.dart:249-353` | A kill mid-write loses the link; concurrent encrypts reuse a key |
| W12 | 30 pre-keys per upload vs 812 initially in Baileys | `signal_auth.dart:10` | Frequent refills, more sessions without one-time key |
| W13 | Sends `available` presence after sync | `baileys.dart:1809-1829` | Phone may stop notifying. OpenClaw and Hermes set `markOnlineOnConnect: false` |
| W14 | `iq type=error` does not complete the query; `ping` lacks its child | `wa_socket.dart:666`, `:885-903` | 20 s stalls; leaked query entries |
| W15 | No offline or age filter: everything is `type: notify` | `message_recv.dart:333`, `whatsapp.dart:698-711` | After a day offline the agent answers the whole backlog. OpenClaw limits stale replies (20 min window, `inbound/message-delivery.ts:51`, `:205-217`) |
| W16 | `logout` omits `jid` and `reason` | `baileys.dart:116-130` | Device stays listed on the phone |
| W17 | Unknown slash commands swallowed | `whatsapp.dart:427` area | User gets no answer |

Private keys live in the documents directory (`whatsapp.dart:81-85`). The Android manifest `<application>` sets no `allowBackup`/backup rules, so default Auto Backup can include them; on iOS Documents is part of device backup. Move to app-support, exclude from backup, encrypt with a keychain-held key.

### 4.4 Recommendation

Do not present WhatsApp as a working feature in the renewal. Options:

| Option | Effort | Assessment |
|---|---|---|
| A. Delegate WhatsApp to the user's Hermes (or OpenClaw) host; FlutterClaw is the client | S-M | **Recommended default.** Hermes maintains the bridge, passkey flow and version policy |
| B. Keep on-device, repaired: 2.2, phone-code pairing, W1-W7, W11, W15 | XL | Only for standalone users; label experimental. Permanent upkeep: Baileys published 7.0.2 to 7.3.1 in the last three weeks |
| C. WhatsApp Cloud API | - | Needs a public webhook and business number; unsuitable for a phone |

Ship A; put B behind a flag, starting with the 405 fix so existing links stop being destroyed. An unofficial client also carries an account-ban risk that the UI must state.

## 5. Gateway and security review

### 5.1 Protocol compatibility

`_handleConnect` (`lib/core/gateway/gateway_server.dart:362-387`) reads `params['token']`; OpenClaw sends `params.auth.token`. It ignores `minProtocol`/`maxProtocol` and always answers `protocol: 3` with only `policy`. OpenClaw is at protocol **4** (`MIN_CLIENT_PROTOCOL_VERSION = 4`; nodes and probes accept 3; `OPENCLAW/packages/gateway-protocol/src/version.ts`). Missing: `server`, `features`, `snapshot`, `auth`, device signature over the challenge nonce, error `code`. `broadcast()` (`:237`) has no caller, so no `chat`, `agent` or promised `tick` event is ever sent. `chat.send` (`:389-415`) waits for the whole run and returns only a random id: **the answer is never delivered**.

Hermes needs different things: subprotocol `hermes-gateway-v1` on `/api/ws` with a `hermes-gateway-ticket.<ticket>` subprotocol (`HERMES/hermes_cli/gateway_client.py`), and an HTTP API on default port 8642 with Bearer auth (`HERMES/gateway/platforms/api_server.py`), including `/health`, `/v1/capabilities`, `/v1/models`, `/v1/chat/completions`, `/v1/responses`, `/v1/runs*`, `/api/sessions*`, `/api/jobs*`.

### 5.2 Findings

| Sev | Finding | Location | Scenario and fix |
|---|---|---|---|
| High | No Origin check | `:71` | Any web page on the phone can open `ws://127.0.0.1:18789`. Auth still protects methods, but it can probe, brute-force without limit and exhaust memory. Pass `allowedOrigins` |
| High | No Host check | `:73` | DNS rebinding makes a page same-origin with the gateway. Hermes repeats this check for WebSockets (`hermes_cli/web_server_boundary.py:373`) |
| High | `tools.exec` for any authenticated client | `:343`, `:591` | One leaked token runs any registered tool without approval; no scopes, and `role: node` gets operator powers. Require an `operator.admin` scope plus approval |
| High | LAN bind is plain `ws://` | `:116-124` | `0.0.0.0` with a token is accepted; the token and all chats cross Wi-Fi in clear. Default to loopback; for LAN require TLS with a pinned certificate or a private overlay network, and a visible warning |
| Medium | `!=` token comparison | `:136`, `:372` | Not constant-time. Low practical risk with a 122-bit token; trivial fix |
| Medium | No limits before auth | `:151`, `:250` | Unbounded webhook body, no handshake timeout, no connection cap, no ping. `shelf_web_socket` 3.0.0 does not expose the SDK's `maxPayloadLength` |
| Medium | Webhook can target any session | `:179-183` | `session_key: telegram:123` injects a prompt into a private chat transcript. Restrict to `webhook:*` unless allowlisted; mark content as untrusted |
| Medium | Webhook is fire-and-forget | `:185-206` | Result logged only. Return a run id; add idempotency key |
| Medium | `_sendResponse` on closed sink; `as String` casts | `:307-322`, chat params | Disconnect during a run raises an unhandled error; missing fields give a cast error to the client |
| Low | `isHealthy()` checks `port > 0` | `:213-234` | Never detects a dead listener |
| Low | Global `_state`, `_currentSessionKey` | `:104` | Wrong as soon as two runs overlap |

The token itself is good: UUID v4, stored in the platform keychain, always required.

### 5.3 Pairing codes

`lib/services/pairing_service.dart`: 8 characters from 32 symbols with `Random.secure()` = 40 bits, sufficient for owner-side approval. Against Hermes (`HERMES/gateway/pairing.py`):

| Property | Hermes | FlutterClaw |
|---|---|---|
| Entropy, pending cap | 40 bits, 3 per platform | Same |
| Request rate limit | 1 per user per 10 min | None; code re-sent on **every** message |
| Failed-approval lockout | 5 attempts, 1 h | None |
| Codes logged | Never | Info level (`:123`) |
| Files | Atomic, 0600 | Plain write |
| Expiry | 3600 s | `inMinutes > 60`, up to 61 min |
| Identity | WhatsApp PN/LID aliases matched | Exact string (`:89`): approval lost when addressing flips from phone to LID |

Three strangers can block pairing for an hour. On WhatsApp, a personal number replies with a code to every contact who writes; default there should be `selfChatMode`, with strangers ignored silently.

### 5.4 Deep links and notifications

- `deep_link_service.dart:48` checks only the host. Any app or page may call `flutterclaw://callback?runId=...&result=...`; the unguessable `runId` is the only guard. Make it single-use with expiry and mark `result` as untrusted. Events arriving before a listener attaches are lost: buffer the initial link.
- `notification_service.dart:186`: id = `100 + hash % 1000` per **channel**, so messages from different people replace each other. Use a stable id per session. Add Android MessagingStyle, conversation shortcut and inline reply, iOS `threadIdentifier`. A cold-start tap is dropped (`getNotificationAppLaunchDetails` unused). Permission is requested at start rather than in context. Tool status shares the messages channel.

### 5.5 Docs

`docs/gateway-webhook.md:8-10` documents an optional token and `?token=`; the code implements neither, and the query form should stay out because URLs get logged. `docs/configuration.md` lacks `dm_policy`, WhatsApp, Slack, Signal and the gateway block.

## 6. Refactor: one embedded server, several protocols

### 6.1 Target

```
                 ┌──────────── EmbeddedHttpServer (one dart:io socket) ────────────┐
 middleware:      HostGuard > OriginGuard > BodyLimit > RateLimit > Auth(scopes) > Log
 modules:         HermesWsModule      /api/ws            subprotocol hermes-gateway-v1
                  HermesApiModule     /health /v1/* /api/sessions/*   JSON + SSE
                  OpenClawWsModule    /                  WS, protocol 4 (3 for nodes)
                  WebhookModule       /v1/tasks          deprecated alias of a run
                 └───────────────┬─────────────────────────────────────────────────┘
                          GatewayCore (protocol-neutral)
            sessions · runs (start/stream/steer/stop) · approvals · tools · events
                          │                       │
                    AgentRuntime            ChannelHub (AccessPolicy, Inbox, Outbox, Reconnect)
```

Rules:
1. Exactly one `AgentRuntime` per process: the service isolate on Android while the service runs, the main isolate on iOS. The UI talks to it through the same typed `GatewayCore` interface, over a `SendPort` or in-process.
2. Modules only translate frames. None may touch `AgentLoop` or `ConfigManager`.
3. Different default ports (Hermes API 8642, OpenClaw 18789) are extra listeners on the same handler, off by default.

### 6.2 Core contracts

```dart
abstract interface class GatewayCore {
  Future<RunHandle> startRun(RunRequest r, Principal by, {String? idempotencyKey});
  Stream<CoreEvent> events({Set<String>? sessionIds, int? afterSeq});
  Future<void> stopRun(String runId, Principal by);
  Future<void> resolveApproval(String approvalId, ApprovalDecision d, Principal by);
  SessionStore get sessions;
}

sealed class CoreEvent { final int seq; final String sessionId; final String? runId; }
// RunStarted, TextDelta, ReasoningDelta, ToolStarted, ToolProgress, ToolFinished,
// ApprovalRequested, RunFinished, RunFailed, SessionChanged

abstract interface class ProtocolModule {
  String get id;
  bool matches(Request r);                 // path and requested subprotocol
  FutureOr<Response> handle(Request r, Principal? p);
  bool get authenticatesInBand;            // OpenClaw: auth inside `connect`
}
```

`seq` with a bounded per-session ring buffer gives resume after a mobile disconnect to all three protocols.

### 6.3 Guards

```dart
Middleware hostGuard(Set<String> allowed) => (inner) => (req) {
  final h = req.headers['host'];
  final name = h == null ? null : Uri.tryParse('http://$h')?.host.toLowerCase();
  return name != null && allowed.contains(name) ? inner(req) : Response(421);
};

bool secretEquals(String a, String b) {        // digest first: length is not leaked
  final x = sha256.convert(utf8.encode(a)).bytes, y = sha256.convert(utf8.encode(b)).bytes;
  var d = 0;
  for (var i = 0; i < x.length; i++) { d |= x[i] ^ y[i]; }
  return d == 0;
}
```

- Origin: absent is allowed (native client); otherwise it must be in an explicit allowlist. Keep credentials mandatory in all cases.
- Limits: 10 s pre-auth deadline, 8 pre-auth sockets, 64 KiB pre-auth frame, 10 MB HTTP body (Hermes' `MAX_REQUEST_BYTES`), 8 MB frame after auth, 5 failures per minute then a 5 min lockout. Replace `shelf_web_socket` with a small upgrade handler over `request.hijack` that passes `maxPayloadLength` to `WebSocket.fromUpgradedSocket` (parameter present in the project's Dart 3.14 SDK).
- One credential per client device, hashed at rest, with scopes and revocation. Do not reuse the master token.

### 6.4 Channel layer

```dart
abstract interface class ChannelAdapter {
  ChannelId get id;                           // type + accountId
  ChannelCapabilities get caps;               // maxLen, drafts, edits, threads, reactions, voice formats
  ValueListenable<ChannelState> get state;    // carries reason + user action
  Stream<InboundEvent> get inbound;           // raw identity, no policy
  Future<SendResult> send(OutboundItem item); // delivered(id) | transient(retryAfter) | permanent(code) | ambiguous
  Future<void> start(); Future<void> stop();  // stop completes only when sockets and polls are gone
}
```

Shared, tested once: `AccessPolicy`, `Inbox`, `Outbox`, `ReconnectPolicy`, `StreamPresenter` (draft, edit or final).

```dart
Decision decide(InboundEvent e, AccessConfig c) {
  if (e.isBroadcast || e.isSelfEcho || e.isStale(c.maxAge)) return Decision.drop;
  if (e.isGroup) {
    if (c.groupPolicy != GroupPolicy.allowlist || !c.groups.contains(e.chatId)) return Decision.drop;
    if (c.requireMention && !e.mentionsBot) return Decision.contextOnly;
    return c.groupSenders.isEmpty || c.groupSenders.matches(e.sender) ? Decision.run : Decision.drop;
  }
  return switch (c.dmPolicy) {
    DmPolicy.open => Decision.run,
    DmPolicy.disabled => Decision.drop,
    DmPolicy.allowlist => c.allowFrom.matches(e.sender) ? Decision.run : Decision.drop, // empty = nobody
    DmPolicy.pairing => c.isKnown(e.sender) ? Decision.run : Decision.offerPairing,
  };
}
```

Policy runs before any download, transcription, reaction or typing indicator. Channel-triggered runs should use a reduced tool policy and ask the owner for sensitive tools. Migration: a stored `allowlist` with an empty list was open; after upgrade show a one-time notice instead of silently locking people out.

Session key: `profile/channel/account/chat[/thread]`, with a migration alias for existing `channel:chat` transcripts.

## 7. Reconnect and energy

| Component | Today | Cost | Target |
|---|---|---|---|
| Telegram | Hot loop while any run is active or an update is skipped | About 65-215 req/s against a local server; bounded by RTT in the field | 50 s long poll, one connection |
| Signal | 1 s server-side poll; unbounded on errors | Radio never idles | WebSocket, or `timeout=30` |
| Discord | 2 s fixed retry | Radio awake while offline | Shared policy |
| Slack | 10 s fixed retry | As above | Shared policy + overlap refresh |
| WhatsApp | 2·2^n s to 32 s, unlimited, no jitter; 25 s keepalive | 405 loop runs forever | Shared policy + fatal codes |
| Foreground service | `repeat(5000)` with wake lock (`background_service.dart:281-284`), notification refreshed each tick | 17,280 wakeups/day | Event-driven; update the notification on state change only |
| iOS watchdog | Every 15 s (`ios_gateway_service.dart:219`) | - | Check on resume and socket close |
| Typing indicator | 3-5 s timer for the whole run | One request each | Stop when a draft is visible; cap at 2 min |

```dart
class ReconnectPolicy {
  Duration next(int attempt, Random r) {
    final cap = min(300000, 2000 * pow(1.8, attempt)).toInt();
    return Duration(milliseconds: (cap * (0.75 + r.nextDouble() * 0.5)).round());
  }
}
// The supervisor waits on: timer OR connectivity regained; when offline it holds no timer.
// Reset attempts only after 60 s of stable connection. Fatal codes -> needsUserAction, no retry.
```

These parameters follow OpenClaw's WhatsApp policy (2 s, x1.8, 25% jitter) with a higher cap. On iOS, background life depends on the silent-audio keep-alive the app ships (`assets/audio/silence.mp3`), which costs battery and is an App Review risk. Without it, sockets are suspended and channels are foreground-only: say so in the UI and offer the Hermes host as the always-on alternative.

## 8. Test seams

Needed injections: `HttpClient`/`Dio` and base URL (Telegram and Discord use file-level constants: `telegram.dart:10-11`, `discord.dart:12-13`), a `WebSocketConnector`, `Clock`, `Random`, storage directory, and connectivity stream. The lab had to patch source to redirect the URLs.

Priority suite:
1. **Fake Telegram server**: one update is processed once for each filter path; restart does not replay; 409, 429 and timeout behaviour. The two lab tests convert directly.
2. **Fake Discord gateway**: op 9 false/true, op 7, op 1, missed ACK, 4004/4014 stop.
3. **Queue**: starvation, FIFO across sessions, cap never exceeded.
4. **AccessPolicy** table test over every channel, chat type and policy, including empty lists.
5. **Outbox**: permanent failure does not block; reconnect flush order; crash between send and ack.
6. **Gateway contract tests**: replay frames recorded from the real OpenClaw protocol package and Hermes clients; plus Origin, Host, oversize, slow-auth and lockout cases.
7. **WhatsApp vectors**: generate with Baileys/libsignal in Node and check in Dart (binary node, Noise, X3DH, ratchet with two devices, sender keys, pairing-code wrapping). The Signal layer has never been checked against another implementation here.
8. **Nightly canary** (not in PR CI): connect without credentials and assert a `pair-device` stanza; alerts when the version expires.

## 9. Ordered work

| # | Pri | Effort | Work |
|---|---|---|---|
| 1 | P0 | S | Telegram offset, dedupe, cancel token |
| 2 | P0 | S | WhatsApp 405: resolve version, never touch keys |
| 3 | P0 | M | `AccessPolicy`, fail closed, groups off by default |
| 4 | P0 | L | Single runtime owner and typed IPC; remove adapters from the UI |
| 5 | P0 | S | MessageQueue pump |
| 6 | P0 | S | Discord op 9, fatal codes, ACK |
| 7 | P0 | M | Outbox with failure classes |
| 8 | P0 | L | `EmbeddedHttpServer`, guards, `GatewayCore` |
| 9 | P0 | XL | Hermes WS and API modules, OpenClaw v4 module with contract tests |
| 10 | P1 | M | Signal modes, Slack uploads and error checks |
| 11 | P1 | M | Telegram rich messages and drafts; Slack streaming; Discord edits and splitting |
| 12 | P1 | S | Pairing parity with Hermes |
| 13 | P1 | M | Shared reconnect, event-driven service |
| 14 | P1 | M | Encrypted, atomic, non-backed-up credential store |
| 15 | P2 | XL | On-device WhatsApp repair, only if option B is chosen |
| 16 | P2 | S | Notifications, deep links, docs |

Relevant pub.dev versions (2026-12-26): shelf 1.4.3, shelf_router 1.1.5, shelf_web_socket 3.0.0, web_socket_channel 3.0.3, connectivity_plus 7.3.2, flutter_foreground_task 11.0.3 (project `^9.2.1`), dio 5.11.1, protobuf 6.1.0 (project `^2.1.0`), pointycastle 4.0.0 (project `^3.9.1`), cryptography 2.9.0, webcrypto 0.6.4.

## 10. Limits of this audit

- No real bot tokens or accounts were used. Telegram, Discord and Signal behaviour was reproduced against local fakes; Slack was reviewed from source and documentation only.
- WhatsApp was exercised only to the QR stage with throwaway keys (two short sessions). Scan, login, messaging and the passkey step were not run.
- Tests ran on the Linux host VM with only endpoint URLs (and, for the second WhatsApp run, the version number) changed. Isolate findings are from source, not from a device.
- Lab copy: `/home/user/lab/fc-gateway-channels/app/test/{tg_test,misc_test,wa_live_test}.dart`. This audit wrote nothing to the project or the reference repositories.
