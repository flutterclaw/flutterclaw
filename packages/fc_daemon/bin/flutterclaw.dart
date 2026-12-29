import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:fc_core/fc_core.dart' show errorOutline;
import 'package:fc_daemon/src/headless/console.dart';
import 'package:fc_daemon/src/headless/headless_host.dart';
import 'package:fc_daemon/src/local_node.dart';
import 'package:logging/logging.dart';

/// The agent and its gateway without a phone and without a screen.
///
/// This is how the conformance tests put the clients of Hermes and OpenClaw in
/// front of the code that runs on a phone. It is not meant for daily use: the
/// secrets are in a file and commands run without a sandbox.
Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('home', help: 'Data directory. By default a temporary one.')
    ..addOption('port', defaultsTo: '9120', help: 'For Hermes clients.')
    ..addOption(
      'openclaw-port',
      defaultsTo: '18789',
      help: 'For OpenClaw clients.',
    )
    ..addOption('api-port', help: 'Turns the API server on.')
    ..addFlag('lan', help: 'Reachable from the local network.')
    ..addOption('provider-url', help: 'An OpenAI-compatible server.')
    ..addOption('model', help: 'Model of that server.')
    ..addFlag('shell', help: 'Lets the agent run commands on this computer.')
    ..addFlag('verbose', abbr: 'v', help: 'Logs everything to stderr.')
    ..addFlag('help', abbr: 'h', negatable: false);
  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\n\n${parser.usage}');
    exitCode = 64;
    return;
  }
  if (options.flag('help')) {
    stdout.writeln('${parser.usage}\n\nLines on stdin:\n${Console.help}');
    return;
  }

  Logger.root
    ..level = options.flag('verbose') ? Level.ALL : Level.WARNING
    ..onRecord.listen((record) {
      stderr.writeln(
        '${record.time.toIso8601String()} ${record.level.name} '
        '${record.loggerName}: ${record.message}'
        '${switch (record.error) {
          null => '',
          final error => ': ${errorOutline(error)}',
        }}'
        '${record.stackTrace == null ? '' : '\n${record.stackTrace}'}',
      );
    });

  final given = options.option('home');
  final home = given == null
      ? Directory.systemTemp.createTempSync('flutterclaw_')
      : (Directory(given)..createSync(recursive: true));
  const version = '2.0.0';
  final host = HeadlessHost(
    secretsFile: '${home.path}/secrets.json',
    version: version,
    hasShell: options.flag('shell'),
  );
  final node = await LocalNode.start(
    NodeOptions(home: '${home.path}/data', version: version),
    host: host,
    configure: _settingsOf(options),
  );
  final console = Console(node, print: stdout.writeln);
  await console.run('key Console');
  if (options.flag('shell')) await console.allowPrograms();
  console
    ..status()
    ..say('ready', {'home': home.path, 'pid': pid});
  final notices = host.notices.listen(
    (notice) => console.say('notice', {
      'kind': notice.kind.name,
      'title': notice.title,
      'body': notice.body,
      'session_id': ?notice.sessionId,
      'prompt_id': ?notice.promptId,
    }),
  );

  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final signals = [
    ProcessSignal.sigint.watch().listen((_) => finish()),
    ProcessSignal.sigterm.watch().listen((_) => finish()),
  ];
  final lines = stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) async {
        if (!await console.run(line)) finish();
      });
  await done.future;

  await lines.cancel();
  await notices.cancel();
  for (final signal in signals) {
    await signal.cancel();
  }
  await console.close();
  await node.close();
  host.close();
  if (given == null) home.deleteSync(recursive: true);
}

Map<String, Object?> _settingsOf(ArgResults options) {
  int? port(String name) => switch (options.option(name)) {
    final text? => int.parse(text),
    null => null,
  };

  final provider = options.option('provider-url');
  return {
    'gateway': {
      'enabled': true,
      'lan': options.flag('lan'),
      'port': port('port'),
      'openclaw_port': port('openclaw-port'),
      'peer_api': options.wasParsed('api-port'),
      'peer_api_port': ?port('api-port'),
    },
    if (provider != null) ...{
      'providers': {
        'lab': {'name': 'Lab', 'base_url': provider},
      },
      'model': {'default': 'lab/${options.option('model') ?? 'mock'}'},
    },
  };
}
