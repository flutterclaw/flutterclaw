# Hermes protocol: the connection, sessions and turns. YOUR KEY: gwh
You own: lib/src/hermes/hermes_module.dart, lib/src/hermes/wire/** (connection, method table, parameters, events, replay), lib/src/hermes/encode/** (JSON of sessions,
messages, admissions, prompts, usage), lib/src/hermes/methods/{sessions,prompts,interactions,attachments,…}.dart, test/hermes/** except test/hermes/{rest,catalog}.

A colleague ("gwr") writes the REST routes and the RPC methods for lists and settings on top of your method table and encoders. STEP 1, in your first 20 minutes, is therefore to publish, with final signatures and
clean analysis, and to note "TABLE READY" in your progress notes:
- `MethodTable`: `add(name, {required Set<String> required, Set<String> optional, bool needsAdmin, required handler})` or better; a call object with typed readers for parameters
  (wrong type, missing and unknown keys are answered as the reference does: 4000 and its message), caller, connection; handlers return the result or throw one error type with code, message and data.
- `encode/`: rows for a session, a message, usage, an admission, an approval, a clarification, the snapshot of session.resume.
- in HermesModule: one line per file that adds routes or methods, so that `rest/` and `methods/` files of the colleague only have to be registered (HermesRestRoutes(context)..addPublic(..)..addPrivate(.., callerOf);
  addCatalogMethods(table, context)). Create those files with empty bodies so that they compile; the colleague fills them.

Read: audit/hermes-wire.md lines 1-606, T1 (608-664), T3 (994-1072), the parts of T2 and Appendix A you need by grep; audit/hermes-lab.md sections 1, 3.1, 5 to 8, 12; audit/hermes-lab-catalog.md for the exact shape of each message with examples; traces in
/home/user/lab/hermes/traces/*.jsonl; the published schemas /home/user/lab/hermes/schemas.json. Reference: /home/user/nousresearch/hermes-agent (hermes_cli/web_server_chat.py, the gateway's session authority modules, apps/shared/src for what the TypeScript clients expect).

Build:
1. The connection: gateway.ready first, client.hello (answer with capabilities_result; replay what the watermarks ask for within the client's budget), client.capabilities, runtime.describe, gateway.ping, client.activity; JSON-RPC rules of §3 including ids of any type, missing jsonrpc, `params: []`,
   batches if the reference takes them, notifications; -32601 with data.reason and the exact message; requests of one connection answered as they finish, except that calls on the same session keep their order. LiveConnection registered; signOut() closes with 4401 "Signed out".
2. Events: subscriptions belong to the socket and start with session.resume/create; per-session seq with replay_epoch and authority_epoch; ring of 512 entries or 1 MiB per session and 8 MiB in total, with merged deltas; session.events.since with paging and gap answers; global events without session id. Map every
   RuntimeEvent to the order measured in hermes-lab.md §8.2, exactly one message.complete per turn, `offset` in UTF-16 units, interim seals. Joined deltas flush before any other event of the session.
3. Sessions: create (idempotent by request_id), resume with all its options, detach, close if it exists, list (scopes live and stored are disjoint), active_list, most_recent, info, status, stats, usage, history, transcript, export, search, delete, session.mutate with every operation the runtime supports (revision and generation rules, receipts), title.
4. Prompts: submit with submission_id/input_id, admission status, busy modes, model or effort for one turn, attachments (image.attach*, file.attach*, pdf…, uploads with limits; files go to MediaService), prompt.receipt/cancel/resume_queue/resolve_unknown, interrupt with generation and hold_queue, steer, redirect.
5. Questions: approvals as events plus approval.respond/approval.pending; clarify as an event plus clarify.respond, or as a server request `clarify` when the client declared clarify_batch, with clarify.lock and request.cancel; first answer wins; every open question is offered again to a client that attaches late; a disconnect loses nothing.
6. Slash commands: commands.catalog, slash.exec, command.dispatch, complete.slash, through CommandService.
7. subagent.list/roster and events, process.list/kill as far as the runtime has them, todo events, title events.
Tests: a validator for the published JSON schemas in test/support (write the subset the document uses; commit a reduced copy of the schemas for the methods and events we send, with the MIT license text of Hermes next to it) that checks EVERY frame the tests make the server send; shapes compared with the recorded
traces (commit small scrubbed excerpts as fixtures); reconnect with replay at every point of a turn; two clients on one session; a slow client; property tests for ordering and rings; and the scenario driver of the lab (hermes-lab.md §5) against your server when LocalRuntime works: report its result per scenario.
