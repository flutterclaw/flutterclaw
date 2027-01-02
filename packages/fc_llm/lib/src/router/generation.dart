import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../catalog/migrations.dart';
import '../error/error_classifier.dart';
import '../model/content.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/route_call.dart';
import '../transport/timeouts.dart';
import '../transport/without_tools.dart';
import 'attempt.dart';
import 'connection_wait.dart';
import 'credential_pool.dart';
import 'retry_policy.dart';
import 'router_core.dart';

final Logger _log = Logger('fc.llm.router');

/// A model that could not answer.
final class _RouteFailure implements Exception {
  const _RouteFailure(this.error, {required this.mayMoveOn});

  final LlmException error;
  final bool mayMoveOn;
}

/// One request on its way through attempts, credentials and models.
final class Generation {
  Generation(this._core, this._request, this._emitToUser, this._cancel);

  final RouterCore _core;
  final LlmRequest _request;
  final void Function(LlmEvent) _emitToUser;
  final CancelToken _cancel;
  final StringBuffer _shown = StringBuffer();
  bool _isOffline = false;

  /// Text the user has already seen.
  String get shownText => '$_shown';

  void _emit(LlmEvent event) {
    if (event is TextDelta) _shown.write(event.text);
    _emitToUser(event);
  }

  /// Emits everything up to the end of the answer, or throws an
  /// [LlmException].
  Future<void> run() async {
    final queue = [..._request.models];
    LlmException? firstError;
    for (var i = 0; i < queue.length; i++) {
      final ref = queue[i] = _current(queue[i]);
      final LlmException error;
      try {
        _emit(await _route(ref, isLastModel: _nextModel(queue, i) == null));
        return;
      } on _RouteFailure catch (failure) {
        error = _describe(failure.error, ref);
        if (!failure.mayMoveOn) throw error;
      }
      if (error.failure != LlmFailure.notConfigured) firstError ??= error;
      final replacement = error.failure == LlmFailure.modelNotFound
          ? _replacement(ref)
          : null;
      if (replacement != null && !queue.contains(replacement)) {
        queue.insert(i + 1, replacement);
      }
      final next = _nextModel(queue, i);
      // The first model is the one the user chose; why it failed says more
      // than why the last resort did.
      if (next == null) throw firstError ?? error;
      _log.info('$ref failed (${error.failure.name}), going on with $next');
      _emit(LlmModelChanged(from: ref, to: queue[next], error: error));
      i = next - 1;
    }
  }

  /// Replaces a model that its provider has switched off.
  ModelRef _current(ModelRef ref) {
    final migration = _migration(ref);
    if (migration == null || !migration.isDue(_core.clock.now())) return ref;
    final replacement = ModelRef(ref.provider, migration.replacement);
    _emit(
      LlmModelChanged(
        from: ref,
        to: replacement,
        error: LlmException(
          LlmFailure.modelNotFound,
          '${ref.model} was retired by its provider. '
          '${replacement.model} takes its place.',
          provider: ref.provider,
          model: ref.model,
        ),
      ),
    );
    return replacement;
  }

  ModelMigration? _migration(ModelRef ref) {
    final provider = _core.providers.provider(ref.provider);
    return provider == null
        ? null
        : migrationOf(profileOf(provider).id, ref.model);
  }

  ModelRef? _replacement(ModelRef ref) {
    final migration = _migration(ref);
    return migration == null
        ? null
        : ModelRef(ref.provider, migration.replacement);
  }

  /// The next model that can serve this request. The first model is never
  /// skipped: the user asked for it.
  int? _nextModel(List<ModelRef> queue, int after) {
    for (var i = after + 1; i < queue.length; i++) {
      final info = _core.registry.info(queue[i]);
      final lacksTools =
          _request.tools.isNotEmpty && !info.supportsTools && !info.isEstimate;
      final lacksVision =
          _endsWithImage && !info.supportsImages && !info.isEstimate;
      final lacksRoom = _leastTokens > info.contextWindow && !info.isEstimate;
      if (!lacksTools && !lacksVision && !lacksRoom) return i;
    }
    return null;
  }

  /// How long the request is at the very least. What was built for a large model
  /// has no place in that of a phone.
  late final int _leastTokens =
      [
        _request.system.stable.length,
        _request.system.context.length,
        for (final message in _request.messages) message.text.length,
        for (final tool in _request.tools) tool.description.length,
      ].fold(0, (total, length) => total + length) ~/
      5;

  late final bool _endsWithImage = _request.messages.reversed
      .takeWhile((message) => message.role != LlmRole.assistant)
      .any(
        (message) =>
            message.parts.any((part) => part is MediaPart && part.isImage),
      );

