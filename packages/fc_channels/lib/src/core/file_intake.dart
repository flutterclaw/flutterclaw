import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'text.dart';

final Logger _log = Logger('fc.channels.files');

/// Downloads the files of messages that were accepted.
final class FileIntake {
  const FileIntake(this._runtime);

  static const int maxBytes = 25 << 20;
  static const int maxBytesMetered = 5 << 20;

  final ClawRuntime _runtime;

  /// Stores [files]. What is too large or cannot be fetched is described in
  /// `missing` for the model, so that the agent can say so. Throws a
  /// [CancelledException] when [cancel] fires, because the files are then still
  /// waiting on the service.
  ///
  /// Without [areByAuthor] they belong to a message that the author only
  /// answers. What is said in them is then no message of theirs.
  Future<({List<Attachment> attachments, List<String> missing})> fetch(
    List<IncomingFile> files, {
    required CancelToken cancel,
    bool areByAuthor = true,
  }) async {
    final attachments = <Attachment>[];
    final missing = <String>[];
    for (final file in files) {
      final isMetered = _runtime.host.status.isMetered;
      final limit = isMetered ? maxBytesMetered : maxBytes;
      final tooLarge =
          'larger than the limit of ${limit >> 20} MB'
          '${isMetered ? ' on mobile data' : ''}';
      if ((file.bytes ?? 0) > limit) {
        missing.add(_describe(file, tooLarge));
        continue;
      }
      try {
        final stored = await cancel.race(
          _runtime.media.import(
            _within(limit, file.open(cancel), cancel),
            name: file.name,
            mimeType: file.mimeType,
          ),
        );
        attachments.add(
          file.isVoiceNote && areByAuthor ? stored.asVoiceNote() : stored,
        );
      } on _TooLarge {
        missing.add(_describe(file, tooLarge));
      } on RuntimeRefusal catch (refusal) {
        // The next message would fare no better: this one stays on the service
        // until there is space again.
        if (refusal.reason == RefusalReason.storageUnavailable) rethrow;
        missing.add(_describe(file, 'it could not be read'));
      } on Object catch (error, stack) {
        cancel.throwIfCancelled();
        _log.log(
          error is Error ? Level.SEVERE : Level.INFO,
          'A file could not be downloaded: ${error.runtimeType}',
          null,
          error is Error ? stack : null,
        );
        missing.add(_describe(file, 'the download failed'));
      }
    }
    return (attachments: attachments, missing: missing);
  }

  static Stream<List<int>> _within(
    int limit,
    Stream<List<int>> bytes,
    CancelToken cancel,
  ) async* {
    var received = 0;
    await for (final chunk in bytes) {
      cancel.throwIfCancelled();
      received += chunk.length;
      if (received > limit) throw const _TooLarge();
      yield chunk;
    }
    cancel.throwIfCancelled();
  }

  static String _describe(IncomingFile file, String reason) =>
      '${describeFile(file)}: $reason';
}

/// Names [file] for the model.
String describeFile(IncomingFile file) {
  final size = file.bytes;
  return [
    if (file.isVoiceNote) 'voice note ',
    '"${label(file.name, 100)}" (${file.mimeType}',
    if (size != null) ', ${(size / (1 << 20)).toStringAsFixed(1)} MB',
    ')',
  ].join();
}

final class _TooLarge implements Exception {
  const _TooLarge();
}
