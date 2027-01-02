import 'package:path/path.dart' as p;

/// Whether the file [path] runs what it has unpacked. Nobody can read in it what
/// that is.
///
/// The unpacked value itself has to be what runs: many libraries unpack a table
/// and make a function somewhere else.
bool runsUnpacked(String path, String text) =>
    switch (p.posix.extension(path).toLowerCase()) {
      '.py' => _pythonRunsUnpacked(text),
      '.js' ||
      '.mjs' ||
      '.cjs' ||
      '.jsx' ||
      '.ts' ||
      '.mts' ||
      '.cts' ||
      '.tsx' ||
      '' => _scriptRuns.hasMatch(text) || _scriptRunsVariable(text),
      _ => false,
    };

/// Whether the file [path] has code behind so many blanks that an editor shows a
/// line that is over. Tables of texts have such blanks too.
bool hasPaddedCode(String path, String text) =>
    !_prose.contains(p.posix.extension(path).toLowerCase()) &&
    _padded.allMatches(text).any((match) => _word.hasMatch(match[1]!));

const Set<String> _prose = {'.md', '.txt', '.html', '.xml', '.tex', '.css'};
final RegExp _padded = RegExp(
  r'(?<![^\S\r\n])[^\S\r\n]{200,}(?=(\S[^\r\n]{39,400}))',
);
final RegExp _word = RegExp(r'[A-Za-z_$][\w$]{2}');

// Python.

const String _unpackPython =
    r'(?:\w{1,40}\.){0,3}(?:b64decode|b32decode|b85decode|a85decode|unhexlify'
    r'|fromhex|decompress)\s{0,3}\(';
final RegExp _pythonVariable = RegExp(
  '(?<![\\w.])(\\w{1,80})\\s{0,9}=\\s{0,9}$_unpackPython',
);
final RegExp _pythonRun = RegExp(
  r'(?<![\w.])(?:exec|eval|compile)\s{0,9}\(\s{0,9}(\w{1,80})',
);

/// Written out in one expression is a pattern of `skill_patterns.dart`.
bool _pythonRunsUnpacked(String text) {
  final unpacked = {
    for (final match in _pythonVariable.allMatches(text)) match[1],
  };
  return unpacked.isNotEmpty &&
      _pythonRun.allMatches(text).any((match) => unpacked.contains(match[1]));
}

// JavaScript, as the check of Hermes reads it (`tools/skills_guard.py`).

const String _run =
    r'(?:\brunIn(?:This|New)?Context|\bnew\s{1,9}(?:[\w$]{1,80}\.)?Script'
    r'''|\bnew\s{1,9}Function|(?<![.\w$"'`])eval|\._compile)\s*\(\s*''';
const String _parse = r'JSON\s*\.\s*parse\s*\(\s*';
const String _unpack =
    '(?:$_parse)?'
    r'(?:(?:[\w$]{1,80}\s*\.\s*)?'
    r'(?:inflate|inflateRaw|gunzip|unzip|brotliDecompress)Sync\s*\(\s*)?'
    r'''(?:Buffer\s*\.\s*from\s*\([^()]*['"]base64['"]'''
    r'|(?:[\w$]{1,80}\.)?atob\s*\()';
final RegExp _scriptRuns = RegExp('$_run$_unpack');

/// One field of a value: `.s`, `["s"]` or `[key]`.
const String _field =
    r'''(?:\.\s*[A-Za-z_$][\w$]*|\[\s*(?:['"][^'"\n]{0,80}['"]'''
    r'|[A-Za-z_$][\w$]{0,80})\s*\])';

/// Texts, in which a brace opens nothing; braces; a variable that is given what
/// was unpacked, or what was parsed from such a variable; a variable that runs.
final RegExp _steps = RegExp(
  r'''"(?:[^"\\\n]+|\\.)*"?|'(?:[^'\\\n]+|\\.)*'?|(?<brace>[{}])'''
  '|(?<![\\w\$.])(?<unpacked>[\\w\$]+)\\s*=\\s*'
  '(?:$_unpack|$_parse(?=(?<source>[\\w\$]{3,})))'
  '|$_run(?<run>[\\w\$]+)\\s*'
  '(?:(?<field>$_field\\s*[,)])|[,)]|\\.toString\\b)',
);

/// Follows variables while the block that gave them their value is open: a
/// parameter of the same name elsewhere is another value. Names of one or two
/// letters are used again and again by programs that shorten code, so of those
/// only a field counts that runs in the same block.
bool _scriptRunsVariable(String text) {
  final blocks = [<String>{}];
  final open = <String, int>{};
  bool isOpen(String name) => (open[name] ?? 0) > 0;
  for (final step in _steps.allMatches(text)) {
    final brace = step.namedGroup('brace');
    if (step.namedGroup('unpacked') case final name?) {
      final source = step.namedGroup('source');
      if ((source == null || isOpen(source)) && blocks.last.add(name)) {
        open[name] = (open[name] ?? 0) + 1;
      }
    } else if (step.namedGroup('run') case final name?) {
      final runs = name.length > 2
          ? isOpen(name)
          : step.namedGroup('field') != null && blocks.last.contains(name);
      if (runs) return true;
    } else if (brace == '{') {
      blocks.add({});
    } else if (brace != null) {
      for (final name in blocks.removeLast()) {
        open[name] = open[name]! - 1;
      }
      if (blocks.isEmpty) blocks.add({});
    }
  }
  return false;
}
