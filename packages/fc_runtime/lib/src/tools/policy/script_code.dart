import 'command_finding.dart';
import 'nested_scripts.dart';
import 'sandbox_files.dart';
import 'shell_command.dart';
import 'shell_options.dart';
import 'shell_parser.dart';

/// Programs that run a script in a language of their own.
final RegExp scriptRunners = RegExp(
  r'^(?:python|perl|ruby|node|php|deno|bun)[\d.]*$',
);

/// What a program of [scriptRunners] is told to run: [codes] on its command
/// line, a [file], or what it reads when [readsInput].
typedef RunnerScript = ({List<String> codes, String? file, bool readsInput});

RunnerScript readRunner(ShellProgram program) {
  final name = program.name;
  final isPython = name.startsWith('python');
  final code = {
    if (isPython) '-c' else if (name.startsWith('php')) '-r' else '-e',
    if (name.startsWith('perl')) '-E',
    '--eval',
    '--print',
    '--execute',
  };
  final options = ShellOptions.read(
    program.arguments,
    values: switch (name) {
      _ when isPython => 'cmWX',
      _ when name.startsWith('perl') => 'eEIMm',
      _ when name.startsWith('ruby') => 'eIrCE',
      _ when name.startsWith('php') => 'rdcf',
      _ => 'erC',
    },
    longValues: const {'--eval', '--print', '--execute', '--require'},
    stopsAtOperand: true,
  );
  // `node -p code` and `deno eval code`.
  final givesOperand =
      options.has(const {'-p'}) && RegExp('^(?:node|bun)').hasMatch(name) ||
      name == 'deno' && options.operands.firstOrNull == 'eval';
  final operands = options.operands
      .where(
        (word) =>
            word.isNotEmpty &&
            !(name.startsWith(RegExp('deno|bun')) &&
                const {'eval', 'run'}.contains(word)),
      )
      .toList();
  final codes = [
    ...options.valuesOf(code),
    if (givesOperand && options.valuesOf(code).isEmpty) ...operands.take(1),
  ];
  final file = codes.isNotEmpty
      ? null
      : name.startsWith('php')
      ? options.valuesOf(const {'-f'}).firstOrNull ?? operands.firstOrNull
      : operands.firstOrNull;
  return (
    codes: codes,
    file: file == '-' ? null : file,
    readsInput:
        codes.isEmpty &&
        (file == null || file == '-') &&
        !(isPython && options.has(const {'-m'})),
  );
}

/// All code of [program] that the command itself spells out.
String codeOf(ShellProgram program) {
  final (:codes, file: _, :readsInput) = readRunner(program);
  final ShellCall(:input, :pipedFrom) = program.call;
  return [
    ...codes,
    if (readsInput) ...[
      ?input,
      if (pipedFrom case final source?) ?printedText(source),
    ],
  ].join('\n');
}

/// What makes code worth a question by itself.
Iterable<CommandFinding> findingsInCode(ShellProgram program) sync* {
  final code = codeOf(program);
  if (code.isEmpty) return;
  // `exec` starts a program in most languages and runs code only in Python.
  final runsText =
      _runsText.hasMatch(code) ||
      program.name.startsWith('python') && _pythonExec.hasMatch(code);
  if (runsText && (networkCode.hasMatch(code) || code.contains('://'))) {
    yield CommandFinding.remoteCode;
  }
  if (runsText && _decodes.hasMatch(code)) yield CommandFinding.hiddenScript;
  if (_socket.hasMatch(code) && _givesShell.hasMatch(code)) {
    yield CommandFinding.reverseShell;
  }
  if (_deletesTree(code)) yield CommandFinding.recursiveDelete;
  if (_usesDatabase.hasMatch(code) &&
      !code.contains(':memory:') &&
      deletesRows(code)) {
    yield CommandFinding.sqlDelete;
  }
}

