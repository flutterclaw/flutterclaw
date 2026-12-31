import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart' hide MailSettings;

import '../../api/google_sign_in.dart';
import '../../api/mail.dart';
import '../../api/refusal.dart';
import '../../api/services.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/safe_http.dart';
import '../shared/names.dart';
import 'google_tokens.dart';
import 'mail_settings.dart';
import 'server_search.dart';

/// The email accounts of the owner.
///
/// A connection lasts as long as what is done with it: nothing is kept open, and
/// an account nobody uses costs nothing.
final class LocalMail implements MailService {
  LocalMail(
    this._kernel, {
    this._network = const MailNetwork(),
    this._givenLoad,
    this._timers = Timer.new,
  });

  static const int _maxAccounts = 20;

  /// The user looks on. Every single answer has a limit of its own, but a server
  /// that says a little now and then would never reach it.
  static const Duration _patience = Duration(minutes: 1);

  final Kernel _kernel;
  final MailNetwork _network;
  final Future<String?> Function(Uri url)? _givenLoad;
  final Timer Function(Duration, void Function()) _timers;
  late final SafeHttp _http = SafeHttp();
  late final MailSettings _settings = MailSettings(_kernel);
  final CancelToken _life = CancelToken();
  late final GoogleTokens _google = GoogleTokens(
    _kernel.http,
    _kernel.clock.now,
  );

  /// Why accounts did not work the last time, by id.
  final Map<String, MailFault> _faults = {};

  /// Ends what is under way.
  void stop() {
    _life.cancel('The app is closing.');
    _http.close();
  }

  // Accounts

  @override
  List<MailAccount> get accounts => _settings.accounts.map(_view).toList();

  MailAccount _view(MailAccount account) {
    final fault = _faults[account.id];
    return fault == null
        ? account
        : MailAccount(
            id: account.id,
            address: account.address,
            name: account.name,
            imap: account.imap,
            smtp: account.smtp,
            imapUser: account.imapUser,
            smtpUser: account.smtpUser,
            hasPassword: account.hasPassword,
            signsInWithGoogle: account.signsInWithGoogle,
            fault: fault,
          );
  }

  MailAccount _find(String id) =>
      _settings.find(id) ?? (throw notFound('id', 'No email account "$id".'));

  @override
  Future<MailAccount> connect(MailSignUp entered) => _limited(
    (limit) => switch (entered.google) {
      final grant? => _connectGoogle(grant, entered.name, limit),
      null => _connect(entered, limit),
    },
  );

  /// Runs [work] until it takes too long.
  Future<T> _limited<T>(Future<T> Function(CancelToken limit) work) async {
    final limit = _life.child();
    final timer = _timers(_patience, limit.cancel);
    try {
      return await work(limit);
    } on CancelledException {
      if (_life.isCancelled) rethrow;
      throw _refusalOf(const MailFault(MailProblem.noAnswer));
    } finally {
      timer.cancel();
      limit.dispose();
    }
  }

  Future<MailAccount> _connectGoogle(
    GoogleGrant grant,
    String name,
    CancelToken limit,
  ) async {
    const provider = 'gmail.com';
    final servers = providerOf('a@$provider')!;
    final ({String address, String name, String secret, String token}) granted;
    try {
      granted = await _google.redeem(grant);
    } on MailFailure catch (failure) {
      throw _refusalOf(faultOf(failure, servers.imap!));
    }
    limit.throwIfCancelled();
    final address = granted.address;
    final known = _settings.accounts
        .where((account) => _isSame(account.address, address))
        .firstOrNull;
    final id = _idFor(address, known);
    final account = MailAccount(
      id: id,
      address: address,
      // What the owner entered counts before what Google calls them.
      name: [name, known?.name ?? '', granted.name]
          .map((name) => name.trim())
          .firstWhere((name) => name.isNotEmpty, orElse: () => ''),
      imap: servers.imap!,
      smtp: servers.smtp!,
      signsInWithGoogle: true,
    );
    await _tryAll(
      _serversOfAccount(account),
      granted.token,
      limit,
      isToken: true,
    );
    _google.forget(id);
    return _keep(account, granted.secret, isNew: known == null);
  }

  String _idFor(String address, MailAccount? known) {
    if (known == null && _settings.accounts.length >= _maxAccounts) {
      throw invalid('address', 'At most $_maxAccounts email accounts.');
    }
    return known?.id ??
        uniqueId(
          idFromName(address, fallback: 'mail'),
          (id) => _settings.find(id) != null,
        );
  }

  Future<MailAccount> _keep(
    MailAccount account,
    String secret, {
    required bool isNew,
  }) async {
    // First the password: an account without one would look like it needs help.
    await _settings.store(account, secret);
    try {
      await _kernel.config.patch({
        MailSettings.section: {account.id: MailSettings.entryOf(account)},
      });
    } on Object {
      if (isNew) await _settings.forget(account.id);
      rethrow;
    }
    _faults.remove(account.id);
    _kernel.toolsChanged();
    return _find(account.id);
  }

