import 'package:fc_core/fc_core.dart';
import 'package:fc_mail/fc_mail.dart';
import 'package:meta/meta.dart';

import 'google_sign_in.dart';
import 'refusal.dart';

/// What keeps an email account from working, so that an app can say it in its
/// own words.
@immutable
final class MailFault {
  const MailFault(this.problem, {this.says, this.host, this.isSending = false});

  final MailProblem problem;

  /// The words of the server, for whoever wants to know more.
  final String? says;

  /// The server that was asked. Null when none is known for the address.
  final String? host;

  /// It was about sending: reading works.
  final bool isSending;

  static const String _key = 'mail_fault';

  /// For the `data` of a [RuntimeRefusal].
  JsonMap toData() => {
    _key: withoutNulls({
      'problem': problem.name,
      'says': says,
      'host': host,
      'sending': isSending,
    }),
  };

  /// Why an account could not be set up, if [refusal] says it.
  static MailFault? of(RuntimeRefusal refusal) =>
      switch (asJsonMap(refusal.data[_key])) {
        final json? => fromJson(json),
        null => null,
      };

  static MailFault? fromJson(JsonMap json) {
    final problem = MailProblem.values.asNameMap()[json.str('problem')];
    return problem == null
        ? null
        : MailFault(
            problem,
            says: json.str('says'),
            host: json.str('host'),
            isSending: json.flag('sending'),
          );
  }

  @override
  bool operator ==(Object other) =>
      other is MailFault &&
      other.problem == problem &&
      other.says == says &&
      other.host == host &&
      other.isSending == isSending;

  @override
  int get hashCode => Object.hash(problem, says, host, isSending);
}

/// An email account agents read, sort and send with.
@immutable
final class MailAccount {
  const MailAccount({
    required this.id,
    required this.address,
    required this.imap,
    required this.smtp,
    this.name = '',
    this.imapUser,
    this.smtpUser,
    this.hasPassword = false,
    this.signsInWithGoogle = false,
    this.fault,
  });

  /// Lowercase identifier.
  final String id;
  final String address;

  /// How the owner is called in what is sent.
  final String name;
  final MailServer imap;
  final MailServer smtp;

  /// The names it signs in with, where that is not the address.
  final String? imapUser;
  final String? smtpUser;
  final bool hasPassword;

  /// Google was asked in place of the owner: there is no password to enter, and
  /// [hasPassword] says that the sign-in is stored.
  final bool signsInWithGoogle;

  /// Why it did not work the last time, since the app was started.
  final MailFault? fault;

  /// The service it belongs to, if it is a known one.
  MailProvider? get provider => providerOf(address) ?? providerAt(imap.host);
}

/// What somebody enters to add an account, or to change one.
@immutable
final class MailSignUp {
  const MailSignUp({
    this.address = '',
    this.password,
    this.name = '',
    this.imap,
    this.smtp,
    this.user,
    this.google,
  });

  /// Signs in with Google, which also says what the address is. Everything but
  /// [name] is then left empty.
  final GoogleGrant? google;

  final String address;

  /// Null keeps the one that is stored, for the same servers.
  final String? password;
  final String name;

  /// Null looks for the servers of the address.
  final MailServer? imap;
  final MailServer? smtp;

  /// Where that is neither the address nor what the service is known to want.
  final String? user;
}
