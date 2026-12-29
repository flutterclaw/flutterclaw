import 'dart:io';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_native/fc_native.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'spoken_text.dart';
import 'voice_engine.dart';

final _log = Logger('phone.synthesis');

/// The voice of the user writing into a file, for voice messages and for the
/// sound files of an agent.
final class PhoneSpeechSynthesis implements SpeechSynthesis {
  PhoneSpeechSynthesis(this._native, {required this._choice});

  final NativeSpeechFile _native;

  /// What the user has chosen for reading aloud, asked anew every time.
  final VoiceChoice Function() _choice;

  @override
  Future<List<int>?> synthesize(
    String text, {
    String? language,
    bool prefersOpus = false,
    CancelToken? cancel,
  }) async {
    final spoken = spokenParts(text).join('\n');
    if (spoken.isEmpty || (cancel?.isCancelled ?? false)) return null;
    final choice = _choice();
    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp('speech');
      final folder = directory.path;
      Future<List<int>> write(String name, {bool opus = false}) async {
        final file = File('$folder/$name');
        await _native.write(
          spoken,
          file.path,
          // A voice of the user's language cannot read another one.
          voiceId: language == null ? choice.voiceId : null,
          language: language ?? choice.language,
          speed: choice.speed,
          opus: opus,
        );
        return await file.readAsBytes();
      }

      List<int>? sound;
      if (prefersOpus) {
        try {
          sound = await write('speech.ogg', opus: true);
          if (!isOgg(sound)) sound = null;
        } on NativeException catch (error) {
          _log.info('The phone writes no Opus: $error');
        }
        if (cancel?.isCancelled ?? false) return null;
      }
      sound ??= await write('speech.m4a');
      return cancel?.isCancelled ?? false ? null : sound;
    } on NativeException catch (error) {
      _log.info('The phone did not say a text into a file: $error');
      return null;
    } on FileSystemException catch (error) {
      _log.warning('No file for what was to be said: ${error.osError}');
      return null;
    } finally {
      if (directory != null && directory.existsSync()) {
        await directory.delete(recursive: true);
      }
    }
  }
}
