# Design

> **Quiet paper, vivid agent.** Surfaces are neutral and calm. Color belongs to the
> agent you are talking to, and the one color with a fixed meaning is amber: *it
> needs you*.

The mascot is a red lobster with wings that run from azure through violet to
magenta. The interface takes the wings: every agent is a small orb of three
blended colors. It is the only thing that glows, and it breathes while the agent
works.

## Principles

1. **A chat with an agent is the product.** Where the agent runs is an attribute of
   it, shown but never in the way.
2. **Each platform gets its own app.** Liquid Glass and the Human Interface
   Guidelines on iOS, Material 3 Expressive on Android. Same structure, same words,
   different materials. Nothing imitates the other platform.
3. **Say what happened, where, and whether it can be undone.** Always in the words
   of the user, never with the name of a function.
4. **Ask at the moment of need.** Permissions, keys and sharing are asked for when
   something needs them, not before.
5. **Nothing steals focus.** Arrivals change badges and cards; the user opens them.
6. **Every state is designed:** empty, loading, offline, partial, failed, done.

## Words

| Say | Not |
|---|---|
| Agent | Profile, bot, persona |
| Chat | Session, thread, conversation |
| Server: what this phone is, and the technical page about it. Not on the first page of a tab, and not in what a beginner reads | Gateway, host, daemon |
| Machine: "This phone", "Studio Mac" | Gateway, node, host |
| Routine | Cron job, automation, task |
| Needs you: an agent waits for an answer. Waiting for you: a person or a result does | Pending approval |
| Allow once, Don't allow | Approve, deny, grant |
| What agents can use | Permissions matrix, capabilities |
| Skill, memory, model | the same |
| AI provider: "OpenAI", "Your own server" | Company, vendor, model provider |
| Account, connect an account | Login, add a provider |
| Messenger | Channel, integration |
| Connectors (the page), service (one of them) | MCP server, plugin, integration. “MCP” is named only where somebody adds a server of their own |
| Default, default model, reset to default | Standard, usual |
| Needs attention: something is wrong and stays wrong until the user looks at it | Needs a look, trouble |
| Connect: a machine, a messenger, a service, an account; also the tab where that happens | Add, link, pair |
| Turn on, turn off | Switch on, enable, activate |
| Permission, allow | Approval, consent, "your yes" |
| Right away: without waiting. At the same time: together | At once |
| Continue | Go on, proceed |
| Restart | Start anew |
| Move: the data of the old version into the new one. Restore: a backup, or something from the trash | Bring over, move in, take over, bring back |
| Others could read what you send | Read along |
| Picture: any image. Photo: what a camera took | Image |
| Tell it now: a message for an agent that still works | Steer |
| Reads long chats: how much text a model can take in | Long memory. Memory is what an agent remembers |
| Turn a recording into text | Write down, transcribe |
| Secure storage | Keychain, safe |
| Email, flashlight, canceled, track | E-mail, torch, cancelled, title (of a song) |
| Red, orange, yellow, green, teal, light blue, blue, violet, pink, gray | Coral, tangerine … (names of the design system) |

Short sentences, verbs on buttons, no exclamation marks, no "please", no "Loading…".
An error says what happened, what is safe and what to do. What is wrong with a field
stands below it, and the page moves until it can be seen. Everything is written in
ICU messages with real plurals; sentences are never glued together, and whole ones that follow each
other go through `joinSentences`, because Chinese and Japanese have no space there. Where one thing is said
in other words than several, it has a text of its own: the plural form "one" is also that of
21 in some languages, and Flutter loses `=1` beside `one`. The names of pages and
buttons stand in quotation marks inside a text, and a text that quotes another says so in
its description. `Words.list` and `Words.row` put lists together, and `When.within` writes a
day as it stands in a sentence. The technical
word of Hermes or OpenClaw appears once, as a subtitle, where a person following
their manuals would look for it ("Device Access", "Setup code").

The packages below the app speak to people too: a card says what a tool will do, a messenger
answers a command. They keep whole English sentences in the code, `say('Allowed: {action}',
{'action': action})`, where `say` is the present `Phrases` of `fc_core`. `dart run
tool/words.dart` collects them for translators in `lib/words/phrases/en.json`, with a note
where the place is not obvious; a translation is `<language>.json` next to it. `PhonePhrases`
in `lib/host` loads the one of the app's language, with its days, times and numbers, and
`HostServices` carries it to the isolate of the agent whenever it changes. What only a model
or a log reads stays English, and so do the texts the protocols of Hermes and OpenClaw give.
A value inside of a sentence often comes from outside. In languages written from right to left
`Phrases` keeps its direction apart from that of the sentence. On the screen, `NaturalText` shows
what a person or an agent wrote in the order of its own language, in line with what is around it.
`NaturalText.label` is for a line of facts, which stay in the order of the app one by one. Numbers
are written with the digits 0 to 9 in every language, as in the times, prices and tables of the
agents.

## Structure

```
Chats (n)      Connect           Routines      Agents            four destinations
  ├ Inbox        ├ messengers      └ routine     └ agent
  └ chat         ├ connectors                        profile button ▸ Settings
                 ├ email, web search
                 └ Advanced ▸ Server
                     ├ who has access
                     └ test
```

What it is good for comes first, and how it works one level below. The first page of a tab
has only what somebody without experience understands and needs: whom to write with, which
messengers and mail to connect, one switch. That this phone is a server, with an address,
access and power, is on a page of its own behind *Advanced*. Nothing is only there that a
beginner has to do: what keeps the agents from answering is on *Connect* as well.

