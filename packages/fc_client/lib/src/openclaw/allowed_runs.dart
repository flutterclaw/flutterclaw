import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/ask_bounds.dart';

/// Commands for this phone that its user has just allowed on a card of the
/// gateway, so that the phone does not ask the same person again.
///
/// The gateway only says that somebody has allowed a command. What counts is
/// what stood on the card that was answered here: the very same command in the
/// same folder on this phone, once and soon.
final class AllowedRuns {
  AllowedRuns(this._clock);

  static const Duration _soon = Duration(minutes: 2);

  /// Variables the gateway adds about the chat. No program but its own reads
  /// them. Any other could change what a command does, and no card shows them.
  static const Set<String> _harmless = {
    'OPENCLAW_CHANNEL_CONTEXT',
    'OPENCLAW_SUBAGENT_EXEC',
  };

  final Clock _clock;
  final Map<String, ({ApprovalRequest request, DateTime at})> _allowed = {};

  /// The user says yes to [request] at this moment.
  void add(ApprovalRequest request) {
    final now = _clock.now();
    _allowed.removeWhere((_, entry) => now.difference(entry.at) > _soon);
    if (request.kind == ApprovalKind.exec && request.host == 'node') {
      _allowed[request.id] = (request: request, at: now);
    }
  }

  /// The gateway did not take the answer.
  void remove(String id) => _allowed.remove(id);

  /// Whether the user has allowed [run] on the phone [deviceId]. True once.
  bool take(RunRequest run, {required String deviceId}) {
    final entry = _allowed.remove(run.runId);
    if (entry == null) return false;
    final request = entry.request;
    return run.isApproved &&
        _clock.now().difference(entry.at) <= _soon &&
        request.nodeId == deviceId &&
        request.command == run.text &&
        request.cwd == run.cwd &&
        run.environment.keys.every(_harmless.contains) &&
        // Both were on the card from the first to the last character.
        boundedText(run.text) == run.text &&
        boundedName(run.cwd) == run.cwd;
  }
}
