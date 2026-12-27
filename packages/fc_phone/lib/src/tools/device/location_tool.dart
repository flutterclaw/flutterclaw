import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// Where the phone is.
final class LocationTool extends PhoneTool {
  const LocationTool();

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.location)) return null;
    final refusal = refusalOf(phone, PhoneAbility.location);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'location',
        toolset: 'personal',
        risk: ToolRisk.readPrivate,
        isParallelSafe: true,
        description:
            'Where this phone is: latitude, longitude and accuracy. Only '
            'approximate if that is all the user shares.',
        parameters: schema({
          'precise': boolean('false is enough for a city'),
          'max_age_seconds': integer('How old a position may be, default 60'),
        }),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final precise = args.flag('precise') ?? true;
    final age = args.integer('max_age_seconds', min: 0, max: 86400) ?? 60;
    await request.need(PhoneAbility.location);
    final isLimited =
        request.phone.permission(PhoneAbility.location) ==
        PermissionState.limited;
    final place = await request.wait(
      request.phone.locator.current(
        isPrecise: precise && !isLimited,
        maxAge: Duration(seconds: age),
      ),
    );
    double round(double value, int places) =>
        double.parse(value.toStringAsFixed(places));
    return answer({
      'latitude': round(place.latitude, 6),
      'longitude': round(place.longitude, 6),
      'accuracy_m': place.accuracyMeters.round(),
      'approximate': place.isPrecise && !isLimited ? null : true,
      'altitude_m': place.altitudeMeters?.round(),
      'speed_mps': place.speedMps == null ? null : round(place.speedMps!, 1),
      'heading_degrees': place.headingDegrees?.round(),
      'measured_at': request.zone.text(place.measuredAt),
    });
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    final isPrecise = request.arguments.flag('precise') ?? true;
    return card(
      say,
      say('See where you are'),
      explanation: isPrecise
          ? say(
              'It sees where the phone is now, as precisely as you allow the '
              'app.',
            )
          : say('It sees about where the phone is now.'),
      always: (scope: 'read', label: say('seeing where you are')),
    );
  }
}
