import 'package:fc_core/fc_core.dart';

import '../wire/json_fields.dart';
import '../wire/values/capability.dart';
import '../wire/values/model.dart';
import '../wire/values/profile.dart';
import 'api_client.dart';
import 'api_values.dart';

/// Profiles, configuration, models, skills, tools, memory and usage over REST.
final class ApiSettings {
  ApiSettings(this._client);

  final ApiClient _client;

  /// Who the server thinks we are.
  Future<HermesUser> me() async =>
      HermesUser.fromJson(await _client.object('GET', '/api/auth/me'));

  Future<List<HermesProfile>> profiles() async => [
    for (final item in await _client.list('/api/profiles', key: 'profiles'))
      HermesProfile.fromJson(item),
  ];

  /// The whole configuration of a profile as the server has it.
  Future<JsonMap> config({String? profile}) =>
      _client.object('GET', '/api/config', query: {'profile': profile});

  Future<JsonMap> configDefaults() =>
      _client.object('GET', '/api/config/defaults');

  /// Merges [changes], nested like the configuration itself, and removes the
  /// dotted paths in [unset], which brings the defaults back.
  Future<void> updateConfig(
    JsonMap changes, {
    List<String> unset = const [],
    String? profile,
  }) => _client.json(
    'PUT',
    '/api/config',
    body: {
      'config': changes,
      if (unset.isNotEmpty) 'unset': unset,
      'profile': ?profile,
    },
  );

  Future<HermesActiveModel> activeModel({String? profile}) async =>
      HermesActiveModel.fromJson(
        await _client.object(
          'GET',
          '/api/model/info',
          query: {'profile': profile},
        ),
      );

  Future<HermesModelOptions> models({
    String? profile,
    bool refresh = false,
  }) async => HermesModelOptions.fromJson(
    await _client.object(
      'GET',
      '/api/model/options',
      query: {'profile': profile, if (refresh) 'refresh': 1},
    ),
  );

  /// Sets the model for new sessions of a profile. Open ones keep theirs.
  Future<void> setDefaultModel({
    required String provider,
    required String model,
    String? profile,
  }) => _client.json(
    'POST',
    '/api/model/set',
    query: {'profile': profile},
    body: {'scope': 'main', 'provider': provider, 'model': model},
  );

  Future<List<HermesSkill>> skills({String? profile}) async => [
    for (final item in await _client.list(
      '/api/skills',
      key: 'skills',
      query: {'profile': profile},
    ))
      HermesSkill.fromJson(item),
  ];

  Future<void> setSkillEnabled(
    HermesSkill skill, {
    required bool isEnabled,
    String? profile,
  }) => _client.json(
    'PUT',
    '/api/skills/toggle',
    query: {'profile': profile},
    body: {'name': skill.name, 'enabled': isEnabled, 'path': ?skill.path},
  );

  /// The text of `SKILL.md`.
  Future<String> skillContent(String name, {String? profile}) async {
    final json = await _client.object(
      'GET',
      '/api/skills/content',
      query: {'name': name, 'profile': profile},
    );
    return json.requireStr('content');
  }

  Future<List<HermesToolset>> toolsets({String? profile}) async => [
    for (final item in await _client.list(
      '/api/tools/toolsets',
      key: 'toolsets',
      query: {'profile': profile},
    ))
      HermesToolset.fromJson(item),
  ];

  Future<void> setToolsetEnabled(
    String name, {
    required bool isEnabled,
    String? profile,
  }) => _client.json(
    'PUT',
    '/api/tools/toolsets/${Uri.encodeComponent(name)}',
    query: {'profile': profile},
    body: {'enabled': isEnabled},
  );

  Future<List<HermesMcpServer>> mcpServers({String? profile}) async => [
    for (final item in await _client.list(
      '/api/mcp/servers',
      key: 'servers',
      query: {'profile': profile},
    ))
      HermesMcpServer.fromJson(item),
  ];

  Future<void> setMcpServerEnabled(
    String name, {
    required bool isEnabled,
    String? profile,
  }) => _client.json(
    'PUT',
    '/api/mcp/servers/${Uri.encodeComponent(name)}/enabled',
    query: {'profile': profile},
    body: {'enabled': isEnabled},
  );

  /// Memories the agent wants to keep and the user has not judged yet.
  Future<List<HermesPendingMemory>> pendingMemories({String? profile}) async =>
      [
        for (final item in await _client.list(
          '/api/memory/pending',
          key: 'items',
          query: {'profile': profile},
        ))
          if (item.text('id') != null) HermesPendingMemory.fromJson(item),
      ];

  Future<void> judgeMemory(
    String id, {
    required bool isApproved,
    String? profile,
  }) => _client.json(
    'POST',
    '/api/memory/pending/${Uri.encodeComponent(id)}/'
        '${isApproved ? 'approve' : 'discard'}',
    query: {'profile': profile},
  );

  Future<HermesUsageReport> usage({int days = 30, String? profile}) async =>
      HermesUsageReport.fromJson(
        await _client.object(
          'GET',
          '/api/analytics/usage',
          query: {'days': days, 'profile': profile},
          timeout: const Duration(seconds: 60),
        ),
      );
}

/// The model new sessions use.
final class HermesActiveModel {
  const HermesActiveModel({this.model, this.provider, this.contextLength});

  factory HermesActiveModel.fromJson(JsonMap json) => HermesActiveModel(
    model: json.text('model'),
    provider: json.text('provider'),
    contextLength: json.integer('effective_context_length'),
  );

  final String? model;
  final String? provider;
  final int? contextLength;
}

/// The account of the current sign-in.
final class HermesUser {
  const HermesUser({
    required this.id,
    this.name,
    this.email,
    this.provider,
    this.expiresAt,
  });

  factory HermesUser.fromJson(JsonMap json) => HermesUser(
    id: json.str('user_id') ?? '',
    name: json.text('display_name'),
    email: json.text('email'),
    provider: json.text('provider'),
    expiresAt: (json.integer('expires_at') ?? 0) == 0
        ? null
        : json.epoch('expires_at'),
  );

  final String id;
  final String? name;
  final String? email;
  final String? provider;

  /// Null for an access key, which does not expire.
  final DateTime? expiresAt;
}
