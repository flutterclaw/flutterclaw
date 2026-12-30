import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_mail/fc_mail.dart' show MailNetwork;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:logging/logging.dart';

import 'api/channel.dart';
import 'api/data.dart';
import 'api/energy.dart';
import 'api/event.dart';
import 'api/host.dart';
import 'api/runtime.dart';
import 'api/terminal.dart';
import 'api/voice_call.dart';
import 'kernel/kernel.dart';
import 'migration/rest_of_memory.dart';
import 'migration/results_later.dart';
import 'runtime/home_claim.dart';
import 'runtime/runtime_parts.dart';
import 'store/state_store.dart';

final Logger _log = Logger('fc.runtime');

/// The runtime on this device, with its data in one directory.
final class LocalRuntime implements ClawRuntime {
  LocalRuntime._(
    this._kernel,
    this._parts,
    this._claim, {
    required this._ownedHttp,
  });

  /// Opens the data directory [home], continues what the last process left and
  /// runs until [close].
  ///
  /// Only one runtime can use a directory. A second one is refused with
  /// `storage_unavailable` while the first is open; a process that died without
  /// closing leaves nothing in the way. When opening fails, everything that was
  /// opened is closed again.
  ///
  /// With a damaged database the app could never be opened again. It is set
  /// aside, not deleted, and a new one is started.
  ///
  /// What [llm] returns is closed with the runtime. An [httpClient] stays with
  /// the caller. [random] makes ids of sessions and prompts predictable in
  /// tests.
  static Future<LocalRuntime> open({
    required String home,
    required HostServices host,
    required LlmBackendFactory llm,
    required String version,
    http.Client? httpClient,
    MailNetwork mailNetwork = const MailNetwork(),
    Clock clock = const SystemClock(),
    Random? random,
  }) async {
    Future<LocalRuntime> start() => _start(
      home: home,
      host: host,
      llm: llm,
      version: version,
      httpClient: httpClient,
      mailNetwork: mailNetwork,
      clock: clock,
      random: random,
    );
    try {
      return await start();
    } on Object catch (error, stack) {
      if (!StateStore.isDamage(error)) rethrow;
      final aside = StateStore.setAside(home);
      _log.severe('state.db is damaged, moved to $aside', error, stack);
      return start();
    }
  }

  static Future<LocalRuntime> _start({
    required String home,
    required HostServices host,
    required LlmBackendFactory llm,
    required String version,
    required http.Client? httpClient,
    required MailNetwork mailNetwork,
    required Clock clock,
    required Random? random,
  }) async {
    final undo = <FutureOr<void> Function()>[];
    try {
      final claim = HomeClaim.take(home);
      undo.add(claim.release);
      final store = _openStore(claim.path);
      undo.add(store.close);
      RestOfMemory(claim.path, store.meta).bringBack();
      final ownedHttp = httpClient == null ? _newHttpClient() : null;
      if (ownedHttp != null) undo.add(ownedHttp.close);

      final instanceId = newUuidHex();
      final startedAt = clock.now().toUtc();
      final epoch = store.meta.beginEpoch(
        instanceId: instanceId,
        now: startedAt,
      );
      if (!epoch.wasClean) _log.info('The last process ended without closing');
      final kernel = Kernel(
        identity: RuntimeIdentity(
          installId: _installId(store),
          instanceId: instanceId,
          authorityEpoch: epoch.epoch,
          version: version,
          startedAt: startedAt,
          home: claim.path,
        ),
        store: store,
        host: host,
        http: httpClient ?? ownedHttp!,
        clock: clock,
        random: random,
      );
      undo.add(kernel.events.close);
      final parts = RuntimeParts(
        kernel,
        mail: mailNetwork,
        // Even if a later part fails, the client is closed.
        llm:
            ({required providers, required credentials, required environment}) {
              final backend = llm(
                providers: providers,
                credentials: credentials,
                environment: environment,
              );
              undo.add(backend.close);
              return backend;
            },
      );
      undo.add(() => parts.stop(Duration.zero));
      parts.start();
      return LocalRuntime._(kernel, parts, claim, ownedHttp: ownedHttp);
    } on Object {
      for (final step in undo.reversed) {
        try {
          await step();
        } on Object catch (error, stack) {
          _log.warning('Cleaning up after a failed start', error, stack);
        }
      }
      rethrow;
    }
  }

