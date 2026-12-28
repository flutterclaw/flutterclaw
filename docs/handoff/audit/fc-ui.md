# FlutterClaw UI/UX audit and new information architecture

Date 2026-12-26. Scope: `lib/ui/**` (54 files, about 19.1k lines with `app.dart`), `lib/app.dart`, the chat and gateway notifiers in `lib/core/app_providers.dart` that feed the UI, `lib/l10n/*.arb`, `screenshots/*.png`, README. Paths are relative to `/home/user/flutterclaw` unless they start with `hermes:` (`/home/user/nousresearch/hermes-agent`) or `openclaw:` (`/home/user/openclaw/openclaw`).

**Method and limits.** Every finding comes from reading code and opening the nine screenshots. The app was not run, so nothing here was measured on a device: performance items are code-level smells, contrast figures were computed against the Material 3 baseline surfaces (`#FEF7FF` light, `#141218` dark), and screen-reader findings are inferred from missing semantics. Items marked **[verify]** need a device check.

---

## 1. Verdict

The app is a competent operator console for its own runtime. It is not yet a consumer product, and its information architecture has no place for a second machine, an approval, or a chat older than a day.

Five things matter most:

1. **Onboarding cannot complete with Anthropic, Custom-without-key, or offline.** `auth_page.dart:184-207` validates every non-OpenRouter provider with `Authorization: Bearer` against `{apiBase}/models`. For Anthropic that is `https://api.anthropic.com/models` with a Bearer key. The app's own correct validator uses `/v1/models` with `x-api-key` and `anthropic-version` (`lib/services/provider_key_validator.dart:31-38`) and onboarding does not call it. Continue needs `_keyValidated` (`onboarding_screen.dart:46-51`), so there is no way past. (Read from code; not tried against the live API.)
2. **There is no approval surface at all.** Tools run or are disabled (13 binary switches, `tool_policies_screen.dart`). Both reference products treat approvals as a first-class, cross-device object.
3. **History is lossy and hidden.** The only session list you can open a chat from shows sessions active in the last 24 h (`session_manager.dart:42,143,539`). "New conversation" resets the current one instead of creating another (`app_providers.dart:2903`). Restored messages are all stamped with the current time (`app_providers.dart:2023-2080`).
4. **The chat surface does its most expensive work on every token.** Whole-scaffold rebuild, full Markdown teardown and re-parse, and a full-conversation token estimate, about 30 times a second (section 9).
5. **It looks like stock Material 3 purple on both platforms.** One seed colour, no typography, no native iOS controls, no adaptive layout (`app.dart:14-23`).

**Direction.** Rebuild the shell around four destinations, **Chats, Inbox, Routines, Agents**, with a **machine switcher** in the header and Settings behind it. "This phone" becomes the first machine in a list, not the whole app. Section 12 has the full proposal.

---

## 2. Information-architecture map (as built)

### 2.1 Shell

| Node | Where | Fed by | Notes |
|---|---|---|---|
| Root app, theme, locale | `lib/app.dart:14-68` | `ThemeMode.system`, hard-coded locale list `:45-66` | No in-app theme or language override; Firebase Analytics observer always on `:68` |
| Loading | `app.dart:90-101` | `appInitializedProvider` (`app_providers.dart:2982-2984`) | Waits for `channelStartupProvider`, so channel start delays first paint |
| Init failure | `app.dart:102-113` | same | Raw exception text, no retry, no reset, no export |
| Tab shell | `home_screen.dart:133-173` | local `_currentIndex` | `IndexedStack` keeps 4 tabs mounted; no router, deep links, restoration, or rail |

Tabs: **Chat**, **Channels**, **Agents**, **Settings**.

### 2.2 Onboarding

| Page | Where | State |
|---|---|---|
| 0 Welcome | `onboarding/welcome_page.dart` | static |
| 1 Provider | `onboarding/provider_page.dart` | `ModelCatalog.availableProviders`, auto-advances after 250 ms (`onboarding_screen.dart:265`) |
| 2 Credentials and model | `onboarding/auth_page.dart` | local; live validation, model discovery, OpenRouter search `:848` |
| 3 Accessibility + overlay (Android) | `onboarding/accessibility_page.dart` | `uiAutomationServiceProvider`, `overlayServiceProvider` |
| 3/4 Summary | `onboarding/completion_page.dart` | local; channel flags are always `false` (`onboarding_screen.dart:306-308`) |

### 2.3 Chat tab

| Node | Where | Provider |
|---|---|---|
| Chat screen | `chat_screen.dart` | `chatProvider`, `activeAgentProvider`, `liveSessionProvider`, `activeSessionMetaProvider`, `activeModelSupportsVisionProvider` |
| Title chip and switcher sheet (agents + sessions) | `widgets/session_switcher_chip.dart` | `agentProfilesProvider`, `activeSessionsProvider` (24 h window, `app_providers.dart:1517-1526`) |
| Session row menu: rename, compact, reset | `session_switcher_chip.dart:287-293` | `sessionManagerProvider` |
| Overflow with one item, New conversation, then confirm dialog | `chat_screen.dart:446-461` | `chatProvider` |
| First-hatch dialog (text or voice), not dismissible | `chat_screen.dart:178-204` | config flag |
| Thinking chip and Thinking level sheet | `chat_screen.dart:709-812` | session meta |
| Empty state with 3 chips | `chat_screen.dart:597,680` | none |
| Attach sheet, then photo-source sheet | `input_bar.dart:39-68`, `chat_screen.dart:249-268` | image_picker, file_picker |
| Slash picker (14 commands) | `chat/slash_command_picker.dart`, `chat/slash_commands.dart` | constant |
| Context bar | `input_bar.dart:132,240-258` | `contextUsageProvider` (`app_providers.dart:263-299`) |
| Message menu: copy, speak, select text | `chat/message_bubble.dart` | TTS service |
| Terminal block | `chat/terminal_output.dart` | process stream |
| Live voice overlay | `chat/live_voice_overlay.dart` | `liveSessionProvider` |
| Retry and compaction snackbars; model-unavailable banner | `chat_screen.dart:84-134` | event stream providers |
| Agent-requested browser takeover | `widgets/browser_overlay.dart`, pushed from `app_providers.dart:399-414` | headless browser |

