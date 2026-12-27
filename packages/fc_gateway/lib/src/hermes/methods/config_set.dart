import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'config.dart';
import 'config_preferences.dart';
import 'misc_common.dart';

/// `config.set`.
///
/// It only succeeds when the phone now behaves as asked. What Hermes can switch
/// and the phone cannot is refused as `unsupported_control`.
void addConfigSetMethod(MethodTable table) {
  table.add(
    'config.set',
    required: {'key': Param.text},
    optional: {
      'value': Param.any,
      'session_id': Param.text,
      'scope': Param.text,
      'confirm_expensive_model': Param.flag,
    },
    handler: _set,
  );
}

Never _unsupported() => throw refusal('unsupported_control');

Never _bad(String field) => throw invalidParams(fields: [field]);

Future<JsonMap> _set(HermesCall call) async {
  final key = call.text('key');
  // A model is changed with `session.mutate`, which is safe to repeat.
  if (key == 'model') throw refusal('use_session_mutation_model');
  final word = _word(call.params['value']);
  final session = call.has('session_id') ? call.session() : null;
  SessionRecord required() => session ?? _bad('session_id');
  return switch (key) {
    'reasoning' => _reasoning(call, required(), word),
    'yolo' => _yolo(call, word),
    'approvals.mode' || 'approval_mode' => _approvals(call, word),
    'busy' => _fixed(
      required(),
      key,
      word,
      current: busyMode,
      others: const {'interrupt', 'steer'},
    ),
    'verbose' => _fixed(
      required(),
      key,
      word,
      current: 'all',
      others: const {'off', 'new', 'verbose', 'cycle'},
    ),
    'show_reasoning' => _showReasoning(required(), word),
    'service_tier' || 'fast' => _fast(required(), key, word),
    'personality' => _personality(word),
    'daybreak' => _daybreak(call.params['value']),
    'voice.voice_chat_mode' => _unsupported(),
    _ => _preference(call, key, word),
  };
}

String _word(Object? value) => switch (value) {
  null => '',
  _ => '$value'.trim().toLowerCase(),
};

/// A choice the phone has made for good.
JsonMap _fixed(
  SessionRecord session,
  String key,
  String word, {
  required String current,
  required Set<String> others,
}) {
  if (word == current) {
    return {'key': key, 'value': current, 'scope': 'session'};
  }
  if (others.contains(word)) _unsupported();
  _bad('value');
}

JsonMap _showReasoning(SessionRecord session, String word) =>
    switch (wordFlag(word)) {
      true => {'key': 'show_reasoning', 'value': '1', 'scope': 'session'},
      false => _unsupported(),
      null => _bad('value'),
    };

JsonMap _fast(SessionRecord session, String key, String word) {
  if (word == 'normal' || word == 'status' && key == 'fast') {
    return {
      'key': key,
      'value': 'normal',
      if (key == 'service_tier') 'scope': 'session',
    };
  }
  // No model of the phone has a faster tier to switch to.
  throw refusal('fast_unavailable');
}

JsonMap _personality(String word) =>
    const {'', 'none', 'default', 'neutral'}.contains(word)
    ? {'key': 'personality', 'value': 'none', 'history_reset': false}
    : throw refusal('unknown_personality');

JsonMap _daybreak(Object? value) => switch (wordFlag(value)) {
  false => {'key': 'daybreak', 'value': false},
  true => _unsupported(),
  null => _bad('value'),
};

Future<JsonMap> _reasoning(
  HermesCall call,
  SessionRecord session,
  String word,
) async {
  if (const {'show', 'hide'}.contains(word)) _unsupported();
  final effort = word == 'reset' ? null : effortNamed(word) ?? _bad('value');
  final scope = call.optText('scope') ?? 'session';
  switch (scope) {
    case 'session':
      await call.runtime.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'config-${randomHex(12)}',
          expectedRevision: session.revision,
          change: ChangeEffort(effort),
        ),
        by: call.principal,
      );
    case 'global':
      call.requireAdmin();
      final agent =
          call.runtime.agents.find(session.agentId) ?? (throw notFound());
      await call.runtime.agents.save(agent.copyWith(effort: effort));
    default:
      _bad('scope');
  }
  return {
    'key': 'reasoning',
    'value': effort?.name ?? _agentEffort(call, session),
    'scope': scope,
  };
}

String _agentEffort(HermesCall call, SessionRecord session) =>
    (call.runtime.agents.find(session.agentId)?.effort ??
            ReasoningEffort.medium)
        .name;

Future<JsonMap> _saveApprovals(HermesCall call, ApprovalMode mode) async {
  call.requireAdmin();
  final agent = agentOfCall(call);
  if (agent.approvalMode != mode) {
    await call.runtime.agents.save(agent.copyWith(approvalMode: mode));
  }
  return {'key': 'approvals.mode', 'value': mode.name};
}

Future<JsonMap> _approvals(HermesCall call, String word) async {
  if (word.isEmpty) {
    return {
      'key': 'approvals.mode',
      'value': agentOfCall(call).approvalMode.name,
    };
  }
  final mode = ApprovalMode.values
      .where((mode) => mode.name == word)
      .firstOrNull;
  return _saveApprovals(call, mode ?? _bad('value'));
}

/// The phone has no switch for one chat; `scope: global` turns the approvals of
/// the agent off.
Future<JsonMap> _yolo(HermesCall call, String word) async {
  if (call.optText('scope') != 'global') _unsupported();
  final off = agentOfCall(call).approvalMode == ApprovalMode.off;
  final wanted = switch (word) {
    '' || 'toggle' => !off,
    _ => wordFlag(word) ?? _bad('value'),
  };
  await _saveApprovals(call, wanted ? ApprovalMode.off : ApprovalMode.manual);
  return {'key': 'yolo', 'value': wanted ? '1' : '0', 'scope': 'global'};
}

JsonMap _preference(HermesCall call, String key, String word) {
  final String? stored;
  final Object shown;
  if (ClientPreferences.toggles.contains(key)) {
    final on = wordFlag(word) ?? _bad('value');
    (stored, shown) = ('$on', on);
  } else if (key == 'theme' || key == 'indicator' || key == 'details_mode') {
    final allowed = switch (key) {
      'theme' => ClientPreferences.themes,
      'indicator' => ClientPreferences.indicators,
      _ => ClientPreferences.detailModes,
    };
    if (!allowed.contains(word)) _bad('value');
    (stored, shown) = (word, word);
  } else if (key.startsWith('details_mode.') &&
      ClientPreferences.detailSections.contains(key.split('.').last)) {
    if (word.isNotEmpty && !ClientPreferences.detailModes.contains(word)) {
      _bad('value');
    }
    (stored, shown) = (word.isEmpty ? null : word, word);
  } else if (key == 'skin') {
    final name = switch (call.params['value']) {
      final String text when text.trim().isNotEmpty && text.length <= 64 =>
        text.trim(),
      _ => _bad('value'),
    };
    (stored, shown) = (name, name);
  } else {
    _bad('key');
  }
  call.requireAdmin();
  ClientPreferences(call.runtime, agentOfCall(call).id).write(key, stored);
  return {'key': key, 'value': shown};
}
