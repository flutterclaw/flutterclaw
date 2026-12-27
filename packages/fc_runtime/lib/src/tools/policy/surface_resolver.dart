import '../../api/principal.dart';
import '../../kernel/kernel.dart';

/// Where a request really comes from.
final class Origin {
  const Origin(this.surface, {required this.isOwner, this.sessionId});

  /// Never [Surface.subagent] unless the parent is unknown.
  final Surface surface;

  /// The session of the turn that started it all.
  final String? sessionId;

  /// Whether it is the owner who asks, by whatever way. Settings that loosen
  /// the policy only apply to the owner's own requests.
  final bool isOwner;
}

/// Finds the turn behind a subagent, which has the limits of that turn.
Origin originOf(Kernel kernel, Principal by, String? sessionId) {
  var principal = by;
  var session = sessionId;
  // Subagents cannot start others, so the parent is one step away. The limit
  // only guards against a damaged database.
  for (var step = 0; step < 4; step++) {
    if (principal.surface != Surface.subagent) {
      return Origin(
        principal.surface,
        sessionId: session,
        isOwner: switch (principal.surface) {
          Surface.app => true,
          Surface.client || Surface.directMessage => principal.canApprove,
          _ => false,
        },
      );
    }
    final own = session ?? _sessionIn(principal.id);
    final row = own == null ? null : kernel.store.subagents.ofSession(own);
    if (row == null) break;
    principal = row.parentPrincipal;
    session = row.parentSessionId;
  }
  return const Origin(Surface.subagent, isOwner: false);
}

/// A tool list is asked for without a session, but the id of a subagent names
/// it.
String? _sessionIn(String principalId) {
  const prefix = 'subagent:';
  return principalId.startsWith(prefix)
      ? principalId.substring(prefix.length)
      : null;
}

/// The toolsets the session [sessionId] was created with, or null when it has
/// those of its agent. Naming them allows them too, since the user did it.
Set<String>? toolsetsOf(Kernel kernel, String? sessionId) {
  if (sessionId == null || kernel.store.sessions.find(sessionId) == null) {
    return null;
  }
  final named = kernel.store.sessions.frame(sessionId).options['toolsets'];
  return named is List<Object?> ? {for (final id in named) '$id'} : null;
}
