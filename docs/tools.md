# Tools

At the end, you know what your agents can do, what they ask you about first, and how to take things away.

## What asks first

A tool that only reads, or writes where you can undo it, runs: files of the agent, its notes, a new event,
reminder or contact. One that looks at something private, sends something out, deletes, operates other apps or
spends money asks you.

What a file said before an agent changed it is kept for up to 30 days: ask the agent to put it back, or restore it under
**Settings, Storage and backup**. Two things have no way back: files above 5 MB, and files that a command in the terminal changes.
Of a file that a routine writes, one version a day is kept.

- **Allow** once, **Allow for this chat**, or **Always allow**. What you allowed for good is listed on the page of
  the agent under **Advanced**, **When it asks**, where you can take it back.
- A purchase always asks, and there is no **Always** for it. The same holds for installing a skill. From a messenger an agent
  cannot buy on a web page at all: do that in the app.
- After an agent has read text from strangers, such as a web page or a message, actions that reach the outside ask
  again, even if you allowed them before.
- After that, it also asks before it opens a web address that it has put together itself. A page could have told it to
  hide your appointments in there. The request shows the site and what the agent wants to tell it. Addresses from you,
  from pages and from search results open without a question, and **Always allow** holds for this one site.
- A request that nobody answers is refused after five minutes (`approvals.timeout`).

Under **When it asks**, in **Advanced** on the page of an agent, you choose **Always** (the default), **When in
doubt** (a second model looks first at what would ask) or **Never**. With **Never**, a text on the internet could mislead your agent into sending your data away.

`health` can add entries, such as your weight, only on an iPhone. On Android it only reads.

A picture your agent makes costs a few cents and does not ask. It can make eight for one message at most. If you do not
want that, choose **Never** for **Making pictures** under **Settings**, **AI account**.

