import 'dart:math' show max;

import '../services/shared/names.dart';

/// Which texts a search reads.
enum SearchRoute {
  /// The index of words.
  words,

  /// The index of all parts with three letters, for scripts without spaces
  /// between words, words with signs between their letters, and words inside
  /// others.
  parts,

  /// Every message. Such scripts have words of one or two letters, which are in
  /// no index.
  scan,
}

/// What somebody typed into a search: words that all have to occur, "exact
/// phrases", and OR between what may take the place of each other.
final class SearchWords {
  const SearchWords._(
    this.groups, {
    this.isLoose = false,
    this.isInside = false,
    this.leftOut = const [],
  });

  const SearchWords.none() : this._(const []);

  factory SearchWords.of(String text) {
    final groups = <List<String>>[[]];
    final parts = _part.allMatches(text).take(_most).toList();
    for (final (index, part) in parts.indexed) {
      final isBetween = index > 0 && index < parts.length - 1;
      if (isBetween && part[0] == 'AND') continue;
      if (isBetween && part[0] == 'OR') {
        groups.add([]);
        continue;
      }
      final word = (part[1] ?? part[0]!).replaceAll(_edges, '');
      if (word.contains(_letter)) groups.last.add(word);
    }
    return SearchWords._([
      for (final group in groups)
        if (group.isNotEmpty) group,
    ]);
  }

  /// One of these has to occur with all its words.
  final List<List<String>> groups;

  /// Whether one word is enough.
  final bool isLoose;

  /// Whether each may also be a part of a longer word.
  final bool isInside;

  /// The short words that [loose] does not look for.
  final List<String> leftOut;

  bool get isEmpty => groups.isEmpty;

  /// The same for texts in which the words are parts of longer ones, such as
  /// "versicherung" of "Krankenversicherung". Null when that finds no more, and
  /// for short words, which are in many others by chance. Accents count here,
  /// because the index of parts has them.
  SearchWords? get inside =>
      isEmpty ||
          route != SearchRoute.words ||
          _all.any((word) => _lengthOf(word) < 4)
      ? null
      : SearchWords._(groups, isInside: true);

  /// The same for texts with only some of the words. Null when that finds no
  /// more.
  SearchWords? get loose {
    if (groups.every((group) => group.length == 1)) return null;
    final all = {
      for (final group in groups)
        for (final word in group)
          for (final part in word.contains(' ') ? [word] : word.split(_joint))
            if (part.contains(_letter)) part,
    }.toList();
    final telling = [
      for (final (index, word) in all.indexed)
        if (_isTelling(word, isFirst: index == 0)) word,
    ];
    return SearchWords._(
      [
        for (final word in telling.isEmpty ? all : telling) [word],
      ],
      isLoose: true,
      leftOut: [
        if (telling.isNotEmpty)
          for (final word in all)
            // A single letter is only the end of "mom's".
            if (word.length > 1 && !telling.contains(word)) word,
      ],
    );
  }

  /// Short words, such as "is" and "my", are in every text. A name or a number
  /// may be short as well. Scripts that leave out vowels or write them as signs
  /// have many telling words of three letters.
  static bool _isTelling(String word, {required bool isFirst}) =>
      _lengthOf(word) > (word.contains(_wordy) ? 3 : 2) ||
      word.contains(_unspaced) ||
      word.contains(_digit) ||
      !isFirst && word.length > 1 && word.contains(_capital);

  Iterable<String> get _all => groups.expand((group) => group);

  /// Whether one of them may be several words, written without a space.
  bool get mayBeJoined =>
      _all.any((word) => word.contains(_unspaced) && word.runes.length > 2);

  SearchRoute get route => isInside
      ? SearchRoute.parts
      : !_all.any((word) => word.contains(_unspaced) || word.contains(_sign))
      ? SearchRoute.words
      : _all.any((word) => word.runes.length < 3)
      ? SearchRoute.scan
      : SearchRoute.parts;

  /// The query for an index. A word that was typed last may be incomplete, and
  /// where one of several is enough each may have another ending.
  String get expression => [
    for (final group in groups)
      [
        for (final word in group)
          '"${word.replaceAll('"', '""')}"${_mayGoOn(word) ? '*' : ''}',
      ].join(' '),
  ].join(' OR ');

