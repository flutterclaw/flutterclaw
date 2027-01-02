import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'text.dart';

final Logger _log = Logger('fc.channels.files');

/// Downloads the files of messages that were accepted.
final class FileIntake {
  const FileIntake(this._runtime, this._clock);

  static const int maxBytes = 25 << 20;
  static const int maxBytesMetered = 5 << 20;

  /// What a dropped connection spoils is fetched again from the start, after
  /// these waits.
  static const List<Duration> _waits = [
    Duration(seconds: 2),
    Duration(seconds: 5),
  ];

  /// The chat waits for the files, so nothing is fetched again when they have
  /// taken this long already.
  static const Duration _patience = Duration(minutes: 1);

  final ClawRuntime _runtime;
  final Clock _clock;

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
    final latest = _clock.elapsed() + _patience;
    for (final file in files) {
      try {
        final stored = await _import(file, cancel, latest);
        attachments.add(
          file.isVoiceNote && areByAuthor ? stored.asVoiceNote() : stored,
        );
      } on FileTooLarge catch (limit) {
        missing.add(_describe(file, limit.reason));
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

  Future<Attachment> _import(
    IncomingFile file,
    CancelToken cancel,
    Duration latest,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final limit = _limitOf(file);
      if ((file.bytes ?? 0) > limit.bytes) throw limit;
      try {
        return await cancel.race(
          _runtime.media.import(
            _within(limit, file.open(cancel), cancel),
            name: file.name,
            mimeType: file.mimeType,
          ),
        );
      } on Exception catch (error) {
        cancel.throwIfCancelled();
        if (!_mayPass(error) ||
            attempt == _waits.length ||
            _clock.elapsed() + _waits[attempt] > latest) {
          rethrow;
        }
        _log.info('A file is fetched again after ${error.runtimeType}');
      }
      await cancel.delay(_waits[attempt]);
    }
  }

  /// What applies to [file] now. The limit of its service comes first when
  /// [file] is above it, because a better network would not help.
  FileTooLarge _limitOf(IncomingFile file) {
    final isMetered = _runtime.host.status.isMetered;
    final bytes = isMetered ? maxBytesMetered : maxBytes;
    final service = file.limit;
    if (service != null &&
        (service.bytes < bytes || (file.bytes ?? 0) > service.bytes)) {
      return service;
    }
    return FileTooLarge(
      bytes,
      'larger than the limit of ${bytes >> 20} MB'
      '${isMetered ? ' on mobile data' : ''}',
    );
  }

  static bool _mayPass(Exception error) => switch (error) {
    ServiceUnreachable(:final isLasting) => !isLasting,
    IOException() || TimeoutException() => true,
    _ => false,
  };

  static Stream<List<int>> _within(
    FileTooLarge limit,
    Stream<List<int>> bytes,
    CancelToken cancel,
  ) async* {
    var received = 0;
    await for (final chunk in bytes) {
      cancel.throwIfCancelled();
      received += chunk.length;
      if (received > limit.bytes) throw limit;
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
