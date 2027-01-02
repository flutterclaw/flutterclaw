import 'package:logging/logging.dart';

final Logger _log = Logger('fc.llm.answer');

/// What servers say when the answer and the conversation fill the window.
const String fullWindowReason = 'model_context_window_exceeded';

/// What servers say that look for loops themselves (vLLM, tabbyAPI, Kimi).
const Set<String> loopReasons = {'repetition', 'repeat'};

const Set<String> _brokenOff = {
  'error',
  'error_finish',
  'network_error',
  'network-error',
  'insufficient_system_resource',
  'aborted',
  'abort',
};

/// Whether a provider says with [reason], in small letters, that it failed in
/// the middle of the answer. That is no end but a broken connection: what came
/// is no answer, and no call of it may run, not even a whole one.
bool isBrokenOff(String reason) => _brokenOff.contains(reason);

const String brokenOffMessage = 'The provider failed while writing the answer.';

final Set<String> _reported = {};
final RegExp _isWord = RegExp(r'^[\w-]{1,40}$');

/// Notes a [reason] that nobody here knows, once. It is logged only when it is
/// a word, because a strange server could put anything there.
void reportUnknownReason(String reason) {
  if (_reported.length >= 50 || !_isWord.hasMatch(reason)) return;
  if (_reported.add(reason)) _log.info('Unknown finish reason: $reason');
}
