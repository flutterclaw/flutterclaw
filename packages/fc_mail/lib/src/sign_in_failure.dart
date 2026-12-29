import 'mail_failure.dart';

/// Why a server let nobody in, from its words. The usual servers say it in
/// English, each in its own way.
MailFailure signInFailure(String reply) {
  final text = reply.toLowerCase();
  bool says(List<String> words) => words.any(text.contains);
  final problem =
      says([
        'application-specific password', 'app password', 'app-specific', //
        'application password', '5.7.9', 'authorization code', '授权码',
        'authorized code', 'authentication code',
      ])
      ? MailProblem.appPasswordNeeded
      : says([
          'basic authentication is disabled', 'basicauthblocked', '5.7.139', //
          'oauth', 'xoauth2',
        ])
      ? MailProblem.passwordsRefused
      : says([
          'not enabled for imap',
          'imap access is disabled',
          'imap is disabled',
          'imap disabled',
          'imap access',
          'smtp is disabled',
          'not enabled for smtp',
          'unsafe login',
          'service is not open',
          'service not open',
          'not enabled',
        ])
      ? MailProblem.accessOff
      : says([
          'too many',
          '[limit]',
          '[unavailable]',
          '[inuse]',
          'try again later',
          'temporar',
          'rate limit',
          'system busy',
          'exceeded',
        ])
      ? MailProblem.tryLater
      : MailProblem.signInRefused;
  return MailFailure(problem, says: reply);
}
