/// Puts the texts of all features together and generates `Words`.
///
///     dart run tool/words.dart                 write lib/words/arb and lib/words/generated
///     dart run tool/words.dart --check         write nothing, fail when something is wrong
///     dart run tool/words.dart --check de      the same for one language, which must be complete
///
/// Each feature keeps its English texts in `lib/words/parts/<feature>.arb`; every
/// key begins with the name of the feature. A translation is a directory of the
/// same files, `lib/words/parts/<language>/<feature>.arb`, without descriptions.
/// A text that is missing there is shown in English, and `--check` tells. The
/// brace of a plural form or a case follows its name directly: `one{a day}`.
///
/// What the packages say is collected in `lib/words/phrases/en.json`, each
/// sentence with a note for translators, which may be empty. A translation is
/// `lib/words/phrases/<language>.json`, from the English sentence to its own.
///
/// Whoever changes English does not need to know the other languages: what is
/// gone in English is taken out of the translations, and what has changed is
/// listed for translators in `lib/words/old.json`.
library;

import 'dart:convert';
import 'dart:io';

import 'old_texts.dart';
import 'phrases.dart';
import 'plural_forms.dart';

const _parts = 'lib/words/parts';
const _arb = 'lib/words/arb';
const _old = 'lib/words/old.json';

Future<void> main(List<String> arguments) async {
  final isCheck = arguments.contains('--check');
  final only = arguments.where((a) => !a.startsWith('--')).toSet();
  final problems = <String>[];
  final english = _merge('en', Directory(_parts), problems);
  if (problems.isNotEmpty) {
    problems.forEach(stderr.writeln);
    exit(1);
  }
  final languages = {
    for (final directory
        in Directory(_parts).listSync().whereType<Directory>().toList()
          ..sort((a, b) => a.path.compareTo(b.path)))
      directory.uri.pathSegments.lastWhere((s) => s.isNotEmpty): directory,
  };
  final gaps = <String>[];
  final translations = {
    for (final MapEntry(key: language, value: directory) in languages.entries)
      if (only.isEmpty || only.contains(language))
        language: _translation(language, directory, english, problems, gaps),
  };
  final sentences = updatePhrases(
    isCheck: isCheck,
    only: only,
    problems: problems,
    gaps: gaps,
  );
  final old = readOldTexts(File(_old));
  if (isCheck) {
    for (final language in translations.keys) {
      if (old[language] case final keys?) {
        gaps.add(_many(language, keys, 'older than their English text'));
      }
    }
    if (only.isEmpty && !_isWritten({'en': english, ...translations})) {
      problems.add('$_arb is old: run dart run tool/words.dart');
    }
    gaps.forEach(stderr.writeln);
  }
  problems.forEach(stderr.writeln);
  // Somebody who adds an English text cannot translate it into every language.
  if (problems.isNotEmpty || only.isNotEmpty && gaps.isNotEmpty) exit(1);
  final count = english.keys.where((key) => key[0] != '@').length;
  if (isCheck) {
    stdout.writeln(
      '$count texts, $sentences phrases, ${translations.length} translations',
    );
    return;
  }

  final lock = File('.dart_tool/words.lock')..createSync(recursive: true);
  final guard = lock.openSync(mode: FileMode.write)
    ..lockSync(FileLock.blockingExclusive);
  try {
    final before = _written('en');
    writeOldTexts(File(_old), {
      ...old,
      for (final MapEntry(key: language, value: words) in translations.entries)
        language: oldTexts(
          english: english,
          englishBefore: before,
          translation: words,
          translationBefore: _written(language),
          before: old[language] ?? const [],
        ),
    });
    languages.values.forEach(_takeOut(english));
    _write(_arbOf('en'), english);
    translations.forEach((language, words) => _write(_arbOf(language), words));
    final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
    // The rest is in l10n.yaml.
    final result = await Process.run(flutter, ['gen-l10n']);
    if (result.exitCode != 0) {
      stderr.writeln('${result.stdout}\n${result.stderr}');
      exit(result.exitCode);
    }
  } finally {
    guard.closeSync();
  }
  stdout.writeln('$count texts, $sentences phrases');
}

String _arbOf(String language) => '$_arb/words_$language.arb';

/// The texts of [language] as they were written the last time.
Texts _written(String language) {
  final file = File(_arbOf(language));
  return file.existsSync()
      ? jsonDecode(file.readAsStringSync()) as Texts
      : const {};
}

bool _isWritten(Map<String, Texts> languages) => languages.entries.every(
  (entry) => jsonEncode(_written(entry.key)) == jsonEncode(entry.value),
);

String _many(String language, List<String> keys, String what) =>
    '$language: ${keys.length} $what, such as ${keys.take(5).join(', ')}';

/// Takes the texts that [english] does not have any more out of the files of a
/// translation.
void Function(Directory) _takeOut(Texts english) => (directory) {
  for (final file in directory.listSync().whereType<File>()) {
    if (!file.path.endsWith('.arb')) continue;
    final part = jsonDecode(file.readAsStringSync()) as Texts;
    final gone = [
      for (final key in part.keys)
        if (key[0] != '@' && !english.containsKey(key)) key,
    ];
    if (gone.isEmpty) continue;
    gone.forEach(part.remove);
    _write(file.path, part);
  }
};

