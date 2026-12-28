# FlutterClaw audit: agent core and state management

Commit 57fd65b (1.0.19+20). Paths are relative to `/home/user/flutterclaw/lib` unless absolute.
`APP` = `core/app_providers.dart`, `LOOP` = `core/agent/agent_loop.dart`, `SM` = `core/agent/session_manager.dart`.

**Evidence labels**
- **[R] Reproduced**: a test in a lab copy showed the failure with the real classes. Tests: `/home/user/lab/fc-core/test/repro_test.dart` and `repro2_test.dart`. Run from `/home/user/lab/fc-core` with `/home/user/sdk/flutter/bin/flutter test --no-pub test/repro_test.dart`. They print `RESULT ...` lines and do not assert, so turn them into failing tests before fixing.
- **[I] Inspection**: found by reading the code path, not executed.

Nothing was run on a device. All Android two-isolate and iOS background findings are [I].

---

## 1. Verdict

The turn loop, provider abstraction and JSONL idea are usable. The runtime around them is not:

1. **State has several writers.** On Android two isolates each own a full copy of config, sessions and cron and rewrite the same files. On iOS there are two `AgentLoop`s and two `MessageQueue`s in one isolate. No fix inside a single class solves this.
2. **Nine defects reproduce as user-visible breakage or data loss** (section 4.1).
3. **Hermes solves the first problem by rule:** "The agent's gateway is the **only writer of canonical sessions**", every surface is a client over `/api/ws` (`/home/user/nousresearch/hermes-agent/apps/docs/content/en/developer-guide/session-storage.md`). FlutterClaw should adopt the same rule. It is also what Hermes compatibility needs, because a Hermes client and the phone UI must see the same sessions.

Recommended order: fix the P0 list in place (small patches, sections 4.1 and 8), then build the single-owner runtime and SQLite store, then split `APP`.

---

## 2. Responsibilities and data flow

### 2.1 Who runs where

| | UI isolate (Android and iOS) | Android foreground-service isolate | iOS gateway (same UI isolate) |
|---|---|---|---|
| Entry | `main.dart` -> `app.dart` -> `appInitializedProvider` (APP:2972) | `services/background_service.dart` -> `IsolateRuntime.bootstrap()` (`core/runtime/isolate_runtime.dart`) | `services/ios_gateway_service.dart:60` |
| ConfigManager / SessionManager | own instances | **own instances** | shares UI instances |
| AgentLoop | `agentLoopProvider` (APP:848), with hooks, battery, connectivity, overlay | own, without hooks/battery/connectivity | **a second one**, without hooks/battery/connectivity/onToolStatus (line 85) |
| MessageQueue | `messageQueueProvider` (APP:1100) | own | **a second one** (99; again on restart, 313) |
| Tools | full registry (APP:301-820) | 13 tools; `sessions_list` and `session_status` are stubs returning empty (`isolate_runtime.dart:190+`) | shares UI registry |
| Channels | iOS only (APP:1322) | yes | no |
| Cron | started on iOS only (APP:1354) | yes, without eventBus | not passed to `GatewayServer`, so all `cron.*` methods fail |
| Heartbeat, automation, watcher, geofence | yes, only while the UI process lives | no | no |

There is **no IPC** between the Android isolates: `onReceiveData` is empty.

### 2.2 Call graph

```
Chat UI --> ChatNotifier (APP:1589) --> AgentLoop.processMessageStream (LOOP ~840)   [bypasses MessageQueue]
Channel --> ChannelRouter --> MessageQueue --> AgentLoop.processMessage (LOOP ~410)  [non-streaming]
Gateway chat.send, webhook, heartbeat ----^
Cron, automation, subagents, /bg --> SubagentLoopProxy.instance --> MessageQueue ----^
Gemini Live --> LiveSessionNotifier (APP:3229+) --> GeminiLiveService + LiveAgentLoop --> SessionManager
AgentLoop --> ToolRegistry, SessionManager, FailoverProviderRouter --> Anthropic | OpenAI-compatible | Bedrock
```

`SubagentLoopProxy` is a process-wide singleton. On iOS it is bound by `messageQueueProvider` and then **overwritten** by the gateway service (108, 322). From that moment subagents and cron use a different queue than channels.

### 2.3 Session keys

`webchat:<agentId>`, `<channel>:<chatId>`, `heartbeat:main`, `cron:<jobId>`, `automation:<ruleId>`, `subagent:<parentKey>:<shortId>`, `agent:<src>:<targetOrShortId>`, `webhook:default`, `<key>_fork_<ms>`, `<key>_bg_<ms>`.

---

## 3. On-disk formats (needed for migration)

Base directory: `<getApplicationDocumentsDirectory()>/flutterclaw` (config.dart:999).

### 3.1 `config.json` (+ `config.json.bak`, `config.json.tmp`)

