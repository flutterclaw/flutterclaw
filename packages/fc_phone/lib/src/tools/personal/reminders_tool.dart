import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'reminder_view.dart';

/// Apple's reminders. Phones without them do not get the tool.
final class RemindersTool extends PhoneTool {
  const RemindersTool();

  static const List<String> _actions = [
    'list',
    'create',
    'update',
    'complete',
    'delete',
  ];

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.reminders)) return null;
    final refusal = refusalOf(phone, PhoneAbility.reminders);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: const {
        'list': ToolRisk.readPrivate,
        'create': ToolRisk.write,
        'update': ToolRisk.write,
        'complete': ToolRisk.write,
        'delete': ToolRisk.control,
      },
      actions: const {'list': HostAction(isParallelSafe: true)},
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'reminders',
        toolset: 'personal',
        risk: ToolRisk.control,
        isEager: true,
        hasUntrustedOutput: true,
        description:
            'The reminders of this phone. list returns them with their ids '
            'and the lists. A due date without time is due that day, with time '
            'the phone rings then.',
        parameters: schema(
          {
            'action': action(_actions),
            'id': string(),
            'title': string('delete: the title it has'),
            'notes': string('update: empty removes'),
            'due': string('Date, or date and time'),
            'clear_due': boolean(),
            'priority': choice(const ['none', 'low', 'medium', 'high']),
            'list': string('Name of the list'),
            'list_id': string(),
            'completed': boolean('update'),
            'status': choice(const [
              'incomplete',
              'completed',
              'all',
            ], 'list: default incomplete'),
            'query': string('list: text in title or notes'),
            'list_ids': array(string(), 'list: only these'),
            'due_start': string(),
            'due_end': string('Inclusive'),
            'completed_start': string(),
            'completed_end': string(),
            'include_undated': boolean('list: default true if no due range'),
            'limit': integer('list: default 50'),
            'offset': integer(),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final action = request.arguments.choice('action', _actions);
    await request.need(PhoneAbility.reminders);
    return switch (action) {
      'list' => _list(request),
      'create' => _create(request),
      'update' => _update(request),
      'complete' => _complete(request),
      _ => _delete(request),
    };
  }

  Future<ToolResult> _list(ToolRequest request) async {
    final args = request.arguments;
    final zone = request.zone;
    DateTime? from(String name) => args.moment(name)?.instant;
    // A date as the end means the whole of that day.
    DateTime? before(String name) {
      final moment = args.moment(name);
      if (moment == null) return null;
      return moment.isDate
          ? zone.startOfDay(moment.instant, 1)
          : moment.instant;
    }

    final state = args.choice('status', const [
      'incomplete',
      'completed',
      'all',
    ], 'incomplete');
    final limit = args.integer('limit', min: 1, max: 100) ?? 50;
    final offset = args.integer('offset', min: 0, max: 100000) ?? 0;
    final found = await request.wait(
      request.phone.reminders.find(
        ReminderSearch(
          state: switch (state) {
            'completed' => ReminderState.completed,
            'all' => ReminderState.all,
            _ => ReminderState.open,
          },
          text: args.text('query', max: 200),
          listIds: args.texts('list_ids')?.toSet(),
          dueFrom: from('due_start'),
          dueBefore: before('due_end'),
          completedFrom: from('completed_start'),
          completedBefore: before('completed_end'),
          includeUndated:
              args.flag('include_undated') ??
              !(args.has('due_start') || args.has('due_end')),
        ),
      ),
    );
    final lists = await request.wait(request.phone.reminders.lists());
    return answer({
      'reminders': [
        for (final reminder in found.skip(offset).take(limit))
          reminderJson(reminder, zone),
      ],
      'total': found.length,
      'next_offset': found.length > offset + limit ? offset + limit : null,
      'lists': [
        for (final list in lists)
          withoutNulls({
            'id': list.id,
            'title': list.title,
            if (list.isDefault) 'default': true,
            if (!list.isWritable) 'read_only': true,
          }),
      ],
    }, summary: '${found.length} reminders');
  }

  Future<ToolResult> _create(ToolRequest request) async {
    final args = request.arguments;
    final title = args.require('title', max: 1000);
    final due = args.moment('due');
    final reminder = await request.wait(
      request.phone.reminders.create(
        ReminderDraft(
          title: title,
          notes: args.text('notes', max: 4000),
          due: due?.instant,
          hasTime: !(due?.isDate ?? false),
          listId: await _listId(request),
          urgency: _urgency(args),
        ),
      ),
    );
    return answer({
      'created': reminderJson(reminder, request.zone),
    }, summary: 'Reminder created');
  }

  Future<ToolResult> _update(ToolRequest request) async {
    final args = request.arguments;
    final id = args.require('id', max: 500);
    final due = args.moment('due');
    final removeDue = args.flag('clear_due') ?? false;
    if (removeDue && due != null) {
      throw const PhoneToolError('Give either "due" or "clear_due".');
    }
    final changes = ReminderDraft(
      title: args.text('title', max: 1000),
      notes: args.text('notes', max: 4000, mayBeEmpty: true),
      due: due?.instant,
      hasTime: !(due?.isDate ?? false),
      removeDue: removeDue,
      listId: await _listId(request),
      urgency: _urgency(args),
      isCompleted: args.flag('completed'),
    );
    if (changes.title == null &&
        changes.notes == null &&
        due == null &&
        !removeDue &&
        changes.listId == null &&
        changes.urgency == null &&
        changes.isCompleted == null) {
      throw const PhoneToolError('Say what to change.');
    }
    await _existing(request, id);
    final reminder = await request.wait(
      request.phone.reminders.update(id, changes),
    );
    return answer({
      'updated': reminderJson(reminder, request.zone),
    }, summary: 'Reminder changed');
  }

  Future<ToolResult> _complete(ToolRequest request) async {
    final id = request.arguments.require('id', max: 500);
    await _existing(request, id);
    final reminder = await request.wait(
      request.phone.reminders.update(
        id,
        const ReminderDraft(isCompleted: true),
      ),
    );
    return answer({
      'completed': reminderJson(reminder, request.zone),
    }, summary: 'Reminder completed');
  }

  Future<ToolResult> _delete(ToolRequest request) async {
    final id = request.arguments.require('id', max: 500);
    final title = request.arguments.require('title', max: 1000);
    final reminder = await _existing(request, id);
    checkMeant(title, reminder.title);
    await request.wait(request.phone.reminders.delete(id));
    return answer({
      'deleted': {'title': reminder.title},
    }, summary: 'Reminder deleted');
  }

  Future<Reminder> _existing(ToolRequest request, String id) async {
    final reading = request.phone.reminders.read(id);
    final reminder = await request.wait(reading);
    return reminder ??
        (throw const PhoneToolError(
          'There is no reminder with that id. List the reminders again.',
        ));
  }

  /// The list the arguments name, by id or by name.
  Future<String?> _listId(ToolRequest request) async {
    final id = request.arguments.text('list_id', max: 500);
    final name = request.arguments.text('list', max: 200);
    if (id != null || name == null) return id;
    final lists = await request.wait(request.phone.reminders.lists());
    for (final list in lists) {
      if (list.title.toLowerCase() == name.toLowerCase()) return list.id;
    }
    throw PhoneToolError(
      'There is no list "$name". The lists are: '
      '${lists.map((list) => cut(list.title, 80)).take(30).join(', ')}.',
      // The names can be from others who share a list, and only the result of
      // a call that ran is wrapped as data.
      wasExecuted: true,
    );
  }

  static Urgency? _urgency(Arguments args) {
    if (!args.has('priority')) return null;
    final names = Urgency.values.asNameMap();
    return names[args.choice('priority', names.keys)];
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    if (action == 'list') {
      return card(
        'See your reminders',
        operation: action,
        explanation: 'It sees your reminders and the names of your lists.',
        lines: [detail('Only with the text', args.text('query', max: 200))],
        always: (scope: 'read', label: 'looking at your reminders'),
      );
    }
    final zone = request.zone;
    final due = args.moment('due');
    final wishes = [
      if (due != null) 'Due: ${_due(due.instant, zone, hasTime: !due.isDate)}',
      detail('List', args.text('list', max: 200) ?? args.text('list_id')),
      if (_urgency(args) case final urgency?) 'Priority: ${urgency.name}',
    ];
    if (action == 'create') {
      return card(
        'Add a reminder',
        operation: action,
        explanation: 'It adds this to your reminders.',
        lines: [
          quoted(args.require('title'), max: 1000),
          ...wishes,
          detail('Notes', args.text('notes', max: 4000), max: 4000),
        ],
        canBeUndone: true,
        always: (scope: 'create', label: 'adding reminders'),
      );
    }
    final id = args.require('id', max: 500);
    final reminder = await request.find(
      PhoneAbility.reminders,
      () => request.phone.reminders.read(id),
    );
    // What the agent calls it is only shown where the phone does not know.
    final named = action == 'delete' ? args.require('title') : null;
    final shown = [
      if (reminder != null)
        quoted(reminder.title, max: 1000)
      else if (named != null)
        quoted(named, max: 1000)
      else
        'A reminder that was not found',
      if (reminder?.due case final due?)
        'Due now: ${_due(due, zone, hasTime: reminder!.hasTime)}',
      if (reminder?.listTitle case final title?) 'List now: ${quoted(title)}',
    ];
    String saying(String sentence) =>
        reminder == null ? unknownToPhone : sentence;
    return switch (action) {
      'complete' => card(
        'Tick off a reminder',
        operation: action,
        explanation: saying('It marks this reminder as done.'),
        lines: shown,
        canBeUndone: true,
        always: (scope: 'complete', label: 'ticking off reminders'),
      ),
      'delete' => card(
        'Delete a reminder',
        operation: action,
        explanation: saying('It deletes this reminder.'),
        lines: shown,
        canBeUndone: false,
      ),
      _ => card(
        'Change a reminder',
        operation: action,
        explanation: saying('It changes this reminder.'),
        lines: [
          ...shown,
          if (args.text('title') case final title?)
            'New title: ${quoted(title, max: 1000)}',
          ...wishes,
          if (args.flag('clear_due') ?? false) 'The due date is removed',
          switch (args.flag('completed')) {
            null => null,
            true => 'It is marked as done',
            false => 'It is open again',
          },
          ...changed(
            'Notes',
            args.text('notes', max: 4000, mayBeEmpty: true),
            reminder?.notes,
          ),
        ],
        always: (scope: 'update', label: 'changing reminders'),
      ),
    };
  }

  static String _due(DateTime due, LocalZone zone, {required bool hasTime}) =>
      hasTime ? shownTime(due, zone) : shownDay(due, zone);
}
