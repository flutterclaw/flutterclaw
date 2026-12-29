# Energy

A phone in a pocket should lose no noticeable battery to FlutterClaw. An agent
that answers on Telegram within seconds has a price, and the user sees it and
decides.

## Availability modes

| Mode | Android | iOS | Who it is for |
|---|---|---|---|
| **While the app is open** | No service | Default | Chats in the app, remote machines |
| **All the time** | Foreground service of the type `connectedDevice`, no permanent wake lock | Not possible | Channels, clients that connect to the phone |
| **While the phone charges** | The service starts with the charger | Background processing when the system allows it | Routines, maintenance |

iOS does not let an app keep a connection open in the background. We say so instead
of playing silent audio to stay alive, which drains the battery and is against
the rules of the App Store. Android keeps the process, not the processor: the CPU
sleeps between packets.

## One policy

`EnergyPolicy` turns the state of the phone into a level, and everything that costs
energy asks for the limits that come with it: `runtime.energy.state.limits`. It is a
function without a timer. The state is computed when somebody asks, and
`runtime.energy.changes` tells of a new one when the phone reports something.

| Level | When | Tools at a time | Sessions at a time | Housekeeping |
|---|---|---|---|---|
| Performance | Charging | 3 | 3 | yes |
| Balanced | Default | 3 | 3 | yes |
| Saver | Battery saver, below 20 %, or hot | 2 | 2 | no |
| Paused | Below 5 %, or overheating | 1 | 2 | no |

When several lines fit, the most careful one counts, except that a charger makes up
for a low battery. The screen follows the level too, from the saver down: no haptics but
for a touch, such as while an answer is written, no motion that only pleases, and no blur
of our own. The page **This phone** says that it saves, why, and what waits.

A level that was entered because of the battery is left later than it began: the
saver at 25 %, the pause at 8 %. A battery that goes back and forth around a limit
changes nothing. The charger ends both at once. Heat and the battery saver need no
such margin, because the system has smoothed them already.

| | Balanced | Performance | Saver and paused |
|---|---|---|---|
| Longest wait before a channel connects again, app open | 15 s | 15 s | 1 min |
| The same in the background | 5 min | 1 min | 15 min |
| Text of an answer goes to clients every | 60 ms | 60 ms | 100 ms |
| Lists of MCP servers that are only old | refreshed | refreshed | kept |

The availability mode above (`energy.mode`) decides whether the phone can be
reached, and nothing else. It does not change the level. Who wants the app to do
less turns on the battery saver of the phone, which the app follows.

### Paused

What a person asks for runs, whoever the person is and however it was asked: a
prompt, an answer in the conversation of a routine, "Run now", and the subagents of
such a turn. A phone that stays silent looks broken. The turn begins with a status
that says why the phone is slow (`empty_battery` or `overheated`).

What nobody asked for just now waits. A routine that is due stays due. It is not
lost, it does not count as failed, and it runs once when the phone has recovered,
however many times it was due. `runtime.cron.waitingFor(job)` says what it waits
for, and clients are told when that begins. Nothing keeps the process busy
meanwhile: the charger or the battery starts it, and the alarm of the system looks
once an hour, for a process that has ended.

Channels stay connected. A message to the phone is a person who asks.

## How late a routine may be

The app does not ask for the permission to wake a phone to the second
(`SCHEDULE_EXACT_ALARM`). It is meant for clocks and calendars, and every such alarm
costs the phone a start of its own. Something that must ring on time belongs in the
clock app; the tool `alarm` puts it there.

| | A routine starts |
|---|---|
| App open, or work under way | On time |
| Android, phone in use or only just put down | Up to 10 minutes late |
| Android, phone lying still for an hour or more (Doze) | Up to an hour late, and no two within 9 minutes |
| Android before 12, in Doze | Usually the same, but the system promises nothing |
| Android, app restricted by the user or the maker of the phone | When the app is opened |
| iOS | When the system thinks it fits: in the night on a charger, or hours late, or not at all |

When iOS wakes the app for a routine, the messengers that can (Telegram, Signal) also hand over
what waits there, for 15 seconds at most and without staying connected. So the result
of the routine can go out to a chat. Nothing asks to be woken for messages.

Android gets two alarms for this, one with a window of ten minutes and one that is
allowed in Doze. The first that rings cancels the other, and when the system sends both
together they count as one. When the process ends before the agent has looked at its
routines, the alarm rings again after 15 minutes, three times at most.

## What it costs to wait for something

