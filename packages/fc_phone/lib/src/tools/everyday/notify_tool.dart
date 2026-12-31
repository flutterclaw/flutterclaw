import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/clock_app.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../phone/planned_notices.dart';
import '../phone_tool.dart';
import '../support/alarm_words.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/ring_times.dart';
import '../support/schema.dart';

/// Notifications of the app itself: what the user should hear of now, and
/// reminders, which the phone shows by itself at their time.
final class NotifyTool extends PhoneTool {
  const NotifyTool();

  static const int _maxTitle = 100;
  static const int _maxMessage = 1000;
  static const int _mostMinutes = 366 * 24 * 60;
  static const List<String> _actions = ['show', 'list', 'cancel'];

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.notices)) return null;
    return HostTool(
      isOwnerOnly: true,
      setsReminders: true,
      actionRisks: const {
        'show': ToolRisk.write,
        'list': ToolRisk.read,
        // What an agent planned, it can plan again.
        'cancel': ToolRisk.write,
      },
      actions: const {
        // Agents of other machines may have written them.
        'list': HostAction(hasUntrustedOutput: true, isParallelSafe: true),
      },
      descriptor: ToolDescriptor(
        name: 'notify',
        toolset: 'phone',
        risk: ToolRisk.write,
        isEager: true,
        description:
            'Reminders and notifications for the user, in any language: '
            '"Remind me in 10 minutes to take the laundry in". '
            'A reminder is show with a time, and one call is all it needs: '
            '"in_minutes" for in a while, "at" for a date and time, "time" for '
            'the next such time or, with weekdays, for each of those days, all '
            'seven for every day. It comes to the minute, without you, as a '
            'notification on the phone. When the user asks in their own chat '
            'on a messenger, it comes there as a message too. show without a '
            'time shows a notification now: something they must not miss, not '
            'your answer again. list and cancel are for reminders. Take a '
            'routine instead only when you have to do or look up something at '
            'that time, and an alarm only when it must ring on a silent phone.',
        parameters: schema({
          'action': choice(_actions, 'show when missing'),
          'title': string('show: a few words. cancel: the one it has'),
          'message': string('show: more about it, if there is more to say'),
          // A small model takes the first that seems to fit, and does not
          // calculate well.
          'at': string('show: date and time, such as 2027-03-09T08:30'),
          'in_minutes': integer(
            'show: only for "in 10 minutes". 90 is in an hour and a half',
          ),
          'time': string('show: HH:MM'),
          'weekdays': weekdaysSchema('show with time'),
          'silent': boolean('show: no sound and no vibration'),
          'id': string('cancel'),
        }),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) =>
      switch (request.arguments.choice('action', _actions, 'show')) {
        'list' => _list(request),
        'cancel' => _cancel(request),
        _ when _isLater(request.arguments) => _remind(request),
        _ => _show(request),
      };

  static bool _isLater(Arguments args) =>
      args.has('at') || args.has('time') || args.has('in_minutes');

  /// A model that gives only one of the two has said all there is.
  static ({String title, String body}) _textOf(Arguments args) {
    if (args.has('weekdays') && !_isLater(args)) {
      throw const PhoneToolError('"weekdays" go with "time".');
    }
    final body = args.text('message', max: _maxMessage) ?? '';
    if (!args.has('title') && body.isNotEmpty && body.length <= _maxTitle) {
      return (title: body, body: '');
    }
    return (title: args.require('title', max: _maxTitle), body: body);
  }

  /// The conversation of a helper is not one the user opens.
  static NoticeSubject? _aboutOf(ToolContext context) =>
      switch (context.sessionId) {
        final session? when context.principal.surface != Surface.subagent => (
          agentId: context.agentId,
          sessionId: session,
        ),
        _ => null,
      };

  Future<ToolResult> _show(ToolRequest request) async {
    final args = request.arguments;
    final (:title, :body) = _textOf(args);
    final isSilent = args.flag('silent') ?? false;
    await request.need(PhoneAbility.notices);
    await request.wait(
      request.phone.doors.notify(
        askedBy: request.askedBy,
        title: title,
        body: body,
        isSilent: isSilent,
        about: _aboutOf(request.context),
        isFromRoutine: request.context.principal.surface == Surface.scheduled,
      ),
    );
    return const ToolResult(text: 'The notification is shown.');
  }

  /// A time alone is the next one. Only what repeats stays a time, because the
  /// phone may be in another zone by then.
  static RingTime _timeOf(ToolRequest request) {
    final now = request.clock.now();
    final args = request.arguments;
    final minutes = args.integer('in_minutes', min: 1, max: _mostMinutes);
    if (minutes != null) {
      if (args.has('at') || args.has('time')) {
        throw const PhoneToolError(
          'Give only one of "in_minutes", "at" and "time".',
        );
      }
      return (
        at: now.add(Duration(minutes: minutes)),
        time: null,
        weekdays: const {},
      );
    }
    final given = ringTimeOf(args, now);
    final time = given.time;
    if (time == null || given.weekdays.isNotEmpty) return given;
    final wall = request.zone.wallAt(now);
    DateTime onDay(int days) => request.zone.instant(
      wall.year,
      wall.month,
      wall.day + days,
      time.hour,
      time.minute,
    );
    final today = onDay(0);
    return (
      at: today.isAfter(now) ? today : onDay(1),
      time: null,
      weekdays: const {},
    );
  }

  Future<ToolResult> _remind(ToolRequest request) async {
    final args = request.arguments;
    final (:title, :body) = _textOf(args);
    final (:at, :time, :weekdays) = _timeOf(request);
    final isSilent = args.flag('silent') ?? false;
    final notices = request.phone.plannedNotices;
    final PlannedNotice kept;
    try {
      await request.need(PhoneAbility.notices);
      kept = await request.wait(
        notices.add(
          NoticePlan(
            askedBy: request.askedBy,
            title: title,
            body: body,
            at: at,
            time: time,
            weekdays: weekdays,
            isSilent: isSilent,
            about: _aboutOf(request.context),
          ),
        ),
      );
    } on PhoneUnavailable catch (error) {
      if (request.messenger == null) rethrow;
      // The user reads it in their chat all the same.
      return answer({
        'reminder': {
          'title': title,
          'message': ?present(body),
          'comes_at': request.zone.text(
            at ?? _nextOf(time!, weekdays, request),
          ),
          if (time != null) ...{
            'time': clockText(time),
            'weekdays': dayNames(weekdays),
          },
          if (isSilent) 'silent': true,
        },
        'not_on_phone': error.message,
      });
    }
    final isExact = await request.wait(notices.areExact());
    return answer({
      'reminder': {..._json(kept, request.zone), if (isSilent) 'silent': true},
      if (!isExact)
        'note':
            'The user does not let this app set alarms to the minute, so it '
            'can come some minutes late. They can change that in the settings '
            'of the phone, under FlutterClaw, "Alarms and reminders".',
    });
  }

  /// The next [time] on one of [weekdays].
  static DateTime _nextOf(
    ClockTime time,
    Set<int> weekdays,
    ToolRequest request,
  ) {
    final now = request.clock.now();
    final wall = request.zone.wallAt(now);
    return [
      for (var days = 0; days <= 7; days++)
        if (weekdays.contains((wall.weekday - 1 + days) % 7 + 1))
          request.zone.instant(
            wall.year,
            wall.month,
            wall.day + days,
            time.hour,
            time.minute,
          ),
    ].firstWhere((at) => at.isAfter(now));
  }

  Future<ToolResult> _list(ToolRequest request) async {
    final all = await request.wait(request.phone.plannedNotices.all());
    return answer({
      'reminders': [for (final notice in all) _json(notice, request.zone)],
    }, summary: request.say('Found: {count}', {'count': all.length}));
  }

  Future<ToolResult> _cancel(ToolRequest request) async {
    final args = request.arguments;
    final id = args.require('id', max: 200);
    final title = args.require('title', max: _maxTitle);
    final notices = request.phone.plannedNotices;
    final found = _named(await request.wait(notices.all()), id);
    if (found == null) {
      return const ToolResult.error(
        'There is no reminder with that id. List the reminders again.',
        wasExecuted: false,
        data: {'gone': true},
      );
    }
    checkMeant(title, found.title);
    await request.wait(notices.cancel(id));
    return const ToolResult(text: 'Cancelled.');
  }

  static PlannedNotice? _named(List<PlannedNotice> all, String id) =>
      all.where((notice) => notice.id == id).firstOrNull;

  static Map<String, Object?> _json(PlannedNotice notice, LocalZone zone) => {
    'id': notice.id,
    'title': notice.title,
    'message': present(notice.body),
    'comes_at': zone.text(notice.next),
    if (notice.time case final time?) ...{
      'time': clockText(time),
      'weekdays': dayNames(notice.weekdays),
    },
    'agent': notice.askedBy,
  };

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final say = request.say;
    final action = args.choice('action', _actions, 'show');
    switch (action) {
      case 'list':
        return card(
          say,
          say('See your reminders'),
          operation: action,
          explanation: say('It sees the reminders agents have set.'),
        );
      case 'cancel':
        final id = args.require('id', max: 200);
        final all = await request.find(
          PhoneAbility.notices,
          request.phone.plannedNotices.all,
        );
        final notice = all == null ? null : _named(all, id);
        return card(
          say,
          say('Cancel a reminder'),
          operation: action,
          explanation: notice == null
              ? unknownToPhone(say)
              : say('It will not come any more.'),
          lines: [
            quoted(notice?.title ?? args.require('title', max: _maxTitle)),
            if (notice != null)
              _when(say, notice.next, notice.time, notice.weekdays, request),
          ],
          canBeUndone: false,
        );
    }
    final (:title, :body) = _textOf(args);
    final isLater = _isLater(args);
    final lines = [
      detail(say, title, (text) => say('Title: {title}', {'title': text})),
      detail(say, body, (text) => say('Text: {text}', {'text': text})),
    ];
    if (!isLater) {
      return card(
        say,
        say('Show a notification'),
        operation: args.text('action'),
        explanation: say('It appears among the notifications of this phone.'),
        lines: lines,
        canBeUndone: true,
        always: (scope: 'notify', label: say('showing notifications')),
      );
    }
    final (:at, :time, :weekdays) = _timeOf(request);
    return card(
      say,
      say('Remind you of something'),
      operation: args.text('action'),
      explanation: switch (request.messenger) {
        final messenger? => say(
          'It comes as a notification on this phone and as a message in your '
          'chat on {messenger}.',
          {'messenger': messenger},
        ),
        null => say('The phone does it by itself, also without a network.'),
      },
      lines: [_when(say, at, time, weekdays, request), ...lines],
      canBeUndone: true,
      always: (scope: 'remind', label: say('setting reminders')),
    );
  }

  static String _when(
    Phrases say,
    DateTime? at,
    ClockTime? time,
    Set<int> weekdays,
    ToolRequest request,
  ) => time == null
      ? shownTime(say, at!, request.zone)
      : alarmLine(say, time, weekdays);
}
