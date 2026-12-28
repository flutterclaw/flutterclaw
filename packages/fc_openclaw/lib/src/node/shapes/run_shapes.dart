import 'package:fc_core/fc_core.dart';

import '../node_error.dart';

/// Parameters of `system.which`.
final class WhichQuery {
  const WhichQuery(this.names);

  factory WhichQuery.fromJson(JsonMap json) {
    final names = [
      for (final name in json.strings('bins'))
        if (name.trim().isNotEmpty) name.trim(),
    ];
    if (names.isEmpty) {
      throw const NodeCommandException.invalid('bins required');
    }
    return WhichQuery(names);
  }

  final List<String> names;
}

/// Parameters of `system.run`.
///
/// The gateway has asked its owner only if [isApproved] says so. The phone has
/// the last word and must apply its own rules first.
final class RunRequest {
  const RunRequest({
    required this.argv,
    this.cwd,
    this.environment = const {},
    this.timeout,
    this.agentId,
    this.sessionKey,
    this.runId,
    this.isApproved = false,
  });

  factory RunRequest.fromJson(JsonMap json) {
    final argv = json.strings('command');
    if (argv.isEmpty || argv.length != json.list('command').length) {
      throw const NodeCommandException.invalid('command required');
    }
    final timeoutMs = json.integer('timeoutMs');
    final env = json.object('env') ?? const {};
    return RunRequest(
      argv: argv,
      cwd: json.text('cwd'),
      environment: {
        for (final e in env.entries)
          if (e.value case final String value) e.key: value,
      },
      timeout: timeoutMs == null || timeoutMs <= 0
          ? null
          : Duration(milliseconds: timeoutMs),
      agentId: json.text('agentId'),
      sessionKey: json.text('sessionKey'),
      runId: json.text('runId'),
      isApproved: json.flag('approved'),
    );
  }

  final List<String> argv;
  final String? cwd;
  final Map<String, String> environment;
  final Duration? timeout;
  final String? agentId;
  final String? sessionKey;

  /// The id of the request that the gateway showed for this command, if it did.
  final String? runId;
  final bool isApproved;

  /// [argv] in one line, exactly as the gateway writes it. It refuses to run
  /// a command whose text differs.
  String get text => [
    for (final word in argv)
      word.isEmpty
          ? '""'
          : _needsQuotes.hasMatch(word)
          ? '"${word.replaceAll('"', r'\"')}"'
          : word,
  ].join(' ');

  /// What the shell gets when the command is no more than a line for it, which
  /// is how agents run everything.
  String? get shellLine => switch (argv) {
    ['/bin/sh', '-c' || '-lc', final line] when line.trim().isNotEmpty => line,
    _ => null,
  };

  static final RegExp _needsQuotes = RegExp(r'[\s"]');
}

/// Result of `system.run.prepare`: what `system.run` is going to get.
///
/// It says that the phone asks its user by itself, so the gateway asks its
/// owner only if its own settings want that.
final class PreparedRun {
  const PreparedRun(this.request);

  final RunRequest request;

  JsonMap toJson() {
    final preview = request.shellLine?.trim();
    return {
      'plan': {
        'argv': request.argv,
        'cwd': request.cwd,
        'commandText': request.text,
        'commandPreview': ?preview,
        'agentId': request.agentId,
        'sessionKey': request.sessionKey,
      },
      // Gives the user time to answer beyond the time of the command.
      'execHost': 'app',
      'execPolicy': {'security': 'full', 'ask': 'off'},
      'allowAlwaysCoverage': {'complete': false, 'patterns': <Object?>[]},
    };
  }
}

/// Result of `system.run`.
final class RunResult {
  const RunResult({
    required this.stdout,
    required this.stderr,
    this.exitCode,
    this.timedOut = false,
    this.error,
  });

  final String stdout;
  final String stderr;

  /// Null if the process did not exit by itself.
  final int? exitCode;
  final bool timedOut;

  /// Why the process could not be started.
  final String? error;

  JsonMap toJson() => {
    'exitCode': ?exitCode,
    'timedOut': timedOut,
    'success': exitCode == 0 && !timedOut && error == null,
    'stdout': stdout,
    'stderr': stderr,
    // The one member that must be present even without a value.
    'error': error,
  };
}
