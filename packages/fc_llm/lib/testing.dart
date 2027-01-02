/// A scripted model, for tests of everything above this package.
library;

import 'dart:async';

import 'package:fc_core/fc_core.dart';

import 'fc_llm.dart';
import 'src/testing/fake_live.dart';

export 'src/router/seams.dart';
export 'src/testing/fake_live.dart';
export 'src/testing/fake_phone_model.dart';

/// What the scripted model does with one request.
typedef ScriptedReply = Stream<LlmEvent> Function(LlmRequest request);

/// The media work of a fake whose test is about something else.
base mixin WithoutMedia implements MediaClient {
  @override
  List<MediaModel> mediaModels(String providerId, MediaTask task) => const [];

  @override
  MediaModel? mediaModel(ModelRef ref, MediaTask task) => null;

  @override
  Future<Transcription> transcribe(TranscriptionRequest request) =>
      throw const LlmException(LlmFailure.notConfigured, 'No media here');

  @override
  Future<MadeImages> makeImages(ImageRequest request) =>
      throw const LlmException(LlmFailure.notConfigured, 'No media here');
}

/// An [LlmBackend] that never opens a connection.
///
/// Replies are taken from [replies] in order. When there is none left,
/// [fallback] answers. Every request is kept in [requests].
final class FakeLlm with ScriptedLive implements LlmBackend {
  FakeLlm({
    List<ScriptedReply>? replies,
    ScriptedReply? fallback,
    this.providers,
    this.catalog = const FakeCatalog(),
  }) : replies = [...?replies],
       fallback = fallback ?? say('ok');

  final List<ScriptedReply> replies;

  /// What [knownProviders] says, for a test that needs a particular company.
  final List<ProviderInfo>? providers;

  ScriptedReply fallback;
  final List<LlmRequest> requests = [];

  /// Ids of the providers that were asked for their models.
  final List<String> discoveries = [];

  /// Runs when a provider is asked for its models, and can let it fail.
  void Function()? onDiscover;

  /// Ids of the providers whose stored credentials were checked.
  final List<String> checks = [];

  /// What a check of stored credentials ends with.
  LlmException? checkError;

  /// What [problemOf] tells of every provider.
  LlmProblem? problem;

  /// Answers with [text], in pieces of [chunk] characters.
  static ScriptedReply say(
    String text, {
    String reasoning = '',
    int chunk = 8,
    Duration pause = Duration.zero,
    bool isUnfinished = false,
    LlmUsage usage = const LlmUsage(input: 10, output: 5, calls: 1),
  }) => (request) async* {
    yield LlmStarted(request.models.first);
    if (reasoning.isNotEmpty) yield ReasoningDelta(reasoning);
    for (var i = 0; i < text.length; i += chunk) {
      if (pause > Duration.zero) await Future<void>.delayed(pause);
      final end = i + chunk < text.length ? i + chunk : text.length;
      yield TextDelta(text.substring(i, end));
    }
    yield LlmCompleted(
      message: LlmMessage.assistant(text),
      finish: LlmFinish.stop,
      usage: usage,
      model: request.models.first,
      reasoning: reasoning,
      isUnfinished: isUnfinished,
    );
  };

  /// Calls one or more tools, after saying [text].
  static ScriptedReply callTools(
    List<ToolCallPart> calls, {
    String text = '',
    LlmUsage usage = const LlmUsage(input: 10, output: 5, calls: 1),
  }) => (request) async* {
    yield LlmStarted(request.models.first);
    if (text.isNotEmpty) yield TextDelta(text);
    for (final (index, call) in calls.indexed) {
      yield ToolCallStarted(index, call.name);
    }
    yield LlmCompleted(
      message: LlmMessage(LlmRole.assistant, [
        if (text.isNotEmpty) TextPart(text),
        ...calls,
      ]),
      finish: LlmFinish.toolCalls,
      usage: usage,
      model: request.models.first,
    );
  };

  /// An answer that ends at the output limit, or because the window is full.
  /// Like a decoder, it only names the [calls] that cannot be read.
  static ScriptedReply cut(
    String text, {
    List<ToolCallPart> calls = const [],
    String reasoning = '',
    bool fillsWindow = false,
    bool isLoop = false,
  }) => (request) async* {
    yield LlmStarted(request.models.first);
    if (reasoning.isNotEmpty) yield ReasoningDelta(reasoning);
    if (text.isNotEmpty) yield TextDelta(text);
    final whole = <ToolCallPart>[];
    final halves = <String>[];
    for (final (index, call) in calls.indexed) {
      yield ToolCallStarted(index, call.name);
      if (tryDecodeJsonObject(call.argumentsJson) == null) {
        halves.add(call.name);
      } else {
        whole.add(call);
      }
    }
    yield LlmCompleted(
      message: LlmMessage(LlmRole.assistant, [
        if (text.isNotEmpty) TextPart(text),
        ...whole,
      ]),
      finish: LlmFinish.length,
      usage: const LlmUsage(input: 10, output: 5, calls: 1),
      model: request.models.first,
      reasoning: reasoning,
      fillsWindow: fillsWindow,
      cutCalls: halves,
      isLoop: isLoop,
    );
  };

  /// Calls one tool with [arguments].
  static ScriptedReply callTool(
    String name,
    JsonMap arguments, {
    String id = 'call_1',
    String text = '',
  }) => callTools([
    ToolCallPart(id: id, name: name, argumentsJson: canonicalJson(arguments)),
  ], text: text);

