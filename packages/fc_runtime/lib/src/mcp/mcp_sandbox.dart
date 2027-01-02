import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/host.dart';
import '../api/mcp_server.dart';
import '../kernel/kernel.dart';
import '../tools/terminal/shell_access.dart' show quietEnvironment;
import '../tools/terminal/terminal_output.dart';
import 'mcp_process.dart';
import 'mcp_program_kind.dart';
import 'mcp_protocol.dart';
import 'mcp_settings.dart';

final Logger _log = Logger('fc.mcp');

/// Runs servers that are programs in the Linux of the phone.
///
/// Each of them is an owner of its own there, so its home and its temporary
/// files are seen by no agent and by no other server. What it writes to its
/// error output goes to a file in that home: the sandbox has one stream for
/// both, and a word of it between the messages would break them.
final class McpSandbox {
  McpSandbox(this._kernel, this._settings);

  /// Programs that run at the same time. The sandbox runs eight commands at
  /// most, and Android ends programs when there are too many; the agents need
  /// their share of both.
  static const int mostAtOnce = 3;
  static const Duration _installTime = Duration(minutes: 10);
  static const int _keptLog = 32 * 1024;
  static const int _shownLog = 16 * 1024;

  final Kernel _kernel;
  final McpSettings _settings;

  /// Those that run, the one that was used last at the end.
  final List<McpProcess> _awake = [];

  /// Commands that were there when they were looked for.
  final Set<String> _found = {};
  final Mutex _installing = Mutex();

  bool get isReady => _kernel.host.shell?.isReady ?? false;

  ShellExecutor get _shell {
    final shell = _kernel.host.shell;
    if (shell == null || !shell.isReady) {
      _found.clear();
      throw const McpTransportError(
        'The server runs in the Linux of the phone, which is not installed. The '
        'user can install it on the page of the service.',
        wasExecuted: false,
      );
    }
    return shell;
  }

  static const McpTransportError _notAllowed = McpTransportError(
    'The user has not allowed this program on this phone yet. They can do it on '
    'the page of the service.',
    wasExecuted: false,
  );

  static ShellOwner _ownerOf(String name) => ShellOwner.service(name);

  /// Keeps the phone awake while a program is made ready. It is worth trying
  /// without it.
  Future<WorkLease?> hold() async {
    try {
      return await _kernel.host.leases.acquire(WorkKind.toolProcess);
    } on Object catch (error) {
      _log.info('Starting a program without a lease: ${error.runtimeType}');
      return null;
    }
  }

  // Who runs

  /// Lets [process] run, and ends the one that has been idle the longest when
  /// there are too many.
  Future<void> enter(McpProcess process) async {
    while (_awake.length >= mostAtOnce) {
      final idle = _awake.where((other) => other.isIdle).firstOrNull;
      if (idle == null) {
        throw const McpTransportError(
          '$mostAtOnce servers of this kind are working already. Try again when '
          'one of them is done.',
          wasExecuted: false,
        );
      }
      await idle.rest();
      _awake.remove(idle);
    }
    _awake.add(process);
  }

  void used(McpProcess process) {
    if (_awake.remove(process)) _awake.add(process);
  }

  void left(McpProcess process) => _awake.remove(process);

  /// Ends those nobody uses, before the phone goes to sleep.
  Future<void> rest() =>
      Future.wait([for (final process in _awake.toList()) process.rest()]);

  // What they need

  /// Installs what the command of [server] needs, which the owner has agreed to
  /// together with the command. [onMissing] is called when something is.
  Future<void> install(
    McpServer server, {
    required CancelToken cancel,
    required void Function() onMissing,
  }) => _installing.run(() async {
    // Nothing at all runs before that, not even its installation.
    if (!_settings.isAllowed(server)) throw _notAllowed;
    final command = server.program!.command;
    final kind = McpProgramKind.of(server.program!);
    final programs = {command, if (kind.needs.contains('git')) 'git'};
    if (_found.containsAll(programs)) return;
    if (!await _areThere(server, programs, cancel)) {
      onMissing();
      if (kind.needs.isNotEmpty) await _add(server, kind.needs, cancel);
      if (kind.needs.isEmpty || !await _areThere(server, programs, cancel)) {
        throw McpTransportError(
          'The program "$command" is not installed in the Linux of the phone.',
          wasExecuted: false,
        );
      }
    }
    _found.addAll(programs);
  });