```jsonc
{
  "agents": {"defaults": {"workspace","model_name" /* or legacy "model" */,"max_tokens","temperature",
      "max_tool_iterations","restrict_to_workspace","max_tool_result_tokens","auto_compact_enabled",
      "auto_compact_threshold","memory_flush_enabled","typing_mode","live_voice_model_id?",
      "prefer_live_voice_bootstrap","live_voice_name"}},
  "model_list": [{"model_name","model","api_key?","api_base?","request_timeout?","provider","is_free","input?":[],"credential_id?"}],
  "channels": {
    "telegram": {"enabled","token?","allow_from":[],"dm_policy"}, "discord": {/* same */},
    "whatsapp": {"enabled","auth_dir?","allow_from":[],"dm_policy","self_chat_mode?"},
    "slack": {"enabled","bot_token?","app_token?","allow_from":[]},
    "signal": {"enabled","api_url?","account?","allow_from":[]}},
  "tools": {"web": {"brave|tavily|duckduckgo|perplexity": {"enabled","api_key?","max_results"}},
            "browser": {"anti_detection_enabled","max_profile_size_mb","max_tabs","network_log_max_entries"},
            "disabled?": []},
  "heartbeat": {"enabled": true, "interval": 30},
  "gateway": {"host":"127.0.0.1","port":18789,"auto_start","token?","webhook_enabled": true,"webhook_default_session_key?"},
  "onboarding_completed","pending_first_hatch_mode_prompt?",
  "agent_profiles": [{"id","name","emoji","workspace_path":"agents/<uuid>","model_name","temperature","max_tokens",
      "max_tool_iterations","restrict_to_workspace","vibe?","system_prompt_override?","created_at","last_used_at","is_default"}],
  "active_agent_id?",
  "provider_credentials": {"<providerId>[:suffix]": {"api_key","api_base?","aws_secret_key?","aws_region?","aws_auth_mode?","label?"}},
  "mcp_servers?": [], "email_accounts?": [], "oauth_connections?": []
}
```

**Secrets.** Externalized values are the *string* `{"$ref":"secrets/<name>"}`. The keychain entry is `secret_<name>` (`services/secure_key_store.dart`; the older API uses `api_key_<provider>`). Names in use:
- `provider_cred_<id>`, `provider_cred_<id>_aws_secret`, `gateway_token`
- `channel_telegram_token`, `channel_discord_token`, `channel_slack_bot_token`, `channel_slack_app_token`
- `oauth_token_<connId>`, `profile_<id>`, plus a per-account email password key

**Still plaintext in `config.json`:** `model_list[].api_key`, web-search keys, MCP `bearer_token`/`headers`/`env` (`data/models/mcp_server_config.dart:128-132`), OAuth `client_secret` (`services/oauth_service.dart:68`). `config.json.bak` can also hold pre-migration plaintext keys. A migrator must import these and delete the `.bak`.

`auth_profiles.json` sits beside it.

### 3.2 Sessions: always `workspace/sessions/`, not the agent's workspace

`sessions.json` (+ `.bak`) maps key to:
```jsonc
{"key","sessionId","channelType","chatId","totalTokens","inputTokens","outputTokens","cacheReadTokens?","cacheWriteTokens?",
 "totalCostUsd?","lastActivity":"ISO-8601","modelOverride?","messageCount","displayName?","lastPreview?","thinkingLevel?"}
```
`<sessionId>.jsonl`, one object per line, each `{type,id,parentId?,timestamp(ms),...}`:

| type | fields |
|---|---|
| `session` | `channelType,chatId,sessionKey,forkedFrom?` |
| `message` | `role,content,name?,toolCalls?,toolCallId?` (`toolCalls` are OpenAI shape plus provider extras) |
| `compaction` | `summary,firstKeptEntryId,tokensBefore` |
| `rewind` | `cutoffMessageCount,removedCount` |

`content` is a string or a list of `{type:image,data:<base64>,mimeType}`, `{type:document,data,mimeType,fileName}`, `{type:text,text}`. Legacy `<x>.json` sessions are migrated at SM:789.

**Migration notes**
- Import from the `.jsonl` files, using `sessions.json` only as metadata. Orphaned `.jsonl` files (from the 30-day purge or index loss, defects 7 and 22) still hold recoverable history: the `session` header carries `sessionKey`.
- Apply rewinds **positionally** while reading, not as the current loader does (defect 4).
- Recorded token and cost totals are wrong (defect 12). Import them as "legacy, unreliable" or reset them.
- Error replies are stored as ordinary assistant text with no marker (defect 21).

### 3.3 Agent workspace `agents/<uuid>/`

`AGENTS.md IDENTITY.md SOUL.md USER.md TOOLS.md HEARTBEAT.md BOOTSTRAP.md`, `memory/MEMORY.md`, `memory/YYYY-MM-DD.md`, `state/`, `skills/`, `plugins/`. The following are written to whichever agent is **active**:

