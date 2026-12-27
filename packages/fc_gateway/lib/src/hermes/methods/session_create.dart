import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../rest/views/workspace_paths.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'handshake.dart';
import 'session_finder.dart';
import 'session_open.dart';

/// The kinds of client that may start a session.
const Set<String> createSources = {
  'acp',
  'cli',
  'gui',
  'oneshot',
  'tool',
  'tui',
};

/// The options of a new session that mean something on the phone. Terminals
/// read this list and tell the user which of their switches it cannot do.
const Set<String> createParameters = {
  'client',
  'client_env',
  'cwd',
  'cwd_explicit',
  'follow_profile_config',
  'max_turns',
  'model',
  'provider',
  'reasoning',
  'request_id',
  'row_cwd',
  'service_tier',
  'skills',
  'source',
  'title',
  'toolsets',
  'verbose',
};

/// Switches the phone does not have. Off is fine.
const Set<String> _unsupportedSwitches = {
  'ignore_rules',
  'yolo',
  'safe_mode',
  'ignore_user_config',
  'checkpoints',
  'pass_session_id',
};

/// Options that the phone does not have in any value.
const Set<String> _unsupportedOptions = {
  'base_url',
  'api_key',
  'editor',
  'run_budget',
};

void addSessionCreateMethod(MethodTable table) => table.add(
  'session.create',
  optional: {
    'request_id': Param.text,
    'source': Param.text,
    'cwd': Param.text,
    'row_cwd': Param.text,
    'project_id': Param.text,
    'model': Param.text,
    'provider': Param.text,
    'base_url': Param.text,
    'api_key': Param.text,
    'toolsets': Param.list,
    'reasoning': Param.text,
    'max_turns': Param.any,
    'ignore_rules': Param.flag,
    'yolo': Param.flag,
    'safe_mode': Param.flag,
    'ignore_user_config': Param.flag,
    'skills': Param.list,
    'checkpoints': Param.flag,
    'accept_hooks': Param.flag,
    'pass_session_id': Param.flag,
    'editor': Param.object,
    'title': Param.text,
    'hidden': Param.any,
    'follow_profile_config': Param.flag,
    'service_tier': Param.text,
    'cwd_explicit': Param.flag,
    'run_budget': Param.number,
    'verbose': Param.flag,
    'client_env': Param.object,
    'client': Param.any,
    'cols': Param.whole,
  },
  handler: _create,
);

/// Creates a session and opens it. With a title it opens the session that has
/// it, if there is one.
Future<JsonMap> _create(HermesCall call) async {
  final title = call.has('title') ? _titleOf(call.text('title')) : null;
  if (call.params['hidden'] case final Object hidden when hidden is! bool) {
    throw invalidParams(field: 'hidden', detail: 'must be a boolean');
  }
  final source = switch (call.optText('source') ?? 'cli') {
    'desktop' || 'webui' => 'gui',
    final name => name,
  };
  if (!createSources.contains(source)) {
    throw invalidParams(field: 'source', detail: 'not a surface: $source');
  }
  _refuseUnsupported(call);
  if (call.params['client'] case final Object client) {
    if (clientProblem(client) case final problem?) {
      throw invalidParams(field: 'client', detail: problem);
    }
  }
  final model = await _modelOf(call);
  final effort = _effortOf(call);
  final maxTurns = _maxTurnsOf(call.params['max_turns']);
  final workspace = await _workspaceOf(call);

  // From here to the end of the creation nothing may come in between, or two
  // clients that ask for the same title get two sessions.
  if (title != null) {
    final known = titledSession(call.runtime, call.agent, title);
    if (known != null) return openSession(call, known);
  }
  final created = await call.runtime.sessions.create(
    NewSession(
      requestId: call.optText('request_id') ?? newUuidHex(),
      agentId: call.agent.id,
      source: source,
      title: title,
      model: model,
      effort: effort,
      workspace: workspace,
      isHidden: call.flag('hidden'),
      maxTurns: maxTurns,
      toolsets: call.optTexts('toolsets'),
      skills: call.optTexts('skills') ?? const [],
    ),
    by: call.principal,
  );
  return openSession(call, call.runtime.sessions.resolve(created.id));
}

