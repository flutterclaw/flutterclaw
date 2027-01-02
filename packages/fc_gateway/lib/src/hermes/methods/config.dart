import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../encode/session_rows.dart';
import '../rest/views/workspace_paths.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'config_preferences.dart';
import 'misc_common.dart';

/// `config.get` and `config.show`.
void addConfigMethods(MethodTable table) {
  table
    ..add(
      'config.get',
      required: {'key': Param.text},
      optional: {'session_id': Param.text, 'cwd': Param.text},
      handler: _get,
    )
    ..add('config.show', family: MethodFamily.shared, handler: _show);
}

/// What a session does with input that arrives while it is answering: the
/// phone always queues it.
const String busyMode = 'queue';

/// Keys that only exist for a session.
const Set<String> _sessionKeys = {
  'busy',
  'verbose',
  'yolo',
  'show_reasoning',
  'service_tier',
  'voice',
};

Object _get(HermesCall call) {
  final key = call.text('key');
  if (call.has('cwd') && key != 'project') throw invalidParams(fields: ['cwd']);
  final session = call.has('session_id') ? call.session() : null;
  if (_sessionKeys.contains(key)) {
    if (session == null) throw invalidParams(fields: ['session_id']);
    return _ofSession(call, session, key);
  }
  final agent = agentOfCall(call);
  final preferences = ClientPreferences(call.runtime, agent.id);
  return switch (key) {
    'full' => {
      'config': {
        'display': preferences.display,
        'approvals': {'mode': agent.approvalMode.name},
        'voice': <String, Object?>{},
      },
    },
    'mtime' => _revisionTokens(call.runtime),
    'reasoning' => {
      'value': effortWord(call.runtime, agent, session),
      'display': 'show',
    },
    'fast' => {'value': 'normal'},
    'daybreak' => {'value': false},
    'skin' => {'value': preferences.read('skin') ?? 'default'},
    'theme' => {'value': preferences.read('theme') ?? 'auto'},
    'indicator' => {'value': preferences.read('indicator') ?? 'kaomoji'},
    'details_mode' => {
      'value': preferences.read('details_mode') ?? 'collapsed',
    },
    'approvals.mode' || 'approval_mode' => {'value': agent.approvalMode.name},
    'project' => {
      'cwd': session == null
          ? VirtualWorkspace.root
          : sessionFolder(session, agent),
      'branch': '',
    },
    'profile' => {'home': '', 'display': ''},
    _ => throw invalidParams(fields: ['key']),
  };
}

JsonMap _ofSession(HermesCall call, SessionRecord session, String key) {
  final agent = call.runtime.agents.find(session.agentId);
  return switch (key) {
    'busy' => {'key': key, 'value': busyMode, 'scope': 'session'},
    'verbose' => {'key': key, 'value': 'all', 'scope': 'session'},
    'show_reasoning' => {'key': key, 'value': '1', 'scope': 'session'},
    'yolo' => {
      'key': key,
      'value': agent?.approvalMode == ApprovalMode.off ? '1' : '0',
      'scope': 'session',
    },
    'service_tier' => {'value': 'normal', 'options': <String>[]},
    _ => {'value': 'off'},
  };
}

/// Clients poll these and reload when one changes.
JsonMap _revisionTokens(ClawRuntime runtime) {
  String digest(Object? value) => sha256
      .convert(utf8.encode(jsonEncode(value)))
      .toString()
      .substring(0, 12);
  return {
    'mtime': int.parse(
      digest(runtime.config.snapshot.values),
      radix: 16,
    ).toDouble(),
    'mcp_rev': digest([
      for (final server in runtime.mcp.servers)
        [
          server.name,
          '${server.url ?? server.program?.line}',
          server.isEnabled,
        ],
    ]),
  };
}

/// The settings that matter, as the rows of a table.
JsonMap _show(HermesCall call) {
  final agent = call.agent;
  final model = call.runtime.models.modelOf(agent);
  final provider = call.runtime.models.providers
      .where((view) => view.id == model?.provider)
      .firstOrNull;
  final disabled = [...agent.disabledToolsets]..sort();
  final say = call.runtime.say;
  final notSet = say('(not set)');
  return {
    'sections': [
      {
        'title': say('Model'),
        'rows': [
          [say('Model'), model?.model ?? notSet],
          [say('AI provider'), provider?.name ?? notSet],
          [
            say('API key'),
            provider?.isConfigured ?? false ? say('(set)') : notSet,
          ],
        ],
      },
      {
        'title': say('Agent'),
        'rows': [
          [say('Steps per answer'), '${agent.maxTurns}'],
          [say('Permissions'), agent.approvalMode.name],
          [
            say('Tools'),
            disabled.isEmpty
                ? say('all')
                : say('all but {names}', {'names': disabled.join(', ')}),
          ],
        ],
      },
      {
        'title': say('Environment'),
        'rows': [
          [say('Workspace'), VirtualWorkspace.root],
          [say('Version'), call.runtime.identity.version],
        ],
      },
    ],
  };
}
