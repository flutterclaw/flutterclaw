import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import 'session.dart';

/// [LlmException.code] of a turn that ended because it had taken too many steps.
const String stepLimitCode = 'step_limit';

/// [LlmException.code] of a turn that ended because every tool call of the model
/// was longer than it can write at once.
const String cutCallCode = 'cut_call';

/// [LlmException.code] of a turn that ended because nothing more could be stored.
const String noSpaceCode = 'no_space';

/// Whether trying again changes nothing until the user has done something.
bool needsUser(LlmFailure? failure) => const {
  LlmFailure.auth,
  LlmFailure.authPermanent,
  LlmFailure.keyRestricted,
  LlmFailure.billing,
  LlmFailure.regionBlocked,
  LlmFailure.modelNotFound,
  LlmFailure.modelEntitlement,
  LlmFailure.dataPolicy,
  LlmFailure.contentPolicy,
  LlmFailure.notConfigured,
}.contains(failure);

/// Why a model did not answer, for the user. What a provider says itself is in
/// English and full of its own terms, so it is only passed on when nothing else
/// is known.
String modelTrouble(LlmException error, Phrases say) =>
    _troubleOf(error.failure, error.message, say, code: error.code);

/// That a summary the user asked for could not be written, and why.
String summaryTrouble(LlmException error, Phrases say) => say(
  'Nothing was summarized, and the chat stays as it was. {reason}',
  {'reason': modelTrouble(error, say)},
);

/// The same for a message of the kind `failed_turn`.
String storedTrouble(MessageRecord row, Phrases say) =>
    _stored(row, say, details: row.text);

/// The same for another agent, which gets nothing that the provider itself has
/// said.
String troubleForModel(MessageRecord row) => _stored(row, const Phrases());

String _stored(MessageRecord row, Phrases say, {String? details}) {
  final name = row.displayData['failure'];
  if (name == 'interrupted') {
    return row.displayData['cause'] == 'thermal'
        ? say('The phone was too hot, so the agent stopped.')
        : say('The app was closed before the answer was complete.');
  }
  final failure = LlmFailure.values.asNameMap()[name] ?? LlmFailure.unknown;
  return _troubleOf(failure, details, say, code: row.displayData.str('code'));
}

String _troubleOf(
  LlmFailure failure,
  String? details,
  Phrases say, {
  String? code,
}) => switch (failure) {
  LlmFailure.auth || LlmFailure.authPermanent => say(
    'The AI provider does not accept the sign-in any more. The key may have '
    'expired.',
  ),
  LlmFailure.keyRestricted => say(
    'The key is not allowed to do this. Change its permissions at the AI '
    'provider, or use another key.',
  ),
  LlmFailure.billing => say('There is no credit left at the AI provider.'),
  LlmFailure.rateLimit || LlmFailure.upstreamRateLimit => say(
    'The limit of the AI provider is reached. This passes by itself after some '
    'time.',
  ),
  LlmFailure.overloaded || LlmFailure.serverError => say(
    'The AI provider is overloaded. This usually passes within a minute.',
  ),
  LlmFailure.timeout => say('The AI provider took too long.'),
  LlmFailure.network ||
  LlmFailure.tls => say('The AI provider cannot be reached.'),
  LlmFailure.contextOverflow => say(
    'This chat has become too long. Summarize the older messages, or '
    'continue in a new chat.',
  ),
  LlmFailure.payloadTooLarge ||
  LlmFailure.imageTooLarge => say('What was sent is too large for the model.'),
  LlmFailure.imageCorrupt ||
  LlmFailure.imageRefused => say('The model cannot read a picture.'),
  LlmFailure.modelNotFound || LlmFailure.modelEntitlement => say(
    'This model cannot be used. It does not exist any more, or the account may '
    'not use it.',
  ),
  LlmFailure.regionBlocked ||
  LlmFailure.upstreamBlocked ||
  LlmFailure.dataPolicy => say('The AI provider does not allow this request.'),
  LlmFailure.contentPolicy => say(
    'The AI provider did not want to answer this. Say it in other words, '
    'or ask another model.',
  ),
  LlmFailure.notConfigured => switch (code) {
    phoneModelNoneCode => say(
      'This phone has no AI of its own. Choose another model.',
    ),
    phoneModelOffCode => say(
      'The AI of this phone is turned off. Turn it on in the settings of the '
      'phone, or choose another model.',
    ),
    phoneModelMissingCode => say(
      'The AI of this phone is not downloaded yet. Download it under AI '
      'account, or choose another model.',
    ),
    phoneModelLoadingCode => say(
      'The phone is still downloading its AI. Try again in a few minutes.',
    ),
    phoneModelBackgroundCode => say(
      'The AI of this phone only answers while FlutterClaw is on the screen. '
      'Open the app, or choose another model for messages that come in the '
      'meantime.',
    ),
    phoneModelLanguageCode => say(
      'The AI of this phone does not speak this language. Choose another model.',
    ),
    _ => say('No AI account is connected.'),
  },
  LlmFailure.incompleteResponse when code == stepLimitCode => say(
    'The agent stopped without an answer. It used all its steps, or only '
    'repeated itself.',
  ),
  LlmFailure.incompleteResponse when code == cutCallCode => say(
    'The last step was not done: it was longer than this model can write at '
    'once. Ask for it in smaller parts, or choose another model.',
  ),
  LlmFailure.incompleteResponse => say('The model did not finish its answer.'),
  LlmFailure.unknown when code == noSpaceCode => say(
    'The phone is full. Delete something you do not need, then try again.',
  ),
  LlmFailure.formatError ||
  LlmFailure.replayInvalid ||
  LlmFailure.reasoningMandatory ||
  LlmFailure.toolsUnsupported ||
  LlmFailure.cancelled ||
  LlmFailure.unknown =>
    details == null
        ? 'Something went wrong.'
        : say('Something went wrong. Details: {details}', {'details': details}),
};
