import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../policy/command_patterns.dart' show scriptRunners;
import '../policy/program_arguments.dart';
import '../policy/shell_command.dart';
import '../policy/shell_parser.dart';
import '../tool_traits.dart';
import 'address_finder.dart';

/// What a call of [tool] asks servers for, itself or in its command.
List<WebRequest> requestsIn(Tool tool, JsonMap arguments) => [
  if (tool case final OpensAddresses opener) ...opener.requestsOf(arguments),
  if (tool case final RunsShellCommands runner)
    if (runner.commandOf(arguments) case final command?)
      ...requestsOfCommand(command),
];

/// The addresses anywhere in [value], which came as JSON.
List<WebRequest> addressesIn(Object? value) => switch (value) {
  final String text when text.contains('://') => [..._writtenIn(text)],
  final List<Object?> items => [for (final item in items) ...addressesIn(item)],
  final Map<Object?, Object?> map => [
    for (final item in map.values) ...addressesIn(item),
  ],
  _ => const [],
};

/// What the programs in [command] ask servers for, as far as the command says
/// it: each address in it, and for the usual programs also names of machines,
/// headers, and what is only known when it runs.
///
/// What is in a file of the sandbox is not looked into. Programs that send data
/// are found by `riskyFindings`.
List<WebRequest> requestsOfCommand(String command) {
  final List<ShellProgram> programs;
  try {
    programs = programsOf(command);
  } on ShellSyntaxException {
    // It is refused anyway.
    return const [];
  }
  final texts = [
    for (final program in programs)
      if (!_searchers.contains(program.name)) ...[
        ...program.call.words,
        ?program.call.input,
      ],
  ];
  final written = [
    for (final text in texts)
      if (text.contains('://')) ..._writtenIn(text),
  ];
  if (programs.any(_runsCode)) {
    // A script in the command can put anything behind an address in it.
    return written.isEmpty &&
            texts.any(_talks.hasMatch) &&
            !texts.any(_isLocalAddress)
        ? const [
            WebRequest(null, additions: [_unknown]),
          ]
        : [
            for (final WebRequest(:address) in written)
              WebRequest(address, additions: const [_unknown]),
          ];
  }
  return [...written, for (final program in programs) ..._namesIn(program)];
}

/// Whether the script [program] runs is a part of the command.
bool _runsCode(ShellProgram program) =>
    scriptRunners.hasMatch(program.name) &&
    (program.call.input != null ||
        program.call.pipedFrom != null ||
        program.arguments.any((word) => word.contains(RegExp(r'[\s(]'))));

bool _isLocalAddress(String text) {
  var isLocal = false;
  findAddresses(text, onlyWithScheme: true, (url) {
    isLocal = isLocal || _isThisMachine(url.host);
  });
  return isLocal;
}

Iterable<WebRequest> _writtenIn(String text) sync* {
  // Alone, all of it is what the server gets, also what no address may hold.
  if (_isOneWord.hasMatch(text)) {
    final url = Uri.tryParse(text.trim());
    if (url == null) {
      yield WebRequest(null, additions: [text]);
    } else if (url.host.isNotEmpty && !_isThisMachine(url.host)) {
      yield WebRequest(url);
    }
    return;
  }
  final found = <WebRequest>[];
  findAddresses(text, onlyWithScheme: true, (url) {
    if (!_isThisMachine(url.host)) found.add(WebRequest(url));
  });
  // Of each address the reading without the signs at its end, which may belong
  // to the sentence around it. It was given when any other reading was.
  for (final (index, request) in found.indexed) {
    final next = found.elementAtOrNull(index + 1);
    if (next == null || !'${request.address}'.startsWith('${next.address}')) {
      yield request;
    }
  }
}

final RegExp _isOneWord = RegExp(r'^\s*[a-zA-Z][\w+.-]*://\S*\s*$');

/// What stands for something that is only known when a command runs.
const String _unknown = '…';

/// They look for an address in a text and open none.
const Set<String> _searchers = {'grep', 'egrep', 'fgrep', 'rg'};

