# FlutterClaw LLM layer: audit, 2026-12 provider state, and target design

Date: 2026-12-26. FlutterClaw HEAD `57fd65b` (2026-06-13, v1.0.19+20). Hermes HEAD `03c5a0cd` (2026-12-26). OpenClaw checkout at `/home/user/openclaw/openclaw`. Paths are relative to `/home/user/flutterclaw` unless they start with `hermes:` or `openclaw:`.

Evidence labels:

- **[R]** reproduced by running code in this audit.
- **[C]** established by reading the code; not executed.
- **[D]** stated by a provider's documentation or live catalog on 2026-12-26 (sources in section 11).

No request was sent to any provider with a key. Statements such as "returns 400" are therefore [D], not observed.

## 1. Conclusions

1. **Anthropic, OpenAI, DeepSeek, Groq, Ollama Cloud and Bedrock all need code or catalog fixes before any of them can be a default.** Anthropic models newer than 4.6 reject what we send (`temperature`, `budget_tokens`). OpenAI's current models need `max_completion_tokens` and, for function calling, the Responses API, which we do not implement. DeepSeek rejects the second turn of a tool loop because we drop `reasoning_content`. Several bundled IDs no longer exist.
2. **Streaming can crash on ordinary text.** Both streaming providers call `utf8.decode` on each network chunk, so an accented letter, CJK character or emoji split across chunks throws `FormatException` [R].
3. **Provider keys are sent to the wrong vendor.** With an Anthropic model active, voice transcription and image generation send the Anthropic key to `api.openai.com` [C]. Fix this first; it is a few lines.
4. **Key rotation does nothing.** The settings UI lets a user add several keys, but `AuthProfileService.resolveApiKey/reportFailure/reportSuccess` have no callers [C].
5. **Replace the layer; do not patch it.** `LlmMessage` cannot carry reasoning state, `LlmStreamEvent` cannot carry reasoning or partial tool arguments, and `LlmRequest` cannot be cancelled. Hermes clients expect `reasoning.delta`, `thinking.delta` and `tool.generating`, so goal 1 (Hermes compatibility) depends on this change. Section 6 has the design, with types that pass `dart analyze`.
6. **Subscription sign-in: ChatGPT yes, Claude no.** OpenAI documents a flow for open-source, locally hosted apps ("Sign in with ChatGPT" plan usage). Anthropic explicitly forbids third-party apps from offering Claude.ai login. OpenRouter PKCE is also available. Nous Portal works with a pasted API key; its OAuth client `hermes-cli` belongs to Hermes, so ask Nous before reusing it.
7. **Model metadata should come from models.dev** plus the Hermes curated manifest, with a bundled snapshot. A trimmed snapshot of ten providers (796 models) is 19 KB gzipped [R].

## 2. Defects

Severity: **S1** security, data loss or crash; **S2** feature broken or wrong bill; **S3** quality, latency or energy.

### 2.1 Fix before anything else (small, independent patches)

| # | Sev | Where | Defect | Fix |
|---|---|---|---|---|
| D1 | S1 | `lib/core/app_providers.dart:950-958` and `:2797-2807` | Transcription: when the base contains `anthropic.com` the base becomes `https://api.openai.com/v1` but the key stays the Anthropic key. The key goes to OpenAI, and transcription always fails. [C] | Resolve a separate transcription credential by provider ID. Never combine a key with a host it was not saved for. |
| D2 | S1 | `lib/tools/image_gen_tools.dart:71-79`, sent at `:87-98` | Same leak for image generation. The default `dall-e-3` (`:61`) was shut down 2026-05-12, so the tool also fails for OpenAI users. [C][D] | As D1. Default `gpt-image-2.6-flare` or `gemini-nano-banana-3`. |
| D3 | S1 | `lib/data/models/config.dart:772-780` | `resolveApiBase` falls back to `https://api.openai.com/v1` for any provider it does not know. A Bedrock entry without a saved base would send the AWS key ID to OpenAI. The current UI normally saves a base, so this is latent. [C] | Throw a typed configuration error. |
| D4 | S1 | `lib/core/providers/anthropic_provider.dart:95`, `openai_provider.dart:80` | `buffer += utf8.decode(chunk)` throws when a multibyte character spans two chunks. [R] | `utf8.decoder.bind(stream).transform(const LineSplitter())`; see `decodeSse` in the appendix. |
| D5 | S2 | `lib/core/agent/agent_loop.dart:1120-1122`, `:1176`, `:2160`; `session_manager.dart:559-575` | Streaming merges usage across iterations into `totalUsage`, then passes that running total to `updateTokens`, which adds it again on every iteration. Five equal iterations are recorded as 15 units. [C] | Pass only the usage of the current iteration. |
| D6 | S2 | `openai_provider.dart:100-109`, `:303` | The request asks for `stream_options.include_usage`, but the final usage chunk has `choices: []`, which is skipped, and the loop has already returned on `finish_reason`. Usage and cost are lost for providers that follow the OpenAI shape. [C] | Read until `[DONE]` or stream end; process `usage` before checking `choices`. |

For D1, the two call sites should use one helper:

```dart
// before
final apiBase = rawBase.contains('anthropic.com') ? 'https://api.openai.com/v1' : rawBase;
return AudioTranscriptionService(apiKey: apiKey, apiBase: apiBase);

// after
final target = credentials.forCapability(Capability.transcription); // (profile, key, baseUrl, model) or null
if (target == null) return null; // UI: "Add a transcription provider", or use on-device speech
return AudioTranscriptionService(target);
```

### 2.2 Anthropic (`lib/core/providers/anthropic_provider.dart`)

| # | Sev | Line | Defect | Fix |
|---|---|---|---|---|
| A1 | S2 | 335 | `temperature` is sent whenever there is no thinking budget. Non-default values are a 400 on Claude 4.7 and later; API version `2026-10-21` rejects any value on every model. | Omit unless `ModelInfo.temperature` is true. |
| A2 | S2 | 338-343 | `budget_tokens` is a 400 on Opus 4.7+, Sonnet 5+, Haiku 5.5 and Fable. | `thinking: {type: adaptive, display: summarized}`; keep the budget only for Haiku 4.5. |
| A3 | S2 | 347 with `model_catalog.dart:334,349,430,441` | The catalog marks Haiku 4.5 and Sonnet 4.5 as adaptive, so we send `effort`, which they reject. | Take efforts from the model catalog (section 6.8). |
| A4 | S2 | stream parser from 110; no field in `provider_interface.dart:117` | `thinking_delta`, `signature_delta` and `redacted_thinking` are discarded and never replayed. Reasoning is lost between tool calls and cannot be shown. | `ReplayState` on the assistant message; `ReasoningDelta` events. |
| A5 | S2 | 298-308 | Consecutive same-role messages get an invented `"..."` turn between them. This pollutes the conversation. | Merge adjacent same-role content instead. |
| A6 | S2 | 382-383 | Cache breakpoints sit at `length-5` and `length-9`, and only on plain user messages. In a tool loop the growing tail is never marked, so only the system prompt is cached. | Hermes placement; section 6.6. |
| A7 | S2 | 199-202, 663-670 | An SSE `error` event is thrown without its type, so `overloaded_error` becomes "unknown" and is not retried. In streaming mode the HTTP error body is an unread `ResponseBody`, so the real message (for example context overflow) never reaches the classifier. | Drain the body with a size cap; classify on `error.type`. |
| A8 | S2 | 648-659 | `refusal`, `pause_turn`, `model_context_window_exceeded` and `schema_enforcement_failed` pass through as unknown strings. | Map: refusal to `contentFilter`; `pause_turn` resends; context exceeded compacts; `schema_enforcement_failed` discards all tool calls and may retry. |
| A9 | S3 | 634-645 | `promptTokens` excludes cached tokens, so the context meter under-reports heavily once caching works. | `Usage.contextTokens = input + cacheRead + cacheWrite`. |
| A10 | S3 | 242-248 | Sends obsolete beta headers (interleaved thinking, effort, PDFs, prompt caching), all now GA or replaced. | Remove. |
| A11 | S3 | tool encoding | No `eager_input_streaming`; large tool arguments arrive in one late burst. | Set it on client tools when streaming to Anthropic itself; validate arguments before running a tool. |

