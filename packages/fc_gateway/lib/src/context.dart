import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'auth/authenticator.dart';
import 'auth/client_store.dart';
import 'auth/setup_codes.dart';
import 'auth/sign_in.dart';
import 'auth/ticket_office.dart';
import 'live_connections.dart';
import 'openclaw/auth/pairing_desk.dart';
import 'settings.dart';

/// What the protocol modules share.
final class GatewayContext {
  GatewayContext({
    required this.runtime,
    required this.clients,
    required this.auth,
    required this.tickets,
    required this.signIns,
    required this.setupCodes,
    required this.connections,
    required this.clock,
    required this._settings,
  });

  final ClawRuntime runtime;
  final ClientStore clients;
  final Authenticator auth;
  final TicketOffice tickets;
  final SignInBroker signIns;
  final SetupCodeDesk setupCodes;

  /// OpenClaw devices that wait for the owner's approval.
  late final PairingDesk pairing = PairingDesk(clients, clock: clock);

  final LiveConnections connections;
  final Clock clock;
  final GatewaySettings Function() _settings;

  /// As they are now; they can change while the gateway runs.
  GatewaySettings get settings => _settings();

  /// Name of this phone, for the people at the other end.
  String get deviceName {
    final status = runtime.host.status;
    return status.deviceName.isNotEmpty ? status.deviceName : status.model;
  }
}