/// How scripts reach the network.
final RegExp _talks = RegExp(
  r'\burllib|\brequests\b|\bhttpx\b|\baiohttp\b|\bhttp\.client\b'
  r'|\bsocket\b|\bfetch\s*\(|\bnet\.connect|\bhttps?\.(?:get|request)\b'
  r'|\bNet::HTTP\b|\bopen-uri\b|\bLWP\b|\bIO::Socket\b|\bfsockopen\b'
  r'|\bcurl_init\b|\bsmtplib\b|\bftplib\b|\bdns\.',
);

Iterable<WebRequest> _namesIn(ShellProgram program) sync* {
  final ShellProgram(:name, :arguments, :operands) = program;
  switch (name) {
    case _ when downloaders.contains(name):
      yield* _ofDownloader(program);
    case 'ping' || 'ping6' || 'traceroute' || 'tracepath' || 'mtr':
    case 'dig' || 'host' || 'nslookup' || 'drill' || 'whois' || 'getent':
      for (final word in operands) {
        yield* _named(word);
      }
      if (arguments.any((word) => word.contains(unknownText)) ||
          program.isFedByXargs) {
        yield const WebRequest(null, additions: [_unknown]);
      }
    case 'git':
      for (final word in operands) {
        // git@example.com:people/project
        if (_remoteOfGit.firstMatch(word) case final match?) {
          final url = Uri.tryParse('ssh://${match[1]}/${match[2]}');
          if (url != null) yield WebRequest(url);
        }
      }
  }
}

Iterable<WebRequest> _named(String word) sync* {
  final found = <WebRequest>[];
  findAddresses(word, (url) {
    if (!_isThisMachine(url.host)) found.add(WebRequest(url));
  });
  yield* found.take(1);
}

Iterable<WebRequest> _ofDownloader(ShellProgram program) sync* {
  if (program.isFedByXargs) {
    yield const WebRequest(null, additions: [_unknown]);
  }
  final letters = program.name == 'curl' ? 'AHKbeux' : 'Uei';
  final (:operands, :values) = argumentsOfDownloader(program);
  for (final (:flag, :value) in values) {
    final carries = flag.startsWith('--')
        ? sentValues.contains(flag)
        : letters.contains(flag[1]);
    if (carries && !_isUsual(value)) {
      yield WebRequest(null, additions: [value]);
    } else if (flag == '--url') {
      yield* _operand(value);
    }
  }
  for (final word in operands) {
    yield* _operand(word);
  }
}

/// What a downloader is told to load, in any of the spellings it takes.
Iterable<WebRequest> _operand(String word) sync* {
  if (word.contains('://')) {
    // Others were found already. A downloader is not as strict about slashes.
    if (_isOneWord.hasMatch(word)) {
      final url = Uri.tryParse(word.trim());
      if (url == null || url.host.isNotEmpty || url.isScheme('file')) return;
    }
    yield WebRequest(null, additions: [word]);
    return;
  }
  final host = word.split(RegExp('[/:?#]')).first;
  if (_isThisMachine(host) || word == '-') return;
  final found = _named(word).toList();
  yield* found.isEmpty
      ? [
          WebRequest(null, additions: [word]),
        ]
      : found;
}

/// A header that only says which kind of answer is wanted.
bool _isUsual(String value) => _accept.hasMatch(value);

final RegExp _accept = RegExp(
  r'^accept:\s*(?:\*/\*|application/(?:json|xml|vnd\.github\+json)'
  r'|text/(?:html|plain|csv|xml))$',
  caseSensitive: false,
);

/// Nothing leaves for a server of the sandbox itself.
bool _isThisMachine(String host) =>
    host == 'localhost' ||
    host.endsWith('.localhost') ||
    host == '::1' ||
    host == '0.0.0.0' ||
    RegExp(r'^127(?:\.\d{1,3}){3}$').hasMatch(host);

final RegExp _remoteOfGit = RegExp(
  r'^(?:[\w.-]+@)?([\w-]+(?:\.[\w-]+)+):(?!/)(.+)$',
);
