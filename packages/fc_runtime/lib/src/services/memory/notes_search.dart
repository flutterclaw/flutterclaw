import 'dart:math';

import '../shared/names.dart';
import 'memory_text.dart';
import 'older_notes.dart';

/// What a file says about something. [isWhole] tells whether every word that was
/// looked for is in [text].
typedef NotesMatch = ({NotesFile file, String text, bool isWhole});

/// The files of [notes] that mention [query], each with the place that says the
/// most about it. The best come first, and of equal ones the newest. Notes of a
/// day before [after], and of [before] or later, are left out.
List<NotesMatch> searchNotes(
  OlderNotes notes,
  String query, {
  DateTime? after,
  DateTime? before,
}) {
  final words = _wordsOf(query);
  final places = [
    for (final file in notes.files)
      if (file.day == null ||
          (after == null || !file.day!.isBefore(after)) &&
              (before == null || file.day!.isBefore(before)))
        for (final text in _notesIn(notes.read(file)))
          (file: file, text: text, has: _in(_plain(text), words)),
  ];
  // A word that is everywhere, such as "the", says little about a place.
  final uses = {
    for (final word in words)
      word: places.where((place) => place.has.contains(word)).length,
  };
  double worthOf(Set<_Word> has) => has.length == words.length
      ? double.infinity
      : has.fold(0, (sum, word) => sum + 1 / uses[word]!);

  final best = <NotesFile, ({double worth, String text, Set<_Word> has})>{};
  for (final (:file, :text, :has) in places) {
    final worth = worthOf(has);
    if (has.isNotEmpty && worth > (best[file]?.worth ?? 0)) {
      best[file] = (worth: worth, text: text, has: has);
    }
  }
  final found = best.entries.toList()
    ..sort(
      (a, b) => switch (b.value.worth.compareTo(a.value.worth)) {
        0 => dayOf(b.key).compareTo(dayOf(a.key)),
        final order => order,
      },
    );
  return [
    for (final MapEntry(key: file, value: (:worth, :text, :has)) in found)
      (file: file, text: _around(text, has), isWhole: worth.isInfinite),
  ];
}

/// The day of [file]. One without a day is older than all others.
DateTime dayOf(NotesFile file) => file.day ?? DateTime.utc(0);

final RegExp _heading = RegExp(r'#{1,6}[ \t]+([^\n]*)');

/// Every paragraph of [text], with the heading it stands under. Version 1 wrote
/// the time of a note as its heading.
Iterable<String> _notesIn(String text) sync* {
  var heading = '';
  for (var block in normalizeLines(text).split(RegExp(r'\n[ \t]*\n'))) {
    block = block.trim();
    if (_heading.matchAsPrefix(block) case final match?) {
      heading = match[1]!.trim();
      block = block.substring(match.end).trim();
    }
    if (block.isNotEmpty) yield heading.isEmpty ? block : '$heading: $block';
  }
}

/// [text] for comparing, also when the accents stand behind their letters.
String _plain(String text) => plainLetters(text.replaceAll(_accents, ''));

final RegExp _accents = RegExp('[\u0300-\u036f]');

const int _maxShown = 400;

/// [text], or what stands around the first of [words] in it.
String _around(String text, Set<_Word> words) {
  final letters = text.runes.toList();
  if (letters.length <= _maxShown) return text;
  final plain = _plain(text);
  final place = words.map((word) => word.placeIn(plain)).reduce(min);
  final before = plain.substring(0, place).runes.length;
  final start = (before - _maxShown ~/ 4).clamp(0, letters.length - _maxShown);
  final end = start + _maxShown;
  return '${start == 0 ? '' : '…'}'
      '${String.fromCharCodes(letters, start, end)}'
      '${end == letters.length ? '' : '…'}';
}

List<_Word> _wordsOf(String query) => [
  for (final text in {
    for (final match in RegExp(
      r'"([^"]+)"|[\p{L}\p{N}_]+',
      unicode: true,
    ).allMatches(_plain(query)))
      (match[1] ?? match[0]!).trim(),
  })
    if (text.isNotEmpty) _Word(text),
];

/// Those of [words] that are in [plain].
Set<_Word> _in(String plain, List<_Word> words) => {
  for (final word in words)
    if (word.placeIn(plain) >= 0) word,
};

/// A word to look for, or an exact phrase.
final class _Word {
  _Word(String text)
    : _pattern = text.length > 3 || text.contains(_unspaced)
          ? text
          // A short one is a part of many others.
          : RegExp(
              '(?<![\\p{L}\\p{N}])${RegExp.escape(text)}(?![\\p{L}\\p{N}])',
              unicode: true,
            );

  /// Scripts without spaces between words.
  static final RegExp _unspaced = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}'
    r'\p{Script=Hangul}\p{Script=Thai}]',
    unicode: true,
  );

  final Pattern _pattern;

  /// Where it begins in [plain], or -1.
  int placeIn(String plain) => plain.indexOf(_pattern);
}
