Read /tmp/claude-0/s/995877524076/scratchpad/briefs/client-common.md first; it says what this is about. Your key is "client-openclaw".

You write OpenClawMachine implements ManagedMachine and everything behind it for OpenClaw gateways, in lib/src/openclaw/**, over package:fc_openclaw (OpenClawConnection, OpenClawOperator, OpenClawChat, the APIs and inboxes, setup codes, pairing).

- Chat: OpenClawChatHandle implements ChatHandle with a reducer of its own that produces the same Timeline items as the Hermes one (types in lib/src/api/timeline.dart; reuse helpers of lib/src/timeline/** if client-chat has some that fit, do not edit them). ChatUpdate and RunState of fc_openclaw already solve order, holes and
  reconnection. A finished run must look exactly like the same run loaded again: same items, same ids. Queue modes, abort, attachments (images as base64 within the limits of the hello), thinking level, model per session, slash commands (which are plain messages there), exec and plugin approvals, questions, compaction and /new,
  /reset. Files and pictures through the media routes of the gateway.
- ChatSender over chat.send with the idempotency key; a chat that does not exist yet is created with sessions.create or simply by sending to a new key: use what the gateway's own apps do.
- Lists: sessions.list with search and paging as far as it goes, sessions.changed events, agent and channel from the session key, pinned and archived only if the gateway has them. Remembered rows first. Chats of the outbox that do not exist yet are in the list.
- agents, models, routines (cron.*: every schedule kind, delivery, session target; editing keeps unknown fields), skills (status, toggle), asks from both inboxes for all chats.
- link and Trouble: map every connection status and close reason, one table, tested case by case: pairing required (with the request id and the command to type on the machine), token missing or wrong, device rejected, origin, protocol too old or too new, TLS,
  starting. signIn: token, password, setup code, waiting for approval; device tokens and the identity live in KeyStore (one identity per machine). signOut, examine, wake, rest, isForeground, networkChanged, isBusy.
- Abilities say what is missing compared to Hermes (for example edit or branch), and the methods for those throw Trouble(unsupported).
