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

## The app

Budgets for a phone of the middle class. **No phone has measured any of this yet.**

| Budget | Why |
|---|---|
| A picture is built and painted in 8 ms | Half of a frame at 60 Hz, a whole one at 120 Hz |
| The page shows itself without the agents, the network or a font | They come when they come |
| While an answer arrives, at most a dozen pictures a second | The orb and the words share 8, the others are for what appears. On an emulator each costs 11 ms of the processor and wakes threads 15 times |
| Nothing happens: no picture and no timer | [energy.md](energy.md) |

`tool/bench.dart` goes through what people do most, with 500 chats and with chats of 200
and 2,000 messages, and prints a table. The machines, the chats and the answers are those
of the tests, so it needs no network. On a phone:

```bash
flutter run --profile --flavor full -t tool/bench.dart    # on an iPhone without --flavor
#   one part of it: --dart-define=ONLY=answer
```

It is installed in place of the app. On Android, if the app on the phone has another
signature, such as the one from a store, `flutter run` deletes it first, with all its
chats and agents. Take a phone without them.

### On a computer

The same program in profile mode on the computer from above, as a Linux program in a window
of 412 × 915 points, on 28 December 2026. It has the look of Android. The processor draws
its pictures and no graphics chip, so times and percentages say nothing about a phone. How
many pictures the app asks for is the same there, but a slow phone leaves some of them out.
Before and after the changes below took turns, three times each; this is the median.

| | Pictures a second, before | After | Processor, before | After |
|---|---|---|---|---|
| An answer, 5 pieces a second | 28 | 8 | 76 % | 27 % |
| An answer, 50 pieces a second | 34 | 9 | 102 % | 32 % |
| An answer, 200 pieces a second | 34 | 10 | 107 % | 39 % |
| An answer, while somebody reads further up | 25 | 8 | 83 % | 30 % |
| A step of the agent takes its time | 25 | 9 | 76 % | 28 % |
| One of 500 chats changes ten times a second | 53 | 9 | 190 % | 47 % |
| Nothing happens, in the list or in a chat | 0 | 0 | 0 % | 0 % |

A letter takes 1.1 ms to build instead of 2.0 ms. What has not changed: with 10 KB in the
field a letter takes 2.4 ms and two pictures, and a picture of something that is scrolled
costs what it did. How many of those there are in a second depended on what else the
computer had to do, so the table leaves them out.

Somebody else repeated four of these rows on the same day, twice each, while the computer
had more to do. The version from before then draws fewer pictures, but the relation is the
same: an answer of 50 pieces a second 24 and 25 against 9 pictures a second and 75 and 77 %
against 33 and 32 % of a processor, one of 500 chats 103 and 86 % against 44 and 46 %.

**Over the budget:** when the list of 500 chats or a chat of 2,000 messages opens, the
slowest picture is too expensive. It takes the thread of the interface about 26 ms of the
processor for the list and 16 ms for the chat, and 26 to 52 ms the first time, without a
service that reads the screen. No single thing is behind it. A list opens with 13 rows of 90
widgets and a chat with two long answers of 300, and each is built once. The length of the
list or of the chat hardly matters: to sort 2,000 messages into lines is 4 % of the picture.

What could be left out is: a page that was left was built again in the same picture. Its
rows that tell a time and its bar are left alone now, so 1,393 widgets are built instead of
1,812 when the list opens after the routines on Android, and 966 instead of 1,199 on iOS.
In the time of the processor that is less than the runs differ among themselves.

**Memory.** Over 50 chats of 200 messages that open and close, the process takes 424 to
431 MB after each ten of them, and does not grow. Most of it is the program itself and the
500 chats of the sample. `leaks_test.dart` proves that nothing holds a chat that was closed,
also when its answer was still arriving.

