# Changelog

## 2.0.0

FlutterClaw has been rewritten. The agent, the gateway, the channels and every screen are new.

### New

- **Hermes Agent.** The phone speaks the current protocol of Hermes (`hermes-gateway-v1`). Hermes Desktop, the Hermes TUI and
  command line, and other Hermes agents (`hermes peer`) connect to it as they connect to any Hermes server. The app in turn
  connects to your Hermes servers and can lend the phone to their agents as a device.
- **OpenClaw.** Version 4 of the protocol, in both directions: the Control UI, the TUI and the command line of OpenClaw connect
  to the phone, and the app connects to OpenClaw gateways, as a client and as a node.
- **Several machines in one app.** The chats of the phone and of all your servers in one list, one inbox for everything that
  waits for you.
- **A new design.** Liquid Glass with the system's own bars on iOS 26 and later, Material 3 Expressive with dynamic color on
  Android. Layouts for foldables, tablets and iPad.
- **A short first start.** Connect an AI account, name your assistant, allow what it needs while the app is closed, and chat.
  While nothing is connected the app offers a few ways to get an account, the free sign-in without a key first. Messengers,
  the other apps of the phone and notifications are offered above the chats afterwards, on a card that you can close.
- **Connect.** One tab for what your agents are connected with: messengers, connectors, email, what they can use of the phone,
  and one switch, **Answer all the time**. What is technical about the phone as a server is one step further, under
  **Advanced**.
- **Connectors.** Notion, Todoist, Canva, Jira, PayPal, GitHub and about 40 more, by name: tap one, sign in on its page, done. There
  is no address to find and, except for GitHub, no key to copy. Or ask an agent to connect one, and the page opens in front of
  the chat. Any other MCP server can be added by its address or its command, and signing in works there as well.
- **Tasks that get finished.** An agent summarizes a long task as often as it takes, waits when its AI provider is overloaded
  or at its limit and nobody else can take over, and goes on without a picture that a model refuses. Small mistakes of a model in a
  call of a tool are put right, and a model that only says what it will do next is reminded to do it. With little credit left at
  OpenRouter the answers get shorter instead of ending.
- **Tools that say what happened.** An agent sees all the output of a command that failed, searches large files and says which ones
  it could not search, and reads very long lines to their end. A command that needs more than ten minutes goes on in the
  background, and the agent can tell you when it has ended. Web search goes on with another service when one does not
  work, unless you chose one yourself. Where a website blocks programs, the agent knows that it can open it in the browser.
- **Services that stay connected.** One that was restarted is connected again by itself, also during a routine. When a service
  refuses something, the agent hears the reason. It sees all the data a service returns, saves its files in its workspace,
  reads the documents it offers, and can clear a field such as a due date.
- **Routines you can rely on.** A routine gets exactly what its card shows. When it needs your OK for something, it says so
  once, and the notification opens the page for it. It no longer pauses because the AI provider is busy or cannot be reached, goes on
  where it was when it failed halfway, so that nothing is sent twice, and tells you in the chat that waits for the result when it
  did not work. You can answer what a routine sent you, in the same chat, and the agent knows what you mean.
- **A routine asks for what it needs.** When the task of a new routine needs your calendar, your email or something else it may
  not use yet, the app asks once, and says what each of them means. More ideas to begin with, such as tomorrow at a glance, important
  email or a page to watch, stand in every new routine. When one fails, its page leads to what helps first: the account that refused,
  where to add credit, or another model. And the app says when its results cannot reach you.
- **An agent that knows its app.** It tells you where a setting is and what to check when something does not work. It looks
  into earlier chats before it asks you again, and finds them also when only some of the words match. `/stop` and `/new` end the
  helpers of that chat as well, and when a helper ends early, the agent knows why.
- **A first answer that works.** When an account at OpenRouter has no credit, your agent starts with a free model, and one tap
  changes that. Signing in with the ChatGPT plan you have stands on the first page.
- **Telegram knows you with one tap.** After you connect a bot, open it from the app and press Start: your agent knows that you
  are its owner. The link works once and for 10 minutes.