### 2.4 Channels tab

| Node | Where | Provider |
|---|---|---|
| Gateway card: start, stop, restart, URL, uptime | `channels_screen.dart:587-795` | `gatewayStateProvider` |
| WebChat, Telegram, Discord, Slack, Signal, WhatsApp rows | `channels_screen.dart:100-195` | plain `channelRouterProvider` (not reactive) |
| Pairing requests, last item | `channels_screen.dart:196, 442-530` | `pairingServiceProvider`, polled every 10 s |
| Telegram, Discord wizards (2 steps) | `channels/telegram_config.dart`, `discord_config.dart` | config, pairing |
| Slack wizard (3 steps) | `channels/slack_config.dart` | config |
| Signal form | `channels/signal_config.dart` | config |
| WhatsApp page with QR | `channels/whatsapp_config.dart` | live adapter streams |

### 2.5 Agents tab (`unified_agents_screen.dart`)

Active-agent hero `:242`; overflow edit / set default / delete, active agent only `:110-164`; Workspace, Tasks and Skills sheets `:735, :778, :828`; five recent sessions, not tappable `:408-509`; agent picker sheet with Create `:897-946`; file editor sheet `:1008`; cron form `:1821-1958`; ClawHub browser and login `:1244-1302`. Create/Edit agent is `create_agent_screen.dart`.

### 2.6 Settings tab (`settings_screen.dart:53-141`)

Providers & Models (`providers_models_screen.dart`: list `:51`, edit `:475`, set default `:618`, credentials `:772-816`, add provider `:1157`, add model `:1509`, apply dialog `:2066`, OpenRouter search `:2405`), Gateway (`gateway_screen.dart`), MCP servers (`mcp_servers_screen.dart`), Tool policies, Security (one switch plus Unsafe mode), About with "Reset onboarding" (`about_screen.dart:108-154`).

**Absent entirely:** chat search, full history, archive, memory viewer, usage and cost, approvals, notifications settings, voice settings, appearance, language, privacy and analytics consent, backup/export, storage, battery, logs/diagnostics, licences, permission centre, connected clients, remote machines.

**Dead UI code:** `ActionChipRow`, `AppTextStyles` and `SectionCard` have no callers; `AppCard` and `SectionHeader` are used only by `SectionCard`. That is five of the design-system files: the shared components were written, then never adopted.

### 2.7 What the map says

- **Split concepts.** Gateway control exists twice (Channels tab and Settings). Model choice has four places. Switching agents has two implementations with different side effects (`session_switcher_chip.dart:165`, `unified_agents_screen.dart:975-989`).
- **Plumbing sits in prime navigation.** Channels & Gateway is one of four tabs, although it is set up once and rarely revisited. Conversations, the product's main object, have no list screen.
- **Sheets do page work.** File editing, a cron manager and a skill store live in draggable sheets. Apple's guidance is to use alternatives for complex or prolonged flows, and to show one sheet at a time ([HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)).

---

## 3. Journeys and friction

Severity: **B** blocks the job, **H** high, **M** medium.

### 3.1 First run

Path: Welcome, provider, key and model, (Android) accessibility, summary, Home, forced hatch dialog.

| Sev | Friction | Evidence |
|---|---|---|
| B | Anthropic keys are always rejected | section 1, item 1 |
| B | Custom endpoints without a key cannot continue; only Ollama is exempt | `onboarding_screen.dart:48`, `auth_page.dart:133` |
| H | Editing a key after a success leaves `_keyValidated` true, so Continue is enabled with an unvalidated key | `auth_page.dart:105-114` clears only its own state |
| H | The first screen of value requires an API key. There is no "connect to my Hermes or OpenClaw", no sign-in, no demo | `provider_page.dart` |
| H | Android asks for Accessibility and draw-over-apps before the user has sent one message | `accessibility_page.dart:141-160` |
| H | AWS SigV4 "validates" by format and shows a green tick | `auth_page.dart:293-311` |
| M | Welcome sells "Local Gateway" and "Multi-channel" to a person who has not yet met the assistant | `welcome_page.dart:48-64` |
| M | Welcome and Summary are non-scrolling `Column`s with `Spacer`s: large text or landscape will overflow **[verify]** | `welcome_page.dart:16`, `completion_page.dart:46` |
| M | System back exits instead of stepping back; there is no `PopScope` anywhere in the UI | grep |
| M | Key field has no reveal control; errors truncate to one line in red 13 px | `auth_page.dart:434-462, 668-679` |

Target: first reply in under 60 seconds, two decisions, no permission prompt before it is needed.

### 3.2 First message
Suggestions are "What can you do?", `/help`, `/status`: two of three are commands. They should be jobs the phone can uniquely do ("What's on my calendar tomorrow?", "Summarise this PDF", "Remind me every weekday at 8"). Photos send as soon as they are picked, with a canned prompt and no caption or preview; documents send with no caption and only pdf/txt/md (`chat_screen.dart:385`). While a reply streams, new messages are dropped silently (`app_providers.dart:2507`).

