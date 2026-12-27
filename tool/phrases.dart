/// The sentences the packages say to people. The code keeps them in English:
/// `say('Allowed: {action}', {'action': action})`. Here they are collected for
/// translators, and translations are compared with them.
library;

import 'dart:convert';
import 'dart:io';

const _phrases = 'lib/words/phrases';

/// The packages with sentences for people. In the others `say` is something
/// else, such as sending a message.
const _speaking = [
  'fc_core',
  'fc_phone',
  'fc_runtime',
  'fc_channels',
  'fc_gateway',
];

/// What a translator needs to know besides the sentence, by the sentence.
typedef Notes = Map<String, String>;

/// The sentences in [packages], in the order of their files, so that those that
/// belong together stand together. What cannot be read goes to [problems].
List<String> collectPhrases(List<Directory> packages, List<String> problems) {
  final files = [
    for (final package in packages)
      ...Directory('${package.path}/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where(_hasPhrases)
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path)),
  ];
  return {
    for (final file in files)
      ...phrasesIn(file.readAsStringSync(), file.path, problems),
  }.toList();
}

bool _hasPhrases(File file) =>
    file.path.endsWith('.dart') && !file.path.contains('/testing');

/// The sentences of the calls of `say` in [source], which is the file [path].
Iterable<String> phrasesIn(
  String source,
  String path,
  List<String> problems,
) sync* {
  for (final call in _call.allMatches(source)) {
    final lineStart = source.lastIndexOf('\n', call.start) + 1;
    if (source.substring(lineStart, call.start).trimLeft().startsWith('//')) {
      continue;
    }
    final sentence = _literals(source, call.end);
    if (sentence != null) {
      yield sentence;
      continue;
    }
    final line = '\n'.allMatches(source.substring(0, call.start)).length + 1;
    problems.add('$path:$line: say(…) needs the sentence itself');
  }
}

final RegExp _call = RegExp(r'\bsay\(');
final RegExp _between = RegExp(r'(?:\s|//[^\n]*\n)*');
final RegExp _literal = RegExp(
  r"""'((?:[^'\\$\n]|\\.)*)'|"((?:[^"\\$\n]|\\.)*)"|r'([^'\n]*)'""",
);

/// The text of the string literals from [start] on, which can be adjacent. Null
/// when there is anything else before the next argument.
String? _literals(String source, int start) {
  final text = StringBuffer();
  var at = _between.matchAsPrefix(source, start)!.end;
  var literal = _literal.matchAsPrefix(source, at);
  if (literal == null) return null;
  while (literal != null) {
    text.write(literal[3] ?? _unescaped(literal[1] ?? literal[2]!));
    at = _between.matchAsPrefix(source, literal.end)!.end;
    literal = _literal.matchAsPrefix(source, at);
  }
  final next = at < source.length ? source[at] : '';
  return next == ',' || next == ')' ? '$text' : null;
}

String _unescaped(String text) => text.replaceAllMapped(
  RegExp(r'\\(u\{([\da-fA-F]+)\}|u([\da-fA-F]{4})|.)'),
  (match) => switch (match[2] ?? match[3]) {
    final code? => String.fromCharCode(int.parse(code, radix: 16)),
    null => switch (match[1]) {
      'n' => '\n',
      't' => '\t',
      final other => other!,
    },
  },
);

/// [sentences] with the notes of [before]. A new one has an empty note.
Notes withNotes(List<String> sentences, Notes before) => {
  for (final sentence in sentences) sentence: before[sentence] ?? '',
};

/// What is wrong in [translation], and which sentences it lacks in [gaps]. One
/// that is not said any more is nothing wrong.
Iterable<String> problemsOf(
  String language,
  Map<String, String> translation,
  Iterable<String> sentences,
  List<String> gaps,
) sync* {
  final known = sentences.toSet();
  final missing = known.where((s) => !translation.containsKey(s)).toList();
  if (missing.isNotEmpty) {
    gaps.add(
      '$language: ${missing.length} phrases missing, such as '
      '"${missing.first}"',
    );
  }
  for (final MapEntry(key: sentence, value: text) in translation.entries) {
    if (!known.contains(sentence)) continue;
    if (text.trim().isEmpty) {
      yield '$language: "$sentence" is empty';
    } else if (!_isSame(_placeholders(sentence), _placeholders(text))) {
      yield '$language: "$sentence" needs '
          '${_placeholders(sentence).map((name) => '{$name}').join(', ')}, '
          'and nothing else in braces';
    }
  }
}

Set<String> _placeholders(String text) => {
  for (final match in RegExp(r'\{(\w+)\}').allMatches(text)) match[1]!,
};

bool _isSame(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Brings the list in `en.json` up to date and takes out of the translations what
/// is not said any more, or only compares when [isCheck]. Returns how many
/// sentences there are. [only] names the languages to look at;
/// empty means all.
int updatePhrases({
  required bool isCheck,
  required Set<String> only,
  required List<String> problems,
  required List<String> gaps,
}) {
  final sentences = collectPhrases([
    for (final name in _speaking) Directory('packages/$name'),
  ], problems);
  final list = File('$_phrases/en.json');
  final before = _read(list, problems);
  final notes = withNotes(sentences, before);
  if (jsonEncode(notes) != jsonEncode(before)) {
    if (isCheck) {
      problems.add('${list.path} is old: run dart run tool/words.dart');
    } else if (problems.isEmpty) {
      _write(list, notes);
    }
  }
  final files =
      list.parent
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final language = file.uri.pathSegments.last.replaceFirst('.json', '');
    if (language == 'en' || only.isNotEmpty && !only.contains(language)) {
      continue;
    }
    final translation = _read(file, problems);
    problems.addAll(problemsOf(language, translation, sentences, gaps));
    if (isCheck || problems.isNotEmpty) continue;
    final still = sentences.where(translation.containsKey);
    if (still.length < translation.length) {
      _write(file, {for (final s in still) s: translation[s]!});
    }
  }
  for (final language in only) {
    if (language != 'en' && !File('$_phrases/$language.json').existsSync()) {
      gaps.add('$language: all phrases are missing');
    }
  }
  return sentences.length;
}

Map<String, String> _read(File file, List<String> problems) {
  if (!file.existsSync()) return const {};
  try {
    final json = jsonDecode(file.readAsStringSync());
    return (json as Map<String, Object?>).cast<String, String>();
  } on FormatException catch (error) {
    problems.add('${file.path}: ${error.message} at ${error.offset}');
    return const {};
  }
}

void _write(File file, Map<String, String> phrases) => file.writeAsStringSync(
  '${const JsonEncoder.withIndent('  ').convert(phrases)}\n',
);
