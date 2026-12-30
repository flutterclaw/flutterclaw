import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'whatsapp_ids.dart';

/// Which people and groups exist for the agent.
///
/// Everybody the owner knows writes to their own number. Of those they have not
/// added nothing may pass from here on, in neither direction: the rest of the
/// app would answer, store or show it. What the owner has decided is asked for
/// each message anew, so somebody they add now is there at once.
///
/// A number of the agent hands everything over, and the core decides.
final class WhatsAppGate {
  WhatsAppGate(this._mode, this._standingOf);

  static const int _maxPeople = 200;

  final WhatsAppMode _mode;
  final Standing Function(ChatRef chat, SenderRef? sender) _standingOf;

  /// Those who came in, by their chat: the settings may know them by another of
  /// their ids than the one that an answer goes to.
  final Map<String, SenderRef> _people = {};

  /// Whether the owner writes to people with this number themselves.
  bool get isOwnersNumber => _mode == WhatsAppMode.self;

  /// Whether what [sender] wrote in [chat] is any business of the agent.
  bool letsIn(ChatRef chat, SenderRef sender) {
    if (!isOwnersNumber) return true;
    if (_standingOf(chat, sender) == Standing.ignored) return false;
    if (chat.kind == ChatKind.direct) {
      _people.remove(chat.id);
      if (_people.length >= _maxPeople) _people.remove(_people.keys.first);
      _people[chat.id] = sender;
    }
    return true;
  }

  /// Whether the agent answers in [chat], which is not the one of the owner with
  /// themselves.
  bool answersIn(WaChatId chat) {
    if (!isOwnersNumber) return true;
    final standing = chat.isGroup
        ? _standingOf(ChatRef(id: chat.value, kind: ChatKind.group), null)
        : _standingOf(
            ChatRef(id: chat.value, kind: ChatKind.direct),
            _people[chat.value] ?? personOf(chat),
          );
    return standing == Standing.letIn;
  }

  /// Somebody of whom only the [chat] with them is known.
  static SenderRef personOf(WaChatId chat) =>
      SenderRef(id: chat.value, aliases: numbersOf(chat));
}