### 3.3 Connect a channel
- Discord's token step tells people to get the token "from @BotFather", which is Telegram (`discord_config.dart`, `fromBotFatherHint`). **Wrong instruction.**
- Wizard chrome is English-only: "Step 1 of 2", "Back", "Continue" (`setup_wizard_scaffold.dart:88,120,133`). Android back leaves the wizard and discards input.
- Slack: subtitles are "API key" and "Allowed users" for token steps; no paste button, unlike Telegram.
- WhatsApp: the QR has to be scanned by a phone, and in most cases it is this phone. Offer the pairing-code flow first, QR second **[verify adapter support]**. The large "Apply settings & restart" button sits between the QR and its options (screenshot 2).
- "Allowlist" with an empty list and "Open access" are one tap away with no confirmation on Telegram, Discord and WhatsApp; Slack confirms.
- Someone who messages the bot gets a pairing code; the owner gets no badge or alert, only a row at the bottom of the Channels tab.

### 3.4 Change model
From chat there is no control. The routes are Settings, Providers & Models, row menu, Set default, dialog; or Agents, menu, Edit, dropdown; or typing `/model name`, which confirms success for any string because the name is never checked (`chat_commands.dart:201-206`). Editing a model rebuilds it without `input` and `credentialId`, so **it loses vision support and its credential** (`providers_models_screen.dart:591-601` against `config.dart:58-86`).

### 3.5 Schedule a task
Agents, Tasks, a sheet, then only fixed intervals from 5 minutes to 24 hours (`unified_agents_screen.dart:1913-1933`). "Every weekday at 8" is impossible, although `cron_service` supports cron and one-shot. There is no delivery target, no run history, no "run now". The list does not refresh after add, toggle or delete because `setState` targets the page beneath the sheet (`:552-562, :1958`). Delete is immediate. Empty input returns silently (`:1945`).

### 3.6 Approve something
Not possible. Only channel pairing has approve/reject: icon-only, green/red, at the bottom of a tab. Unsafe mode turns on with no confirmation (`security_settings_screen.dart:53-56`).

### 3.7 Read history
Tap the title, scroll past agents to a list limited to 24 h and labelled with raw session keys (`session_switcher_chip.dart:351-358`). No search. Compacted turns disappear, because the UI loads model context, not the transcript. Every restored message reads as sent now. Reset, with a trash icon, runs with no confirmation from this sheet.

### 3.8 Recover from an error
- Error bubbles offer Retry and at most one link, "Abrir enlace", in Spanish for everybody (`message_bubble.dart:1172`). A 401 should open the key, a 402 billing, a 404 the model picker.
- `clearError()` cannot clear, since `copyWith(lastError: null)` keeps the old value (`app_providers.dart:3193`).
- The watchdog emits `restarting` (`app_providers.dart:3111-3116`), but the UI handles only `retrying` (`channels_screen.dart:604-648`) so the card falls through to "stopped" while it is in fact recovering.
- Startup failure is a dead end (`app.dart:102-113`).

### 3.9 Voice
Dictation (`voice_mic_button.dart`) sends the text as soon as recognition ends, with no chance to correct it (`:66-68`), and shows the live transcript only in a tooltip. When live voice is available it replaces the mic, so those users lose dictation (`input_bar.dart:83-88`). Dictation should fill the composer.

Live voice only appears if the active model's provider is Google (`app_providers.dart:215-238`), with no explanation otherwise. In call: no mute, no speaker route, no captions switch, raw tool names, a 3 s audio pre-roll, 10 px hint text (`live_voice_overlay.dart`).

---

## 4. Heuristic evaluation

Score 0 (broken) to 4 (excellent).

| Dimension | Score | Main evidence |
|---|---|---|
| Hierarchy | 2 | Chat reading order is fine. The first composer control is a terminal icon. Tool noise outranks answers (screenshot 3) |
| Consistency | 1 | Tokens exist but coexist with literals: about 62 numeric `fontSize`, 94 `Colors.*` lines, 59 `Color(0x` lines. Three selection styles. Reset confirms in one place and not in another |
| Empty states | 1 | Shared `EmptyState` used in one screen only. ClawHub failures render as "no skills found" |
| Error states | 1 | 61 snackbars carry most errors, many with raw exceptions; they expire before a long message can be read |
| Loading | 2 | 32 spinners; skeleton exists, but barely used |
| Copy | 1 | Implementation vocabulary: gateway, compaction, heartbeat, hatch, DM policy, stdio, "ultrathink", `IDENTITY.md` |
| Density | 2 | Settings airy, provider forms crowded; 22 uses of 8 to 11 px text |
| One-hand reach | 2 | Session switcher, new chat and Save sit at the top. Composer is good |
| Tablet, foldable, landscape | 0 | No rail, split view or width class; one `LayoutBuilder`. Bubbles use 75 % of window width with no cap |
| Dark mode | 2 | Status tokens have dark values, but screens bypass them |
| Dynamic type | 2 | Text scales; fixed-size controls and non-scrolling pages will clip |
| Contrast | 1 | table below |
| Screen readers | 1 | 3 `Semantics(` in the whole UI, 37 tooltips for 54 icon buttons, 11 bare `GestureDetector`s |
| Reduced motion | 0 | No `disableAnimations` check; 8 repeating animations |
| RTL | 0 | Arabic ships, yet zero `EdgeInsetsDirectional`/`AlignmentDirectional`; 14 physical alignments |

### 4.1 Contrast (computed)

| Element | Ratio | Need | Where |
|---|---|---|---|
| Hint text at 45 % opacity, light / dark | 2.24 / 3.12 | 4.5 | `chat_screen.dart:682`, `tokens.dart` |
| Empty-state subtitle at 70 % | 3.98 | 4.5 | `empty_state.dart:72` |
| Slack purple icon on dark | 1.33 | 3 | `channels_screen.dart:145` |
| `0xFF2E7D32` "Connected" on dark | 3.63 | 4.5 | `channels_screen.dart:364` |
| `Colors.orange` on light | 2.05 | 3 | `chat_screen.dart` model banner, security cards |
| `Colors.green` tick on light | 2.64 | 3 | `auth_page.dart:671` |
| FREE badge, 9 to 10 px | 3.81 | 4.5 | `auth_page.dart:796-805` |
| `statusWarning` light token | 3.60 | 4.5 as text | `semantic_colors.dart` |

