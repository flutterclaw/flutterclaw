import '../../api/channel.dart';
import '../../api/message_change.dart';

/// What [delivery] says after [changes], which are those of its chat with the
/// newest first. Null when it was deleted.
///
/// What was done before it was sent is about another one: a bot that takes the
/// place of another counts its messages from the beginning.
String? textNow(Delivery delivery, List<Delivery> changes) {
  String? text;
  for (final Delivery(:message, :createdAt) in changes) {
    if (createdAt.isBefore(delivery.createdAt) ||
        !delivery.externalIds.any(message.change!.ids.contains)) {
      continue;
    }
    switch (message.change!.act) {
      case MessageAct.delete:
        return null;
      case MessageAct.edit:
        text ??= message.text;
      case MessageAct.react:
        break;
    }
  }
  return text ?? delivery.message.text;
}