  Future<MailAccount> _connect(MailSignUp entered, CancelToken limit) async {
    final address = entered.address.trim();
    if (!MailAddress.isUsable(address)) {
      throw invalid('address', 'This is not an email address.');
    }
    final known = _settings.accounts
        .where((account) => _isSame(account.address, address))
        .firstOrNull;
    final found = await _serversOf(entered, address, known, limit);
    final id = _idFor(address, known);
    MailAccount accountWith(String imapUser) => MailAccount(
      id: id,
      address: address,
      name: entered.name.trim(),
      imap: found.imap,
      smtp: found.smtp,
      imapUser: imapUser == address ? null : imapUser,
      smtpUser: found.smtpUser == address ? null : found.smtpUser,
    );
    final password = await _passwordFor(
      entered,
      known,
      accountWith(found.imapUsers.first),
    );
    final account = accountWith(await _tryAll(found, password, limit));
    return _keep(account, password, isNew: known == null);
  }

  static bool _isSame(String a, String b) => a.toLowerCase() == b.toLowerCase();

  Future<FoundServers> _serversOf(
    MailSignUp entered,
    String address,
    MailAccount? known,
    CancelToken limit,
  ) async {
    final MailSignUp(:imap, :smtp, :user) = entered;
    final hosts = [?imap?.host, ?smtp?.host];
    final provider =
        providerOf(address) ?? hosts.map(providerAt).nonNulls.firstOrNull;
    if (provider != null && provider.imap == null) {
      throw _refusalOf(
        MailFault(MailProblem.passwordsRefused, host: hosts.firstOrNull),
      );
    }
    if (known != null &&
        user == null &&
        imap == known.imap &&
        smtp == known.smtp) {
      return _serversOfAccount(known);
    }
    if (imap != null && smtp != null) {
      for (final (field, server) in [('imap', imap), ('smtp', smtp)]) {
        if (!isMailHost(server.host) ||
            server.port < 1 ||
            server.port > 65535) {
          throw invalid(field, 'This is not a server: $server.');
        }
      }
      return (
        imap: imap,
        smtp: smtp,
        imapUsers: user == null ? namesFor(address, provider) : [user],
        smtpUser: user ?? address,
      );
    }
    _throwWhenOffline(null);
    final found = await findServers(
      address,
      _givenLoad ?? (url) => loadSettings(url, _http, limit),
    );
    limit.throwIfCancelled();
    if (found == null) throw _refusalOf(const MailFault(MailProblem.notFound));
    return user == null
        ? found
        : (
            imap: found.imap,
            smtp: found.smtp,
            imapUsers: [user],
            smtpUser: user,
          );
  }

  static FoundServers _serversOfAccount(MailAccount account) => (
    imap: account.imap,
    smtp: account.smtp,
    imapUsers: [account.imapUser ?? account.address],
    smtpUser: account.smtpUser ?? account.address,
  );

  /// What [account] signs in with: its password, or a token of Google.
  Future<String?> _secretFor(MailAccount account) async {
    final stored = await _settings.passwordOf(account);
    return stored == null || !account.signsInWithGoogle
        ? stored
        : _google.accessToken(account.id, stored);
  }

  Future<String> _passwordFor(
    MailSignUp entered,
    MailAccount? known,
    MailAccount next,
  ) async {
    final given = entered.password;
    if (given != null && given.trim().isNotEmpty) return _cleaned(given);
    final keepsServers =
        known != null &&
        MailSettings.bondOf(known) == MailSettings.bondOf(next);
    final stored = keepsServers ? await _settings.passwordOf(known) : null;
    return stored ?? (throw invalid('password', 'The password is missing.'));
  }

  /// Google and Yahoo show passwords for apps in groups of four letters, with
  /// spaces that do not belong to them.
  static String _cleaned(String password) {
    final text = password.trim();
    return RegExp(r'^[a-z]{4}(\s[a-z]{4}){3}$').hasMatch(text)
        ? text.replaceAll(RegExp(r'\s'), '')
        : text;
  }

  /// Signs in for reading and for sending. Returns the name that let it read.
  Future<String> _tryAll(
    FoundServers found,
    String password,
    CancelToken limit, {
    bool isToken = false,
  }) async {
    _throwWhenOffline(found.imap.host);
    String? user;
    for (final (index, name) in found.imapUsers.indexed) {
      try {
        final session = await ImapSession.open(
          found.imap,
          user: name,
          password: password,
          isToken: isToken,
          cancel: limit,
          network: _network,
        );
        try {
          await session.folders();
        } finally {
          await session.close();
        }
        user = name;
        break;
      } on MailFailure catch (failure) {
        final isLast = index + 1 == found.imapUsers.length;
        if (failure.problem == MailProblem.signInRefused && !isLast) continue;
        throw _refusalOf(faultOf(failure, found.imap));
      }
    }
    try {
      final session = await SmtpSession.open(
        found.smtp,
        user: found.smtpUser,
        password: password,
        isToken: isToken,
        cancel: limit,
        network: _network,
      );
      await session.close();
    } on MailFailure catch (failure) {
      throw _refusalOf(faultOf(failure, found.smtp, isSending: true));
    }
    return user!;
  }