Fix at token level: warning light to about `#B54708`; delete opacity-based text colours and use `onSurfaceVariant` as is; brand icons on a fixed neutral tile.

### 4.2 Accessibility must-fix list
1. Send, stop, terminal kill, ^C and fullscreen need labels and 44 pt (iOS) or 48 dp (Android) targets (`input_bar.dart:211-218`, `terminal_output.dart`).
2. Announce streaming politely: one announcement on completion, not one per token.
3. Tool pill, thinking level and security cards need button or radio semantics with selected state.
4. Status must not depend on colour alone: the agent hero dot is always green and reflects nothing (`unified_agents_screen.dart:280-295`).
5. Honour Reduce Motion, Reduce Transparency, Bold Text and Increase Contrast.

---

## 5. Not native

### 5.1 iOS
- Zero Cupertino components (the only mention of "Cupertino" is one line). Material app bar with scroll tint, `NavigationBar` with pill, FAB-style buttons, Material switches, segmented buttons, dialogs, dropdowns, ripple, Material icons, not SF Symbols.
- No Liquid Glass, no floating tab bar, no large titles, no grouped inset lists, no search tab, no context menus.
- "Settings" uses cards; destructive choices use Material dialogs, not action sheets.
- iPad (`TARGETED_DEVICE_FAMILY = "1,2"`) gets a stretched phone. No sidebar, hardware shortcuts or multiple windows (`UIApplicationSupportsMultipleScenes` false).
- `knownRegions` is `en, Base` and there is no `CFBundleLocalizations`: permission prompts are English for all 20 languages, and the App Store will list English only.
- About says "for iOS & Android", and the widget/Live Activity shows tokens and uptime instead of the task.

Both reference mobile apps already require iOS 26: Hermes Mobile iOS 26.0 (`hermes:apps/docs/content/en/user-guide/mobile.md`, FAQ), OpenClaw iOS 26.2 (`openclaw:docs/platforms/ios.md`). FlutterClaw targets 15.5/16.2. Keep a fallback look for older versions, but design for 26 and 27.

