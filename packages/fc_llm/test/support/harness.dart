import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

const ToolSpec readFile = ToolSpec(
  name: 'read_file',
  description: 'Reads a file.',
  parameters: {
    'type': 'object',
    'properties': {
      'path': {'type': 'string'},
    },
    'required': ['path'],
  },
);

final class Providers implements ProviderDirectory {
  Providers(Iterable<ProviderConfig> list)
    : _all = {for (final provider in list) provider.id: provider};

  final Map<String, ProviderConfig> _all;

  @override
  ProviderConfig? provider(String id) => _all[id];
}

final class MemoryStore implements CredentialStore {
  MemoryStore(this.credentials);

  final List<Credential> credentials;
  final List<Credential> saved = [];
  Exception? saveError;

  /// Returns everything, so tests notice if the router trusts the store.
  @override
  Future<List<Credential>> credentialsFor(ProviderConfig provider) async =>
      List.of(credentials);

  @override
  Future<void> save(Credential credential) async {
    if (saveError case final Exception error) throw error;
    saved.add(credential);
    credentials
      ..removeWhere((known) => known.id == credential.id)
      ..add(credential);
  }
}

final class TestEnvironment implements LlmEnvironment {
  TestEnvironment({
    this._isOnline = true,
    this.isForeground = true,
    this.isMetered = false,
  });

  bool _isOnline;
  final StreamController<void> _changes = StreamController.broadcast();

  @override
  bool isForeground;

  @override
  bool isMetered;

  @override
  bool get isOnline => _isOnline;

  bool get isWatched => _changes.hasListener;

  set isOnline(bool value) {
    _isOnline = value;
    _changes.add(null);
  }

  @override
  Stream<void> get changes => _changes.stream;
}

ProviderConfig providerAt(
  Uri baseUrl, {
  String id = 'custom',
  WireFormat wire = WireFormat.openAiChat,
  bool isCustom = false,
  bool isLocal = false,
  int? contextWindow,
}) => ProviderConfig(
  id: id,
  name: id,
  baseUrl: baseUrl,
  wire: wire,
  isCustom: isCustom,
  isLocal: isLocal,
  contextWindow: contextWindow,
);

Credential keyFor(
  ProviderConfig provider, {
  String id = 'main',
  String secret = 'secret-key-for-tests-0001',
  CredentialKind kind = CredentialKind.apiKey,
}) => Credential(
  id: id,
  providerId: provider.id,
  host: provider.host,
  kind: kind,
  secret: secret,
);

LlmRequest ask(
  List<ModelRef> models, {
  String text = 'Hello',
  List<LlmMessage>? messages,
  SystemPrompt system = const SystemPrompt(stable: 'Be kind.'),
  List<ToolSpec> tools = const [],
  CancelToken? cancel,
  ReasoningEffort? effort,
  String? sessionId,
  int? maxOutputTokens,
  double? temperature,
  CachePacing pacing = CachePacing.machine,
  LlmPurpose purpose = LlmPurpose.turn,
  Set<String> answeredBy = const {},
}) => LlmRequest(
  models: models,
  system: system,
  messages: messages ?? [LlmMessage.user(text)],
  cancel: cancel ?? CancelToken(),
  tools: tools,
  effort: effort,
  sessionId: sessionId,
  maxOutputTokens: maxOutputTokens,
  temperature: temperature,
  pacing: pacing,
  purpose: purpose,
  answeredBy: answeredBy,
);

/// A router whose waits take no time and are written down.
final class Harness {
  Harness({
    required List<ProviderConfig> providers,
    List<Credential>? credentials,
    http.Client? client,
    TestEnvironment? environment,
    String? cacheDirectory,
    DateTime? now,
    Duration? silenceLimit = const Duration(seconds: 5),
    String? authOrigin,
    String? modelsUrl,
    bool realWaits = false,
    ManualClock? clock,
    PhoneModel phoneModel = const NoPhoneModel(),
  }) : store = MemoryStore(
         credentials ?? [for (final provider in providers) keyFor(provider)],
       ),
       environment = environment ?? TestEnvironment(),
       client = client ?? IOClient(),
       clock = clock ?? ManualClock(now) {
    router = LlmRouter(
      providers: Providers(providers),
      credentials: store,
      http: this.client,
      environment: this.environment,
      cacheDirectory: cacheDirectory,
      clock: this.clock,
      random: Random(1),
      phoneModel: phoneModel,
      seams: RouterSeams(
        wait: realWaits
            ? (duration, cancel) => cancel.delay(duration)
            : (duration, cancel) async {
                waits.add(duration);
                await onWait?.call(duration);
                cancel.throwIfCancelled();
                this.clock.advance(duration);
              },
        silenceLimit: silenceLimit,
        finishGrace: const Duration(milliseconds: 30),
        drainLimit: const Duration(milliseconds: 30),
        openRouterSite: authOrigin ?? 'http://127.0.0.1:9',
        chatGptIssuer: authOrigin ?? 'http://127.0.0.1:9',
        openCodeOrigin: authOrigin ?? 'http://127.0.0.1:9',
        modelsUrl: modelsUrl ?? 'http://127.0.0.1:9/api.json',
      ),
    );
  }

  final MemoryStore store;
  final TestEnvironment environment;
  final http.Client client;
  final ManualClock clock;
  final List<Duration> waits = [];
  Future<void> Function(Duration duration)? onWait;
  late final LlmRouter router;

  Future<Outcome> run(LlmRequest request) =>
      Outcome.of(router.generate(request));

  void close() {
    router.close();
    client.close();
  }
}

/// Everything a stream produced.
final class Outcome {
  Outcome(this.events, this.errors);

  static Future<Outcome> of(Stream<LlmEvent> stream) {
    final events = <LlmEvent>[];
    final errors = <Object>[];
    final done = Completer<Outcome>();
    stream.listen(
      events.add,
      onError: errors.add,
      onDone: () => done.complete(Outcome(events, errors)),
    );
    return done.future;
  }

  final List<LlmEvent> events;
  final List<Object> errors;

  LlmCompleted get completed => events.whereType<LlmCompleted>().single;
  LlmException get error => errors.single as LlmException;
  List<LlmRetrying> get retries => events.whereType<LlmRetrying>().toList();
  List<LlmModelChanged> get changes =>
      events.whereType<LlmModelChanged>().toList();
  String get text => [
    for (final event in events)
      if (event is TextDelta) event.text,
  ].join();
  String get reasoning => [
    for (final event in events)
      if (event is ReasoningDelta) event.text,
  ].join();
}
