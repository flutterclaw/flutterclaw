# Routines

At the end, an agent does a task at the time you choose and brings you the result.

## Make a routine

Open **Routines** and tap **New routine**, or start with one of the examples. Or ask an agent in a chat: "Remind me
every Monday at 9 to send the report."

1. Under **What should it do?**, write the task. A routine starts with an empty chat and does not see your other
   chats, so write all it needs to know.
2. Under **Repeat**, choose **Once**, **Every day**, **On certain days**, **Every month**, **At intervals**,
   **Cron expression** or **Only when I start it**.
3. Under **More options**, choose the agent, the model, the name and where the result goes: a chat of its own or a
   messenger. A routine that repeats can end after a number of runs.
4. Tap **Add**.

The page of a routine shows the next runs and the history. **Run now** tries it at once, and **Stop** ends the run
that is under way, except on an OpenClaw machine. **Pause** keeps it from starting until you choose **Resume**. After
**Delete**, you can still choose **Undo** while the notice is there. Turn on notifications for routines under
**Settings**, **Notifications**.

## What "on time" means

A phone runs a routine when its system lets it.

**Android.** A routine usually starts within ten minutes, and up to an hour late when the phone sleeps deeply. It
survives a restart of the phone. After you force stop the app, nothing runs until you open it.

**iOS.** A routine is on time only while FlutterClaw is open. Otherwise iOS decides when the app may run: maybe
hours later, and not at all if Background App Refresh is off. A long task may not finish.

A missed routine runs once when it can, not once for every time missed. Below 5 percent battery, or when the
phone is too hot, routines wait. The routine and the page **This phone** say so.

If it must be on time, put the routine on a [machine](connect.md#the-phone-to-your-machines) that is always on.
The **Routines** page shows its routines next to those of your phone.

## What a routine may do

Nobody is there to say yes, so a routine can do less than a chat.

- It can read the web, work with its own files and memory and, in the Android `full` edition, use its Linux.
- It can look at private things, such as your calendar or where you are, or send something out, only if you allowed
  that before. Edit the routine and turn it on under **May do without asking**. If the phone has to ask you as well,
  it does so then: when you say no, the switch stays off and says why. What a run was refused is at the top there. What
  you always allow an agent in chats works in its routines too.
- After it has read a page or a mail, it opens only addresses that you wrote into the task or that it found on a page or
  in a search. What it left out is on the page of the routine.
- With the Android `full` edition it can use other apps, only those you choose under **Other apps it may use**, and it
  writes there only to people you name. A phone that is locked with a PIN has to be unlocked for this.
- It cannot buy anything.

A run that fails is repeated after 1, 5 and 30 minutes. After five failures in a row the routine pauses and tells
you.

## Examples to copy

| When | What should it do? |
|---|---|
| Weekdays at 07:30 | Tell me the weather in `<your city>`, my appointments today and what is left over from yesterday. At most ten lines. |
| Fridays at 17:00 | Look back at my week: what I finished, what is still open and what comes next. |
| Every day at 18:00 | Search the web for news of the last day about `<your topic>`. Three lines, with links. If there is nothing new, reply with exactly [SILENT]. |
| Every 3 days | Remind me to water the plants. |

The answer `[SILENT]` sends nothing. Use it for checks that should speak up only when there is something to say.

Cron expressions have five parts: minute, hour, day, month and weekday. `30 7 * * 1-5` is weekdays at 07:30.

## What goes wrong

| What you see | What to do |
|---|---|
| It ran late | See above. On Android, set the battery use of FlutterClaw to unrestricted |
| **Last run was skipped** | The phone could not run it in time, or the run before was still going |
| The result says something was not allowed | Allow it under **May do without asking**, as above |
| It does not know what you mean | Write the task again with all it needs to know |
| It is paused | It failed five times. Open the history, fix the cause, choose **Resume** |
| Nothing arrives | Turn on notifications, and check where the result goes |