### 5.2 Android
- Static purple: no dynamic colour. No Expressive typography, shapes, springs, button groups, or loading indicator.
- No flexible navigation bar, navigation rail or list-detail panes. From targetSdk 36 (Flutter's default here), Android ignores orientation and resize restrictions at 600 dp and wider ([behaviour changes](https://developer.android.com/about/versions/16/behavior-changes-16)), so big-screen layout is mandatory.
- Predictive back: system animations are on for apps targeting 36; the wizard, voice overlay and browser takeover have no `PopScope`, so back drops state.
- `flutterclaw://` is declared on iOS only; Android has no deep link intent filter, share target, app shortcuts, `localeConfig`, or Quick Settings tile.
- Permission load is heavy at install: `QUERY_ALL_PACKAGES`, background location, overlay, accessibility.

### 5.3 Toolkit facts (checked today)

| Fact | Source |
|---|---|
| Material and Cupertino moved to `material_ui` 1.14.0 and `cupertino_ui` 1.1.8. `dart fix --apply --code=migrate_design_widgets` migrates imports; compatibility bridges exist | [material_ui](https://pub.dev/packages/material_ui), [blog](https://flutter.dev/blog/decoupling-material-cupertino) |
| `material_ui` has Expressive support in Button family, IconButton, FAB, `Typography.material2025`, `LoadingIndicator` and `Springs`. The changelog shows no Expressive navigation bar | [changelog](https://pub.dev/packages/material_ui/changelog) |
| `cupertino_ui` changelog lists no Liquid Glass; the Flutter blog says work is under way | [changelog](https://pub.dev/packages/cupertino_ui/changelog) |
| Native glass today comes from third parties: `cupertino_native_better` 2.26.1 and `adaptive_platform_ui` 1.1.0 (both iOS 26+, both handle iPhone Duo) | [1](https://pub.dev/packages/cupertino_native_better/changelog), [2](https://pub.dev/packages/adaptive_platform_ui/changelog) |
| `flutter_markdown` and `flutter_adaptive_scaffold` are discontinued | pub.dev API |

Recommendation: wrap every platform control behind an app-owned layer (`FcTabBar`, `FcToolbar`, `FcSheet`, `FcMenu`, `FcSwitch`, `FcListSection`). iOS 26+ gets real UIKit glass, older iOS gets Cupertino, Android gets `material_ui`. Use glass on navigation and controls only, never on message content. Choosing the package belongs to the design-system spec; the wrapper makes it reversible.

---

## 6. Strings and localisation

### 6.1 Counts (script over the 20 ARB files)

| Measure | Result |
|---|---|
| Keys in `app_en.arb` | 654 |
| Missing or extra keys in any locale | 0 |
| Whole `llmError*` family (20 keys) still English | 8 locales: ar, cs, hi, id, nl, th, tr, vi, so 160 strings, on the most important error surface |
| Values identical to English, brand and technical names excluded | id 34, nl 34, cs 32, tr 26, vi 24, fr 22, th 22, hi 21, ar 20, de 16, es 13, pt 13, pl 12, it 10, uk 3, ja 2, ko 2, ru 2, zh 0. Many are legitimate cognates |
| Keys never referenced in code | 95 (14.5 %) |
| Count messages without plural rules | 10 of 14 (`"{count} runs"`, `"{count} error(s)"`) |
| Hard-coded UI string candidates | 154 by regex, roughly 15 of them false positives. Largest: `providers_models_screen` 54, `auth_page` 34, `chat_screen` 16, `channels_screen` 11, `unified_agents_screen` 11 |

"No missing keys" therefore overstates coverage: the gap is text that never reached ARB, plus slash commands (14 descriptions), notifier strings ("is working…", "(process killed)") and notification titles (`app_providers.dart:397`).

### 6.2 Defects
1. **Spanish in every locale:** `'Abrir enlace'` (`message_bubble.dart:1172`), and icon choice by `contains('demasiado grande')` (`:1068`), which works only in Spanish.
2. **Localised text used as logic:** MCP test result colour uses `startsWith('OK')` (`mcp_servers_screen.dart:472,480`). In ar, hi, ko, th, tr and zh the success text starts with another word, so **success is painted as failure**.
3. English glued plurals: `agent{count, plural, =1{} other{s}}` is hard to translate; use whole sentences.
4. Two generated sets: 21 stale `app_localizations*.dart` files in `lib/l10n/` beside the live `lib/generated/` (`l10n.yaml` output). Delete the first.
5. Dates, times and numbers are formatted by hand (`_timeAgo`, "Expires:"). Use `intl`.

Rule for the rebuild: CI fails on a literal in `Text(`, `tooltip:`, `labelText:` and similar; error identity travels as codes; translators get `@description` with a screenshot reference.

---

## 7. Copy and naming

Hermes has already done this renaming in its redesign (`hermes:apps/desktop/DESIGN.md`, "Terminology: classic vs redesign"). Adopt it, since users will move between the apps.

| Today | New | Why |
|---|---|---|
| Session | **Chat** | Hermes redesign |
| Cron, Task | **Routine** (has a *schedule*) | Hermes redesign; OpenClaw says Automations |
| Gateway, host | **Machine** ("This phone", "Studio Mac") | Hermes redesign |
| Agent, profile | **Agent** | same |
| Artifacts | **Library** | Hermes redesign |
| Tool policies, unsafe mode | **Ask before acting** | Hermes agent settings |
| DM policy | **Who can message** | plain |
| Compact, compacting | **Summarise earlier messages** | plain |
| Reset session | **Start over** (keeps a copy in Archive) | plain and true |
| Vibe | **Personality** | plain |
| Heartbeat | **Check-ins** | plain |
| Temperature, max tokens, tool iterations | under **Advanced** | only operators need them |

Protocol words (`session`, `cron`, `gateway`) stay in code, logs and Developer settings.

---

## 8. Confirmed functional bugs found during the audit

| # | Bug | Where |
|---|---|---|
| 1 | Anthropic cannot be onboarded | `auth_page.dart:184-207` |
| 2 | Editing a model drops `input` and `credentialId` | `providers_models_screen.dart:591-601` |
| 3 | Deleting an agent leaves its workspace on disk: the lookup runs after removal, throws "not found", and the error is swallowed. A privacy bug, because the user was told it was deleted | `unified_agents_screen.dart:1155-1177`, `config.dart:1022-1031` |
| 4 | Creating an agent changes the active agent but never calls `switchToAgent()`, so chat keeps the previous one | `create_agent_screen.dart:664-674` |
| 5 | "Set as default" reports "Switched to" | `unified_agents_screen.dart:1118` |
| 6 | Keyless local providers cannot be saved from Settings | `providers_models_screen.dart:1424,1939` |
| 7 | "Start new sessions" clears only the view | `providers_models_screen.dart:718,2158` |
| 8 | MCP list does not refresh; testing a new server leaves an orphan connection | `mcp_servers_screen.dart:22,99-119,508-519` |
| 9 | Switching chats while a reply streams writes the stream into the newly shown chat: one global run state | `app_providers.dart:1590` and callers |
| 10 | Tool pill shows a green check for failed tools | `message_bubble.dart:531` |
| 11 | Interactive buttons stay active after answering and can send twice | `message_bubble.dart:750-766` |
| 12 | Model output auto-loads remote images, a data-exfiltration channel | `message_bubble.dart:364` |
| 13 | Browser takeover stores a page error but shows only a reload icon, never the reason; it also pushes itself over whatever the user is doing | `browser_overlay.dart:143`, `app_providers.dart:403-414` |
| 14 | `/unsafe`, `/bg`, `/rewind`, `/fork`, `/doctor` exist but are missing from the picker | `chat_commands.dart:96-105`, `slash_commands.dart` |

---

## 9. Performance and energy in the UI

| P | Smell | Where | Fix |
|---|---|---|---|
| P0 | Whole chat `Scaffold` rebuilds on every flush (about 30/s) | `chat_screen.dart:429-437` | Split state: message ids, one streaming tail, run status. Only the tail bubble watches the stream |
| P0 | `ValueKey(text.length)` destroys and re-parses the entire Markdown each flush, plus `jsonDecode` attempts and a new stylesheet | `message_bubble.dart:318-354` | Freeze completed blocks; re-parse only the last open block; parse long finished messages off the UI isolate. The key exists to dodge a `flutter_markdown` assertion on half-open syntax (comment at `:348-351`), so test the replacement renderer with truncated Markdown |
| P0 | Context use re-estimated from the whole conversation at each change | `app_providers.dart:263-299` | Compute at turn end from provider usage |
| P0 | Gateway state changes every second and rebuilds the Channels and Settings tabs even when hidden, plus the Gateway page when open; the Live Activity updates every second | `app_providers.dart:3097,3154-3198` | State on change only; show start time with a system timer text |
| P1 | Image, document and hatch paths update per token with no throttle | `app_providers.dart:2189,2322,2449` | One send path |
| P1 | `jumpTo(maxScrollExtent)` per token on a non-reversed list without keys; focus yanks the reader to the bottom | `chat_screen.dart:147-154,306-315` | Reversed list, stable keys, follow only when already at the end, "Jump to latest" pill |
| P1 | `base64Decode` in `build`, no `cacheWidth` | `message_bubble.dart:861` | File-backed images, decode to display size |
| P1 | Zero `RepaintBoundary`; live voice runs three endless controllers over an 18-sigma `BackdropFilter` above a scrolling chat | `live_voice_overlay.dart:137-156,605` | One controller driven by audio level, opaque or native glass background |
| P1 | 10 s pairing poll forever, mounted or not | `channels_screen.dart:442` | Event stream |
| P1 | `IndexedStack` mounts four heavy tabs at launch | `home_screen.dart:133` | Lazy branches, state kept after first visit |
| P1 | Channel start blocks first paint | `app_providers.dart:2982` | Paint from local DB, start services after |
| P2 | `_LiveDot` pulses until something rebuilds it | `session_switcher_chip.dart:417-420` | Static dot |
| P2 | `debugPrint` per terminal delta | `terminal_output.dart:86-165` | Remove |
| P2 | Health check duplicated on each resume, calling provider endpoints | `home_screen.dart`, `channels_screen.dart:54` | One service with a time-to-live |

Budgets to adopt: no frame above 8.3 ms p90 while streaming on a mid-range phone; zero UI timers when idle; cold start to interactive chat list under 1 s from local data.

---

## 10. What the screenshots show

1. Empty chat: no reason to type anything useful. 2. WhatsApp: action button between QR and settings, four selection colours. 3. Shell: fake macOS window dots on a phone; raw command names. 4. Live Activity: model, 2.5M tokens, uptime, all operator telemetry. 5. Channels: "Not set up" printed twice per row. 6. ClawHub: raw slugs, two search icons in one field, untranslated Chinese descriptions. 7. Add provider: docs URLs as copy, key field below the fold. 8. Files: `IDENTITY.md`, `SOUL.md`, "6 lines". 9. Health insight: the best screen of the set. It shows what the product should lead with: the phone's own data turned into an answer.

They date from March, show an older composer, only light mode, and need replacing for the relaunch.

---

## 11. What remote clients add to the IA

### 11.1 Evidence from the reference products
- **Hermes Desktop** navigation: Chats, Agents (fixed), then Connections, Hermes Market, Library, Routines, Inbox (`hermes:apps/desktop/src/app/chat/sidebar/simplified-global-nav.tsx:834-920`). The sidebar groups chats by machine, then agent. Attention order: approval, input, failure, running, unread (`DESIGN.md`).
- **Hermes device sharing:** "Let <agent> use this computer?" appears on first use, once per agent, Allow or Don't allow, stored on the device. Approval cards state where a command runs, and affected tool rows carry a badge (`hermes:apps/docs/content/en/user-guide/features/execution-on-this-computer.md`; UI in `components/assistant-ui/tool/device-consent.tsx`, `approval-runs-on.tsx`, `user-device-badge.tsx`).
- **Hermes approval answers:** `once`, `session`, `always`, or deny; the backend may withhold session or permanent (`hermes:approval/gate.py:212-217,1184`).
- **Hermes Mobile** notification classes: Agent replies; Approvals & questions; Automations & deliveries; Gateway status. It says device integrations such as Calendar and Health are **not currently enabled** (`mobile.md`). **That is FlutterClaw's opening:** the phone's own capabilities are what it can offer that the official app does not.
- **OpenClaw iOS:** drawer with Chat, Sessions, Files, Usage, Automations and more; one *focused* gateway owns the node role while others stay connected for chat; forgetting a gateway deletes its credentials, cache and queue (`openclaw:docs/platforms/ios.md`, "Multiple Gateways"). Persistent sidebar from 800 pt (300 pt + 500 pt), chat column capped at 760 pt (`openclaw:apps/ios/README.md`, "Adaptive Navigation").
- **OpenClaw chat behaviours worth matching:** offline outbox (50 messages, 48 h), Steer now or Queue next, question cards that lock when answered elsewhere, first answer from any surface wins.

### 11.2 New objects and their home

| Object | Home | Hermes RPC | OpenClaw RPC |
|---|---|---|---|
| Machine | Machine switcher, Settings › Machines | `machine.facts`, `session.info` | connect handshake, `device.pair.*` |
| Agent, remote or local | Agents | `profiles.list/describe/configure` | `agents.list/create/update/delete` |
| Chat | Chats | `session.list/resume/history/title/archive/steer` | `sessions.list/patch/fork/steer/search` |
| Approval | Inbox and in chat | `approval.pending/respond/save_rule` | `exec.approval.list/resolve` |
| Question | Inbox and in chat | `clarify.respond` | `question.list/resolve` |
| Finished routine | Inbox | `inbox.list/read` | `cron.runs` |
| Routine | Routines | `cron.manage/submit/status/cancel` | `cron.list/add/update/run/runs` |
| Skills | Agent › Skills | `skills.manage` | `skills.*` |
| Memory | Agent › Memory | files or config, to confirm | `memory.search` |
| Phone sharing | Machine › What it can use | `user_device` declaration | node capabilities |

These names were found by searching both repos; the protocol audits own their exact shapes.

### 11.3 Rules
1. **Always say where.** Any card that acts names the agent, its machine and where the effect lands: "Runs on this phone", "Runs on Studio Mac".
2. **Consent lives on the phone** and no remote agent can change it.
3. **No cross-machine bleed.** Rows, drafts, unread counts and queues are keyed by (machine, agent, chat).
4. **Offline is a state, not an error.** Show the cached list with "Updated 2 h ago" and queue sends.
5. **Never steal focus.** Browser takeover, approvals and arrivals update badges and cards; the user opens them.
6. **Capability, not brand.** UI is driven by what the connected machine supports. Unsupported rows are absent, or explain which update they need.

---

## 12. Proposed information architecture

### 12.1 Principles
1. A chat with an agent is the product. Where the agent runs is an attribute.
2. Four stable destinations, the same on every platform and machine.
3. One home per concept.
4. Ask at the moment of need: permissions, keys and sharing.
5. The phone's own abilities come first: camera, location, calendar, health, share sheet, voice.
6. Simple by default; Developer settings hold the plumbing.

### 12.2 Structure

```
[Machine switcher: All · This phone · Studio Mac · …]           [profile/settings]
├─ Chats        list → chat → chat details
├─ Inbox (n)    needs you → updates
├─ Routines     list → routine → runs
├─ Agents       list → agent → personality, model, skills, memory, files, permissions
└─ Search       iOS: trailing search tab · Android: search bar on each root
Settings        General · Models & accounts · Machines · This phone · Voice · Notifications
                Privacy & permissions · Appearance · Storage & backup · Help · Developer
```

**Why tabs, not a drawer.** Four frequent, parallel destinations fit Apple's advice to use the smallest useful number of single-word tabs and to consider a bar that adapts to a sidebar ([HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)). On Android a bar becomes a rail with width ([adaptive navigation](https://developer.android.com/develop/adaptive-apps/guides/build-adaptive-navigation)). A drawer, OpenClaw's choice, hides the Inbox, the one place where the user is blocking an agent.

**Why Inbox is a tab.** Waiting agents are the most time-sensitive event in the product. The badge counts only items that need an answer.

**Why Channels is not a tab.** It is setup for one machine: Settings › This phone › Channels, with health problems surfaced in Inbox.

**Why no "Home" dashboard.** It would duplicate Chats and Inbox. OpenClaw Android's Overview is mostly status.

### 12.3 Screens

**P0 = needed for the relaunch; P1 = next; P2 = later.**

| Screen | Contents and behaviour | P |
|---|---|---|
| **Chats** | Pinned, Today, Earlier; avatar, title, last line, time, machine tag when "All" is shown; running, waiting and failed states. Composer docked at the bottom ("Message Molty…"), so a new chat is one tap. Swipe: pin, archive. All history, paged | P0 |
| **Chat** | Section 12.4 | P0 |
| **Chat details** | Agent, model, context use, attachments, where it runs, rename, share, export, archive, start over | P0 |
| **Inbox** | "Needs you": approvals, questions, pairing requests, sign-ins. "Updates": routine results, failures, machine offline. Filter by machine. Allow once from the row; wider scopes only after opening | P0 |
| **Approval detail** | What, why, exact command or edit, agent, machine, where it runs, expiry. Deny, Allow once; "More": this chat, always (shown only if offered) | P0 |
| **Routines** | Next run in plain words, last result, switch. Groups: Needs attention, Scheduled, Paused, Finished | P0 |
| **Routine editor** | Instruction, agent, schedule (once, hourly, daily, weekdays, weekly, monthly, custom), deliver to, model. Plain-language preview. On this phone, say how reliable background timing is | P0 |
| **Routine detail** | Run now, pause, run history, open the chat from a run | P1 |
| **Agents** | Grouped by machine; New agent; duplicate, default, hide | P0 |
| **Agent** | Overview, then Personality, Model, Skills, Memory, Files, What it can use, Ask before acting, Advanced | P0 |
| **Skills** | Installed, catalog, detail with source and requested abilities before install | P1 |
| **Memory** | Readable list of what the agent knows, edit, forget, source chat | P1 |
| **Files / Library** | Full-page browser and editor with unsaved-changes guard; generated files | P1 |
| **Machines** | Machine cards: name, kind, connection, agents, last seen. Add, rename, forget (states exactly what is deleted) | P0 |
| **Add machine** | Scan code · address · setup code · nearby. Detects Hermes or OpenClaw. Explains private-network requirement and errors in words | P0 |
| **Machine detail** | Connection, sign-in, agents allowed to use this phone, role (chat, device), diagnostics | P0 |
| **This phone** | Run agents on this phone (on/off, honest battery text), connected apps, let other apps connect (QR/code), channels, sandbox | P0 |
| **What agents can use** | Matrix by agent: Location, Camera, Calendar, Contacts, Health, Notifications, Files, Terminal sandbox, Screen control. Each Ask, Allow, Off; recent use log | P0 |
| **Channels** | Status list, per-channel detail, who can message | P1 (port as is, restyle) |
| **Models & accounts** | Accounts first, then models; health, default, key rotation under Advanced | P0 |
| **Voice** | Language, voice, speaker, dictation, wake | P1 |
| **Notifications** | Hermes Mobile's four classes, per machine, private previews | P0 |
| **Privacy** | Analytics consent, data locations, permission summary, delete everything | P0 |
| **Appearance** | System/Light/Dark, accent or dynamic colour, text size preview, language | P0 |
| **Usage** | Tokens and cost by day, agent, model | P2 |
| **Storage & backup** | Size by type, export, import, automatic backup | P1 |
| **Help / Developer** | Guides, diagnostics with redaction, logs; MCP servers, ports, tokens, raw config | P1 |

### 12.4 Chat, in detail
- **Header:** agent name, under it the model or "Studio Mac · Connected". Tapping opens Chat details. Trailing: new chat. No overflow with one item.
- **Transcript:** assistant text full width with no bubble, capped at 760 pt; user messages in a tinted bubble. Real timestamps. Jump-to-latest pill.
- **Work:** consecutive tool calls fold into one line, "Checked your calendar and 2 files · 6 s". Expanding shows steps with human names, result and "This phone" badge. Terminal is a detail view, not a fake desktop window.
- **Composer:** plus (Photo, Camera, File, Location, Command), field, mic, send. Attachments stage as chips with captions. The model chip sits in the plus area and in Chat details; long-press send offers Steer now or Queue next. Drafts persist.
- **During a run:** field stays usable; send queues; stop is a separate button.
- **Message actions:** Copy, Reply, Listen, Retry, Edit and resend, Fork from here, Select text, Share. iOS context menu, Android long-press menu plus visible actions on the last reply.
- **Context:** silent until 75 %, then "Earlier messages will be summarised soon".
- **Failures** as cards with the right fix: invalid key → "Update key"; model missing → "Choose model"; out of credit → "Open billing"; rate limit → countdown and "Try another model"; offline → "Will send when connected".
- **Voice:** full-screen call with mute, speaker, captions, end; minimises to a pill. If the model cannot do it, say so and offer one that can.

### 12.5 Onboarding
1. **"Where does your agent live?"** Three choices: *On this phone* · *On my computer or server (Hermes or OpenClaw)* · *Try a demo*.
2a. Phone: choose account, paste key, model preselected, check, chat.
2b. Remote: scan or address, sign in, pick agents, chat.
3. First chat, with suggestions based on what the user allowed.
4. Later, in context: notifications after the first long task; calendar when asked about it; Android screen control only from its own setting, with a plain explanation.

"Continue without checking" is always available when a check fails for network reasons. Every step is reversible, scrollable and localised.

### 12.6 Adaptive layouts
Android breakpoints: compact under 600 dp, medium 600 to 839, expanded 840 to 1199, large 1200 to 1599, extra-large 1600 and up ([window size classes](https://developer.android.com/develop/ui/compose/layouts/adaptive/use-window-size-classes)).

| Window | iOS / iPadOS | Android |
|---|---|---|
| Compact | Floating glass tab bar, search tab; chat pushes | Flexible navigation bar; chat pushes |
| Medium | Tab bar at top, one pane | Rail, one pane; two panes with a vertical hinge |
| Expanded | Sidebar (300 pt) + chat | Rail + list (360 dp) + chat |
| Large and up | Sidebar + list + chat, or chat + inspector | Expanded rail + list + chat + supporting pane |
| Compact height | Side-placed tabs where the system does so (iPhone Duo) | Bar, compact header |
| Tabletop posture | n/a | Transcript above the hinge, composer below; voice call likewise |

Rules: the same functions at each size; selection, scroll and draft survive folding; accessibility text sizes drop back to one pane, as OpenClaw does (`openclaw:apps/ios/Sources/RootTabsNavigation.swift`); keyboard shortcuts for new chat, search, send, stop and next/previous chat.

The tab bar hides inside a pushed chat on compact windows, because the composer needs that edge. This bends the HIG's "keep the tab bar visible" advice, as messaging apps do; it reappears on back.

### 12.7 Outside the app
- **Live Activity / Android ongoing notification:** task, current step, Stop, or "Needs approval". Never token counts.
- **Approval notification** with Deny and Allow once; wider scopes open the app. Private text hidden on the lock screen by default.
- **Share sheet / share target** into a chosen agent. **Siri, Shortcuts, assistant, widget:** Ask, Talk, next routine.
- **Deep links** on both platforms: `chat/{machine}/{id}`, `inbox/{id}`, `routine/{id}`, `connect?…` (always confirm before connecting).

### 12.8 Visual direction
- **Quiet paper, vivid agent.** Neutral surfaces; colour comes from the agent's avatar and one accent. Retire `#6750A4`.
- **Type:** SF Pro and Roboto Flex through system roles; no literal sizes; no text under 11 pt. Monospace only for code.
- **Shape and motion:** iOS system springs and concentric corners; Android Expressive springs and shape changes on send, record and success only. One signature moment: the avatar breathes while working, static under Reduce Motion.
- **Colour roles:** success, warning, danger, info and "needs you", each with container and on-colour for light, dark and high contrast.
- **Identity:** an agent has an avatar (image or emoji) used everywhere, including notifications.
- **Haptics:** send, approval answered, routine finished, error. Nothing else.

---

## 13. Migration of today's screens

| Today | Goes to |
|---|---|
| Session switcher sheet | Chats list and header |
| Channels tab, gateway card, Gateway settings | Settings › This phone |
| Pairing requests | Inbox |
| Agents tab hero and sheets | Agent page sections |
| Tasks sheet | Routines |
| Tool policies, Security | What agents can use; Ask before acting |
| Providers & Models | Models & accounts, plus in-chat model picker |
| MCP servers | Developer › MCP servers (P1: Connections) |
| About › Reset onboarding | Privacy › Delete everything, and Run setup again (separate) |

Remove: the 5 dead design-system files, fake window dots, context bar, first-hatch dialog, staggered settings animation, duplicate l10n files, second gateway screen.

---

## 14. Order of work

1. **Stop the bleeding (S each):** bugs 1 to 8 and 10 to 12, Discord copy, Spanish strings, MCP colour, Reduce Motion.
2. **Foundations (L):** tokens and themes, `Fc*` platform layer, router with deep links and restoration, string lint, golden tests in light/dark/RTL/200 % text at compact and expanded.
3. **State (XL, with the core team):** machine-scoped repositories, per-chat run state, transcript separate from model context, streaming tail provider.
4. **Core screens (XL):** Chats, Chat, Inbox and approvals, Machines, This phone, onboarding.
5. **Then (L):** Routines, Agents, Models, Notifications, Privacy.
6. **Then (L):** iPad and foldable panes, system surfaces, Memory, Skills, Usage.

### Acceptance checks
- New user with an Anthropic key gets a reply in under 60 s.
- Every message ever sent is findable, with its true date.
- An approval raised on any machine is answered from the lock screen in two taps, and clears on all clients.
- VoiceOver and TalkBack complete: first message, approve, create routine.
- Arabic mirrors fully; 200 % text loses no control; no text below 4.5:1.
- Idle with the gateway running: no UI timer, no animation, no per-second Live Activity update.

---

## 15. Open questions
1. Minimum iOS: keep 16 with a fallback look, or follow the reference apps to 26?
2. Does Hermes accept a phone as `user_device`? Its documented contract covers terminal and files from Hermes Desktop. How do location, camera or health get exposed: as that device, as an MCP server, or another way?
3. Can two machines use this phone at once, or does one focused machine own it, as in OpenClaw?
4. Brand: is the FlutterClaw name and claw identity staying, given the move to Hermes?
5. Is the analytics observer wanted at all in a private, on-device assistant? If it stays, consent must come first.
6. Which push path wakes a phone for an approval when the app is closed?
