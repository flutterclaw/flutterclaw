import 'package:fc_core/fc_core.dart';

import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../kernel/ports.dart';
import '../net/safe_http.dart';
import '../policy/surface_resolver.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'agent_reference.dart';
import 'image_source.dart';

/// `delegate_task`: subagents that work next to the conversation.
final class DelegateTaskTool extends Tool implements OpensAddresses {
  DelegateTaskTool(this._kernel, this._http);

  static const int _maxImages = 8;

  final Kernel _kernel;
  final SafeHttp _http;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'delegate_task',
    description:
        'Give parts of the work to subagents. Each has its own conversation '
        'and tools, knows only what you write in its task, and cannot ask '
        'questions. They run in the background: their results come as a new '
        'message after your turn ends. So do what does not depend on them, say '
        'in one line what is running, and end your turn; never wait or poll. '
        'Good for work that needs thinking, floods your context or can run in '
        'parallel; not for a single tool call. A task can go to another agent '
        'of this phone, which works with its own memory and files (see '
        'agent_manage), or use another model.',
    parameters: schema({
      'action': oneOf(
        const ['spawn', 'list', 'steer', 'stop'],
        "'spawn' starts tasks, 'list' shows the subagents, 'steer' sends one "
        "of them a note, 'stop' ends one early.",
        fallback: 'spawn',
      ),
      'tasks': list(
        object(
          {
            'goal': text('What to achieve, complete in itself.'),
            'context': text(
              'What this subagent has to know: paths, errors, limits.',
            ),
            'images': list(
              text(),
              'Images it has to see: files or addresses.',
              max: _maxImages,
            ),
            'agent': text(
              'Another agent of this phone to do it: its id or name. It does '
              'not see your files or memory.',
            ),
            'model': text('provider/model, if it needs another one.'),
          },
          required: ['goal'],
        ),
        'One entry per subagent.',
        min: 1,
        max: SubagentRunner.maxPerCall,
      ),
      'subagent_id': text('For steer and stop.'),
      'message': text('For steer: the note.'),
    }),
    toolset: 'planning',
    risk: ToolRisk.write,
    surfaces: const {Surface.app, Surface.client, Surface.directMessage},
  );

  static String _actionOf(JsonMap arguments) =>
      arguments.text('action')?.trim() ?? 'spawn';

  @override
  ToolRisk riskOf(JsonMap arguments) =>
      _actionOf(arguments) == 'list' ? ToolRisk.read : ToolRisk.write;

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => imageRequests([
    if (_actionOf(arguments) == 'spawn')
      for (final task in arguments.objects('tasks')) ...task.strings('images'),
  ]);

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: switch (_actionOf(arguments)) {
          'spawn' => [
            for (final task in arguments.objects('tasks')) ...[
              oneLine(task.str('goal') ?? '', 300),
              if (task.text('agent') case final name?)
                say('Agent: {name}', {'name': oneLine(name, 80)}),
              if (task.text('model') case final model?)
                say('Model: {model}', {'model': oneLine(model, 200)}),
            ],
          ].join('\n'),
          'steer' => say('Send a note to a helper: {id}', {
            'id': arguments.str('subagent_id') ?? '',
          }),
          'stop' => say('Stop a helper: {id}', {
            'id': arguments.str('subagent_id') ?? '',
          }),
          _ => say('Look at the helpers'),
        },
        explanation: say('Gives work to helpers.'),
        scope: 'subagents',
        scopeLabel: say('giving work to helpers'),
        facts: ActionFacts(operation: _actionOf(arguments)),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final sessionId = context.sessionId;
    if (sessionId == null) {
      throw const ToolFailure('Subagents need a conversation to report to.');
    }
    final action = _actionOf(arguments);
    switch (action) {
      case 'spawn':
        return _spawn(arguments, context);
      case 'list':
        final all = _kernel.subagents.of(sessionId);
        return ToolResult(
          text: all.isEmpty
              ? 'There are no subagents.'
              : canonicalJson({'subagents': all.map(_describeHandle).toList()}),
        );
    }
    final id = arguments.text('subagent_id')?.trim();
    if (id == null) throw ToolFailure('$action needs a subagent_id.');
    final handle = _kernel.subagents
        .of(sessionId)
        .where((handle) => handle.id == id)
        .firstOrNull;
    if (handle == null) {
      throw ToolFailure('There is no subagent "$id". Use action "list".');
    }
    if (action == 'steer') {
      final message = arguments.text('message');
      if (message == null) throw const ToolFailure('steer needs a message.');
      return await _kernel.subagents.steer(id, message, context)
          ? const ToolResult(text: 'The note was handed over.')
          : ToolResult.error(
              'The subagent is ${handle.status} and cannot get notes.',
              wasExecuted: false,
            );
    }
    if (action == 'stop') {
      return await _kernel.subagents.stop(id, context)
          ? const ToolResult(text: 'The subagent was stopped.')
          : ToolResult.error(
              'The subagent is ${handle.status} already.',
              wasExecuted: false,
            );
    }
    throw ToolFailure('The action "$action" is not known.');
  }

  Future<ToolResult> _spawn(JsonMap arguments, ToolContext context) async {
    final tasks = <SubagentTask>[];
    for (final item in arguments.objects('tasks')) {
      final goal = item.text('goal')?.trim();
      if (goal == null) throw const ToolFailure('A task has no goal.');
      final model = item.text('model');
      tasks.add(
        SubagentTask(
          goal: goal,
          agentId: _agentFor(item.text('agent'), context),
          model: model == null ? null : requireModel(_kernel, model),
          context: item.str('context') ?? '',
          images: [
            for (final source in item.strings('images').take(_maxImages))
              await loadImage(_kernel, _http, source, context),
          ],
          maxTurns: _kernel.setting('agent.unattended_max_turns', 30),
        ),
      );
    }
    if (tasks.isEmpty) throw const ToolFailure('spawn needs tasks.');
    if (tasks.length > SubagentRunner.maxPerCall) {
      throw const ToolFailure(
        'At most ${SubagentRunner.maxPerCall} tasks at a time.',
      );
    }
    final handles = await _kernel.subagents.spawn(tasks, context);
    return ToolResult(
      text: canonicalJson({
        'subagents': handles.map(_describeHandle).toList(),
        'note':
            'They work in the background. Their results come as a new message '
            'after your turn. Do not wait for them.',
      }),
      summary: context.say('Helpers started: {count}', {
        'count': handles.length,
      }),
      data: {
        'subagents': [
          for (final handle in handles)
            {'id': handle.id, 'session_id': handle.sessionId},
        ],
      },
    );
  }

  /// The id of the agent a task names, or null for the one that asks. Others
  /// have memories and files of the owner, so only the owner reaches them.
  String? _agentFor(String? name, ToolContext context) {
    if (name == null) return null;
    final agent = requireAgentNamed(_kernel, name);
    if (agent.id == context.agentId) return null;
    final origin = originOf(_kernel, context.principal, context.sessionId);
    if (!origin.isOwner) {
      throw const ToolFailure(
        'Only the owner of the phone can give work to another agent.',
      );
    }
    return agent.id;
  }

  static JsonMap _describeHandle(SubagentHandle handle) => {
    'subagent_id': handle.id,
    'status': handle.status,
    'goal': oneLine(handle.goal, 200),
    if (handle.text.isNotEmpty) 'result': middleCut(handle.text, 4000),
  };
}
