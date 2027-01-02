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

/// What to do about a file at [address] that a page leads to, which
/// `browser_download` gets with the arguments [how], if it may.
String fileHint(Uri? address, {required String? how}) => switch (address) {
  Uri(scheme: 'https') when how != null =>
    'It is at ${shownAddress(address)}. browser_download with $how saves it as '
        'the user is signed in there, web_download if it is open to everybody.',
  Uri(scheme: 'http' || 'https') =>
    'It is at ${shownAddress(address)}. web_download gets it if it is open to '
        'everybody.',
  _ =>
    'The page makes it itself, so it has no address and cannot be saved here.',
};

/// `site.com`, or `site.com:8080` where the port is not the usual one.
String hostAndPort(Uri address) =>
    address.hasPort && address.port != (address.scheme == 'https' ? 443 : 80)
    ? '${address.host}:${address.port}'
    : address.host;