| File | Shape |
|---|---|
| `cron/jobs.json` | `[{id,name,task,cron_expression?,interval_seconds?,repeat,enabled,created_at,last_run_at?,next_run_at?,run_count,last_status,last_error?}]` |
| `automation/rules.json` | `[{id,name,description?,condition:{event_type,source_pattern?,payload_field?,operator,value?},task,enabled,created_at,fire_count,last_fired_at?,chain_rule_id?}]` |
| `watcher/watchers.json` | `[{id,name,type,target,interval_minutes,enabled,created_at,last_hash?,last_checked_at?,last_changed_at?,change_count,last_status,last_error?}]` |
| `action_center/items.json` | `[{id,type,priority,title,body,source?,created_at,status,read_at?,metadata?}]` |
| `events/event_log.jsonl` | `{id,type,source,summary,payload,created_at,processed}` |

---

## 4. Defects ranked by user impact

### 4.1 P0

**1. The Stop button permanently disables chat [R].** `APP:1603`, `APP:1646`.
`_forEachCancellable` awaits a completer that only `onDone`/`onError` complete. `cancelProcessing` calls `_activeSubscription.cancel()`, after which neither fires. The `finally` never runs, so `_processing` stays true.
- Observed: 3 s after Stop, on a stream still producing events, `isProcessing == true`; the next `sendMessage` adds nothing and makes no request. The partial answer is not in the transcript (`[user:hello]` only).
- Also affects `startNewSession` (2904), and leaves the overlay and iOS background audio running. Only an app restart recovers.
- Fix:
```dart
Completer<void>? _activeRun;
Future<void> _forEachCancellable(Stream<AgentStreamEvent> s, void Function(AgentStreamEvent) onData) async {
  final done = _activeRun = Completer<void>();
  final sub = _activeSubscription = s.listen(onData,
      onDone: () { if (!done.isCompleted) done.complete(); },
      onError: (Object e, StackTrace st) { if (!done.isCompleted) done.completeError(e, st); },
      cancelOnError: true);
  try { await done.future; } finally { _activeSubscription = null; _activeRun = null; }
}
// cancelProcessing(), after sub.cancel():
if (!(_activeRun?.isCompleted ?? true)) _activeRun!.complete();
```
- Do **not** `await sub.cancel()` there: with a hung HTTP body the generator cannot finish. Also pass a cancel signal to Dio (defect 15) and persist the partial text.

**2. Android has two independent owners of the same files [I].** `isolate_runtime.dart`, `SM._saveStore`, `config.dart:1773`.
Each isolate loads `sessions.json`, `config.json` and `cron/jobs.json` once, then rewrites the whole file from its own memory.
- Telegram creates `telegram:42` in the service isolate; the user sends a chat message; the UI isolate rewrites `sessions.json` without it. The conversation disappears from the index.
- A new bot token, model or API key saved in Settings never reaches the running service, and the service's next save reverts it.
- The UI never shows live channel messages.
- Fix: single owner, section 5. Until then, stop and restart the service after every config save, and make the UI isolate read-only for channel sessions.

**3. Android scheduled jobs are wiped and mostly do not work [R for the wipe, I for the rest].** `cron_service.dart`, `APP:1353`.
The UI isolate never calls `CronService.start()` on Android, so its `jobs` list is empty.
- Observed: `addJob` on an unstarted service with two jobs on disk leaves only `[new]` in `jobs.json`.
- The Agents screen reads that same empty list (`ui/screens/unified_agents_screen.dart:512`).
- The service isolate does not reload, and later writes its stale list back.
- The cron prompt (cron_service.dart:249-255) asks for `channel_sessions` and `send_notification`, which the 13-tool isolate registry lacks, so results reach nobody.

**4. Messages sent after a rewind disappear at the next launch [R].** `SM:600`, `SM:898-975`.
The loader applies the last `rewind.cutoffMessageCount` to the *final* list. Observed: live `[u1,au1,u2,au2,u4,au4]`, reloaded `[u1,au1,u2,au2]`. It happens again on every compaction rebuild. Further faults [I]: off by one when a summary exists (`cutoffIndex` already counts it, then `summaryOffset` is added); a rewind older than the compaction is still applied; the early return skips orphan repair and `_lastEntryId`.
- Fix: replay in order, truncating when a `rewind` row is met:
```dart
for (final e in entries) switch (e.type) {
  case 'message': ctx.add((e.id, toMessage(e)));
  case 'rewind':  final n = e.data['cutoffMessageCount'] as int; if (n < ctx.length) ctx.length = n;
  case 'compaction': final i = ctx.indexWhere((x) => x.$1 == e.data['firstKeptEntryId']);
                     ctx = [(e.id, summaryMessage(e)), if (i >= 0) ...ctx.sublist(i)];
}
```
  This recovers most existing user data too, because the rows are still in the file. Caveat: a cutoff recorded *after* a faulty reload was counted against an already shortened context, so the importer should keep every row and mark the uncertain ones inactive rather than drop them.