  /// Gets an answer from one model, with as many attempts as that takes.
  Future<LlmCompleted> _route(ModelRef ref, {required bool isLastModel}) async {
    final provider = _core.providers.provider(ref.provider);
    if (provider == null) {
      throw _RouteFailure(
        LlmException(
          LlmFailure.notConfigured,
          'The provider "${ref.provider}" is not set up.',
        ),
        mayMoveOn: true,
      );
    }
    final progress = RouteProgress();
    final started = _core.clock.now();
    final tried = <String>{};
    // An access token the provider no longer takes. Another request may have
    // replaced it by the time it is this one's turn again.
    String? refused;
    // That a model is missing says more than what the other keys met after that,
    // and tells that something else may take its place.
    LlmException? missing;
    for (;;) {
      await _awaitConnection(provider);
      final choice = await _choose(
        provider,
        ref.model,
        tried,
        isLastModel: isLastModel,
      );
      var credential = choice.credential;
      progress.attempts++;
      RouteCall? call;
      LlmException error;
      final asked = _core.clock.elapsed();
      try {
        if (credential != null &&
            (credential.secret == refused ||
                _core.renewer.isStale(credential))) {
          credential = await _cancel.race(
            _core.renewer.renew(provider, credential),
          );
        }
        call = _call(ref, provider, credential);
        final completed = await _core.runner.run(call, _emit, _cancel);
        _core.pool.succeeded(provider, credential, model: ref.model);
        return completed;
      } on LlmException catch (caught) {
        error = caught;
      }
      if (error.isCancelled) throw _RouteFailure(error, mayMoveOn: false);
      final recovery = await _recover(
        error,
        progress,
        spent: _core.clock.now().difference(started),
        waited: _core.clock.elapsed() - asked,
        provider: provider,
        model: ref.model,
        credential: credential,
        hasOtherModel: !isLastModel,
        hasOtherCredential: !choice.isLast,
        call: call,
      );
      if (_shown.isNotEmpty) throw _RouteFailure(error, mayMoveOn: false);
      switch (recovery) {
        case RepeatAfter(:final wait):
          _announceRetry(progress, wait, error);
          await _core.seams.wait(wait, _cancel);
        case RenewToken():
          refused = credential!.secret;
          _announceRetry(progress, Duration.zero, error);
        case SwitchCredential():
          if (error.failure == LlmFailure.modelNotFound) missing ??= error;
          tried.add(credential!.id);
          _announceRetry(progress, Duration.zero, error);
        case DropReplay():
          _core.memory.dropReplay(
            provider.host,
            ref.model,
            _request.sessionId,
            _request.messages.length,
          );
          _announceRetry(progress, Duration.zero, error);
        case LeaveReasoning():
          _core.memory.leaveReasoningAlone(
            provider.host,
            ref.model,
            _request.effort,
          );
          _announceRetry(progress, Duration.zero, error);
        case SwapLimitField():
          _core.memory.swapLimitField(provider.host, ref.model);
          _announceRetry(progress, Duration.zero, error);
        case LeaveThoughts():
          _core.memory.leaveThoughtsOut(provider.host, ref.model);
          _announceRetry(progress, Duration.zero, error);
        case LeaveTools():
          _core.memory.leaveToolsOut(
            provider.host,
            ref.model,
            _core.clock.now(),
          );
          _announceRetry(progress, Duration.zero, error);
        case ShortenAnswer(:final tokens):
          _core.memory.shortenAnswers(
            credential!,
            ref.model,
            tokens,
            _core.clock.now(),
          );
          _announceRetry(progress, Duration.zero, error);
        case UseChat():
          _core.memory.useChat(credential!);
          _announceRetry(progress, Duration.zero, error);
        case NextModel():
          throw _RouteFailure(missing ?? error, mayMoveOn: true);
        case GiveUp():
          throw _RouteFailure(error, mayMoveOn: false);
      }
    }
  }

  Future<UseCredential> _choose(
    ProviderConfig provider,
    String model,
    Set<String> tried, {
    required bool isLastModel,
  }) async {
    final choice = await _cancel.race(
      _core.pool.pick(
        provider,
        model: model,
        needsNone: provider.isLocal || provider.isCustom,
        exclude: tried,
      ),
    );
    switch (choice) {
      case UseCredential():
        return choice;
      // With nothing left to fall back to, the provider may say itself whether
      // the account works again.
      case AllResting(:final Credential credential) when isLastModel:
        return UseCredential(credential, isLast: true);
      case AllResting(:final error):
        throw _RouteFailure(error, mayMoveOn: true);
      case NoCredential():
        throw _RouteFailure(
          LlmException(
            LlmFailure.notConfigured,
            '${provider.name} has no key for ${provider.host}.',
          ),
          mayMoveOn: true,
        );
    }
  }

  RouteCall _call(
    ModelRef ref,
    ProviderConfig provider,
    Credential? credential,
  ) {
    final memory = _core.memory;
    final model = _core.registry.info(ref);
    // The phone says beforehand what its model takes.
    final takesNoTools =
        _request.tools.isNotEmpty &&
        (memory.leavesToolsOut(provider.host, ref.model, _core.clock.now()) ||
            provider.wire == WireFormat.phone && !model.supportsTools);
    final request = takesNoTools ? withoutTools(_request) : _request;
    final longest = memory.longestAnswer(
      credential,
      ref.model,
      _core.clock.now(),
    );
    return RouteCall(
      request: longest == null ? request : request.limitedTo(longest),
      // Everything that depends on the format reads it from here.
      provider:
          provider.wire == WireFormat.openAiResponses &&
              memory.needsChat(credential)
          ? provider.overChat()
          : provider,
      profile: profileOf(provider),
      model: model,
      credential: credential,
      replayFrom: memory.replayFrom(
        provider.host,
        ref.model,
        _request.sessionId,
        _request.messages.length,
      ),
      leaveReasoningAlone: memory.leavesReasoningAlone(
        provider.host,
        ref.model,
        _request.effort,
      ),
      hasOtherLimitField: memory.usesOtherLimitField(provider.host, ref.model),
      leaveThoughtsOut: memory.leavesThoughtsOut(provider.host, ref.model),
      clock: _core.clock,
    );
  }