  Future<bool> _areThere(
    McpServer server,
    Set<String> programs,
    CancelToken cancel,
  ) async {
    final result = await _run(
      server.name,
      [
        for (final name in programs)
          'command -v -- ${_quoted(name)} > /dev/null || exit 1',
      ].join('\n'),
      cancel: cancel,
    );
    cancel.throwIfCancelled();
    return result.exitCode == 0;
  }

  Future<void> _add(
    McpServer server,
    List<String> packages,
    CancelToken cancel,
  ) async {
    final result = await _run(
      server.name,
      '${_openLog(server.name)}'
      'exec apk add --no-cache --no-progress --wait 120 ${packages.join(' ')} '
      '>> "\$log" 2>&1',
      cancel: cancel,
      timeout: _installTime,
    );
    cancel.throwIfCancelled();
    if (result.exitCode == 0) return;
    throw McpTransportError(
      'Installing ${packages.join(' and ')} in the Linux of the phone failed. It '
      'needs a connection to the internet.',
      wasExecuted: false,
    );
  }

  Future<ShellResult> _run(
    String name,
    String script, {
    required CancelToken cancel,
    Duration timeout = const Duration(seconds: 30),
  }) => _shell.run(
    ShellCommand(
      owner: _ownerOf(name),
      command: script,
      environment: quietEnvironment,
      timeout: timeout,
      maxOutputBytes: _shownLog,
    ),
    cancel: cancel,
  );

  /// What somebody who waits is told about [step].
  String? wordsOf(McpStep? step) => switch (step) {
    null => null,
    McpStep.installing => _kernel.say('Installing what the service needs'),
    McpStep.starting => _kernel.say(
      'Starting the service. The first time, its program is downloaded.',
    ),
  };

  // Running