**5. Claude loses its system prompt after compaction or on channel messages [R].** `anthropic_provider.dart:273`.
`system = m.content` overwrites on every system message. LOOP adds a second one for channel context, and SM:925 stores the compaction summary as `system`. Observed request: `system = "[Previous conversation summary] s"`; "MAIN PROMPT" is gone. The agent loses its identity, rules and tool guidance.
- Fix: collect system blocks into a list, with `cache_control` only on the stable first block. Better, follow the Hermes invariant: mid-conversation content rides a user message or tool result, never the system prompt (`hermes-agent/agent/AGENTS.md`, "Message-flow invariants").

**6. Replies fail at random in non-English languages [R].** `anthropic_provider.dart:95`, `openai_provider.dart:80`.
`utf8.decode(chunk)` per network chunk. If `ñ`, an emoji or CJK is split across chunks it throws `FormatException`, and the turn dies. Observed on both providers.
- Fix, shared by all SSE providers: `response.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())`. This also removes the quadratic `buffer +=`. Accept `data:` without a trailing space.

**7. One damaged `sessions.json` erases the session list [R].** `SM:755-787`, `atomic_file.dart`.
The parse error is caught, `_storeLoaded` is already true, `.bak` is never read, and the next save writes the near-empty map. Observed: after truncating the file and creating one session, disk holds `[new]`; `.bak` is unparseable because the damaged main file was copied over it.
- Fix: use `readJsonWithBackup`, parse entries one by one, rebuild the index from JSONL headers, and never copy an unparseable file to `.bak`. The same swallow-then-overwrite pattern exists in cron, automation, watcher and action center.

**8. Concurrent saves throw, and can duplicate tool results [R for the throw, I for the duplicate].** `atomic_file.dart:17`.
All writers share one `<path>.tmp`. Observed: 200 writes in batches of four, 150 threw `PathNotFoundException`. `addMessage` locks per session, but `_saveStore` is global. The throw comes after the JSONL append, so the catch at LOOP:705 / LOOP:1269 appends a *second* `tool` row with the same id, which providers reject.
- Fix: one async lock per path plus a unique temp name; coalesce index saves (dirty flag, 250 ms debounce, flush on pause).

**9. A subagent result can poison the parent conversation [R].** `APP:1825-1838`.
The completion listener does an un-awaited `addMessage(user)` even in the middle of a tool round.
- Observed next request: `[user, assistant[c1], user, tool(c1), ...]`. For Anthropic a placeholder assistant is also inserted between `tool_use` and `tool_result`. Those APIs require the pair to be adjacent, so every later turn should fail with 400 (request shape observed; no live API call made).
- Observed after reload: `_repairOrphanedToolUses` (SM:994) adds a synthetic result **and** keeps the real one, giving two `tool(c1)` rows.
- When idle the same message is persisted twice: once by the listener, once by `_streamAgentResponse` (observed).
- Fix: put completions in a per-session inbox drained by the turn runner after the last tool result, as Hermes does with `/steer`. The repair must move a late result into place before synthesizing one.

**10. Scheduled jobs run on the wrong days [R].** `cron_service.dart:402-406`.
With only one of day-of-month/weekday set, the code uses OR, and the `*` side is always true. Observed: `0 9 * * 1` after Tue 2026-12-29 gives **Wed 2026-12-30**. With both set it uses AND (`0 9 13 * 5` gives 2027-08-13) where standard cron uses OR. `1-5,0` passes validation but is misparsed.
- Fix:
```dart
final domAny = fields[2] == '*', dowAny = fields[4] == '*';
final dayOk = domAny || dowAny ? dayMatch && wdayMatch : dayMatch || wdayMatch;
```
  Split on `,` first, then parse `/step`, then the range. Jobs users already created will change days; say so in the release notes.

### 4.2 P1: wrong results, lost work, cost

**11. The fifth concurrent session hangs [R].** `message_queue.dart:81, 163`. Items parked by the global cap of 4 are only drained by a later run of *their own* key. Observed: `s4` still pending with `activeCount == 0`. A cron burst, webhook and two channels are enough. Fix: a global FIFO of runnable keys, pumped whenever a run ends; `_drainNext` must respect the cap.

**12. Token and cost accounting is wrong both ways [R].**
- Streaming passes the *cumulative* usage to `updateTokens` each iteration (LOOP:1168-1178). Five calls of 1010 tokens recorded **15,150 instead of 5,050**.
- OpenAI-compatible streaming records **nothing**: the parser returns at `finish_reason` (openai_provider:172-178) and skips chunks with empty `choices`, but `stream_options.include_usage` sends usage in a later chunk with empty `choices`. Observed `usages=[]`.
- Anthropic `message_start` usage is not read (only `message_delta`, 179) [I].
- Usage from compaction, memory flush, auto-title and the graceful last call is not counted [I].

**13. A truncated tool call runs with empty arguments [R].** `LOOP:2152`. On `finish_reason: length` the partial JSON fails to parse, `{}` is returned, and the tool executes. Observed: tool called with only `__session_key`. Fix: never execute unparseable arguments; return a tool error naming the problem, and treat `length` as its own path.