  Future<Recovery> _recover(
    LlmException error,
    RouteProgress progress, {
    required Duration spent,
    required Duration waited,
    required ProviderConfig provider,
    required String model,
    required Credential? credential,
    required bool hasOtherModel,
    required bool hasOtherCredential,
    required RouteCall? call,
  }) async {
    final environment = _core.environment;
    final isConnectionLost =
        error.failure == LlmFailure.network ||
        error.failure == LlmFailure.timeout;
    if (isConnectionLost && !environment.isOnline && !provider.isLocal) {
      return const RepeatAfter(Duration.zero);
    }
    // The computer had all the time there is for it. It would begin anew, and
    // the phone would stay awake for just as long again.
    if (error.failure == LlmFailure.timeout &&
        provider.isLocal &&
        waited >= ownServerLimit) {
      return const NextModel();
    }
    final pace = RetryPolicy.pace(isForeground: environment.isForeground);
    final recovery = RouterCore.policy.decide(
      error,
      progress,
      isTurn: _request.purpose == LlmPurpose.turn,
      hasAnswered: _request.answeredBy.contains(provider.id),
      spent: spent,
      backoff: RetryBackoff(
        base: pace.base,
        cap: pace.cap,
        random: _core.random,
      ),
      hasOtherModel: hasOtherModel,
      hasOtherCredential: hasOtherCredential,
      credentialId: credential?.id,
      canRenew: credential != null && _core.renewer.canRenew(credential),
      hadReplay: call != null && _sentReplay(call),
      controlledReasoning: call != null && !call.leaveReasoningAlone,
      addedLevel: call?.effort != null && _request.effort == null,
      refusedThoughts:
          call != null && !call.leaveThoughtsOut && refusesThoughts(error),
      offeredTools: call != null && call.request.tools.isNotEmpty,
      refusesLimitField:
          call != null &&
          call.provider.wire == WireFormat.openAiChat &&
          call.answerLimit != null &&
          refusesField(error, call.limitField),
      canUseChat:
          call != null &&
          call.provider.wire == WireFormat.openAiResponses &&
          call.credential?.kind == CredentialKind.apiKey &&
          lacksResponses(error),
      affordableTokens: credential == null || call == null
          ? null
          : _shorterAnswer(error, call),
    );
    final isAboutAccount = switch (error.failure) {
      LlmFailure.auth ||
      LlmFailure.authPermanent ||
      LlmFailure.keyRestricted ||
      LlmFailure.billing ||
      LlmFailure.rateLimit => true,
      _ => false,
    };
    if (isAboutAccount &&
        (recovery is SwitchCredential || recovery is NextModel)) {
      await _core.pool.failed(provider, credential, error, model: model);
      if (error.failure == LlmFailure.keyRestricted && credential != null) {
        _core.memory.forgetChat(credential);
      }
    }
    return recovery;
  }

  /// Null when the answer was not to be longer than that anyway.
  static int? _shorterAnswer(LlmException error, RouteCall call) {
    final affordable = affordableTokens(error);
    final asked = call.request.maxOutputTokens;
    return affordable != null && (asked == null || asked > affordable)
        ? affordable
        : null;
  }

  bool _sentReplay(RouteCall call) {
    if (call.provider.wire == WireFormat.phone) return false;
    final format = transportFor(call.provider.wire).format;
    for (var i = call.replayFrom; i < call.request.messages.length; i++) {
      if (call.replayOf(i, format) != null) return true;
    }
    return false;
  }

  void _announceRetry(
    RouteProgress progress,
    Duration wait,
    LlmException error,
  ) => _emit(
    LlmRetrying(attempt: progress.attempts + 1, wait: wait, error: error),
  );

  /// Waits for a connection. Requests sent without one would only use up the
  /// attempts. After one long wait the other providers are not worth another,
  /// but a server in the same network is.
  Future<void> _awaitConnection(ProviderConfig provider) async {
    if (provider.isLocal || _core.environment.isOnline) return;
    if (!_isOffline) {
      _isOffline = !await waitUntilOnline(
        _core.environment,
        _core.seams,
        _cancel,
      );
    }
    if (!_isOffline) return;
    throw const _RouteFailure(
      LlmException(LlmFailure.network, 'There is no internet connection.'),
      mayMoveOn: true,
    );
  }

  LlmException _describe(LlmException error, ModelRef ref) => error.copyWith(
    provider: error.provider ?? ref.provider,
    model: error.model ?? ref.model,
    partialText: shownText,
  );
}
