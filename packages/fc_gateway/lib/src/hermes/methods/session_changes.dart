import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../rest/views/workspace_paths.dart';
import '../wire/refusals.dart';

/// Operations that must say which state of the conversation they are based on.
const Set<String> _needsGeneration = {
  'model',
  'reasoning',
  'workspace',
  'branch',
  'rewind',
  'compress',
  'reset',
  'delete',
};

/// Operations of the protocol for things the phone does not have.
const Set<String> _unsupported = {'import', 'editor_mcp', 'edit_policy'};

/// The change that [operation] with [payload] asks for. Every payload is
/// checked completely, because a client that sends more than is understood
/// expects something to happen.
SessionChange parseChange(
  ClawRuntime runtime,
  SessionRecord session,
  String operation,
  JsonMap payload, {
  required bool hasGeneration,
}) {
  if (_unsupported.contains(operation)) {
    throw refusal('unsupported_control', field: 'operation');
  }
  if (_needsGeneration.contains(operation) && !hasGeneration) {
    throw invalidParams(field: 'expected_generation');
  }
  final fields = _Payload(payload);
  return switch (operation) {
    'rename' => ChangeListing(title: (fields..allow({'title'})).text('title')),
    'archive' => ChangeListing(
      isArchived: (fields..allow({'archived'})).flag('archived'),
    ),
    'sidebar' => _listing(fields),
    'model' => _model(runtime, session, fields),
    'reasoning' => ChangeEffort(_effort(fields)),
    'workspace' => _workspace(fields),
    'branch' => _branch(fields),
    'rewind' => _rewind(fields),
    'compress' => _compress(fields),
    'reset' => _reset(fields),
    'delete' => DeleteSession(
      keepPinned: (fields..allow({'keep_pinned'})).optFlag('keep_pinned'),
    ),
    _ => throw invalidParams(field: 'operation'),
  };
}

ChangeListing _listing(_Payload fields) {
  fields.allow({
    'title',
    'archived',
    'hidden',
    'pinned',
    'unread',
    'project_membership',
  });
  if (fields.isEmpty) throw invalidParams();
  bool? flag(String name) => fields.has(name) ? fields.flag(name) : null;
  return ChangeListing(
    title: fields.has('title') ? fields.text('title') : null,
    isArchived: flag('archived'),
    isHidden: flag('hidden'),
    isPinned: flag('pinned'),
    isUnread: flag('unread'),
    detachProject:
        fields.has('project_membership') &&
        _leavesProject(fields.map('project_membership')),
  );
}

/// There are no projects on the phone: a session can only be outside of them.
bool _leavesProject(JsonMap membership) => switch (membership['state']) {
  'detached' || 'auto' when membership.length == 1 => true,
  'assigned' => throw refusal('invalid_project', field: 'project_id'),
  _ => throw invalidParams(),
};

ChangeModel _model(
  ClawRuntime runtime,
  SessionRecord session,
  _Payload fields,
) {
  fields.allow({'model', 'provider', 'confirm', 'reasoning'});
  final name = fields.text('model');
  final provider = fields.has('provider') ? fields.text('provider') : null;
  if (name.trim().isEmpty || provider == '') throw invalidParams();
  final agent = runtime.agents.find(session.agentId);
  final model = modelNamed(
    runtime,
    name,
    provider: provider == 'auto' ? null : provider,
    near:
        session.model ?? (agent == null ? null : runtime.models.modelOf(agent)),
  );
  if (model == null) {
    throw invalidParams(
      field: 'payload.model',
      detail: 'no provider has the model $name',
    );
  }
  final effort = fields.has('reasoning') ? fields.text('reasoning') : null;
  return ChangeModel(
    model,
    effort: effort == null ? null : _knownEffort(effort, 'payload.reasoning'),
  );
}

ReasoningEffort _knownEffort(String name, String field) =>
    effortNamed(name) ??
    (throw invalidParams(
      field: field,
      detail: "not a known effort level: '$name'",
    ));

