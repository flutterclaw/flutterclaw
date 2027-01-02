import 'package:fc_core/fc_core.dart';

import '../../api/principal.dart';
import '../../api/refusal.dart';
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
  static const int _maxMinutes = 24 * 60;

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
        'agent_manage), or use another model. To ask one more thing of a '
        'subagent that is done, continue it: it remembers its work.',
    parameters: schema({
      'action': oneOf(
        const ['spawn', 'list', 'steer', 'stop'],
        "'spawn' starts tasks, 'list' shows the subagents of this and of "
        "earlier conversations, 'steer' sends a working one a note, 'stop' "
        'ends one early.',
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
            'continue': text(
              'The subagent_id of one that is done, which goes on with this '
              'instead of a new one.',
            ),
            'time_limit': integer(
              'Minutes it may work. Then it ends with what it has.',
              min: 1,
              max: _maxMinutes,
            ),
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
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
      Surface.subagent,
    },
  );

  /// Not for a subagent that may not start others.
  @override
  bool isAvailable(Principal principal) =>
      switch (principal.subagentSessionId) {
        final sessionId? => _kernel.subagents.mayStart(sessionId),
        null => true,
      };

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
              if (task.text('continue') case final id?)
                say('The helper goes on that did this: {goal}', {
                  'goal': oneLine(
                    _kernel.store.subagents.find(id.trim())?.goal ?? id,
                    200,
                  ),
                }),
              if (_minutesOf(task) case final minutes?)
                say('Time limit: {length}', {
                  'length': say.length(Duration(minutes: minutes)),
                }),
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
        final earlier = _reachesOthers(context)
            ? _kernel.subagents.earlier(context)
            : const <SubagentHandle>[];
        return ToolResult(
          text: all.isEmpty && earlier.isEmpty
              ? 'There are no subagents.'
              : canonicalJson({
                  'subagents': [
                    for (final handle in all) _described(handle, context, 4000),
                  ],
                  if (earlier.isNotEmpty)
                    'of_earlier_conversations': [
                      for (final handle in earlier)
                        _described(handle, context, 300),
                    ],
                }),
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
      final continued = _continuedBy(item.text('continue'), context);
      final agentId = _agentFor(item.text('agent'), context);
      if (continued != null &&
          item.text('agent') != null &&
          continued.agentId != (agentId ?? context.agentId)) {
        throw ToolFailure(
          'The subagent "${continued.id}" is of another agent. Leave out '
          '"agent", or start a new one.',
        );
      }
      tasks.add(
        SubagentTask(
          goal: goal,
          agentId: agentId,
          continues: continued?.id,
          timeLimit: switch (_minutesOf(item)) {
            final minutes? => Duration(minutes: minutes),
            null => null,
          },
          model: model == null ? null : requireHelperModel(_kernel, model),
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
    final List<SubagentHandle> handles;
    try {
      handles = await _kernel.subagents.spawn(tasks, context);
    } on RuntimeRefusal catch (refusal) {
      throw ToolFailure(refusal.detail ?? 'The subagents were not started.');
    }
    return ToolResult(
      text: canonicalJson({
        'subagents': [
          for (final handle in handles) _described(handle, context, 4000),
        ],
        'note': _isPartOfWork(context.principal)
            ? 'They work in the background. End your turn now: each result '
                  'comes as a new message, and your response to the last one '
                  'is your final response.'
            : 'They work in the background. Their results come as a new '
                  'message after your turn. Do not wait for them.',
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
    if (!_reachesOthers(context)) {
      throw const ToolFailure(
        'Only the owner of the phone can give work to another agent.',
      );
    }
    return agent.id;
  }

  /// Whether it is the owner who asks, or a routine, which only the owner sets
  /// up.
  bool _reachesOthers(ToolContext context) {
    final origin = originOf(_kernel, context.principal, context.sessionId);
    return origin.isOwner || origin.surface == Surface.scheduled;
  }

  /// Whether nobody reads what the agent writes before it is done.
  static bool _isPartOfWork(Principal by) =>
      by.surface == Surface.scheduled || by.surface == Surface.subagent;

  /// The subagent a task goes on with: one of this conversation or, for the
  /// owner, of any other that this agent had.
  SubagentHandle? _continuedBy(String? reference, ToolContext context) {
    if (reference == null) return null;
    final id = reference.trim();
    final found = [
      ..._kernel.subagents.of(context.sessionId!),
      if (_reachesOthers(context))
        ..._kernel.subagents.earlier(context, limit: 200),
    ].where((handle) => handle.id == id).firstOrNull;
    if (found == null) {
      throw ToolFailure('There is no subagent "$id". Use action "list".');
    }
    if (const {'queued', 'running'}.contains(found.status)) {
      throw ToolFailure(
        'The subagent "$id" still works. Send it a note with "steer".',
      );
    }
    if (found.agentId != context.agentId) {
      _agentFor(found.agentId, context);
    }
    return found;
  }

  static int? _minutesOf(JsonMap task) =>
      task.integer('time_limit')?.clamp(1, _maxMinutes);

  JsonMap _described(
    SubagentHandle handle,
    ToolContext context,
    int maxResult,
  ) => {
    'subagent_id': handle.id,
    if (handle.agentId != context.agentId) 'agent': handle.agentId,
    'status': handle.status,
    'reason': ?_kernel.subagents.endingOf(handle.id),
    'goal': oneLine(handle.goal, 200),
    if (handle.text.isNotEmpty) 'result': middleCut(handle.text, maxResult),
  };
}