/// The texts of the files in [directory], which all begin with their file's
/// name.
Map<String, Object?> _merge(
  String language,
  Directory directory,
  List<String> problems,
) {
  final all = <String, Object?>{'@@locale': language};
  final files =
      directory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.arb'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final feature = file.uri.pathSegments.last.replaceFirst('.arb', '');
    final Map<String, Object?> part;
    try {
      part = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    } on FormatException catch (error) {
      problems.add('${file.path}: ${error.message} at ${error.offset}');
      continue;
    }
    for (final MapEntry(:key, :value) in part.entries) {
      final name = key.replaceFirst('@', '');
      if (!name.startsWith(feature)) {
        problems.add('${file.path}: "$key" does not begin with "$feature"');
      } else if (key[0] == '@' && !part.containsKey(name)) {
        problems.add('${file.path}: "$key" describes nothing');
      } else if (language == 'en' &&
          value is String &&
          _isGlued(value, part['@$name'])) {
        problems.add('${file.path}: "$key" uses a value it does not declare');
      } else if (value is String && lostForm(value) != null) {
        problems.add('${file.path}: "$key" loses ${lostForm(value)}');
      } else {
        all[key] = value;
      }
    }
  }
  return all;
}

/// Whether [text] has a placeholder without a declaration, whose type would
/// then be `Object`.
bool _isGlued(String text, Object? about) {
  final declared = _declared(about).toSet();
  return _simple(text).any((name) => !declared.contains(name));
}

Iterable<String> _declared(Object? about) => switch (about) {
  {'placeholders': final Map<String, Object?> placeholders} =>
    placeholders.keys,
  _ => const [],
};

/// The placeholders that stand alone. The braces of a branch follow its name:
/// `=0{None}`, `one{a day}`.
Iterable<String> _simple(String text) =>
    RegExp(r'(?<!\w)\{(\w+)\}').allMatches(text).map((match) => match[1]!);

/// One language, with what is wrong in [problems] and what is missing in
/// [gaps].
Map<String, Object?> _translation(
  String language,
  Directory directory,
  Map<String, Object?> english,
  List<String> problems,
  List<String> gaps,
) {
  final words = _merge(language, directory, problems);
  final missing = <String>[];
  for (final MapEntry(:key, :value) in english.entries) {
    if (key[0] == '@' || value is! String) continue;
    final text = words[key];
    if (text == null) {
      missing.add(key);
      continue;
    }
    final wrong = text is String
        ? _mismatch(value, text, _declared(english['@$key']).toSet(), language)
        : 'is not a text';
    if (wrong != null) problems.add('$language, $key: $wrong');
  }
  if (missing.isNotEmpty) gaps.add(_many(language, missing, 'missing'));
  return words
    ..removeWhere((key, _) => key[0] != '@' && !english.containsKey(key));
}

/// What is different between a text and its translation that must not be.
String? _mismatch(
  String english,
  String text,
  Set<String> declared,
  String language,
) {
  if (text.trim().isEmpty && english.trim().isNotEmpty) return 'is empty';
  Set<String> used(String text) => {
    for (final name in declared)
      if (RegExp('\\{\\s*$name\\s*[,}]').hasMatch(text)) name,
  };
  final lost = {
    ...used(english).difference(used(text)),
    ..._simple(english).toSet().difference(_simple(text).toSet()),
  };
  if (lost.isNotEmpty) return 'lacks {${lost.join('}, {')}}';
  final unknown = _simple(text).toSet().difference(declared);
  if (unknown.isNotEmpty) return 'has unknown {${unknown.join('}, {')}}';
  final marks = '**'.allMatches(english).length;
  if (marks != '**'.allMatches(text).length) return 'has other ** marks';
  if (english.contains(', plural,')) {
    if (!text.contains('plural,')) return 'is no plural any more';
    bool has(String text, String form) => RegExp('$form\\{').hasMatch(text);
    final forms = _plurals[language.split('_').first] ?? const ['other'];
    // "No" and "1" may have a text of their own instead of a form.
    final isSimple =
        forms.length < 3 && (has(text, '=1') || !has(english, '(=1|one)'));
    final lacks = [
      for (final form in forms)
        if (!has(text, '\\b$form') && !(isSimple && form == 'one')) form,
    ];
    if (lacks.isNotEmpty) return 'lacks the plural ${lacks.join(', ')}';
  }
  if (english.contains(', select,')) {
    // Plurals inside of a case have the forms of their language.
    const forms = {'zero', 'one', 'two', 'few', 'many'};
    Set<String> cases(String text) => {
      for (final match in RegExp(r'(\w+)\{').allMatches(text))
        if (!forms.contains(match[1])) match[1]!,
    };
    if (!text.contains('select,')) return 'is no select any more';
    final lacks = cases(english).difference(cases(text));
    if (lacks.isNotEmpty) return 'lacks the case ${lacks.join(', ')}';
  }
  return null;
}

/// The plural forms of whole numbers a language needs, after the CLDR.
/// Those with `many` only for millions leave it out.
const Map<String, List<String>> _plurals = {
  'ar': ['zero', 'one', 'two', 'few', 'many', 'other'],
  'cs': ['one', 'few', 'other'],
  'de': ['one', 'other'],
  'es': ['one', 'other'],
  'fr': ['one', 'other'],
  'hi': ['one', 'other'],
  'id': ['other'],
  'it': ['one', 'other'],
  'ja': ['other'],
  'ko': ['other'],
  'nl': ['one', 'other'],
  'pl': ['one', 'few', 'many', 'other'],
  'pt': ['one', 'other'],
  'ru': ['one', 'few', 'many', 'other'],
  'th': ['other'],
  'tr': ['one', 'other'],
  'uk': ['one', 'few', 'many', 'other'],
  'vi': ['other'],
  'zh': ['other'],
};

void _write(String path, Map<String, Object?> words) {
  final next = File('$path.new')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(words)}\n',
    );
  next.renameSync(path);
}
