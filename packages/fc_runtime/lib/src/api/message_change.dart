import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// What can be done with a message that is in a chat of a messenger already.
enum MessageAct {
  /// Puts a sign on a message of the other side.
  react,

  /// Gives a message of ours another text.
  edit,

  /// Takes a message of ours back for everybody.
  delete,
}

/// Something that happens to messages in a chat instead of a new one.
///
/// Ids are those of the messenger. Whoever makes one takes them from what the
/// runtime has stored, and never from a model.
@immutable
final class MessageChange {
  /// Puts [sign], an emoji, on the message [id], or takes [previous] away when
  /// it is empty. On messengers where signs add up, [previous] goes as well when
  /// another one takes its place.
  MessageChange.react(String id, this.sign, {this.previous, this.at})
    : act = MessageAct.react,
      ids = [id];

  /// Replaces the text of the message [id]. The new one is the text of the
  /// `OutgoingMessage`.
  MessageChange.edit(String id, {this.at})
    : act = MessageAct.edit,
      ids = [id],
      sign = '',
      previous = null;

  /// Deletes [ids], which are the parts of one message.
  const MessageChange.delete(this.ids, {this.at})
    : act = MessageAct.delete,
      sign = '',
      previous = null;

  const MessageChange._(
    this.act,
    this.ids, {
    required this.sign,
    required this.previous,
    required this.at,
  });

  factory MessageChange.fromJson(JsonMap json) => MessageChange._(
    MessageAct.values.byName(json.requireStr('act')),
    json.strings('ids'),
    sign: json.str('sign') ?? '',
    previous: json.str('previous'),
    at: switch (json.integer('at')) {
      final at? => DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      null => null,
    },
  );

  final MessageAct act;
  final List<String> ids;
  final String sign;

  /// The sign of ours that stands at the message, as the messenger named it.
  final String? previous;

  /// When the message went out or came. Some messengers ignore a late change
  /// without a word.
  final DateTime? at;

  JsonMap toJson() => withoutNulls({
    'act': act.name,
    'ids': ids,
    'sign': sign.isEmpty ? null : sign,
    'previous': previous,
    'at': at?.millisecondsSinceEpoch,
  });
}
