import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';

/// A model that says and does what the test wrote down.
///
/// ```dart
/// model
///   ..calls('read_file', {'path': 'plan.md'})
///   ..says('The plan has three steps.')
///   ..fails(LlmFailure.overloaded);
/// ```
///
/// Each line answers one model call of a turn, in order. When the script is
/// over, [otherwise] answers. Calls beside the conversation, such as the title
/// of a new one, never use up a line: see [aside]. The scripted model stops at
/// once when its request is cancelled, as a real one does.
final class ScriptedModel with ScriptedLive implements LlmBackend {
  final FakeLlm _base = FakeLlm();
  final List<ScriptedReply> _script = [];
  int _calls = 0;

  /// Requests of turns, oldest first.
  final List<LlmRequest> requests = [];

  /// Requests beside the conversation.
  final List<LlmRequest> asideRequests = [];

  /// Answers when the script is over.
  ScriptedReply otherwise = _speak('ok');

  /// Answers to requests that are not turns. By default a title and a summary
  /// are written, and a second model that reviews an action has no opinion.
  final Map<LlmPurpose, ScriptedReply> aside = {
    LlmPurpose.title: _speak('{"title": "Scripted chat"}'),
    LlmPurpose.compaction: _speak(
      '## Historical Task Snapshot\nSummary of what was said.',
    ),
  };

  /// Answers subagents, whose turns are mixed with those of the conversation.
  /// Null lets them use up the script like everybody else.
  ScriptedReply? subagents;

  /// Runs before an account is checked, and can let it fail.
  Future<void> Function()? onCheck;

  /// Lines that were not used yet.
  int get remaining => _script.length;

  /// Answers with [text]. With [pause] it takes that long before each piece of
  /// [chunk] characters.
  void says(
    String text, {
    String reasoning = '',
    int chunk = 16,
    Duration pause = Duration.zero,
    LlmUsage usage = _usage,
  }) => _script.add(
    _speak(
      text,
      reasoning: reasoning,
      chunk: chunk,
      pause: pause,
      usage: usage,
    ),
  );

  /// Calls one tool, after saying [first].
  void calls(String tool, [JsonMap arguments = const {}, String first = '']) =>
      callsAll([(tool, arguments)], first: first);

  /// Calls several tools in one answer.
  void callsAll(List<(String, JsonMap)> tools, {String first = ''}) {
    final parts = [
      for (final (name, arguments) in tools)
        ToolCallPart(
          id: 'call_${++_calls}',
          name: name,
          argumentsJson: canonicalJson(arguments),
        ),
    ];
    _script.add(FakeLlm.callTools(parts, text: first));
  }

  /// Fails, after saying [first].
  void fails(LlmFailure failure, {String first = ''}) =>
      _script.add(FakeLlm.fail(failure, partial: first));

  /// Says [first] and then nothing more until the turn is stopped.
  void hangs({String first = ''}) => _script.add(FakeLlm.hang(partial: first));

  /// Says [first], waits until the test opens the returned gate, and goes on
  /// with [then]. This is how a test looks at a turn in progress without
  /// depending on time.
  ModelGate waits({String first = '', String then = 'Done.'}) {
    final gate = ModelGate._();
    _script.add((request) async* {
      yield LlmStarted(request.models.first);
      if (first.isNotEmpty) yield TextDelta(first);
      gate._reached.complete();
      await _orCancelled(request, gate._opened.future, first);
      if (then.isNotEmpty) yield TextDelta(then);
      yield _completed(request, '$first$then');
    });
    return gate;
  }

  /// Answers with what [reply] makes of the request.
  void answers(ScriptedReply reply) => _script.add(reply);

  static const LlmUsage _usage = LlmUsage(input: 10, output: 5, calls: 1);

  /// A reply that says [text], for [otherwise], [subagents] and [aside].
  static ScriptedReply saying(String text) => _speak(text);

