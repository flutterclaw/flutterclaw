import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

/// `skills.manage` and `skills.reload`.
void addSkillMethods(MethodTable table) {
  table
    ..add(
      'skills.manage',
      family: MethodFamily.shared,
      optional: {
        'action': Param.text,
        'query': Param.text,
        'page': Param.whole,
        'page_size': Param.whole,
      },
      handler: _manage,
    )
    ..add(
      'skills.reload',
      family: MethodFamily.shared,
      optional: {'session_id': Param.text},
      handler: _reload,
    );
}

Future<JsonMap> _manage(HermesCall call) async {
  final action = call.optText('action') ?? 'list';
  final query = call.optText('query')?.trim() ?? '';
  try {
    return switch (action) {
      'list' => {'skills': _byCategory(call)},
      'search' => {'results': await _search(call, query)},
      'browse' => await _browse(call, query),
      'inspect' => await _inspect(call, query),
      'install' => await _install(call, query),
      _ => throw RpcError(4017, 'unknown skills action: $action'),
    };
  } on LlmException {
    throw RpcError(
      5031,
      call.runtime.say('The skill catalog could not be reached.'),
    );
  }
}

/// The skills the agent can use now, grouped as clients list them.
JsonMap _byCategory(HermesCall call) {
  final groups = <String, List<String>>{};
  for (final skill in call.runtime.skills.installed(call.agent.id)) {
    if (!skill.isEnabled || skill.unavailableReason != null) continue;
    final category = skill.category.isEmpty ? 'general' : skill.category;
    (groups[category] ??= []).add(skill.name);
  }
  return groups;
}

Future<List<JsonMap>> _search(HermesCall call, String query) async => [
  for (final listing in await call.runtime.skills.search(query))
    {'name': listing.name, 'description': listing.description},
];

Future<JsonMap> _browse(HermesCall call, String query) async {
  final size = (call.optWhole('page_size') ?? 20).clamp(1, 100);
  final page = call.optWhole('page') ?? int.tryParse(query) ?? 1;
  final all = await call.runtime.skills.search('', limit: 200);
  final pages = (all.length / size).ceil().clamp(1, 200);
  final shown = page.clamp(1, pages);
  return {
    'items': [
      for (final listing in all.skip((shown - 1) * size).take(size))
        {
          'name': listing.name,
          'description': listing.description,
          'source': listing.author,
          'identifier': listing.reference,
        },
    ],
    'page': shown,
    'total_pages': pages,
    'total': all.length,
  };
}

Future<JsonMap> _inspect(HermesCall call, String query) async {
  final runtime = call.runtime;
  final skill = runtime.skills
      .installed(call.agent.id)
      .where((skill) => skill.name == query)
      .firstOrNull;
  if (skill == null) return {'info': <String, Object?>{}};
  final text = await runtime.skills.read(call.agent.id, skill.name);
  return {
    'info': {
      'name': skill.name,
      'description': skill.description,
      'source': skill.origin,
      'identifier': skill.name,
      'skill_md_preview': text.length > 4000 ? text.substring(0, 4000) : text,
    },
  };
}

Future<JsonMap> _install(HermesCall call, String query) async {
  call.requireAdmin();
  if (query.isEmpty) {
    throw RpcError(5031, call.runtime.say('Name the skill to install.'));
  }
  final SkillInfo installed;
  try {
    installed = await call.runtime.skills.install(call.agent.id, query);
  } on RuntimeRefusal catch (refused) {
    throw RpcError(
      5031,
      refused.detail ?? refused.reason.token,
      data: {'installed': false, 'name': query},
    );
  }
  return {'installed': true, 'name': installed.name};
}

/// The phone reads its skills from disk whenever it needs them, so there is
/// never anything to reload; the answer says what there is.
JsonMap _reload(HermesCall call) {
  if (!call.has('session_id')) throw invalidParams(fields: ['session_id']);
  final agentId = call.session().agentId;
  final total = call.runtime.skills.installed(agentId).length;
  return {
    'output':
        'Reloading skills...\nNo new skills detected.\n'
        '$total skill(s) available',
    'result': {'added': <Object?>[], 'removed': <Object?>[], 'total': total},
  };
}
