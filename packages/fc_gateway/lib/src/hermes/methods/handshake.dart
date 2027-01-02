import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../encode/names.dart';
import '../encode/skin.dart';
import '../wire/hermes_client.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'session_create.dart';

/// What a client says first: who it is, what it can do, and what it missed.
void addHandshakeMethods(MethodTable table) {
  table
    ..add(
      'client.hello',
      optional: {
        'capabilities': Param.any,
        'watermarks': Param.any,
        'session_epochs': Param.any,
        'session_profiles': Param.any,
        'replay_budget_bytes': Param.any,
        'replay_epoch': Param.any,
      },
      handler: _hello,
    )
    ..add(
      'client.capabilities',
      family: MethodFamily.shared,
      optional: _capabilityParams.optional,
      handler: (call) {
        _declare(call, call.params);
        return _capabilities;
      },
    )
    ..add(
      'client.activity',
      family: MethodFamily.shared,
      optional: {
        'sessions': Param.any,
        'idle_seconds': Param.any,
        'basis': Param.any,
        'can_alert': Param.any,
        'away': Param.any,
      },
      handler: _activity,
    )
    ..add('runtime.describe', handler: _describe)
    ..add(
      'ping',
      family: MethodFamily.shared,
      handler: (_) => const {'pong': true},
    )
    ..add(
      'gateway.capabilities',
      family: MethodFamily.shared,
      handler: (_) => const {
        'per_session_exclusive_submit': true,
        'resumed_handshake': true,
      },
    );
}

const ParamList _capabilityParams = ParamList(
  optional: {
    'server_requests': Param.flag,
    'desktop_local': Param.flag,
    'client': Param.any,
    'device': Param.any,
    'control_refusal_generation': Param.flag,
  },
);

/// What this gateway asks of clients, and which of their offers it uses.
///
/// Reports of what the user looks at change nothing on the phone, so clients
/// are told not to send them.
const JsonMap _capabilities = {
  'server_requests': ['clarify'],
  'declines_not_shown': true,
  'canonical_clarify_batch': true,
  'client_activity': false,
  'client_activity_connection': false,
  'project_sessions_paging': false,
  'device_bridge': false,
  'device_bridge_hardware': false,
  'device_bridge_profiles': false,
  'device_bridge_connections': false,
  'device_bridge_allowlist': false,
  'control_refusal_generation': true,
};

/// Remembers what a client declares. Returns nothing; refuses before anything
/// took effect.
void _declare(HermesCall call, JsonMap declared) {
  final raw = declared['client'];
  final problem = raw == null ? null : clientProblem(raw);
  if (problem != null) throw _clientRefusal('client $problem');
  if (declared['device'] case final Object device when !_isDevice(device)) {
    throw _clientRefusal('client device is malformed (1 problem(s))');
  }
  call.client.declare(
    label: raw == null ? null : _labelOf(asJsonMap(raw)!),
    takesRequests: declared.boolean('server_requests'),
    isLocalDesktop: declared.boolean('desktop_local'),
    readsTurnsOfRefusals: declared.boolean('control_refusal_generation'),
  );
}

/// A computer that offers itself to the agent. The phone does not use it, which
/// `device_bridge` says.
bool _isDevice(Object device) =>
    asJsonMap(device)?.containsKey('device_id') ?? false;

RpcError _clientRefusal(String message) => RpcError(
  HermesCode.refused,
  message,
  data: {'reason': 'invalid_params', 'detail': message},
);

final RegExp _clientName = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
final RegExp _clientVersion = RegExp(r'^[\x21-\x7e]{1,64}$');
const Set<String> _clientKinds = {'desktop', 'webapp', 'tui', 'cli', 'mobile'};

/// Why [raw] is not the name of a client. Null when it is one.
String? clientProblem(Object raw) {
  final client = asJsonMap(raw);
  if (client == null ||
      client.keys.any((key) => !{'name', 'version', 'kind'}.contains(key))) {
    return 'must be an object with a name and an optional version and kind';
  }
  final name = client['name'];
  if (name is! String || !_clientName.hasMatch(name)) {
    return 'name must be 1-64 characters of a-z, 0-9, ".", "_" or "-", '
        'starting with a letter or digit';
  }
  final version = client['version'];
  if (version != null &&
      (version is! String || !_clientVersion.hasMatch(version))) {
    return 'version must be 1-64 printable ASCII characters without spaces';
  }
  final kind = client['kind'];
  if (kind != null && (kind is! String || kind.isEmpty || kind.length > 32)) {
    return 'kind must be a string of 1-32 characters';
  }
  return null;
}

ClientLabel _labelOf(JsonMap client) {
  final kind = client.str('kind');
  return ClientLabel(
    name: client.str('name')!,
    version: client.str('version'),
    kind: _clientKinds.contains(kind) ? kind : null,
  );
}

const int _maxHelloSessions = 256;

