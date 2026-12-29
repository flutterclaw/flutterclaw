import 'refusal.dart';

/// What is wrong with a messaging channel, so that an app can say it in its own
/// words. The English sentence that comes along is for logs, and for what has
/// no word of its own.
enum ChannelFault {
  /// A token, a number or an address has not been entered.
  incomplete,

  /// Something entered cannot be right, such as an app token in the place of
  /// the bot token. The details name the field.
  malformed,

  /// The service does not know the token, or no longer.
  tokenRejected,

  /// A webhook sends the messages of the bot to another service.
  webhookSet,

  /// Another program receives the messages of the bot or app.
  usedElsewhere,

  /// Discord keeps the text of messages from the bot. The details hold the
  /// address where this is changed.
  messageContentIntent,

  /// Rights are missing. The details name them, if the service said which.
  scopesMissing,

  /// The Slack app is not set to connect by itself.
  socketModeOff,

  /// The Signal server does not know the number.
  accountMissing,

  /// Something else answers at the address.
  addressWrong,

  /// The proxy in front of the server refused the sign-in.
  signInRefused,

  /// The bot is in more servers than one connection may serve.
  tooManyServers,

  /// The service no longer takes connections from this version of the app.
  appOutdated,

  /// The service refused the bot for another reason.
  refused,

  /// The owner ended the link of this phone in the messenger, or the messenger
  /// did. Only linking again helps.
  linkEnded,

  /// Nobody confirmed the link in time, or the code was not accepted.
  linkExpired,

  /// The messenger blocked the account.
  accountBlocked,

  /// The secrets cannot be read before the phone is unlocked.
  phoneLocked,

  /// The keychain did not store the secrets.
  notSaved,

  /// The agent that should answer was deleted. The details hold its id,
  /// if it is known.
  agentMissing,

  /// The service could not be reached.
  unreachable,

  /// The service was reached and did not answer in time.
  noAnswer,

  /// The service asked to wait.
  rateLimited,

  other;

  static const String _key = 'channel_fault';
  static const String _detailsKey = 'channel_fault_details';

  /// For the `data` of a [RuntimeRefusal].
  Map<String, Object?> toData([List<String> details = const []]) => {
    _key: name,
    if (details.isNotEmpty) _detailsKey: details,
  };

  /// Why a channel could not be set up, if [refusal] says it.
  static ({ChannelFault fault, List<String> details})? of(
    RuntimeRefusal refusal,
  ) {
    final fault = values.asNameMap()[refusal.data[_key]];
    return fault == null
        ? null
        : (
            fault: fault,
            details: switch (refusal.data[_detailsKey]) {
              final List<Object?> details => details.cast(),
              _ => const [],
            },
          );
  }
}
