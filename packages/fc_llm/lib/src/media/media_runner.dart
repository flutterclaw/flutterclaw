import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../auth/authorize.dart';
import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/content.dart';
import '../model/error.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../router/credential_pool.dart';
import '../router/router_core.dart';
import '../transport/route_call.dart';

/// Sends one request that is not a conversation, with the keys of its provider.
final class MediaRunner {
  const MediaRunner(this._http, this._core);

  static const Duration _headTime = Duration(minutes: 5);
  static const Duration _bodyTime = Duration(minutes: 2);
  static const Duration _pause = Duration(seconds: 2);
  static const int _maxAnswer = 96 * 1024 * 1024;

  final LlmHttp _http;
  final RouterCore _core;

  /// The JSON a provider answers to what [build] makes. Tries every key, and
  /// once more after a failure that passes by itself. Only once: what was
  /// answered too late may have been paid already. With [isGuess] a refusal is
  /// not held against the key.
  Future<JsonMap> send(
    ProviderConfig provider,
    ModelRef model,
    WireRequest request, {
    required CancelToken cancel,
    bool isGuess = false,
  }) async {
    final keys = [
      for (final credential in await _core.pool.usable(provider))
        // A ChatGPT plan pays for conversations only.
        if (credential.kind == CredentialKind.apiKey) credential,
    ];
    final needsNone = provider.isLocal || provider.isCustom;
    if (keys.isEmpty && !needsNone) {
      throw LlmException(
        LlmFailure.notConfigured,
        '${provider.name} has no key for ${provider.host}.',
        provider: provider.id,
      );
    }
    LlmException? first;
    var mayRepeat = true;
    final queue = keys.isEmpty ? <Credential?>[null] : [...keys];
    while (queue.isNotEmpty) {
      final credential = queue.first;
      try {
        final json = await _once(provider, model, request, credential, cancel);
        _core.pool.succeeded(provider, credential);
        return json;
      } on LlmException catch (error) {
        if (error.isCancelled) rethrow;
        first ??= error;
        switch (error.failure) {
          case LlmFailure.overloaded ||
                  LlmFailure.serverError ||
                  LlmFailure.network
              when mayRepeat:
            mayRepeat = false;
            await _core.seams.wait(_pause, cancel);
          case LlmFailure.rateLimit ||
              LlmFailure.modelEntitlement ||
              LlmFailure.auth ||
              LlmFailure.authPermanent ||
              LlmFailure.keyRestricted ||
              LlmFailure.billing:
            // A key that may not do this can still be good for conversations.
            if (!isGuess &&
                CredentialPool.needsUser(error) &&
                error.failure != LlmFailure.keyRestricted) {
              await _core.pool.failed(provider, credential, error);
            }
            queue.removeAt(0);
          default:
            throw _named(error, provider, model);
        }
      }
    }
    throw _named(first!, provider, model);
  }

  static LlmException _named(
    LlmException error,
    ProviderConfig provider,
    ModelRef model,
  ) => LlmException(
    error.failure,
    error.message,
    provider: provider.id,
    model: model.model,
    status: error.status,
    code: error.code,
    retryAfter: error.retryAfter,
  );

  Future<JsonMap> _once(
    ProviderConfig provider,
    ModelRef model,
    WireRequest request,
    Credential? credential,
    CancelToken cancel,
  ) async {
    final call = RouteCall(
      request: LlmRequest(
        models: [model],
        system: SystemPrompt.none,
        messages: const [],
        cancel: cancel,
      ),
      provider: provider,
      profile: profileOf(provider),
      model: _core.registry.info(model),
      credential: credential,
      clock: _core.clock,
    );
    final signed = authorize(request, call, _core.clock.now());
    final response = await _http.send(
      signed,
      cancel: cancel,
      timeout: _core.seams.silenceLimit ?? _headTime,
    );
    if (!response.isSuccess) {
      throw describeProviderError(
        ProviderError.fromResponse(
          response.status,
          response.headers,
          await response.readText(),
        ),
        now: _core.clock.now(),
        secrets: signed.secrets,
      );
    }
    final text = await response.readText(
      maxBytes: _maxAnswer,
      limit: _bodyTime,
    );
    return tryDecodeJsonObject(text) ??
        (throw const LlmException(
          LlmFailure.incompleteResponse,
          'The provider answered with something that is not JSON.',
        ));
  }
}

/// The bytes of [file]. Throws an [LlmException] when it was deleted.
Future<Uint8List> bytesOf(MediaPart file) async {
  try {
    return await File(file.blob.path).readAsBytes();
  } on FileSystemException {
    throw const LlmException(
      LlmFailure.formatError,
      'The file is no longer on this phone.',
    );
  }
}

/// [file] as a `data:` address.
Future<String> dataAddressOf(MediaPart file) async =>
    'data:${file.mimeType};base64,${base64Encode(await bytesOf(file))}';
