# Performance

What FlutterClaw adds to the wait for a model, and what it costs to have it open.
The numbers say whether something is out of proportion. They come from a computer,
not from a phone: compare them with each other and with a later run on the same
machine.

Measured on 2026-12-27 with Dart 3.14.4 on four cores of a Xeon at 2.1 GHz that had
other work to do. Each value is the median of four runs; the value in parentheses is
the best single measurement, which the other work disturbs least.

## The runtime

```bash
cd packages/fc_runtime
dart build cli -t tool/bench_turns.dart -o /tmp/fc_bench
/tmp/fc_bench/bundle/bin/bench_turns
```

This compiles the benchmark as the app is compiled for a phone. The model is a script
that answers at once, so everything measured is our own work.

| What | Median | Best |
|---|---|---|
| Open the runtime with no chat | 1.9 ms | 1.1 ms |
| With 100 chats | 1.5 ms | 1.2 ms |
| With 2,000 chats | 1.6 ms | 1.2 ms |
| A prompt is stored, `submit` returns | 0.3 ms | 0.2 ms |
| The request leaves, in a new chat | 1.3 ms | 1.0 ms |
| The same with 200 messages before it | 3.4 ms | 1.9 ms |
| The same with 2,000 messages before it | 16.5 ms | 8.2 ms |
| The turn is over after the last text | 0.4 ms | 0.2 ms |
| A piece of text, in an answer of 1,000 pieces | 4.5 µs | 2.4 µs |
| A piece of text, in an answer of 10,000 pieces | 2.6 µs | 1.8 µs |
| Read the last 100 messages of a chat of 500 | 0.35 ms | 0.31 ms |

- Opening does not depend on the number of chats. The files were in the cache of the
  system and the process was warm, so the first start after a restart of a phone takes
  longer.
- The cost of a piece of text does not grow with the length of the answer.
- The time before a request grows with the history, because all of it is read and sent.

**Memory.** The process takes 60 MB before the first turn, 60 MB after 50 turns and
64 MB after 200. `dart run tool/bench_turns.dart` also shows what of it is in use:
10 MB after 10 turns, 10 MB after 50 and 9 to 11 MB after 200. No turn leaves
anything behind that adds up.

### What was out of proportion

The history was read from the database twice before each request, once to measure it
and once to send it. Now the second read returns the first one's rows, unless
something was stored in between.

| The request leaves | Before | After |
|---|---|---|
| 200 messages | 6.1 ms (2.5) | 3.4 ms (1.9) |
| 2,000 messages | 29.7 ms (14.4) | 16.5 ms (8.2) |

Before and after ran in turns, four times each. The other rows of the first table did
not change by more than the runs differ among themselves.

`tool/bench.dart` in the same package measures lists, searches and pages on a phone
that was used for years.

## What clients get

```bash
cd packages/fc_gateway
dart run tool/bench.dart
```

A chat of 500 messages. Each fifth message is the result of a tool of 8,000
characters.

| What | Size | Frames |
|---|---|---|
| Hermes, `session.resume` with all messages | 907 KB | 2 |
| Hermes, `session.resume` with `display_projection` | 985 KB | 1 |
| Hermes, `session.resume` without the messages | 1.9 KB | 1 |
| Hermes, the last 100 messages over REST, as the app asks | 63 KB | 1 |
| OpenClaw, `chat.history` with its default of 200 messages | 374 KB | 1 |
| Hermes, an answer of 200 pieces of text in two seconds | 24 KB | 54 |

The app opens a chat with the third and the fourth line together, 65 KB. Of each result
of a tool it takes the first 2,048 characters, and reads the rest when somebody opens the
step. A chat whose last turn used 200 tools, with results of 400 to 30,000 characters,
opens with five requests and 427 KB; with all of the results it was 2.1 MB. A client
that asks for everything gets it, as from a Hermes server.

## On an emulator

