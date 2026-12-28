import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';
import '../../methods/profiles_meta.dart';

/// An agent as the list of profiles of Hermes shows it. Its folder is not
/// shared.
JsonMap profileView(ClawRuntime runtime, AgentProfile agent) {
  final model = runtime.models.modelOf(agent);
  final notes = ProfileNotes(runtime, agent.id).read();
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
    // An agent made by a client has no name of its own at first. Clients then
    // show the title they noted for it.
    'display_name': agent.name == agent.id ? '' : agent.name,
    'bot_title': notes.values.object('hermes-bots')?.text('title') ?? '',
    // Hermes has no place for a face but this one, which is free for notes.
    'ui_meta': {
      if (agent.emoji.isNotEmpty) 'emoji': agent.emoji,
      ...notes.values,
    },
    'ui_meta_revisions': notes.revisions,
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
          error: runtime.say('This AI provider is not set up on the phone.'),
        )
      : (ref: ref, error: null);
}
