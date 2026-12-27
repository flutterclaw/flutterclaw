import '../../words/words.dart';

/// Where results go, in words. A target is named the way machines do it: null
/// for a chat of its own, `telegram`, `telegram:5521007`, `announce` or the
/// address of a web hook.
extension DeliveryWords on Words {
  String delivery(String? target) {
    if (target == null || target.isEmpty) return routinesToChat;
    if (target == 'announce') return routinesToLast;
    if (target.startsWith('http://') || target.startsWith('https://')) {
      // Only the host: an address of a web hook can contain its key.
      return routinesToWeb(Uri.tryParse(target)?.host ?? '');
    }
    final colon = target.indexOf(':');
    return colon < 0
        ? messenger(target)
        : routinesToRecipient(
            messenger(target.substring(0, colon)),
            target.substring(colon + 1),
          );
  }

  /// The names of messengers are the same in every language.
  String messenger(String id) =>
      _brands[id] ??
      (id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}');

  static const Map<String, String> _brands = {
    'whatsapp': 'WhatsApp',
    'bluebubbles': 'BlueBubbles',
    'imessage': 'iMessage',
    'msteams': 'Microsoft Teams',
    'googlechat': 'Google Chat',
  };
}
