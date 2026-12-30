import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:meta/meta.dart';

/// How the linked account is used, `mode` in the settings.
enum WhatsAppMode {
  /// It is the owner's own number. The agent answers them in their chat with
  /// themselves, and whomever they add.
  self,

  /// The number belongs to the agent, and people write to it.
  number;

  /// Everything unknown is the mode in which nobody else notices anything.
  static WhatsAppMode of(Object? setting) =>
      setting == number.name ? number : self;
}

/// Who the account is, by all its ids.
@immutable
final class OwnIds {
  OwnIds(WaAccount account)
    : chat = account.id,
      number = account.number,
      _all = {
        account.id,
        WaChatId.ofNumber(account.number),
        ?WaChatId.ofNumber(account.number).otherForm,
        ...account.aliases,
      };

  /// Who writes in the chat with oneself. The core drops what comes from the
  /// account itself, as an echo.
  static const String sender = 'self';

  /// The chat with oneself.
  final WaChatId chat;
  final String number;
  final Set<WaChatId> _all;

  bool contains(WaChatId id) => _all.contains(id);

  Iterable<String> get values => _all.map((id) => id.value);
}

/// The chat that the settings, a routine or a tool mean with [text]: an id of
/// WhatsApp or a number in any form. Null when it is neither.
WaChatId? chatIdOf(String text) {
  final id = text.trim();
  if (id.contains('@')) {
    return isPersonOrGroup(WaChatId(id)) ? WaChatId(id) : null;
  }
  final digits = id.replaceAll(RegExp(r'[\s+().-]'), '');
  return RegExp(r'^\d{5,20}$').hasMatch(digits)
      ? WaChatId.ofNumber(digits)
      : null;
}

/// What the settings can name [person] by besides the id.
Set<String> numbersOf(WaChatId person) => {
  ?person.number,
  ?person.otherForm?.value,
  ?person.otherForm?.number,
};

final RegExp _address = RegExp(r'^[\d-]{3,40}@(s\.whatsapp\.net|lid|g\.us)$');

/// The number of the assistant that Meta runs inside WhatsApp.
const _metaAi = WaChatId('13135550002@s.whatsapp.net');

/// False for status updates, broadcast lists, channels and bots of Meta, where
/// nobody waits for an answer of ours.
bool isPersonOrGroup(WaChatId id) =>
    _address.hasMatch(id.value) && id != _metaAi;
