import 'package:fc_client/fc_client.dart' show Live, Trouble;
import 'package:fc_runtime/fc_runtime.dart'
    show MailAccount, MailFault, MailProblem, MailSignUp;

export 'package:fc_runtime/fc_runtime.dart'
    show
        MailAccess,
        MailAccount,
        MailFault,
        MailProblem,
        MailProvider,
        MailServer,
        MailSignUp,
        isMailHost,
        providerAt,
        providerOf;

/// The email accounts the agents of this phone may use.
abstract interface class Mail {
  Live<List<MailAccount>> get all;

  /// Signs in to the servers of an account and stores it when that works.
  /// Otherwise [MailTrouble.mailFault] of the [Trouble] says why.
  Future<MailAccount> connect(MailSignUp entered);

  /// Whether this build can sign in to Gmail with Google.
  bool get offersGoogle;

  /// Shows Google's page and adds the account that was chosen there, or renews
  /// its sign-in. Null when the user closed the page. Fails like [connect].
  Future<MailAccount?> signInWithGoogle({String name = ''});

  /// Changes how the owner is called in what is sent.
  Future<void> rename(String id, String name);

  /// Signs in again, and fails like [connect].
  Future<void> check(String id);

  Future<void> remove(String id);
}

extension MailTrouble on Trouble {
  static const String _before = 'mail.';

  /// What a [Trouble] about [fault] has as its reason.
  static String reasonOf(MailFault fault) => '$_before${fault.problem.name}';

  static List<String> detailsOf(MailFault fault) => [
    fault.host ?? '',
    if (fault.isSending) 'sending',
  ];

  /// What is wrong with an email account, if this is about one.
  MailFault? get mailFault {
    final name = reason ?? '';
    if (!name.startsWith(_before)) return null;
    final problem = MailProblem.values
        .asNameMap()[name.substring(_before.length)];
    if (problem == null) return null;
    final host = reasonDetails.firstOrNull ?? '';
    return MailFault(
      problem,
      says: detail,
      host: host.isEmpty ? null : host,
      isSending: reasonDetails.length > 1,
    );
  }
}
