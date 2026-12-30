import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import 'session_state.dart';
import 'surface_resolver.dart';

/// Whether somebody the user did not choose can be behind what the agent does,
/// because it has read what they wrote.
final class StrangerText {
  const StrangerText(this._kernel, this._states);

  final Kernel _kernel;
  final ToolSessionStates _states;

  /// Whether text of a stranger can be behind this call: from a group, from
  /// this turn, from a subagent, whose report may repeat what it read, or from
  /// a conversation that this subagent works for.
  bool isBehind(ToolContext context, Origin origin) =>
      // Anybody can write in a group.
      origin.surface == Surface.group ||
      origin.isOwnerInGroup ||
      _states.isUntrusted(context.sessionId, context.turnId) ||
      isSecondHand(context, origin) ||
      _isNextTo(context, origin);

  /// Whether text of a stranger is in what the model sees at all, also from an
  /// earlier turn or from what earlier runs of this routine have told.
  bool isSeen(ToolContext context) => switch (context.sessionId) {
    final id? =>
      _states.sawUntrustedText(id) || showsSecondHandText(_kernel, id),
    null => false,
  };

  /// Whether what others wrote is in this conversation, in the one it works
  /// for, or in one of its subagents. What the people in a group write
  /// themselves does not count, and neither does what earlier runs have told: a
  /// routine could not open the addresses in its own files any more. For the
  /// sites in it there is [isSecondHand].
  bool wasRead(ToolContext context, Origin origin) =>
      switch (context.sessionId) {
        final id? => _states.sawUntrustedText(id) || _isNextTo(context, origin),
        null => false,
      };

  /// Whether earlier runs of the routine have told something that can have the
  /// words of a stranger in it.
  bool isSecondHand(ToolContext context, Origin origin) => {
    ?context.sessionId,
    ?origin.sessionId,
  }.any((id) => showsSecondHandText(_kernel, id));

  bool _isNextTo(ToolContext context, Origin origin) {
    final sessionId = context.sessionId;
    if (sessionId == null) return false;
    final subagents = _kernel.store.subagents;
    return {
      ?origin.sessionId,
      for (final row in subagents.chainOf(sessionId)) row.parentSessionId,
      for (final row in subagents.below(sessionId)) row.sessionId,
    }.any((id) => id != sessionId && _states.sawUntrustedText(id));
  }
}