  bool _mayGoOn(String word) =>
      route == SearchRoute.words &&
      !word.contains(' ') &&
      (groups.length == 1 && !isLoose
          ? identical(word, groups.single.last)
          : _lengthOf(word) > 3);

  /// The same as a condition for [column], with its values.
  (String, List<String>) conditionFor(String column) => (
    '(${[
      for (final group in groups) [for (final word in group) _has(column, word)].join(' AND '),
    ].join(' OR ')})',
    _patterns,
  );

  /// How many of the words are in [column], with the values.
  (String, List<String>) countIn(String column) => (
    '(${[for (final word in _all) _has(column, word)].join(' + ')})',
    _patterns,
  );

  static String _has(String column, String word) =>
      '(${[for (final _ in _casesOf(word)) "$column LIKE ? ESCAPE '\\'"].join(' OR ')})';

  List<String> get _patterns => [
    for (final word in _all)
      for (final form in _casesOf(word)) '%${escapeLike(form)}%',
  ];

  /// LIKE takes "a" for "A" but not "ä" for "Ä".
  static Set<String> _casesOf(String word) {
    if (word.runes.every((rune) => rune < 0x80)) return {word};
    final small = word.toLowerCase();
    final first = String.fromCharCode(small.runes.first);
    return {
      word,
      small,
      '${first.toUpperCase()}${small.substring(first.length)}',
    };
  }

  /// [items] with the most of the words first, and otherwise in their order.
  List<T> mostFirst<T>(List<T> items, String Function(T) textOf) {
    final byCount = <int, List<T>>{};
    for (final item in items) {
      final plain = plainLetters(textOf(item));
      final count = _all
          .where((word) => plain.contains(plainLetters(word)))
          .length;
      byCount.putIfAbsent(count, () => []).add(item);
    }
    return [
      for (var count = _all.length; count >= 0; count--) ...?byCount[count],
    ];
  }

  /// What stands around the first of the words in [text], marked like the
  /// excerpts of an index.
  String excerptOf(String text) {
    final match = RegExp(
      _all.map(RegExp.escape).join('|'),
      caseSensitive: false,
      unicode: true,
    ).firstMatch(text);
    if (match == null) {
      return String.fromCharCodes(text.runes.take(_around * 2));
    }
    final before = text.substring(0, match.start).runes.toList();
    final after = text.substring(match.end).runes;
    return [
      if (before.length > _around) '…',
      String.fromCharCodes(before.skip(max(0, before.length - _around))),
      '>>>${match[0]}<<<',
      String.fromCharCodes(after.take(_around)),
      if (after.length > _around) '…',
    ].join();
  }

  /// Somebody may paste a whole letter, and a database takes only so many
  /// conditions.
  static const int _most = 50;

  static const int _around = 40;

  static int _lengthOf(String word) =>
      _letter.allMatches(word).length + _sign.allMatches(word).length;

  static final RegExp _part = RegExp(r'"([^"]+)"|[^\s"、，。？！；：]+');
  static final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Vowels and the like as Hindi writes them. The index of words cuts a word at
  /// each. Accents and what belongs to an emoji are no such signs.
  static final RegExp _sign = RegExp(
    r'(?![\u0300-\u036f\u20d0-\u20ff\ufe0f])\p{M}',
    unicode: true,
  );
  static final RegExp _wordy = RegExp(
    r'[\p{Script=Latin}\p{Script=Cyrillic}\p{Script=Greek}]',
    unicode: true,
  );
  static final RegExp _digit = RegExp(r'\p{N}', unicode: true);
  static final RegExp _capital = RegExp(r'\p{Lu}', unicode: true);
  static final RegExp _joint = RegExp("['’]");
  static final RegExp _edges = RegExp(
    r'^[^\p{L}\p{N}\p{M}]+|[^\p{L}\p{N}\p{M}]+$',
    unicode: true,
  );

  /// Chinese, Japanese and Korean have no spaces or only some, so their words
  /// cannot be indexed.
  static final RegExp _unspaced = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}'
    r'\p{Script=Hangul}\p{Script=Thai}]',
    unicode: true,
  );
}

/// [text] as it stands in a pattern of LIKE with a backslash for escaping.
String escapeLike(String text) =>
    text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
