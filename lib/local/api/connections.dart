import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_gateway/fc_gateway.dart'
    show
        ClientRecord,
        GatewayReach,
        GatewayStatus,
        NodeSummary,
        PairingRequest,
        SignInRequest;

export 'package:fc_gateway/fc_gateway.dart'
    show
        ClientKind,
        ClientRecord,
        DeviceFacts,
        GatewayPort,
        GatewayReach,
        GatewayStatus,
        LocalAddress,
        NodeSummary,
        PairingReason,
        PairingRequest,
        PortStatus,
        SignInRequest;

/// The name of the access key of version 1 in [Connections.clients].
const String oldKeyLabel = 'Version 1';

/// Who can use the agents of this phone from outside: Hermes Desktop, the
/// terminal, OpenClaw apps, other agents.
abstract interface class Connections {
  /// Where this phone listens, and what went wrong with it.
  Live<GatewayStatus> get status;

  Future<void> setReach(GatewayReach reach);

  /// Everybody who has access.
  Live<List<ClientRecord>> get clients;

  /// Ids of [clients] that are connected at this moment.
  Live<Set<String>> get online;

  /// Somebody is signing in, in a browser on another device, and waits.
  Live<List<SignInRequest>> get signIns;

  /// Lets them in if [number] is the one their screen shows. False if it is not;
  /// the sign-in is then over.
  Future<bool> approveSignIn(
    String requestId,
    String number, {
    bool canApprove = true,
    bool canAdminister = false,
  });
  Future<void> denySignIn(String requestId);

  /// OpenClaw apps that ask to be paired.
  Live<List<PairingRequest>> get pairings;

  /// Lets an app in with these powers from its first moment on, or turns it away.
  /// Null for a power leaves it as [PairingRequest] says. A device that only
  /// offers its abilities gets none.
  Future<void> decidePairing(
    String requestId, {
    required bool allow,
    bool? canApprove,
    bool? canAdminister,
  });

  /// Other devices that offer their abilities to the agents of this phone.
  Live<List<NodeSummary>> get helpers;
  Future<void> decideHelper(String requestId, {required bool allow});
  Future<void> removeHelper(String nodeId);

  /// Allows or refuses one of [NodeSummary.sensitive], on all helpers.
  Future<void> allowHelper(
    String nodeId,
    String command, {
    required bool isAllowed,
  });

  /// A key for a program that cannot sign in with a browser. It is shown once.
  Future<AccessKey> createKey(
    String label, {
    bool isForAgent = false,
    bool canApprove = true,
    bool canAdminister = false,
  });

  /// Another key for the same program. The old one stops working.
  Future<AccessKey> renewKey(String clientId);

  /// A code to scan or paste in an OpenClaw app. Works once, for ten minutes.
  Future<SetupCodeView> createSetupCode();

  Future<void> rename(String clientId, String name);
  Future<void> setPowers(
    String clientId, {
    required bool canApprove,
    required bool canAdminister,
  });

  /// Ends the access at once.
  Future<void> revoke(String clientId);
}

final class AccessKey {
  const AccessKey({required this.client, required this.key});

  final ClientRecord client;

  /// Secret.
  final String key;
}

final class SetupCodeView {
  const SetupCodeView({
    required this.text,
    required this.expiresAt,
    required this.used,
  });

  /// Secret while it works.
  final String text;
  final DateTime expiresAt;

  /// Completes when a device has used it.
  final Future<ClientRecord> used;
}