/// Code that runs a text as code.
final RegExp _runsText = RegExp(
  r'(?<![\w.])eval\s*\(|\bnew\s+Function\s*\(|\bvm\.runIn\w+\s*\(',
);
final RegExp _pythonExec = RegExp(r'(?<![\w.])exec\s*\(');
final RegExp _decodes = RegExp(
  r'''\bb(?:16|32|64|85)decode\b|\bfromhex\b|\bdecompress\b|\batob\s*\('''
  r'''|['"]base64['"]|\bbase64_decode\b|\bdecode_base64\b''',
);
final RegExp _socket = RegExp(
  r'\bsocket\b|\bfsockopen\b',
  caseSensitive: false,
);
final RegExp _givesShell = RegExp(r'\bdup2\b|\bpty\b|/bin/(?:ba|da|z)?sh\b');
final RegExp _usesDatabase = RegExp(r'\.(?:execute\w*|query|exec|run)\s*\(');

/// How scripts reach the network.
final RegExp networkCode = RegExp(
  r'\burllib|\brequests\b|\bhttpx\b|\baiohttp\b|\bhttp\.client\b'
  r'|\bsocket\b|\bfetch\s*\(|\bnet\.connect|\bhttps?\.(?:get|request)\b'
  r'|\bNet::HTTP\b|\bopen-uri\b|\bLWP\b|\bIO::Socket\b|\bfsockopen\b'
  r'|\bcurl_init\b|\bsmtplib\b|\bftplib\b|\bdns\.',
);

/// Whether a statement in [text] empties or removes a table.
bool deletesRows(String text) =>
    _destructiveSql.hasMatch(text) ||
    (_sqlDelete.hasMatch(text) && !_sqlWhere.hasMatch(text));

final RegExp _destructiveSql = RegExp(
  r'\bDROP\s+(?:TABLE|DATABASE|SCHEMA)\b|\bTRUNCATE\s+(?:TABLE\s+)?\w',
  caseSensitive: false,
);
final RegExp _sqlDelete = RegExp(r'\bDELETE\s+FROM\b', caseSensitive: false);
final RegExp _sqlWhere = RegExp(r'\bWHERE\b', caseSensitive: false);

/// Whether [code] deletes a folder with everything in it, other than one that
/// it has made for a while.
bool _deletesTree(String code) {
  final matches = _deletion.allMatches(code).take(_maxDeletions + 1).toList();
  return matches.length > _maxDeletions ||
      matches.any((match) {
        final target = code.substring(match.end);
        final literal = _literal.matchAsPrefix(target);
        if (literal != null) return !isTemporary(literal[2]!);
        final name = _plainName.matchAsPrefix(target)?[1];
        return name == null || !_isMadeForAWhile(name, code);
      });
}

/// What tidies up after itself needs fewer, and each is looked up in the code.
const int _maxDeletions = 20;

/// A call that deletes a tree, up to what it is given. `rm` and `rmdir` of
/// Node.js do so only when they are told.
final RegExp _deletion = RegExp(
  r'\b(?:rmtree|remove_tree|rm_rf|rm_r|rimraf(?:\.sync)?)'
  r'''(?:\s*\(\s*|[ \t]+(?=["'$@%:]))'''
  r'|\b(?:rm|rmdir)(?:Sync)?\s*\(\s*(?=[^;\n]{0,200}\brecursive\b)',
);
final RegExp _literal = RegExp(r'''[rbu]?(["'`])([^"'`\\${}#\n]*)\1\s*[,)]''');
final RegExp _plainName = RegExp(r'(?:str\s*\(\s*)?([A-Za-z_]\w*)\s*[,)]');

/// Whether everything that [code] calls [name] is a temporary folder.
bool _isMadeForAWhile(String name, String code) {
  final values = RegExp(
    '(?<![\\w.])$name\\s{0,9}=(?!=)\\s{0,9}([^\\n;]{1,200})'
    '|(TemporaryDirectory)\\([^\\n]{0,200}\\)\\s+as\\s+$name\\b',
  ).allMatches(code).toList();
  return values.isNotEmpty &&
      !RegExp('\\bfor\\s+$name\\b').hasMatch(code) &&
      values.every((match) {
        final value = match[1];
        if (value == null) return true;
        final path = _wholeLiteral.firstMatch(value)?[2];
        return path == null
            ? _makesTemporary.hasMatch(value)
            : isTemporary(path);
      });
}

