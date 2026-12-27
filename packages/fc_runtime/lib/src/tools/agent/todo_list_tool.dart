import 'package:fc_core/fc_core.dart';

import '../../api/principal.dart';
import '../../api/session.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';

/// `todo_list`: the plan of a longer task, which the user sees too.
final class TodoListTool extends Tool {
  TodoListTool(this._kernel);

  static const int _maxItems = 200;
  static const Set<String> _statuses = {
    'pending', 'in_progress', 'completed', 'cancelled', //
  };

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'todo_list',
    description:
        'Keep a list of tasks for work with three or more steps. The order is '
        'the priority, and one item at a time is in_progress. When something '
        'has to be done for each of several things, make an item for each. '
        'Mark an item completed only when the work is checked; when it cannot '
        'be done, cancel it and add another one. Without arguments it returns '
        'the list.',
    parameters: schema({
      'todos': list(
        object(
          {
            'id': text(),
            'content': text('What to do.'),
            'status': oneOf(_statuses.toList(), 'State of the item.'),
          },
          required: ['id', 'content', 'status'],
        ),
        'The items to write.',
      ),
      'merge': flag(
        'true changes and adds the given items, false replaces the list.',
        fallback: false,
      ),
    }),
    toolset: 'planning',
    surfaces: const {
      Surface.app,
      Surface.client,
      Surface.directMessage,
      Surface.scheduled,
      Surface.subagent,
    },
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.containsKey('todos')
            ? say('Update the plan')
            : say('Read the plan'),
        explanation: say('Keeps the list of tasks.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final sessionId = context.sessionId;
    if (sessionId == null) {
      throw const ToolFailure('There is no conversation to keep a list for.');
    }
    final sessions = _kernel.store.sessions;
    var items = sessions.frame(sessionId).todos;
    if (arguments['todos'] != null) {
      final byId = {
        if (arguments.flag('merge'))
          for (final item in items) item.id: item,
      };
      for (final item in arguments.objects('todos')) {
        final id = item['id']?.toString().trim() ?? '';
        if (id.isEmpty) throw const ToolFailure('An item has no id.');
        final known = byId[id];
        final content = item.text('content') ?? known?.text;
        final status = item.str('status') ?? known?.status ?? 'pending';
        if (content == null) {
          throw ToolFailure('The item "$id" has no content.');
        }
        if (!_statuses.contains(status)) {
          throw ToolFailure(
            'The status "$status" is not known. Use ${_statuses.join(', ')}.',
          );
        }
        byId[id] = TodoItem(
          id: id,
          text: safeHead(content, 1000),
          status: status,
        );
      }
      items = byId.values.toList();
      if (items.length > _maxItems) {
        throw const ToolFailure('At most 200 items.');
      }
      sessions.saveTodos(sessionId, items);
    }
    final counts = {
      for (final status in _statuses)
        status: items.where((item) => item.status == status).length,
    };
    return ToolResult.json(
      {
        'todos': [
          for (final item in items)
            {'id': item.id, 'content': item.text, 'status': item.status},
        ],
        'summary': {'total': items.length, ...counts},
      },
      summary: context.say('{done} of {count} done', {
        'done': counts['completed'] ?? 0,
        'count': items.length,
      }),
    );
  }
}