- **Few settings in view.** **Settings** holds what most people change. **Server**, **Machines**, **Log** and everything else
  are under **Advanced**. On the page of an agent, its files, its model, what it can use and when it asks are folded into
  **Advanced** as well.
- **The AI of the phone.** Apple Intelligence and Gemini Nano can answer, on phones that have them: free, without an account,
  and without your chats going to an AI provider. They are small, so the app says before what they cannot do.
- **Models on this phone.** Download Qwen3.5 4B, Qwen3.5 2B, Gemma 4 E4B or Gemma 4 E2B, and your agents think with it on the phone itself:
  free, without an account and without internet. The app offers those your phone has the memory for, and measures how fast
  they are.
- **Choosing a model** starts with the one in use, a few recommended ones with a reason each and those you used last, with
  all others behind them, one search and prices from **$** to **$$$**. For pictures and voice notes you can choose the
  account and the model, among all accounts you have connected.
- **A Claude plan.** Where you connect Anthropic, the app says that the plans Max, Ultra and Team include monthly credits for
  what your agents use, and that Free and Pro do not.
- **A permanent notification that is about your agent.** It shows its name and what it does next, or a friendly line, with
  **Ask** and **Talk** on Android, and says nothing of addresses or connections. On a locked screen that hides private things it
  does not name the routine. Once you swipe it away it stays away.
- **For everybody.** The screens work with a screen reader, a keyboard, very large text, right-to-left languages, without
  motion and in dark mode, in the same 20 languages as before.
- **Approvals that say what will happen.** A card shows who gets a message, what changes in a file, how risky a command is and
  which agent wants it. An answer counts for one call, one chat or always.
- **Protection against pages that give orders.** While text of strangers is in a chat, such as a web page or an email, an agent
  asks before it opens an address that it put together itself, so that no page can make it carry your data away.
- **Signing in instead of copying tokens.** A program asks to connect, the phone shows a number, you confirm. Every connection
  can be ended on its own.
- **Routines** with a history of their runs, a pause after repeated failures, and delivery to a chat or a messenger.
- **WhatsApp** as a linked device: with your own number the agent answers you in your chat with yourself, and the people and groups
  you add. Nobody else notices anything. It writes to anybody for you after you have seen the message. With a number of its own you decide who gets an answer.
- **Email.** Version 1 announced it, but there was no way to enter an account. Now you add one under **Connect**, **Email** with your
  address and a password, and the app finds the servers of your service. Agents search, read, sort and answer your mail and save
  the files in it. A card shows every word before something is sent. Gmail, iCloud, Yahoo and others want a password for apps, and
  the app says where to make it. Outlook.com and Microsoft 365 accept no passwords any more, so they cannot be added.
- **Reminders to the minute.** "Remind me at 9 to call Ana", in the app or in a messenger: the phone does it by itself, without a
  model, without a network and while the app is closed, once or on days of the week. They are listed next to the routines,
  and those of version 1 are taken over. One that you ask for in your own chat on a messenger arrives in that chat as well.
  While the app does not know which account there is yours, it asks **Is this you?** about whoever writes to the agent in
  private, and only you can answer, in the app.
- **Routines that wait for something:** a page or a file that changes, also in your own network, an email, a message, a place, the
  charger, another routine, or a program that calls.
  A routine knows what its last runs told you. After it has read a page or a mail it still sends to whom you have chosen: people
  and addresses in its task, those you let in and yourself.
  The model is asked only when it happened. Rules, watchers, places and the heartbeat of version 1 become routines, and
  `POST /v1/tasks` takes tasks as before, at the same port and with the same key.
- **Rules for messengers.** The same for WhatsApp, Telegram, Signal, Discord and Slack: somebody new has to be let in by you,
  unless you choose that everybody gets an answer. A stranger can then only chat and have things looked up on the web.
  In a group people who are let in get an answer when they mention the agent or say its name, and what you write there yourself has all the tools of your
  direct chat. A voice note is answered aloud as well, a message gets an 👀
  when the agent has taken it on, several short messages get one answer, and what an agent writes on the way stays in the chat.
  An agent can react to a message with an emoji, and correct and delete what it sent.