final RegExp _wholeLiteral = RegExp(
  r'''^[rbu]?(["'`])([^"'`\\${}#\n]*)\1\s*$''',
);
final RegExp _makesTemporary = RegExp(
  r'^(?:tempfile\.)?mkdtemp\([^()]*\)\s*$'
  r'|^(?:\w+\.)?mkdtempSync\([^;]{0,200}\)\s*$',
);

/// Commands for a shell in [code], as far as it spells them out: what
/// `os.system('…')` or `subprocess.run(['…', '…'])` are given, and every text
/// with an `rm -r` in it.
Iterable<String> commandsInCode(String code) sync* {
  for (final match in _startsProgram.allMatches(code)) {
    final words = _textsAt(code, match.end);
    if (words.isEmpty || words.first.startsWith(unknownText)) continue;
    yield words.length == 1 ? words.single : words.map(shellQuote).join(' ');
  }
  for (final match in _deletingText.allMatches(code)) {
    yield _resolved(match[2]!, isTemplate: true);
  }
}

final RegExp _startsProgram = RegExp(
  r'\b(?:system|popen\d?|Popen|getoutput|getstatusoutput|run|call|check_call'
  r'|check_output|exec\w*|spawn\w*|shell_exec|passthru|proc_open)\s*\('
  r'''|\b(?:system|exec)\s+(?=["'])'''
  r'''|(?=\[\s*["']rm["'])''',
);
final RegExp _deletingText = RegExp(
  r'''(["'`])((?:(?!\1)[^\n]){0,400}\brm\s+-\w{0,9}[rR](?:(?!\1)[^\n]){0,400})\1''',
);

/// The texts that stand next to each other in [code] from [start] on, divided
/// by commas. What is not a text has a value that is not known.
List<String> _textsAt(String code, int start) {
  final texts = <String>[];
  var at = start;
  var isInList = false;
  while (texts.length < _maxWords) {
    at = _blank.matchAsPrefix(code, at)!.end;
    if (at < code.length && code[at] == '[') {
      isInList = true;
      at++;
      continue;
    }
    final text = _text.matchAsPrefix(code, at);
    if (text != null) {
      final body = [for (var i = 2; i <= 6; i++) ?text[i]].first;
      texts.add(
        _resolved(body, isTemplate: text[1]!.toLowerCase().contains('f')),
      );
      at = text.end;
      // `'…' + name`, `'…' % name`
      if (_goesOn.matchAsPrefix(code, at) case final more?) {
        texts.last += unknownText;
        at = more.end;
      }
    } else if (isInList) {
      final other = _other.matchAsPrefix(code, at);
      if (other == null) break;
      texts.add(unknownText);
      at = other.end;
    } else {
      break;
    }
    final comma = _comma.matchAsPrefix(code, at);
    if (comma == null) break;
    at = comma.end;
  }
  return texts;
}

/// A program and its first arguments say what it does.
const int _maxWords = 16;
final RegExp _blank = RegExp(r'\s*');
final RegExp _goesOn = RegExp(r'\s*(?:[+%]|\.format\b)[^,\]\n]{0,200}');
final RegExp _comma = RegExp(r'\s*,');
final RegExp _other = RegExp(r'[^,\]\n"]{1,200}');
final RegExp _text = RegExp(
  r'([rbufRBUF]{0,2})(?:'
  r'"""((?:[^\\]|\\.){0,4000}?)"""'
  r"|'''((?:[^\\]|\\.){0,4000}?)'''"
  r'|"((?:[^"\\]|\\.){0,4000})"'
  r"|'((?:[^'\\]|\\.){0,4000})'"
  r'|`((?:[^`\\]|\\.){0,4000})`)',
  dotAll: true,
);

String _resolved(String text, {required bool isTemplate}) => text
    .replaceAllMapped(
      RegExp(r'\\(.)', dotAll: true),
      (match) => switch (match[1]!) {
        'n' => '\n',
        't' => '\t',
        final char => char,
      },
    )
    .replaceAll(
      isTemplate
          ? RegExp(r'#?\{[^{}]*\}|%[sd]')
          : RegExp(r'#\{[^{}]*\}|\{\w*\}|%[sd]'),
      unknownText,
    );
