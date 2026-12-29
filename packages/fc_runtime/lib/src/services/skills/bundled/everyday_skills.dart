const String dailyBriefSkill = r'''
---
name: daily-brief
description: 'A short morning or evening overview: calendar, weather, reminders and news the user follows.'
version: 1.0.0
---

# Daily brief

## What goes in

Check memory for a line that starts with "Daily brief:". It says which parts the
user wants, for which place, and which topics. Without one, use the first three
parts and ask at the end what to change.

1. **Today**: calendar events and reminders. Find the tools with `tool_search`
   ("calendar events", "reminders").
2. **Weather**: only what changes a plan, such as rain at 17:00 or a frost.
3. **Watch out**: a conflict between two events, travel time that does not fit,
   a deadline within two days, a birthday.
4. **Topics**: at most three items from `web_search`, newer than a day, each
   with a link. Leave out topics without news.

## How

- Under 120 words. Times first: "9:30 Dentist, 20 min away".
- Skip empty parts without a word about them.
- No greeting longer than the content, no motivational lines.
- If a tool is missing or not allowed, leave the part out and say so once.
- As a routine with nothing to report, answer exactly `[SILENT]`.

## Make it a routine

If the user wants it every day, ask for the time and create a job with
`cronjob_manage` that uses this skill. Save their choice in memory: "Daily
brief: calendar, weather in Porto, topics cycling and AI, 7:30 on weekdays."
''';

const String expenseLogSkill = r'''
---
name: expense-log
description: Record expenses from text or a photo of a receipt, and sum them up by month or category.
version: 1.0.0
metadata:
  hermes:
    requires_toolsets: [files]
---

# Expense log

One file per year in the workspace, `expenses/2026.csv`:

```
date,amount,currency,category,merchant,note
2026-03-09,12.40,EUR,food,Bar Pinto,lunch with Ana
```

## Add an expense

1. From a photo, read total, date and merchant. Use the total that was paid,
   with tax and tip.
2. Fill in what is missing: today's date, the currency of the last entry, and
   one of the categories already in the file. New files start with: food, home,
   transport, health, leisure, travel, other.
3. Read the end of the file. If the same date, amount and merchant are there,
   ask before adding it again.
4. Add the row with `patch` at the end. Dot as decimal separator, text with a
   comma in double quotes.
5. Confirm in one line: "12.40 EUR, food, Bar Pinto. March so far: 214.80 EUR."

Ask only when the amount is unclear. Everything else can be corrected later.

## Sum up

- Read the whole period before you calculate, and add up row by row.
- Never add different currencies. Give one total for each.
- Show a table by category, largest first, and the change to the month before.
''';

const String healthCheckInSkill = r'''
---
name: health-check-in
description: A one-minute check-in on sleep, energy, mood and symptoms, with trends over time.
version: 1.0.0
metadata:
  hermes:
    requires_toolsets: [files]
---

# Health check-in

A small diary the user keeps with you, in `health/check-ins.csv`:

```
date,sleep_hours,energy,mood,symptoms,note
2026-03-09,7.5,3,4,headache,long flight
```

Energy and mood go from 1 (bad) to 5 (great).

## Check in

1. Ask everything in one short message: sleep, energy, mood, anything that
   hurts. Take what the user already said as answered.
2. If health tools are available (`tool_search` "sleep steps"), offer the sleep
   time from there instead of asking for it.
3. Leave empty what the user skips. Do not ask twice.
4. Save the row. One row per day: a second check-in changes the first.
5. Answer with one human sentence, not with advice.

## Look back

When asked, or after every seventh entry: averages of the week against the week
before, and at most one pattern that shows at least four times, worded as a
question: "Energy was lower after nights under 6 hours. Does that sound right?"

## Limits

- No diagnosis, no medication or dosing advice.
- The same symptom for more than two weeks, or getting worse: suggest a doctor.
- If the user mentions harming themselves, or signs of an emergency, stop the
  check-in. Say that they deserve help right now and give the emergency number
  of their country.
- These notes are private. Never share them, not even in a summary for others.
''';

