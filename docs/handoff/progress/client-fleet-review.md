# client-fleet-review
Read everything of mine. Plan (tick when done):
A DONE one rule for plain traffic in fc_client (finder/network_area.dart) + fc_openclaw GatewayAddress; fc_core stays untouched
B DONE openclaw_sign_in: redeem setup code as node, then operator with token (unskip e2e/whole_fleet_test)
C DONE Outbox.takeBack works for stopped messages (NotSent) that may have left; NotSent.mayHaveArrived (additive)
D DONE hermes/troubles.dart + examine.dart suggest 9119 -> 9120/9119 probe; suggestion must be an address
E DONE (ids equal, e2e test) profile 'default' of the phone: ids of the app's agent book vs wire
F DONE ChatDirectory forgets chats (and their unsent messages!) that a page does not list -> new ClientMemory.forgetRow
G DONE AskBook: ghost requests after reconnect when nobody follows the session
H DONE (Hermes; OpenClaw _running: report to its owner) AwaitedTurns lost with the connection -> background rests during a turn; OpenClaw _running stuck after lost 'final'
I DONE WakeKeeper: machine that joins in background never rests
J DONE Hermes feed: offset paging skips a chat after a deletion/archive
K DONE SqliteMemory.chats throws when disk full
L bench, fuzz finder, M loans, N failure table
Loans: Hermes data requests now count as busy, taking back no longer waits for a claim (DONE)
Live Hermes lab run OK (I started mock + gateway home: stop at the end). Benchmark OK (open 1.3 ms, read 2-3.6 ms median). Next: soak/fuzz tests, dbg_test delete, maintainer pass, final checks
Soak tests added: outbox random_test, wake_keeper 2 days (green)
Fixed: chats() left deleted chats in the WAL (memory_tables.dart split). FINDING to report: hermes open_chats.dart still stub (_NoChats), Hermes chats cannot be opened; owner chat agent. dbg_test deleted. Now: splitting hermes_machine.dart (books, access)
Split hermes_machine (access.dart, books/books.dart). Remaining: dead code/comment pass, final checks, stop lab, handback
ALL DONE: 460 pass, 3 fail (test/timeline only, chat agent). Lab stopped. Handing back.