  /// Starts the program of [server]. What it writes to its output comes to
  /// [onOutput]. With [looksForNew], a launcher asks for the newest version.
  Future<McpRun> start(
    McpServer server, {
    required bool looksForNew,
    required void Function(List<int> chunk) onOutput,
  }) async {
    final program = server.program!;
    final values = await _settings.environmentOf(server);
    if (values == null) {
      throw _notAllowed;
    }
    final folder = switch (program.workspaceOf) {
      null => null,
      final agent => _kernel.agents.find(agent)?.workspace,
    };
    final stop = CancelToken();
    // McpRun closes it.
    // ignore: close_sinks
    final input = StreamController<List<int>>();
    final end = _shell
        .run(
          ShellCommand(
            owner: _ownerOf(server.name),
            command:
                '${_openLog(server.name)}'
                'echo "--- \$(date -u "+%Y-%m-%d %H:%M:%S UTC")" >> "\$log"\n'
                'exec ${[
                  _quoted(program.command), //
                  for (final argument in program.arguments) _word(argument, program.variables),
                ].join(' ')} 2>> "\$log"',
            workspace: folder,
            environment: {
              ...quietEnvironment,
              ..._launchers,
              looksForNew
                      ? 'npm_config_prefer_online'
                      : 'npm_config_prefer_offline':
                  'true',
              ...values,
            },
            typed: input.stream,
            // As long as a sandbox allows. It ends when nobody uses it.
            timeout: const Duration(days: 6),
            maxOutputBytes: 1024,
          ),
          cancel: stop,
          onOutput: onOutput,
        )
        .then(
          (result) => result.exitCode,
          onError: (Object error) {
            _log.warning('A server could not be run: ${error.runtimeType}');
            return McpRun.lost;
          },
        );
    return McpRun(input, stop, end);
  }

  /// Keeps launchers from asking, and from saying what nobody reads.
  static const Map<String, String> _launchers = {
    'npm_config_yes': 'true',
    'npm_config_update_notifier': 'false',
    'npm_config_fund': 'false',
    'npm_config_audit': 'false',
    'UV_LINK_MODE': 'copy',
    'UV_NO_PROGRESS': '1',
  };

  /// What the owner reads about the end of [run] with [code].
  McpTransportError problemOf(McpServer server, McpRun run, int code) {
    // It may have been removed since it was found.
    if (code == 127) _found.clear();
    // One that has answered was started, so these codes are its own then.
    final why = run.hasAnswered
        ? null
        : switch (code) {
            127 => 'was not found',
            126 => 'could not be started',
            _ => null,
          };
    if (why != null) {
      return McpTransportError(
        'The program "${server.program!.command}" $why.',
        wasExecuted: false,
      );
    }
    return McpTransportError(switch (code) {
      McpRun.lost => 'The Linux of the phone could not run the program.',
      > 128 => 'The program was ended before it answered.',
      _ => 'The program ended with code $code before it answered.',
    });
  }

  // What is left behind

  static String _folderOf(String name) => '"\$HOME/.fc-services/$name"';

  /// Sets `log` to the file for the error output of the server [name], of which
  /// the end is kept from one start to the next.
  static String _openLog(String name) =>
      'log=${_folderOf(name)}/log\n'
      '(umask 077; mkdir -p ${_folderOf(name)} && '
      'if [ -f "\$log" ]; then tail -c $_keptLog "\$log" > "\$log.new" && '
      'mv "\$log.new" "\$log"; else : > "\$log"; fi) || exit 126\n';

  /// The end of the error output of [name].
  Future<String> outputOf(String name) async {
    if (!isReady) return '';
    final cancel = CancelToken();
    final result = await _run(
      name,
      'tail -c $_shownLog ${_folderOf(name)}/log 2> /dev/null || true',
      cancel: cancel,
    );
    return redactSecrets(plainOutput(result.output).trim());
  }

  /// Ends everything the server [name] runs and deletes its home.
  Future<void> forget(String name) async =>
      _kernel.host.shell?.forget(_ownerOf(name));

  static String _quoted(String text) => "'${text.replaceAll("'", r"'\''")}'";

  /// [argument] as one word for bash. Only here do its variables get their
  /// values, so that these are not in the script.
  static String _word(String argument, Set<String> variables) {
    final word = StringBuffer();
    var from = 0;
    for (final match in _reference.allMatches(argument)) {
      if (!variables.contains(match[1])) continue;
      word
        ..write(_quoted(argument.substring(from, match.start)))
        ..write('"${match[0]}"');
      from = match.end;
    }
    word.write(_quoted(argument.substring(from)));
    return '$word';
  }

  static final RegExp _reference = RegExp(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}');
}

/// One life of a program, from its start to its end.
final class McpRun {
  McpRun(this._input, this._stop, Future<int> end) {
    ended = end.whenComplete(() {
      isOver = true;
      unawaited(_input.close());
      _stop.dispose();
    });
  }

  /// The exit code of a program that Linux could not run.
  static const int lost = -1;

  /// Time to finish by itself after its input has ended.
  static const Duration _grace = Duration(seconds: 2);

  final StreamController<List<int>> _input;
  final CancelToken _stop;

  /// Completes with the exit code, and never with an error.
  late final Future<int> ended;
  bool isOver = false;

  /// Whether it has taken part in a handshake.
  bool hasAnswered = false;

  /// Whether we wanted it to end.
  bool wasStopped = false;

  void write(JsonMap message) {
    if (!_input.isClosed) _input.add(utf8.encode('${jsonEncode(message)}\n'));
  }

  Future<void> stop() async {
    if (!wasStopped) {
      wasStopped = true;
      unawaited(_input.close());
      final timer = Timer(_grace, () => _stop.cancel('stopped'));
      await ended;
      timer.cancel();
    }
    await ended;
  }
}
