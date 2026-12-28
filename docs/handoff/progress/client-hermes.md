# client-hermes progress (lib/src/hermes/** except chat/, test/hermes/**, test/e2e/phone_gateway_test.dart)
Status: handed in. HermesMachine works against fakes and the real phone gateway, EXCEPT open chats and sending.

## Still to wire (needs client-chat's HermesChats/HermesSender)
lib/src/hermes/open_chats.dart is a stub: openChat/newChat throw Trouble(unsupported), outbox messages are refused.
Replace `openChatsOf` with an adapter to `MachineChats` (machine_chats.dart):
open(ref, agent) -> HermesChats(machineId:, line:, asks:, memory:, outbox:, clock:).open(ref, agent);
sender -> HermesSender(line); close() -> chats.close().
The machine wraps the sender (AwaitedTurns) and attaches/detaches it itself. It sets connection.isAttentive to
(foreground || busy): HermesChats should not set it, or tell the integrator.

## For client-chat
- troubles.dart `hermesTrouble`; line.dart `HermesLine` (attempt, requireConnected, leases).
- session_leases.dart: never call closeSession/sessions.close; `line.leases.hold(id, profile:)` -> snapshot, release().
- asks/ask_values.dart `askOf(prompt, chat)` (ask id = promptId); AskBook.decide/answer.

## For client-fleet
- `HermesMachine.remote(record, context)` fits MachineFactory; `HermesMachine.phone(record, context, dial:,
  requester:, agents:?, models:?, routines:?, skills:?)`. Phone: dial = gateway.connectApp, requester = callFromApp.
- Keys in context.keys: hermes.credentials, hermes.device.
