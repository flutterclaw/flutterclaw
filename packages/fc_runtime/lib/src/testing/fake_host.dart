import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show NoPhoneModel, PhoneModel;

import '../api/host.dart';
import '../api/shell_setup.dart';
import '../api/tool.dart';

/// A platform that keeps everything in memory and records what it was asked.
final class FakeHost implements HostServices {
  FakeHost({
    List<HostTool> tools = const [],
    this.shell,
    this.speechSynthesis,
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
  final FakePlaces places = FakePlaces();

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

  /// What the phone hears in every recording. Null when it cannot listen.
  String? hears;

  /// What the last recording can be given up with.
  CancelToken? hearingCancel;

  /// Null, as on a computer, unless a test gives one.
  @override
  FakeSpeechSynthesis? speechSynthesis;

  /// None, as on a computer, unless a test gives one.
  @override
  PhoneModel phoneModel = const NoPhoneModel();

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) async {
    hearingCancel = cancel;
    return hears;
  }

  /// What the phone makes of the picture at a path. By itself it reads none.
  List<int>? Function(String path, int maxSide)? copiesPicture;

  /// The pictures it was asked for, in this order.
  final List<({String path, int maxSide})> copied = [];

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) async {
    copied.add((path: path, maxSide: maxSide));
    return switch (copiesPicture?.call(path, maxSide)) {
      null => null,
      final jpeg => Uint8List.fromList(jpeg),
    };
  }

  @override
  Phrases phrases = const Phrases();

  @override
  Stream<DeviceStatus> get statusChanges => _changes.stream;

  /// Whether anybody still listens to the platform.
  bool get hasListeners =>
      _changes.hasListener ||
      tools._changes.hasListener ||
      wakes._wakes.hasListener ||
      places._crossings.hasListener;
}

/// Writes the words themselves where the sound would be, behind the beginning
/// of an MPEG-4 file.
final class FakeSpeechSynthesis implements SpeechSynthesis {
  /// What was asked to be said, in order.
  final List<({String text, String? language})> said = [];

  /// Set it to have nothing come out, as with a phone without a voice.
  bool isMute = false;

  /// Whether it can write Opus, as newer phones with Android can.
  bool writesOpus = false;

  @override
  Future<List<int>?> synthesize(
    String text, {
    String? language,
    bool prefersOpus = false,
    CancelToken? cancel,
  }) async {
    said.add((text: text, language: language));
    if (isMute) return null;
    final isOpus = prefersOpus && writesOpus;
    return [
      if (isOpus)
        ...ascii.encode('OggS')
      else ...[
        0,
        0,
        0,
        24,
        ...ascii.encode('ftypM4A '),
      ],
      ...utf8.encode(text),
    ];
  }
}

final class FakeSecrets implements SecretStore {
  final Map<String, String> values = {};

  /// Called before each change, which does not happen if this throws.
  void Function(String name)? onChange;

  /// What each operation waits for, as the keychain of a phone takes its time.
  Future<void> Function()? takesTime;

  @override
  Future<String?> read(String name) async {
    await takesTime?.call();
    return values[name];
  }

  @override
  Future<void> write(String name, String value) async {
    await takesTime?.call();
    onChange?.call(name);
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    await takesTime?.call();
    onChange?.call(name);
    values.remove(name);
  }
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

  /// Calls that had to be described so far.
  final List<HostToolCall> described = [];

  /// Describes a call. The default shows the arguments, and an "always" covers
  /// the action.
  Future<ToolActionSummary> Function(HostToolCall call) describer =
      (call) async {
        final action = call.arguments.str('action');
        final what = action == null ? call.name : '${call.name}: $action';
        return ToolActionSummary(
          action: '$what ${jsonEncode(call.arguments)}',
          explanation: 'Uses the phone.',
          scope: what,
          scopeLabel: what,
          facts: ActionFacts(operation: action),
        );
      };

  @override
  Future<ToolActionSummary> describe(HostToolCall call) {
    described.add(call);
    return describer(call);
  }

  /// Turns whose end was reported, in order.
  final List<String> endedTurns = [];

  @override
  Future<void> turnEnded(String turnId) async => endedTurns.add(turnId);

  /// How often a runtime began to use the tools.
  int beginnings = 0;

  @override
  Future<void> beginAnew() async => beginnings++;

  ScreenReach _reach = ScreenReach.nobody;
  final StreamController<ScreenReach> _reaches = StreamController.broadcast(
    sync: true,
  );

  @override
  ScreenReach get screenReach => _reach;

  /// An agent takes other apps on the screen, or gives them back.
  set screenReach(ScreenReach reach) {
    _reach = reach;
    _reaches.add(reach);
  }

  @override
  Stream<ScreenReach> get screenReaches => _reaches.stream;

  /// Whether the user is being asked something, as the phone was told.
  bool isUserAsked = false;

  /// Hears of it as well.
  Future<void> Function({required bool isWaiting})? onUserAsked;

  @override
  Future<void> userAsked({required bool isWaiting}) async {
    isUserAsked = isWaiting;
    await onUserAsked?.call(isWaiting: isWaiting);
  }
}

/// A shell whose answers are written in the test.
final class FakeShell implements SetUpShell {
  FakeShell([this.handler]);

  /// Null answers every command with an empty, successful result.
  Future<ShellResult> Function(ShellCommand command, CancelToken cancel)?
  handler;
  final List<ShellCommand> commands = [];

  /// Owners whose files were deleted, in order.
  final List<ShellOwner> forgotten = [];

  @override
  bool isReady = true;

  /// What could be installed. Installing it succeeds, unless [onSetUp] says
  /// something else.
  @override
  ShellSetup? setup;
  Future<void> Function(CancelToken cancel, void Function(double)? onProgress)?
  onSetUp;

  /// How often it was set up.
  int setUps = 0;

  @override
  Future<void> setUp({
    required CancelToken cancel,
    void Function(double done)? onProgress,
  }) async {
    setUps++;
    await onSetUp?.call(cancel, onProgress);
    isReady = true;
    setup = null;
  }

  @override
  Future<void> forget(ShellOwner owner) async => forgotten.add(owner);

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

  /// How often an alarm was set or cleared.
  int changes = 0;
  final StreamController<void> _wakes = StreamController.broadcast(sync: true);

  @override
  Future<void> schedule(DateTime? at) async {
    this.at = at;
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

  /// Set for a phone that cannot show anything now.
  Exception? error;

  @override
  void show(HostNotice notice) {
    if (error case final error?) throw error;
    visible[notice.id] = notice;
    history.add(notice);
  }

  @override
  void dismiss(String id) => visible.remove(id);
}

final class FakePlaces implements PlaceWatcher {
  /// What is watched now.
  List<WatchedPlace> watched = const [];

  /// Crossings somebody has stored.
  final List<String> confirmed = [];
  final StreamController<PlaceCrossing> _crossings = StreamController.broadcast(
    sync: true,
  );

  @override
  Future<void> watch(List<WatchedPlace> places) async => watched = places;

  @override
  Stream<PlaceCrossing> get crossings => _crossings.stream;

  @override
  Future<void> confirm(String id) async => confirmed.add(id);

  /// The phone comes to a place or leaves it.
  void cross(PlaceCrossing crossing) => _crossings.add(crossing);
}
