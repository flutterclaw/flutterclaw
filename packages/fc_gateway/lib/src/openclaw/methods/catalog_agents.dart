import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/params.dart';
import '../wire/session_keys.dart';
import 'method_table.dart';

/// Stands where the reference puts a folder of its host. Paths of the phone
/// stay on the phone.
const String _workspace = 'workspace';

/// The answer of `agents.list`.
///
/// With [withPlacement] it says that chats run here, on no rented machine. The
/// Control UI begins no chat before it knows.
JsonMap agentList(ClawRuntime runtime, {bool withPlacement = false}) => {
  'defaultId': runtime.agents.defaultAgent.id,
  'mainKey': SessionKeys.mainKey,
  'scope': 'per-sender',
  'agents': [for (final agent in runtime.agents.all) agentRow(runtime, agent)],
  if (withPlacement) 'sessionPlacement': const <String, Object?>{},
};

JsonMap agentRow(ClawRuntime runtime, AgentProfile agent) {
  final model = runtime.models.modelOf(agent);
  return {
    'id': agent.id,
    'name': agent.name,
    'identity': withoutNulls({
      'name': agent.name,
      'emoji': agent.emoji.isEmpty ? null : agent.emoji,
    }),
    if (model != null) 'model': {'primary': '$model'},
  };
}

/// The name and picture of an agent, as `agent.identity.get` gives them.
JsonMap agentIdentity(AgentProfile agent) => withoutNulls({
  'agentId': agent.id,
  'name': agent.name,
  'nameSource': 'agent',
  'avatar': agent.emoji.isNotEmpty
      ? agent.emoji
      : String.fromCharCodes(agent.name.runes.take(1)).toUpperCase(),
  'emoji': agent.emoji.isEmpty ? null : agent.emoji,
});

AgentProfile _agent(MethodCall call, String id) =>
    agentCalled(call.runtime, id) ??
    (throw OpenClawError.invalid('agent "$id" not found'));

AgentProfile _named(MethodCall call) =>
    _agent(call, call.params.requireStr('agentId'));

void _noWorkspace(Params params) {
  if (params.has('workspace')) {
    params.refuse('workspace', 'is chosen by the phone and cannot be set');
  }
}

ModelRef? _model(Params params) {
  final text = params.str('model', min: 1);
  return text == null
      ? null
      : ModelRef.tryParse(text) ??
            params.refuse('model', 'must have the form provider/model');
}

Future<Object?> _create(MethodCall call) async {
  final params = call.params;
  final name = params.requireStr('name').trim();
  _noWorkspace(params);
  if (params.flag('onboarding')) {
    params.refuse('onboarding', 'is not available on this gateway');
  }
  final wanted = params.str('agentId', min: 1);
  if (wanted != null && call.runtime.agents.find(wanted) != null) {
    throw OpenClawError.invalid('agent "$wanted" already exists');
  }
  final agent = await call.runtime.agents.create(
    AgentDraft(
      name: name,
      id: wanted,
      emoji: params.str('emoji')?.trim() ?? '',
      model: _model(params),
    ),
  );
  return withoutNulls({
    'ok': true,
    'agentId': agent.id,
    'name': agent.name,
    'workspace': _workspace,
    'model': agent.model?.toString(),
  });
}

Future<Object?> _update(MethodCall call) async {
  final params = call.params;
  final agent = _named(call);
  _noWorkspace(params);
  for (final key in const ['agentRuntime', 'avatar']) {
    if (params.str(key)?.isNotEmpty ?? false) {
      params.refuse(key, 'is not available on this gateway');
    }
  }
  var next = agent.copyWith(
    name: params.str('name', min: 1)?.trim(),
    emoji: params.str('emoji')?.trim(),
  );
  if (params.isNull('model')) {
    next = next.copyWith(model: null);
  } else if (_model(params) case final model?) {
    next = next.copyWith(model: model);
  }
  await call.runtime.agents.save(next);
  return {'ok': true, 'agentId': agent.id};
}

