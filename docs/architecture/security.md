# Security

An agent with a phone holds a person's messages, contacts, location and money.
This page says who can make it act, and what protects the rest.

## Principals

Every request to the runtime carries a principal: a stable id, the surface it
came through, and two permissions, *may approve* and *may administer*.

| Surface | Who | Approves | Administers |
|---|---|---|---|
| `app` | The person holding the phone | yes | yes |
| `client` | A Hermes or OpenClaw client that signed in | yes, unless the user turned it off | only if the user granted it |
| `peer` | Another agent, over the API server | no | no |
| `directMessage` | A sender the owner accepted, one to one | only the owner's own accounts | no |
| `group` | Anyone in a group the owner allowed | no | no |
| `scheduled` | A routine | no | no |
| `subagent` | A task started by a turn | no | no |

## What each surface may do

| Risk | app | client | directMessage | group | peer | scheduled |
|---|---|---|---|---|---|---|
| `read` | yes | yes | yes | web only | yes | yes |
| `readPrivate` | ask | ask | ask the owner | no | no | only if allowed for the job |
| `write` | yes | yes | yes | no | ask the owner | yes |
| `sandbox` | yes | yes | yes | no | no | yes |
| `outbound` | ask | ask | ask the owner | no | no | only if allowed for the job |
| `control` | ask | ask | ask the owner | no | no | no |
| `spend` | ask | ask | no | no | no | no |

- "Ask the owner" shows a notification on the phone with a deadline. Nobody else
  can answer it.
- While a turn operates the screen of the phone, only the FlutterClaw app can allow
  something, whoever asks for it. The agent could open a messenger or a browser on
  the same phone and press "Allow" there. Answers from chats and from programs that
  connected on this phone are refused, also for what already waited when the screen
  was taken. They can still refuse. Other machines can allow as before. The app
  itself and the notifications are out of reach of the screen control.
- A subagent has the limits of the turn that started it and cannot start others.
- A group gets `web_search`, `web_extract` and `clarify`. It never sees memory,
  the user profile or files.
- The tools of the phone work only for the owner, on any surface that is theirs, and
  for routines. Other senders and peers get two of them at most, the state of the
  phone and reading a PDF file, and groups get none.
- Rules in `approvals.tools` can be stricter than this table or, for the owner's
  surfaces, looser. `deny` always wins.
- "Only if allowed for the job" is a standing permission: one for a kind of action, a
  toolset the user chose for the routine, or one that lets this routine use this tool.
  None of them loosens a "no" in the table or allows a dangerous command.
- Some commands never run, whatever the mode: recursive deletion of the root or
  home directory, formatting, fork bombs, writing to block devices.

## Channels

A channel starts closed. An unknown sender gets one short answer with a code, and
the owner sees a request with the name and the first words, as a notification of its
own kind that no answer to an agent is mixed up with. Nothing they write
reaches the model until the owner accepts them. Group messages are read only
where the owner turned the group on, and by default only when the bot is
addressed. The check is in one place, used by every channel, and an unknown
setting counts as closed.

A person who may write to the agent can still pass on the words of others. What they
forward or quote reaches the model marked as text from elsewhere, and what the agent
wants to do in such a turn is judged as after reading a web page.

## The gateway

| Listener | Port | Default |
|---|---|---|
| Hermes (`/api/ws`, `/api/*`) | 9120 | loopback only |
| OpenClaw (WebSocket) | 18789 | loopback only |
| Hermes API server for peers (`/v1/*`) | 8642 | off |

| Setting | Default | Meaning |
|---|---|---|
| `gateway.enabled` | true | Accept programs on this phone |
| `gateway.lan` | false | Also accept machines on the same network or VPN |
| `gateway.port`, `gateway.openclaw_port` | 9120, 18789 | |
| `gateway.allowed_hosts` | `[]` | Names under which the phone is reached, besides its addresses, `*.local` and `*.ts.net` |
| `gateway.allowed_origins` | `[]` | Web pages from elsewhere that may connect |
| `gateway.peer_api`, `gateway.peer_api_port` | false, 8642 | |

Sign-in is required everywhere, also on loopback, because any app on the phone can
reach that. There is no setting to turn it off. The user interface of the app is
the one exception: it is connected in memory and needs no port at all.

The gateway binds each address by name, never all of them at once. Interfaces of
the mobile network are left out whatever the settings say: some operators let
strangers connect to phones. The addresses follow the network as it changes.

**Signing in.** A client can get in by

1. approval on the phone: the client opens the sign-in page of the phone in a
   browser (OAuth with PKCE, as Hermes Desktop does natively). The page shows a
   number of two digits, and the phone asks which of three numbers is on that
   screen. Choosing keeps people from accepting a request they did not make; a
   wrong choice refuses it;
2. an access key the user created on the phone, for clients that take a token
   (Hermes TUI, CLI and web app, OpenClaw with a shared token);
3. an OpenClaw setup code, valid for ten minutes and one device, or a pairing
   request the user accepts.

| Credential | Lives | Stored |
|---|---|---|
| Access key `fcgw_…` | until deleted | hash |
| Access token `fcat_…` | 12 hours | hash |
| Refresh token `fcrt_…` | 30 days, replaced at every use | hash |
| Token of an OpenClaw device | until the device is removed | hash |
| Ticket for one WebSocket | 30 seconds, once | in memory |
| Sign-in request, sign-in code | 5 minutes, 2 minutes | in memory |
| Setup code | 10 minutes, one device | in memory |

A refresh token stays valid until a token issued in exchange for it has been used,
so an answer that got lost does not sign anybody out. A minute after that, seeing
it again means that somebody copied it, and the whole sign-in ends.

