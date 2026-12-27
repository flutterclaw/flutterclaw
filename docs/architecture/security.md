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
- A subagent has the limits of the turn that started it and cannot start others.
- A group gets `web_search`, `web_extract` and `clarify`. It never sees memory,
  the user profile or files.
- Rules in `approvals.tools` can be stricter than this table or, for the owner's
  surfaces, looser. `deny` always wins.
- Some commands never run, whatever the mode: recursive deletion of the root or
  home directory, formatting, fork bombs, writing to block devices.

## Channels

A channel starts closed. An unknown sender gets one short answer with a code, and
the owner sees a request with the name and the first words. Nothing they write
reaches the model until the owner accepts them. Group messages are read only
where the owner turned the group on, and by default only when the bot is
addressed. The check is in one place, used by every channel, and an unknown
setting counts as closed.

## The gateway

| Listener | Port | Default |
|---|---|---|
| Hermes (`/api/ws`, `/api/*`) and OpenClaw on one router | 9120 and 18789 | loopback only |
| Hermes API server for peers (`/v1/*`) | 8642 | off |

Listening on the local network is a separate switch, with an explanation, and
always requires sign-in. The gateway refuses to start on a reachable address
without it.

**Signing in.** A client can get in by

1. approval on the phone: the client opens the sign-in page of the phone in a
   browser, the phone shows which client asks and a code to compare, and the user
   accepts (OAuth with PKCE, as Hermes Desktop does natively);
2. an access key the user created on the phone, for clients that take a token
   (Hermes TUI, CLI and web app, OpenClaw with a shared token);
3. an OpenClaw setup code, valid for ten minutes and one device, or a pairing
   request the user accepts.

Access tokens are random and short-lived, refresh tokens rotate, tickets for the
WebSocket work once for 30 seconds. Only hashes are stored. Every client is listed
with its last use and can be signed out, which closes its connections at once.
Failed attempts are slowed down per address.

- A request with a foreign `Origin` or an unknown `Host` is refused, so a web page
  cannot reach the gateway through the browser or by DNS rebinding.
- Payloads, connections and requests per client are limited.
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
again even if a rule allowed them for the session.

Requests made by tools go through one client that resolves the address first and
refuses loopback, private and link-local ranges and metadata endpoints, also after
redirects. Local servers the user configured are the exception.

File tools resolve every path, symbolic links included, and refuse whatever lies
outside the workspace.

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
