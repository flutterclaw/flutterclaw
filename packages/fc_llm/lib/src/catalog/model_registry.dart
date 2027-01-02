import 'dart:io';
import 'dart:math';

import '../model/media_work.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../phone/phone_model.dart';
import '../provider/known_providers.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/media_rules.dart';
import 'discovery_parser.dart';
import 'estimates.dart';
import 'kept_models.dart';
import 'listed_media.dart';
import 'model_snapshot.g.dart';
import 'model_table.dart';

/// Model data from four sources, the most specific first: what the user said
/// about a server, the provider's own list, the refreshed public catalog, and
/// the snapshot in the app.
final class ModelRegistry implements ModelCatalog {
  /// [ownModels] is a file that keeps the lists of servers of one's own, which
  /// no catalog knows, between starts of the app.
  ModelRegistry(
    this._providers, {
    ModelTable? bundled,
    File? ownModels,
    this._phone = const NoPhoneModel(),
  }) : _bundled = bundled ?? ModelTable(modelSnapshot),
       _kept = KeptModels(ownModels);

  final ProviderDirectory _providers;
  final ModelTable _bundled;
  final KeptModels _kept;
  final PhoneModel _phone;
  ModelTable _refreshed = ModelTable.empty;

  /// By provider id and host, because the user may point a provider at another
  /// server.
  final Map<(String, String), Map<String, ModelInfo>> _discovered = {};

  /// The models for media work, in the same way.
  final Map<(String, String), ListedMedia> _media = {};

  /// Uses [table] in place of the bundled data, provider by provider.
  void useRefreshed(ModelTable table) => _refreshed = table;

  /// Stores the list of [provider] and returns it, best first. An empty list
  /// is ignored where the catalog knows better.
  List<ModelInfo> useDiscovered(
    ProviderConfig provider,
    List<ListedModel> listed, {
    ListedMedia media = const {},
  }) {
    _media[(provider.id, '${provider.baseUrl}')] = media;
    final kind = profileOf(provider).id;
    if (listed.isEmpty && _table(kind).isNotEmpty) return modelsOf(provider.id);
    final models = {
      for (final model in listed)
        model.id: model.over(
          _described(
            kind,
            ModelRef(provider.id, model.id),
            isLocal: provider.isLocal,
          ),
        ),
    };
    // Lists come in any order; the catalog knows which models are good.
    final ranked = _table(kind).keys.toList();
    int rank(String id) {
      final index = ranked.indexOf(id);
      return index < 0 ? ranked.length : index;
    }

    final position = {
      for (final (i, model) in listed.indexed) model.id: (rank(model.id), i),
    };
    final ids = models.keys.toList()
      ..sort((a, b) {
        final (rankA, orderA) = position[a]!;
        final (rankB, orderB) = position[b]!;
        return rankA != rankB ? rankA - rankB : orderA - orderB;
      });
    final sorted = {for (final id in ids) id: models[id]!};
    _discovered[(provider.id, '${provider.baseUrl}')] = sorted;
    _kept.write(
      provider,
      provider.isCustom || provider.isLocal
          ? sorted.values
          // The catalog knows the rest, and a model must not think more after
          // a restart than before.
          : sorted.values.where((model) => model.defaultEffort != null),
      media: provider.isCustom || provider.isLocal ? media : const {},
    );
    return modelsOf(provider.id);
  }

  /// Models for [task] in the list of a server the user added, which nobody but
  /// the server itself can know.
  List<String> listedFor(ProviderConfig provider, MediaTask task) =>
      !provider.isCustom
      ? const []
      : (_media[(provider.id, '${provider.baseUrl}')] ??
                _kept.readMedia(provider))[task] ??
            const [];

  @override
  ModelInfo info(ModelRef ref) {
    final config = _providers.provider(ref.provider);
    if (isOnPhone(ref.provider)) {
      if (_phoneInfo(ref) case final info?) return info;
    }
    final kind = _kindOf(ref.provider, config);
    final info =
        _listOf(config)?[ref.model] ??
        _described(kind, ref, isLocal: config?.isLocal ?? false);
    return _fitted(info, config);
  }

  @override
  List<ModelInfo> modelsOf(String provider) {
    if (provider == phoneProviderId) {
      // It has one model, which can be worth it for talking alone.
      return [?_phoneInfo(_phone.state?.ref)];
    }
    if (provider == downloadedProviderId) {
      return [
        for (final model in _phone.downloadable)
          if (model.readiness == PhoneModelReadiness.ready)
            ?_phoneInfo(model.ref),
      ];
    }
    final config = _providers.provider(provider);
    final discovered = _listOf(config);
    final models =
        discovered?.values ??
        [
          for (final model in _table(_kindOf(provider, config)).values)
            _as(model, ModelRef(provider, model.ref.model)),
        ];
    return [
      for (final model in models)
        if (model.supportsTools) _fitted(model, config),
    ];
  }

