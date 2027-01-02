import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/names.dart';
import '../rest/views/profile_view.dart';
import '../rest/views/toolset_view.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import 'misc_common.dart';
import 'profiles.dart';
import 'profiles_meta.dart';

/// `profiles.configure` and `profiles.create`.
void addProfileEditMethods(MethodTable table) {
  table
    ..add(
      'profiles.configure',
      family: MethodFamily.shared,
      optional: {
        'name': Param.text,
        'ui_meta': Param.object,
        'ui_meta_expected_revisions': Param.object,
        'soul': Param.text,
        'description': Param.text,
        'model': Param.text,
        'provider': Param.text,
        'confirm_expensive_model': Param.any,
        'disabled_skills': Param.list,
        'enabled_toolsets': Param.list,
        'offered_toolsets': Param.list,
        'enabled_mcp_servers': Param.list,
      },
      needsAdmin: true,
      handler: _configure,
    )
    ..add(
      'profiles.create',
      family: MethodFamily.shared,
      optional: {
        'name': Param.text,
        'description': Param.text,
        'clone_from': Param.text,
        'clone_all': Param.any,
        'clone_channels': Param.any,
        'clone_config': Param.any,
        'no_skills': Param.any,
        'no_alias': Param.any,
        'soul': Param.text,
        'model': Param.text,
        'provider': Param.text,
        'share_auth': Param.any,
        'mirror_credentials': Param.any,
        'sync_imports': Param.any,
        'report': Param.any,
      },
      needsAdmin: true,
      handler: _create,
    );
}

/// Each section stands on its own; `applied` says what was done.
Future<JsonMap> _configure(HermesCall call) async {
  final runtime = call.runtime;
  var agent = namedProfile(call);
  final skills = call.optTexts('disabled_skills');
  final toolsets = call.optTexts('enabled_toolsets');
  final offered = call.optTexts('offered_toolsets');
  final servers = call.optTexts('enabled_mcp_servers');
  final applied = <String, Object?>{};
  if (call.optObject('ui_meta') case final JsonMap changes) {
    applied.addAll(
      ProfileNotes(
        runtime,
        agent.id,
      ).merge(changes, call.optObject('ui_meta_expected_revisions')),
    );
  }
  if (call.optText('soul') case final String soul) {
    await runtime.agents.writeDocument(agent.id, AgentDocument.soul, soul);
    applied['soul'] = true;
  }
  if (call.optText('description') case final String description) {
    agent = await runtime.agents.save(
      agent.copyWith(description: description.trim()),
    );
    applied['description'] = true;
  }
  final (:ref, :error) = draftModel(
    runtime,
    call.optText('model'),
    call.optText('provider'),
  );
  // The client sends the model again with the yes.
  final question =
      ref == null ||
          ref == runtime.models.modelOf(agent) ||
          wordFlag(call.params['confirm_expensive_model']) == true
      ? null
      : consentFor(runtime.models.info(ref), runtime.say);
  if (ref != null && question == null) {
    agent = await runtime.agents.save(agent.copyWith(model: ref));
    applied['model'] = true;
  } else if (error != null) {
    applied['model'] = false;
  }
  if (skills != null) {
    applied['skills'] = await _enableSkills(runtime, agent, skills.toSet());
  }
  if (toolsets != null) {
    final known = {for (final set in toolsetsOf(runtime, agent)) set.id};
    agent = await runtime.agents.save(
      agent.copyWith(
        disabledToolsets: {
          // What this phone does not know, and what came after the list was
          // shown, keeps its state.
          ...agent.disabledToolsets.difference({
            ...offered?.toSet().intersection(known) ?? known,
            ...toolsets,
          }),
          ...known
              .intersection(offered?.toSet() ?? known)
              .difference(toolsets.toSet()),
        },
      ),
    );
    applied['toolsets'] = toolsets.every(known.contains);
  }
  if (servers != null) {
    applied['mcp_servers'] = await _chooseServers(
      runtime,
      agent,
      servers.toSet(),
    );
  }
  return {
    'ok': applied.entries.every((entry) => entry.value != false),
    'applied': applied,
    if (question != null) ...{
      'confirm_required': true,
      'confirm_message': question,
    },
  };
}

Future<bool> _enableSkills(
  ClawRuntime runtime,
  AgentProfile agent,
  Set<String> disabled,
) async {
  for (final skill in runtime.skills.installed(agent.id)) {
    final enabled = !disabled.contains(skill.name);
    if (skill.isEnabled != enabled) {
      await runtime.skills.setEnabled(agent.id, skill.name, enabled: enabled);
    }
  }
  return true;
}

/// A server is used by the agents listed on it, or by all.
Future<bool> _chooseServers(
  ClawRuntime runtime,
  AgentProfile agent,
  Set<String> wanted,
) async {
  final known = <String>{};
  for (final server in [...runtime.mcp.servers]) {
    known.add(server.name);
    final users =
        server.agentIds ?? {for (final other in runtime.agents.all) other.id};
    final isWanted = wanted.contains(server.name);
    if (users.contains(agent.id) == isWanted) continue;
    await runtime.mcp.save(
      server.copyWith(
        agentIds: () =>
            isWanted ? {...users, agent.id} : users.difference({agent.id}),
      ),
    );
  }
  return wanted.every(known.contains);
}

Future<JsonMap> _create(HermesCall call) async {
  final runtime = call.runtime;
  for (final key in const ['clone_all', 'clone_channels', 'no_skills']) {
    if (wordFlag(call.params[key]) ?? false) {
      throw RpcError(4062, '"$key" is not available on a phone.');
    }
  }
  final name = call.optText('name')?.trim().toLowerCase() ?? '';
  if (name.isEmpty) throw const RpcError(4061, 'name required');
  if (agentNamed(runtime, name) != null) {
    throw RpcError(4062, "Profile '$name' already exists.");
  }
  var source = call.optText('clone_from')?.trim() ?? '';
  if (source.isEmpty && (wordFlag(call.params['clone_config']) ?? false)) {
    source = rootProfile;
  }
  final origin = source.isEmpty
      ? null
      : agentNamed(runtime, source) ??
            (throw RpcError(4062, "Profile '$source' does not exist."));
  final soul = call.optText('soul')?.trim() ?? '';
  final (:ref, :error) = draftModel(
    runtime,
    call.optText('model'),
    call.optText('provider'),
  );
  final AgentProfile agent;
  try {
    agent = await runtime.agents.create(
      AgentDraft(
        id: name,
        name: name,
        description: call.optText('description')?.trim() ?? '',
        soul: soul.isEmpty ? null : call.optText('soul'),
        model: ref,
        copyFrom: origin?.id,
      ),
    );
  } on RuntimeRefusal catch (refused) {
    throw RpcError(4062, refused.detail ?? refused.reason.token);
  }
  return {
    'ok': true,
    'name': agent.id,
    'path': '',
    'soul_written': soul.isNotEmpty,
    'model_set': ref != null,
    // Provider accounts belong to the phone, so every agent has them.
    'mirrored': {'auth': 'shared'},
    'warnings': [?error],
  };
}
