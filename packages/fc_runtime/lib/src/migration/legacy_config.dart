import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'legacy_files.dart';

/// An agent as the settings of version 1 described it.
@immutable
final class LegacyAgent {
  const LegacyAgent({
    required this.id,
    required this.name,
    required this.workspace,
    this.emoji = '',
    this.model,
    this.turns,
    this.temperature,
    this.maxOutputTokens,
    this.systemPrompt,
    this.createdAt,
    this.isDefault = false,
  });

  final String id;
  final String name;

  /// Relative to the data directory.
  final String workspace;
  final String emoji;

  /// Name of an entry in the list of models.
  final String? model;

  /// How many steps it had before version 1 began again by itself. Null when that
  /// is what version 1 had chosen.
  final int? turns;

  /// Null like [turns] when the user did not choose it.
  final double? temperature;
  final int? maxOutputTokens;
  final String? systemPrompt;
  final DateTime? createdAt;
  final bool isDefault;

  /// Version 1 began again so many times in all.
  static const int _rounds = 3;

  /// The steps of all rounds.
  int? get maxTurns => switch (turns) {
    final turns? => (turns * _rounds).clamp(1, 500),
    null => null,
  };
}

/// An entry of the list of models.
@immutable
final class LegacyModel {
  const LegacyModel({
    required this.name,
    required this.model,
    required this.provider,
    this.picked,
    this.apiKey,
    this.apiBase,
    this.isLive = false,
  });

  final String name;
  final String model;

  /// Id of the credential it went with, which begins with the id of a provider.
  final String provider;

  /// The credential that the user picked for it. Version 1 stored the choice and
  /// went by the provider all the same. 2.0.0 went by this.
  final String? picked;
  final String? apiKey;
  final String? apiBase;

  /// Made for voice calls. Such a model cannot answer messages.
  final bool isLive;
}

/// An account at a provider. The keys can be references to the keychain.
@immutable
final class LegacyCredential {
  const LegacyCredential({
    required this.id,
    required this.apiKey,
    this.apiBase,
    this.awsSecret,
    this.awsRegion,
    this.isAwsBearer = false,
    this.label,
  });

  /// `openrouter`, or `openrouter:work` for a second account.
  final String id;
  final String apiKey;
  final String? apiBase;
  final String? awsSecret;
  final String? awsRegion;
  final bool isAwsBearer;
  final String? label;
}

/// `config.json` of version 1, with what version 1 changed while reading it.
@immutable
final class LegacyConfig {
  const LegacyConfig({
    required this.json,
    required this.agents,
    required this.activeAgent,
    required this.models,
    required this.credentials,
    this.defaultModel,
  });

  factory LegacyConfig.of(JsonMap json) {
    final defaults =
        json.object('agents')?.object('defaults') ?? const <String, Object?>{};
    final defaultModel = defaults.text('model_name') ?? defaults.text('model');
    final agents = [
      for (final profile in json.objects('agent_profiles')) ?_agentOf(profile),
    ];
    if (agents.isEmpty) agents.add(_onlyAgent(defaults, defaultModel));
    final accounts = json.object('provider_credentials') ?? const {};
    final models = [
      for (final model in json.objects('model_list'))
        ?_modelOf(model, accounts),
    ];
    return LegacyConfig(
      json: json,
      agents: agents,
      activeAgent: _activeOf(agents, json.text('active_agent_id')),
      models: models,
      credentials: _credentialsOf(accounts, models),
      defaultModel: defaultModel,
    );
  }

  /// The numbers of steps version 1 allowed unless the user changed it: 40 for
  /// the agent of a new installation, 20 for the ones added later.
  static const Set<int> _usualTurns = {20, 40};

  final JsonMap json;

  /// Never empty.
  final List<LegacyAgent> agents;

  /// The one that answered in all channels and ran the routines.
  final LegacyAgent activeAgent;
  final List<LegacyModel> models;
  final List<LegacyCredential> credentials;
  final String? defaultModel;

  JsonMap section(String key) => json.object(key) ?? const {};

  /// The model called [name]. For one that only makes calls, the first one that
  /// can answer messages, as in version 1.
  LegacyModel? model(String name) {
    final found =
        models.where((model) => model.name == name).firstOrNull ??
        // Tools stored the id of a model where its name belongs.
        models.where((model) => model.model == name).firstOrNull;
    if (found == null || !found.isLive) return found;
    final others = models.where((model) => !model.isLive);
    return others.where((it) => it.provider == found.provider).firstOrNull ??
        others.firstOrNull;
  }

