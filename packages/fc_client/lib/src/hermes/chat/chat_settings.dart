import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat_handle.dart';
import '../../api/models.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import 'chat_choices.dart';
import 'hermes_chat.dart';

/// The model of a chat and what it has to read.
final class ChatSettings {
  ChatSettings(this._chat);

  final HermesChat _chat;

  /// The model that the user was asked about, and what to send if they agree.
  ({ModelOption model, Object? consent})? _asked;

  SessionChanges get _changes => _chat.around.line.gateway.sessions.changes;
  String get _id => _chat.ref.chatId;

  /// Throws a [Trouble] with a question if the user has to agree first.
  Future<void> setModel(ModelOption model) async {
    final asked = _asked;
    _asked = null;
    final isSame =
        asked?.model.id == model.id && asked?.model.provider == model.provider;
    if (_chat.ref.isUnborn) {
      final question = model.question;
      if (question != null && !(isSame && asked?.model.question == question)) {
        _asked = (model: model, consent: null);
        throw ChatChoices.askFirst(question);
      }
      _chat.around.choices.setModel(
        _id,
        model.id,
        provider: model.provider,
        agreed: question,
      );
      return _chat.view.show();
    }
    final change = await _chat.now(
      () => _changes.setModel(
        _id,
        model: model.id,
        provider: model.provider,
        confirmToken: isSame ? asked?.consent : null,
      ),
    );
    if (change.confirmation case final question?) {
      _asked = (model: model, consent: change.confirmToken);
      throw ChatChoices.askFirst(question);
    }
  }

  /// See [ChatHandle.keepModel].
  void keepModel() => _asked = null;

  Future<void> setEffort(String effort) async {
    if (_chat.ref.isUnborn) {
      _chat.around.choices.setEffort(_id, effort);
      return _chat.view.show();
    }
    await _chat.now(() => _changes.setReasoning(_id, effort));
  }

  /// [focus] says what the summary must keep.
  Future<void> compact({String? focus}) async {
    if (_chat.ref.isUnborn) return;
    final change = await _chat.now(
      () => _chat.onNewest(() => _changes.compress(_id, focus: focus)),
    );
    // Nothing else in the chat would tell that it was tried.
    final told = switch (change.status) {
      'noop' =>
        change.raw.object('summary')?.text('headline') ??
            'There is nothing to summarize yet.',
      // It was asked for with `/compress --preview`.
      'preview' => change.raw.list('lines').whereType<String>().join('\n'),
      _ => null,
    };
    if (told != null) _chat.tell(NoticeKind.message, told);
  }
}
