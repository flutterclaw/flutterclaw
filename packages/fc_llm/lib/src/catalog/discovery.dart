import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../auth/authorize.dart';
import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/media_work.dart';
import '../provider/provider.dart';
import '../transport/anthropic.dart';
import '../transport/openai_chat.dart';
import '../transport/route_call.dart';
import 'discovery_parser.dart';
import 'listed_media.dart';
import 'own_server.dart';

/// The models that chat, and those for media work.
typedef ModelLists = ({List<ListedModel> models, ListedMedia media});

/// Where [provider] tells which models it has.
Uri modelListUri(ProviderConfig provider) => switch (provider.wire) {
  WireFormat.anthropicMessages => anthropicUri(
    provider.baseUrl,
    'models',
    query: const {'limit': '1000'},
  ),
  WireFormat.gemini => apiUri(
    provider.baseUrl,
    const ['models'],
    query: const {'pageSize': '1000'},
  ),
  _ => apiUri(provider.baseUrl, const ['models']),
};

/// Asks a provider which models it has.
final class ModelDiscovery {
  const ModelDiscovery(this._http, this._clock);

  static const Duration _timeout = Duration(seconds: 20);

  final LlmHttp _http;
  final Clock _clock;

  /// Null when the provider has no list, or a key that is right may not read it.
  /// Throws an [LlmException].
  ///
  /// [call] supplies provider and credential; its model is not used. Without
  /// [withDetails] a server of one's own is asked for nothing but the list,
  /// which is enough to check a key.
  Future<ModelLists?> list(
    RouteCall call,
    CancelToken cancel, {
    bool withDetails = true,
  }) async {
    final provider = call.provider;
    if (provider.wire == WireFormat.bedrock) return null;
    final uri = modelListUri(provider);
    final JsonMap json;
    try {
      json = await getJson(call, uri, cancel);
    } on LlmException catch (error) {
      if (error.failure == LlmFailure.keyRestricted) return null;
      rethrow;
    }
    // An empty list may be null, but it is there.
    if (!json.containsKey('data') && !json.containsKey('models')) {
      throw LlmException(
        LlmFailure.formatError,
        '${uri.host} did not answer with a list of models. '
        'Check the base URL.',
      );
    }
    final listed = readModelList(json);
    final isOwn =
        call.profile.id == 'ollama' ||
        provider.isCustom && provider.wire == WireFormat.openAiChat;
    final media = readListedMedia(json);
    final described = isOwn && withDetails
        ? await OwnServer(call, send, cancel).describe(listed)
        : listed;
    // What a server tells elsewhere can name them again.
    final left = {...?media[MediaTask.makeImages]}
        .difference({for (final model in listed) model.id});
    return (
      models: [
        for (final model in described)
          if (!left.contains(model.id)) model,
      ],
      media: media,
    );
  }

  Future<JsonMap> getJson(RouteCall call, Uri uri, CancelToken cancel) =>
      send(call, WireRequest('GET', uri), cancel);

  Future<JsonMap> send(
    RouteCall call,
    WireRequest request,
    CancelToken cancel,
  ) async {
    final signed = authorize(
      call.provider.wire == WireFormat.anthropicMessages
          ? request.withHeaders({'anthropic-version': anthropicVersion(call)})
          : request,
      call,
      _clock.now(),
    );
    final response = await _http.send(
      signed,
      cancel: cancel,
      timeout: _timeout,
    );
    final text = await response.readText(
      maxBytes: 16 * 1024 * 1024,
      limit: const Duration(minutes: 1),
    );
    if (!response.isSuccess) {
      throw describeProviderError(
        ProviderError.fromResponse(response.status, response.headers, text),
        now: _clock.now(),
        secrets: signed.secrets,
        isSignIn: call.isSignIn,
      );
    }
    try {
      final decoded = jsonDecode(text);
      // Together and a few others answer with the bare list.
      final json = decoded is List<Object?>
          ? {'data': decoded}
          : asJsonMap(decoded);
      if (json != null) return json;
    } on FormatException {
      // Reported below.
    }
    throw LlmException(
      LlmFailure.formatError,
      '${request.uri.host} did not answer with JSON. Check the base URL.',
      status: response.status,
    );
  }
}
