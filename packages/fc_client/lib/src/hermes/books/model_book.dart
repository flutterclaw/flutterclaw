import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/live.dart';
import '../../api/models.dart';
import '../line.dart';

/// The models a Hermes server can use, those of providers that are set up.
final class HermesModelBook implements ModelBook {
  HermesModelBook({
    required this._line,
    this._clock = const SystemClock(),
    this._isOwn = false,
  });

  /// How long a menu counts as fresh.
  static const Duration maxAge = Duration(minutes: 5);

  /// Weakest first, as Hermes knows them.
  static const List<String> _efforts = [
    'minimal',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
    'ultra',
    'persistent',
  ];

  final HermesLine _line;
  final Clock _clock;

  /// Whether this is the phone itself. Its agents keep a model together with its
  /// provider, so that is how the screens have to get it. A server gets back the
  /// name it gave.
  final bool _isOwn;
  final LiveValue<ModelMenu> _menu = LiveValue(const ModelMenu());

  /// Which profile the menu is for, and since when.
  (String?, Duration)? _loaded;
  Future<void>? _loading;
  String? _loadingFor;
  int _request = 0;

  @override
  Live<ModelMenu> get menu => _menu;

  /// The server said that its models changed.
  void invalidate() => _loaded = null;

  @override
  Future<void> refresh({String? agentId, bool force = false}) {
    if (!force) {
      final loaded = _loaded;
      if (loaded != null &&
          loaded.$1 == agentId &&
          _clock.elapsed() - loaded.$2 < maxAge) {
        return Future.value();
      }
      final running = _loading;
      if (running != null && _loadingFor == agentId) return running;
    }
    _loadingFor = agentId;
    final request = ++_request;
    final loading = _line
        .attempt(() => _read(request, agentId, isForced: force))
        .whenComplete(() {
          if (request == _request) _loading = null;
        });
    return _loading = loading;
  }

  Future<void> _read(
    int request,
    String? agentId, {
    required bool isForced,
  }) async {
    final options = await _options(agentId, isForced: isForced);
    // A later request has the newer question.
    if (request != _request) return;
    _menu.value = ModelMenu(
      options: List.unmodifiable([
        for (final provider in options.providers)
          if (provider.isAuthenticated) ..._optionsOf(provider),
      ]),
      defaultId: switch ((options.provider, options.model)) {
        (final provider?, final model?) => _idOf(provider, model),
        (_, final model) => model,
      },
      defaultProvider: options.provider,
    );
    _loaded = (agentId, _clock.elapsed());
  }

  Future<HermesModelOptions> _options(
    String? agentId, {
    required bool isForced,
  }) async {
    try {
      return await _line.gateway.catalog.models(
        profile: agentId,
        refresh: isForced,
      );
    } on RpcError catch (error) {
      if (error.code != RpcError.methodNotFoundCode &&
          error.reason != 'unknown_method') {
        rethrow;
      }
      return _line.api.settings.models(profile: agentId, refresh: isForced);
    }
  }

  String _idOf(String provider, String model) =>
      _isOwn ? '$provider/$model' : model;

  Iterable<ModelOption> _optionsOf(HermesModelProvider provider) sync* {
    for (final model in provider.models) {
      if (provider.unavailableModels.contains(model)) continue;
      final abilities = provider.capabilities[model] ?? const {};
      final facts = provider.modelFacts?[model];
      yield ModelOption(
        id: _idOf(provider.slug, model),
        name: facts?.text('name') ?? model,
        provider: provider.slug,
        providerName: provider.name,
        efforts: _effortsOf(abilities),
        seesImages: provider.visionModels[model],
        contextWindow:
            facts?.integer('context_window') ??
            abilities.integer('context_window'),
        price: switch ((
          facts?.number('input_price'),
          facts?.number('output_price'),
        )) {
          (final input?, final output?) => (input: input, output: output),
          _ => null,
        },
        isFeatured: provider.featuredModels.contains(model),
        isListed: provider.modelFacts == null || facts != null,
        warning: provider.warning,
        trainsOnChats: provider.selectionWarnings.containsKey(model),
        isUnreachable: provider.isUnreachable,
        question: provider.selectionWarnings[model],
      );
    }
  }

  /// The levels a model declares, or all of them for one that reasons and
  /// declares none, as the desktop app of Hermes offers them.
  static List<String> _effortsOf(JsonMap facts) {
    if (facts.boolean('reasoning') != true) return const [];
    final declared = facts.strings('reasoning_efforts').toSet();
    final isPersistent = facts.flag('persistent_reasoning');
    return [
      if (facts.flag('can_disable_reasoning')) 'none',
      for (final effort in _efforts)
        if ((declared.isEmpty || declared.contains(effort)) &&
            (effort != 'persistent' || isPersistent))
          effort,
    ];
  }
}
