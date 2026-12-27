import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../pairing/gateway_address.dart';
import '../pairing/setup_code.dart';

/// Permissions an operator connection can ask for.
abstract final class OperatorScope {
  /// Everything, including configuration and pairing.
  static const admin = 'operator.admin';
  static const read = 'operator.read';
  static const write = 'operator.write';

  /// Sees and answers approval requests.
  static const approvals = 'operator.approvals';

  /// Sees and answers questions of an agent.
  static const questions = 'operator.questions';
  static const pairing = 'operator.pairing';
  static const talkSecrets = 'operator.talk.secrets';
  static const cron = 'operator.cron';

  /// What a chat client needs. A setup code grants at least these.
  static const chat = [read, write, approvals, questions];

  static const _sessionsRead = 'operator.sessions.read';
  static const _sessionsWrite = 'operator.sessions.write';

  static const _withWrite = {
    read,
    cron,
    'operator.talk',
    _sessionsRead,
    _sessionsWrite,
  };

  /// Whether [granted] covers [scope], by the rules of the gateway: admin
  /// covers all, write covers read, talk, cron and sessions, and read covers
  /// reading sessions.
  static bool covers(Iterable<String> granted, String scope) =>
      granted.contains(scope) ||
      (scope.startsWith('operator.') && granted.contains(admin)) ||
      (_withWrite.contains(scope) && granted.contains(write)) ||
      (scope == _sessionsRead &&
          (granted.contains(read) || granted.contains(_sessionsWrite)));

  static bool coversAll(Iterable<String> granted, Iterable<String> scopes) =>
      scopes.every((s) => covers(granted, s));
}

/// The part a connection plays towards the gateway.
@immutable
sealed class ConnectProfile {
  const ConnectProfile();

  String get role;

  /// Value of `client.mode`.
  String get mode;
  List<String> get scopes;
  int get minProtocol;
  static const maxProtocol = 4;

  /// Members of the connect request that are specific to the role.
  JsonMap declaration();
}

/// A client that reads chats and controls the gateway.
final class OperatorProfile extends ConnectProfile {
  const OperatorProfile({
    this.scopes = OperatorScope.chat,
    this.caps = const ['tool-events', 'approvals'],
  });

  @override
  final List<String> scopes;

  /// Without `approvals` the gateway refuses commands that need approval
  /// instead of asking; without `tool-events` tool calls stay invisible.
  final List<String> caps;

  /// The role on the wire, also part of the key a token is stored under.
  static const roleName = 'operator';

  @override
  String get role => roleName;

  @override
  String get mode => 'ui';

  @override
  int get minProtocol => 4;

  @override
  JsonMap declaration() => {'caps': caps};
}

/// A device that offers its capabilities to agents.
final class NodeProfile extends ConnectProfile {
  const NodeProfile({
    required this.caps,
    required this.commands,
    this.permissions = const {},
  });

  final List<String> caps;
  final List<String> commands;

  /// Which system permissions the user has granted. A change that widens what
  /// the node offers has to be approved on the gateway again.
  final Map<String, bool> permissions;

  /// The role on the wire, also part of the key a token is stored under.
  static const roleName = 'node';

  @override
  String get role => roleName;

  @override
  String get mode => 'node';

  @override
  List<String> get scopes => const [];

  @override
  int get minProtocol => 3;

  @override
  JsonMap declaration() => {
    'caps': caps,
    'commands': commands,
    'permissions': permissions,
  };

  /// Whether the gateway would see no difference to [other].
  bool declaresSameAs(NodeProfile other) =>
      canonicalJson(declaration()) == canonicalJson(other.declaration());
}

/// One gateway and the ways to reach it.
@immutable
final class GatewayTarget {
  /// [id] names the gateway in the token store and must stay the same when its
  /// address changes, or the phone has to be paired again. Throws
  /// [ArgumentError] without an address.
  GatewayTarget({
    required Iterable<GatewayAddress> addresses,
    String? id,
    String? tlsFingerprint,
  }) : this._(List.unmodifiable(addresses), id, tlsFingerprint);

  GatewayTarget._(this.addresses, String? id, this.tlsFingerprint)
    : id = id ?? (addresses.isEmpty ? '' : '${addresses.first}') {
    if (addresses.isEmpty) {
      throw ArgumentError.value(addresses, 'addresses', 'must not be empty');
    }
  }

  /// The gateway of [code]. Unsafe addresses are left out if there are others;
  /// alone they stay, so that the connection can report them.
  factory GatewayTarget.fromSetupCode(SetupCode code, {String? id}) {
    final safe = code.addresses.where((a) => a.isSafe);
    return GatewayTarget(
      id: id,
      addresses: safe.isEmpty ? code.addresses : safe,
      tlsFingerprint: code.tlsFingerprint,
    );
  }

  final String id;

  /// Tried in this order.
  final List<GatewayAddress> addresses;

  /// Lower-case hex SHA-256 of the only certificate to accept.
  final String? tlsFingerprint;

  bool get isLoopback => addresses.every((a) => a.isLoopback);
}
