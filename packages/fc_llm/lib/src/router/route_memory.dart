import 'dart:collection';

import '../model/request.dart';
import '../provider/provider.dart';

/// What was learned about routes and conversations while the app runs, so a
/// refused request is not repeated on every turn.
final class RouteMemory {
  static const int _limit = 64;

  /// How long a model is not offered tools again. Somebody may have started the
  /// server anew since, this time with what it needs for them.
  static const Duration _withoutTools = Duration(hours: 1);

  final LinkedHashMap<(String, String, String), int> _replayFrom =
      LinkedHashMap();
  final LinkedHashSet<(String, String)> _otherLimitField = LinkedHashSet();
  final LinkedHashSet<(String, String, ReasoningEffort?)> _reasoning =
      LinkedHashSet();
  final LinkedHashMap<(String, String), DateTime> _toolsRefused =
      LinkedHashMap();
  final LinkedHashSet<(String, String)> _thoughtsRefused = LinkedHashSet();
  final LinkedHashSet<(String, String, String)> _overChat = LinkedHashSet();

  /// How long the credit of an account is taken to be as low as it was. The
  /// calls of one turn follow each other faster, and the user may have paid
  /// since.
  static const Duration _littleCredit = Duration(minutes: 10);

  final LinkedHashMap<
    (String, String, String, String),
    ({int tokens, DateTime since})
  >
  _answers = LinkedHashMap();

  static (String, String, String, String) _answerKey(
    Credential credential,
    String model,
  ) => (credential.providerId, credential.host, credential.id, model);

  /// The longest answer of [model] that the credit of [credential] covers, as
  /// far as its provider has said.
  int? longestAnswer(Credential? credential, String model, DateTime now) {
    if (credential == null) return null;
    final known = _answers[_answerKey(credential, model)];
    return known == null || now.difference(known.since) >= _littleCredit
        ? null
        : known.tokens;
  }

  void shortenAnswers(
    Credential credential,
    String model,
    int tokens,
    DateTime now,
  ) {
    final key = _answerKey(credential, model);
    _answers.remove(key);
    _answers[key] = (tokens: tokens, since: now);
    if (_answers.length > _limit) _answers.remove(_answers.keys.first);
  }

  /// Whether [credential] may use chat completions and not the Responses API.
  bool needsChat(Credential? credential) =>
      credential != null && _overChat.contains(_keyOf(credential));

  void useChat(Credential credential) {
    _overChat.add(_keyOf(credential));
    if (_overChat.length > _limit) _overChat.remove(_overChat.first);
  }

  /// Its permissions may have been changed.
  void forgetChat(Credential credential) =>
      _overChat.remove(_keyOf(credential));

  void forgetKeysOf(String providerId) {
    _overChat.removeWhere((key) => key.$1 == providerId);
    _answers.removeWhere((key, _) => key.$1 == providerId);
  }

  static (String, String, String) _keyOf(Credential credential) =>
      (credential.providerId, credential.host, credential.id);

  /// First of [length] messages whose provider state may still be sent.
  ///
  /// A conversation that has become shorter was summarized since: the places
  /// have moved, and most of the refused state is gone.
  int replayFrom(String host, String model, String? session, int length) {
    final key = (host, model, session ?? '');
    final from = _replayFrom[key] ?? 0;
    if (from <= length) return from;
    _replayFrom.remove(key);
    return 0;
  }

  /// The state of the first [count] messages was refused.
  void dropReplay(String host, String model, String? session, int count) {
    _replayFrom.remove((host, model, session ?? ''));
    _replayFrom[(host, model, session ?? '')] = count;
    if (_replayFrom.length > _limit) _replayFrom.remove(_replayFrom.keys.first);
  }

  bool leavesReasoningAlone(
    String host,
    String model,
    ReasoningEffort? effort,
  ) => _reasoning.contains((host, model, effort));

  void leaveReasoningAlone(String host, String model, ReasoningEffort? effort) {
    _reasoning.add((host, model, effort));
    if (_reasoning.length > _limit) _reasoning.remove(_reasoning.first);
  }

  bool usesOtherLimitField(String host, String model) =>
      _otherLimitField.contains((host, model));

  /// The field that was sent last is not known there.
  void swapLimitField(String host, String model) {
    if (_otherLimitField.remove((host, model))) return;
    _otherLimitField.add((host, model));
    if (_otherLimitField.length > _limit) {
      _otherLimitField.remove(_otherLimitField.first);
    }
  }

  bool leavesThoughtsOut(String host, String model) =>
      _thoughtsRefused.contains((host, model));

  void leaveThoughtsOut(String host, String model) {
    _thoughtsRefused.add((host, model));
    if (_thoughtsRefused.length > _limit) {
      _thoughtsRefused.remove(_thoughtsRefused.first);
    }
  }

  bool leavesToolsOut(String host, String model, DateTime now) =>
      switch (_toolsRefused[(host, model)]) {
        final since? => now.difference(since) < _withoutTools,
        null => false,
      };

  void leaveToolsOut(String host, String model, DateTime now) {
    _toolsRefused.remove((host, model));
    _toolsRefused[(host, model)] = now;
    if (_toolsRefused.length > _limit) {
      _toolsRefused.remove(_toolsRefused.keys.first);
    }
  }
}
