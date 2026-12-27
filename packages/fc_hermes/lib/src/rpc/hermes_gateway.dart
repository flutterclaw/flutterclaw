import '../connection/hermes_connection.dart';
import 'hermes_automations.dart';
import 'hermes_catalog.dart';
import 'hermes_prompts.dart';
import 'hermes_sessions.dart';

/// The methods of a Hermes gateway with types, over one [HermesConnection].
///
/// Every method throws `RpcError` if the server refuses, `HermesFailure` if
/// the connection is missing or lost, and `TimeoutException` if no answer
/// comes.
final class HermesGateway {
  HermesGateway(this.connection)
    : sessions = HermesSessions(connection),
      prompts = HermesPrompts(connection),
      catalog = HermesCatalog(connection),
      automations = HermesAutomations(connection);

  final HermesConnection connection;
  final HermesSessions sessions;
  final HermesPrompts prompts;
  final HermesCatalog catalog;
  final HermesAutomations automations;
}