**14. One empty reply can break the session [R for persistence, I for the rejection].** `LOOP:730, 1314`. Empty assistant content is stored and sent to Anthropic as `{"type":"text","text":""}`, which it rejects. Hermes never stores an empty assistant row. Fix: do not persist it; retry once, then show a clear message.

**15. Cancel does not stop work [I].** No Dio `CancelToken`. The flag is read only when the next event arrives (LOOP:1102). Tools keep running. `_cancelRequested` is keyed by session and cleared when any run starts (844), so a new run un-cancels an old one. On iOS, Stop reaches the UI's `AgentLoop`, not the gateway's. Fix: a `RunHandle{runId, sessionKey, CancelToken}` passed to providers and tools.

**16. The same session can run twice at once [I].** ChatNotifier bypasses the queue; iOS has two queues. Transcripts interleave and pairing breaks. Fix: every run goes through one scheduler.

**17. Repeated compaction forgets the oldest part [R].** `LOOP:1687`. `_filterRealConversation` drops `system` rows, which is how the previous summary is stored. Observed: the second summary request does not contain `SUMMARY-1`. Fix: pass the previous summary explicitly, as Hermes does ("Iterative Re-compression").

**18. Compaction does not run when it is needed [I].**
- Only at turn start, so a long tool loop overflows. No recovery from a context-overflow 400.
- `/compact` uses `defaults.modelName`, not the session agent's model (LOOP:1491), and returns null silently if missing. It is also blocked after three automatic failures (1475), and refuses under 10 messages even if they are huge.
- Kept-entry alignment counts from the tail (1577-1588), which is wrong when rewinds or repaired rows exist.
- `_truncateOldestToolResults` (2351) walks from the end, so it truncates the **newest** results, in memory only.
- Unknown and local models get `ModelCatalog.models.first`, i.e. 200,000 tokens (measured), so an 8k Ollama model never compacts.
- A 2 MB image is estimated at **675,013 tokens** (measured), causing needless compaction and a false context meter. Tool schemas and tool-call arguments are not counted.

**19. Queued messages get duplicate replies [R].** `message_queue.dart:116`. Three quick messages produced replies `[r1, r2, r2]`, and each channel handler sends its own. The first message's reply target wins. Fix: complete coalesced waiters with a "merged" marker and reply once.

**20. API keys can be lost after a keychain failure [R].** `config.dart:1328, 1640`. If the read throws (for example iOS before first unlock), the key becomes `''`, and the next save writes `"api_key": ""` over the reference. Observed with an explicit save. `load()` can also trigger one through identity sync [I]. The keychain item survives, so a repair step can relink `provider_cred_<id>`. Fix: keep the reference in the model, resolve at use, never save an unresolved secret.

**21. Errors are fed back to the model as its own words [R].** `SM:340-356`. The `error` metadata is not persisted. Observed stored row: `assistant: "The API key is invalid or missing..."`. After a restart the bubble loses its Retry action, and `retryLastTurn` resends with that text in context. Fix: a separate `error` row, excluded from context.

**22. Old conversations vanish [I].** Sessions idle 30 days are dropped from the index silently (SM:772); later the disk budget deletes their files. Phase 2 of the budget can also delete transcripts of *known* sessions while keeping their entry, and counts files removed in phase 1 twice (`session_disk_budget.dart:136`). The gateway list hides anything idle for 24 h. Hermes archives instead. Never delete user history without consent.

**23. After compaction the user's visible chat disappears [I].** `loadHistory` renders `getContextMessages`, the model's context, and stamps every bubble `DateTime.now()`. Keep UI history separate from model context, as Hermes does with the `active`/`compacted` columns.

**24. Changing chat during a reply writes into the wrong chat [I].** `_processing` and `state.last` are global to ChatNotifier. After `switchToSession`, deltas edit the other session's last bubble, and tool events index into a list that may be empty. Stop targets the *viewed* key. Fix: a controller family keyed by session, updating by message id.

**25. Subagents [R for status, I for the rest].**
- Kill is cosmetic: the loop never consults `cancelToken`, so the run and its spending continue. Observed: a killed run ends as `error` and still emits a completion.
- `currentSessionKey()` always returns `webchat:<activeAgent>` (APP:639). A subagent spawned from Telegram reports to the in-app chat, and the recursion limit (`spawnDepthFor`) always sees depth 0, so **recursion is unbounded**. Fix: use `args['__session_key']`.
- `/bg` promises a notification but never registers a run, so none arrives (`chat_commands.dart:639-673`). Its result sits in an unlisted-looking `_bg_` session.
- `_runs` is never pruned.