On an emulator of Android, 30 s of an answer took 14.2 and 15.5 s of its processor before
these changes, with 463 and 515 pictures, and 2.8 s with 257 pictures after them. Its other
numbers are in [energy.md](energy.md#the-finished-app).

### What one picture costs

Counted by tests, so these numbers are the same on every machine. The page is a chat of
200 messages, and the answer has come to a block of code.

| | Before | After | Test |
|---|---|---|---|
| Pictures in the first five seconds of an answer, 50 pieces a second (Android) | 187 | 49 | `live_cost_test.dart` |
| The same (iOS) | 121 | 59 | `live_cost_test.dart` |
| Pictures a second while the orb breathes and words arrive | 36 | 8 | `orb_test.dart` |
| A step of the orb: widgets built, objects painted (Android) | 1, 28 | 0, 5 | `live_cost_test.dart` |
| A few words more: the same (Android) | 60, 348 | 20, 142 | `live_cost_test.dart` |
| A few words more: the same (iOS) | 38, 181 | 16, 108 | `live_cost_test.dart` |
| Pictures for a new line of an answer, with a service that reads the screen | 2 | 1 | `live_cost_test.dart` |
| A step of the agent builds | the whole page | the conversation | `live_cost_test.dart` |
| A letter in the composer builds | the field and all buttons | the field | `composer_writing_test.dart` |
| One chat of a list changes: rows built | all that can be seen | 1 | `chat_feed_view_test.dart` |
| Pictures until a row on Android shows its new text | 14 | 1 | `lists_test.dart` |
| Rows of the page before that are built when the next one opens | all with a time | 0 | `live_cost_test.dart` |

What was behind it:

- The orb and the words each had a clock of their own. Now both move with the steps of
  `StepClock`, and pictures that would have been two are one.
- A widget that is built again below a `LayoutBuilder` makes everything in the same layer
  be painted again. The bars, the body and the composer of a page have layers of their
  own now.
- Pages followed the whole timeline and lists handed out new rows. `LiveBuilder` with
  `select` follows a part, and a row stays the same object while its chat does.
- After a layout Flutter tells assistive technology how long a list has become, and asks
  for a picture to do so. A conversation tells it with the next step of the clock. Tables
  and blocks of code still ask for one of their own when they get wider.
- The shape of a row on Android was not equal to the same shape. So a row that was built
  again moved from one to the other for 200 ms.

Long lists of all kinds build what can be seen (`long_lists_test.dart`), and the chats of
last time are there before the agents are (`running_app_test.dart`).

### The way to the screen

An answer goes from the agent through the gateway and a socket between two isolates to the
client, as text. Measured without a screen, compiled as for a phone, with a model that
writes at an even speed:

| Text goes out every | Pieces a second | Processor | Messages | Bytes |
|---|---|---|---|---|
| 60 ms, as it is | 5 | 3 ms/s | 5/s | 1.8 KB/s |
| 60 ms | 50 | 10 ms/s | 16/s | 6.2 KB/s |
| 100 ms | 50 | 9 ms/s | 10/s | 4.0 KB/s |
| 125 ms | 50 | 9 ms/s | 8/s | 3.3 KB/s |

That is one hundredth of a core, and longer intervals save nothing that can be measured but
bytes. So the interval stays, and other clients keep their smooth text.

### An agent that operates other apps

What takes time there is the model, which reads the whole conversation for each of its answers. The
errand of `errand_test.dart` goes through two simulated apps: find a chat, read an address in it, ask
a map how long the way takes, and answer. The same apps, once with one action for each call and once
as it is, with several steps in a call:

| | One action a call | As it is |
|---|---|---|
| Calls of the tool | 14 | 4 |
| Requests to the model, with the last answer | 15 | 5 |
| Characters the model writes | 586 | 657 |
| Characters the screens take | 3,274 | 2,388 |
| Characters it reads again, over all calls | 32,676 | 8,042 |
| Characters that describe the tool, in each request | 1,597 | 3,953 |

The calls are written by hand, for a model that plans ahead. One that takes each step by itself needs
as many calls as before. The screens take less because a row of a list is one line, and because the
steps in between are not told.

Nothing waits for a fixed time. After a touch the agent goes on 200 ms after the last change, or
after 350 ms when nothing changes, and after 1.5 seconds at the latest. How long that is in real apps,
and what a picture costs, only a phone can tell.

### Linux on an iPhone

An iPhone runs no programs of others, so its Linux is an emulated machine
([security.md](security.md#the-sandbox)). Its engine can be tried on a computer:

```bash
tool/iphone_linux/check/check.py
```

This is one run on the computer from above on 29 December 2026. A new iPhone has a faster processor,
the oldest one a slower one; nobody has measured there yet.

| What | Time |
|---|---|
| The machine starts | 0.2 s |
| A command such as `true` | 16 ms |
| Everything is on the disk and the machine is off | 0.2 s |
| Python starts, with `json`, `ssl` and `sqlite3` | 1.1 s |
| Python adds up a million numbers, `sum(i * i % 7 for i in range(1000000))` | 3.9 s |
| Alpine with its packages is installed, over a fast network | 24 s |

Python without the machine needs about 0.1 s for the sum there. So a program that computes is 20 to 40 times slower, one that waits
for the network or for files hardly at all. The tool for commands tells the agent so.

The machine takes 41 MB of memory after its start and gives back what its programs have freed. The system takes 83 MB of
the storage. While a program there only waits, it takes 0.25 % of a core.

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
emulator of Android 16. On 28 December 2026 it took 1446 ms from a cold start to the first
picture, the median of five from 1152 to 1635 ms, and the app had 141 MB of memory then. What
it does while nobody uses it is in [energy.md](energy.md#the-finished-app).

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

What matters is the app on the screen, the app behind others while it is
[held](energy.md#an-iphone-behind-other-apps), and the background tasks. Compare a night with *Answer all the time* and one without.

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
