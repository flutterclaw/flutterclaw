import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';

/// Connects texts that are being written with what shows them.
///
/// Nothing passes while the chat is not on the screen; what was missed is there
/// when the user comes back.
final class LiveTexts {
  final Map<LiveText, _Follower> _all = Map.identity();
  bool _isPaused = false;

  FcReplyStream of(LiveText text) =>
      (_all[text] ??= _Follower(text, isPaused: _isPaused)).stream;

  set isPaused(bool value) {
    if (_isPaused == value) return;
    _isPaused = value;
    for (final follower in _all.values) {
      follower.isPaused = value;
    }
  }

  /// Forgets texts that are complete and all those that are not among [texts].
  void keepOnly(Iterable<LiveText> texts) {
    final kept = Set<LiveText>.identity()..addAll(texts);
    _all.removeWhere((text, follower) {
      if (kept.contains(text)) return false;
      follower.close();
      return true;
    });
  }

  void close() => keepOnly(const []);
}

final class _Follower {
  _Follower(this._text, {required this._isPaused})
    : stream = FcReplyStream(text: _text.text) {
    _text.isDone
        ? stream.finish()
        : _changes = _text.changes.listen(_onChange, onDone: _onDone);
  }

  final LiveText _text;
  final FcReplyStream stream;
  StreamSubscription<TextChange>? _changes;
  bool _isPaused;

  set isPaused(bool value) {
    _isPaused = value;
    if (value || stream.done) return;
    final shown = stream.text;
    final whole = _text.text;
    whole.startsWith(shown)
        ? stream.add(whole.substring(shown.length))
        : stream.replace(whole);
  }

  void _onChange(TextChange change) {
    if (_isPaused) return;
    switch (change) {
      case TextAdded(:final piece):
        stream.add(piece);
      case TextReplaced(:final whole):
        stream.replace(whole);
    }
  }

  void _onDone() => stream.finish(_text.text);

  void close() => unawaited(_changes?.cancel());
}