**Append-only history is now a protocol requirement.** On Claude 5.5 and later, a thinking block's signature covers `system`, the tool set and every earlier message. Replaying it after an earlier message changed can return a 400; on Opus 5.6, Sonnet 5.6 and Fable 5.2 that is the default for every account [D]. FlutterClaw rebuilds its system prompt per turn, truncates old tool results and compacts while keeping a tail. The runtime therefore needs these rules:

1. Freeze `system` and `tools` per session; send changing facts (time, battery, location) as appended messages.
2. Truncate a tool result once, before it is first sent, and never again.
3. When compaction rewrites history, drop **all** replayed thinking at that boundary.
4. On a signature 400, strip thinking, remember the rejected fingerprints, retry once (`hermes: agent/anthropic_thinking_replay.py`).
5. Switching model keeps the stored blocks; send them only to a compatible route.

### 2.3 OpenAI-compatible (`lib/core/providers/openai_provider.dart`)

| # | Sev | Line | Defect | Fix |
|---|---|---|---|---|
| O1 | S2 | 236-239, 307-315 | `_isReasoningModel` is `^o\d`. GPT-5.x/6.x therefore get `max_tokens` and `temperature`. | Catalog-driven parameters; `max_completion_tokens` for OpenAI. |
| O2 | S2 | whole class | Chat Completions only. OpenAI states that function calling with GPT-6 Astra and GPT-6.1 Sol requires Responses. An agent app always sends tools. | New `openai_responses` transport, default for OpenAI and xAI. |
| O3 | S2 | stream parser from 100 | `reasoning_content`, `reasoning` and `reasoning_details` are ignored and not replayed. DeepSeek documents a 400 when `tools` are present and earlier `reasoning_content` is missing. | `ReplayState` plus `ReasoningDelta`. |
| O4 | S2 | 100-101 | A chunk with a top-level `error` object (OpenRouter's in-stream error form) is skipped, so the user gets an empty answer. | Classify and throw. |
| O5 | S2 | 150-180 | Tool calls are emitted even when the arguments were cut off (`length`). | Validate JSON and the tool's schema; return an error tool result to the model. |
| O6 | S3 | 85 | Requires `data: ` with a space, which SSE does not. | `decodeSse`. |
| O7 | S3 | 229 | A fixed `HTTP-Referer` goes to every OpenAI-compatible host, including private servers. | OpenRouter profile only. |

### 2.4 Bedrock (`lib/core/providers/bedrock_provider.dart`)

| # | Sev | Line | Defect | Fix |
|---|---|---|---|---|
| B1 | S2 | 335 | The canonical path uses `Uri.encodeFull`, which leaves `:` as is. botocore signs `%3A` for the same URL [R]. IDs ending in `v1:0` (three of the five bundled Bedrock models) should fail with a signature mismatch. The server response was not tested. | Encode each path segment as `[A-Za-z0-9-_.~]` only. |
| B2 | S2 | 145-180 | Event-stream exception frames (`:message-type: exception`) have no `type` field in the payload and are ignored. A throttled stream looks like an empty answer. | Parse headers; map exceptions to `ClassifiedError`. |
| B3 | S2 | 394 | Removes `output_config`, so effort never applies. | Keep it for models that support effort. |
| B4 | S3 | 107, 132, 173 | Copies the whole buffer on each chunk. No CRC check. | Ring buffer with frame-length reads. |
| B5 | S3 | class | Claude through InvokeModel only; no Converse, no session token for temporary credentials. | `bedrock_converse` transport. Prefer Bedrock API keys (`Authorization: Bearer`) on a phone. |
| B6 | S3 | `provider_key_validator.dart:57-59` | SigV4 credentials are reported valid without any check. | One signed read-only call, or say "not verified". |

### 2.5 Routing, retries and credentials

| # | Sev | Where | Defect |
|---|---|---|---|
| R1 | S3 | `lib/core/agent/provider_router.dart:52-61` | Builds a new provider **and a new Dio client for each request**, retry and fallback. Every call opens a new TCP and TLS connection. This is the main avoidable latency and radio cost in this layer. |
| R2 | S2 | same, 196-240 | The fallback chain is implicit: every other configured model from index 1. It can retry the same model, pick a Live-only model, and drops AWS and vision fields. |
| R3 | S2 | same, 163-171 | In streaming, a permanent error is rethrown: no fallback, no `ModelUnavailableEvent`. The non-streaming path does both. |
| R4 | S2 | `error_parser.dart:111-146` | 400 and 413 are "invalid request", so context overflow never triggers compaction. 403 is always "auth". 408, 504, 520-524 are "unknown" and never retried. `Retry-After` is ignored; delays are 1, 2, 4 s without jitter. |
| R5 | S2 | `lib/services/auth_profile_service.dart:131-180` | Dead code (section 1, item 4). Also, the last-used index points into a list whose membership changes, so a failure can penalise the wrong key. |
| R6 | S2 | `config.dart:765-768` | `resolveApiKey` ignores `ModelEntry.credentialId` (`:74`), so the second account of a provider uses the first account's key. |
| R7 | S3 | `lib/core/providers/provider_router.dart` and `lib/core/agent/provider_router.dart` | Two routers with different model-ID handling. The first is used only by the skills helper (`app_providers.dart:1269`). |
| R8 | S3 | `agent_loop.dart:1099-1115` | Cancellation is checked only when the next event arrives. The HTTP request keeps the radio and billing active. `LlmRequest` has no cancel handle. |

### 2.6 Budget, discovery, Live, voice, OAuth, other tools

| # | Sev | Where | Defect and fix |
|---|---|---|---|
| T1 | S2 | `token_budget_manager.dart:51-55` | An unknown model gets the first catalog entry's window (200k). A local 8k model overflows; a 1M model compacts too early. Use `ModelInfo.context`; ask the user for custom endpoints. |
| T2 | S3 | same `:39`; `app_providers.dart:294` | Four characters per token for everything, plus a fixed 25,000-token system prompt. Use the last real `contextTokens` and estimate only what was added since. |
| T3 | S2 | `config.dart:178,196` | Default model `gpt-4o`, which shuts down 2027-01-14. New installs should have **no** default until a provider is connected. |
| T4 | S3 | `agent_loop.dart:2204-2224` | Any message containing the word "think" changes the reasoning effort, silently and only in English. Remove; offer an effort control. |
| T5 | S2 | `model_discovery_service.dart:312-340` | For Google it strips `/openai`, sends a Bearer header and reads `data`. The native endpoint takes `x-goog-api-key` and returns `models`. Discovery is always empty. |
| T6 | S3 | same `:89`, `:201-230`, `:281-300` | No ETag; no context size for Ollama (`/api/show`); Anthropic's `max_input_tokens` and `capabilities` are ignored. |
| T7 | S2 | `gemini_live/live_session_config.dart:33-72` | Setup never requests `inputAudioTranscription` or `outputAudioTranscription`, although the service parses both. No transcript is available to persist. |
| T8 | S2 | same, and `gemini_live_service.dart:160-190` | No `sessionResumption`, `contextWindowCompression` or `goAway` handling. Audio sessions end at 15 minutes and audio plus video at 2 minutes without compression. |
| T9 | S2 | `app_providers.dart:3365`; `model_catalog.dart:549` | Fallback Live model `gemini-2.5-flash-preview-native-audio-dialog` is not in Google's current table. Use `gemini-live-1`. |
| T10 | S3 | `gemini_live_service.dart:55`; `pdf_tool.dart:251` | API key in the URL query, where proxies and logs keep it. Use the `x-goog-api-key` header. |
| T11 | S3 | `gemini_live_service.dart:164-190` | Returns after the first recognised key of a message, so other fields in the same message are lost. |
| T12 | S2 | `pdf_tool.dart:251` with `model_catalog.dart` Google base | Appends `/v1beta/models/...` to a base that already ends in `/v1beta/openai`. Broken URL. Default `gemini-2.0-flash` (`:199`) shut down 2026-06-01. |
| T13 | S2 | `oauth_service.dart:5,131` | OAuth runs in an embedded WebView. RFC 8252 forbids this for native apps and Google rejects it. Use ASWebAuthenticationSession and Custom Tabs (`flutter_web_auth_2` 6.1.0). |
| T14 | S3 | `oauth_service.dart:162-175,221` | Concurrent refreshes are not serialised, which can burn a rotating refresh token. `expires_in as int` throws if a server sends a string. |
| T15 | S3 | `text_to_speech_service.dart:29,119,161` | Starts in `en-US`; `speak` and `synthesizeToFile` overwrite each other's completion handler. |
| T16 | S3 | `audio_transcription_service.dart:36` | `whisper-1` for every host. It shuts down 2027-02-26 and is not in Groq's model list. |
| T17 | S3 | `model_catalog.dart` | Wrong prices: Haiku 4.5 is listed 0.80/4 (actual 1/5) and Opus 4.6 is listed 15/75 (actual 5/25). |
| T18 | S3 | `scripts/verify_openrouter_catalog.py` | Checks two router slugs only. Replace with the snapshot generator and a CI check. |

## 3. Stale IDs, endpoints and parameters

"Fails" means the ID is shut down or absent from the vendor's catalog. "Rerouted" means the vendor silently serves another model.

| Location | Value | State on 2026-12-26 | Replace with |
|---|---|---|---|
| `model_catalog.dart:301,311`, `config.dart:178` | `gpt-4.1`, `gpt-4o` | Works until 2027-01-14 | `gpt-6-luna` or `gpt-6.2-sol` |
| `:321` | `o4-mini` | **Fails** since 2026-10-23 | `gpt-6.1-terra` or `gpt-6-luna` |
| `:349` | `claude-sonnet-4-5-20250514` | **Fails**; this ID never existed. The real Sonnet 4.5 was retired 2026-11-30 | `claude-sonnet-5-6` |
| `:334` | `claude-haiku-4-5-20251001` | Works; previous generation | `claude-haiku-5-5` (a tenth of the price up to 100K prompt tokens) |
| `:363,379` | `claude-sonnet-4-6`, `claude-opus-4-6` | Works | `claude-sonnet-5-6`, `claude-opus-5-6` |
| `:419,430` | Bedrock `...opus-4-5...`, `...sonnet-4-5...` | Deprecated on Bedrock | `global.anthropic.claude-opus-5-6`, `global.anthropic.claude-sonnet-5-6` |
| `:463` | `grok-4-1-fast-non-reasoning` | Retired 2026-05-15 | `grok-4.3` |
| `:454` | `grok-4.20-0309-non-reasoning` | Works | `grok-4.7` |
| `:474,492` | `gemini-2.5-flash`, `gemini-2.5-pro` | **Rerouted** since 2026-12-01 to `gemini-3.5-flash-lite` and `gemini-3.8-flash`; our prices no longer match | `gemini-3.8-flash` |
| `:529` | `gemini-3.1-flash-lite-preview` | **Fails** since 2026-05-25 | `gemini-3.5-flash-lite` |
| `:501,510,519` | `gemini-3.1-pro-preview(-customtools)`, `gemini-3-flash-preview` | Previews, still listed | `gemini-4-neon`, `gemini-3.8-flash` |
| `:538` | `gemini-3.1-flash-live-preview` | Preview, still listed | `gemini-live-1` |
| `:549` | `gemini-2.5-flash-preview-native-audio-dialog` | **Not listed** | `gemini-live-1` |
| `:561,571` | `deepseek-chat`, `deepseek-reasoner` | Not on DeepSeek's model page or models.dev; Hermes treats them as retired | `deepseek-flash`, `deepseek-v4-pro` |
| `:582,591` | `llama-3.3-70b-versatile`, `llama-3.1-8b-instant` | Groq's deprecation page: off for free and developer tiers since 2026-08-16. Its models page still lists them for enterprise | `openai/gpt-oss-120b`, `openai/gpt-oss-20b` |
| Ollama Cloud, `:225-290` | `qwen3.5:35b`, `deepseek-v3.2`, `devstral-2:123b`, `qwen3-coder-next`, `gemini-3-flash-preview` | Not in the current catalog | `glm-5.4`, `deepseek-v4.1-flash`, `gpt-oss:120b` |
| `image_gen_tools.dart:61` | `dall-e-3` | **Fails** since 2026-05-12 | `gpt-image-2.6-flare` |
| `pdf_tool.dart:199` | `gemini-2.0-flash` | **Fails** since 2026-06-01 | `gemini-3.8-flash` |
| `audio_transcription_service.dart:36` | `whisper-1` | Works until 2027-02-26 | `gpt-transcribe`; Groq `whisper-large-v3-turbo` |
| header | `anthropic-version: 2023-06-01` | Accepted | `2026-10-21`, together with A1 and A10 |
| parameter | `max_tokens`, `temperature` on GPT-5+/6 | Rejected or unsupported | `max_output_tokens` (Responses), no temperature |

**Migration of saved configs.** Ship a `model_migrations.json` map (`provider`, `from`, `to`, `effective date`). Apply it on load only when the old ID has failed or is past its date, and tell the user. Hermes does this for xAI (`hermes migrate xai`).

## 4. Current state of each provider

### 4.1 Anthropic: `anthropic_messages`

- Models (USD per million tokens, input/output): `claude-opus-5-6` 4/20, `claude-sonnet-5-6` 2/10, `claude-haiku-5-5` 0.10/0.50 up to 100K prompt tokens and 0.50/2.50 above, `claude-fable-5-2` 8/40. All have 1M context and 128K output.
- Effort: `output_config.effort` from `low` to `max`; the default is `medium` on 5.6 and Haiku 5.5. Thinking text is empty unless `display: "summarized"` is set.
- On 5.5 and 5.6, forced `tool_choice` (`any` or `tool`) and assistant prefill are 400s.
- Caching: at most 4 breakpoints, 5-minute or 1-hour TTL, minimum prefix 512 to 4,096 tokens by model.
- Opus 5.6 and Fable 5.2 require 30-day data retention; for zero-retention accounts use `claude-opus-5-5`.
- Errors: branch on `error.type`; 529 is overloaded, 413 is request too large, 402 is billing.
- `GET /v1/models` returns `max_input_tokens`, `max_tokens` and `capabilities`; prefer it to a static table.

### 4.2 OpenAI: `openai_responses`

- Models: `gpt-6.3-astra` 8/40, `gpt-6.2-sol` 2/10, `gpt-6.1-terra` 1/5, `gpt-6-luna` 0.10/0.50. Context 1.05M, but input is capped at 922K.
- Use Responses with `store: false`. Reasoning items then include `encrypted_content`; return them unchanged and in order. Set `reasoning.summary: "auto"` for display.
- Effort values differ by model: `none` is rejected by 6.x Astra, 6.1 Sol and 6.2 Sol, but accepted by Luna. Clamp to the nearest weaker supported level (`hermes: agent/reasoning_effort.py`).
- `max_output_tokens` includes reasoning. Our default of 8,192 (`config.dart:179`) can be spent before any text; OpenAI suggests reserving at least 25,000.
- Keep Chat Completions for compatible third parties.

### 4.3 Google: `gemini_generate_content` first, Interactions later

- Models: `gemini-3.8-flash`, `gemini-4-neon` (3/15), `gemini-4-hydrogen` and `gemini-helium` (1.5/7.5), `gemini-3.5-flash-lite` (0.3/2.5).
- The Interactions API (`POST /v1beta/interactions`) is GA and recommended for new projects; `generateContent` is "legacy" but fully supported.
- **Decision:** implement native `generateContent`. It is stateless and keeps our append-only model. Interactions stores data by default (55 days on paid projects), so if added later it must send `store: false`.
- Echo thought signatures on the exact part that carried them. Use `parametersJsonSchema` on `v1beta`, which removes our schema stripping.
- Move off `/v1beta/openai`: it hides thinking levels, signatures and native PDF, audio and video input.
- **Live:** `gemini-live-1` for new work; `gemini-4-live` for existing `BidiGenerateContent` integrations. Tools are non-blocking by default on `gemini-live-1`. Connections last about 60 minutes with a `goAway` warning. A client silent for 120 s is closed.

### 4.4 OpenRouter: `openai_chat`

- `openrouter/auto` (2M context, price depends on the chosen model) and `openrouter/free` (200K) both exist.
- Each model entry gives `supported_parameters`, `reasoning.supported_efforts`, `reasoning.mandatory`, price tiers and endpoints. Use these instead of name matching.
- Send `session_id` for sticky routing; without it, cache breakpoints can land on a cold upstream (`hermes: plugins/model-providers/openrouter/__init__.py:126-132`).
- PKCE login: `https://openrouter.ai/auth` with S256, exchange at `/api/v1/auth/keys`. Callbacks must be `https://` or `http://localhost`, or omitted so the user copies a code. Custom schemes are not listed, so `flutterclaw://` should not be assumed to work.

### 4.5 xAI: `openai_responses`

- Base `https://api.x.ai/v1`. `grok-4.7` 2/6 with 500K context; prices double from 200K. `grok-4.3` 1.25/2.50 with 1M.
- Reasoning models always return `reasoning.encrypted_content`. Send `x-grok-conv-id` per session to keep the cache warm (Hermes does this).

### 4.6 DeepSeek, Groq, Mistral, Ollama: `openai_chat` with profiles

- **DeepSeek:** base `https://api.deepseek.com`. Thinking is on by default; `thinking: {type}` plus `reasoning_effort` `low|high|max`. Replay `reasoning_content` from all turns whenever `tools` are sent. Prices double at peak hours (01:00-04:00 and 06:00-10:00 UTC on weekdays).
- **Groq:** `openai/gpt-oss-120b` and `-20b` in production; `qwen/qwen3.8-27b` (preview) for vision. Speech: `whisper-large-v3-turbo`.
- **Mistral:** add as a provider. `mistral-large-4` (0.7/2.1, 1M). `codestral-*` retires 2026-12-31 and `mistral-medium-*` 2027-04-30.
- **Ollama:** cloud `https://ollama.com/v1`, local `http://<host>:11434/v1`. The OpenAI endpoint cannot set context length and ignores `tool_choice`. Read the real context from `/api/show`. A phone can reach a LAN server only with the iOS local-network permission and an explicit cleartext exception for private addresses.

### 4.7 Bedrock: `bedrock_converse`

- Current IDs: `global.anthropic.claude-opus-5-6`, `global.anthropic.claude-sonnet-5-6`, `global.anthropic.claude-haiku-5-5`. The `us.` variants cost about 10% more in models.dev.
- API keys work as `Authorization: Bearer` on Converse. Short-term keys last at most 12 hours; AWS recommends long-term keys only for exploration.
- Both Hermes and OpenClaw use Converse streaming. The separate Mantle endpoint offers Responses and Messages shapes; leave it out of the first version.

### 4.8 Nous Portal: `openai_chat`

- Base `https://inference-api.nousresearch.com/v1`. `/v1/models` is public: HTTP 200 without a key, 435 models [R]. Vendor-prefixed IDs, for example `z-ai/glm-5.3`.
- **API key:** Nous describes the Portal as its "API-key platform" and documents bearer authentication. Offer a pasted key first. OAuth metadata is at `https://portal.nousresearch.com/.well-known/oauth-authorization-server`.
- **OAuth:** Hermes uses device code (`POST /api/oauth/device/code`, client `hermes-cli`, scope `inference:invoke`). Do not present FlutterClaw as `hermes-cli`. Ask Nous for a client ID.
- **When paired with a remote Hermes gateway,** inference runs there and the phone needs no Portal credential.
- Body rules: `session_id` for sticky routing; `reasoning: {enabled, effort}`; no OpenRouter `provider` routing (400). Omit `enabled: false` where the catalog says reasoning is mandatory. Cache TTL of 1 h is honoured. Hermes tags requests with its own client name; use ours or none.

## 5. Subscription login: what is allowed

| Service | Allowed in a third-party app? | Decision |
|---|---|---|
| **Claude Pro/Max** | **No.** "Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials" | API key, Bedrock or an aggregator. Do not port the Claude OAuth paths found in Hermes or OpenClaw. |
| **ChatGPT plan** | **Yes, through the official flow** for open-source and locally hosted apps. Paid or remotely hosted apps must apply | Implement (5.1). |
| **Codex OAuth client, `chatgpt.com/backend-api`** | No clear permission found; OpenAI tells plan-usage apps not to use those endpoints | Do not implement. |
| **GitHub Copilot** | No clear permission found. Hermes moved Copilot out of core to an unsupported plugin | Leave out. |
| **Google consumer login (Gemini CLI, Antigravity)** | Ended or prohibited, according to OpenClaw's docs | API key only. |
| **OpenRouter** | Yes, public PKCE | Implement. |
| **xAI SuperGrok OAuth** | Used by Hermes; terms for other apps not verified | API key; ask xAI. |

### 5.1 Sign in with ChatGPT

FlutterClaw is MIT-licensed and runs on the user's device, which fits the published scope. The docs do not mention mobile apps, so confirm with OpenAI before launch.

1. First sign-in: open the **system** browser at `https://auth.openai.com/api/accounts/authorize` with `client_id=dynamic_agent_client`, `agent_name_hint=FlutterClaw`, a persistent `ext_agent_host_id` (`urn:uuid:...`), `state`, `nonce`, PKCE S256 and `resource=https://api.openai.com/v1`. Scope: `openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`.
2. The redirect must be `http://127.0.0.1:<port>/auth/callback`, not `localhost` and not a custom scheme. Run a short-lived loopback listener. Present the page in a Custom Tab or in-app Safari view so that the app keeps running; verify this on real devices.
3. Save the issued `client_id` from the callback. Exchange at `https://auth.openai.com/api/accounts/oauth/token`. Validate the ID token. Check that `chatgpt.tokens.use.direct` was granted.
4. Models: `GET https://api.openai.com/v1/models`, field `models[]`, where `visibility == "list"`.
5. Inference: `POST https://api.openai.com/v1/responses` with `store: false`, `stream: true`, guidance in `instructions`. Omit `temperature`, `max_output_tokens`, `metadata` and `previous_response_id`.
6. `subscription_sharing_usage_limit_exceeded` means a plan limit: offer another provider, do not retry. `subscription_sharing_user_not_eligible`: stop, do not repeat login.
7. Tokens last one hour and refresh tokens rotate. Serialise refreshes. Keep tokens in Keychain/Keystore on the device; the terms require user-controlled local storage. Never let a remote gateway client use them.

## 6. Target design

### 6.1 Layers

```
AgentLoop / gateway RPC / subagents / isolates
        |  LlmRequest -> Stream<LlmEvent>
   LlmClient            retry, credential rotation, fallback, cancel, usage
        |
   ProviderProfile      identity, auth, base URL, quirks (data plus small hooks)
        |
   LlmTransport         encode body / decode stream for one ApiMode
        |
   LlmHttpClient        one shared native client, connection reuse, cancel
```

This follows Hermes: `ProviderTransport` (`hermes: agent/transports/base.py`) and `ProviderProfile` (`hermes: providers/base.py`). One transport serves many providers. A new OpenAI-compatible provider is one profile file.

The package must not import Flutter, so it can run in the background isolate (`lib/core/runtime/isolate_runtime.dart:86` builds its own router today) and be tested with plain `dart test`. Full core types are in the appendix.

### 6.2 Event mapping

| `LlmEvent` | Hermes gateway | OpenClaw `AssistantMessageEvent` |
|---|---|---|
| `LlmStarted` | `message.start` | `start` |
| `TextDelta` | `message.delta` | `text_delta` |
| `ReasoningDelta` | `reasoning.delta` | `thinking_delta` |
| `ToolCallStarted` | `tool.generating` | `toolcall_start` |
| `ToolArgsDelta` | not sent | `toolcall_delta` |
| `ToolCallReady` | then `tool.start` when executed | `toolcall_end` |
| `LlmCompleted` | `message.complete` | `done` |
| thrown `ClassifiedError` | error form of the turn | `error` |

Event names come from `hermes: tui_gateway/` and `openclaw: packages/llm-core/src/types.ts:479-495`. The gateway report owns the exact payloads.

Two invariants: a stream ends with exactly one `LlmCompleted` or one `ClassifiedError`; and no tool runs before `LlmCompleted` with `finish == toolCalls`.

### 6.3 Error taxonomy and actions

| Reason | Detected by | Action |
|---|---|---|
| `auth` | 401; 403 with auth wording | Refresh OAuth once, else rotate key, else fallback |
| `billing` | 402; quota-exhausted wording in 429 | Rotate at once, then fallback |
| `rateLimit` | 429 | Wait for `Retry-After` if short; otherwise rotate, then fallback |
| `upstreamRateLimit` | aggregator 429 naming the upstream | Fallback model; the key is healthy |
| `overloaded` / `serverError` | 503, 529 / 500, 502 | Backoff, retry, fallback |
| `timeout` / `network` | 408, 504, 520-524, idle timeout, socket error | Retry; if the device is offline, wait for connectivity instead |
| `contextOverflow` | overflow code or wording in 400/413/5xx | Compact once, retry; never fall back first |
| `payloadTooLarge`, `imageTooLarge` | 413 with byte wording; image errors | Shrink images, retry once |
| `modelNotFound`, `modelEntitlement` | 404, entitlement 403 | Fallback; offer a replacement model |
| `dataPolicy` | OpenRouter 404 "data policy" | Show the settings link; do not retry |
| `contentPolicy` | refusal, safety block | Show it; no blind resend |
| `replayInvalid` | thinking signature or `encrypted_content` 400 | Drop replay state once, retry |
| `reasoningMandatory` | 400 on disabled reasoning | Remember per route, resend without it |
| `regionBlocked`, `upstreamBlocked` | 403 region or WAF page | Fallback; the key is healthy |
| `formatError` | other 4xx | Fail; log a redacted request shape |

Port the ordering from `hermes: agent/error_classifier.py:1207` (provider hook, special cases, HTTP status, structured code, message patterns, transport) and its test cases as a JSON fixture.

### 6.4 Retry

- Three attempts per route (Hermes `api_max_retries` default). Hermes waits `min(5 s * 2^(n-1), 120 s)` plus up to 50% jitter. **Proposed mobile values:** 1.5 s base and 30 s cap in the foreground; Hermes values in the background.
- Parse `Retry-After` as seconds or HTTP date, plus `resets_in_seconds` and "try again in 6m0s" body forms. If the wait exceeds 30 s in the foreground, move on instead of sleeping.
- **After text has been shown, never retry silently or switch model.** Finish with an error state that keeps the partial text and offers "Continue". Before any visible output, retry freely.
- When offline, do not burn attempts; wait on connectivity.

### 6.5 Credential pool and fallback

- Key the pool by `(providerId, host)`. A credential can be used only with the host it was saved for. This makes D1-D3 impossible by construction.
- Strategies as Hermes: `fill_first` (default, keeps prompt caches warm), `round_robin`, `random`, `least_used`.
- Cooldowns as Hermes: 5 min after 401, 60 min after 429 or by default, 60 s cap when it is the only credential, and the provider's stated reset time when given.
- Report outcomes by **credential ID**, never by index. Store cooldowns in the database, secrets in Keychain/Keystore.
- Fallback is an explicit ordered list of `(provider, model)` chosen by the user, per agent. Skip routes lacking a needed capability (tools, vision, context size). Emit `LlmRouteChanged`; the UI must show that another model, and possibly another bill, is in use.

### 6.6 Prompt cache planner

Port `hermes: agent/prompt_caching.py`. Four breakpoints: stable system prefix, end of system, and the last two messages that can carry a marker, tool results included. If the system prompt has no stable split, use system plus the last three messages.

- One-shot requests (titles, summaries) get no marker: a cache write costs 1.25x input and nothing reads it.
- TTL: 5 minutes for machine-paced loops, cron, channels and subagents. One hour (2x write) only for human chat with gaps over five minutes.
- Place markers on Anthropic, Bedrock Claude, and Claude or Qwen through Nous and OpenRouter. Other providers cache automatically; send `prompt_cache_key`, `session_id` or `x-grok-conv-id` for affinity.
- Build `system` in two blocks, stable then volatile, sort tools by name and serialise with a fixed key order. Test by comparing the bytes of consecutive requests.

### 6.7 HTTP client, performance and energy

- One `LlmHttpClient` per isolate over `package:http`, with `cupertino_http` 3.3.0 on iOS and `cronet_http` 1.10.3 on Android: HTTP/2 and HTTP/3, connection reuse, system proxies and platform TLS. `cronet_http` needs Flutter 3.44 or later. If other code keeps Dio, `native_dio_adapter` 1.8.0 is a bridge.
- Cancelling closes the socket immediately.
- Replace the 120 s receive timeout with two timers: time to first byte and idle time between events. Reasoning models need longer; Hermes keeps per-model floors in `agent/reasoning_timeouts.py`.
- Coalesce UI deltas to one update per frame. Persist at tool boundaries and completion, not per token.
- Encode images once, off the UI isolate, downscaled to the model's limit. Keep `BlobRef` in history, not base64.
- Use a cheap auxiliary model for titles and compaction, on the same provider unless the user chooses otherwise.

These are design expectations. Measure time to first token, connections per turn and energy per turn before and after.

### 6.8 Model registry

Lookup order: user override, provider's own `/models`, refreshed models.dev, bundled snapshot. The Hermes manifest adds curation (recommended and default flags), not limits or prices.

| Source | URL | Policy |
|---|---|---|
| models.dev | `https://models.dev/api.json` | 7.5 MB, 774 KB gzipped [R]; ETag supported. Refresh at most daily on Wi-Fi, conditional GET, parse in an isolate, store only the trimmed form. Back off 5 min after failure. |
| Hermes manifest | `https://hermes-agent.nousresearch.com/docs/api/model-catalog.json` | About 8 KB. Answers **301** to `nousresearch.github.io`, so follow redirects [R]. Refresh when the picker opens. |
| Provider `/models` | per profile | On connect and on picker open; OpenRouter and Nous include capabilities and prices. |
| Snapshot | `assets/models/snapshot.json.gz` | 796 models from ten providers: 218 KB raw, 19 KB gzipped [R]. Generated in CI, reviewed as a diff. |

Keep a corrupt or failed download from replacing good data. Prices need tiers (Haiku 5.5 above 100K, OpenAI above 272K, xAI above 200K) and must be labelled estimates. models.dev has no Nous provider entry; use Nous `/v1/models`.

### 6.9 On-device models

| Option | Requirement | Strength | Limit |
|---|---|---|---|
| Apple Foundation Models | iOS 26+, Apple Intelligence enabled | No download, no key; tool calling, streaming, guided output; image input from iOS 27 | Small context: 4,096 tokens in the iOS 26 docs. Read `contextSize` at run time |
| Apple Private Cloud Compute | iOS 27, managed entitlement, eligibility | Larger context, more reasoning | Needs network and Apple approval |
| Gemini Nano (ML Kit GenAI Prompt API) | Supported Android devices with AICore | No download by the app; core text and image access is GA | **Foreground only** (`BACKGROUND_USE_BLOCKED`), battery quota, function calling experimental |
| Downloaded models (`flutter_edge_ai` 2.9.6: LiteRT-LM, llama.cpp, ONNX) | iOS 15/16.4, Android 30+, arm64 | Works offline on more devices | Large download, heat and battery; package has one maintainer and 32 likes |

**Position.** On-device models cannot run the full agent: the app itself assumes 25K tokens of system prompt. Use them for titles, notification summaries, voice-intent routing and an "offline assistant" mode with at most five local tools and a short prompt. Never fall back to them silently.

Write a thin Swift/Kotlin bridge for the two system models (`OnDeviceTransport`), since they add no app size and few APIs. Evaluate `flutter_edge_ai` separately as an optional download. Use on-device speech recognition as the default when no transcription provider is set, which also resolves D1 for most users.

## 7. File plan

```
packages/fc_llm/                        pure Dart
  lib/src/model/     message.dart request.dart event.dart usage.dart error.dart
  lib/src/wire/      sse.dart aws_event_stream.dart sigv4.dart json_args.dart
  lib/src/transport/ transport.dart anthropic_messages.dart openai_responses.dart
                     openai_chat.dart gemini_generate_content.dart bedrock_converse.dart
  lib/src/provider/  profile.dart registry.dart profiles/{anthropic,openai,chatgpt_plan,google,
                     openrouter,nous,xai,deepseek,groq,mistral,ollama,bedrock,custom}.dart
  lib/src/runtime/   llm_client.dart retry_policy.dart error_classifier.dart
                     credential_pool.dart fallback_chain.dart prompt_cache_planner.dart effort.dart
  lib/src/catalog/   model_info.dart model_registry.dart models_dev.dart hermes_manifest.dart migrations.dart
  lib/src/http/      llm_http_client.dart
  test/fixtures/     recorded streams per provider, error bodies, request goldens
  tool/              gen_model_snapshot.dart
lib/services/llm_auth/   secure_credential_store.dart loopback_oauth.dart openrouter_pkce.dart
                         chatgpt_plan_auth.dart
lib/services/on_device/  on_device_transport.dart (+ ios/Runner, android/ bridges)
lib/services/live/       gemini_live_client.dart live_session.dart
assets/models/           snapshot.json.gz migrations.json
```

**Delete after migration:** `lib/core/providers/*`, `lib/core/agent/provider_router.dart`, `lib/services/auth_profile_service.dart`, `lib/services/model_discovery_service.dart`, `lib/services/provider_key_validator.dart`, model rows in `lib/data/models/model_catalog.dart`, `scripts/verify_openrouter_catalog.py`. `region_service.dart` can stay a locale default.

### 7.1 Order of work

| Step | Content | Effort | Exit test |
|---|---|---|---|
| 1 | Hotfixes D1-D6, stale IDs and defaults, A1-A3, O1 | S-M | Unit tests per defect; no key reaches a foreign host in a mock-server test |
| 2 | `fc_llm` core types, SSE, HTTP client, `openai_chat`, OpenRouter, Nous, DeepSeek, Groq, Mistral, Ollama, custom | L | Fixture replay at every chunk size; usage recorded |
| 3 | `anthropic_messages`, cache planner, replay state, append-only session rules | L | Ten-step tool loop: identical request prefix; `cache_read` above zero live |
| 4 | `openai_responses` (OpenAI, xAI) | M | Tool loop with encrypted reasoning, `store: false` |
| 5 | Classifier, retry, pool, explicit fallback; switch the agent loop and delete old routers | L | Ported Hermes classifier cases pass |
| 6 | Registry, snapshot, model picker, migrations | M | Airplane-mode first launch shows models |
| 7 | Native Gemini, `gemini-live-1` | M-L | 30-minute voice session with one forced reconnect |
| 8 | Bedrock Converse with API key and SigV4 | M | botocore signature vectors, including IDs with `:` |
| 9 | OpenRouter PKCE, ChatGPT plan login | M | Login, refresh and revoke on real devices |
| 10 | On-device transport | M | Works in airplane mode; clean refusal on unsupported devices |

Session storage must save `ReplayState` with the assistant message from step 2. Old transcripts load with `replay: null`, which is valid. Coordinate this schema with the session-store workstream.

### 7.2 Tests

- **Fixtures:** recorded SSE and event-stream bodies, replayed with 1-byte to 64-KB chunks, with multibyte text, CRLF, comments, in-stream errors and truncation.
- **Request goldens:** one JSON body per provider, model family and effort. These catch unsupported parameters without a network.
- **Prefix stability:** for consecutive turns, `system`, `tools` and earlier `messages` must be byte-identical.
- **Host isolation:** property test that a credential never leaves its saved host, including on redirects.
- **Live smoke:** nightly, opt-in, cheapest model per provider: text, tool call, second turn, cancel.
- **Catalog CI:** weekly snapshot job fails if a default is missing or deprecated.

## 8. Recommended defaults

"Default" is what a new user gets after connecting that provider. "Best" and "Fast" fill the picker. Prices are USD per million tokens, input/output. IDs were checked on 2026-12-26 in the sources named; none was called.

| Provider | Default | Best | Fast / auxiliary | Transport | Checked in |
|---|---|---|---|---|---|
| Nous Portal | `z-ai/glm-5.3` (0.91/2.86) | `anthropic/claude-opus-5.6` | `z-ai/glm-5.3-flash` (0.12/0.40) | `openai_chat` | Nous `/v1/models`; Hermes manifest default |
| OpenRouter | `z-ai/glm-5.3` (0.45/2.00) | `anthropic/claude-opus-5.6` | `z-ai/glm-5.3-flash`; free: `nvidia/nemotron-3-ultra-550b-a55b:free` | `openai_chat` | OpenRouter `/models`; Hermes manifest default |
| Anthropic | `claude-sonnet-5-6` (2/10) | `claude-opus-5-6` (4/20) | `claude-haiku-5-5` (0.10/0.50) | `anthropic_messages` | Anthropic model table; models.dev |
| OpenAI API | `gpt-6.2-sol` (2/10) | `gpt-6.3-astra` (8/40) | `gpt-6-luna` (0.10/0.50) | `openai_responses` | OpenAI docs; models.dev |
| ChatGPT plan | first listed model in the account | user choice | user choice | `openai_responses` | account `/v1/models` |
| Google | `gemini-3.8-flash` (1.5/7.5) | `gemini-4-neon` (3/15) | `gemini-3.5-flash-lite` (0.3/2.5) | `gemini_generate_content` | Google lifecycle table; models.dev |
| Google Live | `gemini-live-1` | `gemini-live-1` | n/a | Live WebSocket | Google Live docs |
| xAI | `grok-4.7` (2/6) | `grok-4.7` | `grok-4.3` (1.25/2.50) | `openai_responses` | xAI models page |
| DeepSeek | `deepseek-flash` (0.15/0.60 off-peak) | `deepseek-v4-pro` (0.66/1.98 off-peak) | `deepseek-flash` | `openai_chat` | DeepSeek pricing page |
| Groq | `openai/gpt-oss-120b` (0.33/0.71) | same | `openai/gpt-oss-20b` | `openai_chat` | Groq models page; models.dev |
| Mistral | `mistral-large-4` (0.7/2.1) | same | `mistral-small-latest` | `openai_chat` | models.dev; Mistral overview (names only) |
| Ollama Cloud | `deepseek-v4.1-flash` | `glm-5.4` | `gpt-oss:20b` | `openai_chat` | models.dev |
| Ollama local | none; list installed models | n/a | n/a | `openai_chat` | `/api/tags`, `/api/show` |
| Bedrock | `global.anthropic.claude-sonnet-5-6` (2/10) | `global.anthropic.claude-opus-5-6` (4/20) | `global.anthropic.claude-haiku-5-5` | `bedrock_converse` | models.dev |
| Transcription | on-device speech | `gpt-transcribe` | Groq `whisper-large-v3-turbo` | `/audio/transcriptions` | OpenAI and Groq docs |
| Images | none until chosen | `gpt-image-2.6-sunburst`; `gemini-nano-banana-3` | `gpt-image-2.6-flare` | per vendor | OpenAI and Google lifecycle pages |

Notes:

- GLM 5.3 is text-only in the OpenRouter and Ollama data. When the user attaches an image, route to a vision-capable auxiliary model or say so; do not drop the image.
- The Mistral model page did not list API IDs; `mistral-large-4` and `mistral-small-latest` come from models.dev.
- `gpt-6.2-sol` rather than Astra as the OpenAI default matches Hermes, and costs a quarter as much.
- Set effort explicitly: `medium` for chat, `low` for channels, cron and subagents, `high` on user request.

## 9. Risks

1. **History editing.** Compaction and tool-result truncation belong to the session layer. If they are not made append-only, Claude 5.6 requests can fail with 400 once thinking is replayed.
2. **Catalog pace.** Most bundled IDs aged out in about six months. Without the registry and migrations this recurs.
3. **ChatGPT plan login on phones** is not covered by the docs; loopback in an in-app browser needs device testing, and the feature is a preview.
4. **Background execution.** iOS suspends the app, so a long reasoning stream can be cut. Persist partial state and offer resume; the native-platform workstream owns background time.
5. **Doc conflicts.** Groq's pages disagree on Llama models. Google's and OpenRouter's prices for `gemini-3.8-flash` differ (1.5/7.5 and 0.825/4.125).
6. **WebFetch extraction.** Several vendor pages were read through a summarising fetch tool. Recheck exact parameters against the page when writing each transport.

## 10. Open questions

1. Will Nous issue FlutterClaw an OAuth client ID, and may a third-party app spend a Portal subscription as well as API credits?
2. Does OpenAI accept a mobile app under the open-source plan-usage flow? What if a paid tier is added later?
3. Which provider leads onboarding: Nous Portal (closest to Hermes) or OpenRouter (keyless PKCE sign-in today)?
4. Is Apple's Private Cloud Compute entitlement available to this developer account?
5. Should Vertex AI and Azure OpenAI be in scope? Neither exists in FlutterClaw today.

## 11. Sources

Fetched 2026-12-26 unless noted.

- **Anthropic:** API reference bundle dated 2026-12-10 (models, thinking, caching, errors, version migration); https://platform.claude.com/docs/en/api/migration-2026-10-21 (referenced by the bundle); https://code.claude.com/docs/en/legal-and-compliance
- **OpenAI:** https://developers.openai.com/api/docs/guides/latest-model , https://developers.openai.com/api/docs/deprecations , https://developers.openai.com/api/docs/guides/reasoning , https://developers.openai.com/api/docs/guides/speech-to-text
- **ChatGPT plan usage:** https://developers.openai.com/siwc/token-sharing-open-source (and `/sign-in`, `/models-and-inference`, `/preview-limitations`), https://openai.com/policies/sign-in-with-chatgpt-terms/ , https://workos.com/blog/sign-in-with-chatgpt-plan-usage-scope (secondary: token lifetimes, error codes)
- **Google:** https://aistudio.google.com/docs/deprecations , `/docs/live-api`, `/docs/live-api/capabilities`, `/docs/live-api/session-management`, `/docs/interactions-overview`, `/docs/thinking`
- **Others:** https://docs.grok.com/docs/models , https://api-docs.deepseek.com/quick_start/pricing , https://api-docs.deepseek.com/guides/thinking_mode , https://console.groq.com/docs/models , https://console.groq.com/docs/deprecations , https://docs.mistral.ai/getting-started/models/models_overview/ , https://docs.ollama.com/api/openai-compatibility , https://openrouter.ai/docs/guides/overview/auth/oauth , https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html
- **Nous:** https://portal.nousresearch.com/llms.txt , https://inference-api.nousresearch.com/v1/models , `hermes: plugins/model-providers/nous/__init__.py`, `hermes: hermes_cli/auth_constants.py:56-70`, `hermes: hermes_cli/auth_device_flow.py:311-326`
- **On-device:** https://developer.apple.com/documentation/updates/foundationmodels , https://developer.apple.com/documentation/foundationmodels/privatecloudcomputelanguagemodel , https://developers.google.com/ml-kit/genai , https://developers.google.com/ml-kit/genai/prompt/android , https://pub.dev/packages/flutter_edge_ai
- **Catalogs:** https://models.dev/api.json , https://openrouter.ai/api/v1/models
- **Hermes:** `apps/docs/content/en/integrations/providers.md`, `developer-guide/provider-runtime.md`, `agent/{error_classifier,retry_utils,prompt_caching,reasoning_effort,anthropic_thinking_policy,anthropic_thinking_replay,models_dev,gemini_urls}.py`, `agent/credential_pool/entries.py:49-99`
- **OpenClaw:** `docs/providers/{anthropic,openai/setup,openai/authentication,github-copilot,google,bedrock,bedrock-mantle}.md`, `packages/llm-core/src/types.ts`

Package versions (pub.dev API): `cupertino_http` 3.3.0, `cronet_http` 1.10.3, `http` 1.7.0, `dio` 5.11.1, `native_dio_adapter` 1.8.0, `flutter_web_auth_2` 6.1.0 (needs Flutter 3.47), `flutter_edge_ai` 2.9.6.

## Appendix: core types

Passes `dart analyze` with no issues on Dart 3.14.4. `decodeSse` was run over a sample with multibyte text, CRLF, a comment, multi-line data and no final newline, at chunk sizes 1 to 8 bytes; every size gave the same events.

```dart
import 'dart:async';
import 'dart:convert';

enum ApiMode { anthropicMessages, openaiResponses, openaiChat, geminiGenerateContent, bedrockConverse, onDevice }

// ---- history ---------------------------------------------------------------
sealed class ContentPart { const ContentPart(); }
final class TextPart extends ContentPart { const TextPart(this.text); final String text; }
final class MediaPart extends ContentPart {
  const MediaPart({required this.mimeType, required this.ref, this.name});
  final String mimeType;
  final BlobRef ref; // file on disk + sha256; base64 is produced only while encoding the body
  final String? name;
}
final class ToolCallPart extends ContentPart {
  const ToolCallPart({required this.id, required this.name, required this.argumentsJson});
  final String id, name, argumentsJson;
}
final class ToolResultPart extends ContentPart {
  const ToolResultPart({required this.callId, required this.parts, this.isError = false});
  final String callId; final List<ContentPart> parts; final bool isError;
}
final class BlobRef { const BlobRef(this.path, this.sha256, this.bytes); final String path, sha256; final int bytes; }

/// Opaque, wire-exact state the provider wants back (thinking blocks + signatures,
/// Responses reasoning items, Gemini thought signatures, reasoning_content).
final class ReplayState {
  const ReplayState({required this.apiMode, required this.host, required this.model, required this.items});
  final ApiMode apiMode; final String host, model;
  final List<Map<String, Object?>> items; // never edited, never re-ordered
}

enum Role { system, user, assistant, tool }
final class LlmMessage {
  const LlmMessage(this.role, this.parts, {this.reasoningText, this.replay});
  final Role role; final List<ContentPart> parts;
  final String? reasoningText; // display only
  final ReplayState? replay;   // assistant only
}

// ---- request ---------------------------------------------------------------
enum Effort { off, minimal, low, medium, high, xhigh, max }
enum CachePacing { none, machine, human } // none = one-shot, machine = 5m, human = 1h when idle > 5m
final class ToolSpec {
  const ToolSpec(this.name, this.description, this.schema);
  final String name, description; final Map<String, Object?> schema;
}
final class LlmRequest {
  const LlmRequest({required this.sessionId, required this.system, required this.messages,
    this.tools = const [], this.effort, this.maxOutputTokens, this.temperature,
    this.pacing = CachePacing.machine, required this.cancel});
  final String sessionId, system;
  final List<LlmMessage> messages; final List<ToolSpec> tools; // sorted by name, frozen per session
  final Effort? effort; final int? maxOutputTokens; final double? temperature;
  final CachePacing pacing; final CancelSignal cancel;
}
final class CancelSignal {
  final _c = Completer<void>();
  Future<void> get onCancel => _c.future;
  bool get isCancelled => _c.isCompleted;
  void cancel() { if (!_c.isCompleted) _c.complete(); }
}

// ---- events ----------------------------------------------------------------
sealed class LlmEvent { const LlmEvent(); }
final class LlmStarted extends LlmEvent { const LlmStarted(this.route, {this.responseId}); final Route route; final String? responseId; }
final class TextDelta extends LlmEvent { const TextDelta(this.text); final String text; }
final class ReasoningDelta extends LlmEvent { const ReasoningDelta(this.text); final String text; }
final class ToolCallStarted extends LlmEvent { const ToolCallStarted(this.index, this.id, this.name); final int index; final String id, name; }
final class ToolArgsDelta extends LlmEvent { const ToolArgsDelta(this.index, this.fragment); final int index; final String fragment; }
final class ToolCallReady extends LlmEvent { const ToolCallReady(this.index, this.call); final int index; final ToolCallPart call; }
final class LlmRetrying extends LlmEvent { const LlmRetrying(this.attempt, this.wait, this.error); final int attempt; final Duration wait; final ClassifiedError error; }
final class LlmRouteChanged extends LlmEvent { const LlmRouteChanged(this.from, this.to, this.reason); final Route from, to; final FailoverReason reason; }
/// Terminal. Exactly one per stream, or the stream ends with a ClassifiedError.
final class LlmCompleted extends LlmEvent {
  const LlmCompleted(this.message, this.finish, this.usage);
  final LlmMessage message; final FinishReason finish; final Usage usage;
}
enum FinishReason { stop, toolCalls, length, contentFilter }

final class Usage {
  const Usage({this.input = 0, this.cacheRead = 0, this.cacheWrite = 0, this.output = 0, this.reasoning = 0});
  final int input;      // uncached input only
  final int cacheRead, cacheWrite, output;
  final int reasoning;  // subset of output
  int get contextTokens => input + cacheRead + cacheWrite; // what the budget meter must use
  int get total => contextTokens + output;
}

// ---- errors ----------------------------------------------------------------
enum FailoverReason { auth, authPermanent, billing, rateLimit, upstreamRateLimit, upstreamBlocked, regionBlocked,
  overloaded, serverError, timeout, network, tls, contextOverflow, payloadTooLarge, imageTooLarge, imageCorrupt,
  modelNotFound, modelEntitlement, dataPolicy, contentPolicy, formatError, replayInvalid, reasoningMandatory,
  incompleteResponse, cancelled, unknown }
final class ClassifiedError implements Exception {
  const ClassifiedError(this.reason, {this.status, this.code, required this.message, this.retryAfter,
    this.retryable = false, this.compress = false, this.rotateCredential = false, this.fallback = false});
  final FailoverReason reason; final int? status; final String? code; final String message;
  final Duration? retryAfter; final bool retryable, compress, rotateCredential, fallback;
}

// ---- transport + profile ---------------------------------------------------
final class Route { const Route(this.providerId, this.model, this.apiMode, this.baseUrl); final String providerId, model; final ApiMode apiMode; final Uri baseUrl; }
abstract interface class WireAuth { Future<Map<String, String>> headers(String method, Uri url, List<int> body); }
final class WireRequest { const WireRequest(this.url, this.headers, this.body); final Uri url; final Map<String, String> headers; final List<int> body; }

abstract interface class LlmTransport {
  ApiMode get apiMode;
  WireRequest encode(LlmRequest request, Route route, ProviderProfile profile, ModelInfo model);
  Stream<LlmEvent> decode(Stream<List<int>> body, Route route);
}
final class ModelInfo {
  const ModelInfo({required this.id, required this.context, required this.maxOutput, this.maxInput, this.efforts = const [],
    this.temperature = true, this.tools = true, this.inputs = const {'text'}, this.price, this.status});
  final String id; final int context, maxOutput; final int? maxInput; final List<Effort> efforts;
  final bool temperature, tools; final Set<String> inputs; final Object? price; final String? status;
}
abstract class ProviderProfile {
  String get id;
  Uri get baseUrl;
  ApiMode apiModeFor(String model);
  Map<String, String> get defaultHeaders => const {};
  Duration get idleTimeout => const Duration(seconds: 180);
  /// Last word on the JSON body: session routing keys, reasoning shape, omitted params.
  void shapeBody(Map<String, Object?> body, LlmRequest request, ModelInfo model) {}
  ClassifiedError? classify(int? status, Map<String, Object?>? body, Map<String, String> headers) => null;
}

// ---- SSE -------------------------------------------------------------------
Stream<({String? event, String data})> decodeSse(Stream<List<int>> body) async* {
  String? event; final data = StringBuffer(); var has = false;
  await for (final line in utf8.decoder.bind(body).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (has) yield (event: event, data: data.toString());
      event = null; data.clear(); has = false; continue;
    }
    if (line.startsWith(':')) continue; // keep-alive comment
    final i = line.indexOf(':');
    final field = i < 0 ? line : line.substring(0, i);
    var value = i < 0 ? '' : line.substring(i + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'data') { if (has) data.write('\n'); data.write(value); has = true; }
    if (field == 'event') event = value;
  }
  if (has) yield (event: event, data: data.toString());
}
```
