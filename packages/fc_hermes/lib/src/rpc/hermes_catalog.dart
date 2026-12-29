import 'package:fc_core/fc_core.dart';

import '../connection/hermes_connection.dart';
import '../wire/values/capability.dart';
import '../wire/values/command.dart';
import '../wire/values/model.dart';
import '../wire/values/profile.dart';

/// What a server has: profiles, models, commands, tools, skills, settings.
final class HermesCatalog {
  HermesCatalog(this._connection);

  final HermesConnection _connection;

  Future<List<HermesProfile>> profiles() async {
    final answer = await _connection.call(
      'profiles.list',
      // Without this the server leaves out the latest chat of each profile.
      params: {'include_sessions': true},
    );
    return [
      for (final item in answer.objects('profiles'))
        if (item.text('name') != null) HermesProfile.fromJson(item),
    ];
  }

  Future<HermesModelOptions> models({
    String? profile,
    String? sessionId,
    bool refresh = false,
  }) async => HermesModelOptions.fromJson(
    await _connection.call(
      'model.options',
      params: {
        'profile': ?profile,
        'session_id': ?_wireId(sessionId),
        if (refresh) 'refresh': true,
      },
    ),
  );

  Future<HermesCommandCatalog> commands({
    String? profile,
    String? sessionId,
  }) async => HermesCommandCatalog.fromJson(
    await _connection.call(
      'commands.catalog',
      params: {'profile': ?profile, 'session_id': ?_wireId(sessionId)},
    ),
  );

  /// Runs a slash command, such as `/status`, in an open session.
  ///
  /// Commands of the client itself and unknown ones fail with the reason
  /// `unsupported_command`.
  Future<HermesCommandResult> runCommand(
    String sessionId,
    String command,
  ) async => HermesCommandResult.fromJson(
    await _connection.callSession(
      'slash.exec',
      sessionId,
      build: (_) => {'command': command},
      // One that installs something takes minutes.
      timeout: const Duration(minutes: 15),
    ),
  );

  /// Suggestions for a command that is being typed.
  Future<HermesCompletions> completeCommand(
    String text, {
    String? sessionId,
  }) async => HermesCompletions.fromJson(
    await _connection.call(
      'complete.slash',
      params: {'text': text, 'session_id': ?_wireId(sessionId)},
    ),
    typed: text,
  );

  /// Suggestions for a file that is being mentioned.
  Future<HermesCompletions> completePath(
    String word, {
    String? workspace,
    String? sessionId,
  }) async => HermesCompletions.fromJson(
    await _connection.call(
      'complete.path',
      params: {
        'word': word,
        'cwd': ?workspace,
        'session_id': ?_wireId(sessionId),
      },
    ),
    typed: word,
  );

  /// The tool groups of the server or of one session.
  Future<List<HermesToolset>> toolsets({String? sessionId}) async {
    final answer = await _connection.call(
      'toolsets.list',
      params: {'session_id': ?_wireId(sessionId)},
    );
    return [
      for (final item in answer.objects('toolsets'))
        if (item.text('name') != null) HermesToolset.fromJson(item),
    ];
  }

  /// Switches tool groups on or off. Returns the groups that are on.
  Future<List<String>> setToolsets(
    List<String> names, {
    required bool isEnabled,
    String? sessionId,
    String? profile,
  }) async {
    final answer = await _connection.call(
      'tools.configure',
      params: {
        'action': isEnabled ? 'enable' : 'disable',
        'names': names,
        'session_id': ?_wireId(sessionId),
        'profile': ?profile,
      },
    );
    return answer.strings('enabled_toolsets');
  }

  /// The names of the usable skills by category. The REST list has details.
  Future<Map<String, List<String>>> skillNames({String? profile}) async {
    final answer = await _connection.call(
      'skills.manage',
      params: {'action': 'list', 'profile': ?profile},
    );
    final skills = answer.object('skills') ?? const {};
    return {
      for (final e in skills.entries)
        e.key: [
          if (e.value case final List<Object?> names)
            for (final name in names)
              if (name is String) name,
        ],
    };
  }

  Future<List<HermesMcpServer>> mcpServers({String? profile}) async {
    final answer = await _connection.call(
      'mcp.servers.status',
      params: {'profile': ?profile},
    );
    return [
      for (final item in answer.objects('servers'))
        if (item.text('name') != null) HermesMcpServer.fromJson(item),
    ];
  }

  /// Reads one setting, of a session if [sessionId] is given.
  Future<HermesConfigValue> getConfig(
    String key, {
    String? sessionId,
    String? profile,
  }) async => HermesConfigValue.fromJson(
    await _connection.call(
      'config.get',
      params: {
        'key': key,
        'session_id': ?_wireId(sessionId),
        'profile': ?profile,
      },
    ),
    key: key,
  );

  Future<HermesConfigValue> setConfig(
    String key,
    Object value, {
    String? sessionId,
    String? profile,
  }) async => HermesConfigValue.fromJson(
    await _connection.call(
      'config.set',
      params: {
        'key': key,
        'value': value,
        'session_id': ?_wireId(sessionId),
        'profile': ?profile,
      },
    ),
    key: key,
  );

  Future<HermesUsageBars> usageBars({String? profile}) async =>
      HermesUsageBars.fromJson(
        await _connection.call('usage.bars', params: {'profile': ?profile}),
      );

  /// Whether the server has a model provider to work with.
  Future<bool> isProviderConfigured({String? profile}) async {
    final answer = await _connection.call(
      'setup.status',
      params: {'profile': ?profile},
    );
    return answer.flag('provider_configured');
  }

  String? _wireId(String? sessionId) =>
      sessionId == null ? null : _connection.wireIdOf(sessionId);
}
