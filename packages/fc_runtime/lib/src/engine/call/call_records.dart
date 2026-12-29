import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../../api/session.dart';
import '../../kernel/kernel.dart';
import '../accounting.dart';
import '../turn.dart';

final Logger _log = Logger('fc.engine.call');

/// What a call leaves behind in its session, besides what its turns store.
///
/// A record that fails is reported and never ends the call: people are talking.
final class CallRecords {
  const CallRecords(this._kernel);

  final Kernel _kernel;

  /// The words of a question, or that there were some: a turn can begin before
  /// they are understood.
  String questionOf(String heard) {
    final words = heard.trim();
    return words.isEmpty ? _kernel.say('(Spoken)') : words;
  }

  /// Stores what the call has used. The tokens say what it cost, not how long
  /// the conversation is, which the model does not get as a whole.
  void book(String sessionId, ModelRef model, LlmUsage usage, double? costUsd) {
    if (usage.total == 0) return;
    _guarded(
      'The usage of a call could not be stored',
      () => _kernel.store.transaction(
        () => bookUsage(
          _kernel,
          sessionId: sessionId,
          model: model,
          usage: usage,
          costUsd: costUsd,
        ),
      ),
    );
  }

  /// Writes the question of [turn] as it is understood by now.
  void revise(Turn turn, String heard) => _guarded(
    'Late words could not be stored',
    () {
      final id = turn.userMessageId;
      final row = _kernel.store.messages
          .ofTurn(turn.sessionId, turn.turnId)
          .where((row) => row.message.id == id)
          .firstOrNull;
      final words = questionOf(heard);
      if (row == null || row.message.text == words) return;
      final before = row.message.text;
      // The words stand at the end, after the facts of the moment.
      if (!row.modelText.endsWith(before)) return;
      final facts = row.modelText.substring(
        0,
        row.modelText.length - before.length,
      );
      _kernel.store.messages.setText(id, text: words, apiText: '$facts$words');
      turn.feed.messageRevised(id);
    },
  );

  /// The stored results of [calls].
  List<ToolResultPart> resultsOf(Turn turn, Set<String> calls) => [
    for (final row in _kernel.store.messages.ofTurn(
      turn.sessionId,
      turn.turnId,
    ))
      if (row.message.toolCallId case final id?
          when row.message.role == 'tool' && calls.contains(id))
        ToolResultPart(
          callId: id,
          toolName: row.message.toolName ?? '',
          isError: row.message.isError,
          parts: [TextPart(row.modelText)],
        ),
  ];

  /// Keeps what was said and never answered.
  void keep(String sessionId, String heard) {
    final words = heard.trim();
    if (words.isEmpty) return;
    unawaited(
      _kernel.sessions
          .append(sessionId, [
            MessageRecord(
              id: 0,
              sessionId: sessionId,
              role: 'user',
              at: _kernel.now,
              text: words,
            ),
          ])
          .then<void>((_) {})
          .onError<Object>(
            (error, stack) => _log.warning(
              'The last words of a call are not stored',
              error,
              stack,
            ),
          ),
    );
  }

  static void _guarded(String problem, void Function() body) {
    try {
      body();
    } on Object catch (error, stack) {
      _log.warning(problem, error, stack);
    }
  }
}
