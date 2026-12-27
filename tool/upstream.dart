// What changed in Hermes Agent and OpenClaw since the versions that we follow.
//
//   dart run tool/upstream.dart                 compare both with their main branch
//   dart run tool/upstream.dart hermes          only one of them
//   dart run tool/upstream.dart hermes --pin    follow today's version from now on
//   dart run tool/upstream.dart hermes --from ~/src/hermes-agent
//                                               use a clone that is there already
//
// Prints a report in Markdown. Exit code 0: nothing that we use has changed,
// 1: something that we use has changed, 2: the comparison was not possible.
// tool/upstream/pins.json says which versions we follow and which files matter.
// `--pin` also renews the schemas in the tests that check our messages: what
// fails after that is what is left to do. See docs/architecture/upstream.md.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'upstream/contract.dart';
import 'upstream/fixtures.dart';

const _pinsPath = 'tool/upstream/pins.json';

Future<void> main(List<String> arguments) async {
  final pins = _object(jsonDecode(File(_pinsPath).readAsStringSync()));
  final from = arguments.indexOf('--from');
  final names = [
    for (final (index, argument) in arguments.indexed)
      if (!argument.startsWith('--') && (from < 0 || index != from + 1))
        argument,
  ];
  final unknown = names.where((name) => !pins.containsKey(name)).toList();
  if (unknown.isNotEmpty || (from >= 0 && names.length != 1)) {
    stderr.writeln(
      'Usage: dart run tool/upstream.dart [${pins.keys.join('|')}] '
      '[--pin] [--from <clone>]',
    );
    exit(2);
  }

  var status = 0;
  for (final name in names.isEmpty ? pins.keys.toList() : names) {
    final pin = _object(pins[name]);
    try {
      final clone = from < 0
          ? await _Clone.fetch(name, pin)
          : await _Clone.at(arguments[from + 1], pin);
      final report = await _compare(name, pin, clone);
      print(report.text);
      if (report.touchesUs && status == 0) status = 1;
      if (arguments.contains('--pin')) {
        pin['commit'] = clone.head;
        pin['version'] = await _version(name, clone);
        if (name == 'hermes') await _renewFixtures(pin, clone);
      }
    } on _Failure catch (failure) {
      stderr.writeln('${pin['title']}: ${failure.message}');
      status = 2;
    }
  }
  if (arguments.contains('--pin') && status != 2) {
    File(_pinsPath).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(pins)}\n',
    );
    status = 0;
  }
  exit(status);
}

Future<({String text, bool touchesUs})> _compare(
  String name,
  Map<String, Object?> pin,
  _Clone clone,
) async {
  final out = StringBuffer();
  final version = await _version(name, clone);
  out.writeln(
    '# ${pin['title']}: ${pin['version']} '
    '(`${clone.pinned.substring(0, 8)}`) → $version '
    '(`${clone.head.substring(0, 8)}`)\n',
  );
  if (clone.pinned == clone.head) {
    out.writeln('No new commits.\n');
    return (text: '$out', touchesUs: false);
  }
  out.writeln('${pin['repository']}/compare/${clone.pinned}...${clone.head}\n');

  Future<List<Entry>> entries(String commit) async {
    final texts = [
      for (final path in _strings(pin['contract']))
        await clone.read(commit, path),
    ];
    return name == 'hermes'
        ? hermesEntries(texts.single)
        : openClawEntries(texts.join('\n'));
  }

  final old = await entries(clone.pinned);
  final now = await entries(clone.head);
  if (old.isEmpty || now.isEmpty) {
    throw const _Failure(
      'the contract could not be read. Its files may have moved: '
      'see "contract" in $_pinsPath.',
    );
  }
  final users = _usersOf(_strings(pin['sources']));
  final changes = compare(old, now);
  bool isOurs(Change change) =>
      change.entry.kind == 'constant' || users.containsKey(change.entry.name);

  final touched = [
    for (final change in changes)
      if (!change.isNew && isOurs(change)) change,
  ];
  void section(String title, List<Change> changes, {bool withUsers = false}) {
    if (changes.isEmpty) return;
    out.writeln('## $title (${changes.length})\n');
    for (final Change(:entry, :lines) in changes) {
      final by = withUsers ? users[entry.name] : null;
      out.writeln(
        '- ${entry.kind} `${entry.name}`'
        '${by == null ? '' : ', used by ${by.join(' and ')}'}'
        '${lines.isEmpty && entry.summary.isNotEmpty ? ': ${entry.summary}' : ''}',
      );
      for (final line in lines) {
        out.writeln('  - `$line`');
      }
    }
    out.writeln();
  }

  section('Changed, and we use it', touched, withUsers: true);
  section('New', [
    for (final change in changes)
      if (change.isNew) change,
  ]);
  section('Changed, but we do not use it', [
    for (final change in changes)
      if (!change.isNew && !isOurs(change)) change,
  ]);

  final files = await clone.changedFiles(_strings(pin['watch']));
  if (files.isNotEmpty) {
    out.writeln('## Files to read (${files.length})\n');
    for (final file in files.take(80)) {
      out.writeln('- $file');
    }
    if (files.length > 80) out.writeln('- and ${files.length - 80} more');
    out.writeln();
  }
  if (changes.isEmpty && files.isEmpty) {
    out.writeln('Nothing changed in the protocol.\n');
  }
  return (text: '$out', touchesUs: touched.isNotEmpty);
}

