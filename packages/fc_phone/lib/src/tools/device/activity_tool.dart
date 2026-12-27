import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/body.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// Steps and what the motion sensors remember.
final class ActivityTool extends PhoneTool {
  const ActivityTool();

  static const int _maxDays = 14;

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.motion)) return null;
    final refusal = refusalOf(phone, PhoneAbility.motion);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'activity',
        toolset: 'personal',
        risk: ToolRisk.readPrivate,
        isParallelSafe: true,
        description:
            'Steps, and when the user was still, walking, running, cycling or '
            'driving (today if no times). Phones remember about a week.',
        parameters: schema({
          'start': string('Date or time'),
          'end': string('Date (inclusive) or time'),
        }),
      ),
    );
  }

  static ({DateTime start, DateTime end}) _range(ToolRequest request) {
    final args = request.arguments;
    final zone = request.zone;
    final now = zone.dateTime(request.clock.now());
    final startArg = args.moment('start');
    final endArg = args.moment('end');
    final start = startArg?.instant ?? zone.startOfDay(now);
    var end = endArg == null
        ? now
        : (endArg.isDate ? zone.startOfDay(endArg.instant, 1) : endArg.instant);
    if (end.isAfter(now)) end = now;
    if (!end.isAfter(start)) {
      throw const PhoneToolError('The range must start in the past.');
    }
    if (end.difference(start) > const Duration(days: _maxDays)) {
      throw const PhoneToolError('At most 14 days can be read at once.');
    }
    return (start: start, end: end);
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final zone = request.zone;
    final (:start, :end) = _range(request);
    await request.need(PhoneAbility.motion);
    final period = Period(start, end);
    final motion = request.phone.motion;
    final steps = await request.wait(motion.steps(period));
    List<MotionSpan>? spans;
    try {
      spans = await request.wait(motion.activities(period));
    } on PhoneUnavailable catch (error) {
      // Android counts steps and keeps no history of anything else.
      if (error.obstacle != Obstacle.unsupported) rethrow;
    }
    final minutes = <String, int>{};
    for (final kind in MotionKind.values) {
      final total = (spans ?? const <MotionSpan>[])
          .where((span) => span.kind == kind)
          .fold(
            Duration.zero,
            (sum, span) => sum + span.period.end.difference(span.period.start),
          );
      if (total > Duration.zero) minutes[kind.name] = total.inMinutes;
    }
    return answer(
      {
        'from': zone.text(start),
        'to': zone.text(end),
        'steps': steps,
        'steps_note': steps == null ? 'The phone did not count steps.' : null,
        'activities_note': spans == null
            ? 'This phone counts steps and does not record how the user moved.'
            : null,
        'minutes': spans == null ? null : minutes,
        'activities': spans == null
            ? null
            : [
                for (final span in spans)
                  {
                    'from': zone.text(span.period.start),
                    'to': zone.text(span.period.end),
                    'kind': span.kind.name,
                  },
              ],
      },
      summary: steps == null
          ? null
          : request.say('Steps: {count}', {'count': steps}),
    );
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final (:start, :end) = _range(request);
    final say = request.say;
    return card(
      say,
      say('See your steps and how you moved'),
      explanation: say(
        'It sees when you were still, walked, ran, cycled or drove.',
      ),
      lines: [shownPeriod(say, start, end, request.zone)],
      always: (scope: 'read', label: say('looking at your activity')),
    );
  }
}
