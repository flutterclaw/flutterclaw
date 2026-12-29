import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../tools/net/safe_http.dart';

/// Servers to try, and the names to try there.
typedef FoundServers = ({
  MailServer imap,
  MailServer smtp,
  List<String> imapUsers,
  String smtpUser,
});

/// The servers of [address]: those everybody knows, or what the owner of its
/// domain publishes. Null when nobody says.
Future<FoundServers?> findServers(
  String address,
  Future<String?> Function(Uri url) load,
) async {
  final provider = providerOf(address);
  if (provider != null) {
    final (imap, smtp) = (provider.imap, provider.smtp);
    if (imap == null || smtp == null) return null;
    return (
      imap: imap,
      smtp: smtp,
      imapUsers: namesFor(address, provider),
      smtpUser: address,
    );
  }
  final domain = address.substring(address.lastIndexOf('@') + 1).toLowerCase();
  for (final url in autoconfigAddresses(domain)) {
    final xml = await load(url);
    final found = xml == null ? null : readAutoconfig(xml, address);
    if (found == null) continue;
    return (
      imap: found.imap,
      smtp: found.smtp,
      imapUsers: [found.imapUser],
      smtpUser: found.smtpUser,
    );
  }
  return null;
}

/// The names [provider] may know somebody by, the likelier one first.
List<String> namesFor(String address, MailProvider? provider) => [
  if (provider?.namesByLocalPart ?? false)
    address.substring(0, address.lastIndexOf('@')),
  address,
];

/// The text at [url], or null when there is none.
Future<String?> loadSettings(Uri url, SafeHttp http, CancelToken cancel) async {
  try {
    final response = await http.send(
      'GET',
      url,
      cancel: cancel,
      // Whoever is asked decides who gets the password.
      keepsToSite: true,
      timeout: const Duration(seconds: 10),
    );
    if (!response.isOk) {
      response.discard();
      return null;
    }
    final (:bytes, :wasCut) = await response.read(maxBytes: 200000);
    return wasCut ? null : utf8.decode(bytes, allowMalformed: true);
  } on SafeHttpException {
    return null;
  }
}
