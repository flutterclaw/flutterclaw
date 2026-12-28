# What every translator of FlutterClaw must know

**The app.** Agents live on a phone or on a computer and do things for a person: write, search, remind, use the camera.
The user is not an engineer. Write what a friendly, precise person would say: short words, no idioms, no exclamation marks,
no "please". `glossary.md` has one word for one thing; use it everywhere.

**Who speaks.** The app speaks to the user: "you", informal and polite (es: *tú*). It never calls itself "we".
Other voices, as their description says: the user speaks to the agent (`chatIdea…Said`, `inboxSignInNotMe`);
the agent speaks to the user (`talkNeedsYou`, `welcome…Hello`, phrases with "I"); instructions to an agent (`…Soul`): address the
agent, keep `{name}` and the dashes. An agent is "it": its name and gender are the user's choice, so avoid words that agree with it.

**Where texts are.** `lib/words/parts/<area>.arb` → `parts/<language>/<area>.arb`; `lib/words/phrases/en.json` → `phrases/<language>.json`
(the English sentence is the key, its value is a note for you). Read the `@` description or note first. Then `dart run tool/words.dart`.

**Must be equal.**
- Names of pages and buttons in quotation marks are those of the app: “Storage and backup” is `settingsStorage`, “Who can use this phone”
  is `phoneWho`. Use the quotation marks of your language. Names in other programs (“Add machine”, “Scan QR”) stay English.
- `chatAllowOnce` and `chatDontAllow` = the phrases "Allow once" and "Don’t allow"; the phrase "Always" is short for `askAlways`. `lendingMetric` = the phrases for health data.
- Words of commands and settings stay as they are: /approve, always, smart, off, auto, gateway.port, names of files.

**Permission cards.** People decide with these texts what an agent may do. Say exactly what the English says: not softer, not
shorter. Keep "without asking", "never", "can’t be undone", "exactly these steps", and who gets the data. What is allowed for good
("adding contacts", "running commands in the sandbox") stands in a list and inside `askCoversAlways` and `askCoversChat`:
choose one form (es: infinitive) and use it in all of them.

**Placeholders.**
- Never translate or drop one; you may move it. Do not glue an article, a preposition that changes, or an ending to it.
- `{agent}` = an agent; `{machine}` = a computer or phone where agents live; `{company}`, `{provider}` = an AI provider or a search service;
  `{messenger}` = Telegram and others; `{service}`, `{model}` = what they say; `{who}` = a person or a device. What `{name}` is, its description says.
  Any name can stand there. If a case ending is needed, let the name stand alone or put a word before it ("the agent {name}"). If a verb or
  adjective would have to agree with it, use a colon ("Deleted: {name}").
- `{machine}` is "this phone" (`appThisPhoneWithin`) only after "on"; the description of that key lists the texts. Elsewhere it is another machine.
- `{when}`, `{time}`, `{times}`, `{days}` are ready ("tomorrow, 9:00", "9:00 and 18:00"). If your language needs another preposition for some hours
  or days, use a comma: "Todos los días, 9:00".
- `when.arb` is written as inside a sentence, with a small letter; the code makes it large where a line begins. So are weekdays and schedules.
- `routinesMonthDay` is one day of the month with what your language writes at each number ("1.", "1日", "1er"). It fills `{day}` and `{days}` of
  `routinesMonthly`, `routinesMonthlyDays` and `routinesOnMonthDays`, so do not write it there again.
- After a colon the name or list may be singular or plural: use a form that fits both ("Changed: {names}").

**Plurals.** Give every form your language has (ru, uk, pl: one, few, many, other; ar: six forms; ja, zh, ko: only other). `one` can also mean
21 or 0 in some languages: there write `{count}` instead of 1. Never use `=1` together with `one`: the tool refuses it, because Flutter loses one of them.
Where 1 has a text of its own there are two keys (`routinesEveryDay` and `routinesEveryDays`, `accountsSwappedOne` and `accountsSwapped`).

**Length.** Buttons have one to three words. Tabs (`appChats`, `appInbox`, `appRoutines`, `appAgents`) have one short word. Everything else may wrap.

**`deed.arb`.** `…Now`: what happens now ("Reading a file"). `…Done`: what the agent did ("Read a file"). `…Ask`: "{agent} wants to …".
