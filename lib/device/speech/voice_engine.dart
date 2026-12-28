import 'package:flutter/foundation.dart';

import '../../app/services/speech.dart';

/// How something is read.
@immutable
final class VoiceChoice {
  const VoiceChoice({required this.language, this.voiceId, this.speed = 1});

  /// The id of a [Voice]. Null is the voice of the system for [language].
  final String? voiceId;

  /// Such as `de-DE`. Where there is no such voice, one that is close is taken.
  final String language;

  /// As a factor.
  final double speed;
}

/// The one voice of the system. Reads what it is given one after the other
/// and without a gap.
abstract interface class VoiceEngine {
  set listener(VoiceListener? value);

  /// Hands over [text]. Completes when the system has it, long before it is
  /// said.
  ///
  /// Throws a [SpeechUnavailable] where there is no voice, or none for the
  /// language.
  Future<void> add(String text, VoiceChoice choice);

  /// Stops at once and forgets what was given. The listener hears nothing about
  /// those any more.
  Future<void> stop();

  Future<List<Voice>> voices();
}

/// What happens to the texts of a [VoiceEngine], in their order: each one starts
/// and then ends or fails, or fails before it starts.
abstract interface class VoiceListener {
  void onStart();

  /// A word of [length] letters is said now. Not every voice tells.
  void onWord(int length);
  void onEnd();
  void onFail(SpeechObstacle obstacle);
}

/// The one of [offered] that comes closest to [wanted], or null when none is in
/// the same language.
String? closestLanguage(String wanted, Iterable<String> offered) {
  // Recognizers say `cmn` for Mandarin, voices say `zh`.
  String plain(String tag) =>
      tag.replaceAll('_', '-').toLowerCase().replaceFirst(_mandarin, 'zh');
  final [language, ...places] = plain(wanted).split('-');
  String? best;
  var most = 0;
  for (final tag in offered) {
    final [its, ...others] = plain(tag).split('-');
    if (its != language) continue;
    final shared = others.where(places.contains).length;
    final fit = shared * 4 - others.length;
    if (best == null || fit > most) (best, most) = (tag, fit);
  }
  return best;
}

final RegExp _mandarin = RegExp(r'^cmn\b');