  static ScriptedReply _speak(
    String text, {
    String reasoning = '',
    int chunk = 16,
    Duration pause = Duration.zero,
    LlmUsage usage = _usage,
  }) => (request) async* {
    yield LlmStarted(request.models.first);
    if (reasoning.isNotEmpty) yield ReasoningDelta(reasoning);
    for (var at = 0; at < text.length; at += chunk) {
      if (pause > Duration.zero) {
        await _orCancelled(
          request,
          request.cancel.delay(pause),
          text.substring(0, at),
        );
      }
      final end = at + chunk < text.length ? at + chunk : text.length;
      yield TextDelta(text.substring(at, end));
    }
    yield _completed(request, text, reasoning: reasoning, usage: usage);
  };

  static LlmCompleted _completed(
    LlmRequest request,
    String text, {
    String reasoning = '',
    LlmUsage usage = _usage,
  }) => LlmCompleted(
    message: LlmMessage.assistant(text),
    finish: LlmFinish.stop,
    usage: usage,
    model: request.models.first,
    reasoning: reasoning,
  );

  static Future<void> _orCancelled(
    LlmRequest request,
    Future<void> work,
    String partial,
  ) async {
    try {
      await request.cancel.race(work);
    } on CancelledException {
      throw LlmException(
        LlmFailure.cancelled,
        'Cancelled',
        partialText: partial,
      );
    }
  }

  @override
  Stream<LlmEvent> generate(LlmRequest request) {
    if (request.purpose != LlmPurpose.turn) {
      asideRequests.add(request);
      return (aside[request.purpose] ?? _speak('ok'))(request);
    }
    requests.add(request);
    if (subagents case final reply?
        when request.system.context.contains('You are a subagent')) {
      return reply(request);
    }
    return (_script.isEmpty ? otherwise : _script.removeAt(0))(request);
  }

  /// What it can do with sound and pictures; see [FakeLlm.media].
  FakeLlm get media => _base;

  @override
  List<MediaModel> mediaModels(String providerId, MediaTask task) =>
      _base.mediaModels(providerId, task);

  @override
  MediaModel? mediaModel(ModelRef ref, MediaTask task) =>
      _base.mediaModel(ref, task);

  @override
  Future<Transcription> transcribe(TranscriptionRequest request) =>
      _base.transcribe(request);

  @override
  Future<MadeImages> makeImages(ImageRequest request) =>
      _base.makeImages(request);

  /// One provider, `fake`, whose only model is `fake/fake-model`. It accepts
  /// every key but `wrong`.
  @override
  List<ProviderInfo> get knownProviders => _base.knownProviders;

  @override
  ModelCatalog get catalog => _base.catalog;

  @override
  Future<List<ModelInfo>> discoverModels(ProviderConfig provider) =>
      _base.discoverModels(provider);

  @override
  Future<void> refreshCatalog() => _base.refreshCatalog();

  @override
  Future<Credential> verify(ProviderConfig provider, Credential credential) =>
      _base.verify(provider, credential);

  @override
  Future<void> check(ProviderConfig provider, {bool isTrial = false}) async {
    await onCheck?.call();
    await _base.check(provider, isTrial: isTrial);
  }

  @override
  Future<SignIn> startSignIn(ProviderConfig provider) =>
      _base.startSignIn(provider);

  @override
  Future<Credential> finishSignIn(String id, {Uri? redirect}) =>
      _base.finishSignIn(id, redirect: redirect);

  @override
  void cancelSignIn(String id) => _base.cancelSignIn(id);

  @override
  LlmProblem? problemOf(String providerId) => _base.problemOf(providerId);

  @override
  Map<String, CredentialRest> restsOf(String providerId) =>
      _base.restsOf(providerId);

  @override
  void resetHealth(String providerId) => _base.resetHealth(providerId);

  /// Does nothing, so that the script goes on after a restart of the runtime.
  @override
  void close() {}
}

/// Holds back the rest of an answer; see [ScriptedModel.waits].
final class ModelGate {
  ModelGate._();

  final Completer<void> _reached = Completer();
  final Completer<void> _opened = Completer();

  /// Completes when the model has said the first part.
  Future<void> get reached => _reached.future;

  void open() {
    if (!_opened.isCompleted) _opened.complete();
  }
}