**26. Provider failover [I].** `provider_router.dart`.
- The loop starts at index 1 (`_tryFallbackStream`), so `model_list[0]` is never a fallback and the failed model can be retried.
- Only model, key and base are remapped. AWS credentials, vision, thinking and timeout stay from the first model.
- It can pick live-only models, or silently move a free-model user to a paid one.
- A fallback that fails after emitting text continues with another model, producing spliced output.
- On a permanent error the non-streaming path falls back and the streaming path does not.
- No `Retry-After`, no jitter. A new Dio per request means a new TLS handshake for every tool iteration.

**27. Thinking mode [I].** Signed thinking blocks are dropped, so thinking plus tools is likely to be rejected on the next iteration. `high` sets budget 16000 while the default `max_tokens` is 8192 (LOOP:2254); the budget must be lower than `max_tokens`. `reasoning_effort` is sent only for `^o\d` ids, so newer reasoning models get none.

**28. Tool execution [I].** `tools/registry.dart`.
- A 3-minute `.timeout` (270, 365, 374) abandons but does not stop the tool, and also cuts off tools waiting for the user.
- Streaming tools have no timeout, always report success, and skip `postToolUse` hooks (300).
- Truncation (395) cuts base64 images into invalid JSON and drops `details`.
- `/unsafe` is global. A one-shot override can be consumed by any other session's tool call, and `/unsafe on` sent from an allowed messaging contact disables checks for the whole app, though the reply says "for this session".

**29. Agent switching mixes data [I].** `wsPath()` tools, memory tools and all background services resolve the **active** agent, not the session's agent. After a switch, cron/automation/watcher/action-center write agent A's in-memory list into agent B's file. Fix: resolve by session, and reload services on switch.

**30. Reminders [I].** `cron_service.dart`. LLM failures are returned as text, not thrown, so a one-shot job that fired offline is marked done and removed (262). A job killed mid-run keeps `running` on disk and is skipped forever (223). `_executeJob` writes back a stale copy, undoing an edit or disable made during the run.

**31. Channel error path in the service isolate [I].** `isolate_runtime.dart:221` has no try/catch of its own, but `ChannelRouter._handleIncoming` does (router.dart:203) and sends a generic English message. So this path is safe but unhelpful. WhatsApp registration there is an un-awaited closure (308): if it lands after `router.start()` the adapter never starts, and if it lands during the loop over `_adapters.values`, `start()` throws `ConcurrentModificationError`.

**32. Offline queue never flushes by itself [I].** `channels/router.dart:136-187`. Pending outgoing messages are sent only after a *later successful* send; nothing listens for reconnection. They live in memory and are lost on process death. If a flush fails, the message just delivered is not affected, but order is not guaranteed. Hermes persists this in a delivery ledger.

### 4.3 P2

33. **The last words of a chunk may not show [R].** The 33 ms throttle (APP:2590) has no trailing flush. Observed: text received, bubble still empty 1 s later while the stream was idle. Add a trailing timer.
34. **Live voice [I].** `await liveService.events.first` (APP:3497) has no timeout and can miss the event, leaving "connecting" forever. `_userTranscriptBuffer.clear()` after an await drops speech (`live_agent_loop.dart:184`). Parallel tool calls persist interleaved rows.
35. **Watcher [I].** An HTTP error page counts as a change; body size is unlimited; no SSRF guard; `checking` persisted across a kill blocks it.
36. **Automation [I].** An invalid user regex throws inside `matches` (automation_service.dart:87) and stops the remaining rules. `event_log.jsonl` grows without bound: `prune()` is never called.
37. **Slash commands [I].** `/agents switch <typo>` switches to the *first* agent (`orElse: profiles.first`, chat_commands.dart:458). `/model <typo>` stores an invalid override, and then every turn fails. `/verbose` and `/usage` do nothing. `/status`, `/doctor`, `/context` and `/btw` report the default model, not the agent's.
38. **`copyWith` cannot clear nullable fields [I]**: `GatewayState.lastError` (APP:3039), so `clearError()` is a no-op.
39. **Stale config [I].** `WebSearchTool(config: configManager.config)` and the headless browser capture config by value; new search keys need a restart.
40. **Hooks [I].** `sessionStart` runs only on the non-streaming path (LOOP:422), `sessionStop` on one rare exit (823).
41. **Hardcoded language [I].** One error is in Spanish for all users (LOOP:971); the others are English only.
42. **Privacy [I].** The last four characters of the API key are logged (APP:3407), and `main.dart` prints INFO logs in release builds.
43. **Boot failure [I].** One malformed entry in `config.json` makes `fromJson` throw; the app then shows a text-only error with no recovery.

---

## 5. Performance and energy