  LegacyCredential? credential(String id) =>
      credentials.where((account) => account.id == id).firstOrNull;

  /// Copies the settings with [agents] found on the disk.
  LegacyConfig withAgents(List<LegacyAgent> agents) => LegacyConfig(
    json: json,
    agents: agents,
    activeAgent: agents.first,
    models: models,
    credentials: credentials,
    defaultModel: defaultModel,
  );

  /// The time before there were several agents.
  static LegacyAgent _onlyAgent(JsonMap defaults, String? model) => LegacyAgent(
    id: 'default',
    name: 'Assistant',
    emoji: '🤖',
    workspace: 'workspace',
    model: model,
    turns: _turnsOf(defaults),
    temperature: _temperatureOf(defaults),
    maxOutputTokens: _answerOf(defaults),
    isDefault: true,
  );

  static LegacyAgent? _agentOf(JsonMap json) {
    final id = json.text('id');
    if (id == null) return null;
    return LegacyAgent(
      id: id,
      name: json.text('name') ?? 'Assistant',
      emoji: json.text('emoji') ?? '',
      workspace: json.text('workspace_path') ?? 'agents/$id',
      model: json.text('model_name'),
      turns: _turnsOf(json),
      temperature: _temperatureOf(json),
      maxOutputTokens: _answerOf(json),
      systemPrompt: json.text('system_prompt_override'),
      createdAt: legacyTime(json['created_at']),
      isDefault: json.flag('is_default'),
    );
  }

  static int? _turnsOf(JsonMap json) {
    final turns = json.integer('max_tool_iterations');
    return turns == null || _usualTurns.contains(turns) || turns < 1
        ? null
        : turns.clamp(1, 500);
  }

  /// 0.7 and 8192 came with every agent of version 1.
  static double? _temperatureOf(JsonMap json) {
    final value = json.number('temperature');
    return value == null || value == 0.7 || value < 0 || value > 2
        ? null
        : value;
  }

  static int? _answerOf(JsonMap json) {
    final tokens = json.integer('max_tokens');
    return tokens == null || tokens == 8192 || tokens < 256
        ? null
        : tokens.clamp(256, 1000000);
  }

  static LegacyAgent _activeOf(List<LegacyAgent> agents, String? id) =>
      agents.where((agent) => agent.id == id).firstOrNull ??
      agents.where((agent) => agent.isDefault).firstOrNull ??
      agents.first;

  static LegacyModel? _modelOf(JsonMap json, JsonMap accounts) {
    final company = json.text('provider') ?? 'openai';
    final picked = json.text('credential_id');
    // With no account of its company it did not answer. Then the one that was
    // picked is what the user wanted.
    final provider = accounts.containsKey(company)
        ? company
        : picked ?? company;
    var model = json.text('model');
    if (model == null) return null;
    final base = provider.split(':').first;
    // A model picked from the list of OpenRouter had its name twice.
    if (base == 'openrouter' &&
        model.startsWith('openrouter/') &&
        model.split('/').length > 2) {
      model = model.substring('openrouter/'.length);
    }
    return LegacyModel(
      name: json.text('model_name') ?? model,
      model: model,
      provider: provider,
      picked: picked,
      apiKey: json.text('api_key'),
      apiBase: json.text('api_base'),
      isLive:
          model.contains('native-audio') ||
          base == 'google' && model.toLowerCase().contains('live'),
    );
  }

  /// Before there were accounts, every model had its own key.
  static List<LegacyCredential> _credentialsOf(
    JsonMap stored,
    List<LegacyModel> models,
  ) {
    final credentials = <LegacyCredential>[
      for (final MapEntry(key: id, :value) in stored.entries)
        if (asJsonMap(value) case final account?)
          if (id.trim().isNotEmpty)
            LegacyCredential(
              id: id,
              apiKey: account.text('api_key') ?? '',
              apiBase: account.text('api_base'),
              awsSecret: account.text('aws_secret_key'),
              awsRegion: account.text('aws_region'),
              isAwsBearer: account.str('aws_auth_mode') == 'bearer',
              label: account.text('label'),
            ),
    ];
    if (credentials.isNotEmpty) return credentials;
    final found = <String, LegacyCredential>{};
    for (final model in models) {
      if (model.apiKey case final key?) {
        found.putIfAbsent(
          model.provider,
          () => LegacyCredential(
            id: model.provider,
            apiKey: key,
            apiBase: model.apiBase,
          ),
        );
      }
    }
    return found.values.toList();
  }
}