/// Null gives the choice back to the agent.
ReasoningEffort? _effort(_Payload fields) {
  fields.allow({'effort'});
  if (!fields.has('effort')) throw invalidParams();
  if (fields.isNull('effort')) return null;
  return _knownEffort(fields.text('effort'), 'payload.effort');
}

ChangeWorkspace _workspace(_Payload fields) {
  fields.allow({'cwd'});
  final folder = VirtualWorkspace.relative(fields.text('cwd'));
  if (folder == null) throw invalidParams(field: 'payload.cwd');
  return ChangeWorkspace(folder.isEmpty ? '.' : folder);
}

BranchSession _branch(_Payload fields) {
  fields.allow({'title', 'through_message_id', 'mcp_servers'});
  if (fields.has('mcp_servers') && !fields.isNull('mcp_servers')) {
    throw refusal('unsupported_control', field: 'payload.mcp_servers');
  }
  return BranchSession(
    title: fields.has('title') && !fields.isNull('title')
        ? fields.text('title')
        : null,
    throughMessageId:
        fields.has('through_message_id') && !fields.isNull('through_message_id')
        ? fields.id('through_message_id')
        : null,
  );
}

RewindSession _rewind(_Payload fields) {
  fields.allow({'target_message_id', 'preserve_compaction_handoff'});
  return RewindSession(fields.id('target_message_id'));
}

CompactSession _compress(_Payload fields) {
  fields.allow({'focus', 'preview', 'partial', 'keep_last'});
  // What was typed after `/compress` comes in one piece, options and all.
  if (fields.length == 1 && fields.has('focus') && !fields.isNull('focus')) {
    return _typedCompress(fields.text('focus'));
  }
  // The runtime always keeps the latest messages and chooses how many.
  if (fields.optFlag('partial') ||
      (fields.has('keep_last') && !fields.isNull('keep_last'))) {
    throw refusal('unsupported_control', field: 'payload.partial');
  }
  return CompactSession(
    focus: fields.has('focus') && !fields.isNull('focus')
        ? fields.text('focus')
        : null,
    previewOnly: fields.optFlag('preview'),
  );
}

CompactSession _typedCompress(String typed) {
  final words = typed.split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
  final options = {for (final word in words) word.toLowerCase()};
  if (options.contains('--aggressive')) {
    throw refusal('unsupported_compress_options');
  }
  final focus = [
    for (final word in words)
      if (!_previewOptions.contains(word.toLowerCase())) word,
  ].join(' ');
  if (_upToHere.hasMatch(focus)) {
    throw refusal('unsupported_control', field: 'payload.partial');
  }
  return CompactSession(
    focus: focus.isEmpty ? null : focus,
    previewOnly: options.any(_previewOptions.contains),
  );
}

const Set<String> _previewOptions = {'--preview', '--dry-run', '--dryrun'};

/// The forms that name how many of the latest messages stay.
final RegExp _upToHere = RegExp(
  r'^(?:(?:up to )?here(?: |$)|--keep[ =]|-k )',
  caseSensitive: false,
);

ResetSession _reset(_Payload fields) {
  fields.allow(const {});
  return const ResetSession();
}

final class _Payload {
  _Payload(this._values);

  final JsonMap _values;

  bool get isEmpty => _values.isEmpty;
  int get length => _values.length;

  void allow(Set<String> names) {
    if (_values.keys.any((key) => !names.contains(key))) throw invalidParams();
  }

  bool has(String name) => _values.containsKey(name);

  bool isNull(String name) => _values[name] == null;

  T _read<T extends Object>(String name) => switch (_values[name]) {
    final T value => value,
    _ => throw invalidParams(),
  };

  String text(String name) => _read<String>(name);

  bool flag(String name) => _read<bool>(name);

  bool optFlag(String name) => !isNull(name) && flag(name);

  JsonMap map(String name) =>
      asJsonMap(_values[name]) ?? (throw invalidParams());

  int id(String name) {
    final value = _read<int>(name);
    return value > 0 ? value : throw invalidParams();
  }
}