Hashes are plain SHA-256: the tokens are 256 random bits, so there is nothing to
guess. Every client is listed with its last use and can be signed out, which closes
its connections at once. Whether a client may approve actions or change settings
can be changed at any time and applies to its next request.

- A request with a foreign `Origin` or an unknown `Host` is refused, so a web page
  cannot reach the gateway through the browser or by DNS rebinding.
- Connections per address, request bodies, messages and what a client may send
  before it has signed in are limited. A client that stops reading is dropped
  before its messages fill the memory.
- Failed attempts are answered later and later. They are never answered with
  "too many requests", because clients take that for a broken server. A valid
  credential is never delayed.
- Traffic on the local network is not encrypted unless the user puts a tunnel in
  front of it, such as Tailscale. The app says so before turning it on.

## Lending the phone to another machine

Nothing is offered until the user allows it, per machine and per capability:
calendar, contacts, location, reminders, health, camera, shell. Each request from
the remote agent is checked again on the phone. Reading can be allowed for good;
writing and the shell ask every time unless the user decides otherwise. The shell
is only ever the Linux sandbox. Everything that was read or done is listed in the
history of the machine.

## Untrusted text

Web pages, e-mails, notifications, files from strangers and results of MCP
servers can contain instructions. They are wrapped in a block that says so, and
attempts to imitate our own markers inside them are neutralised. After untrusted
text entered a turn, actions of the kind `outbound`, `control` and `spend` ask
again even if a rule allowed them for the session. Messages of a group and what a
client says the user has open count as text of others too. So does the text of every
attached file and of every recording that is not a voice note of the sender: who sends
a file did not have to write it.

An injection must not outlive its conversation. What would stay in later prompts
(memory, skills, routines and the instructions in `AGENTS.md`) is asked about, with
the text on the card, as long as text of a stranger is in anything the model still
sees: from this turn or an earlier one, in a summary of it, in the report of a
subagent, or found again by looking into past conversations. A person the owner lets
write is a stranger here as well. A command of the sandbox that names `AGENTS.md` is
asked about; one that changes the file without naming it is undone. Two things are not
covered: a command that goes on in the background and writes to the file later, and
other files, which the agent reads as data. A routine that read text of strangers
cannot change what stays, because nobody is there to ask. The mode "never ask" turns
all of this off, except for the last sentence.

A request for permission is a target as well. Names from a calendar, a contact or a
notification stand in quotes that they cannot close, further lines are moved in, and
invisible characters are written out, so that no title can pass for a line of the
app.

Requests made by tools go through one client that resolves the address first and
refuses loopback, private and link-local ranges and metadata endpoints, also after
redirects. Local servers the user configured are the exception.

File tools resolve every path, symbolic links included, and refuse whatever lies
outside the workspace.

## The lock of the app

The owner can have the app ask for Face ID, a fingerprint or the screen lock before
it shows anything. It is off at first. It protects from somebody who holds the
unlocked phone for a moment.

It is a door in the interface and not encryption. No key depends on it, and no secret
is kept for it. Files, database and Keychain are protected by the phone as before, and
whoever can read them needs no door. The agents, the gateway, messengers and routines
go on working behind it.

**When it asks.** At the first look at the app in a process, and after the app was
away for the time the owner has chosen: at once, 1 minute, 15 minutes or 1 hour. The
way in does not matter: the icon, a notice, a link, a widget or a question of an agent.

- The absence is measured by the native side with the clock that runs since the phone
  was started, also while it sleeps. Changing the time of the phone changes nothing. An
  absence that nobody measured counts as too long.
- The camera, a picker, the browser for a sign-in and other windows that the app opened
  itself are errands. After those it asks only when more than 5 minutes have passed, or
  the chosen time if that is longer. Questions of the system for a permission lie above
  the app and are no absence at all.
- After a no it does not ask again by itself until the app comes back. The button does.

**What is behind it.** Before the first opening the pages are not built. Later they stay
as they were but are not drawn, not in the tree of the screen reader, have no focus, and
announce nothing. Between leaving and the decision a native cover lies above the
window, which also is what the app switcher shows. On Android before 13 this needs the
flag that also forbids screenshots; it is set only while the lock or the private screen
is on. Alerts of iOS are closed when the door is, and new ones wait. Links, shared files
and questions wait and go on once it is open. Agents get "not on the screen" for tools
that show something, such as the camera.

**What goes on without it.**

- Notices, their buttons and widgets show and do what the settings for them allow. A
  sign-in to the gateway can be refused in a notice but only accepted in the app.
- Siri and shortcuts start routines. Questions to an agent are refused while the app is
  locked, because the answer would be read aloud.
- Clients that have signed in to the gateway, and messengers.

**Without a screen lock.** The lock cannot be turned on without one. If the owner removes
it later, the app stays closed and says why. It offers to set up a new one (Android) and
to open without a lock, which turns this setting off. Staying closed for ever would lose
the data of the owner. Opening like this gives nothing away: the system lets only somebody
who knows the code remove it, and the code would have opened the app as well. It never
happens silently, so the owner learns of it.

Turning the lock on and off asks once. *Delete everything* turns it off with all other
settings.

## Secrets

- They are stored in the Keychain or Keystore, never in the configuration, the
  database, exports or logs. Logs pass through a filter that removes what looks
  like a key.
- A provider key is bound to the host it was saved for. Changing the address of a
  provider does not send it elsewhere.
- Tools never return secrets to the model, and the environment of the sandbox does
  not contain them.
- The model cannot add MCP servers, change permissions, approve its own requests
  or read the settings of the gateway.
