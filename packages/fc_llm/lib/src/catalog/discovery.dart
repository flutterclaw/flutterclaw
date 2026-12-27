import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../auth/authorize.dart';
import '../error/error_classifier.dart';
import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../provider/provider.dart';
import '../transport/anthropic.dart';
import '../transport/openai_chat.dart';
import '../transport/route_call.dart';
import 'discovery_parser.dart';
import 'estimates.dart';

/// Asks a provider which models it has.
final class ModelDiscovery {
  const ModelDiscovery(this._http, this._clock);

  static const Duration _timeout = Duration(seconds: 20);

  /// Asking a local server about each model takes a request each.
  static const int _maxDetails = 30;

  final LlmHttp _http;
  final Clock _clock;

  /// Null when the provider has no list. Throws an [LlmException].
  ///
  /// [call] supplies provider and credential; its model is not used.
  Future<List<ListedModel>?> list(RouteCall call, CancelToken cancel) async {
    final provider = call.provider;
    if (provider.wire == WireFormat.bedrock) return null;
    if (call.profile.id == 'ollama') return _ollama(call, cancel);
    final uri = _listUri(provider);
    final json = await getJson(call, uri, cancel);
    // An empty list may be null, but it is there.
    if (!json.containsKey('data') && !json.containsKey('models')) {
      throw LlmException(
        LlmFailure.formatError,
        '${uri.host} did not answer with a list of models. '
        'Check the base URL.',
      );
    }
    return readModelList(json);
  }

  Uri _listUri(ProviderConfig provider) => switch (provider.wire) {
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

  /// Ollama's own API tells the context window; its OpenAI-compatible one does
  /// not.
  Future<List<ListedModel>> _ollama(RouteCall call, CancelToken cancel) async {
    final origin = call.provider.baseUrl.replace(path: '/');
    final tags = await getJson(call, origin.resolve('api/tags'), cancel);
    final names = [
      for (final model in tags.objects('models'))
        ?model.text('model') ?? model.text('name'),
    ];
    final running = await _detail(
      call,
      WireRequest('GET', origin.resolve('api/ps')),
      cancel,
    );
    final loaded = {
      for (final model in running?.objects('models') ?? const <JsonMap>[])
        model.text('model') ?? model.text('name'): model.integer(
          'context_length',
        ),
    };
    final models = <ListedModel>[];
    for (final (i, name) in names.indexed) {
      final details = i >= _maxDetails
          ? null
          : await _detail(
              call,
              WireRequest.postJson(origin.resolve('api/show'), {'model': name}),
              cancel,
            );
      models.add(
        details == null
            ? ListedModel(name, contextWindow: loaded[name])
            : _ollamaModel(name, details, loaded[name]),
      );
    }
    return models;
  }

  /// Something the list is better with but does not depend on. Null if the
  /// server refuses it.
  Future<JsonMap?> _detail(
    RouteCall call,
    WireRequest request,
    CancelToken cancel,
  ) async {
    try {
      return await _send(call, request, cancel);
    } on LlmException catch (error) {
      if (error.status == null) rethrow;
      return null;
    }
  }

  /// [loaded] is the window of the model while it runs.
  ListedModel _ollamaModel(String name, JsonMap details, int? loaded) {
    final capabilities = details.strings('capabilities');
    final info = details.object('model_info') ?? const {};
    final trained = [
      for (final key in info.keys)
        if (key.endsWith('.context_length')) ?info.integer(key),
    ].firstOrNull;
    // What the model will be loaded with, if its author or the user said so.
    // Without it Ollama decides by the memory of the computer, and cuts longer
    // requests without a word. What the model was trained for is only a limit.
    final configured = RegExp(
      r'^num_ctx\s+(\d+)',
      multiLine: true,
    ).firstMatch(details.str('parameters') ?? '')?[1];
    return ListedModel(
      name,
      contextWindow:
          loaded ??
          (configured == null ? null : int.tryParse(configured)) ??
          (trained != null && trained <= localWindow ? trained : null),
      supportsTools: capabilities.isEmpty
          ? null
          : capabilities.contains('tools'),
      inputs: {'text', if (capabilities.contains('vision')) 'image'},
    );
  }

  Future<JsonMap> getJson(RouteCall call, Uri uri, CancelToken cancel) =>
      _send(call, WireRequest('GET', uri), cancel);

  Future<JsonMap> _send(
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
