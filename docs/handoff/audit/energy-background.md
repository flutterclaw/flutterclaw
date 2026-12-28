# Performance and energy strategy for an always-available on-phone agent gateway

Date: 2026-12-26. Scope: Flutter 3.50.4 / Dart 3.14.4, Android 15/16/17, iOS 26/27.
Paths without a leading slash are relative to `/home/user/flutterclaw`. "Hermes" is `/home/user/nousresearch/hermes-agent`, "OpenClaw" is `/home/user/openclaw/openclaw`.

Evidence labels used below:

- **[source]** read in code or official documentation (path or URL given).
- **[ran]** executed by me on the shared x86 Linux machine (4 cores, noisy). Absolute times are not phone times; ratios are what matters.
- **[inferred]** follows from code and documentation, but not observed on a device.

No device, emulator or battery measurement was made. Nothing here states mAh. The offender ranking is a judgement from wake counts and mechanisms.

---

## 0. Decisions in one page

1. **Android can be a 24/7 gateway; an iPhone cannot.** Android needs a user-enabled foreground service (FGS) with the right type. iOS has no mechanism at all; DTS says "You can't" (section 2.2). On iOS the 24/7 answer is a remote Hermes gateway with the phone paired to it.
2. **Drop the `dataSync` FGS type.** The app now runs as `dataSync|remoteMessaging`, so on Android 15+ it is limited to 6 h per 24 h and cannot start at boot. Use `connectedDevice` (OpenClaw's shipped choice), with `specialUse` as the fallback.
3. **Remove the permanent partial wake lock.** Take a counted, time-limited lease only while an agent turn runs. OpenClaw Android ships with no wake lock at all.
4. **Remove the iOS silent-audio loop.** It burns battery and contradicts App Review 2.5.4.
5. **Zero timers when idle.** Current idle load is about 720 callbacks/h (Android service) plus 3,600/h (UI ticker). Target is 0 app-owned timers with no client, no channel and no turn.
6. **One OS wake for all scheduled work.** Compute the next due time, arm one alarm or job, and coalesce flexible jobs.
7. **Three bugs burn battery and money today.** Fix them before any redesign:
   - Weekly and monthly cron jobs run **every day**: the day rule is inverted [ran].
   - Signal polling has no delay: 591 requests in 2 s against a local server returning 400 [ran].
   - A failing cron job runs again on every 60 s tick, each time with a full LLM turn.
8. **One `EnergyPolicy` decides everything** (section 3). It is pure Dart, table-tested, and an implementation that passes its tests is in Appendix A.

---

## 1. Current offenders, ranked by expected battery impact

### 1.1 Table

| # | Offender | Where | Rate or cost | Why it hurts | Fix |
|---|---|---|---|---|---|
| 1 | Permanent partial wake lock (Android) | `lib/services/background_service.dart:284` `allowWakeLock: true`; plugin `ForegroundService.kt:427-446` (9.2.1) acquires with no timeout for the whole service life | CPU never suspends, 24 h | See 1.2. Also breaches the Play vital (2 h per 24 h) | `allowWakeLock: false` + `WorkLease` (3.4) |
| 2 | Silent audio loop (iOS) | `lib/services/ios_background_audio_service.dart:60-90`; session activated at every launch in `ios/Runner/AppDelegate.swift:28-32,119-141`; started at `lib/services/ios_gateway_service.dart:77-90` | Audio pipeline and process awake 24 h | Keeps every other iOS timer below alive in background; App Review 2.5.4 | Delete (2.2) |
| 3 | Signal hot loop | `lib/channels/signal.dart:87-91` loops with no delay; `:98-111` sends no `timeout` and returns normally on any non-200 | 295 req/s on 400, 456 req/s on an instant 200, loopback [ran]; real rate is bounded by round trip | Radio and CPU never idle. Only affects users who enable Signal | 1.3 |
| 4 | Failed cron job re-runs every minute | `lib/services/cron_service.dart:224` runs if `now > nextRunAt`; `:306` keeps the past `nextRunAt` on failure | up to 60 LLM turns/h per broken job | Radio, tokens, money | 1.3 |
| 5 | Weekly/monthly cron jobs run daily | `cron_service.dart:405-406` | 7 to 30 times the intended LLM turns [ran] | Radio, tokens, money | 1.3 |
| 6 | 1 s UI ticker | `lib/core/app_providers.dart:3097`, `:3131`, `_tickStats` `:3166` | 3,600/h; folds all sessions; pushes a Live Activity update each second | On iOS continues in background thanks to #2 | Compute uptime in the widget from `startedAt`; delete the timer |
| 7 | 5 s service callback | `background_service.dart:281` `repeat(5000)` | 720/h. Each tick rewrites the notification because its text contains seconds | Each update does 2 synchronous `SharedPreferences.commit()` + `startForegroundService` + `notify` (`GatewayNotificationListener.kt:31-46`), so about 34,560 flash commits/day | `ForegroundTaskEventAction.nothing()`; notify on state change only |
| 8 | Uncoordinated channel sockets | Telegram 30 s long poll (`lib/channels/telegram.dart:465`); Discord heartbeat (`discord.dart:380`); WhatsApp 25 s ping (`lib/whatsapp/socket/wa_socket_config.dart:49`, `keepalive.dart:32`); Signal | about 120, 88 and 144 radio wakes/h for the first three | Independent phases, so the radio rarely sleeps on cellular | Section 5 |
| 9 | Heartbeat LLM turn on by default | `lib/data/models/config.dart:642-646` (30 min, enabled); `lib/services/heartbeat_runner.dart:44` runs one at every launch | 48 turns/day + one per launch, each with about 22,000 tokens of tool schemas | Radio, cost | Default off; schedule through section 4; send only the tools needed |
| 10 | Geofencing by position stream | `lib/services/geofence_service.dart:217-220`, permission requested at `:209` | Continuous location, medium accuracy, 50 m filter | Location hardware on for hours | OS geofences (4.6) |
| 11 | Fixed ticks with nothing to do | `cron_service.dart:132`, `lib/services/watcher_service.dart:161`, `ios_gateway_service.dart:218` | 60, 60 and 240/h, even with zero jobs | CPU wakes | Section 4 |
| 12 | Reconnect without backoff policy | Discord fixed 2 s (`discord.dart:158`), Slack fixed 10 s (`slack.dart:152`), Signal fixed 10 s (`signal.dart:95`) | at most 1,800, 360 and 360 attempts/h offline | No jitter, no network check | Section 5.3 |
| 13 | Health check on every resume | `lib/ui/screens/home_screen.dart:47-71`, duplicated at `channels_screen.dart:54` | Calls every provider and channel API per resume | Radio burst each time the app opens | Only when data is older than 15 min or on user pull |
| 14 | Streaming UI rebuild and re-parse | `chat_screen.dart:429-437`, `message_bubble.dart:318-354`, `app_providers.dart:263-299,1699` | whole Scaffold + whole Markdown every 33 ms | CPU and heat while the screen is on | Section 6 |
| 15 | Endless animations and a full-width blur | 1.4 | 60 to 120 frames/s for as long as mounted | GPU + CPU while visible | Section 6.4 |
| 16 | Pairing poll | `channels_screen.dart:442` | 360/h while the tab is mounted, and `IndexedStack` keeps it mounted (`home_screen.dart:133`) | Small | Push from the pairing store |

Policy gap: battery is read only by the agent loop to swap models (`lib/core/agent/agent_loop.dart:916-934`). `lib/services/battery_service.dart` reports 100 % and "charging" when the reading fails, which is the unsafe direction. There is no thermal, low-power-mode or metered-network input anywhere.

### 1.2 Why the wake lock is worse than the docs suggest

Public docs say Doze ignores wake locks (https://developer.android.com/training/monitoring-device-state/doze-standby). AOSP main shows an exemption for processes at foreground-service level:

- `PowerManagerService.setWakeLockDisabledStateLocked` leaves partial wake locks enabled for process states up to `BOUND_FOREGROUND_SERVICE`.
- `NetworkPolicyManager.isProcStateAllowedWhileIdleOrPowerSaveMode` allows network for the same processes.

Consequences:

- Today the FGS plus lock keeps the CPU awake all night. [inferred for real devices]
- A FGS **without** a lock should still have network in Doze. The CPU suspends and an inbound packet wakes it. The wake latency per OEM must be measured on devices.

Play vital (https://developer.android.com/topic/performance/vitals/excessive-wakelock): partial wake locks totalling 2 h or more per 24 h while in background or running a FGS are "excessive". Above 5 % of sessions over 28 days, since 2026-03-01, the app can lose prominent discovery surfaces and get a store-listing warning. The current design exceeds this for any user who leaves the service on.

### 1.3 Immediate bug fixes

**Signal.** The REST server's `timeout` defaults to 1 s, and in `json-rpc` mode the same URL is a WebSocket that answers a plain GET with an error (https://github.com/bbernhard/signal-cli-rest-api/blob/master/src/api/api.go, `Receive`). So a common server setup makes the current loop spin.

```dart
// lib/channels/signal.dart, proposal
final res = await _dio.get(url,
    queryParameters: {'timeout': policy.longPollSeconds}, // 50
    options: Options(receiveTimeout: Duration(seconds: policy.longPollSeconds + 15),
        validateStatus: (_) => true));
if (res.statusCode != 200) throw SignalHttpError(res.statusCode); // goes to backoff
```

Also detect the mode with `GET /v1/about` (field `mode`) and use a WebSocket when it is `json-rpc`. Enforce a floor of 1 s between polls that return faster than their timeout.

**Cron.** On failure, advance `nextRunAt` **before** dispatch (Hermes' rule, see hermes-arch.md section 11), then apply bounded retries (for example 3, after 1, 5 and 15 min). Second bug in the same file: `running` is saved to disk (`:234`) and `_loadJobs` (`:339`) does not reset it, so a job killed mid-run is skipped forever at `:223`. Store a lease with expiry instead of a status.

**Cron day fields.** `cron_service.dart:405-406` has the day rule inverted: it uses AND when both day fields are set and OR when only one is. Since `*` counts as a match, `0 9 * * 1` (Mondays) and `0 9 15 * *` (the 15th) both return **every day** [ran]. A weekly job therefore costs 7 times and a monthly job about 30 times the LLM turns the user asked for. Standard cron: if one field is `*`, use the other; if both are set, either may match.

```dart
final dayOk = switch ((fields[2] == '*', fields[4] == '*')) {
  (true, true) => true,
  (true, false) => wdayMatch,
  (false, true) => dayMatch,
  (false, false) => dayMatch || wdayMatch,
};
```

**Geofence (minor).** `geofence_service.dart:282-283` assigns `lastState` and then compares it with the same value, so a state change that fires no event (first fix, debounced transition) is not saved to disk. Compare before assigning.

### 1.4 Endless animations

`lib/ui/widgets/status_dot.dart:53`, `empty_state.dart:113`, `session_switcher_chip.dart:420`, `chat/typing_indicator.dart:21`, `chat/terminal_output.dart:415`, `chat/live_voice_overlay.dart:140,147,155`. The only `BackdropFilter` in the app is at `live_voice_overlay.dart:606` (sigma 18), behind three repeating controllers.

A pulsing `StatusDot` and a `TypingIndicator` each request a frame on **every** vsync: 313 of 313 pumps in 5 s of idle. A static dot requests 0. [ran, section 7.2]

### 1.5 Service lifecycle faults (Android)

- **6 h limit.** The plugin calls `startForeground` with `FOREGROUND_SERVICE_TYPE_MANIFEST`, that is both manifest types (`android/app/src/main/AndroidManifest.xml:55`). `targetSdk` is Flutter's default, 36. `dataSync` allows 6 h per 24 h for target 35+; the timer resets when the user opens the app (https://developer.android.com/develop/background-work/services/fgs/timeout).
- **Restart loop.** After the limit the plugin stops the service, and `allowAutoRestart` (default true, not set by the app) arms a 5 s alarm. If the app is exempt from battery optimisation this probably repeats every 5 s; if not, the gateway stays dead. [inferred]
- **Boot.** `autoRunOnBoot: true` (`:282`) cannot work with `dataSync`: `BOOT_COMPLETED` receivers may not launch that type (https://developer.android.com/about/versions/15/behavior-changes-15#fgs-boot-completed). It throws `ForegroundServiceStartNotAllowedException`.
- **Split runtime.** Channels and cron run in the service isolate; heartbeat, automation, watchers and geofences run only in the UI isolate (`app_providers.dart:1314-1385`). They silently stop when the UI engine dies. See fc-core.md section 2.1 for the single-runtime target.

---

## 2. Availability model and how to say it

### 2.1 Android

| Tier | Mechanism | What really works | Limits to disclose |
|---|---|---|---|
| **Always on** (opt in) | FGS `connectedDevice`, started by the user, notification always visible | Gateway, channels, cron, node commands, 24/7. Survives Doze network limits | OEM battery managers can still kill it; force stop ends it until the app is opened; LAN permission needed on Android 17 |
| **While in use** (default) | Runtime in the app process; short FGS only during a turn | Everything while open; the current turn finishes after leaving | Remote clients see the node go offline |
| **Scheduled only** | One alarm/WorkManager job, no persistent service | Cron, watchers, reminders, within OS quotas | Not reachable; delays from minutes to hours in low standby buckets |

**FGS type choice**

| Type | 24/7 | Boot start | Fit | Verdict |
|---|---|---|---|---|
| `connectedDevice` | no timeout listed | allowed | Docs: interaction with external devices over Bluetooth, NFC, IR, USB or **network**. Needs one prerequisite, e.g. `CHANGE_NETWORK_STATE` | **Primary.** OpenClaw ships it (`apps/android/app/build.gradle.kts:408,412`). Play wants a video of the user pairing a device in the app: QR pairing with a Hermes/OpenClaw client shows exactly that |
| `specialUse` | no timeout listed | allowed | Free text subtype, reviewed by Play | **Fallback** if `connectedDevice` is refused |
| `remoteMessaging` | no timeout listed | allowed | Text messages moved between devices | Weak: an LLM gateway is not message continuity |
| `dataSync` | 6 h per day | no | User-initiated transfer | **Remove** |
| `microphone` | while-in-use | no | Real voice session only | Add at runtime only during voice, as OpenClaw does |

Sources: https://developer.android.com/develop/background-work/services/fgs/service-types, https://support.google.com/googleplay/android-developer/answer/13392821, https://support.google.com/googleplay/android-developer/answer/16559646. The policy also requires that a FGS be user-initiated or perceptible, stoppable by the user, and run only as long as needed. So: never auto-start the service on first launch, and always show "Stop" in the notification.

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE"/>
<uses-permission android:name="android.permission.CHANGE_NETWORK_STATE"/>
<uses-permission android:name="android.permission.ACCESS_LOCAL_NETWORK"/> <!-- target 37 -->
<service android:name="ai.flutterclaw.GatewayService"
    android:foregroundServiceType="connectedDevice|microphone" android:exported="false"/>
```

Pass the exact type at start: `ServiceCompat.startForeground(this, id, n, FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)`.

**Service implementation.** Prefer a small native `GatewayService` (as in OpenClaw's `NodeForegroundService.kt`: START_STICKY, LOW importance channel, notify on state change only) hosting a headless Flutter engine. Upgrading `flutter_foreground_task` 9.2.1 to 11.0.3 is an acceptable first step, but it still acquires its lock without timeout when `allowWakeLock` is true (`ForegroundService.kt:428-433` in 11.0.3), so set that to false in either case. Set `allowAutoRestart` explicitly.

**Battery optimisation.** `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` is declared but unused in Dart. Google lists "task automation" as an acceptable case for the exemption, but a direct request dialog is policy-sensitive. Open the system list with `ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`, offered only when the user enables Always on, and remove the direct-request permission.

**Android 17** (https://developer.android.com/about/versions/17/behavior-changes-17):
- `ACCESS_LOCAL_NETWORK` is mandatory at target 37 for LAN in both directions. Without it, LAN clients time out silently, so check it before showing a LAN address.
- Per-app memory limits: section 6.6.
- Background audio is muted silently without a suitable FGS: https://developer.android.com/about/versions/17/changes/bg-audio.

### 2.2 iOS

Apple DTS, "iOS Background Execution Limits" (https://developer.apple.com/forums/thread/685525, updated 2026-01-09): there is no general way to run continuously, at a set time, at a guaranteed interval, or to resume on an incoming network request. Force quit stops everything.

| Situation | Mechanism | Truth for the user |
|---|---|---|
| App open | Foreground; embedded server listening | Fully reachable |
| Just left the app | `beginBackgroundTask`, about 25 s grace (OpenClaw does this, `apps/ios/Sources/Model/NodeAppModel.swift:1920-1960`) | Closing down |
| **Finish this turn** | `BGContinuedProcessingTask` (iOS 26+), started by an explicit user action, with progress and a system Live Activity | Turn completes with the app in background; the user or system can cancel |
| Siri/Shortcuts run | iOS 27 `LongRunningIntent.performBackgroundTask`; normal intents get 30 s. Must report progress (https://developer.apple.com/documentation/appintents/longrunningintent) | Best exact-time route: user creates a Time of Day automation that calls "Run agent job". Timing reliability on a locked phone is unverified |
| Voice conversation | Real audible audio with `audio` mode | Reachable during the call only |
| Opportunistic catch-up | `BGAppRefreshTask`, up to 30 s, system decides when | "Checks in when iOS allows" |
| Woken by push | Background push via our own relay: 30 s, no more than 2 or 3 per hour, dropped after force quit (https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app) | Best effort |
| Plugged-in "Dock mode" (optional) | App in foreground, idle timer disabled, dimmed black screen, charging only | A real iOS "always on", at the cost of a dedicated phone |
| 24/7 | **Not possible** | Pair with a remote Hermes gateway |

Hermes' own mobile app reaches the same conclusion: the phone is a client, the gateway runs on an always-awake host, and a push relay delivers finished turns and approvals (`apps/docs/content/en/user-guide/mobile.md`).

Required changes:

1. Delete `ios_background_audio_service.dart`, `assets/audio/silence.mp3`, and the audio session activation in `AppDelegate.swift`. Keep the `audio` mode only if voice or TTS really plays in background. App Review 2.5.4 limits background modes to their intended purpose, and 2.4.2 forbids rapid battery drain (https://developer.apple.com/app-store/review/guidelines/).
2. `Info.plist` declares three BG task ids but no Swift code registers them. Register exactly one refresh id and one continued-processing id, or remove them.
3. On background: refuse new runs, finish or hand over the active turn, **close the listening socket** within the grace period, reopen it on foreground. A suspended app's listener may be reclaimed, and clients then hang instead of failing fast. (Socket behaviour from forum threads 687672 and 85038, read through search results only.)
4. Add `NSLocalNetworkUsageDescription`; it is missing.
5. Do not use location or VoIP modes as keep-alive.

```swift
// "Finish in background" - call from the user's Send tap, app in foreground
let req = BGContinuedProcessingTaskRequest(
    identifier: "ai.flutterclaw.turn.\(turnId)", title: "Finishing your request",
    subtitle: "Starting")
req.strategy = .fail            // never queue silently
try BGTaskScheduler.shared.submit(req)
```

Report progress from tool steps, not tokens: the system stops tasks that do not progress.

### 2.3 UX for availability

One reachability model shared by UI, notification, Live Activity and wire presence:

```dart
sealed class Reachability {}                 // rendered as one short sentence
class ReachableNow extends Reachability {}   // "Reachable from your other devices"
class ReachableWhileOpen extends Reachability {} // "Reachable while this app is open"
class Winding extends Reachability { final Duration left; ... } // "Going offline in 20 s"
class Offline extends Reachability { final DateTime lastSeen; final WhyOffline why; ... }
```

- **Choice screen** ("When should your agent be available?"), not a buried switch:
  - Android: *Only when I open the app* (default) / *For scheduled jobs* / *Always*. "Always" states "Keeps a notification visible and uses more battery" and then walks through notifications, LAN access and battery settings, one permission at a time.
  - iOS: *While the app is open* / *While open, plus finish what I started* / *Always, through a Hermes server*. The third opens pairing. Never offer an "always on this iPhone" switch.
- **Proof, not promises.** Show a 24 h strip with actual reachable periods and a reason for each gap ("Stopped by Android battery settings, 02:14"). On Android read `ActivityManager.getHistoricalProcessExitReasons`.
- **Cost is visible.** "2 devices connected. This keeps your phone awake more." Hermes desktop clients ping every 15 s (section 5.1), so this is true and actionable.
- **Notification (Android).** Importance LOW, state text only, "Pause" and "Stop" actions, elapsed time by `setUsesChronometer(true)` so the system draws it. Use a Live Update only during a user-started turn: the platform rules exclude ambient status (https://developer.android.com/develop/ui/views/notifications/live-update).
- **Live Activity (iOS).** One per turn, started with the turn, `staleDate` set, ended with the turn. No permanent "Gateway" activity: the limit is 8 h active and today's one is pushed every second. The widget reads `uptimeSeconds` (`ios/FlutterClawWidgets/GatewayLiveActivity.swift:78`); replace with `Text(startedAt, style: .timer)`.
- **To remote clients.** On going offline, close sockets with a normal code and a reason, and stop advertising by mDNS. Never let clients discover it through timeouts.

---

## 3. Energy policy engine

### 3.1 Shape

```
EnergySignals (platform events, no polling)
  -> EnergyInputs (immutable)
  -> decide(inputs, previous)        // pure function, Appendix A
  -> EnergyPolicy
  -> consumers: Scheduler, ChannelManager, GatewayServer, AgentRuntime, ChatView, Motion
```

`EnergySignals` must be event driven:

| Input | Android | iOS |
|---|---|---|
| Battery level | sticky `ACTION_BATTERY_CHANGED` read at wake and at turn start; `BATTERY_LOW/OKAY` | `UIDevice.batteryLevelDidChangeNotification` |
| Charging | `ACTION_POWER_CONNECTED/DISCONNECTED` | `batteryStateDidChangeNotification` |
| Low-power mode | `ACTION_POWER_SAVE_MODE_CHANGED` | `NSProcessInfoPowerStateDidChange` |
| Thermal | `PowerManager.addThermalStatusListener` (API 29+) | `ProcessInfo.thermalStateDidChangeNotification` |
| Network | `ConnectivityManager.registerDefaultNetworkCallback`, `NET_CAPABILITY_NOT_METERED` | `NWPathMonitor`, `isExpensive`, `isConstrained` |
| Foreground, clients, turns | our own state | same |

Use a small native channel for thermal and metered data instead of adding packages; `battery_plus` and `connectivity_plus` cover the rest. Thermal mapping: Android NONE/LIGHT = nominal, MODERATE = fair, SEVERE = serious, CRITICAL and above = critical. iOS names map one to one. An unknown battery level is `null`, never 100.

### 3.2 Mode decision (first match wins)

| Order | Condition | Mode | `reason` |
|---|---|---|---|
| 1 | User chose Paused | Paused | `user` |
| 2 | Thermal critical | Paused | `thermal` |
| 3 | Not charging and battery <= 7 % (leaves at > 12 %) | Paused | `battery` |
| 4 | User chose Saver | Saver | `user` |
| 5 | Thermal serious | Saver | `thermal` |
| 6 | OS low-power mode on | Saver | `os_low_power` |
| 7 | User chose Performance | Performance | `user` |
| 8 | Not charging and battery <= 20 % (leaves at > 25 %) | Saver | `battery` |
| 9 | Auto, charging, unmetered network | Performance | `charging` |
| 10 | Otherwise | Balanced | `default` |

The thresholds are starting values, not measured ones. Hysteresis avoids flapping. Changing the user's choice always takes effect at once and the UI always shows `reason` ("Saver, because Low Power Mode is on").

### 3.3 Outputs per mode

| Output | Performance | Balanced | Saver | Paused |
|---|---|---|---|---|
| Idle CPU hold | none | none | none | none |
| CPU hold in a turn | lease | lease | lease | lease for local turn only |
| Wi-Fi low-latency lock | live voice or LAN media stream only | same | never | never |
| Channels (network up) | stream/long poll | stream/long poll | poll in the shared wake, 15 min | closed |
| Gateway listener | on | on | on | on for `health`, runs refused |
| New remote runs | accept | accept | accept, 1 at a time | refuse 503 |
| Local chat | normal | normal | normal, lighter model if the user allowed it | allowed after a tap that shows the reason |
| Agent heartbeat, if enabled | 30 min | 60 min | off | off |
| Coalescing window (flexible jobs) | 1 min | 10 min | 30 min | 30 min; only strict user reminders fire, as plain notifications |
| Watchers | 15 min | 30 min | 60 min, unmetered only | off |
| Our outbound ping | 30 s | 30 s if app open or a client is connected, else 90 s | same rule | none |
| Text flush to UI | next frame | 50 ms | 120 ms | 120 ms |
| Motion | full | full | reduced: fades only, no loops, no blur | none |
| Tool concurrency | 4 | 2 | 1 | 1 |
| Media capture/generation | full | full | smaller images, no speculative work | user action only |

With no network, channels are off and no remote run is accepted in any mode. In background, motion is always none.

**Refusing work the Hermes way.** In Paused answer new runs with HTTP 503, code `gateway_draining` and `Retry-After` (`gateway/platforms/api_server.py:1127`; hermes-peers-api.md section 22). Existing clients already understand it. Running turns finish, unless thermal is critical for more than 60 s.

### 3.4 WorkLease: the only path to a wake lock

```dart
/// Reference counted. The native side owns the timeout, so a dead isolate cannot leak it.
Future<T> withLease<T>(WorkLeases leases, LeaseKind kind, Future<T> Function() body) async {
  final lease = await leases.acquire(kind, ttl: const Duration(minutes: 3));
  final renew = Timer.periodic(const Duration(minutes: 2), (_) => lease.renew());
  try { return await body(); } finally { renew.cancel(); await lease.release(); }
}
```

```kotlin
private val wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "flutterclaw:turn")
    .apply { setReferenceCounted(false) }
fun acquire(ttlMs: Long) = wl.acquire(ttlMs)   // always with a timeout
```

Rules:

- Kinds: `turn`, `toolProcess`, `mediaUpload`. Not permitted for: idle sockets, waiting for approval, waiting for the next retry longer than 10 s, notification updates.
- While waiting for the first model token (often seconds), hold it: suspension would only add latency. While waiting for a **human** approval, release it.
- Fixed tag, so Play vitals can group it. Record held seconds per kind and per day; show it in diagnostics and alert at 90 min/day (the Play limit is 120).
- iOS maps the same interface to `beginBackgroundTask` or the continued-processing task.

---

## 4. Scheduling: OS schedulers, one wake

### 4.1 Model

Replace the five independent timers (cron, heartbeat, watcher, service callback, iOS watchdog) by one `WakeScheduler` in the runtime:

1. Every job owner registers `{id, due, strict, needsNetwork}` in one persistent table.
2. `nextWake()` picks the earliest latest-allowed instant (Appendix A).
3. `OsWake.arm(instant, exactness)` arms **one** OS alarm or job, replacing the previous one.
4. On wake: read signals, `decide()`, run **all** jobs with `due <= now` in one lease, then re-arm.

While the app is in foreground, use one in-memory `Timer` to the same instant instead of an alarm; there is still only one.

Re-arm after: boot, app update, time or timezone change, job edit, policy change, exact-alarm permission change.

### 4.2 Android mapping

| Need | API | Guarantee |
|---|---|---|
| Flexible job, 15 min or longer | WorkManager (2.12.0), network constraint, unique work `next-wake` | Minutes to hours late, by standby bucket |
| User-set time, app not whitelisted, no exact permission | `setAndAllowWhileIdle` | About 1 per 9 min in Doze |
| "Exactly at 07:00" chosen by the user | `setExactAndAllowWhileIdle` after `canScheduleExactAlarms()`; ask with `ACTION_REQUEST_SCHEDULE_EXACT_ALARM` | Exact |
| Always-on service running, process alive, Android 17 | `setExactAndAllowWhileIdle(..., executor, OnAlarmListener)`, added for "messaging apps maintaining socket connections" | Exact without a constant lock |
| Large download/upload from a tap | User-initiated data transfer job | Long |

- `USE_EXACT_ALARM` is for alarm and calendar apps only (https://support.google.com/googleplay/android-developer/answer/16558241). Use `SCHEDULE_EXACT_ALARM`, which users must grant on new installs.
- Budget: bucket quotas (https://developer.android.com/topic/performance/power/power-details) give Working set 10 min of jobs per 4 h, Frequent 10 min per 12 h, Rare 10 min per 24 h. Since Android 16, jobs started beside a FGS also count. So with Always on, run turns inside the service, not in jobs.
- An exact alarm is an allowed reason to start a FGS from background, so "Scheduled only" can start a short service for a turn (https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start). A WorkManager job without that exemption must finish inside its own limit.

### 4.3 iOS mapping

- At the due time iOS will not run us. Schedule a **local notification** for user-visible jobs: "Morning summary is ready to run", tap to run.
- Submit one `BGAppRefreshTaskRequest` with `earliestBeginDate = nextWake`. If it fires, run jobs that fit 25 s and need one short model call; queue the rest.
- Offer "Run on time using Shortcuts" (section 2.2) and "Run on my Hermes server". For a paired Hermes gateway create the job there; that is the only dependable option.
- Label every iOS job with its real guarantee: *On your server: on time* / *On this iPhone: when you next open the app, or earlier if iOS allows*.

### 4.4 Semantics (compatible with Hermes)

From hermes-arch.md section 11:

- Advance `next_run_at` before dispatch; a crash gives at most one lost run, never a loop.
- Missed runs collapse to **one** catch-up, if the delay is within the grace: half the period, clamped to 120 s to 2 h. Later than that, skip and record "missed".
- Lease with expiry (`fire_claim`), not a `running` flag.
- Interval jobs keep their phase (`due + n * interval`), not `now + interval` as in `cron_service.dart` today, which drifts.
- Compute cron in the job's time zone and test both DST changes.
- Fix the inverted day-of-month/day-of-week rule first (section 1.3), and add it to the tests.

### 4.5 Heartbeat and watchers

- Heartbeat: default **off**, no run at launch. When enabled it is a flexible job. Before calling a model, run a local pre-check (is there a changed `HEARTBEAT.md`, unread event, due task?); no change means no network.
- Watchers: flexible jobs of at least 15 min, conditional GET (`If-None-Match`, `If-Modified-Since`), unmetered only by default. Today the full body is fetched and hashed each time. Use `FileObserver`/directory watch for local files only while the runtime is alive.

### 4.6 Geofences

Use OS geofencing: Play services `GeofencingClient` and `CLMonitor`, for example through `native_geofence` 1.6.1. The OS wakes the app on transitions, and a geofence event is a permitted reason to start a FGS. Remove the position stream and request background location only when the user creates the first geofence.

---

## 5. Network keepalive

### 5.1 Facts to design around

| Peer | Behaviour | Source |
|---|---|---|
| Hermes desktop/web client connected to us | Sends `gateway.ping` every 15 s, deadline 45 s; probe timeout 5 s, 2 failures | `apps/shared/src/json-rpc-channel.ts:250-256`, `gateway-liveness-policy.ts:45-66` |
| Hermes server | No ping on loopback; 20 s/20 s and two missed pongs elsewhere; about 100 s idle cap at Cloudflare | `hermes_cli/web_server_keepalive.py` |
| OpenClaw clients | Expect a server tick every 30 s, tolerance 2 ticks | `src/gateway/server-constants.ts:6` |
| Discord | Server-set heartbeat, about 41 s; a missing ACK means a zombie connection: close and resume | https://docs.discord.com/developers/events/gateway |

So a connected Hermes client alone causes 240 inbound wakes/h, and we cannot lower this without breaking compatibility. The lever is to **not keep idle clients connected in background unless the user asked for Always on**, and to show the cost.

### 5.2 Rules

1. **Answer `gateway.ping` in the socket reader**, before any queue, isolate hop or lease, exactly as `tui_gateway/ws.py:1117`. It must work during a long tool call: a late answer makes the client drop a healthy socket and reconnect, which costs far more.
2. **Server side.** Loopback: never ping. LAN with a Hermes client: rely on its ping; if nothing arrives for 60 s, send a protocol ping, close at two misses. OpenClaw client connected: one shared 30 s tick for all of them, no tick when none is connected.
3. **Client side** (phone paired to a remote gateway): 30 s in foreground. In background on iOS, close. In background with Always on, 90 s, which stays below the 100 s proxy cap. Skip the ping if any frame arrived in the last interval.
4. **Align** all pings to a shared phase (`epochSeconds % interval`) so several sockets wake the radio once.
5. **Telegram**: long poll 50 s instead of 30 s (120 to 72 requests/h), timeout 65 s. In Saver: `timeout=0` in the shared wake.
6. **Discord**: keep the server's interval, jitter the first beat, check ACK, resume through `resume_gateway_url`. A bot socket cannot be slowed down, so in Saver disconnect and say so.
7. **WhatsApp**: keep the 25 s ping while connected (protocol expectation); in Saver disconnect and reconnect in the shared wake to drain. Typing indicator every 3 s (`whatsapp.dart:233`): send less often; find the longest interval WhatsApp accepts first.
8. **Push instead of sockets**: when a remote Hermes gateway is paired, let it own the channels. This is the largest radio saving available.
9. One shared HTTP client per process, HTTP/2 where offered, `cronet_http`/`cupertino_http` for platform connection reuse, gzip on JSON.

### 5.3 Reconnect policy (one class for all sockets)

```dart
Duration backoff(int attempt, Random r, {required bool foreground}) {
  final cap = foreground ? 15000 : 60000;
  final ceil = min(cap, 300 * (1 << min(attempt, 8)));
  return Duration(milliseconds: foreground ? r.nextInt(ceil + 1)      // full jitter, as Hermes
                                           : ceil ~/ 2 + r.nextInt(ceil ~/ 2 + 1));
}
```

- With no network, do not retry at all; wait for the network callback. Do not require validated internet for LAN or VPN targets (OpenClaw's `gateway/NetworkMonitor.kt` handles this case).
- Reset the attempt counter only after the socket stayed open 5 s.
- Stop after an authentication error; ask the user.

---

## 6. UI and CPU performance

### 6.1 Isolates

Flutter merges the UI and platform threads by default on Android and iOS (engine `common/settings.h:389-390`; `android_shell_holder.cc` maps the UI runner to the platform runner). Heavy Dart now blocks platform channels too. The app uses no isolate helper at all today.

| Work | Where | Reason |
|---|---|---|
| Agent loop, gateway server, channels, storage, WhatsApp/Signal crypto | **One long-lived runtime isolate** (Android always-on: in the service engine) | Continuous, stateful |
| JSON above about 100 KB, base64 images, PDF text, hashing files | Runtime isolate, or `Isolate.run` if called from UI | 1 MB decode 12 ms, 3 MB 22 ms, base64 2 MB 22 ms, SHA-256 1 MB 20 ms on x86 [ran]; expect slower on phones |
| Markdown of completed long messages | Runtime isolate, cached block tree | See 6.2 |
| Tail Markdown of a stream | UI isolate, tail only | Cheap once limited |
| Small messages | Never a fresh isolate | Round trip on a live port was 0.004 ms, but object copies dominate |

Messages between runtime and UI are typed deltas (`TurnDelta{turnId, seq, text}`), never full transcripts. Use `TransferableTypedData` for bytes.

### 6.2 Streaming

Measured [ran]: re-parsing the whole message at every flush, 10,290 characters in 171 flushes, took **750 ms** in total with a worst flush of 15 ms. Re-parsing only the last open block took **14 ms**. The app does the first, because `ValueKey(text.length)` recreates the Markdown widget (`message_bubble.dart:318-354`).

Before: token -> new list -> `state = [...]` -> Scaffold rebuild -> full parse.
After:

```dart
/// Lives outside the message list. Only the tail widget listens.
class StreamTail extends ChangeNotifier {
  final _buf = StringBuffer();      // appended O(1); string += took 241 ms vs 2.4 ms (fc-core.md)
  bool _queued = false;
  void add(String d, Duration minGap) {
    _buf.write(d);
    if (_queued) return;
    _queued = true;
    void flush() { _queued = false; notifyListeners(); }
    minGap == Duration.zero
        ? SchedulerBinding.instance.scheduleFrameCallback((_) => flush())
        : Timer(minGap, flush);
  }
}
```

- Split on the last safe block boundary (blank line outside a code fence). Freeze earlier blocks as `const`-like cached widgets keyed by block index.
- Flush by `policy.uiFlush`. Stop flushing when the route is not visible or the app is in background; keep only the buffer.
- Apply the same path to the image and document flows that update on every token today (`app_providers.dart:2189,2322,2449`).
- `contextUsageProvider` (`app_providers.dart:263-299`) recalculates the full context per flush: compute once per completed turn.
- `flutter_markdown` is discontinued; use `flutter_markdown_plus` 1.1.0 or a small block renderer on package `markdown`. The second makes tail parsing easier.

### 6.3 Lists, images, state

- `CustomScrollView(reverse: true)` with keyed `SliverList.builder` and `findChildIndexCallback`; remove `jumpTo` per token (`chat_screen.dart:147-154,306-315`). A reversed list stays at the bottom by itself.
- Load the last 50 messages, page older ones from SQLite. Sessions screen reads an index, not transcripts.
- Images: store files, not base64 in JSON. `Image.file(f, cacheWidth: (w * dpr).round())` instead of `Image.memory(base64Decode(...))` in `build` (`message_bubble.dart:861,889`).
- `PaintingBinding.instance.imageCache.maximumSizeBytes = 40 << 20`; clear live images on `didHaveMemoryPressure`.
- Replace the `IndexedStack` of four live tabs (`home_screen.dart:133`) by lazily built tabs wrapped in `TickerMode(enabled: selected)`.
- Riverpod: `select` on narrow fields; no provider returns a new object on a timer.
- Persistence: append to SQLite in WAL mode; the present full `sessions.json` rewrite took 672 ms per 100 messages with 200 sessions (fc-core.md).

### 6.4 Motion, blur, shaders

Budgets for design review:

- Idle screen: **0 frames per second**. This is testable (7.2).
- Loops only for work in progress, and only while visible. A connecting dot animates for at most 10 s, then becomes static with text. A typing indicator is replaced by text at the first token.
- At most **one** live backdrop blur region per screen, bars only, never per list item and never over a streaming list on Android low-memory devices. Sigma up to 20. With Reduce Transparency, Saver, or `isLowRamDevice`, use an opaque tint.
- Real Liquid Glass comes from native UIKit bars/controls. Flutter has no Liquid Glass widget, and an imitation shader over scrolling content is the most costly option.
- `RepaintBoundary` around: tail bubble, animated indicators, voice visualiser. There are none today.
- Voice overlay: one controller drives all rings; amplitude redraw at 30 Hz.
- Honour `MediaQuery.disableAnimations` as well as the policy.

```dart
class Motion extends InheritedWidget {      // one switch for every widget
  final AnimationLevel level;               // from EnergyPolicy + OS setting
  static bool loops(BuildContext c) => of(c).level == AnimationLevel.full && TickerMode.valuesOf(c).enabled;
}
```

Do not request high refresh permanently: use `SchedulerBinding.requestPerformanceMode` only around user-visible transitions, and dispose the handle.

### 6.5 Startup and app size

Startup today awaits Firebase, iOS audio, Live Activity cleanup and service init before `runApp` (`lib/main.dart:29,38,46,53,56`), then loads all sessions and awaits all channels before the first screen (`app_providers.dart:2972-2987`).

Target order:

1. `runApp` immediately, with theme and locale from a small settings file.
2. First frame: shell + last session (50 messages) from SQLite.
3. After first frame: runtime isolate, gateway.
4. After first idle: Firebase and analytics, only with consent; Live Activity cleanup; model catalogues. Create `FirebaseAnalytics` lazily (`lib/app.dart:31`).
5. On demand: terminal, browser, scanner, voice, sandbox.

| Size item | Now | Change |
|---|---|---|
| ABIs | arm64, armv7, x86_64 in one APK (`android/app/build.gradle.kts:53`, `scripts/build-release.sh:127`) | Play: AAB. GitHub: `--split-per-abi`; drop x86_64 from release files |
| Native libs | `extractNativeLibs="true"` (`AndroidManifest.xml:33`) | Needed for PRoot's executable today; keep unless PRoot is launched differently. Costs extra installed size |
| R8 | not configured in Gradle files | `isMinifyEnabled = true`, `isShrinkResources = true`, with keep rules tested on JSON, WebView and service classes |
| Symbols | not split | `--obfuscate --split-debug-info=build/symbols` |
| Barcode model | bundled ML Kit | `dev.steenbakker.mobile_scanner.useUnbundled=true` in `gradle.properties`; about 600 KB instead, but needs Play services |
| `silence.mp3` | bundled | Removed with section 2.2 |
| `assets/logo.png` (1.8 MB) | not listed in pubspec, so not shipped | No size effect |
| Used in one file each | `pdfx`, `mailer`, `csv`, `smooth_page_indicator`, `health` and others | Review with deps.md |

Record a baseline with `flutter build apk --analyze-size --target-platform android-arm64` in CI. No APK was built for this report, so no current size is claimed.

Logging: the app prints at INFO in release. Use WARNING, and a memory ring buffer for diagnostics.

### 6.6 Memory

Android 17 enforces per-app limits that depend on device RAM (https://developer.android.com/about/versions/17/behavior-changes-all). Test with `adb shell am memory-limiter manual <pid> <MB>`.

- Proposed idle budgets (to validate): service engine without UI 120 MB RSS; UI + runtime 250 MB; image cache 40 MB; no transcript above 2 MB in memory.
- One Flutter engine when the UI is closed. Destroy the UI engine after the activity finishes when Always on is running.
- Cap tool output at source (stream to file, keep the first and last 64 KB).
- Stop the sandbox and headless WebView after 2 min idle.

---

## 7. Measuring

### 7.1 Without devices: what already works in the lab copy

Files in `/home/user/lab/energy-background/app` (all ran and passed [ran]):

| File | Checks | Result |
|---|---|---|
| `test/energy/idle_frames_test.dart` | Frames requested while idle | static dot 0; pulsing dot 313/313; typing 313/313 |
| `test/energy/wake_budget_test.dart` | Timer callbacks in one fake hour | WhatsApp 144; 1 s ticker 3,600 |
| `test/energy/signal_spin_test.dart` | Requests against an instant server | 591 (400) and 913 (200) in 2 s |
| `test/energy/energy_policy_test.dart` | Decision table, hysteresis, coalescing | 13 rows + 2 tests pass |
| `test/energy/cron_dow_test.dart` | Next runs of a weekly and a monthly expression | Every day for both (prints only; the bug) |
| `tool/bench/micro.dart` | JSON, Markdown, SHA-256, base64, isolates | Sections 6.1, 6.2 |

### 7.2 Gates to add to CI

**Idle frames.** For every top-level screen, in a settled state:

```dart
var frames = 0;
for (var i = 0; i < 300; i++) {
  if (tester.binding.hasScheduledFrame) frames++;
  await tester.pump(const Duration(milliseconds: 16));
}
expect(frames, 0);
```

**Wake budget.** Count timer callbacks with a zone over `fake_async` (1.3.3):

```dart
int wakesDuring(Duration span, void Function() body) {
  var fired = 0;
  FakeAsync().run((fa) => runZoned(() { body(); fa.elapse(span); },
    zoneSpecification: ZoneSpecification(
      createTimer: (s, p, z, d, f) =>
          p.createTimer(z, d, () { if (d > Duration.zero) fired++; f(); }),
      createPeriodicTimer: (s, p, z, d, f) =>
          p.createPeriodicTimer(z, d, (t) { fired++; f(t); }))));
  return fired;
}
```

This needs services to accept injected transports and a clock. `KeepAlive` already does; the cron, watcher and channel classes do not.

| Gate | Budget |
|---|---|
| Runtime, no clients, channels or jobs, 1 h | 0 wakes |
| Runtime with 20 flexible jobs due in one 10 min window | 1 OS wake |
| 1 OpenClaw client connected | 120 ticks/h, 0 when it leaves |
| Any adapter offline for 1 h | 0 attempts |
| Any adapter in background, server failing at once, 1 h | 80 attempts or fewer |
| Leases held after a turn ends, throws or is cancelled | 0 |
| Wake lock acquired without an active turn | never, all modes |
| 10,000-character stream | only the tail rebuilds; Scaffold builds 0 |
| Notification/Live Activity updates in 1 h without state change | 0 |

**Rebuild counts.** `debugOnRebuildDirtyWidget` counts builds by type during a scripted stream.
**Benchmarks.** `benchmark_harness` 2.4.1 compiled with `dart compile exe`, comparing ratios with a committed baseline (fail at +30 %). JIT results in `flutter test` are not comparable.
**Memory.** `ProcessInfo.currentRss` before/after 1,000 synthetic turns; `leak_tracker_flutter_testing` 3.0.10 for controllers and subscriptions.
**Static gate.** A script fails on new `Timer.periodic`, `.repeat(`, `BackdropFilter` or `WakeLock` outside an allow-list. Today: 11 `Timer.periodic` sites and 8 loops.

### 7.3 On devices, later

| Question | How |
|---|---|
| Idle drain, 8 h, screen off (service off / on / on + Hermes client / each channel) | `adb shell dumpsys batterystats --reset`, unplug, then `dumpsys batterystats --charged ai.flutterclaw.flutterclaw`; at least 3 runs; Pixel plus one aggressive OEM (e.g. Samsung, Xiaomi) |
| **Does a FGS without a lock still answer in Doze, and how fast?** | `adb shell dumpsys deviceidle force-idle`; send `gateway.ping` every 15 s from a laptop; record p50/p95/max. The pass mark is the client's 45 s deadline |
| 6 h limit is gone | `adb shell am compat enable FGS_INTRODUCE_TIME_LIMITS <pkg>`; `adb shell device_config put activity_manager data_sync_fgs_timeout_duration 60000` |
| Quotas | `adb shell am set-standby-bucket <pkg> rare` |
| LAN denied (Android 17) | Revoke local network permission; check the UI explains it |
| Jank and startup | Macrobenchmark `StartupTimingMetric`, `FrameTimingMetric`, `PowerMetric`; `flutter run --profile` |
| iOS drain | Xcode Power Profiler; MetricKit `MXCPUMetric`, `MXCellularConditionMetric`, `MXAppExitMetric` |
| iOS refresh paths | Simulate with `_simulateLaunchForTaskWithIdentifier` in the debugger; then record real fire times for a week |
| Heat | Xcode device conditions (thermal state); `adb shell cmd thermalservice override-status 3` |

Proposed targets, to confirm on hardware: Always on without clients at or below 1 %/h above the same phone without the app; wake lock under 30 min/day in normal use; cold start to usable chat under 1 s on a mid-range phone; no frame over 16 ms at p95 while streaming.

---

## 8. Order of work

| Step | Content | Size |
|---|---|---|
| 1 | Signal loop, cron day rule, cron retry and `running` state, geofence compare; delete 1 s ticker; service callback `nothing()`; notify on change; heartbeat off by default | S |
| 2 | `allowWakeLock: false` + `WorkLease`; `connectedDevice`; explicit restart/boot behaviour; Play declaration text and video | M |
| 3 | iOS: remove silent audio, listener lifecycle, register BG tasks, continued processing | M |
| 4 | `EnergyPolicy` + signals + CI gates | M |
| 5 | `WakeScheduler`, OS geofences, shared reconnect policy, channel strategies | L |
| 6 | Runtime isolate, SQLite, streaming tail, list, images | XL (shared with the core rewrite) |
| 7 | Availability UX, history strip | M |
| 8 | Startup and size | M |

Steps 1 to 3 remove the largest drains and do not depend on the rewrite.

## 9. Unknowns

The Dart files listed in 7.1 and Appendix A were run. The Kotlin, Swift, XML and the other Dart snippets are proposals and were not compiled.

- Real drain of any configuration.
- Wake latency of a lock-free FGS in Doze per OEM. **If it exceeds 45 s, idle Hermes clients will disconnect**; the fallback is the Android 17 listener alarm or an opt-in "strict" mode with a lock only while a client is connected.
- Whether Play accepts `connectedDevice` for an LLM gateway. OpenClaw's use is a precedent in source, not proof of approval for us.
- Reliability of `BGContinuedProcessingTask` for network-bound turns; there are scattered forum reports of submit errors on iOS 26/27.
- Whether Shortcuts time automations run a `LongRunningIntent` on a locked phone.
- The 6 h restart loop and boot failure (section 1.5) follow from code and docs; they were not reproduced.

---

## Appendix A. Policy core (compiles; its tests pass)

Copy from `/home/user/lab/energy-background/app/lib/core/energy/energy_policy.dart`. Rows of 3.3 that are not fields here (tool concurrency, watcher period, Wi-Fi lock) must be added when their consumers exist.

```dart
/// Pure decision core. No plugins, no timers, no clock: unit-testable as a table.
library;

enum EnergyMode { performance, balanced, saver, paused }

enum UserChoice { auto, performance, balanced, saver, paused }

enum Thermal { nominal, fair, serious, critical }

enum Net { none, unmetered, metered }

enum AnimationLevel { full, reduced, none }

enum ChannelStrategy { stream, slowPoll, wakeOnly, off }

class EnergyInputs {
  const EnergyInputs({
    this.choice = UserChoice.auto,
    this.batteryPercent, // null = unknown, never "100"
    this.charging = false,
    this.osLowPower = false,
    this.thermal = Thermal.nominal,
    this.net = Net.unmetered,
    this.foreground = true,
    this.clients = 0,
    this.activeTurns = 0,
  });
  final UserChoice choice;
  final int? batteryPercent;
  final bool charging, osLowPower, foreground;
  final Thermal thermal;
  final Net net;
  final int clients, activeTurns;
}

class EnergyPolicy {
  const EnergyPolicy({
    required this.mode,
    required this.reason,
    required this.channels,
    required this.uiFlush,
    required this.animations,
    required this.coalesce,
    required this.acceptRemoteRuns,
    required this.holdCpu,
    required this.outboundPing,
    this.heartbeat,
  });
  final EnergyMode mode;
  final String reason;
  final ChannelStrategy channels;
  final Duration uiFlush, coalesce;
  final AnimationLevel animations;
  final bool acceptRemoteRuns;

  /// Whether a WorkLease may take a partial wake lock right now.
  final bool holdCpu;

  /// Client ping on sockets we own; null = do not ping.
  final Duration? outboundPing;

  /// Minimum spacing of agent heartbeats; null = suspended.
  final Duration? heartbeat;
}

const _saverEnter = 20, _saverExit = 25, _pauseEnter = 7, _pauseExit = 12;

(EnergyMode, String) _mode(EnergyInputs i, EnergyMode? prev) {
  if (i.choice == UserChoice.paused) return (EnergyMode.paused, 'user');
  if (i.thermal == Thermal.critical) return (EnergyMode.paused, 'thermal');
  final b = i.batteryPercent;
  if (!i.charging && b != null) {
    final limit = prev == EnergyMode.paused ? _pauseExit : _pauseEnter;
    if (b <= limit) return (EnergyMode.paused, 'battery');
  }
  if (i.choice == UserChoice.saver) return (EnergyMode.saver, 'user');
  if (i.thermal == Thermal.serious) return (EnergyMode.saver, 'thermal');
  if (i.osLowPower) return (EnergyMode.saver, 'os_low_power');
  if (i.choice == UserChoice.performance) return (EnergyMode.performance, 'user');
  if (!i.charging && b != null) {
    final low = prev == EnergyMode.saver || prev == EnergyMode.paused;
    if (b <= (low ? _saverExit : _saverEnter)) return (EnergyMode.saver, 'battery');
  }
  if (i.choice == UserChoice.auto && i.charging && i.net == Net.unmetered) {
    return (EnergyMode.performance, 'charging');
  }
  return (EnergyMode.balanced, 'default');
}

EnergyPolicy decide(EnergyInputs i, {EnergyMode? previous}) {
  final (mode, reason) = _mode(i, previous);
  final online = i.net != Net.none;
  final interactive = i.foreground || i.clients > 0;
  return EnergyPolicy(
    mode: mode,
    reason: reason,
    channels: !online
        ? ChannelStrategy.off
        : switch (mode) {
            EnergyMode.performance || EnergyMode.balanced => ChannelStrategy.stream,
            EnergyMode.saver => ChannelStrategy.slowPoll,
            EnergyMode.paused => ChannelStrategy.off,
          },
    uiFlush: switch (mode) {
      EnergyMode.performance => Duration.zero, // next frame
      EnergyMode.balanced => const Duration(milliseconds: 50),
      _ => const Duration(milliseconds: 120),
    },
    animations: !i.foreground
        ? AnimationLevel.none
        : switch (mode) {
            EnergyMode.performance || EnergyMode.balanced => AnimationLevel.full,
            EnergyMode.saver => AnimationLevel.reduced,
            EnergyMode.paused => AnimationLevel.none,
          },
    coalesce: switch (mode) {
      EnergyMode.performance => const Duration(minutes: 1),
      EnergyMode.balanced => const Duration(minutes: 10),
      _ => const Duration(minutes: 30),
    },
    acceptRemoteRuns: mode != EnergyMode.paused && online,
    holdCpu: i.activeTurns > 0,
    outboundPing: !online || mode == EnergyMode.paused
        ? null
        : interactive || mode == EnergyMode.performance
            ? const Duration(seconds: 30)
            : const Duration(seconds: 90),
    heartbeat: switch (mode) {
      EnergyMode.performance => const Duration(minutes: 30),
      EnergyMode.balanced => const Duration(hours: 1),
      _ => null,
    },
  );
}

/// Groups due times so that each wake serves every job inside its window.
/// [strict] jobs are never moved. Returns the next wake instant, or null.
DateTime? nextWake(
  Iterable<({DateTime due, bool strict})> jobs,
  Duration window,
) {
  DateTime? wake;
  for (final j in jobs) {
    final latest = j.strict ? j.due : j.due.add(window);
    if (wake == null || latest.isBefore(wake)) wake = latest;
  }
  return wake; // run everything with due <= wake, then recompute
}
```

### Test

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/core/energy/energy_policy.dart';

void main() {
  test('mode table', () {
    final rows = <(EnergyInputs, EnergyMode?, EnergyMode, String)>[
      (const EnergyInputs(batteryPercent: 80), null, EnergyMode.balanced, 'default'),
      (const EnergyInputs(batteryPercent: 80, charging: true), null, EnergyMode.performance, 'charging'),
      (const EnergyInputs(batteryPercent: 80, charging: true, net: Net.metered), null, EnergyMode.balanced, 'default'),
      (const EnergyInputs(batteryPercent: 20), null, EnergyMode.saver, 'battery'),
      (const EnergyInputs(batteryPercent: 23), EnergyMode.balanced, EnergyMode.balanced, 'default'),
      (const EnergyInputs(batteryPercent: 23), EnergyMode.saver, EnergyMode.saver, 'battery'),
      (const EnergyInputs(batteryPercent: 7), null, EnergyMode.paused, 'battery'),
      (const EnergyInputs(batteryPercent: 10), EnergyMode.paused, EnergyMode.paused, 'battery'),
      (const EnergyInputs(batteryPercent: 7, charging: true), EnergyMode.paused, EnergyMode.performance, 'charging'),
      (const EnergyInputs(batteryPercent: 90, thermal: Thermal.serious, charging: true), null, EnergyMode.saver, 'thermal'),
      (const EnergyInputs(thermal: Thermal.critical, choice: UserChoice.performance), null, EnergyMode.paused, 'thermal'),
      (const EnergyInputs(osLowPower: true, choice: UserChoice.performance), null, EnergyMode.saver, 'os_low_power'),
      (const EnergyInputs(), null, EnergyMode.balanced, 'default'),
    ];
    for (final (i, prev, mode, why) in rows) {
      final p = decide(i, previous: prev);
      expect((p.mode, p.reason), (mode, why), reason: 'b=${i.batteryPercent} prev=$prev');
    }
  });
  test('no CPU hold without an active turn, in any mode', () {
    for (final c in UserChoice.values) {
      expect(decide(EnergyInputs(choice: c)).holdCpu, isFalse);
    }
  });
  test('nextWake coalesces but keeps strict jobs on time', () {
    final t = DateTime.utc(2026);
    const w = Duration(minutes: 10);
    expect(nextWake([], w), isNull);
    expect(nextWake([(due: t, strict: false), (due: t.add(const Duration(minutes: 4)), strict: false)], w), t.add(w));
    expect(nextWake([(due: t, strict: false), (due: t.add(const Duration(minutes: 4)), strict: true)], w), t.add(const Duration(minutes: 4)));
  });
}
```
