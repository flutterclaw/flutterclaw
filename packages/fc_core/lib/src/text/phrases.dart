import 'package:meta/meta.dart';

import 'local_formats.dart';

/// What people read, in their language.
///
/// The code keeps the English sentence where it is used, and the sentence is
/// also the key of its translation:
///
///     say('Add an event to your calendar')
///     say('New title: {title}', {'title': quoted(title)})
///
/// The object that has them is always called `say`, with a sentence written out
/// in the call: `dart run tool/words.dart` finds the sentences that way. Only
/// whole lines or sentences are phrases, because no other language puts pieces
/// together like English.
///
/// It never changes and can be sent to another isolate. The user can change the
/// language at any time, so whoever lasts asks for the present one each time,
/// through a [PhrasesNow].
@immutable
final class Phrases {
  const Phrases({
    this.language = 'en',
    this._translations = const {},
    this.formats = const EnglishFormats(),
  });

  /// The BCP 47 tag, such as `de` or `zh-Hant`.
  final String language;

  /// By the English sentence.
  final Map<String, String> _translations;

  /// How days, times and numbers are written.
  final LocalFormats formats;

  static final RegExp _placeholder = RegExp(r'\{(\w+)\}');

  /// [english] in the language of the user, with [values] in the place of their
  /// names in braces.
  ///
  /// A sentence without a translation is said in English, and so is one whose
  /// translation has lost a value: on a card, nothing may be missing. Values are
  /// put in as they are, also when they contain braces, and numbers in the way
  /// of the language. In one written from right to left, each text is set off,
  /// so that it cannot turn the line around.
  String call(String english, [Map<String, Object> values = const {}]) {
    final translated = _translations[english];
    final sentence = translated == null || !_hasAll(translated, values)
        ? english
        : translated;
    if (values.isEmpty) return sentence;
    return sentence.replaceAllMapped(_placeholder, (match) {
      final value = values[match[1]];
      assert(value != null, 'No value for ${match[0]} of "$english"');
      return switch (value) {
        null => match[0]!,
        final num number => formats.number(number),
        _ => setOff('$value'),
      };
    });
  }

  /// [items] with what stands between the parts of a list, such as `, `.
  String list(Iterable<String> items) {
    final say = this;
    final between = say('{first}, {second}').replaceAll(_placeholder, '');
    return items.map(setOff).join(between);
  }

  static bool _hasAll(String sentence, Map<String, Object> values) =>
      values.keys.every((name) => sentence.contains('{$name}'));

  bool get isRightToLeft =>
      _rightToLeft.contains(language.split(RegExp('[-_]')).first);

  static const Set<String> _rightToLeft = {
    'ar', 'ckb', 'dv', 'fa', 'he', 'ps', 'sd', 'ug', 'ur', 'yi', //
  };

  /// [value] so that its letters do not change the order of the line it is put
  /// into. Only languages written from right to left need that.
  String setOff(String value) => !isRightToLeft || value.isEmpty
      ? value
      // The end of a line ends it, so each line has its own.
      : value.split('\n').map(_setOffLine).join('\n');

  static String _setOffLine(String line) {
    final clean = withoutTurns(line);
    return clean.isEmpty || _isOnlyParts(clean) ? clean : '\u2068$clean\u2069';
  }

  /// Whether [line] is made of values that were set off before, with nothing but
  /// signs between them, such as a day, a comma and a time. They are in the order
  /// of the line around them. Closed in together they would not be: a line without
  /// letters of its own is read from left to right.
  static bool _isOnlyParts(String line) {
    var between = line;
    while (between.contains(_part)) {
      between = between.replaceAll(_part, '');
    }
    return between != line && !_moreThanSigns.hasMatch(between);
  }

  static final RegExp _part = RegExp('\u2068[^\u2068\u2069]*\u2069');
  static final RegExp _moreThanSigns = RegExp(r'[^\s\p{P}]', unicode: true);
}

/// The phrases in the language the user has chosen at that moment.
typedef PhrasesNow = Phrases Function();

/// English, for whoever is told nothing else.
Phrases inEnglish() => const Phrases();

/// [line] with the characters that turn the order of others written out, such as
/// `⟨U+202E⟩`. Values that were set off before, each between U+2068 and U+2069,
/// keep theirs: closed in like that they change nothing around them.
String withoutTurns(String line) {
  if (!_turn.hasMatch(line)) return line;
  final units = line.codeUnits;
  final kept = <int>{};
  final open = <int>[];
  for (final (index, unit) in units.indexed) {
    if (unit == 0x2068) {
      open.add(index);
    } else if (unit == 0x2069 && open.isNotEmpty) {
      kept.addAll([open.removeLast(), index]);
    }
  }
  return line.replaceAllMapped(
    _turn,
    (match) => kept.contains(match.start)
        ? match[0]!
        : '⟨U+${match[0]!.codeUnitAt(0).toRadixString(16).toUpperCase()}⟩',
  );
}

final RegExp _turn = RegExp('[\u202a-\u202e\u2066-\u2069]');