This phone does its work alone. Being a client of other machines is the smaller part, so what is
about them stands under *Advanced* in the settings, and no page sends anybody to a computer because
something is missing here.

- **Chats** is a list of chats of one machine or of all of them, with a composer at
  the bottom, so that writing starts a new chat with one tap. Above the list a card, *Get more
  from* the assistant, offers what the first start leaves out (messengers, its use of other
  apps, notifications), each only while it is not done, until it is closed; one row where text is
  large or the window is low. It does not follow the card *What's new* of somebody who had the
  app before, which has offered the same. The filter is in the bar only when there is something to sort out
  or an archive to reach.
- **Inbox**, a button in the bar of Chats, has *Needs you* (approvals, questions, people who
  want to write to an agent, sign-ins) and *Updates* (results of routines, failures). The badge
  counts only what waits for an answer, on that button and on the tab. iOS gives a window five
  tabs, and search is one of them.
- **Connect** (`Destination.server`) is what the agents are connected with, in this order: what
  keeps people from reaching them, and nothing when nothing does; what agents ask is not repeated
  here, Chats counts it · *Messengers*, those connected with their state, or as long as there is
  none WhatsApp and Telegram with their guides, which anybody finishes in minutes, and one row to
  the others; Signal is among those, because it needs a computer that runs all the time ·
  *Connectors*, those connected with their state, the broken ones first, or as long as there is none a few
  that most people know, and one row to all of them ·
  *For your agents*: what they can use, email, who searches the web · the switch *Answer all the time* with one
  sentence · *Advanced*, which opens Server. A messenger that is broken is the first of
  the messengers, and its page says what helps. The badge counts messengers and accounts that do not
  go on without the owner.
- **Connectors** (`ServicesPage`) is a list of services by name, in the words of what people use them for, with
  one search: what is connected, what can be (`connectors.dart` of `fc_runtime`), email and the calendar for
  those who look for Gmail or Google Calendar there, and last *Something else* for the address of any MCP
  server. A tap opens a sheet (`connect_sheet.dart`) with one button. It opens the page of the service in the
  browser, which closes by itself when the user has signed in, and the sheet says that it is connected and offers a
  first question to an agent. Where the service wants a code (GitHub), the sheet shows it
  first, and its button copies it and opens the page. A service with a key leads to the page that makes it, and one without an account is
  connected at once. The page of a service with an account has *Add another account*: it asks for a short name, and the same
  sheet says that the browser may still be signed in with the first one. What to do when the browser does not come back is behind *Nothing happens?*. When an agent
  connects a service and the user has agreed on the card, the same sheet opens over the chat
  (`asked_sign_in.dart`) and closes when the agent goes on.
