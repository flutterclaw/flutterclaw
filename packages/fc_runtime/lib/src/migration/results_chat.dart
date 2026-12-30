import 'package:fc_core/fc_core.dart';

import '../api/prompt.dart';

/// Where the results of routines go on arriving, of the private [chats] that
/// were in use in version 1, with the one used last first. Null while nobody can
/// tell.
///
/// Version 1 told the agent to send them to the chats in use, whoever was in
/// them. Here a routine has one place, and it must not be somebody else's. So it
/// is the chat with an account that the user has called their own, or the only
/// one with somebody who may still write, if the user has let them in. Where
/// they have said who they are, no other chat counts.
///
/// [channels] are the settings of the messengers. [isWith] says whether a chat is
/// known to be private and with a person, though it has another id than they
/// have. On Discord and Slack that is always so, and version 1 did not write down
/// who it was. On Signal and WhatsApp the settings can name them by another id
/// than version 1 did. [isOnlyByProgram] says whether nobody but a program seems
/// to have written in a chat, which then is not the one of another person.
DeliveryTarget? chatForResults(
  List<DeliveryTarget> chats, {
  required JsonMap channels,
  required bool Function(DeliveryTarget chat, String person) isWith,
  bool Function(DeliveryTarget chat)? isOnlyByProgram,
}) {
  // One for each person: version 1 could have two chats with somebody who has
  // two ids. They are in the one used last.
  final possible = <(String channel, String person), DeliveryTarget>{};
  var hasOthers = false;
  for (final chat in chats) {
    final channel = channels.object(chat.channel);
    if (channel == null || !channel.flag('enabled')) continue;
    final isNamedApart = const {'discord', 'slack'}.contains(chat.channel);
    bool isOf(String person) =>
        !isNamedApart && _isSame(chat.chatId, person) || isWith(chat, person);
    if (_ownersIn(channel) case final owners?) {
      if (owners.any(isOf)) return chat;
      continue;
    }
    final policy = channel.str('dm_policy');
    if (policy == 'off') continue;
    final people = _idsIn(channel['allow_from']);
    final isSingle = people.length == 1;
    final person = people.where(isOf).firstOrNull;
    if (!isNamedApart) {
      if (person != null) {
        if (isSingle || !_isNewLink(channel)) {
          possible.putIfAbsent((chat.channel, person), () => chat);
        }
      } else if (policy == 'open') {
        hasOthers |= !(isOnlyByProgram?.call(chat) ?? false);
      }
      continue;
    }
    // Who is in another chat cannot be told, so there must be no other chat, or
    // nobody else who could be in it.
    final isAlone =
        chats.where((other) => other.channel == chat.channel).length == 1;
    if (!isAlone && !isSingle) continue;
    // Slack at least says which of its chats are private.
    final isClear = chat.channel == 'slack' && isAlone && isSingle;
    if (isClear || person != null) {
      possible.putIfAbsent((chat.channel, person ?? people.single), () => chat);
    }
  }
  return possible.length == 1 && !hasOthers ? possible.values.single : null;
}

/// The accounts that the user has called their own, or null if they have not
/// said it. The number that they have linked as their own is one.
List<String>? _ownersIn(JsonMap channel) {
  final owners = channel['owners'];
  if (channel['mode'] == 'self') {
    return [..._idsIn(owners), '${channel['account']}'];
  }
  return owners == null || _isNewLink(channel) ? null : _idsIn(owners);
}

/// Whether this version has linked a number for the agent, and nobody has said
/// who the user is: the link names nobody but the number itself. Whoever may
/// write was let in after the update, so version 1 says nothing about them.
bool _isNewLink(JsonMap channel) {
  final owners = _idsIn(channel['owners']);
  return channel['mode'] == 'number' &&
      owners.isNotEmpty &&
      owners.every(
        (id) => id == 'self' || _isSame(id, '${channel['account']}'),
      );
}

/// A file written by hand can hold numbers for ids.
List<String> _idsIn(Object? value) => [
  if (value is List<Object?>)
    for (final id in value) '$id'.trim(),
];

/// Whether two ids are the same but for the way they are written, such as `+`
/// before a number or the server behind it.
bool _isSame(String a, String b) {
  if (a == b) return true;
  final digits = _digits(a);
  return digits.isNotEmpty && digits == _digits(b);
}

String _digits(String id) =>
    id.split(RegExp('[:@]')).first.replaceAll(RegExp(r'\D'), '');