| A routine waits for | Costs | Noticed |
|---|---|---|
| A web page | One small request at each look, every 15 minutes at the most. It shares the alarm of the routines | As late as a [routine](#how-late-a-routine-may-be) |
| A file | Reading it, at the same pace | The same |
| A message | Nothing more than the messenger | While the messenger is connected |
| A webhook | Nothing more than being reachable | While the phone can be reached: on Android *All the time*, on iOS while the app is open |
| A place, Android `full` | Proximity alerts of the system. It limits how often apps in the background learn where they are, so the price is small | Some minutes late. A place that was left while the phone was off is noticed at the next crossing |
| A place, iOS | Region monitoring, which uses the cells and networks the phone sees anyway | Usually within minutes. iOS starts the app for it and gives it about 30 seconds |
| The charger | Nothing. Within ten minutes it counts once | At once while the process lives, else when it runs again. Neither system wakes an app for it |

While routines are turned off (`cron.enabled`), the system watches no places either. None of the triggers keeps a timer
of its own, a connection or a lease while nothing happens. A phone without a network does not look, and one that is
almost empty puts off looks and runs alike. What was noticed meanwhile is stored and runs later.

The real price is the model. It is asked when something has changed, and 50 times a day at the most for one routine.
"Look around every 30 minutes" is a routine at set times: 48 requests a day, whether or not there is something to do.

## When the app leaves the screen of an iPhone

Work that is under way holds a lease, and iOS gives all leases together some seconds, about
half a minute. Then they expire, the turn stands still, and it goes on when the app is
opened or woken again. Two things last longer:

- From iOS 26 on, a turn that the user started with a tap asks for time of its own
  (`BGContinuedProcessingTask`). The system shows it with its progress and a button that
  ends it, and may refuse. While it goes on the process is awake, so the other leases stay
  as well: the subagents and programs that the turn waits for. When it is over, the rest
  gets what is left of the common time.
- A background task of the system, for a routine. All leases end with it.

The Live Activity of a run says after five minutes without news that it does not know how
things stand. While the process is awake the app renews it before that, without a change
to show. Once iOS suspends the app nobody does, and then the words are true.

## Rules

1. **No timer while idle.** Work starts because something happened: a packet, a tap,
   the one alarm for the next job.
2. **Wake locks are leases.** Only `WorkLeases` hands them out, for a turn, a tool or
   a transfer. The platform side ends them after a time limit, so a crash cannot leak
   one.
3. **One reconnect policy** for every socket: random delays that grow to 15 seconds
   in the foreground and to minutes in the background, and none while there is no
   network. A connectivity change tries again at once. A connection that died without
   a word is noticed by the system (TCP keepalive), not by pings with a timer.
4. **Offline costs nothing.** Attempts are not spent and nothing is polled until the
   system reports a network.
5. **Streaming is batched.** The gateway sends text every 60 to 100 ms. The screen shows
   it at most eight times a second, together with the next step of the orb, and lays out
   only the last block. Fewer pictures save more than cheaper ones.
6. **Nothing moves by itself.** Endless animations stop when they are not visible, when
   the system asks to reduce motion, and on battery saver. The cursor of a field stands
   still ten seconds after the last letter: every blink is a picture.
7. **Downloads that can wait** wait for Wi-Fi.
8. **Nobody waits, nothing is connected.** In the background a machine is let go after
   half a minute with nothing to do, and at once when the system runs out of memory. A
   chat that was deleted there is not waited for.
9. **Text that is being written stays in memory.** Every write to flash costs energy and wears it. The
   runtime stores a step when it is done, not each piece of it. The app keeps the end of a chat
   for the next start: the last 60 messages, some 50 KB in a chat full of tools. It writes them once
   when a turn is over, or when a note goes to a running turn, and not when somebody only looked. A
   kill in the middle of an answer costs the words of the step under way. If only the app was
   killed, the machine tells them again; if the agent was, it writes that step anew.
10. **Nobody listens to the clipboard.** The composer asks what kind of thing was copied when the
    menu of its text opens.

## What is left when nothing happens

Tests let an hour pass in a time of their own (`FakeTime`), with real sockets, and
count every timer that fires.

| Idle for an hour | Wakes the phone | Why |
|---|---|---|
| The runtime, also with a routine for later | 0 | One timer waits for the routine |
| The gateway without clients | 0 | |
| The gateway with a Hermes client that is quiet | 0 | But the desktop client asks for a sign of life every 15 s, which is 240 packets an hour that only the client can prevent |
| The gateway with OpenClaw clients | 60 | The protocol wants a `tick`. One timer serves all clients, at the longest interval that is safe for them |
| Slack | 0 | Slack sends its own pings |
| Discord | 87 | The heartbeat, every 41 s as Discord demands |
| Telegram | 72 | A request is held for 50 s, the longest Telegram allows |
| Signal over a socket | 0 | |
| Signal with a server in the mode `normal` | 120 | It has to be asked, and holds a request for 30 s |

The counts are timers and requests of ours. Packets that others send, such as pings
of Slack or probes of the system, wake the radio too; only a measurement on a phone
shows them, see [performance.md](performance.md).

The tests are `lifecycle_test.dart` in `fc_runtime` and `idle_test.dart` in
`fc_gateway` and `fc_channels`. Another test fails when an idle screen requests
frames.

### The finished app

The workflow `quiet` runs the release build on an emulator of Android 16 and reads what the
system has counted ([device-tests.md](../device-tests.md)). On 28 December 2026:

| State | Time of the processor | Threads woken | Pictures drawn | Packets |
|---|---|---|---|---|
| An open chat, for 120 s | 10 ms | 111 | 0 | 0 |
| The list of chats, for 120 s | 20 ms | 117 | 0 | 0 |
| The app was left, for 180 s | 0 ms | 55 | 0 | 0 |
| Left, but reachable from the network, for 180 s | 0 ms | 75 | 0 | 0 |
| The same while the phone sleeps, for 180 s | 10 ms | 69 | 0 | 0 |
| An answer is being written, for 30 s | 2.8 s | 3755 | 257 | 311 |

In none of them the app wrote to the disk, held a wake lock, or ran an alarm or a job. An
emulator draws with its processor, so the last line says little about a phone. The others say
that nothing goes on: an open chat took 1810 ms before the cursor stopped to blink after ten
seconds.