- **Your phone as a server.** It is on by itself once there is an agent and an account. The page **Server**, under **Connect**,
  **Advanced**, shows since when it runs, what stopped it last, connections and power, and tests itself. On Android it comes back after a restart, an
  update and a crash, and a notice says from when to when the agents were off. Your agent can look that up too.
- **Other apps on your phone** (Android). One card allows a task the apps it needs. An agent opens them, reads, taps,
  types, scrolls and drags, takes up to 12 steps at once, and works from a picture where an app says nothing about itself. You
  watch, it stops when you touch the screen, and a bar asks you what only you can answer. It also works when you write from a
  messenger, and in routines for the apps you name. Banks, password managers, stores, permissions and terminals are up to you:
  you allow each by name on the phone, and are still asked each time before something is paid, installed, removed, given a right
  or uncovered. Only FlutterClaw itself and the lock of the phone are for no agent. A password that you write in a
  message can be typed without appearing anywhere else. A phone that answers all the time switches its screen on for this.
- **A browser that can do what a browser does.** Agents work in several tabs, go back and forward, wait for a text, press any
  key, hover, look at the code of a page, at what it loaded or at a picture of one part, and see it as a computer would. They
  run scripts, read and set cookies, and tell a site a place, after a card that shows all of it; the answer can count for one
  site for good. The card for an order shows the total that is on the page. Sites see the usual browser of the phone, so more sign-ins work. Windows that a page opens become tabs.
  Your agents share one browser. Where you sign in once, you stay signed in, also after the update from version 1. **Privacy**
  has a button that signs out of all websites. An agent can save your sign-ins under a name and load them again, for a second
  account or a site that forgets you. What you saved in version 1 comes along.
- **Work above other apps** (Android). When you go to another app, a small bubble at the edge of the screen says what your agent
  does and did before, and shows a tick when it is done. Tap it to open the chat, drag it where you like, or swipe it away. A question of an
  agent that uses your apps can be answered right there, also with a text.
- **Starting other apps with data** (Android). An agent looks up what an app offers and starts it with an address, a text or
  other data. The card shows the app and everything it gets.
- **Memory and skills** that can be read, changed and turned off one by one. Before a long chat is summarized, the agent keeps
  what matters later and shows what it kept. Skills from ClawHub and GitHub are checked before they are installed. Deleted agents, skills and files stay in the trash for 30 days.
- **Chats you can work with.** Search in all of them, pin, archive, branch, edit and send again, take back a step, or correct an
  agent while it works.
- **A question on the side.** `/btw` asks something while an agent works, without stopping it and without adding to the chat.
  `/background` gives a task a chat of its own.
- **An iPhone that goes on answering.** Your agents answer messengers and connected apps also while you use other apps or the phone is
  locked, as in version 1. It goes on by itself after a telephone call, and the lock screen shows what is connected and what
  happened last. **Server** has the same switches as on Android. After a restart, or when iOS or you have ended the app, open it once.
- **Server mode.** An iPhone or iPad on a charger keeps the app open with an almost black screen that shows the time and how your
  agents are, so that iOS does not end it. An Android phone that stands on a desk can show the same.
- **Outside the app.** Share text and files to an agent from any app. Ask, talk or run a routine with Siri and Shortcuts, from
  widgets, Control Center, or a quick settings tile on Android. Answer and approve from the notification.
- **Talk** works with every model, on the speech recognition and the voices of the phone. With a Google Gemini account it is a live
  call: the model hears and speaks by itself, and you can interrupt it. It uses the tools of the agent, asks for permission on a
  card, writes what was said into the chat, and goes on while the phone is locked. A talk can be made small: a strip at the top shows
  who speaks and has *Mute* and *End*, while you scroll, open other chats, add pictures or write to the agent, who answers
  aloud. What both say appears in the chat at once. A tone tells you when a talk begins and when it ends.
