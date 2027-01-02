import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ModelRef;

import '../../api/agent.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/commands/answering_agent.dart';
import '../../services/models/consent.dart';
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
        'one or delete one. switch lets another one answer the user here from '
        'now on, when they ask for it; call_voice shows or sets the voice of '
        'voice calls. What an agent may do is set by the '
        'user in the app.',
    parameters: schema(
      {
        'action': oneOf(const [
          'list',
          'create',
          'update',
          'delete',
          'switch',
          'call_voice',
        ], 'What to do.'),
        'agent': text('update, delete, switch: the id or name of the agent.'),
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
        'voice': text(
          'call_voice: the name of the voice from the next call on, or '
          '"default". Left out, you get the names.',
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
    'call_voice' when arguments.text('voice') == null => ToolRisk.read,
    'delete' => ToolRisk.control,
    // Who an agent is was written by the user; only they let it be replaced.
    'update' when arguments.text('persona') != null => ToolRisk.control,
    // Nor does what an agent reads go to training without their word.
    'create' || 'update' when _consent(arguments) != null => ToolRisk.control,
    _ => ToolRisk.write,
  };

  /// What the user has to agree to about the model, or null.
  String? _consent(JsonMap arguments) =>
      switch (ModelRef.tryParse(arguments.text('model')?.trim() ?? '')) {
        final model? => consentFor(_kernel.models.info(model), _kernel.say),
        null => null,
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
          'call_voice' => switch (arguments.text('voice')) {
            final voice? when voice.trim().toLowerCase() == 'default' => say(
              'Use the usual voice in calls',
            ),
            final voice? => say('Voice of calls: {name}', {
              'name': oneLine(voice, 80),
            }),
            null => say('Look at the voices of calls'),
          },
          'switch' => say('Let {name} answer here from now on', {'name': name}),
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
        ?_consent(arguments),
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
        'switch' => say('Changes which agent answers here.'),
        'call_voice' => say('Changes the voice you hear in calls.'),
        _ => say('Looks at the agents of this phone.'),
      },
      scope: riskOf(arguments) == ToolRisk.write ? 'agents' : null,
      scopeLabel: say('making and changing agents'),
      facts: ActionFacts(
        operation: action,
        canBeUndone: switch (action) {
          'delete' => false,
          'create' || 'switch' || 'call_voice' => true,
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
      'switch' => await _switch(arguments, context),
      'call_voice' => await _callVoice(arguments, context),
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

  /// What `/agent` does, for a user who says it in words.
  Future<ToolResult> _switch(JsonMap arguments, ToolContext context) async {
    final session = switch (context.sessionId) {
      final id? => _kernel.store.sessions.find(id),
      null => null,
    };
    if (session == null) throw const ToolFailure('There is no chat here.');
    _checkMayChange(context);
    final agent = _required(arguments);
    if (agent.id == context.agentId) {
      throw const ToolFailure('That is you: you answer here already.');
    }
    final say = context.say;
    if (messengerOf(_kernel, session) case final messenger?) {
      await letAnswerIn(_kernel, messenger, agent);
      return ToolResult(
        text:
            '"${agent.name}" answers on ${messenger.name} from the next '
            'message on. It does not know this conversation. Tell the user in '
            'one line.',
        summary: say('{name} now answers on {channel}', {
          'name': agent.name,
          'channel': messenger.name,
        }),
      );
    }
    if (context.principal.surface != Surface.app) {
      throw ToolFailure(
        'In the program the user writes in, they choose the agent themselves. '
        'Tell them to start a chat with "${agent.name}" there.',
      );
    }
    return ToolResult(
      text:
          'When you are done, the app opens a new chat with "${agent.name}", '
          'which does not know this conversation. Tell the user in one line.',
      summary: say('{name} answers next', {'name': agent.name}),
      data: {answersNext: agent.id},
    );
  }

  void _checkMayChange(ToolContext context) {
    if (mayChangePhone(_kernel, context.principal, alsoInMessenger: true)) {
      return;
    }
    throw const ToolFailure(
      'Only the owner can change this, and not while an agent operates the '
      'screen. They can do it in the app.',
    );
  }

  /// The voice of the setting `voice_call.voice`, among those that whoever
  /// holds the calls of this conversation has.
  Future<ToolResult> _callVoice(JsonMap arguments, ToolContext context) async {
    final voices = _kernel.calls.voicesFor(
      sessionId: context.sessionId,
      agentId: context.agentId,
    );
    if (voices.isEmpty) {
      throw const ToolFailure(
        'No connected account holds voice calls with this agent, or the user '
        'has turned them off. The phone reads answers aloud with its own '
        'voice. The user chooses both in the app, under Settings, Voice.',
      );
    }
    final now = _kernel.setting('voice_call.voice', '').trim();
    final wanted = arguments.text('voice')?.trim();
    if (wanted == null) {
      return ToolResult(
        text: canonicalJson({
          'voices': voices,
          'now': now.isEmpty ? 'default' : now,
        }),
        summary: context.say('Voices: {count}', {'count': voices.length}),
      );
    }
    final isDefault = wanted.toLowerCase() == 'default';
    final voice = voices
        .where((voice) => voice.toLowerCase() == wanted.toLowerCase())
        .firstOrNull;
    if (voice == null && !isDefault) {
      throw ToolFailure(
        'There is no voice "${oneLine(wanted, 80)}". The voices are: '
        '${voices.join(', ')}.',
      );
    }
    _checkMayChange(context);
    await _kernel.config.patch({
      'voice_call': {'voice': voice},
    });
    return ToolResult(
      text:
          'The voice is ${voice ?? 'the default one'} from the next voice call '
          'on. A call that runs keeps its voice.',
      summary: voice == null
          ? context.say('Calls use the usual voice')
          : context.say('Voice of calls: {name}', {'name': voice}),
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
