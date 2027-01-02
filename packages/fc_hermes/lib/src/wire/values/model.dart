import 'package:fc_core/fc_core.dart';

/// The models a server can use, grouped by provider.
final class HermesModelOptions {
  const HermesModelOptions({
    required this.providers,
    this.model,
    this.provider,
  });

  factory HermesModelOptions.fromJson(JsonMap json) => HermesModelOptions(
    providers: [
      for (final item in json.objects('providers'))
        if (item.text('slug') != null) HermesModelProvider.fromJson(item),
    ],
    model: json.text('model'),
    provider: json.text('provider'),
  );

  final List<HermesModelProvider> providers;

  /// The model in use.
  final String? model;
  final String? provider;
}

/// One provider and its models.
final class HermesModelProvider {
  const HermesModelProvider({
    required this.slug,
    required this.name,
    this.models = const [],
    this.featuredModels = const [],
    this.unavailableModels = const {},
    this.isCurrent = false,
    this.isUserDefined = false,
    this.isAuthenticated = true,
    this.isUnreachable = false,
    this.warning,
    this.selectionWarnings = const {},
    this.apiUrl,
    this.capabilities = const {},
    this.visionModels = const {},
    this.modelFacts,
  });

  factory HermesModelProvider.fromJson(JsonMap json) => HermesModelProvider(
    slug: json.requireStr('slug'),
    name: json.text('name') ?? json.requireStr('slug'),
    models: json.strings('models'),
    featuredModels: json.strings('featured_models'),
    unavailableModels: json.strings('unavailable_models').toSet(),
    isCurrent: json.flag('is_current'),
    isUserDefined: json.flag('is_user_defined'),
    isAuthenticated: json.flag('authenticated', orElse: true),
    isUnreachable: json.flag('unreachable'),
    warning: json.text('warning'),
    selectionWarnings: {
      for (final e
          in (json.object('selection_warnings') ?? const <String, Object?>{})
              .entries)
        if (e.value case final String text when text.trim().isNotEmpty)
          e.key: text,
    },
    apiUrl: json.text('api_url'),
    capabilities: {
      for (final e
          in (json.object('capabilities') ?? const <String, Object?>{}).entries)
        e.key: asJsonMap(e.value) ?? const {},
    },
    visionModels: {
      for (final e
          in (json.object('vision_models') ?? const <String, Object?>{})
              .entries)
        if (e.value case final bool sees) e.key: sees,
    },
    modelFacts: switch (json.object('model_facts')) {
      final facts? => {
        for (final e in facts.entries) e.key: asJsonMap(e.value) ?? const {},
      },
      null => null,
    },
  );

  /// The id sent as `provider`.
  final String slug;
  final String name;
  final List<String> models;
  final List<String> featuredModels;
  final Set<String> unavailableModels;
  final bool isCurrent;
  final bool isUserDefined;
  final bool isAuthenticated;

  /// The server asked it for its models and got no answer. The list is an old
  /// one then, or the one that the settings name.
  final bool isUnreachable;
  final String? warning;

  /// What a person has to agree to before a model is taken, by model id: that
  /// its company trains on what they write. A new chat has no session yet whose
  /// change could ask.
  final Map<String, String> selectionWarnings;
  final String? apiUrl;

  /// What each model can do, as the server words it, by model id.
  final Map<String, JsonMap> capabilities;

  /// Whether a model sees pictures, by model id. Only the phone says it.
  final Map<String, bool> visionModels;

  /// Name, size and price of each model that the provider lists, by model id.
  /// Only the phone says it; null from others.
  final Map<String, JsonMap>? modelFacts;
}
