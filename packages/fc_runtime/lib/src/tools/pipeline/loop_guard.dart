import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';

/// Tools whose failures are a normal part of the work: a red test run, a dead
/// link, a page that is blocked. Calls of them that differ may fail one after the
/// other, because the next one can be what repairs it.
const Set<String> toolsThatMayFail = {
  'terminal',
  'web_extract',
  'http_request',
  'browser_navigate',
};

/// Notices when a model repeats itself without getting anywhere.
///
/// Counts are per turn: a new prompt is a reason to look again. They also start
/// over when a call changed something, because then the same question can have
/// another answer.
final class LoopGuard {
  static const int warnAt = 2;
  static const int refuseAt = 5;
  static const int warnAtFailures = 3;
  static const int stopAtFailures = 8;
  static const int _maxCycle = 4;
  static const int _laps = 3;

  /// Expensive tools and how often one turn may use them.
  static const Map<String, int> _limits = {
    'web_search': 50,
    'delegate_task': 50,
  };

  String? _turnId;
  final Map<String, ({String result, int count})> _repeats = {};
  final Map<String, int> _failures = {};
  final Map<String, int> _uses = {};
  final List<String> _history = [];

  /// Why [call] must not run again, or null. [isUnattended] is true when no
  /// person will notice a model that keeps failing.
  String? refusal(
    String tool,
    JsonMap arguments, {
    required String? turnId,
    required bool isUnattended,
  }) {
    _enter(turnId);
    if (_isExempt(tool, arguments)) return null;
    final call = _keyOf(tool, arguments);
    final repeats = _repeats[call]?.count ?? 0;
    if (repeats >= refuseAt - 1) {
      return 'You made this exact call $repeats times and got the same result '
          'every time, so it was not run again. Use what you have, change the '
          'arguments, or try another way.';
    }
    if (_uses[tool] case final uses? when uses >= (_limits[tool] ?? uses + 1)) {
      return 'The limit of ${_limits[tool]} $tool calls per turn is reached. '
          'Work with the results you have.';
    }
    if (isUnattended &&
        !toolsThatMayFail.contains(tool) &&
        (_failures[tool] ?? 0) >= stopAtFailures) {
      return '$tool failed ${_failures[tool]} times in a row, so it is not '
          'available for the rest of this turn. Report the problem instead.';
    }
    final cycle = _cycleBefore(call);
    if (cycle != null) {
      return 'You are repeating the same $cycle calls in a circle and nothing '
          'changes, so this call was not run. Step back and try another way, or '
          'tell the user what blocks you.';
    }
    return null;
  }

  /// Records a call that ran. Returns the text to add for the model, and
  /// whether the result is a repetition it has already read.
  ({String? note, bool isRepetition}) record(
    String tool,
    JsonMap arguments,
    ToolResult result, {
    required ToolRisk risk,
    required String? turnId,
  }) {
    _enter(turnId);
    _uses[tool] = (_uses[tool] ?? 0) + 1;
    if (_isExempt(tool, arguments)) return (note: null, isRepetition: false);
    final call = _keyOf(tool, arguments);
    final digest = sha256
        .convert(utf8.encode('${result.isError}\n${result.text}'))
        .toString();
    final previous = _repeats[call];
    if (!result.isError &&
        risk != ToolRisk.read &&
        risk != ToolRisk.readPrivate) {
      _repeats.clear();
      _history.clear();
    }
    final count = previous?.result == digest ? previous!.count + 1 : 1;
    _repeats[call] = (result: digest, count: count);
    _history.add('$call\n$digest');
    if (_history.length > _maxCycle * _laps) _history.removeAt(0);
    final failures = result.isError ? (_failures[tool] ?? 0) + 1 : 0;
    _failures[tool] = failures;

    if (count >= warnAt) {
      return (
        note:
            'This is the same result as before ($count times now). Do not '
            'repeat this call; it will be refused.',
        isRepetition: true,
      );
    }
    if (failures >= warnAtFailures) {
      return (
        note:
            '$tool has failed $failures times in a row. Read the errors again '
            'and change your approach.',
        isRepetition: false,
      );
    }
    return (note: null, isRepetition: false);
  }

  /// For when the model cannot read earlier results any more. Asking for one of
  /// them again is no repetition then. Failures and limits still count.
  void forgetResults() {
    _repeats.clear();
    _history.clear();
  }

  /// Waiting for a process or for the screen means asking the same thing again.
  static bool _isExempt(String tool, JsonMap arguments) => switch (tool) {
    'process' || 'clarify' => true,
    'screen' => const {'look', 'wait'}.contains(arguments['action']),
    _ => false,
  };

  void _enter(String? turnId) {
    if (turnId == _turnId) return;
    _turnId = turnId;
    _repeats.clear();
    _failures.clear();
    _uses.clear();
    _history.clear();
  }

  /// Length of the cycle that [call] would continue, when it has already been
  /// completed [_laps] times with the same results.
  int? _cycleBefore(String call) {
    for (var length = 2; length <= _maxCycle; length++) {
      final needed = length * _laps;
      if (_history.length < needed) continue;
      final tail = _history.sublist(_history.length - needed);
      if (tail.toSet().length < 2) continue;
      var repeats = tail.first.startsWith('$call\n');
      for (var i = length; repeats && i < needed; i++) {
        repeats = tail[i] == tail[i - length];
      }
      if (repeats) return length;
    }
    return null;
  }

  static String _keyOf(String tool, JsonMap arguments) =>
      '$tool ${sha256.convert(utf8.encode(canonicalJson(arguments)))}';
}
