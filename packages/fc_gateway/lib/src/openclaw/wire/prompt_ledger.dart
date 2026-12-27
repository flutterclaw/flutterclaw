import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/prompts.dart';

/// How a prompt ended, for clients that ask for it afterwards.
typedef SettledPrompt = ({
  OpenPrompt prompt,
  PromptSettledBy by,
  ApprovalChoice? choice,
  String? answeredBy,
  JsonMap? answers,
  bool isCancelled,
  DateTime at,
});

/// Remembers which run raised a prompt, and prompts that were just settled.
///
/// Several clients show the same prompt. The one that comes second has to see
/// that it is settled, not that it never existed.
final class PromptLedger {
  static const int _max = 100;

  final Map<String, PromptPlace> _places = {};
  final Map<String, SettledPrompt> _settled = {};
  final Map<String, JsonMap?> _answers = {};

  void opened(String promptId, PromptPlace place) =>
      _put(_places, promptId, place);

  PromptPlace? placeOf(String promptId) => _places[promptId];

  /// Notes what a client is about to answer a question with, null for "I would
  /// rather not": the runtime does not repeat it.
  void answering(String promptId, JsonMap? answers) =>
      _put(_answers, promptId, answers);

  /// The answer was not taken.
  void forgetAnswer(String promptId) => _answers.remove(promptId);

  SettledPrompt settled(PromptSettled event) {
    final id = event.prompt.id;
    final isCancelled = _answers.containsKey(id) && _answers[id] == null;
    final record = (
      prompt: event.prompt,
      by: event.by,
      choice: event.choice,
      answeredBy: event.answeredBy,
      answers: _answers.remove(id),
      isCancelled: isCancelled,
      at: event.at,
    );
    _put(_settled, id, record);
    return record;
  }

  SettledPrompt? find(String promptId) => _settled[promptId];

  static void _put<T>(Map<String, T> map, String key, T value) {
    map[key] = value;
    if (map.length > _max) map.remove(map.keys.first);
  }
}
