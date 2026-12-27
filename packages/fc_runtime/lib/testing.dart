/// Stand-ins for the phone, for tests of the runtime and of what is built on
/// it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import 'fc_runtime.dart';

/// A platform that keeps everything in memory and records what it was asked.
final class FakeHost implements HostServices {
  FakeHost({
    List<HostTool> tools = const [],
    this.shell,
    this._status = const DeviceStatus(
      deviceName: 'Test phone',
      model: 'Test',
      platform: 'linux',
      osVersion: '1',
      appVersion: '2.0.0',
      timeZone: 'UTC',
      locale: 'en',
      batteryPercent: 80,
      isCharging: false,
    ),
  }) {
    this.tools.tools.addAll(tools);
  }

  @override
  final FakeSecrets secrets = FakeSecrets();

  @override
  final FakeHostTools tools = FakeHostTools();

  @override
  ShellExecutor? shell;

  @override
  final FakeLeases leases = FakeLeases();

  @override
  final FakeWakes wakes = FakeWakes();

  @override
  final FakeNotifier notifier = FakeNotifier();

  DeviceStatus _status;
  final StreamController<DeviceStatus> _changes = StreamController.broadcast(
    sync: true,
  );

  @override
  DeviceStatus get status => _status;

  set status(DeviceStatus value) {
    _status = value;
    _changes.add(value);
  }

  @override
  Stream<DeviceStatus> get statusChanges => _changes.stream;
}

final class FakeSecrets implements SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String value) async => values[name] = value;

  @override
  Future<void> delete(String name) async => values.remove(name);
}

final class FakeHostTools implements HostToolProvider {
  @override
  final List<HostTool> tools = [];

  /// Calls received so far.
  final List<HostToolCall> calls = [];

  /// Answers a call. The default repeats the arguments.
  Future<ToolResult> Function(HostToolCall call) handler = (call) async =>
      ToolResult(text: jsonEncode(call.arguments));

  final StreamController<void> _changes = StreamController.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  void notifyChanged() => _changes.add(null);

  @override
  Future<ToolResult> run(HostToolCall call) {
    calls.add(call);
    return handler(call);
  }
}

/// A shell whose answers are written in the test.
final class FakeShell implements ShellExecutor {
  FakeShell([this.handler]);

  /// Null answers every command with an empty, successful result.
  Future<ShellResult> Function(ShellCommand command, CancelToken cancel)?
  handler;
  final List<ShellCommand> commands = [];

  @override
  bool isReady = true;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    commands.add(command);
    final result =
        await handler?.call(command, cancel) ??
        const ShellResult(output: [], exitCode: 0);
    if (result.output.isNotEmpty) onOutput?.call(result.output);
    return result;
  }
}

final class FakeLeases implements WorkLeases {
  final List<FakeLease> all = [];

  Iterable<FakeLease> get held => all.where((lease) => !lease.isReleased);

  @override
  Future<WorkLease> acquire(WorkKind kind) async {
    final lease = FakeLease(kind);
    all.add(lease);
    return lease;
  }
}

final class FakeLease implements WorkLease {
  FakeLease(this.kind);

  final WorkKind kind;
  final Completer<void> _expired = Completer();
  bool isReleased = false;

  /// Withdraws the permission, as the OS may do.
  void expire() => _expired.complete();

  @override
  Future<void> get expired => _expired.future;

  @override
  Future<void> release() async => isReleased = true;
}

final class FakeWakes implements WakeScheduler {
  /// The alarm that is set.
  DateTime? at;
  bool isExact = false;

  /// How often an alarm was set or cleared.
  int changes = 0;
  final StreamController<void> _wakes = StreamController.broadcast(sync: true);

  @override
  Future<void> schedule(DateTime? at, {required bool exact}) async {
    this.at = at;
    isExact = exact;
    changes++;
  }

  @override
  Stream<void> get wakes => _wakes.stream;

  void wake() => _wakes.add(null);
}

final class FakeNotifier implements HostNotifier {
  /// Notices on screen, by id.
  final Map<String, HostNotice> visible = {};

  /// Everything ever shown.
  final List<HostNotice> history = [];

  @override
  void show(HostNotice notice) {
    visible[notice.id] = notice;
    history.add(notice);
  }

  @override
  void dismiss(String id) => visible.remove(id);
}

/// A tool made of a function.
final class FakeTool extends Tool {
  FakeTool(
    String name, {
    ToolRisk risk = ToolRisk.read,
    bool isEager = true,
    bool isParallelSafe = false,
    bool hasUntrustedOutput = false,
    String toolset = 'files',
    JsonMap parameters = const {'type': 'object', 'properties': {}},
    Duration timeout = const Duration(minutes: 2),
    this.scope,
    Future<ToolResult> Function(JsonMap arguments, ToolContext context)?
    handler,
  }) : handler = handler ?? ((_, _) async => const ToolResult(text: 'done')),
       descriptor = ToolDescriptor(
         name: name,
         description: 'Test tool $name.',
         parameters: parameters,
         toolset: toolset,
         risk: risk,
         isEager: isEager,
         isParallelSafe: isParallelSafe,
         hasUntrustedOutput: hasUntrustedOutput,
         timeout: timeout,
       );

  @override
  final ToolDescriptor descriptor;
  final Future<ToolResult> Function(JsonMap arguments, ToolContext context)
  handler;
  final String? scope;

  /// Arguments of the calls that ran.
  final List<JsonMap> calls = [];

  @override
  ToolActionSummary describe(JsonMap arguments) => ToolActionSummary(
    action: '$name ${jsonEncode(arguments)}',
    explanation: 'Runs a test tool.',
    scope: scope,
    scopeLabel: scope,
  );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) {
    calls.add(arguments);
    return handler(arguments, context);
  }
}