- **Speech recognition of its own.** Turn on **Settings**, **Voice**, **Recognize speech with TinyASR**, and the app turns speech into
  text itself, without the internet and without Google or Apple. It downloads about 32 MB for your language then, and not before.
- **Pictures, files and voice notes** with every model: attach them, or paste a picture or a file that you copied in another
  app. What a model cannot hear is written down first, by one of your accounts or on the phone. Agents read PDF and Office
  files, up to ten PDF files at once, and make pictures with OpenAI, Gemini, OpenRouter, xAI or a server with the interface of OpenAI.
- **A lock for the app** with Face ID, fingerprint or the screen lock, and a private screen among the recent apps.
- **Music and podcasts** that an agent plays have their controls on the lock screen, in the control center, on headphones and on a
  watch, on Android now too, and go on when you leave the app.
- **Small things for agents.** They send email with formatting, get a photo you choose in its original size, read all codes in a
  picture, know how far a sound has played, and see all headers and cookies that a web address answers with.
- **More of the phone.** Alarms and timers, the torch, steps and activity, changing and deleting events, reminders on iOS, and
  health data that works on Android.
- **A new Linux on iPhone and iPad.** Agents install programs and run them there, as on Android. It is a small machine inside the
  app that sleeps when nobody needs it. What your agents kept in the old one moves in.
- **Linux when it is needed.** The first command of an agent asks whether Linux may be set up, says how much that takes, sets it
  up and runs. You can also do it under **Connect**, **Advanced**, **Linux**.
- **Devices at home without the browser.** Agents also read pages and save files from the devices you name under **Devices at home
  that agents may open**, after they have asked.
- **A home for each agent in Linux.** Agents, and machines that borrow the phone, do not see what others keep in
  their home folder and their temporary files.
- **Back from version 1.** Agents send notifications, download files, read a PDF or a QR code in a picture, search for
  pictures, write what they say into a sound file, create other agents, find skills, connect services (MCP), hand a task to another agent or model, and
  send forms and files to a web address. The commands `/sh`, `/doctor`, `/agent`, `/export` and `/rewind` are there again, and
  so are the temperature and the longest answer of each agent.
- **Pictures from the web** in an answer appear by themselves, side by side when there are several. One whose address could give away
  something private asks first, and a setting makes all of them ask.
- **How full a chat is.** A small ring at the message field appears when a summary comes near, `/context` shows what fills the chat, and
  the notice of a summary opens it.
- **Commands you can watch and answer.** While a command runs, the chat shows what it prints. You can stop it by itself, and answer
  what it asks. A password you type there stays out of the chat.
- **Commands with more in them.** `/sh` gives installs 10 minutes, can be stopped, shows a long output on request and offers to set up Linux.
  An agent can also answer a program that asks something while it runs in the background.
  `/export full`, or *Share with all steps*, adds what the tools did.
- **Agents that work together.** An agent, and also a routine, gives parts of its work to helpers or to another agent. Helpers can
  have helpers of their own, can have a time limit, and go on later with what they know. Say "switch to" and the name of an agent
  and that one answers, in the app or in a messenger. An agent tells you what a chat has cost, looks into the chats of another
  agent when you allow it, and changes the voice of live calls.
- **Agents that go on.** When a model does not answer, one of your other accounts takes over by itself, and the chat says which
  one and why. An agent works for up to 120 steps, and stops earlier only when it gets nowhere.
- **Any model by its name,** also one that its company does not list yet. When you change the default model, agents with a model
  of their own can use the new one with one tap.
- **Services (MCP) that are started by a command,** such as `npx` or `uvx`, work now. They run in the Linux of the phone, each in a home of
  its own; on an iPhone it takes them longer to start. Paste the command, or the JSON from the page of the service, see what will
  run and allow it. Those of version 1 come over and wait for you. The name, the address or command, the headers and the keys of
  a service can be changed. A key that is part of the address is kept like any other key, and pages show stars in its place.
- **An agent that introduces itself.** After the setup the agent has the first word: it says hello in its own character, tells
  you what it can do on your phone, and asks what to call you. It remembers what you tell it and becomes who you want it to
  be. With a Google Gemini account this can be a call. Further agents do the same if you did not describe them, and what you ask for
  always comes first.
