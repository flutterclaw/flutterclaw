import 'package:fc_core/fc_core.dart';

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'agent_reference.dart';

/// `agent_manage`: the agents of this phone.
///
/// It reaches what makes an agent who it is and no more. What an agent may do,
/// and when it asks, the user sets in the app.
final class AgentManageTool extends Tool
    implements OwnerOnly, WritesStandingText {
  AgentManageTool(this._kernel);

  final Kernel _kernel;

  static const int _maxPersona = 20000;

  /// Longer than any emoji, even one of a family or of a flag.
  static const int _maxEmoji = 32;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'agent_manage',
    description:
        'The agents of this phone: assistants with a name, a personality, a '
        'memory and conversations of their own. List them, make one, change '
        'one or delete one. What an agent may do is set by the user in the '
        'app.',
    parameters: schema(
      {
        'action': oneOf(const [
          'list',
          'create',
          'update',
          'delete',
        ], 'What to do.'),
        'agent': text('update, delete: the id or name of the agent.'),
        'name': text('create, update: what it is called.'),
        'emoji': text('create, update: one emoji for it.'),
        'description': text('create, update: one line on what it is for.'),
        'persona': text(
          'create, update: who it is and how it behaves, as Markdown. It '
          'replaces what was there.',
        ),
        'model': text(
          'create, update: provider/model. Left out, it uses the default '
          'model.',
        ),
      },
      required: ['action'],
    ),
    toolset: 'agents',
    risk: ToolRisk.write,
    surfaces: const {Surface.app, Surface.client, Surface.directMessage},
  );

  static String _actionOf(JsonMap arguments) =>
      arguments.str('action')?.trim() ?? '';

  @override
  ToolRisk riskOf(JsonMap arguments) => switch (_actionOf(arguments)) {
    'list' => ToolRisk.read,
    'delete' => ToolRisk.control,
    // Who an agent is was written by the user; only they let it be replaced.
    'update' when arguments.text('persona') != null => ToolRisk.control,
    _ => ToolRisk.write,
  };

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) =>
      const {'create', 'update'}.contains(_actionOf(arguments));

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final action = _actionOf(arguments);
    final reference = arguments.text('agent') ?? '';
    final agent = agentNamed(_kernel, reference);
    final name = oneLine(
      action == 'create'
          ? arguments.text('name') ?? ''
          : agent?.name ?? reference,
      200,
    );
    return ToolActionSummary(
      action: [
        switch (action) {
          'create' => say('Create an agent: {name}', {'name': name}),
          'update' => say('Change an agent: {name}', {'name': name}),
          'delete' => say('Delete an agent: {name}', {'name': name}),
          _ => say('Look at the agents'),
        },
        if (action == 'update')
          if (arguments.text('name') case final next?)
            say('New name: {name}', {'name': oneLine(next, 200)}),
        if (arguments.text('emoji') case final emoji?)
          say('Emoji: {emoji}', {'emoji': oneLine(emoji, _maxEmoji)}),
        if (arguments.text('description') case final about?)
          say('About: {text}', {'text': oneLine(about, 500)}),
        if (arguments.text('model') case final model?)
          say('Model: {model}', {'model': oneLine(model, 200)}),
        if (arguments.text('persona') case final persona?)
          say('Personality: {text}', {
            'text': movedIn(persona, maxLength: 3000, say: say),
          }),
      ].join('\n'),
      explanation: switch (action) {
        'create' => say('Makes a new agent.'),
        'update' => say('Changes who an agent is.'),
        'delete' => say(
          'Deletes the agent with its memory, files, chats and routines.',
        ),
        _ => say('Looks at the agents of this phone.'),
      },
      scope: riskOf(arguments) == ToolRisk.write ? 'agents' : null,
      scopeLabel: say('making and changing agents'),
      facts: ActionFacts(
        operation: action,
        canBeUndone: switch (action) {
          'delete' => false,
          'create' => true,
          _ => null,
        },
      ),
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    if ((arguments.str('persona')?.length ?? 0) > _maxPersona) {
      throw const ToolFailure('The persona is too long.');
    }
    if ((arguments.text('emoji')?.trim().length ?? 0) > _maxEmoji) {
      throw const ToolFailure('emoji takes one emoji and no text.');
    }
    return switch (_actionOf(arguments)) {
      'list' => _list(context),
      'create' => await _create(arguments, context),
      'update' => await _update(arguments, context),
      'delete' => await _delete(arguments, context),
      final action => throw ToolFailure('The action "$action" is not known.'),
    };
  }

  ToolResult _list(ToolContext context) => ToolResult(
    text: canonicalJson({
      'agents': [
        for (final agent in _kernel.agents.all)
          withoutNulls({
            'id': agent.id,
            'name': agent.name,
            'emoji': agent.emoji.isEmpty ? null : agent.emoji,
            'description': agent.description.isEmpty ? null : agent.description,
            'model': '${agent.model ?? _kernel.models.modelOf(agent) ?? ''}',
            'is_default': agent.isDefault ? true : null,
            'is_you': agent.id == context.agentId ? true : null,
          }),
      ],
    }),
    summary: context.say('Agents: {count}', {
      'count': _kernel.agents.all.length,
    }),
  );

  Future<ToolResult> _create(JsonMap arguments, ToolContext context) async {
    final name = arguments.text('name')?.trim();
    if (name == null) throw const ToolFailure('create needs a name.');
    final model = arguments.text('model');
    final agent = await _kernel.agents.create(
      AgentDraft(
        name: name,
        emoji: arguments.text('emoji')?.trim() ?? '',
        description: arguments.text('description') ?? '',
        soul: arguments.text('persona'),
        model: model == null ? null : requireModel(_kernel, model),
      ),
    );
    return ToolResult(
      text:
          'Created the agent "${agent.name}" with the id ${agent.id}. The user '
          'finds it in the app.',
      summary: context.say('Created: {name}', {'name': agent.name}),
      data: {'agent_id': agent.id},
    );
  }

  Future<ToolResult> _update(JsonMap arguments, ToolContext context) async {
    final found = _required(arguments);
    final model = arguments.text('model');
    final persona = arguments.text('persona');
    final name = arguments.text('name');
    final emoji = arguments.text('emoji');
    final description = arguments.text('description');
    if ([model, persona, name, emoji, description].every((it) => it == null)) {
      throw const ToolFailure('update needs something to change.');
    }
    final ref = model == null ? null : requireModel(_kernel, model);
    var agent = found;
    if (ref != null || name != null || emoji != null || description != null) {
      agent = await _kernel.agents.save(
        found.copyWith(
          name: name,
          emoji: emoji?.trim(),
          description: description,
          model: ref ?? found.model,
        ),
      );
    }
    if (persona != null) {
      await _kernel.agents.writeDocument(agent.id, AgentDocument.soul, persona);
    }
    return ToolResult(
      text:
          'Changed the agent "${agent.name}". A new personality counts '
          'from the next message on.',
      summary: context.say('Changed: {name}', {'name': agent.name}),
      data: {'agent_id': agent.id},
    );
  }

  Future<ToolResult> _delete(JsonMap arguments, ToolContext context) async {
    final agent = _required(arguments);
    if (agent.id == context.agentId) {
      throw const ToolFailure(
        'An agent cannot delete itself. The user can do it in the app.',
      );
    }
    await _kernel.agents.delete(agent.id);
    return ToolResult(
      text: 'Deleted the agent "${agent.name}".',
      summary: context.say('Deleted: {name}', {'name': agent.name}),
    );
  }

  AgentProfile _required(JsonMap arguments) {
    final reference = arguments.text('agent');
    if (reference == null) {
      throw const ToolFailure('Which agent? Give "agent".');
    }
    return requireAgentNamed(_kernel, reference);
  }
}