  /// Fails, after streaming [partial].
  static ScriptedReply fail(LlmFailure failure, {String partial = ''}) =>
      (request) async* {
        yield LlmStarted(request.models.first);
        if (partial.isNotEmpty) yield TextDelta(partial);
        throw LlmException(failure, 'Scripted ${failure.name}');
      };

  /// Streams [partial] and then waits until the request is cancelled.
  static ScriptedReply hang({String partial = ''}) => (request) async* {
    yield LlmStarted(request.models.first);
    if (partial.isNotEmpty) yield TextDelta(partial);
    await request.cancel.whenCancelled;
    throw LlmException(LlmFailure.cancelled, 'Cancelled', partialText: partial);
  };

  @override
  Stream<LlmEvent> generate(LlmRequest request) {
    requests.add(request);
    final reply = replies.isEmpty ? fallback : replies.removeAt(0);
    return reply(request);
  }

  /// Models for media work that a provider is said to have, by task.
  Map<MediaTask, List<MediaModel>> media = {};

  /// Models of a server that lists none for media work. They work for whoever
  /// knows their name.
  List<MediaModel> unlisted = [];

  /// Answers a transcription or fails it.
  Future<Transcription> Function(TranscriptionRequest request) onTranscribe = (
    _,
  ) async => const Transcription('Spoken words.');

  Future<MadeImages> Function(ImageRequest request) onMakeImages = (request) =>
      throw const LlmException(LlmFailure.contentPolicy, 'Scripted refusal');

  final List<TranscriptionRequest> transcriptions = [];
  final List<ImageRequest> imageRequests = [];

  @override
  List<MediaModel> mediaModels(String providerId, MediaTask task) => [
    for (final model in media[task] ?? const <MediaModel>[])
      if (model.ref.provider == providerId) model,
  ];

  @override
  MediaModel? mediaModel(ModelRef ref, MediaTask task) => [
    ...mediaModels(ref.provider, task),
    ...unlisted.where((model) => model.task == task),
  ].where((model) => model.ref == ref).firstOrNull;

  @override
  Future<Transcription> transcribe(TranscriptionRequest request) {
    transcriptions.add(request);
    return onTranscribe(request);
  }

  @override
  Future<MadeImages> makeImages(ImageRequest request) async {
    imageRequests.add(request);
    return onMakeImages(request);
  }

  @override
  List<ProviderInfo> get knownProviders =>
      providers ??
      [
        ProviderInfo(
          id: 'fake',
          name: 'Fake',
          baseUrl: Uri.parse('https://llm.test/v1'),
          wire: WireFormat.openAiChat,
          auth: const [AuthMethod.apiKey],
          defaultModel: 'fake-model',
        ),
      ];

  @override
  final ModelCatalog catalog;

  @override
  Future<List<ModelInfo>> discoverModels(ProviderConfig provider) async {
    discoveries.add(provider.id);
    onDiscover?.call();
    return catalog.modelsOf(provider.id);
  }

  @override
  Future<void> refreshCatalog() async {}

  /// What [verify] makes of a credential that it accepts.
  Future<Credential> Function(Credential credential) onVerify = (
    credential,
  ) async => credential;

  /// Accepts every secret but `wrong`.
  @override
  Future<Credential> verify(
    ProviderConfig provider,
    Credential credential,
  ) async => credential.secret == 'wrong'
      ? throw const LlmException(LlmFailure.auth, 'The key was rejected')
      : onVerify(credential);

  @override
  Future<void> check(ProviderConfig provider, {bool isTrial = false}) async {
    checks.add(provider.id);
    if (checkError case final error?) throw error;
  }

  @override
  Future<SignIn> startSignIn(ProviderConfig provider) async => SignIn(
    id: 'signin-1',
    providerId: provider.id,
    url: Uri.parse('https://llm.test/login'),
    expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    redirectScheme: 'flutterclaw',
  );

  @override
  Future<Credential> finishSignIn(String id, {Uri? redirect}) async =>
      const Credential(
        id: 'fake-oauth',
        providerId: 'fake',
        host: 'llm.test',
        kind: CredentialKind.oauth,
        secret: 'token',
      );

  @override
  void cancelSignIn(String id) {}

  @override
  LlmProblem? problemOf(String providerId) => problem;

  @override
  Map<String, CredentialRest> restsOf(String providerId) => const {};

  @override
  void resetHealth(String providerId) {}

  @override
  void close() {}
}

/// Knows one model, `fake/fake-model`, and guesses the rest.
final class FakeCatalog implements ModelCatalog {
  const FakeCatalog({
    this.contextWindow = 128000,
    this.inputs = const {'text', 'image'},
    this.efforts = const [
      ReasoningEffort.low,
      ReasoningEffort.medium,
      ReasoningEffort.high,
    ],
    this.fileTypes,
    this.defaultEffort,
  });

  final int contextWindow;
  final List<ReasoningEffort> efforts;
  final ReasoningEffort? defaultEffort;
  final Set<String> inputs;
  final Set<String>? fileTypes;

  @override
  ModelInfo info(ModelRef ref) => ModelInfo(
    ref: ref,
    name: ref.model,
    contextWindow: contextWindow,
    maxOutput: 8192,
    efforts: efforts,
    defaultEffort: defaultEffort,
    inputs: inputs,
    fileTypes: fileTypes,
    price: const ModelPrice(input: 1, output: 2),
    isEstimate: ref.model != 'fake-model',
  );

  @override
  List<ModelInfo> modelsOf(String provider) => [
    info(ModelRef(provider, 'fake-model')),
  ];
}
