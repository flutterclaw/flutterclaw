import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_call.dart';
import 'api_routes.dart';
import 'capabilities.dart';
import 'turn_desk.dart';

/// The endpoints a client asks before it says anything: who this is, whether it
/// is well, and what it can do.
final class DiscoveryRoutes {
  DiscoveryRoutes(this._runtime, this._desk, this._clock);

  final ClawRuntime _runtime;
  final TurnDesk _desk;
  final Clock _clock;

  void register(ApiRoutes routes) {
    for (final path in const ['/health', '/v1/health']) {
      routes.get(path, _health, isPublic: true);
    }
    routes
      ..get('/health/detailed', _detailed)
      ..get('/v1/models', _models)
      ..get('/v1/capabilities', _capabilities)
      ..get('/api/model/options', _modelOptions)
      ..get('/v1/skills', _skills)
      ..get('/v1/toolsets', _toolsets);
  }

  String get _version => _runtime.identity.version;

  /// Clients recognize a Hermes by the platform name, so it is the one they
  /// look for; `runtime` says what is really running.
  JsonMap get _identity => {
    'status': 'ok',
    'platform': 'hermes-agent',
    'version': _version,
    'runtime': 'flutterclaw',
  };

  HttpReply _health(ApiCall call) => HttpReply.json(_identity);

  HttpReply _detailed(ApiCall call) {
    final isRunning = _runtime.phase == RuntimePhase.ready;
    final hasModel = _runtime.models.modelOf(call.agent) != null;
    const ok = {'status': 'ok'};
    final status = isRunning && hasModel ? 'ok' : 'degraded';
    final active = _runtime.sessions.active.length;
    return HttpReply.json({
      ..._identity,
      'status': status,
      'readiness': {
        'status': status,
        'checks': {
          'state_db': ok,
          'session_store': ok,
          'config': ok,
          'model': {'status': hasModel ? 'ok' : 'degraded'},
          'gateway': {
            'status': isRunning ? 'ok' : 'degraded',
            'state': isRunning ? 'running' : 'draining',
            'connected_platforms': 1,
            'platforms': 1,
          },
          'background_queues': {
            'status': 'ok',
            'active_api_runs': _desk.active,
          },
        },
      },
      'gateway_state': isRunning ? 'running' : 'draining',
      'platforms': {
        'api_server': {'state': 'connected'},
      },
      'active_agents': active,
      'gateway_busy': active > 0,
      'gateway_drainable': true,
      'exit_reason': null,
      'updated_at': _clock.now().toUtc().toIso8601String(),
      'pid': pid,
    });
  }

  HttpReply _models(ApiCall call) => HttpReply.json({
    'object': 'list',
    'data': [
      {
        'id': call.agent.name,
        'object': 'model',
        'created': _clock.now().millisecondsSinceEpoch ~/ 1000,
        'owned_by': 'hermes',
        'permission': const <Object?>[],
        'root': call.agent.name,
        'parent': null,
      },
    ],
  });

  HttpReply _capabilities(ApiCall call) => HttpReply.json(
    capabilities(model: call.agent.name, canApprove: call.by.canApprove),
  );

  Future<HttpReply> _modelOptions(ApiCall call) async {
    final current = _runtime.models.modelOf(call.agent);
    final providers = <JsonMap>[];
    for (final provider in _runtime.models.providers) {
      final models = provider.isConfigured
          ? await _modelsOf(provider.id)
          : const <ModelInfo>[];
      providers.add({
        'slug': provider.id,
        'name': provider.name,
        'is_current': current?.provider == provider.id,
        'is_user_defined': provider.isCustom,
        'models': [for (final model in models) model.ref.model],
        'total_models': models.length,
        'source': provider.isCustom ? 'user-config' : 'canonical',
        'authenticated': provider.isConfigured,
        'auth_type': _authType(provider.auth),
        'key_env': '',
        'warning': provider.isConfigured
            ? ''
            : _runtime.say('Connect this AI provider in the app'),
        'capabilities': {
          for (final model in models)
            model.ref.model: {
              'fast': false,
              'reasoning': model.efforts.isNotEmpty,
            },
        },
        'featured_models': const <Object?>[],
        'aliases': const <Object?>[],
      });
    }
    return HttpReply.json({
      'providers': providers,
      'model': current?.model ?? '',
      'provider': current?.provider ?? '',
    });
  }

  /// A provider whose list cannot be had is shown without models.
  Future<List<ModelInfo>> _modelsOf(String providerId) async {
    try {
      return await _runtime.models.modelsOf(providerId);
    } on LlmException {
      return const [];
    } on RuntimeRefusal {
      return const [];
    }
  }

  static String _authType(Set<ProviderAuth> auth) => switch (auth) {
    _ when auth.contains(ProviderAuth.apiKey) => 'api_key',
    _ when auth.contains(ProviderAuth.deviceCode) => 'oauth_device_code',
    _ when auth.contains(ProviderAuth.browser) => 'oauth_external',
    _ => 'none',
  };

  HttpReply _skills(ApiCall call) => HttpReply.json({
    'object': 'list',
    'data': [
      for (final skill in _runtime.skills.installed(call.agent.id))
        if (skill.isEnabled && skill.unavailableReason == null)
          {
            'name': skill.name,
            'description': skill.description,
            'category': skill.category,
          },
    ],
  });

  HttpReply _toolsets(ApiCall call) {
    final tools = _runtime.tools.toolsOf(call.agent.id, by: call.by);
    return HttpReply.json({
      'object': 'list',
      'platform': 'api_server',
      'data': [
        for (final toolset in _runtime.tools.toolsets)
          if (tools.any((tool) => tool.descriptor.toolset == toolset.id))
            _toolset(toolset, [
              for (final tool in tools)
                if (tool.descriptor.toolset == toolset.id) tool,
            ]),
      ],
    });
  }

  static JsonMap _toolset(Toolset toolset, List<ToolView> tools) {
    final names = [for (final tool in tools) tool.descriptor.name]..sort();
    return {
      'name': toolset.id,
      'label': toolset.id.isEmpty
          ? toolset.id
          : '${toolset.id[0].toUpperCase()}${toolset.id.substring(1)}',
      'description': toolset.description,
      'enabled': tools.any((tool) => tool.isEnabled),
      'configured': tools.any((tool) => tool.isAvailable),
      'tools': names,
    };
  }
}
