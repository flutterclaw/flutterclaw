Read /tmp/claude-0/s/995877524076/scratchpad/briefs/client-common.md first; it says what this is about. Your key is "client-hermes".

You write HermesMachine implements ManagedMachine (lib/src/hermes/hermes_machine.dart) and everything of it but the open chat, which client-chat writes in lib/src/hermes/chat/** (see
/tmp/claude-0/s/995877524076/scratchpad/progress/client-chat.md for the constructor of HermesChat; until it is there, use a stub of your own behind the same call).

- Two ways to make one: HermesMachine.remote(record, context) over HermesRemote, with credentials in KeyStore; and HermesMachine.phone(...) over a given dial function and an HttpRequester, without network, without sign-in, always connected
  while the app runs. The app replaces some of the books of the phone with its own implementations (typed calls into the runtime): make agents, models, routines and skills replaceable through optional parameters.
- link: map every state and failure of HermesConnection to MachineLink and Trouble. Show the whole table in one place, tested case by case. A certificate problem, a wrong port (8642 is the API server, 18789 OpenClaw), a refused origin or host, an expired sign-in,
  a server that is starting, and a server that is too old are told apart.
- info: name (the user's, else the server's), version, abilities from HermesServerFeatures and the methods the server announces; remembered through ClientMemory.fact.
- chats(filter): ChatFeed over session.list (stored, cursor) with live state from session.active/live rows and session change events, across the profiles of the server; search with the server's full-text search; REST sidebar when it is cheaper (read
  audit/hermes-wire.md about sessions.changed, revisions and ETag). Changes update single rows; a full reload happens only when the server says so. Remembered rows first. Chats of the outbox that do not exist on the server yet are in the list. Pinned first. Rename, pin, archive, unread, delete, export with
  optimistic updates that are taken back when the server refuses.
- asks: requests of all chats, whether open here or not. Find out how the desktop app and the TUI learn of approvals in sessions they do not show (live rows with waiting_approval or waiting_clarify, then opening the session without messages), and do it without polling. decide and answer work for chats that are not
  open. If the chat is open, both show the same request once.
- agents (profiles, with the default one first), models (grouped, only usable ones, efforts), routines (jobs over RPC and REST: every schedule form; editing keeps fields this app does not know; run now, runs with their chats), skills (list, toggle, read).
- signIn for every way the server offers (browser with PKCE through NativeSignIn, access key, none on loopback), signOut, examine (network, address, encryption, program, sign-in, version: each step really tested, stopping at the first problem).
- wake, rest, isForeground, networkChanged, isBusy.
