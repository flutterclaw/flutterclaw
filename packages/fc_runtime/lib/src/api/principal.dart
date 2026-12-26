import 'package:meta/meta.dart';

/// Where a request comes from, which decides what the agent may do for it.
enum Surface {
  /// The FlutterClaw app on this phone.
  app,

  /// A Hermes or OpenClaw client that signed in to this phone.
  client,

  /// Another agent, over the API server or `hermes peer`.
  peer,

  /// A one-to-one conversation on a messaging channel, with an allowed sender.
  directMessage,

  /// A group conversation. Anyone in it can write, so it gets the least.
  group,

  /// A scheduled job. Nobody is there to approve anything.
  scheduled,

  /// A subagent working for another turn.
  subagent,
}

/// Who asks the runtime to do something.
///
/// Its [id] scopes idempotency keys: two clients may use the same request id
/// without colliding, and a retry by the same client is recognised.
@immutable
final class Principal {
  const Principal({
    required this.id,
    required this.surface,
    this.label = '',
    this.canApprove = false,
    this.canAdminister = false,
  });

  /// The person holding this phone.
  static const Principal owner = Principal(
    id: 'owner',
    surface: Surface.app,
    label: 'FlutterClaw',
    canApprove: true,
    canAdminister: true,
  );

  /// The runtime itself: cron, recovery, housekeeping.
  static const Principal system = Principal(
    id: 'system',
    surface: Surface.scheduled,
  );

  final String id;
  final Surface surface;

  /// Name to show to the user, such as "Hermes Desktop on Studio".
  final String label;

  /// Whether it may answer approval requests.
  final bool canApprove;

  /// Whether it may change agents, providers, channels and permissions.
  final bool canAdminister;

  bool get isOwner => id == owner.id;
}
