import '../net/mail_server.dart';

/// The servers of a domain, and the names its users sign in with.
final class MailSettings {
  const MailSettings({
    required this.imap,
    required this.smtp,
    required this.imapUser,
    required this.smtpUser,
  });

  final MailServer imap;
  final MailServer smtp;
  final String imapUser;
  final String smtpUser;
}

/// Where the owner of a domain publishes its mail servers for programs, in the
/// order to ask. Only encrypted addresses: whoever answers gets the password
/// next.
List<Uri> autoconfigAddresses(String domain) => [
  Uri.https('autoconfig.$domain', '/mail/config-v1.1.xml'),
  Uri.https(domain, '/.well-known/autoconfig/mail/config-v1.1.xml'),
];

/// Reads what is published at [autoconfigAddresses], for [address]. Null when
/// it names no server that is encrypted and takes a password.
MailSettings? readAutoconfig(String xml, String address) {
  if (xml.length > 200000) return null;
  final incoming = _serverIn(xml, 'incomingServer', 'imap', address);
  final outgoing = _serverIn(xml, 'outgoingServer', 'smtp', address);
  if (incoming == null || outgoing == null) return null;
  return MailSettings(
    imap: incoming.$1,
    smtp: outgoing.$1,
    imapUser: incoming.$2,
    smtpUser: outgoing.$2,
  );
}

(MailServer, String)? _serverIn(
  String xml,
  String element,
  String type,
  String address,
) {
  final blocks = RegExp(
    '<$element\\s[^>]*type\\s*=\\s*["\']$type["\'][^>]*>',
    caseSensitive: false,
  ).allMatches(xml);
  for (final block in blocks) {
    final end = xml.indexOf('</$element>', block.end);
    if (end < 0) continue;
    final body = xml.substring(block.end, end);
    String? value(String name) {
      final match = RegExp('<$name>([^<]{1,300})</$name>').firstMatch(body);
      return match?[1]!.trim();
    }

    final host = _filled(value('hostname') ?? '', address).toLowerCase();
    final port = int.tryParse(value('port') ?? '');
    final security = value('socketType')?.toUpperCase();
    if (!isMailHost(host) || port == null || port < 1 || port > 65535) continue;
    if (security != 'SSL' && security != 'STARTTLS') continue;
    return (
      MailServer(host, port, startsPlain: security == 'STARTTLS'),
      _filled(value('username') ?? '%EMAILADDRESS%', address),
    );
  }
  return null;
}

String _filled(String text, String address) {
  final at = address.lastIndexOf('@');
  return text
      .replaceAll('%EMAILADDRESS%', address)
      .replaceAll('%EMAILLOCALPART%', address.substring(0, at))
      .replaceAll('%EMAILDOMAIN%', address.substring(at + 1));
}

/// Whether [host] is the name or the address of a machine.
bool isMailHost(String host) =>
    host.length <= 253 &&
    RegExp(
      r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$',
      caseSensitive: false,
    ).hasMatch(host);
