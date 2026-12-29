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
  notOnWhatsApp,

  /// WhatsApp lets a new number write only to people who wrote to it.
  mustWriteFirst,

  /// The number of the owner is linked, and they neither added this person nor
  /// agreed to the message.
  notAdded,
  uploadFailed,

  /// The messenger, or this kind of message, has no such change.
  notThere,

  /// The message is gone, or its messenger does not let it be changed any more.
  tooLate,
  tooLongForOne,

  /// The messenger has other signs.
  otherSigns,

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
    notOnWhatsApp => say(
      'The recipient does not use WhatsApp, or the group does not exist any '
      'more.',
    ),
    mustWriteFirst => say(
      'WhatsApp does not let this number write to somebody new. The other '
      'person has to write first.',
    ),
    notAdded => say(
      'From your own number the agent writes only to people you have added, or '
      'when you have agreed to the message.',
    ),
    uploadFailed => say('A file could not be uploaded.'),
    notThere => say('The messenger cannot do that with this message.'),
    tooLate => say('The message is gone, or it is too late to change it.'),
    tooLongForOne => say('The text is too long for one message.'),
    otherSigns => say(
      'The messenger does not have this reaction. It has: {signs}',
      {'signs': details},
    ),
    refused when details.isEmpty => say('The messenger refused the message.'),
    refused => say('The messenger refused the message. Details: {details}', {
      'details': details,
    }),
    noChannel => say('This messenger is not set up.'),
    unexpected => say('The messenger had an unexpected problem.'),
  };
}
