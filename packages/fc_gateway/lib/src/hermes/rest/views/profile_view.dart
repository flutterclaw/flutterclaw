import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';

/// An agent as the list of profiles of Hermes shows it. Its folder is not
/// shared.
JsonMap profileView(ClawRuntime runtime, AgentProfile agent) {
  final model = runtime.models.modelOf(agent);
  return {
    'name': agent.id,
    'path': '',
    'is_default': isRootProfile(runtime, agent.id),
    'model': model?.model,
    'provider': model?.provider,
    'has_env': false,
    'skill_count': runtime.skills.installed(agent.id).length,
    'gateway_running': true,
    'description': agent.description,
    'description_auto': false,
    'display_name': agent.name,
    'bot_title': '',
    'ui_meta': <String, Object?>{},
    'ui_meta_revisions': <String, Object?>{},
    'has_avatar': false,
    'distribution_name': null,
    'distribution_version': null,
    'distribution_source': null,
    'has_alias': false,
  };
}

/// All agents, the root profile first.
JsonMap profileList(ClawRuntime runtime) => {
  'profiles': [
    for (final isRoot in const [true, false])
      for (final agent in runtime.agents.all)
        if (isRootProfile(runtime, agent.id) == isRoot)
          profileView(runtime, agent),
  ],
  'unfinished_deletes': <Object?>[],
};

/// The model a new profile asks for, or why it keeps the default one.
({ModelRef? ref, String? error}) draftModel(
  ClawRuntime runtime,
  String? model,
  String? provider,
) {
  final name = model?.trim() ?? '';
  final slug = provider?.trim() ?? '';
  if (name.isEmpty) return (ref: null, error: null);
  final ref = modelNamed(runtime, name, provider: slug.isEmpty ? null : slug);
  return ref == null
      ? (
          ref: null,
          error: runtime.say('This provider is not set up on the phone.'),
        )
      : (ref: ref, error: null);
}