- **Server** (`ThisPhoneSpot`), also opened from the settings and from *This phone* among the
  machines, has all that is technical: whether the agents answer now, since when, and who or what
  started them · the switches *Answer all the time* and *Only while charging* · the
  address with its code for a camera, the switch for the network, who has access and who is
  connected · the last turns, the next routine and the tokens of today · power, how hard the
  phone tries, and advice for one that is always plugged in · the test · Linux.
  What is on Connect is not repeated.
  On an iPhone the page also says what ends it there. *Server mode* is below the switches on iOS, and *Dim the screen* below
  the power on Android: a black page that keeps the screen on, with the time and how the agents are,
  everything at another place every minute, so that nothing burns in
  ([energy.md](energy.md#server-mode)). *Server* under *Advanced* in the settings opens the same page.
- **The test** of the server looks at each part anew when the page opens: does the account
  answer, are the messengers connected, does the gateway answer at its own address in the
  network, does Android hold the app back, are notifications allowed, when did the phone wake up
  last, is there space. Each problem opens the page or the question that mends it, and is looked
  at again when the user comes back.
- **Routines** are grouped: needs attention, scheduled, paused, finished. Ideas stand below the empty field for the task of
  a new routine, and the list leads there. A routine that failed offers what helps first, by what is known about its account:
  the account itself, the page where one pays, another model at once; else *Run again*. Without notifications its page says
  that its results cannot reach the user, unless they go to a messenger.
- **Agents** are grouped by machine. An agent page has its orb and name, *New chat*, its
  chats and routines, and under *Who … is* personality, memory and skills. Files, model,
  what it can use and when it asks are what few people change: they are folded into one row,
  *Advanced*, at the end. It opens by itself while the account of the model needs the user,
  and the row of the model says why. On the second step of *New agent* the model stands last,
  too. *When it asks* lists
  what the user has allowed this agent for good, and apart from that what one routine may do;
  each row names the thing ("Calendar"), what exactly is allowed, and how to take it back. It
  also leads to *Rules for all agents*: "No rule", "Allow", "Ask" or "Never" for each set of
  tools. A permission without an effect says why. The editor of a routine does not offer what
  would have no effect, shows what all agents may as switched on for good, and the page of a
  routine names all it does without asking, whoever has allowed it.
  Turning something on there asks for the permission of the system at once, because nobody is
  there to answer when the routine runs. What an example needs, or what the words of the task speak of (word lists in
  `routines.arb`, for each language), stands first there. If some of it is not allowed when the routine is saved, one
  question lists it with what each permission means: *Allow and add*, or *Add without*. Closing it saves nothing. The
  words only decide what is asked, never what is allowed, and a service that is named is
  offered without the tools that say they delete things. It is off when some of its tools only read, which needs no permission.
  The permission for notifications is asked for after the first routine is saved.
  *Files* shows the folder of an agent. A text that is shown as a whole can be written in; it is
  saved like the personality, when the user is done, leaves or puts the app away. The agent writes
  there too: what it wrote meanwhile is not replaced before the user has chosen, and *Undo* brings
  back what the save replaced.
  The pages of memory and skills say when the tools for them are turned off, and lead there.
  In lists of what an agent may do, here and in routines, a tool has a name that tells of
  no time (`nameOfTool`: "Search the web"); "Searching the web" is said only while it does.
- **Settings** are short groups, what matters most first: what needs the user, only while there
  is something · AI account, Usage · Notifications, Voice, Appearance · Privacy, What agents can
  use, Storage and backup · Help, About · and last, alone, *Advanced*. That page begins with
  *Server* (with its state), *Machines* and *Log*, and goes on with the settings that have no
  page of their own. One that also stands on another page, such as *Answer all the time*, has the
  same name there, and a tap opens that page. A page further down, opened from elsewhere, marks the row that leads to it.
- Search is the trailing tab on iOS and the bar on top of each destination on Android. Before
  anything is typed iOS shows the agents there, like the apps that Spotlight proposes.
- A page about an agent, a machine, a device, an account, a service or a messenger begins with
  its picture and its name. The bar says the name only when that is scrolled away.
- The **machine switcher** is part of the title of Chats and Agents and appears once
  there is more than one machine.

### Windows

| Width | iOS | Android |
|---|---|---|
| under 600 | Tab bar; a chat covers it | Navigation bar; a chat covers it |
| 600 to 839 | Tab bar on top, one pane | Rail, one pane |
| 840 to 1199 | Sidebar and chat | Rail, list of 360 and chat |
| from 1200 | Sidebar, list, chat | Wide rail, list, chat, details of 320 |

Text columns are at most 720 wide. Selection, scroll position and draft survive
rotation, folding and resizing. Large accessibility text falls back to one pane.
Beside the rail of Android each pane is a surface with round corners below the status bar,
and the rail stands on the same ground as they do. No line is between them.
The rail also holds the one floating button: the main action of the list that is open, or
*New chat* where the list has none. On a phone that action floats over its list.

Beside a list there is always a page. On iOS the rows of such a list have no arrows, as in the
apps of the system: the chosen one says what is open. While nothing was chosen, Chats has a new
chat there, with the only composer of the window, Connect the messengers, Agents the agent the
user writes with, and the settings *AI account*, their first row. Such a page is nobody's choice (`AppNavigator.standIn`) until the
user begins something in it: a window with one pane shows the list instead, and it does not
come back after the app was ended.

## Color

Tokens live in `fc_design`. Screens use roles, never literal colors.

- **Surfaces.** iOS uses the system backgrounds and grouped backgrounds. Android uses
  the roles of Material, from the wallpaper if the user wants it or from our own
  scheme. The first frame waits for them, so that nobody sees other colors for a moment,
  and the window has the color of the page before the app is there (`FcFirstGround`).
- **Depth on Android.** What lies higher is lighter: white rows on a gray page in the
  light, gray rows on a page that is nearly black in the dark. Fields, cards and wells
  ask what they lie on (`controls/ground.dart`) and always differ from it by one step.
  A sheet takes the next step of all of these.
- **Accent of the app:** `wing`, violet-blue. It tints the selected tab, links and the
  main action outside a chat.
- **Agent hues.** Ten: wing, coral, tangerine, lime, leaf, lagoon, sky, cobalt, orchid,
  graphite. Each has a solid color (4.5:1 with its text and on the surface), a
  container for the bubble of the user (7:1 with its text) and three colors for the
  orb, for light and dark. They are generated in OKLCH by
  `packages/fc_design/tool/gen_palette.dart`, which also checks the contrast.
- **Amber means "needs you"** and nothing else. Red is for failures that need action
  and for destructive buttons; green for "connected" and "done"; blue for hints.
  Color never carries a meaning alone: there is always an icon or a word. In a line of
  text only the symbol is amber or green, so that a list in which several agents wait, or
  all machines are connected, stays calm.

## Type

System fonts and system sizes: SF Pro on iOS, Roboto on Android, always through text
styles and always following the user's text size. No text below 11 pt. Code is set in
a monospaced face, 13 to 15 pt. The one large gesture is the greeting of an empty chat.
On Android the letters stand a little closer than in the type scale of Material, as in
Google's own apps. On iOS text that is shown at 20 pt or more uses the display cut of
SF Pro and smaller text the text cut, each with Apple's spacing. The engine chooses
neither by itself, so `FcType.apple` does.

The first page of a destination has a large title. On Android it stands in the row of
the buttons and shrinks in place when the page scrolls; if it does not fit there, or
something stands before it, it has a row of its own below them.

## Shape and space

- Spacing steps: 4, 8, 12, 16, 20, 24, 32, 48. Screen margins 16, 20 from 600 wide.
- Targets are at least 44 pt on iOS and 48 dp on Android.
- Corners are concentric: inner radius = outer radius − padding, at least 8.
- iOS: continuous corners; rows in grouped lists 26, cards 22, wells 12, composer 28.
  Android: large 16 for cards, segmented groups 20 outside and 4 inside, composer 28.
- Android: an icon that stands for a thing (a machine, a page of the settings) lies on a
  circle in one of the containers of the scheme; one that describes an action has no ground.
  The groups of a long list differ in that container, so that a place is found again before
  its name is read. The large symbol of a page about one thing lies on a shape of
  Material 3 Expressive.
- What is docked at the bottom on Android has the page behind it, solid, with a short
  fade above. No row shows between it and the navigation bar.
- A notice stands above what is docked at the bottom of a page and above the floating
  button of Android with its open choices, and waits while a menu is open. An empty page
  does not repeat the action of that button (`FcEmpty`).
- One elevation: things that float over scrolling content. No shadows elsewhere.

## Glass

Only for controls that float above content on iOS: tab bar, toolbars, composer, menus,
all drawn by the system from iOS 26 on. Content is never on glass and glass is never
on glass. Before iOS 26 and with *Reduce Transparency* the same controls are opaque
with a hairline. We do not imitate glass with shaders. The glass of the composer is a view
of the system in the middle of ours. It is there only while nothing lies over its page: its
shadow would show on top of a sheet.

Below a sheet the bars leave, because they are above everything we draw. Only the sidebar of an
iPad stays where it is and is dimmed with the page: a view of the system lies over it and
follows the scrim, frame by frame, that Flutter draws over the rest. The sheet is in the middle
of what the sidebar leaves. A touch on the sidebar is one on the scrim then, and neither a
screen reader nor a keyboard gets to it. While the window has another size than when the sheet
opened, the sidebar is hidden too, and the sheet has the whole window.

In the sidebar of an iPad the buttons above and below the tabs have their symbols and titles
in line with those of the tabs. The system gives the selected tab the accent. With a keyboard
attached, it is gray while the focus is somewhere else, and that stays so: it says where the
focus is.

## Motion

| Moment | iOS | Android |
|---|---|---|
| Navigation, sheets | System transitions | Predictive back, shared axis from the system |
| Another destination | At once, like the system | Fades in on the ground of the window, 150 ms |
| Press, selection | System | Expressive springs, corner morph on the main action |
| Message appears | 250 ms rise of 8 pt and fade, once | same |
| Agent works | The orb breathes: 4 s cycle, scale 0.97 to 1.03, at 8 steps per second up to 64 pt and at 24 above or while it follows a voice | same |
| Done | The orb settles, light haptic | same |

One expressive moment per screen. With *Reduce Motion*, on battery saver, or when not
visible, nothing moves by itself. Haptics: sent, answered an approval, routine
finished, error.

## The chat

**Header.** Orb and name of the agent, below it where it runs if there is more than one
machine. A tap opens the details of the chat. iOS shows that with a chevron that points
sideways, or with the glass around the title from iOS 26 on; Android shows no symbol, as in
Google's Messages, and the menu has the details as well. In a new chat the title is a menu of
the agents, with an arrow downward, on glass as well. The menu has details, share, rename.

**Transcript.** Replies have no bubble and use the full column. What the user wrote is
in a bubble tinted with the hue of the agent, at most 78 % of the width. Time is shown
between messages that are more than an hour apart and on demand.

**Work.** While the agent works there is one live line with what it does now, "Checking
your calendar · 12 s", and a stop button. Afterwards everything before the answer folds
into "Worked for 18 s · 3 steps". Opening it shows the steps with their target, duration,
result and where they ran; "Details" shows input and output. Images, files and answers to
approvals stay outside of the fold. Red only when something failed for good.

**A running command.** Below the live line, a command of an agent of this phone can be
stopped by itself, and the answer goes on; the button comes after three seconds, so that
quick commands do not flash it. It shows the end of what the command has printed so far. One that can be answered has a
field as well: what is typed there goes to the command, not to the agent, and *Done
typing* ends its input. Where the last line asks for a password, the field hides it. A command of the
user after `/sh` looks the same above the composer.

**Streaming.** The first words appear at once, the rest at most eight times a second,
with the same picture that moves the orb. Finished blocks are never laid out again. The view follows the end only when it is already there;
otherwise a button takes the reader to it. Pulling the conversation
down, or touching it where nothing else answers, puts the keyboard of the screen away; with
only a hardware keyboard the text field keeps the focus.

**Composer.** One capsule: plus, text, and one round button that means *talk*, *send* or
*stop*, never two of them. After *send* the button ignores taps for 700 ms, so a double
tap cannot stop the answer. Plus offers photos, camera, files and commands;
everything becomes a chip first and nothing is sent by itself. It offers no location: an
agent asks the phone for the place itself when it needs it, with your permission, also from
another machine, and a place for somebody else to read is shared as text from the map app. Below the text, a quiet
pill shows model and effort. Writing while the agent works steers it; a long press on
send offers *Tell it now* and *Send when it’s done*. The capsule never reaches the bar at the
top: longer text scrolls inside of it, and where the keyboard leaves very little, as on a phone
on its side, everything is in one row and the pill and the lines above it wait. A wide window
shows the pill before anybody has touched the text, unless it is low. Large letters
must not cover the page: without the keyboard the capsule of iOS stays one row, and the hint
and the pill shrink to their usual size before they are cut (`FcOneLine`). Drafts are kept
per chat. Whoever leaves while they change an earlier message finds the new words as a draft, above the older one.
From 60 % of the way to the next summary on, a small ring stands next to the round button, from 80 % on a heavier one
in amber. A tap shows how much is used and offers to summarize now. Below 60 % nothing is there. A picture gets into its chat also when Android ended the app while the camera was
open. What another app shares while there is no agent waits on the phone until there is one.

**Who gets the answer.** In the chat of the agent with somebody in a messenger, a line directly above
the text says *Answer only here* or *Answer also to Ana on WhatsApp*, and opens a menu with both
(`FcAudience`). It begins with *only here*, is remembered for each chat on this phone, and never goes away:
where the keyboard leaves little it becomes one low line, while all others wait. The second choice is bold and in
the color of the agent, not amber, because nobody is asked for anything. The choice is written into each message
when it is sent and counts for that one, also when it waits for a connection. What is not written in the
composer stays here: another answer, *Continue*, a message that is tried again after the machine lost it, *Talk*, and answers
from a notification. A message does not steer the agent in such a chat but waits for its own answer, so that
a private remark does not end up in what somebody else gets. Below an answer that the messenger
does not have, a line says that it waits, failed, or may not have arrived.

**Paste**, from the menu of a long press or with the keys of a keyboard, adds a picture or a
file that was copied in another app. What comes first is what was copied: a picture can have a
caption, and a text from a page can have pictures in it. The rest is left out. The menu is that
of the system and has one *Paste*, in its usual place. For a text on an iPhone this is the item
of the system itself, which pastes without a question. When the file is gone or too large, or the
user said no to iOS, a notice says so.

**Choosing a model** is one sheet everywhere (`showModelSheet`). Its first view is about one screen however many
models there are: the one in use with *Thinking* below it, at most five recommended ones with one reason each ("Best
for most things", "Most capable", "Fast and cheap", "Free"), the last three used, and the way to all. Behind it are
the accounts, the makers with a count where an account has more than a dozen models of several, and the models, those
with a newer version folded. A model is only recommended when its account lists it, and only called older when the
list has a higher version of the same family before it. The search field stays on top and searches everything. A price
is "Free", "$", "$$" or "$$$" (`priceLevelOf`) and is read aloud in words; exact prices are behind the *i* of a row. A
model of a plan has no price, only "Uses your plan up faster", and the strongest one never stands without a word about
its cost. Several accounts can have the same model, so what is in use is told by account and model together. On
Android, Back goes one step back in the sheet. *AI account* has the model in use, the accounts, and pictures and voice
notes with the model that does it; what takes over when a model does not answer is under *Advanced*, which opens
itself when something in it is broken. The page *Model* of an agent does the same. On the page of an account a single
key and the longest chat of an own server are under *Advanced* too; several keys are in sight.

**Failures** are cards with the right remedy: *Open account*, *Choose another model*,
*Open billing*, a countdown, *Continue*. What was already written stays.

**Voice messages** play where they are: play and pause, a line that shows and moves the
place, what is left, and the speed, which holds for all of them. One plays at a time. It is
held by a call, another app, dictation and talking, and goes on only when the user says so;
it ends with the chat, with the lock, and when it is sent, removed or thrown away. There is
no waveform, because nobody knows the levels, and nothing is drawn while nothing plays.

**Talk.** A conversation by voice has a page of its own, `TalkPage`, with a large orb and what both say. It is no trap:
the arrow at its top, the back button and *Keyboard* make it small, and only *End* ends it. Small, it is a strip
(`FcCallStrip`) at the top of the app, above every page and behind the lock: the orb that follows the voice, the name of the
agent, what it does now, mute and end. A tap makes it large again. The strip is amber when only the user can go on. After a
rest it offers *Resume* in place of *Mute*. `FcTopStrip` keeps it below the status bar, the Dynamic Island and the
bars of iOS 26, and gives all pages the room it takes through their `MediaQuery`, so no page has to know of it. Its
texts have one line each and shrink before they are cut. In the largest letters the name goes and the state stays.

The chat below is an ordinary chat meanwhile. What the user says grows in it as a bubble with *Listening* below it and becomes a
message; the answer appears while it is spoken. One can scroll, open other chats, add pictures and write. What is written in the
chat of the talk goes into a live call. Without one it is the next turn, which is answered aloud, and a sentence that the
user is in the middle of goes on. Dictating, voice messages and *Listen* wait until the talk is over. There is one talk at
a time: beginning another one ends it, and what was said and not sent becomes the draft.

Two rising tones say that the microphone is on, and a falling one that the talk is over, for somebody with the phone at the ear. They
are made in code (`call_tones.dart`) and played through the sound the talk holds: once each, not while media are
silent, and the microphone is off or not listened to meanwhile.

**Dictation** puts the words into the field and sends them after three seconds of silence, or with *Done*, together with what the
field has already. Not when the user cancels, goes elsewhere or changes an earlier message, nor when something cut the sentence
short: then the words stay in the field. With *Send what I dictate* off on the page *Voice* they always stay there to be corrected.

**TinyASR** is a switch of its own on the page *Voice*, off at first (`OwnRecognition`). Its row says how large the download is before
the user decides, then how far it is, and what is in the way. Dictating and talking look the same with it: `ChosenRecognizer` takes
TinyASR when its model for the language is there, and the recognition of the system in every other case, so that turning it on never
takes anything away. The code is part of the app, because the stores allow no app to download code; what is
downloaded is data, from a pinned revision, and its SHA-256 is checked before it gets its name. It runs in an isolate of its
own (`EarWorker`), with the microphone of live calls (`NativeLine`) but without their echo canceller. A phone whose library does
not load does not show the switch.
Where the phone listens itself in a talk and TinyASR is off, the talk offers it with the size of the download until the
first words. *Not now* ends that for good. A live call hears by itself, so it offers nothing.

**Empty chat.** A large orb, a greeting that fits the time of day, and up to four
suggestions that fit what this agent can use. An agent of this phone with nothing in its memory about the user
begins with *Get to know me*: it asks a few questions and saves the answers in `USER.md`. Below bars of glass the orb throws a faint
light in its own colors on the page, which stands still. On an iPhone the suggestions are tiles in two columns, with the
symbol on top. The bar below the list of chats opens it with
the keyboard; the page is there itself while both move, not a picture of it, and the orb
becomes as small as the room asks.

### Approvals

```
 ◉  Molty wants to send a message
 ┌────────────────────────────────────────┐
 │ To Ana · Telegram                      │
 │ "I'll be there at 7."                  │
 └────────────────────────────────────────┘
 From this phone · Can't be undone
 [  Don't allow  ]        [  Allow once  ]
                More options
```

The card shows exactly what will happen, where, and whether it can be undone. The wider
answers ("for this chat", "always") are under *More options*, and "always" shows what it
covers and where to take it back. There is no "allow all". *More options* is the same gray
word on every card, also in the inbox: the answers are what counts. On a white page of
Android the card has the ground of "needs you" for as long as it waits, and its two answers
are the size of a main action. The card closes when the
machine has confirmed, and says who answered if it was somebody else. If the machine is
offline the buttons wait; an approval is never queued. A line stays in the chat: "You
allowed it", with what it was about.

A card of the same kind asks **Is this you?** when somebody writes to a messenger and nobody has said yet which account there is
the user's ([security.md](security.md#channels)). It shows the name, the account and the first words, one sentence on what the
answer opens, and one on what has to be in the user's own chat: the code, or this message with its time. **This is me** and **No,
somebody else** are the two answers, and nothing is chosen beforehand. The first asks once more, with the same comparison. A
notification with the same title leads to the card.

### Questions

One tap answers a single choice. Several questions share a card and are sent together.
*Other* opens a field, and writing in the composer answers a single question as well. A message
that cannot be the answer takes the place of the card, because the agent would hear nothing before its time is over:
one with a file, or words for a card with several questions or without room for words. The questions are skipped and
the whole message is sent after that. What was chosen on a card with several questions goes along with the words, which
then answer the first one that is left. Requests for permission and for a secret wait for an answer of their own, and
`/btw` and `/background` leave every card alone. Without a connection the message waits and the card stays.

### On the side

What was asked with `/btw`, or given to the background with `/background`, stands on a card of its
own after the turn during which it was asked, and stays there while the conversation goes on below. The card says
how far it is, then has the answer, or why there is none. A line in small print says that it is
not kept in the chat. A task that is over leads to the chat it was done in. One that waits for the
user there says so and leads there as well. The composer stays free all the time.

## Connections

Nothing is shown for the first two seconds of an interruption, then a small
"Reconnecting…" below the title, and after ten seconds a line above the composer:
"Studio Mac isn't answering. Your message will be sent when it's back." Messages wait in
the outbox and can be edited until then. *Fix connection* checks network, address,
certificate, sign-in and version in that order and offers one button for the first
problem it finds. If the machine answers at another port or needs encryption, that button
changes its address; its chats stay.

## First start

It is made for somebody who has never used an assistant, and each step has a default that suits
almost everybody. It says "assistant"; agent, server and model are words for later.

1. What the assistant does for you, and one main button, *Get started*. Below it that an AI account is needed
   and some are free, and a quiet *Other ways to start*: a sheet with *Restore a backup* · *I already have a
   Hermes or OpenClaw server* · *Look around first*. A backup that is still being restored shows its progress
   in the place of that button.
2. *Connect an AI*: what it is for in two sentences, and a few ways. *Easiest* is the sign-in
   without a key that is free to try; then at most three others: *ChatGPT* with the plan people
   have already, those that are free to try and the names people know; and *All AI providers* with
   the whole list and its search, which also has servers of one's own. Whoever has an account sees the whole list at once
   (`suggestedCompanies` decides). Where a sign-in will do, the first account folds the way
   with a key behind *Use a key instead*. What is sent where and who pays stand above and
   below the button. A ChatGPT plan is the first in the list. While neither
   it nor a key of OpenAI is connected, the two are one entry, called *ChatGPT*, and one page: *Sign in with ChatGPT* is the main
   button, and the key comes below it. The model is chosen for you: the last step only names it, without prices.
   Where that one costs money, the provider also has a free one and nobody knows that the account has credit, it is a
   choice of two, *Free* and *Better*, which say what each takes. *Free* is chosen, and is saved however one leaves the page:
   the assistant speaks first, and its first words must not be that there is no credit.
3. **"Name your assistant."** An empty field, whose hint *Assistant* is the name of those who give none, and four
   ideas as chips. *Customize* is folded: color, character with an example of how it talks, and AI provider.
   The agent gets the plain orb in that color. An emoji comes only when the user chooses one on its page.
4. **"Let Nova help you any time."** Two rows ask for what it needs: notifications, and on
   Android that the system does not slow the app down. Nothing has to be allowed to go on, so nothing here is amber,
   and nobody is asked for the same again right after it. An iPhone says that it also answers behind
   other apps, and that swiping the app away ends that. *Start chatting* opens the first chat.
5. The agent has the first word. It says hello, what it can do in everyday words, and asks what to call the user. Until it
   speaks, the empty chat shows its orb at work, says that it wants to get to know the user, and proposes nothing. If its
   account can hold calls, the chat asks first: *Write* or *Talk*. Whoever
   writes before it speaks has their chat, and it does not begin. If nobody answers, the chat proposes what every empty chat does.

Messengers and the other apps of the phone are no steps of it: they are offered in the chats, once the
assistant has shown what it is good for.

Somebody who comes from version 1 sees what has arrived, then step 4, which has the switch *Answer all the time*
for them, and then the list of their chats. For a server elsewhere there is one field that takes an address, a
setup code or a scanned code; the app finds out whether it is Hermes or OpenClaw and asks only
what is missing. Machines that announce themselves in the network (OpenClaw, and this app on
another phone) are listed.

Whoever closed the app in the middle goes on at the same step. Who looked around first is offered
notifications when the first answer takes longer than twenty seconds, or as soon as an agent has made a routine in a chat.

## Work above other apps

On Android the work of an agent is still to be seen when the user goes to another app: in a notification, which is a
Live Update from Android 16 on, and in a small pill at the edge of the screen (`PillWindow` of `fc_native`, told what to say by
`PillDisplay` in `lib/host/notices`). The pill has the orb of the agent, the present step, the two steps before it, and at
the end a tick for three and a half seconds. It comes when the work has taken four seconds, and shows one piece of work at a
time; the next follows.

- **It is not in the way.** It takes only the touches on itself and no key. A finger drags it along the edge or to the other
  side, where it stays for the next time. At first it is where a line of text ends, so on the left for right-to-left languages.
- **A tap opens the chat, a swipe over the edge takes it away** for this work, also when the user was in the app meanwhile. The
  notification stays. A screen reader has both as actions, *Hide for this task* and *Move to the other side*, and the steps
  are not read out by themselves.
- **It is not there** above the lock screen, above our own app, and while an agent operates the phone: that has the bar.
- When the agent waits for the user, the orb gets the amber ring. With *Show what agents say* off, the pill says only that the
  agent works.
- With large letters it shows one step before instead of two. Its colors are those of the widget, light and dark.

It needs the accessibility service or the permission of Android to show itself above other apps. Settings, *Notifications* has the
switch *Show work above other apps*, which is on, and below it the way to the permission while that is missing.

The bar of an agent that operates other apps asks what the user has to decide, with the buttons of the notification. Where an answer has to be
written there is a field. The keyboard comes with a touch on the field, and only until the answer is sent, the keyboard is put away or
the question is gone does the bar have the keys. An answer that did not arrive stands in the field again. Secrets are asked for only in the app.
While the user writes, the other buttons make room, and the agent waits until the app below has the keys again.

### A permission that is asked for while the app is closed

The system asks for a permission only while the app is in front. So what an agent needed and could not ask for is kept
(`PermissionWishes`), also across a restart: a notification says what is waiting, the next time the app is in front it asks, and
the agent is told the steps to pass on to the user, who may be writing from a messenger.

### The permanent notification

Android insists on one while the agents can be reached, and an iPhone has a Live Activity in its place. The user sees it all day,
and above all reads there whether the app works:

```
 FlutterClaw
 FlutterClaw is running                     ◉
 Next: 7:30 · Morning briefing
 Ask     Talk                 (opened up)
```

- **Who**: the title names no agent, because there can be several. The orb and the color are those of the usual agent, if it lives
  on this phone, or of the first one that does.
- **What**: the next routine of this phone. Those that run more often than once an hour do not count. Without one:
  *Your agents can answer*, or that no AI account is connected. Nothing about a server, an address, connections or how long it has been running.
- **When**: only the time within the next 24 hours, then the day of the week or the date. *Tomorrow* would be wrong after
  midnight, and nothing wakes the phone to correct a line.
- **Ask** and **Talk** open a new chat with that agent and a conversation. They are not there without an account with which it can
  think. A tap on the rest opens the app.
- **No Stop.** The switch for that is in the app. Only what the user may want to end has the button: a conversation with the
  microphone on, and work that goes on after the app was left. These are about nobody in particular, so they have no orb.
- **Paused** has the same face and says what is wrong and that the app tries again by itself.
- With *Show what agents say* off it has no routine. A lock screen that hides private things shows it without one as well, also in
  place of the work of an agent.
- It is silent, has no time and no badge, and changes only when its words do. It uses the template of the system, which looks at
  home on the phone of every maker. Its channel is that of the running work, with the lowest importance that Android accepts for a
  service. A channel of its own would come back on phones where the user has turned this one off.
- Swiped away, from Android 13 on, it stays away and the service goes on. It is there again when the service starts anew or the
  microphone is needed. Work has notifications of its own until then.
- After a boot the last words are there before Dart runs, without what comes next: the phone may have been off at that time.
- On an iPhone the lock screen has the orb, the name and the line, and no buttons. *Ask* and *Talk* are in the Dynamic Island when
  it is held.

## Lending the phone

The first time an agent of another machine wants something, a card looks like that of an
approval:

```
 ◉  Vera on Studio Mac wants to see your calendar
 ┌────────────────────────────────────────┐
 │ Events · Today, 9:41 to Mar 25         │
 └────────────────────────────────────────┘
 The result goes to Studio Mac and its AI provider.
 [  Don't allow  ]        [  Allow once  ]
                More options
```

A long text, such as the notes of an event, opens in full with a tap. *More options* has
"for this chat", which ends after eight hours, "always", and "never", which switches the
ability off for that agent. *What agents can use* shows what the phone allows the app: a tap on what
was not asked yet lets the system ask, and one on what was refused opens the settings of the phone. Each
machine, or each of its agents, has a page with one row per ability and three values: *Off*, *Ask*, *On*.
Below is the history: when, who, what. Commands and the screen never get *On* from a card.

## Accessibility

- VoiceOver and TalkBack can do everything. A finished reply is announced once.
- They read a page from the bar over the content to what is docked, and a list in its order
  below the edge of the screen too: slivers stand together in an `FcSliverGroup`. On a page that
  is pulled to refresh they meet a button for it after the title. They stop at nothing that has no
  name, and a button of a row says which row it is about (`NamedButton`). A row that was swiped open
  and the buttons behind it can be pressed by their names too. When a page closes, they go on
  where they were on the page behind it (`FcUnheard`).
- The Tab key takes the parts of a page in the same order and reaches everything that takes a tap.
  What has the focus shows a ring and scrolls out from under the bars, and on Android also out from
  under the floating button and the fade above what is docked (`FcFocusOrder`). A control with a look
  of its own is made of `Pressable` and `FocusRing`, never of a `GestureDetector` alone. In the chart of the usage the arrow keys go from day to day,
  and on the wheels for a date or a time of iOS from wheel to wheel and up and down on them. F5, or
  R with Control or Command, does what pulling down does.
- On Android the ring is the outline of Material 3: 3 dp in the secondary color (`colors.focus`),
  2 dp away from the control and in its shape, in addition to the state layer. Whatever is made of ink
  gets it from a `FocusMark` around it, which takes the shape from the ink and no room. What fills a
  list, a menu or a bar to its edges has it on itself, so that nothing cuts it off, and on a picture
  it lies on ground of its own. A text field has the line of Material. The outline is there while
  somebody uses keys and gone after a touch.
- Text grows to the largest system size; rows stack instead of truncating. A row gives
  its text the whole width before a word is torn: the symbol goes above it, a value or
  button below. A button also goes below at every size when it would leave a long text less
  than half of the row, and a description of several lines goes on below a value that
  stands beside the title. A limit on the lines of a row counts in the usual size and grows with
  the letters; so do hints of fields, whose letters shrink when an address would not fit into a line. Symbols grow up to 1.6 times, those that stand
  alone inside of their target, and stand at the first line of a text that has several. A
  title of a page that is too long for the bar takes two smaller lines, and with the largest
  letters the name a page begins with has the size of a headline, so that it is not torn.
- The options of a choice are equally wide, or as wide as their words need, or stand
  below each other. The buttons behind a row are as wide as their words. A field of one
  line grows in large text with what is written, but takes no line breaks.
- Targets below a message, the handle of a sheet and the cross on an attachment are as
  large as others for a finger and a screen reader, also where they look smaller.
- Lines end where a reader expects it, because every text is drawn by `WholeWords`. "Wi-Fi",
  `--detach`, a code to compare, an address and a number with its unit stay whole; the name of a
  file or a setting that is longer than a line breaks after "-", ".", "_", "/" or ":". Korean lines
  end between words. In Thai the loan words of the app that the dictionary of the system does not
  know stay whole; a new one belongs into the list in `line_breaks_of_east.dart`. In Japanese and
  Chinese a word in katakana, a short one in kanji and an ending such as ください stay whole, a title
  ends its lines between two phrases, and the last line has at least four characters. The rules look at the size of the
  letters: what would not fit into a line may break. All of it is made of invisible characters
  that only the eye gets. What is read aloud, copied, searched or compared stays as written.
- Contrast is at least 4.5:1 for text and 3:1 for controls, and higher with the system
  setting.
- Right-to-left languages mirror; code, numbers and orbs do not. `WholeWords` keeps the signs of
  a name, a number or a command at their side ("@molty_bot", "-1009911", "/goal"). A field for an
  address, a key, a number or an expression, which is one without corrections of the keyboard or
  with a keyboard for such things, runs from left to right and begins where the rows around it do.
- Every gesture has a visible equivalent.

## How we check it

Screens are rendered in tests on both platforms, light and dark, at 100 % and 200 % text,
in English, German, Arabic and Japanese, compact and expanded, and compared with
approved images. Other tests fail on literal colors and sizes in features, on text
without a translation, and on frames requested by an idle screen. `test/app/access_test.dart`
opens every kind of page at 100 %, 200 % and 310 % text and fails on a target that is too
small, on a stop of a screen reader that has no name, does nothing or is said twice, on a word torn
apart, also in Korean, on a control that Tab does not reach or that does not show the focus,
which on Android means a closed line of 2 dp with 3:1 against what was there and against what is
next to it, and on a page that says something else after it has scrolled: Flutter forgets the parts
of a node inside of another one as soon as it is taller than the screen, so that a card is one node
only. `test/app/by_ear_test.dart` does things
with nothing but what a screen reader says and offers. `test/app/whole_words_test.dart` fails on
a text that is not drawn by `WholeWords`. `FC_WALLPAPER=3E8E41` makes the pictures of Android
with the colors a phone would find in a wallpaper of that color.