Future<void> _renewFixtures(Map<String, Object?> pin, _Clone clone) async {
  final fixtures = ContractFixtures(
    await clone.read(clone.head, _strings(pin['contract']).single),
  );
  final client = _usersOf(['packages/fc_hermes/lib']);
  void renew(
    String path,
    Map<String, Object?> Function(Map<String, Object?> current) make,
  ) {
    final file = File(path);
    final current = _object(jsonDecode(file.readAsStringSync()));
    file.writeAsStringSync('${jsonEncode(make(current))}\n');
  }

  renew(
    'packages/fc_hermes/test/fixtures/schemas.json',
    (_) => fixtures.forClient(client.containsKey),
  );
  renew(
    'packages/fc_gateway/test/hermes/schema/hermes_schema.json',
    fixtures.forGateway,
  );
  renew(
    'packages/fc_gateway/test/hermes/catalog/contract_gwr.json',
    fixtures.forCatalog,
  );
}

/// The names in quotes in our sources, with the packages that mention them.
Map<String, List<String>> _usersOf(List<String> sources) {
  final users = <String, Set<String>>{};
  for (final source in sources) {
    final package = source.split('/')[1];
    for (final file in Directory(
      source,
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final names = RegExp(r"'([A-Za-z][\w.-]*)'");
      for (final match in names.allMatches(file.readAsStringSync())) {
        (users[match[1]!] ??= {}).add(package);
      }
    }
  }
  return {
    for (final MapEntry(:key, :value) in users.entries)
      key: value.toList()..sort(),
  };
}

Future<String> _version(String name, _Clone clone) async {
  final (path, pattern) = name == 'hermes'
      ? ('pyproject.toml', RegExp(r'^version\s*=\s*"([^"]+)"', multiLine: true))
      : ('package.json', RegExp(r'"version":\s*"([^"]+)"'));
  final text = await clone.read(clone.head, path);
  return pattern.firstMatch(text)?[1] ?? 'unknown version';
}

/// A clone that holds the two commits to compare, with few of their files.
final class _Clone {
  const _Clone(this.directory, this.pinned, this.head);

  static Future<_Clone> fetch(String name, Map<String, Object?> pin) async {
    final directory = '.dart_tool/upstream/$name';
    Directory(directory).createSync(recursive: true);
    if (!Directory('$directory/.git').existsSync()) {
      await _git(directory, ['init', '--quiet']);
      await _git(directory, [
        'remote',
        'add',
        'origin',
        '${pin['repository']}',
      ]);
    }
    // Commits and folders only. Git loads the few files we read on demand.
    Future<String> load(String commit) async {
      await _git(directory, [
        'fetch',
        '--quiet',
        '--depth=1',
        '--filter=blob:none',
        'origin',
        commit,
      ]);
      return _git(directory, ['rev-parse', 'FETCH_HEAD']);
    }

    final pinned = await load('${pin['commit']}');
    return _Clone(directory, pinned, await load('HEAD'));
  }

  static Future<_Clone> at(String directory, Map<String, Object?> pin) async =>
      _Clone(
        directory,
        await _git(directory, ['rev-parse', '${pin['commit']}^{commit}']),
        await _git(directory, ['rev-parse', 'HEAD']),
      );

  final String directory;
  final String pinned;
  final String head;

  Future<String> read(String commit, String path) =>
      _git(directory, ['show', '$commit:$path']);

  Future<List<String>> changedFiles(List<String> watched) async {
    final lines = await _git(directory, [
      'diff',
      '--numstat',
      '--no-renames',
      pinned,
      head,
      '--',
      ...watched,
    ]);
    return [
      for (final line in lines.split('\n').where((line) => line.isNotEmpty))
        if (line.split('\t') case [final added, final removed, final path])
          '`$path` +$added −$removed',
    ];
  }
}

Future<String> _git(String directory, List<String> arguments) async {
  final result = await Process.run(
    'git',
    ['-C', directory, ...arguments],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw _Failure('git ${arguments.first} failed: ${result.stderr}'.trim());
  }
  return (result.stdout as String).trimRight();
}

final class _Failure implements Exception {
  const _Failure(this.message);

  final String message;
}

Map<String, Object?> _object(Object? value) => value! as Map<String, Object?>;

List<String> _strings(Object? value) => (value! as List<Object?>).cast();
