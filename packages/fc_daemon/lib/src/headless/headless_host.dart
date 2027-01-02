import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show NoPhoneModel, PhoneModel;
import 'package:fc_runtime/fc_runtime.dart';

/// Stands in for the phone when the agent runs on a computer: no sensors, no
/// battery and nothing that keeps it awake.
final class HeadlessHost implements HostServices {
  HeadlessHost({
    required String secretsFile,
    required String version,
    bool hasShell = false,
  }) : secrets = FileSecrets(secretsFile),
       shell = hasShell
           ? ProcessShell(
               servicesHome: '${File(secretsFile).parent.path}/services',
             )
           : null,
       status = DeviceStatus(
         deviceName: Platform.localHostname,
         platform: Platform.operatingSystem,
         osVersion: Platform.operatingSystemVersion,
         appVersion: version,
         locale: Platform.localeName.split('.').first.replaceAll('_', '-'),
         isForeground: false,
       );

  @override
  final SecretStore secrets;

  @override
  final ShellExecutor? shell;

  @override
  late final HostNotifier notifier = _Notifier(_notices);

  /// What a phone would show as a notification. The agent picks up its work
  /// while it starts, so what comes before anybody listens is kept.
  Stream<HostNotice> get notices => _notices.stream;

  final StreamController<HostNotice> _notices = StreamController();

  @override
  final DeviceStatus status;

  @override
  SpeechSynthesis? get speechSynthesis => null;

  @override
  PhoneModel get phoneModel => const NoPhoneModel();

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) async => null;

  /// Nothing in plain Dart reads the formats of cameras.
  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) async => null;

  @override
  Phrases get phrases => const Phrases();

  @override
  Stream<DeviceStatus> get statusChanges => const Stream.empty();

  @override
  late final HostToolProvider tools = _OneTool(status);

  @override
  final WorkLeases leases = const _FreeLeases();

  @override
  final TimerWakes wakes = TimerWakes();

  @override
  PlaceWatcher get places => const NoPlaces();

  void close() {
    wakes.close();
    unawaited(_notices.close());
  }
}

/// Secrets in a file that only its owner can read. A phone has a keychain
/// instead.
final class FileSecrets implements SecretStore {
  FileSecrets(String path) : _file = File(path);

  final File _file;
  final Mutex _writing = Mutex();

  @override
  Future<String?> read(String name) async => _load()[name];

  @override
  Future<void> write(String name, String value) =>
      _change((all) => all[name] = value);

  @override
  Future<void> delete(String name) => _change((all) => all.remove(name));

  Map<String, String> _load() {
    if (!_file.existsSync()) return {};
    return (jsonDecode(_file.readAsStringSync()) as Map).cast<String, String>();
  }

  Future<void> _change(void Function(Map<String, String> all) change) =>
      _writing.run(() async {
        final all = _load();
        change(all);
        final next = File('${_file.path}.new');
        next.parent.createSync(recursive: true);
        next.writeAsStringSync('');
        // Before the secrets are in it.
        if (!Platform.isWindows) {
          await Process.run('chmod', ['600', next.path]);
        }
        next
          ..writeAsStringSync(jsonEncode(all), flush: true)
          ..renameSync(_file.path);
      });
}

/// Runs commands on this computer, without a sandbox. Agents have the home of
/// whoever started the program.
final class ProcessShell implements ShellExecutor {
  const ProcessShell({this._servicesHome});

  /// Has a home for each MCP server that is a program, so that these do not
  /// share the settings and the downloads of the person at this computer.
  final String? _servicesHome;

  Directory? _homeOf(ShellOwner owner) {
    final service = RegExp(r'^service:([a-z0-9][a-z0-9_-]*)$')
        .firstMatch(owner.name)?[1];
    final home = _servicesHome;
    return service == null || home == null ? null : Directory('$home/$service');
  }

  @override
  bool get isReady => true;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final workspace = command.workspace;
    final script = workspace == null
        ? command.command
        : command.command.replaceAll(ShellExecutor.workspacePath, workspace);
    final home = await _homeOf(command.owner)?.create(recursive: true);
    // In a session of its own, so that everything it starts can be ended.
    final process = await Process.start(
      'setsid',
      ['bash', if (command.isLoginShell) '-l', '-c', script],
      workingDirectory:
          command.workingDirectory?.replaceFirst(
            ShellExecutor.workspacePath,
            workspace ?? '',
          ) ??
          workspace ??
          home?.path,
      environment: {'HOME': ?home?.path, ...command.environment},
    );
    final output = BytesBuilder(copy: false);
    var wasCut = false;
    // Keeps the end only: a server can run for days.
    Uint8List cut() {
      final bytes = output.takeBytes();
      final excess = bytes.length - command.maxOutputBytes;
      if (excess <= 0) return bytes;
      wasCut = true;
      return bytes.sublist(excess);
    }

