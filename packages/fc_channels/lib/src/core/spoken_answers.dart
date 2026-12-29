import 'dart:async';

import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'chat_origin.dart';
import 'work_guard.dart';

final _log = Logger('fc.channels.voice');

/// Says the answer to a voice note aloud as well, in the chats whose channel
/// has that turned on.
///
/// The written answer is stored by the runtime with the turn. The spoken one
/// comes on top, and is left out when the phone cannot make it.
final class SpokenAnswers {
  SpokenAnswers(
    this._runtime, {
    required this._origins,
    required this._isWanted,
    required this._needsOpus,
    required this._guard,
  });

  /// A longer answer is better read than heard.
  static const int _longest = 3000;

  final ClawRuntime _runtime;
  final ChatOrigins _origins;
  final bool Function(String channel) _isWanted;
  final bool Function(String channel) _needsOpus;
  final WorkGuard _guard;

  void on(RuntimeEvent event) {
    if (event is! TurnCompleted || event.status != TurnStatus.complete) return;
    final text = event.text.trim();
    if (text.isEmpty || text.length > _longest) return;
    // The agent has said it itself.
    if (event.media.any((part) => part.mimeType.startsWith('audio/'))) return;
    final admission = _runtime.prompts.find(event.admissionId);
    if (admission == null || admission.isHidden) return;
    final origin = _origins.of(admission);
    if (origin == null || !origin.isSpoken || !_isWanted(origin.channel)) {
      return;
    }
    unawaited(_guard.during(() => _say(origin, event.sessionId, text)));
  }

  Future<void> _say(ChatOrigin origin, String sessionId, String text) async {
    final voice = _runtime.host.speechSynthesis;
    if (voice == null) return;
    try {
      final sound = await voice.synthesize(
        text,
        prefersOpus: _needsOpus(origin.channel),
      );
      if (sound == null) return;
      final isOpus = isOgg(sound);
      final stored = await _runtime.media.import(
        Stream.value(sound),
        name: isOpus ? 'voice.ogg' : 'voice.m4a',
        mimeType: isOpus ? 'audio/ogg' : 'audio/mp4',
      );
      await _runtime.deliveries.enqueue(
        OutgoingMessage(
          target: origin.target,
          text: '',
          media: [
            MediaPart(
              mimeType: stored.mimeType,
              blob: stored.blob,
              name: stored.name,
            ),
          ],
        ),
        sessionId: sessionId,
      );
    } on Exception catch (error) {
      // The answer itself is on its way in writing.
      _log.warning('An answer was not spoken: ${error.runtimeType}');
    }
  }
}
