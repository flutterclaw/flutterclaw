import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/trouble.dart';
import '../../ports/memory.dart';

/// A model and an effort for a chat that the machine does not know yet.
///
/// The machine can want the user to agree to a model first. It hands out a
/// `consent` with its `question`, and takes the model when that comes back.
typedef ChatChoice = ({
  String? model,
  String? provider,
  String? effort,
  String? question,
  Object? consent,
});

/// What was chosen for chats before their first message, by their temporary
/// ids. It is kept on disk like that message, and applied before it is handed
/// over.
final class ChatChoices {
  ChatChoices(this._memory, this._machineId);

  static const String _fact = 'chat_choices';

  final ClientMemory _memory;
  final String _machineId;

  late final Map<String, ChatChoice> _all = {
    for (final MapEntry(:key, :value)
        in (_memory.fact(_machineId, _fact) ?? const {}).entries)
      if (asJsonMap(value) case final choice?)
        key: (
          model: choice.text('model'),
          provider: choice.text('provider'),
          effort: choice.text('effort'),
          question: choice.str('question'),
          consent: choice['consent'],
        ),
  };

  Iterable<String> get chats => _all.keys;

  ChatChoice? of(String chatId) => _all[chatId];

  void setModel(String chatId, String model, {String? provider}) =>
      _set(chatId, (
        model: model,
        provider: provider,
        effort: _all[chatId]?.effort,
        question: null,
        consent: null,
      ));

  void setEffort(String chatId, String effort) {
    final known = _all[chatId];
    _set(chatId, (
      model: known?.model,
      provider: known?.provider,
      effort: effort,
      question: known?.question,
      consent: known?.consent,
    ));
  }

  void forget(String chatId) {
    if (_all.remove(chatId) != null) _save();
  }

  /// Applies the choice for the chat [temporary] to the session [sessionId],
  /// which it has become. Throws a [Trouble] with a question if the user has to
  /// agree first, and every time until they do: [agreedTo] is the question they
  /// said yes to.
  Future<void> apply(
    String temporary,
    SessionChanges changes,
    String sessionId, {
    String? agreedTo,
  }) async {
    final choice = _all[temporary];
    if (choice == null) return;
    final (:model, :provider, :effort, :question, :consent) = choice;
    try {
      if (model != null) {
        final change = await changes.setModel(
          sessionId,
          model: model,
          provider: provider,
          confirmToken: question != null && question == agreedTo
              ? consent
              : null,
        );
        if (change.confirmation case final asked?) {
          _set(temporary, (
            model: model,
            provider: provider,
            effort: effort,
            question: asked,
            consent: change.confirmToken,
          ));
          throw askFirst(asked);
        }
      }
      if (effort != null) await changes.setReasoning(sessionId, effort);
      forget(temporary);
    } on RpcError {
      // It would be refused the next time as well.
      forget(temporary);
      rethrow;
    }
  }

  static Trouble askFirst(String question) => Trouble(
    TroubleKind.refusedByMachine,
    detail: question,
    question: question,
  );

  void _set(String chatId, ChatChoice choice) {
    _all[chatId] = choice;
    _save();
  }

  void _save() => _memory.setFact(_machineId, _fact, {
    for (final MapEntry(
          :key,
          value: (:model, :provider, :effort, :question, :consent),
        )
        in _all.entries)
      key: {
        'model': ?model,
        'provider': ?provider,
        'effort': ?effort,
        'question': ?question,
        'consent': ?consent,
      },
  });
}
