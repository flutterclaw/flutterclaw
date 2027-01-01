import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../api/tool.dart';
import '../tools/pipeline/loop_guard.dart' show toolsThatMayFail;

/// Notices when a turn only turns in circles, so that it can be allowed many
/// steps and still ends soon when they lead nowhere.
///
/// The tools themselves warn the model earlier, and refuse a call that is made
/// again and again. This is for a model that goes on in spite of that.
final class ProgressWatch {
  /// Rounds of calls in a row that brought nothing new.
  static const int patience = 8;

  /// Different calls of [toolsThatMayFail] that may fail in a row before they
  /// count as nothing new.
  static const int maxNewFailures = 20;

  final Set<String> _seen = {};
  int _idleRounds = 0;
  int _newFailures = 0;

  bool get isStuck => _idleRounds >= patience;

  /// Counts one round. Each of [calls] is new when it succeeded with a result
  /// that the same call has not had before in this turn, or when it is one of
  /// [toolsThatMayFail] with arguments that have not failed before.
  void round(
    Iterable<({String tool, JsonMap arguments, ToolResult result})> calls,
  ) {
    var isNew = false;
    var isWaiting = false;
    for (final (:tool, :arguments, :result) in calls) {
      if (result.wasExecuted &&
          !result.isError &&
          _seen.add(_keyOf(tool, arguments, result))) {
        isNew = true;
        _newFailures = 0;
      } else if (_isNewFailure(tool, arguments, result)) {
        isNew = true;
      }
      isWaiting |= _isWaiting(tool, arguments);
    }
    if (isNew) {
      _idleRounds = 0;
    } else if (!isWaiting) {
      _idleRounds++;
    }
  }

  bool _isNewFailure(String tool, JsonMap arguments, ToolResult result) {
    if (!result.wasExecuted ||
        !result.isError ||
        !toolsThatMayFail.contains(tool) ||
        _newFailures >= maxNewFailures ||
        !_seen.add('$tool\n${canonicalJson(arguments)}')) {
      return false;
    }
    _newFailures++;
    return true;
  }

  /// Whoever waits for something asks the same question until it is there.
  static bool _isWaiting(String tool, JsonMap arguments) => switch (tool) {
    'process' || 'clarify' => true,
    'screen' => const {'look', 'wait'}.contains(arguments['action']),
    _ => false,
  };

  static String _keyOf(String tool, JsonMap arguments, ToolResult result) =>
      sha256
          .convert(
            utf8.encode(
              [
                tool,
                canonicalJson(arguments),
                result.text,
                for (final part in result.media) part.blob.sha256,
              ].join('\n'),
            ),
          )
          .toString();
}
