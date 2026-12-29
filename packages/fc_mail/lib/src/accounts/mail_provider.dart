import '../net/mail_server.dart';

/// What a service lets a program in with.
enum MailAccess {
  /// The password of the account.
  password,

  /// A password its owner makes for this app, on a page of the service.
  appPassword,

  /// Only a sign-in on its own page, for programs it has registered.
  ownSignIn,

  /// No program at all, or only through one of its own on a computer.
  none,
}

/// A mail service everybody knows, and what is special about it.
final class MailProvider {
  const MailProvider({
    required this.id,
    required this.name,
    required this.domains,
    this.imap,
    this.smtp,
    this.access = MailAccess.password,
    this.hasToAllow = false,
    this.page,
    this.keepsSent = false,
    this.namesByLocalPart = false,
  });

  final String id;

  /// What the service calls itself.
  final String name;

  /// The ends of its addresses. `yahoo.*` is every country.
  final List<String> domains;
  final MailServer? imap;
  final MailServer? smtp;
  final MailAccess access;

  /// Its owner has to turn on access for programs in the settings first.
  final bool hasToAllow;

  /// Where a password for apps is made or programs are allowed.
  final String? page;

  /// It puts what is sent into "Sent" by itself.
  final bool keepsSent;

  /// It knows people by what stands in front of the `@`.
  final bool namesByLocalPart;
}
