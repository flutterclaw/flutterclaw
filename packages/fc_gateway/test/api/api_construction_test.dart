import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/api/api_server_module.dart';
import 'package:fc_gateway/src/auth/authenticator.dart';
import 'package:fc_gateway/src/auth/client_store.dart';
import 'package:fc_gateway/src/auth/gateway_db.dart';
import 'package:fc_gateway/src/auth/setup_codes.dart';
import 'package:fc_gateway/src/auth/sign_in.dart';
import 'package:fc_gateway/src/auth/ticket_office.dart';
import 'package:fc_gateway/src/context.dart';
import 'package:fc_gateway/src/live_connections.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/settings.dart';
import 'package:test/test.dart';

import '../support/fake_runtime.dart';

void main() {
  // The gateway builds every module at once, long before a port is opened.
  test('asks nothing of the runtime until a request comes', () async {
    const clock = SystemClock();
    final clients = ClientStore(GatewayDb.memory());
    final tickets = TicketOffice(clock);
    final module = ApiServerModule(
      GatewayContext(
        runtime: FakeRuntime(),
        clients: clients,
        auth: Authenticator(clients, tickets, AttemptLimiter(clock)),
        tickets: tickets,
        signIns: SignInBroker(clients),
        setupCodes: SetupCodeDesk(),
        connections: LiveConnections(),
        clock: clock,
        settings: () => const GatewaySettings(),
      ),
    );
    await module.close();
    await clients.close();
  });
}
