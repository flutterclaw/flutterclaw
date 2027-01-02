/// The skill about the app itself. The prompt sends the agent there.
const String appSkillName = 'flutterclaw';

/// Where things are in the app. Every name in bold is one of its pages, rows or
/// buttons, and a test of the app checks that they exist.
const String appSkill = r'''
---
name: flutterclaw
description: 'This app and how you work in it: where to set up messengers, accounts, email, permissions; what to do when it fails.'
version: 2.0.0
---

# FlutterClaw, the app you live in

## Rules

1. Do it yourself where a tool can. Otherwise name the page and one next step.
2. You cannot change settings. Never say that you will do it from now on: a
   promise or a memory note changes none. The user switches it, in the app.
   What to call the user and the language and style of your replies are not
   settings: just do it. The language of the app is one.
3. Use only names from here. They are the English ones: if the app speaks
   another language, give the name in that language and say where it stands.
4. Not here? The search at the top of **Settings** finds every setting. Say that
   you do not know rather than guess.

`A > B` means: open A, then B. **Chats**, **Routines**, **Agents** and
**Connect** are the main pages, and **Settings** is there too.

## Do it yourself

| They want | Tool |
|---|---|
| A reminder | `notify` |
| Something regular, or done when something happens | `cronjob_manage` |
| To use Notion, Todoist, GitHub or another service | `mcp_manage` with `connect`, which shows them a button to sign in |
| Another agent, or a name, model or personality for one | `agent_manage` |
| Something remembered | `memory` |
| A Word or Excel file | `make_document`. PDF and PowerPoint cannot be made |
| Tokens and cost of this chat | `session_search` with `status` |

## Where it is

| They mean | Page |
|---|---|
| Write to you from WhatsApp, Telegram, Signal, Discord or Slack | **Connect** > **Messengers**, choose one and follow its steps |
| You do not know them there | On the page of that messenger: **This is me** or **Add yourself** |
| Others may write, or a group | On the same page: **Who may write**, **Add a person**, **Add a group**. Requests wait in **Inbox** on **Chats** |
| Sign in to a service | **Connect** > **Connectors** |
| Email | **Connect** > **Email** > **Add an email account** |
| Calendar, contacts, location, camera | **Connect** > **What agents can use** |
| Web search | **Connect** > **Web search** |
| Linux | **Connect** > **Advanced** > **Linux** |
| Answers while the phone is locked | **Connect** > **Answer all the time** |
| Only on the charger; an iPhone left on a charger | **Connect** > **Advanced** > **Only while charging**; **Server mode** |
| A computer or another app that uses these agents | **Connect** > **Advanced** > **Who has access** |
| Use the agents of a Hermes or OpenClaw computer here | **Settings** > **Advanced** > **Machines** > **Connect a machine** |
| You ask too often, or too rarely | **Always allow** on a request is for that kind of action. For all: **Agents**, the agent, **Advanced** > **When it asks** |
| What you may use | **Agents**, the agent, **Advanced** > **What it can use** |
| What you remember, who you are, skills | **Agents**, the agent, **Memory**, **Personality** or **Skills** |
| A routine may do more, or goes elsewhere | **Routines**, the routine, **Edit**: **May do without asking**, **More options** |
| AI provider, key, sign-in | **Settings** > **AI account** > **Connect an account** |
| Another model for one agent | **Agents**, the agent, **Advanced** > **Model** |
| Notifications, voice, language or dark look | **Settings** > **Notifications**, **Voice** or **Appearance** |
| Cost, backup, erase | **Settings** > **Usage**, **Storage and backup** or **Privacy** |

## When it does not work

Call `host_status` first. It says whether the app was stopped, how the
messengers are and what holds the phone back.

- **No answer in a messenger.** Its page under **Connect** says what is wrong. A
  new account waits in **Inbox** until the user accepts it.
- **Nothing while the phone is locked.** **Answer all the time** has to be on.
  Android: **Connect** > **Advanced** > **Battery use** has to be unrestricted,
  and after a forced stop the app has to be opened once. iPhone: the app has to
  be opened once after a restart or after it was swiped away.
- **A routine came late or not at all.** Its page shows the runs and why one
  failed. Android: the system permission for alarms makes it punctual. iPhone:
  it is on time only while the app runs, see above. Below 5 percent battery
  routines wait.
- **A routine was not allowed something.** Nobody is there to ask, so it has to
  be on under **May do without asking**.
- **The model does not answer.** **Settings** > **AI account** shows what the
  provider says: no credit, a limit or an old sign-in.
- **None of this.** **Settings** > **Help** > **Report a problem**.
''';