[Routines](routines.md#what-a-routine-may-do) have nobody to ask and may do less. In a group an agent can use
almost nothing for others: web search, reading web pages and questions. For you it can do there what it does in your direct chat. Another agent that writes to yours can read what is not
private, needs your yes to write, and can do nothing else.

## Take tools away

Open an agent, **Advanced**, **What it can use**, and switch a group off. The headings below are the names of the groups.
**Connect**, **What agents can use** shows what your phone allows the app.

For all agents at once, open **When it asks**, **Rules for all agents**, and choose for each group, or open a group and
choose for each thing it can do, such as **Read web pages**:

- **No rule**: what is set for each agent counts.
- **Allow**: it runs without a question, also in routines. A purchase and installing a skill still ask. For **Terminal** that means
  dangerous commands too.
- **Ask**: it asks every time, whatever you have allowed before.
- **Never**: no agent uses it.

What is switched off for one agent stays off, whatever a rule allows. When several rules are about one tool, the
strictest one counts, and a group says so when another rule decides about it. In a routine nobody can be asked, so
**Ask** means no there. What you allowed one agent for good stays in its list, with a note while it has no effect: a rule
for all agents overrules it, its group is off, or its service has changed what the tool does. When you allow one thing in
a group that has a stricter rule, that rule stays with everything else in the group. Rules for a pattern are listed under
**Other rules**. You make them under **Settings**, **Advanced**, `approvals.tools`. A rule that
makes no sense forbids everything, until you correct or remove it.

A skill that was made for a computer says what it does not find here. **Adapt it to this phone** on its page lets the agent
rewrite it. You see what changes, and the original stays in the trash for 30 days. Its page also lists the programs that it
says it uses. The app does not check whether they are in Linux; the agent does, when it needs them.

Commands that must never run go under **Settings**, **Advanced**, `approvals.deny`.

## The tools

A tool is there when the phone has what it needs, such as a permission or a connected messenger. **In a chat** and
**In a routine** say what happens: it `runs`, `asks` you, runs only `if allowed` before, or `never`. Several words
mean that it depends on what the tool is asked to do. **Only on** is empty for tools of both systems. The
descriptions are the ones the agent reads.

<!-- tools:begin -->

### Agents

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `agent_manage` | The agents of this phone: assistants with a name, a personality, a memory and conversations of their own. | runs / asks | never |  |

### Browser

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `browser_act` | Fills in fields and taps buttons that send or change something, after the user has agreed to exactly these steps. | asks | if allowed / never |  |
| `browser_ask_user` | Shows the page to the user on the phone, who does what only they may do: sign in, type a password or a card number, solve a captcha. | runs | runs |  |
| `browser_back` | Goes back to the page before, or forward again. | runs | runs |  |
| `browser_click` | Follows a link, or opens and closes something on the page: menus, tabs, dialogs, cookie questions, "Show more". | runs | runs |  |
| `browser_download` | Saves a file of the open page into the workspace, signed in as the user is in the browser: an invoice, a ticket, a statement. | asks | if allowed |  |
| `browser_navigate` | Opens a web page in a real browser and returns its outline, in which everything usable has a reference such as [e12]. | runs | runs |  |
| `browser_script` | Runs JavaScript in the open page after the user has agreed, now or whenever a page of the site opens in this tab. | asks | if allowed |  |
| `browser_scroll` | Scrolls by one screen and returns what is visible then. | runs | runs |  |
| `browser_sign_ins` | Keeps where the user is signed in under a name, and brings it back. | runs | runs |  |
| `browser_snapshot` | The open page again: its outline with references, its main text for reading with the addresses of links, a picture of the visible part, its code, or the list of what it has loaded. | runs | runs |  |
| `browser_tabs` | The open tabs: list, switch to and close them. | runs / asks | runs / if allowed |  |
| `browser_type` | Searches: puts text into a search or filter field and presses Enter. | runs | runs |  |
| `browser_wait` | Waits until words or the name of a button or field are on the open page, or until they or an element are gone. | runs | runs |  |

### Calendar and personal data

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `activity` | Steps, and when the user was still, walking, running, cycling or driving (today if no times). | asks | if allowed |  |
| `calendar` | The calendars of this phone. | runs / asks | runs / if allowed / never |  |
| `contacts` | The contacts of this phone. | runs / asks | runs / if allowed |  |
| `health` | Health data of this phone. | runs / asks | runs / if allowed |  |
| `location` | Where this phone is: latitude, longitude and accuracy. | asks | if allowed |  |
| `reminders` | The Reminders app of the user: their lists, and what they want to find there. | runs / asks | runs / if allowed / never | iOS |

### Camera

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `camera` | Pictures; you see them and they are saved in the workspace. | runs / asks | runs / if allowed |  |

### Commands

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `process` | Watch or stop commands started with terminal in the background. | runs | runs |  |
| `terminal` | Run a shell command in the Linux sandbox of the phone (Alpine). | runs | runs |  |

### Connectors

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `mcp_manage` | Connects the apps and services of the user, such as Notion, Todoist, Canva, GitHub or a shop, so that you can use them. | runs / asks | never |  |

### Discovery

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `tool_call` | Run tools found with tool_search. | runs | runs |  |
| `tool_describe` | Load the full JSON schemas of tools found with tool_search. | runs | runs |  |
| `tool_search` | Find more tools. | runs | runs |  |

### Documents

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `pdf` | Reads a PDF file of the workspace or at a web address: how many pages it has and their text, or pictures of up to 4 pages for scans, tables and layouts. | runs | runs |  |

### Email

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `email` | The email of the user. | asks | if allowed |  |

### Files

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `calculate` | Calculate exactly: an expression, or the sum, average, count, min or max of a column in a CSV file. | runs | runs |  |
| `make_document` | Make a Word document (.docx) or an Excel spreadsheet (.xlsx), such as a letter, a report or a table of expenses. | runs | runs |  |
| `patch` | Change parts of files; use this instead of sed or awk. | runs | runs |  |
| `read_file` | Read a text file with line numbers, the text of an Office document (docx, xlsx, xls, pptx, odt, ods, epub, rtf), look at an image, or list a directory. | runs | runs |  |
| `search_files` | Search the text of files or find files by name. | runs | runs |  |
| `write_file` | Create a file or replace all of its content. | runs | runs |  |

### Memory

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `memory` | Keep lasting facts that every future conversation will see. | runs | runs |  |
| `session_search` | Search or read past conversations. | runs | runs |  |

### Messages

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `send_message` | Send a message to somebody on a connected messenger (such as Telegram). | runs / asks | runs / if allowed |  |

### Other devices

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `nodes` | Discover and control paired devices (nodes): computers, phones, watches. | runs / asks | runs / if allowed / never |  |

### Pictures

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `image_generate` | Make pictures from a description, or change and combine pictures that exist. | runs | runs |  |
| `text_to_speech` | Turn a text into a sound file spoken by the voice of the phone, for a voice message or something to listen to later. | runs | runs |  |
| `vision_analyze` | Look at an image from the workspace or the web. | runs | runs |  |

### Planning

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `clarify` | Ask the user when you need a decision. | runs | never |  |
| `delegate_task` | Give parts of the work to subagents. | runs | runs |  |
| `todo_list` | Keep a list of tasks for work with three or more steps. | runs | runs |  |

### Routines

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `cronjob_manage` | Schedule tasks for later: once, a few times, again and again, or when something happens. | runs / asks | runs / if allowed / never |  |

### Screen

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `screen` | Operates other apps on the screen of this phone, for what no other tool can do. | runs / asks | runs / if allowed / never | Android |

### Skills

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `skill_hub` | Find skills that others have published, and install one for yourself. | runs / asks | never |  |
| `skill_manage` | Create, change or delete skills: how to do a kind of task that comes again. | runs | runs |  |
| `skill_view` | Read a skill: instructions for a kind of task. | runs | runs |  |
| `skills_list` | List the installed skills with their descriptions. | runs | runs |  |

### This phone

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `alarm` | Alarms and timers that ring even when the phone is silent. | runs / asks | runs / never |  |
| `clipboard` | Read the text the user copied (needs the app on screen), or put text on the clipboard. | runs / asks | runs / if allowed |  |
| `compose` | Prepare a text message, an e-mail or a call. | runs | runs |  |
| `files_from_user` | Let the user choose files on the phone; they are copied into the workspace. | runs | runs |  |
| `host_status` | How the phone you run on does as your server: since when it runs, when and why it was off, whether messengers were connected, problems with AI accounts and battery saving. | runs | runs |  |
| `media` | Sound on this phone. | runs / asks | runs / if allowed |  |
| `notifications` | Notifications of other apps, such as new messages. | runs / asks | runs / if allowed / never | Android |
| `notify` | Reminders and notifications for the user, in any language: "Remind me in 10 minutes to take the laundry in". | runs | runs |  |
| `open` | Show something to the user on the phone: url opens a web address or an app link, app an app by name, settings a page of the settings, map an address or place in the map. | runs / asks | runs / if allowed |  |
| `phone_status` | Battery, network, free storage and memory, model, system, language and local time of this phone. | runs | runs |  |
| `run_shortcut` | Run a shortcut of the user in Apple's Shortcuts app by its exact name, and get what it returns. | asks | if allowed | iOS |
| `share` | Open the share sheet with text and files of the workspace, for the user to send or save them where they like. | runs | runs |  |
| `signal` | Switch the torch of the phone on or off, or vibrate it. | runs | runs |  |

### Web search

| Tool | What it does | In a chat | In a routine | Only on |
|---|---|---|---|---|
| `http_request` | Send an HTTP request to a public web service, such as a JSON API, or to a device at home that the user has allowed in the settings, and get the status, all headers with their cookies, and the body. | runs / asks | runs / if allowed |  |
| `web_download` | Download a file from a web address, or from a device at home that the user has allowed in the settings, into the workspace: a PDF, a picture, an archive or anything else. | runs | runs |  |
| `web_extract` | Read web pages as Markdown. | runs | runs |  |
| `web_search` | Search the web. | runs | runs |  |

<!-- tools:end -->

## More tools from connectors

Open **Connect**, **Connectors** and choose a service, such as Notion, Todoist, Canva or GitHub. You sign in on its page,
and your agents can use it from then on. You can also just ask an agent: “Connect my Notion.” It shows you a card, and the page of the
service opens after you agree. For a second account at the same service, such as the one from work, open the connected service and
choose **Add another account**. Email, and the calendar and contacts of the phone, need no connector.

For any other service choose **Something else** at the end of the list, and enter the address of its MCP server, with a
key if it wants one. Outside your own network, use `https`: without it, others could read the key and what your agents
send. Its tools appear to your agents as `mcp_<server>_<tool>`. You can also ask an agent to connect one: a card shows you the address
before anything is connected.

Many servers are started by a command instead. Paste it into the same field, for example
`npx -y @modelcontextprotocol/server-memory`, or the JSON that the page of the server shows (`{"mcpServers": {…}}`). The app says what
will run and where it comes from, and asks for the keys. The program runs in the Linux of the phone, which the same page
installs, and sees none of your files unless you allow that. Containers (`docker`) cannot run on a phone.

Whatever such a tool returns is treated as text from strangers.

## Devices that help

A computer can join your phone as an OpenClaw node. Choose **Same Wi-Fi or VPN**, make a key under **Another
program**, and run this on the computer. Approve the request on the phone.

```sh
OPENCLAW_GATEWAY_TOKEN=<your key> openclaw node run --host 192.168.1.20 --port 18789
```

It shows under **Devices that help** under **Connect**, **Advanced**, **Who has access**, and your agents reach it with the `nodes` tool.
Such a device can run commands for them, so add only your own.
