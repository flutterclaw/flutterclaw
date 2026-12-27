import 'dart:convert';
import 'dart:io';

import 'package:fc_hermes/fc_hermes.dart';

/// The bash of this machine, in place of the one on a phone.
final class BashShell implements DeviceShell {
  BashShell(this.home);

  final String home;
  final List<ShellScript> started = [];
  final Set<int> _groups = {};

  @override
  Future<ShellProcess> start(ShellScript script) async {
    started.add(script);
    final process = await Process.start(
      'setsid',
      [
        'bash',
        '-c',
        r'exec "$@" 2>&1',
        '_',
        'bash',
        if (script.isLogin) '-l',
        '-c',
        script.command,
      ],
      workingDirectory: home,
      includeParentEnvironment: false,
      environment: {
        'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin',
        'HOME': home,
        'USER': 'lab',
        'TERM': 'dumb',
        'LANG': 'C.UTF-8',
      },
    );
    _groups.add(process.pid);
    process.stdin.done.ignore();
    process.stdin.add(utf8.encode(script.stdin ?? ''));
    process.stdin.close().ignore();
    return _BashProcess(process);
  }

  @override
  Future<void> stopBackground({String? profile}) async {
    _groups
      ..forEach(_killGroup)
      ..clear();
  }

  static void _killGroup(int group) =>
      Process.runSync('kill', ['-9', '--', '-$group']);
}

final class _BashProcess implements ShellProcess {
  _BashProcess(this._process);

  final Process _process;

  @override
  Stream<List<int>> get output => _process.stdout;

  @override
  Future<int> get exitCode async {
    final code = await _process.exitCode;
    return code < 0 ? 1 : code;
  }

  @override
  void kill() => BashShell._killGroup(_process.pid);
}
