# Energy

A phone in a pocket should lose no noticeable battery to FlutterClaw. An agent
that answers on Telegram within seconds has a price, and the user sees it and
decides.

## Availability modes

| Mode | Android | iOS | Who it is for |
|---|---|---|---|
| **While the app is open** | No service | Some seconds after the app has left the screen iOS suspends it | Chats in the app, remote machines |
| **All the time** | Foreground service of the type `connectedDevice` | [A sound that nobody hears](#an-iphone-behind-other-apps) | Channels, routines, clients that connect to the phone |
| **While the phone charges** | The service starts with the charger | The same sound. The app has to be opened once after the charger was connected | Routines, maintenance |

On the page Server these are the switch *Answer all the time* and, below it, *Only while charging*.
`energy.mode` on `auto`, the default on both systems, means *All the time* as soon as the phone has an agent
and an account, a messenger, or is open to the network. That is what a phone that
answers is for, and the permanent notification of Android and the Live Activity of iOS show it. The user ends it in the app.
A phone that comes from version 1 keeps what it did there: `auto_start` becomes `always`, or `open`
if the user had turned it off.

Android keeps the process, not the processor: the CPU sleeps between packets unless something holds it,
see [below](#reliability). An iPhone that plays a sound does not sleep, so it answers at once and has no choice of
how well it can be reached. That costs more battery.

## An iPhone behind other apps

iOS suspends an app some seconds after it has left the screen, unless it plays sound. So while the mode asks for it and
the app is not on the screen, `BackgroundHold` of `fc_native` plays silence, which it makes itself (`SilentSound`). The
session is `playback` and mixes with others: music of other apps goes on, and nothing shows up among the controls for
music. With the app in front nothing plays. Everything goes on meanwhile: messengers, the gateway for clients in the home
network, routines on time, and leases without an end.

For Dart this is the service of Android under the same name: `ReachableService` starts and stops it, `AppLife` counts it as
served, and `ServiceStopped` and `Woken` tell of it. It does not begin for work or a call alone, which have
[ways of their own](#when-the-app-leaves-the-screen-of-an-iphone).

| What happens | What the app does |
|---|---|
| A telephone call, Siri, or an app that wants the sound for itself | iOS takes the sound. The app has some seconds to say goodbye to its clients, and is suspended if it lasts longer. When iOS says that it is over, the silence goes on and the channels look at their connections. Because iOS does not always say so, it also tries after 1, 3, 6 and 10 seconds, and then no more |
| Headphones go away, or the media services start anew | The silence begins again, with a new player if it must |
| An agent speaks, listens or plays something | `SoundDesk` tells the silence first (`setSoundUse`). It stays below what is heard, because there are pauses in which iOS would suspend the app, and takes the session over at the end |
| A live call | The silence rests: a call keeps the app awake by itself |
| Low Power Mode | It goes on. The [policy](#one-policy) saves instead |
| iOS needs the memory, the phone restarts, or the user swipes the app away | It is over until somebody opens the app, and the page *Server* says so. When iOS itself starts the app, such as for a routine, it is tried as well |
| iOS refuses it in the background | A notification says once that the app has to be opened |

The Live Activity shows the agent and the next routine, see [design.md](design.md#the-permanent-notification). A tap opens the
app. iOS lets it begin only while the app is on the screen, and takes it away
after eight hours at most; the app goes on without it, and shows it again the next time it is opened. If the silence
cannot be brought back it says that the app has to be opened, and it goes when the hold ends.

## Reliability

While the processor sleeps nothing in the app advances. A connection can be dead for hours
before anybody notices, and some makers of phones also slow down the Wi-Fi. How much
battery that may cost is the user's choice, `energy.reliability`:

| | Holds the processor and the Wi-Fi | Looks at its connections every |
|---|---|---|
| **auto** | While the phone charges. Also on battery, while a messenger is in use that sends only to an open connection (Discord, Slack, Signal, WhatsApp) and the phone does not have to save energy | 10 min |
| **maximum** | Always | 15 min |
| **saving** | Never | 30 min |

- A messenger that is turned off, or that waits for its owner because its link or its key is over,
  has no connection and does not count as in use.
- The hold belongs to the service and goes with it (`ServiceHold`). It ends by itself after
  an hour unless a pulse renews it. On a charger it is let go while the phone is hot: above
  45 °C, or when Android reports that it has to throttle.
- The look is an alarm that is not exact and allowed in Doze (`Pulse`), of which Android lets
  one through about every nine minutes. It starts a service that is gone, and tells Dart, where
  the channels follow rule 3 below. While the service is gone the alarm is an exact one and rings after a
  minute: for that kind Android lets an app start its service from the background also without an
  exception from the battery optimization. It exists only while the agents are to be reachable all the
  time or the service runs, and ends when the user presses *Stop*.
- While the agents do not work there is no connection to keep, so nothing is held.

**Battery optimization.** Android delays the network and the alarms of an app in Doze, and
from version 12 on lets it start its service from the background only with an exception. So the
app asks for one. The last step of the first start has the row **Run in the background**, which shows the question of the
system at once. Whoever did not pass that step with the agents reachable, such as after restoring a backup, is asked
when they are reachable all the time or while charging, as soon as no page covers the app. Whoever says no is asked again
only after Android has ended the agents, and not within 14 days. *Continue* shows the question of the system
(`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`), or on a phone without it the page with the switch. The row **Battery use** on *Server*
does the same at any time.

## Staying on

Nobody looks at a phone that lies on a shelf, so what stops there has to come back by itself.

| What happens | What the app does |
|---|---|
| The phone restarts, or the app is updated | `BOOT_COMPLETED` and `MY_PACKAGE_REPLACED` start the service, also `QUICKBOOT_POWERON` of phones that only seem to switch off. Since Android 15 the first one also comes when an app that was stopped in the settings is used again, so the count of boots decides whether the page of the server speaks of the phone. After the update from version 1 nobody has chosen a mode yet: then the service starts if the one of version 1 was meant to run (`OldService`), so its messengers answer before the app is opened. Nothing runs before the phone was unlocked once: the files of the app cannot be read until then |
| Android ends the process | `START_STICKY` brings the service back. Where Android refuses that from the background, the pulse does it a minute later with an exact alarm. While the phone charges, the pulse asks for the job of the charger again |
| Android does not let the service start | Each wake is another chance, and the pulse comes once an hour. The user hears of it once until it runs again or the app was opened, however many processes try |
| Android has no urgent time left for an alarm or a button of a notification | From version 12 on such a job is granted a few minutes a day. When they are used up, `WakeWindow` asks for an ordinary job. That one also starts at once while the phone is awake, and may wait while it sleeps |
| The phone is unplugged in the mode *While the phone charges* | The service ends. When an agent still works or a call goes on, it stays until that is over, because Android would not let it begin again without the app on the screen |
| The user presses *Stop* in the notification of work or of a conversation | Everything stops until the app is opened. A restart, an update, the charger and a routine do not undo it. Whoever has the app open starts it again on *Connect*, or with *Start now* on *Server* |
| The agent ends by itself | It starts again at once, but only once in ten minutes. The ports of the one before can still be taken for a moment, so the gateway tries five times within a quarter of an hour. What it left open on the phone ends with it: the control of other apps, and a question nobody waits for any more |
| It cannot start, or has ended twice | The service stays, says that the agents are paused, and `Recovery` tries again after 1, 5 and 15 minutes and then every hour. The user hears of it once, until the agents have worked for ten minutes |
| The app itself ended three times within ten seconds of its start | `StartGuard` starts it without the agents, so that the chats can be read. With nobody looking they get another chance after 15 minutes, 1 hour and then every 6 hours. An open app asks the user instead |
| A messenger or an account cannot go on without the user | A notification for each, once until it works again. It leads to the page where it is mended, and stays when the app is only opened. The runtime tells of a link that is over and of a blocked number (`StopNotice`), and the app of every other messenger, a refused key and used up credit (`BrokenThings`). The tab *Connect* counts them, and the inbox and *Connect* say what to do |
| The agents were gone for 15 minutes or more | When they are back a notification says from when to when, and why. *Server* shows it as well |

The service writes down that it is alive with each pulse and when the phone is turned off
(`ServiceLog`). Together with what Android knows about the end of the last process that tells how
long an outage took. Where Android knows nothing the last look counts, which can be half an
hour old, so only an outage of 45 minutes is told then. `Outside.serviceRun()` gives the
screens the beginning of the service, the reason of its start and the last outage.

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
of our own. The page **Server** says that it saves, why, and what waits.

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
| MCP servers that are programs, idle | end after 5 min, or before the phone sleeps | the same | the same |

At 10 % and below, without a charger, a turn that nobody waits for in the app gets a cheaper model that can do the same
(`engine/stand_in.dart`), unless `energy.cheaper_model` is off.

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

A routine that is due also waits while the phone has no network, unless its model, or one that may stand in for
it, runs on the phone or in the network at home. A run that could not reach anything all the same,
such as behind the sign-in page of a hotel, is tried again and never pauses the routine. The same holds while
a provider is too busy or its limit is used up; when it says until when, nothing starts before.
See [runtime.md](runtime.md#after-a-failure).

Channels stay connected. A message to the phone is a person who asks.

WhatsApp decrypts before the runtime hears of a message, and must not fall asleep between that
and the disk. So its connection holds a lease of its own, from the first frame until its queue is
empty and never longer than the time it asked for. While it fetches what waited, the short pause
between two batches belongs to that. The lease and the hold of the service are two locks that know
nothing of each other: the phone sleeps when both are gone, and letting go of one never ends the other.

## How late a routine may be

"Every day at eight" means eight, so there is one exact alarm for the next routine. A [reminder](runtime.md#reminders)
has one of its own, which shows a finished notification without starting the agent, so it costs next
to nothing. One that also comes to a chat uses the alarm of the routines, and needs the network and no model. Something that must ring on a silent phone belongs in the clock app; the tool `alarm`
puts it there.

| | A routine starts |
|---|---|
| App open, or work under way | On time |
| Android, also while the phone lies still (Doze) | On time |
| Android 12, when the user has taken the permission for exact alarms away | Up to 10 minutes late, and in Doze up to an hour |
| Android before 12, in Doze | On time, but no two within 9 minutes |
| Android, app restricted by the user or the maker of the phone | When the app is opened |
| iOS, held [in the background](#an-iphone-behind-other-apps) | On time |
| iOS otherwise | When the system thinks it fits: in the night on a charger, or hours late, or not at all |

When iOS wakes the app for a routine, the messengers also hand over
what waits there, for 15 seconds at most and without staying connected. On Discord and Slack that is one request for each of
the five chats that matter most. So the result
of the routine can go out to a chat. Nothing asks to be woken for messages.

Without the permission Android gets two alarms, one with a window of ten minutes and one that is
allowed in Doze. The first that rings cancels the other, and when the system sends both
together they count as one. When the process ends before the agent has looked at its
routines, the alarm rings again after 15 minutes, three times at most.

## While an agent operates other apps

The screen stays on as long as the bar above the other apps is there, because an agent cannot go on
without it, and nobody touches a phone that lies at home. That includes the time it waits for an
answer of the user, which ends with the deadline of the question. The bar goes when the turn ends,
after two minutes without a call, and with *Stop*. The user can always switch the screen off, which
ends it too. Nothing of this runs while no agent has the screen, and the bar has no timer but the
one that gives the phone back 10 seconds after a touch.

A phone that sleeps is woken for this only with `energy.mode` `always`, see
[security.md](security.md#the-screen-of-the-phone).

As long as the bar is there, and only then, the system tells the app what changes on the screen, at
most every 50 ms. That is how an agent goes on as soon as an app is still, and waits for something
without looking again and again.

The pill that shows other work above the apps costs less: it does not keep the screen on, has no animation, and changes
when the agent does something else, at most once a second. The app hears of the screen going on and off only as long as there is
something to show. With the screen off there is no window. Its only timers are the four seconds before it comes and the moment in
which it shows the end. The permanent notification changes when the next routine, the agent or the language is another one,
and nothing wakes the phone for it.

## What it costs to wait for something

| A routine waits for | Costs | Noticed |
|---|---|---|
| A web page | One small request at each look, every 5 minutes at the most, and every 15 while the phone saves. It shares the alarm of the routines | As late as a [routine](#how-late-a-routine-may-be) |
| A file | Reading it, at the same pace | The same |
| An email | One connection to the mail server at each look and a few short questions, at the same pace | The same |
| Another routine | Nothing | When its result is there |
| A message | Nothing more than the messenger | While the messenger is connected |
| A webhook | Nothing more than being reachable | While the phone can be reached: *All the time*, or while the app is open |
| A place, Android | Proximity alerts of the system. It limits how often apps in the background learn where they are, so the price is small | Some minutes late. A place that was left while the phone was off is noticed at the next crossing |
| A place, iOS | Region monitoring, which uses the cells and networks the phone sees anyway | Usually within minutes. iOS starts the app for it and gives it about 30 seconds |
| The charger | Nothing. Within ten minutes it counts once | At once while the process lives, else when it runs again. Neither system wakes an app for it |

While routines are turned off (`cron.enabled`), the system watches no places either. None of the triggers keeps a timer
of its own, a connection or a lease while nothing happens. A phone without a network does not look, and one that is
almost empty puts off looks and runs alike. What was noticed meanwhile is stored and runs later.

The real price is the model. It is asked when something has changed, and 50 times a day at the most for one routine.
A routine that looks around every 30 minutes is one at set times: 48 requests a day, whether or not there is something to do.

## When the app leaves the screen of an iPhone

This is about a phone that is not [held](#an-iphone-behind-other-apps): by choice, or because something took the sound.
Work that is under way holds a lease, and iOS gives all leases together some seconds, about
half a minute. Then they expire, the turn stands still, and it goes on when the app is
opened or woken again. Some things last longer:

- From iOS 26 on, a turn that the user started with a tap asks for time of its own
  (`BGContinuedProcessingTask`). The system shows it with its progress and a button that
  ends it, and may refuse. While it goes on the process is awake, so the other leases stay
  as well: the subagents and programs that the turn waits for. When it is over, the rest
  gets what is left of the common time.
- A background task of the system, for a routine. All leases end with it.

- A live call. The system keeps an app awake that records and plays, so the turns of the call go on as well.

A turn that a messenger or a client has started never asks for a continued processing task.
Apple made it for work that the user has just started. Such a turn has the common time: an answer that needs no more
than that goes out, a longer one when the app is opened.

The Live Activity of a run says after five minutes without news that it does not know how
things stand. While the process is awake the app renews it before that, without a change
to show. Once iOS suspends the app nobody does, and then the words are true.

## Linux on an iPhone

The Linux of an iPhone is an emulated machine in the process of the app (`MachineRoom`). It costs memory and, while a
program computes, a core of the processor. So it is on only when somebody needs it:

- It starts with the first command and is switched off three minutes after the last command and the last process that a
  command left in the background. While such processes live, the app looks every 10 seconds whether they still do.
- When iOS warns that memory is short, it is switched off at once if nothing runs in it.
- A command holds the app like other work: by the lease of its turn, or one of its own when another machine sent it
  (`AwakeShell`). As long as something keeps the app awake in the background, programs run on there. An iPhone that is
  [held](#an-iphone-behind-other-apps) behind other apps is awake all the time.
- When nothing holds the app any more, everything in the machine is ended, its disk is written and it is switched off
  before iOS suspends the app (`Leases.onFree`). A process that a command left in the background ends with it.
- A command in the background has no lease, unless the agent asked to hear of its end. Then it has one until it ends, for
  two hours at most and for two commands at a time, on every phone. On an iPhone that is not held such a lease lasts about half a minute
  after the app has left the screen; the command ends with it, and the agent hears of that when the app is back.
- An installation asks for the same time of its own as a turn that the user started with a tap. If iOS ends it all the same, it
  goes on when the app is on the screen again; what was downloaded is still there.
- The machine has 256 MB, or 512 MB to 1 GB on an iPhone with at least 8 or 12 GB. What it uses counts as memory of the app.

## Models on the phone

A model that was downloaded works on the graphics chip and takes about as much memory as its file. It is loaded for a question and
leaves three minutes after the last answer, by a timer that fires once, and at once when memory runs low or an iPhone leaves the app.
Nothing is loaded ahead. A download holds the app like other work that the user has begun with a tap, and what broke off goes on
when the app is on the screen again.

## During a live call

A call keeps the microphone, the loudspeaker and one connection open. It goes on without the screen: on Android with the
service of the type `microphone`, which begins while the app is in view, on iOS with the background mode `audio`. All
of it ends with the call, and the call ends when the user hangs up, when another app or a telephone call takes the
sound, when headphones go away, when the connection cannot be made again, and after ten minutes without a word. A
muted call goes on, but nothing the microphone hears is sent.

TinyASR works on the processor, and only while somebody dictates or talks, or for a recording. Its model takes about 120 MB of
memory. It is loaded for the first words and leaves 45 seconds after the last ones, so that the sentences of a talk do not load it
again. A stretch without a new word ends after 8 seconds, like those of the systems. The model is downloaded only when the
user asks for it: a change of the language offers the other download and does not begin it.

On the screen a call that was made small costs what its orb costs: 24 pictures per second while somebody speaks, 8 while the
agent works, none while it is muted or rests. There is no clock in the strip.

## While an agent plays something

Music or a podcast that an agent plays (`media`) is on the lock screen with its controls: `PhonePlayer` tells the
`PlayingBoard` after every change, and `NativePlaying` of `fc_native` hands it to the system. What the user presses there goes
to the same player, so the agent and the user never have two states. The system counts the seconds by itself; nothing
is sent while it simply plays.

- **Android** keeps the process with a service of its own, `PlayingService` of the type `mediaPlayback`. It starts no Dart and is no
  sign that the agents can be reached. Android lets it start only while the app is in view, or when the user presses
  something in the notification. If an agent starts to play in the background, the sound goes on as long as the service of the agents
  keeps the process, and the controls are there without a service; it starts as soon as the user opens the app. If the network
  is slow, the processor waits up to one minute for it.
- **iOS** plays on with the background mode `audio`, and suspends an app that is not held soon after a pause. A press on the lock screen wakes it.
- The controls and the service go at the end, after *Stop*, when the user swipes them away, and after a pause of ten minutes.
  The music is still there then, and is shown again as soon as it goes on.
- While the next sound loads, its name is there already and *Pause* or *Stop* gives it up. The controls, the service and the sound
  of the phone are not given back in between.
- While somebody speaks, or the user talks with an agent, the music waits and the place stands still.

## Server mode

No phone needs a page to answer. But iOS ends apps behind others when it needs their memory, and hardly ever the one in
front. So for an iPhone or iPad that lies on a charger as a server there is *Server mode*, on the page *Server*: it
keeps the app in front, day and night. Android offers the same page as *Dim the screen* for a phone that stands on a desk.

- The screen does not lock by itself. The page is black with gray text, and 20 seconds after
  it opened or was last touched the light of the screen goes down to 5 % (`setScreenDimmed`).
  iOS keeps a brightness that an app has set until the phone is locked, so the user's own one
  comes back whenever the app is not in front (`ScreenDimmer`). Android has a brightness for
  each window.
- Only on a charger. Without one the screen locks as usual and the page says so, until the
  owner chooses *Stay on with the battery*, which is remembered.
- It shows the time, whether the agents answer, how many requests wait, that there is no
  network or the phone is hot, each messenger with its state, and which agent worked last.
  No titles and no texts of chats, because whoever passes by can read it.
- Everything is at another place every minute, so that nothing burns into an OLED screen.
- It has a timer for the minute of the clock, and one while the screen is not yet dim. What
  else it shows comes as the system and the channels tell it (`ServerWatch.condition`).
- A network that comes back needs nothing from the page: the channels and the gateway follow
  the system here as everywhere.
- *Before you leave it* tells what the app cannot do: keep it on the charger, stay in
  the app, and use Guided Access, with its own *Display Auto-Lock* set to *Never*.
- When the system has ended the app, the page is there again the next time it is opened.
  iOS does not open it by itself.

## Rules

1. **No timer while idle.** Work starts because something happened: a packet, a tap,
   the one alarm for the next job. The pulse of the service is the exception, and it exists only
   while the agents are to be reachable.
2. **Wake locks are leases.** `WorkLeases` hands them out for a turn, a tool or
   a transfer, and the service has one for its connections, see [Reliability](#reliability).
   The platform side ends them after a time limit, so a crash cannot leak one.
   A turn that [waits for its only model](runtime.md#when-another-model-answers) keeps its lease and its place among the
   sessions, for about four minutes, or ten when the provider asks for it.
   One that waits for the first word of a computer of one's own keeps it for up to 15 minutes, and one whose provider only sends signs of life for
   four times the usual limit: 12 minutes, or 40 with models that think for long
   ([limits](runtime.md#when-another-model-answers)).
3. **One reconnect policy** for every socket: random delays that grow to 15 seconds
   in the foreground and to minutes in the background, and none while there is no
   network. A connectivity change tries again at once, and connections that are open
   are looked at. A connection that died without
   a word is noticed by the system (TCP keepalive), not by pings with a timer, except where
   the protocol has a heartbeat (Discord, WhatsApp).
   Discord and Slack do not bring again what came while there was no connection. So with a new one (on Discord a new
   session, not a resumed one) the phone asks once what was written since in the chats, channels and threads it knows
   (`SeenPlaces`): at most ten requests, and for no longer than messages are answered.
   No timer advances while the phone sleeps, so whenever the system wakes it the
   channels look at the clock that counted the sleep (`Clock.elapsed`): waits that are
   over end, a heartbeat that is late is sent or the connection renewed, a request
   that is overdue is asked again, and a quiet socket gets one ping
   (`ChecksConnection`). For WhatsApp this ping has 6 seconds. The look holds the phone awake
   until a dead connection is replaced, for 15 seconds at most.
4. **Offline costs nothing.** Attempts are not spent and nothing is polled until the
   system reports a network. A turn keeps its lease for the first two minutes, ten in the background, and then
   [waits without one](runtime.md#when-another-model-answers) and without a place among the sessions. Where the system has
   stopped the app meanwhile, the work goes on as soon as the app runs again.
5. **Streaming is batched.** The gateway sends text every 60 to 100 ms. The screen shows
   it at most eight times a second, together with the next step of the orb, and lays out
   only the last block. Fewer pictures save more than cheaper ones.
6. **Nothing moves by itself.** Endless animations stop when they are not visible, when
   the system asks to reduce motion, and on battery saver. The cursor of a field stands
   still ten seconds after the last letter: every blink is a picture.
7. **Downloads that can wait** wait for Wi-Fi. A file of a message does not: what the owner or somebody who was let in sends in a
   private chat is fetched up to 25 MB on mobile data too. Files in groups, of strangers, and videos that the model cannot watch
   have a limit of 5 MB there, and all files while Data Saver or Low Data Mode is on. A model, the one built into an Android phone or an open one, is downloaded only when the user
   taps for it, and the system does it.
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
| WhatsApp | 0 from the channel | The connection asks whether the server is there when nothing arrived for 30 s, at most 120 times an hour. While the processor sleeps they wait, and a message that arrives wakes it. Turned off or not linked: nothing |
| Telegram | 72 | A request is held for 50 s, the longest Telegram allows |
| Signal over a socket | 0 | |
| Signal with a server in the mode `normal` | 120 | It has to be asked, and holds a request for 30 s |
| Linux on an iPhone, off | 0 | It is off three minutes after its last use. While a program runs there in the background the app looks 360 times an hour, but the program itself keeps the processor busier than that |
| The pulse of the service on Android | 2 to 6 | See [Reliability](#reliability). Not in the tests of the packages, which have no Android |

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

In none of them the app wrote to the disk, held a wake lock, or ran an alarm or a job. The table
is from before the service had a pulse, so the two rows about a reachable phone have to be
measured again. An
emulator draws with its processor, so the last line says little about a phone. The others say
that nothing goes on: an open chat took 1810 ms before the cursor stopped to blink after ten
seconds.
