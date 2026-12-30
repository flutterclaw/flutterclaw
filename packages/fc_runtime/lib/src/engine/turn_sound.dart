import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../services/media/media_models.dart';
import 'accounting.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.sound');

/// Writes down what is said in the recordings of a message, for a model that
/// does not hear.
final class TurnSound {
  TurnSound(this._turn);

  final Turn _turn;

  /// What the agent is to tell the user when a recording stayed unheard for a
  /// reason that the user can change. Every one contains [asksToTell].
  String? hint;

  static const String asksToTell =
      'Tell the user so, and in one sentence what helps:';

  /// Companies the user can be told to connect. Not all are offered in every
  /// country.
  String get _able => _turn.kernel.host.status.isInMainlandChina
      ? 'Groq, Mistral or OpenRouter'
      : 'OpenAI, Groq, Mistral or Google Gemini';

  String get _nothingSetUp =>
      '[System note: Nothing is set up that can write down recordings, so you '
      'cannot hear this one. $asksToTell an account in the AI providers of the '
      'app that can, such as $_able.]';
  static const String _isOff =
      '[System note: Writing down recordings is turned off, so you cannot hear '
      'this one. $asksToTell turning it on in the settings of the app.]';

  String _isUnfit(MediaPart file) {
    final wider = _turn.kernel.host.status.isInMainlandChina
        ? 'OpenRouter'
        : 'Google Gemini';
    return '[System note: The connected accounts do not take a recording of '
        'this kind or size (${file.mimeType}). $asksToTell an account of '
        '$wider, which takes most kinds, or a shorter recording.]';
  }

  /// [files] with the text of the recordings among them. [onHeard] gets the
  /// files after each one, so that nothing is paid twice when the turn ends
  /// early.
  Future<List<MediaPart>> read(
    List<MediaPart> files, {
    required void Function(List<MediaPart> files) onHeard,
  }) async {
    final kernel = _turn.kernel;
    final own = _turn.models.firstOrNull;
    final model = own == null ? null : kernel.models.info(own);
    final result = [...files];
    for (final (index, file) in files.indexed) {
      if (!file.isAudio || file.transcript != null) continue;
      if (model?.reads(file) ?? false) continue;
      _turn.feed.status('files', kernel.say('Turning the recording into text'));
      final text = await _write(file);
      _turn.cancel.throwIfCancelled();
      if (text == null) continue;
      result[index] = file.withTranscript(text);
      onHeard(result);
    }
    return result;
  }

  Future<String?> _write(MediaPart file) async {
    final kernel = _turn.kernel;
    if (!kernel.setting('stt.enabled', true)) {
      hint ??= _isOff;
      return null;
    }
    final language = kernel.setting('stt.language', '').trim().toLowerCase();
    final own = _turn.models.firstOrNull;
    final models = mediaModelsFor(kernel, MediaTask.transcribe, own: own);
    final guessed = guessedEars(kernel, own: own);
    for (final model in [...models, ...guessed]) {
      if (!model.reads(file)) continue;
      try {
        final done = await kernel.llm.transcribe(
          TranscriptionRequest(
            model: model.ref,
            sound: file,
            language: language.isEmpty ? null : language,
            isGuess: guessed.contains(model),
            cancel: _turn.cancel,
          ),
        );
        kernel.store.transaction(
          () => bookUsage(
            kernel,
            sessionId: _turn.sessionId,
            model: model.ref,
            usage: done.usage,
            costUsd: done.costUsd ?? _priceOf(model, done.usage),
          ),
        );
        return done.text;
      } on LlmException catch (error) {
        if (_turn.cancel.isCancelled) throw const CancelledException();
        noteDeafServer(
          kernel,
          model.ref,
          error,
          isGuess: guessed.contains(model),
        );
        // The next account may do better.
        _log.info('A recording was not written down: $error');
      }
    }
    final onPhone = await _turn.cancel.race(
      kernel.host.transcribe(
        file.blob.path,
        mimeType: file.mimeType,
        language: language.isEmpty ? null : language,
        cancel: _turn.cancel,
      ),
    );
    if (onPhone == null) {
      // A server that was only tried counts for nothing, and one that is left out
      // for now is set up all the same.
      final setUp = mediaModelsFor(
        kernel,
        MediaTask.transcribe,
        withLeftOut: true,
      );
      if (setUp.isEmpty) {
        hint ??= _nothingSetUp;
      } else if (!setUp.any((model) => model.reads(file))) {
        hint ??= _isUnfit(file);
      }
    }
    return onPhone?.trim();
  }

  /// A model that hears is paid like for any answer. For others zero tokens
  /// would look as if it had been free.
  double? _priceOf(MediaModel model, LlmUsage usage) => usage.total == 0
      ? null
      : costOf(_turn.kernel.models.info(model.ref), usage);
}
