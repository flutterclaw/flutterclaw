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

  /// Whether any recording stayed unheard because nothing can write it down.
  bool lacksHelp = false;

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
      _turn.feed.status(
        'files',
        kernel.say('Writing down what is said in the recording'),
      );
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
      lacksHelp = true;
      return null;
    }
    final language = kernel.setting('stt.language', '').trim().toLowerCase();
    final models = mediaModelsFor(kernel, MediaTask.transcribe);
    for (final model in models) {
      if (!model.reads(file)) continue;
      try {
        final done = await kernel.llm.transcribe(
          TranscriptionRequest(
            model: model.ref,
            sound: file,
            language: language.isEmpty ? null : language,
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
        // The next account may do better.
        _log.info('A recording was not written down: $error');
      }
    }
    final onPhone = await _turn.cancel.race(
      kernel.host.transcribe(
        file.blob.path,
        mimeType: file.mimeType,
        language: language.isEmpty ? null : language,
      ),
    );
    lacksHelp |= onPhone == null && models.isEmpty;
    return onPhone?.trim();
  }

  /// A model that hears is paid like for any answer. For others zero tokens
  /// would look as if it had been free.
  double? _priceOf(MediaModel model, LlmUsage usage) => usage.total == 0
      ? null
      : costOf(_turn.kernel.models.info(model.ref), usage);
}