    void add(List<int> chunk) {
      output.add(chunk);
      if (output.length > 2 * command.maxOutputBytes + 65536) output.add(cut());
      onOutput?.call(chunk);
    }

    final streams = [process.stdout.listen(add), process.stderr.listen(add)];
    if (command.stdin case final input?) process.stdin.add(input);
    // A program that has ended does not take any more.
    process.stdin.done.ignore();
    final typing = command.typed?.listen(
      process.stdin.add,
      onDone: () => process.stdin.close().ignore(),
    );
    if (typing == null) process.stdin.close().ignore();

    int? endedAs;
    void end(int code) {
      endedAs ??= code;
      Process.killPid(-process.pid, ProcessSignal.sigkill);
    }

    final timer = Timer(command.timeout, () => end(124));
    final detach = cancel.onCancel((_) => end(130));
    final code = await process.exitCode;
    timer.cancel();
    detach();
    unawaited(typing?.cancel());
    // What a background process still holds open is not waited for.
    await [for (final stream in streams) stream.asFuture<void>()].wait
        .timeout(const Duration(milliseconds: 200), onTimeout: () => const []);
    for (final stream in streams) {
      await stream.cancel();
    }
    return ShellResult(
      output: cut(),
      exitCode: endedAs ?? code,
      wasTruncated: wasCut,
    );
  }

  /// The home of an agent belongs to whoever started the program, so it stays.
  @override
  Future<void> forget(ShellOwner owner) async {
    final home = _homeOf(owner);
    if (home != null && home.existsSync()) await home.delete(recursive: true);
  }
}

/// Alarms that work as long as the process runs.
final class TimerWakes implements WakeScheduler {
  final StreamController<void> _wakes = StreamController.broadcast();
  Timer? _timer;

  @override
  Stream<void> get wakes => _wakes.stream;

  @override
  Future<void> schedule(DateTime? at) async {
    _timer?.cancel();
    if (at == null) return;
    final delay = at.difference(DateTime.now());
    _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (!_wakes.isClosed) _wakes.add(null);
    });
  }

  void close() {
    _timer?.cancel();
    unawaited(_wakes.close());
  }
}

/// The one tool of a phone that a computer can stand in for, so that programs
/// which get only those see one.
final class _OneTool implements HostToolProvider {
  const _OneTool(this._status);

  final DeviceStatus _status;

  @override
  List<HostTool> get tools => const [
    HostTool(
      descriptor: ToolDescriptor(
        name: 'phone_status',
        toolset: 'phone',
        isParallelSafe: true,
        description: 'System and app version of this phone.',
        parameters: {'type': 'object', 'properties': <String, Object?>{}},
      ),
    ),
  ];

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<ToolResult> run(HostToolCall call) async => ToolResult.json({
    'system': _status.platform,
    'app_version': _status.appVersion,
  });

  @override
  Future<ToolActionSummary> describe(HostToolCall call) async =>
      const ToolActionSummary(
        action: 'Read the state of the phone',
        explanation: 'Reads system and version.',
      );

  @override
  Future<void> turnEnded(String turnId) async {}

  @override
  Future<void> beginAnew() async {}

  @override
  ScreenReach get screenReach => ScreenReach.nobody;

  @override
  Stream<ScreenReach> get screenReaches => const Stream.empty();

  @override
  Future<void> userAsked({required bool isWaiting}) async {}
}

final class _FreeLeases implements WorkLeases {
  const _FreeLeases();

  @override
  Future<WorkLease> acquire(WorkKind kind) async => const _FreeLease();
}

final class _FreeLease implements WorkLease {
  const _FreeLease();

  @override
  Future<void> get expired => Completer<void>().future;

  @override
  Future<void> release() async {}
}

final class _Notifier implements HostNotifier {
  const _Notifier(this._notices);

  final StreamController<HostNotice> _notices;

  @override
  void show(HostNotice notice) => _notices.add(notice);

  @override
  void dismiss(String id) {}
}
