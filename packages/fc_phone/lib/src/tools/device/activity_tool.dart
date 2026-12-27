import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/body.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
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

  @override
  Future<ToolResult> run(ToolRequest request) async {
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
    await request.need(PhoneAbility.motion);
    final period = Period(start, end);
    final motion = request.phone.motion;
    final steps = await request.wait(motion.steps(period));
    final spans = await request.wait(motion.activities(period));
    final minutes = <String, int>{};
    for (final kind in MotionKind.values) {
      final total = spans
          .where((span) => span.kind == kind)
          .fold(
            Duration.zero,
            (sum, span) => sum + span.period.end.difference(span.period.start),
          );
      if (total > Duration.zero) minutes[kind.name] = total.inMinutes;
    }
    return answer({
      'from': zone.text(start),
      'to': zone.text(end),
      'steps': steps,
      'steps_note': steps == null ? 'The phone did not count steps.' : null,
      'minutes': minutes,
      'activities': [
        for (final span in spans)
          {
            'from': zone.text(span.period.start),
            'to': zone.text(span.period.end),
            'kind': span.kind.name,
          },
      ],
    }, summary: steps == null ? 'Activity' : '$steps steps');
  }
}