String _titleOf(String title) =>
    cleanTitle(title) ?? (throw invalidParams(field: 'title'));

void _refuseUnsupported(HermesCall call) {
  for (final name in _unsupportedSwitches) {
    if (call.flag(name)) throw refusal('unsupported_control', field: name);
  }
  for (final name in _unsupportedOptions) {
    if (call.has(name)) throw refusal('unsupported_control', field: name);
  }
  // There are no projects on the phone, so none has this id.
  if (call.has('project_id')) throw refusal('invalid_project');
  final tier = call.optText('service_tier');
  if (tier != null && !const {'', 'normal', 'default'}.contains(tier)) {
    throw refusal('unsupported_control', field: 'service_tier');
  }
}

Future<ModelRef?> _modelOf(HermesCall call) async {
  final provider = switch (call.optText('provider')?.trim()) {
    'auto' => null,
    final name => name,
  };
  final name = call.optText('model');
  if (name == null) {
    if (provider == null) return null;
    // The first model of the provider the user picked.
    final known = call.runtime.models.providers.any((p) => p.id == provider);
    if (!known) throw await _unknownModel(call, '', provider);
    final models = await call.runtime.models.modelsOf(provider);
    if (models.isEmpty) throw await _unknownModel(call, '', provider);
    return models.first.ref;
  }
  if (name.trim().isEmpty) {
    throw invalidParams(field: 'model', detail: 'must be a non-empty string');
  }
  return modelNamed(
        call.runtime,
        name,
        provider: provider,
        near: call.runtime.models.modelOf(call.agent),
      ) ??
      (throw await _unknownModel(call, name, provider));
}

Future<RpcError> _unknownModel(
  HermesCall call,
  String model,
  String? provider,
) async {
  final models = call.runtime.models;
  final wanted = model.toLowerCase();
  final near = <String>[
    for (final view in models.providers)
      for (final known in await models.modelsOf(view.id))
        if (known.ref.model.toLowerCase().contains(wanted)) '${known.ref}',
  ];
  return RpcError(
    RpcError.invalidParamsCode,
    'unknown model',
    data: {
      'model': model,
      'provider': provider ?? '',
      'suggestions': near.take(5).toList(),
    },
  );
}

ReasoningEffort? _effortOf(HermesCall call) {
  final name = call.optText('reasoning');
  if (name == null) return null;
  return effortNamed(name) ??
      (throw invalidParams(
        field: 'reasoning',
        detail: "not a known effort level: '$name'",
      ));
}

/// Null when there is no limit of its own.
int? _maxTurnsOf(Object? value) {
  final limit = switch (value) {
    null => null,
    final int number => number,
    'none' || 'unlimited' => 0,
    final String text =>
      int.tryParse(text) ??
          (throw invalidParams(
            field: 'max_turns',
            detail: "unreadable cap: '$text'",
          )),
    _ => throw invalidParams(field: 'max_turns'),
  };
  return limit == null || limit <= 0 ? null : limit;
}

/// The folder of the session, relative to the workspace of the agent.
///
/// A client on another machine names the folder it was started in. That one is
/// not on the phone, so the session gets the workspace of the agent instead,
/// which its answer says. Only a folder the user chose is refused.
Future<String?> _workspaceOf(HermesCall call) async {
  final wanted = call.optText('cwd');
  if (wanted == null || wanted.isEmpty) return null;
  final isChosen = call.flag('cwd_explicit');
  final folder = VirtualWorkspace.relative(wanted);
  final isHere =
      folder != null && (wanted.startsWith('/') || wanted.startsWith('~'));
  if (isHere) {
    if (folder.isEmpty) return null;
    try {
      await call.runtime.files.list(call.agent.id, folder);
      return folder;
    } on RuntimeRefusal {
      // Refused below.
    }
  } else if (!isChosen) {
    return null;
  }
  throw invalidParams(
    field: 'cwd',
    detail: 'must be an absolute path to an existing directory',
  );
}
