/// Why a mail server did not do what it was asked.
enum MailProblem {
  /// There is no such server, or no network.
  unreachable,

  /// It stopped answering, or closed the connection.
  noAnswer,

  /// It cannot prove who it is.
  certificate,

  /// It offers no encryption where it has to.
  noEncryption,

  /// It does not know the name, or the password is wrong.
  signInRefused,

  /// It wants a password made for apps instead of the usual one.
  appPasswordNeeded,

  /// It lets no program in with a password, whichever it is.
  passwordsRefused,

  /// The owner of the address has to allow programs first.
  accessOff,

  /// Too many sign-ins or connections, or it is busy.
  tryLater,

  /// The folder or the message is not there.
  notFound,

  /// Larger than the server or this app takes.
  tooLarge,

  /// It refused for another reason, which it gives.
  refused,

  /// What it says is not the protocol.
  notUnderstood,
}

/// A mail server did not do what it was asked.
///
/// Neither the password nor what was sent is ever part of it.
final class MailFailure implements Exception {
  MailFailure(
    this.problem, {
    String? says,
    this.recipient,
    this.isUnknown = false,
  }) : says = says == null ? null : shownReply(says);

  final MailProblem problem;

  /// The words of the server on one line. They are the text of a stranger.
  final String? says;

  /// The address that was refused, of those a message was for.
  final String? recipient;

  /// The connection ended after the server may have done it.
  final bool isUnknown;

  /// The same failure of something that may have been done all the same.
  MailFailure asUnknown() => MailFailure(problem, says: says, isUnknown: true);

  @override
  String toString() =>
      'MailFailure: ${problem.name}${says == null ? '' : ' ($says)'}';
}

/// [reply] on one line and not too long.
String shownReply(String reply) {
  final flat = reply.replaceAll(RegExp(r'[\x00-\x20\x7f-\x9f\s]+'), ' ').trim();
  return flat.length <= 300 ? flat : '${flat.substring(0, 299)}…';
}
