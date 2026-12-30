import 'package:fc_core/fc_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../api/chat_reminder.dart';
import '../api/cron.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/zones.dart';
import '../services/delivery/owners_chat.dart';
import 'policy/surface_resolver.dart';

/// Calls of the tool that keeps the reminders of the phone.
///
/// What the owner asks for in a messenger they expect in that chat, not only on a
/// phone that lies somewhere else. So such a reminder also comes there, and is
/// listed and cancelled with the one of the phone.
final class ChatReminderCalls {
  const ChatReminderCalls(this._kernel);

  final Kernel _kernel;

  /// The private chat of the owner that [context] is about, or null. What a
  /// routine or a helper sets, and what is asked for in a group, comes to the
  /// phone only.
  DeliveryTarget? chatFor(ToolContext context) {
    final sessionId = context.sessionId;
    if (sessionId == null ||
        context.principal.surface != Surface.directMessage ||
        !originOf(_kernel, context.principal, sessionId).isOwner) {
      return null;
    }
    final session = _kernel.store.sessions.find(sessionId);
    return session == null ? null : chatOf(session);
  }

  String nameOf(DeliveryTarget chat) =>
      _kernel.channels?.channels
          .where((channel) => channel.id == chat.channel)
          .firstOrNull
          ?.name ??
      chat.channel;

  /// Runs [onPhone], and does the part of the chat.
  Future<ToolResult> run(
    JsonMap arguments,
    ToolContext context,
    Future<ToolResult> Function() onPhone,
  ) async {
    switch (arguments.str('action')) {
      case 'list':
        return _listed(await onPhone());
      case 'cancel':
        return _cancelled(arguments, onPhone);
      default:
        final result = await onPhone();
        final reminder = result.data.object('reminder');
        if (result.isError || reminder == null) return result;
        final chat = chatFor(context);
        return chat == null ? result : _set(result, reminder, chat, context);
    }
  }

  ToolResult _set(
    ToolResult result,
    JsonMap reminder,
    DeliveryTarget chat,
    ToolContext context,
  ) {
    final id = reminder.str('id');
    final at = DateTime.parse(reminder.requireStr('comes_at')).toUtc();
    final name = nameOf(chat);
    final kept = ChatReminder(
      id: id ?? '${ChatReminder.chatOnly}${randomHex(8)}',
      agentId: context.agentId,
      sessionId: context.sessionId,
      target: chat,
      title: reminder.requireStr('title'),
      body: reminder.str('message') ?? '',
      schedule: _scheduleOf(reminder, at),
      nextAt: at,
      createdAt: _kernel.now,
      isSilent: reminder.flag('silent'),
    );
    try {
      _kernel.cron.remind(kept);
    } on Exception catch (error) {
      final reason = switch (error) {
        RuntimeRefusal(:final detail?) => detail,
        _ => 'It could not be stored. The phone may have no space left.',
      };
      if (id == null) return ToolResult.error(reason);
      return _with(result, {
        ...result.data,
        'comes_as': 'a notification on the phone only',
        'not_in_chat': reason,
      });
    }
    return _with(result, {
      ...result.data,
      'reminder': {...reminder, 'id': kept.id},
      'comes_as': id == null
          ? 'a message in this chat on $name only'
          : 'a message in this chat on $name, and a notification on the phone',
      if (_kernel.host.status.platform == 'ios')
        'on_iphone':
            'Tell the user: ${id == null ? '' : 'the notification comes on '
                      'time in any case. '}The message comes on time '
            'only while the app is open on the iPhone. Otherwise it follows as '
            'soon as the app runs again.',
      'next':
          'Confirm it in one sentence with the time and where it comes. You need '
          'nothing else for it, so do not make a routine as well.',
    });
  }

  static CronSchedule _scheduleOf(JsonMap reminder, DateTime at) {
    final time = reminder.str('time');
    if (time == null) return RunOnce(at);
    final [hour, minute] = time.split(':').map(int.parse).toList();
    final days = [for (final day in reminder.strings('weekdays')) ?_days[day]];
    return RunOnCron(
      '$minute $hour * * ${days.length == 7 ? '*' : days.join(',')}',
    );
  }

  static const Map<String, int> _days = {
    'mon': 1,
    'tue': 2,
    'wed': 3,
    'thu': 4,
    'fri': 5,
    'sat': 6,
    'sun': 0,
  };

  /// The list of the phone, with those only a messenger has.
  ToolResult _listed(ToolResult result) {
    final inChats = {
      for (final reminder in _kernel.cron.reminders()) reminder.id: reminder,
    };
    if (inChats.isEmpty) return result;
    final onPhone = result.isError
        ? const <JsonMap>[]
        : result.data.objects('reminders');
    final all = [
      for (final reminder in onPhone)
        {
          ...reminder,
          if (inChats.remove(reminder.str('id')) case final known?)
            'also_in_chat_on': nameOf(known.target),
        },
      for (final reminder in inChats.values) _json(reminder),
    ];
    return ToolResult.json({
      if (result.isError) 'phone': result.text,
      'reminders': all,
    }, summary: _kernel.say('Found: {count}', {'count': all.length}));
  }

  JsonMap _json(ChatReminder reminder) => withoutNulls({
    'id': reminder.id,
    'title': reminder.title,
    'message': reminder.body.isEmpty ? null : reminder.body,
    'comes_at': _local(reminder.nextAt),
    'repeats': switch (reminder.schedule) {
      RunOnCron(:final expression) => expression,
      _ => null,
    },
    'agent': _kernel.agents.find(reminder.agentId)?.name,
    'only_in_chat_on': nameOf(reminder.target),
  });

  /// On the clock of the phone, with the offset of its zone.
  String _local(DateTime at) =>
      tz.TZDateTime.from(
        at,
        zoneOrUtc(_kernel.host.status.timeZone),
      ).toIso8601String().replaceFirstMapped(
        RegExp(r'\.\d+(?:([+-]\d{2})(\d{2}))?'),
        (match) => match[1] == null ? '' : '${match[1]}:${match[2]}',
      );

  Future<ToolResult> _cancelled(
    JsonMap arguments,
    Future<ToolResult> Function() onPhone,
  ) async {
    final id = arguments.text('id');
    final known = _kernel.cron
        .reminders()
        .where((reminder) => reminder.id == id)
        .firstOrNull;
    if (known == null) return onPhone();
    // As the phone does it: the user is asked by the title.
    final title = arguments.text('title') ?? '';
    if (title.trim().toLowerCase() != known.title.trim().toLowerCase()) {
      return ToolResult.error(
        'That id belongs to "${known.title}". Nothing was done. Take the id and '
        'the title from the same entry of the list.',
      );
    }
    if (known.isOnPhone) {
      final result = await onPhone();
      // The message stays as long as the notification does, unless the user has
      // taken only that away.
      if (result.isError && !result.data.flag('gone')) return result;
    }
    _kernel.cron.forgetReminder(known.id);
    return const ToolResult(text: 'Cancelled.');
  }

  static ToolResult _with(ToolResult result, JsonMap data) =>
      ToolResult.json(data, summary: result.summary);
}
