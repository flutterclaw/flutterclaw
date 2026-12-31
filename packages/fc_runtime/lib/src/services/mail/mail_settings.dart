import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';

import '../../api/mail.dart';
import '../../kernel/kernel.dart';

/// The email accounts in the configuration, and their passwords in the
/// keychain.
///
/// A password belongs to the servers it was given for. They are stored next to
/// it, so that a change of the configuration behind our back does not hand it
/// to somebody else.
final class MailSettings {
  const MailSettings(this._kernel);

  static const String section = 'email_accounts';

  final Kernel _kernel;

  /// The one that was added first comes first.
  List<MailAccount> get accounts {
    final config = asJsonMap(_kernel.config.value(section)) ?? const {};
    return [for (final id in config.keys) ?_accountOf(id, config.object(id))];
  }

  MailAccount? find(String id) =>
      accounts.where((account) => account.id == id).firstOrNull;

  MailAccount? _accountOf(String id, JsonMap? entry) {
    final address = entry?.text('address');
    final imap = _serverOf(entry?.object('imap'));
    final smtp = _serverOf(entry?.object('smtp'));
    if (entry == null || address == null || imap == null || smtp == null) {
      return null;
    }
    final account = MailAccount(
      id: id,
      address: address,
      name: entry.str('name') ?? '',
      imap: imap,
      smtp: smtp,
      imapUser: entry.object('imap')?.text('user'),
      smtpUser: entry.object('smtp')?.text('user'),
      signsInWithGoogle: entry.str('signIn') == 'google',
    );
    return MailAccount(
      id: id,
      address: address,
      name: account.name,
      imap: imap,
      smtp: smtp,
      imapUser: account.imapUser,
      smtpUser: account.smtpUser,
      signsInWithGoogle: account.signsInWithGoogle,
      hasPassword: _kernel.storage.read(_bondKeyOf(id)) == bondOf(account),
    );
  }

  static MailServer? _serverOf(JsonMap? json) {
    final host = json?.text('host');
    final port = json?.integer('port');
    if (host == null || port == null || !isMailHost(host)) return null;
    return switch (json?.str('security')) {
      'starttls' => MailServer(host, port, startsPlain: true),
      'tls' => MailServer(host, port, startsPlain: false),
      _ => MailServer.at(host, port),
    };
  }

  /// The entry of [account] in the configuration.
  static JsonMap entryOf(MailAccount account) => {
    'address': account.address,
    'name': account.name.isEmpty ? null : account.name,
    'imap': _jsonOf(account.imap, account.imapUser),
    'smtp': _jsonOf(account.smtp, account.smtpUser),
    'signIn': account.signsInWithGoogle ? 'google' : null,
  };

  static JsonMap _jsonOf(MailServer server, String? user) => {
    'host': server.host,
    'port': server.port,
    'security': server.startsPlain ? 'starttls' : 'tls',
    'user': user,
  };

  static String secretOf(String id) => 'email_password_$id';

  static String _bondKeyOf(String id) => 'email.bond.$id';

  /// The key of the bond in the database, for the migration.
  static String storedBondKeyOf(String id) => 'app.${_bondKeyOf(id)}';

  static String bondOf(MailAccount account) =>
      '${account.address} ${account.imap} ${account.smtp}'
      '${account.signsInWithGoogle ? ' google' : ''}';

  Future<String?> passwordOf(MailAccount account) async => account.hasPassword
      ? await _kernel.host.secrets.read(secretOf(account.id))
      : null;

  Future<void> store(MailAccount account, String password) async {
    // If the app dies in between, the password must not belong to the servers
    // of before.
    _kernel.storage.write(_bondKeyOf(account.id), null);
    await _kernel.host.secrets.write(secretOf(account.id), password);
    _kernel.storage.write(_bondKeyOf(account.id), bondOf(account));
  }

  Future<void> forget(String id) async {
    _kernel.storage.write(_bondKeyOf(id), null);
    await _kernel.host.secrets.delete(secretOf(id));
  }
}