JsonMap _hello(HermesCall call) {
  final capabilities = call.params['capabilities'];
  if (capabilities != null && asJsonMap(capabilities) == null) {
    throw invalidParams(field: 'capabilities');
  }
  final watermarks = _mapOf(call, 'watermarks');
  final epochs = _mapOf(call, 'session_epochs');
  final profiles = _mapOf(call, 'session_profiles');
  final wanted = call.params['replay_budget_bytes'];
  if (wanted != null && (wanted is! int || wanted < 0)) {
    throw invalidParams(field: 'replay_budget_bytes');
  }
  try {
    _declare(
      call,
      _capabilityParams.check(
        'client.capabilities',
        MethodFamily.shared,
        asJsonMap(capabilities) ?? const {},
      ),
    );
  } on RpcError catch (refused) {
    if (refused.code != HermesCode.refused) rethrow;
    throw invalidParams(
      field: 'capabilities.client',
      detail: refused.message.replaceFirst('client ', ''),
    );
  }

  var budget = wanted as int?;
  final replay = <JsonMap>[];
  final requests = <String, Object?>{};
  final forgotten = <String>[];
  for (final MapEntry(key: sessionId, value: seen) in watermarks.entries) {
    final profile = profiles[sessionId];
    if (seen is! int || seen < 0 || (profile != null && profile is! String)) {
      replay.add(_nothingFor(sessionId, 'invalid_params'));
      continue;
    }
    if (profile is String &&
        profile.isNotEmpty &&
        agentNamed(call.runtime, profile) == null) {
      replay.add(_nothingFor(sessionId, 'profile_mismatch'));
      continue;
    }
    if (call.runtime.sessions.find(sessionId) == null) {
      replay.add(_nothingFor(sessionId, 'not_found'));
      continue;
    }
    final epoch = epochs[sessionId];
    final window = call.client.sessions.since(
      sessionId,
      seen,
      epoch: epoch is String && epoch.isNotEmpty ? epoch : null,
      maxBytes: budget,
    );
    for (final request in window.objects('open_requests')) {
      requests.putIfAbsent('${request['id']}', () => request);
    }
    // Somebody else may have opened the session since a restart. Its events are
    // kept again then, and still not those that this client missed.
    final isOther =
        epoch is String && epoch.isNotEmpty && window['replay_epoch'] != epoch;
    if (isOther || !call.client.sessions.isKept(sessionId)) {
      forgotten.add(sessionId);
    }
    final events = window.list('events');
    if (budget != null && events.isNotEmpty) {
      final spent = utf8.encode(jsonEncode(events)).length;
      budget = spent > budget ? 0 : budget - spent;
    }
    replay.add({
      'session_id': sessionId,
      ...window,
      'open_requests': null,
      'error': null,
    });
  }
  call.afterAnswer(() => forgotten.forEach(call.client.sessions.reclaimed));
  return {
    'capabilities_result': _capabilities,
    'skin_etag': skinEtag,
    'per_session_replay': replay,
    'open_requests': requests.values.toList(),
  };
}

JsonMap _mapOf(HermesCall call, String name) {
  final value = call.params[name];
  if (value == null) return const {};
  final map = asJsonMap(value);
  if (map == null || map.length > _maxHelloSessions) {
    throw invalidParams(field: name);
  }
  return map;
}

JsonMap _nothingFor(String sessionId, String error) => {
  'session_id': sessionId,
  'events': const <Object?>[],
  'latest_seq': 0,
  'last_sequence': 0,
  'epoch': '',
  'replay_epoch': '',
  'truncated': false,
  'snapshot_required': false,
  'count': 0,
  'open_requests': null,
  'error': error,
};

const int _maxActivitySessions = 16;
const int _maxSessionId = 256;

/// Checked like everywhere, then forgotten: see [_capabilities].
JsonMap _activity(HermesCall call) {
  final problem = _activityProblem(call.params);
  if (problem != null) throw _clientRefusal(problem);
  return const {};
}

String? _activityProblem(JsonMap report) {
  final sessions = report['sessions'];
  if (sessions is! List<Object?> ||
      sessions.length > _maxActivitySessions ||
      !sessions.every(
        (id) => id is String && id.isNotEmpty && id.length <= _maxSessionId,
      )) {
    return 'sessions must be a list of at most $_maxActivitySessions session '
        'ids of at most $_maxSessionId characters';
  }
  final idle = report['idle_seconds'];
  if (idle is! num || !idle.isFinite || idle < 0) {
    return 'idle_seconds must be a number >= 0';
  }
  if (!const {'system', 'page'}.contains(report['basis'])) {
    return 'basis must be "system" or "page"';
  }
  if (report['can_alert'] is! bool?) {
    return 'can_alert must be a boolean or null';
  }
  if (report['away'] is! bool?) return 'away must be a boolean';
  return null;
}

/// The parts of the protocol that are complete here. Editor sessions, plugins
/// and the model picker of terminals are not.
const List<String> _abilities = [
  'durable-admission-v1',
  'event-replay-v1',
  'local-cli-create-v1',
  'clarify-batch-v1',
  'session-client-v1',
  'session-transcript-v1',
  'session-list-picker-v1',
  'session-list-cursor-v1',
  'client-identity-v1',
];

JsonMap _describe(HermesCall call) {
  // A client that asks this knows that prompts list their files.
  call.client.declare(namesFiles: true);
  final identity = call.runtime.identity;
  return {
    'instance_id': identity.instanceId,
    'profile_id': call.agent.id,
    'authority_epoch': identity.authorityEpoch,
    'capabilities': _abilities,
    'session_create': {
      'sources': createSources.toList()..sort(),
      'parameters': createParameters.toList()..sort(),
    },
    'skin': skin,
  };
}