Future<Object?> _delete(MethodCall call) async {
  final agent = _named(call);
  if (call.params.boolean('deleteFiles') == false) {
    call.params.refuse(
      'deleteFiles',
      'must be true: the files of a deleted agent are removed',
    );
  }
  await call.runtime.agents.delete(agent.id);
  return {'ok': true, 'agentId': agent.id, 'removedBindings': 0};
}

AgentDocument _document(MethodCall call) {
  final name = call.params.requireStr('name').trim();
  for (final document in AgentDocument.values) {
    if (document.fileName == name) return document;
  }
  throw OpenClawError.invalid('unsupported file "$name"');
}

String _hash(String text) => sha256.convert(utf8.encode(text)).toString();

/// One document of an agent; [content] is empty when it was never written.
JsonMap agentFile(
  AgentDocument document,
  String content, {
  bool withContent = false,
}) => {
  'name': document.fileName,
  // Relative to the workspace, which has no path a client could use.
  'path': document.fileName,
  'missing': content.isEmpty,
  if (content.isEmpty) 'expectedAbsent': document != AgentDocument.instructions,
  if (content.isNotEmpty) 'size': utf8.encode(content).length,
  if (content.isNotEmpty && withContent) ...{
    'content': content,
    'hash': _hash(content),
  },
};

JsonMap _fileReply(AgentProfile agent, JsonMap file) => {
  'agentId': agent.id,
  'workspace': _workspace,
  'file': file,
};

/// Adds `agents.*` and `agent.identity.get`.
void registerAgents(MethodTable table) {
  table
    ..add(
      'agents.list',
      (call) => agentList(
        call.runtime,
        withPlacement: call.params.flag('includeSessionPlacement'),
      ),
      scope: Scope.read,
    )
    ..add('agents.create', _create, scope: Scope.admin)
    ..add('agents.update', _update, scope: Scope.admin)
    ..add('agents.delete', _delete, scope: Scope.admin)
    ..add('agent.identity.get', (call) {
      final params = call.params;
      final key = params.str('sessionKey')?.split(':');
      final id =
          params.str('agentId', min: 1) ??
          (key != null && key.length > 2 && key.first == 'agent'
              ? key[1]
              : call.runtime.agents.defaultAgent.id);
      return agentIdentity(_agent(call, id));
    }, scope: Scope.read)
    ..add('agents.files.list', (call) async {
      final agent = _named(call);
      return {
        'agentId': agent.id,
        'workspace': _workspace,
        'files': [
          for (final document in AgentDocument.values)
            agentFile(
              document,
              await call.runtime.agents.readDocument(agent.id, document),
            ),
        ],
      };
    }, scope: Scope.read)
    ..add('agents.files.get', (call) async {
      final agent = _named(call);
      final document = _document(call);
      final content = await call.runtime.agents.readDocument(
        agent.id,
        document,
      );
      return _fileReply(agent, agentFile(document, content, withContent: true));
    }, scope: Scope.read)
    ..add('agents.files.set', (call) async {
      final agent = _named(call);
      final document = _document(call);
      final content = call.params.requireStr('content', min: 0);
      final expected = call.params.str('expectedHash');
      if (expected != null) {
        final current = await call.runtime.agents.readDocument(
          agent.id,
          document,
        );
        if (_hash(current) != expected) {
          throw OpenClawError.invalid(
            'agent file "${document.fileName}" changed since it was read',
            details: {
              'type': 'agent_file_conflict',
              'name': document.fileName,
              'currentHash': _hash(current),
            },
          );
        }
      }
      await call.runtime.agents.writeDocument(agent.id, document, content);
      final written = await call.runtime.agents.readDocument(
        agent.id,
        document,
      );
      return {
        'ok': true,
        ..._fileReply(agent, agentFile(document, written, withContent: true)),
      };
    }, scope: Scope.admin);
}
