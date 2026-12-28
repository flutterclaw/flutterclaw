import 'package:fc_core/fc_core.dart';

/// Why a message did not go out, or may not have.
enum SendTrouble {
  empty,
  fileGone,
  fileEmpty,
  tooLarge,

  /// The first parts of a long message arrived, and a later one did not.
  onlyPart,
  interrupted,
  unreachable,
  unconfirmed,
  mustWait,
  signInRefused,
  notInChat,
  permissionMissing,
  notOnSignal,
  safetyNumberChanged,

  /// The service says why itself, in English.
  refused,
  noChannel,
  unexpected;

  /// For the owner. [details] is what the service has said about it.
  String words(Phrases say, {String details = ''}) => switch (this) {
    empty => say('There was nothing to send.'),
    fileGone => say('A file is not on the phone any more.'),
    fileEmpty => say('A file is empty.'),
    tooLarge => say('The files are too large for this messenger.'),
    onlyPart => say('Only a part of the message was sent.'),
    interrupted => say('Sending was interrupted.'),
    unreachable => say('The messenger could not be reached.'),
    unconfirmed when details.isEmpty => say(
      'The messenger did not confirm that it got the message.',
    ),
    unconfirmed => say(
      'The messenger did not confirm that it got the message. Details: '
      '{details}',
      {'details': details},
    ),
    mustWait => say('The messenger asks to wait.'),
    signInRefused => say('The messenger does not accept the sign-in any more.'),
    notInChat => say('The bot is not in this chat.'),
    permissionMissing => say('The bot lacks a permission.'),
    notOnSignal => say('The recipient does not use Signal.'),
    safetyNumberChanged => say(
      'The safety number of the recipient has changed. Trust it in '
      'signal-cli.',
    ),
    refused when details.isEmpty => say('The messenger refused the message.'),
    refused => say('The messenger refused the message. Details: {details}', {
      'details': details,
    }),
    noChannel => say('This messenger is not set up.'),
    unexpected => say('The messenger had an unexpected problem.'),
  };
}
