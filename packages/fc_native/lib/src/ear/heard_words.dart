import 'dart:convert';

/// Puts together what TinyASR says about one piece of sound.
final class HeardWords {
  final StringBuffer _kept = StringBuffer();

  /// Words that may still change.
  String _open = '';

  String get text => '$_kept$_open'.trim();

  /// Of live sound: a list of events. A `partial` takes the place of the one
  /// before, and what a `commit` holds stays.
  void addEvents(String json) {
    for (final event in jsonDecode(json) as List) {
      switch (event) {
        case {'type': 'commit', 'words': final List<Object?> words}:
          _kept.write(_joined(words));
          _open = '';
        case {
          'type': 'partial',
          'open': final List<Object?> open,
          'tail': final List<Object?> tail,
        }:
          _open = _joined(open) + _joined(tail);
      }
    }
  }

  /// Of a recording: a list of words, which stay.
  void addWords(String json) =>
      _kept.write(_joined(jsonDecode(json) as List<Object?>));

  /// With a space before every word, but for languages that have none.
  static String _joined(List<Object?> words) => [
    for (final word in words)
      if (word case {'text': final String text})
        word['join'] == true ? text : ' $text',
  ].join();
}