| # | Issue | Evidence | Fix |
|---|---|---|---|
| P1 | First screen waits for Firebase, iOS audio, config, **every** transcript, channels, cron, geofence, watchers, skills | `main.dart`, APP:2972, 1314 | `runApp` first; load only the session index; start services after first frame |
| P2 | `contextUsageProvider` watches `chatProvider`, so each flush (up to 30/s) re-estimates the whole context, JSON-encoding images on the UI isolate | APP:263. Measured on this x86 server, AOT: **7.7 ms per 2 MB image per flush**; phones are slower | Cache a token count per message at insert; recompute once per turn |
| P3 | Every flush copies the full message list; image, document and first-run paths have **no throttle**, nor do tool chunks | APP:2098-2504, 2650 | Per-message notifiers; keep one streaming bubble outside the list |
| P4 | String `+=` for streamed text, tool output, SSE buffers and tool arguments | LOOP:1118, 1393. Measured: 20,000 appends **241 ms vs 2.4 ms** with StringBuffer | StringBuffer |
| P5 | `sessions.json` fully rewritten, copied to `.bak` and fsynced per message and again per token update | Measured: 100 messages with 200 sessions, 672 ms, 56 KB rewritten each time | SQLite row update |
| P6 | All transcripts, with base64 images, parsed serially on the UI isolate and kept in RAM | SM load; 5.5 ms to decode one 2.7 MB line | Load on demand; store media as files |
| P7 | The system prompt begins with a sub-second timestamp and is rebuilt every turn, so the cached prefix is lost **between turns** (it can still hit between tool iterations of one turn) | LOOP:2007 | Freeze the prompt per conversation; put the time in the user message. Hermes: "Per-conversation prompt caching is sacred" |
| P8 | Around 100 tool schemas and the full Android UI guide in every request; skills and about 10 files re-read each turn | LOOP `_buildSystemPrompt` | Toolsets chosen at session start; file cache by mtime |
| P9 | Heartbeat is **on by default** every 30 min with a default non-empty task, and also fires at each launch | `heartbeat_runner.dart:41`, config default | Off by default; explain cost when enabling |
| P10 | 1 s uptime timer updating state and Live Activity; 5 s foreground callback with wakelock; 1-min cron and watcher timers | APP:3097; `background_service.dart:281-284` | Compute uptime from `startedAt` in the widget; schedule the next due time only; wakelock during runs only |

---

## 6. Target architecture

### 6.1 One owner
- A single `ClawRuntime` owns config, store, scheduler, tools, channels, cron and gateway. On Android it lives in the foreground-service isolate **when background mode is on**, otherwise in the UI isolate, and never in both. On iOS it is in the main isolate.
- The UI talks to a `RuntimeClient` interface with two implementations: in-process, and over the isolate port or the local gateway. The same interface can serve remote Hermes gateways.
- Tools that need UI or platform plugins are declared "UI-hosted" and invoked by request to the UI client. That is the same shape as offering the phone as a Hermes user device.
- Decide the handover protocol early: when background mode is toggled, the old owner drains runs, closes the store, then the new one opens it. Add a store lock file with owner id.

### 6.2 Scheduler and turn
`RunScheduler.submit(TurnRequest) -> RunHandle{runId, events, cancel()}`:
- one run per session, FIFO, global cap with a fair pump
- per-session inbox (steer messages, subagent results) drained only after a completed tool round
- one implementation of the loop; "non-streaming" is the streaming run, collected

Rules to enforce with tests, taken from `hermes-agent/agent/AGENTS.md`:
- the system prompt is byte-stable for a conversation; compression is the only mutation
- strict role alternation; no empty assistant rows
- `assistant(tool_calls) -> tool... -> user` always adjacent
- compression phases: prune old tool results without an LLM, choose boundaries, structured summary including the previous one

### 6.3 Store
Hermes uses SQLite (`persistence/sqlite/_schema_ddl.py`, `SCHEMA_VERSION = 35`). Adopt the relevant subset, not the whole schema:

```sql
CREATE TABLE sessions(id TEXT PRIMARY KEY, session_key TEXT, source TEXT NOT NULL, chat_id TEXT, profile_name TEXT,
  title TEXT, model TEXT, system_prompt TEXT, parent_session_id TEXT, started_at REAL NOT NULL, ended_at REAL,
  last_activity_at REAL, message_count INT DEFAULT 0, input_tokens INT DEFAULT 0, output_tokens INT DEFAULT 0,
  cache_read_tokens INT DEFAULT 0, cache_write_tokens INT DEFAULT 0, estimated_cost_usd REAL,
  archived INT NOT NULL DEFAULT 0, pinned INT NOT NULL DEFAULT 0);
CREATE TABLE messages(id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL REFERENCES sessions(id),
  role TEXT NOT NULL, content TEXT, tool_call_id TEXT, tool_calls TEXT, tool_name TEXT, timestamp REAL NOT NULL,
  token_count INT, finish_reason TEXT, reasoning_details TEXT,
  active INT NOT NULL DEFAULT 1,      -- 0 after rewind
  compacted INT NOT NULL DEFAULT 0,   -- 1 = shown in the UI, not sent to the model
  display_kind TEXT, message_uid TEXT);
CREATE INDEX messages_session ON messages(session_id, id);
```
- Add tables for cron jobs, the delivery outbox and events. Store media as files by hash and reference them.
- Packages (pub.dev, checked 2026-12-26): `drift` 2.36.0, `sqlite3` 3.9.4, both SDK >=3.10. `sqlite3_flutter_libs` is marked `0.6.0+eol`, so do not add it.
- Migration: import in one transaction, record a marker, **keep the old files** renamed to `legacy-<date>/` for at least one release, verify message counts per session.

