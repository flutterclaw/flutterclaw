import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show PhoneModel;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show LocalEnergy;

/// A runtime of which a test replaces a part. Everything else is the real one.
final class WrappedRuntime implements ClawRuntime {
  WrappedRuntime(
    this._real, {
    HostServices? host,
    PromptService? prompts,
    ConfigService? config,
  }) : host = host ?? _real.host,
       prompts = prompts ?? _real.prompts,
       config = config ?? _real.config;

  final ClawRuntime _real;

  @override
  final HostServices host;
  @override
  final PromptService prompts;
  @override
  late final EnergyService energy = LocalEnergy(host);

  @override
  Stream<RuntimeEvent> get events => _real.events;
  @override
  AgentService get agents => _real.agents;
  @override
  SessionService get sessions => _real.sessions;
  @override
  InteractionService get interactions => _real.interactions;
  @override
  CommandService get commands => _real.commands;
  @override
  final ConfigService config;
  @override
  CronService get cron => _real.cron;
  @override
  DeliveryService get deliveries => _real.deliveries;
  @override
  MediaService get media => _real.media;
  @override
  KeyValueStore get storage => _real.storage;

  @override
  dynamic noSuchMethod(Invocation invocation) => _missing(invocation);
}

/// A phone whose keychain can be closed, as it is between its start and the
/// moment it is unlocked.
base class LockedHost implements HostServices, SecretStore {
  LockedHost(this._real);

  final HostServices _real;
  bool isLocked = true;

  @override
  SecretStore get secrets => this;

  @override
  Future<String?> read(String name) async =>
      isLocked ? throw const _Locked() : await _real.secrets.read(name);
  @override
  Future<void> write(String name, String value) async =>
      isLocked ? throw const _Locked() : await _real.secrets.write(name, value);
  @override
  Future<void> delete(String name) async =>
      isLocked ? throw const _Locked() : await _real.secrets.delete(name);

  @override
  DeviceStatus get status => _real.status;
  @override
  Phrases get phrases => _real.phrases;
  @override
  PhoneModel get phoneModel => _real.phoneModel;

  @override
  Stream<DeviceStatus> get statusChanges => _real.statusChanges;
  @override
  WorkLeases get leases => _real.leases;
  @override
  WakeScheduler get wakes => _real.wakes;
  @override
  PlaceWatcher get places => _real.places;

  @override
  dynamic noSuchMethod(Invocation invocation) => _missing(invocation);
}

final class _Locked implements Exception {
  const _Locked();
}

/// Refuses prompts with [problem] as long as there is one.
final class RefusingPrompts implements PromptService {
  RefusingPrompts(this._real, this.problem);

  final PromptService _real;
  Object? problem;

  @override
  Future<Admission> submit(
    PromptSubmission prompt, {
    required Principal by,
  }) async {
    if (problem case final problem?) {
      Error.throwWithStackTrace(problem, StackTrace.current);
    }
    return _real.submit(prompt, by: by);
  }

  @override
  Future<bool> correct(
    PromptSubmission prompt, {
    required Principal by,
    String? about,
  }) => _real.correct(prompt, by: by, about: about);

  @override
  bool hasTaken({
    required String sessionId,
    required String submissionId,
    required Principal by,
  }) =>
      _real.hasTaken(sessionId: sessionId, submissionId: submissionId, by: by);

  @override
  Admission? find(String admissionId) => _real.find(admissionId);

  @override
  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required Principal by,
  }) => _real.findSubmission(
    sessionId: sessionId,
    submissionId: submissionId,
    by: by,
  );

  @override
  Future<void> interrupt(
    String sessionId, {
    int? generation,
    bool holdQueue = true,
    StopReason reason = StopReason.user,
  }) => _real.interrupt(
    sessionId,
    generation: generation,
    holdQueue: holdQueue,
    reason: reason,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => _missing(invocation);
}

/// Refuses changes of the configuration as long as [isFull].
final class FullDisk implements ConfigService {
  FullDisk(this._real);

  final ConfigService _real;
  bool isFull = false;

  @override
  ConfigSnapshot get snapshot => _real.snapshot;

  @override
  Object? value(String path) => _real.value(path);

  @override
  Future<ConfigSnapshot> patch(
    JsonMap patch, {
    String? baseHash,
    bool byOwner = false,
  }) async => isFull
      ? throw const RuntimeRefusal(RefusalReason.storageUnavailable)
      : await _real.patch(patch, baseHash: baseHash, byOwner: byOwner);

  @override
  dynamic noSuchMethod(Invocation invocation) => _missing(invocation);
}

Never _missing(Invocation invocation) =>
    throw UnsupportedError('${invocation.memberName} is not part of this test');
