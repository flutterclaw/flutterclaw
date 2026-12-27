# Energy

A phone in a pocket should lose no noticeable battery to FlutterClaw. An agent
that answers on Telegram within seconds has a price, and the user sees it and
decides.

## Availability modes

| Mode | Android | iOS | Who it is for |
|---|---|---|---|
| **When open** | No service | Default | Chats in the app, remote machines |
| **Always available** | Foreground service of the type `connectedDevice`, no permanent wake lock | Not possible | Channels, clients that connect to the phone |
| **While charging** | The service starts with the charger | Background processing when the system allows it | Routines, maintenance |

iOS does not let an app keep a connection open in the background. We say so instead
of playing silent audio to stay alive, which drains the battery and is against
the rules of the App Store. Android keeps the process, not the processor: the CPU
sleeps between packets.

## One policy

`EnergyPolicy` turns the state of the phone into a level, and everything that costs
energy asks it.

| Level | When | Effect |
|---|---|---|
| Performance | Charging, app open | Full animation, three tools at a time |
| Balanced | Default | The same without prefetching |
| Saver | Battery saver, or below 20 % | Two sessions, no haptics on streaming, no blur, longer reconnect waits, no maintenance |
| Paused | Below 5 %, or overheating | Running turns finish or stop, nothing new starts by itself |

## Rules

1. **No timer while idle.** Work starts because something happened: a packet, a tap,
   the one alarm for the next job.
2. **Wake locks are leases.** Only `WorkLeases` hands them out, for a turn, a tool or
   a transfer. The platform side ends them after a time limit, so a crash cannot leak
   one.
3. **One reconnect policy** for every socket: random delays that grow to 15 seconds
   in the foreground and to minutes in the background, and none while there is no
   network. A connectivity change tries again at once.
4. **Offline costs nothing.** Attempts are not spent and nothing is polled until the
   system reports a network.
5. **Streaming is batched.** The gateway sends text every 50 to 100 ms, the UI lays out
   only the last block, at most once per frame.
6. **Nothing moves by itself.** Endless animations stop when they are not visible, when
   the system asks to reduce motion, and on battery saver.
7. **Downloads that can wait** wait for Wi-Fi.

The same rules are checked in CI: a test fails when the idle runtime schedules a
timer, and when an idle screen requests frames.
