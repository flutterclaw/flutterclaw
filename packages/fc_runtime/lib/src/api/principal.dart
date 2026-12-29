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

  /// A group conversation. Anyone in it can write, so it gets the least, unless
  /// the message is from the owner's own account: [Principal.isOwnerInGroup].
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
    this.isOnThisPhone = false,
    this.isOwnerInGroup = false,
  });

  /// A subagent, named by the session it works in.
  Principal.subagent(String sessionId)
    : this(
        id: '$_subagentPrefix$sessionId',
        surface: Surface.subagent,
        label: 'Subagent',
      );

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

  static const String _subagentPrefix = 'subagent:';

  final String id;
  final Surface surface;

  /// Name to show to the user, such as "Hermes Desktop on Studio".
  final String label;

  /// Whether it may answer approval requests.
  final bool canApprove;

  /// Whether it may change agents, providers, channels and permissions.
  final bool canAdminister;

  /// Whether it is another program on this phone, such as a page in the
  /// browser. An agent that operates the screen could use it as well.
  final bool isOnThisPhone;

  /// Whether the messenger says that a message in a group came from an account
  /// of the owner. The agent may then do what it may in their direct chat. It
  /// comes with no right to answer anything, because others read along.
  final bool isOwnerInGroup;

  /// The surface whose rules hold for what this principal asks for.
  Surface get rulesOf => isOwnerInGroup ? Surface.directMessage : surface;

  /// The session a subagent works in; null for everybody else.
  String? get subagentSessionId =>
      surface == Surface.subagent && id.startsWith(_subagentPrefix)
      ? id.substring(_subagentPrefix.length)
      : null;

  bool get isOwner => id == owner.id;
}