The workflow `quiet` ([device-tests.md](../device-tests.md)) starts the release build on an
emulator of Android 16. On 28 December 2026 it took 1340 ms from a cold start to the first
picture, the median of four, and the app had 138 MB of memory then. What it does while nobody
uses it is in [energy.md](energy.md#the-finished-app).

## On a phone

The benchmarks cannot tell what the radio, the scheduler of the phone and the screen
cost. Only a phone can, with a release build and without a cable that charges it.

| Question | Measure |
|---|---|
| Battery per hour: idle, always available with Telegram, with Discord, with a desktop client | 8 hours over night, against the same night without the app |
| Does the phone sleep, and what wakes it | Perfetto, 30 minutes with the screen off |
| Do alarms and the look at a low battery come as often as [energy.md](energy.md) says | `dumpsys alarm` |
| Does the system notice a dead connection while the phone dozes | Doze, then cut the Wi-Fi of the client |
| Cold start until the first frame, and jank while an answer is written | `am start -W`, `dumpsys gfxinfo`, a profile build |

### Android

```bash
APP=ai.flutterclaw.flutterclaw

# Over the network, so that no cable charges the phone. Disconnect while it is
# measured, because this connection wakes the phone too: adb disconnect
adb tcpip 5555 && adb connect <address of the phone>:5555

# Battery over night.
adb shell dumpsys batterystats --reset
#   ... eight hours later:
adb shell dumpsys batterystats --charged "$APP" > batterystats.txt
adb bugreport bugreport.zip

# Alarms that are set, and how often they woke the phone.
adb shell dumpsys alarm | grep -A 12 "$APP"

# Doze at once instead of after an hour. The last two lines undo it.
adb shell dumpsys battery unplug
adb shell dumpsys deviceidle force-idle
adb shell dumpsys deviceidle unforce
adb shell dumpsys battery reset

# A low battery, to see routines wait. Undo it with `dumpsys battery reset`.
adb shell dumpsys battery unplug && adb shell dumpsys battery set level 4

# Cold start.
adb shell am force-stop "$APP"
adb shell am start -W -n "$APP/.MainActivity"
```

In `batterystats.txt`, look at *Estimated power use*, *Wake lock*, *Mobile radio
active* and *Wakeup alarm* of the app.

What wakes the phone, for 30 minutes. The battery and power rails need a phone that
measures them, such as a Pixel 6 or newer; the packets need Android 14.

```bash
cat > idle.pbtx <<'CONFIG'
duration_ms: 1800000
write_into_file: true
file_write_period_ms: 10000
buffers { size_kb: 65536 fill_policy: RING_BUFFER }
data_sources { config {
  name: "android.power"
  android_power_config {
    battery_poll_ms: 5000
    collect_power_rails: true
    battery_counters: BATTERY_COUNTER_CHARGE
    battery_counters: BATTERY_COUNTER_CURRENT
  }
} }
data_sources { config {
  name: "android.network_packets"
  network_packet_trace_config { poll_ms: 1000 }
} }
data_sources { config { name: "linux.process_stats" } }
data_sources { config {
  name: "linux.ftrace"
  ftrace_config {
    ftrace_events: "power/suspend_resume"
    ftrace_events: "power/wakeup_source_activate"
    ftrace_events: "power/wakeup_source_deactivate"
    ftrace_events: "sched/sched_switch"
    ftrace_events: "sched/sched_waking"
  }
} }
CONFIG
adb shell perfetto --background --txt -c - \
  -o /data/misc/perfetto-traces/idle.perfetto-trace < idle.pbtx
#   ... half an hour later:
adb pull /data/misc/perfetto-traces/idle.perfetto-trace
```

Open the trace on <https://ui.perfetto.dev>. Count how often threads of the app run
while the screen is off, and compare that with the table in [energy.md](energy.md).

### iOS

iOS stops the app soon after it leaves the screen, so what matters is the app on the
screen, and the background tasks.

```bash
xcrun xctrace list devices
xcrun xctrace list templates    # names differ between versions of Xcode

flutter build ios --profile && flutter install --profile

# Energy, with the phone on the network and not on a cable. Start the app first.
xcrun xctrace record --template 'Power Profiler' --device <id> \
  --attach Runner --time-limit 30m --output power.trace

# What wakes the app and when it runs.
xcrun xctrace record --template 'System Trace' --device <id> \
  --attach Runner --time-limit 30s --output system.trace

open power.trace
```

*Power Profiler* came with Xcode 26. Without a computer, the phone records the same
under *Settings, Developer, Performance Trace*.