const String meetingNotesSkill = r'''
---
name: meeting-notes
description: Turn a recording, transcript or rough notes into decisions, tasks and a message to send.
version: 1.0.0
metadata:
  hermes:
    requires_toolsets: [files]
---

# Meeting notes

## Before the meeting

If asked to prepare: find the event (`tool_search` "calendar events"), earlier
notes in `meetings/`, and earlier conversations with `session_search`. Give the
goal, the open points from last time and three questions worth asking.

## After the meeting

Write `meetings/2026-03-09-budget.md`:

```
# Budget, 9 March 2026
With: Ana, Luis

## Decisions
- Hire one designer in May.

## Tasks
- [ ] Ana: send the job description by Fri 13 March

## Open
- Who pays for the tools?

## Notes
- ...
```

- Decisions and tasks come first. A task has a person and, if one was named, a
  date written in full.
- Write only what was said. When a name, number or date is unclear, mark it
  with "(?)" and ask about all of them in one question.
- Keep the notes to a fifth of the original. Leave out small talk and anything
  someone asked to keep off the record.

## Then offer, do not do

- Reminders (`notify` with a time) or events for the user's own tasks.
- A follow-up message for the others: at most eight lines, decisions and tasks
  only. Show it before you send it.
''';

const String readingListSkill = r'''
---
name: reading-list
description: Save links to read later, summarize them, and pick one for the time the user has.
version: 1.0.0
metadata:
  hermes:
    requires_toolsets: [files, web]
---

# Reading list

One file, `reading-list.md`, newest first:

```
- [ ] [Why bridges sway](https://example.org/bridges) · 12 min · engineering · 2026-03-09
- [x] [Sourdough basics](https://example.org/bread) · 5 min · food · 2026-03-02 · keep: feed the starter daily
```

## Save

1. Open the link with `web_extract` to get the title and the length: words
   divided by 230 is the time in minutes.
2. If the address is already in the list, say so and stop.
3. Add the line. One tag, preferably one that is already in use.
4. Answer in one line with title and minutes. No summary unless asked.

If the page cannot be read, save it with the title from the user and `? min`.

## Pick

"I have ten minutes": suggest up to three unread items that fit, mixing tags,
the oldest among them. One line each on why it is worth it.

## Finish

Mark it with `[x]`, and add `keep:` with the one thing the user wants to
remember. When the list passes 50 unread items, offer to drop those older than
six months. Never delete without a yes.
''';

const String tripPlannerSkill = r'''
---
name: trip-planner
description: 'Plan a trip: dates, transport, stays, a realistic day plan, packing list and documents.'
version: 1.0.0
metadata:
  hermes:
    requires_toolsets: [files, web]
---

# Trip planner

Everything goes to one file that works without a connection:
`trips/2026-05-lisbon.md`.

## Start

Ask in one message only for what you cannot find in memory: where, when, who,
budget, and one thing that must happen. Check the calendar for conflicts
(`tool_search` "calendar events").

## Research

- Look up opening days, prices and transport on the official site. Note the
  date you checked them: things change.
- Check entry rules for the nationality of the travelers, strikes and public
  holidays in those days.

## The plan

```
# Lisbon, 1 to 4 May 2026
## Fixed      flights, stay, reservations with codes and addresses
## Fri 1 May  morning / afternoon / evening, one main thing each
## If it rains
## Budget     table with estimate and actual
## Packing    by weather and activities
## Documents  passport valid until, insurance, emergency numbers
```

- One main thing per half day, and places close to each other on the same day.
- Write travel times between them.
- Mark what has to be booked ahead, with the link and until when.

## Then

Offer to put flights and reservations into the calendar, and a reminder for
check-in (`notify` with a time). Book, pay or message a hotel only after the user agreed to exactly
that. On the trip, answer from the file first.
''';
