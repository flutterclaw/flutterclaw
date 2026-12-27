import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/clock_app.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/alarm_words.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// Alarms and timers of the clock of the phone.
final class AlarmTool extends PhoneTool {
  const AlarmTool();

  static const List<String> _days = [
    'mon',
    'tue',
    'wed',
    'thu',
    'fri',
    'sat',
    'sun',
  ];

  static List<String> _actions(Phone phone) => [
    'set',
    'timer',
    if (phone.clock.canList) ...['list', 'cancel'],
  ];

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.alarms)) return null;
    final refusal = refusalOf(phone, PhoneAbility.alarms);
    final canList = phone.clock.canList;
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: {
        'set': ToolRisk.write,
        'timer': ToolRisk.write,
        if (canList) ...{'list': ToolRisk.read, 'cancel': ToolRisk.control},
      },
      actions: {
        'set': const HostAction(hasUntrustedOutput: false),
        'timer': const HostAction(hasUntrustedOutput: false),
        if (canList) 'list': const HostAction(isParallelSafe: true),
      },
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'alarm',
        toolset: 'phone',
        risk: canList ? ToolRisk.control : ToolRisk.write,
        isEager: true,
        // Agents of other machines may have written the labels.
        hasUntrustedOutput: canList,
        description:
            'Alarms and timers that ring even when the phone is silent. set: '
            '"at" rings once at a date and time; "time" at the next such time, '
            'or on weekdays. '
            '${canList ? 'list and cancel cover those this app set.' : 'This '
                      'phone\'s clock app keeps them; they cannot be listed or '
                      'cancelled from here.'}'
            '${phone.abilities.contains(PhoneAbility.reminders) ? '' : routinesRemind}',
        parameters: schema(
          {
            'action': action(_actions(phone)),
            'at': string('set: date and time'),
            'time': string('set: HH:MM'),
            'weekdays': array(choice(_days), 'set with time'),
            'duration_seconds': integer('timer: 1 to 86400'),
            'label': string(canList ? 'cancel: the one it has' : null),
            if (canList) 'id': string('cancel'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    final clock = request.phone.clock;
    switch (action) {
      case 'set':
        return _set(request);
      case 'timer':
        final duration = _duration(args);
        final label = args.text('label', max: 100);
        await request.need(PhoneAbility.alarms);
        final timer = await request.wait(
          clock.startTimer(duration, label: label),
        );
        return _done(request, timer);
      case 'list':
        await request.need(PhoneAbility.alarms);
        final alarms = await request.wait(clock.alarms());
        return answer({
          'alarms': [for (final alarm in alarms) _json(alarm, request.zone)],
        }, summary: request.say('Found: {count}', {'count': alarms.length}));
      default:
        final id = args.require('id', max: 500);
        final label = args.text('label', max: 100);
        await request.need(PhoneAbility.alarms);
        final found = (await request.wait(clock.alarms()))
            .where((alarm) => alarm.id == id)
            .firstOrNull;
        if (found == null) {
          throw const PhoneToolError(
            'There is no alarm with that id. List the alarms again.',
          );
        }
        checkMeant(label ?? '', found.label ?? '');
        await request.wait(clock.cancel(id));
        return const ToolResult(text: 'Cancelled.');
    }
  }

  static Duration _duration(Arguments args) {
    final seconds = args.integer('duration_seconds', min: 1, max: 86400);
    if (seconds == null) {
      throw const PhoneToolError('"duration_seconds" is missing.');
    }
    return Duration(seconds: seconds);
  }

  /// When an alarm rings: once at a moment, or at a time of the day.
  static ({DateTime? at, ClockTime? time, Set<int> weekdays}) _when(
    ToolRequest request,
  ) {
    final args = request.arguments;
    final at = args.moment('at');
    final time = args.text('time', max: 8);
    if ((at == null) == (time == null)) {
      throw const PhoneToolError('Give either "at" or "time".');
    }
    final names = args.texts('weekdays', max: 7, maxLength: 9) ?? const [];
    final weekdays = <int>{};
    for (final name in names) {
      final short = name.toLowerCase();
      final day = short.length < 3 ? -1 : _days.indexOf(short.substring(0, 3));
      if (day < 0) {
        throw PhoneToolError('"$name" is not a day. Use ${_days.join(', ')}.');
      }
      weekdays.add(day + 1);
    }
    ClockTime? clockTime;
    if (time != null) {
      final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time);
      final hour = int.tryParse(match?[1] ?? '') ?? 99;
      final minute = int.tryParse(match?[2] ?? '') ?? 99;
      if (hour > 23 || minute > 59) {
        throw const PhoneToolError('"time" must be HH:MM, such as 07:30.');
      }
      clockTime = ClockTime(hour, minute);
    } else {
      final now = request.clock.now();
      if (weekdays.isNotEmpty) {
        throw const PhoneToolError('"weekdays" go with "time", not "at".');
      }
      if (at!.isDate) {
        throw const PhoneToolError('"at" needs a time of day.');
      }
      if (!at.instant.isAfter(now) ||
          at.instant.difference(now) > const Duration(days: 366)) {
        throw const PhoneToolError('"at" must be within the next year.');
      }
    }
    return (at: at?.instant, time: clockTime, weekdays: weekdays);
  }

  Future<ToolResult> _set(ToolRequest request) async {
    final (:at, :time, :weekdays) = _when(request);
    final label = request.arguments.text('label', max: 100);
    await request.need(PhoneAbility.alarms);
    final alarm = await request.wait(
      request.phone.clock.set(
        at: at,
        time: time,
        weekdays: weekdays,
        label: label,
      ),
    );
    return _done(request, alarm);
  }

  static ToolResult _done(ToolRequest request, PhoneAlarm? alarm) =>
      alarm == null
      ? const ToolResult(
          text:
              'Handed to the clock app of the phone. It cannot be listed or '
              'cancelled from here.',
        )
      : answer({'set': _json(alarm, request.zone)});

  static Map<String, Object?> _json(PhoneAlarm alarm, LocalZone zone) => {
    'id': alarm.id,
    'kind': alarm.isTimer ? 'timer' : 'alarm',
    'label': ?alarm.label,
    if (alarm.time case final time?) 'time': _text(time),
    if (alarm.weekdays.isNotEmpty) 'weekdays': _named(alarm.weekdays),
    if (alarm.nextRing case final next?) 'rings_at': zone.text(next),
  };

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final zone = request.zone;
    final action = args.choice('action', _actions(request.phone));
    final label = args.text('label', max: 100);
    final say = request.say;
    final setting = (scope: 'set', label: say('setting alarms and timers'));
    switch (action) {
      case 'set':
        final (:at, :time, :weekdays) = _when(request);
        return card(
          say,
          say('Set an alarm'),
          operation: action,
          explanation: say('It rings even when the phone is silent.'),
          lines: [
            if (label != null) quoted(label),
            if (at != null) shownTime(say, at, zone),
            if (time != null) alarmLine(say, time, weekdays),
          ],
          canBeUndone: true,
          always: setting,
        );
      case 'timer':
        return card(
          say,
          say('Start a timer'),
          operation: action,
          explanation: say('It rings even when the phone is silent.'),
          lines: [
            if (label != null) quoted(label),
            say.length(_duration(args)),
          ],
          canBeUndone: true,
          always: setting,
        );
      case 'list':
        return card(
          say,
          say('See the alarms of this app'),
          operation: action,
          explanation: say('It sees the alarms and timers agents have set.'),
          always: (scope: 'read', label: say('looking at alarms')),
        );
      default:
        final id = args.require('id', max: 500);
        final alarms = await request.find(
          PhoneAbility.alarms,
          request.phone.clock.alarms,
        );
        final alarm = alarms?.where((alarm) => alarm.id == id).firstOrNull;
        final name = alarm == null ? label : alarm.label;
        return card(
          say,
          alarm?.isTimer ?? false
              ? say('Cancel a timer')
              : say('Cancel an alarm'),
          operation: action,
          explanation: alarm == null
              ? unknownToPhone(say)
              : say('It will not ring any more.'),
          lines: [
            if (name != null) quoted(name),
            if (alarm?.time case final time?)
              alarmLine(say, time, alarm!.weekdays),
            if (alarm?.nextRing case final next?)
              say('Would ring next: {time}', {
                'time': shownTime(say, next, zone),
              }),
          ],
          canBeUndone: false,
        );
    }
  }

  static String _text(ClockTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  static List<String> _named(Set<int> weekdays) => [
    for (var day = 1; day <= 7; day++)
      if (weekdays.contains(day)) _days[day - 1],
  ];
}