  void _throwWhenOffline(String? host) {
    if (_kernel.host.status.isOnline) return;
    throw _refusalOf(MailFault(MailProblem.unreachable, host: host));
  }

  static RuntimeRefusal _refusalOf(MailFault fault) => RuntimeRefusal(
    RefusalReason.invalidParams,
    detail: 'The email account does not work: ${fault.problem.name}.',
    data: fault.toData(),
  );

  static MailFault faultOf(
    MailFailure failure,
    MailServer server, {
    bool isSending = false,
  }) => MailFault(
    failure.problem,
    says: failure.says,
    host: server.host,
    isSending: isSending,
  );

  @override
  Future<MailAccount> rename(String id, String name) async {
    _find(id);
    final trimmed = name.trim();
    await _kernel.config.patch({
      MailSettings.section: {
        id: {'name': trimmed.isEmpty ? null : trimmed},
      },
    });
    _kernel.toolsChanged();
    return _view(_find(id));
  }

  @override
  Future<MailAccount> check(String id) async {
    final account = _find(id);
    try {
      await _limited((limit) async {
        final String? password;
        try {
          password = await _secretFor(account);
        } on MailFailure catch (failure) {
          throw _refusalOf(faultOf(failure, account.imap));
        }
        if (password == null) {
          throw invalid('password', 'The password is missing.');
        }
        return _tryAll(
          _serversOfAccount(account),
          password,
          limit,
          isToken: account.signsInWithGoogle,
        );
      });
      _note(id, null);
    } on RuntimeRefusal catch (refusal) {
      _note(id, MailFault.of(refusal));
      rethrow;
    }
    return _view(_find(id));
  }

  @override
  Future<void> remove(String id) async {
    _find(id);
    await _kernel.config.patch({
      MailSettings.section: {id: null},
    });
    await _settings.forget(id);
    _google.forget(id);
    _faults.remove(id);
    for (final rule in _kernel.store.rules.all()) {
      if (rule.toolName == 'email' && rule.scope.endsWith(' $id')) {
        _kernel.store.rules.remove(rule.id);
      }
    }
    _kernel.toolsChanged();
  }

  void _note(String id, MailFault? fault) {
    if (_faults[id] == fault) return;
    if (fault == null) {
      _faults.remove(id);
    } else {
      _faults[id] = fault;
    }
    _kernel.toolsChanged();
  }

  // Use

  /// Reads the mail of [account] with [body]. Throws a [MailFailure].
  Future<T> read<T>(
    MailAccount account,
    CancelToken cancel,
    Future<T> Function(ImapSession session) body,
  ) => _use(account, cancel, account.imap, (password) async {
    final session = await ImapSession.open(
      account.imap,
      user: account.imapUser ?? account.address,
      password: password,
      isToken: account.signsInWithGoogle,
      cancel: cancel,
      network: _network,
    );
    _note(account.id, null);
    try {
      return await body(session);
    } finally {
      await session.close();
    }
  });

  /// Hands in what [body] sends for [account]. Throws a [MailFailure].
  Future<void> send(
    MailAccount account,
    CancelToken cancel,
    Future<void> Function(SmtpSession session) body,
  ) => _use(account, cancel, account.smtp, isSending: true, (password) async {
    final session = await SmtpSession.open(
      account.smtp,
      user: account.smtpUser ?? account.address,
      password: password,
      isToken: account.signsInWithGoogle,
      cancel: cancel,
      network: _network,
    );
    try {
      await body(session);
    } finally {
      await session.close();
    }
  });

  /// Remembers for the page of the account what only its owner can mend.
  Future<T> _use<T>(
    MailAccount account,
    CancelToken cancel,
    MailServer server,
    Future<T> Function(String password) body, {
    bool isSending = false,
  }) async {
    try {
      final password = await _secretFor(account);
      if (password == null) throw MailFailure(MailProblem.signInRefused);
      return await body(password);
    } on MailFailure catch (failure) {
      if (failure.problem == MailProblem.signInRefused) {
        _google.forget(account.id);
      }
      if (_forTheOwner.contains(failure.problem)) {
        _note(account.id, faultOf(failure, server, isSending: isSending));
      }
      rethrow;
    }
  }

  static const Set<MailProblem> _forTheOwner = {
    MailProblem.certificate,
    MailProblem.noEncryption,
    MailProblem.signInRefused,
    MailProblem.appPasswordNeeded,
    MailProblem.passwordsRefused,
    MailProblem.accessOff,
  };
}
