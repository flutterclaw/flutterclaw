import '../../api/principal.dart';
import '../../kernel/kernel.dart';

/// Where a request really comes from.
final class Origin {
  const Origin(
    this.surface, {
    required this.isOwner,
    this.isOwnerInGroup = false,
    this.sessionId,
  });

  /// Never [Surface.subagent] unless the parent is unknown.
  final Surface surface;

  /// The session of the turn that started it all.
  final String? sessionId;

  /// Whether it is the owner who asks, by whatever way. Settings that loosen
  /// the policy only apply to the owner's own requests.
  final bool isOwner;

  /// Whether the owner asks in a group, which has the rules of their direct
  /// chat. Text of strangers is always behind it.
  final bool isOwnerInGroup;
}

/// Finds the turn behind a subagent, which has the limits of that turn.
Origin originOf(Kernel kernel, Principal by, String? sessionId) {
  var principal = by;
  var session = sessionId;
  // Subagents start others, a few levels deep. The limit only guards against a
  // damaged database.
  for (var step = 0; step < 8; step++) {
    if (principal.surface != Surface.subagent) {
      return Origin(
        principal.rulesOf,
        sessionId: session,
        isOwnerInGroup: principal.isOwnerInGroup,
        isOwner: switch (principal.surface) {
          Surface.app => true,
          Surface.group => principal.isOwnerInGroup,
          Surface.client || Surface.directMessage => principal.canApprove,
          _ => false,
        },
      );
    }
    // A tool list is asked for without a session, but a subagent names its own.
    final own = session ?? principal.subagentSessionId;
    final row = own == null ? null : kernel.store.subagents.ofSession(own);
    if (row == null) break;
    principal = row.parentPrincipal;
    session = row.parentSessionId;
  }
  return const Origin(Surface.subagent, isOwner: false);
}

/// The name that stands for every toolset, as in Hermes. Next to it the others
/// only say what a routine may use unasked, and take nothing away.
const String everyToolset = 'all';

/// The toolsets the session [sessionId] was created with, or null when it has
/// those of its agent. Naming them allows them too, since the user did it.
Set<String>? toolsetsOf(Kernel kernel, String? sessionId) {
  if (sessionId == null || kernel.store.sessions.find(sessionId) == null) {
    return null;
  }
  final named = kernel.store.sessions.frame(sessionId).options['toolsets'];
  return named is List<Object?> ? {for (final id in named) '$id'} : null;
}