### 6.4 Splitting `app_providers.dart` (3,651 lines)

| Lines | Move to |
|---|---|
| 116-250 | `app/di/config_providers.dart`; make ConfigStore observable so `ref.invalidate` is not needed |
| 252-299 | `features/chat/context_usage.dart` |
| 301-820 | `runtime/tools/tool_catalog.dart`, a plain function `buildCatalog(ToolHost)` used by both isolates; removes three late-binding hacks (324, 327, 590) |
| 822-1128 | `app/di/runtime_providers.dart` |
| 1130-1252 | `features/channels/channel_control.dart` |
| 1254-1387 | `runtime/bootstrap.dart`, with explicit start and stop |
| 1389-1495 | `features/chat/chat_message.dart` (immutable, stable ids, status enum) |
| 1499-1587 | `features/chat/active_session.dart`, `features/voice/tts.dart` |
| 1589-2970 | `features/chat/chat_controller.dart`, family by session key. The four near-identical send paths (2098, 2264, 2385, 2553) become one `send(TurnInput)` |
| 2972-2992 | `app/bootstrap_providers.dart` |
| 2994-3223 | `features/gateway/gateway_controller.dart` |
| 3229-3619 | `features/voice/live_session_controller.dart` |
| 3621-3651 | `features/health/` |

### 6.5 Pure Dart core
Create `packages/claw_core` (no Flutter), testable with `dart test`.

**Already pure or nearly:** `message_queue`, `subagent_registry`, `hook_runner`, `live_session_transcript`, `interactive_reply`, `agent_profile`, `atomic_file`, `provider_interface`, Anthropic and OpenAI providers (Dio), cron parsing, `event_bus`.

| Blocker | Remove with |
|---|---|
| `config.dart`: `flutter/foundation`, `path_provider`, email and OAuth services | `AppPaths` injection, `Logger`, plain model classes |
| `model_catalog.dart`: `flutter/material` (IconData) | move icons to a UI map; this also blocks `config` and `token_budget_manager` |
| `error_parser.dart:4`: `dart:ui` locale | return an error code; localize in the UI |
| `session_disk_budget.dart`, `channels/router.dart`: `path_provider` | `AppPaths` |
| `chat_commands.dart`: `share_plus`, sandbox | return an `ExportRequested` effect |
| `agent_loop.dart`: WhatsApp adapter, battery, connectivity, UI automation, `Platform` | `DeviceContext` and `PromptSection` interfaces |
| `secure_key_store.dart` | `SecretStore` interface |

---

## 7. Keep

- Append-only transcript with entry ids and explicit compaction/rewind rows (right idea, wrong replay).
- Tool result persisted **before** the UI event, and the `finally` that stubs unfinished tools (LOOP:1290-1312).
- Provider-neutral content blocks; `ToolCall.extras` round-trip (Gemini signatures); merging of parallel tool results for Anthropic.
- No stream restart after output was emitted (provider_router:166).
- Secrets as references plus keychain; writing the key back as plaintext rather than losing it.
- `HookRunner`; the `ToolRegistry` contract; head-and-tail truncation; `interactive_reply`; the live transcript serializer, which has tests.
- `ChannelRouter`: small, clear, per-adapter error isolation.

---

## 8. Work plan

| Step | Content | Effort |
|---|---|---|
| 1 | Turn the lab reproductions into regression tests; fix defects 1, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 19, 20, 33. Each is local | M |
| 2 | Pairing: inbox for subagent results, repair that relocates late results, no runs outside the queue (9, 16, 25) | M |
| 3 | Android stopgap: restart the service on config save, load cron before any mutation, heartbeat off by default (2, 3, P9) | S |
| 4 | Extract `claw_core`; `RunScheduler`, `RunHandle` with real cancellation, single loop (15, 18, 24, 26-28) | XL |
| 5 | SQLite store and migration (21-23, P5, P6) | L |
| 6 | Single owner runtime and `RuntimeClient` (2, 3, 29-32) | XL |
| 7 | Split `APP`; per-session chat controller; startup (P1-P3) | L |

Steps 1-3 can ship before the redesign. Step 6 should be designed together with the Hermes gateway work, because `RuntimeClient` and the gateway should expose the same session and run events.

## 9. Not verified

- No device or emulator run. The two-isolate findings come from code reading; confirm defect 2 on Android first, since it drives the architecture.
- No live provider calls. Statements that a provider "rejects" a request rest on the request shape plus documented API rules.
- Timings were taken on a shared x86 server, not on phones, and the store benchmark ran under `flutter test` (JIT).
- `bedrock_provider.dart`, UI widgets, and channel adapters other than the router were outside this review.