  static StateStore _openStore(String home) {
    try {
      return StateStore.open(home);
    } on StateDbInUse {
      throw HomeClaim.inUse;
    }
  }

  static http.Client _newHttpClient() => IOClient(
    HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 5),
  );

  static String _installId(StateStore store) {
    const key = 'runtime.install_id';
    final known = store.meta.read(key);
    if (known != null) return known;
    final id = newUuidHex();
    store.meta.write(key, id);
    return id;
  }

  final Kernel _kernel;
  final RuntimeParts _parts;
  final HomeClaim _claim;
  final http.Client? _ownedHttp;
  StreamSubscription<void>? _hubChanges;
  ResultsLater? _results;
  Future<void>? _closing;

  @override
  RuntimeIdentity get identity => _kernel.identity;

  @override
  RuntimePhase get phase => _kernel.phase;

  @override
  Stream<RuntimeEvent> get events => _kernel.events.stream;

  @override
  int get cursor => _kernel.events.cursor;

  @override
  AgentService get agents => _kernel.agents;

  @override
  SessionService get sessions => _kernel.sessions;

  @override
  PromptService get prompts => _kernel.prompts;

  @override
  VoiceCallService get calls => _kernel.calls;
  @override
  InteractionService get interactions => _kernel.interactions;

  @override
  ModelService get models => _kernel.models;

  @override
  CommandService get commands => _kernel.commands;

  @override
  CronService get cron => _kernel.cron;

  @override
  SkillService get skills => _kernel.skills;

  @override
  MemoryService get memory => _kernel.memory;

  @override
  ToolService get tools => _kernel.tools;

  @override
  McpService get mcp => _kernel.mcp;
  @override
  MailService get mail => _kernel.mail;

  @override
  ConfigService get config => _kernel.config;

  @override
  MediaService get media => _kernel.media;

  @override
  FileService get files => _kernel.files;

  @override
  ForegroundCommands get foreground => _kernel.foreground;

  @override
  UsageService get usage => _kernel.usage;

  @override
  DeliveryService get deliveries => _kernel.deliveries;

  @override
  KeyValueStore get storage => _kernel.storage;

  @override
  DataService get data => _parts.data;

  @override
  ChannelHub? get channels => _kernel.channels;

  @override
  HostServices get host => _kernel.host;

  @override
  EnergyService get energy => _kernel.energy;

  @override
  void attachChannels(ChannelHub hub) {
    if (_kernel.channels != null) {
      throw StateError('The channels are attached already');
    }
    _kernel.channels = hub;
    _hubChanges = hub.changes.listen((_) => _announceChannels());
    _results = ResultsLater.of(_kernel)?..start();
    _announceChannels();
    _kernel.deliveries.flush();
  }

  void _announceChannels() => _kernel.changedForAll(Catalog.channels);

  @override
  Future<void> close({Duration grace = const Duration(seconds: 3)}) =>
      _closing ??= _close(grace);

  Future<void> _close(Duration grace) async {
    await _hubChanges?.cancel();
    _results?.stop();
    await _parts.stop(grace);
    // A paused listener must not keep the database open.
    unawaited(_kernel.events.close());
    _ownedHttp?.close();
    try {
      _kernel.store
        ..meta.endEpoch()
        ..checkpoint();
    } on Object catch (error, stack) {
      // The next start then treats this as a crash, which is safe.
      _log.warning('The end could not be recorded', error, stack);
    } finally {
      _kernel.store.close();
      _claim.release();
    }
  }
}

/// What a runtime is made of, for the tests of this package. Not exported.
Kernel kernelOf(LocalRuntime runtime) => runtime._kernel;