- **Usage and cost** for each day, agent and model.
- **Backups,** encrypted with a password if they hold keys.
- **The right model for the moment.** “Think harder” or “don’t think” in a message holds for that answer, a cheaper model answers
  on an almost empty battery while nobody waits in the app, and without internet a model of your own computer takes over. The answer says so.
- **Accounts** for OpenRouter and ChatGPT by signing in with the browser, several keys per provider, and a list of the
  models that take over, if you want to decide it. A key can have a name and be paused, and says why it is resting.
  Restricted keys of OpenAI work as in version 1, also those that allow only chat completions.
- **A rule for one thing.** The rules for all agents open to what is inside a group: allow, ask or never for each.
- **Skills made for a computer.** An agent rewrites one for this phone. You see what changes and take it or keep the original.

### Changed

- The app follows current system versions: Android 8 and later (built for Android 16), iOS 15.5 and later (built with the SDK
  of iOS 26).
- The gateway listens on this phone only until you open it, or if you had opened version 1 to your network, and asks for a
  sign-in. Old tokens become an access key named "Version 1" that you can revoke.
- Agents work without keeping the phone awake for nothing: no timers while nothing is due, one connection per service, and
  limits for low battery. An Android phone does stay awake on battery while WhatsApp, Discord, Slack or Signal is connected,
  so that they answer at once. You can change that under **Connect**, **Advanced**. [energy.md](https://github.com/flutterclaw/flutterclaw/blob/master/docs/architecture/energy.md) has the details.
- What you dictate is sent after three seconds of silence, as before. Turn off **Settings**, **Voice**, **Send what I dictate**, and
  it waits in the message field, where you can correct it.
- Tables (CSV) are written with the same tool as all other files, which can also add lines to one.
- `/unsafe on` and `/unsafe off` are now other names for `/yolo`: they turn off the questions of one agent. A card has taken the place
  of `/unsafe` for a single action.
- No analytics and no crash reports are sent anywhere. Firebase is gone.
- In mainland China, companies without a license there are still not offered. Now the country of the App Store account
  counts as well as the region of the phone.

### Coming from version 1

Agents, chats, memory, accounts, channels, skills and routines move the first time version 2 starts. An agent that had not
finished getting to know you goes on with that. The link to WhatsApp
goes on if WhatsApp still accepts it. Your conversations on WhatsApp, Telegram, Discord, Slack and Signal go on where they were. If
everybody could write to your agent there and several people did, the app asks which of them is you, and everything goes on with that
tap. The old data is not changed and can be deleted later. Routines go on by themselves
wherever their schedule still says the same, and may use what they used there, which the page of each shows; a reminder that was due during the update comes late instead of never, and results
go on arriving in your messenger as soon as it is clear which chat there is yours. If an earlier build of version 2 has moved
your data already, what it had to leave out arrives now, as long as the old data is still on the phone: rules, watchers, places, the
heartbeat, results in your messengers, more services, groups, stand-in models and email accounts, and accounts and services that it had turned
off. Servers without encryption go on as well, and the app names them. What you have changed or deleted since stays as it is. [migration.md](https://github.com/flutterclaw/flutterclaw/blob/master/docs/architecture/migration.md) lists what becomes what.

Agents that could use other apps on Android still can: the switch in the settings stays on. Programs that send tasks to `/v1/tasks` are never
turned away because others run, and those that used the WebSocket of version 1 can still sign in and send messages. If you had
Linux on the phone, the notes about the update say that it has to be installed again. You find them under **Settings**,
**Storage and backup**, **Moved from version 1**, and each goes when what it is about is put right. A server that is off, because its
old address had a password in it, is in your list of accounts. Connect it again there, and the agents that used it go on with it.

Shortcuts on iOS that open the `callbackUrl` of version 1 at the end go on working. New ones do not need that step.

## 1.0.19

- Live search for OpenRouter models during setup, with prices and context sizes.
- A typing indicator while waiting for the first word.
- Cleaner names of agents in the session switcher.
