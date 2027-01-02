import 'package:fc_core/fc_core.dart';

import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/request.dart';
import '../transport/route_call.dart';
import 'discovery_parser.dart';
import 'estimates.dart';
import 'model_table.dart';

/// Asks a server in the user's own network for what its list of models leaves
/// out: how much it really loads, and what a model can do.
///
/// Knows Ollama, LM Studio and llama.cpp by their answers, because the user
/// gives only an address.
final class OwnServer {
  OwnServer(this._call, this._send, this._cancel);

  /// Asking about each model takes a request each.
  static const int _maxDetails = 30;

  final RouteCall _call;
  final Future<JsonMap> Function(RouteCall, WireRequest, CancelToken) _send;
  final CancelToken _cancel;

  /// [listed] with everything the server tells, or as it is.
  Future<List<ListedModel>> describe(List<ListedModel> listed) async =>
      await _asOllama() ??
      await _asLmStudio(listed) ??
      await _asLlamaCpp(listed) ??
      listed;

  /// The address without the part of the OpenAI interface, also for a server
  /// behind a path.
  late final String _root = _call.provider.baseUrl.path.replaceFirst(
    RegExp(r'(?:/v1)?/*$'),
    '',
  );

  Uri _uri(String path, [Map<String, String>? query]) => _call.provider.baseUrl
      .replace(path: '$_root/$path', queryParameters: query);

  /// Null when the server does not know the request.
  Future<JsonMap?> _ask(WireRequest request) async {
    try {
      return await _send(_call, request, _cancel);
    } on LlmException {
      _cancel.throwIfCancelled();
      return null;
    }
  }

  Future<JsonMap?> _get(String path, [Map<String, String>? query]) =>
      _ask(WireRequest('GET', _uri(path, query)));

  Future<List<ListedModel>?> _asOllama() async {
    if ((await _get('api/version'))?.text('version') == null) return null;
    final tags = await _get('api/tags');
    if (tags == null) return null;
    final names = [
      for (final model in tags.objects('models'))
        ?model.text('model') ?? model.text('name'),
    ];
    final running = await _get('api/ps');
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
          : await _ask(WireRequest.postJson(_uri('api/show'), {'model': name}));
      models.add(
        details == null
            ? ListedModel(name, contextWindow: loaded[name])
            : _ollamaModel(name, details, loaded[name]),
      );
    }
    return models;
  }

  /// [loaded] is the window of the model while it runs.
  static ListedModel _ollamaModel(String name, JsonMap details, int? loaded) {
    final capabilities = details.strings('capabilities');
    final info = details.object('model_info') ?? const {};
    final trained = [
      for (final key in info.keys)
        if (key.endsWith('.context_length')) ?info.integer(key),
    ].firstOrNull;
    // What the model will be loaded with, if its author or the user said so.
    final configured = RegExp(
      r'^num_ctx\s+(\d+)',
      multiLine: true,
    ).firstMatch(details.str('parameters') ?? '')?[1];
    return ListedModel(
      name,
      contextWindow:
          loaded ??
          (configured == null ? null : int.tryParse(configured)) ??
          windowIfTrainedFor(trained),
      efforts: capabilities.isEmpty
          ? null
          : !capabilities.contains('thinking')
          ? const []
          : _levels(details.object('thinking')?.list('values')) ??
                _levelsOfOlderOllama(name),
      defaultEffort: _level(details.object('thinking')?['default']),
      supportsTools: capabilities.isEmpty
          ? null
          : capabilities.contains('tools'),
      inputs: {'text', if (capabilities.contains('vision')) 'image'},
    );
  }

  /// The levels among [options], where true and false, or `on` and `off`, are a
  /// switch. Null when the server does not tell any.
  static List<ReasoningEffort>? _levels(List<Object?>? options) {
    if (options == null || options.isEmpty) return null;
    final levels = {
      ...parseEfforts(options),
      if (options.contains(false) || options.contains('off'))
        ReasoningEffort.none,
    };
    final canThink =
        options.contains(true) ||
        options.contains('on') ||
        levels.any((level) => level != ReasoningEffort.none);
    if (!canThink) return const [];
    return [
      if (levels.contains(ReasoningEffort.none)) ReasoningEffort.none,
      // Any level means "on" for a switch without levels.
      if (levels.every((level) => level == ReasoningEffort.none))
        ReasoningEffort.high,
      for (final level in ReasoningEffort.values)
        if (level != ReasoningEffort.none && levels.contains(level)) level,
    ];
  }

  /// The level that [option] stands for. One that is only switched on has none.
  static ReasoningEffort? _level(Object? option) => switch (option) {
    false || 'off' => ReasoningEffort.none,
    _ => parseEfforts([option]).firstOrNull,
  };

  /// Before Ollama told the levels of a model, it took these for all that
  /// think. gpt-oss cannot be switched off.
  static List<ReasoningEffort> _levelsOfOlderOllama(String name) => [
    if (!name.contains('gpt-oss')) ReasoningEffort.none,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
  ];

  Future<List<ListedModel>?> _asLmStudio(List<ListedModel> listed) async {
    final current = (await _get('api/v1/models'))?.objects('models');
    final models = current != null && current.any((m) => m.containsKey('key'))
        ? current
        // Versions before 0.4.
        : (await _get('api/v0/models'))?.objects('data') ?? const [];
    if (!models.any((model) => model.containsKey('max_context_length'))) {
      return null;
    }
    final byId = {
      for (final model in models) model.text('key') ?? model.text('id'): model,
    };
    return [
      for (final model in listed)
        if (byId[model.id] case final details?)
          if (!(details.str('type') ?? '').startsWith('embedding'))
            _lmStudioModel(model, details)
          else
            ...const <ListedModel>[]
        else
          model,
    ];
  }

  static ListedModel _lmStudioModel(ListedModel model, JsonMap details) {
    final loaded =
        details.integer('loaded_context_length') ??
        details
            .objects('loaded_instances')
            .firstOrNull
            ?.object('config')
            ?.integer('context_length');
    final abilities = details.object('capabilities');
    final canSee =
        details.str('type') == 'vlm' || (abilities?.flag('vision') ?? false);
    final wasTrainedForTools =
        details.strings('capabilities').contains('tool_use') ||
        (abilities?.flag('trained_for_tool_use') ?? false);
    final reasoning = abilities?.object('reasoning');
    return model.withDetails(
      contextWindow:
          loaded ?? windowIfTrainedFor(details.integer('max_context_length')),
      efforts: _levels(reasoning?.list('allowed_options')),
      defaultEffort: _level(reasoning?['default']),
      // The others can use tools too, with a prompt of LM Studio.
      supportsTools: wasTrainedForTools ? true : null,
      inputs: {'text', if (canSee) 'image'},
    );
  }

  /// With several models, llama.cpp tells the window in its list and loads what
  /// it is asked about.
  Future<List<ListedModel>?> _asLlamaCpp(List<ListedModel> listed) async {
    if (listed case [final model]) {
      final props = await _get('props');
      final window = props
          ?.object('default_generation_settings')
          ?.integer('n_ctx');
      if (window == null || window <= 0) return null;
      final modalities = props!.object('modalities');
      return [
        model.withDetails(
          contextWindow: window,
          inputs: modalities == null
              ? null
              : {
                  'text',
                  if (modalities.flag('vision')) 'image',
                  if (modalities.flag('audio')) 'audio',
                },
        ),
      ];
    }
    return null;
  }
}
