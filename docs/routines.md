# Routines

At the end, an agent does a task at the time you choose, or when something happens, and brings you the result.

## Make a routine

Open **Routines** and tap **New routine**. Below the empty field are examples to start with. Or ask an agent in a chat: "Remind me
every Monday at 9 to send the report."

1. Under **What should it do?**, write the task. A routine starts with an empty chat and does not see your other
   chats, so write all it needs to know. It does know what its last runs told you.
2. Under **Repeat**, choose **Once**, **Every day**, **On certain days**, **Every month**, **At intervals**,
   **Cron expression**, **Only when I start it**, or on this phone [**When something happens**](#when-something-happens).
3. Under **More options**, choose the agent, the model, the name and where the result goes: a chat of its own or a
   messenger. A routine that repeats can end after a number of runs.
4. Tap **Add**. If the task seems to need something the routine may not use yet, such as your calendar or your email, the
   app asks once. **Allow and add** allows what is switched on there, **Add without** adds the routine as it is.

The page of a routine shows the next runs and the history. **Run now** tries it at once, and **Stop** ends the run
that is under way, except on an OpenClaw machine. **Pause** keeps it from starting until you choose **Resume**. After
**Delete**, you can still choose **Undo** while the notice is there. The phone asks for notifications when you add your
first routine, because without them no result reaches you. You can change that under **Settings**, **Notifications**.

There can be 100 routines that are on or paused. Those under **Finished** do not count.

## Reminders

"Remind me at 9 to call Ana" needs no routine. Ask an agent, in the app or in a messenger, and the phone reminds you by
itself: to the minute, also without a network, also while the app is closed, and without asking your AI provider. One can
come once, or at a time on the days of the week you name.

They are under **Routines**, in the list **Reminders**. A tap opens the chat it came from. Swipe or hold one to delete it, or
tell the agent. On Android 12 you can forbid the app alarms to the minute; then the list says that they may come late, and
where to change it.

## When something happens

Under **Waits for**, choose what starts the routine. An agent can also make one for you: "Tell me when the price on this
page changes."

| It waits for | You say | When it is noticed |
|---|---|---|
| **A web page changes** | The address, how often to look (every 5 minutes to once a day), and a text it needs to have if you want | At the next look |
| **A file changes** | The same, for a file of the agent | At the next look |
| **An email comes** | The account, who it is from and a text in the subject, and how often to look | At the next look |
| **A message comes** | The messenger and a text in it | At once, while the messenger is connected |
| **You arrive somewhere**, **You leave a place**, or both | The place and how far around it, 50 m or more | Usually within minutes, also while the app is closed |
| **Another routine is done** | Which one. This one gets its result | At once |
| **When the phone starts charging** | Nothing | At once while the app runs, else when it runs again |
| **A program calls** | Nothing. The page of the routine has [the address and the key](automation.md#start-a-routine) | At once, while the phone can be reached |

The agent, and so your AI provider, is asked only when something really changed. The first look at a page only
remembers it. An agent that makes the routine tells you if it cannot read the page, for example because scripts make it or it
asks to sign in. The page of the routine shows the last look, the last time it happened, and what keeps it from noticing.

- **Pages in your own network**, such as those of a router or a home server, need your consent for exactly that address: turn
  on the switch below it, or answer the card when an agent makes the routine.
- **One after another** goes up to five routines in a row, and never in a circle. One that failed does
  not start the next.
- **Often** costs battery. While the phone saves energy, it looks every 15 minutes at the most. To know at once, ask an
  agent: "Look whether the page has changed."
- **Places** need the exact location at all times. The phone asks when you save the routine. Up to 20 routines can wait for a place.
- **Messages** count only from people and groups that may write to your agents.
- **Limits.** What comes together makes one run. A routine runs at most 50 times a day for what happened
  (`cron.event_runs_per_day`), and routines that set each other off stop after five in a row.

**The heartbeat of version 1** is a routine too: the agent does what is due in `HEARTBEAT.md` of its workspace, one task in
each line. While there is no task in the file, it asks your AI provider nothing. A new routine says itself what to do, so no
such file is needed.

## What "on time" means

A phone runs a routine when its system lets it.

**Android.** A routine starts at its minute, also when the phone sleeps deeply. On Android 12 you can take the permission
**Alarms & reminders** away; then it starts up to ten minutes late, and up to an hour in deep sleep. It
survives a restart of the phone. After you force stop the app, nothing runs until you open it.

**iOS.** A routine is on time while FlutterClaw is open, and also behind other apps with **Answer all the time**, which is on
once the phone is set up. When iOS or you have ended the app, iOS decides when the app may run: maybe
hours later, and not at all if Background App Refresh is off. A long task may not finish.

A missed routine runs once when it can, not once for every time missed. Below 5 percent battery, or when the
phone is too hot, routines wait. The routine and the page **Server** say so.

If it must be on time on an iPhone, open the app after each restart, or leave it on a charger with **Connect**, **Advanced**, **Server mode** open.

## What a routine may do

Nobody is there to say yes, so a routine can do less than a chat.

- It can read the web, work with its own files and memory and, where Linux is installed, use it. It cannot install Linux: run a command in a chat first.
- It can look at private things, such as your calendar or where you are, or send something out, only if you allowed
  that before. Edit the routine and turn it on under **May do without asking**. If the phone has to ask you as well,
  it does so then: when you say no, the switch stays off and says why. What a run was refused is at the top there. What
  you always allow an agent in chats works in its routines too.
- After it has read a page or a mail, it opens only addresses that you wrote into the task or that it found on a page or
  in a search. What it left out is on the page of the routine.
- After that it also sends only to whom you chose: the chat its results go to, you, people and groups you let in, and
  whoever you name in the task. Write the number or the messenger with the name, such as `telegram:Ana`, and the whole address
  of a web service, a link or a site on which it fills in something. So no page can have something sent to somebody else.
  Email goes to your own accounts and to addresses that stand whole in the task, such as `ana@example.com`.
- Routines of version 1 may do what they did there, because that version never asked. You see it under **May do without
  asking** and can turn it off.
- On Android it can use other apps, only those you choose under **Other apps it may use**, and it
  writes there only to people you name. When an agent makes the routine for you, its card asks for these apps at the
  same time. For a bank, a password manager or a store you confirm what can happen there. A phone that is locked with a PIN has to be unlocked for this.
- It cannot buy anything.

A run that fails is repeated after 1, 5 and 30 minutes. It goes on where it was, so nothing is sent twice. When that does
not help, you are told, in the app and in the chat that waits for the result. After five times in a row that the routine
did not work it pauses and tells you. It does not pause because the AI provider cannot be reached, is too busy or has
reached its limit: then it goes on by itself.

## Examples to copy

| When | What should it do? |
|---|---|
| Weekdays at 07:30 | Tell me the weather in `<your city>`, my appointments today and what is left over from yesterday. At most ten lines. |
| Fridays at 17:00 | Look back at my week: what I finished, what is still open and what comes next. |
| Every day at 18:00 | Search the web for news of the last day about `<your topic>`. Three lines, with links. If there is nothing new, reply with exactly [SILENT]. |
| Every day at 20:00 | Tell me what is on tomorrow: my appointments with their times, what I should prepare, and the weather. At most eight lines. |
| The first of every month at 09:00 | Look in my calendar, my reminders and my email for bills, subscriptions and contracts that are due or renew this month. A short list with dates and amounts. |
| When an email comes | Tell me about this email only if it is important: from a person I know, about money, or with a date I must not miss. One line for each. Otherwise reply with exactly [SILENT]. |
| When a web page changes | Tell me in one or two sentences what changed on this page. For a price, say the old one and the new one. |

The answer `[SILENT]` sends nothing, also when the agent adds a short remark to it. The remark stands in the history of the routine. Use it for checks that should speak up only when there is something to say.

Cron expressions have five parts: minute, hour, day, month and weekday. `30 7 * * 1-5` is weekdays at 07:30.

## What goes wrong

| What you see | What to do |
|---|---|
| It ran late | See above. On Android, set the battery use of FlutterClaw to unrestricted |
| **Last run was skipped** | The phone could not run it in time, or the run before was still going |
| The result says something was not allowed | Tap the notification about it, or allow it under **May do without asking**, as above. In your own chat you can also tell the agent that it may |
| It was not allowed to write to somebody | Name them in the task, with the number, the address or `telegram:Ana` |
| It does not know what you mean | Write the task again with all it needs to know |
| The last run failed | The routine says why and what helps first: open the account, add credit, or choose another model. Then run it again |
| **Last result was not sent** | The messenger did not take it. The result is on the page of the routine: choose **Send again**, which does not run it again, or **Change the routine** to send the next ones somewhere else |
| It is paused | It failed five times. Open the history, fix the cause, choose **Resume** |
| **Can't notice it right now** | Open the routine: its page says why, and for a place offers to allow the location |
| Nothing arrives | Turn on notifications, on the page of the routine, and check where the result goes |