  /// What the phone says about its model.
  ModelInfo? _phoneInfo(ModelRef? ref) {
    final state = ref == null ? null : _phone.stateOf(ref);
    return state == null
        ? null
        : ModelInfo(
            ref: ref!,
            name: state.name,
            contextWindow: state.contextWindow,
            supportsTools: state.takesTools,
            inputs: {'text', if (state.seesImages) 'image'},
            fileTypes: state.seesImages
                ? PhoneModelState.pictureTypes
                : const {},
          );
  }

  /// What the provider said, now or before the app was started.
  Map<String, ModelInfo>? _listOf(ProviderConfig? config) => config == null
      ? null
      : _discovered[(config.id, '${config.baseUrl}')] ??
            (config.isCustom || config.isLocal ? _kept.read(config) : null);

  String _kindOf(String provider, ProviderConfig? config) => config != null
      ? profileOf(config).id
      : profileOf(
          ProviderConfig(
            id: provider,
            name: provider,
            baseUrl:
                knownProviderInfos
                    .where((info) => info.id == provider)
                    .firstOrNull
                    ?.baseUrl ??
                Uri(),
            wire: WireFormat.openAiChat,
          ),
        ).id;

  Map<String, ModelInfo> _table(String kind) {
    final refreshed = _refreshed.of(kind);
    return refreshed.isNotEmpty ? refreshed : _bundled.of(kind);
  }

  /// What the catalogs know about [ref], also under a variant of its id, or
  /// an estimate.
  ModelInfo _described(String kind, ModelRef ref, {required bool isLocal}) {
    final bare = bareModelId(ref.model);
    for (final id in {ref.model, bare, 'global.$bare'}) {
      final found = _refreshed.of(kind)[id] ?? _bundled.of(kind)[id];
      if (found != null) return _as(found, ref);
    }
    // The same model at another provider. Limits and prices can differ there,
    // so this stays an estimate.
    final tail = _tail(bare);
    final similar = tail.length < 6 ? null : _byTail[tail];
    if (similar == null) return estimateModel(ref, isLocal: isLocal);
    return _as(
      similar,
      ref,
      isEstimate: true,
      contextWindow: isLocal ? min(similar.contextWindow, localWindow) : null,
    );
  }

  late final Map<String, ModelInfo> _byTail = () {
    final map = <String, ModelInfo>{};
    for (final provider in _bundled.providers) {
      for (final model in _bundled.of(provider).values) {
        final tail = _tail(bareModelId(model.ref.model));
        final known = map[tail];
        // Of several providers, the one that promises least.
        if (known == null || model.contextWindow < known.contextWindow) {
          map[tail] = model;
        }
      }
    }
    return map;
  }();

  /// Vendors write versions with dots or with dashes, and tags after a colon.
  static String _tail(String id) => id
      .substring(id.lastIndexOf('/') + 1)
      .replaceFirst(RegExp('^(?:anthropic|openai|deepseek|meta|amazon)[.]'), '')
      .toLowerCase()
      .replaceAll(RegExp('[.:]'), '-');

  /// [model] as it can be used through [config]: with the window the user chose,
  /// and without files that its provider has no way to be sent.
  ModelInfo _fitted(ModelInfo model, ProviderConfig? config) {
    if (config == null) return model;
    final window = config.contextWindow;
    final rules = MediaRules.of(config.wire, profileOf(config));
    return _as(
      model,
      model.ref,
      contextWindow: window == null || window <= 0 ? null : window,
      inputs: rules.narrow(model.inputs),
      fileTypes: rules.types,
      defaultEffort: model.defaultEffort ?? _ownLevel(model, config),
    );
  }

  /// How hard [model] thinks by itself, when neither the list of its provider
  /// nor the catalog has it at hand.
  ReasoningEffort? _ownLevel(ModelInfo model, ProviderConfig config) {
    final id = model.ref.model;
    if (_kept.read(config)?[id]?.defaultEffort case final told?) return told;
    // A server at home can have been told another default, and the wires of
    // Claude take a level only for Claude.
    final takesLevels = switch (config.wire) {
      WireFormat.openAiChat || WireFormat.openAiResponses => !config.isLocal,
      _ => false,
    };
    return takesLevels && thinksMostByItself(id) ? ReasoningEffort.max : null;
  }

  ModelInfo _as(
    ModelInfo model,
    ModelRef ref, {
    bool? isEstimate,
    int? contextWindow,
    Set<String>? inputs,
    Set<String>? fileTypes,
    ReasoningEffort? defaultEffort,
  }) => ModelInfo(
    ref: ref,
    name: model.name,
    contextWindow: contextWindow ?? model.contextWindow,
    maxOutput: model.maxOutput,
    efforts: model.efforts,
    defaultEffort: defaultEffort ?? model.defaultEffort,
    supportsTools: model.supportsTools,
    supportsTemperature: model.supportsTemperature,
    inputs: inputs ?? model.inputs,
    fileTypes: fileTypes ?? model.fileTypes,
    price: isEstimate ?? false ? null : model.price,
    isEstimate: isEstimate ?? model.isEstimate,
    isSaidToTrain: model.isSaidToTrain,
  );
}
