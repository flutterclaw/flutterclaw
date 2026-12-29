import 'package:fc_core/fc_core.dart';

import '../support/output.dart';

/// The name of a site, however it was written: `https://www.shop.com/cart` is
/// `shop.com`.
String plainHost(String host) {
  final name = host
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp('^https?://'), '')
      .replaceFirst(RegExp(r'\.?(/.*)?$'), '');
  return name.startsWith('www.') ? name.substring(4) : name;
}

/// See [isMessenger].
const Set<String> messengerSites = {
  'whatsapp.com',
  'wa.me',
  'telegram.org',
  'discord.com',
  'slack.com',
  'signal.org',
};

/// The web pages of the messengers through which the owner talks to agents.
/// An agent that may use them without being asked could send itself orders in
/// the name of the owner, and press "Allow" below its own questions.
bool isMessenger(String site) =>
    messengerSites.any((name) => site == name || site.endsWith('.$name'));

/// [address] for a model, without the tokens that a login leaves in it.
String shownAddress(Uri address) => oneLineOf(redactSecrets('$address'), 300);

/// `site.com`, or `site.com:8080` where the port is not the usual one.
String hostAndPort(Uri address) =>
    address.hasPort && address.port != (address.scheme == 'https' ? 443 : 80)
    ? '${address.host}:${address.port}'
    : address.host;
