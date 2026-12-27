import 'dart:async';

import 'package:fc_client/fc_client.dart';

import 'spoken.dart';

/// Finds the sentences of an agent in the timeline, each once, as early as
/// possible.
final class AnswerReader {
  AnswerReader({
    required this.words,
    required this.files,
    required this.onSentences,
  });

  final SpokenWords words;

  /// "Two files are in the chat."
  final String Function(int count) files;
  final void Function(List<String> sentences) onSentences;

  final Map<String, _Reading> _readings = {};

  /// [items] are those since the user began to talk.
  void look(Iterable<TimelineItem> items) {
    for (final item in items) {
      switch (item) {
        case AgentReply(:final id, :final text, :final live, files: final made):
          final reading = _readings[id] ??= _Reading(words, onSentences);
          if (live != null) {
            reading.follow(live);
          } else {
            reading.finish(text);
            if (made.isNotEmpty) reading.mention(files(made.length));
          }
        case Work(:final entries):
          for (final entry in entries) {
            if (entry case Interim(:final id, :final text)) {
              (_readings[id] ??= _Reading(words, onSentences)).finish(text);
            }
          }
        default:
      }
    }
  }

  /// The user does not want to hear the rest of what there is.
  void skip() {
    for (final reading in _readings.values) {
      reading.skip();
    }
  }
}

/// One text that is read once.
final class _Reading {
  _Reading(this._words, this._onSentences);

  final SpokenWords _words;
  final void Function(List<String> sentences) _onSentences;

  late Spoken _spoken = Spoken(_words);
  String _seen = '';

  /// Sentences that were given out, and those of [_spoken] to leave out because
  /// they were given out before the text changed.
  int _given = 0;
  int _again = 0;

  LiveText? _live;
  StreamSubscription<TextChange>? _changes;
  bool _isDone = false;
  bool _isSkipped = false;
  bool _hasMentioned = false;

  void follow(LiveText live) {
    if (_isDone || _live == live) return;
    _live = live;
    unawaited(_changes?.cancel());
    _changes = live.changes.listen(
      (_) => _take(live.text),
      onDone: () => finish(live.text),
    );
    _take(live.text);
    if (live.isDone) finish(live.text);
  }

  void finish(String text) {
    if (_isDone) return;
    _take(text);
    _give(_spoken.finish());
    _end();
  }

  /// Says once what came with the text.
  void mention(String sentence) {
    if (_isSkipped || _hasMentioned) return;
    _hasMentioned = true;
    _onSentences([sentence]);
  }

  void _take(String text) {
    if (_isDone) return;
    if (!text.startsWith(_seen)) {
      _spoken = Spoken(_words);
      _again = _given;
      _seen = '';
    }
    final piece = text.substring(_seen.length);
    _seen = text;
    _give(_spoken.add(piece));
  }

  void _give(List<String> sentences) {
    final known = sentences.length < _again ? sentences.length : _again;
    _again -= known;
    final fresh = sentences.sublist(known);
    if (fresh.isEmpty) return;
    _given += fresh.length;
    _onSentences(fresh);
  }

  void skip() {
    _isSkipped = true;
    _end();
  }

  void _end() {
    _isDone = true;
    unawaited(_changes?.cancel());
    _changes = null;
  }
}
