import 'screen_deal.dart';

/// Knows the chats in the messengers of the user where agents of this phone
/// answer: with a bot, and with oneself where the account is linked.
///
/// What is written there starts an agent as if its owner had written it. So no
/// answer of the user covers more than one message there.
final class AgentChats {
  /// [_names] are the names and numbers under which agents answer.
  const AgentChats([this._names = _none]);

  static Iterable<String> _none() => const [];

  final Iterable<String> Function() _names;

  /// Whether [deal] sends something to one of them. Also true where the page
  /// only says that it is a bot.
  bool isIn(ScreenDeal deal) => [
    ?deal.person,
    ...deal.heading,
  ].any((name) => isOne(deal.appId, name) || _bot.hasMatch(name.trim()));

  /// Whether the chat in [appId] that is called [name] is one of them.
  bool isOne(String appId, String name) {
    final wanted = _plain(name);
    return _names().any((known) => _plain(known) == wanted) ||
        appId.startsWith('com.whatsapp') && _self.hasMatch(name.trim());
  }

  /// A number is written in many ways, and a name with or without its sign.
  static String _plain(String name) {
    final digits = name.replaceAll(RegExp(r'\D'), '');
    final isNumber =
        digits.length > 5 && !RegExp(r'\p{L}', unicode: true).hasMatch(name);
    return isNumber ? digits : name.trim().toLowerCase().replaceFirst('@', '');
  }

  /// WhatsApp writes "(You)" behind the name, in the language of the phone.
  static final RegExp _self = RegExp(r'\([^()\d]+\)$');
  static final RegExp _bot = RegExp(
    r'^(?:bot|бот|روبوت|機器人|机器人|ボット|봇)$',
    caseSensitive: false,
  );
}
